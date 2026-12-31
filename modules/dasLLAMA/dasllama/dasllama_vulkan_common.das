options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_vulkan_common shared public
options _cyclomatic_complexity = 0   // the init/teardown state walks are the domain shape
options _function_length = 0   // same

require dasllama/dasllama_lint public
require vulkan
require vulkan/vulkan_boost
require spirv/spirv_dis
require spirv/spirv_grammar   // SpvOp, SpvDecoration: the decoration the codec pin looks for
require dasllama/dasllama_math
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_kv_dtype   // KVDtype and its unit arithmetic: the mirror's codec
require dasllama/dasllama_gpu_math   // kv_ring_row: a mirror position's row
require dasllama/dasllama_gpu_rail public   // the tower rail's roles and profile roles; `VtRail` below is this home's rail
require dasllama/dasllama_gpu_kernels_discrete public   // the deltanet smalls layout and dispatch grids both discrete homes read
require dasllama/dasllama_gpu_stream_cache public   // the expert cache both discrete homes keep: the stream stacks, the ring, the readers, par_memcpy
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_kernel_sources
require dasllama/dasllama_gpu_knee   // the short window's split rule and knee, shared with the Metal home
require dasllama/dasllama_env
require dasllama/dasllama_config
require dasllama/dasllama_lever   // with_put_back: the wave seat's pin handed back however its block leaves
require math
require strings
require daslib/strings_boost
require daslib/strings_convert   // try_to_int64, try_to_uint: the kernel driver's counter files
require daslib/fio
require daslib/jobque_boost
require daslib/enum_trait
require daslib/algorithm
require daslib/rtti   // this_context: the context that made `g_gpu` is the one its teardown runs in

// The Vulkan backend's shared infrastructure: device state (GpuState/g_gpu), buffer/descriptor
// makers, upload + stacks + host-import, the weight arena, command/submit plumbing, the
// hazard-mask rail + derived-dispatch registry, the GPU profiler, and the shared fill-meta
// family. The single-op seams live in dasllama_vulkan_seams (on the class-kernel rail — this
// module cannot require the classes module). Module-level state is deliberately non-private —
// an internal driver family (dasllama_metal_common's precedent); the drivers
// (dasllama_vulkan_decode / dasllama_vulkan_prefill) assign it.
//
// Submission model (v2): every stack carries its own descriptor set + host meta/xq/xs/y buffers,
// so descriptors are written ONCE at upload and command buffers are PRE-RECORDED (per stack, plus
// one per gate+up pair — the fused form the engine dispatches). Per token a dispatch is: refresh
// the mapped meta/activation contents, resubmit the recorded buffer, wait on the ONE reusable
// fence, memcpy y back. No per-dispatch allocation, recording, descriptor writes, or queue drain.

// ===== device state (process-lifetime; never finalized by design) =====

let WEIGHT_CAP = 4_200_000_000l    // fallback ceiling when the heap cannot be queried, and the
                                           // value the DASLLAMA_GPU_VRAM_MB=0 misreporting-driver hatch
                                           // pins; a queried heap derives the cap from its SIZE instead
let DESKTOP_RESERVE = 2_147_483_648l   // raw-heap leave-behind for the desktop — the demotion-cliff
                                           // term (measured on 8GB: 6000MB healthy, 6803 demoted)
let VRAM_RESERVE = 805_306_368l    // headroom below the queried heap budget when it clamps
                                           // the cap down: the tier's own scratch (~210MB batch
                                           // planes) + eviction slack
let STAGING_BYTES = 67_108_864l   //! one upload chunk: the pinned staging buffer's cost to the device bring-up grows with its size and a chunk past this one buys no upload rate
let XQ_BYTES = 1_048_576l          // per-stack activation quants capacity
let XS_BYTES = 262_144l            // ... their scales
let Y_BYTES = 1_048_576l           // per-stack output capacity
let META_BYTES = 4_096l            // params + region table
let MAX_STACKS = 384               // stack-table capacity (and the ffn-cmd key radix). Dense/
                                           // shexp/qkv rails add ~250 small stacks on top of
                                           // experts+cls; starving a LATER walk section costs
let DESC_POOL_CHUNK = 256          // sets per descriptor-pool chunk — grows by one chunk on
                                           // exhaustion; NVIDIA ignores pool caps,
                                           // MoltenVK/Intel enforce — a fixed 224-set pool silently cut 6 DN layers (-14% tg)
let WG_X = 64u                     // kernel workgroup width (spec-const axis 0 can retune it)
let BATCH_XS_BYTES = 8_388_608l    // the gathered activations' scale plane (the quants' cap is the chain's `BATCH_XQ_BYTES`)
let BATCH_META_BYTES = 262_144l    // per-stack batch params + regions + workgroup map
let BATCH_TILE = 32l               // kernel tile edge (rows and cols)

//! The prefill GEMM's cooperative-matrix mode (GpuState.coopmat_mode): the sdot4 batch tile, the f16 or
//! int8 coopmat tiles, the mul_mm L-tile (the KHR arm), or the cm2 decode-in-load tiles.
let COOPMAT_SDOT4 = 0
let COOPMAT_F16 = 1
let COOPMAT_INT8 = 2
let COOPMAT_MM = 3
let COOPMAT_CM2 = 4

// the Q8_0 batch kernel's tile edge — 128 for the mul_mm L-tile kernel (modes mm and cm2), 32 otherwise.
// Meta builders MUST use the same edge the bound kernel derives (wtiles = ceil(d / edge)).
def q8_batch_tile : int64 => g_gpu.coopmat_mode >= COOPMAT_MM ? 128l : BATCH_TILE

let MM_SMALL_CNT = 192l   // measured crossover (qwen3-4B pp: sdot4 +42% at 128, L +2.5% at 192)

// mode-3 small-batch tier: 32 = sdot4 (default — beats BOTH coopmat tiles below the crossover:
// pp64 887 sdot4 / 677 M / 426 L), 64 = the coopmat M tile (the experiment arm), 128 = always-L
var g_mm_small = -1l

def mm_small_tile : int64 {
    if (g_mm_small < 0l) {
        let e = g_env_vulkan.mm_small
        g_mm_small = e == "64" ? 64l : (e == "128" ? 128l : BATCH_TILE)   // else fails closed to sdot4
    }
    return g_mm_small
}

// the small-d cutoff (DASLLAMA_MM_SMALLD). k/v (d = kv_dim) gets only 32 wgs for 36 SMs at
// d 1024 / cnt 512 — but widening that grid MEASURES WORSE, so k/v is limited by the L-tile's
// arithmetic efficiency, not parallelism: pp512 L128 4297 > M64 4101 > sdot4-32 3906.
def mm_small_d : int64 => g_env_vulkan.mm_smalld

// per-dispatch tile router (the l/m ladder, resolved by measurement): in mm mode a
// small-cnt or small-d dispatch drops to the small tier — the L tile starves the grid and pads
// its B panel there. Pure in (d, cnt, mode), so pipe pick and meta fill can never disagree.
def q8_batch_tile_for(d, cnt : int64) : int64 {
    if (g_gpu.coopmat_mode < COOPMAT_MM) {
        return q8_batch_tile()
    }
    return d <= mm_small_d() || cnt < MM_SMALL_CNT ? mm_small_tile() : 128l
}

// aligned-L eligibility: every tile interior (d and cnt both 128-multiples) — the guard-free
// pipeline. Pure in (d, cnt, mode) like the tile router, so pipe pick and meta fill agree.
def q8_batch_aligned(d, cnt : int64) : bool
    => d % 128l == 0l && cnt % 128l == 0l && q8_batch_tile_for(d, cnt) == 128l

// cm2 prefill tile/split instruments (A/B levers; 0 = the occupancy heuristic)
var g_cm2_splitk = -1l   //! a test's pin of the split-k lever over the environment's; -1 reads the environment

def cm2_tile_env : int64 => g_env_vulkan.cm2_tile

def cm2_splitk_env : int64 => g_cm2_splitk >= 0l ? g_cm2_splitk : g_env_vulkan.cm2_splitk


[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#khr-mm-kq-tile")]
def khr_kq_tile_on : bool => g_gpu.has_coopmat && g_gpu.subgroup_size == 32l

let KHR_ROW_PAD = 64l   //! the elements a half-float feed row carries past its width on the KHR arm

//! the h128 coopmat attention twin: its 128 threads own four 16x16 fragments as four 32-lane subgroups, so a wave64 device
//! the tier cannot pin at 32 (two owners in one subgroup, the fragment ops divergent) takes the generic chunked tile
def h128_twin_on : bool => khr_kq_tile_on() && vk_fa_on()

//! the cm2 flash tiles serve where the device was created in cm2 mode AND the mode still reads cm2 - a test that forces the mode in-process moves the pick with it
def cm2_fa_on : bool => g_gpu.has_coopmat2_fa && g_gpu.coopmat_mode == COOPMAT_CM2

//! ... and the cm2 GEMM tiles likewise: a device with the cm2 extension whose mode reads cm2
def cm2_tile_on : bool => g_gpu.has_coopmat2 && g_gpu.coopmat_mode == COOPMAT_CM2

//! the tower driver's chains (vision, whisper-class, GigaAM, VAD, TTS, NMT) ride cooperative-matrix flash and f16 GEMM
//! stamps - the cm2 family, or the KHR tile at subgroup 32 - so a device with neither (a wave64 KHR device the tier cannot
//! pin at 32) declines every tower `device`
def vulkan_tower_tiles_on : bool => cm2_fa_on() || khr_kq_tile_on()

//! the subgroup width the tier runs `phys` at: the device's own, or `DASLLAMA_VK_SUBGROUP` where that differs and the
//! compute stage may pin it - `width != own` says the class pipelines pin
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def vk_subgroup_width(phys : VkPhysicalDevice) : tuple<width : uint; own : uint> {
    let own = subgroup_properties(phys).subgroupSize
    let want = g_env_vulkan.vk_subgroup > 0l ? uint(g_env_vulkan.vk_subgroup) : 0u
    if (want == 0u || want == own || !compute_subgroup_size_pinnable(phys, want)) {
        return (width = own, own = own)
    }
    return (width = want, own = own)
}

//! the shared-memory cap the class gates read off a device that reports `device_cap`: that limit, or `pin` (`DASLLAMA_VK_WG_CAP`) where the pin is lower
def vk_wg_cap(device_cap : uint; pin : int64) : uint => pin > 0l && pin < int64(device_cap) ? uint(pin) : device_cap

let ATTN_WAVE_UNKNOWN = 16   //! the decode attention's wave on a device that reports no core count

//! the workgroups the decode attention counts as one wave of a device: the pin (`DASLLAMA_VK_ATTN_WAVE`) where positive, else
//! the SM count, else an AMD device's active compute units `amd_cu`, else ATTN_WAVE_UNKNOWN
def vk_attn_wave(sm_count, amd_cu : int; pin : int64) : int {
    if (pin > 0l) return int(pin)
    if (sm_count > 0) return sm_count
    return amd_cu > 0 ? amd_cu : ATTN_WAVE_UNKNOWN
}

let ROW_SLAB_WG_BYTES = 33_280u         //! the workgroup footprint of the row-slab stamps' widest, the residual step's: RDEC_AR_MAX_DIM floats and 512 B of reduce partials
let FA_KHR_WG_BYTES = 38_912u   //! the KHR flash tile's shared-memory footprint; its small-tile twins serve heads to 256 under a cap below it
let ROW_SLAB_SMALL_WG_BYTES = 32_768u   //! ... and of its small-slab twin, RDEC_AR_SMALL_DIM floats: under it neither serves

//! the widest row the residual step and the attention prep stage under the shared-memory cap `wg_cap`: RDEC_AR_MAX_DIM on
//! their own stamps, RDEC_AR_SMALL_DIM on their small-slab twins
def row_slab_dim(wg_cap : uint) : int64 => wg_cap >= ROW_SLAB_WG_BYTES ? RDEC_AR_MAX_DIM : RDEC_AR_SMALL_DIM

//! the per-32 formats and mx4: off the f16 feed their batch tile is the per-32 one (`Blk32BatchT`), under the kq batch rail
def blk32_rail(fmt : int) : bool => fmt == int(KqFmt.mx4) || kq_dense_b32(fmt)

//! the expert-only form (mx4): no dense plane, so its one cm2 column is the s tile
def cm2_s_only(fmt : int) : bool => fmt == int(KqFmt.mx4)

[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def cm2_tile_cols(d, cnt : int64) : int64 {
    if (g_gpu.coopmat_mode == COOPMAT_MM) {
        return 128l
    }
    let forced = cm2_tile_env()
    if (forced == 32l || forced == 128l || forced == 256l) {
        return forced
    }
    return cm2_wave_col(d, cnt, int64(g_gpu.sm_count), int64(g_gpu.sm_count))
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def private cm2_reduce_units(nsplit, cnt, d : int64) : int64 => (9l + ((nsplit + 1l) * cnt * d * 4l) / 2_500_000l) * 7l

//! workgroups a (d, cnt) GEMM takes at its own tile pick
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def cm2_tiles(d, cnt : int64) : int64 => cm2_tiles_at(d, cnt, cm2_tile_cols(d, cnt))

//! the partial sums a multiply cut along x may take on this device, in bytes: a tile's on every core
def cm2_split_bytes : int64 => 262_144l * int64(g_gpu.sm_count)

//! one dense GEMM's column and split-k, picked together: (tc, chunks, 256-aligned chunk), chunks 1 and chunk 0 = whole. `sib_tiles` = the workgroups of the roles this one co-runs beside; `scratch_bytes` bounds the partial planes. A window short of a tile splits by `knee`,
//! the raced one of its weights' format (`vk_split_k_tgs`), and so does one of a whole tile where `padded` says the caller pads every short one to it
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def cm2_gemm_pick(d, cnt, n : int64; sib_tiles : int64 = 0l; scratch_bytes : int64 = 9_223_372_036_854_775_807l; knee : int64 = -1l;
                  padded : bool = false) : tuple<tc : int64; nsplit : int64; ksplit : int64> {
    let tc0 = cm2_tile_cols(d, cnt)
    let cores = int64(g_gpu.sm_count)
    let khr = g_gpu.coopmat_mode == COOPMAT_MM
    let forced = cm2_splitk_env()
    if (forced > 0l) {
        let sk = cm2_split_fit(n, forced, cnt * d * 4l, scratch_bytes)
        return (tc = tc0, nsplit = sk, ksplit = sk > 1l ? cm2_chunk(n, sk) : 0l)
    }
    if (cores == 0l) {
        return (tc = tc0, nsplit = 1l, ksplit = 0l)
    }
    if (tc0 == 32l && !khr && (cnt < tc0 || (padded && cnt == tc0))) {
        let tgs = knee >= 0l ? knee : vk_split_k_tgs()
        return tgs == KNEE_AS_FULL ? cm2_full_pick(tc0, d, tc0, n, sib_tiles, scratch_bytes) : short_split_pick(d, cnt, n, sib_tiles, scratch_bytes, tgs)
    }
    return cnt < tc0 ? (tc = tc0, nsplit = 1l, ksplit = 0l) : cm2_full_pick(tc0, d, cnt, n, sib_tiles, scratch_bytes)
}

//! ... of a window that fills its column `tc0`
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def cm2_full_pick(tc0, d, cnt, n, sib_tiles, scratch_bytes : int64) : tuple<tc : int64; nsplit : int64; ksplit : int64> {
    let cores = int64(g_gpu.sm_count)
    let khr = g_gpu.coopmat_mode == COOPMAT_MM
    if (cores == 0l || n < 2048l || d < 128l) {
        return (tc = tc0, nsplit = 1l, ksplit = 0l)
    }
    let two_cols = !khr && (tc0 == 128l || tc0 == 256l) && cnt > 128l && cm2_tile_env() <= 0l
    let ntc = two_cols ? 2 : 1
    let tcs = fixed_array(two_cols ? 256l : tc0, 128l)
    var best_tc = tc0
    var best_sk = 1l
    var best_ck = 0l
    let whole = cm2_wave_units(cm2_tiles_at(d, cnt, tc0) + sib_tiles, n / 64l, cores, tc0)
    var best = whole
    for (sk in range64(2l, 9l)) {
        let ck = cm2_chunk(n, sk)
        if (ck == 0l) {
            continue
        }
        if (sk * cnt * d * 4l > scratch_bytes) {
            break
        }
        let reduce_units = cm2_reduce_units(sk, cnt, d)
        for (i in range(ntc)) {
            let own = cm2_tiles_at(d, cnt, tcs[i])
            let units = (cm2_wave_units(own * sk, (ck + 63l) / 64l, cores, tcs[i]) + reduce_units) * (own + sib_tiles) / own
            if (units * 12l < whole * 11l && units < best) {
                best = units
                best_tc = tcs[i]
                best_sk = sk
                best_ck = ck
            }
        }
    }
    return (tc = best_tc, nsplit = best_sk, ksplit = best_ck)
}

// a batch dispatch's tile pick + (rows, cols) edges — one source so wg counts, meta fills, and
// the class pick can never disagree. `cm2l` = the cm2 tile family (128w x 256t l / 128t m,
// mode 4's f16-fed prefill GEMMs): only callers that STAGE f16 activations may pass it
def batch_tile_edges(fmt : int; d, cnt : int64; cm2l : bool = false) : tuple<tile : int64; td : int64; tc : int64> {
    if (cm2l) {
        return (tile = 128l, td = 128l, tc = cm2_s_only(fmt) ? 32l : cm2_tile_cols(d, cnt))
    }
    let tile = fmt == 0 ? q8_batch_tile_for(d, cnt) : BATCH_TILE
    return (tile = tile, td = tile, tc = tile)
}
let BATCH_HS_BYTES = 8_388_608l    // the requantized hidden's scale plane (the quants' cap is the chain's `BATCH_HQ_BYTES`)
let CLS_META_BYTES = 64l           // classifier GEMV params (one region, filled once)
var g_coopmat_mode_force = -1

//! Test hook: pin the GEMM mode (0 sdot4 / 1 f16 / 2 int8 / 3 mm / 4 cm2) ahead of the resolved default and
//! DASLLAMA_COOPMAT — must run before the tier's lazy device init. The CPU-reference tier tests
//! pin 0 so their oracles stay reference-kernel-deterministic under any router default.
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def vk_force_coopmat_mode(m : int) {
    g_coopmat_mode_force = m
}

let STREAM_RESERVE = 1_100_000_000l  // LEGACY fallback stream-slot carve — used only when
                                             // the loader never reported the model's exact need
                                             // (moe_gpu_stream_need; big-expert geometries like
                                             // GLM Air exceed this constant by design)

let HEAT_STRIDE = 1l << 32l          // per pool-stack offset room (>> nslots * ege)
let HOT_BASE = 1l << 45l             //! the resident driver's hot expert pools: their stacks' offsets

let AT_META_BYTES = 128l

struct HostBuf {
    buf : uint64       // VkBuffer
    mem : uint64       // VkDeviceMemory
    mapped : void?     // persistently mapped (host-coherent)
    bytes : int64
}

struct VkStack {
    base : int64             // first weight-element offset covered (into the q8 plane)
    elems : int64            // element count (offs resolve against [base, base+elems))
    fmt : int                // int(KqFmt): 0 = q8, 1/2/3 = k4/k5/k6 — picks kernels + meta units
    wqbytes : int64          // quant plane bytes (q8: elems; kq: elems/256 * {128,160,192})
    wqbuf : uint64           // device-local row-major quants (bound as array<uint>)
    wsbuf : uint64           // device-local scale plane (q8: f16 halfwords; kq: 20B decoded rows)
    wsbytes : int64
    // decode/GEMV dispatch state (lazy — first GEMV or cls use creates it; dense-GEMM stacks
    // never do, saving ~2.3MB host + 1MB device per stack across the ~130 dense planes)
    meta : HostBuf
    xq : HostBuf
    xs : HostBuf
    y : HostBuf              // host-cached readback staging (the same-submit DMA copy lands here)
    y_dev : uint64           // device-local y the kernel writes — see batch_y1_dev on why
    gemv_made : bool
    batch_meta : HostBuf     // prefill batch meta STAGING (lazy — first batch dispatch creates it)
    batch_meta_dev : uint64  // device copy the kernel reads — a host-visible meta costs ~26us of
                             // serialized uncached PCIe reads PER WORKGROUP (measured, 12K wgs/dispatch)
    batch_set : VkDescriptorSet   // batch bindings: stack planes + act-image scratch + a y plane
    batch_y : uint64         // which shared y plane batch_set binds (role-fixed per stack)
    batch_xq : uint64        // which activation-quant plane it binds (gate/up: gathered x; down: hq)
    batch_tile : int64       // the tile edge the last fill_batch_meta routed — the bind must match
    batch_aligned : bool     // ... and whether that fill qualified for the guard-free aligned-L pipe
    batch_made : bool
    // class-rail batch state: the bound-plane args (for lazy per-variant set builds), the last
    // fill's map offset, and per-router-variant sets (cleared on rebind; die with the stack)
    batch_xs : uint64
    batch_xq_bytes : int64
    batch_xs_bytes : int64
    batch_y_bytes : int64
    batch_xbit : uint
    batch_ybit : uint
    batch_map_off : int64
    batch_meta_ring : int = 1   //! the meta staging's entries: one, or XF_RING on a stream slot's pseudo-stacks, whose fills run ahead of their copies
    batch_meta_at : int         //! the entry the next fill writes and the next copy reads
    batch_cls_sets : VkDescriptorSet[10]   // q8 router variants 0..4, q40 f16 5, kq 6, cm2 s/m/l 7/8/9
    batch_cls_ready : uint
    // decode class-GEMV set over the stack's own planes/meta/scratch (lazy; role bits are
    // role-fluid — re-declared per chain via hz_set_bits before each record)
    gemv_cls_set : VkDescriptorSet
    gemv_cls_made : bool
    // classifier dispatch state (lazy — set up on the first cls GEMV against this stack)
    cls_set : VkDescriptorSet
    cls_regions_dev : uint64   // device regions pair — vocab-row dispatches run ~150K subgroups,
                               // each reading it; host-visible would be uncached PCIe reads
    cls_cmd : VkCommandBuffer
    cls_made : bool
}

// one streaming slot: 3 pseudo-stacks (entries in g_gpu.stacks whose plane buffers are the
// slot's device scratch, re-based per layer so find_stack + the whole batch rail work verbatim)
struct StreamSlot {
    group : int              // stream group currently resident in the slot (-1 = empty)
    s1 : int                 // pseudo-stack indices: gate / up / down
    s3 : int
    s2 : int
    wait_value : uint64      // timeline value of the slot's in-flight transfer-queue fill (0 = none)
}

//! one recurrent layer's pre-recorded deltanet decode-step chain + its device-resident state
struct DnStep {
    state_dev : uint64       // nvh·ds·ds state elements (`RDec.dn_state_f16`) — the fused step advances it in place (its binding 1)
    smalls_dev : uint64      // per-layer smalls: colds + the two parity ring images + the β/γ region
    z_set : VkDescriptorSet  // z GEMV rerouted into the shared y buffer (meta y base = cd)
    fused_set : VkDescriptorSet
    out_set : VkDescriptorSet
    rq_set : VkDescriptorSet //! a superblock out plane's feed: the step's f32 o row requantized Q8_K (unset over a q8 out plane, whose step stores Q8_0 itself)
    cmd : VkCommandBuffer    // the warm step chain, recorded once — no per-token re-record
    s_qkv : int
    s_z : int
    s_o : int
    slot_state_bytes : int64
    ring_image_bytes : int64
    smalls_bytes : int64
    state_byte_off : int64
    hist_off : int64 = vk_dn_sm_hist()   //! floats: this slot's ring pair, the parity image ring_image_bytes past it
    tok : HostBuf            // the step's TokMeta block (parity, host-poked per step)
    own : DnSlotOwner        //! the session the slot holds and the ring image it reads
}

struct HeatPool {
    s1 : int = -1                 // pool stacks in the synthetic offset space (-1 = unservable layer)
    s3 : int = -1
    s2 : int = -1
    src1 : int = -1               // stream-mirror stacks (the upload source planes)
    src3 : int = -1
    src2 : int = -1
    ege : int64                   // n*nfe elements per expert per plane
    nslots : int
    slot_expert : array<int64>    // slot -> pinned expert (-1 free)
    emap : table<int64; int>      // expert -> slot
}

struct GpuState {
    instance : Instance
    device : Device
    phys : VkPhysicalDevice
    fam : uint
    queue : VkQueue
    pool : CommandPool
    desc_pools : array<DescriptorPool>   // the pool chain: fixed chunks, grown on exhaustion
    desc_pool_at : int                   // chain cursor — allocation fills chunk [at], overflow advances; drop resets to 0
    staging : HostBuf
    fence : VkFence          // the one reusable submit fence (reset after every wait)
    rows_per_wg : int64      // subgroups per workgroup = output rows per workgroup
    subgroup_size : int64    // the width the class pipelines run at: the device's own, or `sg_pin` (the KHR kq tile and the h128 twin gate on 32)
    sg_pin : uint            // the width every class pipeline pins (DASLLAMA_VK_SUBGROUP, where the device's own differs and its compute stage may pin); 0 = the device's own
    sg_own : uint            // the device's own subgroup width: what a class that opts out of the pin runs at (`vkd_own_wg_x`)
    max_wg_lanes : uint      // the widest one-dimensional workgroup the device runs: maxComputeWorkGroupSize[0] under maxComputeWorkGroupInvocations
    integrated : bool        // VkPhysicalDeviceType INTEGRATED_GPU: the prefill window submits one layer at a time (`pf_chunk_cap`)
    name : string            // the device's own, and its driver's version
    driver : uint
    card : string            // `vk_card`, once it is asked
    vendor : uint            // VkPhysicalDeviceProperties.vendorID: an AMD device serves the load-ahead q8 GEMV (`vk_alt_gemv_by_vendor`)
    has_coopmat : bool       // device supports VK_KHR_cooperative_matrix (the f16/int8 tensor tiles)
    has_coopmat2 : bool      // device supports NV_cooperative_matrix2 (tensor-addressed wg tiles + decode fns)
    has_int64 : bool         //! the device was created with shaderInt64: a kernel may take a 64-bit remainder (`umod64`)
    has_coopmat2_fa : bool   // ... plus the cm2 flash-attention trio (reductions, conversions, per-element ops), on a device created in cm2 mode
    has_bda : bool           // the device enabled bufferDeviceAddress (the coopmat2 creator alone does): storage buffers carry the device-address usage, allocation flag and query
    decvec_on : bool        // DASLLAMA_VK_DECVEC asked and the device reports the four-wide decode callback (a dry bake creates no pipelines and leaves it off)
    full_sg_on : bool        // DASLLAMA_VK_FULLSG asked and the device has the feature: every class pipeline pins REQUIRE_FULL_SUBGROUPS
    coopmat_mode : int       // the prefill GEMM mode, a COOPMAT_* value (cm2 where the device has it, else mm)
    sm_count : int           // shaderSMCount (VK_NV_shader_sm_builtins; 0 = unknown -> l-tile always, no split-k)
    attn_wave : int          //! the workgroups the decode attention counts as one wave (`vk_attn_wave`)
    weight_budget : int64    // resident-weight cap — queried heap budget minus reserve, or VRAM_BUDGET
    os_budget_known : bool   // the OS video memory manager answered at init (Windows): the resident plan sizes against the room it reports
    os_shared_base : int64   // the adapter's shared usage at init - the desktop's own, before any buffer of ours
    host_bytes : int64       // every live host-visible buffer of the owner in turn (make_host_buf's tally) - shared usage past base + this is demotion
    dry : bool               // OFFLINE BAKE: accept/refuse arithmetic runs, every device call is gated off
    holds_device : bool      //! this context holds a reference on the process's device (`vk_shared_device_acquire`)
    owner_ctx : uint64       //! the context that made this state - the only one whose teardown releases it
    own_dev_bytes : int64    //! the device-local bytes this context's buffers hold - the process total less them is every other context's
    dev_bytes_of : table<uint64; int64>   //! a device buffer's bytes, for the counts its destroy takes back
    msr : int64              // maxStorageBufferRange — device-queried at init, config-supplied when dry
    max_wg_invocations : int64   // maxComputeWorkGroupInvocations — device-queried at init; a class whose workgroup is wider declines its seat
    max_wg_count : int64 = 65535l   //! maxComputeWorkGroupCount[0], device-queried at init (the least a device reports where dry): a dispatch's most workgroups
    storage_align : int64    //! minStorageBufferOffsetAlignment, device-queried at init: a set binding past a buffer's start lands on a multiple of it
    @do_not_delete stacks : array<VkStack>
    // the resident driver's weight arenas, one per format present (see the arena section). Separate
    // from `stacks` on purpose: the two tiers never co-arm on one model, and the arena has no
    // per-plane descriptor set to cap.
    @scratch arenas : table<int; ArenaFmt>
    // residual-stream state (lazy — the add+rms kernel's buffers and its one descriptor set)
    ar_x_dev : uint64
    ar_a_dev : uint64
    ar_w_dev : uint64
    ar_y_dev : uint64
    ar_host : HostBuf
    ar_set : VkDescriptorSet
    ar_ready : bool
    // arena FFN chain state (gate/up/act+requant/down as one submit against arena-resident planes)
    af_meta_g : HostBuf
    af_meta_u : HostBuf
    af_meta_d : HostBuf
    af_xq : HostBuf
    af_xs : HostBuf
    af_ya_dev : uint64        // gate output plane
    af_yb_dev : uint64        // up output plane
    af_yo_dev : uint64        // down output
    af_yo_host : HostBuf
    af_gate_sets : table<int; VkDescriptorSet>   // keyed by the blk's arena slab (bindings 0/1 move)
    af_up_sets : table<int; VkDescriptorSet>
    af_actrq_set : VkDescriptorSet
    af_down_sets : table<int; VkDescriptorSet>
    af_ready : bool
    // rope+KV-store state: qkv in, roped q out, K/V planes = one contiguous device KV scratch
    rks_qkv_dev : uint64
    rks_q_dev : uint64
    rks_scal : HostBuf        // the cos+sin row (kernel data, not params)
    rks_tok : HostBuf         // the shared TokMeta block (pos/cnt/parity, host-poked per call)
    rks_k_dev : uint64        // f32 K mirror (rows x kv_dim, absolute positions)
    rks_v_dev : uint64        // f32 V mirror
    rks_q_host : HostBuf
    rks_kv_host : HostBuf      // K then V readback (test/parity only; the driver keeps them device-side)
    rks_set : VkDescriptorSet
    rks_ready : bool
    // decode-attention state: q in, out; reads the rks K/V mirror planes
    da_q_dev : uint64
    da_out_dev : uint64
    da_out_host : HostBuf
    da_set : VkDescriptorSet
    da_ready : bool
    resident_bytes : int64
    // heat-pinned expert cache (decode split-FFN) + the one-in-flight async FFN discipline
    heat_pools : table<int64; HeatPool>   // layer -> slot pool
    ffn_pend_s2 : int = -1        // down stack of the pending async FFN (-1 = none in flight)
    tail_pending_key : int64 = -1l   //! the layer (`dat_key`) whose attention submit collects the pending tail (-1 = none)
    dev_mem : table<uint64; uint64>   // device buffer -> its VkDeviceMemory (rollback destroy needs it)
    kq_grid_dev : uint64          // the grid formats' codebook buffer (kq_grid_dev builds it; model-owned, 0 = not yet)
    @scratch dev_mapped : table<uint64; uint64>   // ReBAR: device buffer -> persistent CPU mapping (uploads write direct)
    rebar_type : int = -1         // DL|HV|HC memory type on the full-VRAM heap (-1 = staging path only)
    weights_host : bool           //! the weight slabs take the host heap's memory type, out of the carve-out (`carve_out_rule`)
    has_memprio : bool            // device enabled VK_EXT_memory_priority — allocations chain priority 1.0
    host_mem : table<uint64; uint64>  // host-visible buffer -> memory: every make_host_buf result except
                                      // the process-lifetime pair (staging, profiler readback) — the
                                      // whole-model drop sweeps this
    model_cmds : array<VkCommandBuffer>   // every alloc_cmd result — freed together at model drop
    model_xcmds : array<VkCommandBuffer>   //! every alloc_xfer_cmd result - the transfer pool's model-owned commands, freed with the model too
    // FFN mid-chain state (lazy — first FFN dispatch creates it)
    hq_dev : uint64          // device requantized-hidden quants (the down GEMM's activation image)
    hs_dev : uint64          // ... its scales
    ffn_ready : bool
    ffn_rex : HostBuf        //! the expert-chain's row -> expert words the biased act reads (host-written a call)
    // prefill batch state (lazy — first batch dispatch creates it; decode-only runs skip it)
    batch_xq_dev : uint64    // device-local gathered-activation quants (chunk window)
    batch_xs_dev : uint64    // ... their scales
    // y is written DEVICE-LOCAL and DMA-copied out in the same submit: shader scatter-stores
    // straight into host-visible memory measured ~100MB/s (~350ms per pp512 down dispatch);
    // the copy engine moves the same bytes in ~2ms
    batch_y1_dev : uint64    // gate / single output plane (kernel writes; also the down output)
    batch_y2_dev : uint64    // up output plane (the fused pair's second write target)
    batch_y1 : HostBuf       // host-cached readback staging for batch_y1_dev
    batch_actrq_set : VkDescriptorSet   // the batch's fused act+requant set (y1/y2
                                        // planes; the actrq family shares one layout — one set)
    batch_acts_cls_ready : bool         // both act sets built (by prefill; reset on drop)
    batch_actrq_b_set : VkDescriptorSet //! the biased twin's set over y1/y2, the routed bias planes and the row -> expert words
    batch_actrq_b_ready : bool
    batch_xq2_dev : uint64   //! the second activation image's quants (the up / z plane's own form), its scales beside
    batch_xs2_dev : uint64
    batch_x2_stage : HostBuf //! its host staging: quants at 0, scales at BATCH_XQ_BYTES
    batch_x2_ready : bool
    batch_cmd : VkCommandBuffer   // one reusable batch cmd buffer, re-recorded per submit
    batch_ready : bool
    // combined-output state (lazy — first combined prefill dispatch creates it)
    comb_stage : HostBuf     //! staging: routing w plane + grid->bucket map (device copies at first-chunk head), the inverse map ring, the row-expert ring
    comb_w_dev : uint64
    comb_inv_dev : uint64
    comb_y_dev : uint64      // accumulated npos x n output (the combine kernel's cross-chunk accumulator)
    comb_y : HostBuf         // host-cached readback staging
    comb_set : VkDescriptorSet
    comb_bkt_dev : uint64    //! bucket row -> grid entry, the slot map's inverse (the per-expert chain's gather and combine)
    comb_row_set : VkDescriptorSet   //! the by-row combine over the accumulator, the weights, the down rows and that map
    comb_ready : bool
    // cm2 expert-chain state (lazy — first f16-fed combined prefill dispatch creates it)
    batch_xf_dev : uint64    // the window's f32 activation rows, one per position (the gather's source)
    batch_gather_set : VkDescriptorSet   // gather: x rows + the combine's slot map -> the f16 bucket image
    batch_gather_row_set : VkDescriptorSet   //! the by-row gather: x rows + the map's inverse -> the f16 bucket image of one expert's rows
    batch_actf16_set : VkDescriptorSet   // act straight to the f16 hidden plane (y1/y2 -> hq_dev as f16)
    batch_actf16_b_set : VkDescriptorSet    //! ... its biased twin over the per-expert chain's row-expert plane (`comb_rex_dev`)
    batch_actf16_bw_set : VkDescriptorSet   //! ... and over the window form's row-expert words (`ffn_rex`)
    batch_actf16_b_gb : uint64              //! the gate-bias plane the two biased sets bind: another plane remakes them
    comb_rex_dev : uint64                   //! the per-expert chain's chunk row -> expert words, the biased act's
    xf_ready : bool
    // the per-expert chain's rings (lazy - the first streamed split makes them): XF_RING compute commands and XF_RING
    // transfer commands, each entry's last signalled timeline value beside it, so a re-record waits only its own entry
    xf_cmds : array<VkCommandBuffer>
    xf_vals : array<uint64>
    xf_xcmds : array<VkCommandBuffer>
    xf_xvals : array<uint64>
    xf_last : uint64         //! the compute timeline value the chain in flight signals last (the join's wait)
    xf_rings_ready : bool
    land_val : array<uint64> //! the ring form: a ring position's last reader, the compute value its bundle signalled (a copy into it waits that)
    land_at : int64          //! ... and the next position handed out
    // streamed-prefill state (lazy — first streamed dispatch creates the slots)
    stream_slots : array<StreamSlot>
    stream_cmd : VkCommandBuffer  // reusable plane-copy cmd (safe: a fenced chain wait always
                                  // intervenes between two recordings — see copy_stream_group)
    stream_ready : bool
    // dedicated transfer family (phase 5): mirror->slot copies overlap compute, handed off via a
    // timeline semaphore the next compute submit waits on. -1 = single-queue mode (the old rail).
    xfer_fam : int = -1
    xfer_queue : VkQueue
    xfer_pool : CommandPool
    xfer_cmd : VkCommandBuffer
    xfer_sem : VkSemaphore
    xfer_value : uint64           // last signaled timeline value
    pend_wait : uint64            // value the NEXT compute submit must wait for (0 = none)
    cmp_sem : VkSemaphore         //! the compute -> transfer timeline: a token command's signal, which its logits copy on the transfer queue waits for
    cmp_value : uint64            //! its last signaled value
    // deltanet chain state (lazy — first DN dispatch creates it)
    dn_meta : HostBuf             // dn kernel params staging
    dn_meta_dev : uint64
    dn_smalls : HostBuf           // beta/g/taps/wnorm/a/dt/hist staging
    dn_smalls_dev : uint64
    dn_state_stage : HostBuf      // f32 state upload staging (chain start)
    dn_state_host : HostBuf       // host-cached state readback (chain end)
    dn_tail_host : HostBuf        // host-cached conv-tail readback (the caller's history store)
    dn_state_dev : uint64
    dn_ws_dev : uint64            // the scan's raw o rows, normed in place
    dn_window : int64 = DN_WINDOW //! the rows a recurrent window holds at most: the smalls planes' beta and g rows and the scan workspace are sized by it (`vk_dn_window`)
    dn_conv_set : VkDescriptorSet
    dn_scan_set : VkDescriptorSet      // the sequential scan (conv rows, state, smalls, the o rows)
    dn_scan_p3_set : VkDescriptorSet   // the gated out-norm over the raw o rows
    dn_rq_set : VkDescriptorSet
    dn_cls_ready : bool                // the window chain's class sets (built by prefill)
    dn_ready : bool
    dn_shared_ok : bool  //! the device's shared-memory cap fits the 8192-float row slabs the deltanet token command (the add+rms family) and the attention prep stage (false on Apple/MoltenVK)
    max_wg_bytes : uint  // `vk_wg_cap` of maxComputeSharedMemorySize — the per-class workgroup-footprint gate reads it
    // deltanet decode-step state (lazy — first npos == 1 DN dispatch creates it)
    dnd_bg : HostBuf              // per-token raw β/γ + ring-parity staging (copied into the layer smalls)
    dnd_oq_dev : uint64           // the o row's Q8_0 image (fused-step out, the out GEMV's activations)
    dnd_os_dev : uint64
    dnd_of_dev : uint64           // the step's f32 o row binding (unused on this rail: its out planes are q8)
    dnd_ready : bool
}

var g_gpu : GpuState?
var g_init_failed = false
var g_vk_upload_us = 0l
var g_vk_upload_bytes = 0l

//! DASLLAMA_GPU_PROF=1 (or the ledger's pin): per-piece batch-chain timing to log
def vk_prof : bool => rail_prof_on()

def dev_raw : VkDevice => boost_value_to_vk(g_gpu.device)

// host-visible memory comes in two flavors on discrete cards: write-combined (fast CPU writes,
// ~100x SLOWER CPU reads) and host-cached. Buffers the CPU reads back (the y planes) MUST be
// cached — a 33MB memcpy out of a WC mapping measured ~400ms/layer at pp512
def find_host_mem(type_bits : uint; cached : bool) : uint {
    var want : VkMemoryPropertyFlags
    want.host_visible = true
    want.host_coherent = true
    if (cached) {
        var want_cached = want
        want_cached.host_cached = true
        let i = try_find_memory_type(g_gpu.phys, type_bits, want_cached)
        if (i >= 0) {
            return uint(i)
        }
    }
    return find_memory_type(g_gpu.phys, type_bits, want)
}

//! the validation layer learns a buffer's range from this query - without it a decode callback's PhysicalStorageBuffer access reads as out of range
[cold_path]
def private note_device_address(b : Buffer) {
    verify(get_buffer_device_address(g_gpu.device, BufferDeviceAddressInfo(buffer = weak_copy(b))) != 0ul,
        "dasLLAMA vulkan tier: buffer device address query failed")
}

//! CONCURRENT sharing across the transfer and compute families where the device has a transfer queue: no ownership transfers
def private share_with_xfer(var bci : BufferCreateInfo) {
    if (g_gpu.xfer_fam >= 0) {
        bci.sharingMode = VkSharingMode.CONCURRENT
        bci.pQueueFamilyIndices <- [g_gpu.fam, uint(g_gpu.xfer_fam)]
    }
}

[cold_path]   // buffer creation — setup, not steady state
def make_host_buf(bytes : int64; storage : bool; cached : bool = false; xfer_shared : bool = false; soft : bool = false) : HostBuf {
    var bci : BufferCreateInfo
    bci.size = uint64(bytes)
    bci.usage.storage_buffer = storage
    bci.usage.transfer_src = !storage
    bci.usage.transfer_dst = true   // readback staging targets (y DMA copies land here)
    let bda_on = storage && g_gpu.has_bda   // a storage buffer's blocks reach the cm2 decode callbacks as PhysicalStorageBuffer pointers
    bci.usage.shader_device_address = bda_on
    if (xfer_shared) {
        share_with_xfer(bci)   // stream mirrors: transfer-queue fills + compute-queue heat slices
    }
    var b <- create_buffer(g_gpu.device, bci)   // deliberately never finalized (process-lifetime)
    let req = get_buffer_memory_requirements(g_gpu.device, b)
    var mai = MemoryAllocateInfo(allocationSize = req.size,
                                 memoryTypeIndex = find_host_mem(req.memoryTypeBits, cached))
    var bda = VkMemoryAllocateFlagsInfo()
    bda.flags.device_address = true
    if (bda_on) {
        mai.next = unsafe(addr<void?>(bda))
    }
    var ares = VkResult.SUCCESS
    var m <- allocate_memory(g_gpu.device, mai, unsafe(addr(ares)))
    if (ares != VkResult.SUCCESS) {
        // soft callers (stream mirrors) degrade — the walk treats it as its budget stop
        if (!soft) {
            panic("dasLLAMA vulkan tier: pinned host alloc failed ({ares}, {bytes} bytes, type {mai.memoryTypeIndex})")
        }
        to_log(LOG_INFO, "dasLLAMA vulkan tier: pinned mirror alloc declined ({ares}, {bytes} bytes, type {mai.memoryTypeIndex}) - streamed walk stops here\n")
        vkDestroyBuffer(dev_raw(), unsafe(reinterpret<VkBuffer>(b._vk)), null)
        return HostBuf()
    }
    bind_buffer_memory(g_gpu.device, b, m, 0ul)
    if (bda_on) {
        note_device_address(b)
    }
    var mapped : void? = null
    let mf : VkMemoryMapFlags
    vk_check(vkMapMemory(dev_raw(), boost_value_to_vk(m), 0ul, uint64(bytes), mf, unsafe(addr(mapped))), null)
    g_gpu.host_mem |> insert(b._vk, m._vk)
    g_gpu.host_bytes += bytes
    return HostBuf(buf = b._vk, mem = m._vk, mapped = mapped, bytes = bytes)
}

[cold_path]   // buffer creation — setup, not steady state
//! the soft form: 0 on ERROR_OUT_OF_DEVICE_MEMORY instead of the panic, for the multi-GB allocations a plan may still miss (a heap the last model fragmented, a budget that moved)
def try_device_buf(bytes : int64) : uint64 => make_device_buf(bytes, false, true)

[cold_path]
//! the soft form for a weight slab: out of the carve-out on the device `carve_out_rule` names
def try_weights_buf(bytes : int64) : uint64 => make_device_buf(bytes, false, true, false, true)

//! the soft allocations the tower and ASR-decoder drivers make: a failure marks `oom`, and the caller releases what it got
[cold_path]
def soft_device_buf(var oom : bool&; bytes : int64) : uint64 => mark_oom(oom, try_device_buf(bytes))

//! `bytes` of `src` into a fresh soft device buffer (0 and `oom` where the card has no room)
def vk_dev_from(var oom : bool&; src : uint8 const?; bytes : int64) : uint64 {
    let h = soft_device_buf(oom, bytes)
    if (h != 0ul) {
        upload_region_at(h, 0l, src, bytes)
    }
    return h
}

//! a per-call buffer: one the host refills on a later call after a device command read it - never the mapped ReBAR type
[cold_path, arch(at = "../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-per-call-buffers")]
def make_call_buf(bytes : int64; xfer_shared : bool = false) : uint64 => make_device_buf(bytes, xfer_shared, false, true)

//! `make_call_buf`'s soft form: 0 on ERROR_OUT_OF_DEVICE_MEMORY
[cold_path]
def try_call_buf(bytes : int64) : uint64 => make_device_buf(bytes, false, true, true)

//! `soft_device_buf`'s per-call form
[cold_path]
def soft_call_buf(var oom : bool&; bytes : int64) : uint64 => mark_oom(oom, try_call_buf(bytes))

def private mark_oom(var oom : bool&; h : uint64) : uint64 {
    if (h == 0ul) {
        oom = true
    }
    return h
}

[cold_path]
def soft_host_buf(var oom : bool&; bytes : int64; cached : bool) : HostBuf {
    let hb = make_host_buf(bytes, true, [cached = cached, soft = true])
    if (hb.buf == 0ul) {
        oom = true
    }
    return hb
}

//! one memory type as the spill picker reads it: its heap, and whether it is host-visible and host-coherent
struct public MemTypeRow {
    heap : int
    host_visible : bool
    host_coherent : bool
}

//! the memory type a spilled buffer takes once an integrated device's device-local heap refused: the first type the
//! buffer's requirement bits admit that is host-visible and host-coherent on a heap that is NOT device-local - a
//! device-local type that happens to be host-visible sits on the heap that just refused; -1 where the device exposes none
[arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-plan-room")]
def uma_spill_pick(type_bits : uint; types : array<MemTypeRow>; heaps : array<HeapRow>) : int {
    for (i in range(length(types))) {
        if ((type_bits & (1u << uint(i))) == 0u) continue
        if (types[i].host_visible && types[i].host_coherent && !heaps[types[i].heap].device_local) return i
    }
    return -1
}

//! a device allocation that failed: the panic every plain caller expects, or - soft - the buffer shell destroyed, the warning said, 0 back
[cold_path]
def private fail_device_buf(buf : uint64; bytes : int64; ares : VkResult; soft : bool) : uint64 {
    if (!soft) {
        panic("Vulkan call failed: {ares} (a {bytes >> 20l} MB device buffer)")
    }
    vkDestroyBuffer(dev_raw(), unsafe(reinterpret<VkBuffer>(buf)), null)
    to_log(LOG_WARNING, "dasLLAMA vulkan tier: a {bytes >> 20l} MB device buffer failed with {ares}\n")
    return 0ul
}

var private g_uma_spill_said = false

//! the memory type a spilled buffer takes on `phys` (`uma_spill_pick` over its heaps and types), -1 where it exposes none
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-plan-room")]
def uma_spill_type(phys : VkPhysicalDevice; type_bits : uint) : int {
    var mp : VkPhysicalDeviceMemoryProperties
    vkGetPhysicalDeviceMemoryProperties(phys, mp)
    let heaps <- [for (i in range(int(mp.memoryHeapCount))); HeapRow(size = int64(mp.memoryHeaps[i].size), device_local = mp.memoryHeaps[i].flags.device_local)]
    let types <- [for (i in range(int(mp.memoryTypeCount))); MemTypeRow(heap = int(mp.memoryTypes[i].heapIndex),
        host_visible = mp.memoryTypes[i].propertyFlags.host_visible, host_coherent = mp.memoryTypes[i].propertyFlags.host_coherent)]
    return uma_spill_pick(type_bits, types, heaps)
}

//! the first spill says so once
[cold_path]
def private uma_spill_say(bytes : int64) {
    return if (g_uma_spill_said)
    g_uma_spill_said = true
    to_log(LOG_INFO, "dasLLAMA vulkan tier: the device-local heap is full - a {bytes >> 20l} MB device buffer and the ones after it take the integrated device's host heap (one DRAM, the same bandwidth)\n")
}

let CARVE_OUT_AUTO_MAX_MB = 512l   //! the largest carve-out the auto arm acts on: the measured case; a larger one is the knob's to name

//! the megabytes of the kernel driver's byte counter `text` (a sysfs `mem_info_vram_*` file), -1 where it holds no number
def carve_out_counter_mb(text : string) : int64 {
    let bytes = try_to_int64(strip(text))
    return is_ok(bytes) ? unwrap(bytes) >> 20l : -1l
}

//! whether the weight slabs take the host heap's memory type, out of the carve-out: `knob` where it names an answer (on an
//! integrated device alone), else an AMD integrated device whose kernel driver reports a carve-out of
//! `CARVE_OUT_AUTO_MAX_MB` or less (`total_mb`, -1 where the kernel says nothing)
[arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-carve-out")]
def carve_out_weights_off(knob : int64; integrated : bool; vendor : uint; total_mb : int64) : bool {
    return false if (!integrated)
    return knob != 0l if (knob >= 0l)
    return vendor == VK_VENDOR_AMD && total_mb > 0l && total_mb <= CARVE_OUT_AUTO_MAX_MB
}

//! the first line of the kernel's file at `path`, "" where it does not open; the whole-file read does not serve, since
//! sysfs reports a page's size for a file of a few bytes
[cold_path]
def private kernel_file_line(path : string) : string {
    var line = ""
    fopen(path, "rb") $(f) {
        if (f != null) {
            line = fgets(f)
        }
    }
    return line
}

//! the megabytes of the carve-out the kernel driver reports for PCI device `vendor`:`device`, -1 where the box has no such
//! counter (another OS, another driver)
[cold_path]
def private carve_out_total_mb(vendor, device : uint) : int64 {
    for (i in range(16)) {
        let dir = "/sys/class/drm/card{i}/device"
        let v = try_to_uint(strip(kernel_file_line("{dir}/vendor")), true)
        let d = try_to_uint(strip(kernel_file_line("{dir}/device")), true)
        if (is_ok(v) && is_ok(d) && unwrap(v) == vendor && unwrap(d) == device) {
            return carve_out_counter_mb(kernel_file_line("{dir}/mem_info_vram_total"))
        }
    }
    return -1l
}

//! at device init: where the weight slabs sit on PCI device `vendor`:`device`, said once
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-carve-out")]
def private carve_out_rule(vendor, device : uint) {
    let total = carve_out_total_mb(vendor, device)
    g_gpu.weights_host = carve_out_weights_off(g_env_vulkan.vk_carve_out_weights, g_gpu.integrated, vendor, total)
    if (g_gpu.weights_host) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: the weight slabs take the host heap's memory type, out of the device's dedicated-memory carve-out (the kernel reports {total} MB of it) - a slab placed there reads at about half the rate; every other buffer stays device-local (DASLLAMA_VK_CARVE_OUT_WEIGHTS)\n")
    }
}

[cold_path]   // a device allocation is model setup, never a per-token step
def make_device_buf(bytes : int64; xfer_shared : bool = false; soft : bool = false; per_call : bool = false; weights : bool = false) : uint64 {
    var bci : BufferCreateInfo
    bci.size = uint64(bytes)
    bci.usage.storage_buffer = true
    bci.usage.transfer_dst = true
    bci.usage.transfer_src = true   // y planes DMA back out (device -> host staging)
    bci.usage.shader_device_address = g_gpu.has_bda   // the cm2 decode callbacks reach a plane's blocks as PhysicalStorageBuffer pointers
    if (xfer_shared) {
        share_with_xfer(bci)   // stream slots: transfer-queue fills + compute-queue reads
    }
    var b <- create_buffer(g_gpu.device, bci)
    let req = get_buffer_memory_requirements(g_gpu.device, b)
    // priority 1.0 (default 0.5): under pressure the driver demotes lower-priority (desktop) memory first
    var prio = VkMemoryPriorityAllocateInfoEXT()
    prio.priority = 1.0
    var bda = VkMemoryAllocateFlagsInfo()   // the usage bit above wants its allocation flagged too
    bda.flags.device_address = g_gpu.has_bda
    if (g_gpu.has_memprio) {
        bda.pNext = unsafe(addr<void?>(prio))
    }
    if (!per_call && g_gpu.rebar_type >= 0 && (req.memoryTypeBits & (1u << uint(g_gpu.rebar_type))) != 0u) {
        // ReBAR attempt — raw alloc so a decline falls back to plain device-local below
        var rmai = VkMemoryAllocateInfo()
        rmai.allocationSize = req.size
        rmai.memoryTypeIndex = uint(g_gpu.rebar_type)
        rmai.pNext = unsafe(addr<void?>(bda))
        var rmem : VkDeviceMemory
        if (vkAllocateMemory(dev_raw(), rmai, null, rmem) == VkResult.SUCCESS) {
            vk_check(vkBindBufferMemory(dev_raw(), unsafe(reinterpret<VkBuffer>(b._vk)), rmem, 0ul), null)
            if (g_gpu.has_bda) {
                note_device_address(b)
            }
            var mapped : void? = null
            let mf : VkMemoryMapFlags
            vk_check(vkMapMemory(dev_raw(), rmem, 0ul, req.size, mf, unsafe(addr(mapped))), null)
            g_gpu.dev_mem |> insert(b._vk, unsafe(reinterpret<uint64>(rmem)))
            g_gpu.dev_mapped |> insert(b._vk, unsafe(reinterpret<uint64>(mapped)))
            vk_note_dev_bytes(b._vk, int64(req.size))
            return b._vk
        }
    }
    var ares = VkResult.ERROR_OUT_OF_DEVICE_MEMORY
    let off_carve_out = weights && g_gpu.weights_host ? uma_spill_type(g_gpu.phys, req.memoryTypeBits) : -1
    if (off_carve_out >= 0) {
        ares = device_alloc_bind(b, req, bda, uint(off_carve_out))
    }
    if (ares != VkResult.SUCCESS) {
        var want : VkMemoryPropertyFlags
        want.device_local = true
        ares = device_alloc_bind(b, req, bda, find_memory_type(g_gpu.phys, req.memoryTypeBits, want))
    }
    if (ares != VkResult.SUCCESS && g_gpu.integrated) {
        let ti = uma_spill_type(g_gpu.phys, req.memoryTypeBits)
        if (ti >= 0) {
            ares = device_alloc_bind(b, req, bda, uint(ti))
            if (ares == VkResult.SUCCESS) {
                uma_spill_say(bytes)
            }
        }
    }
    if (ares != VkResult.SUCCESS) {
        return fail_device_buf(b._vk, bytes, ares, soft)
    }
    return b._vk
}

//! allocate `req` at memory type `ti` with the bda chain and, on success, bind, note the address and record the bytes
[cold_path]
def private device_alloc_bind(var b : Buffer; req : VkMemoryRequirements; var bda : VkMemoryAllocateFlagsInfo; ti : uint) : VkResult {
    var mai = MemoryAllocateInfo(allocationSize = req.size, memoryTypeIndex = ti)
    mai.next = unsafe(addr<void?>(bda))
    var ares = VkResult.SUCCESS
    var m <- allocate_memory(g_gpu.device, mai, unsafe(addr(ares)))
    if (ares != VkResult.SUCCESS) {
        return ares
    }
    bind_buffer_memory(g_gpu.device, b, m, 0ul)
    if (g_gpu.has_bda) {
        note_device_address(b)
    }
    g_gpu.dev_mem |> insert(b._vk, m._vk)
    vk_note_dev_bytes(b._vk, int64(req.size))
    return VkResult.SUCCESS
}

//! a device-local buffer's bytes counted against this context and the process (`vk_shared_device_bytes`)
def private vk_note_dev_bytes(b : uint64; bytes : int64) {
    g_gpu.dev_bytes_of[b] = bytes
    g_gpu.own_dev_bytes += bytes
    vk_shared_device_bytes(bytes)
}

//! every device byte this context counted, given back: a sweep freed the buffers without a call each
def private vk_forget_dev_bytes {
    vk_shared_device_bytes(-g_gpu.own_dev_bytes)
    g_gpu.own_dev_bytes = 0l
    g_gpu.dev_bytes_of |> clear()
}

//! What every other context sharing the process's device, and every other owner of this one, holds on it - the room the resident plan's cap gives up
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-shared-device")]
def vk_others_dev_bytes : int64 => g_gpu == null || g_gpu.dry ? 0l : max(vk_shared_device_bytes(0l) - g_gpu.own_dev_bytes, 0l)

//! a device buffer destroyed where its handle is set, the handle zeroed after
def release_device_buf(var h : uint64&) {
    if (h != 0ul) {
        destroy_device_buf(h)
    }
    h = 0ul
}

[arch(at = "../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-class-pipeline-build")]
def destroy_device_buf(h : uint64) {
    vkd_set_cache_clear()
    unsafe {
        vkDestroyBuffer(dev_raw(), reinterpret<VkBuffer>(h), null)
        if (key_exists(g_gpu.dev_mem, h)) {
            vkFreeMemory(dev_raw(), reinterpret<VkDeviceMemory>(g_gpu.dev_mem[h]), null)   // implicitly unmaps
            g_gpu.dev_mem |> erase(h)
        }
    }
    g_gpu.dev_mapped |> erase(h)
    let bytes = g_gpu.dev_bytes_of?[h] ?? 0l
    if (bytes > 0l) {
        g_gpu.dev_bytes_of |> erase(h)
        g_gpu.own_dev_bytes -= bytes
        vk_shared_device_bytes(-bytes)
    }
}

def destroy_host_buf(hb : HostBuf) {   // vkFreeMemory implicitly unmaps
    unsafe {
        vkDestroyBuffer(dev_raw(), reinterpret<VkBuffer>(hb.buf), null)
        vkFreeMemory(dev_raw(), reinterpret<VkDeviceMemory>(hb.mem), null)
    }
    g_gpu.host_mem |> erase(hb.buf)
    g_gpu.host_bytes -= hb.bytes
}

//! a host buffer destroyed where its handle is set, the record zeroed after
def release_host_buf(var hb : HostBuf&) {
    if (hb.buf != 0ul) {
        destroy_host_buf(hb)
    }
    hb = HostBuf()
}

//! a raw buffer handle as a boost `Buffer` the finalizer leaves alone (the handle stays the tier's)
def nonowning_buf(h : uint64) : Buffer => vk_value_to_boost(unsafe(reinterpret<VkBuffer>(h)))

//! the mode a device's own facts pick, ahead of the knob and a forced mode: the sdot4 tile off a 32-lane subgroup, else cm2 over the KHR arm over sdot4
def coopmat_device_mode(has_cm, has_cm2 : bool; subgroup_size : int64) : int {
    return COOPMAT_SDOT4 if (subgroup_size != 32l)
    return has_cm2 ? COOPMAT_CM2 : (has_cm ? COOPMAT_MM : COOPMAT_SDOT4)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def resolve_coopmat_mode(has_cm, has_cm2 : bool; subgroup_size : int64) : int {
    if (subgroup_size != 32l) {
        return COOPMAT_SDOT4
    }
    var cmode = coopmat_device_mode(has_cm, has_cm2, subgroup_size)
    if (has_cm) {
        let mode = g_env_vulkan.coopmat
        if (mode == "sdot4") {
            cmode = 0
        } elif (mode == "f16") {
            cmode = 1
        } elif (mode == "int8") {
            cmode = 2
        } elif (mode == "mm") {
            cmode = 3
        } elif (mode == "cm2" && has_cm2) {
            cmode = 4
        }
    }
    if (g_coopmat_mode_force >= 0) {
        cmode = has_cm ? g_coopmat_mode_force : 0
    }
    if (cmode == 4 && !has_cm2) {
        cmode = 3   // forced/requested cm2 without the extension: mm
    }
    return cmode
}

struct VkHeapInfo {
    budget : int64   // the room's current budget (0 = no VK_EXT_memory_budget): the largest device-local heap's, every heap's on an integrated device
    used : int64
    size : int64
    integrated : bool   // the room spans every heap (`heap_room`)
    os_budget : int64   // the OS video memory manager's ceiling for this process (0 = no OS answer: not Windows, no LUID, query failed)
    os_usage : int64    // ... what this process holds now
    os_system : int64   // ... what every process holds on the adapter (the desktop's footprint is system minus usage)
    os_shared : int64   // ... and the system memory the adapter maps for every process (host-visible buffers, demoted planes)
}

//! one memory heap as the room arithmetic reads it: its size, the live budget and usage where VK_EXT_memory_budget answers (0 otherwise), and whether it is device-local
struct public HeapRow {
    size : int64
    budget : int64
    used : int64
    device_local : bool
}

//! the room a plan sizes against from the device's heaps; all zero on a discrete card with no device-local heap
[arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-plan-room")]
def heap_room(integrated, has_budget : bool; heaps : array<HeapRow>) : tuple<size : int64; budget : int64; used : int64> {
    if (integrated) {
        var size = 0l
        var budget = 0l
        var used = 0l
        for (h in heaps) {
            size += h.size
            budget += h.budget
            used += h.used
        }
        return (size = size, budget = budget, used = used)
    }
    var best = -1
    for (i in range(length(heaps))) {
        if (!heaps[i].device_local) continue
        if (best < 0 || (has_budget ? heaps[i].budget > heaps[best].budget : heaps[i].size > heaps[best].size)) {
            best = i
        }
    }
    if (best < 0) return (size = 0l, budget = 0l, used = 0l)
    return (size = heaps[best].size, budget = heaps[best].budget, used = heaps[best].used)
}

def query_heap_info(phys : VkPhysicalDevice) : VkHeapInfo {
    var r = VkHeapInfo()
    // heap SIZE needs no extension — only the live budget/usage ride VK_EXT_memory_budget
    let has_budget = device_extension_available(phys, "VK_EXT_memory_budget")
    var mb = VkPhysicalDeviceMemoryBudgetPropertiesEXT()   // sType pre-filled by the ctor
    var mp2 = VkPhysicalDeviceMemoryProperties2()
    if (has_budget) {
        mp2.pNext = unsafe(addr<void?>(mb))
    }
    vkGetPhysicalDeviceMemoryProperties2(phys, mp2)
    var pdp : VkPhysicalDeviceProperties
    vkGetPhysicalDeviceProperties(phys, pdp)
    r.integrated = pdp.deviceType == VkPhysicalDeviceType.INTEGRATED_GPU
    let heaps <- [for (i in range(int(mp2.memoryProperties.memoryHeapCount)));
        HeapRow(size = int64(mp2.memoryProperties.memoryHeaps[i].size),
            budget = has_budget ? int64(mb.heapBudget[i]) : 0l,
            used = has_budget ? int64(mb.heapUsage[i]) : 0l,
            device_local = mp2.memoryProperties.memoryHeaps[i].flags.device_local)]
    let room = heap_room(r.integrated, has_budget, heaps)
    r.size = room.size
    if (room.budget > 0l) {
        r.budget = room.budget
        r.used = room.used
    }
    let os = os_video_memory(phys)
    r.os_budget = int64(os.budget)
    r.os_usage = int64(os.usage)
    r.os_system = int64(os.adapter_dedicated)
    r.os_shared = int64(os.adapter_shared)
    return r
}

//! The OS's video memory numbers right now, in bytes (all 0 = no OS answer): this process's dedicated
//! ceiling, what it holds, what every process holds on the adapter, the system memory the adapter maps -
//! the resident plan's auto arm sizes against them on Windows, and the demotion check reads them.
def vk_os_memory_now() : tuple<budget : int64; usage : int64; adapter_dedicated : int64; adapter_shared : int64> {
    if (g_gpu == null || !g_gpu.os_budget_known) {   //! the dry walk reads the same room the live load plans against
        return (budget = 0l, usage = 0l, adapter_dedicated = 0l, adapter_shared = 0l)
    }
    let os = os_video_memory(g_gpu.phys)
    return (budget = int64(os.budget), usage = int64(os.usage), adapter_dedicated = int64(os.adapter_dedicated), adapter_shared = int64(os.adapter_shared))
}

var private g_demotion_said = false
var private g_demotion_ticks = 0l   // the last check's clock
let private DEMOTION_SLACK = 536_870_912l   // shared growth the check ignores: transient staging, the desktop's own drift
let private DEMOTION_PERIOD_US = 1_000_000   // the counter query costs milliseconds - once a second, never per prefill of a small model

//! Log once when the adapter's shared usage has grown past the desktop's baseline and our own
//! host-visible buffers - the manager has then demoted our planes to system memory, and every
//! weight read runs at PCIe speed with no error.
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-plan-room")]
def vk_demotion_check(site : string) {
    if (g_demotion_said || (g_demotion_ticks != 0l && get_time_usec(g_demotion_ticks) < DEMOTION_PERIOD_US)) {
        return
    }
    g_demotion_ticks = ref_time_ticks()   // clock: control - the once-a-second rate limit, never a reported figure
    let os = vk_os_memory_now()
    let demoted = os.adapter_shared - g_gpu.os_shared_base - g_gpu.host_bytes
    if (os.budget > 0l && demoted > DEMOTION_SLACK) {
        g_demotion_said = true
        to_log(LOG_WARNING, "dasLLAMA vulkan tier: {site}: about {demoted / 1_000_000l} MB of this process's planes sit in system memory (the adapter maps {os.adapter_shared / 1_000_000l} MB of it, {os.adapter_dedicated / 1_000_000l} MB dedicated held by every process) - the driver demoted them and decode runs at PCIe speed; close other GPU applications, or pin DASLLAMA_GPU_VRAM_MB lower\n")
    }
}

// The pre-carve weight cap, shared by vk_moe_init and the DlimConfiguration source. Env wins
// outright (=0 pins WEIGHT_CAP — the misreporting-driver hatch); auto derives from heap SIZE, a
// hardware constant — same number every run. Transient pressure is the resident plan's headroom.
def resolve_weight_cap(heap : VkHeapInfo) : int64 {
    let vram_mb = gpu_want_vram_mb()
    if (vram_mb > 0l) {
        return vram_mb * 1_000_000l
    }
    if (is_some(g_env_gpu.gpu_vram_mb)) {
        return WEIGHT_CAP
    }
    if (heap.size > 0l) {
        // whole heap minus the desktop's leave-behind — the same term the demotion-cliff
        // warning trusts, so a 16GB card caps at ~14GB instead of the old hardcoded 4.2
        return max(heap.size - DESKTOP_RESERVE, 0l)
    }
    return WEIGHT_CAP
}

// The stream-slot carve, derived AT READ TIME — g_gpu.weight_budget stores the UNCARVED cap.
// Init-time carving was timing-dependent (a capability probe can init the device BEFORE the
// loader reports its slot need), which made a dry bake's plan diverge from the live walk's.
def carved_budget : int64 {
    var r = g_gpu.weight_budget - vk_others_dev_bytes()
    if (gpu_want_moe_stream() != 0l) {
        let need = moe_gpu_stream_need()
        if (need > 0l) {
            r -= int64(stream_slot_count()) * need
        } elif (gpu_want_moe_stream() > 0l) {
            r -= STREAM_RESERVE
        }
    }
    r -= moe_gpu_dat_need()
    return max(r, 0l)
}

//! The streamed-prefill slot count: two (compute on one while the transfer queue fills the other)
//! on the whole-group rail; ONE where the split can engage (the knob on, a cm2 device), whose on-demand
//! partial copies never prefetch - a device the split cannot serve keeps both.
def stream_slot_count : int => gpu_want_moe_split() && g_gpu != null && g_gpu.has_coopmat2 && g_gpu.coopmat_mode == COOPMAT_CM2 ? 1 : 2

var g_vk_dry_want = false
var g_vk_dry_cfg = DlimVulkanConfig()

var private g_mvk_env_armed = false

//! Arm MoltenVK's env BEFORE the first volkInitialize anywhere — MVK_CONFIG_* is read into a
//! process global at first access, so a write after any instance creation is invisible. The
//! argument-buffers default silently loses batch-tile stores (KhronosGroup/MoltenVK#2793).
def vk_arm_moltenvk_env {
    return if (g_mvk_env_armed)
    g_mvk_env_armed = true
    if (is_none(g_env_mvk.use_metal_argument_buffers)) {   // an explicit user value wins
        set_env_variable("MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS", "0")
    }
}

//! the ReBAR memory type - device-local, host-visible and host-coherent on a heap past the 256 MiB legacy BAR window (the 1 GiB test) - or -1 where the device exposes none
def private rebar_memory_type(phys : VkPhysicalDevice) : int {
    var rmp : VkPhysicalDeviceMemoryProperties
    vkGetPhysicalDeviceMemoryProperties(phys, rmp)
    for (i in range(int(rmp.memoryTypeCount))) {
        let fl = rmp.memoryTypes[i].propertyFlags
        if (fl.device_local && fl.host_visible && fl.host_coherent
                && int64(rmp.memoryHeaps[int(rmp.memoryTypes[i].heapIndex)].size) > 1_073_741_824l) {
            return i
        }
    }
    return -1
}

//! one Vulkan extension, feature set or device limit the tier keys a route on: whether this device
//! carries it (the probe the tier's arming reads), the knob that holds the route off, and what rides on it
struct public VkExtEntry {
    name : string       //! the extension, or the core feature set or limit in the spec's words
    present : bool      //! the device carries it - the extension with its feature bits, or the limit clears
    knob : string       //! the env knob that turns the route off, "" when none
    off : bool          //! the knob holds the route off on this run
    rides : string      //! what the tier does with it, and what serves without it
}

[arch(at="../ARCHITECTURE_GPU_VULKAN.md#vk-extension-roster")]
def public vk_ext_roster(phys : VkPhysicalDevice) : array<VkExtEntry> {
    let sgw = vk_subgroup_width(phys)
    let want = g_env_vulkan.vk_subgroup
    var props : VkPhysicalDeviceProperties
    vkGetPhysicalDeviceProperties(phys, props)
    let has_cm = cooperative_matrix_supported(phys)
    let has_cm2 = has_cm && cooperative_matrix2_supported(phys)
    let sm = query_sm_count(phys)
    let amd_cu = query_amd_cu_count(phys)
    return <- [
        VkExtEntry(name = "the 8/16-bit storage set (storageBuffer16BitAccess, storageBuffer8BitAccess, shaderFloat16, shaderInt8, shaderInt16)",
            present = storage_8_16_supported(phys),
            rides = "the f16 and int8 SSBO members every kernel reads; the tier is disabled without it"),
        VkExtEntry(name = "compute subgroup ops (basic, arithmetic, shuffle, ballot) at subgroupSize 32 or more",
            present = subgroup_compute_ops_supported(phys) && sgw.width >= 32u,
            rides = "the lane reductions of every quant kernel ({int(sgw.width)} on this device); the tier is disabled without it"),
        VkExtEntry(name = "subgroupSizeControl at {want} lanes over the device's {int(sgw.own)} (Vulkan 1.3)",
            present = want > 0l && uint(want) != sgw.own && compute_subgroup_size_pinnable(phys, uint(want)),
            knob = "DASLLAMA_VK_SUBGROUP", off = want <= 0l,
            rides = "every class pipeline pinned at that width: the coopmat tiles, the h128 attention twin, the tower tiles and the QSA indexer's selection in parts on a wave64 RDNA device; a device already at it pins nothing, and one that cannot pin serves the sdot4 tiles and the scalar attention"),
        VkExtEntry(name = "VK_KHR_shader_integer_dot_product", present = integer_dot_product_supported(phys),
            rides = "the sdot4 integer tiles and the quant dot kernels; the tier is disabled without it"),
        VkExtEntry(name = "VK_KHR_cooperative_matrix", present = has_cm,
            rides = "the KHR f16 and int8 tiles (the mm mode), the resident MoE block's expert pieces in mm mode, the KHR flash tile and its sink stamps, the KHR f16 GEMM off cm2 (at subgroup 32), the h128 attention twin (at subgroup 32, an f16 or f32 K/V mirror), the tower driver's KHR route (the vision, whisper-class and GigaAM's rotary FastConformer and Zapformer bidirectional flash tiles, the qwen25v f16 GEMM off cm2 and the audio fronts' f16 GEMMs - the conv stems, the qwen3a, canary and GigaAM fronts), the TTS seats' f16 tile off cm2 (the StyleTTS2 decoder and generator convs, at subgroup 32), the TTS seats' stored conv leaves on the KHR quant tiles off cm2 (the 128 column), and the per-layer-embedding window projection's f16 tile off cm2 (at subgroup 32, dim and rows 16-multiples), and the window chain's chunked deltanet scan (at subgroup 32); without it the sdot4 tiles and the chunked attention serve, a resident MoE's routed block rides the Q8-fed chain, the tower driver declines `device` off cm2, the TTS decoder convs and the seats' stored conv leaves ride the f32-exact tile, the per-layer-embedding window projection rides the router GEMV, and the deltanet scan runs a token at a time"),
        VkExtEntry(name = "VK_NV_cooperative_matrix2 (workgroup scope, flexible dimensions, tensor addressing, block loads, bufferDeviceAddress)",
            present = has_cm2,
            rides = "the cm2 decode-in-load prefill tiles, the served default, the TTS seats' stored conv leaves on those tiles (the 128 column), and the per-layer-embedding window projection's f16 tile (dim a multiple of the small f16 GEMM's eight 64-deep chunks, else the router GEMV); without it the KHR tiles serve, the projection on the KHR f16 tile where that fits and on the router GEMV where none does (DASLLAMA_COOPMAT picks a mode by name)"),
        VkExtEntry(name = "VK_NV_cooperative_matrix2 reductions, conversions and per-element operations",
            present = has_cm2 && cooperative_matrix2_fa_supported(phys),
            knob = "DASLLAMA_COOPMAT", off = resolve_coopmat_mode(has_cm, has_cm2, int64(sgw.width)) != COOPMAT_CM2,
            rides = "the cm2 flash-attention stamps, on a device created in cm2 mode, and the tower driver's cm2 route (the vision, whisper-class and GigaAM's rotary FastConformer and Zapformer bidirectional flash tiles, and the GigaAM fronts' f16 GEMMs); without them the KHR flash tile serves at subgroup 32, the h128 twin and the chunked attention tiles where it declines, and the tower driver takes its KHR route"),
        VkExtEntry(name = "VK_NV_cooperative_matrix_decode_vector", present = has_cm2 && cooperative_matrix2_decode_vector_supported(phys),
            knob = "DASLLAMA_VK_DECVEC", off = !g_env_vulkan.vk_decvec || resolve_coopmat_mode(has_cm, has_cm2, int64(sgw.width)) != COOPMAT_CM2,
            rides = "the cm2 tiles' four-wide decode callback; without it the scalar callback serves and a MoE prefill window runs about half again as long"),
        VkExtEntry(name = "VK_NV_shader_sm_builtins", present = device_extension_available(phys, "VK_NV_shader_sm_builtins") && sm > 0,
            rides = "the SM count the dense tile pick, the tower f16 GEMM's column pick (`f16_cm2_col`: the s or the m column by their wave cost), split-k and the decode attention's partials plane read ({sm} here) - past four pieces the token command records a wide twin at eight; without it the l tile serves every dense GEMM, the tower f16 GEMM takes the m column past 64 rows, nothing splits k and the attention stays at four pieces"),
        VkExtEntry(name = "VK_AMD_shader_core_properties2", present = amd_cu > 0,
            knob = "DASLLAMA_VK_ATTN_WAVE", off = g_env_vulkan.vk_attn_wave > 0l,
            rides = "the active compute units an AMD device reports ({amd_cu} here), the decode attention's wave of workgroups on a device that reports no SM count; with neither count a wave of 16 workgroups serves"),
        VkExtEntry(name = "timelineSemaphore (Vulkan 1.2)", present = timeline_semaphore_supported(phys),
            knob = "DASLLAMA_VK_XFERQ", off = !g_env_vulkan.vk_xferq,
            rides = "the transfer queue that overlaps streamed weight copies with compute and lands the resident commands' rows behind a compute-timeline wait - the token command's logits and picks (or, for a sampled stream, the selection's four planes), the NextN draft's and the same-slab verify's, and the carry row every one of them lands beside; the per-expert chain's copies into the ring and the hot pool's DMA fill of a decode step's misses (DASLLAMA_GPU_HOT_DMA) ride it too; without it the compute timeline stands alone, the copies ride the compute queue, each command copies its own landing under its fence, and the pool's misses take the host fill"),
        VkExtEntry(name = "maxComputeWorkGroupInvocations of 1024 or more", present = props.limits.maxComputeWorkGroupInvocations >= 1024u,
            rides = "the classifier tail's selection kernel, a 1024-thread workgroup a row ({int(props.limits.maxComputeWorkGroupInvocations)} here): a sampled stream's step lands its rows' survivors instead of the rows; and the silero VAD's recurrence (`TowerVadLstm`, one 1024-thread workgroup walks every chunk); and the decode rows' residual step, a row on 1024 lanes (`cls_ar_w`); and, at subgroup 32, the QSA indexer's selection in parts past 32768 positions (`QsaSelectPartsT`); without it every step lands its rows, the VAD declines `device` to the CPU, the residual step keeps its 256-lane stamp and the indexer selects on one 256-thread workgroup a row"),
        VkExtEntry(name = "computeFullSubgroups (subgroupSizeControl, Vulkan 1.3)", present = compute_full_subgroups_supported(phys),
            knob = "DASLLAMA_VK_FULLSG", off = !g_env_vulkan.vk_fullsg,
            rides = "full subgroups on the one-dimensional workgroups, an A/B arm off by default"),
        VkExtEntry(name = "shaderInt64", present = shader_int64_supported(phys),
            rides = "the n-gram side input's gather on the device, whose hash takes a 64-bit remainder; the host gathers without it"),
        VkExtEntry(name = "VK_EXT_memory_budget", present = device_extension_available(phys, "VK_EXT_memory_budget"),
            rides = "the live heap budget and usage the resident plan sizes against - one device-local heap's on a discrete card, every heap's summed on an integrated device; without it the plan reads the heap size"),
        VkExtEntry(name = "a host-visible, host-coherent memory type on a heap that is not device-local (the integrated device's host heap)", present = uma_spill_type(phys, 0xFFFFFFFFu) >= 0,
            rides = "a device buffer the device-local heap refuses on an integrated device takes it, the same DRAM; without it such an allocation fails"),
        VkExtEntry(name = "VK_EXT_external_memory_host", present = external_memory_host_supported(phys),
            knob = "DASLLAMA_VK_IMPORT", off = !g_env_vulkan.vk_import,
            rides = "the stream mirrors import the mapped image instead of pinned copies; without it the copy path serves"),
        VkExtEntry(name = "VK_EXT_memory_priority (with VK_EXT_pageable_device_local_memory)", present = memory_priority_supported(phys),
            knob = "DASLLAMA_VK_MEMPRIO", off = !g_env_vulkan.vk_memprio,
            rides = "priority tags on every device allocation, an A/B arm off by default - on the WDDM driver the tagged weights become the pageable set"),
        VkExtEntry(name = "a ReBAR memory type (device-local, host-visible, host-coherent past the 256 MiB window)", present = rebar_memory_type(phys) >= 0,
            knob = "DASLLAMA_VK_REBAR", off = !g_env_vulkan.vk_rebar,
            rides = "uploads write straight into VRAM; without it every upload stages through host memory"),
        VkExtEntry(name = "maxStorageBufferRange", present = props.limits.maxStorageBufferRange > 0u,
            rides = "one side of a whole-model driver's K/V mirror slab - a contiguous run of attention layers - binds as one range ({int(props.limits.maxStorageBufferRange >> 20u)} MiB here): every stream's region shares it, so the region count divides each stream's context, and the widest layer's rows bound it; a layer past it declines the driver, and the load fails; a hyper-connection model's mixer inject rows, norm rows and window panels bind as one range each, and past it the driver declines and the load fails, and a routed layer's hot expert pool binds each plane as one range and keeps its experts on the host past it; the tower driver (the vision and audio towers, the audio fronts and the VAD) binds a tower's gathered weights, its largest scratch buffer, canary's rel table and the VAD's slab as one range each, and declines `shape` past it; the transducer seat (`register_rnnt_gpu`'s Vulkan decode) binds its weight planes and per-clip planes as one range each, and declines `shape` past it; the TTS seats bind each weight slab and each scratch slot as one range and decline a slot past it (the Pocket codec's column slots at a long chunk); a model family's driver over `dasllama_vulkan_mul` refuses at load a weight plane, a layer's keys or the streams' states past it"),
        VkExtEntry(name = "minStorageBufferOffsetAlignment dividing {RAIL_META_ALIGN} B",
            present = props.limits.minStorageBufferOffsetAlignment > 0ul && RAIL_META_ALIGN % int64(props.limits.minStorageBufferOffsetAlignment) == 0l,
            rides = "the whisper decoder's GEMV records, each bound as a view of the schedule plane at a {RAIL_META_ALIGN}-byte multiple ({int64(props.limits.minStorageBufferOffsetAlignment)} B here); without it the decoder declines `align`: a CPU image decodes on the CPU chain, a Vulkan image refuses by name; `dasllama_vulkan_mul` serves no card without it"),
        VkExtEntry(name = "maxComputeSharedMemorySize of {int(ROW_SLAB_SMALL_WG_BYTES)} B or more", present = props.limits.maxComputeSharedMemorySize >= ROW_SLAB_SMALL_WG_BYTES,
            knob = "DASLLAMA_VK_WG_CAP", off = props.limits.maxComputeSharedMemorySize >= ROW_SLAB_SMALL_WG_BYTES && vk_wg_cap(props.limits.maxComputeSharedMemorySize, g_env_vulkan.vk_wg_cap) < ROW_SLAB_SMALL_WG_BYTES,
            rides = "the row slabs of the add+rms family and the prefill-attention prep ({int(props.limits.maxComputeSharedMemorySize)} B here): their 8192-float stamps at {int(ROW_SLAB_WG_BYTES)} B or more, their {RDEC_AR_SMALL_DIM}-float twins under it; without either the whole-model driver's arm refuses the device and the load fails"),
        VkExtEntry(name = "VK_NV_cooperative_vector", present = cooperative_vector_supported(phys),
            rides = "enabled on the device; no kernel reads it yet"),
        VkExtEntry(name = "VK_KHR_portability_enumeration (instance)", present = instance_extension_available("VK_KHR_portability_enumeration"),
            rides = "the MoltenVK instance opt-in; a native driver needs none")]
}

[arch(at="../ARCHITECTURE_GPU_VULKAN.md#vk-extension-roster")]
def private vk_log_ext_roster {
    var inscope roster <- vk_ext_roster(g_gpu.phys)
    for (e in roster) {
        let state = !e.present ? "absent" : (empty(e.knob) ? "present" : (e.off ? "present, off (knob {e.knob})" : "present, on (knob {e.knob})"))
        to_log(LOG_INFO, "dasLLAMA vulkan tier: ext {e.name}: {state} - {e.rides}\n")
    }
}

// SM count via VK_NV_shader_sm_builtins (NVIDIA-only, like cm2 itself) — the occupancy input
// the cm2 tile/split heuristics divide by; 0 keeps both off (l-tile always, no split-k)
def private query_sm_count(phys : VkPhysicalDevice) : int {
    if (!device_extension_available(phys, "VK_NV_shader_sm_builtins")) {
        return 0
    }
    var sp = VkPhysicalDeviceShaderSMBuiltinsPropertiesNV()
    var p2 = VkPhysicalDeviceProperties2()
    p2.pNext = unsafe(addr<void?>(sp))
    vkGetPhysicalDeviceProperties2(phys, p2)
    return int(sp.shaderSMCount)
}

//! the compute units an AMD device reports active (VK_AMD_shader_core_properties2); 0 where it reports none
def private query_amd_cu_count(phys : VkPhysicalDevice) : int {
    if (!device_extension_available(phys, "VK_AMD_shader_core_properties2")) {
        return 0
    }
    var cp = VkPhysicalDeviceShaderCoreProperties2AMD()
    var p2 = VkPhysicalDeviceProperties2()
    p2.pNext = unsafe(addr<void?>(cp))
    vkGetPhysicalDeviceProperties2(phys, p2)
    return int(cp.activeComputeUnitCount)
}

//! the queues the process's device asks of each family: a context takes the next one round robin, and contexts past the count
//! share a queue, every submit to it under the holder's lock (`vk_queue_submit_locked`)
let VK_DEVICE_QUEUES = 8u

def private vk_timelines_on : bool => g_gpu.has_coopmat && timeline_semaphore_supported(g_gpu.phys)

//! the device-level answers every context reads off the physical device: the families, the cooperative-matrix modes, the
//! SM count; false where the device lacks the storage set the tier needs
def private vk_device_flags : bool {
    if (!storage_8_16_supported(g_gpu.phys) || !subgroup_compute_ops_supported(g_gpu.phys)
            || !integer_dot_product_supported(g_gpu.phys)) {
        to_log(LOG_ERROR, "dasLLAMA vulkan tier: device lacks the 8/16-bit SSBO storage set (incl. shaderInt16), compute subgroup ops, or shaderIntegerDotProduct - tier disabled\n")
        return false
    }
    g_gpu.fam = select_graphics_queue_family(g_gpu.phys)
    // coopmat requested whenever supported — the fa twin needs it even in sdot4 GEMM mode
    g_gpu.has_coopmat = cooperative_matrix_supported(g_gpu.phys)
    g_gpu.has_coopmat2 = g_gpu.has_coopmat && cooperative_matrix2_supported(g_gpu.phys)
    g_gpu.has_int64 = shader_int64_supported(g_gpu.phys)
    g_gpu.coopmat_mode = resolve_coopmat_mode(g_gpu.has_coopmat, g_gpu.has_coopmat2, int64(vk_subgroup_width(g_gpu.phys).width))
    // the mode conjunct stays: a device created off cm2 mode (`DASLLAMA_COOPMAT=mm`) enables no coopmat2 extension, and the feature probe alone would say yes
    g_gpu.has_coopmat2_fa = g_gpu.has_coopmat2 && g_gpu.coopmat_mode == COOPMAT_CM2 && cooperative_matrix2_fa_supported(g_gpu.phys)
    g_gpu.decvec_on = g_gpu.has_coopmat2 && g_gpu.coopmat_mode == COOPMAT_CM2 && g_env_vulkan.vk_decvec && cooperative_matrix2_decode_vector_supported(g_gpu.phys)
    g_gpu.sm_count = query_sm_count(g_gpu.phys)
    let amd_cu = query_amd_cu_count(g_gpu.phys)
    g_gpu.attn_wave = vk_attn_wave(g_gpu.sm_count, amd_cu, g_env_vulkan.vk_attn_wave)
    to_log(LOG_INFO, "dasLLAMA vulkan tier: the decode attention's wave is {g_gpu.attn_wave} workgroups (SM count {g_gpu.sm_count}, AMD compute units {amd_cu}, pin {g_env_vulkan.vk_attn_wave})\n")
    g_gpu.has_bda = g_gpu.has_coopmat2 && g_gpu.coopmat_mode == COOPMAT_CM2
    return true
}

//! The process's device made by this context, under the holder's lock: the instance, the device on the families the tier
//! reads, `VK_DEVICE_QUEUES` queues asked of each, the loader's device table loaded once, the handles published
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-shared-device")]
def private vk_device_create : bool {
    g_gpu.instance <- create_instance("dasLLAMA vulkan tier", make_api_version(1u, 3u, 0u))
    volkLoadInstance(boost_value_to_vk(g_gpu.instance))
    g_gpu.phys = select_physical_device(g_gpu.instance)
    return false if (!vk_device_flags())
    // dedicated transfer family: streamed copies overlap compute (DASLLAMA_VK_XFERQ=0 = bisect hatch)
    var xfam = -1
    if (vk_timelines_on() && g_env_vulkan.vk_xferq) {
        xfam = select_transfer_queue_family(g_gpu.phys)
    }
    set_device_queue_ask(VK_DEVICE_QUEUES)
    if (g_gpu.has_coopmat2 && g_gpu.coopmat_mode == COOPMAT_CM2) {
        // #77's creator: coopmat2 + BDA + vulkanMemoryModel + the query-then-enable extras
        g_gpu.device <- create_device_storage_8_16_int_dot_coopmat2(g_gpu.phys, g_gpu.fam, xfam, g_env_vulkan.vk_decvec)
        to_log(LOG_INFO, "dasLLAMA vulkan tier: Q8_0 prefill on NV_coopmat2 tensor tiles (decode-in-load, {g_gpu.sm_count} SMs; DASLLAMA_COOPMAT=mm restores the mul_mm tiles)\n")
    } elif (g_gpu.has_coopmat) {
        g_gpu.device <- create_device_storage_8_16_int_dot_coopmat(g_gpu.phys, g_gpu.fam, xfam)
        if (g_gpu.coopmat_mode != 0) {
            let cm_name = g_gpu.coopmat_mode == 1 ? "f16" : (g_gpu.coopmat_mode == 2 ? "int8" : "mul_mm L-tile")
            to_log(LOG_INFO, "dasLLAMA vulkan tier: Q8_0 prefill on {cm_name} cooperative-matrix tiles (DASLLAMA_COOPMAT picks the family)\n")
        }
    } else {
        g_gpu.device <- create_device_storage_8_16_int_dot(g_gpu.phys, g_gpu.fam)
    }
    volkLoadDevice(dev_raw())
    let nq = device_queue_count(g_gpu.phys, g_gpu.fam)
    let nxq = xfam >= 0 ? device_queue_count(g_gpu.phys, uint(xfam)) : 0u
    set_device_queue_ask(1u)
    vk_shared_device_publish(g_gpu.instance._vk, unsafe(reinterpret<uint64>(g_gpu.phys)), g_gpu.device._vk, g_gpu.fam, nq, xfam >= 0 ? uint(xfam) : 0u, nxq)
    return true
}

//! The process's device borrowed by this context: the handles the creator published, never deleted here - the last context
//! out destroys them (`vk_shared_device_release`)
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-shared-device")]
def private vk_device_borrow(device : uint64) {
    g_gpu.instance._vk = vk_shared_instance()
    g_gpu.phys = unsafe(reinterpret<VkPhysicalDevice>(vk_shared_physical_device()))
    g_gpu.device._vk = device
    verify(vk_device_flags(), "dasLLAMA vulkan tier: the process's device answers its flags for the context that made it")
}

var private g_vk_mac_said = false

//! why the Vulkan home declines on this host before any probe, "" where it may probe: macOS declines unless
//! DASLLAMA_VK_MAC asks (MoltenVK is not a serving home - the Mac build carries the module so its sources compile)
def public vulkan_host_decline : string {
    if (get_platform_name() == "darwin" && !g_env_vulkan.vk_mac) {
        return "Vulkan on macOS is not a serving home (MoltenVK) - DASLLAMA_VK_MAC=1 probes it anyway"
    }
    return ""
}

var private g_vk_probed = false
var private g_vk_why = ""

//! why this process has no Vulkan device to serve on, "" where it has one; probed once a context. `vk_moe_init` panics on a box
//! with a loader and no driver, so a caller no arm stands behind asks here first
def public vulkan_absent : string {
    if (!g_vk_probed) {
        g_vk_probed = true
        g_vk_why = probe_vulkan()
    }
    return g_vk_why
}

def private probe_vulkan : string {
    if (vk_shared_device() != 0ul) return ""   //! another context made the process's device: no probe instance, no table reload
    let host_why = vulkan_host_decline()
    return host_why if (!empty(host_why))
    vk_arm_moltenvk_env()   // must precede the FIRST volkInitialize — MVK config latches at ICD load
    // raw calls, not boost creators — those panic on failure instead of reporting absence
    if (volkInitialize() != 0) return "no vulkan loader (volkInitialize failed)"
    var ci = VkInstanceCreateInfo()
    // portability drivers (MoltenVK) reject a bare vkCreateInstance — same opt-in as boost's create_instance
    var exts : array<string>
    if (instance_extension_available("VK_KHR_portability_enumeration")) {
        exts |> push("VK_KHR_portability_enumeration")
        ci.flags.enumerate_portability_khr = true
        ci.enabledExtensionCount = 1u
        ci.ppEnabledExtensionNames = unsafe(addr<void?>(exts[0]))
    }
    var inst : VkInstance
    let cr = vkCreateInstance(ci, null, inst)
    if (cr != VkResult.SUCCESS) return "vkCreateInstance refused ({cr})"
    volkLoadInstance(inst)
    var count = 0u
    vkEnumeratePhysicalDevices(inst, count, null)
    vkDestroyInstance(inst, null)
    return count > 0u ? "" : "vulkan loader present but 0 physical devices"
}

//! the settings that swap the kernels a race times or wait between them, each with its value (a folder's as its hash)
def private vk_kernel_swaps : array<string> {
    let env & = unsafe(g_env_vulkan)
    let unset = VulkanEnv()
    let matrix = g_coopmat_mode_force >= 0 ? "{g_coopmat_mode_force}" : env.coopmat
    return <- [for (line, set in ["DASLLAMA_COOPMAT={matrix}", "DASLLAMA_VK_DECVEC={env.vk_decvec}", "DASLLAMA_VK_SUBGROUP={env.vk_subgroup}",
            "DASLLAMA_VK_FULLSG={env.vk_fullsg}", "DASLLAMA_VK_SPV_OVERRIDE={hash(env.vk_spv_override)}", "DASLLAMA_VK_WG_CAP={env.vk_wg_cap}",
            "DASLLAMA_VK_HAZARD_PARANOID={env.vk_hazard_paranoid}"],
        [!empty(matrix) && matrix != "auto", env.vk_decvec != unset.vk_decvec, env.vk_subgroup != unset.vk_subgroup, env.vk_fullsg != unset.vk_fullsg,
            env.vk_spv_override != unset.vk_spv_override, env.vk_wg_cap != unset.vk_wg_cap, env.vk_hazard_paranoid != unset.vk_hazard_paranoid]);
        line; where set]
}

//! ... in a line, "" = none is set: what is raced under one is that setting's and not the card's
def vk_kernel_settings : string => join(vk_kernel_swaps(), ", ")

//! the card, its driver, the sources of its kernels and the settings that swap them: what a race's result holds for. The device is up
def vk_card : string {
    if (empty(g_gpu.card)) {
        var inscope words <- [g_gpu.name, "driver {g_gpu.driver:d}", vulkan_kernel_sources_digest()]
        words |> push_from(vk_kernel_swaps())
        g_gpu.card = card_line(words)
    }
    return g_gpu.card
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-class-pipeline-build"), arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def vk_moe_init : bool {
    if (g_init_failed) {   // checked FIRST: a partially-built g_gpu must never report ready
        return false
    }
    if (g_gpu != null) {
        return true
    }
    if (g_vk_dry_want) {
        // DlimVulkanConfig numbers feed the SAME arithmetic — a dry bake cannot drift from live
        if (g_vk_dry_cfg.subgroup_size < 32) {
            to_log(LOG_ERROR, "dasLLAMA vulkan tier: config subgroupSize {g_vk_dry_cfg.subgroup_size} < 32 - bake declined\n")
            g_init_failed = true
            return false
        }
        g_gpu = new GpuState()
        g_gpu.dry = true
        g_gpu.coopmat_mode = g_vk_dry_cfg.coopmat_mode
        g_gpu.has_coopmat = g_vk_dry_cfg.coopmat_mode > 0
        g_gpu.has_coopmat2 = g_vk_dry_cfg.coopmat_mode == COOPMAT_CM2
        g_gpu.rows_per_wg = int64((WG_X + uint(g_vk_dry_cfg.subgroup_size) - 1u) / uint(g_vk_dry_cfg.subgroup_size))
        g_gpu.subgroup_size = int64(g_vk_dry_cfg.subgroup_size)
        g_gpu.msr = g_vk_dry_cfg.max_storage_range
        g_gpu.weight_budget = g_vk_dry_cfg.vram_mb * 1_000_000l
        vk_mint_dry_adopt()
        return true
    }
    let host_why = vulkan_host_decline()
    if (!empty(host_why)) {
        if (!g_vk_mac_said) {
            g_vk_mac_said = true
            to_log(LOG_INFO, "dasLLAMA vulkan tier: {host_why}\n")
        }
        return false
    }
    if (!g_vk_mac_said && get_platform_name() == "darwin") {
        g_vk_mac_said = true
        to_log(LOG_INFO, "dasLLAMA vulkan tier: Vulkan on macOS probed as asked (DASLLAMA_VK_MAC=1)\n")
    }
    g_init_failed = true   // cleared only on full success
    let t0 = ref_time_ticks()
    vk_arm_moltenvk_env()
    if (volkInitialize() != 0) {
        to_log(LOG_ERROR, "dasLLAMA vulkan tier: no Vulkan loader\n")
        return false
    }
    g_gpu = new GpuState()
    set_stream_pinned_fns(STREAM_HOME_VULKAN, @@vk_pinned_alloc, @@vk_pinned_free)   // the expert cache's pinned memory is this tier's host-cached buffers
    g_gpu.owner_ctx = intptr(unsafe(addr(this_context())))
    //! one device a process: the first context creates it under the holder's lock, every other borrows it
    let borrowed = vk_shared_device_acquire()
    var ready = false
    if (borrowed != 0ul) {
        vk_device_borrow(borrowed)
        ready = true
    } else {
        try {
            ready = vk_device_create()
        } recover {
            vk_shared_device_abort()
            panic(this_context().last_exception)
        }
        if (!ready) {
            vk_shared_device_abort()
        }
    }
    return false if (!ready)
    g_gpu.holds_device = true
    let t_dev = get_time_usec(t0)
    let qi = vk_shared_queue_take(false)
    g_gpu.queue = get_device_queue(g_gpu.device, g_gpu.fam, qi)
    if (vk_timelines_on()) {
        var tci = VkSemaphoreTypeCreateInfo()
        tci.semaphoreType = VkSemaphoreType.TIMELINE
        tci.initialValue = 0ul
        var sci = VkSemaphoreCreateInfo()
        sci.pNext = unsafe(addr<void?>(tci))
        vk_check(vkCreateSemaphore(dev_raw(), sci, null, g_gpu.xfer_sem), null)
        vk_check(vkCreateSemaphore(dev_raw(), sci, null, g_gpu.cmp_sem), null)
    }
    let xfam = vk_shared_queue_count(true) > 0u ? int(vk_shared_queue_family(true)) : -1
    var xqi = 0u
    if (xfam >= 0) {
        xqi = vk_shared_queue_take(true)
        g_gpu.xfer_fam = xfam
        g_gpu.xfer_queue = get_device_queue(g_gpu.device, uint(xfam), xqi)
        var xpci : CommandPoolCreateInfo
        xpci.queueFamilyIndex = uint(xfam)
        xpci.flags.reset_command_buffer = true
        g_gpu.xfer_pool <- create_command_pool(g_gpu.device, xpci)
        g_gpu.xfer_cmd = alloc_cmd_in(g_gpu.xfer_pool)
    }
    let how = borrowed != 0ul ? "borrows" : "made"
    let xq = xfam >= 0 ? ", transfer queue {xqi} of {vk_shared_queue_count(true)} (family {xfam})" : ""
    to_log(LOG_INFO, "dasLLAMA vulkan tier: this context {how} the process's device ({vk_shared_device_refs()} contexts hold it), compute queue {qi} of {vk_shared_queue_count(false)}{xq}\n")
    g_gpu.has_memprio = (g_gpu.has_coopmat && memory_priority_supported(g_gpu.phys)
        && g_env_vulkan.vk_memprio)
    if (g_gpu.has_memprio) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: memory-priority tags armed (DASLLAMA_VK_MEMPRIO=1 - the A/B arm)\n")
    }
    let sgw = vk_subgroup_width(g_gpu.phys)
    let sg = sgw.width
    if (sg < 32u) {
        // the gid-mapped quant kernels reduce with xor masks up to 16 (q8k amax spans 32 lanes)
        to_log(LOG_ERROR, "dasLLAMA vulkan tier: subgroupSize {sg} < 32 - tier disabled\n")
        return false
    }
    g_gpu.rows_per_wg = int64((WG_X + sg - 1u) / sg)   // = gl_NumSubgroups for our 1D workgroup
    g_gpu.subgroup_size = int64(sg)
    g_gpu.sg_pin = sg != sgw.own ? sg : 0u
    g_gpu.sg_own = sgw.own
    var pdp : VkPhysicalDeviceProperties
    vkGetPhysicalDeviceProperties(g_gpu.phys, pdp)
    g_gpu.max_wg_lanes = min(pdp.limits.maxComputeWorkGroupSize[0], pdp.limits.maxComputeWorkGroupInvocations)
    g_gpu.msr = int64(pdp.limits.maxStorageBufferRange)
    g_gpu.integrated = pdp.deviceType == VkPhysicalDeviceType.INTEGRATED_GPU
    g_gpu.vendor = pdp.vendorID
    g_gpu.driver = pdp.driverVersion
    unsafe {
        g_gpu.name = clone_string(reinterpret<string>(addr(pdp.deviceName[0])))
    }
    carve_out_rule(pdp.vendorID, pdp.deviceID)
    if (g_gpu.integrated) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: an integrated GPU - the prefill window submits one layer at a time (DASLLAMA_VK_CHUNK)\n")
    }
    g_gpu.max_wg_invocations = int64(pdp.limits.maxComputeWorkGroupInvocations)
    g_gpu.max_wg_count = int64(pdp.limits.maxComputeWorkGroupCount[0])
    g_gpu.storage_align = int64(pdp.limits.minStorageBufferOffsetAlignment)
    // env-vs-auto resolution shared with the DlimConfiguration source (resolve_weight_cap)
    let heap = query_heap_info(g_gpu.phys)
    g_gpu.weight_budget = resolve_weight_cap(heap)
    g_gpu.os_budget_known = heap.os_budget > 0l && heap.os_system > 0l
    g_gpu.os_shared_base = heap.os_shared
    if (g_gpu.os_budget_known) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: OS video memory: ceiling {heap.os_budget / 1_000_000l} MB for this process, {heap.os_system / 1_000_000l} MB dedicated held on the adapter by every process ({heap.os_usage / 1_000_000l} MB ours), {heap.os_shared / 1_000_000l} MB shared - the resident plan sizes against the room left\n")
    }
    if (heap.budget > 0l) {
        let vram_override = gpu_want_vram_mb() > 0l || is_some(g_env_gpu.gpu_vram_mb)
        // the honest cliff leaves 2GB of the raw heap for the desktop (6000MB healthy, 6803 demoted)
        let cliff = clamp(heap.budget - VRAM_RESERVE, 0l, heap.size - DESKTOP_RESERVE)
        if (vram_override && g_gpu.weight_budget > cliff) {
            to_log(LOG_WARNING, "dasLLAMA vulkan tier: DASLLAMA_GPU_VRAM_MB {g_gpu.weight_budget / 1000000l} MB is above the demotion cliff - WDDM will silently demote buffers to SysMem (act-role collapse); lower it to <= {cliff / 1000000l} MB\n")
        }
        to_log(LOG_INFO, "dasLLAMA vulkan tier: device heap budget {heap.budget / 1000000l} MB (used {heap.used / 1000000l}){heap.integrated ? " over every heap of the integrated device" : ""}, weight cap {g_gpu.weight_budget / 1000000l} MB\n")
    }

    let t_heap = get_time_usec(t0)
    if (g_env_vulkan.vk_rebar) {
        g_gpu.rebar_type = rebar_memory_type(g_gpu.phys)
        if (g_gpu.rebar_type >= 0) {
            to_log(LOG_INFO, "dasLLAMA vulkan tier: ReBAR active (DASLLAMA_VK_REBAR) - the planes sit in the mapped type and uploads write into it; the manager may park a mapped plane in system memory under pressure, which the staged default never meets\n")
        }
    }
    var pci : CommandPoolCreateInfo
    pci.queueFamilyIndex = g_gpu.fam
    pci.flags.reset_command_buffer = true   // per-stack buffers re-record if a shape ever changes
    g_gpu.pool <- create_command_pool(g_gpu.device, pci)

    desc_pool_grow()   // chunk 0 — the chain grows on demand from here
    g_pipe_access |> clear()
    // every kernel is a [vk_dispatch] class (own set/pipeline layouts, pipelines built lazily
    // via ensure_*); only the shared-memory capability gates settle here (the add+rms family and
    // at_* stage 8192-float rows: 33 KB; Apple caps threadgroup memory at 32 KB and pipeline COMPILE fails)
    g_gpu.max_wg_bytes = vk_wg_cap(pdp.limits.maxComputeSharedMemorySize, g_env_vulkan.vk_wg_cap)
    g_gpu.dn_shared_ok = g_gpu.max_wg_bytes >= ROW_SLAB_SMALL_WG_BYTES
    let cap_pinned = g_gpu.max_wg_bytes < pdp.limits.maxComputeSharedMemorySize ? " (DASLLAMA_VK_WG_CAP, under the device's {int(pdp.limits.maxComputeSharedMemorySize)})" : ""
    if (!g_gpu.dn_shared_ok) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: device shared-memory cap {int(g_gpu.max_wg_bytes)} B{cap_pinned} < the {int(ROW_SLAB_SMALL_WG_BYTES)} B of the add+rms family's small-slab twins - the whole-model driver's arm refuses this device\n")
    } elif (g_gpu.max_wg_bytes < ROW_SLAB_WG_BYTES) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: device shared-memory cap {int(g_gpu.max_wg_bytes)} B{cap_pinned} < the {int(ROW_SLAB_WG_BYTES)} B of the add+rms family's row slab - the family and the attention prep serve from their small-slab twins, rows to {RDEC_AR_SMALL_DIM} wide\n")
    }

    var fence <- create_fence(g_gpu.device, FenceCreateInfo())   // never finalized (process-lifetime)
    g_gpu.fence = boost_value_to_vk(fence)
    let t_pool = get_time_usec(t0)
    g_gpu.staging = make_host_buf(STAGING_BYTES, false)
    g_gpu.host_mem |> erase(g_gpu.staging.buf)   // process-lifetime — exempt from the model-drop sweep
    g_init_failed = false
    g_gpu.full_sg_on = g_env_vulkan.vk_fullsg && compute_full_subgroups_supported(g_gpu.phys)
    let t_up = get_time_usec(t0)
    let pinned = g_gpu.sg_pin != 0u ? " pinned over the device's {int(sgw.own)} (DASLLAMA_VK_SUBGROUP)" : ""
    to_log(LOG_INFO, "dasLLAMA vulkan tier: device ready (subgroup {int(sg)}{pinned}, {g_gpu.rows_per_wg} rows/wg{g_gpu.full_sg_on ? ", full subgroups (DASLLAMA_VK_FULLSG)" : ""}{g_gpu.decvec_on ? ", four-wide decode (DASLLAMA_VK_DECVEC)" : ""}) in {t_up / 1000} ms: the device {t_dev / 1000} ({borrowed != 0ul ? "borrowed" : "made"}), the queues and the heap query {(t_heap - t_dev) / 1000}, the pools {(t_pool - t_heap) / 1000}, the staging buffer {(t_up - t_pool) / 1000}\n")
    vk_log_ext_roster()
    if (g_gpu.has_coopmat2 && g_env_vulkan.vk_decvec && !g_gpu.decvec_on) {
        to_log(LOG_WARNING, "dasLLAMA vulkan tier: the driver reports no VK_NV_cooperative_matrix_decode_vector, so the cm2 tiles run the scalar decode arm - a MoE prefill window runs about half again as long as on a driver with the four-wide arm\n")
    }
    if (dasllama_noisy()) {
        // storage-range is the limit that actually binds the arena; allocs/descriptors do not
        to_log(LOG_INFO, "dasLLAMA vulkan tier: limits allocs {pdp.limits.maxMemoryAllocationCount} storage-range {pdp.limits.maxStorageBufferRange} desc-storage {pdp.limits.maxDescriptorSetStorageBuffers}\n")
    }
    set_vk_card(vk_card())
    set_vk_picks_used(@@vk_picks_in_use)
    if (!vk_picks_hold()) {
        to_log(LOG_WARNING, "dasLLAMA vulkan tier: the box's Vulkan picks (vk_split_k_tgs, vk_alt_stamps) were raced on {vk_box_picks().raced_on} and this process drives {vk_card()} - they read as unraced until they are raced again\n")
    }
    vk_alt_device_arm()
    vk_mint_dry_adopt()
    return true
}

//! This context's share of the process's device given back at its shutdown: its queues drained, every object it made
//! destroyed (pipelines, layouts, pools, buffers, fence, semaphores), its bytes taken off the process count, its reference
//! released - the last context out destroys the device and the instance (`vk_shared_device_release`)
[finalize, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-shared-device")]
def vk_context_release {
    return if (g_gpu == null || !g_gpu.holds_device || g_gpu.owner_ctx != intptr(unsafe(addr(this_context()))))
    vk_check(vk_queue_wait_idle_locked(g_gpu.queue), null)
    if (g_gpu.xfer_fam >= 0) {
        vk_check(vk_queue_wait_idle_locked(g_gpu.xfer_queue), null)
    }
    for (cp in g_vkd_classes) {
        var c & = unsafe(*cp)
        for (p in c.pipes) {
            delete p
        }
        c.pipes |> clear()
        delete c.pipe_layout
        delete c.set_layout
        c.ready = false
    }
    g_vkd_classes |> clear()
    delete g_pfq_pool
    for (o in g_vk_owners) {
        vk_turn(o)
        vk_free_owned()
    }
    vk_turn(null)
    vk_free_owned()
    let dev = dev_raw()
    unsafe {
        if (g_gpu.staging.buf != 0ul) {
            vkDestroyBuffer(dev, reinterpret<VkBuffer>(g_gpu.staging.buf), null)
            vkFreeMemory(dev, reinterpret<VkDeviceMemory>(g_gpu.staging.mem), null)
        }
        if (intptr(g_gpu.fence) != 0ul) {
            vkDestroyFence(dev, g_gpu.fence, null)
        }
        if (intptr(g_gpu.xfer_sem) != 0ul) {
            vkDestroySemaphore(dev, g_gpu.xfer_sem, null)
        }
        if (intptr(g_gpu.cmp_sem) != 0ul) {
            vkDestroySemaphore(dev, g_gpu.cmp_sem, null)
        }
    }
    delete g_gpu.pool
    delete g_gpu.xfer_pool
    g_gpu.instance._needs_delete = false   //! the holder destroys the process's device and instance, never a context
    g_gpu.device._needs_delete = false
    g_gpu.holds_device = false
    g_init_failed = true   //! nothing arms the tier again in a context that is going away
    let left = vk_shared_device_release()
    to_log(LOG_INFO, "dasLLAMA vulkan tier: this context gave the process's device back ({left} contexts hold it)\n")
}

// ===== upload (loader hook — moe_gpu_upload_resident gathers, we just stage) =====

//! `bytes` the staging buffer holds from its start into `dst` at `dst_off`, one submit: a region list of one through the batch's flush
def staged_upload(dst : uint64; dst_off : int64; bytes : int64) {
    assert(empty(g_upload_batch), "dasLLAMA vulkan tier: a staged upload while the batch holds regions - the batch's own staging bytes would be overwritten")
    g_upload_batch |> push((dst = dst, src_off = 0l, dst_off = dst_off, bytes = bytes))   // nolint:PERF026,LINT019 — the region list keeps its capacity across flushes
    upload_batch_flush()
}

// Stage `total` bytes into `dst` starting at `dst_off`. The arena packs many tensors into one
// buffer, so it needs the offset. ReBAR buffers skip
// staging outright — the CPU writes the mapped VRAM; visibility comes from the next queue submit.
def upload_region_at(dst : uint64; dst_off : int64; src : uint8 const?; total : int64) {
    let t0 = ref_time_ticks()
    if (key_exists(g_gpu.dev_mapped, dst)) {
        unsafe {
            par_memcpy(reinterpret<void?>(g_gpu.dev_mapped[dst] + uint64(dst_off)), reinterpret<void?>(src), total)
        }
    } elif (g_upload_batch_open && total <= STAGING_BYTES) {
        if (g_upload_batch_fill + total > STAGING_BYTES) {
            upload_batch_flush()
        }
        unsafe {
            par_memcpy(reinterpret<void?>(reinterpret<uint8?>(g_gpu.staging.mapped) + g_upload_batch_fill), reinterpret<void?>(src), total)
        }
        g_upload_batch |> push((dst = dst, src_off = g_upload_batch_fill, dst_off = dst_off, bytes = total))   // nolint:PERF026,LINT019 — the region list keeps its capacity across flushes (cleared, never deleted); the rule fires in the decode module's compile
        g_upload_batch_fill += total
    } else {
        upload_batch_flush()   //! a region past the staging buffer's size takes the whole buffer: what the batch holds lands first
        var off = 0l
        while (off < total) {
            let chunk = min(total - off, STAGING_BYTES)
            unsafe {
                par_memcpy(g_gpu.staging.mapped, reinterpret<void?>(src + off), chunk)
            }
            staged_upload(dst, dst_off + off, chunk)
            off += chunk
        }
    }
    g_vk_upload_us += get_time_nsec(t0) / 1000l
    g_vk_upload_bytes += total
}

def upload_region(dst : uint64; src : uint8 const?; total : int64) {
    upload_region_at(dst, 0l, src, total)
}

var private g_upload_batch_open = false
var private g_upload_batch_fill = 0l   //! the staging bytes the open batch holds
var private g_upload_batch : array<tuple<dst : uint64; src_off : int64; dst_off : int64; bytes : int64>>

//! open the staging batch: staged uploads until `upload_batch_close` copy in one submit under one fence
def upload_batch_open {
    assert(!g_upload_batch_open, "dasLLAMA vulkan tier: an upload batch is already open")
    g_upload_batch_open = true
    g_upload_batch_fill = 0l
}

//! copy what the batch holds to its destinations, one submit; the staging buffer is free again after
[cold_path]
def upload_batch_flush {
    return if (empty(g_upload_batch))
    cmd_one_shot() $(raw : VkCommandBuffer; var _h : VkHaz) {   //! the locked submit and this context's own fence: the queue may be another context's too
        for (r in g_upload_batch) {
            cmd_copy_range(raw, g_gpu.staging.buf, r.src_off, r.dst, r.dst_off, r.bytes)
        }
    }
    g_upload_batch |> clear()
    g_upload_batch_fill = 0l
}

def upload_batch_close {
    if (!empty(g_upload_batch)) {   //! the cold flush is reached once a window or a step, mostly with nothing to land
        upload_batch_flush()
    }
    g_upload_batch_open = false
}

def upload_batch_is_open : bool => g_upload_batch_open

// report the accumulated upload cost (the counters above); `direct` = the caller's mapped-vs-staged tag
def vk_upload_report(direct : bool) {
    if (g_vk_upload_us > 0l) {
        let gbps = double(g_vk_upload_bytes) / (double(g_vk_upload_us) * 1000.0lf)
        to_log(LOG_INFO, "dasLLAMA vulkan tier: uploads {g_vk_upload_bytes / 1000000l} MB in {g_vk_upload_us / 1000l} ms ({gbps} GB/s, {direct ? "direct" : "staged"})\n")
    }
}

// one more chunk on the descriptor-pool chain (fixed size — see DESC_POOL_CHUNK)
[cold_path]   // pool growth — amortized to nothing once warm
def desc_pool_grow {
    var dpci : DescriptorPoolCreateInfo
    dpci.maxSets = uint(DESC_POOL_CHUNK)
    var psize = DescriptorPoolSize(type_ = VkDescriptorType.STORAGE_BUFFER, descriptorCount = uint(6 * DESC_POOL_CHUNK))
    dpci.pPoolSizes |> push(psize)
    g_gpu.desc_pools |> emplace(create_descriptor_pool(g_gpu.device, dpci))
}

// allocate one set of `layout` from the chain: fill chunk [desc_pool_at], advance (or grow) on
// OUT_OF_POOL_MEMORY / FRAGMENTED_POOL — deterministic since sets are never individually freed;
// any other failure stays fail-closed through vk_check
def alloc_set_from_chain(var layout) : VkDescriptorSet {
    var dsai = VkDescriptorSetAllocateInfo()
    dsai.descriptorSetCount = 1u
    var raw : VkDescriptorSet
    unsafe {
        dsai.pSetLayouts = addr(layout)
        while (true) {
            if (g_gpu.desc_pool_at >= length(g_gpu.desc_pools)) {
                desc_pool_grow()
            }
            dsai.descriptorPool = boost_value_to_vk(g_gpu.desc_pools[g_gpu.desc_pool_at])
            let res = vkAllocateDescriptorSets(dev_raw(), dsai, addr(raw))
            return raw if (res == VkResult.SUCCESS)
            if (res == VkResult.ERROR_OUT_OF_POOL_MEMORY || res == VkResult.ERROR_FRAGMENTED_POOL) {
                g_gpu.desc_pool_at++   // this chunk is full — move to (or grow) the next
            } else {
                vk_check(res, null)   // genuine device/host failure — fail closed
            }
        }
    }
    return raw
}

def write_buf_desc(var writes : array<WriteDescriptorSet>; set_ : VkDescriptorSet; binding : uint; buf : uint64; bytes : int64; off : int64 = 0l) {
    var w = WriteDescriptorSet(dstSet = vk_value_to_boost(set_), dstBinding = binding,
                               descriptorType = VkDescriptorType.STORAGE_BUFFER, descriptorCount = 1u)
    var binfo = DescriptorBufferInfo(buffer = nonowning_buf(buf), offset = uint64(off), range_ = uint64(bytes))
    w.pBufferInfo |> push(binfo)
    writes |> emplace(w)
}

// weight plane byte sizes for one [rows x n] stack in the tier's device layout
def stack_plane_bytes(n, rows : int64; fmt : int) : tuple<wq : int64; ws : int64> {
    let nb = kq_blocks_for(n, rows, fmt)
    return (wq = nb * arena_block_bytes(fmt).wq, ws = arena_ws_bytes(fmt, nb))
}

// build a VkStack shell (weight plane buffers only — the GEMV/cls scratch is lazy, see
// ensure_gemv_scratch). Resident stacks pass their exact plane sizes; streaming pseudo-stacks
// pass slot capacities and a base of -1 (re-based per layer).
def make_stack_shell(base, elems : int64; fmt : int; wqcap, wscap : int64; xfer_shared : bool = false; per_call : bool = false) : int {
    let wswords = round_up(wscap, 4l)   // whole words: a byte-scale plane (mx4) is read four blocks a word
    var st = VkStack(base = base, elems = elems, fmt = fmt, wqbytes = wqcap,
                     wqbuf = g_gpu.dry ? 0ul : make_device_buf(wqcap, xfer_shared, false, per_call),
                     wsbuf = g_gpu.dry ? 0ul : make_device_buf(ws_floored(wswords), xfer_shared, false, per_call), wsbytes = wswords)
    g_gpu.stacks |> push(st)
    return length(g_gpu.stacks) - 1
}

//! a scale plane's buffer and its descriptor range floored at 64 bytes, so a scale-less stack's descriptor slot stays valid
def ws_floored(bytes : int64) : int64 => max(bytes, 64l)

def ws_range(si : int) : int64 => ws_floored(g_gpu.stacks[si].wsbytes)

//! a GEMV scratch set - a stack's or an arena's: the region meta, the activation's quants and scales, the readback staging, the device y
def private make_gemv_scratch(var o : auto(TT)) {
    o.meta = make_host_buf(META_BYTES, true)
    o.xq = make_host_buf(XQ_BYTES, true)
    o.xs = make_host_buf(XS_BYTES, true)
    o.y = make_host_buf(Y_BYTES, false, [cached = true])
    o.y_dev = make_device_buf(Y_BYTES)
}

// import support is spec-gray per driver: one decline disables imports for the process (say WHY
// once) — every later stack goes straight to the pinned copy instead of churning failed vk calls
def vk_import_declined(why : string) {
    if (!g_vk_import_declined_said) {
        g_vk_import_declined_said = true
        to_log(LOG_INFO, "dasLLAMA vulkan tier: mapped-image import declined ({why}) - pinned mirror copies\n")
    }
}

// P2: import a 4KB-aligned mapped-file window as a transfer_src buffer (VK_EXT_external_memory_host).
// buf == 0 = declined, the caller falls back to the pinned copy. NVIDIA/Windows refuses FILE-BACKED
// pages in BOTH protections while anon imports succeed (full 2x2: _vk_import_probe.das, 2026-07-28)
def make_imported_buf(ptr : void?; bytes : int64) : HostBuf {
    let hb = HostBuf()
    if (ptr == null || bytes <= 0l || !device_extension_available(g_gpu.phys, "VK_EXT_external_memory_host")) {
        return hb
    }
    let algn = int64(external_memory_host_min_alignment(g_gpu.phys))
    if (algn <= 0l || int64(intptr(ptr)) % algn != 0l) {
        return hb
    }
    // the round-up stays inside the mapping: windows start 4KB-aligned, the file is 16KB-padded
    let sz = round_up(bytes, algn)
    var ht : VkExternalMemoryHandleTypeFlags
    ht.host_allocation_ext = true
    var hpp = VkMemoryHostPointerPropertiesEXT()
    let hres = vkGetMemoryHostPointerPropertiesEXT(dev_raw(), ht, ptr, hpp)
    if (hres != VkResult.SUCCESS) {
        vk_import_declined("vkGetMemoryHostPointerPropertiesEXT {hres}")
        return hb
    }
    var emb = VkExternalMemoryBufferCreateInfo()
    emb.handleTypes = ht
    var bci : BufferCreateInfo
    bci.size = uint64(sz)
    bci.usage.transfer_src = true
    share_with_xfer(bci)   // the pinned mirrors' sharing: transfer-queue fills + compute heat slices
    bci.next = unsafe(addr<void?>(emb))
    var cres = VkResult.SUCCESS
    var b <- create_buffer(g_gpu.device, bci, unsafe(addr(cres)))   // deliberately never finalized (make_host_buf's rule)
    if (cres != VkResult.SUCCESS) {
        vk_import_declined("vkCreateBuffer {cres}")
        return hb
    }
    let req = get_buffer_memory_requirements(g_gpu.device, b)
    let usable = hpp.memoryTypeBits & req.memoryTypeBits
    if (usable == 0u || int64(req.size) > sz) {
        vkDestroyBuffer(dev_raw(), unsafe(reinterpret<VkBuffer>(b._vk)), null)
        vk_import_declined(usable == 0u ? "no usable memory type" : "buffer wants {req.size} bytes over a {sz} byte window")
        return hb
    }
    // prefer host_cached NON-device-local: the lowest usable bit can be the ReBAR heap (multi-GB imports exhaust VRAM), and imported file pages are cached RAM — an attribute mismatch is a driver refusal
    var mp : VkPhysicalDeviceMemoryProperties
    vkGetPhysicalDeviceMemoryProperties(g_gpu.phys, mp)
    var ti = 0u
    while ((usable & (1u << ti)) == 0u) {
        ti++
    }
    var plain = -1
    var cached = -1
    for (i in range(int(mp.memoryTypeCount))) {
        let fl = mp.memoryTypes[i].propertyFlags
        if ((usable & (1u << uint(i))) != 0u && fl.host_visible && !fl.device_local) {
            plain = plain < 0 ? i : plain
            cached = cached < 0 && fl.host_cached ? i : cached
        }
    }
    if (cached >= 0) {
        ti = uint(cached)
    } elif (plain >= 0) {
        ti = uint(plain)
    }
    var imp = VkImportMemoryHostPointerInfoEXT()
    imp.handleType = ht
    imp.pHostPointer = ptr
    var mai = MemoryAllocateInfo(allocationSize = uint64(sz), memoryTypeIndex = ti)
    mai.next = unsafe(addr<void?>(imp))
    var ares = VkResult.SUCCESS
    var m <- allocate_memory(g_gpu.device, mai, unsafe(addr(ares)))
    if (ares != VkResult.SUCCESS) {
        vkDestroyBuffer(dev_raw(), unsafe(reinterpret<VkBuffer>(b._vk)), null)
        vk_import_declined("vkAllocateMemory {ares}, type {ti} of usable {usable} ({mp.memoryTypes[int(ti)].propertyFlags}), {sz} bytes")
        return hb
    }
    var bres = VkResult.SUCCESS
    bind_buffer_memory(g_gpu.device, b, m, 0ul, unsafe(addr(bres)))
    if (bres != VkResult.SUCCESS) {
        unsafe {
            vkFreeMemory(dev_raw(), reinterpret<VkDeviceMemory>(m._vk), null)
            vkDestroyBuffer(dev_raw(), reinterpret<VkBuffer>(b._vk), null)
        }
        vk_import_declined("vkBindBufferMemory {bres}")
        return hb
    }
    g_gpu.host_mem |> insert(b._vk, m._vk)
    g_gpu.host_bytes += bytes
    return HostBuf(buf = b._vk, mem = m._vk, mapped = ptr, bytes = bytes)
}

//! the stream arm of vk_moe_upload_stack: a pinned mirror the copy engine DMAs from, or the mapped image's window imported where the driver takes it
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-arena")]
def vk_moe_stream_stack(wq : uint8 const?; ws : uint8 const?; woff : int64; n, rows : int64; fmt : int) : bool {
    let pb = stack_plane_bytes(n, rows, fmt)
    if (g_env_vulkan.vk_import && !g_env_vulkan.vk_stream_file_read && !g_vk_import_declined_said) {
        let win = moe_gpu_slice_window(woff, fmt)
        if (win.wq != null && win.wqb == pb.wq && (pb.ws <= 0l || (win.ws != null && win.wsb == pb.ws))) {
            var iq = make_imported_buf(win.wq, pb.wq)
            if (iq.buf != 0ul) {
                // ws: import the real window, or a tiny pinned dummy for the descriptor floor
                let is_ = pb.ws > 0l ? make_imported_buf(win.ws, pb.ws) : make_host_buf(ws_floored(0l), false, [xfer_shared = true])
                if (is_.buf != 0ul) {
                    //! the imported window holds every expert of the layer: each one's slot is its own index, and no ring slot stands in
                    stream_stack_whole(woff, n, rows, fmt, pb.wq, pb.ws, vk_pinned_of(iq), vk_pinned_of(is_))
                    if (!g_vk_import_said) {
                        g_vk_import_said = true
                        to_log(LOG_INFO, "dasLLAMA vulkan tier: stream mirrors IMPORT the mapped image (external_memory_host) - zero pinned copies\n")
                    }
                    return true
                }
                destroy_host_buf(iq)
            }
        }
    }
    return stream_stack_make(wq, ws, woff, n, rows, fmt, pb.wq, pb.ws, g_gpu.dry)
}

//! a host buffer as the expert cache's pinned record
def vk_pinned_of(hb : HostBuf) : PinnedBuf => PinnedBuf(handle = hb.buf, aux = hb.mem, mapped = hb.mapped, bytes = hb.bytes)

//! StreamPinnedAllocFn: a host-cached buffer the transfer queue DMAs from; `soft` degrades a refusal to a null record
def vk_pinned_alloc(bytes : int64; soft : bool) : PinnedBuf => vk_pinned_of(make_host_buf(bytes, false, [cached = true, xfer_shared = true, soft = soft]))

//! StreamPinnedFreeFn
def vk_pinned_free(b : PinnedBuf) {
    destroy_host_buf(HostBuf(buf = b.handle, mem = b.aux, mapped = b.mapped, bytes = b.bytes))
}

//! MoeGpuHostBytesFn: the host-visible bytes the tier holds now
def vk_host_bytes : int64 => g_gpu == null ? 0l : g_gpu.host_bytes

var private g_vk_mint_dry_was = false   //! the tier's dry flag as the mint's span found it
var private g_vk_mint_dry_span = false   //! inside a mint's span: a tier made during it is taken dry (`vk_mint_dry_adopt`)

//! MoeGpuMintDryFn: the live tier's walk dry for the mint's span (every device-side site skips its allocation and its upload); the flag goes back as it was
def vk_mint_dry(on : bool) {
    let was_span = g_vk_mint_dry_span
    g_vk_mint_dry_span = on
    if (on) {
        vk_mint_dry_adopt()
    } elif (was_span && g_gpu != null) {
        g_gpu.dry = g_vk_mint_dry_was
    }
}

//! a tier made (or found) inside a mint's span records its own dry flag and walks dry until the span ends
def private vk_mint_dry_adopt {
    return if (!g_vk_mint_dry_span || g_gpu == null)
    g_vk_mint_dry_was = g_gpu.dry
    g_gpu.dry = true
}

// The resident-accept arithmetic, shared by the upload path and the slice replay's would-accept
// probe — a divergent copy would desync the baked plan at the refusal boundary.
// 0 = accept, 1 = VRAM budget, 2 = descriptor capacity, 3 = unplaceable row length.
def vk_moe_resident_verdict(n, rows : int64; fmt : int) : int {
    if (!kq_rows_ok(n, fmt)) {   // must precede stack_plane_bytes - its block math asserts
        return 3
    }
    let pb = stack_plane_bytes(n, rows, fmt)
    if (g_gpu.resident_bytes + pb.wq + pb.ws > carved_budget()) {
        return 1
    }
    return length(g_gpu.stacks) >= MAX_STACKS ? 2 : 0
}

//! MoeGpuWouldAcceptFn: would the tier accept this stack right now? Pure arithmetic, no side
//! effects — the slice replay uses it to distinguish a refusal boundary (the walk attempts a
//! gather the bake refused, so it is NOT in the plan) from real plan divergence.
def vk_moe_would_accept(n : int64; rows : int64; fmt : int; stream : bool) : bool {
    if (g_gpu == null) {
        return true   // tier not up: claim accept so a mismatch reads as real divergence
    }
    return stream || vk_moe_resident_verdict(n, rows, fmt) == 0
}

//! MoeGpuUploadFn: upload one weight stack ([rows x n] at element offset woff) from the loader's
//! gathered row-major planes. stream = pinned host mirror for per-prefill DMA instead of VRAM.
[cold_path]
def vk_moe_upload_stack(wq : uint8 const?; ws : uint8 const?; woff : int64; n : int64; rows : int64; fmt : int; stream : bool) : bool {
    if (!vk_moe_init()) {
        return false
    }
    if (!kq_rows_ok(n, fmt)) {
        to_log(LOG_WARNING, "dasLLAMA vulkan tier: stack at {woff} declined - row length {n} is not a {kq_unit(fmt)}-block multiple (fmt {fmt})\n")
        return false
    }
    if (stream) {
        return vk_moe_stream_stack(wq, ws, woff, n, rows, fmt)
    }
    let verdict = vk_moe_resident_verdict(n, rows, fmt)
    if (verdict == 1) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: VRAM budget reached at {g_gpu.resident_bytes} bytes\n")
        return false
    }
    if (verdict == 2) {
        to_log(LOG_WARNING, "dasLLAMA vulkan tier: descriptor capacity reached at {length(g_gpu.stacks)} stacks - remaining layers stay on the CPU\n")
        return false
    }
    let pb = stack_plane_bytes(n, rows, fmt)
    let wqbytes = pb.wq
    let wsbytes = pb.ws
    let si = make_stack_shell(woff, rows * n, fmt, wqbytes, wsbytes)
    if (!g_gpu.dry) {
        upload_region(g_gpu.stacks[si].wqbuf, wq, wqbytes)
        upload_region(g_gpu.stacks[si].wsbuf, ws, wsbytes)
    }
    g_gpu.resident_bytes += wqbytes + wsbytes
    return true
}

let FFN_REX_ROWS = BATCH_CHUNK_ROWS   //! the expert-chain's row -> expert words: a batch chunk's rows at most

//! the routed form's row -> expert words for the chain's rows [r0, r1): row r lies in the region whose row span holds it, its
//! expert the caller's list entry (`moe_gpu_ffn_expert`) or the region's gate offset off the form's base
def ffn_rex_fill(offs1 : int64 const?; nregions, r0, r1 : int64) {
    if (g_gpu.ffn_rex.buf == 0ul) {
        g_gpu.ffn_rex = make_host_buf(FFN_REX_ROWS * 4l, true)
    }
    let f = moe_gpu_ffn_form()
    assert(r1 - r0 <= FFN_REX_ROWS, "dasLLAMA vulkan tier: the routed chain's rows exceed the row -> expert words")
    unsafe {
        var rp = reinterpret<uint?>(g_gpu.ffn_rex.mapped)
        for (r in range64(nregions)) {
            let b0 = max(offs1[r * 3l + 1l], r0)
            let b1 = min(offs1[r * 3l + 1l] + offs1[r * 3l + 2l], r1)
            let le = moe_gpu_ffn_expert(r)   // nolint:LINT021 — the expert index is plane-offset (64-bit) math, narrowed once to the device word
            let e = uint(le >= 0l ? le : (offs1[r * 3l] - f.e_base) / f.e_stride)
            for (row in range64(b0, b1)) {
                rp[row - r0] = e
            }
        }
    }
}

//! MoeGpuDropFn: roll back the last n uploads (a partial layer triple the budget cut mid-way).
//! Only freshly-uploaded stacks with no dispatch state yet may be dropped.
def vk_moe_drop_stacks(n : int; stream : bool) {
    if (stream) {
        stream_stacks_pop(n, !g_gpu.dry)
        return
    }
    for (_i in range(n)) {
        let k = length(g_gpu.stacks) - 1
        assert(!g_gpu.stacks[k].gemv_made && !g_gpu.stacks[k].batch_made && !g_gpu.stacks[k].cls_made,
            "dasLLAMA vulkan tier: dropping a stack with live dispatch state")
        g_gpu.resident_bytes -= g_gpu.stacks[k].wqbytes + g_gpu.stacks[k].wsbytes
        if (!g_gpu.dry) {
            destroy_device_buf(g_gpu.stacks[k].wqbuf)
            destroy_device_buf(g_gpu.stacks[k].wsbuf)
        }
        g_gpu.stacks |> resize(k)
    }
}

// ArenaFmt owns das-heap containers (the slab array + per-slab set caches) — free them before
// the table clear, which alone would leak them; the VK objects die in the bulk sweeps
def private arena_drop_shells {
    for (a in values(g_gpu.arenas)) {
        delete a.slabs
        a.cls_sets |> clear()          // set handles are pool-owned — clear drops them untouched
        a.cls_batch_sets |> clear()
        unsafe {
            delete a.cls_sets          // empty now: frees the bucket storage only
            delete a.cls_batch_sets
        }
    }
    g_gpu.arenas |> clear()
}

var private g_vk_drop_hooks : array<function<() : void>>

typedef VkDeclineCounter = GpuDeclineCounter   //! the Vulkan drivers' spelling of the tier's decline counter

//! A driver whose device objects the model drop sweeps (every buffer and descriptor set is model-owned) registers a hook
//! that forgets its handles; the sweep runs it before the objects die, and the driver rebuilds on its next use.
def register_vk_drop_hook(fn : function<() : void>) {
    g_vk_drop_hooks |> push(fn)
}

//! a model-owned command list freed from `pool` in one call, the list emptied
def private free_owned_cmds(pool : CommandPool; var owned : array<VkCommandBuffer>) {
    return if (empty(owned))
    vkFreeCommandBuffers(dev_raw(), boost_value_to_vk(pool), uint(length(owned)), unsafe(addr(owned[0])))
    owned |> clear()
}

//! every buffer a memory table tracks destroyed with its memory, the table emptied
def private destroy_owned_bufs(var mem : table<uint64; uint64>) {
    for (buf, m in keys(mem), values(mem)) {
        unsafe {
            vkDestroyBuffer(dev_raw(), reinterpret<VkBuffer>(buf), null)
            vkFreeMemory(dev_raw(), reinterpret<VkDeviceMemory>(m), null)
        }
    }
    mem |> clear()
}

//! What one model has on the card: its buffers with their memory and their bytes, its descriptor sets and the pools they come from.
//! The records of the owner in turn stand in `g_gpu`, where every allocation leaves them: the tier's own model, or a family's inside `vk_as`
[arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-owners")]
struct VkOwned {
    desc_pools : array<DescriptorPool>
    desc_pool_at : int
    sets : table<uint64; VkdSetEntry>
    set_bits : table<uint64; SetBits>
    dev_mem : table<uint64; uint64>
    dev_mapped : table<uint64; uint64>
    dev_bytes_of : table<uint64; int64>
    own_dev_bytes : int64
    host_mem : table<uint64; uint64>
    host_bytes : int64
    kq_grid_dev : uint64
}

var private g_vk_owners : array<VkOwned?>   //! the families' models that have something on the card
var private g_vk_turn : VkOwned?            //! whose records stand in `g_gpu`; null = the tier's own model's

def private vk_swap_owned(var o : VkOwned) {
    swap(g_gpu.desc_pools, o.desc_pools)
    swap(g_gpu.desc_pool_at, o.desc_pool_at)
    swap(g_vkd_set_cache, o.sets)
    swap(g_set_bits, o.set_bits)
    swap(g_gpu.dev_mem, o.dev_mem)
    swap(g_gpu.dev_mapped, o.dev_mapped)
    swap(g_gpu.dev_bytes_of, o.dev_bytes_of)
    swap(g_gpu.own_dev_bytes, o.own_dev_bytes)
    swap(g_gpu.host_mem, o.host_mem)
    swap(g_gpu.host_bytes, o.host_bytes)
    swap(g_gpu.kq_grid_dev, o.kq_grid_dev)
}

def private vk_turn(var o : VkOwned?) {
    return if (o == g_vk_turn)
    if (g_vk_turn != null) {
        vk_swap_owned(*g_vk_turn)   // the tier's own are back
    }
    if (o != null) {
        vk_swap_owned(*o)
    }
    g_vk_turn = o
}

//! everything the owner in turn has on the card destroyed; the card is done with it
def private vk_free_owned {
    vkd_set_cache_clear()
    g_set_bits |> clear()
    delete g_gpu.desc_pools
    g_gpu.desc_pool_at = 0
    destroy_owned_bufs(g_gpu.dev_mem)
    vk_forget_dev_bytes()
    g_gpu.dev_mapped |> clear()
    g_gpu.kq_grid_dev = 0ul
    destroy_owned_bufs(g_gpu.host_mem)
    g_gpu.host_bytes = 0l
}

//! an owner with nothing yet, for a model that is not the tier's own; the device is up
def vk_new_owner : VkOwned? {
    var o = new VkOwned()
    g_vk_owners |> push(o)
    return o
}

//! a model on the card may send commands again that bind the kernels of today's picks: the tier's own, or an owner with a set written for one
def vk_picks_in_use : bool {
    return false if (g_gpu == null)
    for (o in g_vk_owners) {
        return true if (!empty(o.set_bits))
    }
    return g_rd != null || !empty(g_gpu.stacks)
}

//! `blk` with `o` in turn: the buffers and the sets it makes are `o`'s, and a drop of the tier's own model leaves them alone
[arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-owners")]
def vk_as(var o : VkOwned?; blk : block<void>) {
    var was = g_vk_turn
    vk_turn(o)
    invoke(blk)
    vk_turn(was)
}

//! all `o` has on the card destroyed once the card is done with it, and `o` with it
def vk_drop_owner(var o : VkOwned?&) {
    let at = find_index(g_vk_owners, o)
    if (at >= 0) {
        vk_check(vk_queue_wait_idle_locked(g_gpu.queue), null)
        vk_turn(o)
        vk_free_owned()
        vk_turn(null)
        g_vk_owners |> erase(at)
        unsafe {
            delete o
        }
    }
    o = null
}

//! `blk` with an owner of its own in turn, and all it leaves on the card gone after: a race's buffers and sets are no model's
[arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-owners")]
def vk_aside(blk : block<void>) {
    var was = g_vk_turn
    var own = vk_new_owner()
    vk_as(own, blk)
    vk_drop_owner(own)
    vk_turn(was)
}

//! MoeGpuDropModelFn: destroy every model-owned device object — stacks, arenas, the resident
//! driver, all lazy dispatch state, their descriptor sets and command buffers. Device-lifetime
//! state (instance/device/pipelines/staging/fence/profiler) survives and rebuilds lazily.
[arch(at = "../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-class-pipeline-build")]
def vk_drop_model_state {
    if (g_gpu == null) {
        return
    }
    vk_turn(null)
    vkd_drop_kv_codec(VKD_RESIDENT)
    for (fn in g_vk_drop_hooks) {
        invoke(fn)
    }
    if (g_gpu.dry) {
        // dry bake owns no device objects — reset the accounting shells only
        g_gpu.stacks |> clear()
        stream_cache_drop(false)
        arena_drop_shells()
        g_gpu.resident_bytes = 0l
        return
    }
    vk_check(vk_queue_wait_idle_locked(g_gpu.queue), null)
    if (g_gpu.xfer_fam >= 0 && g_gpu.xfer_value > 0ul) {
        xfer_wait(g_gpu.xfer_value, false)   // in-flight transfer-queue copies retire before the sweeps
    }
    g_gpu.pend_wait = 0ul
    assert(g_gpu.ffn_pend_s2 == -1, "dasLLAMA vulkan tier: model drop with an async FFN in flight")
    assert(g_gpu.tail_pending_key < 0l, "dasLLAMA vulkan tier: model drop with a decode ffn tail in flight")
    // the resident driver's das-side shell first (its VK objects die in the sweeps below)
    if (g_rd != null) {
        unsafe {
            delete g_rd
        }
        g_rd = null
    }
    free_owned_cmds(g_gpu.pool, g_gpu.model_cmds)
    free_owned_cmds(g_gpu.xfer_pool, g_gpu.model_xcmds)
    g_gpu.batch_cmd = VkCommandBuffer()   // freed with the model's commands above: the next one-shot allocates it again
    // every descriptor set came from the chain and every one is model-owned — reset every chunk
    // (chunks are kept, not destroyed: the next model refills from chunk 0)
    let rdpf : VkDescriptorPoolResetFlags
    for (dp in g_gpu.desc_pools) {
        vk_check(vkResetDescriptorPool(dev_raw(), boost_value_to_vk(dp), rdpf), null)
    }
    g_gpu.desc_pool_at = 0
    g_set_bits |> clear()   // pool reset recycles set handles — stale region bits must not survive
    vkd_set_cache_clear()
    // device buffers: dev_mem tracks every make_device_buf result — all model-owned
    destroy_owned_bufs(g_gpu.dev_mem)
    vk_forget_dev_bytes()
    g_gpu.dev_mapped |> clear()
    g_gpu.kq_grid_dev = 0ul
    g_vk_upload_us = 0l   // per-model upload diagnostics — a reloaded model reports its own numbers
    g_vk_upload_bytes = 0l
    rdq_reset()
    stream_readers_quit()   // the readers land into the ring's pinned memory: they quit before the host sweep frees it
    // host-visible buffers: host_mem tracks every make_host_buf result minus the exempt pair
    destroy_owned_bufs(g_gpu.host_mem)
    g_gpu.host_bytes = g_gpu.staging.bytes + g_pfq_buf.bytes   // the process-lifetime pair survives the sweep
    // das-side shells + the lazy-family latches (the ensure_* paths rebuild on next use).
    // clear(), not delete, where values carry VK handles — nothing das-heap-owned lives inside
    // those structs, and delete would try to finalize the handle fields
    g_gpu.stacks |> clear()
    delete g_gpu.stream_slots
    stream_cache_drop(false)   // the host sweep freed the pinned memory above: the records and the ring's shells alone
    arena_drop_shells()
    g_gpu.af_gate_sets |> clear()
    g_gpu.af_up_sets |> clear()
    g_gpu.af_down_sets |> clear()
    g_gpu.tail_pending_key = -1l
    delete g_gpu.heat_pools
    g_gpu.ar_ready = false
    g_gpu.af_ready = false
    g_gpu.rks_ready = false
    g_gpu.da_ready = false
    g_gpu.ffn_ready = false
    g_gpu.ffn_rex = HostBuf()
    g_gpu.batch_ready = false
    g_gpu.batch_acts_cls_ready = false
    g_gpu.batch_actrq_b_ready = false
    g_gpu.batch_x2_ready = false
    g_gpu.comb_ready = false
    g_gpu.batch_actf16_b_gb = 0ul   // the biased-act sets bind the dropped model's bias plane: a handle value the next model reuses must not revive them
    g_gpu.stream_ready = false
    g_gpu.xf_ready = false
    g_gpu.xf_cmds |> clear()   //! the commands themselves went with model_cmds / model_xcmds above
    g_gpu.xf_vals |> clear()
    g_gpu.xf_xcmds |> clear()
    g_gpu.xf_xvals |> clear()
    g_gpu.xf_last = 0ul
    g_gpu.xf_rings_ready = false
    g_gpu.dn_ready = false
    g_gpu.dn_cls_ready = false
    g_gpu.dnd_ready = false
    g_gpu.ffn_pend_s2 = -1
    g_gpu.resident_bytes = 0l
}

// ===== dispatch plumbing =====

// stack resolution is by (format, offset) — weight element offsets live in PER-FORMAT plane
// spaces (q8 qblob vs the k4/k5/k6 planes), so a bare offset is ambiguous across formats (a k4
// gate and a k5 down can share the numeric range); within one format's space ranges are disjoint
def find_stack_idx(w0 : int64; fmt : int) : int => find_stack_in(g_gpu.stacks, 1, w0, fmt)

// the streamed twin: which 3-stack layer group (gate/up/down) holds this gate offset, or -1
def find_stream_group(w0 : int64; fmt : int) : int => stream_group_at(w0, fmt)

//! the index / `stride` of the stack, every `stride`-th of `stacks`, whose format is `fmt` and whose range holds offset `w0`; -1 when none
def private find_stack_in(stacks : array<auto(TT)>; stride : int; w0 : int64; fmt : int) : int {
    for (i in range(length(stacks) / stride)) {
        let s & = unsafe(stacks[i * stride])
        return i if (s.fmt == fmt && w0 >= s.base && w0 < s.base + s.elems)
    }
    return -1
}

def find_stack(w0 : int64; fmt : int; who : string) : int {
    let i = find_stack_idx(w0, fmt)
    if (i < 0) {
        panic("dasLLAMA vulkan tier: {who} dispatch against a non-resident weight region (fmt {fmt} element offset {w0}) - stale route mark, or a model swapped in without moe_gpu_drop_model_()")
    }
    return i
}

// ===== the resident driver's weight arena =====
// One buffer pair per FORMAT (kernels index both planes off ONE base, so a shared cursor only stays
// aligned at a constant stride); tensors by block index. Sub-allocation, not a hardware-limit dodge.

// one slab of a format's arena: a device plane pair holding a contiguous run of blocks. Slabs
// exist because maxStorageBufferRange caps a single binding (4GiB on NV/AMD, tighter on MoltenVK)
// while a big dense model's per-format weights don't — tensors never straddle a slab.
struct ArenaSlab {
    wqbuf : uint64           // device-local quants (0 when dry)
    wsbuf : uint64           // ... and their scale rows, at the SAME local block index
    wqbytes : int64          // descriptor ranges
    wsbytes : int64
    cap : int64              // block capacity
    used : int64             // blocks placed (the slab's bump cursor)
}

struct ArenaFmt {
    fmt : int                // int(KqFmt)
    slabs : array<ArenaSlab>
    cur : int                // slab the bump cursor is in
    slab_cap : int64         // max blocks one slab may carry (msr over both plane strides)
    blocks : int64           // content blocks placed across all slabs (padding tails excluded)
    cap_blocks : int64
    // dispatch scratch — the class GEMV sets build lazily in the prefill module (the classes
    // module cannot be required from here), one per slab; die with the arena on model drop
    cls_sets : table<int; VkDescriptorSet>
    meta : HostBuf              // class-layout region pairs (GEMV) staging
    xq : HostBuf
    xs : HostBuf
    y : HostBuf              // host-cached readback (the same-submit DMA lands here)
    y_dev : uint64
    ready : bool
    // batch-GEMM scratch (prefill): shares g_gpu.batch_xq_dev/xs_dev/y1_dev
    batch_meta : HostBuf
    batch_ready : bool
    // class-rail batch sets, keyed slab * 8 + router variant (built lazily by prefill)
    cls_batch_sets : table<int; VkDescriptorSet>
}

//! The arena's block-index encoding: `arena_place` returns ``(slab << 32) | local``. The local
//! half rides the kernel meta (regions/schedules), the slab half picks the bound plane pair;
//! -1 stays the failure sentinel, and single-slab arenas return plain local indices.
def arena_slab_idx(blk : int64) : int => int(blk >> 32l)

def arena_local_blk(blk : int64) : int64 => blk & ((1l << 32l) - 1l)

// per-block plane strides — the block is 32 weights for q8 and a 256-weight superblock for kq.
// Mirrors stack_plane_bytes: it computes the same totals as count * these strides.
//! the tier's stack fmt space is int(KqFmt) - the bridge to the gemm_schema kq id space (`kq_schema_id`); a fmt no superblock format carries panics
def vk_kq_schema_id(fmt : int) : int {
    if (fmt < 0 || fmt >= KQ_FMT_COUNT) {
        panic("vk_kq_schema_id: not a kq stack fmt ({fmt})")
    }
    return kq_schema_id(kq_fmt_of_slot(fmt))
}


[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#kq-dev-scale-row")]
def arena_block_bytes(fmt : int) : tuple<wq : int64; ws : int64; sgroup : int64> {
    let b = dev_block_bytes(kq_fmt_of_slot(fmt))
    if (b.ssb <= 0l) {
        panic("arena_block_bytes: stack format {kq_fmt_of_slot(fmt)} has no device scale bytes")
    }
    return (wq = b.qsb, ws = b.ssb, sgroup = b.sgroup)
}

//! the device scale-plane byte offset of block `blk` of stack format `fmt` (`dev_scale_off`)
def arena_ws_off(fmt : int; blk : int64) : int64 => dev_scale_off(dev_block_bytes(kq_fmt_of_slot(fmt)), blk)

//! the device scale-plane bytes of `nblocks` whole blocks of stack format `fmt` (`dev_scale_bytes`)
def arena_ws_bytes(fmt : int; nblocks : int64) : int64 => dev_scale_bytes(dev_block_bytes(kq_fmt_of_slot(fmt)), nblocks)

var private g_arena_slab_override = 0l

//! TEST SEAM: force a tiny per-slab block capacity so the multi-slab path exercises without an
//! over-msr model. 0 restores the device-derived cap. Affects arenas reserved AFTER the call.
def vk_arena_test_slab_cap(blocks : int64) {
    g_arena_slab_override = blocks
}

//! The device's maxStorageBufferRange — the ceiling on any single SSBO binding (arena slabs,
//! the resident KV mirror).
def vk_max_storage_range : int64 => g_gpu != null ? g_gpu.msr : 0l

//! false where a buffer bound whole as one SSBO range would run past the device's storage range (a binding past it wraps at 32 bits and reads zeros)
def vk_range_ok(bytes : int64) : bool => bytes <= vk_max_storage_range()

// per-slab block capacity: maxStorageBufferRange is the real ceiling (uint32 indexing reaches
// 16GiB); NV/AMD report 4GiB, MoltenVK tighter — both plane strides must fit their binding
def private arena_slab_blocks(fmt : int) : int64 {
    if (g_arena_slab_override > 0l) {
        return g_arena_slab_override
    }
    let bb = arena_block_bytes(fmt)
    let cap = min(g_gpu.msr / bb.wq, (g_gpu.msr / bb.ws) * bb.sgroup)
    return cap - cap % bb.sgroup
}

// open the next slab, sized to what the content still needs (the last slab is usually partial).
// The sealed slab's tail goes unused — bounded by the tensor that crossed, and said out loud.
def private arena_open_slab(var a : ArenaFmt) : bool {
    let bb = arena_block_bytes(a.fmt)
    let cap = min(a.slab_cap, a.cap_blocks - a.blocks)
    if (!empty(a.slabs)) {
        let tail = a.slabs[length(a.slabs) - 1].cap - a.slabs[length(a.slabs) - 1].used
        to_log(LOG_INFO, "dasLLAMA vulkan arena: fmt {a.fmt} slab {length(a.slabs)} opens ({cap} blocks; {tail} tail blocks unused in slab {length(a.slabs) - 1})\n")
    }
    let qb = cap * bb.wq
    let sb = ws_floored(round_up(arena_ws_bytes(a.fmt, cap), 4l))   // whole words, since a byte-scale plane (mx4) is read four blocks a word
    let wqbuf = g_gpu.dry ? 0ul : try_weights_buf(qb)
    let wsbuf = g_gpu.dry ? 0ul : try_weights_buf(sb)
    if (!g_gpu.dry && (wqbuf == 0ul || wsbuf == 0ul)) {   //! the device had no room for the slab: the placement declines instead of dying mid-upload
        if (wqbuf != 0ul) {
            destroy_device_buf(wqbuf)
        }
        if (wsbuf != 0ul) {
            destroy_device_buf(wsbuf)
        }
        return false
    }
    a.slabs |> push(ArenaSlab(cap = cap, wqbytes = qb, wsbytes = sb, wqbuf = wqbuf, wsbuf = wsbuf))
    return true
}

// Reserve one format's arena up front. Sizing is a decision, not a walk: the resident driver knows
// every tensor's shape from Model metadata before a byte moves, so it either fits or declines.
// Slabs open lazily at placement — reserve only fixes the content cap and the per-slab ceiling.
def arena_reserve(fmt : int; cap_blocks : int64) : bool {
    if (key_exists(g_gpu.arenas, fmt)) {
        // model reload: reset the cursors so placement overwrites; an oversized reload then trips
        // arena_place's -1 (decline to CPU) rather than overflowing
        unsafe {
            var a & = g_gpu.arenas[fmt]
            a.blocks = 0l
            a.cur = 0
            for (s in a.slabs) {
                s.used = 0l
            }
        }
        return true
    }
    g_gpu.arenas[fmt] <- ArenaFmt(fmt = fmt, cap_blocks = cap_blocks, slab_cap = arena_slab_blocks(fmt))
    return true
}

//! Place one [rows x n] tensor in its format's arena and upload it. Returns the encoded block
//! index the meta needs (see `arena_slab_idx`; regions carry the LOCAL half), or -1 if the arena
//! is exhausted or one tensor exceeds a whole slab.
[cold_path]
def arena_place(wq : uint8 const?; ws : uint8 const?; n, rows : int64; fmt : int) : int64 {
    if (!key_exists(g_gpu.arenas, fmt)) {
        return -1l
    }
    let need = kq_blocks_for(n, rows, fmt)
    unsafe {
        var a & = g_gpu.arenas[fmt]
        if (a.blocks + need > a.cap_blocks) {
            return -1l
        }
        if (need > a.slab_cap) {
            to_log(LOG_WARNING, "dasLLAMA vulkan arena: a single {need}-block tensor exceeds the {a.slab_cap}-block slab cap (fmt {fmt}) - unservable on this device\n")
            return -1l
        }
        // a tensor never straddles slabs: walk to one with room (reload replays existing slabs),
        // opening a fresh one past the end
        while (a.cur < length(a.slabs) && a.slabs[a.cur].used + need > a.slabs[a.cur].cap) {
            a.cur++
        }
        if (a.cur >= length(a.slabs) && !arena_open_slab(a)) {
            return -1l
        }
        var s & = a.slabs[a.cur]
        let blk = s.used
        s.used += need
        a.blocks += need
        let bb = arena_block_bytes(fmt)
        if (!g_gpu.dry) {
            upload_region_at(s.wqbuf, blk * bb.wq, wq, need * bb.wq)
            upload_region_at(s.wsbuf, arena_ws_off(fmt, blk), ws, arena_ws_bytes(fmt, need))
        }
        return int64(a.cur) << 32l | blk
    }
}

//! Arena seam: reserve one format's arena for `cap_blocks` 32-weight blocks (q8) or 256-weight
//! superblocks (kq). false = over the shard cap or no device — the caller turns that into a decline.
def vk_arena_reserve(fmt : int; cap_blocks : int64) : bool {
    if (!vk_moe_init()) {
        return false
    }
    return arena_reserve(fmt, cap_blocks)
}

//! Arena seam: place + upload one [rows x n] tensor from the loader's gathered device-layout
//! planes. Returns its block index (what the meta's weight base wants), or -1 if exhausted.
def vk_arena_place(wq : array<uint8>; ws : array<uint8>; n : int64; rows : int64; fmt : int) : int64 {
    if (!vk_moe_init() || empty(wq) || empty(ws)) {
        return -1l
    }
    if (!kq_rows_ok(n, fmt)) {
        to_log(LOG_WARNING, "dasLLAMA vulkan arena: plane declined - row length {n} is not a {kq_unit(fmt)}-block multiple (fmt {fmt})\n")
        return -1l
    }
    return arena_place(unsafe(addr(wq[0])), empty(ws) ? null : unsafe(addr(ws[0])), n, rows, fmt)
}

// the prefill twin of arena_ensure_scratch below: same arena, the batch GEMM scratch set
def arena_ensure_batch(fmt : int) {
    unsafe {
        var a & = g_gpu.arenas[fmt]
        if (a.batch_ready) {
            return
        }
        ensure_batch_state()
        a.batch_meta = make_host_buf(BATCH_META_BYTES, true)   // the class-layout schedule staging
        a.batch_ready = true
    }
}

// Per-format arena dispatch scratch (the class set over it builds in the prefill module —
// a.meta carries the class-layout region pairs). Lazy: a format only pays when it dispatches.
def arena_ensure_scratch(fmt : int) {
    unsafe {
        var a & = g_gpu.arenas[fmt]
        if (a.ready) {
            return
        }
        make_gemv_scratch(a)
        a.ready = true
    }
}

// The single-op seams (vk_add_rms / vk_rope_kv_store / vk_decode_attn) live in
// dasllama_vulkan_seams — the class rail; their scratch handles stay on g_gpu here.

// The arena FFN chain (ensure_af_state + vk_arena_ffn) lives in dasllama_vulkan_prefill on the
// class rail; its scratch handles stay on g_gpu here.

//! True when a Vulkan device is up (probes lazily). Non-panicking — the resident-driver seams that
//! `verify(vk_moe_init())` are fine on this hardware, but a test wants to feint on a headless box.
def vk_device_ready() : bool => vk_moe_init()

let RKS_MAX_QD = 8_192l
let RKS_MAX_KVD = 1_024l
let RKS_MAX_CTX = 4_096l   // K/V mirror rows in the standalone-kernel scratch
let KV_READBACK_ROWS = 256l   // bulk mirror->host hydration chunk (rows per submit)

// ===== resident-driver state + the fill-meta family (the driver itself is decode/prefill) =====
// One cb/token: residual + KV mirror stay device-side, host only uploads x + rope row, reads logits.
// v1 re-records per token (still 1 submit). Activations quantized on-device before each GEMV.

//! the fused add+rms+requant stamps, by the consumer's block form and whether the normed row is stored beside the quants
enum RqStamp {
    rq      //!< Q8_0 quants
    rqx     //!< Q8_0 quants, the row stored (a Q8_0 recurrent head or a router reads it as floats)
    rqk     //!< Q8_K superblocks (a K-quant consumer)
    rqkx    //!< Q8_K superblocks, the row stored
    rq_b    //!< Q8_0 quants over the N-row command's rows, a row a workgroup (the rows form of `rq`; the other stamps have none)
}

struct RLayer {
    // arena block indices + formats for this layer's 7 planes
    bq, bk, bv, bo, b1, b3, b2 : int64
    fq, fk, fv, fo, f1, f3, f2 : int
    // the layer's descriptor sets (built once, referenced every token)
    s_quant_xb : VkDescriptorSet    // requant class set for the attn-norm activation
    s_quant_dno : VkDescriptorSet   // the deltanet o row's Q8_K requant (a K-quant out plane)
    s_q, s_k, s_v : VkDescriptorSet  // q/k/v class GEMV
    s_kv : VkDescriptorSet          // merged k+v two-region class GEMV (fk == fv: same arena planes)
    kv_merged : bool
    s_qkv : VkDescriptorSet         //! the q+k+v region GEMV (one format, one slab): q in kvd-row pieces, then k, then v
    qkv_merged : bool
    s_qkn : VkDescriptorSet         // per-head q/k rmsnorm class set (qk_norm models only)
    s_qkn_rope : VkDescriptorSet    // the fused qk-rmsnorm + rope + KV store (qk_norm models only; per-token words ride the shared TokMeta)
    pf_s_qkn_rope : VkDescriptorSet //! the window's form of it over the prefill planes, made on the first window that takes it
    s_rope : VkDescriptorSet        // rope + KV store class set
    s_kv_store : VkDescriptorSet    //! a block codec's store of the staged rows into the mirror
    s_unrot : VkDescriptorSet       //! tq4: the attention rows out of the rotated basis
    s_attn : VkDescriptorSet        // decode attention class set
    s_attn_tile : VkDescriptorSet   //! the flash tile's decode form over the layer's mirror, its pieces in the attention's partials plane
    attn_tile : bool                //! the layer's rows of one session attend on the tile form (`rd_attn_tile_ok`)
    attn_tile_far : bool            //! a flat layer whose one row past the wide position attends on the tile form (`rd_attn_tile_far_ok`)
    s_quant_at : VkDescriptorSet
    s_wo : VkDescriptorSet
    s_gu_n : VkDescriptorSet        //! the fused gate-up GEMV's N-row set over the rows' planes (`Q8GemvGuNT`'s stamps), where `gate_up_fused`
    wo_ar : bool                    //! the wo GEMV carries the post-attention residual step as its last workgroup's epilogue (`Q8GemvAr`)
    s_wo_ar : VkDescriptorSet
    down_ar : bool                  //! the down GEMV carries the post-FFN residual step the same way
    s_down_ar : VkDescriptorSet
    s_addr_ffn : VkDescriptorSet
    s_addr_ffn_rq : VkDescriptorSet   // the fused add+rms+requant twins of addr_ffn / addr_next
    s_quant_xb2 : VkDescriptorSet
    s_gate, s_up : VkDescriptorSet
    s_actrq : VkDescriptorSet
    s_gu : VkDescriptorSet          //! the fused gate + up + act + Q8_0 requant dispatch (`Q8GemvGuN1`), where the triple is q8 with a Q8_0 feed
    gate_up_fused : bool
    s_gu_merged : VkDescriptorSet      //! the gate + up two-region class GEMV (f1 == f3, one slab): the one-row command's one dispatch over both planes
    s_actrq_merged : VkDescriptorSet   //! ... and its act set, the up side read `hid` past the gate's in the gate buffer
    gu_merged : bool
    s_down : VkDescriptorSet
    s_addr_next : VkDescriptorSet
    s_addr_next_rq : VkDescriptorSet
    s_addr_ffn_rq_b, s_addr_next_rq_b : VkDescriptorSet   //! the N-row command's fused sites over the rows' planes, where the feed is Q8_0
    rq_ffn_stamp : RqStamp          //! the FFN site's: the triple's or the experts' feed form, the row stored for a router
    rq_next_stamp : RqStamp         //! the next-layer site's: the following head's feed form, the row stored for a recurrent head
    // host-visible per-dispatch buffers: the class GEMV region pairs
    m_q, m_k, m_v, m_wo : HostBuf
    m_gate, m_up, m_gu, m_down : HostBuf
    made : bool
    // the layer's attention geometry (an attention layer's class: gemma-4's sliding and global layers differ in head size and kv width)
    hs, qd, kvd, hid, rot : int64   //! head size, query width, kv width, dense FFN width, rotary width per head
    kv_mul : int64                  //! query heads per kv head
    window : int64                  //! positions a sliding layer attends over; 0 = every position
    ring : int64                    //! a sliding layer's ring rows (`kv_ring_row`); 0 = seq_cap rows, a position each
    mir_base : int64                //! this layer's first unit in its K/V mirror slab, one region's layout (its rows are seq_cap x the row's units from there, or `ring` rows)
    mir_slab : int64                //! the K/V mirror slab the layer's rows sit in (`rd_k_slab` / `rd_v_slab`)
    cbase : int64                   //! its rope class's row base inside a position's cos/sin plane
    boff : int64                    //! its row base in the q/k/v bias plane
    pf_fa : bool                    //! the window chain takes the cm2 flash tile on this layer (its head size has a stamp)
    pf_fakhr : bool                 //! ... or the KHR flash tile, where the device has KHR cooperative matrices and no cm2 flash
    pre_post : bool                 //! the residual steps norm their add partner first (the post-attention and post-FFN norms of a gemma)
    gelu : bool                     //! the dense FFN's activation is the tanh gelu (GeGLU), else silu
    vfk : bool                      //! no v plane: V is the raw k row at its own rms (the v GEMV and its set stay unused)
    vnorm : bool                    //! V scaled by its own rms, weightless
    out_scale : float               //! the FFN residual step's scale on the sum; 1.0 = none
    kv_shared : bool                //! Q only: the K/V GEMVs, the k/v norms and the mirror store stay off; attention reads the donor's rows at mir_base
    attn_cap : float                //! the attention logit softcap on the scaled scores (gemma-2: 50); 0 = none - the cm2 flash tile's cap stamps take it at h256
    // the per-layer-embedding branch (gemma-4 E-series): gate [dim x ple] and proj [ple x dim] planes, their sets and metas
    ple : bool
    bpg, bpp : int64                //! the arena blocks; -1 where the plane is the file's f32 rows (`ple_gf32_dev` / `ple_pf32_dev`)
    fpg, fpp : int                  //! the gate's and the projection's formats
    s_ple_x : VkDescriptorSet       //! the residual row requantized as it is (the gate GEMV's feed)
    s_ple_gate, s_ple_proj : VkDescriptorSet
    s_ple_act : VkDescriptorSet     //! gelu(gate) x this layer's side-input row, requantized (the proj GEMV's feed)
    ple_fused : bool                //! the branch in three dispatches: the FFN residual step quantizes the row it writes (the gate's feed), the act rides the proj GEMV
    s_ple_ar_rq : VkDescriptorSet   //! the residual step + raw Q8_0 requant (`GkAddRmsArgs.no_norm`)
    s_ple_pa : VkDescriptorSet      //! the act + requant + proj GEMV (`Q8GemvPleAct`)
    m_pg, m_pp : HostBuf
    // the recurrent (deltanet) form - the attention fields above stay unused on such a layer
    recurrent : bool
    mir_idx : int64 = -1l           // this attention layer's K/V mirror slot; -1 = recurrent (no KV)
    qsa_slot : int64 = -1l          //! the layer's QSA indexer slot (`vk_rdec_set_qsa`); -1 = its attention reads every key
    pf_qsa_fa : bool                //! the window's flash tile on this indexer layer has its masked stamp (`pf_s_fa_qsa`)
    pf_moe_xmap : bool              //! the routed block's gate and up tiles read the token rows through the bucket-row map (`pf_moe_block`)
    pf_gact : bool                  //! the routed block's activation rides its up tile's store: the gate rows land behind the hidden plane's half rows (`pf_moe_gate_off`)
    pf_xt_cvt_set, pf_xt_inv_set : VkDescriptorSet   //! ... the token rows as half floats into the gathered plane's head, the map behind them
    pf_qsa_ga : bool                //! ... and the layer has the gather tile's set (`pf_s_fa_ga`)
    pf_s_fa_ga : VkDescriptorSet
    pf_s_fa_qsa : VkDescriptorSet
    bqkv, bz, bout, bbeta, balpha : int64   //! arena blocks: fused qkv, z gate, out projection, the beta/alpha rows (-1 on the f32 arm)
    fqkv, fz, fout : int
    fbeta, falpha : int             //! the beta/alpha planes' formats (their tags); unread on the f32 arm
    ba_off : int64                  // the f32 arm: this layer's [beta ; alpha] row base in dn_ba_dev (elements)
    s_dnqkv, s_dnz, s_dnout : VkDescriptorSet
    s_dnbeta, s_dnalpha : VkDescriptorSet   //! the plane arm: each plane's GEMV in its format, landing in the smalls at the beta/g rows
    s_dnba : VkDescriptorSet                //! f32 arm: the f32 router-form GEMV over dn_ba_dev, two pushes
    s_dnstep : VkDescriptorSet
    m_dnqkv, m_dnz, m_dnout, m_dnbeta, m_dnalpha : HostBuf
    dn : array<DnStep>
    roll_off : int64                //! this layer's byte offset in a rollback scratch row (`RDec.roll_dev`): its slot state, then its ring pair
    snap_off : int64                //! ... and in a checkpoint row (`RDec.snap_dev`), the same shape
    // the prefill window chain's per-recurrent-layer sets (built by pf_setup; the smalls/state differ per layer)
    pf_dn_conv_set : VkDescriptorSet       // pf_dnqkv -> pf_dnconv, this layer's smalls (taps + hist)
    pf_dn_scan_set : VkDescriptorSet       // pf_dnconv + this layer's state + smalls -> the o rows (the sequential scan)
    pf_dn_scan32 : bool                    //! the layer's scan runs the 32-row form (`pf_dn_scan32_set`)
    pf_dn_scan32_set : VkDescriptorSet
    pf_dn_scan_chunk_set : VkDescriptorSet //! pf_dnconv + this layer's state + smalls -> the o rows under the chunked scan's class, built where the device has the KHR tiles
    pf_dn_scan_p3_set : VkDescriptorSet    // pf_dnz + dn_ws + this layer's smalls (the gated out-norm)
    pf_dn_p3hx : bool                      //! `pf_dn_p3hx_set` is made: the gated out-norm that lands the out feed's half rows itself
    pf_dn_p3hx_set : VkDescriptorSet
    pf_dn_tail_set : VkDescriptorSet       // pf_dnqkv last taps rows -> this layer's smalls ring image
    pf_dn_captail_set : VkDescriptorSet    //! pf_dnqkv rows before a capture's row (the entry image under the taps) -> the checkpoint row's ring image 0
    pf_dn_ba_set : VkDescriptorSet         //! f32 arm: dn_ba_dev + pf_xb -> this layer's smalls (the f32 tile GEMM)
    pf_dn_cvt_set : VkDescriptorSet        // the cm2 route: pf_xb -> pf_xf, the qkv / z GEMMs' f16 feed
    pf_router_khr : bool            //! the window's router rides the half-float KHR GEMM (`pf_router_khr_set`)
    pf_router_khr_set : VkDescriptorSet
    pf_f16g_router_set, pf_f16g_router_red_set, pf_router_cvt_set : VkDescriptorSet   //! the MoE block's router on the cm2 route: pf_xb -> pf_xf, router16 x pf_xf into the split-k planes, the reduce into the logits
    m_pf_dnqkv, m_pf_dnz, m_pf_dnout, m_pf_dnbeta, m_pf_dnalpha : HostBuf   // the prefill GEMMs' region metas
    //! the MoE form: the routed expert triple beside the dense triple (the shared expert's, or none: b1 < 0)
    moe : bool
    router_slot : int64 = -1l       //! this layer's slot in the router plane (the MoE layers in order)
    be1, be3, be2 : int64           //! arena blocks of the expert stacks [ne x nfe x dim] / [ne x nfe x dim] / [ne x dim x nfe]
    fe1, fe3, fe2 : int
    xe_own : bool                   //! the experts' feed is its own image: their quant form differs from the dense triple's
    s_quant_xe : VkDescriptorSet    //! the second requant of xb, the experts' form
    pre2_fused : bool               //! the gemma-4 routed feed's norm and requant as one dispatch (`s_pre2_rq`, an ArRq stamp with the add off)
    pre2_stamp : RqStamp
    s_pre2_rq : VkDescriptorSet
    rtn_fused : bool                //! the gemma-4 router takes its own rms of x (`GkRouterArgs.norm_on`): no norm dispatch before it
    s_router, s_topk : VkDescriptorSet
    s_egate, s_eup : VkDescriptorSet
    s_eact : VkDescriptorSet
    egu : bool                      //! the gate and up GEMVs, the act and its Q8_0 requant as one dispatch (`GEMV_SHELL_GU`'s stamps)
    s_egu : VkDescriptorSet
    s_edown : VkDescriptorSet
    edown_sum : bool                //! the routed down GEMV sums the k rows under their weights itself (`Q51GemvSum`): the combine reads one row
    s_edown_sum : VkDescriptorSet
    comb_rq : bool                  //! the combine quantizes the next head's Q8_0 feed itself (`ClsArCombRq`, the gemma-4 form's `ClsArCombG4Rq`): no requant dispatch follows - decided once for both commands, with the combine sets (`rd_ensure_comb_sets`)
    s_comb_rq : VkDescriptorSet
    s_ple_ar_rq_n : VkDescriptorSet //! the N-row command's fused FFN step on a PLE layer: the rows quantized as they are (the `rq_b` stamp of `s_ple_ar_rq`)
    s_topk_n : VkDescriptorSet      //! the N-row command's per-row top-k (`TopKN`) over the routed block's planes
    pf_router_set, pf_topk_set, pf_sched_set, pf_gather_set : VkDescriptorSet   //! the window chain's MoE block
    pf_e1_set, pf_e3_set, pf_e2_set : VkDescriptorSet   //! the expert tiles over the device-written schedules: the s column's
    pf_e1m_set, pf_e3m_set, pf_e2m_set : VkDescriptorSet   //! ... and the m column's, over the same planes
    mmq_gu_m, mmq_gu_s, mmq_dn_m, mmq_dn_s : bool   //! the columns of the layer's routed block that ride the int8 tiles: the gate and up m and s pieces, the down's
    pf_mmq_feed_set, pf_mmq_inv_set, pf_e1q_set, pf_e1qm_set, pf_e3q_set, pf_e3qm_set : VkDescriptorSet
    pf_mmq_feed16_set, pf_e2q_set, pf_e2qm_set : VkDescriptorSet
    pf_eact_set : VkDescriptorSet
    pf_grq_set : VkDescriptorSet    //! the Q8-fed chain's requant of the gathered rows into the expert tiles' feed
    pf_arcomb_set, pf_arcomb_f16_set : VkDescriptorSet   //! the residual step with the combine folded in: the f32 and f16 normed-row forms
    moe_g4 : bool                   //! the gemma-4 form: the dense triple is a parallel shared expert, the routed feed and the router take their own norms of x, the combine norms both branches (`ClsArCombG4`)
    experts_host : bool             //! the routed experts serve on the host: no expert planes, the router alone runs here and the token command ends its segment after it
}

//! the layer's dense FFN triple is placed: its own FFN, or an MoE layer's shared expert (an MoE layer without one has none)
def has_dense_triple(L : RLayer) : bool => L.b1 >= 0l

//! the indexer's token-step sets that read a token meta block: the trunk's rows read the token command's block, the draft
//! head's rows the head's own
struct QsaTokSets {
    query, query16, select, list : VkDescriptorSet
    select_parts : VkDescriptorSet[5]   //! the selection in parts, a set a launch (`set_qsa_select_parts`); unset where `RDec.qsa_parts` is 1
}

//! the indexer's sets that bind one indexer layer's key planes: a token step's, or a window's (`score_cm2` is the window's alone)
struct QsaKeySets {
    store, pool, score, score_khr, score_cm2 : VkDescriptorSet
}

//! the planes an indexer layer's key sets share with every other layer: the projected rows, their query heads as half floats and the
//! scores, with the score tiles that serve over them
struct QsaRowPlanes {
    proj, q16, score : uint64
    proj_bytes, q16_bytes, score_bytes : int64
    khr, cm2 : bool
}

//! one hyper-connection mixer site's planes: the down [low_rank x hc_dim] and up [hc_dim x low_rank] arena blocks, their GEMV sets and region metas
struct HcSite {
    bdown, bup : int64
    fdown, fup : int   //! the planes' formats: q8, or a superblock format the mixer seats take (`vk_rdec_hc_fmt_ok`)
    s_down, s_up : VkDescriptorSet
    m_down, m_up : HostBuf
}

//! a routed layer's hot expert pool: `RDec.hot_slots` slots of one expert's three planes each, in the planes' device layout,
//! each plane a stack of the tier at a base of its own so the expert chain of a window finds it by offset
struct RdHotLayer : HotLayerGeom {
    st1, st3, st2 : int                 //! the planes' stacks
    s_gate, s_up, s_down : VkDescriptorSet
    dma_value : uint64                  //! the transfer timeline at the last DMA fill into this layer's slots: the next hit chain waits it
    cmds : array<VkCommandBuffer>       //! the hit chain a region count, [nb x k + 1]: recorded on first use (a step's hits, or the verify rows' k-padded hits a row)
    recorded : array<bool>
}

//! the N-row token command's kernel classes on this device: built once before a step commits to the command, or one declined
enum NRail {
    unasked
    built
    declined
}

//! the one-row command's chained step: the next step submitted behind the running one, its token the running step's pick
struct RdChain {
    pend : bool          //! a chained step is in flight or landed and not yet taken
    region : int64
    pos : int64          //! the position it steps
    slot : int           //! its staging and landing slot
    xv : uint64          //! the transfer timeline value its landing completes at
    pred : int64         //! the token it stepped: the running step's pick
    logits : bool        //! it lands its logits beside its pick
    next_slot : int
    ask : bool           //! the caller asked this step to chain the next (`vk_rdec_chain_ask`), with the next position's rope row
    cos_next : array<float>
    backoff : int        //! the adaptive mode's steps left unchained after a miss
    backoff_len : int
}

//! one shard of the n-gram table on the device: a run of whole heads under the device's allocation cap, with the sets its
//! gather binds - the decode step's planes and the prefill window's
struct VkNgramShard {
    dev : uint64
    bytes : int64
    h0, nh : int64          //! the shard's first head, the heads it holds
    row0 : int64            //! the shard's first table row
    s_dec : VkDescriptorSet
    s_pf : VkDescriptorSet
}

struct RDec {
    ready : bool
    tokens_served : int64
    weight_bytes : int64          // the plan's weight bytes on the device (the warm-up self-check's bandwidth floor)
    n_layers, dim, qd, kv_dim, head_size, n_heads, kv_mul, hidden, vocab, seq_cap : int64
    draft_rows : int64            //! the classifier rows a draft scores (`vk_draft_rows`), fixed when the driver is prepared: the recorded draft command and its landing read one value
    neox : bool
    kv_dt : KVDtype               //! the mirror codec
    qk_norm : bool                // per-head q/k rmsnorm role armed (norms buffer carries the rows)
    norms_bytes : int64           // full norms buffer size (grows past the fixed layout under qk_norm)
    ar_scal_off : int64            // eps/ascale pair, appended to the norms buffer (float units) —
                                   // the fused ar+requant needs binding 4 for its scale output
    cos_elems : int64              //! a position's cos/sin plane: every rope class's row (cos[half] + sin[half]) end to end
    mir_units : int64              //! one K/V mirror slab's units a region, the slack included - the widest slab's, so every slab and every region share one stride: elements, or blocks under a block codec
    eps, scale : float
    // per-token device buffers
    x_dev, xb_dev : uint64        // residual, normed activation
    xq_dev, xs_dev : uint64       // quantized activation (shared across the layer's GEMVs)
    q_dev, kv_dev : uint64        // roped q; the k/v projection buffer rope reads (k@qd, v@qd+kvd)
    attn_dev : uint64             // attention output
    attn_part_dev : uint64        //! the split decode attention's pieces [rows x heads x attn_nsplit x (head_size + 2)], then its arrival counters
    attn_cnt_off : int64          //! the counters' word offset in that plane
    ar_cnt_dev : uint64           //! the epilogue GEMVs' arrival counter (one word: the dispatches are sequential), zero between dispatches
    attn_nsplit : int64           //! key splits a head the token command dispatches (1 = the unsplit pass; `da_nsplit`)
    aq_dev, as_dev : uint64       // quantized attn (wo input)
    gate_dev, up_dev : uint64
    ffnout_dev : uint64
    xb2_dev : uint64              // wo output
    k_slabs, v_slabs : array<uint64>   //! the K/V mirror, one buffer pair a slab - a contiguous run of attention layers whose `regions` copies of `mir_units` units bind under the device's range: a layer's seq_cap rows sit at RLayer.mir_base in slab RLayer.mir_slab
    kst_dev, vst_dev : uint64     //! a block codec's staged rows: the token command's float K and V rows [nb x kv_dim], which the codec's store quantizes into the mirror
    stage_tok : HostBuf           //! ... and the token block the staging stores read: row r at position r of the staged planes
    pf_kst, pf_vst : uint64       //! the prefill window's staged rows [pf_np x kv_dim]
    pf_kv_store_sets : array<VkDescriptorSet>   //! a block codec's window store, one set a slab
    pf_unrot_set : VkDescriptorSet  //! tq4: the window's attention rows out of the rotated basis
    tq4_signs_dev : uint64          //! tq4: the rotation's sign row, `KV_TQ4_SIGNS` floats
    regions : int64 = 1l          //! one mirror region per served stream: a region is a session's whole K/V history, addressed as a unit offset into both sides
    region : int64                //! the region every mirror address and the submitted token command resolve against (`vk_rdec_select_region`)
    n_attn : int64                // attention layers = mirror slots
    q_gated : bool                // the q GEMV writes [q | gate] per head (2*qd rows); rope/attention read q head-strided
    rot : int64                   // rotary width per head (hs, or the partial-rope width)
    // the hybrid (deltanet) form: geometry + the buffers every recurrent layer shares
    hybrid : bool
    dn_cd, dn_kd, dn_di, dn_nvh, dn_nkh, dn_ds, dn_dconv : int64
    dn_decay_grows : bool   //! some recurrent head's `a` is positive: its decay passes 1, its state grows past the chunked scan's f16 pairs
    dn_ba_f32 : bool              //! beta/alpha rows come as f32 in the file (dn_ba_dev, f32 on the device) rather than arena planes
    dn_zsig : bool                //! the deltanet out-gate is sigmoid(z): the step kernel's `ZSIG` stamp serves (qwen4exp)
    dn_state_f16 : bool           //! the slots' state and a checkpoint row's state part are half floats (`RdecDnGeom.state_f16` at the prepare)
    dn_proj_dev : uint64          // [cd + di] floats: the fused qkv row, the z row at cd
    fused_sets_made : bool        //! the fused add+rms+requant sites' stamps and sets are picked once, at the first record
    rq_pro_stamp : RqStamp        //! the prologue site's: layer 0's feed form, the row stored where its head reads floats
    dn_ba_dev : uint64            //! f32 arm: every recurrent layer's [beta ; alpha] rows, [2 x nvh x dim] per layer, f32
    dn_ba_bytes : int64
    dn_oq_dev, dn_os_dev : uint64 // the step's Q8_0 o row - the out GEMV's activation image
    dn_of_dev : uint64            // the step's f32 o row for a K-quant out plane - the Q8_K requant's source
    dn_parity : array<int>
    pf_dn_cur : array<int>        //! a window call's ring image per region: the next window of the region's segment reads it, its tail lands in the other
    norms_dev : uint64           // rms_att[l]/rms_ffn[l] interleaved + final, uploaded once
    bias_dev : uint64             // the q/k/v projection biases, per layer [q | k | v] (qwen2; 0 = the model has none)
    bias_bytes : int64
    has_bias : bool
    sinks_dev : uint64            //! the per-head attention sink logits, [n_heads] a layer (gpt-oss; 0 = the model has none)
    sinks_bytes : int64
    has_sinks : bool
    has_obias : bool              //! the attention output bias rows ride the norms plane (`RD_NORM_OBIAS`) and the residual steps add them
    cos_dev : uint64              // this token's rope row (cos[half] + sin[half])
    logits_dev : uint64
    x_host, logits_host : HostBuf
    log_xfer : bool               //! the logits leave the device on the transfer queue (a device with the transfer family armed); off, the token command copies them itself
    xlog_cmd : array<VkCommandBuffer>[3]   //! ... the copy commands by landing kind (`RdXlog`) and row count (index 0 unused; the one-row command lands at 1), recorded on first use
    late_cmd : array<VkCommandBuffer>      //! ... one row of the logits plane down late, a command a row (`vk_rdec_logits_rows`), recorded on first use
    late_recorded : array<bool>
    xlog_recorded : array<bool>[3]
    pick_dev : uint64             //! the rows' argmax ids (`ClsArgmaxPart` then `ClsArgmaxFin`, after the epilogue), and their host landing
    pick_host : HostBuf
    sel_on : bool                 //! the selection kernel built: a sampled stream's ask lands the rows' survivors instead of the rows (`vk_rdec_sel_ask`)
    sel_words : HostBuf           //! the rows' sampler words the ask pokes a step (CLS_SEL_WORDS a row)
    sel_hdr_dev, sel_id_dev, sel_val_dev, sel_rec_dev : uint64   //! the selection's landing planes: a row's header, survivor ids and logits, recent-window logits
    sel_host : HostBuf            //! ... and their host landing, the four planes packed in that order (`cls_sel_plane_off`)
    s_select : VkDescriptorSet
    sel_cmd : array<VkCommandBuffer>   //! the selection command by row count - a full barrier behind the token command, the dispatch, the copy where no transfer family lands it - recorded on first use
    sel_recorded : array<bool>
    ch_meta : array<HostBuf>      //! the chained step's staged TokMeta row and rope row, two slots the chained steps alternate
    ch_cos : array<HostBuf>
    ch_logits : array<HostBuf>    //! ... its landing a slot: the logits row and the pick
    ch_pick : array<HostBuf>
    ch_pro_cmd : array<VkCommandBuffer>   //! ... its prologue a (region, slot), recorded on first use
    ch_pro_recorded : array<bool>
    ch_xlog_cmd : array<VkCommandBuffer>  //! ... its landing copy a (slot, logits landed)
    ch_xlog_recorded : array<bool>
    ch_snap_dev : uint64          //! the chained region's recurrent states as the step before the chained one left them
    ch : RdChain                  //! the chained step in flight
    carry : bool                  //! the plan's carry, whatever the knob said at the load: the landing's planes exist, and the final site can store the rows' post-final-norm hidden in xb_dev and land it into hid_host beside the logits (a NextN-headed model whose tier installed the landing)
    carry_live : bool             //! the carry as this step wants it - `carry` and the speculative round on; a flip re-records the commands whose last site stores or lands the row (`rd_carry_sync`)
    carry_assist : bool           //! an attached assistant drafter reads the carry every step, the speculative knob notwithstanding (`vk_rdec_carry_arm`)
    hid_host : HostBuf            //! the landed carry rows: the token command's, or the window chain's last row at row 0
    cap_slots : array<int64>      //! a trunk layer's slot among the layers the block drafter captures, -1 = not captured; empty = no capture
    cap_n : int64                 //! the captured layers
    cap_host : HostBuf            //! the token and verify commands' captured rows, [slot][nb][dim]
    cap_win_host : HostBuf        //! the window chain's, [slot][cap_win_rows][dim]
    cap_win_rows : int64
    head_norm_base : int64        //! the NextN draft head's norm block in the norms plane (`rdec_head_norm_base`); 0 = prepared without the head
    head_on : bool                //! the head is set (`vk_rdec_set_head`): the draft command serves
    head_planned : bool           //! the load plans a head: false = a trunk whose verify steps its rows with no head row (a block drafter's round)
    v_plain : bool                //! the recorded verify commands step the rows with no head row (a block drafter's round); a call of the other form re-records them
    head : RLayer = RLayer()      //! the head's layer (index n_layers), kept out of `layers` and the token command's trunk walk
    head_eh_blk : int64           //! the head's eh_proj plane's arena block and format
    head_eh_fmt : int
    head_m_eh : HostBuf
    head_s_eh, head_s_cat_ar, head_s_cat_rq : VkDescriptorSet   //! the head's eh_proj GEMV, the embed and carry norms, the concatenated row's requant
    head_cat_in_dev, head_cat_dev : uint64   //! the head's [embed ; carry] rows as the host uploads them, a row pair a head row (`nb` pairs), and their [enorm ; hnorm] image the eh_proj GEMV reads
    head_cat_host : HostBuf
    head_tok : HostBuf            //! the head rows' own TokMeta block and rope rows: the verify's head rows sit a position below its trunk rows
    head_cos_dev : uint64
    head_cos_host : HostBuf
    head_s_hx_ar : VkDescriptorSet   //! the verify's head attention norm of the eh_proj rows into cat (`head_s_cat_rq` quantizes them): xb keeps the trunk rows the landing reads
    head_s_cat2_self, head_s_cat2_emb : VkDescriptorSet   //! the chain's stream cat rows off the normed embed in the cat's row 0 (the draft) or in `xb2_dev` (the verify warm)
    pf_head_ask : bool            //! the next window chain warms the head's slab over the prompt rows it serves (`vk_rdec_head_warm_ask`)
    pf_head_rows : int64          //! the head rows the last chain wrote
    pf_head_ready : bool          //! the chain's head planes and sets are built (`pf_head_setup`)
    pf_head_declined : bool       //! or the device declined them, said once
    head_pf_wemb, head_pf_hsrc, head_pf_hcos : uint64   //! the chain's head planes: the window's unscaled embed rows; the trunk's post-norm rows a row down, the previous window's last at row 0; the head rows' rope rows
    head_pf_cat, head_pf_catq, head_pf_cats, head_pf_catf : uint64   //! the chain's head rows' [enorm ; hnorm] image and its eh_proj feed (Q8_0 blocks, or halves on the f16 feed)
    head_draft_cmd : array<VkCommandBuffer>   //! one recorded draft command per region: the head's mirror base rides its push, as the token command's does
    head_draft_recorded : array<bool>
    v_cmd : array<VkCommandBuffer>   //! the same-slab verify commands by row count (index 0 unused; `rd_v_idx`), region-free as the N-row command's on an attention model, a set a region on a hybrid (the rollback copies bake the region's slot), and their unsplit twins
    v_cmd_unsplit : array<VkCommandBuffer>
    v_recorded : array<bool>
    v_rail : NRail = NRail.unasked   //! the verify's form on the armed model: the head, the N-row rail and the head planes' N-column leaves, decided once
    v_why : string   //! why the verify rail declined ("" where it built)
    verify_rows : int64           //! the rows one stream's verify steps at once: the round's depth plus one, within `nb` (0 = the head off or the verify uninstalled)
    roll_dev : uint64             //! the verify's rollback scratch: a row per verify row the round can reject past (`roll_rows` = `verify_rows` - 1), each row every recurrent layer's slot state and ring pair in layer order (`RLayer.roll_off`); 0 = none
    roll_rows : int64
    roll_row_bytes : int64
    ring_roll_dev : uint64        //! the n-gram conv ring as the verify's rows form found it, saved before the rows' commit (`rd_encode_hc_side`), for the rollback to put back; 0 = no ring or no rollback
    snap_dev : uint64             //! the regions' recurrent checkpoints: `RDEC_DN_SNAPS` rows a region, a row every recurrent layer's slot state and ring pair (`RLayer.snap_off`); 0 until the first save
    snap_row_bytes : int64
    pf_snap_bound : uint64        //! the checkpoint rows the window chain's scan and cap-tail sets bind (0 = the smalls placeholder): a save that allocated the rows after the sets leaves them stale
    snap_ring_off : int64        //! ... and, on a hyper-connection model with the n-gram side input, the row's copy of the region's conv ring past the recurrent state
    snap_par : array<int>         //! a checkpoint row's ring parity, the region's when it was saved
    roll_region : int64 = -1l     //! ... the region whose slots the last verify copied (-1 = none to roll back), and that verify's rows
    roll_vrows : int64
    roll_grp_rows : array<int64>    //! by region: its rows of the last joint verify (0 = its last verify was its own) - the rollback's record
    roll_grp_base : array<int64>    //! ... its first rollback row
    roll_grp_off : array<int64>     //! ... and its first row of that step
    vj_seg : array<VkCommandBuffer>   //! the joint verify's commands, one a layout kept: `vj_sig` holds each one's words (the groups, then a region and its rows a group)
    vj_sig : array<int64>
    vj_used : array<int64>            //! ... and `vj_tick` when it last served: the least recently used one records the next new layout
    vj_tick : int64
    h0_host : HostBuf               //! a joint verify's pre-draft carries, a stream each
    pick_part_max_dev, pick_part_id_dev : uint64   //! the first pass's partials: a (max, id) a (row, chunk)
    s_pick_part, s_pick_fin : VkDescriptorSet
    kv_readback : HostBuf         // per-layer K/V row -> CPU cache writeback
    pool_xfer : HostBuf           //! the host pool's staging: a move's every span in one submit (`vk_rdec_kv_xfer`), made at the first move, grown to the largest
    cls_regions_dev : uint64      // the classifier class-GEMV's one-pair regions buffer (device —
                                  // vocab-row dispatches read it from ~150K subgroups)
    cls_set : VkDescriptorSet
    cls_cap : float               //! the final logit softcap the classifier epilogue applies; 0 = none
    nsupp : int64                 //! suppressed token ids the epilogue pins (supp_dev holds them)
    supp_dev : uint64
    cls_epi_set : VkDescriptorSet
    s_prologue : VkDescriptorSet  // xb = rms_att[0](x)
    s_prologue_rq : VkDescriptorSet   // the fused twin (also does layer 0's activation quant)
    s_prologue_rq_b : VkDescriptorSet   //! ... the N-row command's, over the rows' planes
    n_sets_made : bool   //! the N-row command's fused sites are built (a set replacement unmakes them with the one-row command's)
    comb_sets_made : bool   //! the MoE layers' combine form is decided and its quantizing sets built (`rd_ensure_comb_sets`; both commands ask)
    n_rail : NRail = NRail.unasked   //! the N-row command's kernel classes on this device; declined = the command answers 0 rows
    n_decline_said : bool            //! the N-row command's decline reason logged for this model, once
    v_rows_said : bool               //! the verify's row-count mismatch logged for this model, once
    s_quant_final : VkDescriptorSet
    dummy : uint64                // filler for unused bindings
    cls_fmt_marker : int
    cls_blk : int64 = -1l         //! the classifier plane's arena block (`vk_rdec_set_cls`): a second GEMV set over it binds another feed (the block drafter's draft rows)
    layers : array<RLayer>
    cmd : array<VkCommandBuffer>    //! one recorded token command per mirror region: the mirror base is a push constant, baked as the command records
    cmd_unsplit : array<VkCommandBuffer>   //! the unsplit twin: the same chain with the attention at one split, submitted under RD_UNSPLIT_POS
    unsplit_on : bool               //! ... recorded (a device at one split has no twin)
    unsplit_served : int64        //! the tokens the twin served
    tok_recorded : array<bool>    //! per region: cmd holds the whole-token chain, re-submittable as-is
    cmd_wide : array<VkCommandBuffer>   //! the wide twin: the same chain with the attention at RD_SPLIT_WIDE_PIECES, submitted from RD_WIDE_POS, recorded on first use
    wide_on : bool                //! ... exists: the device's split count reaches past the split form's pieces
    tok_wide_recorded : array<bool>
    nb : int64 = 1l               //! the rows the per-row planes hold: RD_NB_MAX, whatever the region count - the batched rows', the verify's and the peel's
    cmd_n : array<VkCommandBuffer>   //! the N-row token commands by row count (index 0 unused): every row reads its own TokMeta entry, so one command serves any region mix
    cmd_n_unsplit : array<VkCommandBuffer>   //! ... and their unsplit attention twins, submitted while every row sits under RD_UNSPLIT_POS; the rows take no wide form (ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split)
    tok_n_recorded : array<bool>
    cmd_seq : array<VkCommandBuffer>   //! the in-order rows commands by row count: one region's consecutive rows, a recurrent layer stepping them one after another in its slot (the short window's peel)
    cmd_seq_unsplit : array<VkCommandBuffer>
    tok_seq_recorded : array<bool>
    cos_host : HostBuf            // this token's rope row, copied to cos_dev in-cmd
    // the per-layer-embedding side input (gemma-4 E-series; ple = 0 elsewhere): this token's [layers x ple]
    // row copied to ple_dev in-cmd, the gate GEMV's [ple] output, and the window chain's position-major rows
    ple : int64
    ple_host : HostBuf
    ple_dev, pleg_dev : uint64
    //! the gate / projection planes that ship F32, every layer's rows in the file's f32 (0 where the kind rides the arena), and
    //! the act's f32 rows the f32 projection reads [nb x ple]
    ple_gf32_dev, ple_pf32_dev, pleact_dev : uint64
    ple_gf32_bytes, ple_pf32_bytes : int64
    pf_ple : uint64
    // the pre-step's projection on device (cm2 route): the per-layer model projection as an f16 mirror [layers*ple x dim],
    // its [ple] norm row, the window's f16 embedding rows and the projected [np x layers*ple] plane, and the three steps' sets
    ple_gpu : bool
    ple_wp_dev, ple_pnorm_dev : uint64   //! the projection - the image's f16 rows as they sit, the token GEMV's and the window tile's one form - and its norm row
    ple_wp_bytes : int64
    ple_tile : bool                      //! the window projects on an f16 tile over `ple_wp_dev`; false = the router GEMV
    pf_plexf, pf_plep : uint64
    pf_ple_cvt_set, pf_ple_gemm_set, pf_ple_ar_set : VkDescriptorSet
    //! the token command's half of the pre-step: the projected [layers*ple] row and the two steps' sets (the f16 GEMV over the embedded row, the per-slice finish)
    tok_plep : uint64
    s_tok_pleproj, s_tok_ple_ar : VkDescriptorSet
    tok_meta : HostBuf            // the shared TokMeta block (pos/cnt), host-poked per token
    // prefill batch buffers (lazy — sized MAX_NPOS x their width) + per-layer prefill sets
    pf_ready : bool
    pf_np : int64                 // MAX_NPOS the buffers were sized for
    pf_x, pf_xb, pf_xq, pf_xs : uint64
    pf_q, pf_kv, pf_v, pf_attn, pf_aq, pf_as : uint64
    pf_gate, pf_up, pf_ffnout, pf_xb2 : uint64
    pf_cos : uint64               // [MAX_NPOS x hs] rope rows
    pf_xf, pf_af, pf_hf : uint64  // cm2 (fmt-6) f16 twin feeds: xb rows, attn rows, hidden rows
    pf_splitk : uint64            // cm2 split-k f32 partial planes (SplitKReduce input)
    pf_splitk_bytes : int64
    // cm2 flash attention (armed by pf_setup when the device carries the fa trio and the mirror
    // is not f32 — the fa tiles bind the mirrors directly)
    pf_facm2 : bool
    pf_fakhr : bool   //! the KHR flash tile armed instead (KHR cooperative matrices, no cm2 flash)
    pf_logits_host : HostBuf      //! the window's logits, a slot of `vocab` a segment: `regions` slots, the one-session window at slot 0
    pf_hid_host : HostBuf         //! the window's final residual rows when the chain is asked for them (`vk_rdec_hidden_ask`), made at the first ask
    pf_seg_windows : int64        //! the windows that held several sessions' chunks as segments (a cell's witness)
    pf_tail_cut_rows : int64      //! the window rows that stopped ahead of a shared-K/V tail (a cell's witness)
    pf_midx_host : HostBuf        //! the last MoE layer's picks, read back for the profile's bucket report
    pf_meta : array<HostBuf>      // one host meta per (layer, role) + prologue/final/cls
    pf_sets : array<VkDescriptorSet>
    @scratch pf_cls_gemm : table<int; VkDescriptorSet>   // GEMM-role class sets, keyed idx*16 + variant (lazy insert, steady-state hit)
    pf_cmd : VkCommandBuffer
    pf_cmd_ring : array<VkCommandBuffer>
    emb_blk : int64 = -1l              //! the token table's arena block (`vk_rdec_set_emb`): -1 = no quantized table placed
    emb_fmt : int                      //! ... its format, the gather's stamp (`emb_cls_ensure`)
    emb_scale : float                  //! ... and the embed scale the one-row command's gather applies
    tok_ids_host : HostBuf             //! the token commands' ids a row, read by their gathers where a row brings one (`EMB_ID_HOST` = the row below)
    tok_xh_host : HostBuf              //! the host's rows for the rows that bring no token id, `nb` of them, read in place by the same gather
    s_tok_emb : VkDescriptorSet        //! the one-row command's gather set
    ple_tbl_blk : int64 = -1l          //! the E-series token table's arena block: the ids prefill gathers pf_ple from it
    ple_tbl_fmt : int                  //! ... its format slot, the table's own tag - the gather's stamp (`emb_cls_ensure`)
    pf_ple_tbl_set : VkDescriptorSet
    s_tok_ple : VkDescriptorSet        //! the one-row command's gather of the step's side row off the table, the host's staged row for a step without an id
    ple_tok_on : bool                  //! ... built: the table placed, the projection held and the step's id on the device
    pf_ids : uint64                    // [MAX_NPOS] token ids for the device-side embed gather
    pf_cap_dev : uint64                //! the window's capture records (`PF_CAP_WORDS`): two words a capture, the row its state stands after and its checkpoint row's float base
    pf_emb_set : VkDescriptorSet
    pf_arq_sets : array<VkDescriptorSet>   // fused ar+rq|f16 per layer: [l*2] = the ffn site, [l*2+1] = addr_next
    // the hybrid arm: the recurrent layers' window planes (the scan rides the tier's dn_ws_dev,
    // the o requant its DN_O_OFF rows -> hq/hs). Per-layer sets live on RLayer (smalls/state differ).
    pf_dnqkv : uint64             // [MAX_NPOS x cd] projected qkv rows
    pf_dnconv : uint64            // [MAX_NPOS x cd] the conv output rows the scan reads
    pf_dnz : uint64               // [MAX_NPOS x di] z rows
    pf_dnbg : uint64              // [2 x MAX_NPOS x nvh] beta rows then alpha rows (the q8 arm's GEMM out; copied into the layer smalls per window)
    pf_dnrq_set : VkDescriptorSet // the o requant (dn_ws_dev DN_O_OFF rows -> hq/hs), shared by every recurrent layer
    pf_dnof : uint64              // the o rows' f16 feed for the cm2 out tile [np x di] (the cm2 route; 0 when the device has no cm2)
    pf_dnof_set : VkDescriptorSet // dn_ws_dev o rows -> pf_dnof, shared by every recurrent layer
    pf_dnof_xs : int64            //! the o feed's row stride (elements): di, or di plus padding on the KHR arm (`khr_row_stride`)
    pf_dnxf : uint64              //! the qkv / z GEMMs' f16 feed at a padded row stride, where `khr_row_stride` pads (else they read pf_xf)
    pf_dnx_xs : int64             //! ... its row stride (elements)
    //! the MoE form: the router plane and the routed block's device state (rdec_prepare_moe)
    moe : bool
    ne, k, nfe, nsh, ner : int64  //! experts, routed slots, the expert width, the shared expert's width (0 = none), the router rows per layer (ne, + the gate row)
    n_moe : int64                 //! MoE layers (the router plane's slots)
    sh_gated, norm_topk, is_gelu : bool
    act_oai : bool                //! the experts' activation is gpt-oss's clamped swiglu (`ACT_OAI`), else silu or gelu by `is_gelu`
    wscale : float
    router16_dev : uint64         //! [n_moe x ner x dim] router rows as f16, the gate row last, the window tile's slack rows behind
    router16_bytes : int64
    moe_ds_dev : uint64           //! [n_moe x ne] the per-expert down scales the top-k folds into its weights (gemma-4); the filler when the model has none
    moe_ds_bytes : int64
    router_bias : bool            //! the router logits take a per-expert bias before the pick (gpt-oss): `moe_rb_dev` holds [n_moe x ne]
    moe_rb_dev : uint64
    moe_rb_bytes : int64
    exps_bias : bool              //! the expert stacks carry bias rows (gpt-oss): gate and up [n_moe x ne x nfe], down [n_moe x ne x dim]
    moe_gb_dev, moe_ub_dev, moe_db_dev : uint64
    moe_gub_bytes, moe_db_bytes : int64
    moe_eidx_dev : uint64         //! the decode's k picks' experts (the biased act and combine's row map)
    pick_log_dev : uint64         //! PROBE SEAM (`set_vk_pick_log_`): every routed block's picks of its last command, a slot of `RDEC_ROUTED_SLOTS` words a routed layer; 0 = not asked
    pf_pick_log : uint64          //! ... and of its last prompt window, a slot of the window's `np x k` words a routed layer
    moe_ident_dev : uint64        //! 0..MAX_ROUTED_SLOTS-1: the decode combine's identity slot map
    ones_dev : uint64             //! MAX_ROUTED_SLOTS ones: the host-summed row's weight in a host layer's combine (one slot, the identity map)
    moe_dlog_dev : uint64         //! the decode's logits row (ner floats)
    moe_dw_dev : uint64           //! the decode's k routing weights
    moe_meta1_dev, moe_meta3_dev, moe_meta2_dev : uint64   //! the decode GEMVs' slot regions, written by the top-k
    moe_xq_dev, moe_xs_dev : uint64   //! the experts' own feed image when their form differs from the dense triple's
    egate_dev, eup_dev, edown_dev : uint64   //! the decode's k expert rows
    pf_nk : int64                 //! the window's slot rows (pf_np x k)
    pf_mlog : uint64              //! [np x ner] logits
    pf_midx, pf_mw, pf_minv : uint64   //! [nk] picks, weights, slot -> bucket row
    pf_bex : uint64               //! [nk] bucket row -> its expert (the biased act's row map)
    pf_msch1, pf_msch3, pf_msch2 : uint64   //! the three expert planes' device-written schedules
    pf_mxg : uint64               //! [nk + slack x dim] the gathered f16 rows
    pf_mmq_xq, pf_mmq_xs, pf_mmq_tok : uint64   //! the window's int8 rows, their block scales, and bucket row -> token row
    pf_mmq_hq, pf_mmq_hs, pf_mmq_ident : uint64   //! the hidden rows' int8 and block scales, bucket order, and the identity row map
    pf_my1, pf_my2 : uint64       //! [nk x nfe] the gate / up rows
    pf_mhf : uint64               //! [nk + slack x nfe] the hidden rows, f16
    pf_mdn : uint64               //! [nk x dim] the routed down rows
    pf_moe_q8 : bool              //! the routed block's Q8-fed chain: no coopmat tile serves the expert planes, so the gathered rows quantize and the sdot4 batch tiles run the expert GEMMs
    pf_mxg32, pf_mgq, pf_mgs : uint64   //! ... its gathered f32 rows and their quants and scales
    //! the hyper-connection form (qwen4exp): the wide residual and the mixer seams every block reads through (`vk_rdec_set_hc`)
    //! the QSA indexer (`vk_rdec_set_qsa`): the projection weights, gains and rope frequencies of every slot, a
    //! raw-key and a pooled-key plane a slot, the regions' rows back to back in each, and the rows' projections, scores and masks
    qsa : bool
    qsa_slots, qsa_nh, qsa_hs, qsa_ratio, qsa_keep, qsa_half, qsa_seq, qsa_cap : int64
    qsa_lw : int64                   //! a decode row's words in the pick lists: the count, the kept blocks, the unfinished block
    qsa_list_dev : uint64            //! the decode rows' pick lists (`QsaListT`), the indexer layers' attention reads
    qsa_parts : int64                //! the parts a row of the seat's whole score plane selects in, 1 = one workgroup a row (`QsaSelectPartsT`)
    qsa_selp_bytes : int64
    qsa_selp_dev : uint64            //! ... and the scratch words of `VK_QSA_PARTS_ROWS` rows, a token step's and a window's
    qsa_tile : bool                  //! a verify's rows score on the KHR tile (`QsaScoreKhr` under `wtok`) off the half-float queries
    qsa_q16_dev : uint64             //! ... the rows' roped query heads as half floats
    qsa_q16_bytes : int64
    qsa_trunk : QsaTokSets       //! the trunk's token-step sets, over the token command's meta block
    qsa_head : QsaTokSets        //! the draft head's sets over its own token meta, where the head holds an indexer slot
    qsa_head_slot : int64 = -1l  //! ... and that slot: the seat's last (`vk_rdec_set_head`); -1 = the head attends to every key
    qsa_eps, qsa_mscale : float
    qsa_w_dev, qsa_gain_dev, qsa_freq_dev, qsa_proj_dev, qsa_score_dev, qsa_mask_dev : uint64
    qsa_raw_dev, qsa_pool_dev : array<uint64>     //! a slot's key planes
    qsa_keys : array<QsaKeySets>     //! a slot's token-step sets over its planes, the head slot's over the head's token meta
    pf_qsa_sets : array<QsaKeySets>  //! ... and its window sets
    s_qsa_proj : VkDescriptorSet
    qsa_w_bytes, qsa_gain_bytes, qsa_freq_bytes : int64
    qsa_raw_bytes, qsa_pool_bytes : int64   //! one slot's plane
    pf_qsa_proj : uint64             //! a window's projected rows
    pf_qsa_gemm : bool               //! the window projects through the f16 GEMM tile (`pf_qsa_planes`)
    pf_s_qsa_cvt, pf_s_qsa_gemm : VkDescriptorSet   //! ... its block input as half floats, and the tile's set
    pf_qsa_wcap : int64              //! the blocks a row's scores and mask hold in the window being recorded (`pf_qsa_keys`)
    pf_qsa_list : uint64             //! the window rows' pick lists (`QsaListT`), `pf_qsa_lw` words a row
    pf_qsa_lw : int64
    pf_s_qsa_list : VkDescriptorSet
    pf_qsa_gathers : bool            //! the window being recorded attends through the gather tile (`pf_qsa_keys`)
    pf_s_qsa_select_reg : VkDescriptorSet   //! the register selection's set, where the class serves (`pf_qsa_sel_reg`)
    pf_qsa_sel_reg : bool
    pf_s_qsa_select_parts : VkDescriptorSet[5]     //! the window's sets of the selection in parts
    pf_qsa_ga_said : bool            //! the load said why its indexer layers have no gather tile
    pf_qsa_tile : bool               //! the window scores on the KHR tile (`QsaScoreKhr`) off the half-float queries
    pf_qsa_tile_cm2 : bool           //! ... or on the cm2 tile (`QsaScoreCm2`) off the projected rows, where the KHR tile does not serve
    pf_qsa_q16 : uint64              //! ... the window rows' roped query heads as half floats
    pf_qsa_q16_bytes : int64
    pf_s_qsa_query16, pf_s_qsa_proj : VkDescriptorSet
    pf_qsa_score, pf_qsa_mask : uint64   //! the window's scores (a chunk of rows at a time) and its rows' masks
    pf_qsa_score_bytes : int64
    pf_s_qsa_query, pf_s_qsa_select : VkDescriptorSet
    pf_s_qsa_bias : VkDescriptorSet      //! the cm2 window's bias chunk: the masks into the score scratch, which the picks no longer read
    pf_qsa_dense_said : bool             //! the load's one line that an indexer layer's window attends dense on this device
    hc : bool
    hc_n, hc_lr : int64           //! the streams, the mixer's low-rank width
    hcres_dev : uint64            //! the wide residual [hc x dim], the token's one copy
    hcxn_dev : uint64             //! the grouped-normed streams [hc x dim]
    hcxnq_dev, hcxns_dev : uint64 //! ... their Q8_0 image, the down GEMV's feed
    hclo_dev : uint64             //! the low-rank row [lr]
    hcloq_dev, hclos_dev : uint64 //! ... activated and quantized, the up GEMV's feed
    hcgate_dev : uint64           //! the up projection [hc x dim]
    hcinj_dev : uint64            //! the site's scatter logits [hc]
    hcn_dev, hcinjw_dev : uint64  //! the mixer weights: the norm rows [sites + 1 x hc x dim] (the trunk's head mixer's after the sites', then a NextN head's own and the carry's), the inject rows [sites x hc x hc_dim]
    hcn_bytes, hcinjw_bytes : int64
    hc_sites : array<HcSite>      //! a site a block seam (2 x layers, then 2 more for the NextN head's block where it rides), then the head mixer's, then the NextN head's own head mixer
    hc_nextn : bool               //! the NextN head rides the chain: `hc_mtp_site` and `hc_hnorm_row` are set
    hc_mtp_site, hc_hnorm_row : int64   //! the site index of the NextN head's own head mixer, and the row index of the carry's norm gammas in `hcn_dev`
    hc_final_site : int64         //! the site index of the trunk's head mixer (past every block seam, the NextN head's included)
    pf_hc_head_ready : bool       //! the window chain's hc head warm planes and sets are built (`pf_hc_head_setup`)
    head_pf_hsrc_w : uint64       //! the shifted wide rows the head warm norms: row 0 the previous window's last wide row, rows 1.. this window's rows 0..wlen-2 [np x hc x dim]
    head_pf_wsm : uint64          //! the head's wide residual rows as eh_proj lands them, stream-major [hc x np x dim]
    head_pf_s_hnorm, head_pf_s_enorm : VkDescriptorSet   //! the carry rows' grouped norm (hsrc_w -> pf_hcxn), the embed rows' norm (pf_x -> pf_xb2)
    head_pf_s_cat2, head_pf_s_cat2_hc : VkDescriptorSet  //! the head rows' cat: [pf_xb2 ; pf_ffnout], and on the chain [pf_xb2 ; pf_hcxn] a stream
    hccarry_dev : uint64          //! the NextN head's carry, uploaded wide [hc x dim]: the prelude norms its streams into the cat rows
    hc_draft_cmd : array<VkCommandBuffer>   //! the hc draft's second segment per region (the first is `head_draft_cmd`): the head's routed sum up, its head mixer, the classifier and the pick
    s_hc_norm_carry : VkDescriptorSet   //! the carry's grouped norm: `hccarry_dev` in, `hcxn_dev` out
    head_s_eh_hc : VkDescriptorSet      //! eh_proj with the cat rows as columns, into the head's wide residual
    hcatq_dev, hcats_dev : uint64       //! the hc cat rows' Q8_0 image [nb x hc x 2 dim] and its scales: eh_proj's feed on the chain
    hccarry_out_dev : uint64            //! the rows' wide residual before the head mixer, the carry's landing source [nb x hc x dim] (the wide panel is reused past it)
    hcsrc_dev : uint64                  //! the verify warm's carry rows: the parked carry, then rows 0 .. n-2 of the rows' wide residual [nb x hc x dim]
    hemb_dev : uint64                   //! the verify's head embed rows [nb x dim]
    hemb_host : HostBuf
    s_hc_norm_vsrc : VkDescriptorSet    //! the verify warm's carry norm: `hcsrc_dev` in, `hcxn_dev` out
    head_s_emb_ar : VkDescriptorSet     //! the verify's embed rows normed under `mtp_enorm`: `hemb_dev` in, `xb2_dev` out
    plepanel_dev : uint64               //! the verify rows' normed gated rows [nb x hc x dim]: the conv reads the rows inside the window off it, the ring past them
    s_ple_commit : VkDescriptorSet      //! the panel's rows into the ring's slots after the rows
    @exact_size v_seg : array<VkCommandBuffer>   //! the split command's verify segments per (region, row count), `nseg` each, recorded at the first verify of that count
    @exact_size v_seg_recorded : array<bool>
    @exact_size n_seg : array<VkCommandBuffer>   //! the split command's N-row token segments per row count, `nseg` each, recorded with `tok_n_recorded`
    s_hc_init, s_hc_norm, s_hc_inj, s_hc_xnrq, s_hc_lorq, s_hc_mix : VkDescriptorSet
    s_hc_comb_a, s_hc_comb_f : VkDescriptorSet   //! the scatter after the attention head (the wo row) and after the FFN (the shared row plus the routed sum)
    s_hc_fold : VkDescriptorSet                   //! a device routed layer's k slot rows under their weights into the routed sum's rows, where a host layer's sum lands
    s_hc_cap : VkDescriptorSet                    //! a captured layer's rows: the streams' mean of the wide residual into the attention block's output plane, dead past its scatter
    //! the n-gram side input before layer `ngram_layer`'s attention mixer (`vk_rdec_set_ngram`)
    ngram : bool
    ngram_layer, ngram_ind, ngram_nrows, ngram_kern, ngram_dil : int64
    ple_emb_dev : uint64          //! the gathered heads row [ind], copied in-cmd from `ple_emb_host`, or gathered on the device under `ngram_dev`
    ple_emb_host : HostBuf
    ngram_dev : bool              //! the home gathers the side input off the table's shards (`vk_rdec_ngram_table`)
    ngram_form : int              //! ... the table's form, an `NGRAM_FORM_*`
    ngram_n, ngram_per, ngram_heads, ngram_hd : int64   //! ... the n-gram size, the heads an order, the heads, a head's elements
    ngram_scale : float
    ngram_shards : array<VkNgramShard>
    ngram_hm_dev : uint64         //! ... the hash constants: the multipliers as (lo, hi) words, then a head's (rows, first row)
    ngram_hm_bytes : int64
    ngram_ctx_host : HostBuf      //! ... a step's ctx words, [nb x `NGRAM_CTX_WORDS`], copied in-cmd to `ngram_ctx_dev`
    ngram_ctx_dev : uint64
    pf_hcctx : uint64             //! ... the prefill window's ctx words, [np x `NGRAM_CTX_WORDS`]
    pleq_dev, ples_dev : uint64   //! ... its Q8_0 image, the key and value GEMVs' feed
    plekey_dev, pleval_dev : uint64   //! the projections [hc x dim], [dim]
    plegated_dev : uint64         //! the gated value rows [hc x dim]
    plehist_dev : uint64          //! the conv ring [regions x nrows x hc x dim]
    plew_dev : uint64             //! the side input's weights: the three norm rows, then the conv taps
    plew_bytes : int64
    ple_bkey, ple_bval : int64
    s_ple_rq, s_ple_key, s_ple_val, s_ple_gate, s_ple_conv : VkDescriptorSet
    m_ple_key, m_ple_val : HostBuf
    //! some routed layers' experts on the host (`vk_rdec_set_host_experts`; a layer registered with no expert blocks): the token command splits at every such block
    experts_host : bool
    nseg : int64                  //! the segments a token takes: the host layers plus one
    cmd_seg : array<VkCommandBuffer>   //! [regions x nseg], recorded once per region
    seg_recorded : array<bool>
    seg_layer : array<int64>      //! the routed layer a segment ends on (the last segment ends on none: -1)
    hx_host : HostBuf             //! the landed FFN-mixed row [dim] a routed block's host sum reads
    hlog_host : HostBuf           //! ... and the router logits row [ner]
    hacc_host : HostBuf           //! the host's routed sum [dim], copied in-cmd into `hacc_dev`
    hacc_dev : uint64             //! the routed sum the FFN seam's scatter reads [dim]: the host's sum, the pool's hit rows added on the device
    //! the hot expert pool (`vk_rdec_hot_layer`): a routed layer's hot experts on the device, their chain run while the host sums the misses
    hot_slots : int64             //! slots a routed layer (0 = no pool)
    hot_layers : array<RdHotLayer>
    hot_meta1, hot_meta3, hot_meta2 : HostBuf   //! the hit chain's region records, written by the host a step
    hot_w : HostBuf               //! the hits' routing weights [k], zero past the hit count
    hot_ident1_dev : uint64       //! 1 .. k: the combine's slot rows, one past the row index so its window starts past 0 and the sum accumulates
    s_hot_rq, s_hot_act, s_hot_comb : VkDescriptorSet
    hot_submits, hot_hits : int64 //! the hit chains submitted and the picks they served
    hot_dma_cmds : array<VkCommandBuffer>   //! the DMA fill's transfer commands, a ring; a layer's misses one batch
    hot_dma_vals : array<uint64>            //! ... the transfer timeline each signalled, waited before its command re-records
    hot_dma_at : int                        //! the ring entry the open batch records into
    hot_dma_open : bool                     //! a batch is recording
    hot_dma_fills : int64                   //! the experts the DMA fill placed
    //! the hyper-connection window chain (`vk_rdec_prefill_hc`): a window's wide rows and mixer panels, its segments cut at every
    //! routed layer's router, the host's routed sums of the rows between them
    pf_hc_ready : bool
    pf_hcres, pf_hcxn : uint64        //! [np x hc x dim] the wide rows, the normed streams
    pf_hcxq, pf_hcxs : uint64         //! ... the normed streams' Q8_0 image (the mixer's down GEMM feed; wider than the shared xq plane)
    pf_hc_f16 : bool                  //! the mixer reads through the fused norm and its GEMMs take the half-float feed (`pf_hc_setup`)
    pf_hc_xs : int64                  //! ... the half-float streams' row stride (elements)
    pf_hcxf, pf_hclof, pf_hcinjp : uint64   //! ... the normed streams, the activated low-rank rows, the streams' scatter shares
    pf_s_hc_normf, pf_s_hc_injsum, pf_s_hc_mixf, pf_s_hc_lof16 : VkDescriptorSet
    pf_hc_normreg : bool                   //! the fused norm runs its register form (`pf_s_hc_normreg`)
    pf_s_hc_normreg : VkDescriptorSet
    pf_hc_upmix : bool                     //! the mixer's sum is its up GEMM's store (`q8_batch_khr_upmix_cls`)
    pf_hc_scatnorm : bool                  //! a block's scatter runs inside the next mixer's norm (`hc_scat_norm_cls`)
    pf_s_hc_scatnorm_a, pf_s_hc_scatnorm_f : VkDescriptorSet   //! ... off the attention block's output panel, off the FFN's
    pf_hclo : uint64                  //! [np x lr] the low-rank rows (activated and quantized into the shared hq/hs)
    pf_hcup : uint64                  //! [np x hc x dim] the up projection
    pf_hcinj : uint64                 //! [np x hc] the site's scatter logits
    pf_hcemb, pf_hcembq, pf_hcembs : uint64   //! [np x ind] the side rows and their Q8_0 image
    pf_hcembf : uint64               //! ... and their half-float image, where the side GEMMs ride the half-float feed (`pf_s_ple_cvt`); 0 = they ride the Q8_0 one
    pf_s_ple_cvt : VkDescriptorSet
    pf_plekey, pf_pleval : uint64     //! [np x hc x dim], [np x dim] the side projections
    pf_plegated, pf_hpanel : uint64   //! [np x hc x dim] the gated value rows, the normed gated rows the conv reads inside the window
    pf_hacc_dev : uint64              //! [np x dim] the host's routed sums, copied in-cmd
    pf_ident_dev, pf_ones_dev : uint64   //! [np] 0..np-1 and [np] ones: a host layer's combine reads its row at the identity map under a weight of one
    pf_hx_host, pf_hlog_host, pf_hacc_host : HostBuf   //! the landings a routed layer's host step reads and writes: the FFN-mixed rows [np x dim], the router logits [np x ner], the sums [np x dim]
    pf_seg : array<VkCommandBuffer>   //! the window's segments: the routed layers plus one
    pf_hc_meta0 : int                 //! the first of the mixer GEMMs' meta slots in pf_meta: two a site (down, up), then the head's two, then the side key and value
    pf_s_hc_init, pf_s_hc_norm, pf_s_hc_inj, pf_s_hc_xnrq, pf_s_hc_lorq, pf_s_hc_mix : VkDescriptorSet
    pf_s_hc_comb_a, pf_s_hc_comb_f : VkDescriptorSet
    pf_moe_dn16 : bool               //! the streams window's routed down rows land as half floats and fold off them (`pf_s_hc_fold16`)
    pf_s_hc_fold16 : VkDescriptorSet
    pf_s_hc_fold : VkDescriptorSet   //! the window's device routed layers: every row's k bucket rows under their weights into the routed sum's rows
    pf_s_hc_cap : VkDescriptorSet    //! the window's captured layers: the streams' mean of the wide panel into the attention block's output panel
    pf_s_ple_rq, pf_s_ple_gate, pf_s_ple_conv : VkDescriptorSet
}

let F16G_SPLIT = 8l    //! the small f16 GEMM's k chunks into the split-k scratch (its k step `F16G_BK` sits with the template)

//! the shape half of the small f16 GEMM route: the cm2 tile and a row width the eight 64-deep chunks divide (the scratch half is the prefill's)
def f16g_shape_ok(dim : int64) : bool => g_gpu.coopmat_mode == COOPMAT_CM2 && dim % (int64(F16G_BK) * F16G_SPLIT) == 0l

var g_rd : RDec?

//! a layer's first mirror unit in the selected region of its slab
def rd_mir_base(L : RLayer) : int64 => rd_mir_base(L, g_rd.region)

//! ... and in region `region`: a segment's
def rd_mir_base(L : RLayer; region : int64) : int64 => rdec_mir_region_base(L.mir_base, region, g_rd.mir_units)

//! position `pos`'s row in layer `L`'s slab of region `region`, in units: the layer's base, the region's stride and the row's slot of a
//! sliding layer's ring (`kv_ring_row`) - every host-side read or write of a mirror row and the drafter's borrow address it here
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def rd_mir_row(L : RLayer; region, pos : int64) : int64 => rd_mir_base(L, region) + kv_ring_row(pos, L.ring) * rd_kv_row_units(L.kvd)

//! ... in the selected region
def rd_mir_row(L : RLayer; pos : int64) : int64 => rd_mir_row(L, g_rd.region, pos)

//! positions [row0, row0 + nrows) of layer `L` as runs whose rows sit back to back in its slab, `blk(p0, n)` a run each: the span
//! whole on a flat layer; on a ring its last `ring` positions (the rows before them share their slots), cut where the slots wrap
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def rd_ring_runs(L : RLayer; row0, nrows : int64; blk : block<(p0, n : int64) : void>) {
    kv_ring_runs(row0, row0 + nrows, L.ring) $(p0, n, _slot : int64) {
        invoke(blk, p0, n)
    }
}

//! one slab's binding, either side: all `regions` copies end to end (every slab the same size)
def rd_mir_bytes : int64 => g_rd.regions * g_rd.mir_units * kv_unit_bytes(g_rd.kv_dt)

//! the K and V sides of slab `si` - for a set built once a slab; a layer's dispatch takes `rd_slab`
def rd_slab_at(si : int64) : tuple<k : uint64; v : uint64> => (k = g_rd.k_slabs[si], v = g_rd.v_slabs[si])

//! the K and V sides of the slab a layer's rows sit in
def rd_slab(L : RLayer) : tuple<k : uint64; v : uint64> => rd_slab_at(L.mir_slab)

//! the slab count: how many buffer pairs the mirror binds
def rd_mir_slabs : int64 => long_length(g_rd.k_slabs)

[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs")]
def rd_kv_row_units(kvd : int64) : int64 => kv_row_units(g_rd.kv_dt, kvd)

def rd_kv16 : bool => g_rd.kv_dt == KVDtype.f16
def rd_kvq8 : bool => g_rd.kv_dt == KVDtype.q8_0
def rd_kvtq4 : bool => g_rd.kv_dt == KVDtype.tq4
def rd_kvnv4 : bool => g_rd.kv_dt == KVDtype.nvfp4
def rd_kv_block_codec : bool => kv_block_codec(g_rd.kv_dt)

//! the K/V mirror is one the flash tiles read: f16 or a block codec's, not f32
def rd_pf_flash_mirror : bool => g_rd.kv_dt != KVDtype.f32

[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-tq4-basis")]
def rd_attn_gated : bool => g_rd.q_gated && !rd_kvtq4()

[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-tq4-basis")]
def pf_fa_lands_f16(wo_f16 : bool) : bool => wo_f16 && !rd_kvtq4()

//! the decided-once set families (the fused sites', the N-row rail's, the combine's) rebuild on their next ensure: a
//! set they read was replaced
def rd_unmake_sets {
    g_rd.fused_sets_made = false
    g_rd.n_sets_made = false
    g_rd.comb_sets_made = false
}

//! every region's token and draft commands and the verify commands re-record: the sets or planes they reference were replaced
def rd_invalidate_token {
    fill(g_rd.tok_recorded, false)
    fill(g_rd.seg_recorded, false)
    fill(g_rd.tok_wide_recorded, false)
    fill(g_rd.tok_n_recorded, false)
    fill(g_rd.tok_seq_recorded, false)
    fill(g_rd.head_draft_recorded, false)
    fill(g_rd.v_recorded, false)
}

let RD_WIDE_POS = 3072l   //! the one-row command submits its wide twin from this position; under RD_UNSPLIT_POS (`dasllama_gpu_math`) its unsplit twin, between them the split form
let RD_SPLIT_PIECES = 4l   //! the split form's key pieces a head; the attended span picks the form (ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split)
let RD_SPLIT_WIDE_PIECES = 8l   //! ... and the wide form's

//! the token command's attention forms: the unsplit twin under RD_UNSPLIT_POS, the wide twin from RD_WIDE_POS, the split form between
enum RdForm {
    unsplit
    split
    wide
}

//! the token command's attention split count on this device (1 = the unsplit pass alone, no twin; 0 = no driver)
def vk_rdec_attn_nsplit : int64 => g_rd != null ? g_rd.attn_nsplit : 0l

//! the tokens the unsplit twin served so far (a device at one split serves every token unsplit and counts none here)
def vk_rdec_unsplit_tokens : int64 => g_rd != null ? g_rd.unsplit_served : 0l

//! the norms plane's per-layer row indices (`RDEC_NORM_ROWS` rows a layer, the indices in gpu_tier); the final norm follows the layers and the q/k norm rows follow it
let RD_NORM_ROWS = RDEC_NORM_ROWS
let RD_NORM_ATT = RDEC_NORM_ATT
let RD_NORM_FFN = RDEC_NORM_FFN
let RD_NORM_POST_ATT = RDEC_NORM_POST_ATT
let RD_NORM_POST_FFN = RDEC_NORM_POST_FFN
let RD_NORM_PLE_POST = RDEC_NORM_PLE_POST
let RD_NORM_ROUTER = RDEC_NORM_ROUTER
let RD_NORM_PRE_FFN2 = RDEC_NORM_PRE_FFN2
let RD_NORM_POST_FFN1 = RDEC_NORM_POST_FFN1
let RD_NORM_POST_FFN2 = RDEC_NORM_POST_FFN2
let RD_NORM_OBIAS = RDEC_NORM_OBIAS

//! layer `l`'s norm row of `kind` in the norms plane, in floats
def rd_norm_off(l, kind : int64) : int64 => rdec_norm_off(l, kind, g_rd.dim)

//! the final norm's row in the norms plane, in floats
def rd_norm_final : int64 => g_rd.n_layers * RD_NORM_ROWS * g_rd.dim

// a small host-visible meta buffer (uint words), contents filled per token during recording
def rd_meta() : HostBuf => make_host_buf(META_BYTES, true)

// one slab's plane handles + descriptor ranges in ONE table lookup — the slab rides the encoded
// block index's high bits (das rejects two lookups in one expr)
def arena_planes(fmt : int; blk : int64) : tuple<wq : uint64; ws : uint64; wqb : int64; wsb : int64> {
    unsafe {
        var a & = g_gpu.arenas[fmt]
        let s & = a.slabs[arena_slab_idx(blk)]
        return (wq = s.wqbuf, ws = s.wsbuf, wqb = s.wqbytes, wsb = s.wsbytes)
    }
}

//! a class-GEMV region record: region `i` of the meta at `hb` reads weight block `wblk` and its activation rows at block 0
def fill_gemv_region(hb : HostBuf; i : int; wblk : uint) {
    unsafe {
        var mp = reinterpret<uint?>(hb.mapped)
        mp[i * 2] = wblk
        mp[i * 2 + 1] = 0u
    }
}

def fill_gemv_regions(hb : HostBuf; blk : int64) {
    fill_gemv_region(hb, 0, uint(arena_local_blk(blk)))
}

// two-region form: regions land contiguously in y at ybase, ybase+d (the r*d+row rule).
// Both blocks must live in ONE slab (one set binds one plane pair) — the caller guards.
def fill_gemv_regions2(hb : HostBuf; blk_a, blk_b : int64) {
    fill_gemv_region(hb, 0, uint(arena_local_blk(blk_a)))
    fill_gemv_region(hb, 1, uint(arena_local_blk(blk_b)))
}

//! the q+k+v form: q as `qpieces` regions of `piece_blocks` blocks each, then k, then v (off under with_v = false) - every
//! region kvd rows, landing at 0, qd, qd + kvd. All three blocks live in ONE slab - the caller guards.
def fill_gemv_regions_qkv(hb : HostBuf; blk_q, blk_k, blk_v : int64; qpieces, piece_blocks : int64; with_v : bool) {
    var r = 0
    for (p in range64(qpieces)) {
        fill_gemv_region(hb, r, uint(arena_local_blk(blk_q) + p * piece_blocks))
        r++
    }
    fill_gemv_region(hb, r, uint(arena_local_blk(blk_k)))
    if (with_v) {
        fill_gemv_region(hb, r + 1, uint(arena_local_blk(blk_v)))
    }
}

// ===== GPU per-dispatch profiler (DASLLAMA_GPU_PROF=1) =====
// BOTTOM_OF_PIPE stamps; results ride a same-submit copy, no extra fence. Overlapped hazard
// levels put the whole level's cost on the LAST member's delta (earlier members read near-zero)

//! a recorded form's stamp list: the recorder's names in stamp order (stamp 0 the anchor), its stamp count, and whether the pool overflowed
struct RdqStamps {
    names : array<string>
    n : uint
    overflow : bool
}

//! a form's ledger: the stamps' summed intervals by name over the commands sampled, and the host side of the same commands
struct RdqLedger {
    us_by_name : table<string; double>   //! a name repeated in a command sums: every layer's "q", both kv halves
    print_order : array<string>          //! the names in first-seen order, the tables' print order
    total : double                       //! the commands' device spans, first stamp to last, summed
    count : int64                        //! the commands sampled
    idle_us : double                     //! the device's idle between the command sampled before it (any form's) and this form's, summed
    wall_us : double                     //! the host wall of the same commands, and its pieces:
    memcpy_us : double                   //! the memcpys and meta
    segments_us : double                 //! the split command's segments before the last - their submits and waits, the host sums between them excluded
    submit_us : double                   //! the submit
    wait_us : double                     //! the wait
    land_us : double                     //! the landing copy
    host_experts_us : double             //! the host's routed sums between a split command's segments
}

// decode per-role accumulation across tokens (stamps overwrite each submit); printed every 32
var g_rdq_n = 0u
var g_rdq_stamp_names : array<string>        //! the recorded token command's stamp names in stamp order, the recorder's own account of what each interval bills
var g_rdq_unsplit : RdqStamps   //! the unsplit twin's list, stamp count and overflow flag
var g_rdq_wide : RdqStamps      //! ... and the wide twin's
var g_rdq_attn_form = RdForm.split   //! the attention form the last sampled token took: a switch restarts the averages
var g_rdq_nrow : RdqStamps      //! the N-row command's, and its unsplit twin's
var g_rdq_nrow_unsplit : RdqStamps
var g_rdq_form_n = false   //! the last sampled submit was an N-row step: a switch between the one-row and N-row forms restarts the averages
var g_rdq_verify : array<RdqStamps>   //! the same-slab verify commands' by row count (index 0 unused), and their unsplit twins'
var g_rdq_verify_unsplit : array<RdqStamps>
var g_rdq_draft : RdqStamps           //! the draft command's
var g_rdq_hc_draft_tail : RdqStamps   //! the hyper-connection draft's second segment (the query pool holds the last segment's stamps)
var g_rdq_hc_token : RdqStamps        //! the hyper-connection chain's one-segment token command's
var g_rdq_token_ledger : RdqLedger    //! the token command's ledger: the one-row forms and the N-row command, a switch between them restarting it
var g_rdq_verify_ledger : RdqLedger   //! the verify command's - its own, so the round's alternating commands never restart the token ledger
var g_rdq_draft_ledger : RdqLedger    //! the draft command's
var g_rdq_overflow = false   //! a stamp the query pool could not take (PFQ_CAP): the recorded names and the pool saturate together, so the sampler reads this instead

//! the token command changed attention forms mid-run: say so and restart the ledger's averages (the recorded stamp names
//! stay), since the forms' stamp roles differ
[cold_path]
def rdq_form_switch(form : RdForm; pos : int64) {
    to_log(LOG_INFO, "vk_rdec gpu: the token command takes its {form} form from position {pos} - the averages restart\n")
    rdq_reset_averages(g_rdq_token_ledger)
}

def rdq_reset_averages(var led : RdqLedger) {
    led.count = 0l
    led.total = 0.0lf
    led.idle_us = 0.0lf
    led.wall_us = 0.0lf
    led.memcpy_us = 0.0lf
    led.submit_us = 0.0lf
    led.wait_us = 0.0lf
    led.land_us = 0.0lf
    led.us_by_name |> clear()
    led.print_order |> clear()
}

def private rdq_clear_stamps(var st : RdqStamps) {
    st.names |> clear()
    st.n = 0u
    st.overflow = false
}

//! the decode profiler's accumulators back to zero: a model drop or a new resident model - averages never span models
def rdq_reset {
    rdq_reset_averages(g_rdq_token_ledger)
    rdq_reset_averages(g_rdq_verify_ledger)
    rdq_reset_averages(g_rdq_draft_ledger)
    g_rdq_n = 0u
    g_rdq_overflow = false
    g_rdq_stamp_names |> clear()
    rdq_clear_stamps(g_rdq_unsplit)
    rdq_clear_stamps(g_rdq_wide)
    g_rdq_attn_form = RdForm.split
    rdq_clear_stamps(g_rdq_nrow)
    rdq_clear_stamps(g_rdq_nrow_unsplit)
    g_rdq_form_n = false
    delete g_rdq_verify
    delete g_rdq_verify_unsplit
    rdq_clear_stamps(g_rdq_draft)
}

let PFQ_CAP = 2048u
var g_pfq_pool : QueryPool
var g_pfq_buf : HostBuf
var g_pfq_ready = false
var g_pfq_on = false
var g_pfq_n = 0u
var g_pfq_period = 0.0

def ensure_pfq {
    if (g_pfq_ready) {
        return
    }
    var lp : VkPhysicalDeviceProperties
    vkGetPhysicalDeviceProperties(g_gpu.phys, lp)
    g_pfq_period = lp.limits.timestampPeriod
    g_pfq_pool <- create_query_pool(g_gpu.device, QueryPoolCreateInfo(queryType = VkQueryType.TIMESTAMP, queryCount = PFQ_CAP))
    g_pfq_buf = make_host_buf(int64(PFQ_CAP) * 8l, true, [cached = true])
    g_gpu.host_mem |> erase(g_pfq_buf.buf)   // process-lifetime — exempt from the model-drop sweep
    g_pfq_ready = true
}

def pfq_begin(raw : VkCommandBuffer) {
    if (!vk_prof()) {
        return
    }
    ensure_pfq()
    g_pfq_on = true
    g_pfq_n = 0u
    cmd_reset_query_pool(vk_value_to_boost(raw), g_pfq_pool, 0u, PFQ_CAP)
}

def pfq_ts(raw : VkCommandBuffer) {
    if (g_pfq_on && g_pfq_n < PFQ_CAP) {
        var stage : VkPipelineStageFlags
        stage.bottom_of_pipe = true
        cmd_write_timestamp(vk_value_to_boost(raw), stage, g_pfq_pool, g_pfq_n)
        g_pfq_n++
    }
}

def pfq_end(raw : VkCommandBuffer) {
    if (g_pfq_on) {
        var qrf : VkQueryResultFlags
        qrf._64 = true
        qrf.wait = true
        cmd_copy_query_pool_results(vk_value_to_boost(raw), g_pfq_pool, 0u, g_pfq_n,
            nonowning_buf(g_pfq_buf.buf), 0ul, 8ul, qrf)
        g_pfq_on = false
    }
}

// query i's delta to its predecessor, usec
def pfq_us(i : uint) : double {
    unsafe {
        let tp = reinterpret<uint64?>(g_pfq_buf.mapped)
        return double(tp[i] - tp[i - 1u]) * double(g_pfq_period) / 1000.0lf
    }
}

// ===== the hazard-mask rail (the dasLLAMA-metal bar_dep port: declared masks, derived barriers) =====
// Nodes declare role-bit (region, not VkBuffer) r/w masks; barrier only on RAW/WAW/WAR vs pending, then reset.
// Barrier dst is always full-stage (the wholesale reset relies on it); src narrows to the pending stages.

let VHZ_X = 0x1u          // residual x
let VHZ_XB = 0x2u         // normed panel xb
let VHZ_XQ = 0x4u         // quantized activations xq+xs
let VHZ_Q = 0x8u          // q rows
let VHZ_KVK = 0x10u       // kv panel, k half
let VHZ_KVV = 0x20u       // kv panel, v half
let VHZ_VST = 0x40u       // prefill v-GEMM staging (pf_v), and a block codec's staged K/V rows
let VHZ_MIR = 0x80u       // k/v mirrors
let VHZ_ATT = 0x100u      // attention out
let VHZ_AQ = 0x200u       // quantized attention out aq+as
let VHZ_XB2 = 0x400u      // wo out
let VHZ_GATE = 0x800u     // ffn gate plane
let VHZ_UP = 0x1000u      // ffn up plane
let VHZ_HQ = 0x2000u      // requantized hidden hq+hs
let VHZ_FFO = 0x4000u     // ffn down out
let VHZ_MRT = 0x8000u     //! the MoE block's routing planes: logits, picks, weights, the slot map, the schedules
let VHZ_LOG = 0x10000u    // logits
let VHZ_COS = 0x20000u    // rope cos/sin rows

// batch/hybrid-tier region bits — a separate namespace over the same rail
let VHB_ACT = 0x1u        // batch_xq/batch_xs activation staging
let VHB_META = 0x2u       // stack batch metas + the chain's params (ffn/dn/at meta)
let VHB_Y1 = 0x4u         // batch_y1 (gate / qkv / q|gate / down / wo out)
let VHB_Y2 = 0x8u         // batch_y2 (up / z / k out)
let VHB_HQ = 0x10u        // hq+hs requant image
let VHB_COMB = 0x20u      // combine weight/bucket planes
let VHB_CY = 0x40u        // combine accumulator
let VHB_XF = 0x8000u      // the cm2 expert chain's f32 activation rows (batch_xf_dev)

// serial-seam region bits (decode GEMV preps, arena + standalone seams) — third namespace, same rail
let VHG_META = 0x1u       // ffn/dn params staged to device
let VHG_Y1 = 0x4u         // gate / qkv / q out
let VHG_Y2 = 0x8u         // up / z / k out
let VHG_Y3 = 0x10u        // v out (qkv group, rope v mirror)
let VHG_HQ = 0x20u        // hq+hs requant image
let VHG_X = 0x100u        // add_rms residual x (in place)
let VHG_YO = 0x200u       // the host-bound result plane (the DMA source)

let VHZ_SK = 0x40000u     // cm2 split-k partial planes (the reduce's input scratch) — shares the VHZ namespace with the roles it interleaves
let VHZ_DNP = 0x80000u    // deltanet projection row: the qkv half (the z half rides VHZ_DNZ, so the two GEMVs co-run)
let VHZ_DNST = 0x100000u  // deltanet per-layer state (in place)
let VHZ_DNSM = 0x200000u  // deltanet per-layer smalls (beta/g rows + the conv ring)
let VHZ_QSA = VHZ_DNSM    //! the QSA indexer's planes: an attention layer touches no deltanet smalls, so the bit is free there
let VHZ_DNO = 0x400000u   // deltanet requantized o row (oq + os)
let VHZ_DNWS = 0x800000u  // the deltanet window chain's scan workspace (dn_ws_dev)
let VHZ_DNBG = 0x1000000u // the prefill's beta/alpha rows scratch (pf_dnbg)
let VHZ_DNC = 0x2000000u  // the prefill's deltanet conv output rows (pf_dnconv)
let VHZ_DNZ = 0x4000000u  // the deltanet z rows: the prefill's pf_dnz, the decode's z half of the projection row
let VHZ_MXG = 0x8000000u  //! the MoE block's gathered f16 rows (pf_mxg)
let VHZ_MDN = 0x10000000u //! the MoE block's routed down rows (pf_mdn / edown_dev)
let VHZ_GATE_M = 0x20000000u   //! the m-column dispatch's rows of the VHZ_GATE plane
let VHZ_UP_M = 0x40000000u     //! ... of the VHZ_UP plane
let VHZ_MDN_M = 0x80000000u    //! ... of the VHZ_MDN plane

struct VkHaz {
    w : uint            // bits with a pending (unbarriered) write
    r : uint            // bits with a pending read
    pend_compute : bool // stages present in the pending set — the next barrier's src side
    pend_transfer : bool
    barriers : int
    disp : int
}

// ===== the derived-dispatch registry (the vulkan lens) =====
// Pipelines register lens-derived binding access masks at creation, descriptor sets declare
// per-binding region bits at build — hz_dispatch composes the two into vhz_dep masks.

var g_kernel_access : table<string; uint2>   // kernel name -> (read-bindings, write-bindings)
var @scratch g_pipe_access : table<uint64; uint2>     // VkPipeline -> (read-bindings, write-bindings)
var @scratch g_set_bits : table<uint64; SetBits>      // VkDescriptorSet -> per-binding region-bit masks
var @scratch g_pipe_names : table<uint64; string>   // VkPipeline -> kernel name (the coverage census)
var @scratch g_vk_kcov : table<uint64; int64>       // VkPipeline -> dispatches: a cell's witness that its steps ran on a named stamp
var private g_vk_kcov_retired : table<string; int64>   //! kernel name -> the dispatches of its pipelines whose handle another pipeline took since

struct SetBits {
    b : uint[VKD_SET_BINDINGS]   // per-binding region bits
}

//! Census seed: every [vk_dispatch] kernel joins the coverage universe at program start (the
//! macro generates an [init] calling this), so a never-dispatched class kernel gets its LOUD
//! zero row.
def vkd_census_seed(kernel : string; rmask, wmask : uint) {
    g_kernel_access[kernel] = uint2(rmask, wmask)
}

// ===== the class-kernel dispatch rail ([vk_dispatch]-generated code calls these) =====
// A [spirv_kernel] class gets its OWN set/pipeline layout (push range from @push_constant); the
// hazard rail is unchanged — class pipelines register binding masks, sets carry region bits.

struct VkdClass {
    ready : bool               // layouts made (pipes fill per-kernel slots lazily)
    push_bytes : int
    bindings : array<int>      // the class's DECLARED binding indices, ascending (gaps legal)
    set_layout : DescriptorSetLayout
    pipe_layout : PipelineLayout
    pipes : array<Pipeline>    // one per [vk_dispatch] kernel, indexed by annotation ordinal
    pipe_epochs : array<int>   // the g_vkd_pipe_epoch each slot was built under; a stale slot rebuilds on its next ensure
    pipe_codecs : array<uint>   //! the codec each slot was built at, `VKD_NO_CODEC` where its kernel reads none
}

var private g_vkd_pipe_epoch = 0

//! PROBE SEAM: every class pipeline rebuilds on its next ensure - the in-process A/B for what
//! vkd_class_pipe decides (the four-wide decode strip under `g_gpu.decvec_on`). Device idle first.
def vkd_pipes_rebuild() {
    g_vkd_pipe_epoch++
}

//! PROBE SEAM: with `g_vkd_spv_keep` on, every class pipeline built keeps its EMITTED words under its kernel name in
//! `g_vkd_spv_kept` - the kernel cells read a stamp's words back (its Workgroup variables, its capabilities); off, nothing is kept
var g_vkd_spv_keep = false
var g_vkd_spv_kept : table<string; array<uint>>

//! the class-build gate's one decline: the kernel's `@workgroup` footprint over the device's shared-memory cap
enum VkdBuildDecline {
    workgroup
}

// once-per-class named decline log for the workgroup-footprint gate below
var private g_wg_decline : VkDeclineCounter
var private g_wg_declined : table<string>   //! the classes already declined, so a re-ensure (the TTS stages ask every chunk) builds no string

//! a class's small-slab twin: the stamp built into the class's pipe slot where the class's own workgroup footprint passes the cap
struct private VkdTwin {
    @do_not_delete spv : array<uint>?   //! the twin's emitted words, its class's blob global
    kernel : string                     //! the twin's census, dump and override name
    wg_bytes : int                      //! the twin's `@workgroup` footprint
    over_bytes : int                    //! the class's own
}

var private g_vkd_twins : table<string; VkdTwin>   //! by the class's name (`vkd_wg_fits`) and by its kernel name (`vkd_class_pipe`)

//! a `wg_twin_of` class joins its primary at program start (the macro generates an [init] calling this)
def vkd_twin_seed(primary : string; primary_wg_bytes : int; var spv : array<uint>; kernel : string; wg_bytes : int) {
    g_vkd_twins[primary] = VkdTwin(spv = unsafe(addr(spv)), kernel = kernel, wg_bytes = wg_bytes, over_bytes = primary_wg_bytes)
    g_vkd_twins["{primary}_spv"] = VkdTwin(spv = unsafe(addr(spv)), kernel = kernel, wg_bytes = wg_bytes, over_bytes = primary_wg_bytes)
}

//! a class slot's alternate stamp: the words the slot's pipeline builds from where the served set carries `bit`
struct private VkdAlt {
    @do_not_delete spv : array<uint>?   //! the alternate's emitted words, its class's blob global
    kernel : string                     //! the alternate's census, dump and override name
    bit : int                           //! its bit of `vk_alt_served`
    own_wg_x : int                      //! its declared workgroup width where it opts out of the subgroup pin, else 0
}

var private g_vkd_alts : table<string; VkdAlt>   //! by the class's kernel name

//! an `alt_of` class joins its primary's slot at program start (the macro generates an [init] calling this)
def vkd_alt_seed(primary : string; var spv : array<uint>; kernel : string; bit, own_wg_x : int) {
    g_vkd_alts["{primary}_spv"] = VkdAlt(spv = unsafe(addr(spv)), kernel = kernel, bit = bit, own_wg_x = own_wg_x)
}

//! whether the class or kernel `name` has a twin whose workgroup footprint the device's cap holds
def private vkd_twin_fits(name : string) : bool {
    var fits = false
    g_vkd_twins |> get(name) $(tw) {
        fits = uint(tw.wg_bytes) <= g_gpu.max_wg_bytes
    }
    return fits
}

//! the generated ensure_'s footprint gate, ahead of the pipeline build: false, declined by name once, where neither the class's @workgroup bytes nor its twin's fit the cap
def vkd_wg_fits(wg_bytes : int; kname : string) : bool {
    return true if (uint(wg_bytes) <= g_gpu.max_wg_bytes || vkd_twin_fits(kname))
    return false if (key_exists(g_wg_declined, kname))
    return vkd_wg_decline(wg_bytes, kname)
}

[cold_path]
def private vkd_wg_decline(wg_bytes : int; kname : string) : bool {
    g_wg_declined |> insert(kname)
    return note(g_wg_decline, kname, "{VkdBuildDecline.workgroup}", "the workgroup footprint {wg_bytes} B exceeds the device cap {int(g_gpu.max_wg_bytes)} B")
}

[cold_path]   // family layout creation — once per class family
def vkd_class_init(var c : VkdClass; bindings : array<int>; push_bytes : int) {
    var dslci : DescriptorSetLayoutCreateInfo
    dslci.pBindings |> reserve(length(bindings))
    c.bindings |> reserve(length(bindings))
    for (bind in bindings) {
        var b0 = DescriptorSetLayoutBinding(binding = uint(bind),
                                            descriptorType = VkDescriptorType.STORAGE_BUFFER,
                                            descriptorCount = 1u)
        b0.stageFlags.compute = true
        dslci.pBindings |> emplace(b0)
        c.bindings |> push(bind)
    }
    c.set_layout <- create_descriptor_set_layout(g_gpu.device, dslci)
    var plci : PipelineLayoutCreateInfo
    plci.pSetLayouts <- [weak_copy(c.set_layout)]
    if (push_bytes > 0) {
        var sf : VkShaderStageFlags
        sf.compute = true
        plci.pPushConstantRanges |> push(PushConstantRange(stageFlags = sf, offset = 0u, size = uint(push_bytes)))
    }
    c.pipe_layout <- create_pipeline_layout(g_gpu.device, plci)
    c.push_bytes = push_bytes
    c.ready = true
    g_vkd_classes |> push(unsafe(addr(c)))
}

var private g_vkd_classes : array<VkdClass?>   //! every class family whose layouts this context made: its teardown destroys them

//! a cached set: the layout and the binding tuple it was written for, checked on every hit
struct private VkdSetEntry {
    @do_not_delete set_ : VkDescriptorSet   //! the pool's handle, recycled by the pool reset
    layout : uint64
    bufs : array<uint64>
    sizes : array<int64>
    gbits : array<uint>
    offs : array<int64>   //! each binding's byte offset in its buffer; empty: every binding at its buffer's start
}

var private @pool g_vkd_set_cache : table<uint64; VkdSetEntry>   //! the binding tuple's hash -> the set written for it
var private g_vkd_no_offs : array<int64>   //! the offsets of a set whose every binding starts at its buffer's start

def private vkd_set_entry_matches(e : VkdSetEntry; layout : uint64; bufs : uint64 const[]; sizes : int64 const[]; gbits : uint const[]; offs : array<int64>) : bool {
    return false if (e.layout != layout || length(e.bufs) != length(bufs) || length(e.offs) != length(offs))
    for (i in range(length(bufs))) {
        return false if (e.bufs[i] != bufs[i] || e.sizes[i] != sizes[i] || e.gbits[i] != gbits[i])
    }
    for (i in range(length(offs))) {
        return false if (e.offs[i] != offs[i])
    }
    return true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-class-pipeline-build")]
def vkd_cached_set(c : VkdClass; family : string; bufs : uint64 const[]; sizes : int64 const[]; gbits : uint const[]) : VkDescriptorSet
    => vkd_cached_set_at(c, family, bufs, sizes, gbits, g_vkd_no_offs)

//! the cached set whose binding i starts `offs[i]` bytes into its buffer (empty `offs`: every start), each a multiple of the storage-offset alignment
def vkd_cached_set_at(c : VkdClass; family : string; bufs : uint64 const[]; sizes : int64 const[]; gbits : uint const[]; offs : array<int64>) : VkDescriptorSet {
    let layout = intptr(boost_value_to_vk(c.set_layout))
    var k = hash_combine64(0x9E3779B97F4A7C15ul, layout)
    for (b in bufs) {
        k = hash_combine64(k, b)
    }
    for (s in sizes) {
        k = hash_combine64(k, uint64(s))
    }
    for (g in gbits) {
        k = hash_combine64(k, uint64(g))
    }
    for (o in offs) {
        k = hash_combine64(k, uint64(o))
    }
    var hit : VkDescriptorSet
    g_vkd_set_cache |> get(k) $(e) {
        if (vkd_set_entry_matches(e, layout, bufs, sizes, gbits, offs)) {
            hit = e.set_
        }
    }
    if (hit != null) {
        return hit
    }
    return vkd_set_cache_miss(c, family, k, layout, bufs, sizes, gbits, offs)
}

[cold_path]
def private vkd_set_cache_miss(c : VkdClass; family : string; k, layout : uint64; bufs : uint64 const[]; sizes : int64 const[]; gbits : uint const[]; offs : array<int64>) : VkDescriptorSet {
    var set_ = vkd_alloc_set(c, family)
    vkd_set(c, set_, bufs, sizes, gbits, offs)
    var e = VkdSetEntry(set_ = set_, layout = layout)
    e.bufs |> push_from(bufs)
    e.sizes |> push_from(sizes)
    e.gbits |> push_from(gbits)
    e.offs |> push_from(offs)
    g_vkd_set_cache[k] <- e
    return set_
}

//! the cached sets dropped: a buffer they bind is gone, or the pools reset
def vkd_set_cache_clear {
    g_vkd_set_cache |> clear()
}

// write a class set's descriptors + declare its region bits (the [vk_dispatch]-generated set
// builder's engine; generic over the class's binding count, i-th entry -> i-th declared binding)
[cold_path]   // descriptor-set creation — setup, not the dispatch path
def vkd_set(c : VkdClass; set_ : VkDescriptorSet; bufs : uint64 const[]; sizes : int64 const[]; gbits : uint const[]; offs : array<int64>) {
    assert(length(bufs) == length(c.bindings), "vkd_set: buffer count != the class's binding count")
    var writes : array<WriteDescriptorSet>
    for (i in range(length(bufs))) {
        write_buf_desc(writes, set_, uint(c.bindings[i]), bufs[i], sizes[i], i < length(offs) ? offs[i] : 0l)
    }
    let no_copies : array<CopyDescriptorSet>
    update_descriptor_sets(g_gpu.device, writes, no_copies)
    var sb : SetBits
    for (i in range(length(gbits))) {
        if (c.bindings[i] < VKD_SET_BINDINGS) {
            sb.b[c.bindings[i]] = gbits[i]
        }
    }
    g_set_bits[intptr(set_)] = sb
}

var private g_vk_alt_rule = 0l          //! the alternates this device serves by its own rule (`vk_alt_rule_bits`), read once it is up
var private g_vk_mmq_checked = false    //! the int8 tiles' device check passed on this device, asked once it is up in mm mode
var private g_vk_alt_device_on = true   //! PROBE SEAM (`set_vk_alt_device_rules_`)
var private g_vk_mmq_check : function<() : bool>
var private g_vk_mmq_check_set = false

//! the class module seats the int8 tiles' device check (`vk_mmq_device_ok`), which dispatches its classes
def register_vk_mmq_device_check(fn : function<() : bool>) {
    g_vk_mmq_check = fn
    g_vk_mmq_check_set = true
}

//! the device's own rules read as it comes up: the vendor's bits, and in mm mode the int8 columns' device check
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-alt-stamps")]
def private vk_alt_device_arm {
    g_vk_alt_rule = vk_alt_rule_bits(g_gpu.vendor)
    g_vk_mmq_checked = (g_gpu.coopmat_mode == COOPMAT_MM && vk_alt_mmq_by_vendor(g_gpu.vendor) != 0l && g_vk_mmq_check_set
        && invoke(g_vk_mmq_check))
    if (g_vk_alt_rule != 0l) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: the device's own alternates serve with no race (vk_alt_rule_bits {g_vk_alt_rule}{g_vk_mmq_checked ? ", the int8 columns" : ""}); DASLLAMA_VK_ALT_STAMPS pins another set\n")
    }
}

//! the alternates this device serves whatever set the box stores: its vendor's rule bits, and the int8 columns where the
//! device runs mm mode and passed their check; 0 before a device is up
def vk_alt_device_set : int64 {
    return 0l if (g_gpu == null || !g_vk_alt_device_on)
    return g_vk_alt_rule | (g_vk_mmq_checked && g_gpu.coopmat_mode == COOPMAT_MM ? vk_alt_mmq_by_vendor(g_gpu.vendor) : 0l)
}

[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#vk-draft-rows")]
def vk_draft_rows(vocab : int64) : int64 {
    let ask = g_vk_draft_rows_probe >= 0l ? g_vk_draft_rows_probe : g_env_vulkan.vk_draft_rows
    return vk_draft_rows_of(ask, g_gpu != null && g_vk_alt_device_on ? vk_draft_rows_by_vendor(g_gpu.vendor) : 0l, vocab)
}

var private g_vk_pick_log_probe = false   //! PROBE SEAM (`set_vk_pick_log_`)

//! PROBE SEAM: the chain's routed blocks copy their expert picks aside for `vk_rdec_pick_log_`; pin it before the load records its commands
[arch(at="../ARCHITECTURE_ENGINE_MECHANISMS.md#moe-pick-tape")]
def set_vk_pick_log_(on : bool) {
    g_vk_pick_log_probe = on
}

def vk_pick_log_() : bool => g_vk_pick_log_probe

var private g_vk_draft_rows_probe = -1l   //! PROBE SEAM (`set_vk_draft_rows_`): a cell's ask in the knob's place; under 0 = none

//! PROBE SEAM: a cell's draft cut in `DASLLAMA_VK_DRAFT_ROWS`' place (0 = the whole vocabulary, under 0 = the knob's); pin it before the load records the draft command
def set_vk_draft_rows_(rows : int64) {
    g_vk_draft_rows_probe = rows
}

//! PROBE SEAM: what `set_vk_draft_rows_` last wrote
def vk_draft_rows_() : int64 => g_vk_draft_rows_probe

//! PROBE SEAM: the device's own rules off, so a cell's "bit off" leg serves the class's own stamp on any device
def set_vk_alt_device_rules_(on : bool) {
    g_vk_alt_device_on = on
}

//! PROBE SEAM: what `set_vk_alt_device_rules_` last wrote
def vk_alt_device_rules_() : bool => g_vk_alt_device_on

//! PROBE SEAM: `blk` with the decode attention's wave pinned to `wave` workgroups, the device's own put back however `blk`
//! leaves: a command recorded inside splits its keys by the pin (`ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split`)
def with_vk_attn_wave_(wave : int; blk : block<() : void>) {
    verify(g_gpu != null, "with_vk_attn_wave_: no Vulkan device is up")
    let own = g_gpu.attn_wave
    g_gpu.attn_wave = wave
    with_put_back($ {
        g_gpu.attn_wave = own
    }) {
        invoke(blk)
    }
}

//! the served set of a pin, a box's stored set and a device's own: the pin's bits alone where it is 0 or more, else the two joined
def vk_alt_served_of(pin, stored, device : int64) : int64 => pin >= 0l ? pin : (stored | device)

//! the alternate stamps the class slots serve: `DASLLAMA_VK_ALT_STAMPS` where set, else the box's raced set and the
//! device's own (`vk_alt_device_set`)
def vk_alt_served : int64 => vk_alt_served_of(g_env_vulkan.vk_alt_stamps, vk_alt_stamps(), vk_alt_device_set())

//! whether the window's deltanet scan runs on the chunked stamp: the knob on, the box's set leaving the scan there, and the
//! KHR tiles at subgroup 32 - the tests read the same answer the window acts on
def vk_dn_chunk_wanted : bool => (g_env_vulkan.dn_chunk != 0l && ((vk_alt_served() >> int64(VK_ALT_DN_TOKEN)) & 1l) == 0l
    && khr_kq_tile_on())

//! the rows of a prefill window on this device, `np` the driver's window: under `pf_igpu_window_rows` on an integrated GPU
def vk_pf_window_rows(np, keys0, kvd : int64) : int64
    => g_gpu.integrated ? pf_igpu_window_rows(np, keys0, kvd, g_env_gpu.gpu_pf_key_gelems * 1_000_000_000l) : np

//! the device's deltanet window and the smalls plane's layout at it (`dn_sm_g` and its kin)
def vk_dn_window : int64 => g_gpu.dn_window
def vk_dn_sm_g : int64 => dn_sm_g(g_gpu.dn_window)
def vk_dn_sm_taps : int64 => dn_sm_taps(g_gpu.dn_window)
def vk_dn_sm_wnorm : int64 => dn_sm_wnorm(g_gpu.dn_window)
def vk_dn_sm_a : int64 => dn_sm_a(g_gpu.dn_window)
def vk_dn_sm_dt : int64 => dn_sm_dt(g_gpu.dn_window)
def vk_dn_sm_hist : int64 => dn_sm_hist(g_gpu.dn_window)
def vk_dn_smalls_bytes : int64 => dn_smalls_bytes(g_gpu.dn_window)
def vk_dn_ws_bytes : int64 => dn_ws_bytes(g_gpu.dn_window)

def vk_alt_bit(bit : int) : bool => ((vk_alt_served() >> int64(bit)) & 1l) != 0l

//! whether the box's set puts a column of the routed block on the int8 tile: `down` the down plane's (else the gate
//! and up planes'), `short` its s pieces (else its m pieces)
def vk_mmq_col(down, short : bool) : bool => vk_alt_bit(down ? (short ? VK_ALT_MMQ_DN_S : VK_ALT_MMQ_DN_M) : (short ? VK_ALT_MMQ_GU_S : VK_ALT_MMQ_GU_M))

//! whether the one-row step's routed gate and up ride their own dispatches in place of the fused gate-up leaf (`VK_ALT_EGU_SPLIT`)
def vk_egu_split : bool => vk_alt_bit(VK_ALT_EGU_SPLIT)

//! whether the N-column GEMV leaves take their rotated twins where a plane's rows collide (`VK_ALT_N_ROT`)
def vk_gemv_n_rot : bool => vk_alt_bit(VK_ALT_N_ROT)

//! whether the N-row step's routed down GEMV walks a region's rows together (`VK_ALT_B32_RMAJOR`)
def vk_b32_rmajor : bool => vk_alt_bit(VK_ALT_B32_RMAJOR)

//! whether any of the routed block's columns rides the int8 tiles
def vk_mmq_any : bool => vk_mmq_col(false, false) || vk_mmq_col(false, true) || vk_mmq_col(true, false) || vk_mmq_col(true, true)

var private g_vkd_alt_built = 0l   //! the served set the live pipe epoch was built under

// true when the kernel's pipe slot is filled (slots fill lazily, one per ensure_<kernel> call)
def vkd_pipe_made(c : VkdClass; ord : int) : bool {
    if (vk_alt_served() != g_vkd_alt_built) {
        g_vkd_alt_built = vk_alt_served()
        g_vkd_pipe_epoch++
    }
    if (ord >= length(c.pipes) || intptr(boost_value_to_vk(c.pipes[ord])) == 0ul) return false
    let codec = c.pipe_codecs[ord]
    return (codec == VKD_NO_CODEC || codec == g_vkd_kv_codec) && ord < length(c.pipe_epochs) && c.pipe_epochs[ord] == g_vkd_pipe_epoch
}

// DASLLAMA_VK_SPV_OVERRIDE=<dir>: serve <dir>/<kernel>.spv instead of the emitted words at
// pipeline creation — the offline-spirv-opt / hand-patched-blob A/B instrument
def spv_override_dir : string => g_env_vulkan.vk_spv_override

def private spv_override_load(kernel : string; var spv : array<uint>) {
    let dir = spv_override_dir()
    if (empty(dir)) {
        return
    }
    fopen("{dir}/{kernel}.spv", "rb") $(f) {
        if (f == null) {
            return
        }
        let nb = int64(fstat(f).size) / 4l
        if (nb > 0l) {
            spv |> resize(nb)
            f |> fread(spv)
            to_log(LOG_INFO, "dasLLAMA vulkan tier: SPV OVERRIDE {kernel} ({nb} words)\n")
        }
    }
}

//! the workgroup width a class that opts out of the pin specializes its `declared` width to, the workgroup holding as many
//! of the device's own subgroups as the pinned one holds pinned ones (so the class's grid stands); 0 where the tier pins
//! nothing or the device runs no workgroup that wide - the class then builds at the tier's width
def vkd_own_wg_x(declared : int) : uint => vk_own_wg_x(declared, g_gpu.sg_own, g_gpu.sg_pin, g_gpu.max_wg_lanes)

//! `vkd_own_wg_x` over a device's `own` subgroup width, the width the tier pins (`pin`, 0 = none) and its widest workgroup
def vk_own_wg_x(declared : int; own, pin, max_lanes : uint) : uint {
    return 0u if (declared <= 0 || pin == 0u)
    let x = uint(declared) * own / pin
    return x <= max_lanes ? x : 0u
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-class-pipeline-build")]
def vkd_pipe_register(pk : uint64; rmask, wmask : uint; kernel : string) {
    if (key_exists(g_vk_kcov, pk)) {
        g_vk_kcov_retired[g_pipe_names?[pk] ?? "pipe_{pk}"] += g_vk_kcov?[pk] ?? 0l
        g_vk_kcov |> erase(pk)
    }
    g_pipe_access[pk] = uint2(rmask, wmask)
    g_pipe_names[pk] = kernel
}

let VK_SPEC_KV_CODEC = 7u     //! the specialization id a block-codec flash stamp reads its mirror's codec from
let private VKD_NO_CODEC = 0xFFFFFFFFu   //! a slot whose kernel reads no codec

var private g_vkd_kv_codec : uint   //! what a class pipeline's `VK_SPEC_KV_CODEC` is built at

var private g_vkd_kv_codec_users : table<uint64; uint>   //! who keeps keys and values in blocks on this device, each with its codec

//! `who` reads rows of blocks in `codec` until `vkd_drop_kv_codec`: the stamps are built at it. false = another user reads them in another
//! codec, and a slot has one pipeline
def vkd_take_kv_codec(who : uint64; codec : uint) : bool {
    for (other, its in keys(g_vkd_kv_codec_users), values(g_vkd_kv_codec_users)) {
        return false if (other != who && its != codec)
    }
    g_vkd_kv_codec_users |> insert(who, codec)
    vkd_set_kv_codec(codec)
    return true
}

def vkd_drop_kv_codec(who : uint64) {
    g_vkd_kv_codec_users |> erase(who)
}

let VKD_RESIDENT = 0ul   //! the resident driver among the codec's users: it has one model at a time

//! the codec ordinal the block-codec flash stamps read their mirror as: a slot built at another one builds again at its next ensure
def vkd_set_kv_codec(codec : uint) {
    g_vkd_kv_codec = codec
}

def vkd_kv_codec : uint => g_vkd_kv_codec

[cold_path]
def private vkd_pipe_build(var c : VkdClass; ord : int; var spv : array<uint>; rmask, wmask : uint; kernel : string; own_wg_x : int = 0) {
    if (length(c.pipes) <= ord) {
        c.pipes |> resize(ord + 1)   // empty slots hold null handles until their kernel ensures
        c.pipe_epochs |> resize(ord + 1)
        c.pipe_codecs |> resize(ord + 1)
    }
    kernel_dump_save(g_env_vulkan.vk_spv_dump, "{kernel}.spv", "DASLLAMA_VK_SPV_DUMP", spv)   // the EMITTED words, before an override replaces them
    if (g_vkd_spv_keep) {
        g_vkd_spv_kept[kernel] := spv
    }
    spv_override_load(kernel, spv)
    let t0 = ref_time_ticks()
    var shader : ShaderModule
    if (g_gpu.decvec_on) {
        shader <- create_shader_module(g_gpu.device, spv)
    } else {
        var served := spv   // the class's emitted words stay whole: a later rebuild with the twin on serves them again
        strip_decode_vector(served)
        shader <- create_shader_module(g_gpu.device, served)
        delete served
    }
    if (intptr(boost_value_to_vk(c.pipes[ord])) != 0ul) {
        delete c.pipes[ord]   // a rebuild (vkd_pipes_rebuild) replaces a live slot; the device is idle by contract
    }
    let own_x = vkd_own_wg_x(own_wg_x)
    let codec = op_has_operand_pair(spv, SpvOp.Decorate, uint(SpvDecoration.SpecId), VK_SPEC_KV_CODEC) ? g_vkd_kv_codec : VKD_NO_CODEC
    var spec : array<SpecConstantValue>
    if (own_x != 0u) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: {kernel} builds at the device's own subgroup width {int(g_gpu.sg_own)}, {int(own_x)} lanes a workgroup\n")
        spec |> push(SpecConstantValue(id = 0u, value = own_x))
    }
    if (codec != VKD_NO_CODEC) {
        spec |> push(SpecConstantValue(id = VK_SPEC_KV_CODEC, value = codec))
    }
    c.pipes[ord] <- create_compute_pipeline_subgroup(g_gpu.device, c.pipe_layout, shader, own_x != 0u ? 0u : g_gpu.sg_pin, spec, g_gpu.full_sg_on)
    c.pipe_codecs[ord] = codec
    delete spec
    delete shader   //! the pipeline holds what it needs of the module
    c.pipe_epochs[ord] = g_vkd_pipe_epoch
    g_vkd_pipe_build_us += get_time_usec(t0)
    g_vkd_pipe_builds++
    vkd_pipe_register(intptr(boost_value_to_vk(c.pipes[ord])), rmask, wmask, kernel)
}

//! the class's pipe slot `ord` built from its own words (`own_wg_x` past 0: at the device's own subgroup width, its declared
//! workgroup width that), from its twin's where its own workgroup footprint passes the cap, or from its alternate's where the
//! served set carries the alternate's bit
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-class-pipeline-build")]
def vkd_class_pipe(var c : VkdClass; ord : int; var spv : array<uint>; rmask, wmask : uint; kernel : string; own_wg_x : int = 0) {
    var si = vkd_stand_in(kernel)
    if (si.spv != null) {
        vkd_pipe_build(c, ord, *si.spv, rmask, wmask, si.kernel, si.own_wg_x)
    } else {
        vkd_pipe_build(c, ord, spv, rmask, wmask, kernel, own_wg_x)
    }
}

//! what stands in for class kernel `kernel` in its pipe slot on this device - its alternate where the served set carries the
//! alternate's bit, else its twin where its own workgroup footprint passes the cap; a null `spv` where the slot is its own.
//! The alternate of a class with a twin is declared at the twin's footprint
def private vkd_stand_in(kernel : string) : tuple<spv : array<uint>?; kernel : string; own_wg_x : int> {
    var si : tuple<spv : array<uint>?; kernel : string; own_wg_x : int>
    g_vkd_alts |> get(kernel) $(alt) {
        if (((vk_alt_served() >> int64(alt.bit)) & 1l) != 0l) {
            si = (spv = alt.spv, kernel = alt.kernel, own_wg_x = alt.own_wg_x)
        }
    }
    if (si.spv == null) {
        g_vkd_twins |> get(kernel) $(tw) {
            if (uint(tw.over_bytes) > g_gpu.max_wg_bytes) {
                si = (spv = tw.spv, kernel = tw.kernel, own_wg_x = 0)
            }
        }
    }
    return si
}

//! PROBE SEAM: the kernel name class kernel `kernel`'s pipe slot builds from on this device - its twin's, its alternate's, or its own
def vkd_slot_kernel(kernel : string) : string {
    let si = vkd_stand_in(kernel)
    return si.spv != null ? si.kernel : kernel
}

var g_vkd_pipe_build_us : int   //! the driver's share of every class pipeline built so far: the shader module and the pipeline
var g_vkd_pipe_builds : int

def vkd_alloc_set(c : VkdClass; family : string) : VkDescriptorSet {
    if (intptr(boost_value_to_vk(c.set_layout)) == 0ul) {
        panic("dasLLAMA vulkan tier: a descriptor set asked of {family} before its pipeline was ensured - call ensure_{family} first")
    }
    return alloc_set_from_chain(boost_value_to_vk(c.set_layout))
}

// push the class's params struct (all-4-byte-scalar, [vk_dispatch]-validated); generic so the
// generated encoder passes the struct plainly and the one unsafe address-of lives here
def vkd_push(raw : VkCommandBuffer; c : VkdClass; var pc : auto(PT)&) {
    var sf : VkShaderStageFlags
    sf.compute = true
    vkCmdPushConstants(raw, boost_value_to_vk(c.pipe_layout), sf, 0u, uint(c.push_bytes), unsafe(addr<void?>(pc)))
}

//! the lens's refusal of a class slot whose pipeline was never registered, naming the family's built slots beside it
[cold_path]
def private vkd_unregistered_panic(c : VkdClass; ord : int) {
    let built <- [for (p in c.pipes); g_pipe_names?[intptr(boost_value_to_vk(p))] ?? "-"]
    panic("dasLLAMA vulkan lens: dispatch through an unregistered pipeline - kernel slot {ord} of the class whose built slots read [{join(built, ", ")}] ({length(c.bindings)} bindings, a {c.push_bytes}-byte push, pipe epoch {c.pipe_epochs[ord]} of {g_vkd_pipe_epoch}): its ensure_ never ran, or ran before the model drop")
}

[cold_path]
def private vkd_unbuilt_panic(c : VkdClass; ord : int) {
    let built <- [for (p in c.pipes); g_pipe_names?[intptr(boost_value_to_vk(p))] ?? "-"]
    panic("dasLLAMA vulkan lens: dispatch through a kernel slot the class never built - slot {ord} of a class with {length(c.pipes)} built slot(s) reading [{join(built, ", ")}] ({length(c.bindings)} bindings, a {c.push_bytes}-byte push): its ensure_* ran for fewer stamps than the dispatch asks (an N-column or row-count stamp past the ensured count)")
}

var private g_vk_skip : array<string>   //! kernel-name fragments whose dispatches are dropped (`set_vulkan_kernel_skip`)

//! the pricing rail's list (`set_vulkan_kernel_skip`): a class dispatch of a kernel whose registered name holds one of the
//! comma-separated `frags` is dropped from here on - a command recorded before the call keeps the dispatches it was recorded with
def vk_kernel_skip_set(frags : string) {
    delete g_vk_skip
    g_vk_skip <- kernel_skip_parse(frags)
    to_log(LOG_WARNING, "dasLLAMA vulkan tier: set_vulkan_kernel_skip(\"{frags}\") - the dispatches of {length(g_vk_skip)} kernel name fragment(s) are dropped: timings only, the output is garbage\n")
}

// the class twin of hz_dispatch: same masks/coverage/barrier rail, the CLASS pipeline layout;
// ord picks the kernel's pipe slot
def vkd_dispatch(raw : VkCommandBuffer; var h : VkHaz; c : VkdClass; var set_ : VkDescriptorSet; ord : int; groups : uint) {
    if (ord >= length(c.pipes)) {
        vkd_unbuilt_panic(c, ord)
    }
    if (!key_exists(g_pipe_access, intptr(boost_value_to_vk(c.pipes[ord])))) {
        vkd_unregistered_panic(c, ord)
    }
    return if (!empty(g_vk_skip) && kernel_skip_hit(g_vk_skip, g_pipe_names?[intptr(boost_value_to_vk(c.pipes[ord]))] ?? ""))
    let m = hz_masks(c.pipes[ord], set_)
    g_vk_kcov[intptr(boost_value_to_vk(c.pipes[ord]))]++
    vhz_dep(raw, h, m.r, m.w)
    cmd_bind_pipeline(vk_value_to_boost(raw), c.pipes[ord], VkPipelineBindPoint.COMPUTE)
    vkCmdBindDescriptorSets(raw, VkPipelineBindPoint.COMPUTE, boost_value_to_vk(c.pipe_layout), 0u, 1u, unsafe(addr(set_)), 0u, null)
    vkCmdDispatch(raw, groups, 1u, 1u)
}

//! a GEMM site's tile: the cm2 token column on the f16 feed (tc > 0), else the q8 batch variant on the mul_mm tiles
struct VtTile {
    v : int
    tc : int64
    fmt : int    //! the weight format slot the tile decodes: 0 (the q8 slot) the q8 planes, else a kq lane seat's K-quant member on the cm2 tiles
    nsplit : int64   //! the tile's k split over the `sk` planes on the rail (0 or 1: whole) and its 256-aligned k chunk
    ksplit : int64
}

//! the Vulkan home's tower rail: the one-shot command buffer and its hazard record a chain body dispatches through, the
//! planes by role (`TowerBuf`), the lane the chain rides, and its GEMM sites' tile picks and bound planes (`dasllama_gpu_rail`)
struct VtRail {
    raw : VkCommandBuffer
    h : VkHaz
    bufs : RailBuf[TOWER_BUFS]
    cm2 : bool        //! the GEMM feed is the f16 halves in `xh` (the cm2 tiles, the f16 GEMM); off it the Q8_0 quants the mul_mm tiles read
    lane : RailLane
    khr : bool        //! the flash stamps' KHR arm
    gemm_khr : bool   //! the f16 GEMM stamps' KHR arm
    norms_base : int64   //! the element the norms plane starts at in the family's blob: every weight offset the chain names is read past it
    ones_off : int64     //! the ones row's element in the norms plane (the weightless rms reads it)
    cap_rows : int64     //! the scratch's row capacity: the im2col fills the column plane to it
    sites : VtTile[RAIL_SITES]          //! each GEMM site's tile pick
    binds : RailSiteBind[RAIL_SITES]    //! each GEMM site's planes and weight format
    @scratch @exact_size maps : array<uint>   //! the encode's schedule map offsets, one a GEMM record
}

//! the rail's start for an encode on `lane` (`rail_begin`), then this home's arms: the feed (`cm2`), the flash and the f16 GEMM stamps' KHR arms
def vt_rail_begin(var rl : VtRail; lane : RailLane; cm2, khr, gemm_khr : bool) {
    rail_begin(rl, lane)
    rl.cm2 = cm2
    rl.khr = khr
    rl.gemm_khr = gemm_khr
}

var private @scratch g_vkd_rail_offs : array<int64>   //! a dispatch's binding offsets where a seat binds past its buffer's start

//! the device binds a rail seat narrowed at any `RAIL_META_ALIGN` multiple (`rail_view`): its storage-offset alignment divides it
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL.md#rail-primitives")]
def vk_rail_view_aligned : bool => g_gpu.storage_align > 0l && RAIL_META_ALIGN % g_gpu.storage_align == 0l

//! the class's cached set over `at`, a seat a binding: what the [vk_dispatch] overload `seat_<family>(at)` calls
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL.md#tower-rail")]
def vkd_seat_set(c : VkdClass; family : string; at : RailBuf const[]) : VkDescriptorSet {
    var bufs : uint64[typeinfo dim(at)]
    var sizes : int64[typeinfo dim(at)]
    var gbits : uint[typeinfo dim(at)]
    var has_offset = false
    for (b, n, g, r in bufs, sizes, gbits, at) {
        b = r.dev
        n = r.bytes
        g = r.bit
        has_offset ||= r.off != 0l
    }
    return vkd_cached_set(c, family, bufs, sizes, gbits) if (!has_offset)
    g_vkd_rail_offs |> resize(typeinfo dim(at))
    for (o, r in g_vkd_rail_offs, at) {
        o = r.off
    }
    return vkd_cached_set_at(c, family, bufs, sizes, gbits, g_vkd_rail_offs)
}

//! the class's cached set over the rail's planes at `roles` and its dispatch: what the [vk_dispatch] rail overload `enc_<name>(rl, roles, pc, ...)` calls
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL.md#tower-rail")]
def vkd_rail_dispatch(var rl : VtRail; c : VkdClass; family : string; ord : int; roles : auto(R); groups : uint) {
    var at : RailBuf[typeinfo dim(roles)]
    for (r, role in at, roles) {
        r = rl.bufs[int(role)]
    }
    var set_ = vkd_seat_set(c, family, at)
    vkd_dispatch(rl.raw, rl.h, c, set_, ord, groups)
}

// derive this dispatch's hazard masks: the set's region bits distributed over the kernel's
// read/write bindings. Undeclared pipeline or set = a programming error, not a fallback.
def hz_masks(pipe : Pipeline; var set_ : VkDescriptorSet) : tuple<r : uint; w : uint> {
    let pk = intptr(boost_value_to_vk(pipe))
    if (!key_exists(g_pipe_access, pk)) {
        panic("dasLLAMA vulkan lens: dispatch through an unregistered pipeline")
    }
    let sk = intptr(set_)
    if (!key_exists(g_set_bits, sk)) {
        panic("dasLLAMA vulkan lens: dispatch against a set with no declared region bits")
    }
    let acc = g_pipe_access[pk]
    let sb = g_set_bits[sk]
    var r = 0u
    var w = 0u
    for (i in range(VKD_SET_BINDINGS)) {
        let bit = 1u << uint(i)
        if ((acc.x & bit) != 0u) {
            r |= sb.b[i]
        }
        if ((acc.y & bit) != 0u) {
            w |= sb.b[i]
        }
    }
    return (r, w)
}

//! Per-kernel dispatch counts (name -> count) — every seeded [vk_dispatch] kernel appears, so a
//! 0 row is "compiled but never dispatched" (the coverage census).
def public vk_kernel_coverage() : table<string; int64> {
    var out <- {for (name in keys(g_kernel_access)); name => 0l}
    for (k, n in keys(g_vk_kcov), values(g_vk_kcov)) {
        out[g_pipe_names?[k] ?? "pipe_{k}"] += n
    }
    for (name, n in keys(g_vk_kcov_retired), values(g_vk_kcov_retired)) {
        out[name] += n
    }
    return <- out
}

//! One kernel's dispatch count under its census name - a class kernel's is its SPIR-V name, `<vk_dispatch name>_spv`.
//! A name no kernel seeded panics, so a misspelt key cannot read as a zero count.
def public vk_kernel_coverage_of(kernel : string) : int64 {
    if (!key_exists(g_kernel_access, kernel)) {
        panic("dasLLAMA vulkan tier: no seeded kernel named '{kernel}' in the coverage census")
    }
    var inscope cov <- vk_kernel_coverage()
    return cov?[kernel] ?? 0l
}

def public vk_kernel_coverage_reset {
    g_vk_kcov |> clear()
    g_vk_kcov_retired |> clear()
}

//! DASLLAMA_VK_HAZARD_PARANOID: barrier before every node
def vhz_paranoid : bool => g_env_vulkan.vk_hazard_paranoid

//! DASLLAMA_VK_HAZARD_TRACE: log every declared node (schedule oracle)
def vhz_trace : bool => g_env_vulkan.vk_hazard_trace

//! DASLLAMA_VK_FA=0 pins the generic da_attn_b AND disables the cm2 prefill fa tile (flash-attn bisect hatch)
def vk_fa_on : bool => g_env_vulkan.vk_fa

var g_vk_fuse = -1   //! a cell's pin of DASLLAMA_VK_FUSE (0 pins the split decode-tail dispatches, 1 the fused); -1 reads the environment

var g_vk_fuse_bisect_pin = -1l   //! a cell's pin over the knob (-1 = the environment's value): the bisect cell loads the model once a bit

//! DASLLAMA_VK_FUSE_BISECT: the token command's fused forms kept on their split dispatches, by bit (ENVIRONMENT.md); the N-row
//! command shares the gate-up and the fused q/k norm through the layer flags
def vk_fuse_bisect_bits : int64 => g_vk_fuse_bisect_pin >= 0l ? g_vk_fuse_bisect_pin : g_env_vulkan.vk_fuse_bisect

//! pins the bisect bits a load reads in place of the environment's; -1 unpins
def vk_fuse_bisect_pin(bits : int64) {
    g_vk_fuse_bisect_pin = bits
}

let FUSE_BX_WO_AR = 1l         //! the wo GEMV's residual epilogue
let FUSE_BX_DOWN_AR = 2l       //! the down GEMV's
let FUSE_BX_GU = 4l            //! the fused gate-up
let FUSE_BX_PROLOGUE_RQ = 8l   //! the prologue's add+rms+requant stamp
let FUSE_BX_POST_ATT_RQ = 16l  //! the post-attention one (and the wo epilogue, which would add the residual twice)
let FUSE_BX_POST_FFN_RQ = 32l  //! the post-FFN one (and the down epilogue)
let FUSE_BX_QKN_ROPE = 64l     //! the fused qk-norm + rope + store

def vk_fuse_on : bool => pin_over_env(g_vk_fuse, g_env_vulkan.vk_fuse)

//! the greedy chain's mode as `DASLLAMA_VK_CHAIN` asks it
def vk_chain_env : int => g_env_vulkan.vk_chain

[cold_path]   // DASLLAMA_VK_HAZARD_TRACE reporting leg
def private vhz_trace_log(disp : int; rmask, wmask : uint; transfer : bool) {
    to_log(LOG_INFO, "vhz {disp} r={rmask} w={wmask} t={transfer ? 1 : 0}\n")
}

// the per-node gate: barrier iff this node's declared masks conflict with the pending set
def vhz_dep(raw : VkCommandBuffer; var h : VkHaz; rmask, wmask : uint; transfer : bool = false) {
    h.disp++
    if (vhz_trace()) {
        vhz_trace_log(h.disp, rmask, wmask, transfer)
    }
    var bar = (rmask & h.w) != 0u || (wmask & h.w) != 0u || (wmask & h.r) != 0u
    if (vhz_paranoid() && (h.w != 0u || h.r != 0u)) {
        bar = true
    }
    if (bar) {
        var mb = VkMemoryBarrier()
        mb.srcAccessMask.shader_write = h.pend_compute
        mb.srcAccessMask.transfer_write = h.pend_transfer
        mb.dstAccessMask.shader_read = true
        mb.dstAccessMask.shader_write = true
        mb.dstAccessMask.transfer_read = true
        mb.dstAccessMask.transfer_write = true
        var sstage : VkPipelineStageFlags
        sstage.compute_shader = h.pend_compute
        sstage.transfer = h.pend_transfer
        var dstage : VkPipelineStageFlags
        dstage.compute_shader = true
        dstage.transfer = true
        let dflags : VkDependencyFlags
        vkCmdPipelineBarrier(raw, sstage, dstage, dflags, 1u, unsafe(addr(mb)), 0u, null, 0u, null)
        h.w = 0u
        h.r = 0u
        h.pend_compute = false
        h.pend_transfer = false
        h.barriers++
    }
    h.r |= rmask
    h.w |= wmask
    if (transfer) {
        h.pend_transfer = true
    } else {
        h.pend_compute = true
    }
}

def private alloc_cmd_in(pool : CommandPool) : VkCommandBuffer {
    var ai = VkCommandBufferAllocateInfo()
    ai.commandPool = boost_value_to_vk(pool)
    ai.level = VkCommandBufferLevel.PRIMARY
    ai.commandBufferCount = 1u
    var raw : VkCommandBuffer
    vk_check(vkAllocateCommandBuffers(dev_raw(), ai, unsafe(addr(raw))), null)
    return raw
}

//! a one-shot command (the KV readback rails, the seams, the arena's per-call chains) its caller frees through `free_transient_cmd` after its fence: registering it in model_cmds would grow that list per call until the next model drop
def alloc_transient_cmd : VkCommandBuffer => alloc_cmd_in(g_gpu.pool)

def free_transient_cmd(var raw : VkCommandBuffer) {
    vkFreeCommandBuffers(dev_raw(), boost_value_to_vk(g_gpu.pool), 1u, unsafe(addr(raw)))
}

//! one command `rec` records on a transient buffer with a fresh hazard rail, submitted on the compute queue and waited (the seams, the
//! cold KV readbacks); `run_cmd_sync` cannot serve these - it never waits the pending transfer copy `submit_core` attaches
def cmd_one_shot(rec : block<(raw : VkCommandBuffer; var h : VkHaz) : void>) {
    var raw = alloc_transient_cmd()
    var h : VkHaz
    record_submit_wait(raw, false) $(r : VkCommandBuffer) {
        invoke(rec, r, h)
    }
    free_transient_cmd(raw)
}

//! `rec` recorded into `raw` (reset first under `reset`), submitted on the compute queue and waited: the one-shot commands' shared body
def record_submit_wait(var raw : VkCommandBuffer; reset : bool; rec : block<(raw : VkCommandBuffer) : void>) {
    cmd_open(raw, reset)
    invoke(rec, raw)
    cmd_close(raw)
    submit_wait(raw)
}

//! `raw` begun, reset first under `reset`; returns the fresh hazard rail its recording starts on
def cmd_open(raw : VkCommandBuffer; reset : bool; simultaneous : bool = false) : VkHaz {
    if (reset) {
        let rf : VkCommandBufferResetFlags
        vk_check(vkResetCommandBuffer(raw, rf), null)
    }
    var begin = VkCommandBufferBeginInfo()
    begin.flags.simultaneous_use = simultaneous
    vk_check(vkBeginCommandBuffer(raw, begin), null)
    return VkHaz()
}

//! every earlier command's shader and transfer writes visible to every later command's shader and transfer accesses, in
//! submission order across command buffers
def cmd_full_barrier(raw : VkCommandBuffer) {
    var mb = VkMemoryBarrier()
    mb.srcAccessMask.shader_write = true
    mb.srcAccessMask.transfer_write = true
    mb.dstAccessMask.shader_read = true
    mb.dstAccessMask.shader_write = true
    mb.dstAccessMask.transfer_read = true
    mb.dstAccessMask.transfer_write = true
    var sstage : VkPipelineStageFlags
    sstage.compute_shader = true
    sstage.transfer = true
    var dstage : VkPipelineStageFlags
    dstage.compute_shader = true
    dstage.transfer = true
    let dflags : VkDependencyFlags
    vkCmdPipelineBarrier(raw, sstage, dstage, dflags, 1u, unsafe(addr(mb)), 0u, null, 0u, null)
}

def cmd_close(raw : VkCommandBuffer) {
    vk_check(vkEndCommandBuffer(raw), null)
}

//! the commands `raw` holds submitted and waited, then `raw` begun again on a fresh hazard rail: a long chain's cut, so no one
//! job runs past a driver's watchdog
def cmd_flush(var raw : VkCommandBuffer) : VkHaz {
    cmd_close(raw)
    submit_wait(raw)
    return cmd_open(raw, true)
}

//! `raw` ended and `next` reset and begun: a recorder's cut between two commands, on a fresh hazard rail
def cmd_reopen(raw, next : VkCommandBuffer) : VkHaz {
    cmd_close(raw)
    return cmd_open(next, true)
}

//! `raw` recorded by `rec` between `cmd_open` and `cmd_close`
def record_cmd(raw : VkCommandBuffer; reset : bool; rec : block<(raw : VkCommandBuffer; var h : VkHaz) : void>) {
    var h = cmd_open(raw, reset)
    invoke(rec, raw, h)
    cmd_close(raw)
}

//! the same, the rail's node and barrier counts logged under `tag` at DASLLAMA_GPU_PROF=1
def record_cmd(raw : VkCommandBuffer; reset : bool; tag : string; rec : block<(raw : VkCommandBuffer; var h : VkHaz) : void>) {
    var h = cmd_open(raw, reset)
    invoke(rec, raw, h)
    cmd_close(raw, h, tag)
}

//! `raw` ended, its rail's node and barrier counts logged under `tag` at DASLLAMA_GPU_PROF=1
def cmd_close(raw : VkCommandBuffer; h : VkHaz; tag : string) {
    if (vk_prof()) {
        to_log(LOG_INFO, "{tag} hz: {h.disp} nodes, {h.barriers} barriers\n")
    }
    cmd_close(raw)
}

var private g_vt_prof_roles : RailProfRole[int(PFQ_CAP)]

def vt_pt(raw : VkCommandBuffer; role : RailProfRole) {
    if (g_pfq_on && g_pfq_n < PFQ_CAP) {
        g_vt_prof_roles[g_pfq_n] = role
        pfq_ts(raw)
    }
}

//! the query pool's stamps past the baseline charged to their roles, then the ledger's report under the home's tag
[cold_path]
def vt_prof_report(chain : string; nl, npos : int64; wall_us : int) {
    var s : RailProfSums
    for (i in urange(1u, g_pfq_n)) {
        rail_prof_add(s, g_vt_prof_roles[i], pfq_us(i))
    }
    rail_prof_report(s, "vk", chain, nl, npos, wall_us)
}

//! `rec` recorded into `raw` between the ledger's baseline stamp and its close, submitted and waited; the report follows the wait
def private vt_ledger_shot(chain : string; nl, npos : int64; var raw : VkCommandBuffer; rec : block<(raw : VkCommandBuffer) : void>) {
    let t0 = ref_time_ticks()
    record_submit_wait(raw, false) $(r : VkCommandBuffer) {
        pfq_begin(r)
        pfq_ts(r)
        invoke(rec, r)
        pfq_end(r)
    }
    if (vk_prof()) {
        vt_prof_report(chain, nl, npos, get_time_usec(t0))
    }
}

//! a chain recorded, submitted and waited under the GPU ledger: stamp 0 is its baseline, `vt_pt` names the rest (a stamp may
//! cover several dispatches), and the report follows the wait under DASLLAMA_GPU_PROF=1
def vt_chain_one_shot(chain : string; nl, npos : int64; rec : block<(raw : VkCommandBuffer; var h : VkHaz) : void>) {
    var raw = alloc_transient_cmd()
    var h : VkHaz
    vt_ledger_shot(chain, nl, npos, raw) $(r : VkCommandBuffer) {
        invoke(rec, r, h)
    }
    free_transient_cmd(raw)
}

//! the same over a tower rail: the command buffer and a fresh hazard record ride `rl` while `rec` dispatches through it
def vt_rail_one_shot(var rl : VtRail; chain : string; nl, npos : int64; rec : block<() : void>) {
    rl.raw = alloc_transient_cmd()
    rl.h = VkHaz()
    vt_ledger_shot(chain, nl, npos, rl.raw) $(_r : VkCommandBuffer) {
        invoke(rec)
    }
    free_transient_cmd(rl.raw)
}

//! a device range landed in host memory on its own submit through `hb`, `bits` naming the writer it waits: the cold seams' pending readbacks
def readback_range(dev : uint64; bits : uint; hb : HostBuf; var dst : float?; bytes : int64) {
    readback_range(dev, bits, 0l, hb, dst, bytes)
}

//! the same from byte `off` of the device buffer
def readback_range(dev : uint64; bits : uint; off : int64; hb : HostBuf; var dst : float?; bytes : int64) {
    cmd_one_shot() $(raw : VkCommandBuffer; var h : VkHaz) {
        vhz_dep(raw, h, bits, 0u, true)
        cmd_copy_range(raw, dev, off, hb.buf, 0l, bytes)
    }
    host_buf_read(hb, unsafe(reinterpret<void?>(dst)), bytes)
}

//! a host cut's landing: `rows` x rows from `xsrc` and their router logits from `logsrc` into the host buffers the host's routed sum reads
def host_land(raw : VkCommandBuffer; var h : VkHaz; xsrc : uint64; xhost : HostBuf; logsrc : uint64; loghost : HostBuf; rows : int64) {
    vhz_dep(raw, h, VHZ_XB | VHZ_MRT, 0u, true)
    cmd_copy_whole(raw, xsrc, xhost.buf, g_rd.dim * 4l * rows)
    cmd_copy_whole(raw, logsrc, loghost.buf, g_rd.ner * 4l * rows)
}

//! `bytes` of a host buffer's mapped memory from byte `off` copied to `dst`
def host_buf_read(hb : HostBuf; var dst : void?; bytes : int64; off : int64 = 0l) {
    unsafe {
        memcpy(dst, reinterpret<void?>(reinterpret<uint8?>(hb.mapped) + off), bytes)
    }
}

//! the shared batch command buffer, allocated on its first use: the prefill batch tier's chains and the decode's cold
//! uploads and readbacks record on it in turn, and neither waits for the other's tier to engage; a model drop frees it
//! with the model's commands and the next use allocates it again
[cold_path]   //! once a model: the first use after the device came up or the model dropped
def private batch_cmd_alloc {
    g_gpu.batch_cmd = alloc_cmd()
}

def batch_cmd_raw : VkCommandBuffer {
    if (unsafe(reinterpret<uint64>(g_gpu.batch_cmd)) == 0ul) {
        batch_cmd_alloc()
    }
    return g_gpu.batch_cmd
}

//! the same on the shared batch command buffer, reset first: the decode's cold state uploads and readbacks
def batch_cmd_one_shot(rec : block<(raw : VkCommandBuffer) : void>) {
    record_submit_wait(batch_cmd_raw(), true, rec)
}

//! a persistent command on `pool`, model-owned through `owned` (the list the model drop frees)
def private alloc_owned_cmd(pool : CommandPool; var owned : array<VkCommandBuffer>) : VkCommandBuffer {
    var raw = alloc_cmd_in(pool)
    owned |> push(raw)
    return raw
}

//! a persistent command on the compute pool, model-owned: freed by the model drop
def alloc_cmd : VkCommandBuffer => alloc_owned_cmd(g_gpu.pool, g_gpu.model_cmds)

//! a persistent command on the transfer queue's pool, model-owned as `alloc_cmd`'s are
def alloc_xfer_cmd : VkCommandBuffer => alloc_owned_cmd(g_gpu.xfer_pool, g_gpu.model_xcmds)

//! `bytes` of a device buffer from `off` zeroed by a fill command, no host array
def upload_zeros(dev : uint64; off, bytes : int64) {
    upload_fill(dev, off, bytes, 0u)
}

//! a device buffer holding `a` whole
def dev_upload(a : array<auto(TT)>) : uint64 {
    let bytes = long_length(a) * int64(typeinfo sizeof(type<TT>))
    let dev = make_device_buf(bytes)
    upload_region_at(dev, 0l, unsafe(addr<uint8 const?>(a[0])), bytes)
    return dev
}

//! `bytes` of a device buffer from `off` set to the 32-bit `word` by a fill command (`0x3F800000u` is 1.0f), no host array
def upload_fill(dev : uint64; off, bytes : int64; word : uint) {
    cmd_one_shot() $(raw : VkCommandBuffer; var _h : VkHaz) {
        cmd_fill(raw, dev, off, bytes, word)
    }
}

//! `bytes` of a device buffer from `off` filled with `word`, recorded into `raw`
def cmd_fill(raw : VkCommandBuffer; dev : uint64; off, bytes : int64; word : uint) {
    vkCmdFillBuffer(raw, unsafe(reinterpret<VkBuffer>(dev)), uint64(off), uint64(bytes), word)
}

//! `tab[key]`, built by `build` on its first ask: the drivers' int-keyed set caches
def cached(@scratch var tab : table<int; auto(TT)>; key : int; build : block<() : TT>) : TT {
    if (!key_exists(tab, key)) {
        tab[key] = invoke(build)
    }
    return tab[key]
}

//! float `ranges` (a source and its element count each) laid end to end with `ones_n` ones after them, staged into `dev`
//! from its first byte in one upload
def upload_float_ranges(dev : uint64; ranges : array<tuple<p : float const?; n : int64>>; ones_n : int64 = 0l) {
    var total = ones_n
    for (r in ranges) {
        total += r.n
    }
    var rows : array<float>
    rows |> reserve_resize(total)
    var at = 0l
    for (r in ranges) {
        if (r.n > 0l) {
            unsafe {
                memcpy(addr<void?>(rows[at]), reinterpret<void?>(r.p), r.n * 4l)
            }
        }
        at += r.n
    }
    for (i in range64(at, total)) {
        rows[i] = 1.0
    }
    upload_region_at(dev, 0l, unsafe(addr<uint8 const?>(rows[0])), total * 4l)
    delete rows
}

//! a device buffer of `bytes` whose words `fill` writes into the staging buffer, staged up once
def make_staged_buf(bytes : int64; fill : block<(var words : uint?) : void>) : uint64 {
    verify(bytes <= STAGING_BYTES, "dasLLAMA vulkan: a buffer staged whole is no larger than the staging buffer")
    let dev = make_device_buf(bytes)
    invoke(fill, unsafe(reinterpret<uint?>(g_gpu.staging.mapped)))
    staged_upload(dev, 0l, bytes)
    return dev
}

let F32_ONE_WORD = 0x3F800000u   //! 1.0f as the word `upload_fill` writes

//! a device buffer of `n` words counting up from `base`: the slot and row identity maps
def make_ramp_buf(n, base : int64) : uint64 {
    return make_staged_buf(n * 4l) $(var words : uint?) {
        for (i in range64(n)) {
            unsafe(words[i]) = uint(base + i)
        }
    }
}

//! one submit under `fence`: waits `wsem` at `wval` (`wstage`), signals `ssem` at `sval`, each only past 0 - timelines start at 1
def private timeline_submit(queue : VkQueue; var raw : VkCommandBuffer; fence : VkFence; var wsem : VkSemaphore; wval : uint64;
                            wstage : VkPipelineStageFlags; var ssem : VkSemaphore; sval : uint64) {
    var submit = VkSubmitInfo()
    submit.commandBufferCount = 1u
    var tss = VkTimelineSemaphoreSubmitInfo()
    var wv = wval
    var sv = sval
    var st = wstage
    unsafe {
        submit.pCommandBuffers = addr(raw)
        if (wv > 0ul) {
            tss.waitSemaphoreValueCount = 1u
            tss.pWaitSemaphoreValues = addr(wv)
            submit.pNext = addr<void?>(tss)
            submit.waitSemaphoreCount = 1u
            submit.pWaitSemaphores = addr(wsem)
            submit.pWaitDstStageMask = addr<uint?>(st)
        }
        if (sv > 0ul) {
            tss.signalSemaphoreValueCount = 1u
            tss.pSignalSemaphoreValues = addr(sv)
            submit.pNext = addr<void?>(tss)
            submit.signalSemaphoreCount = 1u
            submit.pSignalSemaphores = addr(ssem)
        }
        vk_check(vk_queue_submit_locked(queue, 1u, addr(submit), fence), null)   //! a queue other contexts may share: every submit under its lock
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN.md#vk-prefill-window-chain")]
def private submit_core(var raw : VkCommandBuffer; fence : VkFence; signal : bool = false) {
    // a pending transfer-queue handoff attaches here — later in-order submits inherit the ordering
    let wval = g_gpu.pend_wait
    g_gpu.pend_wait = 0ul
    var wstage : VkPipelineStageFlags
    wstage.transfer = true
    wstage.compute_shader = true
    let sval = signal ? g_gpu.cmp_value + 1ul : 0ul   // the compute timeline: the transfer queue's copy of this command's output waits for it
    timeline_submit(g_gpu.queue, raw, fence, g_gpu.xfer_sem, wval, wstage, g_gpu.cmp_sem, sval)
    if (signal) {
        g_gpu.cmp_value = sval
    }
}

//! a compute submit with no fence that signals the compute timeline; returns the value to wait for
def submit_signal(var raw : VkCommandBuffer) : uint64 {
    var nofence : VkFence
    submit_core(raw, nofence, true)
    return g_gpu.cmp_value
}

let XFER_NO_WAIT = 0ul   //! `xfer_submit_after`'s compute-timeline value for a submit that waits on nothing

//! a transfer-queue submit that waits for the compute timeline at `cmp_val` and signals the transfer timeline; returns the value to wait for
def xfer_submit_after(var xraw : VkCommandBuffer; cmp_val : uint64) : uint64 {
    g_gpu.xfer_value++
    var wstage : VkPipelineStageFlags
    wstage.transfer = true
    let nofence : VkFence
    timeline_submit(g_gpu.xfer_queue, xraw, nofence, g_gpu.cmp_sem, cmp_val, wstage, g_gpu.xfer_sem, g_gpu.xfer_value)
    return g_gpu.xfer_value
}

//! wait until the transfer timeline reaches `v`: spinning on its counter where a blocking wait's OS wake-up would cost more than the wait (the logits' landing a step), else blocking
def xfer_wait(v : uint64; spin : bool) {
    var sem = g_gpu.xfer_sem
    if (spin) {
        var cur = 0ul
        while (true) {
            vk_check(vkGetSemaphoreCounterValue(dev_raw(), sem, cur), null)
            if (cur >= v) {
                break
            }
        }
        return
    }
    var wi = VkSemaphoreWaitInfo()
    var val = v
    unsafe {
        wi.semaphoreCount = 1u
        wi.pSemaphores = addr(sem)
        wi.pValues = addr(val)
        vk_check(vkWaitSemaphores(dev_raw(), wi, 0xFFFFFFFFFFFFFFFFul), null)
    }
}

//! has the compute timeline reached `v`? (one counter read, no wait: the per-expert chain's ring asks before it re-records)
def cmp_reached(v : uint64) : bool {
    var cur = 0ul
    vk_check(vkGetSemaphoreCounterValue(dev_raw(), g_gpu.cmp_sem, cur), null)
    return cur >= v
}

//! ... and the transfer timeline
def xfer_reached(v : uint64) : bool {
    var cur = 0ul
    vk_check(vkGetSemaphoreCounterValue(dev_raw(), g_gpu.xfer_sem, cur), null)
    return cur >= v
}

//! wait until the compute timeline reaches `v` (blocking: the waits here sit behind whole expert chains, not a step's landing)
def cmp_wait(v : uint64) {
    var sem = g_gpu.cmp_sem
    var wi = VkSemaphoreWaitInfo()
    var val = v
    unsafe {
        wi.semaphoreCount = 1u
        wi.pSemaphores = addr(sem)
        wi.pValues = addr(val)
        vk_check(vkWaitSemaphores(dev_raw(), wi, 0xFFFFFFFFFFFFFFFFul), null)
    }
}

def submit_nowait(var raw : VkCommandBuffer) {
    submit_core(raw, g_gpu.fence)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN.md#vk-prefill-window-chain")]
def submit_nofence(var raw : VkCommandBuffer) {
    var nofence : VkFence
    submit_core(raw, nofence)
}

def wait_fence {
    var fence = g_gpu.fence
    // spin, never block: vkWaitForFences pays 1-2ms OS wake-up latency per submit (measured)
    while (vkGetFenceStatus(dev_raw(), fence) != VkResult.SUCCESS) {}
    vk_check(vkResetFences(dev_raw(), 1u, unsafe(addr(fence))), null)
}

def submit_wait(var raw : VkCommandBuffer) {
    submit_nowait(raw)
    wait_fence()
}

// ===== the decode attention block's per-layer mirrors =====


let DAT_KEY_FMTS = 32l

// ===== the FFN mid-chain state (shared by the decode-GEMV and batch arms) =====

def ensure_ffn_state {
    if (g_gpu.ffn_ready) {
        return
    }
    g_gpu.hq_dev = make_device_buf(BATCH_HQ_BYTES)
    g_gpu.hs_dev = make_device_buf(BATCH_HS_BYTES)
    g_gpu.ffn_ready = true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
def ensure_dn_state {
    if (!g_gpu.dn_shared_ok) {
        panic("dasLLAMA vulkan tier: deltanet dispatch reached a device whose shared-memory cap declined the chain - route gating failed")
    }
    if (g_gpu.dn_ready) {
        return
    }
    ensure_batch_state()
    g_gpu.dn_window = pf_window_rows_unasked() ? DN_WINDOW : max(DN_WINDOW, pf_window_rows())
    g_gpu.dn_meta = make_host_buf(DN_META_BYTES, false)
    g_gpu.dn_meta_dev = make_device_buf(DN_META_BYTES)
    g_gpu.dn_smalls = make_host_buf(vk_dn_smalls_bytes(), false)
    g_gpu.dn_smalls_dev = make_device_buf(vk_dn_smalls_bytes())
    g_gpu.dn_state_stage = make_host_buf(DN_STATE_BYTES, false)
    g_gpu.dn_state_host = make_host_buf(DN_STATE_BYTES, true, [cached = true])
    g_gpu.dn_tail_host = make_host_buf(DN_TAIL_BYTES, true, [cached = true])
    g_gpu.dn_state_dev = make_device_buf(DN_STATE_BYTES)
    g_gpu.dn_ws_dev = make_device_buf(vk_dn_ws_bytes())
    // the window chain's class sets build in dasllama_vulkan_prefill (this module cannot require
    // the classes module)
    g_gpu.dn_ready = true
    to_log(LOG_INFO, "dasLLAMA vulkan tier: deltanet chain engaged\n")
}

def ensure_batch_state {
    if (g_gpu.batch_ready) {
        return
    }
    ensure_ffn_state()
    g_gpu.batch_xq_dev = make_call_buf(BATCH_XQ_BYTES)
    g_gpu.batch_xs_dev = make_call_buf(BATCH_XS_BYTES)
    g_gpu.batch_y1_dev = make_device_buf(BATCH_Y_BYTES)
    g_gpu.batch_y2_dev = make_device_buf(BATCH_Y_BYTES)
    g_gpu.batch_y1 = make_host_buf(BATCH_Y_BYTES, true, [cached = true])
    // the fused act+requant class sets build in dasllama_vulkan_prefill (this module cannot
    // require the classes module)
    g_gpu.resident_bytes += BATCH_XQ_BYTES + BATCH_XS_BYTES
    g_gpu.batch_ready = true
    to_log(LOG_INFO, "dasLLAMA vulkan tier: prefill batch tier engaged\n")
}

def cmd_copy_whole(raw : VkCommandBuffer; src, dst : uint64; bytes : int64) {
    cmd_copy_range(raw, src, 0l, dst, 0l, bytes)
}

def cmd_copy_range(raw : VkCommandBuffer; src : uint64; src_off : int64; dst : uint64; dst_off : int64; bytes : int64) {
    var region = VkBufferCopy(srcOffset = uint64(src_off), dstOffset = uint64(dst_off), size = uint64(bytes))
    unsafe {
        vkCmdCopyBuffer(raw, reinterpret<VkBuffer>(src), reinterpret<VkBuffer>(dst), 1u, addr(region))
    }
}

var @scratch g_copy_rows_regions : array<VkBufferCopy>

//! `rows` copies of `bytes` in ONE copy command: row i from `src_off + i * src_stride` to `dst_off + i * dst_stride`
def cmd_copy_rows(raw : VkCommandBuffer; src : uint64; src_off, src_stride : int64; dst : uint64; dst_off, dst_stride : int64; bytes, rows : int64) {
    return if (rows <= 0l)
    g_copy_rows_regions |> resize(rows)
    for (i in range64(rows)) {
        g_copy_rows_regions[i] = VkBufferCopy(srcOffset = uint64(src_off + i * src_stride), dstOffset = uint64(dst_off + i * dst_stride), size = uint64(bytes))
    }
    unsafe {
        vkCmdCopyBuffer(raw, reinterpret<VkBuffer>(src), reinterpret<VkBuffer>(dst), uint(rows), addr(g_copy_rows_regions[0]))
    }
}

// zero a device range inside a command (a transfer write; offset and size multiples of 4)
def cmd_fill_zero(raw : VkCommandBuffer; dst : uint64; dst_off : int64; bytes : int64) {
    vkCmdFillBuffer(raw, unsafe(reinterpret<VkBuffer>(dst)), uint64(dst_off), uint64(bytes), 0u)
}




var g_vk_import_said = false   // one import proof-line per process
var g_vk_import_declined_said = false
