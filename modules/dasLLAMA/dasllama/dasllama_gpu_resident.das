options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gpu_resident shared public

// The whole-model GPU RESIDENCY rail: bake the device layout offline, upload a model's stacks to
// the tier, and drive decode/prefill entirely on device. It reaches the engine only through
// contracts dasllama_common already publishes (the decode/prefill/batch override registries) and
// the device SPI in dasllama_gpu_tier — no device module is required here, so this file compiles
// on every box. "vulkan" is the tier string it registers under, not a dependency.

require dasllama/dasllama_lint public
require dasllama/dasllama_lever
require dasllama/dasllama_common
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_kqformat
require dasllama/dasllama_math
require daslib/jobque_profile   // jobque_trace_start / _stop / _save: DASLLAMA_GPU_DEC_TRACE, DASLLAMA_GPU_PF_TRACE
require dasllama/dasllama_rope        // build_rope_row_packed — the one source for every resident rope row
require dasllama/dasllama_gguf        // kq_disk_bytes - the file bytes a device plane is measured against
require dasllama/dasllama_gemm_schema   // dev_rows_bytes: the device layout the trimmed lane's token table sits in
require daslib/enum_trait
require daslib/array_boost   // nolint:STYLE030 - temp_array, a [template] the rule misses: the token table's slices placed as they sit
require dasllama/dasllama_par
require dasllama/dasllama_env
require dasllama/dasllama_gpu_stream_cache   // stream_read_span: a span of the lane file
require daslib/fio
require strings
require dasllama/dasllama_moe   // moe_select + moe_routed_sum: the host's routed sum between a split token command's segments
require dasllama/dasllama_qsa   // qsa_host_rows_in / _out / _hold: a session's raw indexer keys between its host rows and its region
require dasllama/dasllama_blocks   // moe_routed_sum_rows: the host's routed sums of a window's rows between the hyper-connection chain's segments
require dasllama/dasllama_ple   // ple_plane, moe_down_scale_fold: the per-layer-embedding planes and the gemma-4 down-scale fold
require dasllama/dasllama_tower   // own_home_refusal: the CPU image's refusal at the arm
require dasllama/dasllama_load   // touch_token_table: a mapped lane's token table, where the host embeds a row
require math
require daslib/cmp

enum private VkBakeMode {
    off
    collect
    slice
}

var private g_vk_bake = VkBakeMode.off
var private g_vk_bake_blob : array<uint8>
var private g_vk_bake_plan : array<VkPlanEntry>
var private g_vk_bake_cursor = 0l   //! the place after the last served entry: where a walk in the lane's own order asks next
var private g_vk_bake_index : table<int64; int>   //! a lane entry's place by what it gathers (`vk_bake_key`), built at the first ask out of order
var private @exact_size g_vk_bake_asked : array<bool>

// P2 imported mirrors: the mapped-blob window of each sliced gather, keyed woff*8+fmt (the
// marks convention) — the stream-mirror path imports these instead of copying to pinned RAM
struct private SliceWindow {
    wq : void?
    ws : void?
    wq_bytes : int64
    ws_bytes : int64
}

var private g_vk_slice_windows : table<int64; SliceWindow>

//! the mapped image file a flavor load slices: its path and the vkblob section's place in it, "" between loads
var private g_vk_image_path = ""
var private g_vk_image_vkblob_off = 0l
var private g_vk_image_vkblob_bytes = 0l
var private g_vk_stream_sources : table<int64; MoeGpuStreamSource>

//! the file a loaded model's device content comes from again at a re-arm: a lane's file with its device twin's place in it,
//! or - `bytes` 0 - the gguf a live load streamed
struct RearmSource {
    path : string
    off : int64
    bytes : int64
}

//! a loaded model's re-arm source by `model_planes_key`, kept past the model's drop - a re-arm follows one - and replaced
//! by the next load at the key
var private g_rearm_sources : table<uint64; RearmSource>

def rearm_source_set(key : uint64; path : string; off, bytes : int64) {
    g_rearm_sources |> insert(key, RearmSource(path = path, off = off, bytes = bytes))
}

//! the source the model at `key` named; an empty path where it named none
def rearm_source(key : uint64) : RearmSource => g_rearm_sources?[key] ?? RearmSource()

//! the loader names the image file whose vkblob section the slice walk reads, before the walk; a chunk-built image clears it.
//! `base`, the image's base where the file backs it, keeps the name for the model's re-arm (`vk_image_source_recall`)
def vk_image_source_set(path : string; vkblob_off, vkblob_bytes : int64; base : void? = null) {
    g_vk_image_path = path
    g_vk_image_vkblob_off = vkblob_off
    g_vk_image_vkblob_bytes = vkblob_bytes
    if (base != null && !empty(path)) {
        rearm_source_set(intptr(base), path, vkblob_off, vkblob_bytes)
    }
}

def vk_image_source_clear() {
    vk_image_source_set("", 0l, 0l)
}

//! every parse over `base` forgets the file an earlier image at that address named
def vk_image_source_forget(base : void?) {
    g_rearm_sources |> erase(intptr(base))
}

//! the file the image at `base` was loaded from named again as the slice walk's source; false where it named none
def vk_image_source_recall(base : void?) : bool {
    let src = rearm_source(intptr(base))
    return false if (base == null || src.bytes == 0l)
    vk_image_source_set(src.path, src.off, src.bytes)
    return true
}

def private vk_stream_source_provider(woff : int64; fmt : int) : MoeGpuStreamSource {
    let k = vk_bake_key(int64(fmt), woff)
    return key_exists(g_vk_stream_sources, k) ? (g_vk_stream_sources?[k] ?? default<MoeGpuStreamSource>) : default<MoeGpuStreamSource>
}

def private vk_slice_window_provider(woff : int64; fmt : int) : MoeGpuSliceWindow {
    let k = vk_bake_key(int64(fmt), woff)
    if (!key_exists(g_vk_slice_windows, k)) {
        return default<MoeGpuSliceWindow>
    }
    unsafe {
        let w & = g_vk_slice_windows[k]
        return (wq = w.wq, ws = w.ws, wqb = w.wq_bytes, wsb = w.ws_bytes)
    }
}

//! Arm collection for the next model load's GPU walk (the vulkan-flavor bake).
def vulkan_bake_begin {
    g_vk_bake = VkBakeMode.collect
    g_vk_mint_on = false
    g_vk_mint_sink = @@vk_bake_blob_sink
    g_vk_mint_sink_off = 0l
    g_vk_bake_blob |> clear()
    g_vk_bake_plan |> clear()
}

//! Move the collected planes into the model and disarm; false = nothing collected (no GPU walk ran).
def vulkan_bake_take(var t : Model) : bool {
    g_vk_bake = VkBakeMode.off
    g_vk_mint_on = false
    if (empty(g_vk_bake_plan)) {
        delete g_vk_bake_blob
        return false
    }
    delete t.vkblob
    delete t.vkplan
    t.vkblob <- g_vk_bake_blob
    t.vkplan <- g_vk_bake_plan
    return true
}

//! the mint's gather: `fmt`, the entry's element window and its gather geometry, answered from a source other than the
//! model's planes (the gguf mapping, one job at a time); false = the source has no such entry, the model's planes serve; `disk`
//! marks a region outside every repack (`layout_gather_dispatch`)
typedef VkMintGatherFn = function<(fmt : int; woff, n, rows, slice_rows : int64; var wq : array<uint8>; var ws : array<uint8>; disk : bool) : bool>
//! the bake's sink: where a collected entry's bytes go - the RAM blob, or the image writer under the streaming mint
typedef VkMintSinkFn = function<(p : void?; nbytes : uint64) : void>

var private g_vk_mint_on = false
var private g_vk_mint_gather : VkMintGatherFn
var private g_vk_mint_sink : VkMintSinkFn
var private g_vk_mint_sink_off = 0l   //! bytes the sink took, the alignment pads included: the plan's offsets are relative to the sink's start
var private g_vk_mint_zeros : array<uint8>

//! Arm the streaming mint for the next GPU walk: each entry gathers through `gather` and its bytes go to `sink`
[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def vulkan_mint_begin(gather : VkMintGatherFn; sink : VkMintSinkFn) {
    vulkan_bake_begin()
    g_vk_mint_on = true
    g_vk_mint_gather = gather
    g_vk_mint_sink = sink
    g_vk_mint_sink_off = 0l
    moe_gpu_mint_dry(true)
}

def vulkan_mint_end {
    g_vk_mint_on = false
    moe_gpu_mint_dry(false)
}

//! Arm the live streamed load for the next GPU walk: each entry gathers through `gather` and goes to the device as the walk
//! places it - no plan collected, no sink, the device not dry
def vulkan_live_begin(gather : VkMintGatherFn) {
    g_vk_bake = VkBakeMode.off
    g_vk_mint_on = true
    g_vk_mint_gather = gather
}

def vulkan_live_end {
    g_vk_mint_on = false
}

[unused_argument(p, nbytes)]
def private vk_mint_count_sink(p : void?; nbytes : uint64) {}

//! one region a walk asked its gather for: the format slot, the plane's element offset, the elements
struct VkMintAsk {
    fmt : int
    woff : int64
    n : int64
}

var private g_vk_measure_asks : array<VkMintAsk>

//! the regions the last measuring walk asked for, in the order the mint's walk asks them again
def vulkan_mint_measured_asks(blk : block<(asks : array<VkMintAsk>) : void>) {
    invoke(blk, g_vk_measure_asks)
}

[unused_argument(slice_rows, disk)]
def private vk_mint_measure_gather(fmt : int; woff, n, rows, slice_rows : int64; var wq : array<uint8>;
                                   var ws : array<uint8>; disk : bool) : bool {
    g_vk_measure_asks |> push(VkMintAsk(fmt = fmt, woff = woff, n = n * rows))
    let b = dev_rows_bytes(kq_fmt_of_slot(fmt), n, rows)
    wq |> reserve(b.q)
    ws |> reserve(b.s)
    wq |> resize_no_init(b.q)
    ws |> resize_no_init(b.s)
    return true
}

struct VkMintSize {
    bytes : int64
    entries : int64
}

[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def vulkan_mint_measure(walk : block<() : void>) : VkMintSize {
    g_vk_measure_asks |> clear()
    vulkan_mint_begin(@@vk_mint_measure_gather, @@vk_mint_count_sink)
    invoke(walk)
    let got = VkMintSize(bytes = g_vk_mint_sink_off, entries = long_length(g_vk_bake_plan))
    vulkan_mint_end()
    vulkan_bake_disarm()
    g_vk_bake_blob |> clear()
    g_vk_bake_plan |> clear()
    return got
}

//! the alignment every collected entry starts at in the twin - the slice walk's import windows
let VK_ENTRY_ALIGN = 4096l

def private vk_mint_sink_append(a : array<uint8>) : int64 {
    let off = round_up(g_vk_mint_sink_off, VK_ENTRY_ALIGN)
    let pad = off - g_vk_mint_sink_off
    if (pad > 0l) {
        if (long_length(g_vk_mint_zeros) < VK_ENTRY_ALIGN) {
            g_vk_mint_zeros |> resize(VK_ENTRY_ALIGN)
        }
        invoke(g_vk_mint_sink, unsafe(addr<void?>(g_vk_mint_zeros[0])), uint64(pad))
    }
    let abytes = long_length(a)
    if (abytes > 0l) {
        invoke(g_vk_mint_sink, unsafe(addr<void?>(a[0])), uint64(abytes))
    }
    g_vk_mint_sink_off = off + abytes
    return off
}

//! Arm slicing for a mapped vulkan-flavor load: the walk reads t.vkblob instead of gathering.
def vulkan_bake_slice_begin {
    g_vk_bake = VkBakeMode.slice
    g_vk_mint_on = false
    g_vk_bake_cursor = 0l
    g_vk_bake_index |> clear()
    g_vk_bake_asked |> clear()
    g_vk_slice_windows |> clear()
    g_vk_stream_sources |> clear()
    g_vk_slice_copies = 0l
    vk_slice_file_close()
}

//! Disarm after a successful flavor load; a partially-consumed plan means the walk diverged
//! (the slicer already declined to live gathers — correct, just slower) and is worth a rebake.
def vulkan_bake_slice_end(t : Model) {
    var asked = 0
    for (was_asked in g_vk_bake_asked) {
        asked += was_asked ? 1 : 0
    }
    if (g_vk_bake != VkBakeMode.off && asked != length(t.vkplan)) {
        to_log(LOG_WARNING, "dasLLAMA vulkan image: the GPU walk asked for {asked} of {length(t.vkplan)} baked gathers - the image is stale for this run's shape, consider rebaking\n")
    }
    if (g_vk_slice_copies > 0l) {
        to_log(LOG_INFO, "dasLLAMA vulkan image: the GPU walk copied {g_vk_slice_copies} baked plane(s) out of the mapping, faulting the lane's pages in, where a lane read leaves them out ({g_vk_slice_copy_why})\n")
        g_vk_slice_copies = 0l
    }
    g_vk_bake = VkBakeMode.off
    vk_slice_file_close()
}

//! Disarm without verification (a flavor-load attempt that never ran the walk).
def vulkan_bake_disarm {
    g_vk_bake = VkBakeMode.off
    g_vk_mint_on = false
    vk_slice_file_close()
}

//! the RAM blob as the bake's sink: `nbytes` from `p` appended (long_ forms - the blob crosses the int32 array rail)
def private vk_bake_blob_sink(p : void?; nbytes : uint64) {
    let at = long_length(g_vk_bake_blob)
    let need = at + int64(nbytes)
    // growth capped at 2GB steps past 4GB — doubling a multi-GB blob wastes up to half its size
    if (long_capacity(g_vk_bake_blob) < need) {
        let cap = long_capacity(g_vk_bake_blob)
        let grown = cap < 4_294_967_296l ? cap * 2l : cap + 2_147_483_648l
        g_vk_bake_blob |> reserve(max(need, grown))
    }
    g_vk_bake_blob |> resize(need)
    unsafe {
        memcpy(addr<void?>(g_vk_bake_blob[at]), p, int64(nbytes))
    }
}

// Called AFTER the tier accepted the upload/placement (a refused gather must not enter the
// plan — the slice path would replay the refusal's absence and diverge).
def private vk_bake_collect(fmt : int; woff, n, rows : int64; wq, ws : array<uint8>) {
    if (g_vk_bake != VkBakeMode.collect) {
        return
    }
    var e = VkPlanEntry(fmt = int64(fmt), woff = woff, n = n, rows = rows,
                        wq_bytes = long_length(wq), ws_bytes = long_length(ws))
    e.wq_off = vk_mint_sink_append(wq)
    e.ws_off = vk_mint_sink_append(ws)
    g_vk_bake_plan |> push(e)
}

def private vk_bake_key(fmt, woff : int64) : int64 => (fmt << 52l) | woff

//! the place of the lane's entry for a walk's gather, -1 where the lane holds none
[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def private vk_bake_find(t : Model; fmt : int; woff, n, rows : int64) : int64 {
    if (g_vk_bake_cursor < long_length(t.vkplan)) {
        let next = t.vkplan[int(g_vk_bake_cursor)]
        return g_vk_bake_cursor if (next.fmt == int64(fmt) && next.woff == woff && next.n == n && next.rows == rows)
    }
    if (empty(g_vk_bake_index)) {
        for (e, i in t.vkplan, count()) {
            g_vk_bake_index |> insert(vk_bake_key(e.fmt, e.woff), i)
        }
    }
    let at = g_vk_bake_index?[vk_bake_key(int64(fmt), woff)] ?? -1
    return -1l if (at < 0)
    let e = t.vkplan[at]
    return e.n == n && e.rows == rows ? int64(at) : -1l
}

def private vk_mint_gather(fmt : int; woff, n, rows, slice_rows : int64; var wq : array<uint8>; var ws : array<uint8>; disk : bool) : bool
    => g_vk_mint_on && invoke(g_vk_mint_gather, fmt, woff, n, rows, slice_rows, wq, ws, disk)

//! the slice's answer where the walk leaves the baked plan: a gather the tier refuses anyway takes the refusal (empty planes,
//! true); any other gather turns the slice off and regathers live (false), the warning saying `why`
def private vk_bake_slice_off(n, rows : int64; fmt : int; var wq : array<uint8>; var ws : array<uint8>; why : string) : bool {
    if (!moe_gpu_would_accept(n, rows, fmt, g_vk_gather_stream)) {
        wq |> resize(0)
        ws |> resize(0)
        return true
    }
    to_log(LOG_WARNING, "dasLLAMA vulkan image: {why} - regathering live from here\n")
    g_vk_bake = VkBakeMode.off
    return false
}

let SLICE_READER_BYTES = 4_194_304l   //! the least span a reader takes

var private g_vk_slice_whole : array<bool>   //! a reader's slot: whether its part of the plane being read came whole
var private g_vk_slice_files : array<file>   //! the lane file a slice walk reads its planes off, a handle a reader: open from the walk's first read to its end
var private g_vk_slice_file_reads = 0l      //! the baked planes read off the lane file since the process began

//! the baked planes the slice walks read off the lane file, the mapping untouched
def vk_slice_file_reads() : int64 => g_vk_slice_file_reads

var private g_vk_slice_file_ns = 0l
var private g_vk_slice_file_bytes = 0l

//! the lane file's clock since the process began: the slice walks' reads' nanoseconds and bytes
def vk_slice_file_clock() : tuple<read_ns : int64; read_bytes : int64>
    => (read_ns = g_vk_slice_file_ns, read_bytes = g_vk_slice_file_bytes)

//! whether a slice walk reads its planes off the lane file, or copies them out of the mapping: the lever (`set_lane_read`), else `DASLLAMA_LANE_READ`
[lever]
def lane_read() : bool => g_env_vulkan.lane_read

def private vk_slice_file_close {
    for (f in g_vk_slice_files) {
        fclose(f)
    }
    g_vk_slice_files |> clear()
    delete g_vk_slice_whole
}

def private vk_slice_file_open() : bool {
    return true if (!empty(g_vk_slice_files))
    let readers = is_job_que_available() ? max(g_env_vulkan.lane_readers, 1) : 1
    to_log(LOG_INFO, "dasLLAMA vulkan image: the lane's planes are read over up to {readers} reader(s), a file handle each (DASLLAMA_LANE_READERS={g_env_vulkan.lane_readers}, at least 1, and one with no job queue; unset reads over the default)\n")
    g_vk_slice_whole |> reserve(readers)
    g_vk_slice_whole |> resize(readers)
    g_vk_slice_files |> reserve(readers)
    for (_ in range(readers)) {
        let f = fopen(g_vk_image_path, "rb")
        if (f == null) {
            vk_slice_file_close()
            return false
        }
        g_vk_slice_files |> push(f)
    }
    return true
}

[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#lane-file-read")]
def private vk_slice_read_span(off : int64; var dst : array<uint8>; bytes : int64) {
    return if (bytes <= 0l)
    let parts = int(clamp(bytes / SLICE_READER_BYTES, 1l, long_length(g_vk_slice_files)))
    unsafe {
        var dp = addr(dst[0])
        var pf = addr(g_vk_slice_files[0])
        var pwhole = addr(g_vk_slice_whole[0])
        maybe_parallel_for(0, parts, parts) $(pb, pe) {
            unsafe {
                for (p in range(pb, pe)) {
                    let b0 = bytes * int64(p) / int64(parts)
                    let b1 = bytes * int64(p + 1) / int64(parts)
                    pwhole[p] = stream_read_span(pf[p], off + b0, reinterpret<void?>(dp + b0), b1 - b0)
                }
            }
        }
    }
    for (p in range(parts)) {
        if (!g_vk_slice_whole[p]) {
            panic("dasLLAMA image: '{g_vk_image_path}' came up short reading {bytes} bytes at {off} - the lane is corrupt, delete it to re-mint")
        }
    }
}

var private g_vk_slice_copies = 0l      //! the baked planes this slice walk copied out of the mapping
var private g_vk_slice_copy_why = ""    //! why the first of them did not come off the lane file

//! a baked plane the slice walk copies out of the mapping: counted for the walk's closing line, the first one's reason kept
def private vk_slice_copy_note(why : string) : bool {
    if (g_vk_slice_copies == 0l) {
        g_vk_slice_copy_why = why
    }
    g_vk_slice_copies++
    return false
}

//! the baked plane `e` read off the lane file into `wq` / `ws`, both sized by the caller; false where the walk has no lane file
//! (a chunk-built image, a re-arm past the model's drop) or the knob keeps the copy out of the mapping
[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#lane-file-read")]
def private vk_slice_from_file(e : VkPlanEntry; var wq : array<uint8>; var ws : array<uint8>) : bool {
    let in_lane = e.wq_off + e.wq_bytes <= g_vk_image_vkblob_bytes && e.ws_off + e.ws_bytes <= g_vk_image_vkblob_bytes
    if (!lane_read()) return vk_slice_copy_note("the lane read is off - DASLLAMA_LANE_READ=0, or set_lane_read(false) in process; unset reads the file")
    if (empty(g_vk_image_path)) return vk_slice_copy_note("the walk has no lane file")
    if (!in_lane) return vk_slice_copy_note("a plane lies outside the lane's device twin")
    if (!vk_slice_file_open()) return vk_slice_copy_note("'{g_vk_image_path}' did not open")
    let t_read = ref_time_ticks()
    vk_slice_read_span(g_vk_image_vkblob_off + e.wq_off, wq, e.wq_bytes)
    vk_slice_read_span(g_vk_image_vkblob_off + e.ws_off, ws, e.ws_bytes)
    g_vk_slice_file_ns += get_time_nsec(t_read)
    g_vk_slice_file_bytes += e.wq_bytes + e.ws_bytes
    g_vk_slice_file_reads++
    return true
}

let SLICE_AHEAD_BYTES = 536_870_912l   //! how far past the plane being read the twin is read ahead
let SLICE_AHEAD_CHUNK = 134_217_728l   //! the span one read-ahead job takes

var private g_slice_ahead_wg : JobStatus?   //! the slice walk's wait group, its read-ahead jobs' join; null outside such a walk
var private g_slice_ahead_asked_end = 0l           //! the twin offset the jobs have been asked to read up to
var private g_slice_ahead_jobs = 0l

//! the read-ahead jobs the slice walks asked for their twins, since the process began
def vk_slice_ahead_jobs() : int64 => g_slice_ahead_jobs

[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#lane-file-read")]
def private slice_read_ahead(t : Model; e : VkPlanEntry) {
    return if (g_slice_ahead_wg == null)
    let twin = long_length(t.vkblob)
    g_slice_ahead_asked_end = max(g_slice_ahead_asked_end, e.wq_bytes > 0l ? e.wq_off : e.ws_off)
    let want = min(max(e.wq_off + e.wq_bytes, e.ws_off + e.ws_bytes) + SLICE_AHEAD_BYTES, twin)
    while (g_slice_ahead_asked_end < want) {
        let at = g_slice_ahead_asked_end
        let len = min(SLICE_AHEAD_CHUNK, twin - at)
        map_range_job(g_slice_ahead_wg, unsafe(addr<void?>(t.vkblob[at])), len)
        g_slice_ahead_asked_end = at + len
        g_slice_ahead_jobs++
    }
}

def private vk_bake_slice(t : Model; fmt : int; woff, n, rows : int64;
                          var wq : array<uint8>; var ws : array<uint8>) : bool {
    if (g_vk_bake != VkBakeMode.slice) {
        return false
    }
    let at = vk_bake_find(t, fmt, woff, n, rows)
    if (at < 0l) {
        return vk_bake_slice_off(n, rows, fmt, wq, ws,
            "the lane's plan holds no gather (fmt {fmt} woff {woff} {n}x{rows}) - the walk's gather at place {g_vk_bake_cursor}")
    }
    let e = t.vkplan[int(at)]
    g_vk_bake_cursor = at + 1l
    if (empty(g_vk_bake_asked)) {
        g_vk_bake_asked |> reserve(length(t.vkplan))
        g_vk_bake_asked |> resize(length(t.vkplan))
    }
    g_vk_bake_asked[int(at)] = true
    if (e.wq_off + e.wq_bytes > long_length(t.vkblob) || e.ws_off + e.ws_bytes > long_length(t.vkblob)) {
        panic("dasLLAMA vulkan image: baked gather {g_vk_bake_cursor - 1l} reaches past the device twin ({e.wq_off}+{e.wq_bytes} / {e.ws_off}+{e.ws_bytes} of {long_length(t.vkblob)} bytes) - the lane is corrupt, delete it to re-mint")
    }
    // record the mapped window (P2: the stream-mirror path imports it instead of copying)
    unsafe {
        g_vk_slice_windows |> insert(vk_bake_key(e.fmt, e.woff), SliceWindow(
            wq = e.wq_bytes > 0l ? addr<void?>(t.vkblob[e.wq_off]) : null,
            ws = e.ws_bytes > 0l ? addr<void?>(t.vkblob[e.ws_off]) : null,
            wq_bytes = e.wq_bytes, ws_bytes = e.ws_bytes))
    }
    // a streamed stack off a mapped image reads its planes from the file: they go over empty, the mapping's pages never faulted
    if (g_vk_gather_stream && g_env_vulkan.vk_stream_file_read && !empty(g_vk_image_path)
            && e.wq_off + e.wq_bytes <= g_vk_image_vkblob_bytes && e.ws_off + e.ws_bytes <= g_vk_image_vkblob_bytes) {
        g_vk_stream_sources |> insert(vk_bake_key(e.fmt, e.woff), (path = g_vk_image_path,
            qoff = g_vk_image_vkblob_off + e.wq_off, qbytes = e.wq_bytes, soff = g_vk_image_vkblob_off + e.ws_off, sbytes = e.ws_bytes))
        wq |> resize(0)
        ws |> resize(0)
        return true
    }
    // int-indexed destinations: a >2GB plane would resize truncated and then memcpy past it
    assert(e.wq_bytes <= 2_147_483_647l && e.ws_bytes <= 2_147_483_647l,
        "vulkan image: a baked plane exceeds the int-indexed array cap")
    overwrite_resize(wq, e.wq_bytes)
    overwrite_resize(ws, e.ws_bytes)
    slice_read_ahead(t, e)
    return true if (vk_slice_from_file(e, wq, ws))
    unsafe {
        // int64 blob indexing — wq_off crosses INT32_MAX on multi-GB bakes
        if (e.wq_bytes > 0l) {
            memcpy(addr(wq[0]), addr<void?>(t.vkblob[e.wq_off]), e.wq_bytes)
        }
        if (e.ws_bytes > 0l) {
            memcpy(addr(ws[0]), addr<void?>(t.vkblob[e.ws_off]), e.ws_bytes)
        }
    }
    return true
}

//! a walk's region off the lane's baked twin, or off the gguf through the mint's hook; a region neither holds fails the walk -
//! a discrete home's bytes are never gathered off the CPU's planes
def private moe_gpu_gather(t : Model; f : KqFmt; woff : int64; n, rows, slice_rows : int64;
                           var wq : array<uint8>; var ws : array<uint8>; disk : bool = false) {
    if (vk_bake_slice(t, int(f), woff, n, rows, wq, ws) || vk_mint_gather(int(f), woff, n, rows, slice_rows, wq, ws, disk)) {
        return
    }
    panic("dasLLAMA: the {moe_gpu_backend_name()} walk asks a {f} region at element {woff} ({n}x{rows}) that neither the lane's twin nor the mint's source holds - the plan diverged from the lane's ({trim_lane_run_knobs()} sit outside its identity); delete the lane to re-mint")
}


//! why the trimmed lane cannot carry `t`'s token table in device layout, "" where it can or there is none to carry: an fp32
//! table rides fblob, kept; a quantized one is q8, a superblock or a per-32 format
def trim_emb_decline(t : Model) : string {
    return "" if (t.emb_q8 || !emb_kq(t))
    return resident_plane_ok(t.emb_fmt) ? "" : "the token table's format {t.emb_fmt} has no device row form"
}

//! a tied table the trimmed lane stores once: the classifier's baked entry is the table in device layout, so `embq` / `embs`
//! carry nothing in the image and view that entry at its map (`trim_emb_alias_cls`)
def trim_emb_tied(t : Model) : bool => t.config.shared_weights && (t.emb_q8 || emb_kq(t))

//! the element offset and length of the token table the trimmed lane carries, and its format
def trim_emb_region(t : Model) : tuple<off : int64; n : int64; f : KqFmt> {
    let n = t.config.vocab_size * t.config.dim
    return t.emb_q8 ? (off = t.emb_q8_off, n = n, f = KqFmt.q8) : (off = emb_kq_plane_off(t), n = n, f = t.emb_fmt)
}

//! the device-layout bytes of the whole token table (`dev_rows_bytes`); 0 where an fp32 table rides fblob
def trim_emb_dev_bytes(t : Model) : tuple<q : int64; s : int64> {
    return (q = 0l, s = 0l) if (!(t.emb_q8 || emb_kq(t)) || !empty(trim_emb_decline(t)))
    return dev_rows_bytes(trim_emb_region(t).f, t.config.dim, t.config.vocab_size)
}

//! the bytes the image's `embq` / `embs` sections take in a trimmed lane: the table in device layout, 0 for a tied table
[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def trim_emb_plane_bytes(t : Model) : tuple<q : int64; s : int64> {
    return (q = 0l, s = 0l) if (trim_emb_tied(t))
    return trim_emb_dev_bytes(t)
}

//! A tied table's `embq` / `embs` pointed at the classifier's entry in the mapped `vkblob` - the plane pair the device gathers
//! the table off, viewed, not copied; "" where it took or the model has no such table, else why the lane cannot serve it
[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def trim_emb_alias_cls(var t : Model) : string {
    return "" if (!t.planes_trimmed || !trim_emb_tied(t) || !empty(t.embq))
    let want = trim_emb_dev_bytes(t)
    let f = int(cls_fmt_of(t))
    let at = vk_bake_find(t, f, t.wcls_off, t.config.dim, t.config.vocab_size)
    if (at >= 0l) {
        let e = t.vkplan[int(at)]
        if (e.wq_bytes != want.q || e.ws_bytes != want.s || e.wq_off + e.wq_bytes > long_length(t.vkblob) || e.ws_off + e.ws_bytes > long_length(t.vkblob)) {
            return "the tied classifier's baked entry ({e.wq_bytes} + {e.ws_bytes} bytes at {e.wq_off} / {e.ws_off}) is not the table in device layout ({want.q} + {want.s} bytes) inside the device twin"
        }
        unsafe {
            _builtin_make_temp_array_i64(t.embq, addr<void?>(t.vkblob[e.wq_off]), e.wq_bytes)
            _builtin_make_temp_array_i64(t.embs, addr<void?>(t.vkblob[e.ws_off]), e.ws_bytes)
        }
        return ""
    }
    return "the baked plan carries no classifier entry for the tied token table (fmt {cls_fmt_of(t)} at {t.wcls_off}, {t.config.dim}x{t.config.vocab_size})"
}

//! `t` left with no planar weight family - the planes `trim_plane_dropped` names - and flagged so: what a trimmed lane and
//! a gguf streamed live onto the device both hold on the host is the rest
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#host-holds-what-it-reads")]
def trim_drop_planes(var t : Model) {
    t.planes_trimmed = true
    delete t.qblob
    delete t.qscales
    delete t.qscales16
    delete t.wblob
    for (f in type<KqFmt>) {
        kq_plane_pair(t, f) $(var q : array<uint8>; var s : array<uint8>) {
            delete q
            delete s
        }
    }
}

//! the section names of `f`'s plane pair (`kq_plane_pair`); "" for a format that keeps none
def kq_plane_pair_names(f : KqFmt) : tuple<q : string; s : string> {
    if (kq_sb(f)) return (q = kq_plane_name(f, "q"), s = kq_plane_name(f, "s"))
    if (f == KqFmt.q51) return (q = "q51q", s = "q51s")
    if (f == KqFmt.iq4nl32) return (q = "iq4nl32q", s = "iq4nl32s")
    if (f == KqFmt.q4032) return (q = "q4032q", s = "q4032s")
    if (f == KqFmt.q5032) return (q = "q5032q", s = "q5032s")
    if (f == KqFmt.mx4) return (q = "mxq", s = "mxs")
    if (kq_mlx_affine(f) || kq_grouped_b32(f)) return (q = "{f}q", s = "{f}s")
    return (q = "", s = "")
}

// ===== GPU MoE tier upload (post-prepare, loader-agnostic) =====



// Gather one stack through its format's reader (q8 planes or native kq planes) and hand it to
// the tier's upload hook with the format tag.
var private g_vk_gather_stream = false   //! the gather in flight feeds a streamed stack: the slice replay hands it the lane's file source

def private moe_gpu_gather_upload(t : Model; f : KqFmt; woff : int64; n, rows, slice_rows : int64;
                                  var wq : array<uint8>; var ws : array<uint8>;
                                  stream : bool = false) : bool {
    g_vk_gather_stream = stream
    moe_gpu_gather(t, f, woff, n, rows, slice_rows, wq, ws)
    g_vk_gather_stream = false
    let ok = moe_gpu_upload_stack(wq, ws, woff, n, rows, int(f), stream)
    if (ok) {
        vk_bake_collect(int(f), woff, n, rows, wq, ws)
    }
    return ok
}

//! `n` floats of the model's f32 blob from `off`, as a fresh array
def private fblob_rows(t : Model; off, n : int64) : array<float> {
    var rows : array<float>
    rows |> reserve_resize(n)
    copy_floats(t.fblob, off, rows, 0l, n)
    return <- rows
}

//! one plane of a gather-upload group: `rows` rows of `n`, gathered `slice_rows` rows a slice
struct private PlaneUp {
    f : KqFmt
    woff : int64
    n : int64
    rows : int64
    slice_rows : int64
}

def private plane_up(f : KqFmt; woff, n, rows : int64; slice_rows : int64 = -1l) : PlaneUp =>
    PlaneUp(f = f, woff = woff, n = n, rows = rows, slice_rows = slice_rows < 0l ? rows : slice_rows)

//! layer l's routed expert stacks as one gather-upload group, gate, up and down, each sliced an expert at a time
def private resident_expert_ups(t : Model; l : int64) : array<PlaneUp> {
    var ups : array<PlaneUp>
    ups |> reserve(3)
    for (k in [1, 3, 2]) {
        let p = resident_expert_plane(t, l, k)
        ups |> push(plane_up(p.f, p.off, p.n, t.config.n_expert * p.rows, p.rows))
    }
    return <- ups
}

//! Gathers and uploads `ups` as one group: a refused plane drops the planes the group placed back out (a dangling plane of a partial group hijacks the tier's residency check) and answers false
def private gather_upload_group(t : Model; ups : array<PlaneUp>;
                                var wq : array<uint8>; var ws : array<uint8>; stream : bool = false) : bool {
    var got = 0
    for (u in ups) {
        if (!moe_gpu_gather_upload(t, u.f, u.woff, u.n, u.rows, u.slice_rows, wq, ws, stream)) {
            if (got > 0) {
                moe_gpu_drop_stacks(got, stream)
            }
            return false
        }
        got++
    }
    return true
}

//! the token-table gather is wanted on this model: the table's home off the host, and the tier's seat for the model's rows - the
//! ids seat, or on a hyper-connection model the N-row command's own (its window reads the pre-step's rows, never token ids)
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def private resident_emb_gather_want(c : Config) : bool
    => resident_gpu_embed() && (c.hyper_conn ? rdec_hc_emb_gather_installed() : rdec_prefill_ids_installed())

//! `resident_emb_gather_want` for a plan with `host_layers` routed layers' experts on the host: a hyper-connection model's
//! table has one reader, its N-row command, which has no form there
def resident_emb_plan_want(c : Config; host_layers : int64) : bool
    => resident_emb_gather_want(c) && !(c.hyper_conn && host_layers > 0l)

var private g_rdec_emb_pin = -1   //! `set_gpu_resident_embed`: -1 the environment's knob, else the pin

//! pins the device gather of the token tables for the next loads (`DASLLAMA_VK_GPU_EMBED`): 0 the host embeds, 1 the device gathers,
//! -1 the environment's; `gpu_resident_embed_pin` reads the pin for the caller to put back
def set_gpu_resident_embed(pin : int) {
    g_rdec_emb_pin = pin
}

def gpu_resident_embed_pin : int => g_rdec_emb_pin

//! Whether the armed driver gathers the token rows on the device off the table's own plane (false under the host-embed pin, or where the plane did not fit)
def gpu_resident_embed_gathers() : bool => g_rdec_active && g_rdec_emb_gpu

//! Whether the armed driver's N-row command gathers a hyper-connection model's rows on the device (a cell's witness)
def gpu_resident_hc_rows_gather() : bool => g_rdec_active && g_rdec_hc_rows_gather

//! `body` under the token-table gather pin `pin` (`set_gpu_resident_embed`), the pin put back as it was found - `body` may move the
//! pin itself
def with_gpu_resident_embed(pin : int; body : block<void>) {
    let found = g_rdec_emb_pin
    set_gpu_resident_embed(pin)
    invoke(body)
    set_gpu_resident_embed(found)
}

//! the token table's home: the word a caller named (`set_token_table_`), else `auto` under the pin or the knob and `host` with either off
def private resident_token_home : int64
    => token_table_home(pin_over_env(g_rdec_emb_pin, g_env_vulkan.vk_gpu_embed) ? TOKEN_TABLE_AUTO : TOKEN_TABLE_HOST)

def private resident_gpu_embed : bool => resident_token_home() != TOKEN_TABLE_HOST

//! an untied token table's own plane the gather places: its q8 copy or its K-quant plane, in its format at its offset; `on` false
//! where the table is tied (the classifier's plane serves the gather), has no such plane (an fp32 table: the host embeds), its
//! format has no gather, or the walk is a trimmed lane's mint, which bakes no entry for it
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def private resident_emb_plane(t : Model) : tuple<on : bool; f : KqFmt; off : int64> {
    let none = (on = false, f = KqFmt.q8, off = -1l)
    return none if (t.config.shared_weights || (t.planes_trimmed && g_vk_bake == VkBakeMode.collect))
    if (t.emb_q8) return (on = true, f = KqFmt.q8, off = t.emb_q8_off)
    return (emb_kq(t) && resident_plane_ok(t.emb_fmt)) ? (on = true, f = t.emb_fmt, off = t.emb_kq_off) : none
}

//! What a whole-model resident load would cost on the device. The resident driver is all-or-nothing
//! by construction — a half-resident whole-stack driver cannot run at all — so this is the decision,
//! and it is computed from Model metadata BEFORE a single byte uploads.
struct ResidentPlan {
    weight_bytes : int64
    kv_bytes : int64
    kv_ring_bytes : int64   //!< the part of `kv_bytes` the sliding layers' rings hold, whatever the context
    scratch_bytes : int64   //!< the driver's own device scratch (prefill window + decode smalls), and `drafter_bytes`
    drafter_bytes : int64   //!< the part of `scratch_bytes` set aside for the block drafter a speculation ask sized: its planes, a pass's rows and every region's ring at the context
    headroom_bytes : int64  //!< desktop slack the auto arm leaves unfilled (0 when VRAM is pinned, or when the OS budget answers)
    budget_bytes : int64
    usable_bytes : int64    //!< what the plan may fill: the budget minus the headroom, capped by the room the OS reports when it answers and no pin overrides
    others_bytes : int64    //!< dedicated video memory every other process holds, when the OS answers (0 otherwise) - named in a decline
    emb_bytes : int64       //!< an untied token table's own plane the gather would place (`resident_emb_plane`) - counted only when it rides the headroom left after weights + KV (0 = a tied table's classifier plane serves, or the CPU embed)
    ple_tbl_bytes : int64   //!< the per-layer-embedding token table (gemma-4 E-series, in its own tag: q8, a superblock or a per-32 format) the window chain would gather on device - counted the same way, after the token table (0 = the host gathers)
    host_layers : int64     //!< the routed layers whose experts serve on the host - the first this many in layer order (every one or none on a hyper-connection model)
    hot_slots : int64       //!< the hot expert pool's slots a routed layer, where the routed experts serve on the host (0 = no pool)
    hot_bytes : int64       //!< ... and the pool's bytes over every routed layer
    window_ring_over : int64    //!< the part of `window_ring_bytes` the ring cannot lend beside one layer's experts a ring (`rdec_ring_lend`): 0 = the window rides whole
    window_ring_bytes : int64   //!< the prefill window's planes that ride the cache ring in place of room of their own (0 = none): left out of `scratch_bytes`, so the pool's room - the ring's - holds them
    fits : bool
    memory : bool         //!< the decline is the card's room at the session's context, not a feature the driver lacks
    reason : string       //!< "" when it fits; otherwise why, with a remedy where one exists
}

let private RDEC_VRAM_HEADROOM = 2_147_483_648l    // auto-arm slack past the tier's desktop reserve:
                                                   // filling weights + KV to the cap brim measured a
                                                   // 12x WDDM-demotion collapse on a live desktop
let private RDEC_VRAM_HEADROOM_PCT = 27l
let private RDEC_OS_RESERVE = 1_073_741_824l
let private RDEC_OS_RESERVE_COUNTED = 536_870_912l   //! the reserve on a home that answers its own scratch (`rdec_home_counted`): what is left to cover is the other processes' growth and the driver's own, not planes the plan missed
let private RDEC_MISC_BYTES = 67_108_864l          // decode smalls + batch act planes + metas
let RDEC_HOT_CHAIN_BYTES = 335_544_320l    //! the batch arm's cm2 chain the hot expert pool's windows ride: its activation, hidden, output and combine planes

//! Layer `l` routes through expert stacks: past the dense lead, with its expert planes present.
def layer_is_moe(t : Model; l : int64) : bool => (t.config.n_expert > 0l && l >= t.config.n_layer_dense_lead
    && l < long_length(t.we1_offs) && t.we1_offs[l] >= 0l && t.we3_offs[l] >= 0l && t.we2_offs[l] >= 0l)

//! The width of layer `l`'s dense FFN triple on the resident driver: the shared expert's on an
//! MoE layer (0 = the layer has none; gemma-4's parallel dense shared expert is the layer's own FFN
//! triple at the FFN width), the layer's FFN width otherwise.
def resident_dense_width(t : Model; l : int64) : int64 => (layer_is_moe(t, l) && !t.config.moe_dense_shexp) ? t.config.n_ff_shexp : layer_hidden(t, l)

//! The dense planes' width the driver sizes at: the dense triple's, or the expert width where no
//! layer carries a dense triple (nothing dispatches the dense planes then; they only exist).
def private resident_hidden(t : Model) : int64 {
    var w = 0l
    for (l in range64(t.config.n_layers)) {   //! a model's dense width differs by layer (gemma-4 E2B: 6144 below layer 15, 12288 above)
        w = max(w, resident_dense_width(t, l))
    }
    return w > 0l ? w : t.config.n_ff_exp
}

//! layer l's routed expert stack of `kind` (1 gate, 3 up, 2 down): its format, its offset, and one expert's row length and rows
def private resident_expert_plane(t : Model; l : int64; kind : int) : tuple<f : KqFmt; off : int64; n : int64; rows : int64> {
    let c = t.config
    if (kind == 1) return (f = expert_fmt(t, t.we1_fmt, l), off = t.we1_offs[l], n = c.dim, rows = c.n_ff_exp)
    if (kind == 3) return (f = expert_fmt(t, t.we3_fmt, l), off = t.we3_offs[l], n = c.dim, rows = c.n_ff_exp)
    return (f = expert_fmt(t, t.we2_fmt, l), off = t.we2_offs[l], n = c.n_ff_exp, rows = c.dim)
}

//! the gate, up and down formats of layer l's routed experts, as the seats take them
def private resident_expert_fmts(t : Model; l : int64) : tuple<f1 : int; f3 : int; f2 : int> =>
    (f1 = int(expert_fmt(t, t.we1_fmt, l)), f3 = int(expert_fmt(t, t.we3_fmt, l)), f2 = int(expert_fmt(t, t.we2_fmt, l)))

//! what the upload registers a planned plane as; `ResidentPlane.l` names its layer, mixer site or the NextN head (n_layers)
enum ResidentRole {
    ffn_gate
    ffn_up
    ffn_down
    dn_qkv
    dn_z
    dn_out
    dn_beta
    dn_alpha
    q
    k
    v
    o
    exp_gate
    exp_up
    exp_down
    ple_gate
    ple_proj
    ple_table
    emb_table
    cls
    hc_down
    hc_up
    hc_head_down
    hc_head_up
    ngram_key
    ngram_val
    eh_proj
}

//! one plane the residency plan counts and the upload places, in placement order: a row length, a row count (an expert
//! stack's every expert), a format, its element offset, the gather's per-expert rows (-1 = whole), its role and its layer
struct ResidentPlane {
    n : int64
    rows : int64
    f : KqFmt
    off : int64
    slice_rows : int64 = -1l
    role : ResidentRole
    l : int64 = -1l
}

//! an FFN triple's planes: gate and up at `hid` rows of `dim`, down at `dim` rows of `hid`, at offsets `o1` / `o3` / `o2`
def private push_ffn_planes(var planes : array<ResidentPlane>; l, dim, hid : int64; f1, f3, f2 : KqFmt; o1, o3, o2 : int64) {
    planes |> push(ResidentPlane(n = dim, rows = hid, f = f1, off = o1, role = ResidentRole.ffn_gate, l = l))
    planes |> push(ResidentPlane(n = dim, rows = hid, f = f3, off = o3, role = ResidentRole.ffn_up, l = l))
    planes |> push(ResidentPlane(n = hid, rows = dim, f = f2, off = o2, role = ResidentRole.ffn_down, l = l))
}

//! Whether a load of `t` keeps its recurrent state as halves on the armed home
[arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#dn-discrete-kernels")]
def resident_dn_state_f16(t : Model) : bool => dn_state_f16_for(t, rdec_dn_state_f16_served())

//! the deltanet geometry of the driver's recurrent layers; the zero record on a model with none
def private rdec_dn_geom(t : Model) : RdecDnGeom {
    let c = t.config
    for (l in range64(c.n_layers)) {
        if (layer_is_recurrent(c, l)) {
            return RdecDnGeom(cd = dn_conv_dim(c), kd = dn_key_dim(c), di = c.ssm_d_inner, nvh = c.ssm_dt_rank,
                              nkh = c.ssm_n_group, ds = c.ssm_d_state, dconv = c.ssm_d_conv, ba_f32 = t.dn_ba_f32, zsig = c.dn_z_sigmoid,
                              state_f16 = resident_dn_state_f16(t))
        }
    }
    return RdecDnGeom()
}

//! the NextN head's planes in placement order - eh_proj, q, k, v, o, gate, up, down, then a routed head's expert stacks where
//! `experts` puts them on the device - at layer n_layers
def private push_head_planes(t : Model; var planes : array<ResidentPlane>; experts : bool) {
    let c = t.config
    let l = c.n_layers
    let dim = c.dim
    let lf = resident_head_fmts(t)
    let qd = layer_qd(c, l)
    let kvd = layer_kv_dim(c, l)
    planes |> push(ResidentPlane(n = 2l * dim, rows = dim, f = t.mtp_ehproj_fmt, off = t.mtp_ehproj_off, role = ResidentRole.eh_proj, l = l))
    planes |> push(ResidentPlane(n = dim, rows = c.q_gated ? 2l * qd : qd, f = lf.fq, off = t.wq_offs[l], role = ResidentRole.q, l = l))
    planes |> push(ResidentPlane(n = dim, rows = kvd, f = lf.fk, off = t.wk_offs[l], role = ResidentRole.k, l = l))
    planes |> push(ResidentPlane(n = dim, rows = kvd, f = lf.fv, off = t.wv_offs[l], role = ResidentRole.v, l = l))
    planes |> push(ResidentPlane(n = qd, rows = dim, f = lf.fo, off = t.wo_offs[l], role = ResidentRole.o, l = l))
    push_ffn_planes(planes, l, dim, resident_dense_width(t, l), lf.f1, lf.f3, lf.f2,
        resident_head_ffn_plane(t, 1), resident_head_ffn_plane(t, 3), resident_head_ffn_plane(t, 2))
    if (experts) {
        push_expert_planes(t, planes, l)
    }
}

//! layer l's routed expert stacks - gate, up, down - each over every expert, sliced an expert a gather
def private push_expert_planes(t : Model; var planes : array<ResidentPlane>; l : int64) {
    planes |> reserve(length(planes) + 3)
    for (k, role in [1, 3, 2], [ResidentRole.exp_gate, ResidentRole.exp_up, ResidentRole.exp_down]) {
        let p = resident_expert_plane(t, l, k)
        planes |> push(ResidentPlane(n = p.n, rows = t.config.n_expert * p.rows, f = p.f, off = p.off, slice_rows = p.rows, role = role, l = l))
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def private resident_head_ffn_plane(t : Model; kind : int) : int64 {
    let l = t.config.n_layers
    if (layer_is_moe(t, l)) return shexp_plane(t, l, kind).off
    return kind == 1 ? t.w1_offs[l] : (kind == 3 ? t.w3_offs[l] : t.w2_offs[l])
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def private resident_head_fmts(t : Model) : tuple<fq : KqFmt; fk : KqFmt; fv : KqFmt; fo : KqFmt; f1 : KqFmt; f3 : KqFmt; f2 : KqFmt> {
    let l = t.config.n_layers
    var lf = resident_layer_fmts(t, l)
    if (layer_is_moe(t, l)) {
        lf.f1 = shexp_plane(t, l, 1).f
        lf.f3 = shexp_plane(t, l, 3).f
        lf.f2 = shexp_plane(t, l, 2).f
    }
    return lf
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]
def private resident_head_decline(t : Model) : string {
    let c = t.config
    let l = c.n_layers
    if (c.n_layer_nextn != 1l) return "{c.n_layer_nextn} NextN heads (the draft command serves one)"
    if (mtp_carry_pre(c)) return "the head reads the trunk's hidden before the final norm (the draft command hands it the normed row)"
    if (!rdec_draft_installed()) return "the tier installed no draft seat"
    if (!rdec_carry_installed()) return "the tier installed no carry landing (the draft's hidden rides it)"
    if (t.mtp_ehproj_off < 0l) return "no eh_proj plane"
    if (!resident_plane_ok_at(t.mtp_ehproj_fmt, 2l * c.dim)) return "the eh_proj plane's format {t.mtp_ehproj_fmt} has no resident GEMV at width {2l * c.dim}"
    let why = resident_layer_decline(t, l)
    if (!empty(why)) return why
    if (t.kv_src[l] != l || resident_v_from_k(c, l)) return "it reads another layer's K/V or takes V off its k row"
    var feats = ""
    name_list_add(feats, c.attn_qkv_bias, "the q/k/v projection bias")
    name_list_add(feats, c.attn_out_bias, "the attention output bias")
    name_list_add(feats, c.pre_post_norm, "the post-attention and post-FFN norms")
    name_list_add(feats, has_ple(c), "per-layer embeddings")
    name_list_add(feats, c.attn_sinks, "attention sinks")
    name_list_add(feats, c.layer_out_scale, "a per-layer output scale")
    name_list_add(feats, c.v_norm, "the v-norm")
    if (!empty(feats)) return "the draft command has no step for: {feats}"
    let lf = resident_head_fmts(t)
    for (f in [lf.fq, lf.fk, lf.fv, lf.fo, lf.f1, lf.f3, lf.f2]) {
        if (!resident_plane_ok(f)) return "a plane in format {f} the resident GEMVs do not serve"
    }
    let cq = rdec_quant_class(lf.fq)
    if (cq != rdec_quant_class(lf.fk) || cq != rdec_quant_class(lf.fv) || rdec_quant_class(lf.f1) != rdec_quant_class(lf.f3)) return "its planes mix activation-quant forms"
    let m = resident_attn_maxima(c)
    if (layer_head_size(c, l) != m.hs || layer_kv_dim(c, l) > m.kvd) return "its head size {layer_head_size(c, l)} or kv width {layer_kv_dim(c, l)} is off the trunk's {m.hs} / {m.kvd}"
    if (resident_dense_width(t, l) > resident_hidden(t)) return "its FFN width {resident_dense_width(t, l)} is past the trunk's {resident_hidden(t)}"
    return ""
}

//! a NextN head the device does not serve, for `why`: the refusal names the load that takes the trunk alone
def head_off_refusal(why : string) : string => "the NextN draft head stays off the device ({why}): load it with speculation off ({NEXTN_OFF_ASK})"

def private resident_head_on(t : Model) : bool => t.config.n_layer_nextn > 0l && empty(resident_head_decline(t))

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def private resident_head_routed(t : Model) : bool => layer_is_moe(t, t.config.n_layers) && resident_head_on(t)

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def private resident_routed_layers(t : Model) : int64 => t.config.n_layers + (resident_head_routed(t) ? 1l : 0l)

[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def private rdec_verify_rows_want(t : Model) : int64 {
    return 0l if (!rdec_verify_installed())
    return verify_rows_planned(rdec_spec_plan(), resident_head_on(t), t.config.n_layer_nextn == 0l && rdec_verify_plain(), mtp_depth_nextn_discrete() + 1l)
}

//! The verify rows a load prepares under the speculation asked: none under `RdecSpec.none`; with the model's head homed
//! (`head`) the round's widest for a block drafter, else the head's depth plus one (`depth_rows`); on a headless trunk the
//! widest where the home steps a block drafter's rows with no head row (`plain`), unless the ask is the head's alone
def verify_rows_planned(spec : RdecSpec; head, plain : bool; depth_rows : int64) : int64 {
    return 0l if (spec == RdecSpec.none)
    return (spec == RdecSpec.drafter ? MTP_MAX_ROWS : depth_rows) if (head)
    return (spec != RdecSpec.nextn && plain) ? MTP_MAX_ROWS : 0l
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private resident_hc_routed(c : Config) : bool => c.hyper_conn && c.n_expert > 0l && rdec_hc_installed()

//! mixer `site`'s pair at offsets `down_off` [lr x hc_dim] and `up_off` [hc_dim x lr] in its tags, under the roles `down` / `up`
//! at `l`
def private push_hc_mixer_planes(t : Model; var planes : array<ResidentPlane>; down_off, up_off, site : int64; down, up : ResidentRole; l : int64) {
    let c = t.config
    let f = hc_site_fmts(t, site)
    planes |> push(ResidentPlane(n = hc_dim(c), rows = c.hc_low_rank, f = f.down, off = down_off, role = down, l = l))
    planes |> push(ResidentPlane(n = c.hc_low_rank, rows = hc_dim(c), f = f.up, off = up_off, role = up, l = l))
}

//! the hyper-connection planes after the classifier: every mixer site's pair (the NextN head's two sites where `head` rides),
//! the head mixer's, the NextN head's own head mixer's, then the n-gram side input's key [hc_dim x ind] and value [dim x ind]
def private push_hc_planes(t : Model; var planes : array<ResidentPlane>; head : bool) {
    let c = t.config
    for (site in range64(2l * (c.n_layers + (head ? 1l : 0l)))) {
        push_hc_mixer_planes(t, planes, t.hc_down_offs[site], t.hc_up_offs[site], site, ResidentRole.hc_down, ResidentRole.hc_up, site)
    }
    push_hc_mixer_planes(t, planes, t.hc_head_down_off, t.hc_head_up_off, hc_head_site(c), ResidentRole.hc_head_down, ResidentRole.hc_head_up, -1l)
    if (head) {
        push_hc_mixer_planes(t, planes, t.mtp_hc_head_down_off, t.mtp_hc_head_up_off, hc_head_site(c) + 1l, ResidentRole.hc_head_down, ResidentRole.hc_head_up, c.n_layers)
    }
    if (has_ple_ngram(c)) {
        let pf = ple_kv_fmts(t)
        planes |> push(ResidentPlane(n = ple_in_dim(c), rows = hc_dim(c), f = pf.key, off = t.ple_key_off, role = ResidentRole.ngram_key))
        planes |> push(ResidentPlane(n = ple_in_dim(c), rows = c.dim, f = pf.val, off = t.ple_val_off, role = ResidentRole.ngram_val))
    }
}

//! layer `l`'s planes in placement order: its dense or shared-expert FFN triple, its recurrent five or attention quad (a
//! shared-KV layer's q and o, a V-from-K layer's q, k and o), its expert stacks where they ride the device, its per-layer-embedding pair
def private push_layer_planes(t : Model; var planes : array<ResidentPlane>; l : int64; dng : RdecDnGeom; experts : bool) {
    let c = t.config
    let dim = c.dim
    let lf = resident_layer_fmts(t, l)
    let moe = layer_is_moe(t, l)
    if (!moe || c.moe_dense_shexp) {
        push_ffn_planes(planes, l, dim, resident_dense_width(t, l), lf.f1, lf.f3, lf.f2, t.w1_offs[l], t.w3_offs[l], t.w2_offs[l])
    } elif (c.n_ff_shexp > 0l) {
        let p1 = shexp_plane(t, l, 1)
        let p3 = shexp_plane(t, l, 3)
        let p2 = shexp_plane(t, l, 2)
        push_ffn_planes(planes, l, dim, c.n_ff_shexp, p1.f, p3.f, p2.f, p1.off, p3.off, p2.off)
    }
    let recurrent = layer_is_recurrent(c, l)
    if (recurrent) {
        planes |> push(ResidentPlane(n = dim, rows = dng.cd, f = fmt_at(t.dnqkv_fmt, l), off = t.dnqkv_offs[l], role = ResidentRole.dn_qkv, l = l))
        planes |> push(ResidentPlane(n = dim, rows = dng.di, f = fmt_at(t.dngate_fmt, l), off = t.dngate_offs[l], role = ResidentRole.dn_z, l = l))
        planes |> push(ResidentPlane(n = dng.di, rows = dim, f = fmt_at(t.dnout_fmt, l), off = t.dnout_offs[l], role = ResidentRole.dn_out, l = l))
        if (!dng.ba_f32) {
            planes |> push(ResidentPlane(n = dim, rows = dng.nvh, f = fmt_at(t.dnbeta_fmt, l), off = t.dnbeta_offs[l], role = ResidentRole.dn_beta, l = l))
            planes |> push(ResidentPlane(n = dim, rows = dng.nvh, f = fmt_at(t.dnalpha_fmt, l), off = t.dnalpha_offs[l], role = ResidentRole.dn_alpha, l = l))
        }
    } else {
        let qd_l = layer_qd(c, l)
        let kvd_l = layer_kv_dim(c, l)
        planes |> push(ResidentPlane(n = dim, rows = c.q_gated ? 2l * qd_l : qd_l, f = lf.fq, off = t.wq_offs[l], role = ResidentRole.q, l = l))
        if (t.kv_src[l] == l) {
            planes |> push(ResidentPlane(n = dim, rows = kvd_l, f = lf.fk, off = t.wk_offs[l], role = ResidentRole.k, l = l))
            if (!resident_v_from_k(c, l)) {
                planes |> push(ResidentPlane(n = dim, rows = kvd_l, f = lf.fv, off = t.wv_offs[l], role = ResidentRole.v, l = l))
            }
        }
        planes |> push(ResidentPlane(n = qd_l, rows = dim, f = lf.fo, off = t.wo_offs[l], role = ResidentRole.o, l = l))
    }
    if (moe && experts) {
        push_expert_planes(t, planes, l)
    }
    if (has_ple(c) && !recurrent) {   //! a kind that ships F32 rides its own f32 rows, no arena plane (`resident_ple_f32_rows`)
        let ple = c.n_embd_per_layer
        let pg = ple_plane(t, l, false)
        let pp = ple_plane(t, l, true)
        if (!pg.f32) {
            planes |> push(ResidentPlane(n = dim, rows = ple, f = pg.f, off = pg.off, role = ResidentRole.ple_gate, l = l))
        }
        if (!pp.f32) {
            planes |> push(ResidentPlane(n = ple, rows = dim, f = pp.f, off = pp.off, role = ResidentRole.ple_proj, l = l))
        }
    }
}

//! every layer's per-layer-embedding gate (or with `proj`, projection) rows in the file's f32, in layer order, where the kind
//! ships F32; empty where it rides the arena
def private resident_ple_f32_rows(t : Model; proj : bool) : array<float> {
    let c = t.config
    var @exact_size rows : array<float>
    if (!has_ple(c) || !(proj ? t.ple_proj_f32 : t.ple_gate_f32)) {
        return <- rows
    }
    let per = c.dim * c.n_embd_per_layer
    rows |> reserve_resize(c.n_layers * per)
    for (l in range64(c.n_layers)) {
        copy_floats(t.fblob, ple_plane(t, l, proj).off, rows, l * per, per)
    }
    return <- rows
}

//! the device bytes of the per-layer-embedding kinds that ship F32 (`resident_ple_f32_rows`), no arena block
def private resident_ple_f32_bytes(t : Model) : int64 {
    let c = t.config
    let kinds = (t.ple_gate_f32 ? 1l : 0l) + (t.ple_proj_f32 ? 1l : 0l)
    return has_ple(c) ? kinds * c.n_layers * c.dim * c.n_embd_per_layer * 4l : 0l
}

//! the whole model's weight planes in the order the upload places them (`resident_upload` walks this list): the PLE token
//! table, an untied token table's own plane, every layer's planes, the classifier (none for `no_output_layer`), the
//! hyper-connection planes, the NextN head (a routed head's expert stacks where they ride the device)
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def private resident_planes(t : Model; dng : RdecDnGeom; ple_tbl, emb_tbl : bool; host_layers : int64) : array<ResidentPlane> {
    let c = t.config
    var planes : array<ResidentPlane>
    planes |> reserve(c.n_layers * 13l + 20l)
    if (ple_tbl) {
        planes |> push(ResidentPlane(n = c.n_layers * c.n_embd_per_layer, rows = c.vocab_size, f = t.ple_emb_fmt, off = t.ple_emb_off, role = ResidentRole.ple_table))
    }
    if (emb_tbl) {
        let emb = resident_emb_plane(t)
        planes |> push(ResidentPlane(n = c.dim, rows = c.vocab_size, f = emb.f, off = emb.off, role = ResidentRole.emb_table))
    }
    var routed_idx = 0l
    for (l in range64(c.n_layers)) {
        push_layer_planes(t, planes, l, dng, routed_idx >= host_layers)
        routed_idx += layer_is_moe(t, l) ? 1l : 0l
    }
    if (!no_output_layer(t)) {
        planes |> push(ResidentPlane(n = c.dim, rows = c.vocab_size, f = cls_fmt_of(t), off = t.wcls_off, role = ResidentRole.cls))
    }
    let head = resident_head_on(t)
    if (c.hyper_conn) {
        push_hc_planes(t, planes, head)
    }
    if (head) {
        push_head_planes(t, planes, resident_head_routed(t) && routed_idx >= host_layers)
    }
    return <- planes
}

//! the walk's next plane, which the upload places as `role` of `l` - a plan and a walk that disagree are an engine bug
def private take_plane(planes : array<ResidentPlane>; var cur : int&; role : ResidentRole; l : int64 = -1l) : ResidentPlane {
    if (cur >= length(planes) || planes[cur].role != role || planes[cur].l != l) {
        let at = cur < length(planes) ? "the plan's {planes[cur].role} of {planes[cur].l}" : "the plan's end"
        panic("dasLLAMA resident driver: the upload walk places the {role} of {l} at {at} - the plan list and the walk disagree (engine bug)")
    }
    cur++
    return planes[cur - 1]
}

//! the walk's next plane placed in its format's arena as `role` of `l`; the block index, -1 where the arena refused it
def private place_plane(t : Model; planes : array<ResidentPlane>; var cur : int&; role : ResidentRole; l : int64) : int64 {
    let pl = take_plane(planes, cur, role, l)
    return resident_place(t, pl.f, pl.off, pl.n, pl.rows, pl.slice_rows)
}

//! the recurrent layers' beta / alpha rows on the f32 arm: the model's f32 rows on the device beside the planes
//! (`vk_rdec_upload_dn_ba`), no arena block
def private resident_dn_ba_f32_bytes(t : Model) : int64 {
    let c = t.config
    return t.dn_ba_f32 ? recurrent_layer_count(c) * 2l * c.ssm_dt_rank * c.dim * 4l : 0l
}

//! the router plane as halves: every MoE layer's rows, its gate row where the shared expert is gated
def private resident_router_bytes(c : Config; n_moe : int64) : int64 => n_moe * router_plane_rows(c) * c.dim * 2l

// the driver's device allocations past weights + KV — the prefill window buffers dominate.
// An estimate, deliberately a touch high; the flat term carries the decode/batch smalls.
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def private rdec_scratch_bytes(t : Model; seq_cap : int64) : int64 {
    let sp = rdec_scratch_parts(t, seq_cap)
    return sp.window + sp.hc + sp.moe + sp.rows_planes + RDEC_MISC_BYTES + sp.rollback + sp.dn_snaps + sp.chain_snaps + sp.home
}

//! the batch arm's pool chain where the home makes one (`set_rdec_home_scratch_fn`), no bytes where its pool rides another plane
def private rdec_hot_chain_bytes : int64 => rdec_hot_chain_on() ? RDEC_HOT_CHAIN_BYTES : 0l

//! `rdec_scratch_bytes` by what holds it: the prefill window's rows (`window`, and a hyper-connection window's wide panels
//! `hc`), the window's routed chain (`moe`), the N-row command's logits and attention pieces (`rows_planes`), the verify's
//! rollback rows, the recurrent layers' snapshots and the chain's, and the home's own planes past these formulas (`home`)
struct RdecScratchParts {
    rows : int64
    window, hc, moe, rows_planes, rollback, dn_snaps, chain_snaps, home : int64
}

def private rdec_scratch_parts(t : Model; seq_cap : int64) : RdecScratchParts {
    let c = t.config
    let (qd, kvd, hs) = resident_attn_maxima(c)
    let hid = resident_hidden(t)
    let wide = max(max(c.dim, qd), hid)
    let rows = pf_window_rows()
    var moe = 0l
    if (c.n_expert > 0l) {
        let nk = rows * c.n_expert_used
        let nfe = c.n_ff_exp
        moe = ((nk + TILE_READ_SLACK) * (c.dim + nfe) * 2l + nk * (2l * nfe + c.dim) * 4l
            + rows * (c.n_expert + 1l) * 4l + nk * 12l)
    }
    let nb = rdec_home_nrow_max()
    let pieces = hs > 0l ? (qd / hs) * RDEC_ATTN_SPLIT_CAP * (hs + 2l) * 4l : 0l
    return RdecScratchParts(rows = rows,
        window = rows * (16l * c.dim + 2l * wide + 10l * qd + 12l * kvd + 8l * hid + 4l * resident_cos_elems(c) + 4l * hs),
        hc = rows * rdec_hc_row_bytes(c), moe = moe, rows_planes = (c.vocab_size * 4l + pieces) * nb,
        rollback = rdec_rollback_bytes(t), dn_snaps = rdec_dn_snap_bytes(t), chain_snaps = rdec_chain_snap_bytes(t),
        home = resident_home_bytes(t, seq_cap))
}

//! the home's own planes at a context of `seq_cap` positions (`RdecHomeScratchFn`)
def private resident_home_bytes(t : Model; seq_cap : int64) : int64 {
    let c = t.config
    let wide = max(max(c.dim, resident_attn_maxima(c).qd), resident_hidden(t))
    return rdec_home_scratch(RdecHomeScratchAsk(rows = pf_window_rows(), dim = c.dim, wide = wide, n_layers = c.n_layers,
        n_recurrent = c.recr_mask != 0ul ? recurrent_layer_count(c) : 0l, regions = g_rdec_regions_want, n_expert = c.n_expert,
        seq_cap = seq_cap, hc_n = c.hyper_conn ? c.hc_count : 0l, head = c.n_layer_nextn > 0l, qsa_slots = c.indexer_ratio > 0l ? qsa_slot_count(c) : 0l,
        qsa_hs = c.indexer_head_size, qsa_nh = c.indexer_n_head, qsa_ratio = max(c.indexer_ratio, 1l), qsa_keep = c.indexer_top_k / max(c.indexer_ratio, 1l),
        dng = c.recr_mask != 0ul ? rdec_dn_geom(t) : RdecDnGeom()))
}

//! the bytes a position of context adds to the home's own planes, between the shortest context a load arms and `seq_cap`
def private resident_home_pos_bytes(t : Model; seq_cap : int64) : int64 {
    let least = rdec_min_ctx()
    return seq_cap > least ? (resident_home_bytes(t, seq_cap) - resident_home_bytes(t, least)) / (seq_cap - least) : 0l
}

//! a hyper-connection window's wide panels a row: the residual, normed, up and host-sum panels (`pf_hc_setup`), the n-gram side
//! input's key, gated and panel rows plus its gathered row, the inject logits and the low-rank rows - a plain model has none
def private rdec_hc_row_bytes(c : Config) : int64 {
    return 0l if (!c.hyper_conn)
    let hcd = c.hc_count * c.dim
    var bytes = 22l * hcd + 4l * c.hc_low_rank + 4l * c.hc_count + 8l * c.dim
    if (c.ple_ngram) {
        bytes += 16l * hcd + 6l * c.ple_ngram_size * c.ple_heads_per_ngram * c.ple_head_dim + 4l * c.dim
    }
    return bytes
}

//! Non-private: the serving declines' tests hold its charge of a half state
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def rdec_chain_snap_bytes(t : Model) : int64 {
    let c = t.config
    return 0l if (c.recr_mask == 0ul || !rdec_chain_charged())
    let dng = rdec_dn_geom(t)
    return recurrent_layer_count(c) * dng.nvh * dng.ds * dng.ds * rdec_dn_state_elem_bytes(dng.state_f16)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def rdec_dn_snap_bytes(t : Model) : int64 {
    let c = t.config
    return 0l if (c.recr_mask == 0ul || !rdec_dn_snaps_installed())
    let dng = rdec_dn_geom(t)
    let layer_bytes = dng.nvh * dng.ds * dng.ds * rdec_dn_state_elem_bytes(dng.state_f16) + 2l * dng.cd * (dng.dconv - 1l) * 4l
    return g_rdec_regions_want * int64(rdec_dn_snaps()) * recurrent_layer_count(c) * layer_bytes
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback")]
def private rdec_rollback_bytes(t : Model) : int64 {
    let c = t.config
    let rows = rdec_verify_rows_want(t) - 1l
    return 0l if (c.recr_mask == 0ul || rows <= 0l || !rdec_rollback_installed())
    let dng = rdec_dn_geom(t)
    return rows * recurrent_layer_count(c) * (dng.nvh * dng.ds * dng.ds + 2l * dng.cd * (dng.dconv - 1l)) * 4l
}

//! The auto arm's headroom where no OS answers: the WDDM share on Windows (the demotion collapse
//! the constant's comment measures), the fixed floor elsewhere - a Linux driver refuses an
//! allocation past the card out loud instead of demoting it.
def plan_headroom(budget_bytes : int64; wddm : bool) : int64 => wddm ? max(RDEC_VRAM_HEADROOM, budget_bytes * RDEC_VRAM_HEADROOM_PCT / 100l) : RDEC_VRAM_HEADROOM

//! The room a plan may fill: the tier's cap less its headroom, capped by the OS's room when the OS
//! answers - its per-process budget less what the other processes hold on the adapter and the reserve.
//! A pinned cap takes no headroom and reads no room.
[arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-plan-room")]
def plan_room(budget_bytes : int64; pinned : bool; os : tuple<budget : int64; usage : int64; adapter_dedicated : int64; adapter_shared : int64>; carve : int64 = 0l) : tuple<headroom : int64; usable : int64; others : int64> {
    let answered = !pinned && os.budget > 0l
    let headroom = (pinned || answered) ? 0l : plan_headroom(budget_bytes, get_platform_name() == "windows")
    var usable = budget_bytes - headroom
    var others = 0l
    if (answered) {
        others = max(os.adapter_dedicated - os.usage, 0l)
        usable = min(usable, os.budget - others - (rdec_home_counted() ? RDEC_OS_RESERVE_COUNTED : RDEC_OS_RESERVE) - carve)
    }
    return (headroom = headroom, usable = usable, others = others)
}

def private fill_plan_room(var p : ResidentPlan; streams : bool = true) {
    let pinned = gpu_want_vram_mb() > 0l
    let room = plan_room(p.budget_bytes, pinned, pinned ? (budget = 0l, usage = 0l, adapter_dedicated = 0l, adapter_shared = 0l) : moe_gpu_os_memory(), streams ? moe_gpu_weight_carve_() : 0l)
    p.headroom_bytes = room.headroom
    p.usable_bytes = room.usable
    p.others_bytes = room.others
}

//! One region's context: the regions share each mirror slab's one binding, so `bctx` - the positions that binding holds, 0 = unknown - divides by their count.
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def resident_region_ctx(seq_cap, bctx, regions : int64) : int64 => bctx > 0l ? min(seq_cap, bctx / max(regions, 1l)) : seq_cap

//! a context asked whole that the binding range over the regions does not hold is a decline before any plan, never a shorter mirror
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def resident_region_ctx_declines(asked, region_ctx : int64; asked_whole : bool) : bool => asked_whole && region_ctx < asked

//! the positions one K/V mirror slab's binding holds under the device's range cap: a slab holds whole layers, so the widest
//! flat layer's row bounds every slab's context, whatever the layer count (a ring's rows are its own count); 0 = no cap known,
//! or no flat attention layer
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan"), arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def resident_binding_ctx(t : Model; dt : KVDtype; bcap : int64; regions : int64 = 1l) : int64 {
    let row_bytes = kv_row_bytes(dt, resident_widest_kv_row(t, true))
    let cap = resident_slab_cap_bytes(dt, bcap, regions)
    return (cap > 0l && row_bytes > 0l) ? cap / row_bytes : 0l
}

//! the bytes one slab's binding may hold over its `regions`: the device's range, and under a block codec the kernels' 32-bit
//! byte span - the whole side's, or a region's slice of it where the home's kernels reach the regions apart
def private resident_slab_cap_bytes(dt : KVDtype; bcap, regions : int64) : int64 {
    return bcap if (!kv_block_codec(dt))
    return min(bcap, BLOCK_CODEC_SIDE_BYTES * (moe_gpu_mirror_regions_apart() ? max(regions, 1l) : 1l))
}

//! the units one slab holds a region under the device's binding cap; 0 = no cap known
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def resident_slab_cap_units(dt : KVDtype; regions : int64) : int64 {
    let cap = resident_slab_cap_bytes(dt, moe_gpu_binding_cap(regions), regions)
    return cap > 0l ? cap / (max(regions, 1l) * kv_unit_bytes(dt)) : 0l
}

def private resident_ring_on() : bool => gpu_kv_ring_on() && rdec_can_ring_kv()

//! the widest K/V row the mirror holds: the attention layers' (a sharer's row is its donor's), and the NextN head's where the driver takes the head;
//! `flat_only` leaves out the sliding layers a ring holds
def private resident_widest_kv_row(t : Model; flat_only : bool = false) : int64 {
    let c = t.config
    return max(resident_head_on(t) ? layer_kv_dim(c, c.n_layers) : 0l, resident_attn_maxima(c, flat_only).kvd)
}

//! layer `l`'s ring rows in a mirror of `seq_cap` positions a region (`kv_ring_rows` under the window chain's rows; a sharer's
//! is its donor's); 0 = a row a position, the NextN head and a recurrent layer among them
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def resident_layer_ring(t : Model; l, seq_cap : int64) : int64 {
    let c = t.config
    return 0l if (!rdec_can_ring_kv() || l >= c.n_layers || layer_is_recurrent(c, l))
    return kv_ring_rows(c, kv_shared_layer(t, l) ? t.kv_src[l] : l, seq_cap, pf_window_rows())
}

//! the K/V mirror's slabs - contiguous layer runs under `cap_units` a region (0 = one slab), every slab at the widest slab's
//! stride, the cut the one that charges the least (`slab_limit`); indexed by layer, the NextN head last: a shared-KV layer
//! carries its donor's seat, a recurrent layer or an absent head -1
struct MirrorSlabs {
    @exact_size slab : array<int64>
    @exact_size base : array<int64>
    n_slabs : int64
    units : int64
}

//! the bytes the mirror allocates: both sides of every slab, each `regions` copies of the widest slab's stride plus the
//! tier's slack (the slabs that seat fewer rows carry the padding) - what the plan charges the card, as the prepare allocates
def resident_mirror_bytes(t : Model; seq_cap : int64; dt : KVDtype; regions : int64) : int64 {
    var inscope s <- resident_mirror_slabs(t, seq_cap, dt, resident_slab_cap_units(dt, regions), resident_head_on(t))
    return 2l * max(regions, 1l) * s.n_slabs * (s.units + kv_row_units(dt, moe_gpu_mirror_slack())) * kv_unit_bytes(dt)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def resident_mirror_slabs(t : Model; seq_cap : int64; dt : KVDtype; cap_units : int64; head : bool) : MirrorSlabs {
    let c = t.config
    var s : MirrorSlabs
    s.slab |> reserve_resize(c.n_layers + 1l)
    s.base |> reserve_resize(c.n_layers + 1l)
    var owners, units : array<int64>   // the layers that hold rows, in order, the head last, and each one's units a region
    for (l in range64(c.n_layers + 1l)) {
        s.slab[l] = -1l
        s.base[l] = -1l
        let rows = l < c.n_layers ? !layer_is_recurrent(c, l) : (head && c.n_layer_nextn > 0l)
        if (rows && !kv_shared_layer(t, l)) {
            let ring = resident_layer_ring(t, l, seq_cap)
            owners |> push(l)
            units |> push((ring > 0l ? ring : seq_cap) * kv_row_units(dt, layer_kv_dim(c, l)))
        }
    }
    let limit = slab_limit(units, cap_units)
    var slab = 0l
    var base = 0l
    for (l, u in owners, units) {
        if (base > 0l && base + u > limit) {
            slab++
            base = 0l
        }
        s.slab[l] = slab
        s.base[l] = base
        base += u
        s.units = max(s.units, base)
    }
    s.n_slabs = empty(owners) ? 0l : slab + 1l
    for (l in range64(c.n_layers)) {   // a sharer takes its donor's seat
        if (!layer_is_recurrent(c, l) && kv_shared_layer(t, l)) {
            s.slab[l] = s.slab[t.kv_src[l]]
            s.base[l] = s.base[t.kv_src[l]]
        }
    }
    delete owners
    delete units
    return <- s
}

//! the stride the partition fills slabs to: every slab allocates the widest slab's units, so over the slab counts whose
//! widest slab fits `cap_units` the cut with the least `count x widest` wins (ties to fewer slabs); the whole run with
//! no cap, and one layer's stride where no cut fits (the binding cap bounds the context before the partition)
def slab_limit(units : array<int64>; cap_units : int64) : int64 {
    var total = 0l
    var widest = 0l
    for (u in units) {
        total += u
        widest = max(widest, u)
    }
    let n = long_length(units)
    return total if (cap_units <= 0l || total <= cap_units)
    let k_min = (total + cap_units - 1l) / cap_units
    var best = widest
    var best_charge = 0l
    for (k in range64(k_min, n + 1l)) {
        let m = least_widest(units, k, widest, total)
        continue if (m > cap_units)   // the fewest slabs the total admits can still leave one slab past the cap when the widths vary
        if (best_charge == 0l || k * m < best_charge) {
            best = m
            best_charge = k * m
        }
    }
    return best
}

//! the least widest run over every cut of `units` into at most `k` contiguous runs (a binary search over the limit, each probe a greedy fill)
def private least_widest(units : array<int64>; k, lo0, hi0 : int64) : int64 {
    var lo = lo0
    var hi = hi0
    while (lo < hi) {
        let mid = (lo + hi) / 2l
        if (runs_under(units, mid) <= k) {
            hi = mid
        } else {
            lo = mid + 1l
        }
    }
    return lo
}

//! the runs a greedy fill to `limit` cuts `units` into
def private runs_under(units : array<int64>; limit : int64) : int64 {
    var runs = 1l
    var base = 0l
    for (u in units) {
        if (base > 0l && base + u > limit) {
            runs++
            base = 0l
        }
        base += u
    }
    return runs
}

//! what the plan gives one side of a block-codec mirror, whatever range the device binds: the kernels' byte span less room for every region's slack blocks
let BLOCK_CODEC_SIDE_BYTES = RDEC_CODEC_BYTE_SPAN - 67_108_864l

//! the positions a block-codec mirror's f16 shadow holds under `bcap`, the tier's binding cap (`moe_gpu_binding_cap`: the
//! device's range less the slack a plane carries past its rows) - one layer's widest rows as halves, one region's context;
//! 0 = no cap (a home that reads the mirror in place, a scalar codec, no cap known, no attention layer)
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs")]
def resident_shadow_ctx(t : Model; dt : KVDtype; bcap : int64) : int64 {
    let kvd = resident_widest_kv_row(t)
    return (rdec_kv_shadow() && kv_block_codec(dt) && bcap > 0l && kvd > 0l) ? bcap / (2l * kvd) : 0l
}

//! the attention layers' widest q row, K/V row and head; `flat_only` leaves out the sliding layers a ring holds
def private resident_attn_maxima(c : Config; flat_only : bool = false) : tuple<qd : int64; kvd : int64; hs : int64> {
    var qd = 0l
    var kvd = 0l
    var hs = 0l
    for (l in range64(c.n_layers)) {
        continue if (layer_is_recurrent(c, l) || (flat_only && resident_ring_on() && layer_is_sliding(c, l)))
        qd = max(qd, layer_qd(c, l))
        kvd = max(kvd, layer_kv_dim(c, l))
        hs = max(hs, layer_head_size(c, l))
    }
    return (qd = qd, kvd = kvd, hs = hs)
}

//! one position's K and V mirror bytes over the layers that hold rows of their own (a shared-KV layer reads its donor's), and the
//! NextN head's slot where the driver takes the head
def private resident_kv_row_bytes(t : Model; kdt, vdt : KVDtype) : tuple<krow : int64; vrow : int64> {
    let total = kv_row_total(t, resident_head_on(t))
    return (krow = kv_row_bytes(kdt, total), vrow = kv_row_bytes(vdt, total))
}

//! `hot_cap` holds the pool at the slots an earlier plan of this pick settled on; -1 = this plan sizes it
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan"), arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def resident_plan(t : Model; seq_cap : int64; kdt, vdt : KVDtype; hot_cap : int64 = HOT_SLOTS_AUTO; host_layers : int64 = -1l) : ResidentPlan {   // nolint:STYLE037 - one plan's sum: every part's bytes land on the same plan its fit verdict reads
    let c = t.config
    var p = ResidentPlan(budget_bytes = moe_gpu_weight_budget_())
    let carve_bytes = moe_gpu_weight_carve_()
    if (p.budget_bytes <= 0l && carve_bytes <= 0l) {
        p.reason = "no GPU tier armed"
        return p
    }
    if (c.n_expert > 0l && !rdec_moe_installed()) {
        p.reason = "MoE - the tier installed no MoE seats for the whole-model driver"
        return p
    }
    let (krow, vrow) = resident_kv_row_bytes(t, kdt, vdt)
    p.kv_bytes = resident_mirror_bytes(t, seq_cap, kdt, g_rdec_regions_want)
    p.kv_ring_bytes = resident_ring_bytes(t, seq_cap, kdt, g_rdec_regions_want)
    p.drafter_bytes = rdec_drafter_bytes(seq_cap)
    p.scratch_bytes = rdec_scratch_bytes(t, seq_cap) + resident_shadow_bytes(t, seq_cap, kdt) + p.drafter_bytes
    fill_plan_room(p)
    if (g_env_gpu.gpu_prof) {
        let sp = rdec_scratch_parts(t, seq_cap)
        to_log(LOG_INFO, "resident plan scratch at ctx {seq_cap}: the home's own planes {sp.home >> 20l} MB\n")
        to_log(LOG_INFO, "resident plan scratch at ctx {seq_cap}: a prefill window of {sp.rows} rows - its rows {sp.window >> 20l} MB, its hyper-connection panels {sp.hc >> 20l} MB, its routed chain {sp.moe >> 20l} MB; the N-row command's logits and pieces {sp.rows_planes >> 20l} MB, misc {RDEC_MISC_BYTES >> 20l} MB, rollback {sp.rollback >> 20l} MB, recurrent snapshots {sp.dn_snaps >> 20l} MB, chain snapshots {sp.chain_snaps >> 20l} MB, the K/V codec's shadow {resident_shadow_bytes(t, seq_cap, kdt) >> 20l} MB, the drafter {p.drafter_bytes >> 20l} MB; the card: budget {p.budget_bytes >> 20l} MB, usable {p.usable_bytes >> 20l} MB, other processes {p.others_bytes >> 20l} MB, headroom {p.headroom_bytes >> 20l} MB\n")
    }
    let n_moe = resident_moe_layers(t)
    p.host_layers = host_layers >= 0l ? min(host_layers, n_moe) : (resident_hc_routed(c) ? n_moe : 0l)
    if (p.host_layers == 0l && n_moe > 0l) {   // no layer's experts on the host: no prompt streams a stack, and the streamed slots' carve is the plan's own room
        p.budget_bytes += carve_bytes
        fill_plan_room(p, false)
    }
    if (rdec_ring_form() && n_moe > 0l && p.host_layers == n_moe) {   // every routed layer's experts on the host: decode runs no window plane, and the ring lends a prompt its tail
        let sp = rdec_scratch_parts(t, seq_cap)
        p.window_ring_bytes = sp.window + sp.hc + sp.moe
        p.scratch_bytes -= p.window_ring_bytes
    }
    var inscope planes <- resident_planes(t, rdec_dn_geom(t), false, false, p.host_layers)
    for (pl in planes) {
        p.weight_bytes += moe_gpu_plane_bytes(pl.n, pl.rows, int(pl.f))
    }
    p.weight_bytes += resident_dn_ba_f32_bytes(t)
    p.weight_bytes += resident_ple_f32_bytes(t)
    p.weight_bytes += resident_router_bytes(c, n_moe)
    let emb = resident_emb_plane(t)
    let emb_bytes = resident_emb_plan_want(c, p.host_layers) && emb.on ? moe_gpu_plane_bytes(c.dim, c.vocab_size, int(emb.f)) : 0l
    let pool = p.host_layers > 0l && rdec_hot_installed() && c.n_expert_used <= int64(RDEC_HOT_PICKS)
    let floor_kv = pool ? resident_mirror_bytes(t, resident_hot_floor_ctx(seq_cap, rdec_ctx_asked_whole()), kdt, g_rdec_regions_want) * 8l / 7l : 0l
    let slot_bytes = pool ? resident_hot_slot_bytes_host_layers(t, p.host_layers) : 0l
    let pool_room = resident_pool_ring_and_table(p, t, pool, emb_bytes, floor_kv, pool ? resident_hot_ask() : HOT_SLOTS_NONE, hot_cap, slot_bytes)
    if (pool && g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "resident plan pool fit at ctx {seq_cap}: room {pool_room >> 20l} MB, beside the mirror {(pool_room - p.kv_bytes) >> 20l}, beside the floor {(pool_room - floor_kv) >> 20l}, a slot {slot_bytes >> 20l} over {p.host_layers} host layers, asked {resident_hot_ask()} cap {hot_cap} -> {p.hot_slots} slots\n")
    }
    let total = p.weight_bytes + p.kv_bytes + p.scratch_bytes + p.hot_bytes
    let usable = p.usable_bytes
    p.weight_bytes += p.emb_bytes
    let ple_tbl_want = has_ple(c) && resident_plane_ok(t.ple_emb_fmt) && resident_gpu_embed() && rdec_prefill_ids_installed() && rdec_ple_installed()
    let ple_tbl_bytes = ple_tbl_want ? moe_gpu_plane_bytes(c.n_layers * c.n_embd_per_layer, c.vocab_size, int(t.ple_emb_fmt)) : 0l
    p.ple_tbl_bytes = total + p.emb_bytes + ple_tbl_bytes <= usable ? ple_tbl_bytes : 0l
    p.weight_bytes += p.ple_tbl_bytes
    p.fits = total <= usable
    resident_plan_trace(p, seq_cap)
    if (!p.fits) {
        p.memory = true
        // a shorter context is the remedy that actually works — weights are fixed, KV is not
        let cap_fit = (krow + vrow) > 0l ? resident_fit_ctx(p, seq_cap, resident_ctx_pos_bytes(t, kdt, seq_cap)) : 0l
        var room = ""
        if (p.others_bytes > 0l) {
            room = " - other processes hold {p.others_bytes >> 20l} MB of the card"
        } elif (p.headroom_bytes > 0l) {
            room = " - the OS reported no room, so {p.headroom_bytes >> 20l} MB stands as headroom; DASLLAMA_GPU_VRAM_MB=<MiB> pins the cap and reads no room"
        }
        p.reason = (cap_fit >= 512l
            ? "needs {total >> 20l} MB of {usable >> 20l} MB at ctx {seq_cap} - would fit at ctx {cap_fit}{room}"
            : "needs {total >> 20l} MB of {usable >> 20l} MB (weights alone {p.weight_bytes >> 20l} MB){room}")
    }
    return p
}

//! what of `window_bytes` the home's cache ring lends on this model: its first `host_layers` routed layers' expert planes as the
//! ring's lend reads them (`RdecRingLendFn`), beside a pool of `pool_bytes`
def private resident_ring_lend(t : Model; host_layers, pool_bytes, window_bytes : int64) : int64 {
    var inscope fmts : array<int>
    var inscope ns, rows : array<int64>
    let cap = clamp(host_layers, 0l, resident_routed_layers(t)) * 3l
    fmts |> reserve(cap)
    ns |> reserve(cap)
    rows |> reserve(cap)
    var routed_idx = 0l
    for (l in range64(resident_routed_layers(t))) {
        continue if (!layer_is_moe(t, l))
        routed_idx++
        break if (routed_idx > host_layers)
        for (k in [1, 3, 2]) {
            let pl = resident_expert_plane(t, l, k)
            fmts |> push(int(pl.f))
            ns |> push(pl.n)
            rows |> push(pl.rows)
        }
    }
    return rdec_ring_lend(fmts, ns, rows, t.config.n_expert, pool_bytes, window_bytes)
}

//! `resident_pool_and_table`, and where a prompt's window rides the home's cache ring beside a pool, what of the window the
//! ring cannot lend (`window_ring_over`): those planes take device room of their own, outside the plan's count
def private resident_pool_ring_and_table(var p : ResidentPlan; t : Model; pool : bool; emb_bytes, floor_kv, want, hot_cap, slot_bytes : int64) : int64 {
    let room = resident_pool_and_table(p, pool, emb_bytes, floor_kv, want, hot_cap, slot_bytes, t.config.n_expert)
    p.window_ring_over = 0l
    if (p.window_ring_bytes > 0l && p.hot_slots > 0l) {
        p.window_ring_over = max(p.window_ring_bytes - resident_ring_lend(t, p.host_layers, p.hot_bytes, p.window_ring_bytes), 0l)
    }
    if (p.window_ring_over > 0l && g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "resident plan ring lend: the ring lends {(p.window_ring_bytes - p.window_ring_over) >> 20l} of the window's {p.window_ring_bytes >> 20l} MB at {pf_window_rows()} rows\n")
    }
    return room
}

//! The pool (where `pool`) and the token table over `p`'s room: the table's bytes are set aside before the pool is sized, or the
//! pool pushes the table off the card and the host-layer walk hands the host every routed layer chasing it. Returns the pool's
//! room. Non-private: the serving declines' tests hold it
def resident_pool_and_table(var p : ResidentPlan; pool : bool; emb_bytes, floor_kv, want, hot_cap, slot_bytes, n_expert : int64) : int64 {
    let room = p.usable_bytes - p.weight_bytes - p.scratch_bytes - emb_bytes
    if (pool) {
        let ride = p.window_ring_bytes > 0l ? rdec_hot_chain_bytes() : 0l   // the chain's planes are window planes too: on the ring's tails with the rest, no room of their own
        let fit = resident_hot_fit(want, hot_cap, room - p.kv_bytes + ride, room - floor_kv + ride, slot_bytes, n_expert)
        p.hot_slots = fit.slots
        p.hot_bytes = fit.hot_bytes
        if (ride > 0l) {
            p.window_ring_bytes += fit.chain_bytes
        } else {
            p.scratch_bytes += fit.chain_bytes
        }
    }
    let total = p.weight_bytes + p.kv_bytes + p.scratch_bytes + p.hot_bytes
    p.emb_bytes = total + emb_bytes <= p.usable_bytes ? emb_bytes : 0l
    return room
}

//! the plan's room and its parts, under the prof knob: what bounds the pool reads off one line
[cold_path]
def private resident_plan_trace(p : ResidentPlan; seq_cap : int64) {
    return if (!g_env_gpu.gpu_prof)
    let carve = moe_gpu_stream_ring() ? "the chain and the ring" : "the chain and the slots"
    let verdict = p.fits ? "fits" : "does not fit"
    to_log(LOG_INFO, "resident plan at ctx {seq_cap}: budget {p.budget_bytes >> 20l} MB after the stream carve of {moe_gpu_weight_carve_() >> 20l} MB ({carve}; a layer's stack is {moe_gpu_stream_need() >> 20l} MB), usable {p.usable_bytes >> 20l}, weights {p.weight_bytes >> 20l}, kv {p.kv_bytes >> 20l}, scratch {p.scratch_bytes >> 20l} (a block drafter's {p.drafter_bytes >> 20l} in it), pool {p.hot_slots} slots {p.hot_bytes >> 20l} MB, host layers {p.host_layers}, {verdict}\n")
}

//! the mirror codec asked, the knob that asked it by the spelling a user sets, why an ask the mirror cannot arm became f16, and
//! `unnamed` where nothing named a codec: `dt` is then the box's default, and a model's own default stands in its place
def private resident_mirror_ask() : tuple<dt : KVDtype; knob : string; fold_why : string; unnamed : bool> {
    return (dt = KVDtype.f32, knob = "DASLLAMA_VK_KV32", fold_why = "", unnamed = false) if (g_env_vulkan.vk_kv32 != 0l)
    let want = gpu_kv_want_pin()
    let knob = want.pinned ? "set_gpu_kv_dtype in process" : "DASLLAMA_GPU_KV"
    var named = (dt = want.value, known = true)
    if (!want.pinned) {
        return (dt = default_kv_dtype_(), knob = "", fold_why = "", unnamed = true) if (empty(g_env_gpu.gpu_kv))
        named = kv_dtype_named(g_env_gpu.gpu_kv)
    }
    return (dt = default_kv_dtype_(), knob = knob, fold_why = "", unnamed = true) if (named.known && named.dt == KVDtype.automatic)
    return (dt = KVDtype.f16, knob = knob, fold_why = "{knob} asked '{g_env_gpu.gpu_kv}', which names no K/V codec (auto | f16 | q8_0 | tq4 | nvfp4)", unnamed = false) if (!named.known)
    return (dt = KVDtype.f16, knob = knob, fold_why = "{knob} asked f32, which the mirror arms under DASLLAMA_VK_KV32=1 alone - an f32 session's calls pass the driver and fail on a model that holds no host plane", unnamed = false) if (named.dt == KVDtype.f32)
    return (dt = named.dt, knob = knob, fold_why = "", unnamed = false)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs")]
def resident_mirror_dtype() : KVDtype => resident_mirror_ask().dt

//! `announce` prints why an asked codec became another: the ask itself, or the model (`kv_codec_served`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs")]
def resident_mirror_dtype_of(t : Model; announce : bool = false) : KVDtype {
    let ask = resident_mirror_ask()
    var served_why = ""
    let served = kv_codec_served(t.config, ask.unnamed ? KVDtype.automatic : ask.dt, served_why)
    if (announce && !empty(ask.fold_why)) {
        to_log(LOG_WARNING, "dasLLAMA: resident driver - the K/V mirror arms f16: {ask.fold_why}\n")
    }
    if (announce && !empty(served_why)) {
        to_log(LOG_WARNING, "dasLLAMA: resident driver - the K/V mirror arms {served}, not the {ask.dt} asked ({ask.knob}): {served_why}\n")
    }
    return served
}

//! a block-codec mirror's scratch: the window's staged float rows, and on a home that copies (`rdec_kv_shadow`) both sides' f16
//! shadow of one layer's rows at the context
[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs")]
def private resident_shadow_bytes(t : Model; seq_cap : int64; dt : KVDtype) : int64 {
    return 0l if (!kv_block_codec(dt))
    return seq_cap * resident_shadow_pos_bytes(t, dt) + 2l * pf_window_rows() * resident_attn_maxima(t.config).kvd * 4l
}

//! the shadow's bytes a position: both sides' rows of one layer as halves; 0 under a scalar codec and on a home with no shadow
def private resident_shadow_pos_bytes(t : Model; dt : KVDtype) : int64 => rdec_kv_shadow() && kv_block_codec(dt) ? 2l * resident_attn_maxima(t.config).kvd * 2l : 0l

//! the scratch bytes a position of context costs a plan at `seq_cap`: the block codec's shadow rows, the ring of the block drafter
//! the load sets room aside for, and the home's own planes - an indexer's keys
def private resident_ctx_pos_bytes(t : Model; dt : KVDtype; seq_cap : int64) : int64
    => resident_shadow_pos_bytes(t, dt) + rdec_drafter_pos_bytes() + resident_home_pos_bytes(t, seq_cap)

//! The device bytes the load sets aside for the block drafter a speculation ask sized (`set_rdec_spec_plan`), at `seq_cap`
//! positions a region: its planes and a pass's rows, and every region's context ring. 0 with no drafter sized.
//! Non-private: the serving declines' tests hold it
def rdec_drafter_bytes(seq_cap : int64) : int64 {
    let need = rdec_drafter_need()
    return 0l if (rdec_spec_plan() != RdecSpec.drafter || need.fixed <= 0l)
    return need.fixed + g_rdec_regions_want * (need.ring_base + seq_cap * need.ring_pos)
}

//! ... and what a position of context adds to them
def rdec_drafter_pos_bytes() : int64
    => rdec_spec_plan() == RdecSpec.drafter && rdec_drafter_need().fixed > 0l ? g_rdec_regions_want * rdec_drafter_need().ring_pos : 0l

//! the context `p`, planned at `seq_cap` and past its room, shortens to: the room past the weights, the pool and the scratch
//! that does not scale, over the mirror's and the scaling scratch's (`scratch_pos`) bytes a position, one part in eight left as slack
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def resident_fit_ctx(p : ResidentPlan; seq_cap, scratch_pos : int64) : int64 {
    let fixed = p.weight_bytes + p.hot_bytes + p.scratch_bytes + p.kv_ring_bytes - seq_cap * scratch_pos
    return (max(p.usable_bytes - fixed, 0l) / 8l * 7l) / ((p.kv_bytes - p.kv_ring_bytes) / seq_cap + scratch_pos)
}

//! the bytes the sliding layers' rings take of the mirror over `regions` regions, both sides: what the context does not scale
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def resident_ring_bytes(t : Model; seq_cap : int64; dt : KVDtype; regions : int64) : int64 {
    let c = t.config
    var units = 0l
    for (l in range64(c.n_layers)) {
        continue if (kv_shared_layer(t, l))
        units += resident_layer_ring(t, l, seq_cap) * kv_row_units(dt, layer_kv_dim(c, l))
    }
    return 2l * max(regions, 1l) * units * kv_unit_bytes(dt)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def private resident_pinned_seq_cap(t : Model; announce : bool) : int64 {
    var seq_cap = t.config.seq_len
    let ctx_max = rdec_ctx_pin()
    if (ctx_max > 0l && ctx_max < seq_cap) {
        seq_cap = max(ctx_max, rdec_min_ctx())
        if (announce) {
            to_log(LOG_INFO, "dasLLAMA: resident driver - KV mirror capped at {seq_cap} positions (DASLLAMA_GPU_CTX_MAX, or set_gpu_ctx_max in process; 0 lifts the cap)\n")
        }
    }
    return seq_cap
}

//! The load's refusal of `host_layers` host layers under a pool of `hot_slots` slots with the prompt stream off (`pin` -1:
//! the environment's) on the `home` whose chain serves no pool-only prompt window (`serves`), naming the model at `path`;
//! "" where the home serves the shape. Non-private: the serving declines' tests hold it
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
def pool_prompt_refusal(serves : bool; host_layers, hot_slots : int64; pf_stream : bool; pin : int; path, home : string) : string {
    return "" if (serves || host_layers <= 0l || hot_slots <= 0l || pf_stream)
    let model = empty(path) ? "this model" : "'{path}'"
    let knob = pin >= 0 ? "set_gpu_want_pf_stream(0) pinned it in process" : "DASLLAMA_GPU_PF_STREAM=0 asked it"
    return ("{model} on the {home} home: {host_layers} routed layers' experts are on the host under a hot pool of {hot_slots} slots"
        + " and the prompt stream is off ({knob}) - the {home} home opens a routed prompt window only over a streamed group,"
        + " never over the pool's own planes, so this configuration is not supported; leave the prompt stream on, ask no host"
        + " layers (set_gpu_host_layers, DASLLAMA_GPU_HOST_LAYERS), or ask no pool (DASLLAMA_GPU_HEAT=0)")
}

//! a refused plan's note where the context was asked whole: the mirror is not shortened to fit
def private resident_whole_ctx_note() : string
    => " - the context was asked whole ({rdec_ctx_pin()} positions a region: set_gpu_ctx_strict, DASLLAMA_GPU_CTX_STRICT), so the mirror is not shortened to fit"

//! the plan the walk uploads against; `seq_cap` comes back as the context the plan settled on; `announce` prints the
//! pinned cap and the host-layers ask once per walk - a prediction of the plan asks quietly
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan"), arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def resident_plan_pick(t : Model; rkdt : KVDtype; var seq_cap : int64&; announce : bool = true) : ResidentPlan {
    seq_cap = resident_pinned_seq_cap(t, announce)
    let asked = seq_cap
    let bctx = resident_binding_ctx(t, rkdt, moe_gpu_binding_cap(g_rdec_regions_want), g_rdec_regions_want)
    seq_cap = resident_region_ctx(seq_cap, bctx, g_rdec_regions_want)
    let shadow_ctx = resident_shadow_ctx(t, rkdt, moe_gpu_binding_cap(1l))
    if (shadow_ctx > 0l) {
        seq_cap = min(seq_cap, shadow_ctx)
    }
    if (resident_region_ctx_declines(asked, seq_cap, rdec_ctx_asked_whole())) {
        var short = resident_plan(t, seq_cap, rkdt, rkdt)
        short.fits = false
        short.memory = true
        short.reason = "one K/V mirror slab's range on this device ({moe_gpu_binding_cap(g_rdec_regions_want) >> 20l} MB) holds {seq_cap} positions of the widest attention layer's rows over {g_rdec_regions_want} regions, under the {asked} asked whole (set_gpu_ctx_strict, DASLLAMA_GPU_CTX_STRICT) - fewer regions would hold more"
        return short
    }
    let host_ask = resident_host_layers_ask()
    let host_want = resident_host_layers_want(t.config, resident_moe_layers(t), host_ask)
    var room_bound, host_said = false
    let whole = resident_hc_whole_plan(t, rkdt, seq_cap, host_ask)
    if (announce && resident_hc_routed(t.config)) {
        resident_hc_form_say(whole.plan, whole.why, resident_moe_layers(t))
    }
    var plan = whole.plan
    if (whole.plan.fits) {
        room_bound = whole.ctx < seq_cap
        seq_cap = whole.ctx
    } else {
        plan = resident_plan(t, seq_cap, rkdt, rkdt, HOT_SLOTS_AUTO, host_want)
    }
    if (!plan.fits && plan.weight_bytes > 0l && plan.kv_bytes > 0l) {
        let fit_ctx = resident_fit_ctx(plan, seq_cap, resident_ctx_pos_bytes(t, rkdt, seq_cap))
        if (fit_ctx >= rdec_min_ctx()) {
            seq_cap = fit_ctx
            room_bound = true
            plan = resident_plan(t, seq_cap, rkdt, rkdt, plan.hot_slots, plan.host_layers)
        } elif (resident_host_layers_ok(t.config)) {
            let floor_cap = resident_hot_floor_ctx(seq_cap, rdec_ctx_asked_whole())   //! unasked, the experts move for the floor's mirror, not the model's whole context
            room_bound = floor_cap < seq_cap
            seq_cap = floor_cap
            plan = resident_plan_host_layers(t, rkdt, seq_cap, announce)   //! says its own count, the ask's note inside it
            host_said = true
            if (!plan.fits && !rdec_ctx_asked_whole() && plan.weight_bytes > 0l && plan.kv_bytes > 0l) {
                let host_ctx = resident_fit_ctx(plan, seq_cap, resident_ctx_pos_bytes(t, rkdt, seq_cap))
                if (host_ctx >= rdec_min_ctx()) {
                    seq_cap = host_ctx
                    room_bound = true
                    plan = resident_plan(t, seq_cap, rkdt, rkdt, plan.hot_slots, plan.host_layers)
                    if (announce && plan.fits) {
                        resident_host_layers_say(plan.host_layers, resident_moe_layers(t), seq_cap, "")
                    }
                }
            }
            if (!plan.fits && rdec_ctx_asked_whole()) {
                plan.reason = "{plan.reason}{resident_whole_ctx_note()}"
            }
        } elif (rdec_ctx_asked_whole()) {
            plan.reason = "{plan.reason}{resident_whole_ctx_note()}"
        }
    }
    if (announce && host_ask > 0l && host_want < 0l && !resident_hc_routed(t.config)) {   // the ask said after the plan settled, so a room-bound re-plan does not swallow it; a hyper-connection model's ask is `resident_hc_form_say`'s line
        to_log(LOG_WARNING, "dasLLAMA: resident driver - the {host_ask} routed layers asked onto the host (set_gpu_host_layers, DASLLAMA_GPU_HOST_LAYERS) do not apply: the plain split form does not take this model - no routed experts, no split seats installed, or more picks a row than it serves\n")
    } elif (announce && plan.fits && host_want > 0l && !host_said) {
        let cap_note = host_ask > host_want ? " ({host_ask} asked: the model routes {host_want} layers)" : ""
        to_log(LOG_INFO, "dasLLAMA: resident driver - the first {plan.host_layers} routed layers' experts serve on the host as asked{cap_note} (set_gpu_host_layers, DASLLAMA_GPU_HOST_LAYERS)\n")
    }
    if (announce && plan.fits && seq_cap < asked) {
        resident_ctx_shortened_say(plan, asked, seq_cap, room_bound)
    }
    return plan
}

//! why the hyper-connection chain's expert stacks stay off the device's routed block (the NextN head's among those checked), or ""
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private resident_hc_whole_decline(t : Model) : string {
    let c = t.config
    if (!rdec_hc_whole()) return "the {moe_gpu_backend_name()} home's chain sums a routed layer's experts on the host"
    if (c.n_expert > RDEC_EXPERTS_MAX) return "{c.n_expert} experts a layer (the select kernels reach {RDEC_EXPERTS_MAX})"
    for (l in range64(resident_routed_layers(t))) {
        continue if (!layer_is_moe(t, l))
        let why = resident_expert_stack_decline(t, l)
        return why if (!empty(why))
    }
    return ""
}

//! the chain's whole form at `ctx`; `plan.fits` false keeps the host form, `why` saying why ("" on a model off the chain)
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def private resident_hc_whole_plan(t : Model; rkdt : KVDtype; seq_cap, host_ask : int64) : tuple<plan : ResidentPlan; ctx : int64; why : string> {
    var plan = ResidentPlan()
    if (!resident_hc_routed(t.config)) return (plan = plan, ctx = seq_cap, why = "")
    if (host_ask > 0l) return (plan = plan, ctx = seq_cap, why = "asked onto the host (set_gpu_host_layers, DASLLAMA_GPU_HOST_LAYERS)")
    let stack_why = resident_hc_whole_decline(t)
    if (!empty(stack_why)) return (plan = plan, ctx = seq_cap, why = stack_why)
    plan = resident_plan(t, seq_cap, rkdt, rkdt, HOT_SLOTS_AUTO, 0l)
    var ctx = seq_cap
    if (!plan.fits && plan.weight_bytes > 0l && plan.kv_bytes > 0l && !rdec_ctx_asked_whole()) {
        let fit_ctx = resident_fit_ctx(plan, seq_cap, resident_ctx_pos_bytes(t, rkdt, seq_cap))
        if (fit_ctx >= resident_hot_floor_ctx(seq_cap, false)) {
            ctx = fit_ctx
            plan = resident_plan(t, ctx, rkdt, rkdt, HOT_SLOTS_AUTO, 0l)
        }
    }
    return (plan = plan, ctx = ctx, why = plan.fits ? "" : "the card does not hold them beside the mirror ({plan.reason})")
}

[cold_path]
def private resident_hc_form_say(whole : ResidentPlan; why : string; n_moe : int64) {
    if (whole.fits) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the {n_moe} routed layers' expert stacks ride the device: the token command and the prompt window run whole (set_gpu_host_layers, DASLLAMA_GPU_HOST_LAYERS ask them onto the host)\n")
    } else {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the {n_moe} routed layers' expert stacks stay off the device: {why}\n")
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def resident_host_layers_ok(c : Config) : bool => c.n_expert > 0l && !c.hyper_conn && rdec_hc_installed() && c.n_expert_used <= int64(RDEC_HOT_PICKS)

//! the bytes of a routed layer's gate, up and down planes over `n_exp` experts in device layout
def private resident_expert_planes_bytes(t : Model; l, n_exp : int64) : int64 {
    var bytes = 0l
    for (k in [1, 3, 2]) {
        let p = resident_expert_plane(t, l, k)
        bytes += moe_gpu_plane_bytes(p.n, n_exp * p.rows, int(p.f))
    }
    return bytes
}

def private resident_moe_layers(t : Model) : int64 {
    var n = 0l
    for (l in range64(resident_routed_layers(t))) {
        n += layer_is_moe(t, l) ? 1l : 0l
    }
    return n
}

//! the fewest first routed layers to move to the host so the other expert stacks fit in `room`; -1 where moving all does not
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def resident_host_layers_fit(need : array<int64>; room : int64) : int64 {
    var resident = 0l
    for (b in need) {
        resident += b
    }
    for (h in range64(long_length(need))) {
        return h if (resident <= room)
        resident -= need[h]
    }
    return resident <= room ? long_length(need) : -1l
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan"), arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private resident_plan_host_layers(t : Model; rkdt : KVDtype; seq_cap : int64; announce : bool) : ResidentPlan {
    let c = t.config
    let n_moe = resident_moe_layers(t)
    let all_host = resident_plan(t, seq_cap, rkdt, rkdt, HOT_SLOTS_AUTO, n_moe)
    var @exact_size need : array<int64>
    need |> reserve(n_moe)
    for (l in range64(resident_routed_layers(t))) {
        continue if (!layer_is_moe(t, l))
        need |> push(resident_expert_planes_bytes(t, l, c.n_expert))
    }
    let expert_room = all_host.usable_bytes - all_host.weight_bytes - all_host.scratch_bytes + (all_host.hot_slots > 0l ? rdec_hot_chain_bytes() : 0l) - all_host.kv_bytes
    let h0 = resident_host_layers_fit(need, expert_room)
    delete need
    return all_host if (h0 < 0l)
    var plan = all_host
    let ask = resident_host_layers_ask()
    //! the pool over the host layers takes room the count did not see: one more layer to the host where the candidate misses
    let h = host_layers_walk(clamp(ask, h0, n_moe), n_moe) $(cand) {
        plan = resident_plan(t, seq_cap, rkdt, rkdt, HOT_SLOTS_AUTO, cand)
        return plan.fits && resident_plan_table_on(t, plan)
    }
    if (announce && plan.fits) {
        resident_host_layers_say(h, n_moe, seq_cap, ask > h0 ? " - {ask} asked (set_gpu_host_layers, DASLLAMA_GPU_HOST_LAYERS) where {h0} would fit" : "")
    }
    return plan
}

//! the host-layer count the plan walk settles on: `from` up, one layer at a time, to the first count whose plan `holds`, never past
//! `n_moe` - every routed layer on the host is the last count tried, held or not (the plan it built stands). Non-private: the
//! serving declines' tests hold it
def host_layers_walk(from, n_moe : int64; holds : block<(h : int64) : bool>) : int64 {
    var h = from
    while (!invoke(holds, h) && h < n_moe) {
        h++
    }
    return h
}

//! the plan holds the token table the device gathers its rows off (`resident_emb_gather_want`): a hybrid split moves one more
//! routed layer to the host before the table's rows leave the device
def private resident_plan_table_on(t : Model; p : ResidentPlan) : bool
    => p.emb_bytes > 0l || !resident_emb_plan_want(t.config, p.host_layers) || !resident_emb_plane(t).on

//! the one line that says a MoE the card does not hold whole serves `h` of its `n_moe` routed layers' experts on the host
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private resident_host_layers_say(h, n_moe, seq_cap : int64; ask_note : string) {
    let ctx = rdec_ctx_asked_whole() ? "at {seq_cap} positions asked whole (set_gpu_ctx_strict, DASLLAMA_GPU_CTX_STRICT)" : "at {seq_cap} positions"
    to_log(LOG_INFO, "dasLLAMA: resident driver - a MoE the card does not hold whole {ctx}: the first {h} of {n_moe} routed layers' experts serve on the host{ask_note}, the rest on the device\n")
}

//! the one line that says why the mirror's context is under the model's (or the pin's): the card's room, or one binding's range, over the regions
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def private resident_ctx_shortened_say(plan : ResidentPlan; asked, seq_cap : int64; room_bound : bool) {
    let regions = g_rdec_regions_want
    let kv_per_k = seq_cap > 0l ? (plan.kv_bytes / regions) * 1000l / seq_cap >> 20l : 0l
    let each = regions > 1l ? " a region ({regions} regions, set_gpu_resident_regions - a server's streams - share the mirror)" : ""
    let hot = plan.hot_bytes > 0l ? " and the hot expert pool {plan.hot_bytes >> 20l} MB" : ""
    let drafter = plan.drafter_bytes > 0l ? " (the block drafter's {plan.drafter_bytes >> 20l} MB in it)" : ""
    var why = "one K/V mirror slab's range on this device ({moe_gpu_binding_cap(regions) >> 20l} MB) over the widest attention layer's rows and the regions"
    if (room_bound) {
        why = "the card's room: {plan.usable_bytes >> 20l} MB usable, the weights {plan.weight_bytes >> 20l} MB and the scratch {plan.scratch_bytes >> 20l} MB{drafter}{hot} leave {plan.kv_bytes >> 20l} MB for the K/V mirror at {kv_per_k} MB a thousand positions"
    }
    to_log(LOG_WARNING, "dasLLAMA: resident driver - K/V mirror {seq_cap} positions{each} of the {asked} asked: {why}; fewer regions, a smaller model or a smaller mirror codec (f16 over f32: DASLLAMA_VK_KV32=0; q8_0 or tq4 over f16: DASLLAMA_GPU_KV, set_gpu_kv_dtype in process) raise it, and a context asked whole (set_gpu_ctx_strict, DASLLAMA_GPU_CTX_STRICT) declines the driver instead\n")
}

//! Why an `f16` asked by name does not serve `t`, "" where it serves or none is asked: `keeps_floats` where the home the
//! load is served on keeps floats alone ("" where it serves halves), else the head whose decay grows the state
def private recurrent_state_decline(t : Model; keeps_floats : string) : string {
    return "" if (recurrent_state_asked() != RECURRENT_STATE_F16 || t.config.recr_mask == 0ul)
    return empty(keeps_floats) ? dn_growing_head_decline(t) : keeps_floats
}

//! Why an `f16` asked by name does not serve `t` on the armed home, "" where it serves or none is asked
[arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#dn-discrete-kernels")]
def resident_recurrent_state_decline(t : Model) : string
    => recurrent_state_decline(t, rdec_dn_state_f16_served() ? "" : "the recurrent state is asked as half floats (recurrent_state f16) and the {moe_gpu_home_word()} home's recurrent kernels read and write f32 alone")

//! Why an `f16` asked by name does not serve `t` where no discrete GPU home is asked for, "" where it serves or none is asked:
//! the Metal home (`metal`: the load runs under its mode, which serves every model it loads) keeps halves, the CPU floats
[arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#dn-discrete-kernels")]
def undriven_recurrent_state_decline(t : Model; metal : bool) : string
    => recurrent_state_decline(t, metal ? "" : "the recurrent state is asked as half floats (recurrent_state f16) and no GPU home serves this load - the Vulkan, CUDA and Metal homes serve them, the CPU keeps the state as f32")

//! Why the whole-model driver declines `t` before a byte uploads - its seams, the serving mode, a prefill pinned or overridden away
//! from it, the features and every layer's shape - or "" where these admit it: `resident_upload` declines with this text, and the
//! trim's admission asks the same chain
[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def resident_decline_reason(t : Model) : string {
    let c = t.config
    if (!moe_gpu_resident_installed()) return "the tier installed no resident-driver seams"
    if (t.quant != QuantMode.q8) return "weights are not in the q8 serving mode ({t.quant})"
    let unstamped = discrete_unstamped_plane(t)
    if (!empty(unstamped)) return "{unstamped}, a format the Vulkan and CUDA homes stamp no kernels for"
    let cuda = gpu_want_cuda()   // that home's n-gram projections read a plane in its own format, on the per-format GEMV and window tiles
    let hc = hc_planes_unserved_by(t) $(f : KqFmt; kdim, rows : int64; mixer : bool) => f == KqFmt.q8 || (mixer ? rdec_hc_fmt_ok(int(f), kdim, rows) : cuda && (f == KqFmt.k4 || f == KqFmt.k5))
    if (!empty(hc)) return "{hc}: the resident driver serves the n-gram projections on q8 planes{cuda ? ", and k4 and k5 ones on the CUDA home" : " only"}, and the hyper-connection mixers on q8 planes and the formats its home's mixer seats take"
    if (c.n_expert > 0l && !rdec_moe_installed()) return "routed experts ({c.n_expert}) - the tier installed no MoE seats"
    let run = resident_run_mode_decline()
    if (!empty(run)) return run
    let feats = resident_unserved_features(c)
    if (!empty(feats)) return "no arm for: {feats}"
    let cls_why = resident_cls_decline(t)
    if (!empty(cls_why)) return cls_why
    if (recurrent_layer_count(c) == c.n_layers) return "no attention layer (the whole-model driver serves attention or hybrid stacks)"
    let state_why = resident_recurrent_state_decline(t)
    if (!empty(state_why)) return state_why
    for (l in range64(c.n_layers)) {
        let why = resident_layer_decline(t, l)
        if (!empty(why)) return why
    }
    return ""
}

//! the classifier's decline, "" where a device plane carries it or the model loads no output layer (an embedding model,
//! `wcls_off` -1): a tied token table with no q8 or K-quant plane (an fp32 or q4 load's) has no classifier plane - the plan
//! would seat a q8 plane where no bytes sit
def resident_cls_decline(t : Model) : string {
    return "" if (!t.config.shared_weights || t.wcls_off < 0l || t.cls_q8 || cls_kq(t))
    return "the tied classifier: the token table has no q8 or K-quant plane on the device (the load is not q8; no word-GEMV arm reads the fp32 rows)"
}

//! the driver's run-mode declines - a prefill pinned or overridden away from it: the driver is all-or-nothing across prefill AND
//! decode (the KV lives in the device mirror only), so a pin away from it declines BEFORE any upload, and the load fails naming it
def resident_run_mode_decline : string {
    let pin = g_env_engine.pin_prefill
    if (!empty(pin) && pin != "vulkan") return "prefill is pinned to '{pin}' (DASLLAMA_PIN_PREFILL)"
    let ov = active_prefill_override()
    if (!empty(ov) && ov != "vulkan") return "the '{ov}' prefill override is active"
    return ""
}

let private TRIM_ROUTE_DECLINE = "the whole-model driver is not asked for (DASLLAMA_GPU, set_gpu_tier_want)"
let private TRIM_PLAN_DECLINE = "the residency plan does not fit the card"
//! Non-private: the decline-kind cell reads it
let TRIM_PLE_DECLINE = "the per-layer embedding table is not on the device (DASLLAMA_VK_GPU_EMBED off, no seat for it on this home, or no room past the weights and the K/V) - the host would gather its rows off a plane the lane does not carry"

//! Why a trimmed GPU lane of `t` cannot serve under this run's knobs, "" where it can; a device refusal is the walk's to report,
//! and a host layer whose expert format no row-major kernel reads fails the load by name
[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def resident_trim_decline(t : Model) : string {
    let c = t.config
    if (!gpu_resident_requested()) return TRIM_ROUTE_DECLINE
    if (has_ple(c) && !resident_plane_ok(t.ple_emb_fmt)) return "the device gathers no per-layer embedding table of format {t.ple_emb_fmt}, and the host's gather reads a plane the lane does not carry"
    let why = resident_decline_reason(t)
    if (!empty(why)) return why
    if (c.n_layer_nextn > 0l) {
        let head_why = resident_head_decline(t)
        if (!empty(head_why)) return head_off_refusal(head_why)
    }
    let plan = resident_run_plan(t)
    if (!plan.fits) return empty(plan.reason) ? TRIM_PLAN_DECLINE : "{TRIM_PLAN_DECLINE}: {plan.reason}"
    if (has_ple(c) && plan.ple_tbl_bytes == 0l) return TRIM_PLE_DECLINE
    let unread = resident_host_fmt_unread(t, plan.host_layers)
    if (!empty(unread)) {
        panic("dasLLAMA: {unread} - the host reads a host layer's experts in device layout alone, through the row-major kernels")
    }
    return ""
}

//! the plan the upload arms for `t` under this run's knobs: its window, its rows, its carve
def private resident_run_plan(t : Model) : ResidentPlan {
    var seq_cap = 0l
    let plan = resident_window_pick(t, resident_mirror_dtype_of(t), seq_cap, false).plan
    set_moe_gpu_stream_need(0l)
    return plan
}

//! the first of the first `host_layers` routed layers whose expert format the host cannot read in device layout (`rm_dev_serves`),
//! named; "" where the host reads every one
def resident_host_fmt_unread(t : Model; host_layers : int64) : string {
    var left = host_layers
    for (l in range64(t.config.n_layers)) {
        continue if (!layer_is_moe(t, l))
        break if (left <= 0l)
        left--
        for (f in [expert_fmt(t, t.we1_fmt, l), expert_fmt(t, t.we3_fmt, l), expert_fmt(t, t.we2_fmt, l)]) {
            return "routed layer {l}'s experts are {f}, a format no row-major kernel reads in device layout" if (!rm_dev_serves(f))
        }
    }
    return ""
}

//! the knobs a trimmed lane's identity leaves out: each moves the plan's fit and none the image's bytes, so the map asks the plan
//! again under the run's knobs, and a decline names them
[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def trim_lane_run_knobs() : string {
    return ("DASLLAMA_GPU_CTX_MAX, DASLLAMA_GPU_KV / set_gpu_kv_dtype, DASLLAMA_VK_KV32, "
        + "DASLLAMA_GPU_KV_RING / set_gpu_kv_ring, DASLLAMA_GPU_HOST_LAYERS / set_gpu_host_layers and the prefill pin or override")
}

//! Whether the whole-model driver takes `t` and a trimmed lane of it serves (`resident_trim_decline` answers why not)
[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def resident_would_serve(t : Model) : bool => empty(resident_trim_decline(t))

//! why the trimmed lane cannot be cut off a GPU walk's plan, "" where it can
def trim_plan_decline(t : Model; armed : bool) : string {
    if (!armed) return "the trimmed lane needs the whole-model driver, and the walk did not arm it"
    if (empty(t.vkplan)) return "the walk baked no plan for the trimmed lane to serve"
    return trim_stream_decline(t)
}

//! why a model served with no planar planes cannot read its host layers' experts, "" where every one streams
def trim_stream_decline(t : Model) : string {
    var left = gpu_resident_host_layers()
    for (l in range64(t.config.n_layers)) {
        continue if (!layer_is_moe(t, l))
        break if (left <= 0l)
        left--
        if (!rdec_stream_on(l)) return "routed layer {l}'s experts have no pinned device-layout mirror (the pinned budget refused it, or this tier streams no stack) - a trimmed lane reads every host layer's experts off its mirror"
    }
    return ""
}

[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def trim_plane_dropped(name : string) : bool {
    return true if (name == "qblob" || name == "qscales" || name == "qscales16" || name == "wblob")
    for (f in type<KqFmt>) {
        let pn = kq_plane_pair_names(f)
        return true if (!empty(pn.q) && (name == pn.q || name == pn.s))
    }
    return false
}

// ===== the resident whole-stack decode driver (dense models that fully fit) =====

var private g_rdec_active = false       // this loaded model runs the resident decode driver
//! the one writer of the flag: the pool's spin window follows the driver's arm and drop
def private rdec_set_active(on : bool) {
    if (g_rdec_active == on) return
    g_rdec_active = on
    set_dispatch_gpu_served(on, g_rdec_experts_host)
}
var private g_rdec_emb_gpu = false
var private g_rdec_hc_rows_gather = false  //! a hyper-connection model's table is placed: the N-row command gathers its rows, every other command reads the host's
var private g_rdec_head_armed = false   //! the NextN head rides the armed driver: its draft, verify warm and seam run on the device
var private g_rdec_bcaps_gen = -1l      //! the block drafter registration (`mtp_block_gen`) the capture rows were last synced to
var private g_rdec_bcaps_on = false     //! the armed driver copies the block drafter's layer rows out of its commands
var private g_rdec_bcaps_said = false
var private g_rdec_no_rows : array<float>   //! the plain verify's head rope rows: none
var private g_rdec_bcaps_dim = 0l          //! the armed model's row width
var private @scratch g_rdec_bcaps_layers : array<int64>
var private @scratch @exact_size g_rdec_bcaps_img : array<float>

//! the capture arm is another model's from here on: the next round's sync arms it again for the model in place
def private rdec_block_caps_forget {
    g_rdec_bcaps_gen = -1l
    g_rdec_bcaps_on = false
    g_rdec_bcaps_said = false
    g_rdec_bcaps_layers |> clear()
}

//! The block drafter's capture rows follow its attach: armed for the trunk layers it reads where the driver can copy them out of
//! its commands, off at its detach. A driver that cannot leaves the drafter's context behind the device's rows, so its rounds step plain
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-block-caps")]
def private rdec_block_caps_sync(t : Model) {
    if (mtp_block_gen() != g_rdec_bcaps_gen) {
        rdec_block_caps_rearm(t)
    }
}

//! the drafter's attach generation moved: the capture layers named again and the driver armed for them, a decline said once
[cold_path]
def private rdec_block_caps_rearm(t : Model) {
    g_rdec_bcaps_gen = mtp_block_gen()
    g_rdec_bcaps_dim = t.config.dim
    g_rdec_bcaps_layers |> clear()
    if (mtp_block_attached(t)) {
        g_rdec_bcaps_layers |> reserve(mtp_block_ncap())
        for (i in range64(mtp_block_ncap())) {
            g_rdec_bcaps_layers |> push(mtp_block_layer_at(i))
        }
    }
    g_rdec_bcaps_on = rdec_block_caps_installed() && rdec_block_caps_arm(g_rdec_bcaps_layers) && !empty(g_rdec_bcaps_layers)
    if (!g_rdec_bcaps_on && !empty(g_rdec_bcaps_layers) && !g_rdec_bcaps_said) {
        g_rdec_bcaps_said = true
        to_log(LOG_WARNING, "dasLLAMA: resident driver - the block drafter's layer rows are not captured on this driver or model shape: its context stays behind the device's rows and its rounds step plain\n")
    }
}

//! The capture rows of the command just run as `s`'s drafter rows: `n` rows from the command's row `row0`, positions `pos0 ..`;
//! an embedding's window (`keep_hidden`) captured none
def private rdec_block_caps_land(var s : Session; window : bool; row0, n, pos0 : int64) {
    return if (!g_rdec_bcaps_on || (window && s.keep_hidden))
    let need = n * long_length(g_rdec_bcaps_layers) * g_rdec_bcaps_dim
    g_rdec_bcaps_img |> reserve(need)   // a prefill window's rows pass the unreserved-resize bound: 4096 rows of four 1536-wide layers are 100 MB
    g_rdec_bcaps_img |> resize(need)   // nolint:PERF026,LINT019 - exact: the drafter clones the image whole
    rdec_block_caps_rows(window, row0, n, g_rdec_bcaps_img)
    mtp_block_land_rows(s, g_rdec_bcaps_img, n, pos0)
}
var private g_rdec_cap = 0l             // a mirror region's context, as the driver armed (<= model ctx when VRAM-capped)
var private g_rdec_gen_seq = 0l

//! One mirror region: a session's whole K/V history on the device.
struct RdecRegion {
    cnt : int64     //!< cached positions (built as the owner prefills and decodes)
    hw : int64      //!< the most positions the claim's rows ever reached: a sliding layer's ring slots hold the window under it
    gen : int64     //!< the owning claim's generation; a session whose `rdec_gen` differs owns none of these rows (0 = never claimed)
    used : int64    //!< the tick of its last bind: a session with no region takes the least recently used one
    pinned : bool   //!< a live device-home session owns the rows, which exist nowhere else: no other session takes this region
    head_cnt : int64   //!< the NextN head's K/V rows the device holds: a draft brings the host's rows past them up first
    head_host : int64   //!< the head's rows the owner's host cache holds as the session's: the device's rows above them come down on a pass
    dn_pos : int64      //!< a parked claim's recurrent position: the region's state slots hold that position's state, which only an adopter of exactly that many rows takes
    snap_pos : int64[RDEC_DN_SNAPS]    //!< the positions the region's checkpoint rows hold the claim's recurrent state at (0 = an empty row)
    snap_used : int64[RDEC_DN_SNAPS]   //!< each row's last save or load: a new checkpoint takes the row least recently touched
    host_behind : bool   //!< a host-cached owner's cache lacks rows the region holds: whoever takes the region saves them first (`rdec_stash_region`)
    owner_uid : uint64   //!< the claiming session's uid: a saved claim dies with its session
}

//! a host-cached claim's rows saved as the region changed hands, kept until the session comes back for them
struct private RdecStashSpan {
    l : int64
    lo : int64
    hi : int64
    rowb : int64
    k : array<uint8>
    v : array<uint8>
}

struct private RdecStash {
    uid : uint64
    spans : array<RdecStashSpan>
    ring : array<float>   //! the n-gram conv ring the region held for its owner, where the model has one
    qsa : array<uint16>   //! the raw indexer keys of positions [0, qsa_rows), a slot after a slot, where the driver holds indexer planes
    qsa_rows : int64
}

var private g_rdec_regions : array<RdecRegion>
var private g_rdec_tick = 0l
var private g_rdec_regions_want = 1l

//! Ask the resident driver for `n` mirror regions on the models this process loads next: `n` sessions then keep their K/V on the device at once.
def set_gpu_resident_regions_(n : int64) {
    g_rdec_regions_want = max(n, 1l)
    gpu_kv_regions_ask(n)
}

//! The mirror regions the next load asks for (`set_gpu_resident_regions_`).
def gpu_resident_regions_want() : int64 => g_rdec_regions_want

//! the speculation ask's block-drafter form with no drafter sized (`set_rdec_spec_plan`); off puts back no ask at all
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def set_gpu_resident_block_rounds_(on : bool) {
    set_rdec_spec_plan(on ? RdecSpec.drafter : RdecSpec.unsaid)
}

//! Whether the next load prepares a block drafter's round (`set_gpu_resident_block_rounds_`, or a speculation ask naming a drafter).
def gpu_resident_block_rounds_want() : bool => rdec_spec_plan() == RdecSpec.drafter

//! The mirror region `s` prefills and decodes in, or -1 when every region holds a live device-home session and the call must pass.
//! A session that lost its region gets its saved rows back first; a region another host-cached session holds rows in that its
//! cache lacks has them saved before it changes hands.
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-pass-hydrate")]
def private rdec_bind_region(t : Model; var s : Session) : int64 {
    var r = s.rdec_region
    let n = long_length(g_rdec_regions)
    if (rdec_owns(s, r)) {
        g_rdec_stash |> erase(s.rdec_gen)   //! the claim it saved went stale as the owner stepped on
    } else {
        rdec_unstash(t, s)
        r = -1l
        for (i in range64(n)) {
            continue if (g_rdec_regions[i].pinned)
            if (r < 0l || g_rdec_regions[i].used < g_rdec_regions[r].used) {
                r = i
            }
        }
        if (r < 0l) {
            if (t.planes_trimmed) {
                rdec_pass_fail(RdecPass.busy, n, 0l)
            }
            rdec_pass_once(RdecPass.busy, n, 0l)
            return -1l
        }
        if (rdec_region_device_only(g_rdec_regions[r])) {
            rdec_stash_region(t, r)
        }
        s.rdec_region = r
    }
    g_rdec_regions[r].used = ++g_rdec_tick
    rdec_select_region(r)
    return r
}

def private rdec_owns(s : Session; r : int64) : bool
    => s.rdec_gen != 0l && r >= 0l && r < long_length(g_rdec_regions) && g_rdec_regions[r].gen == s.rdec_gen

//! `s` claims region `r` with `cnt` rows written from the start: the claim's high-water mark is those rows, and the session's ring
//! floor theirs - a one-window prompt past the ring's slack has already overwritten the rows under it
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-ring-floor")]
def private rdec_claim(var s : Session; r, cnt : int64) {
    g_rdec_regions[r].cnt = cnt
    g_rdec_regions[r].hw = cnt
    s.kv_ring_floor = rdec_ring_floor(cnt)
    g_rdec_regions[r].dn_pos = 0l
    for (i in range(rdec_dn_snaps())) {
        g_rdec_regions[r].snap_pos[i] = 0l
    }
    g_rdec_regions[r].head_cnt = 0l
    g_rdec_regions[r].head_host = 0l
    g_rdec_regions[r].gen = ++g_rdec_gen_seq
    g_rdec_regions[r].pinned = s.device_kv
    g_rdec_regions[r].host_behind = false
    g_rdec_regions[r].owner_uid = s.uid
    s.rdec_gen = g_rdec_gen_seq
    s.rdec_region = r
}

var private g_rdec_ring_slack = 0l   //! the rows past a ringed layer's window its ring holds (the prompt window, `pf_window_rows`); 0 = no layer ringed

//! the earliest position a claim whose rows reached `hw` continues from: a ring keeps the window under each position within the
//! slack of `hw`, and nothing older
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-ring-floor")]
def private rdec_ring_floor(hw : int64) : int64 => g_rdec_ring_slack > 0l ? max(0l, hw - g_rdec_ring_slack) : 0l

//! region `r` holds `cnt` of `s`'s rows: the claim's high-water mark rises with it, and the session's ring floor with that; one
//! row held is row 0 decoded - a history rebuilt from the start, whose mark is that row alone
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-ring-floor")]
def private rdec_rows_hold(var s : Session; r, cnt : int64) {
    g_rdec_regions[r].cnt = cnt
    g_rdec_regions[r].hw = cnt == 1l ? cnt : max(g_rdec_regions[r].hw, cnt)
    s.kv_ring_floor = max(s.kv_ring_floor, rdec_ring_floor(g_rdec_regions[r].hw))
}

//! `s`'s cache holds every row its region does (`current`), or lacks some; the region carries the answer for whoever takes it
def private rdec_host_mark(var s : Session; current : bool) {
    s.rdec_host_current = current
    if (rdec_owns(s, s.rdec_region)) {
        g_rdec_regions[s.rdec_region].host_behind = !current && !s.device_kv
    }
}

var private g_rdec_stash : table<int64; RdecStash>   //! the claims saved as their region changed hands, by generation
var private g_rdec_stashes = 0l   //! claims saved so far

//! The claims the driver saved as their regions changed hands, since the process started: a host-cached session's rows its cache
//! lacked, read off the device before another session took the region
def moe_gpu_resident_stashes() : int64 => g_rdec_stashes

//! whether region `reg` holds rows its host-cached owner's cache lacks: the trunk's while the cache is behind, the head's past its count
def private rdec_region_device_only(reg : RdecRegion) : bool
    => !reg.pinned && reg.gen != 0l && ((reg.host_behind && reg.cnt > 0l) || reg.head_host < reg.head_cnt)

//! layer `l`'s rows [lo, hi) of the selected region,
//! sized and queued for the batched read off the device
def private rdec_stash_span(c : Config; l, lo, hi : int64) : RdecStashSpan {
    let rowb = kv_row_bytes(g_rdec_kvdt, layer_kv_dim(c, l))
    var sp = RdecStashSpan(l = l, lo = lo, hi = hi, rowb = rowb)
    let bytes = (hi - lo) * rowb
    sp.k |> reserve_resize(bytes)
    sp.v |> reserve_resize(bytes)
    unsafe {   //! row `row0` lands at `kp + row0 * rowb`: the planes stand in from row `lo`
        var kp = addr(sp.k[0]) + (-lo * rowb)
        var vp = addr(sp.v[0]) + (-lo * rowb)
        g_rdec_pool_spans |> push(RdecKvSpan(l = l, row0 = lo, nrows = hi - lo, kp = kp, vp = vp))
    }
    return <- sp
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-pass-hydrate")]
def private rdec_stash_region(t : Model; r : int64) {
    let c = t.config
    let reg = g_rdec_regions[r]
    var st = RdecStash(uid = reg.owner_uid)
    rdec_select_region(r)
    g_rdec_pool_spans |> clear()
    if (reg.host_behind && reg.cnt > 0l) {
        for (l in range64(c.n_layers)) {
            continue if (!layer_owns_kv(t, l))
            st.spans |> emplace <| rdec_stash_span(c, l, 0l, reg.cnt)
        }
    }
    if (reg.head_host < reg.head_cnt) {
        st.spans |> emplace <| rdec_stash_span(c, c.n_layers, reg.head_host, reg.head_cnt)
    }
    if (c.hyper_conn && has_ple_ngram(c)) {   //! the ring goes with the rows: the owner reads it back from the stash, never off the thief's region
        st.ring |> reserve_resize(ple_hist_rows(c) * hc_dim(c))
        rdec_ngram_ring(unsafe(addr(st.ring[0])), false)
    }
    rdec_kv_spans_move(false)
    if (rdec_qsa_carried() && reg.host_behind && reg.cnt > 0l) {   //! the raw indexer keys go with the rows they index
        st.qsa |> reserve_resize(qsa_slot_count(c) * reg.cnt * c.indexer_head_size)
        st.qsa_rows = rdec_qsa_rows(0l, reg.cnt, unsafe(addr(st.qsa[0])), false) ? reg.cnt : 0l
    }
    g_rdec_stash |> emplace(reg.gen, st)
    g_rdec_stashes++
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-pass-hydrate")]
def private rdec_unstash(t : Model; var s : Session) {
    return if (s.rdec_gen == 0l || !key_exists(g_rdec_stash, s.rdec_gen))
    let c = t.config
    var st : RdecStash
    g_rdec_stash |> get(s.rdec_gen) $(var v) {   //! the claim leaves the table before any write: a panic past here locks no table
        delete st
        st <- v
    }
    g_rdec_stash |> erase(s.rdec_gen)
    for (sp in st.spans) {
        rdec_host_runs(s, c, sp.l, sp.lo, sp.hi) $(row0, nrows : int64; var kp, vp : uint8?) {
            let off = (row0 - sp.lo) * sp.rowb
            unsafe {
                memcpy(kp + row0 * sp.rowb, addr(sp.k[off]), nrows * sp.rowb)
                memcpy(vp + row0 * sp.rowb, addr(sp.v[off]), nrows * sp.rowb)
            }
        }
    }
    if (!empty(st.ring) && long_length(st.ring) == long_length(s.ple_conv_hist)) {
        unsafe {
            memcpy(addr<void?>(s.ple_conv_hist[0]), addr<void const?>(st.ring[0]), long_length(st.ring) * 4l)
        }
        s.ple_ring_device = false   //! the host holds the ring now: the next window or token uploads it
    }
    if (st.qsa_rows > 0l && (s.kv_pool != null ? s.kv_pool.qsa_plane : !empty(s.qsa_raw))) {
        rdec_qsa_host_rows(t, s, 0l, st.qsa_rows, unsafe(addr(st.qsa[0])), true)
    } elif (!empty(st.spans) && s.kv_pool != null && s.kv_pool.qsa_plane) {
        s.kv_pool.qsa_keyless = true   //! rows came back to the pages with no indexer keys beside them
    }
    delete st
    s.rdec_host_current = true
}

//! a released session's saved claim goes with it
def private rdec_stash_release(uid : uint64) {
    var gone <- [for (k, v in keys(g_rdec_stash), values(g_rdec_stash)); k; where v.uid == uid]
    for (k in gone) {
        g_rdec_stash |> erase(k)
    }
    delete gone
}
var private g_rdec_kvdt = KVDtype.f16   // the ARMED mirror codec — sessions must match to be served
var private g_resident_prefill_allowed = true   // multi-stream schedulers pin this off (see set_resident_prefill_allowed_)

//! Allow/forbid the whole-prefill resident override for HOST-CACHED sessions; a device-home session prefills on the device whatever the pin says.
def set_resident_prefill_allowed_(allowed : bool) {
    g_resident_prefill_allowed = allowed
}

def resident_prefill_allowed_() : bool => g_resident_prefill_allowed

var private g_vulkan_prefill_peel = true   //! the short window's peel through the token commands; off = every window takes the chain (the A/B lever)

//! The short window's peel on or off (`ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-peel`); the window chain serves every window with it off
def set_vulkan_prefill_peel(on : bool) {
    g_vulkan_prefill_peel = on
    to_log(LOG_INFO, "dasLLAMA: set_vulkan_prefill_peel({on}) - the short window's peel through the token commands ({on ? "on" : "off: every window takes the chain"})\n")
}

def vulkan_prefill_peel() : bool => g_vulkan_prefill_peel

// Bulk-hydrate the session's host KV from the live rows of the mirror region it owns — the rail that
// keeps host KV authoritative at rest after device-resident prefills/decodes.
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]   // the continuation/steal/drop rail, not the steady-state token path
def private rdec_hydrate_host(t : Model; var s : Session) {
    let c = t.config
    rdec_select_region(s.rdec_region)
    let cnt = g_rdec_regions[s.rdec_region].cnt
    if (!s.rdec_host_current) {
        rdec_cache_rows(t, s, 0l, cnt, false)
        rdec_host_mark(s, true)
        to_log(LOG_INFO, "dasLLAMA: resident KV hydrated to host ({cnt} positions x {c.n_layers} layers)\n")
    }
    if (s.ple_ring_device) {   //! the n-gram conv ring the device advanced comes home before the CPU rails read it
        rdec_ngram_ring(unsafe(addr(s.ple_conv_hist[0])), false)
        s.ple_ring_device = false
    }
    rdec_head_hydrate(t, s, g_rdec_regions[s.rdec_region].head_cnt)
}

//! DnHostSyncFn: the n-gram conv ring the device holds for the session read into its host array, so a snapshot taken on the host
//! carries the ring as it stands; the device keeps it (the flag stays) until a restore or a pass brings the host's copy up
def private rdec_ring_to_host(var s : Session) {
    return if (!s.ple_ring_device || !rdec_owns(s, s.rdec_region))
    rdec_select_region(s.rdec_region)
    rdec_ngram_ring(unsafe(addr(s.ple_conv_hist[0])), false)
}

//! only hydration saves them from a steal, a CPU-rails continuation or a drop (a device-home session has no host cache to fill)
def private rdec_has_device_only_rows(s : Session) : bool {
    return false if (s.device_kv || !rdec_owns(s, s.rdec_region))
    let reg = g_rdec_regions[s.rdec_region]
    return (reg.cnt > 0l && !s.rdec_host_current) || reg.head_host < reg.head_cnt
}
let private RDEC_MIN_CTX = 4096l        // smallest ctx worth arming a capped mirror at
let private RDEC_ATTN_SPLIT_CAP = 16l   //! the key splits the plan budgets the attention partials for: the most the driver ever picks, whatever the card's SM count

var private g_rdec_ctx_max = 0l   //! the in-process cap on the mirror's positions (0 = none): the test rigs pin 32768, a server keeps the model's context
var private g_rdec_ctx_strict = false
let HOST_LAYERS_UNPINNED = -1l   //! no host-layers pin in process: DASLLAMA_GPU_HOST_LAYERS decides
var private g_rdec_host_layers_pin = HOST_LAYERS_UNPINNED   //! routed layers' experts asked onto the host for the models loaded next

//! the in-process DASLLAMA_GPU_HOST_LAYERS: a negative `n` lifts the pin, 0 asks none past the plan's own
def set_gpu_host_layers_(n : int64) {
    g_rdec_host_layers_pin = n < 0l ? HOST_LAYERS_UNPINNED : n
}

//! the pin as set, `HOST_LAYERS_UNPINNED` where none is: a fixture reads it before it pins and puts it back
def gpu_host_layers_pin_() : int64 => g_rdec_host_layers_pin

def private resident_host_layers_ask() : int64 => g_rdec_host_layers_pin != HOST_LAYERS_UNPINNED ? g_rdec_host_layers_pin : g_env_gpu.gpu_host_layers

//! the host-layer count an ask of `ask` puts to the plan on a model routing `n_moe` layers: the ask capped at `n_moe` where the
//! plain split form takes the model (`resident_host_layers_ok`), -1 (the plan's own count) for no ask or a model it does not
def resident_host_layers_want(c : Config; n_moe, ask : int64) : int64 => ask > 0l && resident_host_layers_ok(c) ? min(ask, n_moe) : -1l

//! Cap the resident driver's KV mirror at `n` positions for the models this process loads next (0 lifts the pin):
//! the in-process form of DASLLAMA_GPU_CTX_MAX. A program serving long contexts leaves it alone.
def set_gpu_ctx_max_(n : int64) {
    g_rdec_ctx_max = max(n, 0l)
}

def set_gpu_ctx_strict_(on : bool) {
    g_rdec_ctx_strict = on
}

//! The K/V codec a caller asked the whole-model driver's mirror to arm at for the models loaded next - the codec of the sessions the
//! caller makes: the lever (`set_gpu_kv_want`); where none stands `DASLLAMA_GPU_KV`'s spelling decides (`resident_mirror_ask`)
[lever]
def gpu_kv_want() : KVDtype => KVDtype.f16

def set_gpu_kv_dtype_(dt : KVDtype) {
    set_gpu_kv_want(dt)
}

def reset_gpu_kv_dtype_() {
    reset_gpu_kv_want()
}

def gpu_kv_dtype_pin_() : tuple<pinned : bool; dt : KVDtype> {
    let pin = gpu_kv_want_pin()
    return (pinned = pin.pinned, dt = pin.value)
}

def private rdec_ctx_pin() : int64 => g_rdec_ctx_max > 0l ? g_rdec_ctx_max : g_env_gpu.gpu_ctx_max
def private rdec_ctx_strict() : bool => g_rdec_ctx_strict || g_env_gpu.gpu_ctx_strict
def private rdec_ctx_asked_whole() : bool => rdec_ctx_strict() && rdec_ctx_pin() > 0l

def gpu_ctx_pins_() : tuple<ctx_max : int64; strict : bool> => (ctx_max = g_rdec_ctx_max, strict = g_rdec_ctx_strict)

// the arming floor: DASLLAMA_GPU_MIN_CTX lowers it for a short-context session (a 3B on an 8GB card fits at 3429), a
// context pin under it (set_gpu_ctx_max in process, else DASLLAMA_GPU_CTX_MAX) lowers it to the pin, never under 256,
// and a pin asked whole (set_gpu_ctx_strict, DASLLAMA_GPU_CTX_STRICT) is the floor whatever its size
def private rdec_min_ctx : int64 => resident_arm_floor(g_env_gpu.gpu_min_ctx, rdec_ctx_pin(), rdec_ctx_strict())

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def resident_arm_floor(env_floor, pin : int64; strict : bool = false) : int64 {
    let floor = env_floor > 0l ? max(env_floor, 256l) : RDEC_MIN_CTX
    return max(pin, 256l) if (strict && pin > 0l)
    return pin > 0l && pin < floor ? max(pin, 256l) : floor
}

// gather one prepared plane into device-layout bytes and place it in its format's arena; returns
// the arena block index. The gather (moe_gpu_gather), then place
// instead of upload_stack.
def private resident_place(t : Model; f : KqFmt; woff : int64; n, rows : int64;
                           slice_rows : int64 = -1l; disk : bool = false) : int64 {
    let srows = slice_rows > 0l ? slice_rows : rows
    if (g_vk_bake == VkBakeMode.slice) {   // the plan a slice walk replays is baked: nothing to collect
        moe_gpu_gather(t, f, woff, n, rows, srows, g_slice_kept_wq, g_slice_kept_ws, disk)
        return rdec_place(g_slice_kept_wq, g_slice_kept_ws, n, rows, int(f))
    }
    var wq, ws : array<uint8>
    moe_gpu_gather(t, f, woff, n, rows, srows, wq, ws, disk)
    let blk = rdec_place(wq, ws, n, rows, int(f))
    if (blk >= 0l) {
        vk_bake_collect(int(f), woff, n, rows, wq, ws)
    }
    delete wq
    delete ws
    return blk
}

//! a slice walk's plane pair, kept from one placed plane to the next: the lane's read writes every byte of a plane, so the
//! walk faults the pair's pages in once, where a fresh pair a plane faults the whole twin's
var private g_slice_kept_wq : array<uint8>
var private g_slice_kept_ws : array<uint8>

def private slice_kept_pair_drop {
    delete g_slice_kept_wq
    delete g_slice_kept_ws
}

//! routed layer l's expert triple: placed in the arena, or -1 blocks where the host serves them (its router slot under
//! `host_layers`); `ok` false when the arena refused a stack
def private resident_place_experts_or_host(t : Model; planes : array<ResidentPlane>; var cur : int&; l, router_slot, host_layers : int64) : tuple<be1 : int64; be3 : int64; be2 : int64; ok : bool> {
    if (router_slot < host_layers) {
        return (be1 = -1l, be3 = -1l, be2 = -1l, ok = true)
    }
    var be = fixed_array(-1l, -1l, -1l)
    for (i, role in range(3), [ResidentRole.exp_gate, ResidentRole.exp_up, ResidentRole.exp_down]) {
        be[i] = place_plane(t, planes, cur, role, l)
        break if (be[i] < 0l)
    }
    let ok = be[0] >= 0l && be[1] >= 0l && be[2] >= 0l
    return (be1 = ok ? be[0] : -1l, be3 = be[1], be2 = be[2], ok = ok)
}

//! the walk's next FFN triple, layer `l`'s gate, up and down, placed; `b1` is -1 when any of the three placements failed
def private place_ffn(t : Model; planes : array<ResidentPlane>; var cur : int&; l : int64) : tuple<b1 : int64; b3 : int64; b2 : int64> {
    let b1 = place_plane(t, planes, cur, ResidentRole.ffn_gate, l)
    let b3 = place_plane(t, planes, cur, ResidentRole.ffn_up, l)
    let b2 = place_plane(t, planes, cur, ResidentRole.ffn_down, l)
    return (b1 = (b1 < 0l || b3 < 0l || b2 < 0l) ? -1l : b1, b3 = b3, b2 = b2)
}

var private g_rdec_qsa_on = false   //! the armed driver holds indexer planes: a session's raw indexer keys ride its K/V rows' moves
var private g_rdec_qsa_carry_probe = true   //! PROBE SEAM (`set_rdec_qsa_carry_probe`)

//! PROBE SEAM: off, a K/V move leaves the indexer keys behind - the control of the cells that hold the carry
def set_rdec_qsa_carry_probe(on : bool) {
    g_rdec_qsa_carry_probe = on
}

//! PROBE SEAM: what `set_rdec_qsa_carry_probe` last wrote
def rdec_qsa_carry_probe() : bool => g_rdec_qsa_carry_probe

//! the QSA indexer's weights to the armed home, before the layers are set; "" unless the home's seat declined them
[arch(at = "../ARCHITECTURE_ENGINE.md#qsa"), arch(at = "../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
def private resident_upload_qsa(t : Model; seq_cap : int64) : string {
    let c = t.config
    g_rdec_qsa_on = false
    return "" if (c.indexer_ratio == 0l)
    if (!rdec_qsa_installed()) {
        to_log(LOG_WARNING, "dasLLAMA: the armed home has no QSA indexer - its attention layers attend to every key, which past {qsa_dense_rows(c)} positions is not the model's attention\n")
        return ""
    }
    let hs = c.indexer_head_size
    var layers <- [for (l in range64(c.n_layers + c.n_layer_nextn)); l; where layer_is_qsa(c, l)]   //! the trunk's indexer layers, then the draft head's
    if (long_length(t.qsa16blob) != long_length(layers) * (hs + c.indexer_n_head * hs) * c.dim) {
        return "the load read no indexer projection halves for this home (`Model.qsa16blob`)"
    }
    var gains : array<float>
    gains |> resize(long_length(layers) * 2l * hs)
    for (l, slot in layers, range64(long_length(layers))) {
        copy_floats(t.fblob, t.idx_kn_offs[l], gains, slot * 2l * hs, hs)
        copy_floats(t.fblob, t.idx_qn_offs[l], gains, slot * 2l * hs + hs, hs)
    }
    let rot = c.rope_dim > 0l ? c.rope_dim : c.head_size
    let freq <- [for (j in range64(rot / 2l)); c.rope_freq_scale / pow(c.rope_freq_base, float(2l * j) / float(rot)) / (empty(t.rope_freqs) ? 1.0 : t.rope_freqs[j])]
    let ok = rdec_set_qsa(layers, c.indexer_n_head, hs, c.indexer_ratio, c.indexer_top_k, rot / 2l, seq_cap, t.qsa16blob, gains, freq, c.norm_eps, c.rope_mscale)
    g_rdec_qsa_on = ok
    return ok ? "" : "the QSA indexer's seats declined (the tier's line above)"
}

//! "" when the seats took every hyper-connection plane, else the decline reason
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def private resident_upload_hc(t : Model; planes : array<ResidentPlane>; var cur : int&; nextn : bool) : string {
    let c = t.config
    let hc = c.hc_count
    let hcd = hc_dim(c)
    let lr = c.hc_low_rank
    let n_sites = 2l * (c.n_layers + (nextn ? 1l : 0l))
    let norm_rows <- fblob_rows(t, t.hc_norm_off, n_sites * hcd)
    let inject_rows <- fblob_rows(t, t.hc_inject_off, n_sites * hc * hcd)
    let head_norm <- fblob_rows(t, t.hc_head_norm_off, hcd)
    var down_blks, up_blks : array<int64>
    down_blks |> reserve(n_sites)
    up_blks |> reserve(n_sites)
    for (site in range64(n_sites)) {
        let bd = place_plane(t, planes, cur, ResidentRole.hc_down, site)
        let bu = place_plane(t, planes, cur, ResidentRole.hc_up, site)
        if (bd < 0l || bu < 0l) return "arena placement failed at mixer site {site} (the hyper-connection planes)"
        down_blks |> push(bd)
        up_blks |> push(bu)
    }
    let bhd = place_plane(t, planes, cur, ResidentRole.hc_head_down, -1l)
    let bhu = place_plane(t, planes, cur, ResidentRole.hc_head_up, -1l)
    if (bhd < 0l || bhu < 0l) return "arena placement failed at the head mixer (the hyper-connection planes)"
    let mtp_norm <- fblob_rows(t, t.mtp_hc_head_norm_off, nextn ? hcd : 0l)
    let hnorm_rows <- fblob_rows(t, t.mtp_hnorm_off, nextn ? hcd : 0l)
    var bmd = -1l
    var bmu = -1l
    if (nextn) {
        bmd = place_plane(t, planes, cur, ResidentRole.hc_head_down, c.n_layers)
        bmu = place_plane(t, planes, cur, ResidentRole.hc_head_up, c.n_layers)
        if (bmd < 0l || bmu < 0l) return "arena placement failed at the NextN head's head mixer (the hyper-connection planes)"
    }
    var mixer_sites <- [for (site in range64(n_sites)); site]
    mixer_sites |> push(hc_head_site(c))
    if (nextn) {
        mixer_sites |> push(hc_head_site(c) + 1l)
    }
    let site_fmts <- [for (site in mixer_sites); hc_site_fmts(t, site)]
    rdec_set_hc_fmts([for (f in site_fmts); int(f.down)], [for (f in site_fmts); int(f.up)])
    if (!rdec_set_hc(hc, lr, n_sites, norm_rows, inject_rows, down_blks, up_blks, head_norm, bhd, bhu, mtp_norm, bmd, bmu, hnorm_rows)) {
        return "the hyper-connection seats declined (the tier's line above)"
    }
    if (has_ple_ngram(c)) {
        let ind = ple_in_dim(c)
        let kern = c.ple_conv_kernel
        let bkey = place_plane(t, planes, cur, ResidentRole.ngram_key, -1l)
        let bval = place_plane(t, planes, cur, ResidentRole.ngram_val, -1l)
        if (bkey < 0l || bval < 0l) return "arena placement failed at the n-gram side input's planes"
        var side_norms : array<float>
        side_norms |> reserve_resize(3l * hcd)
        copy_floats(t.fblob, t.ple_nkey_off, side_norms, 0l, hcd)
        copy_floats(t.fblob, t.ple_nquery_off, side_norms, hcd, hcd)
        copy_floats(t.fblob, t.ple_nconv_off, side_norms, 2l * hcd, hcd)
        let taps <- fblob_rows(t, t.ple_conv_off, hcd * kern)
        let pf = ple_kv_fmts(t)
        if (!rdec_set_ngram(c.ple_layer, ind, ple_hist_rows(c), kern, c.ple_ngram_size, bkey, bval, side_norms, taps, int(pf.key), int(pf.val))) {
            return "the n-gram side input's seats declined (the tier's line above)"
        }
        if (!empty(t.ngram_tab)) {
            rdec_ngram_table(unsafe(addr<uint8 const?>(t.ngram_tab[0])), t.ngram_rows, t.ngram_row_bytes, t.ngram_type, t.ngram_scale,
                t.ple_mult, t.ple_head_vocab, t.ple_head_off, c.ple_ngram_size, c.ple_heads_per_ngram, c.ple_head_dim)
        }
    }
    return ""
}


//! `resident_place` for a piece of a trimmed lane's untied token table, in no baked plan: `rows` rows of `n` at element `woff`,
//! the slices of `embq` / `embs` that hold them in device layout placed as they sit
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def private resident_place_packed(t : Model; f : KqFmt; woff, n, rows : int64) : int64 {
    let at = dev_rows_bytes(f, n, (woff - trim_emb_region(t).off) / n)
    let b = dev_rows_bytes(f, n, rows)
    if (at.q + b.q > long_length(t.embq) || at.s + b.s > long_length(t.embs)) {
        panic("dasLLAMA: the trimmed lane's token table holds {long_length(t.embq)} + {long_length(t.embs)} bytes, rows at {woff} want {at.q + b.q} + {at.s + b.s} - the lane is corrupt, delete it to re-mint")
    }
    unsafe {
        return rdec_place(temp_array(addr<uint8 const?>(t.embq[at.q]), b.q, type<uint8>), temp_array(addr<uint8 const?>(t.embs[at.s]), b.s, type<uint8>), n, rows, int(f))
    }
}

//! a token table placed whole in its format's arena a piece at a time (the host's temporaries stay bounded), each piece
//! behind the one before - the gather reads the table as one run of blocks; its first block, -1 where a piece did not land so
def private resident_place_table(t : Model; tbl : ResidentPlane; disk : bool = false; packed : bool = false) : int64 {
    var b0 = -1l
    var row = 0l
    while (row < tbl.rows) {
        let prows = min(TABLE_PIECE_ROWS, tbl.rows - row)
        let b = (packed ? resident_place_packed(t, tbl.f, tbl.off + row * tbl.n, tbl.n, prows)
            : resident_place(t, tbl.f, tbl.off + row * tbl.n, tbl.n, prows, -1l, disk))
        if (row == 0l) {
            b0 = b
        }
        return -1l if (b < 0l || b != b0 + kq_blocks_for(tbl.n, row, tbl.f))
        row += prows
    }
    return b0
}

//! the device gather's announce: the token rows of every token command gather off `src`
def resident_emb_gather_say(src : string) {
    to_log(LOG_INFO, "dasLLAMA: resident driver - the token rows gather on the device off {src} for the prefill window, the one-row step, the N-row command and the NextN draft and verify (the server's token_table = host, set_token_table, set_gpu_resident_embed, or DASLLAMA_VK_GPU_EMBED=0 where no word names the home, keep the host embed)\n")
}

//! a hyper-connection model's announce: its N-row command's rows gather off `src`, every other command's stay the host's
def resident_emb_rows_say(src : string) {
    to_log(LOG_INFO, "dasLLAMA: resident driver - a hyper-connection model's N-row token command gathers its rows on the device off {src}; its window, its one-row step and its verify open on the host's rows (the server's token_table = host, set_token_table, set_gpu_resident_embed, or DASLLAMA_VK_GPU_EMBED=0 where no word names the home, keep the host embed)\n")
}

let EXPERT_READERS_DEFAULT = 8l      //! the expert cache's reader count the knob defaults to

//! the streamed prompt's overrides announced where they take effect, each by the spelling a user sets and the one that
//! puts it back - the pool's DMA fill, the decode meet, the rare rail's batched arm, the host-first count, the window's rows,
//! the reader count and the bundle cap; nothing where every lever stands at its default
def stream_levers_say() {
    if (!gpu_hot_dma()) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the hot expert pool's misses fill on the host (set_gpu_hot_dma, DASLLAMA_GPU_HOT_DMA=0; =1 fills by DMA on the home's copy queue)\n")
    }
    if (gpu_dec_meet()) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - a decode token's picks on a streamed layer go through the prefill's meet (set_gpu_dec_meet, DASLLAMA_GPU_DEC_MEET=1; =0 takes the one-row host step)\n")
    }
    if (!rare_batched_on()) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the one-pass lane runs the rows core a row (set_rare_batched, DASLLAMA_RARE_BATCHED=0; =1 runs the batched expert cores)\n")
    }
    let host_first = moe_host_first_pin() >= 0l ? moe_host_first_pin() : g_env_engine.moe_host_first
    if (host_first > 0l) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the meet hands the host its {host_first} rarest experts before the device claims (set_moe_host_first, DASLLAMA_MOE_HOST_FIRST={host_first}; 0 lets the sides claim at their own pace)\n")
    }
    if (!pf_window_rows_unasked()) {
        let asked = pf_window_rows_pin() > 0l ? pf_window_rows_pin() : g_env_gpu.gpu_pf_rows
        to_log(LOG_INFO, "dasLLAMA: resident driver - the prompt window is {pf_window_rows()} rows (set_pf_window_rows_pin, DASLLAMA_GPU_PF_ROWS={asked}: rounded down to a multiple of {PF_WINDOW_MIN}, never under it; a recurrent model's window is the asked one on the Vulkan home where its scans run the 32-row form and on the CUDA home where they run the chunked form, 4096 rows elsewhere; unasked, the plan picks {PF_ROWS_WIDE} where it fits with its scratch, else {PF_ROWS_DEFAULT})\n")
    }
    if (g_env_vulkan.expert_readers != EXPERT_READERS_DEFAULT) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the expert cache reads with {g_env_vulkan.expert_readers} reader threads (DASLLAMA_EXPERT_READERS={g_env_vulkan.expert_readers}; 0 reads on the calling thread, {EXPERT_READERS_DEFAULT} is the default)\n")
    }
    if (g_env_vulkan.vk_xf_bundle > 0l) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the expert chain's bundle is capped at {min(g_env_vulkan.vk_xf_bundle, 32l)} experts (DASLLAMA_VK_XF_BUNDLE={g_env_vulkan.vk_xf_bundle}, held to 32 at most; 0 = a sixteenth of the layer's experts)\n")
    }
}

//! the host embed's announce where the pin or the knob turned the gather off on a model whose ids seat (`seat`) would take it
def resident_emb_pin_say(c : Config; seat : bool) {
    return if (resident_gpu_embed() || !(seat || c.hyper_conn))
    to_log(LOG_WARNING, "dasLLAMA: resident driver - the host embeds every token row as asked (the server's token_table = host, set_token_table, set_gpu_resident_embed, DASLLAMA_VK_GPU_EMBED=0)\n")
}

//! why the host embeds `t`'s token rows, "" where the table's gather armed (`resident_arm_emb`)
def private resident_emb_arm_or_why(t : Model; plan : ResidentPlan; ple_tbl_placed : bool; bcls, bemb : int64) : string {
    return resident_arm_emb(t, plan, ple_tbl_placed, bcls, bemb) if (resident_emb_plan_want(t.config, plan.host_layers))
    return "the host embeds every token row as asked" if (!resident_gpu_embed())
    return "a hyper-connection model with experts on the host steps a row at a time, on the host's rows" if (resident_emb_gather_want(t.config))
    return "the {moe_gpu_home_word()} home's commands gather no token row for this model"
}

//! a token command gathers its row off the token id: the table sits on the card, and no routed layer's split command opens
//! on the host's row
def private rdec_row_gathers() : bool => g_rdec_emb_gpu && !g_rdec_experts_host

[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#token-table-page-touch")]
def private rdec_touch_host_table(t : Model) {
    return if (t.image_map == null || rdec_row_gathers())
    touch_token_table(t.embq, t.embs, !g_env_engine.prefetch_image)
}

//! the token-table gather armed off the plane that holds the table - a tied table's classifier plane `bcls`, an untied one's own
//! `bemb` - for the ids prefill and the one-row command, or for a hyper-connection model's N-row command; "" where it armed,
//! else why the host embeds, logged
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def private resident_arm_emb(t : Model; plan : ResidentPlan; ple_tbl_placed : bool; bcls, bemb : int64) : string {
    let c = t.config
    let tied = c.shared_weights && (t.cls_q8 || cls_kq(t))
    let emb = resident_emb_plane(t)
    let f = tied ? t.emb_fmt : emb.f
    var why = ""
    if (has_ple(c) && !(ple_tbl_placed && rdec_ple_proj_on())) {
        why = "the per-layer-embedding pre-step's table or projection stays on the host, and it wants both gathers in one place"
    } elif (!tied && !emb.on) {
        why = (t.planes_trimmed && g_vk_bake == VkBakeMode.collect ? "a lane's mint bakes no entry for the table: its map places it off the lane's device-layout table (`embq` / `embs`)"
            : "the table has no plane the device gathers off (`resident_emb_plane`)")
    } elif (!tied && plan.emb_bytes == 0l) {
        why = "the table's own plane does not fit the room left past the weights and the K/V at this context"
    } elif (!tied && bemb < 0l) {
        why = "the table's plane found no arena run"
    } elif (!rdec_set_emb(tied ? bcls : bemb, int(f), c.embed_scale)) {
        why = "the device has no gather class for the table's format {f}"
    }
    if (!empty(why)) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the host embeds every token row: {why}\n")
        return why
    }
    let src = "the {tied ? "tied classifier" : "table's own"} {f} plane"
    if (c.hyper_conn) {
        resident_emb_rows_say(src)
    } else {
        resident_emb_gather_say(src)
    }
    return ""
}

// a plane's activation-quant form: 0 = Q8_0 per-32, 1 = Q8_K superblock
def private rdec_quant_class(f : KqFmt) : int => kq_sb(f) ? 1 : 0

def private resident_plane_ok_at(f : KqFmt; width : int64) : bool => resident_plane_ok(f) && kq_rows_ok(width, f)

def private resident_layer_fmts(t : Model; l : int64) : tuple<fq : KqFmt; fk : KqFmt; fv : KqFmt; fo : KqFmt; f1 : KqFmt; f3 : KqFmt; f2 : KqFmt> {
    return (fq = fmt_at(t.wq_fmt, l), fk = fmt_at(t.wk_fmt, l), fv = fmt_at(t.wv_fmt, l),
            fo = fmt_at(t.wo_fmt, l), f1 = fmt_at(t.w1_fmt, l), f3 = fmt_at(t.w3_fmt, l),
            f2 = fmt_at(t.w2_fmt, l))
}

var private g_rdec_decline_reason : string   //! the last decline's text, for a test that skips on a memory decline and fails on any other
var private g_rdec_memory_decline = false

//! The whole-model driver's decline line: the reason, and that the load fails on it.
[cold_path]
def rdec_decline_say(reason : string; memory : bool = false) {
    g_rdec_decline_reason = reason
    g_rdec_memory_decline = memory
    to_log(LOG_WARNING, "dasLLAMA: resident driver declined - {reason}; {rdec_fallback_words()}\n")
}

//! what follows a model the whole-model driver declined: the load fails, on every discrete home
def rdec_fallback_words() : string => "the load fails"

//! why the whole-model driver does not serve the last loaded model ("" when it armed, or no tier was asked for): its decline, or why it was never attempted
def gpu_resident_decline_() : string => g_rdec_decline_reason

//! true when the last decline was the residency plan not fitting the card - the remedy is a shorter context or a smaller file, not a driver fix
def moe_gpu_resident_memory_decline() : bool => g_rdec_memory_decline

[cold_path]
def private rdec_decline(reason : string) : bool {
    rdec_decline_say(reason)
    moe_gpu_drop_model_state()   //! whatever the upload placed before declining leaves the device: no later model inherits a half-upload
    return false
}

def private name_list_add(var names : string&; on : bool; name : string) {
    if (on) {
        names = empty(names) ? name : "{names}, {name}"
    }
}

//! The model features the whole-model driver has no arm for, as a comma-separated list; "" when
//! it serves every feature the config carries. The list is the decline reason a user reads.
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def resident_unserved_features(c : Config) : string {
    var names = ""
    name_list_add(names, c.attn_qkv_bias && !rdec_bias_installed(), "attention qkv bias")
    name_list_add(names, c.attn_sinks && !rdec_sinks_installed(), "attention sinks")
    name_list_add(names, c.attn_sinks && rdec_sinks_installed() && c.head_size != 64l, "attention sinks at head size {c.head_size} (the sink stamps serve 64)")
    name_list_add(names, c.attn_sinks && rdec_sinks_installed() && c.head_size == 64l && c.head_size_swa != 0l && c.head_size_swa != 64l,
        "attention sinks at head size {c.head_size_swa} on the sliding layers (the sink stamps serve 64)")
    name_list_add(names, c.attn_sinks && rdec_sinks_installed() && (c.q_gated || c.attn_logit_softcap != 0.0),
        "attention sinks under gated attention or a logit softcap (the sink stamps serve the plain flash tile)")
    name_list_add(names, c.moe_dense_shexp && !rdec_moe_installed(), "dense shared expert")
    name_list_add(names, has_ple(c) && !rdec_ple_installed(), "per-layer embeddings")
    name_list_add(names, c.q_gated && !c.qk_norm, "gated attention without qk-norm")
    name_list_add(names, c.rope_dim > 0l && c.rope_dim != c.head_size && !c.qk_norm, "partial rotary ({c.rope_dim} of {c.head_size}) without qk-norm")
    if (c.n_expert > 0l) {
        let host = resident_hc_routed(c)
        name_list_add(names, c.moe_gate != MoeGate.softmax && c.moe_gate != MoeGate.softmax_weight, "a {c.moe_gate} router")
        name_list_add(names, c.moe_exp_probs, "an expert selection bias")
        name_list_add(names, !host && c.n_expert > RDEC_EXPERTS_MAX, "{c.n_expert} experts (the select kernels reach {RDEC_EXPERTS_MAX})")
        name_list_add(names, c.n_expert_used > 64l, "{c.n_expert_used} routed experts (the slot metas hold 64)")
    }
    name_list_add(names, c.hyper_conn && !rdec_hc_installed(), "hyper-connection residual (qwen4exp) - the tier installed no hyper-connection seats")
    name_list_add(names, c.hyper_conn && c.n_expert == 0l, "hyper-connection residual on a dense model (the chain serves the routed form)")
    return names
}

//! The decline reason for a MoE layer's shared expert triple - its formats on the dense rail, one
//! feed form for gate and up, the down plane's block multiple - or "" when the driver serves it.
def private resident_shexp_decline(t : Model; l : int64) : string {
    let c = t.config
    if (c.moe_dense_shexp) {
        let lf = resident_layer_fmts(t, l)
        if (l >= long_length(t.w1_offs) || t.w1_offs[l] < 0l || t.w3_offs[l] < 0l || t.w2_offs[l] < 0l) {
            return "layer {l} lacks its dense shared expert's planes"
        }
        if (!resident_plane_ok(lf.f1) || !resident_plane_ok(lf.f3) || !resident_plane_ok(lf.f2)) {
            return "layer {l}'s dense shared expert carries a format ({lf.f1}/{lf.f3}/{lf.f2}) the dense rail does not serve"
        }
        if (rdec_quant_class(lf.f1) != rdec_quant_class(lf.f3)) {
            return "layer {l}'s dense shared expert mixes activation-quant forms ({lf.f1}/{lf.f3})"
        }
        return ""
    }
    if (c.n_ff_shexp <= 0l) return ""
    let s1 = shexp_plane(t, l, 1).f
    let s3 = shexp_plane(t, l, 3).f
    let s2 = shexp_plane(t, l, 2).f
    if (!resident_plane_ok(s1) || !resident_plane_ok(s3) || !resident_plane_ok(s2)) {
        return "layer {l}'s shared expert carries a format ({s1}/{s3}/{s2}) the dense rail does not serve"
    }
    if (rdec_quant_class(s1) != rdec_quant_class(s3)) {
        return "layer {l}'s shared expert gate and up planes mix activation-quant forms ({s1}/{s3}) - one feed serves both"
    }
    if (!kq_rows_ok(c.n_ff_shexp, s2)) {
        return "layer {l}'s shared width {c.n_ff_shexp} is not a block multiple of its down plane's format {s2}"
    }
    return ""
}

//! why routed layer `l`'s expert stacks do not ride the device's routed block, or ""
def private resident_expert_stack_decline(t : Model; l : int64) : string {
    let c = t.config
    let fe1 = expert_fmt(t, t.we1_fmt, l)
    let fe3 = expert_fmt(t, t.we3_fmt, l)
    let fe2 = expert_fmt(t, t.we2_fmt, l)
    if (c.moe_exps_bias && kq_sb(fe2)) {
        return "layer {l}'s biased expert stacks feed a K-quant down plane ({fe2}) - the biased act has no Q8_K form"
    }
    if (!rdec_moe_ok(int(fe1), int(fe3), int(fe2))) {
        return "layer {l}'s expert formats {fe1}/{fe3}/{fe2} are outside the resident MoE block's tile families (the f16-fed cm2 or KHR tiles, the Q8-fed batch tiles)"
    }
    if (kq_sb(fe1) != kq_sb(fe3)) {
        return "layer {l}'s expert gate and up stacks mix activation-quant forms ({fe1}/{fe3}) - one feed serves both"
    }
    if (!kq_rows_ok(c.n_ff_exp, fe2)) {
        return "layer {l}'s expert width {c.n_ff_exp} is not a block multiple of its down plane's format {fe2}"
    }
    return ""
}

[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split")]
//! Why layer `l` keeps the whole-model driver off the model - "" when the driver serves the layer's
//! shape (its planes placed, its own K/V, a head the attention kernels stage).
def resident_layer_decline(t : Model; l : int64) : string {
    let c = t.config
    if (layer_is_moe(t, l)) {
        if (!resident_hc_routed(c)) {   // the host's routed chain reads the CPU planes in any format
            let stack_why = resident_expert_stack_decline(t, l)
            if (!empty(stack_why)) return stack_why
        }
        let shexp_why = resident_shexp_decline(t, l)
        if (!empty(shexp_why)) return shexp_why
    } elif (c.n_expert > 0l && l >= c.n_layer_dense_lead) {
        return "layer {l} lacks an expert plane"
    } else {
        let lf = resident_layer_fmts(t, l)
        if (!rdec_can_mix_site_forms() && rdec_quant_class(lf.f1) != rdec_quant_class(lf.f3)) return "layer {l} mixes activation-quant forms (ffn gate/up {lf.f1}/{lf.f3})"
    }
    if (layer_is_recurrent(c, l)) {
        if (l >= long_length(t.dnqkv_offs) || t.dnqkv_offs[l] < 0l || t.dngate_offs[l] < 0l || t.dnout_offs[l] < 0l) {
            return "layer {l} lacks a deltanet plane"
        }
        let fqkv = fmt_at(t.dnqkv_fmt, l)
        let fz = fmt_at(t.dngate_fmt, l)
        if (!resident_plane_ok_at(fqkv, c.dim) || !resident_plane_ok_at(fz, c.dim)) {
            return "layer {l}'s deltanet qkv/z planes carry a format ({fqkv}/{fz}) the resident GEMVs do not serve at width {c.dim}"
        }
        if (!rdec_can_mix_site_forms() && rdec_quant_class(fqkv) != rdec_quant_class(fz)) {
            return "layer {l}'s deltanet qkv and z planes mix activation-quant forms ({fqkv}/{fz}) - one x feed serves both"
        }
        let fout = fmt_at(t.dnout_fmt, l)
        if (!resident_plane_ok_at(fout, c.ssm_d_inner)) {
            return "layer {l}'s deltanet out plane carries a format ({fout}) the resident GEMVs do not serve at width {c.ssm_d_inner}"
        }
        if (!t.dn_ba_f32 && (t.dnbeta_offs[l] < 0l || t.dnalpha_offs[l] < 0l)) return "layer {l} lacks its beta/alpha planes"
        let fbeta = fmt_at(t.dnbeta_fmt, l)
        let falpha = fmt_at(t.dnalpha_fmt, l)
        if (!t.dn_ba_f32 && (!resident_plane_ok_at(fbeta, c.dim) || !resident_plane_ok_at(falpha, c.dim))) {
            return "layer {l}'s beta/alpha planes carry a format ({fbeta}/{falpha}) the resident GEMVs and window tiles do not serve at width {c.dim}"
        }
        if (!rdec_dn_installed()) return "layer {l} is recurrent and the tier installed no deltanet seats for the whole-model driver"
        return ""
    }
    return resident_attn_layer_decline(t, l)
}

//! `resident_layer_decline`'s attention-layer half: its own or a donor's K/V, its q/k/v planes, a head the kernels stage, one feed form
def private resident_attn_layer_decline(t : Model; l : int64) : string {
    let c = t.config
    if (l >= long_length(t.kv_src) || l >= long_length(t.wq_offs)) return "layer {l} lacks a q/k plane"
    let kvsh = t.kv_src[l] != l   //! a shared-KV layer projects Q only and reads its donor's rows (the donor sits below it)
    if (kvsh && t.kv_src[l] > l) return "layer {l} shares layer {t.kv_src[l]}'s K/V, a layer above it"
    if (kvsh && !rdec_can_share_kv()) return "layer {l} shares layer {t.kv_src[l]}'s K/V, and this home projects every layer's k and v"
    if (t.wq_offs[l] < 0l || (!kvsh && t.wk_offs[l] < 0l)) return "layer {l} lacks a q/k plane"
    if (!kvsh && t.wv_offs[l] < 0l && !resident_v_from_k(c, l)) return "layer {l} lacks a v plane"
    let hs = layer_head_size(c, l)
    if (hs % 32l != 0l || (hs > 256l && hs != 512l)) return "layer {l} head size {hs} (the attention kernels take 32-multiples up to 256, and 512)"
    let lf = resident_layer_fmts(t, l)
    let cq = rdec_quant_class(lf.fq)
    if (!rdec_can_mix_site_forms() && !kvsh && (cq != rdec_quant_class(lf.fk) || (!resident_v_from_k(c, l) && cq != rdec_quant_class(lf.fv)))) {
        return "layer {l} mixes activation-quant forms (qkv {lf.fq}/{lf.fk}/{lf.fv})"
    }
    return ""
}

//! layer `l` attends over K/V rows of its own on the mirror: an attention layer that shares no donor's
def private layer_owns_kv(t : Model; l : int64) : bool => !layer_is_recurrent(t.config, l) && t.kv_src[l] == l

//! layer `l` has no v plane and takes V off its k row (gemma-4's global layers)
def resident_v_from_k(c : Config; l : int64) : bool => l < 64l && ((c.v_from_k_mask >> uint64(l)) & 1ul) != 0ul

def private resident_upload_dn_ba(t : Model; n_recurrent : int64) {
    let c = t.config
    let dim = c.dim
    let nvh = c.ssm_dt_rank
    var rows : array<float>
    rows |> reserve_resize(n_recurrent * 2l * nvh * dim)
    var at = 0l
    for (l in range64(c.n_layers)) {
        continue if (!layer_is_recurrent(c, l))
        copy_floats(t.fblob, t.dn_betaf_off + l * dim * nvh, rows, at, nvh * dim)
        at += nvh * dim
        copy_floats(t.fblob, t.dn_alphaf_off + l * dim * nvh, rows, at, nvh * dim)
        at += nvh * dim
    }
    rdec_upload_dn_ba(rows)
    delete rows
}

def private resident_bias_off(c : Config; l : int64) : int64 {
    var off = 0l
    for (i in range64(l)) {
        off += layer_qd(c, i) + 2l * layer_kv_dim(c, i)
    }
    return off
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_ATTN.md#vk-attn-planes")]
def private resident_upload_bias(t : Model) {
    let c = t.config
    var rows : array<float>
    rows |> reserve_resize(resident_bias_off(c, c.n_layers))
    for (l in range64(c.n_layers)) {
        continue if (layer_is_recurrent(c, l))
        let qd = layer_qd(c, l)
        let kvd = layer_kv_dim(c, l)
        let off = resident_bias_off(c, l)
        copy_floats(t.bq, l * qd, rows, off, qd)
        copy_floats(t.bk, l * kvd, rows, off + qd, kvd)
        copy_floats(t.bv, l * kvd, rows, off + qd + kvd, kvd)
    }
    rdec_upload_bias(rows)
    delete rows
}

def private resident_upload_sinks(t : Model) : bool {
    let c = t.config
    var rows : array<float>
    rows |> reserve_resize(c.n_layers * c.n_heads)
    copy_floats(t.fblob, t.sinks_off, rows, 0l, c.n_layers * c.n_heads)
    let ok = rdec_upload_sinks(rows)
    delete rows
    return ok
}

//! the global rope class's rotary width: the config's head size (the global class's), or rope_dim on a partial-rope model
def private resident_rot(c : Config) : int64 => c.rope_dim > 0l ? c.rope_dim : c.head_size

//! the sliding class's rotary width: its own head size (a partial-rope model has one class)
def private resident_rot_swa(c : Config) : int64 => c.head_size_swa > 0l ? c.head_size_swa : c.head_size

//! a position's cos/sin plane for the resident kernels: the global class's row (cos[half] + sin[half]),
//! then the sliding class's where the two rope differently (`has_dual_rope`); a layer reads its class's row at its `cbase`
def private resident_cos_elems(c : Config) : int64 => resident_rot(c) + (has_dual_rope(c) ? resident_rot_swa(c) : 0l)

//! one attention layer's geometry record for the driver; `mir_base` and `mir_slab` are its seat in the mirror (`resident_mirror_slabs`)
def private resident_layer_geom(t : Model; l, mir_base, mir_slab, ring : int64) : RdecLayerGeom {
    let c = t.config
    let sliding = layer_is_sliding(c, l)
    let swa_row = sliding && has_dual_rope(c)
    let vfk = resident_v_from_k(c, l)
    return RdecLayerGeom(hs = layer_head_size(c, l), qd = layer_qd(c, l), kvd = layer_kv_dim(c, l),
        hid = resident_dense_width(t, l), rot = swa_row ? resident_rot_swa(c) : resident_rot(c),
        window = sliding ? c.sliding_window : 0l, ring = ring, mir_base = mir_base, mir_slab = mir_slab,
        cbase = swa_row ? resident_rot(c) : 0l, boff = resident_bias_off(c, l),
        pre_post = c.pre_post_norm, gelu = c.ffn_act == FfnAct.gelu,
        vfk = vfk, vnorm = c.v_norm && !vfk,
        out_scale = c.layer_out_scale ? t.fblob[t.out_scale_off + l] : 1.0,
        kv_shared = t.kv_src[l] != l, attn_cap = c.attn_logit_softcap,
        moe_g4 = c.moe_dense_shexp && layer_is_moe(t, l))
}

struct private ImageRow {
    name : string
    plane_count : int64
    file_bytes : int64
    device_bytes : int64
}

//! The device-side twin of the load report: every plane the whole-model driver uploads, per
//! format, as bytes in the file's own blocks against bytes in the device planes, biggest overhead
//! first, then the KV mirror and scratch the plan adds at this context.
def private log_resident_image(planes : array<ResidentPlane>; plan : ResidentPlan; seq_cap : int64) {
    var rows : table<int; ImageRow>
    var file_total = 0l
    var device_total = 0l
    for (pl in planes) {
        let fi = int(pl.f)
        var r = rows[fi]
        r.name = "{pl.f}"
        r.plane_count++
        r.file_bytes += kq_disk_bytes(pl.f, pl.n * pl.rows)
        r.device_bytes += moe_gpu_plane_bytes(pl.n, pl.rows, fi)
        rows[fi] = r
        file_total += kq_disk_bytes(pl.f, pl.n * pl.rows)
        device_total += moe_gpu_plane_bytes(pl.n, pl.rows, fi)
    }
    var sorted : array<ImageRow>
    for (v in values(rows)) {
        sorted |> emplace(ImageRow(name = clone_string(v.name), plane_count = v.plane_count, file_bytes = v.file_bytes, device_bytes = v.device_bytes))
    }
    sorted |> sort() <| cmp_by(-(_.device_bytes - _.file_bytes))
    to_log(LOG_INFO, "dasLLAMA: resident image: {file_total >> 20l} MB in the file's blocks -> {device_total >> 20l} MB on device ({mb_delta(device_total, file_total)}) over {long_length(planes)} planes; KV mirror {plan.kv_bytes >> 20l} MB at ctx {seq_cap}, scratch {plan.scratch_bytes >> 20l} MB\n")
    for (r in sorted) {
        to_log(LOG_INFO, "dasLLAMA: resident image:   {r.name} x{r.plane_count}: {r.file_bytes >> 20l} MB -> {r.device_bytes >> 20l} MB ({mb_delta(r.device_bytes, r.file_bytes)})\n")
    }
    delete sorted
    delete rows
}

var private g_resident_upload_fault = false
let RESIDENT_UPLOAD_FAULT = "the fixture's upload fault (set_resident_upload_fault)"

//! The fixture seam: while on, every whole-model upload declines after the plan accepted it - the gap the mapped-lane guard
//! (`trimmed_lane_unarmed_panic`) refuses at load
//! the fixture's upload fault `set_resident_upload_fault` last set - a cell restores it
def resident_upload_fault() : bool => g_resident_upload_fault

def set_resident_upload_fault(on : bool) {
    g_resident_upload_fault = on
}

//! A planes-trimmed lane carries no planar families for the CPU, so a mapped one the whole-model driver did
//! not arm for is refused here, at its load, by name - never at its first CPU forward
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-shared-device")]
def private trimmed_lane_unarmed_panic(lane, why : string) {
    vulkan_bake_disarm()
    let named = empty(lane) ? "a mapped planes-trimmed vulkan lane" : "'{lane}', a planes-trimmed vulkan lane,"
    panic("dasLLAMA: {named} loaded and the whole-model driver did not arm for it ({empty(why) ? "the tier did not attempt it" : why}) - the lane carries no planar families for the CPU; give the driver the room or the knobs it declined on")
}

//! the arm's decline of an E-series model whose projection is not the discrete home's form
let PLE_PROJ_FORM_WHY = "the per-layer-embedding projection is not the discrete home's f16 rows (`ple16blob`): the model was built for another home"

//! the arm's decline of a routed model whose router rows are not the discrete home's form
let ROUTER_FORM_WHY = "the router rows are not the discrete home's f16 rows (`router16blob`): the model was built for another home"

var private g_ple_rows_lent : array<uint16>   //! a live re-arm's projection rows, read off its gguf for the one walk
var private g_router_rows_lent : array<uint16>   //! a live re-arm's router rows, read off its gguf for the one walk

//! `rows` - the projection's f16 rows a live re-arm read off its gguf - seated by the next arm of a model that holds none
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-live-load")]
def resident_ple_rows_lend(var rows : array<uint16>) {
    delete g_ple_rows_lent
    g_ple_rows_lent <- rows
}

//! `rows` - the router's f16 rows a live re-arm read off its gguf - seated by the next arm of a model that holds none
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-live-load")]
def resident_router_rows_lend(var rows : array<uint16>) {
    delete g_router_rows_lent
    g_router_rows_lent <- rows
}

//! the lent rows released once the walk seated them
def resident_lent_rows_drop() {
    delete g_ple_rows_lent
    delete g_router_rows_lent
}

//! one tuning knob said at the arm where it stands off its default (`off`): its spelling, its value, what it moves
[cold_path]
def private knob_say(off : bool; name, value_text, what : string) {
    if (off) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - {name}={value_text} - {what} (unset it for the default)\n")
    }
}

//! the routed rails' and the prompt meet's tuning knobs that stand off their defaults in `e` / `g`, said once an arm
[cold_path]
def private resident_knobs_say(e : EngineEnv; g : GpuTierEnv) {
    let de = EngineEnv()
    let dg = GpuTierEnv()
    knob_say(e.rare_expert_jobs != de.rare_expert_jobs, "DASLLAMA_RARE_EXPERT_JOBS", "1", "the one-pass rare rail hands the job queue a job a four-row tile of one expert")
    knob_say(e.rare_pad != de.rare_pad, "DASLLAMA_RARE_PAD", "{e.rare_pad}", "an expert's leftover of this many rows or more rides one more four-row tile padded with spare rows on the batched rare rail")
    knob_say(e.moe_rail_jobs != de.moe_rail_jobs, "DASLLAMA_MOE_RAIL_JOBS", "{e.moe_rail_jobs}", "the jobs a worker lane each pass of the host's routed sum hands the job queue")
    knob_say(e.moe_rail_staged != de.moe_rail_staged, "DASLLAMA_MOE_RAIL_STAGED", "{e.moe_rail_staged}", "the host's routed sum as one staged dispatch a layer (1) or a dispatch a pass (0)")
    knob_say(e.moe_rail_expert_jobs != de.moe_rail_expert_jobs, "DASLLAMA_MOE_RAIL_EXPERT_JOBS", "1", "the host's routed sum of a decode step runs a job a pick")
    knob_say(g.gpu_pf_ride != dg.gpu_pf_ride, "DASLLAMA_GPU_PF_RIDE", "{g.gpu_pf_ride}", "a prefill call's short last window rides the layers the window before it brought up")
    knob_say(g.gpu_pf_segs_host != dg.gpu_pf_segs_host, "DASLLAMA_GPU_PF_SEGS_HOST", "1", "the segmented prefill window also serves a model whose routed experts are shared with the host")
    knob_say(g.gpu_dec_rows_ring != dg.gpu_dec_rows_ring, "DASLLAMA_GPU_DEC_ROWS_RING", "1", "a token step of several rows asks the cache ring on a ring layer")
    knob_say(g.gpu_dec_rows_hc != dg.gpu_dec_rows_hc, "DASLLAMA_GPU_DEC_ROWS_HC", "{g.gpu_dec_rows_hc}", "several streams' rows step in one token command on the hyper-connection chain with host-served experts")
    knob_say(g.gpu_dec_rows_rail != dg.gpu_dec_rows_rail, "DASLLAMA_GPU_DEC_ROWS_RAIL", "{g.gpu_dec_rows_rail}", "a token step of several rows sums this many kept picks or fewer a row at a time on the one-row rail")
    knob_say(g.gpu_pf_ring_rows != dg.gpu_pf_ring_rows, "DASLLAMA_GPU_PF_RING_ROWS", "{g.gpu_pf_ring_rows}", "the widest prompt window a cache-ring layer splits by residency")
    knob_say(g.gpu_pf_ring_share != dg.gpu_pf_ring_share, "DASLLAMA_GPU_PF_RING_SHARE", "{g.gpu_pf_ring_share}", "the percent of a window's picks the ring holds for the window to split by residency")
    knob_say(g.gpu_pf_balance != dg.gpu_pf_balance, "DASLLAMA_GPU_PF_BALANCE", "{g.gpu_pf_balance}", "how a split window shares the experts the ring does not hold between the device and the host")
    knob_say(g.gpu_pf_balance_start != dg.gpu_pf_balance_start, "DASLLAMA_GPU_PF_BALANCE_START", "{g.gpu_pf_balance_start}", "the percent of a window's experts outside the ring the device takes at the start")
    knob_say(g.gpu_pf_steal != dg.gpu_pf_steal, "DASLLAMA_GPU_PF_STEAL", "{g.gpu_pf_steal}", "a prompt window's meet lets the host take back bundles the device has queued and not begun")
    knob_say(g.gpu_xf_ahead != dg.gpu_xf_ahead, "DASLLAMA_GPU_XF_AHEAD", "{g.gpu_xf_ahead}", "the bundles of a prompt window's expert chain kept queued before a push is declined")
    knob_say(g.gpu_pf_onego != dg.gpu_pf_onego, "DASLLAMA_GPU_PF_ONEGO", "{g.gpu_pf_onego}", "the host's whole end of a meet runs as one batch on the lanes while the calling thread chains the device's group")
    knob_say(g.gpu_pf_ahead != dg.gpu_pf_ahead, "DASLLAMA_GPU_PF_AHEAD", "{g.gpu_pf_ahead}", "the experts of the next routed layer a meet lands ahead")
    knob_say(g.gpu_pf_ahead_rows != dg.gpu_pf_ahead_rows, "DASLLAMA_GPU_PF_AHEAD_ROWS", "{g.gpu_pf_ahead_rows}", "the rows a window is expected to give an expert from which it lands ahead")
    knob_say(g.gpu_pf_front != dg.gpu_pf_front, "DASLLAMA_GPU_PF_FRONT", "{g.gpu_pf_front}", "the meet's two frontiers: a bundle within this many experts of the host's is left to the host")
    knob_say(g.gpu_pf_out_early != dg.gpu_pf_out_early, "DASLLAMA_GPU_PF_OUT_EARLY", "{g.gpu_pf_out_early}", "the read of the device's sums is queued right behind the meet's last bundle")
    knob_say(g.gpu_pf_ahead_judge != dg.gpu_pf_ahead_judge, "DASLLAMA_GPU_PF_AHEAD_JUDGE", "{g.gpu_pf_ahead_judge}", "where a batch landed ahead is judged through or late: 0 = at its window's join, 1 = at the next window's opening")
    knob_say(g.gpu_pf_ahead_more != dg.gpu_pf_ahead_more, "DASLLAMA_GPU_PF_AHEAD_MORE", "{g.gpu_pf_ahead_more}", "a second batch lands ahead for a layer while the device still computes its window")
    knob_say(g.gpu_xf_combine != dg.gpu_xf_combine, "DASLLAMA_GPU_XF_COMBINE", "{g.gpu_xf_combine}", "a bundle of a prompt window's expert chain combines in one kernel launch")
    knob_say(g.gpu_pf_tail != dg.gpu_pf_tail, "DASLLAMA_GPU_PF_TAIL", "{g.gpu_pf_tail}", "the experts past the device's share are a tail both sides work, the device with this many bundles in flight at most")
    knob_say(g.gpu_ring_seed_heat != dg.gpu_ring_seed_heat, "DASLLAMA_GPU_RING_SEED_HEAT", "1", "a fill of the ring from the ranked profile also sets each expert's pick heat from its rank")
    knob_say(g.gpu_ring_cool != dg.gpu_ring_cool, "DASLLAMA_GPU_RING_COOL", "{g.gpu_ring_cool}", "the half-life, in decode tokens, of a ring layer's expert pick heat")
    knob_say(g.gpu_ring_offers != dg.gpu_ring_offers, "DASLLAMA_GPU_RING_OFFERS", "{g.gpu_ring_offers}", "the misses a layer's token step offers the cache ring")
}

//! Reserve arenas + place every dense plane + wire the resident decode driver. Returns false (and
//! leaves the driver unarmed) if the model is not a servable dense shape or does not fit at seq_cap;
//! every decline logs its reason through `rdec_decline`.
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def resident_upload(t : Model; seq_cap : int64; rkdt : KVDtype; plan : ResidentPlan) : bool {   // nolint:STYLE037,STYLE038 — all-or-nothing arm: one reject per unsupported family feature, no seam
    rdec_set_active(false)
    g_rdec_emb_gpu = false
    g_rdec_hc_rows_gather = false
    g_rdec_head_armed = false
    rdec_block_caps_forget()
    rdec_ple_proj_set(false)
    g_rdec_pass_said |> clear()
    g_rdec_seg_declined |> clear()
    g_rdec_seg_pass_said |> clear()
    g_rdec_scratch_said |> clear()
    g_rdec_peel_declined |> clear()
    g_rdec_head_warm_decline_said = false
    g_rdec_pool_head_decline_said = false
    g_rdec_assist_cap_said = false
    set_gpu_cpu_pass_reasons([for (k in type<RdecPass>); "{k}"], [for (k in type<RdecPass>); rdec_pass_words(k)])
    let gate_why = g_resident_upload_fault ? RESIDENT_UPLOAD_FAULT : resident_decline_reason(t)
    if (!empty(gate_why)) return rdec_decline(gate_why)
    let c = t.config
    let n_recurrent = recurrent_layer_count(c)
    let host_layers = plan.host_layers
    let host_experts = host_layers > 0l
    let dim = c.dim
    let neox = c.rope_neox
    let cls_fmt = c.shared_weights ? t.emb_fmt : t.wcls_fmt
    // the class maxima size the driver's scratch; each layer's own geometry rides its registration
    let (qd, kvd, hs) = resident_attn_maxima(c)
    let head_why = c.n_layer_nextn > 0l ? resident_head_decline(t) : ""
    let head = c.n_layer_nextn > 0l && empty(head_why)
    if (!empty(head_why)) return rdec_decline(head_off_refusal(head_why))
    var inscope slabs <- resident_mirror_slabs(t, seq_cap, rkdt, resident_slab_cap_units(rkdt, g_rdec_regions_want), head)
    let cos_elems = resident_cos_elems(c)
    let dng = rdec_dn_geom(t)
    if (rdec_dn_state_f16_served()) {
        dn_state_f32_say(t, "dasLLAMA: resident driver", moe_gpu_home_word())
    }
    // tally arena blocks per format
    var need : table<int; int64>
    var inscope planes <- resident_planes(t, dng, plan.ple_tbl_bytes > 0l, plan.emb_bytes > 0l, host_layers)
    var cur = 0
    let n_moe = resident_moe_layers(t)
    for (pl in planes) {
        if (!kq_rows_ok(pl.n, pl.f)) {
            let why = "a fmt {int(pl.f)} plane's row length {pl.n} is not a block multiple"
            delete need
            return rdec_decline(why)
        }
        let fi = int(pl.f)
        need[fi] = (need?[fi] ?? 0l) + kq_blocks_for(pl.n, pl.rows, pl.f)
    }
    log_resident_image(planes, plan, seq_cap)
    var reserve_ok = true
    for (fmt, blocks in keys(need), values(need)) {
        if (!rdec_reserve(fmt, blocks)) {
            to_log(LOG_WARNING, "dasLLAMA: resident driver - arena reserve failed (fmt {fmt}, {blocks} blocks)\n")
            reserve_ok = false
        }
    }
    delete need
    if (!reserve_ok) return rdec_decline("an arena reserve failed (the formats above)")
    let rot = resident_rot(c)
    set_rdec_nv4_fp4_query(c.kv_trained_nvfp4)
    if (!rdec_prepare(c.n_layers, c.n_layers - n_recurrent, dim, qd, kvd, hs, c.n_heads, resident_hidden(t), c.vocab_size, seq_cap, neox,
                      c.norm_eps, c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(hs)), c.qk_norm,
                      int(rkdt), c.q_gated, rot, dng, slabs.units, slabs.n_slabs, cos_elems, g_rdec_regions_want, rdec_carry_planned(c), head, rdec_verify_rows_want(t))) {
        return rdec_decline("the device prepare declined (a kernel class or the mirror range - the tier's line above)")
    }
    let qsa_why = resident_upload_qsa(t, seq_cap)
    if (!empty(qsa_why)) return rdec_decline(qsa_why)
    rdec_note_weight_bytes(plan.weight_bytes)
    let sh_gated = router_gate_row(c)
    if (host_experts) {
        rdec_set_host_experts(true)
        let which = host_layers == n_moe ? "the {n_moe} routed layers' experts" : "the first {host_layers} of {n_moe} routed layers' experts"
        to_log(LOG_INFO, "dasLLAMA: resident driver - {which} serve on the host: the token command splits at each such block, the device holds every other plane\n")
    }
    if (n_moe > 0l && !resident_prepare_moe(t, n_moe, sh_gated)) {
        return rdec_decline("the MoE seats declined (the tier's line above)")
    }
    if (n_recurrent > 0l && dng.ba_f32) {
        resident_upload_dn_ba(t, n_recurrent)
    }
    if (c.attn_qkv_bias) {
        resident_upload_bias(t)
    }
    if (c.attn_sinks && !resident_upload_sinks(t)) {
        return rdec_decline("the attention sinks found no flash arm on the device (the tier's line above)")
    }
    // place + wire each layer. One quantized X image feeds each consumer group (qkv shares one,
    // gate/up another), so a group must agree on its quant form — mixed groups decline
    var mir_idx = 0l
    var rec_idx = 0l
    // per layer: its mirror slot (a shared-KV layer records its donor's), for the layers above it that share
    var mir_slots : array<int64>
    mir_slots |> reserve_resize(c.n_layers)
    let ple = has_ple(c) ? c.n_embd_per_layer : 0l
    if (ple > 0l) {
        var inscope gate_f32 <- resident_ple_f32_rows(t, false)
        var inscope proj_f32 <- resident_ple_f32_rows(t, true)
        if (!rdec_set_ple(ple, gate_f32, proj_f32)) {
            return rdec_decline("the per-layer-embedding seats declined: the width {ple} is not a 32-multiple, the f32 rows' router GEMV and act found no class, or an f32 plane passes the storage range (the tier's line above)")
        }
    }
    var ple_tbl_placed = false
    if (plan.ple_tbl_bytes > 0l) {
        //! the table sits in disk order in its own plane, outside the weights' repack: linear q8 rows, or the disk-order superblock and per-32 blocks
        let bpt0 = resident_place_table(t, take_plane(planes, cur, ResidentRole.ple_table), true)
        ple_tbl_placed = bpt0 >= 0l && rdec_set_ple_table(bpt0, int(t.ple_emb_fmt))
        if (!ple_tbl_placed) return rdec_decline("the per-layer-embedding token table found no place on the device (its arena placement or the gather rail declined)")
    }
    var bemb = -1l
    if (plan.emb_bytes > 0l) {
        let tbl = take_plane(planes, cur, ResidentRole.emb_table)
        let packed = t.planes_trimmed && g_vk_bake == VkBakeMode.slice   //! a mapped lane bakes no entry for the table: its device-layout copy in embq / embs goes up as it sits
        bemb = resident_place_table(t, tbl, false, packed)
        if (bemb < 0l) {
            to_log(LOG_WARNING, "dasLLAMA: resident driver - the token table ({tbl.f}) found no contiguous arena run; the host embeds every row\n")
        }
    }
    var router_slot = 0l
    for (l in range64(c.n_layers)) {
        var lf = resident_layer_fmts(t, l)
        let moe = layer_is_moe(t, l)
        var fb = (b1 = -1l, b3 = -1l, b2 = -1l)
        if (moe) {
            //! a layer with no shared expert keeps -1 dense blocks and takes the experts' feed form
            if (c.moe_dense_shexp) {
                fb = place_ffn(t, planes, cur, l)
                if (fb.b1 < 0l) return rdec_decline("arena placement failed at layer {l} (the dense shared expert)")
            } elif (c.n_ff_shexp > 0l) {
                lf.f1 = shexp_plane(t, l, 1).f
                lf.f3 = shexp_plane(t, l, 3).f
                lf.f2 = shexp_plane(t, l, 2).f
                fb = place_ffn(t, planes, cur, l)
                if (fb.b1 < 0l) return rdec_decline("arena placement failed at layer {l} (the shared expert)")
            } else {
                lf.f1 = expert_fmt(t, t.we1_fmt, l)
                lf.f3 = expert_fmt(t, t.we3_fmt, l)
                lf.f2 = expert_fmt(t, t.we2_fmt, l)
            }
        } else {
            fb = place_ffn(t, planes, cur, l)
            if (fb.b1 < 0l) return rdec_decline("arena placement failed at layer {l}")
        }
        if (layer_is_recurrent(c, l)) {
            let fqkv = fmt_at(t.dnqkv_fmt, l)
            let fz = fmt_at(t.dngate_fmt, l)
            let fout = fmt_at(t.dnout_fmt, l)
            let bqkv = place_plane(t, planes, cur, ResidentRole.dn_qkv, l)
            let bz = place_plane(t, planes, cur, ResidentRole.dn_z, l)
            let bout = place_plane(t, planes, cur, ResidentRole.dn_out, l)
            let bbeta = dng.ba_f32 ? -1l : place_plane(t, planes, cur, ResidentRole.dn_beta, l)
            let balpha = dng.ba_f32 ? -1l : place_plane(t, planes, cur, ResidentRole.dn_alpha, l)
            if (bqkv < 0l || bz < 0l || bout < 0l || (!dng.ba_f32 && (bbeta < 0l || balpha < 0l))) {
                return rdec_decline("arena placement failed at recurrent layer {l}")
            }
            unsafe {
                rdec_set_dn_layer(l, bqkv, bz, bout, bbeta, balpha, fb.b1, fb.b3, fb.b2, rec_idx * 2l * dng.nvh * dim,
                    int(fqkv), int(fz), int(fout), int(fmt_at(t.dnbeta_fmt, l)), int(fmt_at(t.dnalpha_fmt, l)), int(lf.f1), int(lf.f3), int(lf.f2),
                    addr<float const?>(t.fblob[t.dn_conv_off + l * c.ssm_d_conv * dng.cd]),
                    addr<float const?>(t.fblob[t.dn_norm_off + l * dng.ds]),
                    addr<float const?>(t.fblob[t.dn_a_off + l * dng.nvh]),
                    addr<float const?>(t.fblob[t.dn_dt_off + l * dng.nvh]))
            }
            rec_idx++
            if (moe) {
                let eb = resident_place_experts_or_host(t, planes, cur, l, router_slot, host_layers)
                if (!eb.ok) return rdec_decline("arena placement failed at recurrent layer {l} (the expert stacks)")
                let ef = resident_expert_fmts(t, l)
                rdec_set_moe_experts(l, router_slot, eb.be1, eb.be3, eb.be2, ef.f1, ef.f3, ef.f2)
                router_slot++
            }
            continue
        }
        //! a shared-KV layer attends over its donor's mirror rows: its record carries the donor's seat and no mirror slot of its own
        let kvsh = t.kv_src[l] != l
        let g = resident_layer_geom(t, l, slabs.base[l], slabs.slab[l], resident_layer_ring(t, l, seq_cap))
        mir_slots[l] = kvsh ? mir_slots[t.kv_src[l]] : mir_idx
        let bq = place_plane(t, planes, cur, ResidentRole.q, l)
        let bk = kvsh ? -1l : place_plane(t, planes, cur, ResidentRole.k, l)
        let bv = (g.vfk || kvsh) ? -1l : place_plane(t, planes, cur, ResidentRole.v, l)
        let bo = place_plane(t, planes, cur, ResidentRole.o, l)
        // a placement can fail (arena exhausted); fail closed to the CPU loop rather than wire a -1 block
        if (bq < 0l || (!kvsh && bk < 0l) || (!g.vfk && !kvsh && bv < 0l) || bo < 0l) return rdec_decline("arena placement failed at layer {l}")
        if (moe) {
            let eb = resident_place_experts_or_host(t, planes, cur, l, router_slot, host_layers)
            if (!eb.ok) return rdec_decline("arena placement failed at layer {l} (the expert stacks)")
            let ef = resident_expert_fmts(t, l)
            rdec_set_moe_layer(l, mir_idx, router_slot, bq, bk, bv, bo, fb.b1, fb.b3, fb.b2, eb.be1, eb.be3, eb.be2,
                int(lf.fq), int(lf.fk), int(lf.fv), int(lf.fo), int(lf.f1), int(lf.f3), int(lf.f2), ef.f1, ef.f3, ef.f2, g)
            router_slot++
        } else {
            rdec_set_layer(l, mir_slots[l], bq, bk, bv, bo, fb.b1, fb.b3, fb.b2,
                int(lf.fq), int(lf.fk), int(lf.fv), int(lf.fo), int(lf.f1), int(lf.f3), int(lf.f2), g)
        }
        if (ple > 0l) {
            let pg = ple_plane(t, l, false)
            let pp = ple_plane(t, l, true)
            let bpg = pg.f32 ? -1l : place_plane(t, planes, cur, ResidentRole.ple_gate, l)
            let bpp = pp.f32 ? -1l : place_plane(t, planes, cur, ResidentRole.ple_proj, l)
            if ((!pg.f32 && bpg < 0l) || (!pp.f32 && bpp < 0l)) return rdec_decline("arena placement failed at layer {l} (the per-layer-embedding planes)")
            rdec_set_ple_layer(l, bpg, bpp, int(pg.f), int(pp.f))
        }
        if (!kvsh) {
            mir_idx++
        }
    }
    if (ple > 0l) {   //! the pre-step's projection on device: the image's f16 rows uploaded as they sit
        if (!t.ple_model_f16) return rdec_decline(PLE_PROJ_FORM_WHY)
        var pnorm <- fblob_rows(t, t.ple_pnorm_off, ple)
        let all = c.n_layers * ple
        let on = empty(t.ple16blob) ? rdec_set_ple_proj(g_ple_rows_lent, pnorm, all) : rdec_set_ple_proj(t.ple16blob, pnorm, all)
        delete pnorm
        if (!on) return rdec_decline("the per-layer-embedding pre-step's projection did not seat on the device (the tier's warning above names why)")
    }
    let bcls = no_output_layer(t) ? -1l : place_plane(t, planes, cur, ResidentRole.cls, -1l)   //! an embedding model's driver ends at the final norm
    if (bcls < 0l && !no_output_layer(t)) return rdec_decline("classifier placement failed")
    rdec_set_cls(bcls, int(cls_fmt), c.final_logit_softcap, t.suppress)
    if (c.hyper_conn) {
        let hc_why = resident_upload_hc(t, planes, cur, head)
        if (!empty(hc_why)) return rdec_decline(hc_why)
    }
    g_rdec_experts_host = host_experts
    g_rdec_host_layers = host_layers
    g_rdec_mirror_slabs = slabs.n_slabs
    g_rdec_mirror_bytes = resident_mirror_bytes(t, seq_cap, rkdt, g_rdec_regions_want)
    g_rdec_ring_slack = resident_ring_bytes(t, seq_cap, rkdt, 1l) > 0l ? pf_window_rows() : 0l
    if (g_rdec_ring_slack > 0l || !gpu_kv_ring_on()) {
        kv_ring_announce(c, "resident driver", "their window plus {pf_window_rows()} rows ({resident_ring_bytes(t, seq_cap, rkdt, g_rdec_regions_want) >> 20l} MB of the mirror)")
    } elif (!rdec_can_ring_kv()) {
        kv_ring_announce(c, "resident driver", "", "the home keeps flat slabs")
    }
    if (host_experts) {
        g_rdec_trace_header = (layers = int(resident_routed_layers(t)), experts = int(c.n_expert), k = int(c.n_expert_used))
        if (!empty(g_env_gpu.moe_trace)) {
            to_log(LOG_INFO, "dasLLAMA: DASLLAMA_MOE_TRACE - the routed picks of every host expert step record to {g_env_gpu.moe_trace}\n")
        }
        g_rdec_trace_header_written = false
        resident_hot_arm(t, plan)
        resident_stream_arm(t, host_layers)
    }
    if (head) {
        let head_off = resident_place_head(t, planes, cur, slabs.base[c.n_layers], slabs.slab[c.n_layers], g_rdec_regions_want * seq_cap * kv_row_bytes(rkdt, layer_kv_dim(c, c.n_layers)) * 2l)
        if (!empty(head_off)) return rdec_decline(head_off_refusal(head_off))
    }
    // a per-layer-embedding model keeps the CPU embed unless its token table sits on the device too (the pre-step wants both gathers in one place); a hyper-connection model's table serves its N-row command alone
    let emb_why = resident_emb_arm_or_why(t, plan, ple_tbl_placed, bcls, bemb)
    g_rdec_emb_gpu = empty(emb_why) && !c.hyper_conn
    g_rdec_hc_rows_gather = empty(emb_why) && c.hyper_conn
    if (!empty(emb_why) && resident_token_home() == TOKEN_TABLE_CARD) {
        return rdec_decline("the token table is asked onto the card (token_table card, set_token_table) and {emb_why}")
    }
    rdec_touch_host_table(t)
    resident_emb_pin_say(c, rdec_prefill_ids_installed())
    let last = c.n_layers - 1l
    rdec_tail_cut_say(g_env_gpu, kv_shared_layer(t, last) && !layer_is_recurrent(c, last) && !layer_is_moe(t, last))
    rdec_pf_odd_first_say(g_env_gpu)
    resident_knobs_say(g_env_engine, g_env_gpu)
    var norms : array<float>
    let norms_len = rdec_norms_len(c.n_layers, dim, c.qk_norm ? hs : 0l, head)
    norms |> reserve_resize(norms_len)
    for (l in range64(c.n_layers)) {
        let lb = l * RDEC_NORM_ROWS * dim
        if (!c.hyper_conn) {
            copy_floats(t.fblob, t.rms_att_off + l * dim, norms, lb, dim)
            copy_floats(t.fblob, t.rms_ffn_off + l * dim, norms, lb + dim, dim)
        }
        if (c.pre_post_norm) {
            copy_floats(t.fblob, t.rms_post_att_off + l * dim, norms, lb + 2l * dim, dim)
            copy_floats(t.fblob, t.rms_post_ffn_off + l * dim, norms, lb + 3l * dim, dim)
        }
        if (has_ple(c)) {
            copy_floats(t.fblob, t.ple_post_off + l * dim, norms, lb + 4l * dim, dim)
        }
        if (c.moe_dense_shexp && layer_is_moe(t, l)) {   //! the router's learned input scale rides the norms plane as a weight row, over sqrt(dim)
            let inv_d = 1.0 / sqrt(float(dim))
            for (i in range64(dim)) {
                norms[lb + 5l * dim + i] = t.fblob[t.moe_router_scale_off + l * dim + i] * inv_d
            }
            copy_floats(t.fblob, t.rms_pre_ffn2_off + l * dim, norms, lb + 6l * dim, dim)
            copy_floats(t.fblob, t.rms_post_ffn1_off + l * dim, norms, lb + 7l * dim, dim)
            copy_floats(t.fblob, t.rms_post_ffn2_off + l * dim, norms, lb + 8l * dim, dim)
        }
        if (c.attn_out_bias) {   //! the attention output bias rides the norms plane as a row the residual step adds to the wo GEMV's row
            copy_floats(t.bo, l * dim, norms, lb + 9l * dim, dim)
        }
    }
    if (!c.hyper_conn) {
        copy_floats(t.fblob, t.rms_final_off, norms, rdec_norms_final_base(c.n_layers, dim), dim)
    }
    if (c.qk_norm) {
        let qkw = rdec_norms_qk_base(c.n_layers, dim)
        for (l in range64(c.n_layers + (head ? 1l : 0l))) {
            continue if (layer_is_recurrent(c, l))   // no q/k norm rows on a recurrent layer; its slots stay zero
            copy_floats(t.fblob, t.rms_q_offs[l], norms, qkw + l * 2l * hs, layer_head_size(c, l))
            if (t.kv_src[l] == l) {   //! a shared-KV layer norms no K of its own; its k row stays zero
                copy_floats(t.fblob, t.rms_k_offs[l], norms, qkw + (l * 2l + 1l) * hs, layer_head_size(c, l))
            }
        }
    }
    if (head) {
        resident_head_norm_rows(t, rdec_head_norm_base(c.n_layers, dim, c.qk_norm ? hs : 0l), norms)
    }
    rdec_upload_norms(norms, c.attn_out_bias)
    delete norms
    rdec_set_active(true)
    g_rdec_decline_reason = ""
    g_rdec_memory_decline = false
    g_rdec_regions |> clear()
    g_rdec_regions |> resize(g_rdec_regions_want)
    g_rdec_cap = seq_cap
    g_rdec_cos_elems = cos_elems
    g_rdec_kvdt = rkdt
    let kvknob = resident_mirror_ask().knob
    let kvname = rkdt == KVDtype.f16 ? "{rkdt}" : "{rkdt} ({empty(kvknob) ? "the model's default" : kvknob})"
    // prefill + decode select together — the device prefill fills the mirror the decode reads
    select_prefill_override("vulkan")
    select_decode_override("vulkan")
    set_mtp_home_discrete(true)
    let regions = g_rdec_regions_want > 1l ? " x {g_rdec_regions_want} regions (set_gpu_resident_regions in process: each region takes a share of the mirror's context)" : ""
    let slab_say = slabs.n_slabs > 1l ? " in {slabs.n_slabs} mirror slabs" : ""
    let rounds = rdec_spec_plan() == RdecSpec.drafter && resident_head_on(t) ? ", {MTP_MAX_ROWS} verify rows for a block drafter's round (set_gpu_resident_block_rounds)" : ""
    to_log(LOG_INFO, "dasLLAMA: resident driver armed ({c.n_layers} layers, dim {dim}, ctx {seq_cap}{regions}, kv {kvname}{slab_say}{rounds}, device prefill + decode)\n")
    return true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
//! "" with the head armed on the device, else why it is not - the load fails naming it
def private resident_place_head(t : Model; planes : array<ResidentPlane>; var cur : int&; mir_base, mir_slab, slot_bytes : int64) : string {
    let c = t.config
    let l = c.n_layers
    var blks : int64[8]
    var plane_bytes = 0l
    for (role, i in [ResidentRole.eh_proj, ResidentRole.q, ResidentRole.k, ResidentRole.v, ResidentRole.o, ResidentRole.ffn_gate, ResidentRole.ffn_up, ResidentRole.ffn_down], count()) {
        let pl = take_plane(planes, cur, role, l)
        blks[i] = resident_place(t, pl.f, pl.off, pl.n, pl.rows)
        if (blks[i] < 0l) {
            return "an arena placement failed on its {pl.f} plane {pl.n} x {pl.rows}"
        }
        plane_bytes += moe_gpu_plane_bytes(pl.n, pl.rows, int(pl.f))
    }
    let routed = resident_head_routed(t)
    var slot = 0l
    var eb = (be1 = -1l, be3 = -1l, be2 = -1l, ok = true)
    if (routed) {   //! the head's router slot follows the trunk's routed layers; its experts sit on the device past the host layers
        for (i in range64(c.n_layers)) {
            slot += layer_is_moe(t, i) ? 1l : 0l
        }
        eb = resident_place_experts_or_host(t, planes, cur, l, slot, g_rdec_host_layers)
        if (!eb.ok) {
            return "an arena placement failed on its expert stacks"
        }
        if (eb.be1 < 0l && !c.hyper_conn) {
            return "its routed experts fell to the host with every trunk layer's, and the draft command sums them on the device alone"
        }
        for (k in [1, 3, 2]) {
            let p = resident_expert_plane(t, l, k)
            plane_bytes += eb.be1 >= 0l ? moe_gpu_plane_bytes(p.n, c.n_expert * p.rows, int(p.f)) : 0l
        }
    }
    let lf = resident_head_fmts(t)
    if (!rdec_set_head(blks[0], int(t.mtp_ehproj_fmt), blks[1], blks[2], blks[3], blks[4], blks[5], blks[6], blks[7],
            int(lf.fq), int(lf.fk), int(lf.fv), int(lf.fo), int(lf.f1), int(lf.f3), int(lf.f2), resident_layer_geom(t, l, mir_base, mir_slab, 0l))) {
        return "the device declined its classes, the tier's line above"
    }
    if (routed) {
        let ef = resident_expert_fmts(t, l)
        rdec_set_moe_experts(l, slot, eb.be1, eb.be3, eb.be2, ef.f1, ef.f3, ef.f2)
    }
    g_rdec_head_armed = true
    to_log(LOG_INFO, "dasLLAMA: resident driver - the NextN draft head in the arena ({plane_bytes >> 10l} KB of planes, a {slot_bytes >> 10l} KB K/V slot over every region): the draft runs on the device\n")
    return ""
}

def private resident_head_norm_rows(t : Model; hb : int64; var norms : array<float>) {
    let c = t.config
    let dim = c.dim
    let l = c.n_layers
    let head_out = t.mtp_headnorm_off >= 0l ? t.mtp_headnorm_off : t.rms_final_off
    copy_floats(t.fblob, t.rms_att_off + l * dim, norms, hb + RDEC_HEAD_ATT * dim, dim)
    copy_floats(t.fblob, t.rms_ffn_off + l * dim, norms, hb + RDEC_HEAD_FFN * dim, dim)
    copy_floats(t.fblob, t.mtp_enorm_off, norms, hb + RDEC_HEAD_ENORM * dim, dim)
    copy_floats(t.fblob, t.mtp_hnorm_off, norms, hb + RDEC_HEAD_HNORM * dim, dim)
    copy_floats(t.fblob, head_out, norms, hb + RDEC_HEAD_OUT * dim, dim)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan"), arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token")]
def private resident_seat_moe(t : Model; n_moe : int64; sh_gated : bool; router16 : array<uint16>;
                              dscale, rbias, gbias, ubias, dbias : array<float>) : bool {
    let c = t.config
    return rdec_prepare_moe(c.n_expert, c.n_expert_used, c.n_ff_exp, c.n_ff_shexp, n_moe, sh_gated, c.norm_topk_prob || c.moe_gate == MoeGate.softmax_weight,
        c.ffn_act == FfnAct.gelu, c.ffn_act == FfnAct.swiglu_oai, c.expert_weights_scale, router16, dscale, rbias, gbias, ubias, dbias)
}

def private resident_prepare_moe(t : Model; n_moe : int64; sh_gated : bool) : bool {
    let c = t.config
    let dim = c.dim
    let ne = c.n_expert
    return rdec_decline(ROUTER_FORM_WHY) if (!t.router_f16)
    if (n_moe != resident_routed_layers(t) - c.n_layer_dense_lead) {
        return rdec_decline("{n_moe} routed layers hold an expert stack where {resident_routed_layers(t) - c.n_layer_dense_lead} sit past the dense lead, so the minted router rows are not the device's plane")
    }
    var dscale : array<float>
    if (c.moe_dense_shexp) {
        dscale |> reserve_resize(n_moe * ne)
        var di = 0l
        for (l in range64(c.n_layers)) {
            continue if (!layer_is_moe(t, l))
            copy_floats(t.fblob, t.moe_down_scale_off + l * ne, dscale, di * ne, ne)
            di++
        }
    }
    var rbias, gbias, ubias, dbias : array<float>
    let nfe = c.n_ff_exp
    if (c.moe_router_bias) {
        rbias |> reserve_resize(n_moe * ne)
    }
    if (c.moe_exps_bias) {
        gbias |> reserve_resize(n_moe * ne * nfe)
        ubias |> reserve_resize(n_moe * ne * nfe)
        dbias |> reserve_resize(n_moe * ne * dim)
    }
    var bi = 0l
    for (l in range64(resident_routed_layers(t))) {
        continue if (!layer_is_moe(t, l))
        if (c.moe_router_bias) {
            copy_floats(t.fblob, t.router_b_off + l * ne, rbias, bi * ne, ne)
        }
        if (c.moe_exps_bias) {
            copy_floats(t.fblob, t.web1_off + l * ne * nfe, gbias, bi * ne * nfe, ne * nfe)
            copy_floats(t.fblob, t.web3_off + l * ne * nfe, ubias, bi * ne * nfe, ne * nfe)
            copy_floats(t.fblob, t.web2_off + l * ne * dim, dbias, bi * ne * dim, ne * dim)
        }
        bi++
    }
    let ok = (empty(t.router16blob) ? resident_seat_moe(t, n_moe, sh_gated, g_router_rows_lent, dscale, rbias, gbias, ubias, dbias)
        : resident_seat_moe(t, n_moe, sh_gated, t.router16blob, dscale, rbias, gbias, ubias, dbias))
    delete dscale
    delete rbias
    delete gbias
    delete ubias
    delete dbias
    return ok
}

//! One position's cos/sin plane for the resident device kernels (`build_rope_row_packed` is the one
//! source for every resident-override rope row): the global class's row, then the sliding class's where
//! the two rope differently - its own theta, position scale and head size; the p-RoPE factors only where the arch applies them
def private rdec_rope_rows(t : Model; pos : int64; var dst : array<float>; base : int64) {
    let c = t.config
    let rot = resident_rot(c)
    build_rope_row_packed(dst, base, pos, rot, c.rope_freq_base, c.rope_freq_scale, c.rope_mscale, t.rope_freqs)
    if (has_dual_rope(c)) {
        let no_freqs : array<float>
        build_rope_row_packed(dst, base + rot, pos, resident_rot_swa(c), c.rope_freq_base_swa, c.rope_freq_scale_swa, c.rope_mscale,
            c.rope_ff_global_only ? no_freqs : t.rope_freqs)
    }
}

//! a prompt's rope rows across the job threads: row `p`'s cos/sin plane is position `p + delta`, at row `row0 + p` of `cb`
def private resident_prefill_rope_rows(t : Model; delta, npos, ce : int64; var cb : array<float>; row0 : int64 = 0l) {
    unsafe {   // the rows land in disjoint ranges of the caller's buffer, one position each; the jobs take the model and the buffer by address
        let tp = addr(t)
        var cbp = addr(cb)
        maybe_parallel_for(npos >= 64l, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            for (p in range(rb, re)) {
                rdec_rope_rows(*tp, int64(p) + delta, *cbp, (row0 + int64(p)) * ce)
            }
        }
    }
}

//! a span over the host's rows takes its side rows off the device's per-layer table by id: the table and the projection ride the
//! device and the home installs the side-ids form
def private rdec_side_ids_on() : bool => g_rdec_emb_gpu && rdec_ple_proj_on() && rdec_prefill_side_ids_installed()

//! the armed lane holds the per-layer table on the device alone: a span the device cannot gather by id stops here by name
[cold_path]
def private rdec_side_ids_refusal() {
    let why = !rdec_prefill_side_ids_installed() ? "this home installs no side-ids prefill (install_rdec_prefill_side_ids): not placed" : "the token table or the projection is not on the device"
    panic("dasLLAMA: a {moe_gpu_backend_name()} prefill over the host's rows (a media span) wants its per-layer-embedding rows off the device's table by id, and {why}")
}

//! the gather half of the per-layer-embedding pre-step into the scratch rows, timed (us) for the profile line
def private resident_prefill_ple_rows(t : Model; tokens : array<int64>; npos : int64) : int {
    let need = npos * t.config.n_layers * t.config.n_embd_per_layer
    g_rdec_ple_rows |> reserve(need)   // a long prompt's rows pass the unreserved-growth guard
    g_rdec_ple_rows |> resize(need)
    let ts_gather = ref_time_ticks()
    ple_gather_rows(t, tokens, npos, g_rdec_ple_rows)
    return get_time_usec(ts_gather)
}

var private g_rdec_cos_elems = 0l   //! a position's cos/sin plane width on the armed driver (`resident_cos_elems`)
// the N-row command's gathered rows: the residuals, the rope rows, each row's position, count and region, and where its logits land
var private @scratch @exact_size g_rdec_x_n : array<float>
var private @scratch @exact_size g_rdec_cos_n : array<float>
var private @scratch @do_not_delete g_rdec_lrows : array<float?>   //! borrowed rows into the sessions' logits
var private @scratch g_rdec_picks : array<int64>   //! the rows' device picks (-1 on a row that landed its logits)
var private g_rdec_picks_served = 0l
//! the rows whose argmax the device landed alone this process: a cell reads the difference across its steps
def public rdec_picks_served() : int64 => g_rdec_picks_served

//! a landed pick into the session (`land_pick`), counted: the next sample_ returns it (a row that landed its logits, -1, leaves the sampler to them)
def private rdec_land_pick(var s : Session; pick : int64) {
    if (pick >= 0l) {
        land_pick(s, pick)
        g_rdec_picks_served++
    }
}

//! the picks the first `n` rows landed, taken back: the step is declined after them, and the per-row path's redo lands every row's logits or fails by name
def private rdec_unland_picks(var sessions : array<Session?>; n : int64) {
    for (i in range64(n)) {
        var s & = unsafe(*sessions[i])
        if (s.pick_ready) {
            s.pick_ready = false
            g_rdec_picks_served--
        }
    }
}
var private @scratch g_rdec_poss : array<int64>
var private @scratch g_rdec_cnts : array<int64>
var private @scratch g_rdec_regs : array<int64>

// per-token scratch rows (capacity-retained; the driver is single-resident by the arbiter)
var private @scratch @exact_size g_rdec_x : array<float>
var private @scratch @exact_size g_rdec_cossin : array<float>
var private @scratch @exact_size g_rdec_cossin_next : array<float>   //! the next position's rope row a chained step stages
var private @scratch @exact_size g_rdec_tmp : array<float>

// why a resident override passed a call off the device; each kind is said once per armed model
enum private RdecPass {
    codec
    gap
    cap
    superseded
    continuation
    span
    pinned_off
    rewind
    busy
    unhomed
    verify_rows
    verify_window
    hidden
}

var private g_rdec_pass_said : table<int>

var private g_rdec_last_pass : tuple<kind : RdecPass; a : int64; b : int64>   //! the pass just counted, for the device-home panic's text
var private g_rdec_pass_seq = 0l   //! bumped per counted pass: the device-home guard tells a pass of its own call from one left by an earlier call

//! a call the driver passes off the device: the pass counted and the call failed naming it - the armed model holds no weight
//! plane on the host, so no CPU rail can take it
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-pass-hydrate")]
def private rdec_pass_fail(kind : RdecPass; a, b : int64) : bool {
    rdec_pass_once(kind, a, b)
    panic("dasLLAMA resident driver: {rdec_pass_text(kind, a, b)} - the model holds no weight plane on the host, so no CPU rail can take the call")
}

[cold_path]
def private rdec_verify_rows_panic(rows, n : int64) {
    let why = rows < 2l ? " - {rdec_verify_why()}" : ""
    panic("dasLLAMA resident verify: the {moe_gpu_backend_name()} home's verify was prepared for {rows} rows and the round asks {n}{why}")
}

[cold_path]
def private rdec_pass_once(kind : RdecPass; a, b : int64) {
    note_gpu_cpu_pass(int(kind))
    g_rdec_last_pass = (kind = kind, a = a, b = b)
    g_rdec_pass_seq++
    if (key_exists(g_rdec_pass_said, int(kind))) {
        return
    }
    g_rdec_pass_said |> insert(int(kind))
    to_log(LOG_INFO, "dasLLAMA: resident override passed a call off the device - {rdec_pass_text(kind, a, b)} (said once per reason; a model that holds no host plane fails the call)\n")
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def private rdec_device_home_guard(s : Session; done : bool; what : string; seq0 : int64) {
    if (done || !s.device_kv) {
        return
    }
    let why = (g_rdec_pass_seq != seq0 ? rdec_pass_text(g_rdec_last_pass.kind, g_rdec_last_pass.a, g_rdec_last_pass.b)
        : "the whole-model driver is not armed for this model")
    panic("dasLLAMA resident {what}: a device-home session was handed to the CPU rails - {why}")
}

//! why a call went to the CPU, for a reader who never saw the engine: what a status page prints beside the count
[cold_path]
def private rdec_pass_words(kind : RdecPass) : string {
    if (kind == RdecPass.codec) return "the stream's cache format is not the one the GPU holds"
    if (kind == RdecPass.gap) return "the GPU's copy of the stream's cache was behind the stream"
    if (kind == RdecPass.cap) return "the stream ran past the context the GPU holds"
    if (kind == RdecPass.superseded) return "another stream took the GPU's copy of the cache"
    if (kind == RdecPass.continuation) return "a prompt continued a conversation the GPU's hyper-connection chain prefills only from its start"
    if (kind == RdecPass.span) return "the prompt carried an image or audio span"
    if (kind == RdecPass.rewind) return "the stream stepped back in a conversation the GPU only steps forward"
    if (kind == RdecPass.busy) return "every GPU cache slot was held by a live stream"
    if (kind == RdecPass.unhomed) return "the stream's cache never reached the GPU"
    if (kind == RdecPass.verify_rows) return "the GPU checks fewer drafted tokens at once than the stream drafted"
    if (kind == RdecPass.verify_window) return "the speculative round's CPU verify window, which no CPU rail serves on this model"
    if (kind == RdecPass.pinned_off) return "the server keeps host-cached streams off the GPU's prompt path"
    if (kind == RdecPass.hidden) return "the request reads the model's output at every prompt word (an embedding), which this model's GPU path does not produce"
    return "{kind}"
}

[cold_path]
def private rdec_pass_text(kind : RdecPass; a, b : int64) : string {
    var why = ""
    if (kind == RdecPass.codec) {
        why = "the session's K/V codec {kv_dtype_of(int(a))}/{kv_dtype_of(int(b))} is not the armed mirror codec {g_rdec_kvdt} (create the session in the armed mirror codec)"
    } elif (kind == RdecPass.gap) {
        why = "position {a} is past the mirror's {b} live rows"
    } elif (kind == RdecPass.cap) {
        why = "position {a} reaches the mirror's context capacity {b}"
    } elif (kind == RdecPass.superseded) {
        why = "another session's prefill took this session's mirror region"
    } elif (kind == RdecPass.continuation) {
        why = "the prefill continues an existing history from position {a} on the hyper-connection chain, whose n-gram ring has no continuation hand-off"
    } elif (kind == RdecPass.span) {
        why = "the eval carries a non-causal span"
    } elif (kind == RdecPass.rewind) {
        why = "position {a} is not the deltanet state's next position {b} (the recurrent state is forward-only)"
    } elif (kind == RdecPass.busy) {
        why = "all {a} mirror regions hold a live device-home session"
    } elif (kind == RdecPass.unhomed) {
        why = "the session holds no mirror region (its history never came to the device), so the NextN head has no slot to draft in"
    } elif (kind == RdecPass.verify_rows) {
        why = "the speculative verify's {a} rows pass the {b} rows the driver's same-slab verify steps at once (0: the NextN head or an N-column leaf is off the device - the lines above name it)"
    } elif (kind == RdecPass.verify_window) {
        why = "the CPU verify's two-row window: the round reads its rows on the host, and the resident prefill does not serve the window"
    } elif (kind == RdecPass.hidden) {
        why = "the session keeps every row's hidden state (an embedding's read), and the hyper-connection chain - or a tier with no hidden-rows seat - lands none"
    } else {
        why = "the resident prefill is pinned off for host-cached sessions (set_resident_prefill_allowed(false)) and the session is host-cached, not device-home"
    }
    return why
}

var private @scratch g_rdec_runs : array<KVRun>

//! layer `l`'s positions [lo, hi) between `s`'s host cache and the selected region: up (`up`) or down - a paged cache a physical run at a time
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-pass-hydrate")]
def private rdec_host_rows(var s : Session; c : Config; l, lo, hi : int64; up : bool) {
    rdec_host_runs(s, c, l, lo, hi) $(row0, nrows : int64; var kp, vp : uint8?) {
        rdec_host_span(l, row0, nrows, kp, vp, up)
    }
}

//! layer `l`'s positions [lo, hi) of `s`'s host cache as `span` runs: a flat cache's one run, a paged cache's a physical run at a
//! time, each handed its first position, its row count and the K and V bases row `row0` sits `row0` rows past
def private rdec_host_runs(var s : Session; c : Config; l, lo, hi : int64; span : block<(row0, nrows : int64; var kp, vp : uint8?) : void>) {
    return if (hi <= lo)
    var kp = kv_layer_kbase(s, l, c.seq_len)
    var vp = kv_layer_vbase(s, l, c.seq_len)
    if (s.kv_pool == null) {
        invoke(span, lo, hi - lo, kp, vp)
        return
    }
    let b = s.kv_pool.blob_of[l]
    let kb = s.kv_pool.krow_bytes[b]
    let vb = s.kv_pool.vrow_bytes[b]
    let pr = s.kv_pool.page_rows
    g_rdec_runs |> resize((hi - lo + pr - 1l) / pr + 1l)
    let n = kv_runs(s, lo, hi, g_rdec_runs)
    for (i in range64(n)) {
        let run = g_rdec_runs[i]
        unsafe {   //! the mirror addresses a span by its first position: a run's host rows sit `row0 - j0` rows off that position's
            invoke(span, run.j0, run.j1 - run.j0, kp + (run.row0 - run.j0) * kb, vp + (run.row0 - run.j0) * vb)
        }
    }
}

def private rdec_host_span(l, row0, nrows : int64; var kp, vp : uint8?; up : bool) {
    if (up) {
        rdec_kv_sync(l, row0, nrows, kp, vp)
    } else {
        rdec_kv_read(l, row0, nrows, kp, vp)
    }
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private rdec_take_mirror(t : Model; var s : Session; r, pos : int64) {
    if (s.device_kv) {   //! a device-home session has nothing on the host to bring up: it claims an empty region
        if (pos != 0l) {
            panic("dasLLAMA resident driver: a device-home session at position {pos} holds no mirror region - more live device-home sessions than the driver has regions ({long_length(g_rdec_regions)})")
        }
        rdec_claim(s, r, 0l)
        return
    }
    rdec_cache_rows(t, s, 0l, pos, true)
    rdec_claim(s, r, pos)
    rdec_host_mark(s, true)   // the host still holds everything the mirror does
}

//! region `r` holds `s`'s rows under `pos`: the owner's in place (true), or the host's taken up. An owner short of `pos` is a
//! gap that fails by name, unless `host_serves` and its host is current; rows another session superseded before their
//! hydration panic, naming the `seat`
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def private rdec_region_rows_to(t : Model; var s : Session; r, pos : int64; host_serves : bool; seat : string) : bool {
    let owns = rdec_owns(s, r)
    return true if (owns && g_rdec_regions[r].cnt >= pos)
    if (owns && !(host_serves && s.rdec_host_current)) {
        rdec_pass_fail(RdecPass.gap, pos, g_rdec_regions[r].cnt)
    }
    if (!owns && s.rdec_gen != 0l && !s.rdec_host_current) {
        panic("dasLLAMA resident {seat}: the session's mirror rows were superseded before hydration (region {r}, gen {s.rdec_gen}, pos {pos}) - engine bug (the steal path must hydrate first)")
    }
    rdec_take_mirror(t, s, r, pos)
    return false
}

//! a prefill's recurrent state into the selected region's slots before its window chain or its peel: zero for a prompt from position
//! zero, the live state at `dn_pos` for a continuation (the owner's are in place already)
[arch(at="../ARCHITECTURE_GPU_VULKAN.md#vk-prefill-window-chain")]
def private rdec_dn_prefill_entry(var s : Session; c : Config; start_pos : int64; peel : bool) {
    if (start_pos == 0l) {
        dn_reset(s)
    }
    if (start_pos != 0l || peel) {   //! the chain zero-fills a fresh prompt's slots itself; the peel steps from whatever they hold
        rdec_dn_own_all(s, c.n_layers)
    }
}

//! a row's recurrent state into its selected region's slots before the step: the state from zero at position 0, its position advanced
def private rdec_dn_row_own(var s : Session; c : Config; pos : int64) {
    if (pos == 0l) {
        dn_reset(s)
    }
    s.dn_pos = pos + 1l
    rdec_dn_own_all(s, c.n_layers)
}

//! every recurrent layer's state and conv history of `s` handed to the driver; under `held` the slots already hold the
//! session's state (a prefill, an adopt or an import landed it) and are bound where they stand
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def private rdec_dn_own_all(var s : Session; n_layers : int64; held : bool = false) {
    let hostless = dn_hostless(s)
    for (l in range64(n_layers)) {
        continue if (s.dn_state_prefix[l] < 0l)
        unsafe {
            let stp = hostless ? addr(s.dn_keys[l]) : addr(s.dn_state[s.dn_state_prefix[l]])
            let histp = hostless ? null : addr(s.dn_conv_state[s.dn_conv_prefix[l]])
            if (held) {
                rdec_dn_prefill_own(l, stp, histp)
            } elif (s.dn_from_zero) {
                rdec_dn_own_zero(l, stp, histp)
            } else {
                rdec_dn_own(l, stp, histp)
            }
        }
    }
    s.dn_from_zero = false
}

var private @scratch g_rdec_one_tok : array<int64>   //! the token's id as the gather's one-row list

var private g_rdec_assist = false   //! an assistant drafter is attached to the armed model: the carry lands every step (`gpu_resident_assist_set`)

//! the plan carries the landing's planes: a NextN head and the tier's landing, whatever the knob says at the load - or an attached
//! assistant drafter, whose attach armed the landing after the load
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-spec-knob-gate")]
def private rdec_carry_planned(c : Config) : bool => (c.n_layer_nextn > 0l || g_rdec_assist) && rdec_carry_installed()

//! the carry lands this step: the planned landing and the speculative round on - the knob read per step, so a round switched off pays
//! no carry - or the assistant drafter attached, which reads it every round
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-spec-knob-gate")]
def private rdec_carry_on(c : Config) : bool => rdec_carry_planned(c) && (get_mtp_spec() || g_rdec_assist)

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-transfer-queue")]
def private rdec_stash_carry(c : Config; var s : Session; row, pos1 : int64) {
    return if (!rdec_carry_on(c))
    s.mtp_h |> grow_resize(mtp_h_dim(c))   //! a headless model's sessions size no carry at make_run_state
    rdec_land_carry(row, s.mtp_h)
    s.mtp_h_pos1 = pos1
}

//! The assistant drafter's attach and detach on the armed model (`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-assistant-drafter`): the carry
//! lands every step while `on` holds. The model drop clears it
def gpu_resident_assist_set(on : bool) {
    g_rdec_assist = on
}

//! The rung of the assistant bind's ladder a round stops at: no armed driver, a session on another codec, a round past the region's
//! context (`end` rows against `cap`), or - for a session owning no region - no region both unpinned and untaken this tick
enum AssistBindRung {
    bind
    inactive
    codec
    cap
    no_region
}

//! the bind ladder's rung, in its order; `pinned(i)` reads region i's pin, `taken` the regions the tick's earlier streams bound
def assist_bind_rung(active, codec_ok : bool; end, cap : int64; owns : bool; nregions : int64; taken : array<int64>;
                     pinned : block<(i : int64) : bool>) : AssistBindRung {
    return AssistBindRung.inactive if (!active)
    return AssistBindRung.codec if (!codec_ok)
    return AssistBindRung.cap if (end > cap)
    return AssistBindRung.bind if (owns)
    let nt = long_length(taken)
    for (i in range64(nregions)) {   //! the least recently used region a bind takes is one the tick has not: those it bound are the most recent
        return AssistBindRung.bind if (!invoke(pinned, i) && !rdec_region_repeats(taken, nt, i))
    }
    return AssistBindRung.no_region
}

//! the region `s`'s round of `nr` rows from `pos` serves in, bound with its rows under `pos` on the device, or -1 (another codec or past the
//! region's context: a skipped round, no pass - the plain step counts its own; no free region but `taken`) - every rung before
//! any state moves, so a refused stream steps plain after the tick's verify and takes no region from it
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-assistant-drafter")]
def gpu_resident_assist_bind(t : Model; var s : Session; pos, nr : int64; taken : array<int64>) : int64 {
    let held = rdec_takes(t)
    let rung = assist_bind_rung(held, held && !rdec_session_codec_gate(s).passes, pos + nr, g_rdec_cap, rdec_owns(s, s.rdec_region),
        long_length(g_rdec_regions), taken) $(i) => g_rdec_regions[i].pinned
    rdec_assist_cap_say(pos, nr) if (rung == AssistBindRung.cap && !g_rdec_assist_cap_said)
    return -1l if (rung != AssistBindRung.bind)
    let r = rdec_bind_region(t, s)
    return -1l if (r < 0l)
    rdec_row_bind(t, s, r, pos, "assistant decode")
    return r
}

var private g_rdec_assist_cap_said = false   //! the assistant round past the region's context said, once an armed model

[cold_path]
def private rdec_assist_cap_say(pos, nr : int64) {
    g_rdec_assist_cap_said = true
    to_log(LOG_INFO, "dasLLAMA: the assistant drafter's round of {nr} rows from position {pos} runs past the {g_rdec_cap} positions the GPU holds: the stream steps plain, no draft (said once per armed model)\n")
}

var private @scratch @exact_size g_rdec_av_hid : array<float>

//! The assistant drafter's verify: group g is `nr[g]` rows of `sessions[g]` from `pos[g]` in region `regs[g]`, its tokens next in
//! `toks`; each row lands its logits in `mtp_logits_b` (or, under `pick_only`, its pick alone), its hidden in `mtp_hrows`, its pick in
//! `mtp_picks` (-1 where the logits landed). False where a group passes the command's rows
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-assistant-drafter")]
def gpu_resident_assist_verify(t : Model; var sessions : array<Session?>; toks : array<int64>; pos, nr, regs : array<int64>; pick_only : bool) : bool {
    let c = t.config
    let dim = c.dim
    let vocab = c.vocab_size
    let ce = g_rdec_cos_elems
    let at_once = rdec_token_n_rows()
    let ng = long_length(sessions)
    var g0 = 0l
    var tok0 = 0l
    while (g0 < ng) {
        var g1 = g0
        var rows = 0l
        while (g1 < ng && rows + nr[g1] <= at_once) {
            rows += nr[g1]
            g1++
        }
        return false if (g1 == g0)
        g_rdec_cos_n |> grow_resize(ce * rows)
        g_rdec_row_ids |> resize(rows)   //! the attach admits a table the device gathers, so every row rides its token's id
        rdec_rows_planes(rows)
        var row = 0l
        for (g in range64(g0, g1)) {
            var s & = unsafe(*sessions[g])
            kv_ensure(s, pos[g] + nr[g])   //! a paged session's pages for the round's rows, before a pass brings them down
            if (!pick_only) {
                s.mtp_logits_b |> overwrite_resize(nr[g] * vocab)
            }
            s.mtp_hrows |> overwrite_resize(nr[g] * dim)
            s.mtp_picks |> resize(nr[g])
            for (i in range64(nr[g])) {
                g_rdec_row_ids[row] = toks[tok0 + i]
                rdec_rope_rows(t, pos[g] + i + s.rope_pos_delta, g_rdec_cos_n, row * ce)
                rdec_row_plane(row, pos[g] + i, regs[g], pick_only ? null : unsafe(addr(s.mtp_logits_b[i * vocab])))
                row++
            }
            tok0 += nr[g]
        }
        with_host_split_rows(t, *sessions[g0]) {
            rdec_token_n(g_rdec_x_n, g_rdec_cos_n, g_rdec_ple_rows, false, g_rdec_row_ids, g_rdec_poss, g_rdec_cnts, g_rdec_regs, rows, g_rdec_lrows, g_rdec_picks, @@rdec_host_experts_rows)
        }
        g_rdec_lrows |> clear()
        g_rdec_av_hid |> grow_resize(dim)
        row = 0l
        for (g in range64(g0, g1)) {
            var s & = unsafe(*sessions[g])
            for (i in range64(nr[g])) {
                s.mtp_picks[i] = g_rdec_picks[row]
                rdec_land_carry(row, g_rdec_av_hid)
                copy_floats(g_rdec_av_hid, 0l, s.mtp_hrows, i * dim, dim)
                row++
            }
            g_rdec_regions[regs[g]].cnt = pos[g] + nr[g]
            rdec_host_mark(s, false)
        }
        g0 = g1
    }
    return true
}

//! the assistant round's commit on the device: the region `s` owns holds its rows to `n_past`, the rejected drafts' rows past it dead
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-assistant-drafter")]
def gpu_resident_assist_commit(s : Session) {
    if (rdec_owns(s, s.rdec_region)) {
        g_rdec_regions[s.rdec_region].cnt = s.n_past
    }
}

//! the token rows the N-row command steps at once on the armed driver (0 = it declined the model): an assistant verify's groups ride it
def gpu_resident_assist_rows() : int64 => g_rdec_active ? rdec_token_n_rows() : 0l

//! position `pos`'s cos/sin plane on the armed driver (every rope class end to end, `resident_cos_elems` floats) into `dst` from `base`
def gpu_resident_rope_row(t : Model; pos : int64; @scratch @exact_size var dst : array<float>; base : int64) {
    dst |> grow_resize(base + g_rdec_cos_elems)
    rdec_rope_rows(t, pos, dst, base)
}

//! a discrete home's assistant round state: the tick's warm streams and the region each binds (`g.aux`), the verify's token list,
//! the streams stepping plain, the cold reasons said since the attach, and the rounds' stats
struct DiscreteRoundState {
    g : MtpRoundGather
    @scratch toks : array<int64>   //! the tick's token list, cleared and refilled a round
    @scratch cold : array<int64>   //! the streams stepping plain this round
    cold_said : table<string>
    stats : MtpAssistantStats
}

//! the state as an attach leaves it: no reason said yet, the stats at zero
def discrete_round_reset(var st : DiscreteRoundState) {
    st.cold_said |> clear()
    st.stats = MtpAssistantStats()
}

//! a stream that cannot speculate this round: no carried hidden at its position, a round past the context; every reason but the
//! context's bound said once under the home's `cold_prefix`
def private discrete_round_cold(var st : DiscreteRoundState; t : Model; s : Session; pos, k, tdim : int64; cold_prefix : string) : bool {
    let why = mtp_round_cold_why(t, s, pos, k, tdim)
    return false if (why == "")
    if (why != MTP_COLD_PAST_CONTEXT) {
        gpu_said_once(st.cold_said, LOG_INFO, cold_prefix, why)
    }
    return true
}

//! verify row `vr`'s truth: the device's pick where it landed one, else the argmax of the logits it landed
def private discrete_row_pick(s : Session; vr, vocab : int64) : int64 {
    return s.mtp_picks[vr] if (s.mtp_picks[vr] >= 0l)
    return parallel_argmax(unsafe(addr<float const?>(s.mtp_logits_b[vr * vocab])), vocab)
}

//! The gemma speculative ROUNDS of a tick's streams at depth `k_req` on a discrete home's resident driver, the Metal
//! `gemma_mtp_spec_rounds`'s twin: every warm stream bound to a region, its drafts on the device through the home's `draft`
//! block, ONE verify of every stream on the N-row command, each stream's accept walk and commit; returns the streams carried
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-assistant-drafter"), arch(at="../ARCHITECTURE_GPU_MTP_ASSISTANT.md#assistant-drafter-rounds")]
def discrete_gemma_rounds(t : Model; var sessions : array<Session?>; toks : array<int64>; k_req : int64; var acc : array<int64>;
                          var st : DiscreteRoundState; cold_prefix : string; tdim : int64;
                          draft : block<(r, seed, anchor, k : int64; h : array<float>; var out : array<int64>) : void>) : int64 {
    let c = t.config
    let n = long_length(sessions)
    let row_drafts = max(gpu_resident_assist_rows() - 1l, 1l)   // a stream's [token, drafts] are rows of one N-row command
    let k = clamp(k_req, 1l, min(DRAFT_K_MAX, row_drafts))
    st.cold |> clear()
    st.cold |> reserve(n)
    let td = ref_time_ticks()
    var ng = mtp_round_gather(st.g, sessions, toks, k, acc) $(var s : Session; i, pos, ki : int64) : int64 {
        let r = discrete_round_cold(st, t, s, pos, ki, tdim, cold_prefix) ? -1l : gpu_resident_assist_bind(t, s, pos, ki + 1l, st.g.aux)
        if (r < 0l) {
            st.cold |> push(i)
        }
        return r
    }
    let ts_draft = prof_ticks()
    for (gi in range64(ng)) {
        var s & = unsafe(*st.g.sessions[gi])
        invoke(draft, st.g.aux[gi], s.mtp_vbatch[0], st.g.pos[gi], st.g.nr[gi] - 1l, s.mtp_h, s.mtp_vbatch)
    }
    st.stats.draft_us += get_time_nsec(td) / 1000l
    prof_add("mtp.draft", ts_draft)
    let tv = ref_time_ticks()
    let ts_verify = prof_ticks()
    var pick_only = ng > 0l
    st.toks |> clear()
    st.toks |> reserve(ng * MTP_MAX_ROWS)
    for (gi in range64(ng)) {
        var s & = unsafe(*st.g.sessions[gi])
        pick_only = pick_only && s.pick_asked && !mtp_walk_samples(s)
        for (i in range64(st.g.nr[gi])) {
            st.toks |> push(s.mtp_vbatch[i])
        }
    }
    let vok = ng > 0l && gpu_resident_assist_verify(t, st.g.sessions, st.toks, st.g.pos, st.g.nr, st.g.aux, pick_only)
    prof_add("mtp.verify", ts_verify)
    let ts_walk = prof_ticks()
    if (vok) {
        for (gi in range64(ng)) {
            var s & = unsafe(*st.g.sessions[gi])
            let pos = st.g.pos[gi]
            let kd = st.g.nr[gi] - 1l
            let a = mtp_accept_walk(s, kd, c.vocab_size, $(vr) => discrete_row_pick(s, vr, c.vocab_size), pick_only)
            if (pick_only) {
                land_pick(s, s.mtp_picks[a])
            }
            mtp_round_take(s, a, kd, c.dim)
            mtp_round_commit_host(s, pos, kd, a)
            gpu_resident_assist_commit(s)
            st.stats.drafted += kd
            st.stats.accepted += a
            st.stats.rounds++
            acc[st.g.idx[gi]] = a
        }
        if (ng > 1l) {
            st.stats.joint++
        }
    } else {
        for (gi in range64(ng)) {
            st.cold |> push(st.g.idx[gi])
        }
        ng = 0l
    }
    st.stats.verify_us += get_time_nsec(tv) / 1000l
    prof_add("mtp.walk", ts_walk)
    let tc = ref_time_ticks()
    for (i in st.cold) {   // after the verify: a plain step's binding takes no region the round's streams held
        var s & = unsafe(*sessions[i])
        forward(t, s, toks[i], s.n_past)
        s.n_past++
    }
    st.stats.cold_us += get_time_nsec(tc) / 1000l
    st.g.sessions |> clear()   // borrowed handles: cleared, never deleted
    return ng
}

var private g_rdec_drafts = 0l
var private g_rdec_draft_pick = -1l

//! How many NextN drafts the resident driver's head served in this process (a cell's served witness)
def moe_gpu_resident_drafts() : int64 => g_rdec_drafts

//! The last device draft's pick, the argmax of the logits it landed (-1 before the first)
def moe_gpu_resident_draft_pick() : int64 => g_rdec_draft_pick

[hot_path]   // per speculative round, reached through the engine's registered seat owner
def private vulkan_mtp_owns(t : Model) : bool {
    return false if (!rdec_takes(t))
    //! a trunk with a head, or one a block drafter rides whose rows the home's verify steps with no head row
    return t.config.n_layer_nextn > 0l || (mtp_block_attached(t) && rdec_verify_plain() && rdec_verify_rows() >= 2l)
}

//! the verify rows the driver prepared at the load (the depth knob then plus one); 0 where the seat serves none
[unused_argument(t)]
def private vulkan_verify_rows_cap(t : Model) : int64 => g_rdec_active ? rdec_verify_rows() : 0l

def private rdec_head_device_rows_stale_from(s : Session; row : int64) {
    if (rdec_owns(s, s.rdec_region)) {
        g_rdec_regions[s.rdec_region].head_cnt = clamp(row, 0l, g_rdec_regions[s.rdec_region].head_cnt)
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]
def private rdec_head_device_wrote(r, row0, row1 : int64) {
    g_rdec_regions[r].head_cnt = row1
    g_rdec_regions[r].head_host = min(g_rdec_regions[r].head_host, row0)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]
def private rdec_head_host_writes(s : Session; row0, row1 : int64) {
    return if (!rdec_owns(s, s.rdec_region))
    rdec_head_device_rows_stale_from(s, row0)
    if (g_rdec_regions[s.rdec_region].head_host >= row0) {
        g_rdec_regions[s.rdec_region].head_host = row1
    }
}

def private rdec_head_rows_cut(s : Session; row : int64) {
    return if (!rdec_owns(s, s.rdec_region))
    rdec_head_device_rows_stale_from(s, row)
    g_rdec_regions[s.rdec_region].head_host = min(g_rdec_regions[s.rdec_region].head_host, row)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]
def private rdec_head_hydrate(t : Model; var s : Session; upto : int64) {
    return if (s.device_kv || !rdec_owns(s, s.rdec_region))
    let r = s.rdec_region
    let hi = min(g_rdec_regions[r].head_cnt, upto)
    let lo = g_rdec_regions[r].head_host
    return if (lo >= hi)
    let c = t.config
    rdec_select_region(r)
    rdec_host_rows(s, c, c.n_layers, lo, hi, false)
    g_rdec_regions[r].head_host = hi
}

//! The NextN head's K/V rows the device holds in the region `s` owns (-1 where it owns none)
def moe_gpu_resident_head_rows(s : Session) : int64 => rdec_owns(s, s.rdec_region) ? g_rdec_regions[s.rdec_region].head_cnt : -1l

//! ... and the head's rows the host cache holds as the session's: the device's rows past them come down on a pass (-1 where it owns none)
def moe_gpu_resident_head_host_rows(s : Session) : int64 => rdec_owns(s, s.rdec_region) ? g_rdec_regions[s.rdec_region].head_host : -1l

//! The NextN head's device rows of `s` below `upto` brought down to its host cache: a cell's read of the device's head rows
def moe_gpu_resident_head_down(t : Model; var s : Session; upto : int64) {
    rdec_head_hydrate(t, s, upto)
}

var private g_rdec_head_warm_decline_said = false   //! the latch its callers test: the say runs on the first decline alone

[cold_path]
def private rdec_head_warm_decline_say(reason : string) {
    g_rdec_head_warm_decline_said = true
    to_log(LOG_WARNING, "dasLLAMA: resident prefill - the NextN head's prompt rows are not warmed on the device ({reason}); the draft's acceptance may dip until the round rewrites them\n")
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-head-prompt-warm")]
def private rdec_head_warm_want(t : Model) : bool {
    let c = t.config
    return false if (!get_mtp_spec() || c.n_layer_nextn <= 0l || !rdec_head_warm_installed())
    if (c.embed_scale != 1.0) {
        if (!g_rdec_head_warm_decline_said) {
            rdec_head_warm_decline_say("the chain's embed rows carry the model's embed scale, and the head reads them unscaled")
        }
        return false
    }
    return true
}

//! the host's head rows [lo, hi) of `s` written as zeros: the rows of a prompt no warm wrote, which a later draft reads or
//! uploads as its history - a store, so the draft reads no row nothing wrote
def private rdec_head_rows_zero(var s : Session; c : Config; lo, hi : int64) {
    let l = c.n_layers
    let kb = kv_row_bytes(s.kv_dtype_k, layer_kv_dim(c, l))
    let vb = kv_row_bytes(s.kv_dtype_v, layer_kv_dim(c, l))
    rdec_host_runs(s, c, l, lo, hi) $(row0, nrows : int64; var kp, vp : uint8?) {
        unsafe {
            memset8(kp + row0 * kb, 0u8, int(nrows * kb))
            memset8(vp + row0 * vb, 0u8, int(nrows * vb))
        }
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-head-prompt-warm")]
def private rdec_prefill_head_rows(t : Model; var s : Session; r, npos, start_pos : int64) {
    let c = t.config
    return if (c.n_layer_nextn <= 0l)
    if (s.device_kv) {   //! the rows stay where the chain wrote them: the region counts them, and no host cache takes a copy
        let warmed = rdec_head_warm_rows()
        if (warmed > 0l) {
            g_rdec_regions[r].head_cnt = start_pos + warmed
        }
        return
    }
    let rows = rdec_head_warm_rows()
    if (rows <= 0l) {
        if (!g_rdec_head_warm_decline_said && rdec_head_warm_want(t)) {
            rdec_head_warm_decline_say("the head is off the device, so the chain wrote no head row")
        }
        rdec_head_rows_zero(s, c, start_pos, start_pos + npos - 1l)
        return
    }
    if (rows != npos - 1l) {
        panic("dasLLAMA resident prefill: the chain warmed {rows} head rows for a {npos}-row prompt - engine bug")
    }
    let l = c.n_layers
    let held = g_rdec_regions[r].head_cnt
    if (held < start_pos && g_rdec_regions[r].head_host < start_pos) {
        panic("dasLLAMA resident prefill: the head's rows [{max(held, g_rdec_regions[r].head_host)}, {start_pos}) are on neither the device nor the host - engine bug")
    }
    rdec_head_hydrate(t, s, held)   // the device's rows the host never saw come down first: the count below claims no row nobody wrote
    rdec_host_rows(s, c, l, held, start_pos, true)
    rdec_host_rows(s, c, l, start_pos, start_pos + rows, false)
    g_rdec_regions[r].head_cnt = start_pos + rows
    g_rdec_regions[r].head_host = start_pos + rows
}

[cold_path]
def private rdec_nonfinite_panic(what : string; row, idx : int64; v : float) {
    panic("dasLLAMA resident {what}: the device landed non-finite logits at row {row} (logit {idx} reads {v}) - a poisoned head or trunk row reached the classifier")
}

//! the landed row's pick and its logit 0 are finite: logit 0 is the host argmax's seed, so a NaN there is where the host and the device would part
def private rdec_landed_finite(logits : array<float>; off, pick : int64; what : string; row : int64) {
    if (!is_finite(logits[off + pick])) {
        rdec_nonfinite_panic(what, row, pick, logits[off + pick])
    }
    if (!is_finite(logits[off])) {
        rdec_nonfinite_panic(what, row, 0l, logits[off])
    }
}


[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]   //! per speculative round
def private vulkan_resident_draft(t : Model; var s : Session; token, row : int64; pick_only : bool) : int64 {
    let seq0 = g_rdec_pass_seq
    let pick = vulkan_resident_draft_go(t, s, token, row, pick_only)
    if (pick < 0l) {
        rdec_device_home_guard(s, false, "draft", seq0)
        rdec_draft_trimmed_panic(seq0)
    }
    g_rdec_draft_pick = pick
    g_rdec_drafts++
    return pick
}

//! a NextN draft the device did not serve, on a model with no host plane: the pass it counted, or the unset seat, named
[cold_path]
def private rdec_draft_trimmed_panic(seq0 : int64) {
    let why = (g_rdec_pass_seq != seq0 ? rdec_pass_text(g_rdec_last_pass.kind, g_rdec_last_pass.a, g_rdec_last_pass.b)
        : (rdec_draft_installed() ? "the device's draft declined" : "the tier's draft seat is unset"))
    panic("dasLLAMA resident driver: the NextN draft step did not serve on the device ({why}) - the model holds no weight plane on the host, so no CPU rail can take it")
}

//! the pass a session's cache shape takes - another codec than the mirror's, or a pooled cache - counting nothing
def private rdec_session_codec_gate(s : Session) : RdecGate {
    if (s.kv_dtype_k != g_rdec_kvdt || s.kv_dtype_v != g_rdec_kvdt) {
        return RdecGate(passes = true, kind = RdecPass.codec, a = int64(int(s.kv_dtype_k)), b = int64(int(s.kv_dtype_v)))
    }
    return RdecGate()
}

//! `s`'s recurrent state does not stand at `pos`: forward-only, it serves no step or prompt from there
def private rdec_rewinds(t : Model; s : Session; pos : int64) : bool => t.config.recr_mask != 0ul && pos != 0l && pos != s.dn_pos

//! the head seats' rungs for `s` through row `end`; none moves state, so a caller can ask them ahead of the seat
def private rdec_head_seat_gate(s : Session; end : int64) : RdecGate {
    let codec = rdec_session_codec_gate(s)
    return codec if (codec.passes)
    return RdecGate(passes = true, kind = RdecPass.cap, a = end, b = g_rdec_cap) if (end > g_rdec_cap)
    return RdecGate(passes = true, kind = s.rdec_gen != 0l ? RdecPass.superseded : RdecPass.unhomed) if (!rdec_owns(s, s.rdec_region))
    return RdecGate()
}

//! a decode step's rungs for `s` at `pos`; none moves state, so a caller can ask them ahead of the step
def private rdec_step_gate(t : Model; s : Session; pos : int64) : RdecGate {
    let codec = rdec_session_codec_gate(s)
    return codec if (codec.passes)
    return RdecGate(passes = true, kind = RdecPass.cap, a = pos, b = g_rdec_cap) if (pos + 1l > g_rdec_cap)
    return RdecGate(passes = true, kind = RdecPass.rewind, a = pos, b = s.dn_pos) if (rdec_rewinds(t, s, pos))
    return RdecGate()
}

//! the seat serves past `gate`; a pass is counted
def private rdec_gate_serves(gate : RdecGate) : bool {
    return true if (!gate.passes)
    rdec_pass_once(gate.kind, gate.a, gate.b)
    return false
}

//! what a passing `gate` passes on
[cold_path]
def private rdec_gate_text(gate : RdecGate) : string => rdec_pass_text(gate.kind, gate.a, gate.b)

//! the region a head seat (the draft or the verify) serves `s` in through row `end`, or -1 with the pass counted
def private rdec_head_seat_region(s : Session; end : int64) : int64 => rdec_gate_serves(rdec_head_seat_gate(s, end)) ? s.rdec_region : -1l

//! why a round of `k` drafts for `s` at `pos` would find the head seats passing, "" where they serve it: a cold round
//! steps plain, where the one-row seat brings the session's rows to the device
[hot_path, unused_argument(t)]
def private rdec_round_cold_why(t : Model; s : Session; pos, k : int64) : string {
    let gate = rdec_head_seat_gate(s, pos + k + 1l)
    return gate.passes ? rdec_gate_text(gate) : ""
}

def private vulkan_resident_draft_go(t : Model; var s : Session; token, row : int64; pick_only : bool) : int64 {
    return -1l if (!g_rdec_active || !rdec_draft_installed())
    let r = rdec_head_seat_region(s, row + 1l)
    return -1l if (r < 0l)
    g_rdec_regions[r].used = ++g_rdec_tick
    rdec_select_region(r)
    let c = t.config
    g_rdec_x |> grow_resize(c.dim)
    if (!g_rdec_emb_gpu) {   //! with the table on the device the draft command gathers the row off the token's id
        embed_row(t, token, unsafe(addr(g_rdec_x[0])))   // unscaled, as `forward_mtp` embeds
    }
    g_rdec_cossin |> grow_resize(g_rdec_cos_elems)
    rdec_rope_rows(t, row, g_rdec_cossin, 0l)
    var pick = -1l
    with_host_experts(t, s) {
        pick = rdec_draft(g_rdec_x, g_rdec_emb_gpu ? token : -1l, s.mtp_h, g_rdec_cossin, row, pick_only, s.logits, @@rdec_host_experts_step)
    }
    return -1l if (pick < 0l)
    g_sel_landing = rdec_sel_landing()   //! the landing the round reads after the seat: its finite checks below read the row flag
    s.sel_row1 = g_sel_landing.rows > 0l ? 1l : 0l
    if (!pick_only && s.sel_row1 == 0l) {
        rdec_landed_finite(s.logits, 0l, pick, "draft", row)
    }
    rdec_land_carry(0l, s.mtp_h)
    s.mtp_h_pos1 = 0l   // the head's own hidden, not a trunk row: the prefill seam must not consume it
    rdec_head_device_wrote(r, row, row + 1l)
    return pick
}

var private g_rdec_verifies = 0l
var private @scratch g_rdec_verify_picks : array<int64>
var private @scratch @exact_size g_rdec_verify_head_embeds : array<float>
var private @scratch @exact_size g_rdec_verify_head_rope : array<float>

//! How many speculative verifies the resident driver served in this process (a cell's served witness)
def moe_gpu_resident_verifies() : int64 => g_rdec_verifies

var private g_rdec_experts_host = false
var private g_rdec_host_layers = 0l

//! the armed model sums some routed layers' experts on the host (a hyper-connection MoE, or a plain MoE the card's room does not hold whole): the split token command's form
def gpu_resident_experts_host_() : bool => g_rdec_active && g_rdec_experts_host

//! The routed layers of the armed model whose experts serve on the host - the first this many in layer order; 0 = every expert on the device.
def gpu_resident_host_layers() : int64 => g_rdec_active ? g_rdec_host_layers : 0l

var private g_rdec_mirror_slabs = 0l
var private g_rdec_mirror_bytes = 0l

//! the K/V mirror slabs the armed driver binds (`resident_mirror_slabs`); 0 with no driver armed
def gpu_resident_mirror_slabs() : int64 => g_rdec_active ? g_rdec_mirror_slabs : 0l

//! the bytes the armed driver's K/V mirror charges the card, both sides over every region (`resident_mirror_bytes`); 0 with no driver armed
def gpu_resident_mirror_bytes() : int64 => g_rdec_active ? g_rdec_mirror_bytes : 0l

//! the rows past a sliding layer's window its ring holds on the armed driver (`kv_ring_rows`' slack); 0 = no ring armed
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def gpu_resident_kv_ring_slack() : int64 => g_rdec_active ? g_rdec_ring_slack : 0l

//! the rows the last device verify landed
def moe_gpu_resident_verify_rows() : int64 => long_length(g_rdec_verify_picks)

//! Row `i`'s pick of the last device verify, the argmax of the logits it landed (-1 past its rows)
def moe_gpu_resident_verify_pick(i : int64) : int64 => (i >= 0l && i < long_length(g_rdec_verify_picks)) ? g_rdec_verify_picks[i] : -1l

//! The positions the mirror region `s` owns holds (-1 where it owns none): the rows past them are dead
def moe_gpu_resident_rows(s : Session) : int64 => rdec_owns(s, s.rdec_region) ? g_rdec_regions[s.rdec_region].cnt : -1l

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]   //! per speculative round
def private vulkan_resident_verify(t : Model; var s : Session; toks : array<int64>; n, pos : int64; pick_only : bool) : bool {
    let seq0 = g_rdec_pass_seq
    let served = vulkan_resident_verify_gated(t, s, toks, n, pos, pick_only)
    rdec_device_home_guard(s, served, "verify", seq0)
    if (!served) {
        rdec_head_hydrate(t, s, pos)
        rdec_head_host_writes(s, pos, pos + n - 1l)
    }
    return served
}

def private vulkan_resident_verify_gated(t : Model; var s : Session; toks : array<int64>; n, pos : int64; pick_only : bool) : bool {
    return false if (!g_rdec_active || !rdec_verify_installed() || !get_mtp_spec())   //! with the knob off the last layer stores no row for the verify to land
    rdec_block_caps_sync(t)
    return false if (mtp_block_attached(t) && !(rdec_verify_plain() && g_rdec_bcaps_on))   //! a block drafter's rows step with no head row, their layer rows captured
    let r = rdec_head_seat_region(s, pos + n)
    return false if (r < 0l)
    if (pos > g_rdec_regions[r].cnt) {
        rdec_pass_fail(RdecPass.gap, pos, g_rdec_regions[r].cnt)
        return false
    }
    let c = t.config
    if (c.recr_mask != 0ul && pos != s.dn_pos) {
        rdec_pass_fail(RdecPass.rewind, pos, s.dn_pos)
        return false
    }
    rdec_select_region(r)
    let rows = rdec_verify_rows()
    if (n > rows) {
        rdec_verify_rows_panic(rows, n)
    }
    g_rdec_regions[r].used = ++g_rdec_tick
    return vulkan_resident_verify_go(t, s, toks, n, pos, r, pick_only)
}

//! the verify's rows: the trunk rows and the head's unscaled embeds - their ids where the command gathers them, else the host's rows - and both rope sets
def private rdec_verify_rows_stage(t : Model; s : Session; toks : array<int64>; n, pos : int64) {
    let c = t.config
    let dim = c.dim
    let ce = g_rdec_cos_elems
    g_rdec_x_n |> grow_resize(dim * n)
    g_rdec_cos_n |> grow_resize(ce * n)
    g_rdec_verify_head_embeds |> grow_resize(dim * n)
    g_rdec_verify_head_rope |> grow_resize(ce * n)
    g_rdec_row_ids |> clear()
    if (g_rdec_emb_gpu) {
        g_rdec_row_ids |> push_from(toks)
        g_rdec_row_ids |> resize(n)
    }
    for (i in range64(n)) {
        if (!g_rdec_emb_gpu) {
            unsafe {
                embed_row(t, toks[i], addr(g_rdec_x_n[i * dim]))
                embed_row(t, toks[i], addr(g_rdec_verify_head_embeds[i * dim]))   // unscaled, as `forward_mtp` embeds
            }
        }
        rdec_rope_rows(t, pos + i + s.rope_pos_delta, g_rdec_cos_n, i * ce)
        rdec_rope_rows(t, pos - 1l + i, g_rdec_verify_head_rope, i * ce)
    }
    if (!g_rdec_emb_gpu && c.embed_scale != 1.0) {
        scale_inplace(unsafe(addr(g_rdec_x_n[0])), c.embed_scale, dim * n)
    }
}
var private g_rdec_seat_accepts = 0l
var private g_rdec_seat_accept_on = true

//! Test A/B seat: the verify seat lands a greedy round's accept (the default) or every row's logits for the round's walk -
//! what a probe that reads the verify's rows asks for
def set_gpu_resident_seat_accept(on : bool) {
    g_rdec_seat_accept_on = on
}

//! the verifies whose greedy accept the seat landed (the rows' picks alone down, one row's logits late)
def gpu_resident_seat_accepts : int64 => g_rdec_seat_accepts

var private @scratch g_rdec_vj_regs : array<int64>
var private @scratch g_rdec_vj_h0 : array<float>
var private @scratch g_rdec_vj_side : array<float>
var private @scratch g_rdec_vj_logits : array<float>
var private @scratch g_rdec_vj_picks : array<int64>
var private @scratch g_rdec_vj_hid : array<float>
var private g_rdec_verify_joint = false   //! the last verify was the streams' joint one: a stream's reject replays its own rows (`mtp_vbatch`)
var private g_rdec_joint_verifies = 0l

//! How many joint verifies of several streams the resident driver served in this process (a cell's served witness)
def moe_gpu_resident_joint_verifies() : int64 => g_rdec_joint_verifies

//! the streams' regions into `g_rdec_vj_regs`, each at its verify's rows: the rows the streams bring in all, or -1 where a stream
//! has no seat - its region, its rows under the driver's verify rows, the head's rows under its position
def private rdec_vj_seat(sessions : array<Session?>; pos, nr : array<int64>; plain : bool) : int64 {
    let ng = long_length(sessions)
    let vrows = rdec_verify_rows()
    g_rdec_vj_regs |> clear()
    g_rdec_vj_regs |> reserve(ng)
    var total = 0l
    for (g in range64(ng)) {
        let r = rdec_head_seat_region(*sessions[g], pos[g] + nr[g])
        return -1l if (r < 0l || pos[g] < 1l || pos[g] > g_rdec_regions[r].cnt || pos[g] != sessions[g].dn_pos || nr[g] > vrows || (!plain && g_rdec_regions[r].head_cnt < pos[g] - 1l))
        g_rdec_vj_regs |> push(r)
        total += nr[g]
    }
    return total
}

//! the streams' `total` rows staged for one command: every row's embed and rope, the head's embed and rope a row back, the side
//! rows and each stream's pre-draft carry, the streams' recurrent slots owned and their regions marked used
def private rdec_vj_stage(t : Model; var sessions : array<Session?>; pos, nr : array<int64>; total : int64; plain : bool) {
    let c = t.config
    let ng = long_length(sessions)
    let dim = c.dim
    let vocab = c.vocab_size
    let ce = g_rdec_cos_elems
    let carry_dim = mtp_h_dim(c)
    let side_w = ple_in_dim(c)
    g_rdec_x_n |> grow_resize(dim * total)
    g_rdec_cos_n |> grow_resize(ce * total)
    g_rdec_verify_head_embeds |> grow_resize(dim * total)
    g_rdec_verify_head_rope |> grow_resize(ce * total)
    g_rdec_vj_h0 |> grow_resize(carry_dim * ng)
    g_rdec_vj_side |> grow_resize(side_w * total)
    g_rdec_vj_logits |> grow_resize(vocab * total)
    g_rdec_vj_picks |> grow_resize(total)
    g_rdec_vj_hid |> grow_resize(carry_dim * total)
    var row = 0l
    for (g in range64(ng)) {
        var s & = unsafe(*sessions[g])
        let n = nr[g]
        let p = pos[g]
        let r = g_rdec_vj_regs[g]
        kv_ensure(s, p + n)
        s.dn_pos = p + n
        rdec_select_region(r)
        rdec_dn_own_all(s, c.n_layers)
        g_rdec_regions[r].used = ++g_rdec_tick
        for (i in range64(n)) {
            unsafe {
                embed_row(t, s.mtp_vbatch[i], addr(g_rdec_x_n[(row + i) * dim]))
                embed_row(t, s.mtp_vbatch[i], addr(g_rdec_verify_head_embeds[(row + i) * dim]))   // unscaled, as `forward_mtp` embeds
            }
            rdec_rope_rows(t, p + i + s.rope_pos_delta, g_rdec_cos_n, (row + i) * ce)
            rdec_rope_rows(t, p - 1l + i, g_rdec_verify_head_rope, (row + i) * ce)
        }
        mtp_ple_window_snapshot(s)
        rdec_pre_stack_rows(t, s, s.mtp_vbatch, n, p)
        if (side_w > 0l && s.ple_side_ctx) {   // every stream's rows go as ctx words, or none does: the streams are one home's
            let ctx_n = c.ple_ngram_size
            g_rdec_vj_ctx |> resize(total * ctx_n)
            for (k in range64(n * ctx_n)) {
                g_rdec_vj_ctx[row * ctx_n + k] = s.ple_ctx_b[k]
            }
            s.ple_side_ctx = false
            if (row + n == total) {
                rdec_ngram_ctx(g_rdec_vj_ctx, total)
            }
        } elif (side_w > 0l) {
            copy_floats(s.ple_emb_b, 0l, g_rdec_vj_side, row * side_w, n * side_w)
        }
        if (!plain) {
            verify(long_length(s.mtp_xb_save) >= carry_dim, "dasLLAMA resident joint verify: the round saved no pre-draft carry in mtp_xb_save - engine bug")
            copy_floats(s.mtp_xb_save, 0l, g_rdec_vj_h0, g * carry_dim, carry_dim)
        }
        row += n
    }
    if (c.embed_scale != 1.0) {
        scale_inplace(unsafe(addr(g_rdec_x_n[0])), c.embed_scale, dim * total)
    }
}

//! stream `g`'s `n` rows of the joint verify landed from row `row` of the command's: its picks, its carries, its logits where a
//! guard step landed them, and its region's rows
def private rdec_vj_land(t : Model; var s : Session; row, n, p, r : int64; plain, landed : bool) {
    let c = t.config
    let vocab = c.vocab_size
    let carry_dim = mtp_h_dim(c)
    s.mtp_logits_b |> overwrite_resize(n * vocab)
    s.mtp_hrows |> overwrite_resize(n * carry_dim)
    s.mtp_picks |> resize(n)
    for (i in range64(n)) {
        s.mtp_picks[i] = g_rdec_vj_picks[row + i]
    }
    copy_floats(g_rdec_vj_hid, row * carry_dim, s.mtp_hrows, 0l, n * carry_dim)
    if (landed) {   // a guard step landed the rows' logits: checked wherever they land
        copy_floats(g_rdec_vj_logits, row * vocab, s.mtp_logits_b, 0l, n * vocab)
        for (i in range64(n)) {
            rdec_landed_finite(s.mtp_logits_b, i * vocab, s.mtp_picks[i], "verify", p + i)
        }
    }
    copy_floats(s.mtp_hrows, 0l, s.mtp_h0, 0l, carry_dim)
    copy_floats(s.mtp_hrows, (n - 1l) * carry_dim, s.mtp_h, 0l, carry_dim)
    s.mtp_h_pos1 = p + n
    s.sel_row1 = 0l
    rdec_rows_hold(s, r, p + n)
    if (plain) {
        rdec_block_caps_land(s, false, row, n, p)
    } else {
        rdec_head_device_wrote(r, p - 1l, p + n - 1l)
    }
    rdec_host_mark(s, false)
}

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-groups")]   //! per joint round
def private vulkan_resident_verify_groups(t : Model; var sessions : array<Session?>; pos, nr : array<int64>; pick_only : bool) : bool {
    return false if (!g_rdec_active || !rdec_verify_installed() || !get_mtp_spec() || !pick_only)
    let c = t.config
    rdec_block_caps_sync(t)
    let plain = mtp_block_attached(t)
    return false if (!c.hyper_conn || c.recr_mask == 0ul || g_rdec_experts_host || (plain && !(rdec_verify_plain() && g_rdec_bcaps_on)))
    let ng = long_length(sessions)
    let total = rdec_vj_seat(sessions, pos, nr, plain)
    return false if (total < 0l || ng < 2l || total > rdec_token_n_rows())
    rdec_vj_stage(t, sessions, pos, nr, total, plain)
    g_rdec_split_rows_in_flight = true
    let ok = rdec_verify_groups(g_rdec_x_n, g_rdec_cos_n, g_rdec_verify_head_embeds, plain ? g_rdec_no_rows : g_rdec_verify_head_rope, g_rdec_vj_h0, g_rdec_vj_side, g_rdec_vj_regs, pos, nr, true,
        g_rdec_vj_logits, g_rdec_vj_picks, g_rdec_vj_hid)
    g_rdec_split_rows_in_flight = false
    verify(ok, "dasLLAMA resident joint verify: the driver declined rows the seat's checks passed - engine bug")
    let landed = rdec_verify_landed_logits()
    var row = 0l
    for (g in range64(ng)) {
        rdec_vj_land(t, *sessions[g], row, nr[g], pos[g], g_rdec_vj_regs[g], plain, landed)
        row += nr[g]
    }
    g_sel_landing = rdec_sel_landing()
    g_rdec_verify_joint = true
    g_rdec_verifies += ng
    g_rdec_joint_verifies++
    return true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def private vulkan_resident_verify_go(t : Model; var s : Session; toks : array<int64>; n, pos, r : int64; pick_only : bool) : bool {
    g_rdec_verify_joint = false
    let c = t.config
    let vocab = c.vocab_size
    kv_ensure(s, pos + n)
    if (c.recr_mask != 0ul) {
        if (pos == 0l) {
            dn_reset(s)
        }
        s.dn_pos = pos + n
        rdec_dn_own_all(s, c.n_layers)
    }
    let carry_dim = mtp_h_dim(c)
    rdec_verify_rows_stage(t, s, toks, n, pos)
    if (c.hyper_conn) {
        mtp_ple_window_snapshot(s)
        g_rdec_verify_toks |> resize(n)
        for (i in range64(n)) {
            g_rdec_verify_toks[i] = toks[i]
        }
        rdec_pre_stack_rows(t, s, toks, n, pos)
    }
    s.mtp_logits_b |> overwrite_resize(n * vocab)   // sized under a pick ask too: a guard step lands the rows' logits for the over-commit check
    s.mtp_hrows |> overwrite_resize(n * carry_dim)
    s.mtp_picks |> resize(n)
    verify(long_length(s.mtp_xb_save) >= carry_dim, "dasLLAMA resident verify: the round saved no pre-draft carry in mtp_xb_save - engine bug")
    let plain = mtp_block_attached(t)   //! a block drafter's round: the head drafted nothing, so the rows step with no head row
    verify(plain || g_rdec_regions[r].head_cnt >= pos - 1l, "dasLLAMA resident verify: the device holds no head rows below the re-warm's first row - the round's draft leaves them there; engine bug")
    //! the round's greedy accept at the seat: the rows land their picks alone, the leading run of picks that equal their drafts is
    //! the count, and the one row the round continues from lands its logits late - megabytes of rows the walk never reads stay up
    let seat_accept = g_rdec_seat_accept_on && plain && !pick_only && mtp_seat_accept_walk_asked() && rdec_logits_rows_installed() && !c.hyper_conn
    var ok = false
    if (s.ple_side_ctx) {
        rdec_ngram_ctx(s.ple_ctx_b, n)
        s.ple_side_ctx = false
    }
    with_host_split_rows(t, s) {
        ok = rdec_verify(g_rdec_x_n, g_rdec_cos_n, g_rdec_verify_head_embeds, plain ? g_rdec_no_rows : g_rdec_verify_head_rope, s.mtp_xb_save, s.ple_emb_b, g_rdec_row_ids, pos, n, pick_only || seat_accept,
            s.mtp_logits_b, s.mtp_picks, s.mtp_hrows, @@rdec_host_experts_rows)
    }
    verify(ok, "dasLLAMA resident verify: the driver declined rows it answered it steps - engine bug")
    rdec_held_drafts(s.mtp_vbatch, n - 1l)   // a pass the verify's wait covered: its drafts, ahead of the walk over the picks
    g_sel_landing = rdec_sel_landing()
    s.sel_row1 = g_sel_landing.rows > 0l ? 1l : 0l
    g_rdec_verify_picks |> resize(n)
    for (i in range64(n)) {
        g_rdec_verify_picks[i] = s.mtp_picks[i]
    }
    if (seat_accept && s.sel_row1 == 0l && !rdec_verify_landed_logits()) {
        let a = mtp_seat_accept_walk(s, n - 1l)
        rdec_logits_rows(a, 1l, s.logits)
        rdec_landed_finite(s.logits, 0l, s.mtp_picks[a], "verify", pos + a)
        mtp_seat_accept_landed(a)
        g_rdec_seat_accepts++
    }
    let rows_landed = !pick_only && !seat_accept
    if ((rows_landed || rdec_verify_landed_logits()) && s.sel_row1 == 0l) {   // a guard round under the pick ask lands the logits too, and they are checked wherever they land
        for (i in range64(n)) {
            rdec_landed_finite(s.mtp_logits_b, i * vocab, s.mtp_picks[i], "verify", pos + i)
        }
    }
    if (rows_landed && s.sel_row1 == 0l) {
        copy_floats(s.mtp_logits_b, 0l, s.mtp_logits, 0l, vocab)
        copy_floats(s.mtp_logits_b, (n - 1l) * vocab, s.logits, 0l, vocab)
    }
    copy_floats(s.mtp_hrows, 0l, s.mtp_h0, 0l, carry_dim)
    copy_floats(s.mtp_hrows, (n - 1l) * carry_dim, s.mtp_h, 0l, carry_dim)
    s.mtp_h_pos1 = pos + n
    rdec_rows_hold(s, r, pos + n)
    if (plain) {
        rdec_block_caps_land(s, false, 0l, n, pos)
    } else {
        rdec_head_device_wrote(r, pos - 1l, pos + n - 1l)
    }
    rdec_host_mark(s, false)   // the mirror advanced past any earlier hydration
    g_rdec_verifies++
    return true
}

var private g_rdec_rollbacks = 0l

//! How many rejected rounds the resident driver rolled back on the device in this process (a cell's served witness)
def moe_gpu_resident_rollbacks() : int64 => g_rdec_rollbacks

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]   //! per rejected round
def private vulkan_resident_rollback(t : Model; var s : Session; pos, a : int64) : bool {
    return false if (!g_rdec_active || !rdec_rollback_installed())
    let r = s.rdec_region
    return false if (!rdec_owns(s, r))
    rdec_select_region(r)
    let c = t.config
    if (c.recr_mask != 0ul) {
        return false if (!rdec_rollback(a))
        s.dn_pos = pos + a + 1l
    }
    if (c.hyper_conn) {
        mtp_ple_window_restore(s)
        if (g_rdec_verify_joint) {
            rdec_pre_stack_rows(t, s, s.mtp_vbatch, a + 1l, pos)
        } elif (a + 1l <= long_length(g_rdec_verify_toks)) {
            rdec_pre_stack_rows(t, s, g_rdec_verify_toks, a + 1l, pos)
        }
        s.ple_side_ctx = false   // the pass is for the session's window alone: nothing steps these rows
    }
    rdec_rows_hold(s, r, pos + a + 1l)
    rdec_head_rows_cut(s, pos + a)
    g_rdec_rollbacks++
    return true
}

var private @scratch g_rdec_verify_toks : array<int64>

// the resident whole-stack decode override (registered as "vulkan") — the mirror builds as positions arrive
[hot_path]   // per token
def private vulkan_resident_decode(t : Model; var s : Session; token, pos : int64) : bool {
    return false if (!rdec_takes(t))
    let seq0 = g_rdec_pass_seq
    let done = vulkan_resident_decode_go(t, s, token, pos)
    rdec_device_home_guard(s, done, "decode", seq0)
    if (!done && s.ple_gpu_pending) {   //! the gate took the pre-step and the driver then declined: the CPU pre-step runs late
        ple_pre_decode(t, s, token)
        s.ple_gpu_pending = false
    }
    return done
}

def private vulkan_resident_decode_go(t : Model; var s : Session; token, pos : int64) : bool {
    let gate = rdec_step_gate(t, s, pos)
    return rdec_pass_fail(gate.kind, gate.a, gate.b) if (gate.passes && gate.kind == RdecPass.cap)
    return false if (!rdec_gate_serves(gate))
    let c = t.config
    let r = rdec_bind_region(t, s)
    if (r < 0l) {
        return false
    }
    rdec_row_bind(t, s, r, pos, "one-row decode")
    rdec_block_caps_sync(t)
    let dim = c.dim
    let gathered = rdec_row_gathers()   //! the one-row command gathers the row off the token id; the split command reads the host's
    g_rdec_x |> grow_resize(dim)
    if (!gathered) {
        embed_row(t, token, unsafe(addr(g_rdec_x[0])))
        if (c.embed_scale != 1.0) {
            scale_inplace(unsafe(addr(g_rdec_x[0])), c.embed_scale, dim)
        }
    }
    g_rdec_cossin |> grow_resize(g_rdec_cos_elems)
    rdec_rope_rows(t, pos + s.rope_pos_delta, g_rdec_cossin, 0l)   // rope at the delta'd position; KV stays at pos
    let cnt = pos + 1l
    if (rdec_split_step(c)) {   // the split command: on a hyper-connection model forward() ran the side row's n-gram gather before this override; the routed sums run here between the segments
        if (c.hyper_conn && has_ple_ngram(c) && !s.ple_ring_device) {   //! the ring the CPU prefill (or a pass) wrote goes up once; the device advances it from there
            rdec_ngram_ring(unsafe(addr(s.ple_conv_hist[0])), true)
            s.ple_ring_device = true
        }
        rdec_land_pick(s, rdec_token_split_host(t, s, pos, cnt, s.pick_asked, s.logits))
    } elif (s.ple_gpu_pending) {
        if (gathered) {   //! the one-row command gathers the side row off the token id, as the embed row (the table rides the device with it)
            if (!s.sampled && pos + 2l <= g_rdec_cap && rdec_chain_wanted() && !g_rdec_bcaps_on) {
                g_rdec_cossin_next |> grow_resize(g_rdec_cos_elems)
                rdec_rope_rows(t, pos + 1l + s.rope_pos_delta, g_rdec_cossin_next, 0l)
                rdec_chain_ask(g_rdec_cossin_next)
            }
        } else {
            g_rdec_one_tok |> resize(1l)
            g_rdec_one_tok[0] = token
            resident_prefill_ple_rows(t, g_rdec_one_tok, 1l)
        }
        rdec_land_pick(s, rdec_token(g_rdec_x, g_rdec_cossin, g_rdec_ple_rows, gathered ? token : -1l, pos, cnt, s.pick_asked, s.logits))
        s.ple_gpu_pending = false
    } else {
        if (gathered && !s.sampled && pos + 2l <= g_rdec_cap && rdec_chain_wanted() && !g_rdec_bcaps_on) {
            g_rdec_cossin_next |> grow_resize(g_rdec_cos_elems)
            rdec_rope_rows(t, pos + 1l + s.rope_pos_delta, g_rdec_cossin_next, 0l)
            rdec_chain_ask(g_rdec_cossin_next)
        }
        rdec_land_pick(s, rdec_token(g_rdec_x, g_rdec_cossin, s.ple_inp, gathered ? token : -1l, pos, cnt, s.pick_asked, s.logits))   //! forward() ran the PLE pre-step into s.ple_inp before the override; empty elsewhere
    }
    rdec_stash_carry(c, s, 0l, pos + 1l)
    rdec_block_caps_land(s, false, 0l, 1l, pos)
    rdec_rows_hold(s, r, pos + 1l)
    rdec_host_mark(s, false)   // the mirror advanced past any earlier hydration
    decode_override_logits_done()   // logits produced on device
    return true
}

var private @scratch @exact_size g_rdec_ple_rows : array<float>   //! the gather half of the per-layer-embedding pre-step, position-major, when the driver finishes it on device
var private @scratch g_rdec_ple_ctx : array<uint>   //! an N-row step's ctx words where the home gathers the n-gram side rows, [rows x ngram_size]
var private @scratch g_rdec_vj_ctx : array<uint>   //! ... and a joint verify's, the streams' rows back to back

//! the pre-step of rows the driver steps itself - a verify's, a rollback's: under a home that gathers the n-gram side rows it
//! leaves the rows' ctx words (`Session.ple_side_ctx`, which the caller hands on or drops), else the gathered rows
def private rdec_pre_stack_rows(t : Model; var s : Session; toks : array<int64>; n, pos : int64) {
    return if (t.blocks.pre_stack_prefill == null)
    s.ple_side_ctx = s.device_kv && has_ple_ngram(t.config) && rdec_ngram_device()
    invoke(t.blocks.pre_stack_prefill, t, s, toks, n, pos)
}

var private g_rdec_hx_t : Model const?   //! the model and session the host's routed sums run on, set around one split token
var private g_rdec_hx_s : Session?

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private rdec_split_step(c : Config) : bool => g_rdec_experts_host || c.hyper_conn

//! the caller leaves the row in `g_rdec_x` and the rope in `g_rdec_cossin`
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private rdec_token_split_host(t : Model; var s : Session; pos, cnt : int64; pick_only : bool; var logits : array<float>) : int64 {
    var picked = -1l
    with_host_experts(t, s) {
        if (!empty(g_rdec_seed)) {
            rdec_ring_seed_step(t)
        }
        let tracing = !empty(g_env_gpu.gpu_dec_trace) && rdec_dec_trace_begin()
        if (s.ple_step_ctx) {
            rdec_ngram_ctx(s.ple_ctx_b, 1l)
            s.ple_step_ctx = false
        }
        picked = rdec_token_split(g_rdec_x, g_rdec_cossin, t.config.hyper_conn ? s.ple_emb : g_rdec_no_side, pos, cnt, pick_only, logits, @@rdec_host_experts_step)
        if (tracing) {
            rdec_dec_trace_end()
        }
    }
    return picked
}

//! `blk` runs with the host's routed sums pointed at model `t` and session `s`
def private with_host_experts(t : Model; var s : Session; blk : block<() : void>) {
    g_rdec_hx_t = unsafe(addr(t))
    g_rdec_hx_s = unsafe(addr(s))
    invoke(blk)
    g_rdec_hx_t = null
    g_rdec_hx_s = null
}

//! `with_host_experts` over the split command's rows: the device's combine reads the pool's hit slots, so a pooled layer's
//! host sums go through the one hit chain over the rows (`rdec_hot_rows_step`)
def private with_host_split_rows(t : Model; var s : Session; blk : block<() : void>) {
    with_host_experts(t, s) {
        g_rdec_split_rows_in_flight = true
        invoke(blk)
        g_rdec_split_rows_in_flight = false
    }
}

var private g_rdec_no_side : array<float>

let private RDEC_HOT_SLOTS_YIELD = 32l    //! the auto arm's slots a layer the mirror's context yields room for, where none fit beside the whole mirror
let private RDEC_HOT_CTX_FLOOR = 32_768l  //! the context the mirror keeps whatever the pool asks

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def resident_hot_floor_ctx(seq_cap : int64; strict : bool) : int64 => strict ? seq_cap : min(seq_cap, RDEC_HOT_CTX_FLOOR)
let private RDEC_HOT_SLOTS_MIN = 4l       //! under this the pool's hits do not pay for its submit
let private RDEC_HOT_DECAY = 256l         //! a layer's pick counts halve every this many routed rows
let private RDEC_HOT_SWAPS_STEP = 1l      //! experts a decode step may swap into a full pool
let private RDEC_HOT_FILLS_STEP = 2l      //! ... and into free slots
let private RDEC_HOT_SWAPS_WINDOW = 8l    //! experts a window's host step may swap into a full pool
let private RDEC_HOT_PICKS = int(max(RDEC_ROUTED_SLOTS, CUD_ROUTED_SLOTS))   //! a step's picks at most: the routed slots of the home that stages the most
let HOT_SLOTS_AUTO = -1l                  //! the pool's slot count unasked: the plan sizes it
let HOT_SLOTS_NONE = 0l                   //! ... asked away
let RDEC_HOT_WINDOW_MIN = 32l     //! under this many rows a window's picks stay the host's: the chain's submit costs more than their sums
let private RDEC_HOT_SAY_PICKS = 15_360l  //! the profile line's period in picks: 32 tokens of 48 routed layers at ten picks

//! a routed layer's pool as the host sees it: the slot every expert sits in, the expert every slot holds, the pick counts
struct private HotLayer {
    on : bool
    base, stride : int64      //! the offset the gate plane's slot 0 answers to in the tier's expert chains; the up and down planes a stride and two past it
    @exact_size slot_of : array<int>      //! [ne] the expert's slot, -1 = on the host
    @exact_size expert_of : array<int>    //! [slots] the slot's expert, -1 = free
    @exact_size landing : array<bool>     //! [slots] the slot's expert is this step's DMA fill, unread until the next submit: the step sums it on the host
    @exact_size heat : array<float>       //! [ne] decaying pick counts
    rows : int64              //! routed rows counted since the last decay
    nfree : int64
    @scratch order : array<int>   //! a window's candidates, hottest first
    hits, picks, swaps : int64    //! the layer's own counts since the pool armed: the profile's per-layer line
    unstreamed_said : bool        //! the unstreamed-layer decline said for this pool (`rdec_hot_window_unstreamed`)
    ring : bool                   //! the layer's decode experts live in the home's cache ring (`rdec_ring_form`): no slots, the heat alone is kept
}

var private g_rdec_hot : array<HotLayer>
var private g_rdec_hot_slots = 0l
var private g_rdec_hot_declined : table<string>   //! the window fallbacks said, a reason once
var private g_rdec_hot_hits = 0l
var private g_rdec_hot_picks = 0l
var private g_rdec_hot_uploads = 0l
var private g_rdec_hot_window_hits = 0l   //! a window's slot rows the device served
var private g_rdec_hot_window_rows = 0l   //! ... of the slot rows of the windows the chain took
var private g_rdec_hot_dma_placed = 0l    //! the experts the DMA fill landed in the pool
var private g_rdec_dec_meet_steps = 0l    //! the token steps whose picks the decode meet claimed
var private g_rdec_hot_gather_us = 0l
var private g_rdec_hot_upload_us = 0l
var private g_rdec_hot_said : tuple<hits : int64; picks : int64; uploads : int64; gather_us : int64; upload_us : int64>
var private @scratch g_hot_wq1 : array<uint8>
var private @scratch g_hot_ws1 : array<uint8>
var private @scratch g_hot_wq3 : array<uint8>
var private @scratch g_hot_ws3 : array<uint8>
var private @scratch g_hot_wq2 : array<uint8>
var private @scratch g_hot_ws2 : array<uint8>

//! The slots a routed layer's hot expert pool holds on the armed driver; 0 = no pool.
def gpu_resident_hot_slots() : int64 => g_rdec_hot_slots

//! The hot pool's counts since the driver armed: `dma` under DASLLAMA_GPU_HOT_DMA, `share_fills` / `share_seen` under DASLLAMA_GPU_HOT_SHARE, `meet_steps` under DASLLAMA_GPU_DEC_MEET
def gpu_resident_hot_stats() : tuple<hits : int64; picks : int64; uploads : int64; window_hits : int64; window_rows : int64; dma : int64; share_fills : int64; share_seen : int64; meet_steps : int64>
    => (hits = g_rdec_hot_hits, picks = g_rdec_hot_picks, uploads = g_rdec_hot_uploads, window_hits = g_rdec_hot_window_hits, window_rows = g_rdec_hot_window_rows,
        dma = g_rdec_hot_dma_placed, share_fills = g_rdec_hot_share_fills, share_seen = g_rdec_hot_share_seen, meet_steps = g_rdec_dec_meet_steps)

//! one slot's bytes across the host layers: an expert's gate, up and down planes in device layout
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private resident_hot_slot_bytes_host_layers(t : Model; host_layers : int64) : int64 {
    var bytes = 0l
    var routed_idx = 0l
    for (l in range64(resident_routed_layers(t))) {
        continue if (!layer_is_moe(t, l))
        routed_idx++
        break if (routed_idx > host_layers)
        bytes += resident_expert_planes_bytes(t, l, 1l)
    }
    return bytes
}

//! the pool's slot count asked: `DASLLAMA_GPU_HEAT`, else the want's count (a negative want no pool), else the auto arm
def private resident_hot_ask() : int64 {
    let want = gpu_want_heat()
    return g_env_gpu.gpu_heat ?? (want > 0l ? want : (want < 0l ? 0l : HOT_SLOTS_AUTO))
}

//! The slots a routed layer's pool takes from the room beside the whole mirror (`room_bytes`) or beside a mirror at its
//! floor (`floor_bytes`), a slot costing `slot_bytes_all_layers` over the routed layers; `want` > 0 is a count asked, < 0 the auto arm, 0 no pool
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def resident_hot_slots(want, room_bytes, floor_bytes, slot_bytes_all_layers, n_expert : int64) : int64 {
    return 0l if (want == HOT_SLOTS_NONE || slot_bytes_all_layers <= 0l)
    let beside = max(room_bytes, 0l) / slot_bytes_all_layers
    let yielded = max(floor_bytes, 0l) / slot_bytes_all_layers
    var slots = want > 0l ? min(want, yielded) : beside
    if (want == HOT_SLOTS_AUTO && slots < RDEC_HOT_SLOTS_YIELD) {
        let yield_slots = min(RDEC_HOT_SLOTS_YIELD, yielded)
        if (yield_slots > slots) {
            slots = yield_slots
        }
    }
    slots = min(slots, n_expert)
    return slots >= RDEC_HOT_SLOTS_MIN ? slots : 0l
}

//! The pool's share of the plan: the slots (`resident_hot_slots` over the room the chain's scratch leaves, capped by
//! `hot_cap` where a first plan settled one), their bytes, and the chain's scratch - charged only with a pool
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def resident_hot_fit(want, hot_cap, room_bytes, floor_bytes, slot_bytes_all_layers, n_expert : int64) : tuple<slots : int64; hot_bytes : int64; chain_bytes : int64> {
    var slots = resident_hot_slots(want, room_bytes - rdec_hot_chain_bytes(), floor_bytes - rdec_hot_chain_bytes(), slot_bytes_all_layers, n_expert)
    if (hot_cap != HOT_SLOTS_AUTO) {
        slots = min(slots, hot_cap)
    }
    return (slots = slots, hot_bytes = slots * slot_bytes_all_layers, chain_bytes = slots > 0l ? rdec_hot_chain_bytes() : 0l)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private resident_hot_arm(t : Model; plan : ResidentPlan) {
    let c = t.config
    g_rdec_hot |> clear()
    g_rdec_hot_slots = 0l
    g_rdec_hot_declined |> clear()
    g_rdec_seg_declined |> clear()
    g_rdec_seg_pass_said |> clear()
    g_rdec_scratch_said |> clear()
    g_rdec_peel_declined |> clear()
    g_rdec_hot_hits = 0l
    g_rdec_hot_picks = 0l
    g_rdec_hot_uploads = 0l
    g_rdec_hot_window_hits = 0l
    g_rdec_hot_window_rows = 0l
    g_rdec_hot_dma_placed = 0l
    g_rdec_hot_share_fills = 0l
    g_rdec_hot_share_seen = 0l
    g_rdec_dec_meet_steps = 0l
    g_rdec_hot_gather_us = 0l
    g_rdec_hot_upload_us = 0l
    g_rdec_hot_said = (hits = 0l, picks = 0l, uploads = 0l, gather_us = 0l, upload_us = 0l)
    if (!rdec_hot_installed()) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - no hot expert pool (the tier installed no pool seats)\n")
        return
    }
    let slot_bytes = resident_hot_slot_bytes_host_layers(t, plan.host_layers)
    let slots = plan.hot_slots
    rdec_ring_window(slots > 0l ? plan.window_ring_bytes : 0l)
    let asked = resident_hot_ask()
    let ask = (asked == HOT_SLOTS_AUTO ? "" : " (DASLLAMA_GPU_HEAT={asked})") + (rdec_ctx_asked_whole() ? " under the context asked whole (set_gpu_ctx_strict, DASLLAMA_GPU_CTX_STRICT), which the pool yields to" : "")
    if (slots == 0l) {
        let room = plan.usable_bytes - plan.weight_bytes - plan.kv_bytes - plan.scratch_bytes
        let why = (c.n_expert_used > int64(RDEC_HOT_PICKS) ? "{c.n_expert_used} picks a step pass the {RDEC_HOT_PICKS} routed slots" : (asked == HOT_SLOTS_NONE ? "none asked" : "{room >> 20l} MB left past the plan, {slot_bytes >> 20l} MB a slot across the routed layers"))
        to_log(LOG_INFO, "dasLLAMA: resident driver - no hot expert pool{ask}: {why}; DASLLAMA_GPU_HEAT=<slots> asks a count, 0 none\n")
        return
    }
    g_rdec_hot |> reserve_resize(resident_routed_layers(t))
    var armed = 0l
    var routed_idx = 0l
    for (l in range64(resident_routed_layers(t))) {
        continue if (!layer_is_moe(t, l))
        routed_idx++
        break if (routed_idx > plan.host_layers)
        let ef = resident_expert_fmts(t, l)
        let at = rdec_hot_layer(l, slots, ef.f1, ef.f3, ef.f2)
        continue if (at.base < 0l)
        var H & = unsafe(g_rdec_hot[l])
        H.on = true
        H.ring = rdec_ring_form()
        H.base = at.base
        H.stride = at.stride
        H.nfree = slots
        H.slot_of <- [for (_e in range64(c.n_expert)); -1]
        H.expert_of <- [for (_s in range64(slots)); -1]
        H.landing <- [for (_s in range64(slots)); false]
        H.heat |> reserve_resize(c.n_expert)
        H.order |> reserve(c.n_expert)
        armed++
    }
    g_rdec_hot_slots = armed > 0l ? slots : 0l
    set_rdec_ring_interest_fn(@@rdec_ring_heat)
    set_rdec_after_launch_fn(@@rdec_ring_offers_run)
    set_rdec_dev_table_fn(@@rdec_ring_dev_table)
    set_moe_rail_lap_fn(@@dec_lap_miss)
    ring_seed_load(t)
    g_rdec_ring_cool = g_env_gpu.gpu_ring_cool > 0.0 ? exp(-log(2.0) / g_env_gpu.gpu_ring_cool) : 1.0
    to_log(LOG_INFO, "dasLLAMA: resident driver - hot expert pool{ask}: {slots} slots on {armed} routed layers ({(armed > 0l ? slots * slot_bytes : 0l) >> 20l} MB); the host sums the picks outside it\n")
}

//! expert `e`'s plane of `kind` on layer `l` copied off the layer's pinned device-layout mirror into `wq` / `ws`
def private rdec_hot_gather(t : Model; l : int64; kind, e : int; @scratch var wq : array<uint8>; @scratch var ws : array<uint8>) {
    let p = resident_expert_plane(t, l, kind)
    if (!rare_expert_slot_copy(t, p.f, p.n, p.rows, p.off, p.off + int64(e) * p.n * p.rows, wq, ws)) {
        panic("dasLLAMA: the hot pool's slot fill of routed layer {l}, expert {e}: no pinned mirror holds the layer's stack (the arm turns a mirrorless layer's pool off)")
    }
}

//! expert `e` of layer `l` gathered into the scratch planes and uploaded into `slot`, whose expert leaves the pool
def private rdec_hot_place(t : Model; l : int64; var H : HotLayer; e, slot : int) {
    let t0 = ref_time_ticks()
    rdec_hot_gather(t, l, 1, e, g_hot_wq1, g_hot_ws1)
    rdec_hot_gather(t, l, 3, e, g_hot_wq3, g_hot_ws3)
    rdec_hot_gather(t, l, 2, e, g_hot_wq2, g_hot_ws2)
    let t1 = ref_time_ticks()
    rdec_hot_upload(l, int64(slot), g_hot_wq1, g_hot_ws1, g_hot_wq3, g_hot_ws3, g_hot_wq2, g_hot_ws2)
    g_rdec_hot_gather_us += get_time_nsec(t0) / 1000l - get_time_nsec(t1) / 1000l
    g_rdec_hot_upload_us += get_time_nsec(t1) / 1000l
    rdec_hot_seat(H, e, slot, false)
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rdec_hot_say {
    let d = (hits = g_rdec_hot_hits - g_rdec_hot_said.hits, picks = g_rdec_hot_picks - g_rdec_hot_said.picks, uploads = g_rdec_hot_uploads - g_rdec_hot_said.uploads,
        gather_us = g_rdec_hot_gather_us - g_rdec_hot_said.gather_us, upload_us = g_rdec_hot_upload_us - g_rdec_hot_said.upload_us)
    g_rdec_hot_said = (hits = g_rdec_hot_hits, picks = g_rdec_hot_picks, uploads = g_rdec_hot_uploads, gather_us = g_rdec_hot_gather_us, upload_us = g_rdec_hot_upload_us)
    if (g_env_gpu.gpu_prof) {
        let line = build_string() $(var w) {
            for (l in range64(long_length(g_rdec_hot))) {
                let H & = unsafe(g_rdec_hot[l])
                if (H.on) {
                    let pct = H.picks > 0l ? int(double(H.hits) * 100.0lf / double(H.picks)) : 0
                    w |> write("{l}:{pct}%/{H.swaps} ")
                }
            }
        }
        to_log(LOG_INFO, "hot expert pool per layer (hits%/swaps since the arm): {line}\n")
    }
    to_log(LOG_INFO, "hot expert pool: {d.hits} of {d.picks} picks on the device ({double(d.hits) * 100.0lf / double(max(d.picks, 1l)):.1f}%), {d.uploads} experts placed (gather {double(d.gather_us) / 1000.0lf:.1f} ms, upload {double(d.upload_us) / 1000.0lf:.1f} ms), {g_rdec_hot_dmas - g_rdec_hot_said_dmas} by DMA, {g_rdec_hot_share_fills - g_rdec_hot_said_share_fills} of them the share's\n")
    g_rdec_hot_said_dmas = g_rdec_hot_dmas
    g_rdec_hot_said_share_fills = g_rdec_hot_share_fills
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rdec_hot_note(var H : HotLayer; idx : int64 const?; n, rows : int64) {
    for (j in range64(n)) {
        H.heat[unsafe(idx[j])]++
    }
    H.rows += rows
    if (H.rows >= RDEC_HOT_DECAY) {
        H.rows = 0l
        for (h in H.heat) {
            h *= 0.5
        }
    }
}

//! the slot expert `e` may take: a free one, else the coldest slot outside the step's picks when `e` is past twice its heat
//! (`gate`), or at least its heat (the DMA fill's rule); -1 = none
def private rdec_hot_slot_for(H : HotLayer; e : int; idx : int64 const?; k : int64; gate : bool = true) : int {
    if (H.nfree > 0l) {
        return find_index(H.expert_of, -1)
    }
    let victim = rdec_hot_victim(H, idx, k)
    return victim < 0 ? -1 : (gate ? (H.heat[e] > 2.0 * H.heat[H.expert_of[victim]] + 1.0 ? victim : -1) : (H.heat[e] >= H.heat[H.expert_of[victim]] ? victim : -1))
}

//! the pool takes the `n` picks at `idx` it does not hold, each into the slot `rdec_hot_slot_for` offers, up to a step's
//! fill or swap budget for each of `nrows` rows
def private rdec_hot_fill(t : Model; l : int64; var H : HotLayer; idx : int64 const?; n, nrows : int64) {
    if (gpu_hot_dma()) {
        rdec_hot_fill_dma(t, l, H, idx, n)
        return
    }
    var budget = (H.nfree > 0l ? RDEC_HOT_FILLS_STEP : RDEC_HOT_SWAPS_STEP) * nrows
    rdec_hot_batch(true)
    for (j in range64(n)) {
        break if (budget == 0l)
        let e = int(unsafe(idx[j]))
        continue if (H.slot_of[e] >= 0)
        let slot = rdec_hot_slot_for(H, e, idx, n)
        continue if (slot < 0)
        rdec_hot_place(t, l, H, e, slot)
        budget--
    }
    rdec_hot_batch(false)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#pool-dma-fill")]
def private rdec_hot_fill_dma(t : Model; l : int64; var H : HotLayer; idx : int64 const?; n : int64) {
    for (j in range64(n)) {
        let e = int(unsafe(idx[j]))
        continue if (H.slot_of[e] >= 0)
        let slot = rdec_hot_slot_for(H, e, idx, n, false)
        continue if (slot < 0)
        rdec_hot_admit(t, l, H, e, slot)
    }
    rdec_hot_fill_share(t, l, H, idx, n)
}

def private rdec_hot_land(l : int64; var H : HotLayer) {
    for (sl in range(length(H.landing))) {
        H.landing[sl] = false
    }
    rdec_hot_dma_flush(l)
}

//! the slot a pick reads from, -1 = the host's: a slot whose fill is still landing is the host's this step
def private rdec_hot_hit_slot(H : HotLayer; e : int64) : int {
    let sl = H.slot_of[e]
    return (sl >= 0 && !H.landing[sl]) ? sl : -1
}

var private g_rdec_hot_share_fills = 0l       //! the misses the share admitted past the heat gate
var private g_rdec_hot_share_seen = 0l   //! the misses the heat gate left to the share's pass (its candidates, admitted or not)

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#pool-dma-fill")]
def private rdec_hot_fill_share(t : Model; l : int64; var H : HotLayer; idx : int64 const?; n : int64) {
    let share = gpu_hot_share()
    return if (share <= 0.0)
    H.order |> clear()
    for (j in range64(n)) {
        let e = int(unsafe(idx[j]))
        continue if (H.slot_of[e] >= 0 || (H.order |> has_value(e)))
        H.order |> push(e)
    }
    return if (empty(H.order))
    g_rdec_hot_share_seen += long_length(H.order)
    H.order |> sort() <| cmp_by(-H.heat[_])
    var want = int64(ceil(share * float(length(H.order))))
    let f1 = resident_expert_fmts(t, l).f1
    for (e in H.order) {
        break if (want <= 0l)
        let slot = rdec_hot_victim(H, idx, n)
        break if (slot < 0)
        continue if (!rdec_hot_dma(l, int64(slot), int64(e), t.we1_offs[l], f1))
        rdec_hot_seat(H, e, slot, true)
        g_rdec_hot_dma_placed++
        g_rdec_hot_dmas++
        g_rdec_hot_share_fills++
        want--
    }
}

//! the coldest slot outside the step's picks, a free one first; -1 = every slot is a pick
def private rdec_hot_victim(H : HotLayer; idx : int64 const?; k : int64) : int {
    if (H.nfree > 0l) {
        return find_index(H.expert_of, -1)
    }
    var victim = -1
    for (sl in range(length(H.expert_of))) {
        let ex = H.expert_of[sl]
        var picked = false
        for (j in range64(k)) {
            picked = picked || unsafe(idx[j]) == int64(ex)
        }
        continue if (picked)
        if (victim < 0 || H.heat[ex] < H.heat[H.expert_of[victim]]) {
            victim = sl
        }
    }
    return victim
}

//! the tables after expert `e` took `slot`: the slot's old expert leaves the pool; `landing` where a DMA still carries the bytes
def private rdec_hot_seat(var H : HotLayer; e, slot : int; landing : bool) {
    H.landing[slot] = landing
    let old = H.expert_of[slot]
    if (old >= 0) {
        H.slot_of[old] = -1
        H.swaps++
    } else {
        H.nfree--
    }
    H.expert_of[slot] = e
    H.slot_of[e] = slot
    g_rdec_hot_uploads++
}

//! expert `e` into `slot`: by DMA where the tier takes it (the decode meet's claims come here whatever `DASLLAMA_GPU_HOT_DMA`
//! says - that knob gates the one-row rail's step fill alone), the host's gather and upload otherwise; the tables follow
def private rdec_hot_admit(t : Model; l : int64; var H : HotLayer; e, slot : int) {
    if (!rdec_hot_dma(l, int64(slot), int64(e), t.we1_offs[l], resident_expert_fmts(t, l).f1)) {
        rdec_hot_place(t, l, H, e, slot)
        return
    }
    g_rdec_hot_dma_placed++
    rdec_hot_seat(H, e, slot, true)
    g_rdec_hot_dmas++
}

var private g_rdec_hot_dmas = 0l        //! the experts the DMA fill placed (the rest of the uploads took the host's path)
var private g_rdec_hot_said_dmas = 0l
var private g_rdec_hot_said_share_fills = 0l

//! returns the miss count: the misses packed to the front of s.moe_idx / s.moe_w, the hits handed to the device
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rdec_hot_step(t : Model; var s : Session; l : int64) : int64 {
    let k = t.config.n_expert_used
    var H & = unsafe(g_rdec_hot[l])
    var hit_slot : int64[RDEC_HOT_PICKS]
    var hit_w : float[RDEC_HOT_PICKS]
    var nh = 0l
    var km = 0l
    let idx = unsafe(addr<int64 const?>(s.moe_idx[0]))
    rdec_hot_note(H, idx, k, 1l)
    rdec_hot_fill(t, l, H, idx, k, 1l)
    for (j in range64(k)) {
        let sl = rdec_hot_hit_slot(H, s.moe_idx[j])
        if (sl >= 0) {
            hit_slot[nh] = int64(sl)
            hit_w[nh] = s.moe_w[j]
            nh++
        } else {
            s.moe_idx[km] = s.moe_idx[j]
            s.moe_w[km] = s.moe_w[j]
            km++
        }
    }
    rdec_hot_submit(l, nh, unsafe(addr<int64 const?>(hit_slot[0])), unsafe(addr<float const?>(hit_w[0])))
    rdec_hot_land(l, H)
    g_rdec_hot_hits += nh
    g_rdec_hot_picks += k
    H.hits += nh
    H.picks += k
    if (g_env_gpu.gpu_prof && g_rdec_hot_picks - g_rdec_hot_said.picks >= RDEC_HOT_SAY_PICKS) {
        rdec_hot_say()
    }
    return km
}

//! returns the device's region count; writes s.moe_exp_gpu, s.moe_w_gpu / s.moe_w_cpu, s.moe_offs1 / 3 / 2 and s.moe_inv
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rdec_hot_regions(t : Model; var s : Session; l, nrows : int64) : int64 {
    let c = t.config
    let ne = c.n_expert
    let nk = nrows * c.n_expert_used
    let ege = c.dim * c.n_ff_exp
    let H & = unsafe(g_rdec_hot[l])
    s.moe_exp_gpu |> grow_resize(ne)
    s.moe_w_gpu |> grow_resize(nk)
    s.moe_w_cpu |> grow_resize(nk)
    s.moe_inv |> grow_resize(nk)
    s.moe_ord |> clear()
    s.moe_ord |> reserve(ne)
    for (e in range64(ne)) {
        let cnt = s.moe_cnt[e] - (e == 0l ? 0l : s.moe_cnt[e - 1l])
        let pooled = H.slot_of[e] >= 0 && cnt > 0l
        s.moe_exp_gpu[e] = int8(pooled ? 1 : 0)
        if (pooled) {
            s.moe_ord |> push(int2(int(e), int(cnt)))
        }
    }
    lpt_order(s.moe_ord)
    let nreg = long_length(s.moe_ord)
    rdec_offs_begin(s)
    for (oe in s.moe_ord) {
        let e = int64(oe.x)
        rdec_offs_push(s, H.base + int64(H.slot_of[e]) * ege, H.stride, e, int64(oe.y))
    }
    for (j in range64(nk)) {
        let dev = s.moe_exp_gpu[s.moe_idx_b[j]] != int8(0)
        s.moe_w_gpu[j] = dev ? s.moe_w_b[j] : 0.0
        s.moe_w_cpu[j] = dev ? 0.0 : s.moe_w_b[j]
        s.moe_inv[s.moe_bkt[j]] = uint(j)
    }
    return nreg
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rdec_hot_window(t : Model; s : Session; l, nrows : int64) {
    let k = t.config.n_expert_used
    var H & = unsafe(g_rdec_hot[l])
    rdec_hot_note(H, unsafe(addr<int64 const?>(s.moe_idx_b[0])), nrows * k, nrows)
    H.order |> clear()
    for (e in range(length(H.heat))) {
        if (H.heat[e] > 0.0 && H.slot_of[e] < 0) {
            H.order |> push(e)
        }
    }
    H.order |> sort() <| cmp_by(-H.heat[_])
    var swaps = RDEC_HOT_SWAPS_WINDOW
    rdec_hot_batch(true)
    for (e in H.order) {
        break if (H.nfree == 0l && swaps == 0l)
        let filling = H.nfree > 0l
        let slot = rdec_hot_slot_for(H, e, null, 0l)
        break if (slot < 0)   //! the order descends: an expert the coldest slot outranks ends the walk
        rdec_hot_place(t, l, H, e, slot)   //! the host's fill even under the DMA knob: a prompt's windows stream their stacks on the transfer queue, and a DMA fill beside them cost the prompt a fifth
        if (!filling) {
            swaps--
        }
    }
    rdec_hot_batch(false)
}

var private g_rdec_trace_cmd = 0l      //! token commands since the load (DASLLAMA_GPU_DEC_TRACE counts them)
var private g_rdec_trace_live = false

//! DASLLAMA_GPU_DEC_TRACE: a token command opens - the job queue's trace starts at the asked one; true while it runs
[cold_path]
def private rdec_dec_trace_begin() : bool {
    g_rdec_trace_cmd++
    if (g_rdec_trace_cmd == g_env_gpu.gpu_dec_trace_at) {
        jobque_trace_start(1 << 20)
        set_trace_tags(true)
        dec_lap_trace(true)
        g_rdec_trace_live = true
    }
    if (g_rdec_trace_live) {
        trace_marker("token", int(g_rdec_trace_cmd))
    }
    return g_rdec_trace_live
}

//! ... and closes: past the asked count the trace stops and is saved
[cold_path]
def private rdec_dec_trace_end() {
    return if (g_rdec_trace_cmd + 1l < g_env_gpu.gpu_dec_trace_at + g_env_gpu.gpu_dec_trace_tokens)
    g_rdec_trace_live = false
    dec_lap_trace(false)
    set_trace_tags(false)
    jobque_trace_stop()
    let saved = jobque_trace_save(g_env_gpu.gpu_dec_trace)
    to_log(LOG_INFO, "dasLLAMA: resident driver - DASLLAMA_GPU_DEC_TRACE: {g_env_gpu.gpu_dec_trace_tokens} token commands from the {g_env_gpu.gpu_dec_trace_at}th {saved ? "saved to" : "recorded nothing for"} {g_env_gpu.gpu_dec_trace}\n")
}

//! the host's own picks of layer `l` off the device's logits, split over the layer's cache: returns the picks the host sums
def private rdec_host_pick_step(t : Model; var s : Session; l : int64; logits : float const?) : int64 {
    let c = t.config
    let ne = c.n_expert
    unsafe {
        memcpy(addr<void?>(s.moe_logits[0]), reinterpret<void const?>(logits), ne * 4l)
        if (c.moe_router_bias) {
            add_bias(s.moe_logits, 0l, t.fblob, t.router_b_off + l * ne, ne)
        }
        var ebp : float const?
        if (c.moe_exp_probs) {
            ebp = addr<float const?>(t.fblob[t.exp_probs_off + l * ne])
        }
        moe_select(c, addr(s.moe_logits[0]), s.moe_idx, s.moe_w, 0l, ebp)
        moe_down_scale_fold(t, l, s.moe_idx, s.moe_w, c.n_expert_used)
        moe_routed_note(t, s, l)
        rdec_trace_picks(l, 1l, c.n_expert_used, addr<int64 const?>(s.moe_idx[0]), addr<float const?>(s.moe_w[0]))
        dec_lap(DecClock.pick)
    }
    return rdec_ring_on(l) ? rdec_ring_step(t, s, l) : (rdec_hot_on(l) ? rdec_hot_step(t, s, l) : c.n_expert_used)
}

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#pool-meet-window")]
def private rdec_host_experts_step(l : int64; xb : float const?; logits : float const?; var acc : float?) {
    if (g_rdec_trace_live) {
        trace_marker("layer", int(l))
    }
    let picks = rdec_dev_picks(l)
    if (picks == null && gpu_dec_meet() && rdec_stream_prompt(l)) {
        g_rdec_dec_meet_steps++
        rdec_host_experts_rows(l, xb, logits, acc, 0l, 1l)
        if (rdec_hot_on(l)) {
            rdec_hot_submit(l, 0l, null, null)
        }
        return
    }
    unsafe {
        let t & = *g_rdec_hx_t
        var s & = *g_rdec_hx_s
        let c = t.config
        memcpy(addr<void?>(s.xb[0]), reinterpret<void const?>(xb), c.dim * 4l)
        let kh = picks != null ? rdec_ring_dev_step(t, s, l, picks) : rdec_host_pick_step(t, s, l, logits)
        dec_lap(DecClock.offer)
        if (!moe_routed_rail_k(t, s, l, kh)) {
            trim_planar_guard(t, l, "the token's host picks") if (t.planes_trimmed)
            moe_routed_sum_k(t, s, l, kh)
        }
        dec_lap(DecClock.miss)
        dec_count(DecCount.hits, c.n_expert_used - kh)
        dec_count(DecCount.misses, kh)
        moe_gpu_stream_ring_release()   //! the pool's fill fetched its misses into the ring: a step every pick of which hit sums nothing, so the rail freed none
        memcpy(reinterpret<void?>(acc), addr<void const?>(s.moe_acc[0]), c.dim * 4l)
    }
}

// ===== the routed pick trace: the pool policy's offline instrument =====

var private @scratch g_rdec_trace_layers : array<int>
var private @scratch g_rdec_trace_rows : array<int>
var private @scratch @exact_size g_rdec_trace_idx : array<int>
var private @scratch @exact_size g_rdec_trace_w : array<float>
var private g_rdec_trace_header : tuple<layers : int; experts : int; k : int>
var private g_rdec_trace_header_written = false   //! later flushes append
let private RDEC_TRACE_FLUSH_RECORDS = 490   //! records held before a flush: one a routed layer a token, so ten tokens of a 49-layer model end without a drop at most
let RDEC_TRACE_PROMPT_MARK = -1   //! the layer of the record marking a prompt that starts at position 0 (no rows)

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rdec_trace_picks(l, nrows, k : int64; idx : int64 const?; w : float const?) {
    return if (empty(g_env_gpu.moe_trace))
    g_rdec_trace_layers |> push(int(l))
    g_rdec_trace_rows |> push(int(nrows))
    g_rdec_trace_idx |> reserve(long_length(g_rdec_trace_idx) + nrows * k)
    g_rdec_trace_w |> reserve(long_length(g_rdec_trace_w) + nrows * k)
    for (j in range64(nrows * k)) {
        g_rdec_trace_idx |> push(int(unsafe(idx[j])))
        g_rdec_trace_w |> push(unsafe(w[j]))
    }
    if (length(g_rdec_trace_layers) >= RDEC_TRACE_FLUSH_RECORDS) {
        rdec_trace_write()
    }
}

[cold_path]
def private rdec_trace_prompt_start() {
    return if (empty(g_env_gpu.moe_trace))
    g_rdec_trace_layers |> push(RDEC_TRACE_PROMPT_MARK)
    g_rdec_trace_rows |> push(0)
}

let MOET_MAGIC = int(0x54454f4d)   //! the trace file's leading "MOET"

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rdec_trace_write() {
    return if (empty(g_env_gpu.moe_trace) || empty(g_rdec_trace_layers))
    var pos = 0l
    let k = int64(g_rdec_trace_header.k)
    fopen(g_env_gpu.moe_trace, g_rdec_trace_header_written ? "ab" : "wb") $(f) {
        if (f == null) {
            to_log(LOG_WARNING, "dasLLAMA: DASLLAMA_MOE_TRACE - cannot open {g_env_gpu.moe_trace} for writing\n")
            return
        }
        if (!g_rdec_trace_header_written) {
            fwrite(f, MOET_MAGIC)
            fwrite(f, g_rdec_trace_header.layers)
            fwrite(f, g_rdec_trace_header.experts)
            fwrite(f, g_rdec_trace_header.k)
            g_rdec_trace_header_written = true
        }
        for (i in range(length(g_rdec_trace_layers))) {
            fwrite(f, g_rdec_trace_layers[i])
            fwrite(f, g_rdec_trace_rows[i])
            let n = int64(g_rdec_trace_rows[i]) * k
            if (n > 0l) {
                var inscope ids <- [for (j in range64(n)); g_rdec_trace_idx[pos + j]]
                var inscope ws <- [for (j in range64(n)); g_rdec_trace_w[pos + j]]
                fwrite(f, ids)
                fwrite(f, ws)
                pos += n
            }
        }
    }
    g_rdec_trace_layers |> clear()
    g_rdec_trace_rows |> clear()
    g_rdec_trace_idx |> clear()
    g_rdec_trace_w |> clear()
}

//! forward_prefill's pre-step left the rows in s.x_b and the side rows in s.ple_emb_b
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def private rdec_prefill_hc_run(t : Model; var s : Session; cb : array<float>; npos, start_pos : int64) {
    if (start_pos == 0l) {
        rdec_trace_prompt_start()
    } elif (has_ple_ngram(t.config) && !s.ple_ring_device) {
        rdec_select_region(s.rdec_region)
        rdec_ngram_ring(unsafe(addr(s.ple_conv_hist[0])), true)
        s.ple_ring_device = true
    }
    if (s.ple_side_ctx) {
        rdec_ngram_ctx(s.ple_ctx_b, npos)
        s.ple_side_ctx = false
    }
    with_host_experts(t, s) {
        rdec_prefill_hc(s.x_b, cb, s.ple_emb_b, npos, start_pos, s.logits, @@rdec_host_experts_rows)
    }
    s.embed_gpu_pending = false
    s.ple_gpu_pending = false
    s.ple_ring_device = has_ple_ngram(t.config)
}

var private g_rdec_split_rows_in_flight = false   //! while set, a layer's pooled picks go through `rdec_hot_rows_step`: one hit chain over the split command's rows (a verify's, the N-row token command's)

//! false where no row hit: the chain's weights all zero, the host sums every pick
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def private rdec_hot_rows_step(t : Model; var s : Session; l, nrows : int64) : bool {
    let c = t.config
    let k = c.n_expert_used
    let ne = c.n_expert
    let nk = nrows * k
    var H & = unsafe(g_rdec_hot[l])
    if (nk > int64(RDEC_HOT_PICKS)) {
        panic("dasLLAMA resident: the verify's {nrows} rows x {k} picks ({nk}) pass the {RDEC_HOT_PICKS} routed slots")
    }
    let idx = unsafe(addr<int64 const?>(s.moe_idx_b[0]))
    rdec_hot_note(H, idx, nk, nrows)
    rdec_hot_fill(t, l, H, idx, nk, nrows)
    s.moe_exp_gpu |> grow_resize(ne)
    for (e in range64(ne)) {
        s.moe_exp_gpu[e] = int8(0)
    }
    s.moe_w_cpu |> grow_resize(nk)
    var hit_slot : int64[RDEC_HOT_PICKS]
    var hit_w : float[RDEC_HOT_PICKS]
    var hits = 0l
    for (r in range64(nrows)) {
        var nh = 0l
        for (j in range64(k)) {
            let e = s.moe_idx_b[r * k + j]
            let sl = rdec_hot_hit_slot(H, e)
            if (sl >= 0) {
                hit_slot[r * k + nh] = int64(sl)
                hit_w[r * k + nh] = s.moe_w_b[r * k + j]
                nh++
                s.moe_exp_gpu[e] = int8(1)
                s.moe_w_cpu[r * k + j] = 0.0
            } else {
                s.moe_w_cpu[r * k + j] = s.moe_w_b[r * k + j]
            }
        }
        for (j in range64(nh, k)) {
            hit_slot[r * k + j] = 0l
            hit_w[r * k + j] = 0.0
        }
        hits += nh
    }
    g_rdec_hot_picks += nk
    H.picks += nk
    H.hits += hits
    g_rdec_hot_hits += hits
    //! a pick-less chain still stages its zero weights: the split command's combine reads every row's slots
    rdec_hot_submit_rows(l, nrows, unsafe(addr<int64 const?>(hit_slot[0])), unsafe(addr<float const?>(hit_w[0])))
    rdec_hot_land(l, H)
    return hits > 0l
}

//! whether the layer has a pool at all
def private rdec_hot_on(l : int64) : bool => l < long_length(g_rdec_hot) && g_rdec_hot[l].on && !g_rdec_hot[l].ring

//! the layer's decode experts live in the home's cache ring: every pool path sees no pool, the token step asks the ring
def private rdec_ring_on(l : int64) : bool => l < long_length(g_rdec_hot) && g_rdec_hot[l].on && g_rdec_hot[l].ring

//! RdecRingInterestFn: expert `e`'s heat on ring layer `l`
def rdec_ring_heat(l, e : int64) : float => rdec_ring_on(l) ? g_rdec_hot[l].heat[e] : 0.0

let private RDEC_RING_OFFERS_STEP = 8   //! the misses a token step offers the ring a layer at most (DASLLAMA_GPU_RING_OFFERS), the hottest first
let private RDEC_RING_OFFER_HEAT = 0.0  //! ... each picked this often of late

//! a ring layer's offers, kept from its token step to the launch of the segment that follows it (`rdec_ring_offers_run`)
struct private RdecRingPend {
    live : bool
    l, woff : int64
    f1 : int
    n : int
    e : int64[RDEC_RING_OFFERS_STEP]
    heat : float[RDEC_RING_OFFERS_STEP]
}

var private g_rdec_ring_pend : RdecRingPend

let private RING_SEED_MAGIC = 0x50525453u   //! the profile file's leading "STRP"
let private RING_SEED_HEAT_TOP = 32.0       //! the heat DASLLAMA_GPU_RING_SEED_HEAT gives the profile's first expert; its last gets none

var private g_rdec_seed : array<int>        //! DASLLAMA_GPU_RING_SEED's experts (layer x n_expert + expert), the most picked first
var private g_rdec_seed_noted = false       //! ... the ring has been told them

//! the ranked profile at `path` for a model of `nl` routed layers and `ne` experts; empty, with a warning, where the file
//! is not one or is another model's
[cold_path]
def private ring_seed_read(path : string; nl, ne : int64) : array<int> {
    var order : array<int>
    fopen(path, "rb") $(f) {
        if (f == null) {
            to_log(LOG_WARNING, "dasLLAMA: resident driver - DASLLAMA_GPU_RING_SEED: cannot open '{path}' - the cache ring fills from decode's misses\n")
            return
        }
        var hdr : array<uint>   // the magic, the version, the layer count, the expert count, the slot count, the pair count
        hdr |> resize(6)
        if (long_fread(f, hdr) != 24l || hdr[0] != RING_SEED_MAGIC || hdr[1] != 1u || int64(hdr[2]) != nl || int64(hdr[3]) != ne) {
            to_log(LOG_WARNING, "dasLLAMA: resident driver - DASLLAMA_GPU_RING_SEED: '{path}' is not this model's ranked profile ({hdr[2]} x {hdr[3]}, version {hdr[1]}; want {nl} x {ne}, version 1) - the cache ring fills from decode's misses\n")
            return
        }
        let n = int(hdr[5])
        var pairs : array<uint16>
        pairs |> resize(n * 2)
        if (long_fread(f, pairs) != int64(n) * 4l) {
            to_log(LOG_WARNING, "dasLLAMA: resident driver - DASLLAMA_GPU_RING_SEED: '{path}' is short - the cache ring fills from decode's misses\n")
            return
        }
        order |> reserve(n)
        for (i in range(n)) {
            let l = int(pairs[i * 2])
            let e = int(pairs[i * 2 + 1])
            if (int64(l) < nl && int64(e) < ne) {
                order |> push(l * int(ne) + e)
            }
        }
    }
    return <- order
}

//! the profile read for the model being armed, where the knob names one
[cold_path]
def private ring_seed_load(t : Model) {
    delete g_rdec_seed
    g_rdec_seed_noted = false
    return if (empty(g_env_gpu.gpu_ring_seed))
    g_rdec_seed <- ring_seed_read(g_env_gpu.gpu_ring_seed, t.config.n_layers, t.config.n_expert)
    if (!empty(g_rdec_seed)) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the cache ring fills from the ranked profile '{g_env_gpu.gpu_ring_seed}' ({length(g_rdec_seed)} experts){g_env_gpu.gpu_ring_seed_heat ? ", which sets the experts' heat as well" : ""}\n")
    }
}

//! The profile's part of a token command, ahead of its launch: the ring is told the ranked experts once, then asked to
//! begin the fill it owes - at its making, and after a prompt. A fill under DASLLAMA_GPU_RING_SEED_HEAT sets every
//! profiled expert's heat by its rank
def private rdec_ring_seed_step(t : Model) {
    let ne = int(t.config.n_expert)
    if (!g_rdec_seed_noted) {
        g_rdec_seed_noted = true
        for (p in g_rdec_seed) {
            let l = int64(p / ne)
            if (rdec_ring_on(l)) {
                rdec_ring_seed_note(l, int64(p % ne), t.we1_offs[l], resident_expert_fmts(t, l).f1)
            }
        }
    }
    return if (!rdec_ring_seed_run() || !g_env_gpu.gpu_ring_seed_heat)
    let n = float(length(g_rdec_seed))
    for (p, rank in g_rdec_seed, count()) {
        let l = int64(p / ne)
        if (rdec_ring_on(l)) {
            g_rdec_hot[l].heat[p % ne] = RING_SEED_HEAT_TOP * (n - float(rank)) / n
        }
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#pool-ring-decode")]
def private rdec_ring_offers_run() {
    var p & = unsafe(g_rdec_ring_pend)
    return if (!p.live)
    p.live = false
    for (i in range(p.n)) {
        if (rdec_ring_offer(p.l, p.e[i], p.woff, p.f1, p.heat[i])) {
            g_rdec_hot_uploads++
        }
    }
    rdec_hot_dma_flush(p.l)
}

var private g_rdec_ring_cool = 1.0   //! what a token step multiplies an unpicked expert's heat by (DASLLAMA_GPU_RING_COOL's half-life); 1 = no cooling

//! a ring layer's token step noted in its heat: under DASLLAMA_GPU_RING_COOL every expert the step did not pick cools, and
//! a picked one gains its pick; with no cooling the pick counts halve every `RDEC_HOT_DECAY` rows
def private rdec_ring_note(var H : HotLayer; idx : int64 const?; k : int64) {
    if (g_rdec_ring_cool >= 1.0) {
        rdec_hot_note(H, idx, k, 1l)
        return
    }
    let cool = g_rdec_ring_cool
    for (h in H.heat) {
        h *= cool
    }
    for (j in range64(k)) {
        H.heat[unsafe(idx[j])] = H.heat[unsafe(idx[j])] / cool + 1.0
    }
}

//! a ring layer's token step closed: the hottest of the `km` misses at the front of s.moe_idx kept as the layer's offers,
//! which the ring reads from a later step where it lands them, and the step's `nh` hits of `k` picks counted
def private rdec_ring_step_close(s : Session; var H : HotLayer; l, woff : int64; f1 : int; km, nh, k : int64) {
    var asked : bool[RDEC_HOT_PICKS]
    var pend & = unsafe(g_rdec_ring_pend)
    pend.live = true
    pend.l = l
    pend.woff = woff
    pend.f1 = f1
    pend.n = 0
    for (_o in range(clamp(int(g_env_gpu.gpu_ring_offers), 1, RDEC_RING_OFFERS_STEP))) {
        var best = -1l
        for (j in range64(km)) {
            if (!asked[j] && (best < 0l || H.heat[s.moe_idx[j]] > H.heat[s.moe_idx[best]])) {
                best = j
            }
        }
        break if (best < 0l || H.heat[s.moe_idx[best]] < RDEC_RING_OFFER_HEAT)
        asked[best] = true
        dec_count(DecCount.offers, 1l)
        pend.e[pend.n] = s.moe_idx[best]
        pend.heat[pend.n] = H.heat[s.moe_idx[best]]
        pend.n++
    }
    g_rdec_hot_hits += nh
    g_rdec_hot_picks += k
    H.hits += nh
    H.picks += k
    if (g_env_gpu.gpu_prof && g_rdec_hot_picks - g_rdec_hot_said.picks >= RDEC_HOT_SAY_PICKS) {
        rdec_hot_say()
    }
}

//! The token step on a ring layer whose picks the device made (`rdec_dev_picks`): k records of an expert, its weight's
//! bits and whether the ring held it, in pick order. The device runs the held ones; the rest pack to the front of
//! s.moe_idx / s.moe_w for the host. Returns the miss count
def private rdec_ring_dev_step(t : Model; var s : Session; l : int64; picks : uint const?) : int64 {
    let k = t.config.n_expert_used
    var H & = unsafe(g_rdec_hot[l])
    var held : bool[RDEC_HOT_PICKS]
    unsafe {
        for (j in range64(k)) {
            s.moe_idx[j] = int64(picks[j * 3l])
            s.moe_w[j] = reinterpret<float>(picks[j * 3l + 1l])
            held[j] = picks[j * 3l + 2l] != 0u
        }
    }
    moe_routed_note(t, s, l)
    rdec_trace_picks(l, 1l, k, unsafe(addr<int64 const?>(s.moe_idx[0])), unsafe(addr<float const?>(s.moe_w[0])))
    dec_lap(DecClock.pick)
    rdec_ring_note(H, unsafe(addr<int64 const?>(s.moe_idx[0])), k)
    var km = 0l
    for (j in range64(k)) {
        if (!held[j]) {
            s.moe_idx[km] = s.moe_idx[j]
            s.moe_w[km] = s.moe_w[j]
            km++
        }
    }
    dec_lap(DecClock.cache)
    rdec_ring_step_close(s, H, l, t.we1_offs[l], resident_expert_fmts(t, l).f1, km, k - km, k)
    return km
}

//! `RdecDevTableFn`: layer `l`'s row of the home's ring table settled, for the device's lookup of the running token
def private rdec_ring_dev_table(l : int64) {
    return if (g_rdec_hx_t == null)
    unsafe {
        let t & = *g_rdec_hx_t
        rdec_ring_table(l, t.we1_offs[l], resident_expert_fmts(t, l).f1)
    }
}

//! The token step on a ring layer: the picks the ring holds go to the device by expert, the rest pack to the front of
//! s.moe_idx / s.moe_w for the host, and the hottest misses are kept as the layer's offers to the ring, which reads them
//! from a later step where it lands them. Returns the miss count
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool"), arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#pool-ring-decode")]
def private rdec_ring_step(t : Model; var s : Session; l : int64) : int64 {
    let k = t.config.n_expert_used
    var H & = unsafe(g_rdec_hot[l])
    var hit_e : int64[RDEC_HOT_PICKS]
    var hit_w : float[RDEC_HOT_PICKS]
    var nh = 0l
    var km = 0l
    let woff = t.we1_offs[l]
    let f1 = resident_expert_fmts(t, l).f1
    rdec_ring_offers_run()   // a home that launched no segment since the last step: its offers go now
    rdec_ring_note(H, unsafe(addr<int64 const?>(s.moe_idx[0])), k)
    for (j in range64(k)) {
        let e = s.moe_idx[j]
        if (rdec_ring_has(l, e, woff, f1)) {
            hit_e[nh] = e
            hit_w[nh] = s.moe_w[j]
            nh++
        } else {
            s.moe_idx[km] = e
            s.moe_w[km] = s.moe_w[j]
            km++
        }
    }
    rdec_hot_submit(l, nh, unsafe(addr<int64 const?>(hit_e[0])), unsafe(addr<float const?>(hit_w[0])))
    dec_lap(DecClock.cache)   // a step with no hit launches no chain: its split ends here
    rdec_ring_step_close(s, H, l, woff, f1, km, nh, k)
    return km
}

//! DASLLAMA_GPU_DEC_ROWS_RAIL: the split rows' picks the host keeps summed a row at a time on the one-row step's rail, into
//! s.xb2_b, where the step keeps few enough of them; false where it keeps more, or the knob is off - the rows' sum runs.
//! `chained` says a hit chain took its share: the host's weights are s.moe_w_cpu, a taken pick's zero
def private rdec_rows_rail(t : Model; var s : Session; l, nrows : int64; chained : bool) : bool {
    let cap = g_env_gpu.gpu_dec_rows_rail
    return false if (cap <= 0l)
    let c = t.config
    let k = c.n_expert_used
    let dim = c.dim
    let nk = nrows * k
    var kept = 0l
    for (j in range64(nk)) {
        kept += (chained ? s.moe_w_cpu[j] : s.moe_w_b[j]) != 0.0 ? 1l : 0l
    }
    return false if (kept > cap)
    for (r in range64(nrows)) {
        var km = 0l
        for (j in range64(k)) {
            let w = chained ? s.moe_w_cpu[r * k + j] : s.moe_w_b[r * k + j]
            if (w != 0.0) {
                s.moe_idx[km] = s.moe_idx_b[r * k + j]
                s.moe_w[km] = w
                km++
            }
        }
        unsafe {
            memcpy(addr<void?>(s.xb[0]), addr<void const?>(s.xb_b[r * dim]), dim * 4l)
        }
        if (!moe_routed_rail_k(t, s, l, km)) {
            trim_planar_guard(t, l, "the rows' host picks") if (t.planes_trimmed)
            moe_routed_sum_k(t, s, l, km)
        }
        unsafe {
            memcpy(addr<void?>(s.xb2_b[r * dim]), addr<void const?>(s.moe_acc[0]), dim * 4l)
        }
    }
    moe_gpu_stream_ring_release()
    return true
}

//! The split rows' step on a ring layer (a verify's rows, the N-row token command's): a ring-held pick goes to the device's hit
//! chain at its slot (an expert id, -1 = a host slot), the rest stay the host's (s.moe_w_cpu, s.moe_exp_gpu as the pool's rows
//! step leaves them); the hottest misses become the ring's offers. False (the host sums all) on no hit or rows past the slots
def private rdec_ring_rows_step(t : Model; var s : Session; l, nrows : int64) : bool {
    let c = t.config
    let k = c.n_expert_used
    let ne = c.n_expert
    let nk = nrows * k
    return false if (nk > int64(RDEC_HOT_PICKS))
    var H & = unsafe(g_rdec_hot[l])
    let woff = t.we1_offs[l]
    let f1 = resident_expert_fmts(t, l).f1
    rdec_ring_offers_run()
    rdec_hot_note(H, unsafe(addr<int64 const?>(s.moe_idx_b[0])), nk, nrows)
    s.moe_exp_gpu |> grow_resize(ne)
    for (e in range64(ne)) {
        s.moe_exp_gpu[e] = int8(0)
    }
    s.moe_w_cpu |> grow_resize(nk)
    var hit_e : int64[RDEC_HOT_PICKS]
    var hit_w : float[RDEC_HOT_PICKS]
    var miss_e : int64[RDEC_HOT_PICKS]
    var asked : bool[RDEC_HOT_PICKS]
    var hits = 0l
    var km = 0l
    for (j in range64(nk)) {
        let e = s.moe_idx_b[j]
        if (rdec_ring_has(l, e, woff, f1)) {
            hit_e[j] = e
            hit_w[j] = s.moe_w_b[j]
            s.moe_exp_gpu[e] = int8(1)
            s.moe_w_cpu[j] = 0.0
            hits++
        } else {
            hit_e[j] = -1l
            hit_w[j] = 0.0
            s.moe_w_cpu[j] = s.moe_w_b[j]
            miss_e[km] = e
            km++
        }
    }
    var pend & = unsafe(g_rdec_ring_pend)
    pend.live = true
    pend.l = l
    pend.woff = woff
    pend.f1 = f1
    pend.n = 0
    for (_o in range(clamp(int(g_env_gpu.gpu_ring_offers), 1, RDEC_RING_OFFERS_STEP))) {
        var best = -1l
        for (j in range64(km)) {
            if (!asked[j] && (best < 0l || H.heat[miss_e[j]] > H.heat[miss_e[best]])) {
                best = j
            }
        }
        break if (best < 0l || H.heat[miss_e[best]] < RDEC_RING_OFFER_HEAT)
        for (j in range64(km)) {   // two rows that missed one expert offer it once
            asked[j] = asked[j] || miss_e[j] == miss_e[best]
        }
        dec_count(DecCount.offers, 1l)
        pend.e[pend.n] = miss_e[best]
        pend.heat[pend.n] = H.heat[miss_e[best]]
        pend.n++
    }
    g_rdec_hot_hits += hits
    g_rdec_hot_picks += nk
    H.hits += hits
    H.picks += nk
    dec_count(DecCount.hits, hits)
    dec_count(DecCount.misses, nk - hits)
    if (hits > 0l) {
        rdec_hot_submit_rows(l, nrows, unsafe(addr<int64 const?>(hit_e[0])), unsafe(addr<float const?>(hit_w[0])))
    }
    return hits > 0l
}

//! returns the device's region count; 0 = the host sums every row (no pool on the layer, no pick in it, a window the chain does not take)
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rdec_hot_rows_begin(t : Model; var s : Session; l, nrows : int64) : int64 {
    return 0l if (!rdec_hot_on(l))
    if (!rdec_stream_on(l) && moe_gpu_stream_ring()) {   // the ring's pool window opens over the layer's streamed stack (its misses copy off it): an unstreamed layer has none; the whole-layer form serves it
        if (!g_rdec_hot[l].unstreamed_said) {
            rdec_hot_window_unstreamed(l)
        }
        return 0l
    }
    let c = t.config
    let nk = nrows * c.n_expert_used
    rdec_hot_window(t, s, l, nrows)
    let ef = resident_expert_fmts(t, l)
    if (nrows < RDEC_HOT_WINDOW_MIN && !gpu_dec_meet()) {
        return 0l   // a short window's picks are the host's by design: no line
    }
    let chunk = moe_gpu_ffn_xf_async_rows(c.dim, c.n_ff_exp)
    if (chunk <= 0l) {   // a home that arms the pool with no expert chain over it: the window's picks are the host's, said once
        gpu_said_once(g_rdec_hot_declined, LOG_WARNING, "resident driver - the hot expert pool leaves a window's picks to the host: ", "this home installs no expert chain over the pool's regions")
        return 0l
    }
    if (nk > chunk) {
        rdec_hot_window_declined(true, nk, chunk, nrows, ef.f1, ef.f3, ef.f2)
        return 0l
    }
    if (!moe_gpu_ffn_xf_ok(nrows, c.dim, ef.f1, ef.f3, ef.f2)) {
        rdec_hot_window_declined(false, nk, chunk, nrows, ef.f1, ef.f3, ef.f2)
        return 0l
    }
    let nreg = rdec_hot_regions(t, s, l, nrows)
    if (nreg > 0l) {
        matmul_moe_gpu_ffn_combined_xf_begin(s.moe_offs1, s.moe_offs3, s.moe_offs2, nreg, s.xb_b, s.moe_w_gpu, s.moe_inv,
            c.dim, c.n_ff_exp, nk, nrows, ef.f1, ef.f3, ef.f2, c.ffn_act == FfnAct.gelu)
        g_rdec_hot_window_rows += nk
        for (oe in s.moe_ord) {
            g_rdec_hot_window_hits += int64(oe.y)
        }
    }
    return nreg
}

//! a window the expert chain does not take on a layer the prompt does not stream - said once a pool (the caller holds it to the
//! layer's first such window)
[cold_path]
def private rdec_hot_window_unstreamed(l : int64) {
    g_rdec_hot[l].unstreamed_said = true
    gpu_said_once(g_rdec_hot_declined, LOG_WARNING, "resident driver - the hot expert pool leaves a window's picks to the host: ",
        "routed layer {l}'s expert stack is not streamed (DASLLAMA_GPU_PF_STREAM=0, or the pinned budget), and the chain's pool window opens over a streamed stack")
}

//! a window the expert chain does not take - past its one chunk (`chunk`), or on formats its f16 feed does not admit - said once per reason per armed model
[cold_path]
def private rdec_hot_window_declined(past_chunk : bool; nk, chunk, nrows : int64; f1, f3, f2 : int) {
    let why = past_chunk ? "the window's {nk} slot rows pass the expert chain's one chunk of {chunk}" : "the expert chain's f16 feed does not admit formats {f1}/{f3}/{f2} at {nrows} rows"
    gpu_said_once(g_rdec_hot_declined, LOG_WARNING, "resident driver - the hot expert pool leaves a window's picks to the host: ", why)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rdec_hot_rows_join(var s : Session; nelem : int64) {
    s.moe_gpu_out |> grow_resize(nelem)
    matmul_moe_gpu_ffn_combined_xf_join(s.moe_gpu_out)
    unsafe {
        add_inplace(addr(s.xb2_b[0]), addr<float const?>(s.moe_gpu_out[0]), nelem)
    }
}

var private @exact_size g_rdec_stream_layer : array<bool>   //! a host layer whose expert stack has its pinned device-layout mirror
var private @scratch g_rdec_stream_experts : array<int64>   //! a streamed window's regions' experts, in `s.moe_ord` order, for the chain's biased act

//! the routed-layer ordinal of layer `l`: its row in the resident driver's router, bias and down-scale planes
def private rdec_routed_slot(t : Model; l : int64) : int64 {
    var slot = 0l
    for (sl in range64(l)) {
        slot += layer_is_moe(t, sl) ? 1l : 0l
    }
    return slot
}

//! the streamed window's routed form for the chain (`moe_gpu_ffn_form`): the clamped swiglu and the bias rows a gpt-oss layer's
//! experts take off the resident driver's planes, and the regions' experts (`moe_gpu_ffn_experts`: a pool region's expert, which its
//! offsets cannot name); a plain model sets nothing
def private rdec_stream_form_set(t : Model; s : Session; l : int64) {
    let c = t.config
    return if (!c.moe_exps_bias && c.ffn_act != FfnAct.swiglu_oai)
    set_moe_gpu_ffn_form(MoeGpuFfnForm(oai = c.ffn_act == FfnAct.swiglu_oai, bias_off = c.moe_exps_bias ? rdec_routed_slot(t, l) * c.n_expert * c.n_ff_exp : -1l,
        e_base = t.we1_offs[l], e_stride = c.dim * c.n_ff_exp))
    g_rdec_stream_experts |> clear()
    g_rdec_stream_experts |> reserve(length(s.moe_ord))
    for (oe in s.moe_ord) {
        g_rdec_stream_experts |> push(int64(oe.x))
    }
    set_moe_gpu_ffn_experts(g_rdec_stream_experts)
}

def private rdec_stream_form_clear {
    clear_moe_gpu_ffn_form()
    clear_moe_gpu_ffn_experts()
}
var private g_rdec_stream_declined : table<string>

//! the layer's expert stack has its pinned device-layout mirror: the host reads it, a pool slot copies off it
def private rdec_stream_on(l : int64) : bool => l < long_length(g_rdec_stream_layer) && g_rdec_stream_layer[l]

//! the layer's mirror streams to the device for its rows (`DASLLAMA_GPU_PF_STREAM`): the picks run on the device over the streamed stack
def private rdec_stream_prompt(l : int64) : bool => rdec_stream_on(l) && gpu_want_pf_stream()

let private HEAT_MAGIC = int(0x54414548)   //! the profile file's leading "HEAT"
var private g_expert_heat_prior : array<int64>   //! the profile read at the arm: every earlier run's picks a (layer, expert), summed
var private g_expert_heat_armed = false          //! an expert cache was armed this model: its picks refine the profile at the drop

//! the expert cache's profile beside the lane: `<lane>.heat` - "HEAT", the layer count, the expert count, then the picks
def private expert_heat_path : string => "{g_vk_image_path}.heat"

//! the profile at `path` read for a model of `nl` layers and `ne` experts: its `nl` x `ne` picks, or empty (with a warning) where
//! the file is another model's profile or short
[cold_path]
def expert_heat_read(path : string; nl, ne : int64) : array<int64> {
    var heat : array<int64>
    fopen(path, "rb") $(f) {
        return if (f == null)
        var hdr : array<int64>   //! the magic, the layer count, the expert count - one array read, since a scalar fread fills a copy
        hdr |> resize(3)
        if (long_fread(f, hdr) != 24l || hdr[0] != int64(HEAT_MAGIC) || hdr[1] != nl || hdr[2] != ne) {
            to_log(LOG_WARNING, "dasLLAMA: resident driver - '{path}' is not this model's expert profile ({hdr[1]} x {hdr[2]}, want {nl} x {ne}) - the cache keeps the first ids\n")
            return
        }
        heat |> reserve_resize(nl * ne)
        if (long_fread(f, heat) != nl * ne * 8l) {
            to_log(LOG_WARNING, "dasLLAMA: resident driver - '{path}' is short - the cache keeps the first ids\n")
            heat |> clear()
        }
    }
    return <- heat
}

//! the profile read into `g_expert_heat_prior` where the lane has one of this model's shape; empty otherwise
[cold_path]
def private expert_heat_load(t : Model) {
    delete g_expert_heat_prior
    return if (empty(g_vk_image_path))
    let path = expert_heat_path()
    return if (!stat(path).is_valid)
    g_expert_heat_prior <- expert_heat_read(path, expert_heat_layer_count(t), t.config.n_expert)
    if (!empty(g_expert_heat_prior)) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the expert cache keeps each streamed layer's hottest experts by the profile '{path}'\n")
    }
}

//! `heat` written as the profile at `path`: "HEAT", `nl`, `ne`, then the picks
def expert_heat_write_to(path : string; nl, ne : int64; heat : array<int64>) : bool {
    var ok = false
    fopen(path, "wb") $(f) {
        return if (f == null)
        fwrite(f, [int64(HEAT_MAGIC), nl, ne])
        fwrite(f, heat)
        ok = true
    }
    return ok
}

//! layer `l`'s experts by the profile's heat, the hottest first (ties by id); empty where no profile was read
def private expert_heat_order(t : Model; l : int64) : array<int> {
    let ne = t.config.n_expert
    return <- [for (e in range64(0l)); int(e)] if (empty(g_expert_heat_prior))
    var order <- [for (e in range64(ne)); int(e)]
    let base = l * ne
    sort(order) <| cmp_by(-(g_expert_heat_prior[(base + int64(_))]), _)
    return <- order
}

//! this run's picks added to the profile on disk (the file written whole) at the drop, or at the context's shutdown for a program that never drops; the counters cleared
[cold_path, finalize]
def expert_heat_write {
    //! every state is this model's: the armed flag and the prior clear with the picks, whether a profile was written or not
    let armed = g_expert_heat_armed && !empty(g_vk_image_path) && !empty(g_expert_heat)
    g_expert_heat_armed = false
    if (!armed) {   //! a run with no expert cache counts for nothing: its picks would replace the profile, not refine it
        g_expert_heat |> clear()
        g_expert_heat_prior |> clear()
        return
    }
    let n = long_length(g_expert_heat)
    if (long_length(g_expert_heat_prior) == n) {
        for (i in range64(n)) {
            g_expert_heat[i] += g_expert_heat_prior[i]
        }
    }
    let path = expert_heat_path()
    if (!expert_heat_write_to(path, g_expert_heat_layers, g_expert_heat_experts, g_expert_heat)) {
        to_log(LOG_WARNING, "dasLLAMA: resident driver - cannot write the expert profile '{path}'\n")
    }
    g_expert_heat |> clear()
    g_expert_heat_prior |> clear()
}

var private g_expert_cache_mb_pin = -1l   //! a cell's budget over DASLLAMA_EXPERT_CACHE_MB; -1 = the knob's

def expert_cache_mb : int64 => g_expert_cache_mb_pin >= 0l ? g_expert_cache_mb_pin : g_env_vulkan.expert_cache_mb

def set_expert_cache_mb(mb : int64) {
    g_expert_cache_mb_pin = mb
}

//! the pin as it was written (-1 = none): a fixture puts back what it found
def expert_cache_mb_pin : int64 => g_expert_cache_mb_pin

//! the expert cache's quota for the streamed layers in `host`; a build with no lane file keeps every expert, the budget said once
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#expert-cache")]
def private resident_cache_quota(t : Model; host : array<int64>) : int64 {
    let c = t.config
    let ne = c.n_expert
    var total = 0l
    var epb_max = 0l
    for (l in host) {
        var epb = 0l
        for (k in [1, 3, 2]) {
            let p = resident_expert_plane(t, l, k)
            epb += moe_gpu_plane_bytes(p.n, ne * p.rows, int(p.f)) / ne
        }
        total += epb * ne
        epb_max = max(epb_max, epb)
    }
    let budget = expert_cache_mb() << 20l
    return 0l if (budget <= 0l || budget >= total || empty(host))
    if (empty(g_vk_image_path)) {
        to_log(LOG_WARNING, "dasLLAMA: resident driver - DASLLAMA_EXPERT_CACHE_MB={expert_cache_mb()} asks a partial expert cache, and this build has no lane file to read experts from - every streamed expert stays resident\n")
        return 0l
    }
    let ring_bytes = ne * epb_max
    var f = float(budget - ring_bytes) / float(max(total - ring_bytes, 1l))
    f = clamp(f, 0.02, 0.999)
    let quota = max(1l, int64(f * float(ne)))
    let ring = g_env_vulkan.expert_ring > 0l ? g_env_vulkan.expert_ring : ne - quota
    moe_gpu_stream_cache_ring(ring, g_vk_image_path)
    to_log(LOG_INFO, "dasLLAMA: resident driver - the expert cache keeps {quota} of {ne} experts a streamed layer resident under a {expert_cache_mb()} MB budget (DASLLAMA_EXPERT_CACHE_MB / set_expert_cache_mb; {total >> 20l} MB of experts over {long_length(host)} layers, the resident share held between 2% and 99.9%), the ring {ring} experts a plane kind (DASLLAMA_EXPERT_RING, 0 = the non-resident count)\n")
    return quota
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-stream-window")]
def private resident_stream_arm(t : Model; host_layers : int64) {
    g_rdec_stream_layer |> clear()
    g_rdec_stream_declined |> clear()
    rdec_window_device_clear()
    return if (host_layers <= 0l)
    if (!moe_gpu_streams()) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the prompt keeps the host's sums for the {host_layers} routed layers on the host: this tier streams no expert stack\n")
        return
    }
    let c = t.config
    let routed = resident_routed_layers(t)
    g_rdec_stream_layer |> reserve_resize(routed)
    var host : array<int64>
    host |> reserve(host_layers)
    for (sl in range64(routed)) {
        continue if (t.we1_offs[sl] < 0l || !layer_is_moe(t, sl) || long_length(host) >= host_layers)
        host |> push(sl)
    }
    stream_levers_say()
    set_moe_gpu_stream_need(resident_stream_need(t, resident_stream_planes(t), moe_gpu_stream_ring()), resident_stream_chain(t))   // the tier's streamed-slot carve: a whole layer's planes, or the chain's ring
    let quota = resident_cache_quota(t, host)
    if (quota > 0l) {
        g_expert_heat_armed = true
        expert_heat_load(t)
    }
    var wq, ws : array<uint8>
    var armed = 0l
    var bytes = 0l
    var i = long_length(host) - 1l
    while (i >= 0l) {
        let l = host[i]
        moe_gpu_stream_cache_order(expert_heat_order(t, l))
        moe_gpu_stream_cache_layer(c.n_expert, quota)
        var inscope ups <- resident_expert_ups(t, l)
        let ok = gather_upload_group(t, ups, wq, ws, [stream = true])
        delete ups
        if (!ok) {
            to_log(LOG_WARNING, "dasLLAMA: resident driver - the pinned mirrors stop at layer {l}: the pinned budget refused its planes; layers 0..{l} hold no device-layout copy for the host to read\n")
            break
        }
        g_rdec_stream_layer[l] = true
        let ef = resident_expert_fmts(t, l)
        let on_device = moe_gpu_stream_sweep() && moe_gpu_ffn_xf_ok(pf_window_rows(), c.dim, ef.f1, ef.f3, ef.f2)
        let device_rows = g_env_gpu.gpu_pf_device_rows > 0l ? g_env_gpu.gpu_pf_device_rows : min(RDEC_SWEEP_ROWS, pf_window_rows())
        set_rdec_window_device(l, on_device ? device_rows : 0l)
        for (k in [1, 3, 2]) {
            let p = resident_expert_plane(t, l, k)
            bytes += moe_gpu_plane_bytes(p.n, c.n_expert * p.rows, int(p.f))
        }
        armed++
        i--
    }
    moe_gpu_stream_cache_layer(c.n_expert, 0l)   //! the arm's quotas end with its layers: a later walk's stacks hold every expert
    moe_gpu_stream_cache_order([for (e in range64(0l)); int(e)])
    delete wq
    delete ws
    rdec_pf_device_rows_say(g_env_gpu, armed > 0l && moe_gpu_stream_sweeps())
    if (armed > 0l) {
        let prompt = (gpu_want_pf_stream() ? "the prompt streams them through the device (DASLLAMA_GPU_PF_STREAM=0 keeps the host's sums)"
            : "the prompt keeps the host's sums (set_gpu_want_pf_stream, DASLLAMA_GPU_PF_STREAM=0; =1 streams them through the device)")
        to_log(LOG_INFO, "dasLLAMA: resident driver - the expert stacks of {armed} routed layers on the host are held once in pinned device-layout mirrors ({bytes >> 20l} MB), read by the host through the row-major kernels; {prompt}\n")
    }
    rdec_hot_mirrorless_off(host)
}

//! the hot pool off on every host layer of `host` the arm left with no pinned mirror: a slot fills by a copy off the mirror alone
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rdec_hot_mirrorless_off(host : array<int64>) {
    for (l in host) {
        continue if (rdec_stream_on(l) || !rdec_hot_on(l))
        var H & = unsafe(g_rdec_hot[l])
        H.on = false
        to_log(LOG_WARNING, "dasLLAMA: resident driver - routed layer {l} keeps no hot expert pool: it has no pinned mirror to fill a slot from\n")
    }
}

var private g_rdec_stream_declined_any = false   //! a decline said: the hot path tests this before it calls the cold say-once

[cold_path]   //! the say-once decline of a window the streamed stack cannot serve
def private rdec_stream_say_declined(nrows : int64; f1, f3, f2 : int) {
    g_rdec_stream_declined_any = true
    gpu_said_once(g_rdec_stream_declined, LOG_WARNING, "resident driver - the streamed stack leaves a window's picks to the host: ",
        nrows < RDEC_HOT_WINDOW_MIN ? "a window of {nrows} rows is under the chain's tile" : "the expert chain's f16 feed does not admit formats {f1}/{f3}/{f2} at {nrows} rows")
}

//! the widest routed layer's gate-or-up plane and down plane, in bytes, and the widest per-expert quant and scale planes of each
//! kind taken apart - the ring's slot takes its quant and scale capacities separately, so its carve sums the same maxima
def private resident_stream_planes(t : Model) : tuple<sgu : int64; sdn : int64; gu_q : int64; gu_s : int64; dn_q : int64; dn_s : int64> {
    let c = t.config
    var sgu = 0l
    var sdn = 0l
    var gu_q = 0l
    var gu_s = 0l
    var dn_q = 0l
    var dn_s = 0l
    for (sl in range64(c.n_layers + c.n_layer_nextn)) {
        continue if (!layer_is_moe(t, sl))
        for (f in [expert_fmt(t, t.we1_fmt, sl), expert_fmt(t, t.we3_fmt, sl)]) {
            sgu = max(sgu, moe_gpu_plane_bytes(c.dim, c.n_expert * c.n_ff_exp, int(f)))
            let eb = dev_rows_bytes(f, c.dim, c.n_ff_exp)
            gu_q = max(gu_q, eb.q)
            gu_s = max(gu_s, eb.s)
        }
        let f2 = expert_fmt(t, t.we2_fmt, sl)
        sdn = max(sdn, moe_gpu_plane_bytes(c.n_ff_exp, c.n_expert * c.dim, int(f2)))
        let db = dev_rows_bytes(f2, c.n_ff_exp, c.dim)
        dn_q = max(dn_q, db.q)
        dn_s = max(dn_s, db.s)
    }
    return (sgu = sgu, sdn = sdn, gu_q = gu_q, gu_s = gu_s, dn_q = dn_q, dn_s = dn_s)
}

//! whether the chain serves every routed layer's formats, so the streamed slot can take the ring form - decided by the formats
//! and the device's tiles alone, the same answer on the mint's dry walk and the live load
def private resident_ring_admits(t : Model) : bool {
    let c = t.config
    return false if (!gpu_want_moe_split())
    for (sl in range64(c.n_layers)) {
        continue if (!layer_is_moe(t, sl) || t.we1_offs[sl] < 0l)
        let ef = resident_expert_fmts(t, sl)
        return false if (!moe_gpu_ffn_xf_ok(pf_window_rows(), c.dim, ef.f1, ef.f3, ef.f2))
    }
    return true
}

//! the tier's streamed-slot carve: a whole layer's experts, or the chain's ring of them under the ring form - the quant and scale
//! capacities summed apart in both, as the slot sizes them (`stream_slot_caps`): the widest quant plane and the widest scale plane
//! belong to different formats on a model of mixed ones, and their sum is past any one layer's planes
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-slot-ring")]
def private resident_stream_need(t : Model; sp : tuple<sgu : int64; sdn : int64; gu_q : int64; gu_s : int64; dn_q : int64; dn_s : int64>; ring : bool) : int64 {
    return 0l if (sp.sgu <= 0l)
    let experts = ring ? moe_gpu_ring_experts(t.config.n_expert) : t.config.n_expert
    return (2l * (sp.gu_q + sp.gu_s) + sp.dn_q + sp.dn_s) * experts
}

let RDEC_SWEEP_ROWS = 1536l   //! the rows from which a streamed layer's window sweeps where the knob names none: the sweep costs a layer's stack over the link whatever the rows, the meet its tail's copies and a host share that grow with them, and the two cross near 1300 rows on the reference box

//! the expert chain's chunk planes at the home's chunk rows: the gathered f16 rows, the f16 hidden rows and the hidden Q8_0
//! blocks with their scales, each with the tiles' read slack, the gate and up f32 rows, the down f32 rows
def private resident_stream_chain(t : Model) : int64 {
    let n = t.config.dim
    let nfe = t.config.n_ff_exp
    let rows = moe_gpu_ffn_xf_async_rows(n, nfe)
    return 0l if (rows <= 0l)
    return (rows + TILE_READ_SLACK) * ((n + nfe) * 2l + nfe + nfe / 8l) + rows * (2l * nfe + n) * 4l
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-sweep")]
def private resident_sweep_want() : bool
    => moe_gpu_stream_sweeps() && g_env_gpu.gpu_pf_device_rows >= 0l && gpu_want_pf_stream() && !gpu_dec_meet() && expert_cache_mb() <= 0l

//! the residency plan with the streamed slot's carve ahead of it where the model streams: the plan asked without a carve first, and
//! where it does not fit whole, again behind the carve the slot takes - the ring's where the chain admits every routed layer
def private resident_plan_carved(t : Model; rkdt : KVDtype; var seq_cap : int64&; ring_on : bool; log_fit : bool = true) : tuple<plan : ResidentPlan; stream_need : int64; ring : bool> {
    set_moe_gpu_stream_sweep(false)
    var plan = resident_plan_pick(t, rkdt, seq_cap, log_fit)
    return (plan = plan, stream_need = 0l, ring = false) if (t.config.n_expert == 0l || moe_gpu_weight_budget_() <= 0l || (plan.fits && plan.host_layers == 0l))
    let streams = moe_gpu_streams()   // a tier that streams no stack carves no slot: the host-layers move alone
    let sweep = streams && resident_sweep_want()
    set_moe_gpu_stream_sweep(sweep)
    let ring = streams && ring_on && !sweep && resident_ring_admits(t)
    let need = streams ? resident_stream_need(t, resident_stream_planes(t), ring) : 0l
    set_moe_gpu_stream_need(need, need > 0l ? resident_stream_chain(t) : 0l)   // the carve goes before the plan: what the slot leaves is the pool's
    let cap_uncarved = seq_cap
    if (need > 0l) {
        plan = resident_plan_pick(t, rkdt, seq_cap, log_fit)
    }
    if (!plan.fits && plan.memory && !rdec_ctx_asked_whole() && resident_host_layers_ok(t.config)) {
        // the carve took the room the uncarved plan's mirror had, or the card holds no whole plan: more routed layers go to the host at that mirror
        seq_cap = cap_uncarved
        plan = resident_plan_host_layers(t, rkdt, seq_cap, log_fit)
        if (plan.fits && log_fit) {
            let why = need > 0l ? "the streamed slot's carve ({need >> 20l} MB) left the K/V mirror at {seq_cap} positions no room" : "the card holds no whole plan at {seq_cap} positions"
            to_log(LOG_INFO, "dasLLAMA: resident driver - {why}: the first {plan.host_layers} routed layers' experts serve on the host\n")
        }
    }
    return (plan = plan, stream_need = need, ring = ring)
}

//! The checkpoint rows a region keeps at the standing prompt window: the knob's count, else the most of `RDEC_DN_SNAPS` down to
//! one the plan holds whole - true where some count does; where none does the rows stay at one, the plan after it taking the room
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def private resident_snaps_pick(t : Model; rkdt : KVDtype; seq_cap : int64) : bool {
    set_rdec_dn_snaps(RDEC_DN_SNAPS)
    return true if (t.config.recr_mask == 0ul)
    let pick = rdec_dn_snaps_pick(int(g_env_gpu.gpu_dn_snaps)) $(rows : int) : bool {
        set_rdec_dn_snaps(rows)   // the plan charges the rows the driver would keep
        var cap_trial = seq_cap
        let trial = resident_plan_carved(t, rkdt, cap_trial, true, false)
        return trial.plan.fits && trial.plan.host_layers == 0l
    }
    set_rdec_dn_snaps(pick.rows)
    return pick.fits
}

//! the rows a region of a recurrent model keeps said once the plan stands: the knob's count `asked` where one is named, with the
//! bounds it is held to, else the rows the plan gave up
def resident_snaps_say(asked : int64; recurrent : bool) {
    if (recurrent) {
        dn_snaps_say("resident driver - a region", "the plan", "the plan holds at this context", asked, rdec_dn_snaps())
    }
}

//! true where the home's widest window (`rdec_pf_rows_widest`) costs the plan nothing the wide window's plan `wide` keeps: every
//! routed layer's experts on the device, the pool's slots and the checkpoint rows. The window and the rows stand as the wide one's on return
def private resident_widest_holds(t : Model; rkdt : KVDtype; seq_cap : int64; wide : ResidentPlan) : bool {
    let widest = rdec_pf_rows_widest()
    return false if (widest <= PF_ROWS_WIDE || !wide.fits)
    let wide_snaps = rdec_dn_snaps()
    set_pf_window_rows_auto(widest)
    resident_snaps_pick(t, rkdt, seq_cap)
    var cap_trial = seq_cap
    let trial = resident_plan_carved(t, rkdt, cap_trial, true, false)
    let holds = trial.plan.fits && trial.plan.host_layers == 0l && trial.plan.hot_slots >= wide.hot_slots && rdec_dn_snaps() >= wide_snaps
    set_pf_window_rows_auto(PF_ROWS_WIDE)
    resident_snaps_pick(t, rkdt, seq_cap)
    return holds
}

//! the plan the driver arms, the prompt window and the checkpoint rows picked with it: the one plan the trim's admission and the
//! upload both ask, `announce` false for the admission's quiet ask
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-stream-window")]
def private resident_window_pick(t : Model; rkdt : KVDtype; var seq_cap : int64&; announce : bool = true) : tuple<plan : ResidentPlan; stream_need : int64; ring : bool> {
    let recurrent = t.config.recr_mask != 0ul
    if (!pf_window_rows_unasked()) {
        resident_snaps_pick(t, rkdt, seq_cap)
        if (announce) {
            resident_snaps_say(g_env_gpu.gpu_dn_snaps, recurrent)
        }
        return resident_plan_carved(t, rkdt, seq_cap, true, announce)
    }
    set_pf_window_rows_auto(PF_ROWS_WIDE)
    resident_snaps_pick(t, rkdt, seq_cap)
    var cap_trial = seq_cap   //! the trial's own cap: the plan it tests is the real one (the ring on), said by nobody
    var carved = resident_plan_carved(t, rkdt, cap_trial, true, false)
    if (resident_widest_holds(t, rkdt, seq_cap, carved.plan)) {
        set_pf_window_rows_auto(rdec_pf_rows_widest())
        resident_snaps_pick(t, rkdt, seq_cap)
        if (announce) {
            resident_snaps_say(g_env_gpu.gpu_dn_snaps, recurrent)
            to_log(LOG_INFO, "dasLLAMA: resident driver - the prompt window is {pf_window_rows()} rows, the plan's pick (DASLLAMA_GPU_PF_ROWS names one; {PF_ROWS_WIDE} where this one's scratch costs the plan expert slots or checkpoint rows)\n")
        }
        return resident_plan_carved(t, rkdt, seq_cap, true, announce)
    }
    var routed_on_device_narrow_only = false
    if (carved.plan.fits && carved.plan.host_layers > 0l && resident_hc_routed(t.config) && rdec_hc_whole() && resident_host_layers_ask() <= 0l) {
        set_pf_window_rows_auto(PF_ROWS_DEFAULT)
        var cap_narrow = seq_cap
        let narrow = resident_plan_carved(t, rkdt, cap_narrow, true, false)
        routed_on_device_narrow_only = narrow.plan.fits && narrow.plan.host_layers == 0l
        set_pf_window_rows_auto(PF_ROWS_WIDE)
    }
    if (carved.plan.fits && !routed_on_device_narrow_only) {
        if (announce) {
            resident_snaps_say(g_env_gpu.gpu_dn_snaps, recurrent)
            to_log(LOG_INFO, "dasLLAMA: resident driver - the prompt window is {pf_window_rows()} rows, the plan's pick (DASLLAMA_GPU_PF_ROWS names one; {PF_ROWS_DEFAULT} where the plan does not fit with this one's scratch)\n")
        }
        carved = resident_plan_carved(t, rkdt, seq_cap, true, announce)   //! the announcing pass at the window that fits: the plan's lines name its parts
        return carved
    }
    set_pf_window_rows_auto(PF_ROWS_DEFAULT)
    if (announce && routed_on_device_narrow_only) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the prompt window is {pf_window_rows()} rows: the {PF_ROWS_WIDE}-row window's scratch leaves the routed layers' expert stacks no room on this card, and under this one they ride the device (DASLLAMA_GPU_PF_ROWS names one)\n")
    } elif (announce) {
        to_log(LOG_INFO, "dasLLAMA: resident driver - the prompt window is {pf_window_rows()} rows: the plan does not fit with the {PF_ROWS_WIDE}-row window's scratch on this card (DASLLAMA_GPU_PF_ROWS names one)\n")
    }
    resident_snaps_pick(t, rkdt, seq_cap)
    if (announce) {
        resident_snaps_say(g_env_gpu.gpu_dn_snaps, recurrent)
    }
    return resident_plan_carved(t, rkdt, seq_cap, true, announce)
}

var private g_ring_bal_adj : float[16]   //! the balanced split's share, as its move off the start, a window width (log2 rows) each
var private g_ring_host_us_row : float[16]   //! the host's measured wall time a row of its end, a window width each (0 = not yet measured)
var private @pool g_ring_margin : array<float>    //! [layer x 16 widths] the device's time as a part of the host's that the row-computed split aims under (0 = the start): a layer's own, its formats set what a device expert costs
let private RING_HOST_US_ROW = 35.0          //! the host's time a row before a window measured it
let private RING_DEV_US_ROW = 0.25           //! the device's kernels: a row,
let private RING_DEV_US_EXPERT = 37.0        //! ... an expert (its share of a bundle's launches),
let private RING_DEV_US_LAND = 200.0         //! ... and a landed expert's copy on the link
let private RING_DEV_US_BASE = 300.0         //! ... and a window's chain before its first kernel
let private RING_MARGIN_START = 0.85
let private RING_MARGIN_DOWN = 0.05         //! the margin's step down on a late device
var private g_ring_bal_at = -1           //! the width bucket of the window being split in balance, -1 = none
var private g_ring_bal_slot = 0          //! ... and its layer's slot of g_ring_margin

def private rdec_margin_slot(l : int64; at : int) : int {
    let slot = int(l) * 16 + at
    if (slot >= length(g_ring_margin)) {
        g_ring_margin |> resize(slot + 16 - at)
    }
    return slot
}

def private rdec_bal_share(at : int) : float => clamp(float(g_env_gpu.gpu_pf_balance_start) * 0.01 + g_ring_bal_adj[at], 0.0, 1.0)

//! a balanced window's meet is over: `join_us` of its `total_us` were the wait for the device after the host was done. A
//! long wait gives the host more of the next window, a wait near none gives the device more
def private rdec_bal_note(total_us, join_us : float; landed_steals : int; idle : bool) {
    let meet = total_us - join_us
    let at = g_ring_bal_at
    if (g_moe_meet_host_rows >= 16l && g_moe_meet_host_us > 0l) {   // the host's end as its lanes ran it: the rate the next split of this width counts on
        let rate = float(g_moe_meet_host_us) / float(g_moe_meet_host_rows)
        g_ring_host_us_row[at] = g_ring_host_us_row[at] > 0.0 ? g_ring_host_us_row[at] * 0.8 + rate * 0.2 : rate   // clock: control - the host's measured rate a row sizes the next window's device/host split
    }
    if (g_env_gpu.gpu_pf_balance == 2l) {
        let slot = g_ring_bal_slot
        if (g_ring_margin[slot] <= 0.0) {
            g_ring_margin[slot] = RING_MARGIN_START
        }
        if (g_env_gpu.gpu_pf_front > 0l) {   // the two frontiers balance the work; the margin sizes what lands
            if (landed_steals > 0) {   // the host took a bundle the device had landed an expert for: that copy was for nothing
                g_ring_margin[slot] = max(g_ring_margin[slot] - RING_MARGIN_DOWN, 0.5)
            } elif (idle) {   // the device had run everything it was given before the host came: it can land more
                g_ring_margin[slot] = min(g_ring_margin[slot] + RING_MARGIN_DOWN * 0.5, 2.0)
            }
            return
        }
        if (landed_steals > 0 || join_us * 8.0 > meet) {   // the device was late: a take-back, or the host waited for what it had begun
            g_ring_margin[slot] = max(g_ring_margin[slot] - RING_MARGIN_DOWN, 0.5)
        } else {   // a quiet window gives a twentieth of a late one's step back: the margin settles where about one window in twenty is late
            g_ring_margin[slot] = min(g_ring_margin[slot] + RING_MARGIN_DOWN / 20.0, 0.95)
        }
        return
    }
    if (landed_steals > 0) {   // the host took back bundles the device had already landed experts for: those landings were for nothing, so the share steps down at once
        g_ring_bal_adj[at] -= 0.04 * float(min(landed_steals, 4))
    } elif (join_us * 8.0 > meet) {
        g_ring_bal_adj[at] -= 0.04
    } elif (join_us * 20.0 < meet) {
        g_ring_bal_adj[at] += 0.005
    }
    let start = float(g_env_gpu.gpu_pf_balance_start) * 0.01
    g_ring_bal_adj[at] = clamp(g_ring_bal_adj[at], -start, 1.0 - start)
}

var private @scratch g_ring_split_rest : array<int2>
var private g_ring_split_windows = 0l   //! the windows a ring layer split by residency, and the picks of them the device ran
var private g_ring_split_dev_rows = 0l
var private g_ring_split_rows = 0l

//! the window splits' measured rates, margins and counts back to their no-model values, at the model's drop
def private rdec_ring_split_forget() {
    for (adj, host_us in g_ring_bal_adj, g_ring_host_us_row) {
        adj = 0.0
        host_us = 0.0
    }
    g_ring_margin |> clear()
    g_ring_bal_at = -1
    g_ring_bal_slot = 0
    g_ring_split_windows = 0l
    g_ring_split_dev_rows = 0l
    g_ring_split_rows = 0l
}

//! the windows the driver split by residency, the picks the device ran of them and the picks in all (a cell's served witness)
def moe_gpu_resident_ring_splits() : tuple<windows : int64; dev_rows : int64; rows : int64>
    => (windows = g_ring_split_windows, dev_rows = g_ring_split_dev_rows, rows = g_ring_split_rows)

//! whether a window of `nrows` rows on layer `l` may split by residency (DASLLAMA_GPU_PF_RING_ROWS)
def private rdec_ring_split_wanted(l, nrows : int64) : bool => rdec_ring_on(l) && nrows <= g_env_gpu.gpu_pf_ring_rows

//! A ring layer's window split by residency: s.moe_ord's ring-held regions move to the front in order and are the device's
//! (it lands nothing for the window), the rest follow as the host's. Returns the device's region count, or -1 for the meet as
//! it is: the split not asked at this width, or a cold ring holding under half the window's picks (the meet's landings fill it)
def private rdec_ring_split(t : Model; var s : Session; l, nrows : int64; f1 : int) : int64 {
    g_ring_bal_at = -1
    return -1l if (!rdec_ring_split_wanted(l, nrows))
    let woff = t.we1_offs[l]
    let nreg = length(s.moe_ord)
    var held_rows = 0l
    var all_rows = 0l
    g_ring_split_rest |> clear()
    g_ring_split_rest |> reserve(nreg)
    var n = 0
    for (i in range(nreg)) {
        let oe = s.moe_ord[i]
        all_rows += int64(oe.y)
        if (rdec_ring_has(l, int64(oe.x), woff, f1)) {
            held_rows += int64(oe.y)
            s.moe_ord[n] = oe
            n++
        } else {
            g_ring_split_rest |> push(oe)
        }
    }
    for (i in range(length(g_ring_split_rest))) {
        s.moe_ord[n + i] = g_ring_split_rest[i]
    }
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "rdec_ring_split l{l}: the ring holds {n} of {nreg} experts, {held_rows} of {all_rows} picks\n")   // nolint:PERF026,PERF028 - the profile flag's report leg
    }
    if (g_env_gpu.gpu_pf_balance != 0l) {
        var at = 0
        var r = nrows
        while (r > 1l && at < 15) {
            r >>= 1l
            at++
        }
        g_ring_bal_at = at
        if (g_env_gpu.gpu_pf_balance == 2l) {   // by the window's own rows: land while the device's time stays under the margin of the host's
            let rc = g_ring_host_us_row[at] > 0.0 ? g_ring_host_us_row[at] : RING_HOST_US_ROW
            g_ring_bal_slot = rdec_margin_slot(l, at)
            let margin = g_ring_margin[g_ring_bal_slot] > 0.0 ? g_ring_margin[g_ring_bal_slot] : RING_MARGIN_START
            var td = RING_DEV_US_BASE + float(n) * RING_DEV_US_EXPERT + float(held_rows) * RING_DEV_US_ROW
            var tc = float(all_rows - held_rows) * rc
            var take = 0
            for (oe in g_ring_split_rest) {
                let rows = float(oe.y)
                let td2 = td + RING_DEV_US_LAND + RING_DEV_US_EXPERT + rows * RING_DEV_US_ROW
                let tc2 = tc - rows * rc
                break if (td2 > margin * tc2)
                td = td2
                tc = tc2
                take++
            }
            if (g_env_gpu.gpu_prof) {
                to_log(LOG_INFO, "rdec_bal l{l}: the device takes {n + take} of {nreg} experts, {take} landed: its time {int(td)} us under {margin} of the host's {int(tc)} us at {rc} us a row\n")   // nolint:PERF026,PERF028 - the profile flag's report leg
            }
            return int64(n + take)
        }
        let dev = n + int(rdec_bal_share(at) * float(nreg - n) + 0.5)
        if (g_env_gpu.gpu_prof) {
            to_log(LOG_INFO, "rdec_bal l{l}: the device takes {dev} of {nreg} experts, share {rdec_bal_share(at)}\n")   // nolint:PERF026,PERF028 - the profile flag's report leg
        }
        return int64(dev)
    }
    return -1l if (held_rows * 100l < all_rows * g_env_gpu.gpu_pf_ring_share)   // the list stays in its new order: the meet takes any
    g_ring_split_windows++
    g_ring_split_dev_rows += held_rows
    g_ring_split_rows += all_rows
    return int64(n)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-stream-window"), arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#pool-ring-decode")]
def private rdec_stream_rows(t : Model; var s : Session; l, nrows : int64; on_device : bool = false) : bool {
    let c = t.config
    let dim = c.dim
    let nfe = c.n_ff_exp
    let ne = c.n_expert
    let nk = nrows * c.n_expert_used
    let ef = resident_expert_fmts(t, l)
    if ((nrows < RDEC_HOT_WINDOW_MIN && !gpu_dec_meet() && !rdec_ring_split_wanted(l, nrows)) || !moe_gpu_ffn_xf_ok(nrows, dim, ef.f1, ef.f3, ef.f2)) {
        if (!g_rdec_stream_declined_any) {
            rdec_stream_say_declined(nrows, ef.f1, ef.f3, ef.f2)
        }
        return false
    }
    s.moe_ord |> clear()
    s.moe_ord |> reserve(ne)
    for (e in range64(ne)) {
        let cnt = s.moe_cnt[e] - (e == 0l ? 0l : s.moe_cnt[e - 1l])
        if (cnt > 0l) {
            s.moe_ord |> push(int2(int(e), int(cnt)))
        }
    }
    lpt_order(s.moe_ord)
    let nreg = long_length(s.moe_ord)
    let dev_limit = on_device ? -1l : rdec_ring_split(t, s, l, nrows, ef.f1)
    if (on_device && gpu_hot_dma() && rdec_hot_on(l)) {
        rdec_hot_note(g_rdec_hot[l], unsafe(addr<int64 const?>(s.moe_idx_b[0])), nk, nrows)
    }
    let npool = on_device ? 0l : rdec_stream_pool_prefix(t, s, l, nrows, nreg)
    rdec_stream_offs(t, s, l, npool)
    rdec_stream_form_set(t, s, l)
    s.moe_inv |> grow_resize(nk)
    for (j in range64(nk)) {
        s.moe_inv[s.moe_bkt[j]] = uint(j)
    }
    s.moe_gpu_out |> ensure_length(nrows * dim)
    s.xb2_b |> ensure_length(nrows * dim)
    let ring = moe_gpu_stream_ring()
    let window = npool > 0l || ring
    if (window) {
        if (npool == 0l) {
            g_pool_copies |> clear()
        }
        g_pool_copies |> reserve(nreg)
        for (r in range64(npool, nreg)) {
            g_pool_copies |> push(s.moe_ord[r].x)
        }
        moe_gpu_xf_pool_window(unsafe(addr<int const?>(g_pool_copies[0])), npool, l, t.we1_offs[l], ef.f1)
    }
    verify(!on_device || !ring, "dasLLAMA: resident driver - a window kept on the device runs the whole-layer rail, and the load's slot is the ring")
    var served = !on_device && rdec_stream_meet(t, s, l, nrows, nreg, ef.f1, ef.f3, ef.f2, dev_limit)
    if (!served && ring) {   //! the meet declined: the same chain, every bundle the device's, since a whole layer has no slot to land in
        matmul_moe_gpu_ffn_combined_xf_begin(s.moe_offs1, s.moe_offs3, s.moe_offs2, nreg, s.xb_b, s.moe_w_b, s.moe_inv,
            dim, nfe, nk, nrows, ef.f1, ef.f3, ef.f2, c.ffn_act == FfnAct.gelu)
        matmul_moe_gpu_ffn_combined_xf_join(s.moe_gpu_out)
        unsafe {
            memcpy(addr<void?>(s.xb2_b[0]), addr<void const?>(s.moe_gpu_out[0]), nrows * dim * 4l)
        }
        served = true
    }
    if (window) {
        moe_gpu_xf_pool_window(null, 0l, 0l, 0l, 0)
        if (served && npool > 0l) {
            rdec_stream_pool_served(s, l, npool, nk)
        }
    }
    if (!served) {
        rdec_stream_offs(t, s, l, 0l)   //! the whole chain binds the streamed stack alone: the pool prefix's offsets go back to it
        matmul_moe_gpu_ffn_combined_xf(s.moe_gpu_out, s.moe_offs1, s.moe_offs3, s.moe_offs2, nreg, s.xb_b, s.moe_w_b, s.moe_inv,
            dim, nfe, nk, nrows, ef.f1, ef.f3, ef.f2, c.ffn_act == FfnAct.gelu)
        if (!on_device) {
            unsafe {
                memcpy(addr<void?>(s.xb2_b[0]), addr<void const?>(s.moe_gpu_out[0]), nrows * dim * 4l)
            }
        }
    }
    rdec_stream_form_clear()
    g_rdec_hot_window_rows += nk
    return true
}

//! the window's region offsets: the first `npool` regions at their pool slots (`g_pool_victim`), the rest on the streamed stack
def private rdec_stream_offs(t : Model; var s : Session; l, npool : int64) {
    let c = t.config
    let ege = c.dim * c.n_ff_exp
    rdec_offs_begin(s)
    let pool_base = npool > 0l ? g_rdec_hot[l].base : 0l
    let pool_stride = npool > 0l ? g_rdec_hot[l].stride : 0l
    for (r in range64(long_length(s.moe_ord))) {
        let e = int64(s.moe_ord[r].x)
        let cnt = int64(s.moe_ord[r].y)
        if (r < npool) {
            rdec_offs_push(s, pool_base + int64(g_pool_victim[r]) * ege, pool_stride, e, cnt)
        } else {
            let b0 = e == 0l ? 0l : s.moe_cnt[e - 1l]
            s.moe_offs1 |> push_from(fixed_array(t.we1_offs[l] + e * ege, b0, cnt))
            s.moe_offs3 |> push_from(fixed_array(t.we3_offs[l] + e * ege, b0, cnt))
            s.moe_offs2 |> push_from(fixed_array(t.we2_offs[l] + e * ege, b0, cnt))
        }
    }
}

//! the session's region offset lists emptied, room for its ordered regions
def private rdec_offs_begin(var s : Session) {
    let nreg = long_length(s.moe_ord)
    s.moe_offs1 |> clear()
    s.moe_offs3 |> clear()
    s.moe_offs2 |> clear()
    s.moe_offs1 |> reserve(nreg * 3l)
    s.moe_offs3 |> reserve(nreg * 3l)
    s.moe_offs2 |> reserve(nreg * 3l)
}

//! expert `e`'s `cnt` rows as a region at pool slot element `at`, its three planes `stride` elements apart
def private rdec_offs_push(var s : Session; at, stride, e, cnt : int64) {
    let b0 = e == 0l ? 0l : s.moe_cnt[e - 1l]
    s.moe_offs1 |> push_from(fixed_array(at, b0, cnt))
    s.moe_offs3 |> push_from(fixed_array(at + stride, b0, cnt))
    s.moe_offs2 |> push_from(fixed_array(at + 2l * stride, b0, cnt))
}

var private @scratch g_pool_ord : array<int2>   //! a streamed window's pool prefix in the making

//! returns the pool prefix's length in s.moe_ord: 0 where the pool or the meet is off the layer, or a region's expert is still on its way
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#pool-window-prefix")]
def private rdec_stream_pool_prefix(t : Model; var s : Session; l, nrows, nreg : int64) : int64 {
    return 0l if (!gpu_hot_dma() || !rdec_hot_on(l) || !gpu_want_moe_split() || !rare_window_ready(t, s, l, nreg))
    var H & = unsafe(g_rdec_hot[l])
    let nk = nrows * t.config.n_expert_used
    let idx = unsafe(addr<int64 const?>(s.moe_idx_b[0]))
    rdec_hot_note(H, idx, nk, nrows)
    g_pool_taken |> clear()
    g_pool_taken |> resize(length(H.expert_of))
    g_pool_hits |> clear()
    g_pool_ord |> clear()
    g_pool_promo_v |> clear()
    g_pool_copies |> clear()
    g_pool_victim |> clear()
    g_pool_host_only |> clear()
    for (oe in s.moe_ord) {
        let sl = H.slot_of[oe.x]
        continue if (sl < 0)
        g_pool_hits |> push(oe)
        g_pool_taken[sl] = true
    }
    for (oe in s.moe_ord) {
        continue if (H.slot_of[oe.x] >= 0)
        let v = rdec_pool_victim(H, s)
        if (v < 0 || (H.expert_of[v] >= 0 && H.heat[oe.x] < H.heat[H.expert_of[v]])) {
            g_pool_host_only |> push(oe)
            continue
        }
        g_pool_ord |> push(oe)
        g_pool_promo_v |> push(v)
        g_pool_taken[v] = true
    }
    let floor = long_length(g_pool_host_only) > 0l ? g_pool_host_only[0].y : 0
    s.moe_ord |> clear()
    var i = 0l
    var j = 0l
    while ((i < long_length(g_pool_hits) && g_pool_hits[i].y >= floor) || j < long_length(g_pool_ord)) {
        let hit = i < long_length(g_pool_hits) && g_pool_hits[i].y >= floor && (j >= long_length(g_pool_ord) || g_pool_hits[i].y >= g_pool_ord[j].y)
        let oe = hit ? g_pool_hits[i] : g_pool_ord[j]
        s.moe_ord |> push(oe)
        g_pool_copies |> push(hit ? -1 : oe.x)
        g_pool_victim |> push(hit ? H.slot_of[oe.x] : g_pool_promo_v[j])
        if (hit) {
            i++
        } else {
            j++
        }
    }
    let npool = long_length(s.moe_ord)
    var r = 0l
    while (i < long_length(g_pool_hits) || r < long_length(g_pool_host_only)) {
        let hit = i < long_length(g_pool_hits) && (r >= long_length(g_pool_host_only) || g_pool_hits[i].y >= g_pool_host_only[r].y)
        s.moe_ord |> push(hit ? g_pool_hits[i] : g_pool_host_only[r])
        if (hit) {
            i++
        } else {
            r++
        }
    }
    return npool
}

var private @scratch g_pool_hits : array<int2>   //! a streamed window's pool hits, busiest first
var private @scratch g_pool_promo_v : array<int>   //! ... and the victim slot of each promotion in g_pool_ord

//! the served window's pool accounting: its promotions kept, its hits counted
def private rdec_stream_pool_served(s : Session; l, npool, nk : int64) {
    var H & = unsafe(g_rdec_hot[l])
    var hit_rows = 0l
    for (r in range64(npool)) {
        hit_rows += g_pool_copies[r] < 0 ? int64(s.moe_ord[r].y) : 0l
    }
    let placed = g_rdec_hot_uploads
    rdec_pool_promote(s, H, npool)
    H.picks += nk
    H.hits += hit_rows
    g_rdec_hot_picks += nk
    g_rdec_hot_hits += hit_rows
    if (g_env_gpu.gpu_prof) {
        var hits = 0l
        for (r in range64(npool)) {
            hits += g_pool_copies[r] < 0 ? 1l : 0l
        }
        to_log(LOG_INFO, "rdec_pool l{l}: {hits} hits {hit_rows} of {nk} rows, {g_rdec_hot_uploads - placed} promoted of {npool - hits} offered, {long_length(s.moe_ord)} experts\n")   // nolint:PERF026,PERF028,LINT019 — gpu_prof-gated report leg
    }
}

var private @scratch g_pool_copies : array<int>   //! a pool window's per-region copy source: the expert, -1 a hit
var private @scratch g_pool_victim : array<int>   //! ... and the slot a miss lands in, -1 a hit or a host-only region
var private @scratch g_pool_taken : array<bool>   //! the slots this window gave out
var private @scratch g_pool_host_only : array<int2>   //! the misses no slot could take: the host's alone, after the device's regions

//! the coldest slot of `H` outside the window's picks (its bucket counts) and its earlier choices, a free one first; -1 = none
def private rdec_pool_victim(H : HotLayer; s : Session) : int {
    var victim = -1
    for (sl in range(length(H.expert_of))) {
        continue if (g_pool_taken[sl])
        let ex = H.expert_of[sl]
        if (ex < 0) {
            return sl
        }
        continue if (s.moe_cnt[ex] - (ex == 0 ? 0l : s.moe_cnt[ex - 1]) > 0l)
        if (victim < 0 || H.heat[ex] < H.heat[H.expert_of[victim]]) {
            victim = sl
        }
    }
    return victim
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#pool-meet-window")]
def private rdec_pool_meet_rows(t : Model; var s : Session; l, nrows : int64) : bool {
    let c = t.config
    let dim = c.dim
    let nfe = c.n_ff_exp
    let ne = c.n_expert
    let k = c.n_expert_used
    let nk = nrows * k
    let ege = dim * nfe
    let ef = resident_expert_fmts(t, l)
    return false if (!moe_gpu_ffn_xf_ok(nrows, dim, ef.f1, ef.f3, ef.f2))
    var H & = unsafe(g_rdec_hot[l])
    let idx = unsafe(addr<int64 const?>(s.moe_idx_b[0]))
    rdec_hot_note(H, idx, nk, nrows)
    g_pool_taken |> clear()
    g_pool_taken |> resize(length(H.expert_of))
    s.moe_ord |> clear()
    s.moe_ord |> reserve(ne)
    g_pool_copies |> clear()
    g_pool_victim |> clear()
    g_pool_copies |> reserve(ne)
    g_pool_victim |> reserve(ne)
    g_pool_host_only |> clear()
    let hit_rows = rdec_pool_regions(s, H, ne)
    var nmiss = 0l
    for (cp in g_pool_copies) {
        nmiss += cp >= 0 ? 1l : 0l
    }
    let dev_limit = long_length(s.moe_ord) - nmiss + (nmiss + 1l) / 2l
    for (ho in g_pool_host_only) {
        s.moe_ord |> push(ho)
        g_pool_copies |> push(-1)
        g_pool_victim |> push(-1)
    }
    let nreg = long_length(s.moe_ord)
    s.moe_offs1 |> clear()
    s.moe_offs3 |> clear()
    s.moe_offs2 |> clear()
    s.moe_offs1 |> reserve(nreg * 3l)
    s.moe_offs3 |> reserve(nreg * 3l)
    s.moe_offs2 |> reserve(nreg * 3l)
    for (r in range64(nreg)) {
        let e = int64(s.moe_ord[r].x)
        let b0 = e == 0l ? 0l : s.moe_cnt[e - 1l]
        let at = H.base + int64(max(g_pool_victim[r], 0)) * ege   //! a host-only region's offsets are never pushed
        s.moe_offs1 |> push_from(fixed_array(at, b0, int64(s.moe_ord[r].y)))
        s.moe_offs3 |> push_from(fixed_array(at + H.stride, b0, int64(s.moe_ord[r].y)))
        s.moe_offs2 |> push_from(fixed_array(at + 2l * H.stride, b0, int64(s.moe_ord[r].y)))
    }
    s.moe_inv |> grow_resize(nk)
    for (j in range64(nk)) {
        s.moe_inv[s.moe_bkt[j]] = uint(j)
    }
    s.moe_gpu_out |> ensure_length(nrows * dim)
    s.xb2_b |> ensure_length(nrows * dim)
    return false if (!rare_window_ready(t, s, l, nreg))   //! the copy and victim lists are frozen by region: a claim's rotation under a region not yet read would move them
    rdec_stream_form_set(t, s, l)
    moe_gpu_xf_pool_window(unsafe(addr<int const?>(g_pool_copies[0])), nreg, l, t.we1_offs[l], ef.f1)
    let served = rdec_stream_meet(t, s, l, nrows, nreg, ef.f1, ef.f3, ef.f2, dev_limit)
    moe_gpu_xf_pool_window(null, 0l, 0l, 0l, 0)
    rdec_stream_form_clear()
    return false if (!served)
    rdec_pool_promote(s, H, dev_limit)
    H.picks += nk
    H.hits += hit_rows
    g_rdec_hot_picks += nk
    g_rdec_hot_hits += hit_rows
    g_rdec_hot_window_rows += nk
    return true
}

//! a pool window's regions into s.moe_ord: the hits first (in their slots, nothing to copy), then the misses with a victim
//! slot each while the pool has one to give; the rest to g_pool_host_only. Returns the hits' rows
def private rdec_pool_regions(var s : Session; H : HotLayer; ne : int64) : int64 {
    var hit_rows = 0l
    for (e in range64(ne)) {
        let cnt = s.moe_cnt[e] - (e == 0l ? 0l : s.moe_cnt[e - 1l])
        if (cnt > 0l && H.slot_of[e] >= 0) {
            s.moe_ord |> push(int2(int(e), int(cnt)))
            g_pool_copies |> push(-1)
            g_pool_victim |> push(H.slot_of[e])
            g_pool_taken[H.slot_of[e]] = true
            hit_rows += cnt
        }
    }
    for (e in range64(ne)) {
        let cnt = s.moe_cnt[e] - (e == 0l ? 0l : s.moe_cnt[e - 1l])
        continue if (cnt <= 0l || H.slot_of[e] >= 0)
        let v = rdec_pool_victim(H, s)
        if (v < 0) {
            g_pool_host_only |> push(int2(int(e), int(cnt)))
            continue
        }
        s.moe_ord |> push(int2(int(e), int(cnt)))
        g_pool_copies |> push(int(e))
        g_pool_victim |> push(v)
        g_pool_taken[v] = true
    }
    return hit_rows
}

//! the pool window's promotions: a miss the device took keeps the slot its DMA landed in, the slot's old expert out
def private rdec_pool_promote(s : Session; var H : HotLayer; dev_limit : int64) {
    for (r in range64(dev_limit)) {
        continue if (g_pool_copies[r] < 0)
        let e = s.moe_ord[r].x
        continue if (s.moe_exp_gpu[e] == int8(0))
        let v = g_pool_victim[r]
        let old = H.expert_of[v]
        if (old >= 0) {
            H.slot_of[old] = -1
            H.swaps++
        } else {
            H.nfree--
        }
        H.expert_of[v] = e
        H.slot_of[e] = v
        g_rdec_hot_uploads++
    }
}

var private g_rdec_pf_trace_n = 0l   //! prefill calls of DASLLAMA_GPU_PF_TRACE_ROWS rows or more since the load

//! a prefill call's shared layers summed: what each side ran, the time the host's lanes took over their end, the meets' time
//! and the part of it the host waited for the device
struct private PfMeetSum {
    layers : int64
    host_experts, host_rows, host_us : int64
    dev_experts, dev_rows : int64
    meet_us, join_us : int64
}

var private g_pf_meets : PfMeetSum

//! the decode steps since the last prefill call said as one line: the layer steps whose sum had a pick on the host, the
//! picks, the time the host took over them
[cold_path]
def private rdec_rail_say {
    let r = moe_rail_stats_take()
    return if (r.calls == 0l)
    let ms = float(r.us) * 0.001
    let per = float(r.experts) / float(r.calls)
    let experts_s = float(r.experts) / max(float(r.us) * 0.000001, 0.000001)
    let us_step = float(r.us) / float(r.calls)
    to_log(LOG_INFO, "dasLLAMA decode: the CPU summed {r.experts} experts over {r.calls} layer steps ({per:.2f} a step) in {ms:.1f} ms = {experts_s:.0f} experts/s, {us_step:.0f} us a step\n")
}

//! ... said as one line at the call's end
[cold_path]
def private rdec_pf_meets_say(npos, call_us : int64) {
    let m = g_pf_meets
    return if (m.layers == 0l)
    let call_ms = float(call_us) * 0.001
    let host_ms = float(m.host_us) * 0.001
    let host_s = max(float(m.host_us) * 0.000001, 0.000001)
    let experts_s = float(m.host_experts) / host_s
    let rows_s = float(m.host_rows) / host_s
    let meet_ms = float(m.meet_us) * 0.001
    let join_ms = float(m.join_us) * 0.001
    let host_rate = m.host_us > 0l ? " in {host_ms:.1f} ms = {experts_s:.0f} experts/s, {rows_s:.0f} rows/s" : ", untimed on this path"
    to_log(LOG_INFO, "dasLLAMA prefill: {npos} rows, {m.layers} shared layers, {call_ms:.1f} ms - the CPU ran {m.host_experts} experts ({m.host_rows} rows){host_rate}; the card ran {m.dev_experts} experts ({m.dev_rows} rows); the meets took {meet_ms:.1f} ms, {join_ms:.1f} ms of it the wait for the card\n")
}

//! DASLLAMA_GPU_PF_TRACE: a prefill call opens - the job queue's trace starts at the asked one; true while it runs
[cold_path]
def private rdec_pf_trace_begin(npos : int64) : bool {
    return false if (npos < g_env_gpu.gpu_pf_trace_rows)
    g_rdec_pf_trace_n++
    return false if (g_rdec_pf_trace_n != g_env_gpu.gpu_pf_trace_at)
    jobque_trace_start(1 << 20)
    set_trace_tags(true)
    trace_marker("prefill", int(npos))
    return true
}

//! ... and closes: the trace stops and is saved
[cold_path]
def private rdec_pf_trace_end(npos : int64) {
    trace_marker("prefill end", int(npos))
    set_trace_tags(false)
    jobque_trace_stop()
    let saved = jobque_trace_save(g_env_gpu.gpu_pf_trace)
    to_log(LOG_INFO, "dasLLAMA: resident driver - DASLLAMA_GPU_PF_TRACE: prefill call {g_rdec_pf_trace_n} of {npos} rows {saved ? "saved to" : "recorded nothing for"} {g_env_gpu.gpu_pf_trace}\n")
}

//! the meet-in-the-middle over the layer's streamed stack (`moe_prefill_meet`), its host rows reduced and the device's
//! joined onto them. False with the knob off or where no group streams: the whole chain serves
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
def private rdec_stream_meet(t : Model; var s : Session; l, nrows, nreg : int64; f1, f3, f2 : int; dev_limit : int64 = -1l) : bool {
    let c = t.config
    let dim = c.dim
    let k = c.n_expert_used
    let t0 = ref_time_ticks()   // clock: control - the meet's wall moves the next window's device/host split (rdec_bal_note)
    trace_marker("meet", int(l))
    let g = moe_prefill_meet(t, s, l, nrows, nreg, f1, f3, f2, dev_limit)
    return false if (g < 0l)
    trace_marker("reduce", int(l))
    moe_routed_rows_reduce(s, nrows, k, dim, true)
    let t1 = ref_time_ticks()   // clock: control - the join's wait moves the next window's device/host split (rdec_bal_note)
    trace_marker("join", int(l))
    matmul_moe_gpu_ffn_combined_xf_join(s.moe_gpu_out)
    trace_marker("joined", int(l))
    g_pf_meets.layers++
    g_pf_meets.host_experts += nreg - g
    g_pf_meets.host_rows += g_moe_meet_last_cpu_rows
    g_pf_meets.host_us += g_moe_meet_host_us
    g_pf_meets.dev_experts += g
    g_pf_meets.dev_rows += g_moe_meet_last_gpu_rows
    g_pf_meets.meet_us += get_time_nsec(t0) / 1000l
    g_pf_meets.join_us += get_time_nsec(t1) / 1000l
    if (moe_prefill_meet_settle(s, nrows * k)) {
        moe_routed_rows_reduce(s, nrows, k, dim, true)
    }
    if (g_ring_bal_at >= 0) {
        rdec_bal_note(float(get_time_usec(t0)), float(get_time_usec(t1)), moe_prefill_meet_landed_steals(), moe_prefill_meet_device_idle())   // clock: control - the walls steer the next window's device/host split
    }
    moe_gpu_stream_ring_release()   //! the window's chains retired at the join: the ring's experts are free
    unsafe {
        add_inplace(addr(s.xb2_b[0]), addr<float const?>(s.moe_gpu_out[0]), nrows * dim)
    }
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "rdec_meet l{l}: device {g} experts {g_moe_meet_last_gpu_rows} rows, host {nreg - g} experts {g_moe_meet_last_cpu_rows} rows, {get_time_usec(t0) - get_time_usec(t1)} us to the meeting, {get_time_usec(t1)} us the join\n")   // nolint:PERF026,PERF028,LINT019 — vk_prof()-gated report leg
    }
    return true
}

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-stream-window"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def private rdec_host_experts_rows(l : int64; xb : float const?; logits : float const?; var acc : float?; row0, nrows : int64) {
    unsafe {
        let t & = *g_rdec_hx_t
        var s & = *g_rdec_hx_s
        let c = t.config
        let dim = c.dim
        let ne = c.n_expert
        let ner = router_plane_rows(c)   //! the device's router plane carries the shared expert's gate row last
        let on_device = xb == null   // the home kept the window's rows: every picked expert runs there, and the sums stay in its accumulator
        s.xb_b |> ensure_length(nrows * dim)
        s.moe_rlog |> ensure_length(nrows * ne)
        if (!on_device) {
            memcpy(addr<void?>(s.xb_b[0]), reinterpret<void const?>(xb + row0 * dim), nrows * dim * 4l)
        }
        for (r in range64(nrows)) {
            memcpy(addr<void?>(s.moe_rlog[r * ne]), reinterpret<void const?>(logits + (row0 + r) * ner), ne * 4l)
        }
        trace_marker("window", int(l))
        moe_routed_rows_select(t, s, l, nrows)
        moe_down_scale_fold(t, l, s.moe_idx_b, s.moe_w_b, nrows * c.n_expert_used)
        rdec_trace_picks(l, nrows, c.n_expert_used, addr<int64 const?>(s.moe_idx_b[0]), addr<float const?>(s.moe_w_b[0]))
        if (on_device) {
            if (g_rdec_split_rows_in_flight || !rdec_stream_prompt(l) || !rdec_stream_rows(t, s, l, nrows, true)) {
                panic("dasLLAMA: resident driver - a home kept layer {l}'s window of {nrows} rows on the device, and the streamed chain does not serve it")
            }
            return
        }
        if (g_rdec_split_rows_in_flight) {
            let chained = (rdec_ring_on(l) && g_env_gpu.gpu_dec_rows_ring) ? rdec_ring_rows_step(t, s, l, nrows) : (rdec_hot_on(l) && rdec_hot_rows_step(t, s, l, nrows))
            if (!rdec_rows_rail(t, s, l, nrows, chained)) {
                moe_routed_rows_sum(t, s, l, nrows, chained)
            }
        } elif (!((gpu_dec_meet() && rdec_stream_prompt(l) && rdec_hot_on(l) && rdec_pool_meet_rows(t, s, l, nrows))
                  || (rdec_stream_prompt(l) && rdec_stream_rows(t, s, l, nrows)))) {
            let nreg = rdec_hot_rows_begin(t, s, l, nrows)
            moe_routed_rows_sum(t, s, l, nrows, nreg > 0l)
            if (nreg > 0l) {
                rdec_hot_rows_join(s, nrows * dim)
            }
        }
        memcpy(reinterpret<void?>(acc + row0 * dim), addr<void const?>(s.xb2_b[0]), nrows * dim * 4l)
    }
}

//! ONE gate for both PLE pre-step seats, taken when the armed driver holds the projection: forward_prefill's (the ids window
//! gathers the table rows on device, the x window finishes the host's) and the decode seat's (the one-row token command gathers
//! the step's own row off its id; the N-row command and the peel finish host-gathered rows)
[unused_argument(s, npos, start_pos)]
def private vulkan_ple_gate(t : Model; s : Session; npos, start_pos : int64) : bool
    => has_ple(t.config) && rdec_takes(t) && rdec_ple_proj_on()

// the "vulkan" whole-prefill override — a call it passes fails by name (`rdec_pass_fail`); host KV hydrates back on demand
[hot_path, arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]   // per prefill call
def private vulkan_resident_prefill(t : Model; var s : Session; npos, start_pos : int64) : bool {
    return false if (!rdec_takes(t))
    rdec_head_device_rows_stale_from(s, start_pos)   //! the warm rewrites the head's rows from start_pos; the seam row below it is its seat's, written before the body
    let seq0 = g_rdec_pass_seq
    let tracing = !empty(g_env_gpu.gpu_pf_trace) && rdec_pf_trace_begin(npos)
    if (g_env_gpu.gpu_prof) {
        rdec_rail_say()
    }
    g_pf_meets = PfMeetSum()
    let call_t0 = ref_time_ticks()
    let done = vulkan_resident_prefill_go(t, s, npos, start_pos)
    if (g_env_gpu.gpu_prof) {
        rdec_pf_meets_say(npos, get_time_nsec(call_t0) / 1000l)
    }
    if (tracing) {
        rdec_pf_trace_end(npos)
    }
    rdec_device_home_guard(s, done, "prefill", seq0)
    if (!done && get_mtp_spec() && t.config.n_layer_nextn > 0l) {
        rdec_head_host_writes(s, start_pos, start_pos + npos - 1l)
    }
    if (!done && s.ple_gpu_pending) {   //! the gate took the pre-step and the driver then declined: the CPU pre-step runs late, off the stashed ids
        ple_pre_prefill(t, s, s.ple_gpu_tokens, npos)
        s.ple_gpu_pending = false
    }
    return done
}

var private @scratch @exact_size g_rdec_seg_side : array<float>     //! a segmented hyper-connection prefill's n-gram side rows, the segments back to back
var private @scratch g_rdec_seg_ctx : array<uint>   //! ... its ctx words where the home gathers the side rows (`rdec_ngram_ctx`), [rows x ngram_size]
var private @scratch @exact_size g_rdec_seg_x : array<float>        //! a segmented prefill's embedded rows, the segments back to back
var private @scratch g_rdec_seg_ids : array<int64>      //! ... or their ids, where the driver gathers the embedding
var private @scratch @exact_size g_rdec_seg_cos : array<float>      //! ... their rope rows
var private @scratch @exact_size g_rdec_seg_logits : array<float>   //! ... and a logits slot a segment
var private @scratch g_rdec_segs : array<RdecPfSeg>
var private @scratch g_rdec_seg_regions : array<int64>
var private g_rdec_seg_declined : table<string>

[cold_path]
def private rdec_segs_declined(why : string) {
    gpu_said_once(g_rdec_seg_declined, LOG_INFO, "resident segmented prefill passed a call - ", why)
}

//! the one-session call's admission, the segments form's too: the pass a session's call takes, or none (`passes` false)
struct private RdecGate {
    passes : bool
    kind : RdecPass
    a : int64
    b : int64
}

//! an embedding's forward (every row's final residual kept) that this model's chain does not land: a hyper-connection model, or a
//! driver with no hidden-rows seat
def private rdec_hidden_passes(t : Model; s : Session) : bool => s.keep_hidden && (t.config.hyper_conn || !rdec_hidden_installed())

def private rdec_prefill_gate(t : Model; s : Session; npos, start_pos : int64) : RdecGate {
    if (mtp_verify_window_active(s)) {
        return RdecGate(passes = true, kind = RdecPass.verify_window)
    }
    if (!g_resident_prefill_allowed && !s.device_kv) {
        return RdecGate(passes = true, kind = RdecPass.pinned_off)
    }
    let codec = rdec_session_codec_gate(s)
    return codec if (codec.passes)
    if (s.attn_uniform_end != 0l) {
        return RdecGate(passes = true, kind = RdecPass.span)
    }
    if (rdec_hidden_passes(t, s)) {
        return RdecGate(passes = true, kind = RdecPass.hidden)
    }
    if (rdec_rewinds(t, s, start_pos)) {
        return RdecGate(passes = true, kind = RdecPass.rewind, a = start_pos, b = s.dn_pos)
    }
    if (start_pos + npos > g_rdec_cap) {
        return RdecGate(passes = true, kind = RdecPass.cap, a = start_pos + npos, b = g_rdec_cap)
    }
    return RdecGate()
}

var private g_rdec_seg_pass_said : table<int>   //! the passes the segments form declined on, by kind, said once per armed model

def private rdec_segs_admitted(t : Model; segs : array<PrefillSeg>; ids : bool) : bool {
    let slots = rdec_seg_slots()
    let n = long_length(segs)
    if (slots > 0l && n > slots && segs_keeping_hidden(segs) < n) {   //! an embedding's segment lands its hidden rows, no logits
        rdec_segs_declined("the segments outnumber the driver's logits slots")
        return false
    }
    for (sg in segs) {
        let s = sg.s
        let gate = rdec_prefill_gate(t, *s, sg.npos, sg.start_pos)
        if (gate.passes) {   //! counted by nobody here: the one-session fallback counts the pass it takes
            rdec_segs_declined_pass(gate)
            return false
        }
        if (s.embed_gpu_pending != ids) {
            rdec_segs_declined("the segments' embed forms differ")
            return false
        }
    }
    return true
}

//! a segment's pass the one-session call would take too, said once per kind in the one-session pass's words
def private rdec_segs_declined_pass(gate : RdecGate) {
    return if (key_exists(g_rdec_seg_pass_said, int(gate.kind)))
    rdec_segs_declined_pass_now(gate)
}

[cold_path]
def private rdec_segs_declined_pass_now(gate : RdecGate) {
    g_rdec_seg_pass_said |> insert(int(gate.kind))
    to_log(LOG_INFO, "dasLLAMA: resident segmented prefill passed a call - a segment the one-session call would pass: {rdec_pass_text(gate.kind, gate.a, gate.b)} (said once per armed model)\n")
}

//! why the segments cannot all bind a region of their own without a pass - "" where they can: an owner short of its start
//! with its rows on the device alone would hydrate (the one-session call's `gap`), and the segments owning no region need as
//! many unpinned regions as no segment of this call owns (`busy`); decided before any bind, so a declined call binds nothing
def private rdec_segs_regions_why(segs : array<PrefillSeg>) : string {
    var free = gpu_free_regions_()
    var need = 0l
    for (sg in segs) {
        let s = sg.s
        if (rdec_owns(*s, s.rdec_region)) {
            free -= g_rdec_regions[s.rdec_region].pinned ? 0l : 1l
            if (sg.start_pos != 0l && g_rdec_regions[s.rdec_region].cnt < sg.start_pos && !s.rdec_host_current) {
                return "a segment's region holds fewer rows than its start (the one-session call hydrates the gap)"
            }
        } else {
            need++
        }
    }
    return need > free ? "the segments outnumber the regions free for them" : ""
}

def private rdec_segs_regions(t : Model; var segs : array<PrefillSeg>) : bool {
    let why = rdec_segs_regions_why(segs)
    if (!empty(why)) {
        rdec_segs_declined(why)
        return false
    }
    let n = long_length(segs)
    g_rdec_seg_regions |> clear()
    g_rdec_seg_regions |> reserve(n)
    g_rdec_seg_regions |> resize(n)
    for (i in range64(n)) {
        g_rdec_seg_regions[i] = -1l
    }
    for (owners in fixed_array(true, false)) {   //! the owners bind first, so a segment with no region never takes a co-segment's
        for (sg, i in segs, count()) {
            var s & = unsafe(*sg.s)
            continue if (owners != rdec_owns(s, s.rdec_region))
            rdec_head_device_rows_stale_from(s, sg.start_pos)
            let r = rdec_prefill_region(t, s, sg.start_pos)
            if (r < 0l) {
                rdec_segs_declined("a segment's session has no region to prefill in")
                return false
            }
            if (rdec_region_repeats(g_rdec_seg_regions, n, r)) {
                rdec_segs_declined("the segments outnumber the regions free for them")
                return false
            }
            g_rdec_seg_regions[i] = r
            if (t.config.recr_mask != 0ul) {   //! the region just bound is the selected one: the segment's state goes into its slots
                rdec_dn_prefill_entry(s, t.config, sg.start_pos, false)
            }
        }
    }
    return true
}

var private g_rdec_seg_scratch = false   //! the segmented call in flight seats its segments in one region, back to back
var private g_rdec_scratch_windows = 0l

//! the segmented windows that seated their segments back to back in one region, in this context (a cell's witness)
def moe_gpu_resident_scratch_windows() : int64 => g_rdec_scratch_windows

//! why `segs` cannot share one scratch region, "" where they can: every segment an embedding's from position 0, a model whose
//! sessions keep nothing past their rows (`session_keeps_rows_only`), a driver that seats segments back to back, and the rows
//! within one region's context
[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-scratch")]
def private rdec_segs_scratch_why(t : Model; segs : array<PrefillSeg>) : string {
    return "the model keeps state past its rows" if (!session_keeps_rows_only(t.config))
    return "the driver seats no segments back to back" if (!rdec_segs_packed())
    var total = 0l
    for (sg in segs) {
        let s = sg.s
        return "a segment is not an embedding's from position 0" if (!s.keep_hidden || sg.start_pos != 0l || !empty(s.dn_captures))
        total += sg.npos
    }
    return total > g_rdec_cap ? "the segments' rows pass the region's context" : ""
}

//! the one region every segment of a scratch window seats in: the least recently used unpinned one, its owner's rows saved first
def private rdec_segs_scratch_bind(t : Model; var segs : array<PrefillSeg>) : bool {
    let r = rdec_bind_region(t, *segs[0].s)
    if (r < 0l) {
        rdec_segs_declined("every region is held by a live device-home session")
        return false
    }
    let n = long_length(segs)
    g_rdec_seg_regions |> clear()
    g_rdec_seg_regions |> reserve(n)
    g_rdec_seg_regions |> resize(n)
    for (i in range64(n)) {
        g_rdec_seg_regions[i] = r
    }
    return true
}

//! a scratch window's session after its rows landed: it claims nothing, so the region's rows stand for no session - an
//! embedding reads its hidden rows and starts its next call at position 0
def private rdec_scratch_landed(var s : Session) {
    s.rdec_gen = 0l
    s.rdec_region = -1l
    g_rdec_prefills++
    prefill_override_logits_done()
}

//! the scratch window's region left owned by no claim
def private rdec_scratch_release(r : int64) {
    assume reg = g_rdec_regions[r]
    reg.gen = 0l
    reg.cnt = 0l
    reg.hw = 0l
    reg.host_behind = false
    reg.owner_uid = 0ul
}

//! how many of the segments' sessions keep every row's hidden state
def private segs_keeping_hidden(segs : array<PrefillSeg>) : int64 {
    var n = 0l
    for (sg in segs) {
        n += sg.s.keep_hidden ? 1l : 0l
    }
    return n
}

def private rdec_segs_gather(t : Model; var segs : array<PrefillSeg>; ids : bool) : int64 {
    let c = t.config
    let dim = c.dim
    let ce = g_rdec_cos_elems
    var total = 0l
    for (sg in segs) {
        total += sg.npos
    }
    g_rdec_segs |> clear()
    g_rdec_segs |> reserve(long_length(segs))
    if (ids) {
        g_rdec_seg_ids |> reserve(total)
        g_rdec_seg_ids |> resize(total)
    } else {
        g_rdec_seg_x |> reserve(total * dim)
        g_rdec_seg_x |> resize(total * dim)
    }
    g_rdec_seg_cos |> reserve(total * ce)
    g_rdec_seg_cos |> resize(total * ce)
    let side_w = (c.hyper_conn && has_ple_ngram(c)) ? ple_in_dim(c) : 0l
    if (side_w > 0l) {
        g_rdec_seg_side |> reserve(total * side_w)
        g_rdec_seg_side |> resize(total * side_w)
    }
    let ctx_n = c.ple_ngram_size
    var ctx_rows = 0l   // the rows whose side input goes up as ctx words (`Session.ple_side_ctx`): every segment's, or none
    var row0 = 0l
    for (sg, i in segs, count()) {
        var s & = unsafe(*sg.s)
        if (side_w > 0l && s.ple_side_ctx) {
            g_rdec_seg_ctx |> resize(total * ctx_n)
            for (k in range64(sg.npos * ctx_n)) {
                g_rdec_seg_ctx[row0 * ctx_n + k] = s.ple_ctx_b[k]
            }
            s.ple_side_ctx = false
            ctx_rows += sg.npos
        }
        g_rdec_segs |> push(RdecPfSeg(row0 = row0, npos = sg.npos, pos0 = sg.start_pos, region = g_rdec_seg_regions[i],
            koff = g_rdec_seg_scratch ? row0 : 0l))
        if (ids) {
            for (k in range64(sg.npos)) {
                g_rdec_seg_ids[row0 + k] = s.embed_gpu_tokens[k]
            }
        } else {
            copy_floats(s.x_b, 0l, g_rdec_seg_x, row0 * dim, sg.npos * dim)
        }
        if (side_w > 0l) {
            copy_floats(s.ple_emb_b, 0l, g_rdec_seg_side, row0 * side_w, sg.npos * side_w)
        }
        resident_prefill_rope_rows(t, s.rope_pos_delta + sg.start_pos, sg.npos, ce, g_rdec_seg_cos, row0)
        row0 += sg.npos
    }
    if (ctx_rows == total && total > 0l) {
        rdec_ngram_ctx(g_rdec_seg_ctx, total)
    }
    return total
}

//! the segmented window holds a model whose wide residual, host experts and staged rows are not per call - a recurrent segment steps
//! its own region's state, a routed block routes every row of the window, a NextN carry lands a row a segment, and an E-series
//! window gathers and finishes every segment's side rows off their ids on the device (the table and the projection placed)
def private rdec_segs_model_fits(t : Model) : bool {
    let c = t.config
    let codec_ok = g_rdec_kvdt == KVDtype.f16 || g_rdec_kvdt == KVDtype.f32
    return (codec_ok && (!has_ple(c) || (g_rdec_emb_gpu && rdec_ple_proj_on())) && (!g_rdec_experts_host || g_env_gpu.gpu_pf_segs_host)
        && (!c.hyper_conn || (g_env_gpu.gpu_pf_segs_host && rdec_prefill_hc_segs_installed())))
}

//! A device-home scheduler's tick hands `t`'s prefilling streams to the segmented window: the armed driver has the form and the model's chain holds several sessions a window.
def gpu_device_prefill_segments_(t : Model) : bool => moe_gpu_resident_serves(t) && rdec_prefill_segs_installed() && rdec_segs_model_fits(t)

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-segments")]
def private vulkan_resident_prefill_segments(t : Model; var segs : array<PrefillSeg>) : bool {   // nolint:STYLE037,STYLE038 - one segmented window: its admit, gather, run and land phases share the window's regions and scratch state
    return false if (!rdec_takes(t) || !rdec_prefill_segs_installed())
    rdec_block_caps_sync(t)
    let c = t.config
    let n = long_length(segs)
    return false if (n < 2l && (n == 0l || !segs[0].s.keep_hidden))   //! one segment rides the window as an embedding's scratch alone
    if (!rdec_segs_model_fits(t)) {
        rdec_segs_declined("the model's chain takes one session a window (per-layer-embedding, hyper-connection, routed experts on the host, or a block-codec mirror)")
        return false
    }
    let ids = segs[0].s.embed_gpu_pending
    if (has_ple(c) && !ids) {   //! the side rows ride the window off the segments' ids alone
        rdec_segs_declined("a per-layer-embedding window whose rows the host embedded (the side rows gather off the segments' ids)")
        return false
    }
    return false if (!rdec_segs_admitted(t, segs, ids))
    let keeping = segs_keeping_hidden(segs)
    if (keeping != 0l && keeping != n) {
        rdec_segs_declined("an embedding's segment beside a chat segment (a window lands hidden rows or logits, not both)")
        return false
    }
    let scratch_why = rdec_segs_scratch_why(t, segs)
    g_rdec_seg_scratch = empty(scratch_why)
    if (keeping == n) {   //! an embedding's window that takes a region a segment says why, once
        rdec_scratch_declined(scratch_why)
    }
    return false if (g_rdec_seg_scratch ? !rdec_segs_scratch_bind(t, segs) : !rdec_segs_regions(t, segs))
    let total = rdec_segs_gather(t, segs, ids)
    let vocab = long_length(segs[0].s.logits)
    let hidden = keeping == n   //! an embedding's window lands its hidden rows and no logits
    if (!hidden) {
        g_rdec_seg_logits |> reserve(n * vocab)
        g_rdec_seg_logits |> resize(n * vocab)
    }
    g_rdec_caps |> clear()
    for (sg, i in segs, count()) {
        if (!empty(sg.s.dn_captures)) {
            rdec_caps_plan(*sg.s, int64(i), sg.start_pos, g_rdec_seg_regions[i])
        }
    }
    rdec_prefill_caps(g_rdec_caps)
    let ts_run = ref_time_ticks()
    rdec_hidden_ask(hidden)
    if (c.hyper_conn && has_ple_ngram(c)) {
        for (sg, i in segs, count()) {
            var s & = unsafe(*sg.s)
            if (sg.start_pos != 0l && !s.ple_ring_device) {
                rdec_select_region(g_rdec_seg_regions[i])
                rdec_ngram_ring(unsafe(addr(s.ple_conv_hist[0])), true)
            }
        }
    }
    with_host_experts(t, *segs[0].s) {   // the host's routed sums take the window's rows whole: the first segment's session lends the scratch
        if (c.hyper_conn) {
            rdec_prefill_hc_segs(g_rdec_seg_x, g_rdec_seg_cos, g_rdec_seg_side, g_rdec_segs, g_rdec_seg_logits, @@rdec_host_experts_rows)
        } else {
            rdec_prefill_segs(g_rdec_seg_x, g_rdec_seg_ids, ids, c.embed_scale, g_rdec_seg_cos, g_rdec_segs, g_rdec_seg_logits, @@rdec_host_experts_rows)
        }
    }
    rdec_hidden_ask(false)
    for (sg, i in segs, count()) {
        var s & = unsafe(*sg.s)
        if (hidden && s.keep_hidden) {
            rdec_hidden_rows(s.x_b, g_rdec_segs[i].row0, 0l, sg.npos)
        }
        if (!hidden) {
            copy_floats(g_rdec_seg_logits, int64(i) * vocab, s.logits, 0l, vocab)
        }
        s.embed_gpu_pending = false
        s.ple_gpu_pending = false
        if (c.hyper_conn) {
            s.ple_ring_device = has_ple_ngram(c)
        }
        rdec_select_region(g_rdec_seg_regions[i])
        if (g_rdec_seg_scratch) {
            rdec_scratch_landed(s)
            continue
        }
        rdec_prefill_landed(t, s, g_rdec_seg_regions[i], sg.npos, sg.start_pos, int64(i), false)   //! a segmented window warms no head row
        rdec_block_caps_land(s, true, g_rdec_segs[i].row0, sg.npos, sg.start_pos)
        if (!empty(s.dn_captures)) {
            rdec_caps_land(s, int64(i), g_rdec_seg_regions[i])
        }
    }
    if (g_rdec_seg_scratch) {
        rdec_scratch_release(g_rdec_seg_regions[0])
        g_rdec_scratch_windows++
        g_rdec_seg_scratch = false
    }
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "dasLLAMA: resident segmented prefill host: {n} segments, {total} rows, the driver's run {get_time_usec(ts_run)} us\n")   // nolint:PERF026,PERF028 — the profile flag's report leg
    }
    return true
}

[hot_path, unused_argument(token), arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]   //! per continuation prefill
def private vulkan_resident_seam(t : Model; var s : Session; token, pos : int64) : bool {
    let seq0 = g_rdec_pass_seq
    let served = vulkan_resident_draft_go(t, s, token, pos - 1l, true) >= 0l
    if (!served) {
        rdec_device_home_guard(s, false, "seam", seq0)
        rdec_draft_trimmed_panic(seq0)
    }
    return served
}

//! The region a prefill of `s` from `start_pos` lands in, or -1 where the call passes.
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def private rdec_prefill_region(t : Model; var s : Session; start_pos : int64) : int64 {
    let r = rdec_bind_region(t, s)
    if (r >= 0l && start_pos == 0l && rdec_owns(s, r)) {
        g_rdec_regions[r].hw = 0l   //! a prompt from position zero rewrites every slot it reads
    }
    if (start_pos == 0l || r < 0l) {
        return r
    }
    if (rdec_region_rows_to(t, s, r, start_pos, true, "prefill")) {
        rdec_rows_hold(s, r, start_pos)   // rows past the start are dead: the windows rewrite them
    }
    return r
}

//! one session's window run in the form its rows arrived in - the ids, the host's rows with their side rows by id, or the
//! pre-step's finished rows
def private rdec_prefill_window_run(t : Model; var s : Session; cb : array<float>; npos, start_pos : int64) {
    with_host_experts(t, s) {
        if (s.embed_gpu_pending) {
            rdec_prefill_ids(s.embed_gpu_tokens, t.config.embed_scale, cb, npos, start_pos, s.logits, @@rdec_host_experts_rows)
            s.embed_gpu_pending = false
            s.ple_gpu_pending = false   //! the ids form gathers the side rows on device too: no late CPU pre-step
        } elif (s.ple_gpu_pending && rdec_side_ids_on()) {
            rdec_prefill_side_ids(s.x_b, s.ple_gpu_tokens, cb, npos, start_pos, s.logits, @@rdec_host_experts_rows)
            s.ple_gpu_pending = false
        } elif (s.ple_gpu_pending) {
            rdec_side_ids_refusal()
        } else {
            rdec_prefill(s.x_b, cb, s.ple_inp, npos, start_pos, s.logits, @@rdec_host_experts_rows)   //! forward_prefill ran the PLE pre-step into s.ple_inp (position-major) before the override; empty elsewhere
        }
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-window")]
def private vulkan_resident_prefill_go(t : Model; var s : Session; npos, start_pos : int64) : bool {
    rdec_block_caps_sync(t)
    let gate = rdec_prefill_gate(t, s, npos, start_pos)
    if (gate.passes) {
        return rdec_pass_fail(gate.kind, gate.a, gate.b)
    }
    let c = t.config
    let r = rdec_prefill_region(t, s, start_pos)
    if (r < 0l) {
        return false
    }
    var peel = rdec_peel_fits(t, npos)
    if (peel && !empty(s.dn_captures)) {
        rdec_peel_declined("a checkpoint stop inside the window (the token commands leave no state at an interior row)")
        peel = false
    }
    if (peel && s.keep_hidden) {
        rdec_peel_declined("the forward keeps every row's hidden state (the token commands land the last row alone)")
        peel = false
    }
    if (peel && s.ple_gpu_pending && !s.embed_gpu_pending) {
        rdec_peel_declined("a span over the host's rows whose side rows gather by id (the token commands gather both off one id)")
        peel = false
    }
    g_rdec_caps |> clear()
    if (c.recr_mask != 0ul) {
        rdec_dn_prefill_entry(s, c, start_pos, peel)
        if (!empty(s.dn_captures)) {
            rdec_caps_plan(s, 0l, start_pos, r)
        }
    }
    rdec_prefill_caps(g_rdec_caps)
    if (peel) {
        let ts_peel = ref_time_ticks()
        rdec_prefill_peel(t, s, r, npos, start_pos)
        if (g_env_gpu.gpu_prof) {
            to_log(LOG_INFO, "dasLLAMA: resident prefill peeled {npos} rows through the token command in {get_time_usec(ts_peel)} us\n")   // nolint:PERF026,PERF028 — the profile flag's report leg
        }
        rdec_prefill_landed(t, s, r, npos, start_pos, npos - 1l, false)
        return true
    }
    let ce = g_rdec_cos_elems
    g_rdec_tmp |> grow_resize(npos * ce)   // the rope-plane batch borrows the scratch row
    var cb & = g_rdec_tmp
    let ts_rope = ref_time_ticks()
    resident_prefill_rope_rows(t, s.rope_pos_delta + start_pos, npos, ce, cb)
    let us_rope = get_time_usec(ts_rope)
    let ts_run = ref_time_ticks()
    rdec_head_warm_ask(rdec_head_warm_want(t))
    rdec_hidden_ask(s.keep_hidden)
    if (c.hyper_conn) {
        rdec_prefill_hc_run(t, s, cb, npos, start_pos)
    } else {
        rdec_prefill_window_run(t, s, cb, npos, start_pos)
    }
    if (s.keep_hidden) {
        rdec_hidden_ask(false)
        rdec_hidden_rows(s.x_b, 0l, 0l, npos)
    }
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "dasLLAMA: resident prefill host: {npos} rows, rope rows {us_rope} us, the driver's run {get_time_usec(ts_run)} us\n")   // nolint:PERF026,PERF028 — the profile flag's report leg
    }
    rdec_prefill_landed(t, s, r, npos, start_pos, 0l)
    rdec_block_caps_land(s, true, 0l, npos, start_pos)
    if (!empty(s.dn_captures)) {
        rdec_caps_land(s, 0l, r)
    }
    return true
}

var private @scratch g_rdec_caps : array<RdecPfCap>   //! the next prefill call's captures, planned a segment at a time, landed after the call

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]   //! once per window with a stop inside it: the callers guard
def private rdec_caps_plan(var s : Session; seg, start_pos, r : int64) {
    verify(r >= 0l, "dasLLAMA resident prefill: checkpoint rows planned for a call with no region")
    if (!rdec_dn_snaps_installed()) {
        panic("dasLLAMA resident prefill: a checkpoint stop inside the window asked of a driver with no checkpoint rows")
    }
    if (length(s.dn_captures) > rdec_dn_snaps()) {   // two stops on one row would leave it at neither's state
        panic("dasLLAMA resident prefill: {length(s.dn_captures)} checkpoint stops inside one call, past the {rdec_dn_snaps()} rows a region keeps")
    }
    g_rdec_caps |> reserve(length(g_rdec_caps) + length(s.dn_captures))
    for (cap in s.dn_captures) {
        let slot = rdec_snap_victim(g_rdec_regions[r])
        g_rdec_regions[r].snap_pos[slot] = -1l
        g_rdec_regions[r].snap_used[slot] = ++g_rdec_tick
        g_rdec_caps |> push(RdecPfCap(seg = seg, row = cap.pos - start_pos, slot = int64(slot)))
    }
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]   //! once per window with a stop inside it: the callers guard
def private rdec_caps_land(var s : Session; seg, r : int64) {
    var next = 0l
    for (k in range64(long_length(s.dn_captures))) {
        while (next < long_length(g_rdec_caps) && g_rdec_caps[next].seg != seg) {   //! the segments' records share the list: a segment lands its own, in order
            next++
        }
        verify(next < long_length(g_rdec_caps), "dasLLAMA resident prefill: a capture with no checkpoint row planned for it")
        let slot = int(g_rdec_caps[next].slot)
        next++
        let at = s.dn_captures[k].pos
        if (s.device_kv) {
            g_rdec_regions[r].snap_pos[slot] = at
            g_rdec_regions[r].snap_used[slot] = ++g_rdec_tick
            continue
        }
        rdec_select_region(r)
        var window <- s.dn_captures[k].ple_prev   //! the peek clears `ple_prev`; the stop's own window goes back after
        var snap <- rdec_peek_snapshot(s, slot, s.dn_captures[k])
        if (snap.pos < 0l) {
            panic("dasLLAMA resident prefill: the checkpoint row of the capture at {at} could not be read back")
        }
        snap.pos = at
        delete snap.ple_prev
        snap.ple_prev <- window
        delete s.dn_captures[k]
        s.dn_captures[k] <- snap
        g_rdec_regions[r].snap_pos[slot] = 0l
    }
    s.dn_captured = true
}

def private rdec_prefill_landed(t : Model; var s : Session; r, npos, start_pos, carry_row : int64; warmed : bool = true) {
    let c = t.config
    rdec_stash_carry(c, s, carry_row, start_pos + npos)
    if (c.recr_mask != 0ul) {
        rdec_dn_own_all(s, c.n_layers, true)
        s.dn_pos = start_pos + npos
    }
    if (start_pos == 0l) {
        rdec_claim(s, r, npos)
    } else {
        rdec_rows_hold(s, r, start_pos + npos)
    }
    if (warmed) {
        rdec_prefill_head_rows(t, s, r, npos, start_pos)   // after the claim: a fresh prompt's claim zeroes the head rows it would otherwise count
    } elif (t.config.n_layer_nextn > 0l) {
        rdec_head_rows_cut(s, start_pos)   //! the peel warms no head row: the head's rows past the window's start stand for nobody
    }
    rdec_host_mark(s, false)
    g_rdec_prefills++
    prefill_override_logits_done()
}

var private g_rdec_peels = 0l

//! How many short windows the resident driver peeled through the token commands in this process (a cell's served witness)
def moe_gpu_resident_peels() : int64 => g_rdec_peels

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-peel")]
//! The property of `c`'s chain that keeps a short window off the token command's peel - its state, side rows, wide residual or
//! carry are per call - or "" where the chain's shape fits; the host experts' arm reads the armed plan (`rdec_peel_fits`).
def rdec_peel_shape_why(c : Config) : string {
    if (c.hyper_conn) return "a hyper-connection chain"
    return c.recr_mask != 0ul && !rdec_token_seq_installed() ? "a recurrent model (no in-order rows command installed)" : ""
}

def private rdec_peel_fits(t : Model; npos : int64) : bool {
    return false if (!g_vulkan_prefill_peel || !(npos == 1l || npos <= min(rdec_token_n_rows(), RDEC_NROW_MAX)))   // the peel's knee is the sixteen rows its race times, whatever a home's command holds
    var why = rdec_peel_shape_why(t.config)
    if (empty(why) && g_rdec_experts_host) {
        why = "routed experts on the host"
    }
    if (empty(why) && g_rdec_bcaps_on) {   //! a recurrent peel steps its rows a command each, and the capture block holds one command's rows
        why = "a block drafter whose layer rows the window chain captures"
    }
    if (empty(why) && rdec_head_warm_want(t)) {   //! the token commands warm no head row, and a draft would read the rows the window chain warms
        why = "a NextN head whose prompt rows the speculative warm wants"
    }
    return true if (empty(why))
    rdec_peel_declined(why)
    return false
}

var private g_rdec_peel_declined : table<string>

def private rdec_peel_declined(why : string) {
    gpu_said_once(g_rdec_peel_declined, LOG_INFO, "resident short window takes the chain, not the token command's peel - ", why)
}


[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-peel")]
def private rdec_prefill_peel(t : Model; var s : Session; r, npos, start_pos : int64) {
    let c = t.config
    let dim = c.dim
    let ce = g_rdec_cos_elems
    g_rdec_x_n |> grow_resize(dim * npos)
    g_rdec_cos_n |> grow_resize(ce * npos)
    let text_ids = s.embed_gpu_pending   //! the rows are the prompt's own ids
    g_rdec_row_ids |> clear()
    if (g_rdec_emb_gpu && text_ids && (npos == 1l || c.recr_mask == 0ul)) {   //! the token commands gather the rows off the ids, the side rows with them
        g_rdec_row_ids |> push_from(s.embed_gpu_tokens)
        g_rdec_row_ids |> resize(npos)
    } elif (text_ids) {
        embed_text_rows(t, s.embed_gpu_tokens, g_rdec_x_n, 0l)
    } else {
        copy_floats(s.x_b, 0l, g_rdec_x_n, 0l, dim * npos)
    }
    s.embed_gpu_pending = false
    resident_prefill_rope_rows(t, s.rope_pos_delta + start_pos, npos, ce, g_rdec_cos_n)
    g_rdec_ple_rows |> clear()
    var ple_raw = false   //! the commands finish the gathered side rows where the projection rides the device; the CPU's finished rows else
    if (has_ple(c)) {
        if (s.ple_gpu_pending) {
            if (empty(g_rdec_row_ids)) {
                resident_prefill_ple_rows(t, s.ple_gpu_tokens, npos)
            }
            s.ple_gpu_pending = false
            ple_raw = true
        } else {
            let all = npos * c.n_layers * c.n_embd_per_layer
            g_rdec_ple_rows |> reserve(all)
            g_rdec_ple_rows |> resize(all)
            copy_floats(s.ple_inp, 0l, g_rdec_ple_rows, 0l, all)
        }
    }
    rdec_select_region(r)
    if (npos == 1l) {
        let tok = empty(g_rdec_row_ids) ? -1l : g_rdec_row_ids[0]
        rdec_token(g_rdec_x_n, g_rdec_cos_n, g_rdec_ple_rows, tok, start_pos, start_pos + 1l, false, s.logits)
    } elif (c.recr_mask != 0ul) {   //! one region's rows: a recurrent layer steps them in order in its slot
        rdec_token_seq(g_rdec_x_n, g_rdec_cos_n, start_pos, npos, s.logits)
    } else {
        rdec_rows_planes(npos)
        for (i in range64(npos)) {   //! a row before the last lands its pick alone, which nobody reads
            rdec_row_plane(i, start_pos + i, r, i == npos - 1l ? unsafe(addr(s.logits[0])) : null)
        }
        with_host_split_rows(t, s) {
            rdec_token_n(g_rdec_x_n, g_rdec_cos_n, g_rdec_ple_rows, ple_raw, g_rdec_row_ids, g_rdec_poss, g_rdec_cnts, g_rdec_regs, npos, g_rdec_lrows, g_rdec_picks, @@rdec_host_experts_rows)
        }
        g_rdec_lrows |> clear()
    }
    g_rdec_peels++
}

// the resident batch-decode override — each session SEQUENTIALLY through the single-session chain, in its own mirror region
[hot_path]   // per batch-decode step (every session's token)
def private vulkan_resident_batch_decode(t : Model; var ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64) : bool {
    return false if (!rdec_takes(t))
    rdec_block_caps_sync(t)
    let seq0 = g_rdec_pass_seq
    let done = rdec_batch_rows_served(t, ws, sessions, nrows) && vulkan_resident_batch_decode_go(t, ws, sessions, nrows)
    for (i in range64(nrows)) {
        rdec_device_home_guard(*sessions[i], done, "batch decode", seq0)
    }
    return done
}

//! all rows or none: one row the driver cannot serve passes the whole step
def private rdec_batch_rows_served(t : Model; ws : BatchWorkspace; sessions : array<Session?>; nrows : int64) : bool {
    for (i in range64(nrows)) {
        return false if (!rdec_gate_serves(rdec_step_gate(t, *sessions[i], ws.positions[i])))
    }
    return true
}

//! the side-input rows of `n` tokens for the N-row command, into `g_rdec_ple_rows`: the table rows the host gathers for the device
//! to finish where the device projects, else the pre-step's finished rows from `src_off` of the workspace's rows (position-major)
def private rdec_ple_side_rows(t : Model; tokens : array<int64>; n : int64; ws : BatchWorkspace; src_off : int64) {
    if (rdec_ple_proj_on()) {
        resident_prefill_ple_rows(t, tokens, n)
        return
    }
    let all = t.config.n_layers * t.config.n_embd_per_layer * n
    g_rdec_ple_rows |> reserve(all)
    g_rdec_ple_rows |> resize(all)
    copy_floats(ws.scr.ple_inp, src_off, g_rdec_ple_rows, 0l, all)
}

//! row `i`'s side input for the token command: the table row gathered on device, else row `i` of the pre-step `eval_batch` already ran
def private rdec_batch_ple_row(t : Model; ws : BatchWorkspace; i : int64) {
    g_rdec_one_tok |> resize(1l)
    g_rdec_one_tok[0] = ws.row_tokens[i]
    rdec_ple_side_rows(t, g_rdec_one_tok, 1l, ws, i * t.config.n_layers * t.config.n_embd_per_layer)
}

//! a row's session takes region `r` at `pos` (`rdec_region_rows_to`, a gap failing by name) and owns its recurrent slot
def private rdec_row_bind(t : Model; var s : Session; r, pos : int64; seat : string) {
    rdec_region_rows_to(t, s, r, pos, false, seat)
    if (t.config.recr_mask != 0ul) {
        rdec_dn_row_own(s, t.config, pos)
    }
}

//! row `pos` of every attention layer that keeps its own K/V, and the position's raw indexer keys, brought from the selected region
//! into `s`'s host cache
def private rdec_read_row_kv(t : Model; var s : Session; pos : int64) {
    let c = t.config
    for (l in range64(c.n_layers)) {
        continue if (!layer_owns_kv(t, l))
        rdec_host_rows(s, c, l, pos, pos + 1l, false)
    }
    rdec_qsa_rows_move(t, s, pos, pos + 1l, false)
}

//! whether region `r` already sits among the first `n` of `regs`: two rows or segments of one call on one region
def private rdec_region_repeats(regs : array<int64>; n, r : int64) : bool {
    for (j in range64(n)) {
        return true if (regs[j] == r)
    }
    return false
}

var private @scratch g_rdec_bregs : array<int64>   //! a batched step's region a row, bound before its first group runs
var private @scratch g_rdec_row_ids : array<int64>   //! the token commands' rows' ids where the device gathers their rows and side rows; empty, the host's rows

[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private rdec_batch_rows_at_once(t : Model; ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64; rows_dev : bool) : bool {
    let at_once = rdec_token_n_rows()
    return false if (rows_dev && nrows < 2l * ((nrows + at_once - 1l) / at_once))   // a group of one row steps through the one-row command, which reads the host's row
    g_rdec_bregs |> resize(nrows)
    let ts_prep = prof_ticks()
    for (i in range64(nrows)) {
        var s & = unsafe(*sessions[i])
        let r = rdec_bind_region(t, s)
        if (r < 0l || rdec_region_repeats(g_rdec_bregs, i, r)) {   //! no region, or two rows one region: the row-at-a-time loop resyncs between them
            return false
        }
        rdec_row_bind(t, s, r, ws.positions[i], "batch decode")
        g_rdec_bregs[i] = r
        if (t.config.hyper_conn && has_ple_ngram(t.config) && !s.ple_ring_device) {
            rdec_select_region(r)
            rdec_ngram_ring(unsafe(addr(s.ple_conv_hist[0])), true)
            s.ple_ring_device = true
        }
    }
    prof_add("nrow_prep", ts_prep)
    let groups = (nrows + at_once - 1l) / at_once
    var row0 = 0l
    for (g in range64(groups)) {
        let n = (nrows - row0 + (groups - g) - 1l) / (groups - g)
        if (n == 1l) {
            if (t.config.hyper_conn) {
                rdec_hc_row_pre_step(t, *sessions[row0], ws, row0, false)
            }
            rdec_batch_one_row(t, ws, *sessions[row0], g_rdec_bregs[row0], row0)
        } else {
            rdec_batch_group(t, ws, sessions, row0, n, rows_dev)
        }
        row0 += n
    }
    batch_decode_override_logits_done()
    return true
}

//! the N-row command's per-row planes at `nrows` rows
def private rdec_rows_planes(nrows : int64) {
    g_rdec_poss |> resize(nrows)
    g_rdec_cnts |> resize(nrows)
    g_rdec_regs |> resize(nrows)
    g_rdec_lrows |> resize(nrows)
    g_rdec_picks |> resize(nrows)
}

//! row `i` of the N-row command: at `pos` in region `r`, its key count the position plus one, its logits landing at `lrow` (null: its pick alone)
def private rdec_row_plane(i, pos, r : int64; var lrow : float?) {
    g_rdec_poss[i] = pos
    g_rdec_cnts[i] = pos + 1l
    g_rdec_regs[i] = r
    g_rdec_lrows[i] = lrow
}

//! rows `row0` .. `row0 + nrows` of the step through one N-row command, their regions bound; `rows_dev`: a hyper-connection
//! model's rows gather on the card off their ids, and the workspace holds no row of theirs
def private rdec_batch_group(t : Model; ws : BatchWorkspace; var sessions : array<Session?>; row0, nrows : int64; rows_dev : bool) {
    let c = t.config
    let dim = c.dim
    let ce = g_rdec_cos_elems
    let ts_prep = prof_ticks()
    g_rdec_x_n |> grow_resize(dim * nrows)
    g_rdec_cos_n |> grow_resize(ce * nrows)
    let hc = c.hyper_conn   // the chain's rows are the host's: each session's pre-step leaves its n-gram side row, which rides the side plane
    let emb_gpu = hc ? rows_dev : g_rdec_emb_gpu
    let ple_raw = !hc && rdec_ple_proj_on()
    g_rdec_row_ids |> resize(nrows)
    for (i in range64(nrows)) {
        g_rdec_row_ids[i] = ws.row_tokens[row0 + i]
    }
    if (hc) {
        let ind = ple_in_dim(c)
        let ctx_n = c.ple_ngram_size
        var ctx_rows = 0l   // the rows whose side input goes as ctx words (`Session.ple_step_ctx`): every row's, or none
        g_rdec_ple_rows |> grow_resize(ind * nrows)
        for (i in range64(nrows)) {
            var s & = unsafe(*sessions[row0 + i])
            rdec_hc_row_pre_step(t, s, ws, row0 + i, rows_dev)
            if (s.ple_step_ctx) {
                g_rdec_ple_ctx |> resize(nrows * ctx_n)
                for (k in range64(ctx_n)) {
                    g_rdec_ple_ctx[i * ctx_n + k] = s.ple_ctx_b[k]
                }
                s.ple_step_ctx = false
                ctx_rows++
            } else {
                copy_floats(s.ple_emb, 0l, g_rdec_ple_rows, i * ind, ind)
            }
        }
        if (ctx_rows == nrows) {
            rdec_ngram_ctx(g_rdec_ple_ctx, nrows)
        }
    } elif (!emb_gpu && has_ple(c)) {
        rdec_ple_side_rows(t, g_rdec_row_ids, nrows, ws, row0 * c.n_layers * c.n_embd_per_layer)
    }
    if (!emb_gpu) {   // with the table on the device the command gathers each row, and a per-layer model's side row, off the row's id
        g_rdec_row_ids |> clear()
    }
    rdec_rows_planes(nrows)
    for (i in range64(nrows)) {
        var s & = unsafe(*sessions[row0 + i])
        if (!emb_gpu) {
            copy_floats(ws.scr.x_b, (row0 + i) * dim, g_rdec_x_n, i * dim, dim)
        }
        rdec_rope_rows(t, ws.rope_positions[row0 + i], g_rdec_cos_n, i * ce)
        rdec_row_plane(i, ws.positions[row0 + i], g_rdec_bregs[row0 + i], s.pick_asked ? null : unsafe(addr(s.logits[0])))
    }
    prof_add("nrow_prep", ts_prep)
    let ts_gpu = prof_ticks()
    let tracing = !empty(g_env_gpu.gpu_dec_trace) && rdec_dec_trace_begin()
    with_host_split_rows(t, *sessions[row0]) {
        rdec_token_n(g_rdec_x_n, g_rdec_cos_n, g_rdec_ple_rows, ple_raw, g_rdec_row_ids, g_rdec_poss, g_rdec_cnts, g_rdec_regs, nrows, g_rdec_lrows, g_rdec_picks, @@rdec_host_experts_rows)
    }
    if (tracing) {
        rdec_dec_trace_end()
    }
    g_rdec_lrows |> clear()
    prof_add("nrow_gpu", ts_gpu)
    let ts_land = prof_ticks()
    for (i in range64(nrows)) {
        var s & = unsafe(*sessions[row0 + i])
        rdec_land_pick(s, g_rdec_picks[i])
        let pos = g_rdec_poss[i]
        let r = g_rdec_regs[i]
        rdec_stash_carry(c, s, i, pos + 1l)
        rdec_block_caps_land(s, false, i, 1l, pos)
        if (!s.device_kv) {
            rdec_select_region(r)   //! the readback reads the selected region: this row's, bound above
            rdec_read_row_kv(t, s, pos)
        }
        rdec_rows_hold(s, r, pos + 1l)
        rdec_host_mark(s, !s.device_kv && s.rdec_host_current)   //! the row read back keeps a current host current; a host that was behind stays behind
    }
    prof_add("nrow_land", ts_land)
}

//! row `i` of the step through the one-row command on its bound region `r`
def private rdec_batch_one_row(t : Model; ws : BatchWorkspace; var s : Session; r, i : int64) {
    let c = t.config
    let dim = c.dim
    let pos = ws.positions[i]
    g_rdec_x |> grow_resize(dim)
    g_rdec_cossin |> grow_resize(g_rdec_cos_elems)
    g_rdec_tmp |> grow_resize(c.vocab_size)
    rdec_select_region(r)
    rdec_rope_rows(t, ws.rope_positions[i], g_rdec_cossin, 0l)
    let tok = (g_rdec_emb_gpu && i < long_length(ws.row_tokens)) ? ws.row_tokens[i] : -1l
    if (tok < 0l || rdec_split_step(t.config)) {   // a row the device gathers off its id reads no host row; the split command opens on the host's
        copy_floats(ws.scr.x_b, i * dim, g_rdec_x, 0l, dim)
    }
    if (has_ple(c) && tok < 0l) {   //! a row with its id on the device gathers its side row there
        rdec_batch_ple_row(t, ws, i)
    }
    let picked = rdec_split_step(t.config) ? rdec_token_split_host(t, s, pos, pos + 1l, s.pick_asked, g_rdec_tmp) : rdec_token(g_rdec_x, g_rdec_cossin, g_rdec_ple_rows, tok, pos, pos + 1l, s.pick_asked, g_rdec_tmp)
    rdec_stash_carry(c, s, 0l, pos + 1l)
    rdec_block_caps_land(s, false, 0l, 1l, pos)
    if (!s.device_kv) {
        rdec_read_row_kv(t, s, pos)
    }
    rdec_rows_hold(s, r, pos + 1l)
    rdec_host_mark(s, !s.device_kv && s.rdec_host_current)   //! the row read back keeps a current host current; a host that was behind stays behind
    if (picked >= 0l) {
        rdec_land_pick(s, picked)
    } else {
        copy_floats(g_rdec_tmp, 0l, s.logits, 0l, c.vocab_size)
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-rows-each")]
def private rdec_hc_row_pre_step(t : Model; var s : Session; ws : BatchWorkspace; i : int64; rows_dev : bool) {
    if (!rows_dev) {
        copy_floats(ws.scr.x_b, i * t.config.dim, s.x, 0l, t.config.dim)
    }
    invoke(t.blocks.pre_stack_decode, t, s, ws.row_tokens[i], ws.positions[i])
}

//! a batched step's rows gather on the card off their ids and the workspace holds none of them
def private rdec_hc_rows_unembedded(t : Model; s : Session) : bool
    => t.config.hyper_conn && g_rdec_hc_rows_gather && s.device_kv

//! the rows the engine left to the card's gather, embedded here: this step reads the host's rows after all
def private rdec_rows_embed_late(t : Model; var ws : BatchWorkspace; nrows : int64) {
    embed_text_rows(t, ws.row_tokens, ws.scr.x_b, 0l, nrows)
    ws.scr.embed_gpu_pending = false
}

def private rdec_rows_device_home(sessions : array<Session?>; nrows : int64) : bool {
    for (i in range64(nrows)) {
        return false if (!sessions[i].device_kv)
    }
    return true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-rows-each")]
def private vulkan_resident_batch_decode_go(t : Model; var ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64) : bool {
    if (!has_ple(t.config)) {
        g_rdec_ple_rows |> clear()
    }
    if (dasllama_noisy()) {
        to_log(LOG_INFO, "dasLLAMA: resident batch decode engaged ({nrows} streams)\n")   // nolint:PERF026,PERF028 — noisy-gated diagnostics
    }
    // the N-row command takes a region a row, and a chain with host experts steps one: else the rows step one at a time
    let hc = t.config.hyper_conn
    let unembedded = hc && ws.scr.embed_gpu_pending
    let rows_dev = unembedded && rdec_rows_device_home(sessions, nrows)
    if (unembedded && !rows_dev) {   // a host session in the step: every row opens on the host's
        rdec_rows_embed_late(t, ws, nrows)
    }
    if (nrows > 1l && long_length(g_rdec_regions) >= nrows && rdec_token_n_rows() >= 2l && rdec_batch_rows_at_once(t, ws, sessions, nrows, rows_dev)) {
        return true
    }
    if (rows_dev) {   // the N-row command did not take the step: the one-row command reads the host's row
        rdec_rows_embed_late(t, ws, nrows)
    }
    for (i in range64(nrows)) {
        var s & = unsafe(*sessions[i])
        let r = rdec_bind_region(t, s)
        if (r < 0l) {
            rdec_unland_picks(sessions, i)
            return false   //! the per-row path redoes the whole step or fails by name: rows already stepped here rewrite the same position in place
        }
        rdec_row_bind(t, s, r, ws.positions[i], "row-at-a-time decode")
        if (hc) {
            rdec_hc_row_pre_step(t, s, ws, i, false)
        }
        rdec_batch_one_row(t, ws, s, r, i)
    }
    batch_decode_override_logits_done()
    return true
}

[hot_path, arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]   // per prefill quantum - reached only through the engine's registered probe
def private vulkan_embed_gpu_gate(t : Model; s : Session; npos, start_pos : int64) : bool {
    return (active_prefill_override() == "vulkan" && rdec_takes(t) && !mtp_verify_window_active(s) && (g_resident_prefill_allowed || s.device_kv) && g_rdec_emb_gpu
        && start_pos + npos <= g_rdec_cap && !rdec_hidden_passes(t, s)
        && s.kv_dtype_k == g_rdec_kvdt && s.kv_dtype_v == g_rdec_kvdt
        && s.attn_uniform_end == 0l && empty(s.mrope_pos) && !s.ds_active)
}

//! the decode step leaves the row to the driver: the token command gathers it on the device, or the override embeds it itself (the
//! split command's host row) - a step the override declines is embedded by the engine after all
[unused_argument(s, npos, pos), arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def private vulkan_embed_decode_gate(t : Model; s : Session; npos, pos : int64) : bool => rdec_takes(t) && g_rdec_emb_gpu

//! a batched step leaves its rows to the driver: the token commands gather every row off its id, where no routed layer's split
//! command opens on the host's row; a hyper-connection model's rows where its table is placed and the session is device-home
[hot_path, unused_argument(npos, pos), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private vulkan_embed_batch_gate(t : Model; s : Session; npos, pos : int64) : bool
    => rdec_takes(t) && (rdec_row_gathers() || rdec_hc_rows_unembedded(t, s))

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def private resident_install_loader_seats() {
    set_moe_gpu_slice_window_fn(@@vk_slice_window_provider)
    set_moe_gpu_stream_source_fn(@@vk_stream_source_provider)
}

//! the hold check of a device-home session's step (`register_device_session_check`): the driver holds `t`, else the step fails
//! naming the model and the session - the session's K/V lives only in the region the dropped model's arm carved
[cold_path]
def private rdec_device_session_check(t : Model; s : Session; what : string) {
    return if (moe_gpu_resident_serves(t))
    panic("dasLLAMA: {what} of a device-home session (region {s.rdec_region}) on a {t.arch} model of {t.config.n_layers} layers the whole-model driver does not hold (it holds {g_rdec_model == 0ul ? "no model" : "another model"}) - the session's K/V lives only on the card: re-arm the model (gpu_slot_rearm) before stepping it, or step a host session")
}

[init, arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def resident_driver_register() {
    register_device_session_check(@@rdec_device_session_check)
    register_dn_host_sync(@@rdec_ring_to_host)
    register_embed_gpu_gate(@@vulkan_embed_gpu_gate)
    register_embed_dev_gates("vulkan", default<EmbedGpuGateFn>, @@vulkan_embed_decode_gate)   //! the prefill keeps the installed seat above
    register_session_release_listener(@@rdec_stash_release)
    register_decode_override("vulkan", @@vulkan_resident_decode)
    register_batch_decode_override("vulkan", @@vulkan_resident_batch_decode)
    register_embed_batch_gate("vulkan", @@vulkan_embed_batch_gate, true)
    register_prefill_override("vulkan", @@vulkan_resident_prefill)
    register_prefill_segments_override("vulkan", @@vulkan_resident_prefill_segments)
    register_mtp_seat_owner("vulkan", @@vulkan_mtp_owns)
    register_mtp_seam_override("vulkan", @@vulkan_resident_seam)
    register_mtp_draft_override("vulkan", @@vulkan_resident_draft)
    register_mtp_verify_override("vulkan", @@vulkan_resident_verify)
    register_mtp_tick_streams("vulkan", @@rdec_tick_streams)
    register_mtp_verify_groups_override("vulkan", @@vulkan_resident_verify_groups)
    register_mtp_verify_rows_override("vulkan", @@vulkan_verify_rows_cap)
    register_mtp_cold_override("vulkan", @@rdec_round_cold_why)
    register_mtp_rollback_override("vulkan", @@vulkan_resident_rollback)
    register_ple_gpu_gate(@@vulkan_ple_gate)
    register_ple_gpu_decode_gate(@@vulkan_ple_gate)   //! the one-row token command gathers the row on device too
    register_prefill_override_split_span("vulkan")
    register_gpu_upload_resident(@@moe_gpu_upload_resident)
    register_gpu_home_shared(@@resident_install_loader_seats)
    resident_install_loader_seats()
}

// ===== multi-model GPU slot switch (driver state swap + whole-model drop/re-arm) =====

//! One model's complete per-model tier state for a multi-model host: the resident driver's activation. Save after the model's load (or arm), restore before
//! stepping that model — two models' driver states must never be installed together.
struct GpuModelMarks {
    rdec_active : bool
    rdec_regions : array<RdecRegion>   //! every mirror region's rows and owner, so a model stepped out and back finds its sessions where they were
    rdec_stash : table<int64; RdecStash>   //! the claims saved as the model's regions changed hands
    rdec_cap : int64
    rdec_kvdt : KVDtype
    rdec_emb_gpu : bool
    rdec_hc_rows_gather : bool
    rdec_head_armed : bool   //! the NextN head rides the driver (`gpu_resident_mtp_device_home`)
    rdec_ple_proj : bool   //! the E-series pre-step's projection sits on the device (`forward()` skips its CPU form)
    rdec_model : uint64    //! the armed model's planes (`model_planes_key`), 0 = none
}

//! A fresh no-model GpuModelMarks — the facade's ctor-shaped re-export delegates here
//! (a generated constructor is not callable through a facade typedef).
def gpu_model_marks_init_() : GpuModelMarks => <- GpuModelMarks()

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#gpu-slot-marks")]
def moe_gpu_model_marks_save_(var st : GpuModelMarks) {
    st.rdec_active = g_rdec_active
    delete st.rdec_regions
    st.rdec_regions <- g_rdec_regions
    delete st.rdec_stash
    st.rdec_stash <- g_rdec_stash
    st.rdec_cap = g_rdec_cap
    st.rdec_kvdt = g_rdec_kvdt
    st.rdec_emb_gpu = g_rdec_emb_gpu
    st.rdec_hc_rows_gather = g_rdec_hc_rows_gather
    st.rdec_head_armed = g_rdec_head_armed
    st.rdec_ple_proj = rdec_ple_proj_on()
    st.rdec_model = g_rdec_model
    g_rdec_model = 0ul
    rdec_set_active(false)
    g_rdec_cap = 0l
    g_rdec_emb_gpu = false
    g_rdec_hc_rows_gather = false
    g_rdec_head_armed = false
    rdec_block_caps_forget()
    rdec_ple_proj_set(false)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#gpu-slot-marks")]
def moe_gpu_model_marks_restore_(var st : GpuModelMarks) {
    rdec_set_active(st.rdec_active)
    delete g_rdec_regions
    g_rdec_regions <- st.rdec_regions
    delete g_rdec_stash
    g_rdec_stash <- st.rdec_stash
    g_rdec_cap = st.rdec_cap
    g_rdec_kvdt = st.rdec_kvdt
    g_rdec_emb_gpu = st.rdec_emb_gpu
    g_rdec_hc_rows_gather = st.rdec_hc_rows_gather
    g_rdec_head_armed = st.rdec_head_armed
    rdec_ple_proj_set(st.rdec_ple_proj)
    g_rdec_model = st.rdec_model
    rdec_block_caps_forget()
    st.rdec_model = 0ul
    st.rdec_active = false
    st.rdec_cap = 0l
    st.rdec_emb_gpu = false
    st.rdec_head_armed = false
    st.rdec_ple_proj = false
}

var private g_rdec_model = 0ul   //! the armed model's planes (`model_planes_key`), 0 = none: the overrides serve only that model's calls

//! why the armed driver, serving `t`, cannot promise `t`'s embedding texts its scratch region before the call ("" where it can):
//! the window's own admission (`rdec_segs_scratch_why`'s model half, `rdec_segs_model_fits`, the packed seat) and one region no
//! live device-home session holds
[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-scratch")]
def private rdec_scratch_serves_why(t : Model) : string {
    return "the model keeps state past its rows" if (!session_keeps_rows_only(t.config))
    return "the model's chain takes one session a window" if (!rdec_segs_model_fits(t))
    return "the driver seats no segments back to back" if (!rdec_segs_packed())
    return gpu_free_regions_() == 0l ? "every region holds a live stream" : ""
}

var private g_rdec_scratch_said : table<string>   //! the scratch window's decline reasons, said once per armed model

//! a scratch window declined for `why`, said once per reason per armed model
[cold_path]
def private rdec_scratch_declined(why : string) {
    return if (empty(why) || key_exists(g_rdec_scratch_said, why))
    g_rdec_scratch_said |> insert(why)
    to_log(LOG_INFO, "dasLLAMA: resident embedding texts take a region each, not one shared region: {why} (said once per armed model)\n")
}

//! Whether the armed driver seats `t`'s embedding texts back to back in its scratch region, on device-home sessions; where it
//! serves `t` and does not, the reason is logged once and the texts take host-cached sessions
[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-scratch")]
def moe_gpu_resident_scratch_serves(t : Model) : bool {
    return false if (!moe_gpu_resident_serves(t))
    let why = rdec_scratch_serves_why(t)
    rdec_scratch_declined(why)
    return empty(why)
}

//! the rows one embedding window takes on `t`: where the armed driver serves `t` its texts share a region, so at most the
//! region's context; `EMBED_WINDOW_ROWS` elsewhere
def embed_window_rows_(t : Model) : int64 => moe_gpu_resident_serves(t) ? min(EMBED_WINDOW_ROWS, gpu_device_session_ctx_()) : EMBED_WINDOW_ROWS

//! the K/V codec of `t`'s embedding sessions: the armed driver's mirror codec where it serves `t` (it serves no other codec),
//! `f32` elsewhere
def embed_session_dtype_(t : Model) : KVDtype => moe_gpu_resident_serves(t) ? gpu_device_session_dtype_() : KVDtype.f32

//! the armed driver's answer to a call on a model: it serves the model it armed, it declines - uncounted, to the CPU chain - a
//! model that holds its host planes or any call while it holds no model, and it refuses any other model
enum ResidentClaim {
    serves
    declines
    refuses
}

//! the claim of a call on the model whose planes are `key` and that holds its host planes or not (`host_planes`), the driver
//! armed or not (`active`) for the model whose planes are `armed`
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-shared-device")]
def resident_claim_of(active : bool; armed, key : uint64; host_planes : bool) : ResidentClaim {
    return ResidentClaim.declines if (!active)
    return ResidentClaim.serves if (armed != 0ul && armed == key)
    return host_planes ? ResidentClaim.declines : ResidentClaim.refuses
}

def private rdec_claim(t : Model) : ResidentClaim => resident_claim_of(g_rdec_active, g_rdec_model, model_planes_key(t), !t.planes_trimmed && !t.metal_blob)

//! Whether the armed whole-model driver serves `t` - the model it armed, not another loaded beside it in this context
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-shared-device")]
def moe_gpu_resident_serves(t : Model) : bool => rdec_claim(t) == ResidentClaim.serves

//! the gate a resident call on `t` opens with: true where the driver serves `t`, false where the CPU chain does, and the call
//! failed by name on a model with no host plane the driver does not hold
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-shared-device")]
def private rdec_takes(t : Model) : bool {
    let claim = rdec_claim(t)
    if (claim == ResidentClaim.refuses) {
        rdec_unheld_panic(t)
    }
    return claim == ResidentClaim.serves
}

[cold_path]
def private rdec_unheld_panic(t : Model) {
    panic("dasLLAMA: a call on a {t.arch} model of {t.config.n_layers} layers that holds no weight plane on the host, and the whole-model driver holds another model - re-arm the model (gpu_slot_rearm) before calling it; the CPU does not serve in its place")
}

//! the armed driver's regions no live device-home session holds
def gpu_free_regions_() : int64 {
    return 0l if (!g_rdec_active)
    var n = 0l
    for (reg in g_rdec_regions) {
        n += reg.pinned ? 0l : 1l
    }
    return n
}

//! How many device-home sessions the INSTALLED model serves at once: the armed driver's region count, 0 when the driver is not armed.
def gpu_device_sessions_() : int64 => g_rdec_active ? long_length(g_rdec_regions) : 0l

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-mtp-device-home")]
def gpu_resident_mtp_device_home_(t : Model) : bool {
    return false if (!moe_gpu_resident_serves(t) || (t.config.recr_mask != 0ul && !rdec_rollback_installed()))
    return rdec_token_n_rows() >= 2l if (g_rdec_assist)   // the assistant's draft is its own command and its verify rides the N-row token command
    return false if (rdec_verify_rows() < 2l)
    return true if (g_rdec_head_armed)
    return false if (!rdec_verify_plain())
    rdec_block_caps_sync(t)
    return g_rdec_bcaps_on
}

//! A device-home session of `t` prefills from a position past zero on every model the driver serves
[unused_argument(t)]
def gpu_device_prefill_continues_(t : Model) : bool => true

//! A finished device-home session lets go of its region and answers the claim its rows stay under (0 = none), which dies when another
//! session takes the region. A recurrent session's state stays in the region's slots beside its rows, at the session's position.
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def gpu_device_kv_park_(var s : Session) : int64 {
    let claim = s.rdec_gen
    if (rdec_owns(s, s.rdec_region)) {
        g_rdec_regions[s.rdec_region].pinned = false
        g_rdec_regions[s.rdec_region].dn_pos = empty(s.dn_state_prefix) ? 0l : s.dn_pos
    }
    s.rdec_gen = 0l
    return claim
}

//! Hand the rows `[0, npos)` a kept `claim` holds to the fresh device-home session `s` under a claim of its own; false when the region was
//! taken or holds fewer rows, when `npos` sits under the claim's ring floor, and on a recurrent model unless the region's slots or one of
//! its checkpoint rows stand at `npos` - the checkpoints at or under `npos` stay the new claim's, its prefix being the same tokens
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints"), arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-ring-floor")]
def gpu_device_kv_adopt_(var s : Session; claim, npos : int64) : bool {
    if (!g_rdec_active || claim == 0l) {
        return false
    }
    for (r in range64(long_length(g_rdec_regions))) {
        continue if (g_rdec_regions[r].gen != claim)
        let reg = g_rdec_regions[r]
        let recurrent = !empty(s.dn_state_prefix)
        let snap = recurrent && npos != reg.dn_pos ? rdec_snap_at(reg, npos) : -1
        if (reg.cnt < npos || (recurrent && npos != reg.dn_pos && snap < 0) || (npos > 0l && npos < rdec_ring_floor(reg.hw))) {
            return false
        }
        rdec_claim(s, r, npos)
        g_rdec_regions[r].hw = reg.hw   //! the ring's slots past `npos` still hold the parked claim's rows
        s.kv_ring_floor = max(s.kv_ring_floor, npos > 0l ? rdec_ring_floor(reg.hw) : 0l)
        for (i in range(rdec_dn_snaps())) {
            if (reg.snap_pos[i] <= npos) {
                g_rdec_regions[r].snap_pos[i] = reg.snap_pos[i]
                g_rdec_regions[r].snap_used[i] = reg.snap_used[i]
            }
        }
        rdec_host_mark(s, false)
        s.n_past = npos
        if (recurrent) {   //! the slots take the parked state, or the checkpoint row's, on the device: nothing crosses the bus
            rdec_select_region(r)
            if (snap >= 0) {
                verify(rdec_dn_snap_load(int64(snap)), "dasLLAMA resident adopt: the driver lost a checkpoint row it recorded - engine bug")
                g_rdec_regions[r].snap_used[snap] = ++g_rdec_tick
            }
            s.dn_pos = npos
            rdec_dn_own_all(s, long_length(s.dn_state_prefix), true)
            if (!empty(s.ple_conv_hist)) {   //! the region's n-gram conv ring holds the rows at `npos`: the parked claim's, or the checkpoint row's just loaded
                s.ple_ring_device = true
            }
        }
        return true
    }
    return false
}

//! the checkpoint row of `reg` that holds position `pos`, -1 where none does
def private rdec_snap_at(reg : RdecRegion; pos : int64) : int {
    for (i in range(rdec_dn_snaps())) {
        return i if (pos > 0l && reg.snap_pos[i] == pos)
    }
    return -1
}

//! the row a new checkpoint of `reg` takes: an empty one, else the least recently touched
def private rdec_snap_victim(reg : RdecRegion) : int {
    var slot = 0
    for (i in range(rdec_dn_snaps())) {
        return i if (reg.snap_pos[i] == 0l)
        if (reg.snap_used[i] < reg.snap_used[slot]) {
            slot = i
        }
    }
    return slot
}

//! A device-home recurrent session's state at its position kept in its region beside the rows, for a later adopter of exactly that
//! opening (the least recently touched row gives way); false where the session holds no region, the model keeps no recurrent state
//! or the driver keeps no checkpoints
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def gpu_device_kv_checkpoint_(s : Session) : bool {
    return false if (!g_rdec_active || empty(s.dn_state_prefix) || !rdec_dn_snaps_installed() || s.dn_pos <= 0l)
    let r = s.rdec_region
    return false if (!rdec_owns(s, r))
    var slot = rdec_snap_at(g_rdec_regions[r], s.dn_pos)
    if (slot < 0) {
        slot = rdec_snap_victim(g_rdec_regions[r])
    }
    rdec_select_region(r)
    return false if (!rdec_dn_snap_save(int64(slot)))
    g_rdec_regions[r].snap_pos[slot] = s.dn_pos
    g_rdec_regions[r].snap_used[slot] = ++g_rdec_tick
    return true
}

//! the checkpoint rows a region keeps under the armed plan
def gpu_device_kv_checkpoint_rows_() : int64 => int64(rdec_dn_snaps())

//! The positions the checkpoint rows of the region `claim` names hold (empty where the claim is dead)
def gpu_device_kv_checkpoints_(claim : int64) : array<int64> {
    var out : array<int64>
    for (reg in g_rdec_regions) {
        continue if (claim == 0l || reg.gen != claim)
        for (p in reg.snap_pos) {
            if (p > 0l) {
                out |> push(p)
            }
        }
    }
    return <- out
}

//! The position a parked `claim`'s recurrent state stands at - the one row count its adopter may take; 0 where the claim is dead or the model keeps no recurrent state.
def gpu_device_kv_parked_pos_(claim : int64) : int64 {
    for (reg in g_rdec_regions) {
        return reg.dn_pos if (claim != 0l && reg.gen == claim)
    }
    return 0l
}

//! What the host pool's copies of device-home rows moved since the process started: the rows brought down into its pages
//! and taken back up into a region, and the wall each direction took
struct RdecPoolMoves {
    exports : int64
    rows_down : int64
    down_us : int64
    imports : int64
    rows_up : int64
    up_us : int64
    state_us : int64   //! the states copied off the slots (`gpu_device_kv_snapshot_`)
}

var private g_rdec_pool_moves : RdecPoolMoves

//! The host pool's row traffic so far (`RdecPoolMoves`): a cell's witness and the server log's upload cost
def gpu_device_kv_pool_moves_() : RdecPoolMoves => g_rdec_pool_moves

//! `DASLLAMA_DEVICE_POOL` is not off: a paged scheduler may keep its device-home streams' openings in its prefix cache too -
//! under auto a Metal scheduler whose pool does not fit keeps none (`Scheduler.pooled`)
def gpu_device_kv_pool_armed_() : bool => device_pool_mode() != DevicePoolMode.off

//! a live or parked negative `claim`'s first `npos` rows copied into a region for fresh pinned `session` by the home that keeps
//! its own regions (`DeviceHomeSeat.copy`); false off it - the discrete homes' claims are positive, their sessions unpinned
def gpu_device_kv_copy_(model : Model; var session : Session; claim, npos : int64) : bool
    => claim < 0l && session.kv_pinned && device_home_copy(model, session, claim, npos)

//! a parked negative `claim` given up `first` by the home that keeps its own regions, or back in its order
//! (`DeviceHomeSeat.evict_first`); nothing off it
def gpu_device_kv_evict_first_(claim : int64; first : bool) {
    if (claim < 0l) {
        device_home_evict_first(claim, first)
    }
}

//! parked `claim` given up: the home that keeps its own regions frees its slice (`DeviceHomeSeat.release`); a mirror region
//! is free from its park on
def gpu_device_kv_release_(claim : int64) {
    if (claim < 0l && device_home_seated()) {
        device_home_release(claim)
    }
}

//! the fewest rows a copy or an adoption of a negative `claim` takes on the home that keeps its own regions - its ring's floor
//! (`DeviceHomeSeat.floor`); 0 off it
def gpu_device_kv_floor_(claim : int64) : int64 => claim < 0l && device_home_seated() ? device_home_floor(claim) : 0l

//! the regions the home that keeps its own regions leaves free (`DeviceHomeSeat.unheld`); 0 where no such home is seated
def gpu_device_kv_unheld_() : int64 => device_home_seated() ? device_home_unheld() : 0l

//! The rows `[lo, hi)` the device-home session `s` holds in its region copied down into the paged host session `host`'s pages,
//! which grow to `hi`: the pool's copy of an opening the session's region may lose. False where `s` holds no region with those
//! rows, or the host pages are not the mirror's codec.
let private POOL_HEAD_ROWS_NONE = -1l    //! the head rides no move: off the device, or nothing speculates on it
let private POOL_HEAD_ROWS_SHORT = -2l   //! the region holds fewer head rows than the opening needs: it stays on the card alone

var private g_rdec_pool_head_decline_said = false   //! the latch: the say runs on the first decline alone, each arm resets it

[cold_path]
def private rdec_pool_head_decline_say(n, held : int64) {
    return if (g_rdec_pool_head_decline_said)
    g_rdec_pool_head_decline_said = true
    to_log(LOG_INFO, "dasLLAMA resident pool: the region's {n} rows stay on the card - it holds {held} of the {n - 1l} head rows a pooled copy needs (said once)\n")
}

//! the head rows a pooled opening of `n` tokens carries: every row but the position's own, which the round's seam re-warms
def private pool_head_rows_of(n : int64) : int64 => n - 1l

//! the head rows a pooled opening of `n` tokens carries where the region holds them, else which of the two it lacks
def private rdec_pool_head_rows(t : Model; reg : RdecRegion; n : int64) : int64 {
    return POOL_HEAD_ROWS_NONE if (!rdec_pool_head_on(t))
    return reg.head_cnt >= pool_head_rows_of(n) ? pool_head_rows_of(n) : POOL_HEAD_ROWS_SHORT
}

[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]
def gpu_device_kv_export_(t : Model; claim : int64; var host : Session; lo, hi : int64) : bool {
    return false if (!moe_gpu_resident_serves(t) || host.kv_pool == null || host.kv_pool.kdt != g_rdec_kvdt || host.kv_pool.vdt != g_rdec_kvdt)
    let r = rdec_region_of(claim)
    return false if (r < 0l || g_rdec_regions[r].cnt < hi || hi < rdec_ring_floor(g_rdec_regions[r].hw))   //! a ring keeps no window under `hi` past its floor
    host.kv_ring_floor = max(host.kv_ring_floor, rdec_ring_floor(g_rdec_regions[r].hw))
    let head_hi = rdec_pool_head_rows(t, g_rdec_regions[r], hi)
    if (head_hi == POOL_HEAD_ROWS_SHORT) {
        rdec_pool_head_decline_say(hi, g_rdec_regions[r].head_cnt)
        return false
    }
    let t0 = ref_time_ticks()
    kv_ensure(host, hi)
    rdec_select_region(r)
    rdec_cache_rows(t, host, lo, hi, false, head_hi)
    host.n_past = hi
    g_rdec_pool_moves.exports ++
    g_rdec_pool_moves.rows_down += max(hi - lo, 0l)
    g_rdec_pool_moves.down_us += get_time_nsec(t0) / 1000l
    return true
}

//! the region a live or parked `claim` names, -1 where another session took it
def private rdec_region_of(claim : int64) : int64 {
    for (r in range64(long_length(g_rdec_regions))) {
        return r if (claim != 0l && g_rdec_regions[r].gen == claim)
    }
    return -1l
}

//! The claim a device-home session holds its region under (0 = none): what the pool's moves name it by
def gpu_device_kv_claim_(s : Session) : int64 => rdec_owns(s, s.rdec_region) ? s.rdec_gen : 0l

//! The claims whose regions the next `n` fresh device-home sessions bind - the least recently used regions no live session holds,
//! in that order - and so lose; a region that holds no claim adds none
def gpu_device_kv_victim_claims_(n : int) : array<int64> {
    var free <- [for (r in range64(long_length(g_rdec_regions))); r; where !g_rdec_regions[r].pinned]
    sort(free) <| cmp_by(g_rdec_regions[_].used)
    var out <- [for (r, k in free, count()); g_rdec_regions[r].gen; where k < n && g_rdec_regions[r].gen != 0l]
    delete free
    return <- out
}

//! The recurrent state a parked `claim` keeps at position `at` - the region's slots where its state stands there, else the checkpoint
//! row at `at` - copied into a snapshot shaped as `like` (any session of the model), the region left as it stands; a snapshot at
//! position -1 where the claim is gone or holds no state at `at`
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]
def gpu_device_kv_parked_snapshot_(claim, at : int64; like : Session; var into : DnSnapshot) : DnSnapshot {
    let r = rdec_region_of(claim)
    let slot = r < 0l ? -1 : (at == g_rdec_regions[r].dn_pos ? -2 : rdec_snap_at(g_rdec_regions[r], at))
    if (!g_rdec_active || r < 0l || g_rdec_regions[r].pinned || at <= 0l || slot == -1) {
        delete into
        return <- DnSnapshot(pos = -1l)
    }
    let t0 = ref_time_ticks()
    rdec_select_region(r)
    var snap <- rdec_peek_snapshot(like, slot, into)
    if (snap.pos == 0l) {
        snap.pos = at
        g_rdec_pool_moves.state_us += get_time_nsec(t0) / 1000l
    }
    return <- snap
}

//! the selected region's recurrent state - its live slots (`slot` -1), its slots as a parked claim left them (-2), or checkpoint
//! row `slot` - into the snapshot `into` (moved in; a dropped one's arrays keep their room) shaped as `like`, position 0 (the caller
//! names it); position -1 where the driver holds none
def private rdec_peek_snapshot(like : Session; slot : int; var into : DnSnapshot) : DnSnapshot {
    var snap <- into
    snap.pos = 0l
    snap.ple_hist |> clear()
    snap.ple_prev |> clear()
    snap.mtp_h |> clear()
    snap.state |> reserve(dn_state_len(like))
    snap.state |> resize_no_init(dn_state_len(like))   //! every float is the peek's
    snap.conv |> reserve(dn_conv_len(like))
    snap.conv |> resize_no_init(dn_conv_len(like))
    rdec_snapshot_dsts(like, snap)
    var held = rdec_dn_peek(int64(slot), g_rdec_pool_dsts)
    g_rdec_pool_dsts |> clear()
    if (held && !empty(like.ple_conv_hist)) {
        snap.ple_hist |> reserve(long_length(like.ple_conv_hist))
        snap.ple_hist |> resize_no_init(long_length(like.ple_conv_hist))
        held = rdec_dn_snap_ring(int64(slot), unsafe(addr(snap.ple_hist[0])))
    }
    if (!held) {
        delete snap
        return <- DnSnapshot(pos = -1l)
    }
    return <- snap
}

var private @scratch g_rdec_pool_spans : array<RdecKvSpan>
var private @scratch g_rdec_pool_dsts : array<RdecDnDst>

//! `g_rdec_pool_dsts` = one row a recurrent layer of `like`, naming that layer's floats in `snap`'s arrays
def private rdec_snapshot_dsts(like : Session; var snap : DnSnapshot) {
    g_rdec_pool_dsts |> clear()
    for (l in range64(long_length(like.dn_state_prefix))) {
        continue if (like.dn_state_prefix[l] < 0l)
        unsafe {
            g_rdec_pool_dsts |> push(RdecDnDst(l = l, stp = addr(snap.state[like.dn_state_prefix[l]]), histp = addr(snap.conv[like.dn_conv_prefix[l]])))
        }
    }
}

//! positions [lo, hi) of every K/V-owning layer, and the NextN head's [lo, head_hi) where `head_hi` > `lo`, between `host`'s
//! cache and the selected region in one batch (`rdec_kv_spans_move`); a shared-KV layer's rows move once, through its donor
def private rdec_cache_rows(t : Model; var host : Session; lo, hi : int64; up : bool; head_hi : int64 = POOL_HEAD_ROWS_NONE) {
    let c = t.config
    if (up) {
        rdec_qsa_up_check(t, host, hi)
    }
    g_rdec_pool_spans |> clear()
    for (l in range64(c.n_layers)) {
        continue if (!layer_owns_kv(t, l))
        rdec_pool_queue(host, c, l, lo, hi)
    }
    if (head_hi > lo) {
        rdec_pool_queue(host, c, c.n_layers, lo, head_hi)
    }
    rdec_kv_spans_move(up)
    rdec_qsa_rows_move(t, host, lo, hi, up)
}

let private RDEC_QSA_MOVE_ROWS = 4096l   //! the positions a batch of the indexer rows' move holds in its scratch
var private @scratch g_rdec_qsa_keys : array<uint16>

//! page rows [j0, j1) of the pool's indexer plane - a position after a position, a key a slot - between `page` and the batch's
//! scratch `keys`, which holds positions [p0, p0 + n) a slot after a slot
def private rdec_qsa_page_rows(var page : uint8?; var keys : uint16?; j0, j1, p0, n, slots, hs : int64; to_page : bool) {
    for (j in range64(j0, j1)) {
        for (slot in range64(slots)) {
            unsafe {
                var at_page = reinterpret<void?>(page + ((j - j0) * slots + slot) * hs * 2l)
                var at_keys = reinterpret<void?>(keys + (slot * n + j - p0) * hs)
                if (to_page) {
                    memcpy(at_page, at_keys, hs * 2l)
                } else {
                    memcpy(at_keys, at_page, hs * 2l)
                }
            }
        }
    }
}

//! whether the indexer rows ride the moves: the armed driver holds indexer planes and the carry's seam is on
def private rdec_qsa_carried() : bool => g_rdec_qsa_on && g_rdec_qsa_carry_probe

//! A session about to bring rows [0, hi) up from `host` holds indexer rows of its own to that position - a flat session's own
//! rows, or pages whose every writer kept indexer keys - else it is refused by name before a row moves: the region's rows there
//! are another session's
def private rdec_qsa_up_check(t : Model; host : Session; hi : int64) {
    return if (!rdec_qsa_carried() || hi <= 0l)
    let held = host.kv_pool != null ? host.kv_pool.qsa_plane && !host.kv_pool.qsa_keyless : qsa_host_rows_hold(host, hi)
    if (!held) {
        panic("dasLLAMA resident driver: a session at position {hi} brings no indexer rows of its own to the region it takes - past {qsa_dense_rows(t.config)} positions its attention would pick from another session's keys")
    }
}

//! the raw indexer keys of positions [lo, hi) between `host` and the selected region, where the armed driver holds indexer planes:
//! a flat session's own rows, or a paged one's plane of its pool. A down-move that brings no keys - a home with no indexer
//! planes, the carry's seam off, a seat that moved none - marks a paged host's pool keyless
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa"), arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]
def private rdec_qsa_rows_move(t : Model; var host : Session; lo, hi : int64; up : bool) {
    return if (hi <= lo)
    let c = t.config
    let paged = host.kv_pool != null
    return if (paged ? !host.kv_pool.qsa_plane : (c.indexer_ratio == 0l || empty(host.qsa_raw)))   // a host that keeps no indexer rows
    if (!rdec_qsa_carried()) {
        if (!up && paged) {
            host.kv_pool.qsa_keyless = true
        }
        return
    }
    let hs = c.indexer_head_size
    let slots = qsa_slot_count(c)
    var p0 = lo
    while (p0 < hi) {
        let n = min(RDEC_QSA_MOVE_ROWS, hi - p0)
        g_rdec_qsa_keys |> reserve_resize(slots * n * hs)
        var keys = unsafe(addr(g_rdec_qsa_keys[0]))
        if (up) {
            rdec_qsa_host_rows(t, host, p0, p0 + n, keys, false)
        }
        let moved = rdec_qsa_rows(p0, n, keys, up)
        if (!up && moved) {
            rdec_qsa_host_rows(t, host, p0, p0 + n, keys, true)
        } elif (!up && paged) {
            host.kv_pool.qsa_keyless = true
        }
        p0 += n
    }
}

//! positions [p0, p1) of `host`'s raw indexer keys into the scratch `keys` (a slot after a slot), or out of it under `land`
def private rdec_qsa_host_rows(t : Model; var host : Session; p0, p1 : int64; var keys : uint16?; land : bool) {
    let c = t.config
    if (host.kv_pool == null) {
        if (land) {
            qsa_host_rows_in(t, host, p0, p1, keys)
        } else {
            qsa_host_rows_out(c, host, p0, p1, keys)
        }
        return
    }
    var pool & = unsafe(*host.kv_pool)
    let pr = pool.page_rows
    let qb = kv_pool_qsa_blob(pool)
    let kb = pool.krow_bytes[qb]
    g_rdec_runs |> resize((p1 - p0 + pr - 1l) / pr + 1l)
    let nruns = kv_runs(host, p0, p1, g_rdec_runs)
    for (i in range64(nruns)) {
        let run = g_rdec_runs[i]
        var page = unsafe(addr(pool.kblobs[qb][run.row0 * kb]))
        rdec_qsa_page_rows(page, keys, run.j0, run.j1, p0, p1 - p0, qsa_slot_count(c), c.indexer_head_size, land)
    }
}

//! layer `l`'s host runs over [lo, hi) queued on the pool batch
def private rdec_pool_queue(var host : Session; c : Config; l, lo, hi : int64) {
    rdec_host_runs(host, c, l, lo, hi) $(row0, nrows : int64; var kp, vp : uint8?) {
        g_rdec_pool_spans |> push(RdecKvSpan(l = l, row0 = row0, nrows = nrows, kp = kp, vp = vp))
    }
}

//! the NextN head's rows ride the pool's moves: the head on the armed driver, with speculation on to warm and read them
def private rdec_pool_head_on(t : Model) : bool => g_rdec_head_armed && t.config.n_layer_nextn > 0l && get_mtp_spec()


//! the spans queued in `g_rdec_pool_spans` moved up (`up`) or down in
//! one batch where the driver stages one (`rdec_kv_xfer`), else a span
//! at a time
def private rdec_kv_spans_move(up : bool) {
    if (!rdec_kv_xfer(g_rdec_pool_spans, up)) {
        for (sp in g_rdec_pool_spans) {
            rdec_host_span(sp.l, sp.row0, sp.nrows, sp.kp, sp.vp, up)
        }
    }
    g_rdec_pool_spans |> clear()
}

//! The recurrent state a live device-home session `s` held at `at` - its slots where it stands there, else its stop's checkpoint row
//! - copied off with the region left as it stands; a session the driver does not hold flushes (`dn_snapshot_take`); position -1 where
//! neither holds `at`
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]
def gpu_device_kv_snapshot_(var s : Session; at : int64; var into : DnSnapshot) : DnSnapshot {
    let t0 = ref_time_ticks()
    let owned = g_rdec_active && s.device_kv && rdec_owns(s, s.rdec_region)
    let slot = !owned || at == s.dn_pos ? -1 : rdec_snap_at(g_rdec_regions[s.rdec_region], at)
    let held = owned && (at == s.dn_pos || slot >= 0)
    if (held) {
        rdec_select_region(s.rdec_region)
    } else {
        delete into
    }
    var snap <- held ? rdec_peek_snapshot(s, slot, into) : DnSnapshot(pos = -1l)
    if (snap.pos < 0l) {
        delete snap
        return <- at == s.dn_pos && !dn_hostless(s) ? dn_snapshot_take(s) : DnSnapshot(pos = -1l)
    }
    snap.ple_prev := s.ple_prev
    snap.pos = at
    if (s.mtp_h_pos1 == at && at > 0l) {
        snap.mtp_h := s.mtp_h
    }
    g_rdec_pool_moves.state_us += get_time_nsec(t0) / 1000l
    return <- snap
}

//! The first `npos` rows of the paged host session `host` taken up into a region for the fresh device-home session `s`, under a
//! claim of its own - a pool's opening a later request continues from; a recurrent state follows through `gpu_device_dn_import_`.
//! False where no region is free or the pages are not the mirror's codec.
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]
def gpu_device_kv_import_(t : Model; var s : Session; var host : Session; npos : int64) : bool {
    return false if (!moe_gpu_resident_serves(t) || !s.device_kv || s.rdec_gen != 0l || npos <= 0l || npos > g_rdec_cap || host.kv_pool == null
        || host.kv_pool.kdt != g_rdec_kvdt || host.kv_pool.vdt != g_rdec_kvdt || long_length(host.block_table) * host.kv_pool.page_rows < npos
        || npos < host.kv_ring_floor)
    let t0 = ref_time_ticks()
    let r = rdec_bind_region(t, s)
    return false if (r < 0l)
    let head = rdec_pool_head_on(t)
    rdec_cache_rows(t, host, 0l, npos, true, head ? pool_head_rows_of(npos) : POOL_HEAD_ROWS_NONE)
    rdec_claim(s, r, npos)
    s.kv_ring_floor = host.kv_ring_floor
    if (head) {
        g_rdec_regions[r].head_cnt = pool_head_rows_of(npos)
        g_rdec_regions[r].head_host = pool_head_rows_of(npos)
    }
    rdec_host_mark(s, false)
    s.n_past = npos
    g_rdec_pool_moves.imports ++
    g_rdec_pool_moves.rows_up += npos
    g_rdec_pool_moves.up_us += get_time_nsec(t0) / 1000l
    return true
}

//! `snap`'s recurrent state into the slots of the region `gpu_device_kv_import_` bound for `s`, rebound to its keys; a no-op
//! where `s` keeps host arrays
[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def gpu_device_dn_import_(var s : Session; var snap : DnSnapshot) {
    return if (!dn_hostless(s))
    rdec_select_region(s.rdec_region)
    rdec_snapshot_dsts(s, snap)
    for (d in g_rdec_pool_dsts) {
        rdec_dn_own(d.l, d.stp, d.histp)
    }
    g_rdec_pool_dsts |> clear()
    rdec_dn_own_all(s, long_length(s.dn_state_prefix), true)
}

//! The positions one device-home session holds: the armed driver's per-region context.
def gpu_device_session_ctx_() : int64 => g_rdec_cap

//! `eval_unserved_why`'s answer, from the seats' own rungs
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-pass-hydrate")]
def eval_unserved_why_(t : Model; s : Session; npos : int64; non_causal : bool) : string {
    return "" if (rdec_claim(t) != ResidentClaim.serves)
    let gate = npos == 1l && !non_causal ? rdec_step_gate(t, s, s.n_past) : rdec_prefill_gate(t, s, npos, s.n_past)
    return rdec_gate_text(gate) if (gate.passes)
    return non_causal ? rdec_pass_text(RdecPass.span, 0l, 0l) : ""
}

//! The rows the device prefills in one window: a host that prefills a device-home session in chunks makes them at least this long.
def gpu_device_prefill_window_() : int64 => pf_window_rows()

//! The rows past its window a device-home prefill call may carry as a tail that rides the window's layers
//! (DASLLAMA_GPU_PF_RIDE): a remainder under the rows a streamed layer keeps on the device; 0 = none, the remainder is a call
//! of its own
def gpu_device_prefill_ride_() : int64 {
    return 0l if (g_env_gpu.gpu_pf_ride == 0l || !g_rdec_active)
    let device_rows = g_env_gpu.gpu_pf_device_rows > 0l ? g_env_gpu.gpu_pf_device_rows : min(RDEC_SWEEP_ROWS, pf_window_rows())
    return g_env_gpu.gpu_pf_device_rows < 0l ? 0l : device_rows - 1l
}

//! The K/V codec a device-home session carries: the armed driver's mirror codec.
def gpu_device_session_dtype_() : KVDtype => g_rdec_kvdt

//! Is the resident whole-stack decode driver active for the INSTALLED model? (The arm-outcome
//! discriminator status surfaces read: resident beats rails beats cpu.)
def moe_gpu_resident_active() : bool => g_rdec_active

var private g_rdec_prefills = 0l

//! How many prompts the resident window chain has prefilled in this process (a test's served witness)
def gpu_resident_prefills_() : int64 => g_rdec_prefills

//! Capture the INSTALLED model's tier state into `st` (see ``moe_gpu_model_marks_save_``) and
//! classify what it had: "gpu:resident" | "cpu". The load-time half of a
//! multi-model host's slot bookkeeping.
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#gpu-slot-marks")]
def gpu_slot_capture_(var st : GpuModelMarks) : string {
    let was_resident = g_rdec_active
    moe_gpu_model_marks_save_(st)
    return was_resident ? "gpu:resident" : "cpu"
}

//! a re-arm's tier arm: the want recorded, then the backend's hooks installed for it
def gpu_tier_arm_at(want : GpuTierWant) {
    set_gpu_tier_want_(want)
    moe_gpu_tier_arm_()
}

//! Re-arm the INSTALLED model onto the GPU tier (marks already restored): want, arm, resident
//! upload — through the bake-slice path when `t` is a mapped vulkan-flavor image (a live
//! re-gather on a planes-trimmed image panics). Returns "gpu:resident" | "cpu".
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#gpu-slot-marks")]
def gpu_slot_rearm_(want : GpuTierWant; t : Model) : string {
    gpu_tier_arm_at(want)
    if (!empty(t.vkplan)) {
        vulkan_bake_slice_begin()
        moe_gpu_upload_resident(t)
        vulkan_bake_slice_end(t)
    } else {
        moe_gpu_upload_resident(t)
    }
    return g_rdec_active ? "gpu:resident" : "cpu"
}

//! Hydrate `s`'s host KV from the device mirror when `s` owns live mirror rows (no-op
//! otherwise). Call over every live session of the outgoing model before ``moe_gpu_drop_model_``
//! — the drop destroys the mirror, and an unhydrated owner's rows exist nowhere else.
def moe_gpu_hydrate_session_(t : Model; var s : Session) {
    // codec gate mirrors the overrides: hydration byte-copies mirror rows, so a codec-mismatched
    // session must never receive them (the gen match alone is ambiguous at generation 0)
    return if (!moe_gpu_resident_serves(t) || s.kv_dtype_k != g_rdec_kvdt || s.kv_dtype_v != g_rdec_kvdt)
    if (rdec_has_device_only_rows(s)) {
        rdec_hydrate_host(t, s)
    } elif (!rdec_owns(s, s.rdec_region)) {
        rdec_unstash(t, s)   //! a lost claim's saved rows, before the drop clears the stash
    }
}

//! Drop the INSTALLED model's whole GPU state (every model-owned device object + the routing
//! marks); a trimmed model serves nothing until its re-arm, and re-arm = the same three calls a load
//! runs. Caller guarantees quiescence: no step in flight, sessions hydrated first.
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#gpu-slot-marks")]
def moe_gpu_drop_model_() {
    if (!moe_gpu_tier_installed()) {
        return
    }
    rdec_trace_write()
    expert_heat_write()
    vk_image_source_clear()   //! the lane, its stream sources and its heat profile are the dropped model's: the next load names its own
    delete g_vk_measure_asks
    g_vk_stream_sources |> clear()
    set_moe_gpu_stream_ring(false)
    set_moe_gpu_stream_sweep(false)
    g_rdec_trace_header_written = false
    g_rdec_trace_header = (layers = 0, experts = 0, k = 0)
    g_rdec_experts_host = false
    g_rdec_host_layers = 0l
    g_rdec_mirror_slabs = 0l
    g_rdec_assist = false
    g_rdec_mirror_bytes = 0l
    g_rdec_ring_slack = 0l
    rdec_set_host_experts(false)
    moe_gpu_dn_invalidate()
    rdec_set_active(false)
    g_rdec_model = 0ul
    reset_gpu_cpu_passes()
    g_rdec_draft_pick = -1l
    g_rdec_verify_picks |> clear()
    g_rdec_regions |> clear()
    g_rdec_stash |> clear()
    g_rdec_cap = 0l
    g_rdec_emb_gpu = false
    g_rdec_hc_rows_gather = false
    g_rdec_head_armed = false
    rdec_block_caps_forget()
    rdec_ple_proj_set(false)
    g_rdec_hot |> clear()
    g_rdec_hot_slots = 0l
    rdec_ring_split_forget()
    g_rdec_ring_pend = RdecRingPend()
    delete g_rdec_seed
    g_rdec_seed_noted = false
    g_rdec_trace_cmd = 0l
    g_rdec_pf_trace_n = 0l
    // resident_upload selected the "vulkan" overrides; deselect so a later re-arm's resident_upload
    // passes its no-active-override gate (the warm re-arm decline), and no call reads dead state
    if (active_prefill_override() == "vulkan") {
        select_prefill_override("")
    }
    if (active_decode_override() == "vulkan") {
        select_decode_override("")
    }
    moe_gpu_drop_model_state()
    set_moe_gpu_stream_need(0l)
}

//! The upload rail's first step: a model whose resident driver is still armed on the tier is dropped before this load uploads.
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#gpu-slot-marks")]
def moe_gpu_drop_installed_before_load(n_layers : int64) {
    if (!moe_gpu_tier_installed() || !g_rdec_active) {
        return
    }
    to_log(LOG_INFO, "dasLLAMA: the GPU tier still holds a model - dropping its device state before loading this one ({n_layers} layers)\n")
    moe_gpu_drop_model_()
}

// Arm the whole-model driver over the PREPARED planes: called at the end of every load rail, so a
// discrete home serves the model however it arrived, or the load fails naming why.
def moe_gpu_upload_resident(t : Model) {
    moe_gpu_upload_lane(t, "")
}

//! `moe_gpu_upload_resident` of a model mapped off the lane at path `lane`, the name a trimmed lane's refusal carries
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#gpu-slot-marks")]
def moe_gpu_upload_lane(t : Model; lane : string) {
    moe_gpu_stream_cache_layer(t.config.n_expert, 0l)   //! every streamed stack of this walk holds the model's experts whole; the driver's arm sets its own quotas
    moe_gpu_drop_installed_before_load(t.config.n_layers)
    vk_image_source_recall(t.image_map)   //! the drop forgot the walk's lane file, and a re-arm never named one: the file this image was loaded from
    reset_gpu_cpu_passes()
    set_moe_gpu_stream_need(0l)   // THIS model's: a load that carves nothing leaves nothing behind
    if (!gpu_resident_requested()) {
        if (t.planes_trimmed && t.image_map != null) {
            trimmed_lane_unarmed_panic(lane, "nothing asked for the tier")
        }
        let state_why = undriven_recurrent_state_decline(t, get_metal_mode() != MetalMode.off)
        if (!empty(state_why)) {
            panic("dasLLAMA: {state_why}; the load fails")
        }
        return   //! no GPU home asked for: the CPU home serves
    }
    if (!t.planes_trimmed) {
        cpu_image_arm_refused(lane)
    }
    if (!moe_gpu_tier_installed()) {
        rdec_load_refused(lane, "the tier never installed - no GPU backend registered, or its device probe failed (the load log says which)")
    }
    if (!moe_gpu_resident_installed()) {
        rdec_load_refused(lane, "the tier installed no resident-driver seams")
    }
    if (t.config.n_expert > 0l && !rdec_moe_installed()) {
        rdec_load_refused(lane, "routed experts ({t.config.n_expert}) - the tier installed no MoE seats for the whole-model driver")
    }
    let rkdt = resident_mirror_dtype_of(t, true)
    var seq_cap = 0l
    set_moe_gpu_stream_ring(false)
    set_moe_gpu_stream_sweep(false)
    let carved = resident_window_pick(t, rkdt, seq_cap)
    let plan = carved.plan
    if (!plan.fits) {
        g_rdec_decline_reason = empty(plan.reason) ? "the residency plan does not fit" : plan.reason
        g_rdec_memory_decline = plan.memory
        rdec_load_refused(lane, g_rdec_decline_reason)
    }
    let pool_why = pool_prompt_refusal(moe_gpu_pool_prompt_window(), plan.host_layers, plan.hot_slots, gpu_want_pf_stream(),
        gpu_want_pf_stream_pin(), g_vk_image_path, moe_gpu_backend_name())
    if (!empty(pool_why)) {
        rdec_load_refused(lane, pool_why)
    }
    if (carved.ring && plan.host_layers > 0l) {
        set_moe_gpu_stream_ring(true, moe_gpu_ring_experts(t.config.n_expert))   //! before the first upload: the tier carves the slot at its lazy init
    }
    var armed = false
    with_put_back($ {
        slice_kept_pair_drop()
    }) {
        if (g_vk_bake == VkBakeMode.slice && map_jobs_on()) {
            with_wait_group() $(wg) {
                g_slice_ahead_wg = wg
                with_put_back($ {
                    g_slice_ahead_wg |> join
                    g_slice_ahead_wg = null
                    g_slice_ahead_asked_end = 0l
                }) {
                    armed = resident_upload(t, seq_cap, rkdt, plan)
                }
            }
        } else {
            armed = resident_upload(t, seq_cap, rkdt, plan)
        }
    }
    if (!armed) {
        rdec_load_refused(lane, g_rdec_decline_reason)
    }
    g_rdec_model = model_planes_key(t)
}

//! the load of a model holding the CPU home's planar planes with a GPU home asked: it fails by name, the card left bare - a
//! GPU home is built from its own lane or its gguf, never from another home's planes
[cold_path]
def private cpu_image_arm_refused(lane : string) {
    moe_gpu_drop_model_()
    vulkan_bake_disarm()
    let what = empty(lane) ? "the model" : "'{lane}'"
    panic(own_home_refusal("dasLLAMA: {what}", moe_gpu_home_word(), "CPU"))
}

//! the load of a model a GPU home was asked for and the whole-model driver does not serve: it fails naming `why`, the card
//! left holding nothing of it - no part of the model is served on the CPU in the home's place
[cold_path]
def private rdec_load_refused(lane, why : string) {
    moe_gpu_drop_model_()   //! a refused upload's half-placed regions and mirrors go before the panic: a caller's next arm sees a bare card
    if (!empty(lane)) {
        trimmed_lane_unarmed_panic(lane, why)
    }
    vulkan_bake_disarm()
    panic("dasLLAMA: the {moe_gpu_backend_name()} home was asked for and its whole-model driver does not serve this model ({empty(why) ? "the driver declined it" : why}) - the load fails; the CPU does not serve a model in a GPU home's place")
}
