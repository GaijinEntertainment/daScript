options gen2
options stack = 524288
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward

// ATTRIBUTION SWEEP - isolated per-shape rates of the prefill GEMM tiles (cm2:, cm2d:, k4|k6, the shape pins).
// ATTRIBUTION SWEEP cm2w: - the l stamp's rate by wave count, the workgroups the device fills.
// ATTRIBUTION SWEEP cm2v:<fmt> - a verify's and a batched step's row counts (8, 16, 32) over the 27B's gate and down planes: the
// window tiles' time where the token command's N-column GEMV is the other form.
// ATTRIBUTION SWEEP ts:|cold: - the stamp overheads: a timestamp or a barrier between two m stamps, a cold cache.
// ATTRIBUTION SWEEP dec - the decode head's small kernels (the f16 GEMV, the deltanet step) in isolation.
// ATTRIBUTION SWEEP moe:|moesk:|moefn: - the expert schedule's s and e stamps by schedule form.
// ATTRIBUTION SWEEP cm2g:<fmt> - a format's dense role shapes at 512 rows, overlapped and one dispatch at a time.
// ATTRIBUTION SWEEP g3|gemma|splitk - the gemma role shapes and the down's split-k ladder, whole against split.
// ATTRIBUTION SWEEP plef32 - the per-layer-embedding gate and projection over f32 rows: the scalar f32 tile against the staged KHR tile.
// ATTRIBUTION SWEEP narrow:<fmt> - the tile pick's narrow-GEMM s rule: a format's l, m and s stamps at the widths the rule decides.
// ATTRIBUTION SWEEP kqst:<fmt> - the K-quant window's two forms: the cm2 l/m/s stamps on the device's decode arm against the staged KHR tile.
// ATTRIBUTION SWEEP q8i8 - the int8 KHR tile over a Q8_0 plane at 16 and 32 token rows (the 27B's gate and down): what an int8 rows leaf would cost.
// RACE moeq20 | moeq10 - a low-bit routed block's two window tiles on the KHR arm (DASLLAMA_COOPMAT=mm): the f16 KHR tile against
// the int8 tile over the expert schedule's m and s pieces, Qwen1.5-MoE's 60 experts (gate/up 2048 x 1408 a stack, down 1408 x
// 2048) at 32, 77 and 128 window tokens top-4 and Flash-Next's 512 experts (2560 x 640, 640 x 2560) at 128 tokens top-10, two
// rounds; moeq10 runs each shape under the shipped int8 tile (+-1 lanes) and its 0/1-lane alternate (`ProbeQ10Mmq01`), and
// the dense 4096 x 14336 plane at 512 tokens for q10 and q20, one plane replayed and 13 planes a dispatch.
// RACE moeiq | moeiq:<fmt> - the codebook and grid members (iq4xs, iq3s4, iq3s, iq3xxs, iq2s, with k4, k5, k6 and q8 beside them; iq4nl32 and q20 on the down plane) on the KHR arm
// (DASLLAMA_COOPMAT=mm): the KHR window tile against its rotated K walk at Flash-Next's expert shapes, a 4096-token window
// top-10 over 256 experts, two rounds; one format and one round under `moeiq:<fmt>`.
// RACE moekhr - the 2-bit members with no int8 tile (k2, tq2, tq1) on the KHR arm (DASLLAMA_COOPMAT=mm): the KHR window tile
// against its rotated K walk over moeq10's expert shapes and the dense 4096 x 14336 plane at 32, 77, 128 and 512 tokens, one
// plane replayed and 13 planes a dispatch, two rounds.
// ATTRIBUTION SWEEP khrsk - the KHR arm's q8 race (DASLLAMA_COOPMAT=mm): the q8 mul_mm tile against the KHR kq tile whole and split, one process.
// ATTRIBUTION SWEEP small|barform - the token command's one-workgroup row kernels alone, chained, and by barrier form.
// ATTRIBUTION SWEEP wh - the whisper large-v3-turbo encoder's role shapes at the chunk's 1500 rows and at 1536 (whole l columns):
// the cm2 l and m stamps as a race, and fc2's split-k ladder; the sdot4 mm tile skipped (it stalls at 1500 rows on fc1).
// RefGemmArgs mirrors that blob's push block byte for byte - its constant fields are dead by design.
// Every arm records once, then times over repeated submits after two untimed warm-up submits a row
// (`timed_chain`), or interleaved with its sweep's other arms after one untimed warm-up round
// (`sweep_best_us`, the kqst and plef32 races); the serving kernels' oracle gate
// is tests/test_vulkan_kernels.das.
// Args: gate|down|q|kv|kvm|qkv|tl pin a shape (the long-window ngfx GPU Trace vehicle); g3 the gemma-3-1b
// role shapes with the down's split-k ladder; small the token command's one-workgroup row kernels' floor;
// k4|k6 the K-quant tiles; cm2:<fmt> any kq format's l/m/s stamps, its s stamp's other-depth twin
// and the kq batch tile, cm2d:<fmt> the same over the 4096-wide dense hybrid's shapes, cm2w:<fmt>
// its l stamp's wave sweep; dec the decode head's small kernels; moe:<fmt> its s and e stamps over
// the MoE expert schedule (whole, the two ladders, the twin), moesk:<fmt> the same on the 30B's
// skew, moefn:<fmt> the 512-expert carrier's shapes at a 3000-row prompt on its trace's skew (a per-32
// format runs the whole-bucket form alone); ts:<fmt> a timestamp or a barrier between two of its m stamps; cold:<fmt> its l, m and s
// stamps warm and cold, the host schedule, the deep slab, the wide plan and the flush; cm2x|k6x|ref
// the bisect and reference arms; khrx the KHR kq tile's weight-stage and structural bisect; mmqx the
// integer tile prototypes; kqst:<fmt> the cm2 stamps against the staged tile on the gemma-4 E2B and 4B shapes, the 1B's FFN and the reference's 4096 x 14336; plef32 the f32 rows' two tiles; wh the whisper encoder's shapes at 1500 and 1536 rows.
// Shapes default to Llama-3.2-3B Q8 geometry (dim 3072, hidden 8192, kv_dim 1024).

require math
require strings
require daslib/enum_trait
require vulkan
require vulkan/vulkan_boost
require spirv/spirv_shader
require dasllama/dasllama_vulkan_common
require dasllama/dasllama_gpu_tier   // TILE_READ_SLACK: the rows the moe: arm's gathered plane carries past its last region
require dasllama/dasllama_vulkan_dispatch
require dasllama/dasllama_vulkan_classes
require dasllama/dasllama_gpu_knee   // vk_alt_stamps: the moekhr arm prints the alternate stamps its served tiles build under
require dasllama/dasllama_gpu_math   // ksign7: the iq probe classes inherit their decode bodies, compiled in this module
require dasllama/dasllama_kqformat
require daslib/typemacro_boost
require _vk_probe_fixture   // hash_word, cool_f16_pair: the synthetic planes both probes build
require ../tests/_vkd_oracles.das   // k4f16_gemm_oracle: the CPU reference the khrx baseline arm is checked against
require ../tests/_compares.das
require _race_fixture
require daslib/linq
require daslib/math_bits   // float_bits_to_uint: the plef32 arm's f32 weight words

let private MM_TILE = 128
let private DISPATCHES = 16
let private SUBMITS = 100
let private ROUNDS = 4   //! the interleaved sweeps: the arms alternate per round, SUBMITS / ROUNDS timed submits each, best-of across rounds

struct private ShapeBufs {
    wq : array<uint>
    ws : array<uint>
    xq : array<uint>
    xs : array<float>
    xf : array<uint>
}

def private fill_fixture(var b : ShapeBufs; totblk, rows, nbb : int) {
    b.wq |> resize(totblk * 8)
    b.ws |> resize(totblk / 2 + 1)
    b.xq |> resize(rows * nbb * 8)
    b.xs |> resize(rows * nbb)
    b.xf |> resize(rows * nbb * 16)
    for (i in range(totblk * 8)) {
        b.wq[i] = hash_word(uint(i) + 3u)
    }
    for (i in range(totblk / 2 + 1)) {
        b.ws[i] = cool_f16_pair(uint(i) + 7u)
    }
    for (i in range(rows * nbb * 8)) {
        b.xq[i] = hash_word(uint(i) * 13u + 1u)
    }
    for (i in range(rows * nbb)) {
        // cool inputs: the mm family accumulates in f16, hot fixtures overflow 65504
        b.xs[i] = (0.375 + float(i % 9) * 0.0625) * 0.0625
    }
    for (i in range(rows * nbb * 16)) {
        b.xf[i] = cool_f16_pair(uint(i) * 5u + 11u)
    }
}

// ===== the s stamp's other-depth twins: the shipped stamp at the k step the engine does not run for that format =====

[vk_dispatch(name = "probe_iq2xxs_cm2s64_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xxsCm2S64Probe : Iq2xxsCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "probe_iq3s_cm2s64_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3sCm2S64Probe : Iq3sCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "probe_iq3xxs_cm2s64_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3xxsCm2S64Probe : Iq3xxsCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "probe_k4_cm2s32_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K4Cm2S32Probe : K4Cm2T {
    override BN = 32u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the twin's k step for a format - 0 where the format has no twin
def private probe_stwin_depth(fmt : int) : int {
    if (fmt == int(KqFmt.iq2xxs) || fmt == int(KqFmt.iq3xxs) || fmt == int(KqFmt.iq3s)) return 64
    if (fmt == int(KqFmt.k4)) return 32
    return 0
}

def private probe_stwin_has(fmt : int) : bool => probe_stwin_depth(fmt) != 0

def private probe_stwin_ensure(fmt : int) : bool {
    if (fmt == int(KqFmt.iq2xxs)) return ensure_probe_iq2xxs_cm2s64_cls()
    if (fmt == int(KqFmt.iq3xxs)) return ensure_probe_iq3xxs_cm2s64_cls()
    if (fmt == int(KqFmt.iq3s)) return ensure_probe_iq3s_cm2s64_cls()
    return ensure_probe_k4_cm2s32_cls()
}

def private probe_stwin_set(fmt : int; bufs : uint64 const[5]; sizes : int64 const[5]; gbits : uint const[5]) : VkDescriptorSet {
    verify(probe_stwin_has(fmt), "vk_gemm_probe: the s stamp's other-depth twin exists for four formats alone")
    if (fmt == int(KqFmt.iq2xxs)) return set_probe_iq2xxs_cm2s64_cls(bufs, sizes, gbits)
    if (fmt == int(KqFmt.iq3xxs)) return set_probe_iq3xxs_cm2s64_cls(bufs, sizes, gbits)
    if (fmt == int(KqFmt.iq3s)) return set_probe_iq3s_cm2s64_cls(bufs, sizes, gbits)
    return set_probe_k4_cm2s32_cls(bufs, sizes, gbits)
}

def private probe_stwin_enc(fmt : int; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; groups : int64) {
    if (fmt == int(KqFmt.iq2xxs)) {
        enc_probe_iq2xxs_cm2s64_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.iq3xxs)) {
        enc_probe_iq3xxs_cm2s64_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.iq3s)) {
        enc_probe_iq3s_cm2s64_cls(raw, h, s, pc, groups)
    } else {
        enc_probe_k4_cm2s32_cls(raw, h, s, pc, groups)
    }
}

// ===== cm2 decode-cost bisect (arg "cm2x") - the shipped l-tile body with the decode method
// varied: nil = constant A (zero decode cost ceiling), flat = quant only (no scale-plane read),
// lit = full decode minus the wg_blk0 shared-memory read. Fast-path no-split arm only =====

[vk_dispatch(name = "cm2px_nil", grid = "wgs", params = "wgs : int64")]
class Cm2PxNil : MoeCmBase {
    @ssbo @binding = 0 @readonly wq : array<VkQ8Blk>
    @ssbo @binding = 1 @role = "alias" @readonly wsh : array<float16>
    @ssbo @binding = 3 @readonly xf16 : array<float16>
    @workgroup wg_blk0 : uint

    [spirv_decode]
    def decode_q8(blk : VkQ8Blk; bc, cib : uint2) : float16 => float16(0.05)

    [spirv_kernel(local_size_x = 256, name = "cm2px_nil_spv")]
    def run {
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wblk0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let ttiles = (cnt + 255u) / 256u
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let xt = tix % ttiles
        let wt = tix / ttiles
        if (gl_LocalInvocationID.x == 0u) {
            wg_blk0 = wblk0
        }
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        barrier()
        var a : coopmatWgA_f16_128x64
        var b : coopmatWgB_f16_64x256
        var acc : coopmatWgAcc_f16_128x256
        let t0 = row0 + xt * 256u
        let m0 = wt * 128u
        var fla : tensorLayout2D
        tensorLayoutCreate(fla)
        tensorLayoutSetBlockSize(fla, 1u, 32u)
        tensorLayoutSetDimension(fla, pa.d, pa.n)
        tensorLayoutSetStride(fla, pa.n >> 5u, 1u)
        var flb : tensorLayout2D
        tensorLayoutCreate(flb)
        tensorLayoutSetDimension(flb, row0 + cnt, pa.n)
        tensorLayoutSetStride(flb, pa.n & ~7u, 1u)
        var flo : tensorLayout2D
        tensorLayoutCreate(flo)
        tensorLayoutSetDimension(flo, row0 + cnt, pa.d)
        tensorLayoutSetStride(flo, pa.d & ~7u, 1u)
        var k = 0u
        for (_i in range(int(pa.n / 512u))) {
            for [unroll] (_j in range(8)) {
                coopmatLoadTensorDecode(a, wq, wblk0, fla, m0, 128u, k, 64u, self.decode_q8)
                coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
                acc = coopmatMulAdd(a, b, acc)
                k += 64u
            }
        }
        while (k < pa.n) {
            coopmatLoadTensorDecode(a, wq, wblk0, fla, m0, 128u, k, 64u, self.decode_q8)
            coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
            acc = coopmatMulAdd(a, b, acc)
            k += 64u
        }
        coopmatClamp(acc, -65504.0, 65504.0)
        var accw : coopmatWgAcc_f32_128x256
        coopmatConvert(accw, acc)
        coopmatStoreTensor(accw, y, 0u, flo, t0, 256u, m0, 128u, tv)
    }
}

[vk_dispatch(name = "cm2px_flat", grid = "wgs", params = "wgs : int64")]
class Cm2PxFlat : MoeCmBase {
    @ssbo @binding = 0 @readonly wq : array<VkQ8Blk>
    @ssbo @binding = 1 @role = "alias" @readonly wsh : array<float16>
    @ssbo @binding = 3 @readonly xf16 : array<float16>
    @workgroup wg_blk0 : uint

    [spirv_decode]
    def decode_q8(blk : VkQ8Blk; bc, cib : uint2) : float16 {
        let q = unpack8(blk.qs[int((cib.y & 30u) >> 1u)])[int(cib.y & 1u)]
        return float16(0.05) * float16(float(int(q)))
    }

    [spirv_kernel(local_size_x = 256, name = "cm2px_flat_spv")]
    def run {
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wblk0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let ttiles = (cnt + 255u) / 256u
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let xt = tix % ttiles
        let wt = tix / ttiles
        if (gl_LocalInvocationID.x == 0u) {
            wg_blk0 = wblk0
        }
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        barrier()
        var a : coopmatWgA_f16_128x64
        var b : coopmatWgB_f16_64x256
        var acc : coopmatWgAcc_f16_128x256
        let t0 = row0 + xt * 256u
        let m0 = wt * 128u
        var fla : tensorLayout2D
        tensorLayoutCreate(fla)
        tensorLayoutSetBlockSize(fla, 1u, 32u)
        tensorLayoutSetDimension(fla, pa.d, pa.n)
        tensorLayoutSetStride(fla, pa.n >> 5u, 1u)
        var flb : tensorLayout2D
        tensorLayoutCreate(flb)
        tensorLayoutSetDimension(flb, row0 + cnt, pa.n)
        tensorLayoutSetStride(flb, pa.n & ~7u, 1u)
        var flo : tensorLayout2D
        tensorLayoutCreate(flo)
        tensorLayoutSetDimension(flo, row0 + cnt, pa.d)
        tensorLayoutSetStride(flo, pa.d & ~7u, 1u)
        var k = 0u
        for (_i in range(int(pa.n / 512u))) {
            for [unroll] (_j in range(8)) {
                coopmatLoadTensorDecode(a, wq, wblk0, fla, m0, 128u, k, 64u, self.decode_q8)
                coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
                acc = coopmatMulAdd(a, b, acc)
                k += 64u
            }
        }
        while (k < pa.n) {
            coopmatLoadTensorDecode(a, wq, wblk0, fla, m0, 128u, k, 64u, self.decode_q8)
            coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
            acc = coopmatMulAdd(a, b, acc)
            k += 64u
        }
        coopmatClamp(acc, -65504.0, 65504.0)
        var accw : coopmatWgAcc_f32_128x256
        coopmatConvert(accw, acc)
        coopmatStoreTensor(accw, y, 0u, flo, t0, 256u, m0, 128u, tv)
    }
}

// push = full decode with the scale base off a PUSH CONSTANT (pa.ksplit, 0 here) instead of
// the wg_blk0 shared read - prices the dense-dispatch candidate against lit's literal base
[vk_dispatch(name = "cm2px_push", grid = "wgs", params = "wgs : int64")]
class Cm2PxPush : MoeCmBase {
    @ssbo @binding = 0 @readonly wq : array<VkQ8Blk>
    @ssbo @binding = 1 @role = "alias" @readonly wsh : array<float16>
    @ssbo @binding = 3 @readonly xf16 : array<float16>
    @workgroup wg_blk0 : uint

    [spirv_decode]
    def decode_q8(blk : VkQ8Blk; bc, cib : uint2) : float16 {
        let q = unpack8(blk.qs[int((cib.y & 30u) >> 1u)])[int(cib.y & 1u)]
        return wsh[pa.ksplit + bc.x * (pa.n >> 5u) + bc.y] * float16(float(int(q)))
    }

    [spirv_kernel(local_size_x = 256, name = "cm2px_push_spv")]
    def run {
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wblk0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let ttiles = (cnt + 255u) / 256u
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let xt = tix % ttiles
        let wt = tix / ttiles
        if (gl_LocalInvocationID.x == 0u) {
            wg_blk0 = wblk0
        }
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        barrier()
        var a : coopmatWgA_f16_128x64
        var b : coopmatWgB_f16_64x256
        var acc : coopmatWgAcc_f16_128x256
        let t0 = row0 + xt * 256u
        let m0 = wt * 128u
        var fla : tensorLayout2D
        tensorLayoutCreate(fla)
        tensorLayoutSetBlockSize(fla, 1u, 32u)
        tensorLayoutSetDimension(fla, pa.d, pa.n)
        tensorLayoutSetStride(fla, pa.n >> 5u, 1u)
        var flb : tensorLayout2D
        tensorLayoutCreate(flb)
        tensorLayoutSetDimension(flb, row0 + cnt, pa.n)
        tensorLayoutSetStride(flb, pa.n & ~7u, 1u)
        var flo : tensorLayout2D
        tensorLayoutCreate(flo)
        tensorLayoutSetDimension(flo, row0 + cnt, pa.d)
        tensorLayoutSetStride(flo, pa.d & ~7u, 1u)
        var k = 0u
        for (_i in range(int(pa.n / 512u))) {
            for [unroll] (_j in range(8)) {
                coopmatLoadTensorDecode(a, wq, wblk0, fla, m0, 128u, k, 64u, self.decode_q8)
                coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
                acc = coopmatMulAdd(a, b, acc)
                k += 64u
            }
        }
        while (k < pa.n) {
            coopmatLoadTensorDecode(a, wq, wblk0, fla, m0, 128u, k, 64u, self.decode_q8)
            coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
            acc = coopmatMulAdd(a, b, acc)
            k += 64u
        }
        coopmatClamp(acc, -65504.0, 65504.0)
        var accw : coopmatWgAcc_f32_128x256
        coopmatConvert(accw, acc)
        coopmatStoreTensor(accw, y, 0u, flo, t0, 256u, m0, 128u, tv)
    }
}

[vk_dispatch(name = "cm2px_lit", grid = "wgs", params = "wgs : int64")]
class Cm2PxLit : MoeCmBase {
    @ssbo @binding = 0 @readonly wq : array<VkQ8Blk>
    @ssbo @binding = 1 @role = "alias" @readonly wsh : array<float16>
    @ssbo @binding = 3 @readonly xf16 : array<float16>
    @workgroup wg_blk0 : uint

    [spirv_decode]
    def decode_q8(blk : VkQ8Blk; bc, cib : uint2) : float16 {
        let q = unpack8(blk.qs[int((cib.y & 30u) >> 1u)])[int(cib.y & 1u)]
        return wsh[bc.x * (pa.n >> 5u) + bc.y] * float16(float(int(q)))
    }

    [spirv_kernel(local_size_x = 256, name = "cm2px_lit_spv")]
    def run {
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wblk0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let ttiles = (cnt + 255u) / 256u
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let xt = tix % ttiles
        let wt = tix / ttiles
        if (gl_LocalInvocationID.x == 0u) {
            wg_blk0 = wblk0
        }
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        barrier()
        var a : coopmatWgA_f16_128x64
        var b : coopmatWgB_f16_64x256
        var acc : coopmatWgAcc_f16_128x256
        let t0 = row0 + xt * 256u
        let m0 = wt * 128u
        var fla : tensorLayout2D
        tensorLayoutCreate(fla)
        tensorLayoutSetBlockSize(fla, 1u, 32u)
        tensorLayoutSetDimension(fla, pa.d, pa.n)
        tensorLayoutSetStride(fla, pa.n >> 5u, 1u)
        var flb : tensorLayout2D
        tensorLayoutCreate(flb)
        tensorLayoutSetDimension(flb, row0 + cnt, pa.n)
        tensorLayoutSetStride(flb, pa.n & ~7u, 1u)
        var flo : tensorLayout2D
        tensorLayoutCreate(flo)
        tensorLayoutSetDimension(flo, row0 + cnt, pa.d)
        tensorLayoutSetStride(flo, pa.d & ~7u, 1u)
        var k = 0u
        for (_i in range(int(pa.n / 512u))) {
            for [unroll] (_j in range(8)) {
                coopmatLoadTensorDecode(a, wq, wblk0, fla, m0, 128u, k, 64u, self.decode_q8)
                coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
                acc = coopmatMulAdd(a, b, acc)
                k += 64u
            }
        }
        while (k < pa.n) {
            coopmatLoadTensorDecode(a, wq, wblk0, fla, m0, 128u, k, 64u, self.decode_q8)
            coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
            acc = coopmatMulAdd(a, b, acc)
            k += 64u
        }
        coopmatClamp(acc, -65504.0, 65504.0)
        var accw : coopmatWgAcc_f32_128x256
        coopmatConvert(accw, acc)
        coopmatStoreTensor(accw, y, 0u, flo, t0, 256u, m0, 128u, tv)
    }
}

def private cm2_fmt_names : string {
    return build_string() $(var w) {
        var first = true
        for (f in type<KqFmt>) {
            if (kq_sb(f) && !kq_discrete_unstamped(f)) {
                w |> write("{first ? "" : " "}{f}")
                first = false
            }
        }
    }
}

//! a kq shape's synthetic planes on the device: the weight blocks and scales, the f16 and q8 feeds, two output planes (consecutive dispatches alternate them under fresh hazards, the served graph's shape - one plane serializes a chain on its write-after-write)
struct private Cm2ShapeDev {
    wqd, wsd, xfd, xqd, axsd, yd, yd_b : uint64
    wq_bytes, ws_bytes, xf_bytes, xq_bytes, axs_bytes, y_bytes : int64
    wblk0 : int   //! the weight plane's first superblock in its buffer
}

//! `slab_blocks` past the plane's own puts the weight planes at the far end of a slab that many superblocks long
//! (the engine's arena form; the schedule then carries the plane's block base), `plane_rows` past `cnt` sizes the
//! feed and output planes to a wider window (the engine's capacity planes) with the GEMM reading the first `cnt` rows
def private cm2_shape_upload(fmt : int; d, n, cnt : int; slab_blocks : int = 0; plane_rows : int = 0) : Cm2ShapeDev {
    var h <- cm2_shape_host(fmt, d, n, cnt)
    let dv = cm2_shape_dev(fmt, d, n, cnt, h, slab_blocks, plane_rows)
    delete h
    return dv
}

//! word `wi` of superblock `sb`'s scale row: word 0 a packed f16 d / dmin pair, the rest hashed - k4's and k5's are 6-bit scale
//! bytes, every other format's hold f16 d's past word 0 (k6, k3 and k2 at word 4, q40 and iq4nl in every word), so there both
//! halves are kept finite small f16s
def private scale_row_word(fmt, sb, wi, ws_words : int) : uint {
    return packHalf2x16(float2(0.0002 * float(1 + sb % 7), 0.00005 * float(1 + sb % 5))) if (wi == 0)
    let hw = hash_word(uint(sb * ws_words + wi) + 613u)
    return (fmt == int(KqFmt.k4) || fmt == int(KqFmt.k5)) ? hw : (hw & 0x03FF03FFu) | 0x2C002C00u
}

//! a kq shape's host planes: `d` rows of `n` weights (hashed quant words; a scale row of `scale_row_word`s) and `cnt` activation
//! rows as f16 pairs and as Q8_K words with their scales
struct private Cm2ShapeHost {
    wq : array<uint>
    ws : array<uint>
    xf : array<uint>
    xq : array<uint>
    axs : array<float>
}

def private cm2_shape_host(fmt : int; d, n, cnt : int) : Cm2ShapeHost {
    let nsb = n / 256
    let totsb = d * nsb
    let bb = arena_block_bytes(fmt)
    let wq_words = int(bb.wq / 4l)
    let ws_words = int(bb.ws / 4l)
    let half_rows = bb.ws % 4l != 0l   // tq2's row is half a word: the plane's words are f16 d pairs, whole words at its end
    let ws_total = half_rows ? int((int64(totsb) * bb.ws + 3l) / 4l) : totsb * ws_words
    var h : Cm2ShapeHost
    h.wq |> reserve(totsb * wq_words)   //! a wave sweep's fourth wave is 75 MB of q5_K blocks, past the unreserved growth cap
    h.wq |> resize(totsb * wq_words)
    h.ws |> reserve(ws_total)
    h.ws |> resize(ws_total)
    h.xf |> resize(cnt * n / 2)
    h.xq |> resize(cnt * nsb * 64)
    h.axs |> resize(cnt * nsb)
    for (i in range(totsb * wq_words)) {
        h.wq[i] = hash_word(uint(i) + 29u)
    }
    if (half_rows) {
        for (wi in range(ws_total)) {
            h.ws[wi] = (hash_word(uint(wi) + 613u) & 0x03FF03FFu) | 0x2C002C00u
        }
    } else {
        for (sb in range(totsb)) {
            for (wi in range(ws_words)) {
                h.ws[sb * ws_words + wi] = scale_row_word(fmt, sb, wi, ws_words)
            }
        }
    }
    for (i in range(cnt * n / 2)) {
        h.xf[i] = cool_f16_pair(uint(i) * 3u + 5u)
    }
    for (i in range(cnt * nsb * 64)) {
        h.xq[i] = hash_word(uint(i) * 13u + 1u)
    }
    for (i in range(cnt * nsb)) {
        h.axs[i] = 0.0625
    }
    return <- h
}

//! `h` on the device, two output planes beside it; `slab_blocks` and `plane_rows` as in `cm2_shape_upload`
def private cm2_shape_dev(fmt : int; d, n, cnt : int; h : Cm2ShapeHost; slab_blocks : int = 0; plane_rows : int = 0) : Cm2ShapeDev {
    let nsb = n / 256
    let totsb = d * nsb
    let bb = arena_block_bytes(fmt)
    let blk0 = max(slab_blocks - totsb, 0)
    let prow = max(plane_rows, cnt)
    var dv = Cm2ShapeDev(wq_bytes = int64(blk0 + totsb) * bb.wq, ws_bytes = (int64(blk0 + totsb) * bb.ws + 3l) & ~3l, xf_bytes = int64(prow * n) * 2l,
        xq_bytes = long_length(h.xq) * 4l, axs_bytes = int64(cnt * nsb) * 4l, y_bytes = int64(prow * d) * 4l, wblk0 = blk0)
    dv.wqd = make_device_buf(dv.wq_bytes)
    dv.wsd = make_device_buf(dv.ws_bytes)
    dv.xfd = make_device_buf(dv.xf_bytes)
    dv.xqd = make_device_buf(dv.xq_bytes)
    dv.axsd = make_device_buf(dv.axs_bytes)
    dv.yd = make_device_buf(dv.y_bytes)
    dv.yd_b = make_device_buf(dv.y_bytes)
    unsafe {
        upload_region_at(dv.wqd, int64(blk0) * bb.wq, addr<uint8 const?>(h.wq[0]), int64(totsb) * bb.wq)
        upload_region_at(dv.wsd, int64(blk0) * bb.ws, addr<uint8 const?>(h.ws[0]), long_length(h.ws) * 4l)
        upload_region_at(dv.xfd, 0l, addr<uint8 const?>(h.xf[0]), int64(cnt * n) * 2l)
        upload_region_at(dv.xqd, 0l, addr<uint8 const?>(h.xq[0]), dv.xq_bytes)
        upload_region_at(dv.axsd, 0l, addr<uint8 const?>(h.axs[0]), dv.axs_bytes)
    }
    return dv
}

[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
//! `serial`: one hazard rail and one output plane across the dispatches, so a barrier separates them and the row reads a single dispatch's latency - the chain's cost - instead of the throughput of sixteen overlapping ones
def private run_cm2_fmt_shape(fmt : int; name : string; d, n, cnt : int; l_stamp_only : bool = false; serial : bool = false) {
    let dv = cm2_shape_upload(fmt, d, n, cnt, 0, max(cnt, 32))   // a partial s column loads its whole 32 rows: the planes hold them
    let flop = 2.0lf * double(cnt) * double(d) * double(n)
    //! the l/m/s stamps, the s stamp's other-depth twin where the format has one, and the kq batch tile
    let vnames = fixed_array("cm2l", "cm2m", "cm2s", "s{probe_stwin_depth(fmt)} ", "kq  ")
    for (v in range(5)) {
        if ((l_stamp_only && v != 0) || (v == 3 && !probe_stwin_has(fmt))) continue
        let ttile = v == 0 ? 256 : (v == 1 ? 128 : 32)
        if (cnt < ttile && v != 2) continue   //! a column wider than the region: the pick never takes it, and the m stamp's unclamped load would read past the plane; the s stamp takes a partial column (a short window's)
        let wtile = v == 4 ? 32 : 128
        let wgs = ((cnt + ttile - 1) / ttile) * ((d + wtile - 1) / wtile)
        let sc = one_region_sched(cnt, wgs)
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u)
        //! every arm alike: the two output planes alternate across the dispatches, each under a fresh hazard rail (the serial row keeps one of each)
        let sizes5 = fixed_array(dv.wq_bytes, dv.ws_bytes, sc.bytes, dv.xf_bytes, dv.y_bytes)
        let gbits5 = fixed_array(1u, 2u, 0u, 4u, 16u)
        let us = timed_chain() $(raw; var hzs) {
            if (v == 4) {
                let sizes6 = fixed_array(dv.wq_bytes, dv.ws_bytes, sc.bytes, dv.xq_bytes, dv.axs_bytes, dv.y_bytes)
                let gbits6 = fixed_array(1u, 2u, 0u, 4u, 8u, 16u)
                var sa = kq_batch_cls_set_for(fmt, false, fixed_array(dv.wqd, dv.wsd, sc.buf, dv.xqd, dv.axsd, dv.yd), sizes6, gbits6)
                var sb = kq_batch_cls_set_for(fmt, false, fixed_array(dv.wqd, dv.wsd, sc.buf, dv.xqd, dv.axsd, dv.yd_b), sizes6, gbits6)
                for (k in range(DISPATCHES)) {
                    var hz : VkHaz
                    kq_batch_cls_enc_for(fmt, false, raw, serial ? hzs : hz, (serial || k % 2 == 0) ? sa : sb, pc, int64(wgs))
                }
            } elif (v == 3) {
                var sa = probe_stwin_set(fmt, fixed_array(dv.wqd, dv.wsd, sc.buf, dv.xfd, dv.yd), sizes5, gbits5)
                var sb = probe_stwin_set(fmt, fixed_array(dv.wqd, dv.wsd, sc.buf, dv.xfd, dv.yd_b), sizes5, gbits5)
                for (k in range(DISPATCHES)) {
                    var hz : VkHaz
                    probe_stwin_enc(fmt, raw, serial ? hzs : hz, (serial || k % 2 == 0) ? sa : sb, pc, int64(wgs))
                }
            } else {
                var sa = cm2_cls_set(fmt, int64(ttile), fixed_array(dv.wqd, dv.wsd, sc.buf, dv.xfd, dv.yd), sizes5, gbits5)
                var sb = cm2_cls_set(fmt, int64(ttile), fixed_array(dv.wqd, dv.wsd, sc.buf, dv.xfd, dv.yd_b), sizes5, gbits5)
                for (k in range(DISPATCHES)) {
                    var hz : VkHaz
                    cm2_cls_enc(fmt, int64(ttile), raw, serial ? hzs : hz, (serial || k % 2 == 0) ? sa : sb, pc, int64(wgs))
                }
            }
        }
        let tf = flop / (us * 1000000.0lf)
        print("{name} {vnames[v]}: {us / 1000.0lf} ms/dispatch  {tf} TFLOP/s  timing-only{serial ? ", one dispatch at a time" : ""}\n")
    }
}

//! one dense role shape under the K-quant window's two forms: the cm2 l, m and s stamps on the decode arm the device runs, and the
//! staged form - the KHR tile over the format's own bytes - each whole, through `race_arms` (sixteen dispatches over two
//! alternating output planes) and `sweep_best_us` (the arms interleaved round by round, each arm's row its best round)
[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_kqst_shape(fmt : int; name : string; d, n, cnt : int) {
    let dv = cm2_shape_upload(fmt, d, n, cnt)
    let flop = 2.0lf * double(cnt) * double(d) * double(n)
    let vnames = fixed_array("cm2l ", "cm2m ", "cm2s ", "staged")
    var raws <- race_arms(4, n, d, cnt, fmt, dv.yd, dv.yd_b, $(v : int) : int {
        let tc = kqst_arm_cols(v)
        return cnt < tc ? 0 : ((cnt + tc - 1) / tc) * ((d + 127) / 128)
    }, $(v : int; scd : uint64; sc_bytes : int64; y : uint64) : VkDescriptorSet {
        let bufs = fixed_array(dv.wqd, dv.wsd, scd, dv.xfd, y)
        let sizes = fixed_array(dv.wq_bytes, dv.ws_bytes, sc_bytes, dv.xf_bytes, dv.y_bytes)
        let gbits = fixed_array(1u, 2u, 0u, 4u, 16u)
        return v == 3 ? khr_cls_set(fmt, bufs, sizes, gbits) : cm2_cls_set(fmt, int64(kqst_arm_cols(v)), bufs, sizes, gbits)
    }, @@kqst_arm_enc)
    var best <- sweep_best_us(raws)
    for (v in range(4)) {
        continue if (raws[v] == null)
        let tc = kqst_arm_cols(v)
        print("{name} {vnames[v]}: {best[v]} us/dispatch  {flop / (best[v] * 1000000.0lf)} TFLOP/s  wgs={((cnt + tc - 1) / tc) * ((d + 127) / 128)}  best of {ROUNDS}  timing-only\n")
    }
    delete best
}

//! a kqst arm's token column: the l, m and s stamps' 256, 128 and 32, the staged tile's 128
def private kqst_arm_cols(v : int) : int => v == 0 ? 256 : (v == 2 ? 32 : 128)

def private kqst_arm_enc(v, fmt : int; raw : VkCommandBuffer; var hz : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; wgs : int64) {
    if (v == 3) {
        khr_cls_enc(fmt, raw, hz, s, pc, wgs)
    } else {
        cm2_cls_enc(fmt, int64(kqst_arm_cols(v)), raw, hz, s, pc, wgs)
    }
}

var private g_ple_f32_rows = 0   //! the scalar f32 tile's row count for `ple_f32_arm_enc`: its push block carries the rows, the race's BatchArgs does not

//! one per-layer-embedding GEMM over a file's f32 rows under the window's two forms: the scalar f32 tile (`DnBaGemm`, f32 rows in
//! and out) and the staged KHR tile (`F32KhrBatch`, the f16 rows in), each over the same weight words, overlapped through
//! `race_arms`; then one dispatch at a time over one output and one hazard rail - the scalar tile, the staged tile whole and over
//! two to eight k chunks into the split-k reduce; every arm through `sweep_best_us`, its row its best round
[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_ple_f32_shape(name : string; d, n, cnt : int) {
    let w_bytes = int64(d * n) * 4l
    var inscope wh : array<uint>
    wh |> resize(d * n)
    for (i in range(d * n)) {
        wh[i] = float_bits_to_uint(float(hash_word(uint(i) + 71u) % 4001u) * 0.0000317 - 0.0634)
    }
    let wd = make_device_buf(w_bytes)
    let x32 = make_device_buf(int64(cnt * n) * 4l)
    let x16 = make_device_buf(int64(cnt * n) * 2l)
    let ya = make_device_buf(int64(cnt * d) * 4l)
    let yb = make_device_buf(int64(cnt * d) * 4l)
    upload_region_at(wd, 0l, unsafe(addr<uint8 const?>(wh[0])), w_bytes)
    let flop = 2.0lf * double(cnt) * double(d) * double(n)
    let wgs = ((cnt + 127) / 128) * ((d + 127) / 128)
    g_ple_f32_rows = cnt
    var raws <- race_arms(2, n, d, cnt, 0, ya, yb, $(v : int) : int {
        return v == 0 ? int(dn_ba_wgs(int64(cnt), int64(d / 2))) : wgs
    }, $(v : int; scd : uint64; sc_bytes : int64; y : uint64) : VkDescriptorSet {
        if (v == 0) {
            return set_dn_ba_cls(fixed_array(wd, x32, y), fixed_array(w_bytes, int64(cnt * n) * 4l, int64(cnt * d) * 4l), fixed_array(1u, 2u, 4u))
        }
        return set_f32_batch_khr_cls(fixed_array(wd, scd, x16, y), fixed_array(w_bytes, sc_bytes, int64(cnt * n) * 2l, int64(cnt * d) * 4l),
            fixed_array(1u, 0u, 2u, 4u))
    }, @@ple_f32_arm_enc)
    var over <- sweep_best_us(raws)
    print("{name} scalar f32: {over[0]} us/dispatch  {flop / (over[0] * 1000000.0lf)} TFLOP/s  best of {ROUNDS}  timing-only\n")
    print("{name} staged: {over[1]} us/dispatch  {flop / (over[1] * 1000000.0lf)} TFLOP/s  best of {ROUNDS}  timing-only\n")
    delete over
    ple_f32_latency_rows(name, wd, w_bytes, x32, x16, ya, d, n, cnt)
}

def private ple_f32_arm_enc(v, _fmt : int; raw : VkCommandBuffer; var hz : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; wgs : int64) {
    if (v == 0) {
        var pd = DnBaArgs(npos = uint(g_ple_f32_rows), dim = pc.n, nvh = pc.d / 2u, woff = 0u, xstride = pc.n, obase_b = 0u, obase_g = pc.d / 2u, ostride = pc.d)
        enc_dn_ba_cls(raw, hz, s, pd, wgs)
    } else {
        enc_f32_batch_khr_cls(raw, hz, s, pc, wgs)
    }
}

//! `run_ple_f32_shape`'s one-dispatch-at-a-time rows: each arm a command of DISPATCHES dispatches under one hazard rail into one
//! output, the arms interleaved through `sweep_best_us`
def private ple_f32_latency_rows(name : string; wd : uint64; w_bytes : int64; x32, x16, ya : uint64; d, n, cnt : int) {
    verify(ensure_splitk_reduce_cls(), "the split-k reduce's probe pipeline must engage")
    let splits = fixed_array(2, 3, 4, 5, 6, 8)
    let part_bytes = int64(8 * cnt * d) * 4l
    let yp = make_device_buf(part_bytes)
    let wgs = ((cnt + 127) / 128) * ((d + 127) / 128)
    var raws : array<VkCommandBuffer>
    var sd = set_dn_ba_cls(fixed_array(wd, x32, ya), fixed_array(w_bytes, int64(cnt * n) * 4l, int64(cnt * d) * 4l), fixed_array(1u, 2u, 4u))
    var pd = DnBaArgs(npos = uint(cnt), dim = uint(n), nvh = uint(d / 2), woff = 0u, xstride = uint(n), obase_b = 0u, obase_g = uint(d / 2), ostride = uint(d))
    raws |> push(chained_cmd() $(r; var hz) {
        enc_dn_ba_cls(r, hz, sd, pd, dn_ba_wgs(int64(cnt), int64(d / 2)))
    })
    for (nsplit in fixed_array(1, 2, 3, 4, 5, 6, 8)) {
        let ck = nsplit > 1 ? cm2_chunk(int64(n), int64(nsplit)) : 0l
        if (nsplit > 1 && ck == 0l) {
            var none : VkCommandBuffer
            raws |> push(none)
            continue
        }
        let swgs = wgs * nsplit
        let ssc = one_region_sched(cnt, swgs)
        let out = nsplit > 1 ? yp : ya
        var ks = set_f32_batch_khr_cls(fixed_array(wd, ssc.buf, x16, out),
            fixed_array(w_bytes, ssc.bytes, int64(cnt * n) * 2l, nsplit > 1 ? part_bytes : int64(cnt * d) * 4l), fixed_array(1u, 0u, 2u, 16u))
        var rs = set_splitk_reduce_cls(fixed_array(yp, ya), fixed_array(part_bytes, int64(cnt * d) * 4l), fixed_array(16u, 4u))
        var pks = BatchArgs(n = uint(n), d = uint(d), ksplit = uint(ck))
        raws |> push(chained_cmd() $(r; var hz) {
            enc_f32_batch_khr_cls(r, hz, ks, pks, int64(swgs))
            if (nsplit > 1) {
                splitk_reduce_enc(r, hz, rs, int64(cnt * d), int64(nsplit))
            }
        })
    }
    var best <- sweep_best_us(raws)
    print("{name} one at a time: scalar f32 {best[0]} us  best of {ROUNDS}  timing-only\n")
    print("{name} one at a time: staged whole {best[1]} us  best of {ROUNDS}  timing-only\n")
    for (nsplit, si in splits, count()) {
        continue if (raws[2 + si] == null)
        print("{name} one at a time: staged split{nsplit} (chunk {cm2_chunk(int64(n), int64(nsplit))}) + reduce {best[2 + si]} us  best of {ROUNDS}  timing-only\n")
    }
    delete best
}

//! a command of DISPATCHES copies of `body` under one hazard rail: each dispatch waits on the one before, the window's chain
def private chained_cmd(body : block<(r : VkCommandBuffer; var hz : VkHaz) : void>) : VkCommandBuffer {
    var raw = alloc_cmd()
    record_cmd(raw, false) $(r; var hz) {
        for (_k in range(DISPATCHES)) {
            invoke(body, r, hz)
        }
    }
    return raw
}

// ===== the decode head's small kernels in isolation (arg "dec") =====

[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_dec_small_kernels() {   // nolint:STYLE038 — one linear measurement sweep
    verify(ensure_router_gemv_cls() && ensure_dn_step_cls(), "dec probe pipelines must engage")
    for (shape in fixed_array(int2(64, 4096), int2(32, 1024), int2(64, 5120))) {   //! (rows, dim): the 9B's, the 0.8B's, the 27B's
        let ne = shape.x
        let dim = shape.y
        let w_bytes = int64(ne * dim) * 4l
        let x_bytes = int64(dim) * 4l
        let o_bytes = 4096l
        var inscope wh, xh : array<float>
        wh |> resize(ne * dim)
        xh |> resize(dim)
        for (i in range(length(wh))) {
            wh[i] = float(hash_word(uint(i) + 11u) % 1000u) / 25000.0 - 0.02
        }
        for (i in range(dim)) {
            xh[i] = float(hash_word(uint(i) + 5u) % 1000u) / 500.0 - 1.0
        }
        let wd = make_device_buf(w_bytes)
        let xd = make_device_buf(x_bytes)
        let od = make_device_buf(o_bytes)
        unsafe {
            upload_region_at(wd, 0l, addr<uint8 const?>(wh[0]), w_bytes)
            upload_region_at(xd, 0l, addr<uint8 const?>(xh[0]), x_bytes)
        }
        //! the decode's F32 [beta ; alpha] rows (`rd_encode_dn_head`, `dn_ba_f32`): the router GEMV's f32 stamp over both halves, split at the first
        var s = set_router_gemv_cls(fixed_array(wd, xd, od, xd), fixed_array(w_bytes, x_bytes, o_bytes, x_bytes), fixed_array(0u, 1u, 2u, 0u))
        var pc = GkRouterArgs(ne = uint(ne), dim = uint(dim), woff = 0u, obase = 16u, ne_split = uint(ne / 2), obase_split = uint(16 + ne), ncols = 1u)
        let us = timed_chain() $(raw; var hz) {
            for (_k in range(DISPATCHES)) {
                enc_router_gemv_cls(raw, hz, s, pc, int64(ne))
            }
        }
        print("dec ba gemv f32 {ne}x{dim}: {us} us/dispatch  timing-only\n")
        delete wh
        delete xh
    }
    for (geo in fixed_array(int4(32, 16, 128, 4), int4(16, 8, 128, 4))) {   //! (nvh, nkh, ds, dconv): the 9B's heads, the 0.8B's
        let nvh = geo.x
        let nkh = geo.y
        let ds = geo.z
        let dconv = geo.w
        let kd = nkh * ds
        let di = nvh * ds
        let cd = 2 * kd + di
        let sm_n = int(DND_SMALLS_BYTES / 4l)
        let nblk = di / 32
        var inscope projh <- row_fill(cd + di, 23, 0, 0.03, 1.0, 71)
        var inscope sth <- row_fill(nvh * ds * ds, 13, 0, 0.02, 0.5, 53)
        var inscope smh <- row_fill(sm_n, 17, 0, 0.02, 0.4, 43)
        for (i in range(nvh)) {
            smh[int(DN_SM_A) + i] = -0.4 - float(i) * 0.1
        }
        let proj_bytes = long_length(projh) * 4l
        let st_bytes = long_length(sth) * 4l
        let sm_bytes = int64(sm_n) * 4l
        let sc_bytes = int64(nblk) * 4l
        let q_bytes = int64(nblk) * 32l
        let of_bytes = int64(di) * 4l
        let projd = make_device_buf(proj_bytes)
        let std = make_device_buf(st_bytes)
        let smd = make_device_buf(sm_bytes)
        let scd = make_device_buf(sc_bytes)
        let qd = make_device_buf(q_bytes)
        let ofd = make_device_buf(of_bytes)
        var tokb = make_host_buf(TOK_META_BYTES, true)
        unsafe {
            upload_region_at(projd, 0l, addr<uint8 const?>(projh[0]), proj_bytes)
            upload_region_at(std, 0l, addr<uint8 const?>(sth[0]), st_bytes)
            upload_region_at(smd, 0l, addr<uint8 const?>(smh[0]), sm_bytes)
            var tm = reinterpret<TokMeta?>(tokb.mapped)
            tm.parity = 1u
            tm.dnslot = 0u
        }
        var s = set_dn_step_cls(fixed_array(projd, std, smd, scd, qd, tokb.buf, ofd),
            fixed_array(proj_bytes, st_bytes, sm_bytes, sc_bytes, q_bytes, TOK_META_BYTES, of_bytes),
            fixed_array(16u, 2u, 8u, 1u, 4u, 0u, 32u))
        for (oform in range(2)) {
            var pc = DnStepArgs(cd = uint(cd), kd = uint(kd), nkh = uint(nkh), ds = uint(ds), dconv = uint(dconv),
                beta_off = uint(DN_SM_BETA), g_off = uint(DN_SM_G), taps_off = uint(DN_SM_TAPS), wnorm_off = uint(DN_SM_WNORM),
                a_off = uint(DN_SM_A), dt_off = uint(DN_SM_DT), hist_off = uint(DN_SM_HIST), eps = 1e-6, qscale = 1.0 / sqrt(float(ds)),
                out_f32 = uint(oform))
            let us = timed_chain() $(raw; var hz) {
                for (_k in range(DISPATCHES)) {
                    enc_dn_step_cls(raw, hz, s, pc, int64(nvh))
                }
            }
            let oname = oform == 0 ? "q8 row" : "f32 row"
            print("dec step nvh {nvh} ds {ds} {oname}: {us} us/dispatch  timing-only\n")
        }
        delete projh
        delete sth
        delete smh
    }
}

// ===== the m stamp on planes the L2 cannot hold (arg "cold:<fmt>") =====
let private COLD_COPIES = 96   //! copies of a shape's planes, 67 MB and up at the shared expert's shapes: past a 64 MB L2, so every dispatch reads its planes from VRAM

[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_cold_shape(fmt : int; name : string; d, n, cnt : int) {
    var dvs <- [for (_c in range(COLD_COPIES)); cm2_shape_upload(fmt, d, n, cnt)]
    let flop = 2.0lf * double(cnt) * double(d) * double(n)
    let tiles = fixed_array(256, 128, 32)
    let tnames = fixed_array("cm2l", "cm2m", "cm2s")
    var scs : tuple<buf : uint64; bytes : int64>[3]
    var wgs : int[3]
    for (t in range(3)) {
        wgs[t] = ((cnt + tiles[t] - 1) / tiles[t]) * ((d + 127) / 128)
        scs[t] = one_region_sched(cnt, wgs[t])
    }
    let sch = one_region_sched(cnt, wgs[1], true)
    let deep = cm2_shape_upload(fmt, d, n, cnt, int(3_000_000_000l / arena_block_bytes(fmt).wq))
    let scd = one_region_sched(cnt, wgs[1], false, deep.wblk0)
    let wide = cm2_shape_upload(fmt, d, n, cnt, 0, 8192)
    verify(ensure_splitk_reduce_cls(), "the split-k reduce's probe pipeline must engage")
    let fl_bytes = 134_217_728l
    let fl1 = make_device_buf(fl_bytes)
    let fl2 = make_device_buf(fl_bytes)
    var sfl = set_splitk_reduce_cls(fixed_array(fl1, fl2), fixed_array(fl_bytes, fl_bytes), fixed_array(64u, 4u))
    var pfl = SkRedArgs(nelem = uint(fl_bytes / 4l), k = 1u)
    let fl_wgs = (fl_bytes / 4l + 1_023l) / 1_024l
    //! rows 0-5: the three stamps warm then cold; 6: the m stamp on the host schedule; 7: the stamps' turns; 8-9: the m
    //! stamp on the engine's forms; 10: the flush alone; 11: the flush then the m stamp on the warm planes
    let vnames = fixed_array("warm    ", "cold    ", "warm    ", "cold    ", "warm    ", "cold    ", "hostmeta", "turns   ", "deepslab", "wideplan", "flush   ", "flushed ")
    for (v in range(12)) {
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u)
        var wsum = 0
        let us = timed_chain(COLD_COPIES) $(raw; var hz) {
            for (c in range(COLD_COPIES)) {
                if (v >= 10) {
                    enc_splitk_reduce_cls(raw, hz, sfl, pfl, fl_wgs)
                }
                if (v == 10) continue
                let t = v < 6 ? v / 2 : (v == 7 ? c % 3 : 1)
                let cold = v == 7 || (v < 6 && v % 2 == 1)
                let dv = v == 8 ? deep : (v == 9 ? wide : dvs[cold ? c : 0])
                let m = v == 6 ? sch : (v == 8 ? scd : scs[t])
                var s = cm2_cls_set(fmt, int64(tiles[t]), fixed_array(dv.wqd, dv.wsd, m.buf, dv.xfd, dv.yd),
                    fixed_array(dv.wq_bytes, dv.ws_bytes, m.bytes, dv.xf_bytes, dv.y_bytes),
                    fixed_array(1u, 2u, 0u, 4u, 16u))
                cm2_cls_enc(fmt, int64(tiles[t]), raw, hz, s, pc, int64(wgs[t]))
                wsum += wgs[t]
            }
        }
        let tf = flop / (us * 1000000.0lf)
        let tn = v < 6 ? tnames[v / 2] : (v == 7 ? "l/m/s" : (v == 10 ? "none" : "cm2m"))
        print("{name} {tn} {vnames[v]}: {us / 1000.0lf} ms/dispatch  {tf} TFLOP/s  ({wsum / COLD_COPIES} workgroups)  timing-only\n")
    }
    delete dvs
}

// ===== a timestamp between two independent dispatches (arg "ts:<fmt>") =====
[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_ts_pair(fmt : int; d, n, cnt : int) {
    let dv = cm2_shape_upload(fmt, d, n, cnt)
    let yd2 = make_device_buf(dv.y_bytes)
    let wgs = ((cnt + 127) / 128) * ((d + 127) / 128)
    let sc = one_region_sched(cnt, wgs)
    ensure_pfq()
    verify(ensure_splitk_reduce_cls(), "the split-k reduce's probe pipeline must engage")
    var sr = set_splitk_reduce_cls(fixed_array(dv.yd, dv.yd), fixed_array(dv.y_bytes, dv.y_bytes), fixed_array(16u, 16u))
    var pcr = SkRedArgs(nelem = uint(cnt * d), k = 1u)
    let vnames = fixed_array("plain    ", "timestamp", "barrier  ", "reduce   ")
    for (v in range(4)) {
        let one_plane = v >= 2
        var sa = cm2_cls_set(fmt, 128l, fixed_array(dv.wqd, dv.wsd, sc.buf, dv.xfd, dv.yd),
            fixed_array(dv.wq_bytes, dv.ws_bytes, sc.bytes, dv.xf_bytes, dv.y_bytes),
            fixed_array(1u, 2u, 0u, 4u, 16u))
        var sb = cm2_cls_set(fmt, 128l, fixed_array(dv.wqd, dv.wsd, sc.buf, dv.xfd, one_plane ? dv.yd : yd2),
            fixed_array(dv.wq_bytes, dv.ws_bytes, sc.bytes, dv.xf_bytes, dv.y_bytes),
            fixed_array(1u, 2u, 0u, 4u, one_plane ? 16u : 32u))
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u)
        let us = timed_chain() $(raw; var hz) {
            g_pfq_on = v == 1
            g_pfq_n = 0u
            if (g_pfq_on) {
                cmd_reset_query_pool(vk_value_to_boost(raw), g_pfq_pool, 0u, PFQ_CAP)
            }
            for (_k in range(DISPATCHES)) {
                cm2_cls_enc(fmt, 128l, raw, hz, sa, pc, int64(wgs))
                pfq_ts(raw)
                if (v == 3) {
                    enc_splitk_reduce_cls(raw, hz, sr, pcr, int64(cnt * d + 1023) / 1_024l)
                }
                cm2_cls_enc(fmt, 128l, raw, hz, sb, pc, int64(wgs))
            }
            g_pfq_on = false
        }
        print("ts {vnames[v]}: {us / 1000.0lf} ms per pair of {wgs}-workgroup m stamps ({d} x {n} over {cnt} rows)  timing-only\n")
    }
}

// ===== the expert schedule (args "moe:<fmt>", "moesk:<fmt>") =====
let private MOE_NE = 128
let private S_ROWS = int(SCHED_S_ROWS)   //! the engine's s column: rows per expert region on the uniform profile
let private M_ROWS = int(SCHED_M_ROWS)   //! the engine's m column
let private READ_SLACK = int(TILE_READ_SLACK)

//! a schedule form over the buckets: the whole buckets at the s column, or the ladder's m and s halves
enum private MoeSchedForm {
    whole
    ladder_m
    ladder_s
}

//! the bucket rows per expert: the s column's count each, or the 30B window's profile
def private moe_bucket_counts(skew : bool) : array<int> {
    var cnt : array<int>
    cnt |> resize(MOE_NE)
    if (!skew) {
        for (c in cnt) {
            c = S_ROWS
        }
        return <- cnt
    }
    for (e in range(MOE_NE)) {
        cnt[e] = e < 9 ? 250 : (e < 17 ? 96 : (e < 21 ? 48 : (e < 69 ? 18 : 0)))
    }
    var placed = 0
    for (c in cnt) {
        placed += c
    }
    cnt[0] += MOE_NE * S_ROWS - placed   //! the rows left onto the biggest bucket
    return <- cnt
}

//! a 512-expert carrier layer's bucket rows over `nk / k` rows: the routed-pick trace's skew (Qwen3.8-Flash-Next, a 3175-row prompt, the median layer: 479 of 512 experts touched, the decile row counts below), interpolated over the rank and scaled to sum to `nk`
def private moefn_bucket_counts(ne, nk : int) : array<int> {
    let deciles = fixed_array(643.0, 148.0, 102.0, 73.0, 50.0, 38.0, 24.0, 16.0, 9.0, 4.0, 1.0)
    let touched = ne * 479 / 512
    var raw : array<float>
    raw |> resize(ne)
    var sum = 0.0
    for (e in range(ne)) {
        if (e < touched) {
            let r = float(e) * 10.0 / float(touched - 1)
            let i = min(int(r), 9)
            raw[e] = deciles[i] + (r - float(i)) * (deciles[i + 1] - deciles[i])
            sum += raw[e]
        }
    }
    var cnt : array<int>
    cnt |> resize(ne)
    var placed = 0
    for (e in range(ne)) {
        cnt[e] = e < touched ? max(int(raw[e] * float(nk) / sum), 1) : 0
        placed += cnt[e]
    }
    cnt[0] += nk - placed
    return <- cnt
}

//! the device schedule's words for one form: a record per bucket piece [block base, row base, rows,
//! first wg], the per-wg map after the records, SCHED_NONE from the live workgroups to `bound`
def private moe_sched_words(cnt : array<int>; plane_blk, wtiles, tc, bound : int; form : MoeSchedForm; var live : int&) : array<uint> {
    let ne = length(cnt)
    let map_off = ne * 4
    var sched : array<uint>
    sched |> resize(map_off + bound)
    var ri = 0
    var wg = 0
    var row0 = 0
    for (e in range(ne)) {
        let mrows = int(sched_ladder_m_rows(uint(cnt[e])))
        let rows = form == MoeSchedForm.whole ? cnt[e] : (form == MoeSchedForm.ladder_m ? mrows : cnt[e] - mrows)
        let r0 = row0 + (form == MoeSchedForm.ladder_s ? mrows : 0)
        row0 += cnt[e]
        continue if (rows == 0)
        let tiles = ((rows + tc - 1) / tc) * wtiles
        sched[ri * 4] = uint(e * plane_blk)
        sched[ri * 4 + 1] = uint(r0)
        sched[ri * 4 + 2] = uint(rows)
        sched[ri * 4 + 3] = uint(wg)
        for (g in range(tiles)) {
            sched[map_off + wg + g] = uint(ri)
        }
        wg += tiles
        ri++
    }
    verify(wg <= bound, "the schedule's live workgroups pass the dispatch bound")
    for (g in range(wg, bound)) {
        sched[map_off + g] = SCHED_NONE
    }
    live = wg
    return <- sched
}

//! the 35B window's bucket rows over its 256 experts (512 tokens, top-8), after its last routed layer's census: 101 experts
//! touched - thirteen past 128 rows, three past 64, six past 32, seventy-nine short pieces
def private moe35_bucket_counts : array<int> {
    var cnt : array<int>
    cnt |> resize(256)
    for (e in range(256)) {
        cnt[e] = e < 13 ? 150 : (e < 16 ? 90 : (e < 22 ? 45 : (e < 101 ? 16 : 0)))
    }
    var placed = 0
    for (c in cnt) {
        placed += c
    }
    cnt[0] += 4096 - placed   // the rows left onto the biggest bucket
    return <- cnt
}

//! one subgroup's product of A[r] = (r + 1, 1, 0 ..) by B[c] = (17, c, 0 ..): element (r, c) reads 17 (r + 1) + c, and
//! every lane writes its eight elements in its own order
[vk_dispatch(name = "mmq_layout_probe", grid = "wgs", params = "wgs : int64")]
class MmqLayoutProbe {
    @ssbo @binding = 0 elems : array<uint>   //! [lane][e]
    @push_constant pa : MmqInvArgs
    @workgroup la : uint[128]   //! 16 rows x 8 words
    @workgroup lb : uint[128]   //! 16 columns x 8 words

    [spirv_kernel(local_size_x = 32, name = "mmq_layout_probe_spv")]
    def run {
        let tid = gl_LocalInvocationID.x
        if (tid < 16u) {
            la[tid * 8u] = (tid + 1u) | (1u << 8u)
            lb[tid * 8u] = 17u | (tid << 8u)
            for [unroll_full] (i in range(7)) {
                la[tid * 8u + 1u + uint(i)] = 0u
                lb[tid * 8u + 1u + uint(i)] = 0u
            }
        }
        barrier()
        var a : coopmatA_s8_16x32
        var b : coopmatB_s8_32x16
        coopmatLoad(a, la, 0, 8, 0)
        coopmatLoad(b, lb, 0, 8, 1)
        var p : coopmatAcc_s32_16x16
        p = coopmatMulAdd(a, b, p)   // nolint:STYLE011 — MulAdd seeds from its own zero-init tile
        for [unroll_full] (e in range(8)) {
            elems[gl_SubgroupInvocationID * 8u + uint(e)] = uint(coopmatElem(p, uint(e))) + pa.nk
        }
        barrier()
        if (tid < 16u) {   // the depth and sign check: every A byte -1, B's column bytes 1 .. 32
            for [unroll_full] (i in range(8)) {
                la[tid * 8u + uint(i)] = 0xFFFFFFFFu
                lb[tid * 8u + uint(i)] = 0x04030201u + uint(i) * 0x04040404u
            }
        }
        barrier()
        var a2 : coopmatA_s8_16x32
        var b2 : coopmatB_s8_32x16
        coopmatLoad(a2, la, 0, 8, 0)
        coopmatLoad(b2, lb, 0, 8, 1)
        var p2 : coopmatAcc_s32_16x16
        p2 = coopmatMulAdd(a2, b2, p2)   // nolint:STYLE011 — MulAdd seeds from its own zero-init tile
        elems[256u + gl_SubgroupInvocationID] = uint(coopmatElem(p2, 0u))
        var a3l, a3h : coopmatA_s8_16x16
        var b3l, b3h : coopmatB_s8_16x16
        coopmatLoad(a3l, la, 0, 8, 0)
        coopmatLoad(a3h, la, 4, 8, 0)
        coopmatLoad(b3l, lb, 0, 8, 1)
        coopmatLoad(b3h, lb, 4, 8, 1)
        var p3 : coopmatAcc_s32_16x16
        p3 = coopmatMulAdd(a3l, b3l, p3)   // nolint:STYLE011 — MulAdd seeds from its own zero-init tile
        p3 = coopmatMulAdd(a3h, b3h, p3)
        elems[288u + gl_SubgroupInvocationID] = uint(coopmatElem(p3, 0u))
    }
}

//! the device's layout of a 16 x 16 s32 product over a subgroup's 32 lanes: each lane's eight (row, column)
def private run_mmq_layout {
    verify(ensure_mmq_layout_probe(), "the layout probe's pipeline must engage")
    let bytes = 1280l
    let dev = make_device_buf(bytes)
    var set = set_mmq_layout_probe(fixed_array(dev), fixed_array(bytes), fixed_array(1u))
    var pc = MmqInvArgs(nk = 0u, k = 0u)
    var raw = alloc_cmd()
    record_cmd(raw, false) $(r; var hz) {
        enc_mmq_layout_probe(r, hz, set, pc, 1l)
    }
    submit_wait(raw)
    var words <- readback_floats(dev, bytes)   // the words read back as floats: their bits are the elements
    for (lane in range(32)) {
        print("lane {lane}:")
        for (e in range(8)) {
            let v = int(float_bits_to_uint(words[lane * 8 + e]))
            print(" ({v / 17 - 1},{v % 17})")
        }
        print("\n")
    }
    print("depth and sign: element 0 of lanes 0, 5, 31 reads {int(float_bits_to_uint(words[256]))} {int(float_bits_to_uint(words[261]))} {int(float_bits_to_uint(words[287]))} (-528 = the whole depth of 32, signed)\n")
    print("two depth-16 products: element 0 of lanes 0, 5, 31 reads {int(float_bits_to_uint(words[288]))} {int(float_bits_to_uint(words[293]))} {int(float_bits_to_uint(words[319]))} (-528)\n")
    delete words
}

//! a 512-lane workgroup's lanes: subgroup id | lane in the subgroup << 8 | subgroup size << 16
[vk_dispatch(name = "mmq_sg_probe", grid = "wgs", params = "wgs : int64")]
class MmqSgProbe {
    @ssbo @binding = 0 lanes : array<uint>
    @push_constant pa : MmqInvArgs

    [spirv_kernel(local_size_x = 512, name = "mmq_sg_probe_spv")]
    def run {
        lanes[gl_LocalInvocationID.x] = gl_SubgroupID | (gl_SubgroupInvocationID << 8u) | (gl_SubgroupSize << 16u) | pa.nk
    }
}

def private run_mmq_sg {
    verify(ensure_mmq_sg_probe(), "the subgroup probe's pipeline must engage")
    let bytes = 2048l
    let dev = make_device_buf(bytes)
    var set = set_mmq_sg_probe(fixed_array(dev), fixed_array(bytes), fixed_array(1u))
    var pc = MmqInvArgs(nk = 0u, k = 0u)
    var raw = alloc_cmd()
    record_cmd(raw, false) $(r; var hz) {
        enc_mmq_sg_probe(r, hz, set, pc, 1l)
    }
    submit_wait(raw)
    var words <- readback_floats(dev, bytes)
    for (t in fixed_array(0, 1, 31, 32, 33, 63, 64, 127, 128, 255, 256, 511)) {
        let v = float_bits_to_uint(words[t])
        print("tid {t}: subgroup {int(v & 255u)} lane {int((v >> 8u) & 255u)} size {int(v >> 16u)}\n")
    }
    delete words
}

//! the feed's block (row 1, block 1) against the host's quantization of the same 32 values: the quants off, the scale and
//! the scale times the quants' sum beside the host's
def private moeq_feed_check(name : string; xqd, xsd : uint64; xq_bytes, xs_bytes : int64; n : int) {
    return if (g_moeq_rot)   // the rotated KHR arm runs no feed
    var fq <- readback_floats(xqd, xq_bytes)
    var fs <- readback_floats(xsd, xs_bytes)
    let nbq = n / 32
    var amax = 0.0lf
    for (k in range(32)) {
        amax = max(amax, 0.0625lf * (1.0lf + double(((n + 32 + k) * 3 + 5) % 64) / 1024.0lf))
    }
    var off = 0
    var hsum = 0
    for (k in range(32)) {
        let w = float_bits_to_uint(fq[((nbq + 1) * 32 + k) / 4])
        let qd = int((w >> uint((k % 4) * 8)) & 255u)
        let xv = 0.0625lf * (1.0lf + double(((n + 32 + k) * 3 + 5) % 64) / 1024.0lf)
        let qh = int(floor(xv * 127.0lf / amax + 0.5lf))
        hsum += qh
        off += qd == qh ? 0 : 1
    }
    print("{name} feed block (1,1): {off} of 32 quants off the host's; scale {fs[(nbq + 1) * 2]} (host {amax / 127.0lf}), scale x sum {fs[(nbq + 1) * 2 + 1]} (host {amax / 127.0lf * double(hsum)})\n")
    delete fq
    delete fs
}

//! a Q8_0 plane's host sum for four outputs - weight row `mr` against row `tc` of the first region - beside both arms'
def private moeq_host_ref(name : string; wqh, wsuh, tokh : array<uint>; y_f, y_i : array<float>; d, n, nk : int) {
    let nb = n / 32
    for (smp in fixed_array((tc = 0, mr = 0), (tc = 1, mr = 17), (tc = 37, mr = 130), (tc = min(nk, 500) - 1, mr = d - 1))) {
        var acc = 0.0lf
        for (k in range(n)) {
            let blk = smp.mr * nb + k / 32
            let wb = int((wqh[blk * 8 + (k % 32) / 4] >> uint(((k % 32) % 4) * 8)) & 255u)
            let wv = double(wb >= 128 ? wb - 256 : wb)
            let sw = wsuh[blk / 2]
            let sh = (blk & 1) == 0 ? sw & 0xFFFFu : sw >> 16u
            let dsc = 0.0625lf * (1.0lf + double(int(sh) - 0x2c00) / 1024.0lf)
            let xi = int(tokh[smp.tc]) * n + k
            let xv = 0.0625lf * (1.0lf + double((xi * 3 + 5) % 64) / 1024.0lf)
            acc += wv * dsc * xv
        }
        print("{name} host ref y[{smp.tc}][{smp.mr}] = {acc}   khr f16 {y_f[smp.tc * d + smp.mr]}   int8 {y_i[smp.tc * d + smp.mr]}\n")
    }
}

//! the q10 int8 tiles' race alternate (`moeq10`): `Q10MmqT` with the sign word staged as 0/1 lanes under 2d and -d over the
//! activation sum (the min term), the 128-row tile and the 32-row one
[vk_dispatch(name = "probe_q10_mmq01_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class ProbeQ10Mmq01 : Q10MmqT {
    override MIN = true
    override BITS01 = true

    [spirv_kernel(local_size_x = 512, name = "probe_q10_mmq01_cls_spv")]
    def run {
        mmq_body()
    }
}

[vk_dispatch(name = "probe_q10_mmqs01_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class ProbeQ10Mmqs01 : Q10MmqT {
    override TOKS = 32u
    override LANES = 128u
    override MIN = true
    override BITS01 = true

    [spirv_kernel(local_size_x = 128, name = "probe_q10_mmqs01_cls_spv")]
    def run {
        mmq_body()
    }
}

var private g_moeq_alt01 = false   //! `run_moeq_shape`'s int8 arms dispatch the q10 0/1-lane alternate in place of the shipped tile
var private g_moeq_quick = false   //! `run_moeq_shape` times its second arm alone, once, and prints its outputs' sum and hash in place of the compare
var private g_moeq_rot = false     //! `run_moeq_shape`'s second arms dispatch the format's KHR tile with its K walk rotated (`moeq_rot_enc`) in place of the int8 tile

//! the rotated KHR window tile of `fmt` built; false where the format has none
def private moeq_rot_ensure(fmt : int) : bool {
    return ensure_kq_batch_k2_khr_rot_cls() if (fmt == int(KqFmt.k2))
    return ensure_kq_batch_tq2_khr_rot_cls() if (fmt == int(KqFmt.tq2))
    return ensure_kq_batch_iq2s_khr_rot_cls() if (fmt == int(KqFmt.iq2s))
    return ensure_kq_batch_iq3s_khr_rot_cls() if (fmt == int(KqFmt.iq3s))
    return ensure_kq_batch_iq3xxs_khr_rot_cls() if (fmt == int(KqFmt.iq3xxs))
    return ensure_kq_batch_iq3s4_khr_rot_cls() if (fmt == int(KqFmt.iq3s4))
    return ensure_kq_batch_iq4xs_khr_rot_cls() if (fmt == int(KqFmt.iq4xs))
    return ensure_iq4nl32_batch_khr_rot_cls() if (fmt == int(KqFmt.iq4nl32))
    return ensure_q20_batch_khr_rot_cls() if (fmt == int(KqFmt.q20))
    return ensure_kq_batch_k4_khr_rot_cls() if (fmt == int(KqFmt.k4))
    return ensure_kq_batch_k5_khr_rot_cls() if (fmt == int(KqFmt.k5))
    return ensure_kq_batch_k6_khr_rot_cls() if (fmt == int(KqFmt.k6))
    return ensure_q8_batch_khr_rot_cls() if (fmt == int(KqFmt.q8))
    return fmt == int(KqFmt.tq1) && ensure_kq_batch_tq1_khr_rot_cls()
}

def private moeq_rot_set(fmt : int; bufs : uint64 const[5]; sizes : int64 const[5]; bits : uint const[5]) : VkDescriptorSet {
    return set_kq_batch_k2_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.k2))
    return set_kq_batch_tq2_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.tq2))
    return set_kq_batch_iq2s_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.iq2s))
    return set_kq_batch_iq3s_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.iq3s))
    return set_kq_batch_iq3xxs_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.iq3xxs))
    return set_kq_batch_iq3s4_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.iq3s4))
    return set_kq_batch_iq4xs_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.iq4xs))
    return set_iq4nl32_batch_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.iq4nl32))
    return set_q20_batch_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.q20))
    return set_kq_batch_k4_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.k4))
    return set_kq_batch_k5_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.k5))
    return set_kq_batch_k6_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.k6))
    return set_q8_batch_khr_rot_cls(bufs, sizes, bits) if (fmt == int(KqFmt.q8))
    return set_kq_batch_tq1_khr_rot_cls(bufs, sizes, bits)
}

def private moeq_rot_enc(fmt : int; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; groups : int64) {
    if (fmt == int(KqFmt.k2)) {
        enc_kq_batch_k2_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.tq2)) {
        enc_kq_batch_tq2_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.iq2s)) {
        enc_kq_batch_iq2s_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.iq3s)) {
        enc_kq_batch_iq3s_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.iq3xxs)) {
        enc_kq_batch_iq3xxs_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.iq3s4)) {
        enc_kq_batch_iq3s4_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.iq4xs)) {
        enc_kq_batch_iq4xs_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.iq4nl32)) {
        enc_iq4nl32_batch_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.q20)) {
        enc_q20_batch_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.k4)) {
        enc_kq_batch_k4_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.k5)) {
        enc_kq_batch_k5_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.k6)) {
        enc_kq_batch_k6_khr_rot_cls(raw, h, s, pc, groups)
    } elif (fmt == int(KqFmt.q8)) {
        enc_q8_batch_khr_rot_cls(raw, h, s, pc, groups)
    } else {
        enc_kq_batch_tq1_khr_rot_cls(raw, h, s, pc, groups)
    }
}

def private moeq_mmq_set(fmt : int; short : bool; bufs : uint64 const[7]; sizes : int64 const[7]; bits : uint const[7]) : VkDescriptorSet {
    if (g_moeq_alt01) {
        return short ? set_probe_q10_mmqs01_cls(bufs, sizes, bits) : set_probe_q10_mmq01_cls(bufs, sizes, bits)
    }
    return mmq_cls_set(fmt, short, bufs, sizes, bits)
}

def private moeq_mmq_enc(fmt : int; short : bool; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; groups : int64) {
    if (g_moeq_rot) {
        moeq_rot_enc(fmt, raw, h, s, pc, groups)
    } elif (!g_moeq_alt01) {
        mmq_cls_enc(fmt, short, raw, h, s, pc, groups)
    } elif (short) {
        enc_probe_q10_mmqs01_cls(raw, h, s, pc, groups)
    } else {
        enc_probe_q10_mmq01_cls(raw, h, s, pc, groups)
    }
}

def private moeq_arm2_name : string => g_moeq_rot ? "khr rot" : "int8 mmq"

//! the int8 arms' feed timed on its own row: `frows` rows of `n` quantized off the window's f32 rows (`np` > 0, through the row map)
//! or off the f16 rows; `bufs` and `sizes` the f32 rows, the f16 rows, the int8 rows and their scales
def private moeq_feed_row(name : string; n, np, frows : int; bufs : uint64 const[4]; sizes : int64 const[4]) {
    var pcf = MmqFeedArgs(n = uint(n), rows = uint(frows))
    let feed_wgs = int64((frows * (n / 32) + 255) / 256)
    var feed_us = 0.0lf
    if (np > 0) {
        var feed = set_mmq_feed_cls(fixed_array(bufs[0], bufs[2], bufs[3]), fixed_array(sizes[0], sizes[2], sizes[3]), fixed_array(1u, 2u, 4u))
        feed_us = timed_chain(1) $(rawf; var hzf) {
            enc_mmq_feed_cls(rawf, hzf, feed, pcf, feed_wgs)
        }
    } else {
        var feed16 = set_mmq_feed16_cls(fixed_array(bufs[1], bufs[2], bufs[3]), fixed_array(sizes[1], sizes[2], sizes[3]), fixed_array(1u, 2u, 4u))
        feed_us = timed_chain(1) $(rawf; var hzf) {
            enc_mmq_feed16_cls(rawf, hzf, feed16, pcf, feed_wgs)
        }
    }
    print("{name} feed: {frows} rows of {n} to int8  {feed_us / 1000.0lf} ms  timing-only\n")
}

//! A ladder schedule's pieces of format `fmt` - `cnt` the rows a region, each region its own `d` x `n` plane - on the
//! served KHR f16 tiles and on the int8 tiles, the two outputs compared (the int8 arm's rows carry the feed's
//! quantization). `np` > 0: the regions' rows are gathered rows of an `np`-row window, the f16 arm reading the gathered
//! copy and the int8 arm the window's rows through the row map (an expert's gate and up); `np` 0: the rows are the
//! regions' own, quantized off the f16 rows (an expert's down, a dense site). The feed is timed apart.
[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_moeq_shape(fmt : int; name : string; d, n, np : int; cnt : array<int>) {   // nolint:STYLE037,STYLE038 — one linear measurement sweep
    let ne = length(cnt)
    let unit = kq_sb(fmt) ? 256 : 32
    let plane_blk = d * (n / unit)
    let totblk = ne * plane_blk
    let bb = arena_block_bytes(fmt)
    let wq_words = int(bb.wq / 4l)
    var nk = 0
    for (c in cnt) {
        nk += c
    }
    let xrows = nk + READ_SLACK
    let frows = np > 0 ? np : nk   // the feed's rows
    var wqh, wsuh, xfh, tokh : array<uint>
    var xwh : array<float>
    wqh |> reserve(totblk * wq_words)
    wqh |> resize(totblk * wq_words)
    for (i in range(totblk * wq_words)) {
        wqh[i] = hash_word(uint(i) + 29u)
    }
    if (bb.ws < 4l) {
        wsuh |> reserve(totblk / 2 + 1)
        wsuh |> resize(totblk / 2 + 1)
        for (i in range(totblk / 2 + 1)) {
            wsuh[i] = cool_f16_pair(uint(i) + 7u)
        }
    } else {
        let ws_words = int(bb.ws / 4l)
        wsuh |> reserve(totblk * ws_words)
        wsuh |> resize(totblk * ws_words)
        for (sb in range(totblk)) {
            for (wi in range(ws_words)) {
                wsuh[sb * ws_words + wi] = scale_row_word(fmt, sb, wi, ws_words)
            }
        }
    }
    tokh |> resize(nk)
    for (b in range(nk)) {
        tokh[b] = uint(np > 0 ? (b * 7 + 3) % np : b)
    }
    xfh |> reserve(xrows * n / 2)
    xfh |> resize(xrows * n / 2)
    for (b in range(nk)) {   // the half 0x2c00 + m: 2^-4 x (1 + m / 1024), exact as f32
        let src = int(tokh[b]) * n
        for (j in range(n / 2)) {
            let h0 = 0x2c00u + uint(((src + j * 2) * 3 + 5) % 64)
            let h1 = 0x2c00u + uint(((src + j * 2 + 1) * 3 + 5) % 64)
            xfh[b * (n / 2) + j] = h0 | (h1 << 16u)
        }
    }
    if (np > 0) {
        xwh |> reserve(np * n)
        xwh |> resize(np * n)
        for (i in range(np * n)) {
            xwh[i] = 0.0625 * (1.0 + float((i * 3 + 5) % 64) / 1024.0)
        }
    }
    let wtiles = (d + 127) / 128
    let map_off = ne * 4
    let bound_m = (nk / M_ROWS + ne) * wtiles
    let bound_s = ne * wtiles
    var live_m = 0
    var live_s = 0
    var words_m <- moe_sched_words(cnt, plane_blk, wtiles, M_ROWS, bound_m, MoeSchedForm.ladder_m, live_m)
    var words_s <- moe_sched_words(cnt, plane_blk, wtiles, S_ROWS, bound_s, MoeSchedForm.ladder_s, live_s)
    let wq_bytes = int64(totblk) * bb.wq
    let ws_bytes = long_length(wsuh) * 4l
    let xf_bytes = int64(xrows * n) * 2l
    let xw_bytes = int64(max(np, 1)) * int64(n) * 4l
    let xq_bytes = int64(frows * n)
    let xs_bytes = int64(frows * (n / 32)) * 8l
    let tok_bytes = int64(nk) * 4l
    let m_bytes = long_length(words_m) * 4l
    let s_bytes = long_length(words_s) * 4l
    let y_bytes = int64(nk * d) * 4l
    let wqd = make_device_buf(wq_bytes)
    let wsd = make_device_buf(ws_bytes)
    let xfd = make_device_buf(xf_bytes)
    let xwd = make_device_buf(xw_bytes)
    let xqd = make_device_buf(xq_bytes)
    let xsd = make_device_buf(xs_bytes)
    let tokd = make_device_buf(tok_bytes)
    let md = make_device_buf(m_bytes)
    let sd = make_device_buf(s_bytes)
    let yf_a = make_device_buf(y_bytes)
    let yf_b = make_device_buf(y_bytes)
    let yi_a = make_device_buf(y_bytes)
    let yi_b = make_device_buf(y_bytes)
    let flop = 2.0lf * double(nk) * double(d) * double(n)
    unsafe {
        upload_region_at(wqd, 0l, addr<uint8 const?>(wqh[0]), wq_bytes)
        upload_region_at(wsd, 0l, addr<uint8 const?>(wsuh[0]), ws_bytes)
        upload_region_at(xfd, 0l, addr<uint8 const?>(xfh[0]), xf_bytes)
        if (np > 0) {
            upload_region_at(xwd, 0l, addr<uint8 const?>(xwh[0]), xw_bytes)
        }
        upload_region_at(tokd, 0l, addr<uint8 const?>(tokh[0]), tok_bytes)
        upload_region_at(md, 0l, addr<uint8 const?>(words_m[0]), m_bytes)
        upload_region_at(sd, 0l, addr<uint8 const?>(words_s[0]), s_bytes)
    }
    var pc = BatchArgs(n = uint(n), d = uint(d), map_off = uint(map_off))
    let gbits = fixed_array(1u, 2u, 0u, 4u, 16u)
    var fm_a = cm2_cls_set(fmt, CM2_TC_E, fixed_array(wqd, wsd, md, xfd, yf_a), fixed_array(wq_bytes, ws_bytes, m_bytes, xf_bytes, y_bytes), gbits)
    var fm_b = cm2_cls_set(fmt, CM2_TC_E, fixed_array(wqd, wsd, md, xfd, yf_b), fixed_array(wq_bytes, ws_bytes, m_bytes, xf_bytes, y_bytes), gbits)
    var fs_a = cm2_cls_set(fmt, 32l, fixed_array(wqd, wsd, sd, xfd, yf_a), fixed_array(wq_bytes, ws_bytes, s_bytes, xf_bytes, y_bytes), gbits)
    var fs_b = cm2_cls_set(fmt, 32l, fixed_array(wqd, wsd, sd, xfd, yf_b), fixed_array(wq_bytes, ws_bytes, s_bytes, xf_bytes, y_bytes), gbits)
    let ibits = fixed_array(1u, 2u, 0u, 4u, 8u, 16u, 32u)
    var im_a, im_b, is_a, is_b : VkDescriptorSet
    if (g_moeq_rot) {   // the rotated KHR tile reads the f16 rows the served tile reads
        im_a = moeq_rot_set(fmt, fixed_array(wqd, wsd, md, xfd, yi_a), fixed_array(wq_bytes, ws_bytes, m_bytes, xf_bytes, y_bytes), gbits)
        im_b = moeq_rot_set(fmt, fixed_array(wqd, wsd, md, xfd, yi_b), fixed_array(wq_bytes, ws_bytes, m_bytes, xf_bytes, y_bytes), gbits)
        is_a = moeq_rot_set(fmt, fixed_array(wqd, wsd, sd, xfd, yi_a), fixed_array(wq_bytes, ws_bytes, s_bytes, xf_bytes, y_bytes), gbits)
        is_b = moeq_rot_set(fmt, fixed_array(wqd, wsd, sd, xfd, yi_b), fixed_array(wq_bytes, ws_bytes, s_bytes, xf_bytes, y_bytes), gbits)
    } else {
        im_a = moeq_mmq_set(fmt, false, fixed_array(wqd, wsd, md, xqd, xsd, yi_a, tokd), fixed_array(wq_bytes, ws_bytes, m_bytes, xq_bytes, xs_bytes, y_bytes, tok_bytes), ibits)
        im_b = moeq_mmq_set(fmt, false, fixed_array(wqd, wsd, md, xqd, xsd, yi_b, tokd), fixed_array(wq_bytes, ws_bytes, m_bytes, xq_bytes, xs_bytes, y_bytes, tok_bytes), ibits)
        is_a = moeq_mmq_set(fmt, true, fixed_array(wqd, wsd, sd, xqd, xsd, yi_a, tokd), fixed_array(wq_bytes, ws_bytes, s_bytes, xq_bytes, xs_bytes, y_bytes, tok_bytes), ibits)
        is_b = moeq_mmq_set(fmt, true, fixed_array(wqd, wsd, sd, xqd, xsd, yi_b, tokd), fixed_array(wq_bytes, ws_bytes, s_bytes, xq_bytes, xs_bytes, y_bytes, tok_bytes), ibits)
        moeq_feed_row(name, n, np, frows, fixed_array(xwd, xfd, xqd, xsd), fixed_array(xw_bytes, xf_bytes, xq_bytes, xs_bytes))
    }
    let arm2 = moeq_arm2_name()
    if (g_moeq_quick) {
        let us_q = timed_chain() $(raw2; var _h) {
            for (k in range(DISPATCHES)) {
                var hz_m, hz_s : VkHaz
                moeq_mmq_enc(fmt, false, raw2, hz_m, k % 2 == 0 ? im_a : im_b, pc, int64(bound_m))
                if (live_s > 0) {
                    moeq_mmq_enc(fmt, true, raw2, hz_s, k % 2 == 0 ? is_a : is_b, pc, int64(bound_s))
                }
            }
        }
        var y_q <- readback_floats(yi_b, y_bytes)
        var sum = 0.0lf
        var hash = 0u
        for (v in y_q) {
            sum += double(abs(v))
            hash = hash * 16777619u ^ float_bits_to_uint(v)
        }
        print("{name} quick: {arm2} {us_q / 1000.0lf} ms ({flop / (us_q * 1000000.0lf)} TFLOP/s)   sum {sum} hash {hash}\n")
        return
    }
    for (rep in range(2)) {
        let us_f = timed_chain() $(raw; var _h) {
            for (k in range(DISPATCHES)) {
                var hz_m, hz_s : VkHaz
                cm2_cls_enc(fmt, CM2_TC_E, raw, hz_m, k % 2 == 0 ? fm_a : fm_b, pc, int64(bound_m))
                if (live_s > 0) {
                    cm2_cls_enc(fmt, 32l, raw, hz_s, k % 2 == 0 ? fs_a : fs_b, pc, int64(bound_s))
                }
            }
        }
        let us_i = timed_chain() $(raw2; var _h) {
            for (k in range(DISPATCHES)) {
                var hz_m, hz_s : VkHaz
                moeq_mmq_enc(fmt, false, raw2, hz_m, k % 2 == 0 ? im_a : im_b, pc, int64(bound_m))
                if (live_s > 0) {
                    moeq_mmq_enc(fmt, true, raw2, hz_s, k % 2 == 0 ? is_a : is_b, pc, int64(bound_s))
                }
            }
        }
        print("{name} rep {rep}: khr f16 {us_f / 1000.0lf} ms ({flop / (us_f * 1000000.0lf)} TFLOP/s)   {arm2} {us_i / 1000.0lf} ms ({flop / (us_i * 1000000.0lf)} TFLOP/s)   wgs {bound_m}+{bound_s} ({live_m}+{live_s} live)\n")
    }
    if (live_s > 0) {   // the two columns apart, each arm's
        let fm = timed_chain() $(raw; var _h) {
            for (k in range(DISPATCHES)) {
                var hz : VkHaz
                cm2_cls_enc(fmt, CM2_TC_E, raw, hz, k % 2 == 0 ? fm_a : fm_b, pc, int64(bound_m))
            }
        }
        let fs = timed_chain() $(raw; var _h) {
            for (k in range(DISPATCHES)) {
                var hz : VkHaz
                cm2_cls_enc(fmt, 32l, raw, hz, k % 2 == 0 ? fs_a : fs_b, pc, int64(bound_s))
            }
        }
        let im = timed_chain() $(raw; var _h) {
            for (k in range(DISPATCHES)) {
                var hz : VkHaz
                moeq_mmq_enc(fmt, false, raw, hz, k % 2 == 0 ? im_a : im_b, pc, int64(bound_m))
            }
        }
        let iss = timed_chain() $(raw; var _h) {
            for (k in range(DISPATCHES)) {
                var hz : VkHaz
                moeq_mmq_enc(fmt, true, raw, hz, k % 2 == 0 ? is_a : is_b, pc, int64(bound_s))
            }
        }
        print("{name} columns apart: m khr f16 {fm / 1000.0lf} ms, {arm2} {im / 1000.0lf} ms;  s khr f16 {fs / 1000.0lf} ms, {arm2} {iss / 1000.0lf} ms\n")
    }
    {   // the compared outputs are one whole pass of each arm
        var raw_f = alloc_cmd()
        record_cmd(raw_f, false) $(raw; var _h) {
            var hz_m, hz_s : VkHaz
            cm2_cls_enc(fmt, CM2_TC_E, raw, hz_m, fm_b, pc, int64(bound_m))
            moeq_mmq_enc(fmt, false, raw, hz_m, im_b, pc, int64(bound_m))
            if (live_s > 0) {
                cm2_cls_enc(fmt, 32l, raw, hz_s, fs_b, pc, int64(bound_s))
                moeq_mmq_enc(fmt, true, raw, hz_s, is_b, pc, int64(bound_s))
            }
        }
        submit_wait(raw_f)
    }
    var y_f <- readback_floats(yf_b, y_bytes)
    var y_i <- readback_floats(yi_b, y_bytes)
    print("{name} {arm2} vs khr f16: max rel diff {max_rel_diff(y_i, y_f):.5f} over {nk} x {d} outputs\n")
    moeq_feed_check(name, xqd, xsd, xq_bytes, xs_bytes, n)
    if (fmt == int(KqFmt.q8)) {
        moeq_host_ref(name, wqh, wsuh, tokh, y_f, y_i, d, n, nk)
    }
    delete y_f
    delete y_i
    delete wqh
    delete wsuh
    delete xfh
    delete xwh
    delete tokh
    delete words_m
    delete words_s
}

[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
//! `cnt`: the bucket rows an expert, every expert of the layer; `profile` names the row; a per-32 format (its one cm2 stamp
//! the s column) runs the whole-bucket form alone
def private run_moe_fmt_shape(fmt : int; name : string; d, n : int; cnt : array<int>; profile : string) {   // nolint:STYLE038 — one linear measurement sweep
    let ne = length(cnt)
    let unit = kq_sb(fmt) ? 256 : 32
    let plane_blk = d * (n / unit)   //! one expert's plane, in blocks
    let totblk = ne * plane_blk
    let bb = arena_block_bytes(fmt)
    let wq_words = int(bb.wq / 4l)
    var nk = 0
    for (c in cnt) {
        nk += c
    }
    let xrows = nk + READ_SLACK
    var wqh, wsuh, xfh : array<uint>
    wqh |> reserve(totblk * wq_words)   //! the planes pass the unreserved-growth cap (128 expert planes)
    wqh |> resize(totblk * wq_words)
    for (i in range(totblk * wq_words)) {
        wqh[i] = hash_word(uint(i) + 29u)
    }
    if (bb.ws < 4l) {   //! one f16 scale a block (q8 and the per-32 formats): a word holds a block pair
        wsuh |> reserve(totblk / 2 + 1)
        wsuh |> resize(totblk / 2 + 1)
        for (i in range(totblk / 2 + 1)) {
            wsuh[i] = cool_f16_pair(uint(i) + 7u)
        }
    } else {
        let ws_words = int(bb.ws / 4l)
        wsuh |> reserve(totblk * ws_words)
        wsuh |> resize(totblk * ws_words)
        for (sb in range(totblk)) {
            for (wi in range(ws_words)) {
                wsuh[sb * ws_words + wi] = scale_row_word(fmt, sb, wi, ws_words)
            }
        }
    }
    xfh |> reserve(xrows * n / 2)
    xfh |> resize(xrows * n / 2)
    for (i in range(xrows * n / 2)) {
        xfh[i] = cool_f16_pair(uint(i) * 3u + 5u)
    }
    let wtiles = (d + 127) / 128
    let map_off = ne * 4
    let bound_whole = (nk / S_ROWS + ne) * wtiles   //! every bucket may straddle a column
    let bound_ladder_m = (nk / M_ROWS + ne) * wtiles   //! every bucket may own a partial m column
    let bound_ladder_s = ne * wtiles   //! at most one s tile per bucket
    var live_whole = 0
    var live_ladder_m = 0
    var live_ladder_s = 0
    var words_whole <- moe_sched_words(cnt, plane_blk, wtiles, S_ROWS, bound_whole, MoeSchedForm.whole, live_whole)
    var words_ladder_m <- moe_sched_words(cnt, plane_blk, wtiles, M_ROWS, bound_ladder_m, MoeSchedForm.ladder_m, live_ladder_m)
    var words_ladder_s <- moe_sched_words(cnt, plane_blk, wtiles, S_ROWS, bound_ladder_s, MoeSchedForm.ladder_s, live_ladder_s)
    let wq_bytes = int64(totblk) * bb.wq
    let ws_bytes = long_length(wsuh) * 4l
    let xf_bytes = int64(xrows * n) * 2l
    let whole_bytes = long_length(words_whole) * 4l
    let ladder_m_bytes = long_length(words_ladder_m) * 4l
    let ladder_s_bytes = long_length(words_ladder_s) * 4l
    let y_bytes = int64(nk * d) * 4l
    let wqd = make_device_buf(wq_bytes)
    let wsd = make_device_buf(ws_bytes)
    let xfd = make_device_buf(xf_bytes)
    let whole_d = make_device_buf(whole_bytes)
    let ladder_m_d = make_device_buf(ladder_m_bytes)
    let ladder_s_d = make_device_buf(ladder_s_bytes)
    //! two output planes alternate across the dispatches, each under a fresh hazard rail: no barrier between
    //! consecutive dispatches, the served graph's shape (one plane would serialize them on its write-after-write)
    let yd_a = make_device_buf(y_bytes)
    let yd_b = make_device_buf(y_bytes)
    let flop = 2.0lf * double(nk) * double(d) * double(n)
    unsafe {
        upload_region_at(wqd, 0l, addr<uint8 const?>(wqh[0]), wq_bytes)
        upload_region_at(wsd, 0l, addr<uint8 const?>(wsuh[0]), ws_bytes)
        upload_region_at(xfd, 0l, addr<uint8 const?>(xfh[0]), xf_bytes)
        upload_region_at(whole_d, 0l, addr<uint8 const?>(words_whole[0]), whole_bytes)
        upload_region_at(ladder_m_d, 0l, addr<uint8 const?>(words_ladder_m[0]), ladder_m_bytes)
        upload_region_at(ladder_s_d, 0l, addr<uint8 const?>(words_ladder_s[0]), ladder_s_bytes)
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = uint(map_off))
        let gbits = fixed_array(1u, 2u, 0u, 4u, 16u)
        var s_whole_a = cm2_cls_set(fmt, 32l, fixed_array(wqd, wsd, whole_d, xfd, yd_a),
            fixed_array(wq_bytes, ws_bytes, whole_bytes, xf_bytes, y_bytes), gbits)
        var s_whole_b = cm2_cls_set(fmt, 32l, fixed_array(wqd, wsd, whole_d, xfd, yd_b),
            fixed_array(wq_bytes, ws_bytes, whole_bytes, xf_bytes, y_bytes), gbits)
        let us = timed_chain() $(raw; var _h) {
            for (k in range(DISPATCHES)) {
                var hz : VkHaz
                cm2_cls_enc(fmt, 32l, raw, hz, k % 2 == 0 ? s_whole_a : s_whole_b, pc, int64(bound_whole))
            }
        }
        let tf = flop / (us * 1000000.0lf)
        print("{name} {profile} whole s-tile: d={d} K={n} wgs={bound_whole} ({live_whole} live)  {us / 1000.0lf} ms/dispatch  {tf} TFLOP/s  timing-only\n")
        if (!kq_sb(fmt)) {
            delete wqh
            delete wsuh
            delete xfh
            delete words_whole
            delete words_ladder_m
            delete words_ladder_s
            return
        }
        var s_ladder_m_a = cm2_cls_set(fmt, CM2_TC_E, fixed_array(wqd, wsd, ladder_m_d, xfd, yd_a),
            fixed_array(wq_bytes, ws_bytes, ladder_m_bytes, xf_bytes, y_bytes), gbits)
        var s_ladder_m_b = cm2_cls_set(fmt, CM2_TC_E, fixed_array(wqd, wsd, ladder_m_d, xfd, yd_b),
            fixed_array(wq_bytes, ws_bytes, ladder_m_bytes, xf_bytes, y_bytes), gbits)
        var s_ladder_s_a = cm2_cls_set(fmt, 32l, fixed_array(wqd, wsd, ladder_s_d, xfd, yd_a),
            fixed_array(wq_bytes, ws_bytes, ladder_s_bytes, xf_bytes, y_bytes), gbits)
        var s_ladder_s_b = cm2_cls_set(fmt, 32l, fixed_array(wqd, wsd, ladder_s_d, xfd, yd_b),
            fixed_array(wq_bytes, ws_bytes, ladder_s_bytes, xf_bytes, y_bytes), gbits)
        let us2 = timed_chain() $(raw2; var _h) {
            for (k in range(DISPATCHES)) {
                var hz_m, hz_s : VkHaz
                cm2_cls_enc(fmt, CM2_TC_E, raw2, hz_m, k % 2 == 0 ? s_ladder_m_a : s_ladder_m_b, pc, int64(bound_ladder_m))
                cm2_cls_enc(fmt, 32l, raw2, hz_s, k % 2 == 0 ? s_ladder_s_a : s_ladder_s_b, pc, int64(bound_ladder_s))
            }
        }
        let tf2 = flop / (us2 * 1000000.0lf)
        print("{name} {profile} ladder e+s:   d={d} K={n} wgs={bound_ladder_m}+{bound_ladder_s} ({live_ladder_m}+{live_ladder_s} live)  {us2 / 1000.0lf} ms/dispatch  {tf2} TFLOP/s  timing-only\n")
        var s_ladder_dm_a = cm2_cls_set(fmt, 128l, fixed_array(wqd, wsd, ladder_m_d, xfd, yd_a),
            fixed_array(wq_bytes, ws_bytes, ladder_m_bytes, xf_bytes, y_bytes), gbits)
        var s_ladder_dm_b = cm2_cls_set(fmt, 128l, fixed_array(wqd, wsd, ladder_m_d, xfd, yd_b),
            fixed_array(wq_bytes, ws_bytes, ladder_m_bytes, xf_bytes, y_bytes), gbits)
        let us3 = timed_chain() $(raw3; var _h) {
            for (k in range(DISPATCHES)) {
                var hz_m, hz_s : VkHaz
                cm2_cls_enc(fmt, 128l, raw3, hz_m, k % 2 == 0 ? s_ladder_dm_a : s_ladder_dm_b, pc, int64(bound_ladder_m))
                cm2_cls_enc(fmt, 32l, raw3, hz_s, k % 2 == 0 ? s_ladder_s_a : s_ladder_s_b, pc, int64(bound_ladder_s))
            }
        }
        let tf3 = flop / (us3 * 1000000.0lf)
        print("{name} {profile} ladder m+s:   d={d} K={n} wgs={bound_ladder_m}+{bound_ladder_s} ({live_ladder_m}+{live_ladder_s} live)  {us3 / 1000.0lf} ms/dispatch  {tf3} TFLOP/s  timing-only  (the dense 64-deep m stamp)\n")
        if (probe_stwin_has(fmt)) {
            var s_whole_tw_a = probe_stwin_set(fmt, fixed_array(wqd, wsd, whole_d, xfd, yd_a),
                fixed_array(wq_bytes, ws_bytes, whole_bytes, xf_bytes, y_bytes), gbits)
            var s_whole_tw_b = probe_stwin_set(fmt, fixed_array(wqd, wsd, whole_d, xfd, yd_b),
                fixed_array(wq_bytes, ws_bytes, whole_bytes, xf_bytes, y_bytes), gbits)
            let us4 = timed_chain() $(raw4; var _h) {
                for (k in range(DISPATCHES)) {
                    var hz : VkHaz
                    probe_stwin_enc(fmt, raw4, hz, k % 2 == 0 ? s_whole_tw_a : s_whole_tw_b, pc, int64(bound_whole))
                }
            }
            let tf4 = flop / (us4 * 1000000.0lf)
            print("{name} {profile} whole s-tile: d={d} K={n} wgs={bound_whole} ({live_whole} live)  {us4 / 1000.0lf} ms/dispatch  {tf4} TFLOP/s  timing-only  (the {probe_stwin_depth(fmt)}-deep twin)\n")
        }
    }
    delete wqh
    delete wsuh
    delete xfh
    delete words_whole
    delete words_ladder_m
    delete words_ladder_s
}

//! a K-quant format's cm2 decode-in-load tiles against the serving kq tile on one role shape, over the format's tile fixture
//! planes and one output plane: the l and m tiles under one hazard rail (a barrier between dispatches - the chain's cost), the
//! l tile and the kq tile un-barriered (`lnb`, `kqnb`); `tag` names the format in the rows
def private run_kq_role_arms(fmt : int; tag, name : string; dv : Cm2ShapeDev; d, n, cnt : int) {
    let flop = 2.0lf * double(cnt) * double(d) * double(n)
    let vnames = fixed_array("{tag}l ", "{tag}m ", "{tag}lnb", "kqnb ")
    for (v in range(4)) {
        let ttile = v == 1 ? 128 : (v == 3 ? 32 : 256)
        let wtile = v == 3 ? 32 : 128
        let wgs = ((cnt + ttile - 1) / ttile) * ((d + wtile - 1) / wtile)
        let sched = one_region_sched(cnt, wgs)
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u)
        let us = timed_chain() $(raw; var hz) {
            if (v == 3) {
                var s = kq_batch_cls_set_for(fmt, false, fixed_array(dv.wqd, dv.wsd, sched.buf, dv.xqd, dv.axsd, dv.yd),
                    fixed_array(dv.wq_bytes, dv.ws_bytes, sched.bytes, dv.xq_bytes, dv.axs_bytes, dv.y_bytes), fixed_array(1u, 2u, 0u, 4u, 8u, 16u))
                for (_k in range(DISPATCHES)) {
                    var hz2 : VkHaz
                    kq_batch_cls_enc_for(fmt, false, raw, hz2, s, pc, int64(wgs))
                }
            } else {
                var s = cm2_cls_set(fmt, int64(ttile), fixed_array(dv.wqd, dv.wsd, sched.buf, dv.xfd, dv.yd),
                    fixed_array(dv.wq_bytes, dv.ws_bytes, sched.bytes, dv.xf_bytes, dv.y_bytes), fixed_array(1u, 2u, 0u, 4u, 16u))
                for (_k in range(DISPATCHES)) {
                    var hz2 : VkHaz
                    cm2_cls_enc(fmt, int64(ttile), raw, v == 2 ? hz2 : hz, s, pc, int64(wgs))
                }
            }
        }
        print("{name} {vnames[v]}: {us / 1000.0lf} ms/dispatch  {flop / (us * 1000000.0lf)} TFLOP/s  timing-only\n")
    }
}

// k4 (Q4_K) cm2 decode-in-load vs the serving kq tile - per-shape rate on the qwen role shapes
def private run_k4_shape(name : string; d, n, cnt : int) {
    let fmt = int(KqFmt.k4)
    run_kq_role_arms(fmt, "k4", name, cm2_shape_upload(fmt, d, n, cnt), d, n, cnt)
}

// ===== k6 decode-spelling bisect (arg "k6x") - the shipped k6 l-tile body with the decode
// varied: nil = constant (ceiling), flat = current compose w/o scale reads, ql = nibble only
// (no qh stream), pair = upstream's 16-bit-pair compose + ONE unpack8 select (v4 form),
// pair16 = the same compose selected through a 2-lane byte2 (the Q8-winning select width) =====

// the shared probe base: members + the single-region fast-path l-tile body; leaves override
// decode_k6 (the kq-family tile_shell/stage_w pattern)
class K6PxBase : MoeCmBase {
    @ssbo @binding = 0 @readonly wq : array<VkK6Blk>
    @ssbo @binding = 1 @role = "alias" @readonly wsu : array<uint>
    @ssbo @binding = 3 @readonly xf16 : array<float16>
    @workgroup wg_blk0 : uint

    [spirv_decode]
    def decode_k6(blk : VkK6Blk; bc, cib : uint2) : float16 => float16(0.05)

    def body {
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wblk0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let ttiles = (cnt + 255u) / 256u
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let xt = tix % ttiles
        let wt = tix / ttiles
        if (gl_LocalInvocationID.x == 0u) {
            wg_blk0 = wblk0
        }
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        barrier()
        var a : coopmatWgA_f16_128x64
        var b : coopmatWgB_f16_64x256
        var acc : coopmatWgAcc_f16_128x256
        let t0 = row0 + xt * 256u
        let m0 = wt * 128u
        var fla : tensorLayout2D
        tensorLayoutCreate(fla)
        tensorLayoutSetBlockSize(fla, 1u, 256u)
        tensorLayoutSetDimension(fla, pa.d, pa.n)
        tensorLayoutSetStride(fla, pa.n >> 8u, 1u)
        var flb : tensorLayout2D
        tensorLayoutCreate(flb)
        tensorLayoutSetDimension(flb, row0 + cnt, pa.n)
        tensorLayoutSetStride(flb, pa.n & ~7u, 1u)
        var flo : tensorLayout2D
        tensorLayoutCreate(flo)
        tensorLayoutSetDimension(flo, row0 + cnt, pa.d)
        tensorLayoutSetStride(flo, pa.d & ~7u, 1u)
        var k = 0u
        for (_i in range(int(pa.n / 512u))) {
            for [unroll] (_j in range(8)) {
                coopmatLoadTensorDecode(a, wq, wblk0, fla, m0, 128u, k, 64u, self.decode_k6)
                coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
                acc = coopmatMulAdd(a, b, acc)
                k += 64u
            }
        }
        while (k < pa.n) {
            coopmatLoadTensorDecode(a, wq, wblk0, fla, m0, 128u, k, 64u, self.decode_k6)
            coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
            acc = coopmatMulAdd(a, b, acc)
            k += 64u
        }
        coopmatClamp(acc, -65504.0, 65504.0)
        var accw : coopmatWgAcc_f32_128x256
        coopmatConvert(accw, acc)
        coopmatStoreTensor(accw, y, 0u, flo, t0, 256u, m0, 128u, tv)
    }
}

[vk_dispatch(name = "k6px_nil", grid = "wgs", params = "wgs : int64")]
class K6PxNil : K6PxBase {
    [spirv_kernel(local_size_x = 256, name = "k6px_nil_spv")]
    def run {
        body()
    }
}

[vk_dispatch(name = "k6px_flat", grid = "wgs", params = "wgs : int64")]
class K6PxFlat : K6PxBase {
    [spirv_decode]
    def override decode_k6(blk : VkK6Blk; bc, cib : uint2) : float16 {
        let e = cib.y
        let bu = e >> 5u
        let hh = (e >> 4u) & 1u
        let j = e & 15u
        let lo = uint(int(unpack8(blk.ql[int((bu * 16u + j) >> 1u)])[int(j & 1u)])) & 0xFFu
        let hby = uint(int(unpack8(blk.qh[int(((bu >> 2u) * 32u + hh * 16u + j) >> 1u)])[int(j & 1u)])) & 0xFFu
        let q6 = int(((lo >> (hh * 4u)) & 0xFu) | (((hby >> ((bu & 3u) * 2u)) & 3u) << 4u)) - 32
        return float16(0.001) * float16(float(q6))
    }

    [spirv_kernel(local_size_x = 256, name = "k6px_flat_spv")]
    def run {
        body()
    }
}

[vk_dispatch(name = "k6px_ql", grid = "wgs", params = "wgs : int64")]
class K6PxQl : K6PxBase {
    [spirv_decode]
    def override decode_k6(blk : VkK6Blk; bc, cib : uint2) : float16 {
        let e = cib.y
        let bu = e >> 5u
        let hh = (e >> 4u) & 1u
        let j = e & 15u
        let lo = uint(int(unpack8(blk.ql[int((bu * 16u + j) >> 1u)])[int(j & 1u)])) & 0xFFu
        let q6 = int((lo >> (hh * 4u)) & 0xFu) - 8
        return float16(0.001) * float16(float(q6))
    }

    [spirv_kernel(local_size_x = 256, name = "k6px_ql_spv")]
    def run {
        body()
    }
}

[vk_dispatch(name = "k6px_pair", grid = "wgs", params = "wgs : int64")]
class K6PxPair : K6PxBase {
    [spirv_decode]
    def override decode_k6(blk : VkK6Blk; bc, cib : uint2) : float16 {
        let e = cib.y
        let bu = e >> 5u
        let hh = (e >> 4u) & 1u
        let j = e & 15u
        let qlw = (uint(int(blk.ql[int((bu * 16u + j) >> 1u)])) >> (hh * 4u)) & 0x0F0Fu
        let qhw = ((uint(int(blk.qh[int(((bu >> 2u) * 32u + hh * 16u + j) >> 1u)])) >> ((bu & 3u) * 2u)) & 0x0303u) << 4u
        let q = int(unpack8(int(qlw | qhw))[int(j & 1u)]) - 32
        let srow = (wg_blk0 + bc.x * (pa.n >> 8u) + bc.y) * 5u
        let sidx = e >> 4u
        let sc = unpack8(int(wsu[srow + (sidx >> 2u)]))[int(sidx & 3u)]
        let d = unpackHalf2x16(wsu[srow + 4u]).x
        return float16(d * float(int(sc)) * float(q))
    }

    [spirv_kernel(local_size_x = 256, name = "k6px_pair_spv")]
    def run {
        body()
    }
}

[vk_dispatch(name = "k6px_pair16", grid = "wgs", params = "wgs : int64")]
class K6PxPair16 : K6PxBase {
    [spirv_decode]
    def override decode_k6(blk : VkK6Blk; bc, cib : uint2) : float16 {
        let e = cib.y
        let bu = e >> 5u
        let hh = (e >> 4u) & 1u
        let j = e & 15u
        let qlw = (uint(int(blk.ql[int((bu * 16u + j) >> 1u)])) >> (hh * 4u)) & 0x0F0Fu
        let qhw = ((uint(int(blk.qh[int(((bu >> 2u) * 32u + hh * 16u + j) >> 1u)])) >> ((bu & 3u) * 2u)) & 0x0303u) << 4u
        let q = int(unpack8(int16(int(qlw | qhw)))[int(j & 1u)]) - 32
        let srow = (wg_blk0 + bc.x * (pa.n >> 8u) + bc.y) * 5u
        let sidx = e >> 4u
        let sc = unpack8(int(wsu[srow + (sidx >> 2u)]))[int(sidx & 3u)]
        let d = unpackHalf2x16(wsu[srow + 4u]).x
        return float16(d * float(int(sc)) * float(q))
    }

    [spirv_kernel(local_size_x = 256, name = "k6px_pair16_spv")]
    def run {
        body()
    }
}

let private KHRPX_STRIDE = 40u

class KhrPxBase : MoeCmBase {
    @ssbo @binding = 1 @role = "alias" @readonly ws : array<uint>
    @ssbo @binding = 3 @role = "alias" @readonly xf16w4 : array<uint4>
    @workgroup wg_blk0 : uint
    @workgroup khr_a : float16[5120]
    @workgroup khr_b : float16[5120]

    [spirv_decode]
    def decode_v4(blk : VkK4Blk; bc, cib : uint2) : half4 {
        let g = cib.y >> 5u
        let e = cib.y & 31u
        let li = int((g * 16u + (e & 15u)) >> 1u)
        let l0 = uint(int(blk.qs[li])) & 0xFFFFu
        let l1 = uint(int(blk.qs[li + 1])) & 0xFFFFu
        let sh = (e >> 4u) * 4u
        let srow = (wg_blk0 + bc.x * (pa.n >> 8u) + bc.y) * 5u
        let dm = unpackHalf2x16(ws[srow])
        let ds = dm.x * float((ws[srow + 1u + (g >> 2u)] >> ((g & 3u) * 8u)) & 0xFFu)
        let dmn = dm.y * float((ws[srow + 3u + (g >> 2u)] >> ((g & 3u) * 8u)) & 0xFFu)
        return half4(float4(ds * float((l0 >> sh) & 0xFu) - dmn, ds * float((l0 >> (sh + 8u)) & 0xFu) - dmn,
            ds * float((l1 >> sh) & 0xFu) - dmn, ds * float((l1 >> (sh + 8u)) & 0xFu) - dmn))
    }

    //! an override fills khr_a[sbase .. sbase + 16) with weight row wrow's elements e0 .. e0 + 16 of block bcol
    def stage_a(wblk0, wrow, bcol, e0, sbase : uint) {
        for (j in range(16)) {
            khr_a[sbase + uint(j)] = float16(0.0625)
        }
    }

    //! an override fills khr_b[sbase .. sbase + 16) from the activation plane at xb; this is the shipped stage, two 16-byte words
    def stage_b(xb, sbase : uint) {
        let q = xb >> 3u   //! xb is a multiple of 16 halves
        for (h in range(2)) {
            let w4 = xf16w4[q + uint(h)]
            for (c in range(4)) {
                let p = unpackHalf2x16(w4[c])
                let o = sbase + uint(h) * 8u + uint(c) * 2u
                khr_b[o] = float16(p.x)
                khr_b[o + 1u] = float16(p.y)
            }
        }
    }

    def body_f32a {
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wblk0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let ttiles = (cnt + 127u) / 128u
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let xt = tix % ttiles
        let wt = tix / ttiles
        if (gl_LocalInvocationID.x == 0u) {
            wg_blk0 = wblk0
        }
        barrier()
        let t0 = row0 + xt * 128u
        let m0 = wt * 128u
        let tid = gl_LocalInvocationID.x
        let sg = gl_SubgroupID
        let srow = tid >> 1u
        let skh = (tid & 1u) * 16u
        let sbase = srow * KHRPX_STRIDE + skh
        let wrow = m0 + srow
        let wrow0 = (sg & 1u) * 64u
        let trow0 = (sg >> 1u) * 32u
        var acc00, acc01, acc10, acc11, acc20, acc21, acc30, acc31 : coopmatAcc_f32_16x16
        var k = 0u
        while (k < pa.n) {
            let kk = k + skh
            let bcol = kk >> 8u
            stage_a(wblk0, wrow, bcol, kk - bcol * 256u, sbase)
            stage_b((t0 + srow) * pa.n + kk, sbase)
            barrier()
            for (ks in range(2)) {
                let ko = uint(ks) * 16u
                var a0, a1, a2, a3 : coopmatA_f16_16x16
                coopmatLoad(a0, khr_a, int(wrow0 * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                coopmatLoad(a1, khr_a, int((wrow0 + 16u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                coopmatLoad(a2, khr_a, int((wrow0 + 32u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                coopmatLoad(a3, khr_a, int((wrow0 + 48u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                var b0, b1 : coopmatB_f16_16x16
                coopmatLoad(b0, khr_b, int(trow0 * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                coopmatLoad(b1, khr_b, int((trow0 + 16u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                acc00 = coopmatMulAdd(a0, b0, acc00)
                acc01 = coopmatMulAdd(a0, b1, acc01)
                acc10 = coopmatMulAdd(a1, b0, acc10)
                acc11 = coopmatMulAdd(a1, b1, acc11)
                acc20 = coopmatMulAdd(a2, b0, acc20)
                acc21 = coopmatMulAdd(a2, b1, acc21)
                acc30 = coopmatMulAdd(a3, b0, acc30)
                acc31 = coopmatMulAdd(a3, b1, acc31)
            }
            barrier()
            k += 32u
        }
        let yb = (t0 + trow0) * pa.d + m0 + wrow0
        coopmatStore(acc00, y, int(yb), int(pa.d), 1)
        coopmatStore(acc01, y, int(yb + 16u * pa.d), int(pa.d), 1)
        coopmatStore(acc10, y, int(yb + 16u), int(pa.d), 1)
        coopmatStore(acc11, y, int(yb + 16u * pa.d + 16u), int(pa.d), 1)
        coopmatStore(acc20, y, int(yb + 32u), int(pa.d), 1)
        coopmatStore(acc21, y, int(yb + 16u * pa.d + 32u), int(pa.d), 1)
        coopmatStore(acc30, y, int(yb + 48u), int(pa.d), 1)
        coopmatStore(acc31, y, int(yb + 16u * pa.d + 48u), int(pa.d), 1)
    }

    def body_strip {
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wblk0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let ttiles = (cnt + 127u) / 128u
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let xt = tix % ttiles
        let wt = tix / ttiles
        if (gl_LocalInvocationID.x == 0u) {
            wg_blk0 = wblk0
        }
        barrier()
        let t0 = row0 + xt * 128u
        let m0 = wt * 128u
        let tid = gl_LocalInvocationID.x
        let sg = gl_SubgroupID
        let srow = tid >> 1u
        let skh = (tid & 1u) * 16u
        let sbase = srow * KHRPX_STRIDE + skh
        let wrow = m0 + srow
        var acc0, acc1, acc2, acc3, acc4, acc5, acc6, acc7 : coopmatAcc_f16_16x16
        var k = 0u
        while (k < pa.n) {
            let kk = k + skh
            let bcol = kk >> 8u
            stage_a(wblk0, wrow, bcol, kk - bcol * 256u, sbase)
            stage_b((t0 + srow) * pa.n + kk, sbase)
            barrier()
            for (ks in range(2)) {
                let ko = uint(ks) * 16u
                var a : coopmatA_f16_16x16
                coopmatLoad(a, khr_a, int(sg * 16u * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                var b : coopmatB_f16_16x16
                coopmatLoad(b, khr_b, int(ko), int(KHRPX_STRIDE), 1)
                acc0 = coopmatMulAdd(a, b, acc0)
                coopmatLoad(b, khr_b, int(16u * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                acc1 = coopmatMulAdd(a, b, acc1)
                coopmatLoad(b, khr_b, int(32u * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                acc2 = coopmatMulAdd(a, b, acc2)
                coopmatLoad(b, khr_b, int(48u * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                acc3 = coopmatMulAdd(a, b, acc3)
                coopmatLoad(b, khr_b, int(64u * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                acc4 = coopmatMulAdd(a, b, acc4)
                coopmatLoad(b, khr_b, int(80u * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                acc5 = coopmatMulAdd(a, b, acc5)
                coopmatLoad(b, khr_b, int(96u * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                acc6 = coopmatMulAdd(a, b, acc6)
                coopmatLoad(b, khr_b, int(112u * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                acc7 = coopmatMulAdd(a, b, acc7)
            }
            barrier()
            k += 32u
        }
        let yb = t0 * pa.d + m0 + sg * 16u
        var accf32 : coopmatAcc_f32_16x16
        coopmatConvert(accf32, acc0)
        coopmatStore(accf32, y, int(yb), int(pa.d), 1)
        coopmatConvert(accf32, acc1)
        coopmatStore(accf32, y, int(yb + 16u * pa.d), int(pa.d), 1)
        coopmatConvert(accf32, acc2)
        coopmatStore(accf32, y, int(yb + 32u * pa.d), int(pa.d), 1)
        coopmatConvert(accf32, acc3)
        coopmatStore(accf32, y, int(yb + 48u * pa.d), int(pa.d), 1)
        coopmatConvert(accf32, acc4)
        coopmatStore(accf32, y, int(yb + 64u * pa.d), int(pa.d), 1)
        coopmatConvert(accf32, acc5)
        coopmatStore(accf32, y, int(yb + 80u * pa.d), int(pa.d), 1)
        coopmatConvert(accf32, acc6)
        coopmatStore(accf32, y, int(yb + 96u * pa.d), int(pa.d), 1)
        coopmatConvert(accf32, acc7)
        coopmatStore(accf32, y, int(yb + 112u * pa.d), int(pa.d), 1)
    }

    [arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
    def body {
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wblk0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let ttiles = (cnt + 127u) / 128u
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let xt = tix % ttiles
        let wt = tix / ttiles
        if (gl_LocalInvocationID.x == 0u) {
            wg_blk0 = wblk0
        }
        barrier()
        let t0 = row0 + xt * 128u
        let m0 = wt * 128u
        let tid = gl_LocalInvocationID.x
        let sg = gl_SubgroupID
        let srow = tid >> 1u
        let skh = (tid & 1u) * 16u
        let sbase = srow * KHRPX_STRIDE + skh
        let wrow = m0 + srow
        let wrow0 = (sg & 1u) * 64u
        let trow0 = (sg >> 1u) * 32u
        var acc00, acc01, acc10, acc11, acc20, acc21, acc30, acc31 : coopmatAcc_f16_16x16
        var k = 0u
        while (k < pa.n) {
            let kk = k + skh
            let bcol = kk >> 8u
            stage_a(wblk0, wrow, bcol, kk - bcol * 256u, sbase)
            stage_b((t0 + srow) * pa.n + kk, sbase)
            barrier()
            for (ks in range(2)) {
                let ko = uint(ks) * 16u
                var a0, a1, a2, a3 : coopmatA_f16_16x16
                coopmatLoad(a0, khr_a, int(wrow0 * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                coopmatLoad(a1, khr_a, int((wrow0 + 16u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                coopmatLoad(a2, khr_a, int((wrow0 + 32u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                coopmatLoad(a3, khr_a, int((wrow0 + 48u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                var b0, b1 : coopmatB_f16_16x16
                coopmatLoad(b0, khr_b, int(trow0 * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                coopmatLoad(b1, khr_b, int((trow0 + 16u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                acc00 = coopmatMulAdd(a0, b0, acc00)
                acc01 = coopmatMulAdd(a0, b1, acc01)
                acc10 = coopmatMulAdd(a1, b0, acc10)
                acc11 = coopmatMulAdd(a1, b1, acc11)
                acc20 = coopmatMulAdd(a2, b0, acc20)
                acc21 = coopmatMulAdd(a2, b1, acc21)
                acc30 = coopmatMulAdd(a3, b0, acc30)
                acc31 = coopmatMulAdd(a3, b1, acc31)
            }
            barrier()
            k += 32u
        }
        let yb = (t0 + trow0) * pa.d + m0 + wrow0
        var accf32 : coopmatAcc_f32_16x16
        coopmatConvert(accf32, acc00)
        coopmatStore(accf32, y, int(yb), int(pa.d), 1)
        coopmatConvert(accf32, acc01)
        coopmatStore(accf32, y, int(yb + 16u * pa.d), int(pa.d), 1)
        coopmatConvert(accf32, acc10)
        coopmatStore(accf32, y, int(yb + 16u), int(pa.d), 1)
        coopmatConvert(accf32, acc11)
        coopmatStore(accf32, y, int(yb + 16u * pa.d + 16u), int(pa.d), 1)
        coopmatConvert(accf32, acc20)
        coopmatStore(accf32, y, int(yb + 32u), int(pa.d), 1)
        coopmatConvert(accf32, acc21)
        coopmatStore(accf32, y, int(yb + 16u * pa.d + 32u), int(pa.d), 1)
        coopmatConvert(accf32, acc30)
        coopmatStore(accf32, y, int(yb + 48u), int(pa.d), 1)
        coopmatConvert(accf32, acc31)
        coopmatStore(accf32, y, int(yb + 16u * pa.d + 48u), int(pa.d), 1)
    }
}

[vk_dispatch(name = "khrpx_nil", grid = "wgs", params = "wgs : int64")]
class KhrPxNil : KhrPxBase {
    @ssbo @binding = 0 @role = "alias" @readonly wq : array<VkK4Blk>

    [spirv_kernel(local_size_x = 256, name = "khrpx_nil_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN.md#khrx-shared-set-layout")]
    def run {
        body()
    }
}

[vk_dispatch(name = "khrpx_dec4", grid = "wgs", params = "wgs : int64")]
class KhrPxDec4 : KhrPxBase {
    @ssbo @binding = 0 @readonly wq : array<VkK4Blk>

    def override stage_a(wblk0, wrow, bcol, e0, sbase : uint) {
        for (j in range(4)) {
            let v4 = decode_v4(wq[wblk0 + wrow * (pa.n >> 8u) + bcol], uint2(wrow, bcol), uint2(0u, e0 + uint(j) * 4u))
            let o = sbase + uint(j) * 4u
            khr_a[o] = v4.x
            khr_a[o + 1u] = v4.y
            khr_a[o + 2u] = v4.z
            khr_a[o + 3u] = v4.w
        }
    }

    [spirv_kernel(local_size_x = 256, name = "khrpx_dec4_spv")]
    def run {
        body()
    }
}

//! the shipped tile's weight stage, copied: every lever arm below inherits it unmoved
class KhrPxW4Base : KhrPxBase {
    @ssbo @binding = 0 @readonly wq4 : array<uint4>

    def override stage_a(wblk0, wrow, bcol, e0, sbase : uint) {
        let g = e0 >> 5u
        let sh = ((e0 >> 4u) & 1u) * 4u
        let w4 = wq4[(wblk0 + wrow * (pa.n >> 8u) + bcol) * 8u + g]
        let srow = (wg_blk0 + wrow * (pa.n >> 8u) + bcol) * 5u
        let dm = unpackHalf2x16(ws[srow])
        let ds = dm.x * float((ws[srow + 1u + (g >> 2u)] >> ((g & 3u) * 8u)) & 0xFFu)
        let dmn = dm.y * float((ws[srow + 3u + (g >> 2u)] >> ((g & 3u) * 8u)) & 0xFFu)
        for [unroll_full] (c in range(4)) {
            let w = w4[c]
            let o = sbase + uint(c) * 4u
            khr_a[o] = float16(ds * float((w >> sh) & 0xFu) - dmn)
            khr_a[o + 1u] = float16(ds * float((w >> (sh + 8u)) & 0xFu) - dmn)
            khr_a[o + 2u] = float16(ds * float((w >> (sh + 16u)) & 0xFu) - dmn)
            khr_a[o + 3u] = float16(ds * float((w >> (sh + 24u)) & 0xFu) - dmn)
        }
    }
}

//! the shipped tile, copied: the control row every lever's arm is timed against
[vk_dispatch(name = "khrpx_ship", grid = "wgs", params = "wgs : int64")]
class KhrPxShip : KhrPxW4Base {
    [spirv_kernel(local_size_x = 256, name = "khrpx_ship_spv")]
    def run {
        body()
    }
}

[vk_dispatch(name = "khrpx_f32a", grid = "wgs", params = "wgs : int64")]
class KhrPxF32a : KhrPxW4Base {
    [spirv_kernel(local_size_x = 256, name = "khrpx_f32a_spv")]
    def run {
        body_f32a()
    }
}

[vk_dispatch(name = "khrpx_strip", grid = "wgs", params = "wgs : int64")]
class KhrPxStrip : KhrPxW4Base {
    [spirv_kernel(local_size_x = 256, name = "khrpx_strip_spv")]
    def run {
        body_strip()
    }
}

[vk_dispatch(name = "khrpx_wg128", grid = "wgs", params = "wgs : int64")]
class KhrPxWg128 : KhrPxW4Base {
    [spirv_kernel(local_size_x = 128, name = "khrpx_wg128_spv")]
    def run {   // nolint:STYLE038 — one measurement body, its sixteen accumulators named
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wblk0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let ttiles = (cnt + 127u) / 128u
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let xt = tix % ttiles
        let wt = tix / ttiles
        if (gl_LocalInvocationID.x == 0u) {
            wg_blk0 = wblk0
        }
        barrier()
        let t0 = row0 + xt * 128u
        let m0 = wt * 128u
        let srow = gl_LocalInvocationID.x
        let sg = gl_SubgroupID
        let sbase = srow * KHRPX_STRIDE
        let wrow = m0 + srow
        let wrow0 = (sg & 1u) * 64u
        let trow0 = (sg >> 1u) * 64u
        var acc00, acc01, acc02, acc03, acc10, acc11, acc12, acc13, acc20, acc21, acc22, acc23, acc30, acc31, acc32, acc33 : coopmatAcc_f16_16x16
        var k = 0u
        while (k < pa.n) {
            let bcol = k >> 8u
            let e0 = k - bcol * 256u
            stage_a(wblk0, wrow, bcol, e0, sbase)
            stage_a(wblk0, wrow, bcol, e0 + 16u, sbase + 16u)
            let xb = (t0 + srow) * pa.n + k
            stage_b(xb, sbase)
            stage_b(xb + 16u, sbase + 16u)
            barrier()
            for (ks in range(2)) {
                let ko = uint(ks) * 16u
                var a0, a1, a2, a3 : coopmatA_f16_16x16
                coopmatLoad(a0, khr_a, int(wrow0 * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                coopmatLoad(a1, khr_a, int((wrow0 + 16u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                coopmatLoad(a2, khr_a, int((wrow0 + 32u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                coopmatLoad(a3, khr_a, int((wrow0 + 48u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 0)
                var b0, b1, b2, b3 : coopmatB_f16_16x16
                coopmatLoad(b0, khr_b, int(trow0 * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                coopmatLoad(b1, khr_b, int((trow0 + 16u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                coopmatLoad(b2, khr_b, int((trow0 + 32u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                coopmatLoad(b3, khr_b, int((trow0 + 48u) * KHRPX_STRIDE + ko), int(KHRPX_STRIDE), 1)
                acc00 = coopmatMulAdd(a0, b0, acc00)
                acc01 = coopmatMulAdd(a0, b1, acc01)
                acc02 = coopmatMulAdd(a0, b2, acc02)
                acc03 = coopmatMulAdd(a0, b3, acc03)
                acc10 = coopmatMulAdd(a1, b0, acc10)
                acc11 = coopmatMulAdd(a1, b1, acc11)
                acc12 = coopmatMulAdd(a1, b2, acc12)
                acc13 = coopmatMulAdd(a1, b3, acc13)
                acc20 = coopmatMulAdd(a2, b0, acc20)
                acc21 = coopmatMulAdd(a2, b1, acc21)
                acc22 = coopmatMulAdd(a2, b2, acc22)
                acc23 = coopmatMulAdd(a2, b3, acc23)
                acc30 = coopmatMulAdd(a3, b0, acc30)
                acc31 = coopmatMulAdd(a3, b1, acc31)
                acc32 = coopmatMulAdd(a3, b2, acc32)
                acc33 = coopmatMulAdd(a3, b3, acc33)
            }
            barrier()
            k += 32u
        }
        let yb = (t0 + trow0) * pa.d + m0 + wrow0
        var accf32 : coopmatAcc_f32_16x16
        coopmatConvert(accf32, acc00)
        coopmatStore(accf32, y, int(yb), int(pa.d), 1)
        coopmatConvert(accf32, acc01)
        coopmatStore(accf32, y, int(yb + 16u * pa.d), int(pa.d), 1)
        coopmatConvert(accf32, acc02)
        coopmatStore(accf32, y, int(yb + 32u * pa.d), int(pa.d), 1)
        coopmatConvert(accf32, acc03)
        coopmatStore(accf32, y, int(yb + 48u * pa.d), int(pa.d), 1)
        coopmatConvert(accf32, acc10)
        coopmatStore(accf32, y, int(yb + 16u), int(pa.d), 1)
        coopmatConvert(accf32, acc11)
        coopmatStore(accf32, y, int(yb + 16u * pa.d + 16u), int(pa.d), 1)
        coopmatConvert(accf32, acc12)
        coopmatStore(accf32, y, int(yb + 32u * pa.d + 16u), int(pa.d), 1)
        coopmatConvert(accf32, acc13)
        coopmatStore(accf32, y, int(yb + 48u * pa.d + 16u), int(pa.d), 1)
        coopmatConvert(accf32, acc20)
        coopmatStore(accf32, y, int(yb + 32u), int(pa.d), 1)
        coopmatConvert(accf32, acc21)
        coopmatStore(accf32, y, int(yb + 16u * pa.d + 32u), int(pa.d), 1)
        coopmatConvert(accf32, acc22)
        coopmatStore(accf32, y, int(yb + 32u * pa.d + 32u), int(pa.d), 1)
        coopmatConvert(accf32, acc23)
        coopmatStore(accf32, y, int(yb + 48u * pa.d + 32u), int(pa.d), 1)
        coopmatConvert(accf32, acc30)
        coopmatStore(accf32, y, int(yb + 48u), int(pa.d), 1)
        coopmatConvert(accf32, acc31)
        coopmatStore(accf32, y, int(yb + 16u * pa.d + 48u), int(pa.d), 1)
        coopmatConvert(accf32, acc32)
        coopmatStore(accf32, y, int(yb + 32u * pa.d + 48u), int(pa.d), 1)
        coopmatConvert(accf32, acc33)
        coopmatStore(accf32, y, int(yb + 48u * pa.d + 48u), int(pa.d), 1)
    }
}

let private KHR_ARMS = 8
let private KHR_ARM_NAMES = fixed_array("nil   ", "ship  ", "dec4  ", "khr   ", "kq    ", "f32a  ", "strip ", "wg128 ")
let private KHR_ARM_KHR = 3   //! the shipped class: the compared arms' reference and the CPU check's subject
let private KHR_ARM_KQ = 4    //! the sdot4 kq tile, 32 x 32 where every other arm tiles 128 x 128
let private KHR_ARM_COMPARED = fixed_array(false, true, true, false, false, true, true, true)   //! khr is the reference; nil stages constants and kq reads its own Q8 activation fixture: timing-only
let private KHR_ARM_REL_BOUND = 2e-2   //! a compared arm passes within this relative difference of the shipped class; the copies read 0, the f32-accumulator arm 0.005-0.009

//! the bisect arms stage and store whole 128-row tiles - only the two shipped tiles clamp token rows to the window's count, so only they run on a partial window
def private khr_arm_clamps(v : int) : bool => v == KHR_ARM_KHR || v == KHR_ARM_KQ
let private MMQ_ARMS = 5
var private g_prof_arm = ""
var private g_probe_exit = 0   //! the process exit code: a decline, a compared arm over its bound, or a profiler run that dispatched nothing

//! the interleaved timing of one sweep's arms (`_race_fixture.das`' `time_rounds`): after one dropped warm-up round, every
//! round times SUBMITS / ROUNDS submits of every arm in turn, and an arm's figure is its best round a dispatch; a null arm reads 0
def private sweep_best_us(var raws : array<VkCommandBuffer>) : array<double> {
    var times <- time_rounds(length(raws), ROUNDS, 1) $(i : int) {
        if (raws[i] != null) {
            for (_s in range(SUBMITS / ROUNDS)) {
                submit_wait(raws[i])
            }
        }
    }
    var best <- [for (ts, raw in times, raws); raw == null ? 0.0lf : double(ts |> min()) / double((SUBMITS / ROUNDS) * DISPATCHES)]
    delete times
    return <- best
}

//! one more submit of an arm's command buffer, then the output buffer its last dispatch wrote read back into `out`
def private read_back_y(var raw : VkCommandBuffer; dev : uint64; bytes : int64; var out : array<float>) {
    submit_wait(raw)
    out |> resize(bytes / 4l)
    var host = make_host_buf(bytes, true, [cached = true])
    readback_range(dev, 0u, host, unsafe(addr(out[0])), bytes)
    destroy_host_buf(host)
}

//! a race's command per arm of `narms`: one region of `cnt` rows over `wgs_of(v)` workgroups (`wgs_of` 0 keeps the arm's command
//! null), DISPATCHES dispatches of `set(v, sched, y)`'s set alternating the outputs `ya` / `yb` under a fresh hazard each - the
//! served graph's shape - encoded through `enc`
def private race_arms(narms, n, d, cnt, fmt : int; ya, yb : uint64; wgs_of : block<(v : int) : int>;
                      set : block<(v : int; sched : uint64; sched_bytes : int64; y : uint64) : VkDescriptorSet>;
                      enc : function<(v, fmt : int; raw : VkCommandBuffer; var hz : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; wgs : int64) : void>) : array<VkCommandBuffer> {
    var raws : array<VkCommandBuffer>
    raws |> reserve(narms)
    for (v in range(narms)) {
        let wgs = invoke(wgs_of, v)
        if (wgs == 0) {
            var none : VkCommandBuffer
            raws |> push(none)
            continue
        }
        let sched = one_region_sched(cnt, wgs)
        var sa = invoke(set, v, sched.buf, sched.bytes, ya)
        var sb = invoke(set, v, sched.buf, sched.bytes, yb)
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u)
        var raw = alloc_cmd()
        record_cmd(raw, false) $(r; var _h) {
            for (k in range(DISPATCHES)) {
                var hz : VkHaz
                if (k % 2 == 0) {
                    invoke(enc, v, fmt, r, hz, sa, pc, int64(wgs))
                } else {
                    invoke(enc, v, fmt, r, hz, sb, pc, int64(wgs))
                }
            }
        }
        raws |> push(raw)
    }
    return <- raws
}

def private max_rel_diff(a, b : array<float>) : double {
    let mref = logits_maxabs(b)
    return mref > 0.0 ? double(logits_maxdiff(a, b) / mref) : 0.0lf
}

def private khr_arm_set(v, fmt : int; wqd, wsd, scd, xfd, xqd, axsd, yd : uint64; wq_bytes, ws_bytes, sc_bytes, xf_bytes, xq_bytes, axs_bytes, y_bytes : int64) : VkDescriptorSet {
    if (v == 4) {
        return kq_batch_cls_set_for(fmt, false, fixed_array(wqd, wsd, scd, xqd, axsd, yd),
            fixed_array(wq_bytes, ws_bytes, sc_bytes, xq_bytes, axs_bytes, y_bytes), fixed_array(1u, 2u, 0u, 4u, 8u, 16u))
    }
    let bufs = fixed_array(wqd, wsd, scd, xfd, yd)
    let sizes = fixed_array(wq_bytes, ws_bytes, sc_bytes, xf_bytes, y_bytes)
    let gbits = fixed_array(1u, 2u, 0u, 4u, 16u)
    if (v == 0) {
        return set_khrpx_nil(bufs, sizes, gbits)
    } elif (v == 1) {
        return set_khrpx_ship(bufs, sizes, gbits)
    } elif (v == 2) {
        return set_khrpx_dec4(bufs, sizes, gbits)
    } elif (v == 3) {
        return set_kq_batch_k4_khr_cls(bufs, sizes, gbits)
    } elif (v == 5) {
        return set_khrpx_f32a(bufs, sizes, gbits)
    } elif (v == 6) {
        return set_khrpx_strip(bufs, sizes, gbits)
    }
    verify(v == 7, "khrx: the arm table has eight arms")
    return set_khrpx_wg128(bufs, sizes, gbits)
}

def private khr_arm_enc(v, fmt : int; raw : VkCommandBuffer; var hz : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; wgs : int64) {
    if (v == 0) {
        enc_khrpx_nil(raw, hz, s, pc, wgs)
    } elif (v == 1) {
        enc_khrpx_ship(raw, hz, s, pc, wgs)
    } elif (v == 2) {
        enc_khrpx_dec4(raw, hz, s, pc, wgs)
    } elif (v == 3) {
        enc_kq_batch_k4_khr_cls(raw, hz, s, pc, wgs)
    } elif (v == 4) {
        kq_batch_cls_enc_for(fmt, false, raw, hz, s, pc, wgs)
    } elif (v == 5) {
        enc_khrpx_f32a(raw, hz, s, pc, wgs)
    } elif (v == 6) {
        enc_khrpx_strip(raw, hz, s, pc, wgs)
    } else {
        verify(v == 7, "khrx: the arm table has eight arms")
        enc_khrpx_wg128(raw, hz, s, pc, wgs)
    }
}

//! the baseline arm against the CPU oracle over six corners of the output - eight weight rows by sixteen tokens at the
//! first, middle and last rows, at the first and last tokens - on the coopmat cells' bar (`bar_ok`): within 4e-3 of the output's
//! largest finite magnitude, or within 2e-2 of the larger side floored at 1; a NaN on either side is off
def private khr_cpu_check(wqh, wsuh, xfh : array<uint>; y_gpu : array<float>; d, n, cnt : int) : tuple<samples : int; off : int; max_abs : double> {
    let nsb = n / 256
    var ymax = 0.0
    for (v in y_gpu) {
        if (is_finite(v)) {   //! an infinity would make the floor infinite and pass every sample; the compare below reads it as off
            ymax = max(ymax, abs(v))
        }
    }
    var samples = 0
    var off = 0
    var max_abs = 0.0lf
    for (r0 in [0, (d / 2) & ~7, d - 8]) {
        for (t0 in [0, cnt - 16]) {
            var inscope recs = [uint(r0 * nsb), uint(t0), 16u, 0u]
            var inscope ys : array<float>
            ys |> resize((t0 + 16) * 8)
            k4f16_gemm_oracle(wqh, wsuh, xfh, recs, 1, n, 8, ys)
            for (r in range(16)) {
                for (c in range(8)) {
                    let cpu = ys[(t0 + r) * 8 + c]
                    let gpu = y_gpu[(t0 + r) * d + r0 + c]
                    let diff = is_nan(gpu) || is_nan(cpu) ? INFINITE_DIFF : abs(gpu - cpu)
                    samples++
                    if (!bar_ok(gpu, cpu, 2e-2, 4e-3 * ymax)) {
                        off++
                    }
                    max_abs = max(max_abs, double(diff))
                }
            }
            delete ys
        }
    }
    return (samples = samples, off = off, max_abs = max_abs)
}

//! one line per arm: its best rate, and for a compared arm its distance from the shipped class - bit-exact, within the bound,
//! or OVER it (the exit code); the shipped class's output stays in `y_ref` for the CPU check
def private khr_report(name : string; var raws : array<VkCommandBuffer>; best : array<double>; last_out : uint64; y_bytes : int64; flop : double; var y_ref : array<float>) {
    read_back_y(raws[KHR_ARM_KHR], last_out, y_bytes, y_ref)
    var y_arm : array<float>
    for (v in range(KHR_ARMS)) {
        if (raws[v] == null) {
            print("{name} {KHR_ARM_NAMES[v]}: not run - a whole-tile arm on a partial window\n")
            continue
        }
        let tf = flop / (best[v] * 1000000.0lf)
        var tail = "timing-only"
        if (KHR_ARM_COMPARED[v]) {
            read_back_y(raws[v], last_out, y_bytes, y_arm)
            let hd = held(y_arm, y_ref, KHR_ARM_REL_BOUND)
            tail = compare_words(hd, "khr", "the whole output")
            g_probe_exit = hd.ok ? g_probe_exit : 1
        }
        print("{name} {KHR_ARM_NAMES[v]}: {best[v] / 1000.0lf} ms/dispatch  {tf} TFLOP/s  {tail}\n")
    }
    delete y_arm
}

//! the khrprof mode: one submit per arm - or the one arm named - so a GPU profiler sees a single kernel's dispatches
def private khr_prof_submit(name : string; var raws : array<VkCommandBuffer>) {
    var submitted = 0
    for (v in range(KHR_ARMS)) {
        if (raws[v] != null && (g_prof_arm == "" || strip(KHR_ARM_NAMES[v]) == g_prof_arm)) {
            submit_wait(raws[v])
            submitted++
        }
    }
    let which = g_prof_arm == "" ? "all {KHR_ARMS}" : g_prof_arm
    print("{name}: one submit per arm ({which}), {DISPATCHES} dispatches each\n")
    if (submitted == 0) {
        print("khrprof: no arm named '{g_prof_arm}' - nothing was dispatched\n")
        g_probe_exit = 1
    }
}

[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_khr_shape(name : string; d, n, cnt : int; prof : bool = false) {
    let fmt = int(KqFmt.k4)
    var h <- cm2_shape_host(fmt, d, n, cnt)
    let dv = cm2_shape_dev(fmt, d, n, cnt, h)
    let wq_bytes = dv.wq_bytes
    let ws_bytes = dv.ws_bytes
    let xf_bytes = dv.xf_bytes
    let xq_bytes = dv.xq_bytes
    let axs_bytes = dv.axs_bytes
    let y_bytes = dv.y_bytes
    let wqd = dv.wqd
    let wsd = dv.wsd
    let xfd = dv.xfd
    let xqd = dv.xqd
    let axsd = dv.axsd
    let yd = dv.yd
    let flop = 2.0lf * double(cnt) * double(d) * double(n)
    unsafe {
        let yd2 = dv.yd_b   //! consecutive dispatches alternate outputs, as the served graph overlaps them
        let partial = cnt % MM_TILE != 0
        var raws <- race_arms(KHR_ARMS, n, d, cnt, fmt, yd, yd2, $(v : int) : int {
            let tile = v == KHR_ARM_KQ ? 32 : 128
            return partial && !khr_arm_clamps(v) ? 0 : ((cnt + tile - 1) / tile) * ((d + tile - 1) / tile)
        }, $(v : int; scd : uint64; sc_bytes : int64; y : uint64) : VkDescriptorSet {
            return khr_arm_set(v, fmt, wqd, wsd, scd, xfd, xqd, axsd, y, wq_bytes, ws_bytes, sc_bytes, xf_bytes, xq_bytes, axs_bytes, y_bytes)
        }, @@khr_arm_enc)
        if (prof) {
            khr_prof_submit(name, raws)
        } else {
            var best <- sweep_best_us(raws)
            let last_out = DISPATCHES % 2 == 0 ? yd2 : yd
            var y_ref : array<float>
            khr_report(name, raws, best, last_out, y_bytes, flop, y_ref)
            let cpu = khr_cpu_check(h.wq, h.ws, h.xf, y_ref, d, n, cnt)
            print("{name} khr vs CPU oracle: {cpu.off} of {cpu.samples} sampled outputs off the cell bar, max |diff| {cpu.max_abs:.5f}\n")
            if (cpu.off != 0) {
                g_probe_exit = 1
            }
            delete y_ref
            delete best
        }
        delete raws
    }
    delete h
}

[vk_dispatch(name = "mmqpx_k4", grid = "wgs", params = "wgs : int64")]
class MmqPxK4 : MoeCmBase {
    @ssbo @binding = 0 @readonly wq : array<uint>
    @ssbo @binding = 1 @readonly wsu : array<uint>
    @ssbo @binding = 3 @readonly xqw : array<uint>
    @ssbo @binding = 4 @readonly axs : array<float>
    @workgroup mx4 : uint4[1088]   //! 64 token rows x 16 uint4 chunks, stride 17
    @workgroup mw4 : uint4[544]    //! 32 columns x 16 chunks, stride 17 (the sdot4 tile's staging)
    @workgroup mxs : float[64]
    @workgroup w_dsc : float[256]
    @workgroup w_dmin : float[256]

    //! KqBatchK4.stage_w verbatim: chunk k of column wcol's superblock s, the nibble split at k's half
    def stage_w(wsb0, wcol, nsb, s, word, grp : uint) {
        for (ki in range(2)) {
            let k = word + uint(ki) * 8u
            let bu = k / 2u
            let hh = k % 2u
            var wv = uint4(0u)
            if (wcol < pa.d) {
                let wsb = wsb0 + wcol * nsb + s
                let rb4 = wsb * 32u + bu * 4u
                let r0 = wq[rb4]
                let r1 = wq[rb4 + 1u]
                let r2 = wq[rb4 + 2u]
                let r3 = wq[rb4 + 3u]
                if (hh == 0u) {
                    wv = uint4(r0 & 0x0F0F0F0F, r1 & 0x0F0F0F0F, r2 & 0x0F0F0F0F, r3 & 0x0F0F0F0F)
                } else {
                    wv = uint4((r0 >> 4u) & 0x0F0F0F0F, (r1 >> 4u) & 0x0F0F0F0F,
                        (r2 >> 4u) & 0x0F0F0F0F, (r3 >> 4u) & 0x0F0F0F0F)
                }
            }
            mw4[grp * 17u + k] = wv
        }
    }

    //! KqBatchBase.load_dm verbatim: the d/min pair's planes for (block sblk, column slane)
    def stage_ws(wsb0, wt, nsb, s, tid : uint) {
        let slane = tid % 32u
        let sblk = tid / 32u
        var sa = 0.0
        var sbv = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            let dm = unpackHalf2x16(wsu[wsb * 5u])
            let sc = int((wsu[wsb * 5u + 1u + sblk / 4u] >> ((sblk % 4u) * 8u)) & 0xFF)
            let mn = int((wsu[wsb * 5u + 3u + sblk / 4u] >> ((sblk % 4u) * 8u)) & 0xFF)
            sa = dm.x * float(sc)
            sbv = dm.y * float(mn)
        }
        w_dsc[sblk * 32u + slane] = sa
        w_dmin[sblk * 32u + slane] = sbv
    }

    [spirv_kernel(local_size_x = 64, name = "mmqpx_k4_spv")]
    def run {
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wsb0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let wtiles = (pa.d + 31u) / 32u
        let xt = tix / wtiles
        let wt = tix % wtiles
        let nsb = pa.n / 256u
        let tid = gl_LocalInvocationID.x
        let tg = tid / 4u
        let cg = tid % 4u
        var acc : float[32]
        for [unroll] (i in range(32)) {
            acc[i] = 0.0
        }
        var s = 0u
        while (s < nsb) {
            let xrow = xt * 64u + tid
            for (ki in range(16)) {
                let k = uint(ki)
                var xv = uint4(0u)
                if (xrow < cnt) {
                    let xb4 = ((row0 + xrow) * nsb + s) * 64u + k * 4u
                    xv = uint4(xqw[xb4], xqw[xb4 + 1u], xqw[xb4 + 2u], xqw[xb4 + 3u])
                }
                mx4[tid * 17u + k] = xv
            }
            mxs[tid] = xrow < cnt ? axs[(row0 + xrow) * nsb + s] : 0.0
            for (i in range(4)) {
                let idx = tid + 64u * uint(i)
                stage_w(wsb0, wt * 32u + idx / 8u, nsb, s, idx % 8u, idx / 8u)
                stage_ws(wsb0, wt, nsb, s, idx)
            }
            barrier()
            for (bu in range(8)) {
                let k0 = uint(bu) * 2u
                var xw : uint4[8]
                var bs : int[4]
                for [unroll] (t in range(4)) {
                    let xr = (tg * 4u + uint(t)) * 17u + k0
                    xw[t * 2] = mx4[xr]
                    xw[t * 2 + 1] = mx4[xr + 1u]
                    bs[t] = bsum8(xw[t * 2], xw[t * 2 + 1])
                }
                for [unroll] (c in range(8)) {
                    let col = cg * 8u + uint(c)
                    let w0 = mw4[col * 17u + k0]
                    let w1 = mw4[col * 17u + k0 + 1u]
                    let dsc = w_dsc[uint(bu) * 32u + col]
                    let dmin = w_dmin[uint(bu) * 32u + col]
                    for [unroll] (t in range(4)) {
                        let idot = dot8(w0, w1, xw[t * 2], xw[t * 2 + 1])
                        acc[t * 8 + c] += mxs[tg * 4u + uint(t)] * (dsc * float(idot) - dmin * float(bs[t]))
                    }
                }
            }
            barrier()
            s++
        }
        for [unroll] (t in range(4)) {
            let xrow = xt * 64u + tg * 4u + uint(t)
            for [unroll] (c in range(8)) {
                let col = wt * 32u + cg * 8u + uint(c)
                if (xrow < cnt && col < pa.d) {
                    y[(row0 + xrow) * pa.d + col] = acc[t * 8 + c]
                }
            }
        }
    }
}

[vk_dispatch(name = "mmqpx_k4b", grid = "wgs", params = "wgs : int64")]
class MmqPxK4Blk : MoeCmBase {
    @ssbo @binding = 0 @readonly wq : array<uint>
    @ssbo @binding = 1 @readonly wsu : array<uint>
    @ssbo @binding = 3 @readonly xqw : array<uint>
    @ssbo @binding = 4 @readonly axs : array<float>
    @workgroup bx4 : uint4[128]    //! 64 token rows x one block (2 uint4 chunks)
    @workgroup bw4 : uint4[256]    //! 128 columns x one block
    @workgroup bxs : float[64]
    @workgroup w_dsc : float[128]
    @workgroup w_dmin : float[128]

    [spirv_kernel(local_size_x = 128, name = "mmqpx_k4b_spv")]
    def run {   // nolint:STYLE038 — one measurement body
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let wsb0 = sched[rb]
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let wtiles = (pa.d + 127u) / 128u
        let xt = tix / wtiles
        let wt = tix % wtiles
        let nsb = pa.n / 256u
        let tid = gl_LocalInvocationID.x
        let tg = tid / 8u
        let cg = tid % 8u
        var acc : float[64]
        for [unroll] (i in range(64)) {
            acc[i] = 0.0
        }
        var s = 0u
        while (s < nsb) {
            if (tid < 64u) {
                let xrow = xt * 64u + tid
                bxs[tid] = xrow < cnt ? axs[(row0 + xrow) * nsb + s] : 0.0
            }
            for (bu in range(8)) {
                let k0 = uint(bu) * 2u
                let xrow = xt * 64u + tid / 2u
                var xv = uint4(0u)
                if (xrow < cnt) {
                    let xb4 = ((row0 + xrow) * nsb + s) * 64u + (k0 + tid % 2u) * 4u
                    xv = uint4(xqw[xb4], xqw[xb4 + 1u], xqw[xb4 + 2u], xqw[xb4 + 3u])
                }
                bx4[tid] = xv
                let wcol = wt * 128u + tid
                var w0 = uint4(0u)
                var w1 = uint4(0u)
                var sm = float2(0.0)
                if (wcol < pa.d) {
                    let wsb = wsb0 + wcol * nsb + s
                    let rb4 = wsb * 32u + uint(bu) * 4u
                    let r0 = wq[rb4]
                    let r1 = wq[rb4 + 1u]
                    let r2 = wq[rb4 + 2u]
                    let r3 = wq[rb4 + 3u]
                    w0 = uint4(r0 & 0x0F0F0F0F, r1 & 0x0F0F0F0F, r2 & 0x0F0F0F0F, r3 & 0x0F0F0F0F)
                    w1 = uint4((r0 >> 4u) & 0x0F0F0F0F, (r1 >> 4u) & 0x0F0F0F0F, (r2 >> 4u) & 0x0F0F0F0F, (r3 >> 4u) & 0x0F0F0F0F)
                    sm = k4_scale_min(unpackHalf2x16(wsu[wsb * 5u]), wsu[wsb * 5u + 1u + uint(bu) / 4u], wsu[wsb * 5u + 3u + uint(bu) / 4u], uint(bu))
                }
                bw4[tid * 2u] = w0
                bw4[tid * 2u + 1u] = w1
                w_dsc[tid] = sm.x
                w_dmin[tid] = sm.y
                barrier()
                var xw : uint4[8]
                var bs : int[4]
                for [unroll] (t in range(4)) {
                    let xr = (tg * 4u + uint(t)) * 2u
                    xw[t * 2] = bx4[xr]
                    xw[t * 2 + 1] = bx4[xr + 1u]
                    bs[t] = bsum8(xw[t * 2], xw[t * 2 + 1])
                }
                for [unroll] (c in range(16)) {
                    let col = cg * 16u + uint(c)
                    let wa = bw4[col * 2u]
                    let wb = bw4[col * 2u + 1u]
                    let dsc = w_dsc[col]
                    let dmin = w_dmin[col]
                    for [unroll] (t in range(4)) {
                        let idot = dot8(wa, wb, xw[t * 2], xw[t * 2 + 1])
                        acc[t * 16 + c] += bxs[tg * 4u + uint(t)] * (dsc * float(idot) - dmin * float(bs[t]))
                    }
                }
                barrier()
            }
            s++
        }
        for [unroll] (t in range(4)) {
            let xrow = xt * 64u + tg * 4u + uint(t)
            for [unroll] (c in range(16)) {
                let col = wt * 128u + cg * 16u + uint(c)
                if (xrow < cnt && col < pa.d) {
                    y[(row0 + xrow) * pa.d + col] = acc[t * 16 + c]
                }
            }
        }
    }
}

//! eight sdot4 over one 32-quant block: a column's two staged chunks against a row's two
def dot8(wa, wb, xa, xb : uint4) : int {
    return (sdot4(wa.x, xa.x) + sdot4(wa.y, xa.y) + sdot4(wa.z, xa.z) + sdot4(wa.w, xa.w)
        + sdot4(wb.x, xb.x) + sdot4(wb.y, xb.y) + sdot4(wb.z, xb.z) + sdot4(wb.w, xb.w))
}

def bsum8(xa, xb : uint4) : int {
    return (sdot4(xa.x, 0x01010101) + sdot4(xa.y, 0x01010101) + sdot4(xa.z, 0x01010101) + sdot4(xa.w, 0x01010101)
        + sdot4(xb.x, 0x01010101) + sdot4(xb.y, 0x01010101) + sdot4(xb.z, 0x01010101) + sdot4(xb.w, 0x01010101))
}

[ |> template_struct_instance]
class template MmqPxK4CT {   //! standalone: a harness template cannot derive from the module's plain base
    @ssbo @binding = 0 @role = "alias" @readonly wq : array<uint>
    @ssbo @binding = 1 @role = "alias" @readonly wsu : array<uint>
    @ssbo @binding = 2 sched : array<uint>
    @ssbo @binding = 3 @role = "alias" @readonly xqw : array<uint>
    @ssbo @binding = 4 @role = "alias" @readonly axs : array<float>
    @ssbo @binding = 5 y : array<float>
    @push_constant pa : BatchArgs
    @workgroup bx4 : uint4[128]    //! 64 token rows x one block (2 uint4 chunks)
    @workgroup bw4 : uint4[128]    //! 64 columns x one block
    @workgroup bxs : float[64]
    @workgroup w_dsc : float[64]
    @workgroup w_dmin : float[64]
    @template_constant NOSTAGE : bool = false   //! the compute ceiling: constants in place of the plane reads

    [spirv_kernel(local_size_x = 256)]
    def run {   // nolint:STYLE038 — one measurement body, the register block written out
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let wtiles = (pa.d + 63u) / 64u
        let xt = tix / wtiles
        let wt = tix % wtiles
        let nsb = pa.n / 256u
        let tid = gl_LocalInvocationID.x
        let tg = tid / 16u
        let cg = tid % 16u
        var a00 = 0.0
        var a01 = 0.0
        var a02 = 0.0
        var a03 = 0.0
        var a10 = 0.0
        var a11 = 0.0
        var a12 = 0.0
        var a13 = 0.0
        var a20 = 0.0
        var a21 = 0.0
        var a22 = 0.0
        var a23 = 0.0
        var a30 = 0.0
        var a31 = 0.0
        var a32 = 0.0
        var a33 = 0.0
        var s = 0u
        while (s < nsb) {
            if (tid < 64u) {
                static_if (NOSTAGE) {
                    bxs[tid] = 0.0625
                } else {
                    let xrow = xt * 64u + tid
                    bxs[tid] = xrow < cnt ? axs[(row0 + xrow) * nsb + s] : 0.0
                }
            }
            for (bu in range(8)) {
                if (tid < 128u) {
                    var xv = uint4(0u)
                    static_if (NOSTAGE) {
                        xv = uint4(0x01020304u + s, 0x05060708u, 0x090A0B0Cu, 0x0D0E0F10u + uint(bu))
                    } else {
                        let xrow = xt * 64u + tid / 2u
                        if (xrow < cnt) {
                            let xb4 = ((row0 + xrow) * nsb + s) * 64u + (uint(bu) * 2u + tid % 2u) * 4u
                            xv = uint4(xqw[xb4], xqw[xb4 + 1u], xqw[xb4 + 2u], xqw[xb4 + 3u])
                        }
                    }
                    bx4[tid] = xv
                } else {
                    let ct = tid - 128u
                    var wv = uint4(0u)
                    var sm = float2(0.0)
                    static_if (NOSTAGE) {
                        wv = uint4(0x01020304u + uint(bu), 0x05060708u, 0x090A0B0Cu + s, 0x0D0E0F10u)
                        sm = float2(0.001, 0.0001)
                    } else {
                        let wcol = wt * 64u + ct / 2u
                        if (wcol < pa.d) {
                            let wsb = sched[rb] + wcol * nsb + s
                            let rb4 = wsb * 32u + uint(bu) * 4u
                            let sh = (ct % 2u) * 4u
                            wv = uint4((wq[rb4] >> sh) & 0x0F0F0F0F, (wq[rb4 + 1u] >> sh) & 0x0F0F0F0F, (wq[rb4 + 2u] >> sh) & 0x0F0F0F0F, (wq[rb4 + 3u] >> sh) & 0x0F0F0F0F)
                            sm = k4_scale_min(unpackHalf2x16(wsu[wsb * 5u]), wsu[wsb * 5u + 1u + uint(bu) / 4u], wsu[wsb * 5u + 3u + uint(bu) / 4u], uint(bu))
                        }
                    }
                    bw4[ct] = wv
                    if (ct % 2u == 0u) {
                        w_dsc[ct / 2u] = sm.x
                        w_dmin[ct / 2u] = sm.y
                    }
                }
                barrier()
                let xr = tg * 8u
                let x0a = bx4[xr]
                let x0b = bx4[xr + 1u]
                let x1a = bx4[xr + 2u]
                let x1b = bx4[xr + 3u]
                let x2a = bx4[xr + 4u]
                let x2b = bx4[xr + 5u]
                let x3a = bx4[xr + 6u]
                let x3b = bx4[xr + 7u]
                let b0 = float(bsum8(x0a, x0b))
                let b1 = float(bsum8(x1a, x1b))
                let b2 = float(bsum8(x2a, x2b))
                let b3 = float(bsum8(x3a, x3b))
                let xs0 = bxs[tg * 4u]
                let xs1 = bxs[tg * 4u + 1u]
                let xs2 = bxs[tg * 4u + 2u]
                let xs3 = bxs[tg * 4u + 3u]
                let cr = cg * 8u
                let w0a = bw4[cr]
                let w0b = bw4[cr + 1u]
                let w1a = bw4[cr + 2u]
                let w1b = bw4[cr + 3u]
                let w2a = bw4[cr + 4u]
                let w2b = bw4[cr + 5u]
                let w3a = bw4[cr + 6u]
                let w3b = bw4[cr + 7u]
                let c0 = cg * 4u
                let ws0 = w_dsc[c0]
                let ws1 = w_dsc[c0 + 1u]
                let ws2 = w_dsc[c0 + 2u]
                let ws3 = w_dsc[c0 + 3u]
                let wm0 = w_dmin[c0]
                let wm1 = w_dmin[c0 + 1u]
                let wm2 = w_dmin[c0 + 2u]
                let wm3 = w_dmin[c0 + 3u]
                a00 += xs0 * (ws0 * float(dot8(w0a, w0b, x0a, x0b)) - wm0 * b0)
                a01 += xs0 * (ws1 * float(dot8(w1a, w1b, x0a, x0b)) - wm1 * b0)
                a02 += xs0 * (ws2 * float(dot8(w2a, w2b, x0a, x0b)) - wm2 * b0)
                a03 += xs0 * (ws3 * float(dot8(w3a, w3b, x0a, x0b)) - wm3 * b0)
                a10 += xs1 * (ws0 * float(dot8(w0a, w0b, x1a, x1b)) - wm0 * b1)
                a11 += xs1 * (ws1 * float(dot8(w1a, w1b, x1a, x1b)) - wm1 * b1)
                a12 += xs1 * (ws2 * float(dot8(w2a, w2b, x1a, x1b)) - wm2 * b1)
                a13 += xs1 * (ws3 * float(dot8(w3a, w3b, x1a, x1b)) - wm3 * b1)
                a20 += xs2 * (ws0 * float(dot8(w0a, w0b, x2a, x2b)) - wm0 * b2)
                a21 += xs2 * (ws1 * float(dot8(w1a, w1b, x2a, x2b)) - wm1 * b2)
                a22 += xs2 * (ws2 * float(dot8(w2a, w2b, x2a, x2b)) - wm2 * b2)
                a23 += xs2 * (ws3 * float(dot8(w3a, w3b, x2a, x2b)) - wm3 * b2)
                a30 += xs3 * (ws0 * float(dot8(w0a, w0b, x3a, x3b)) - wm0 * b3)
                a31 += xs3 * (ws1 * float(dot8(w1a, w1b, x3a, x3b)) - wm1 * b3)
                a32 += xs3 * (ws2 * float(dot8(w2a, w2b, x3a, x3b)) - wm2 * b3)
                a33 += xs3 * (ws3 * float(dot8(w3a, w3b, x3a, x3b)) - wm3 * b3)
                barrier()
            }
            s++
        }
        let r0 = xt * 64u + tg * 4u
        let cb = wt * 64u + cg * 4u
        if (r0 < cnt && cb + 3u < pa.d) {   //! the probe shapes are whole tiles
            let yb = (row0 + r0) * pa.d + cb
            y[yb] = a00
            y[yb + 1u] = a01
            y[yb + 2u] = a02
            y[yb + 3u] = a03
            y[yb + pa.d] = a10
            y[yb + pa.d + 1u] = a11
            y[yb + pa.d + 2u] = a12
            y[yb + pa.d + 3u] = a13
            y[yb + 2u * pa.d] = a20
            y[yb + 2u * pa.d + 1u] = a21
            y[yb + 2u * pa.d + 2u] = a22
            y[yb + 2u * pa.d + 3u] = a23
            y[yb + 3u * pa.d] = a30
            y[yb + 3u * pa.d + 1u] = a31
            y[yb + 3u * pa.d + 2u] = a32
            y[yb + 3u * pa.d + 3u] = a33
        }
    }
}

[vk_dispatch(name = "mmqpx_k4c", kernel = "run", grid = "wgs", params = "wgs : int64")]
class MmqPxK4Staged : MmqPxK4CT {
}

[vk_dispatch(name = "mmqpx_k4d", kernel = "run", grid = "wgs", params = "wgs : int64")]
class MmqPxK4Ceil : MmqPxK4CT {
    override NOSTAGE = true
}

def private mmq_arm_set(v, fmt : int; bufs : uint64 const[6]; sizes : int64 const[6]; gbits : uint const[6]) : VkDescriptorSet {
    if (v == 0) {
        return kq_batch_cls_set_for(fmt, false, bufs, sizes, gbits)
    } elif (v == 1) {
        return set_mmqpx_k4(bufs, sizes, gbits)
    } elif (v == 2) {
        return set_mmqpx_k4b(bufs, sizes, gbits)
    } elif (v == 3) {
        return set_mmqpx_k4c(bufs, sizes, gbits)
    }
    return set_mmqpx_k4d(bufs, sizes, gbits)
}

def private mmq_arm_enc(v, fmt : int; raw : VkCommandBuffer; var hz : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; wgs : int64) {
    if (v == 0) {
        kq_batch_cls_enc_for(fmt, false, raw, hz, s, pc, wgs)
    } elif (v == 1) {
        enc_mmqpx_k4(raw, hz, s, pc, wgs)
    } elif (v == 2) {
        enc_mmqpx_k4b(raw, hz, s, pc, wgs)
    } elif (v == 3) {
        enc_mmqpx_k4c(raw, hz, s, pc, wgs)
    } else {
        enc_mmqpx_k4d(raw, hz, s, pc, wgs)
    }
}

[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_mmq_shape(name : string; d, n, cnt : int) {
    let fmt = int(KqFmt.k4)
    let dv = cm2_shape_upload(fmt, d, n, cnt)
    let wq_bytes = dv.wq_bytes
    let ws_bytes = dv.ws_bytes
    let xq_bytes = dv.xq_bytes
    let axs_bytes = dv.axs_bytes
    let y_bytes = dv.y_bytes
    let wqd = dv.wqd
    let wsd = dv.wsd
    let xqd = dv.xqd
    let axsd = dv.axsd
    let yd = dv.yd
    let flop = 2.0lf * double(cnt) * double(d) * double(n)
    unsafe {
        let yd2 = dv.yd_b   //! consecutive dispatches alternate outputs, as the served graph overlaps them
        let vnames = fixed_array("kq    ", "mmq   ", "mmqb  ", "mmqc  ", "mmqd  ")
        let compared = fixed_array(false, true, true, true, false)   //! kq is the reference; the ceiling twin reads constants: timing-only
        var raws <- race_arms(MMQ_ARMS, n, d, cnt, fmt, yd, yd2, $(v : int) : int {
            let ttile = v == 0 ? 32 : 64
            let wtile = v == 2 ? 128 : (v >= 3 ? 64 : 32)
            return ((cnt + ttile - 1) / ttile) * ((d + wtile - 1) / wtile)
        }, $(v : int; scd : uint64; sc_bytes : int64; y : uint64) : VkDescriptorSet {
            return mmq_arm_set(v, fmt, fixed_array(wqd, wsd, scd, xqd, axsd, y), fixed_array(wq_bytes, ws_bytes, sc_bytes, xq_bytes, axs_bytes, y_bytes), fixed_array(1u, 2u, 0u, 4u, 8u, 16u))
        }, @@mmq_arm_enc)
        var best <- sweep_best_us(raws)
        let last_out = DISPATCHES % 2 == 0 ? yd2 : yd
        var y_ref : array<float>
        read_back_y(raws[0], last_out, y_bytes, y_ref)
        var y_arm : array<float>
        for (v in range(MMQ_ARMS)) {
            let tf = flop / (best[v] * 1000000.0lf)
            var tail = "timing-only"
            if (compared[v]) {
                read_back_y(raws[v], last_out, y_bytes, y_arm)
                tail = "max rel diff {max_rel_diff(y_arm, y_ref):.5f} vs kq"
            }
            print("{name} {vnames[v]}: {best[v] / 1000.0lf} ms/dispatch  {tf} TFLOP/s  {tail}\n")
        }
        delete y_ref
        delete y_arm
        delete best
        delete raws
    }
}

// k6 (Q6_K) cm2 decode-in-load vs the serving kq tile - same instrument as run_k4_shape;
// bisect adds the k6px decode-spelling variants
[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_k6_shape(name : string; d, n, cnt : int; bisect : bool = false) {
    let fmt = int(KqFmt.k6)
    let dv = cm2_shape_upload(fmt, d, n, cnt)
    run_kq_role_arms(fmt, "k6", name, dv, d, n, cnt)
    if (!bisect) return
    let flop = 2.0lf * double(cnt) * double(d) * double(n)
    let vnames = fixed_array("xnil ", "xflat", "xql  ", "xpair", "xpr16")   // the shipped k6 decode IS the sfix spelling the bisect ended on
    let wgs = ((cnt + 255) / 256) * ((d + 127) / 128)
    let sched = one_region_sched(cnt, wgs)
    let bufs = fixed_array(dv.wqd, dv.wsd, sched.buf, dv.xfd, dv.yd)
    let sizes = fixed_array(dv.wq_bytes, dv.ws_bytes, sched.bytes, dv.xf_bytes, dv.y_bytes)
    let gbits = fixed_array(1u, 2u, 0u, 4u, 16u)
    for (v in range(5)) {
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u)
        let us = timed_chain() $(raw; var hz) {
            for (_k in range(DISPATCHES)) {
                if (v == 0) {
                    var s = set_k6px_nil(bufs, sizes, gbits)
                    enc_k6px_nil(raw, hz, s, pc, int64(wgs))
                } elif (v == 1) {
                    var s = set_k6px_flat(bufs, sizes, gbits)
                    enc_k6px_flat(raw, hz, s, pc, int64(wgs))
                } elif (v == 2) {
                    var s = set_k6px_ql(bufs, sizes, gbits)
                    enc_k6px_ql(raw, hz, s, pc, int64(wgs))
                } elif (v == 3) {
                    var s = set_k6px_pair(bufs, sizes, gbits)
                    enc_k6px_pair(raw, hz, s, pc, int64(wgs))
                } else {
                    var s = set_k6px_pair16(bufs, sizes, gbits)
                    enc_k6px_pair16(raw, hz, s, pc, int64(wgs))
                }
            }
        }
        print("{name} {vnames[v]}: {us / 1000.0lf} ms/dispatch  {flop / (us * 1000000.0lf)} TFLOP/s  timing-only\n")
    }
}

// two warmup submits (pipeline compile + clocks settle), then the timed window
def private usec_per_dispatch(var raw : VkCommandBuffer; dispatches : int = DISPATCHES) : double => submit_avg_us(raw, SUBMITS, dispatches, 2)

//! a fresh command `rec` records, timed as `usec_per_dispatch` times one over `dispatches` dispatches a submit
def private timed_chain(dispatches : int; rec : block<(raw : VkCommandBuffer; var hz : VkHaz) : void>) : double => time_chain(SUBMITS, dispatches, 2, rec)

//! `timed_chain` over DISPATCHES dispatches a submit
def private timed_chain(rec : block<(raw : VkCommandBuffer; var hz : VkHaz) : void>) : double => time_chain(SUBMITS, DISPATCHES, 2, rec)

//! `with_sdot4_mm` off skips the sdot4 mm tile (the row a shape's cm2 question does not need)
//! `i8` times the int8 KHR tile alone (`q8_batch_cmi8_cls`: a subgroup a 16 x 16 tile over unstaged s8 loads, 32 k a product, the
//! rows padded to its 32-token tiles) - what an int8 rows leaf would cost the plane
def private run_shape(name : string; d, n, cnt : int; with_sdot4_mm : bool = true; i8 : bool = false) {   // nolint:STYLE038 — one linear measurement sweep
    let nbb = n / 32
    let rows = i8 ? ((cnt + 31) / 32) * 32 : cnt
    let wtiles = (d + MM_TILE - 1) / MM_TILE
    let wgs = i8 ? (rows / 32) * ((d + 31) / 32) : ((cnt + MM_TILE - 1) / MM_TILE) * wtiles
    let totblk = d * nbb
    var b : ShapeBufs
    b.wq |> reserve(totblk * 8)   // the 27B's planes pass the unreserved growth cap
    fill_fixture(b, totblk, rows, nbb)
    let wq_bytes = int64(totblk) * 32l
    let ws_bytes = int64(totblk) * 2l
    let xq_bytes = int64(rows * nbb) * 32l
    let xs_bytes = int64(rows * nbb) * 4l
    let xf_bytes = int64(rows * nbb) * 64l
    let xf_dev_bytes = int64((rows + READ_SLACK) * nbb) * 64l   // the m stamp loads a partial last column unclamped: the feed carries the slack rows
    let y_bytes = int64(rows * d) * 4l
    let wqd = make_device_buf(wq_bytes)
    let wsd = make_device_buf(ws_bytes)
    let xqd = make_device_buf(xq_bytes)
    let xsd = make_device_buf(xs_bytes)
    let xfd = make_device_buf(xf_dev_bytes)
    let yd = make_device_buf(y_bytes)
    var per_us : double
    var cm2l_us = 0.0lf
    var cm2m_us = 0.0lf
    let lwgs = ((cnt + 255) / 256) * ((d + 127) / 128)
    let mwgs = ((cnt + 127) / 128) * ((d + 127) / 128)
    unsafe {
        upload_region_at(wqd, 0l, addr<uint8 const?>(b.wq[0]), wq_bytes)
        upload_region_at(wsd, 0l, addr<uint8 const?>(b.ws[0]), ws_bytes)
        upload_region_at(xqd, 0l, addr<uint8 const?>(b.xq[0]), xq_bytes)
        upload_region_at(xsd, 0l, addr<uint8 const?>(b.xs[0]), xs_bytes)
        upload_region_at(xfd, 0l, addr<uint8 const?>(b.xf[0]), xf_bytes)
        let sched = one_region_sched(rows, wgs)
        let scd = sched.buf
        let sc_bytes = sched.bytes
        let bufs = fixed_array(wqd, wsd, scd, xqd, xsd, yd)
        let sizes = fixed_array(wq_bytes, ws_bytes, sc_bytes, xq_bytes, xs_bytes, y_bytes)
        let gbits = fixed_array(1u, 2u, 0u, 4u, 8u, 16u)
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u)
        if (i8) {
            var sci = set_q8_batch_cmi8_cls(bufs, sizes, gbits)
            per_us = timed_chain() $(raw; var hz) {
                for (_k in range(DISPATCHES)) {
                    enc_q8_batch_cmi8_cls(raw, hz, sci, pc, int64(wgs))
                }
            }
        } elif (with_sdot4_mm) {
            var sc = set_q8_batch_mm_a_cls(bufs, sizes, gbits)
            per_us = timed_chain() $(raw; var hz) {
                for (_k in range(DISPATCHES)) {
                    enc_q8_batch_mm_a_cls(raw, hz, sc, pc, int64(wgs))
                }
            }
        }
        if (!i8 && g_gpu.coopmat_mode == COOPMAT_CM2) {
            // the cm2 tiles at the serving no-split config (f16-fed, decode-in-load); off cm2 mode the device enabled no cm2 extension
            let cbufs = fixed_array(wqd, wsd, scd, xfd, yd)
            let csizes = fixed_array(wq_bytes, ws_bytes, sc_bytes, xf_dev_bytes, y_bytes)
            let cgbits = fixed_array(1u, 2u, 0u, 4u, 16u)
            var scl = set_q8_batch_cm2l_cls(cbufs, csizes, cgbits)
            var rawl = alloc_cmd()
            record_cmd(rawl, false) $(r; var hzl) {
                for (_k in range(DISPATCHES)) {
                    enc_q8_batch_cm2l_cls(r, hzl, scl, pc, int64(lwgs))
                }
            }
            var scm = set_q8_batch_cm2m_cls(cbufs, csizes, cgbits)
            var rawm = alloc_cmd()
            record_cmd(rawm, false) $(r; var hzm) {
                for (_k in range(DISPATCHES)) {
                    enc_q8_batch_cm2m_cls(r, hzm, scm, pc, int64(mwgs))
                }
            }
            var lm <- [rawl, rawm]
            let best <- sweep_best_us(lm)   // the two columns are a race: their rounds alternate, each figure its best round
            cm2l_us = best[0]
            cm2m_us = best[1]
        }
    }
    let flop = 2.0lf * double(rows) * double(d) * double(n)
    if (i8) {
        print("{name}: d={d} K={n} cnt={cnt} (tiles of {rows}) wgs={wgs}  {per_us} us/dispatch  the int8 KHR tile  timing-only\n")
    } elif (with_sdot4_mm) {
        let tflops = flop / (per_us * 1000000.0lf)
        let ms = per_us / 1000.0lf
        print("{name}: d={d} K={n} cnt={cnt} wgs={wgs}  {ms} ms/dispatch  {tflops} TFLOP/s  timing-only\n")
    } else {
        print("{name}: d={d} K={n} cnt={cnt}  the cm2 stamps alone\n")
    }
    if (cm2l_us > 0.0lf) {
        let ltf = flop / (cm2l_us * 1000000.0lf)
        let mtf = flop / (cm2m_us * 1000000.0lf)
        print("{name}: cm2l wgs={lwgs}  {cm2l_us / 1000.0lf} ms/dispatch  {ltf} TFLOP/s  timing-only\n")
        print("{name}: cm2m wgs={mwgs}  {cm2m_us / 1000.0lf} ms/dispatch  {mtf} TFLOP/s  timing-only\n")
    }
    delete b
}

//! the cm2 l and m stamps - or, under `khr`, the KHR kq tile - under a split-k of `nsplit` (the GEMM alone: the partial planes land), then the reduce and the chained pair
def private run_shape_split(name : string; d, n, cnt, nsplit : int; khr : bool = false) {
    let nbb = n / 32
    let rows = cnt
    let totblk = d * nbb
    var b : ShapeBufs
    fill_fixture(b, totblk, rows, nbb)
    let wq_bytes = int64(totblk) * 32l
    let ws_bytes = int64(totblk) * 2l
    let xf_bytes = int64(rows * nbb) * 64l
    let xf_dev_bytes = int64((rows + READ_SLACK) * nbb) * 64l   // the m stamp loads a partial last column unclamped: the feed carries the slack rows
    let y_bytes = int64(nsplit) * int64(rows * d) * 4l
    let wqd = make_device_buf(wq_bytes)
    let wsd = make_device_buf(ws_bytes)
    let xfd = make_device_buf(xf_dev_bytes)
    let yd = make_device_buf(y_bytes)
    let mwgs = ((cnt + 127) / 128) * ((d + 127) / 128) * nsplit
    let lwgs = khr ? mwgs : ((cnt + 255) / 256) * ((d + 127) / 128) * nsplit   //! the KHR tile has the m column's 128-token geometry
    let ck = ((n + nsplit - 1) / nsplit + 255) & ~255   // the 256-aligned chunk the serving pick takes
    if (ck * (nsplit - 1) >= n) {   //! a chunk that starts past K: the serving pick sheds the split, and a tile handed one never finishes
        print("{name} split{nsplit} (chunk {ck}): the last chunk starts past K {n} - the pick sheds this split, skipped\n")
        delete b
        return
    }
    var cm2l_us, cm2m_us, red_us, chain_us : double
    unsafe {
        upload_region_at(wqd, 0l, addr<uint8 const?>(b.wq[0]), wq_bytes)
        upload_region_at(wsd, 0l, addr<uint8 const?>(b.ws[0]), ws_bytes)
        upload_region_at(xfd, 0l, addr<uint8 const?>(b.xf[0]), xf_bytes)
        let sched = one_region_sched(cnt, lwgs)   // the tile reads its split plane and tile off its own workgroup id
        let scd = sched.buf
        let sc_bytes = sched.bytes
        let cbufs = fixed_array(wqd, wsd, scd, xfd, yd)
        let csizes = fixed_array(wq_bytes, ws_bytes, sc_bytes, xf_dev_bytes, y_bytes)
        let cgbits = fixed_array(1u, 2u, 0u, 4u, 16u)
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u, ksplit = uint(ck))
        if (khr) {
            verify(ensure_q8_batch_khr_cls(), "the q8 KHR kq tile's probe pipeline must engage")
            var sck = set_q8_batch_khr_cls(cbufs, csizes, cgbits)
            cm2l_us = timed_chain() $(rawk; var hzk) {
                for (_k in range(DISPATCHES)) {
                    enc_q8_batch_khr_cls(rawk, hzk, sck, pc, int64(lwgs))
                }
            }
            let tr = time_split_reduce(yd, y_bytes, rows, d, nsplit, sck, pc, lwgs)
            red_us = tr.red
            chain_us = tr.chain
        } else {
            var scl = set_q8_batch_cm2l_cls(cbufs, csizes, cgbits)
            var rawl = alloc_cmd()
            record_cmd(rawl, false) $(r; var hzl) {
                for (_k in range(DISPATCHES)) {
                    enc_q8_batch_cm2l_cls(r, hzl, scl, pc, int64(lwgs))
                }
            }
            var scm = set_q8_batch_cm2m_cls(cbufs, csizes, cgbits)
            var rawm = alloc_cmd()
            record_cmd(rawm, false) $(r; var hzm) {
                for (_k in range(DISPATCHES)) {
                    enc_q8_batch_cm2m_cls(r, hzm, scm, pc, int64(mwgs))
                }
            }
            var lm <- [rawl, rawm]
            let best <- sweep_best_us(lm)   // the two columns are a race: their rounds alternate, each figure its best round
            cm2l_us = best[0]
            cm2m_us = best[1]
            let tr = time_split_reduce(yd, y_bytes, rows, d, nsplit, scl, pc, lwgs)
            red_us = tr.red
            chain_us = tr.chain
        }
    }
    let flop = 2.0lf * double(rows) * double(d) * double(n)
    if (khr) {
        print("{name} khr split{nsplit} (chunk {ck}): khr wgs={lwgs}  {cm2l_us / 1000.0lf} ms/dispatch  {flop / (cm2l_us * 1000000.0lf)} TFLOP/s  timing-only\n")
    } else {
        print("{name} split{nsplit} (chunk {ck}): cm2l wgs={lwgs}  {cm2l_us / 1000.0lf} ms/dispatch  {flop / (cm2l_us * 1000000.0lf)} TFLOP/s  timing-only\n")
        print("{name} split{nsplit} (chunk {ck}): cm2m wgs={mwgs}  {cm2m_us / 1000.0lf} ms/dispatch  {flop / (cm2m_us * 1000000.0lf)} TFLOP/s  timing-only\n")
    }
    print("{name} split{nsplit} (chunk {ck}): reduce {red_us} us, {khr ? "tile" : "l"} + reduce chained {chain_us} us  timing-only\n")
    delete b
}

//! the kq cm2 l and m stamps under `nsplit` 256-aligned k chunks, one dispatch at a time (a heavy decode's single-dispatch latency, the chain's cost), then the l stamp chained into its reduce
def private run_kq_shape_split(fmt : int; name : string; d, n, cnt, nsplit : int) {
    let ck = nsplit > 1 ? ((n + nsplit - 1) / nsplit + 255) & ~255 : n
    if (nsplit > 1 && ck * (nsplit - 1) >= n) {
        print("{name} split{nsplit} (chunk {ck}): the last chunk starts past K {n} - skipped\n")
        return
    }
    let dv = cm2_shape_upload(fmt, d, n, cnt)
    let y_bytes = int64(nsplit) * int64(cnt * d) * 4l
    let yd = make_device_buf(y_bytes)
    let flop = 2.0lf * double(cnt) * double(d) * double(n)
    var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u, ksplit = nsplit > 1 ? uint(ck) : 0u)
    var lus = 0.0lf
    var mus = 0.0lf
    var chain = 0.0lf
    var lwgs = 0
    for (v in range(2)) {
        let ttile = v == 0 ? 256 : 128
        let wgs = ((cnt + ttile - 1) / ttile) * ((d + 127) / 128) * nsplit
        let sc = one_region_sched(cnt, wgs)
        var s = cm2_cls_set(fmt, int64(ttile), fixed_array(dv.wqd, dv.wsd, sc.buf, dv.xfd, yd),
            fixed_array(dv.wq_bytes, dv.ws_bytes, sc.bytes, dv.xf_bytes, y_bytes), fixed_array(1u, 2u, 0u, 4u, 16u))
        let us = timed_chain() $(raw; var hz) {
            for (_k in range(DISPATCHES)) {
                cm2_cls_enc(fmt, int64(ttile), raw, hz, s, pc, int64(wgs))
            }
        }
        if (v == 0) {
            lus = us
            lwgs = wgs
            chain = time_split_reduce(yd, y_bytes, cnt, d, nsplit, s, pc, wgs, fmt, 256l).chain
        } else {
            mus = us
        }
    }
    print("{name} split{nsplit} (chunk {ck}): cm2l wgs={lwgs}  {lus} us  {flop / (lus * 1000000.0lf)} TFLOP/s | cm2m {mus} us  {flop / (mus * 1000000.0lf)} TFLOP/s | l + reduce chained {chain} us | timing-only, one dispatch at a time\n")
}

//! the split-k reduce over `nsplit` partial planes in `yd`: alone, then behind the l GEMM in one command buffer (the hazard rail's barrier between them, as the chain pays); us a dispatch (a pair, chained)
def private time_split_reduce(yd : uint64; y_bytes : int64; rows, d, nsplit : int; var scl : VkDescriptorSet; var pc : BatchArgs; lwgs : int; fmt : int = 0; tc : int64 = 256l) : tuple<red : double; chain : double> {
    verify(ensure_splitk_reduce_cls(), "the split-k reduce's probe pipeline must engage")
    let out_bytes = int64(rows * d) * 4l
    let outd = make_device_buf(out_bytes)
    var sr = set_splitk_reduce_cls(fixed_array(yd, outd), fixed_array(y_bytes, out_bytes), fixed_array(16u, 32u))
    var pcr = SkRedArgs(nelem = uint(rows * d), k = uint(nsplit))
    let rwgs = int64(rows * d + 1023) / 1_024l
    let red = timed_chain() $(rawr; var hzr) {
        for (_k in range(DISPATCHES)) {
            enc_splitk_reduce_cls(rawr, hzr, sr, pcr, rwgs)
        }
    }
    let chain = timed_chain() $(rawc; var hzc) {
        for (_k in range(DISPATCHES)) {
            cm2_cls_enc(fmt, tc, rawc, hzc, scl, pc, int64(lwgs))
            enc_splitk_reduce_cls(rawc, hzc, sr, pcr, rwgs)
        }
    }
    return (red = red, chain = chain)
}

// ===== the last-arriving-workgroup hand-off (arg "lastwg") =====
// An f32 row GEMV (a subgroup a row, eight rows a workgroup) whose workgroups each write their rows of y; under LASTWG
// every workgroup publishes its rows (memoryBarrierBuffer) and bumps a counter, and the one that arrives last runs the
// row epilogue itself - the residual add, the rms norm and the normed row the next GEMV reads - so the chain is one
// dispatch a step where the split form is the GEMV then `cls_ar`, a dependent-dispatch hop between. Both forms chain
// their steps through the normed row; the probe times a step of each and checks the two forms' rows agree.
struct PxLwArgs {
    n : uint
    d : uint
    eps : float
}

[ |> template_struct_instance]
class template PxLwGemvT {
    @template_constant LASTWG : bool = false
    @ssbo @binding = 0 @readonly w : array<float>    // the plane, [d x n]
    @ssbo @binding = 1 xn : array<float>             // the normed row the GEMV reads (and, last, writes)
    @ssbo @binding = 2 @coherent y : array<float>    // the rows out: the last workgroup reads every other's
    @ssbo @binding = 3 cnt : array<uint>             // the arrival counter, reset by the last workgroup
    @ssbo @binding = 4 xres : array<float>           // the residual row the epilogue adds y into
    @ssbo @binding = 5 @readonly wn : array<float>   // the norm weights
    @push_constant pa : PxLwArgs
    @workgroup last : uint[1]
    @workgroup part : float[8]   //! no row stash: a 32 KB workgroup array would cap the GEMV's resident workgroups; the epilogue re-reads its own residual writes

    [spirv_kernel(local_size_x = 256)]
    def run {
        let r = gl_WorkGroupID.x * gl_NumSubgroups + gl_SubgroupID
        if (r < pa.d) {
            var acc = 0.0
            var i = gl_SubgroupInvocationID
            while (i < pa.n) {
                acc += w[r * pa.n + i] * xn[i]
                i += gl_SubgroupSize
            }
            let s = subgroupAdd(acc)
            if (subgroupElect()) {
                y[r] = s
            }
        }
        static_if (LASTWG) {
            let tid = gl_LocalInvocationID.x
            memoryBarrierBuffer()
            barrier()
            if (tid == 0u) {
                last[0] = atomicAdd(cnt[0], 1u)
            }
            barrier()
            if (last[0] + 1u == gl_NumWorkGroups.x) {
                memoryBarrierBuffer()
                var ss = 0.0
                var k = tid
                while (k < pa.d) {
                    let v = xres[k] + y[k]
                    xres[k] = v
                    ss += v * v
                    k += 256u
                }
                let sg = subgroupAdd(ss)
                if (gl_SubgroupInvocationID == 0u) {
                    part[gl_SubgroupID] = sg
                }
                barrier()
                var tot = 0.0
                var sgi = 0u
                while (sgi < gl_NumSubgroups) {
                    tot += part[sgi]
                    sgi++
                }
                let inv = 1.0 / sqrt(tot / float(pa.d) + pa.eps)
                k = tid
                while (k < pa.d) {
                    xn[k] = wn[k] * (xres[k] * inv)
                    k += 256u
                }
                if (tid == 0u) {
                    cnt[0] = 0u
                }
            }
        }
    }
}

[vk_dispatch(name = "px_lw_gemv", grid = "wgs", params = "wgs : int64")]
class PxLwGemv : PxLwGemvT {}

[vk_dispatch(name = "px_lw_gemv_last", grid = "wgs", params = "wgs : int64")]
class PxLwGemvLast : PxLwGemvT {
    override LASTWG = true
}

//! one square row width: the split chain (GEMV, then `cls_ar` over y into the normed row) against the fused one, a step
//! of each timed over the chained dispatches, the two forms' normed rows compared after the same number of steps
def private run_lastwg(dim : int) {   // nolint:STYLE038 — one linear measurement body
    let nb = int64(dim) * 4l
    let w_bytes = int64(dim) * int64(dim) * 4l
    let wd = make_device_buf(w_bytes)
    let wnd = make_device_buf(nb)
    var wh, wnh : array<float>
    var x0 <- row_fill(dim, 1, 0, 0.001, -0.5, 17)
    wh |> resize(dim * dim)
    wnh |> resize(dim)
    for (i in range(dim * dim)) {
        wh[i] = (float(hash_word(uint(i) + 3u) % 2001u) - 1000.0) * 0.00005 / float(dim) * 1152.0
    }
    for (i in range(dim)) {
        wnh[i] = 0.9 + 0.2 * float(i % 7) / 7.0
    }
    unsafe {
        upload_region_at(wd, 0l, addr<uint8 const?>(wh[0]), w_bytes)
        upload_region_at(wnd, 0l, addr<uint8 const?>(wnh[0]), nb)
    }
    let wgs = (int64(dim) + 4l * g_gpu.rows_per_wg - 1l) / (4l * g_gpu.rows_per_wg)
    var pc = PxLwArgs(n = uint(dim), d = uint(dim), eps = 1.0e-6)
    var pca = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = 0u, eps = 1.0e-6, ascale = 1.0)
    var out_split, out_fused : array<float>
    out_split |> resize(dim)
    out_fused |> resize(dim)
    var us_split = 0.0lf
    var us_fused = 0.0lf
    var cnt_after = 0u
    for (form in range(2)) {
        // fresh state a form: xn = xres = x0, y and the counter zero
        let xnd = make_device_buf(nb)
        let xresd = make_device_buf(nb)
        let yd = make_device_buf(nb)
        let cntd = make_device_buf(16l)
        var inscope zero : array<uint>
        zero |> resize(4)
        var host = make_host_buf(nb + 16l, true, [cached = true])
        unsafe {
            upload_region_at(xnd, 0l, addr<uint8 const?>(x0[0]), nb)
            upload_region_at(xresd, 0l, addr<uint8 const?>(x0[0]), nb)
            upload_region_at(yd, 0l, addr<uint8 const?>(x0[0]), nb)
            upload_region_at(cntd, 0l, addr<uint8 const?>(zero[0]), 16l)
        }
        let us = timed_chain() $(raw; var hz) {   //! per step: the split form's step is two dispatches
            if (form == 0) {
                var sg = set_px_lw_gemv(fixed_array(wd, xnd, yd, cntd, xresd, wnd), fixed_array(w_bytes, nb, nb, 16l, nb, nb),
                    fixed_array(0u, 1u, 2u, 0u, 0u, 0u))
                var sa = set_cls_ar(fixed_array(xresd, yd, wnd, xnd), fixed_array(nb, nb, nb, nb), fixed_array(4u, 2u, 0u, 1u))
                for (_k in range(DISPATCHES)) {
                    enc_px_lw_gemv(raw, hz, sg, pc, wgs)
                    enc_cls_ar(raw, hz, sa, pca, 1l)
                }
            } else {
                var sf = set_px_lw_gemv_last(fixed_array(wd, xnd, yd, cntd, xresd, wnd), fixed_array(w_bytes, nb, nb, 16l, nb, nb),
                    fixed_array(0u, 1u, 2u, 8u, 4u, 0u))
                for (_k in range(DISPATCHES)) {
                    enc_px_lw_gemv_last(raw, hz, sf, pc, wgs)
                }
            }
        }
        var rawc = alloc_cmd()
        let begin = VkCommandBufferBeginInfo()
        vk_check(vkBeginCommandBuffer(rawc, begin), null)
        var hc : VkHaz
        vhz_dep(rawc, hc, 1u | 8u, 0u, true)
        cmd_copy_whole(rawc, xnd, host.buf, nb)
        cmd_copy_range(rawc, cntd, 0l, host.buf, nb, 16l)
        vk_check(vkEndCommandBuffer(rawc), null)
        submit_wait(rawc)
        unsafe {
            if (form == 0) {
                memcpy(addr<void?>(out_split[0]), host.mapped, nb)
                us_split = us
            } else {
                memcpy(addr<void?>(out_fused[0]), host.mapped, nb)
                us_fused = us
                cnt_after = *reinterpret<uint?>(intptr(host.mapped) + uint64(nb))
            }
        }
        delete zero
    }
    var maxd = 0.0
    var maxa = 0.0
    for (i in range(dim)) {
        maxd = max(maxd, abs(out_split[i] - out_fused[i]))
        maxa = max(maxa, abs(out_split[i]))
    }
    let bound = 2.0e-3 * maxa   //! the two forms sum the same row in a different order
    if (maxd > bound) {
        g_probe_exit = 1
    }
    print("lastwg dim={dim} wgs={wgs}: split (GEMV + cls_ar) {us_split} us/step, fused (last workgroup's epilogue) {us_fused} us/step; rows max |diff| {maxd} {maxd <= bound ? "within" : "PAST"} the bound {bound}, counter after {cnt_after}\n")
    delete wh
    delete wnh
    delete x0
    delete out_split
    delete out_fused
}

//! the add + rms rows `dim` wide on the device - the residual x, the partner a, the norm row wn and the output y - the first
//! three uploaded with one ramp
def private row_kernel_planes(dim : int) : tuple<xd : uint64; ad : uint64; wnd : uint64; yd : uint64> {
    let nb = int64(dim) * 4l
    let xd = make_device_buf(nb)
    let ad = make_device_buf(nb)
    let wnd = make_device_buf(nb)
    var ones <- row_fill(dim, 1, 0, 0.001, -0.5, 17)
    unsafe {
        upload_region_at(xd, 0l, addr<uint8 const?>(ones[0]), nb)
        upload_region_at(ad, 0l, addr<uint8 const?>(ones[0]), nb)
        upload_region_at(wnd, 0l, addr<uint8 const?>(ones[0]), nb)
    }
    delete ones
    return (xd = xd, ad = ad, wnd = wnd, yd = make_device_buf(nb))
}

// ===== the dependent-dispatch gap by barrier form (arg "barform") =====
//! `cls_ar` chained through hand-placed barriers of five forms - the hazard rail's (a global memory barrier, compute and
//! transfer stages both ways), compute-only stages, shader access bits alone, a buffer memory barrier on the row, an
//! execution-only barrier (no memory barrier: the visibility test, not a serving form) - and the dependent chain with
//! no barrier at all (the wrong-but-fast floor), each timed a dispatch
def private run_barrier_forms(dim : int) {
    let nb = int64(dim) * 4l
    let rk = row_kernel_planes(dim)
    let xd = rk.xd
    let ad = rk.ad
    let wnd = rk.wnd
    let yd = rk.yd
    var pc = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = 0u, eps = 1.0e-6, ascale = 1.0)
    let names = fixed_array("rail (global, compute+transfer)", "global, compute only", "global, shader bits only", "buffer barrier on the row", "execution only", "no barrier")
    for (form in range(6)) {
        var sc = set_cls_ar(fixed_array(xd, ad, wnd, yd), fixed_array(nb, nb, nb, nb), fixed_array(0u, 0u, 0u, 0u))   //! the rail sees no bits: the barriers below are the probe's own
        let us = timed_chain() $(raw; var hz) {
            for (_k in range(DISPATCHES)) {
                enc_cls_ar(raw, hz, sc, pc, 1l)
                probe_barrier(raw, form, xd, nb)
            }
        }
        print("barform dim={dim} {names[form]}: cls_ar {us} us/dispatch | timing-only\n")
    }
}

//! one barrier of the form `form` after a dispatch that wrote `buf`
def private probe_barrier(raw : VkCommandBuffer; form : int; buf : uint64; bytes : int64) {
    if (form == 5) {
        return
    }
    var sstage, dstage : VkPipelineStageFlags
    sstage.compute_shader = true
    dstage.compute_shader = true
    if (form == 0) {
        sstage.transfer = true
        dstage.transfer = true
    }
    let dflags : VkDependencyFlags
    unsafe {
        if (form == 4) {
            vkCmdPipelineBarrier(raw, sstage, dstage, dflags, 0u, null, 0u, null, 0u, null)
            return
        }
        if (form == 3) {
            var bb = VkBufferMemoryBarrier()
            bb.srcAccessMask.shader_write = true
            bb.dstAccessMask.shader_read = true
            bb.dstAccessMask.shader_write = true
            bb.srcQueueFamilyIndex = 0xFFFFFFFFu
            bb.dstQueueFamilyIndex = 0xFFFFFFFFu
            bb.buffer = reinterpret<VkBuffer>(buf)
            bb.offset = 0ul
            bb.size = uint64(bytes)
            vkCmdPipelineBarrier(raw, sstage, dstage, dflags, 0u, null, 1u, addr(bb), 0u, null)
            return
        }
        var mb = VkMemoryBarrier()
        mb.srcAccessMask.shader_write = true
        mb.dstAccessMask.shader_read = true
        mb.dstAccessMask.shader_write = true
        if (form == 0) {
            mb.srcAccessMask.transfer_write = true
            mb.dstAccessMask.transfer_read = true
            mb.dstAccessMask.transfer_write = true
        }
        vkCmdPipelineBarrier(raw, sstage, dstage, dflags, 1u, addr(mb), 0u, null, 0u, null)
    }
}

//! the token command's small-kernel floor: the add+rms step (`cls_ar`) and its fused requant twin (`cls_ar_rq_b`) at
//! a row width, 64 dispatches chained through the hazard rail (each reads what the last wrote, a barrier between)
//! against the same 64 with no dependency declared - the per-dispatch cost of a one-workgroup row kernel, with
//! and without the barrier
def private run_small_kernels(dim : int) {
    let nb = int64(dim) * 4l
    let rk = row_kernel_planes(dim)
    let xd = rk.xd
    let ad = rk.ad
    let wnd = rk.wnd
    let yd = rk.yd
    let xqd = make_device_buf(int64(dim))
    let xsd = make_device_buf(int64(dim / 32) * 4l)
    verify(ensure_cls_ar() && ensure_cls_ar_rq_b(), "the add+rms class rails must engage")
    var pc = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = 0u, eps = 1.0e-6, ascale = 1.0)
    for (dep in range(2)) {
        let bit = dep == 1 ? 1u : 0u   //! the dependency: x read and written by every dispatch, so the rail barriers between them
        var sc = set_cls_ar(fixed_array(xd, ad, wnd, yd), fixed_array(nb, nb, nb, nb), fixed_array(bit, 0u, 0u, 2u * bit))
        let us = timed_chain() $(raw; var hz) {
            for (_k in range(DISPATCHES)) {
                enc_cls_ar(raw, hz, sc, pc, 1l)
            }
        }
        var scq = set_cls_ar_rq_b(fixed_array(xd, ad, wnd, xqd, xsd), fixed_array(nb, nb, nb, int64(dim), int64(dim / 32) * 4l), fixed_array(bit, 0u, 0u, 2u * bit, 2u * bit))
        let usq = timed_chain() $(rawq; var hzq) {
            for (_k in range(DISPATCHES)) {
                enc_cls_ar_rq_b(rawq, hzq, scq, pc, 1l)
            }
        }
        print("small dim={dim} {dep == 1 ? "chained (barrier between)" : "independent"}: cls_ar {us} us/dispatch, cls_ar_rq_b {usq} us/dispatch | timing-only\n")
    }
}

// the decode-cost bisect: the shipped cm2l against the three probe variants, one shape
[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_cm2x_shape(name : string; d, n, cnt : int) {   // nolint:STYLE038 — one linear measurement sweep
    let nbb = n / 32
    let rows = cnt
    let totblk = d * nbb
    var b : ShapeBufs
    fill_fixture(b, totblk, rows, nbb)
    let wq_bytes = int64(totblk) * 32l
    let ws_bytes = int64(totblk) * 2l
    let xf_bytes = int64(rows * nbb) * 64l
    let y_bytes = int64(rows * d) * 4l
    let wqd = make_device_buf(wq_bytes)
    let wsd = make_device_buf(ws_bytes)
    let xfd = make_device_buf(xf_bytes)
    let yd = make_device_buf(y_bytes)
    let lwgs = ((cnt + 255) / 256) * ((d + 127) / 128)
    let flop = 2.0lf * double(rows) * double(d) * double(n)
    unsafe {
        upload_region_at(wqd, 0l, addr<uint8 const?>(b.wq[0]), wq_bytes)
        upload_region_at(wsd, 0l, addr<uint8 const?>(b.ws[0]), ws_bytes)
        upload_region_at(xfd, 0l, addr<uint8 const?>(b.xf[0]), xf_bytes)
        let sched = one_region_sched(cnt, lwgs)
        let scd = sched.buf
        let sc_bytes = sched.bytes
        let cbufs = fixed_array(wqd, wsd, scd, xfd, yd)
        let csizes = fixed_array(wq_bytes, ws_bytes, sc_bytes, xf_bytes, y_bytes)
        let cgbits = fixed_array(1u, 2u, 0u, 4u, 16u)
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u)
        let wfd = make_device_buf(wq_bytes * 2l)
        upload_region_at(wfd, 0l, addr<uint8 const?>(b.xf[0]), min(xf_bytes, wq_bytes * 2l))
        let fbufs = fixed_array(wfd, scd, xfd, yd)
        let fsizes = fixed_array(wq_bytes * 2l, sc_bytes, xf_bytes, y_bytes)
        let fgbits = fixed_array(1u, 0u, 4u, 16u)
        let vnames = fixed_array("cm2l", "lit ", "flat", "nil ", "f16a", "nobar", "mmnb ", "push")
        let mm_wgs = ((cnt + 127) / 128) * ((d + 127) / 128)
        let msc = one_region_sched(cnt, mm_wgs)
        let mscd = msc.buf
        let msc_bytes = msc.bytes
        let xq_bytes = int64(rows * nbb) * 32l
        let xs_bytes = int64(rows * nbb) * 4l
        let xqd = make_device_buf(xq_bytes)
        let xsd = make_device_buf(xs_bytes)
        upload_region_at(xqd, 0l, addr<uint8 const?>(b.xq[0]), xq_bytes)
        upload_region_at(xsd, 0l, addr<uint8 const?>(b.xs[0]), xs_bytes)
        for (v in range(8)) {
            let us = timed_chain() $(raw; var hz) {
                if (v == 0) {
                    var s = set_q8_batch_cm2l_cls(cbufs, csizes, cgbits)
                    for (_k in range(DISPATCHES)) {
                        enc_q8_batch_cm2l_cls(raw, hz, s, pc, int64(lwgs))
                    }
                } elif (v == 1) {
                    var s = set_cm2px_lit(cbufs, csizes, cgbits)
                    for (_k in range(DISPATCHES)) {
                        enc_cm2px_lit(raw, hz, s, pc, int64(lwgs))
                    }
                } elif (v == 2) {
                    var s = set_cm2px_flat(cbufs, csizes, cgbits)
                    for (_k in range(DISPATCHES)) {
                        enc_cm2px_flat(raw, hz, s, pc, int64(lwgs))
                    }
                } elif (v == 3) {
                    var s = set_cm2px_nil(cbufs, csizes, cgbits)
                    for (_k in range(DISPATCHES)) {
                        enc_cm2px_nil(raw, hz, s, pc, int64(lwgs))
                    }
                } elif (v == 4) {
                    var s = set_cm2px_f16a(fbufs, fsizes, fgbits)
                    for (_k in range(DISPATCHES)) {
                        enc_cm2px_f16a(raw, hz, s, pc, int64(lwgs))
                    }
                } elif (v == 5) {
                    // no-barrier arm: a fresh hazard rail per enc drops the y write-write barrier,
                    // so consecutive dispatches overlap on device - sizes the per-dispatch drain
                    var s = set_q8_batch_cm2l_cls(cbufs, csizes, cgbits)
                    for (_k in range(DISPATCHES)) {
                        var hz2 : VkHaz
                        enc_q8_batch_cm2l_cls(raw, hz2, s, pc, int64(lwgs))
                    }
                } elif (v == 6) {
                    // the serving mm kernel, same no-barrier treatment - the fair kernel-rate twin
                    var s = set_q8_batch_mm_a_cls(
                        fixed_array(wqd, wsd, mscd, xqd, xsd, yd),
                        fixed_array(wq_bytes, ws_bytes, msc_bytes, xq_bytes, xs_bytes, y_bytes),
                        fixed_array(1u, 2u, 0u, 4u, 8u, 16u))
                    for (_k in range(DISPATCHES)) {
                        var hz2 : VkHaz
                        enc_q8_batch_mm_a_cls(raw, hz2, s, pc, int64(mm_wgs))
                    }
                } else {
                    var s = set_cm2px_push(cbufs, csizes, cgbits)
                    for (_k in range(DISPATCHES)) {
                        enc_cm2px_push(raw, hz, s, pc, int64(lwgs))
                    }
                }
            }
            let tf = flop / (us * 1000000.0lf)
            print("{name} {vnames[v]}: {us / 1000.0lf} ms/dispatch  {tf} TFLOP/s  timing-only\n")
        }
    }
    delete b
}

[vk_dispatch(name = "cm2px_f16a", grid = "wgs", params = "wgs : int64")]
class Cm2PxF16A : MoeCmBase {
    @ssbo @binding = 0 @readonly wf : array<float16>
    @ssbo @binding = 3 @readonly xf16 : array<float16>

    [spirv_kernel(local_size_x = 256, name = "cm2px_f16a_spv")]
    def run {
        let rb = sched[pa.map_off + gl_WorkGroupID.x] * 4u
        let row0 = sched[rb + 1u]
        let cnt = sched[rb + 2u]
        let ttiles = (cnt + 255u) / 256u
        let tix = gl_WorkGroupID.x - sched[rb + 3u]
        let xt = tix % ttiles
        let wt = tix / ttiles
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var a : coopmatWgA_f16_128x64
        var b : coopmatWgB_f16_64x256
        var acc : coopmatWgAcc_f16_128x256
        let t0 = row0 + xt * 256u
        let m0 = wt * 128u
        var fla : tensorLayout2D
        tensorLayoutCreate(fla)
        tensorLayoutSetDimension(fla, pa.d, pa.n)
        tensorLayoutSetStride(fla, pa.n & ~7u, 1u)
        var flb : tensorLayout2D
        tensorLayoutCreate(flb)
        tensorLayoutSetDimension(flb, row0 + cnt, pa.n)
        tensorLayoutSetStride(flb, pa.n & ~7u, 1u)
        var flo : tensorLayout2D
        tensorLayoutCreate(flo)
        tensorLayoutSetDimension(flo, row0 + cnt, pa.d)
        tensorLayoutSetStride(flo, pa.d & ~7u, 1u)
        var k = 0u
        for (_i in range(int(pa.n / 512u))) {
            for [unroll] (_j in range(8)) {
                coopmatLoadTensor(a, wf, 0u, fla, m0, 128u, k, 64u)
                coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
                acc = coopmatMulAdd(a, b, acc)
                k += 64u
            }
        }
        while (k < pa.n) {
            coopmatLoadTensor(a, wf, 0u, fla, m0, 128u, k, 64u)
            coopmatLoadTensor(b, xf16, 0u, flb, t0, 256u, k, 64u, tv)
            acc = coopmatMulAdd(a, b, acc)
            k += 64u
        }
        coopmatClamp(acc, -65504.0, 65504.0)
        var accw : coopmatWgAcc_f32_128x256
        coopmatConvert(accw, acc)
        coopmatStoreTensor(accw, y, 0u, flo, t0, 256u, m0, 128u, tv)
    }
}

// ===== the reference coopmat2 GEMM blob in our harness (arg "ref") - the probe class only
// shapes the pipeline layout (3 SSBOs + its 17-word push block); DASLLAMA_VK_SPV_OVERRIDE serves
// the glslc-built, spec-const-patched reference shader in place of the dummy body =====

struct RefGemmArgs {
    m : uint
    n : uint
    k : uint
    sa : uint
    sb : uint
    sd : uint
    bsa : uint
    bsb : uint
    bsd : uint
    bz : uint
    nb : uint
    ks : uint
    ne02 : uint
    ne12 : uint
    b2 : uint
    b3 : uint
    pn : uint
}

[vk_dispatch(name = "cm2px_ref", grid = "wgs", params = "wgs : int64")]
class Cm2PxRef {
    @ssbo @binding = 0 @readonly aq : array<uint>
    @ssbo @binding = 1 @readonly bx : array<float16>
    @ssbo @binding = 2 dy : array<float>
    @push_constant pa : RefGemmArgs

    [spirv_kernel(local_size_x = 256, name = "cm2px_ref_spv")]
    def run {
        let i = gl_GlobalInvocationID.x
        if (i < pa.m) {
            dy[i] = float(bx[i]) + float(aq[i])
        }
    }
}

[vk_dispatch(name = "cm2px_ref2", grid = "wgs", params = "wgs : int64")]
class Cm2PxRef2 {
    @ssbo @binding = 0 @readonly aq : array<uint>
    @ssbo @binding = 1 @readonly bx : array<float16>
    @ssbo @binding = 2 dy : array<float>
    @ssbo @binding = 3 @readonly sc : array<float16>
    @push_constant pa : RefGemmArgs

    [spirv_kernel(local_size_x = 256, name = "cm2px_ref2_spv")]
    def run {
        let i = gl_GlobalInvocationID.x
        if (i < pa.m) {
            dy[i] = float(bx[i]) + float(aq[i]) + float(sc[i])
        }
    }
}

// the minimal our-emitter kernel: fast-path loop only, 256 rows literal, wg.x = weight tile,
// two-plane decode without the workgroup base (the two-plane reference form). Recovery here pins the
// cm2l deficit to the preamble/branch structure; no recovery pins it to per-op emission
[vk_dispatch(name = "cm2px_min", grid = "wgs", params = "wgs : int64")]
class Cm2PxMin {
    @ssbo @binding = 0 @readonly wq : array<VkQ8Blk>
    @ssbo @binding = 1 @readonly wsh : array<float16>
    @ssbo @binding = 3 @readonly xf16 : array<float16>
    @ssbo @binding = 5 y : array<float>
    @push_constant pa : BatchArgs

    [spirv_decode]
    def decode_q8(blk : VkQ8Blk; bc, cib : uint2) : float16 {
        let q = unpack8(blk.qs[int((cib.y & 30u) >> 1u)])[int(cib.y & 1u)]
        return wsh[bc.x * (pa.n >> 5u) + bc.y] * float16(float(int(q)))
    }

    [spirv_kernel(local_size_x = 256, name = "cm2px_min_spv")]
    def run {
        let m0 = gl_WorkGroupID.x * 128u
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var a : coopmatWgA_f16_128x64
        var b : coopmatWgB_f16_64x256
        var acc : coopmatWgAcc_f16_128x256
        var fla : tensorLayout2D
        tensorLayoutCreate(fla)
        tensorLayoutSetBlockSize(fla, 1u, 32u)
        tensorLayoutSetDimension(fla, pa.d, pa.n)
        tensorLayoutSetStride(fla, pa.n >> 5u, 1u)
        var flb : tensorLayout2D
        tensorLayoutCreate(flb)
        tensorLayoutSetDimension(flb, 256u, pa.n)
        tensorLayoutSetStride(flb, pa.n & ~7u, 1u)
        var flo : tensorLayout2D
        tensorLayoutCreate(flo)
        tensorLayoutSetDimension(flo, 256u, pa.d)
        tensorLayoutSetStride(flo, pa.d & ~7u, 1u)
        var k = 0u
        for (_i in range(int(pa.n / 512u))) {
            for [unroll] (_j in range(8)) {
                coopmatLoadTensorDecode(a, wq, 0u, fla, m0, 128u, k, 64u, self.decode_q8)
                coopmatLoadTensor(b, xf16, 0u, flb, 0u, 256u, k, 64u, tv)
                acc = coopmatMulAdd(a, b, acc)
                k += 64u
            }
        }
        while (k < pa.n) {
            coopmatLoadTensorDecode(a, wq, 0u, fla, m0, 128u, k, 64u, self.decode_q8)
            coopmatLoadTensor(b, xf16, 0u, flb, 0u, 256u, k, 64u, tv)
            acc = coopmatMulAdd(a, b, acc)
            k += 64u
        }
        coopmatClamp(acc, -65504.0, 65504.0)
        var accw : coopmatWgAcc_f32_128x256
        coopmatConvert(accw, acc)
        coopmatStoreTensor(accw, y, 0u, flo, 0u, 256u, m0, 128u, tv)
    }
}

// gate shape at cnt = 256 (the reference grid is 2-D; one BN=256 column tile keeps it 1-D):
// the reference interleaved q8 A plane, drain-free timing, our cm2l + mm rows alongside
[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_ref_gemm(d, n, cnt : int) {   // nolint:STYLE038 — one linear measurement sweep
    let nbb = n / 32
    let totblk = d * nbb
    var aw : array<uint16>
    aw |> resize(totblk * 17)
    for (blk in range(totblk)) {
        aw[blk * 17] = uint16(0x2c00u + (uint(blk) % 64u))
        for (w in range(16)) {
            let h = hash_word(uint(blk * 16 + w) + 3u)
            aw[blk * 17 + 1 + w] = uint16(h & 0xffffu)
        }
    }
    var xf : array<uint>
    xf |> resize(cnt * nbb * 16)
    for (i in range(cnt * nbb * 16)) {
        xf[i] = cool_f16_pair(uint(i) * 5u + 11u)
    }
    let a_bytes = int64(totblk) * 34l
    let b_bytes = int64(cnt * nbb) * 64l
    let y_bytes = int64(cnt * d) * 4l
    let ad = make_device_buf(a_bytes)
    let bd = make_device_buf(b_bytes)
    let yd = make_device_buf(y_bytes)
    let flop = 2.0lf * double(cnt) * double(d) * double(n)
    let wgs = (d + 127) / 128
    unsafe {
        upload_region_at(ad, 0l, addr<uint8 const?>(aw[0]), a_bytes)
        upload_region_at(bd, 0l, addr<uint8 const?>(xf[0]), b_bytes)
        var pc = RefGemmArgs(m = uint(d), n = uint(cnt), k = uint(n),
            sa = uint(n), sb = uint(n), sd = uint(d),
            bsa = uint(d) * uint(n), bsb = uint(cnt) * uint(n), bsd = uint(cnt) * uint(d),
            bz = 0u, nb = 1u, ks = uint(n), ne02 = 1u, ne12 = 1u, b2 = 1u, b3 = 1u, pn = uint(cnt))
        var scw : array<uint>
        scw |> resize(totblk / 2 + 1)
        for (i in range(totblk / 2 + 1)) {
            scw[i] = cool_f16_pair(uint(i) + 7u)
        }
        let sc_bytes = int64(totblk) * 2l
        let scd = make_device_buf(sc_bytes)
        upload_region_at(scd, 0l, addr<uint8 const?>(scw[0]), sc_bytes)
        delete scw
        var s = set_cm2px_ref(
            fixed_array(ad, bd, yd),
            fixed_array(a_bytes, b_bytes, y_bytes),
            fixed_array(1u, 2u, 4u))
        let us = timed_chain() $(raw; var _h) {
            for (_k in range(DISPATCHES)) {
                var hz : VkHaz
                enc_cm2px_ref(raw, hz, s, pc, int64(wgs))
            }
        }
        let tf = flop / (us * 1000000.0lf)
        print("ref cm2 (d={d} K={n} cnt={cnt} wgs={wgs}): {us / 1000.0lf} ms/dispatch  {tf} TFLOP/s  timing-only\n")
        var s2 = set_cm2px_ref2(
            fixed_array(ad, bd, yd, scd),
            fixed_array(a_bytes, b_bytes, y_bytes, sc_bytes),
            fixed_array(1u, 2u, 4u, 8u))
        let us2 = timed_chain() $(raw2; var _h) {
            for (_k in range(DISPATCHES)) {
                var hz : VkHaz
                enc_cm2px_ref2(raw2, hz, s2, pc, int64(wgs))
            }
        }
        let tf2 = flop / (us2 * 1000000.0lf)
        print("ref+2plane: {us2 / 1000.0lf} ms/dispatch  {tf2} TFLOP/s  timing-only\n")
        var s3 = set_cm2px_min(
            fixed_array(ad, scd, bd, yd),
            fixed_array(a_bytes, sc_bytes, b_bytes, y_bytes),
            fixed_array(1u, 2u, 4u, 8u))
        var pcm = BatchArgs(n = uint(n), d = uint(d), map_off = 4u)
        let us3 = timed_chain() $(raw3; var _h) {
            for (_k in range(DISPATCHES)) {
                var hz : VkHaz
                enc_cm2px_min(raw3, hz, s3, pcm, int64(wgs))
            }
        }
        let tf3 = flop / (us3 * 1000000.0lf)
        print("our minimal (min): {us3 / 1000.0lf} ms/dispatch  {tf3} TFLOP/s  timing-only\n")
    }
    delete aw
    delete xf
}

//! the four-wide decode's A/B in one process, interleaved: `body(round, arm, arms, tag)` over two rounds, so drift shows, each
//! under both arms where the device serves the twin (the class pipelines rebuilt under each - the twin served, then
//! stripped) and under the one arm elsewhere; the twin lever put back after
def private twin_rounds(body : block<(round, arm, arms : int; tag : string) : void>) {
    let twin_device = g_gpu.decvec_on
    let arms = twin_device ? 2 : 1
    for (round in range(2)) {
        for (arm in range(arms)) {
            g_gpu.decvec_on = twin_device && arm == 0
            vkd_pipes_rebuild()
            invoke(body, round, arm, arms, twin_device ? (arm == 0 ? "twin on " : "twin off") : "no twin ")
        }
    }
    g_gpu.decvec_on = twin_device
}

//! the per-format arm `a` names - its `<arm>:` prefix, the format name past it - or "" where it names none
def private fmt_arm_of(a : string) : string {
    for (pre in fixed_array("cm2:", "cm2d:", "cm2w:", "cm2v:", "moe:", "cm2g:", "moesk:", "moefn:", "ts:", "cold:", "kqst:", "narrow:", "moeiq:")) {
        return pre if (a |> starts_with(pre))
    }
    return ""
}

[arch(at="../ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe")]
def private run_probe {   // nolint:STYLE037,STYLE038 — the flat per-arg shape dispatcher
    g_probe_exit = 1   //! every early return below is a run with no result row; the sweeps clear it
    if (!ensure_q8_batch_cls()) {
        print("no Vulkan device\n")
        return
    }
    if (g_gpu.coopmat_mode < COOPMAT_MM) {
        print("coopmat mode {g_gpu.coopmat_mode} < 3 - mm tiles not routed on this device\n")
        return
    }
    if (!ensure_q8_batch_mm_a_cls()) {
        print("mm_a pipeline failed\n")
        return
    }
    if (g_gpu.has_coopmat2) {
        if (!ensure_q8_batch_cm2l_cls() || !ensure_q8_batch_cm2m_cls()) {
            print("cm2 pipelines failed\n")
            return
        }
    }
    var only = ""
    var cm2_fmt = -1
    for (a in get_command_line_arguments()) {
        if (a == "plef32" || a == "gate" || a == "down" || a == "q" || a == "kv" || a == "kvm" || a == "qkv" || a == "cm2x" || a == "ref" || a == "tl" || a == "g3" || a == "gemma" || a == "wh" || a == "splitk" || a == "khrsk" || a == "moeq" || a == "moeq20" || a == "moeq10" || a == "moekhr" || a == "moeiq" || a == "mmqd" || a == "mmqlay" || a == "mmqsg" || a == "q8i8" || a == "small" || a == "lastwg" || a == "barform" || a == "k4" || a == "k6" || a == "k6x" || a == "khrx" || a == "khrprof" || a == "mmqx" || a == "dec") {
            only = a
        } elif (fmt_arm_of(a) != "") {
            only = fmt_arm_of(a)
            var pf : KqFmt
            cm2_fmt = kq_fmt_of_name(slice(a, length(only)), pf) ? int(pf) : -1
        } elif (a |> starts_with("khrprof:")) {
            only = "khrprof"
            g_prof_arm = slice(a, 8)
        }
    }
    if (only == "khrprof" && g_prof_arm != "") {
        var known = false
        for (vn in KHR_ARM_NAMES) {
            known = known || strip(vn) == g_prof_arm
        }
        if (!known) {
            print("khrprof: no arm named '{g_prof_arm}' - the arms are {KHR_ARM_NAMES}\n")
            return
        }
    }
    g_probe_exit = 0
    if (only == "dec") {
        print("DECODE SMALL KERNELS dec: timing-only rows, no output compared\n")
        run_dec_small_kernels()
        return
    }
    if (only == "cm2:" || only == "cm2d:" || only == "cm2w:" || only == "cm2v:" || only == "cm2g:") {
        if (!g_gpu.has_coopmat2) {
            print("no coopmat2 on this device\n")
            return
        }
        if (cm2_fmt < 0 || !kq_sb(cm2_fmt)) {
            print("{only}<fmt> needs a kq superblock format name ({cm2_fmt_names()})\n")
            g_probe_exit = 1
            return
        }
        if (g_gpu.coopmat_mode != COOPMAT_CM2) {
            print("{only}<fmt> reads the cm2 stamps; off cm2 mode the class ladders route to the KHR tile - run with DASLLAMA_COOPMAT=cm2\n")
            g_probe_exit = 1
            return
        }
        if (only == "cm2w:") {
            let sm = g_gpu.sm_count
            if (sm <= 0) {
                print("cm2w:<fmt> needs the device's SM count (VK_NV_shader_sm_builtins)\n")
                g_probe_exit = 1
                return
            }
            print("WAVE SWEEP cm2w:{cm2_fmt_names()}: the l stamp over one 256-token column, K 4096, {sm} workgroups a wave\n")
            verify(cm2_cls_ensure(cm2_fmt, 256l), "cm2w:<fmt> probe pipeline must engage")
            for (half_waves in range(2, 9)) {
                let wgs = (half_waves * sm) / 2
                run_cm2_fmt_shape(cm2_fmt, "{wgs} wgs ({half_waves}/2 waves)", wgs * 128, 4096, 256, [l_stamp_only = true])
            }
            return
        }
        print("ATTRIBUTION SWEEP {only}{cm2_fmt_names()}: timing-only rows, no output compared\n")
        twin_rounds() $(round, arm, arms; tag) {
            verify(cm2_cls_ensure(cm2_fmt, 256l) && cm2_cls_ensure(cm2_fmt, 128l) && cm2_cls_ensure(cm2_fmt, 32l)
                && (!probe_stwin_has(cm2_fmt) || probe_stwin_ensure(cm2_fmt))
                && kq_batch_cls_ensure(cm2_fmt, false), "the cm2 sweeps' probe pipelines (the l, m and s stamps, the twin, the kq tile) must engage")
            if (only == "cm2g:") {
                // gemma-4-26B-A4B's dense role shapes (dim 2816, shared expert 2112, q 4096, kv 2048): the file's K-quant planes against the q8 tiles below
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} sh_gate", 2112, 2816, 512)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} sh_down", 2816, 2112, 512)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} q      ", 4096, 2816, 512)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} wo     ", 2816, 4096, 512)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} k/v    ", 2048, 2816, 512)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} sh_gate", 2112, 2816, 512, false, true)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} sh@2176", 2176, 2816, 512, false, true)   //! the shared expert's width padded to whole weight tiles: the partial 17th tile's cost
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} sh@2048", 2048, 2816, 512, false, true)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} q      ", 4096, 2816, 512, false, true)
                if (round == 1) {
                    for (sk in [1, 2, 3, 4, 6]) {
                        run_kq_shape_split(cm2_fmt, "{tag} sh_gate", 2112, 2816, 512, sk)
                    }
                    for (sk in [1, 2, 4]) {
                        run_kq_shape_split(cm2_fmt, "{tag} q      ", 4096, 2816, 512, sk)
                        run_kq_shape_split(cm2_fmt, "{tag} k/v    ", 2048, 2816, 512, sk)
                    }
                }
                if (round == 1 && arm == arms - 1) {
                    run_shape("q8 sh_gate", 2112, 2816, 512)
                    run_shape("q8 q      ", 4096, 2816, 512)
                }
                return
            }
            if (only == "cm2v:") {
                for (rows in [8, 16, 32]) {
                    run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} gate@{rows}", 17408, 5120, rows)
                    run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} down@{rows}", 5120, 17408, rows)
                }
                return
            }
            if (only == "cm2d:") {
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} gate ", 12288, 4096, 512)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} down ", 4096, 12288, 512)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} qkv  ", 8192, 4096, 512)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} z/out", 4096, 4096, 512)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} k/v  ", 1024, 4096, 512)
                run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} gate@500", 12288, 4096, 500)   //! a token count off every column: the stamps' partial-tile store path
                return
            }
            run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} gate", 9728, 2560, 512)
            run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} down", 2560, 9728, 512)
            run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} q/wo", 4096, 2560, 512)
            run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} gate@64", 9728, 2560, 64)
            run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} shexp", 512, 2048, 512)
            run_cm2_fmt_shape(cm2_fmt, "r{round} {tag} shdown", 2048, 512, 512)
        }
        return
    }
    if (only == "plef32") {
        if (!khr_kq_tile_on() || !ensure_dn_ba_cls() || !ensure_f32_batch_khr_cls()) {
            print("plef32 races the scalar f32 tile against the staged KHR tile: it needs KHR cooperative matrices at subgroup 32\n")
            g_probe_exit = 1
            return
        }
        print("ATTRIBUTION SWEEP plef32: the per-layer-embedding gate and projection over f32 rows, the scalar f32 tile against the staged tile, timing-only rows\n")
        //! gemma-4 E2B (dim 1536) and E4B (dim 2560), ple 256, 512 rows: the gate [ple x dim] and the projection [dim x ple]
        run_ple_f32_shape("E2B gate", 256, 1536, 512)
        run_ple_f32_shape("E2B proj", 1536, 256, 512)
        run_ple_f32_shape("E4B gate", 256, 2560, 512)
        run_ple_f32_shape("E4B proj", 2560, 256, 512)
        run_ple_f32_shape("E2B gate@300", 256, 1536, 300)   //! a window off the tile's 128-token column: the partial-tile store
        run_ple_f32_shape("E2B proj@300", 1536, 256, 300)
        return
    }
    if (only == "narrow:") {
        if (!g_gpu.has_coopmat2 || g_gpu.coopmat_mode != COOPMAT_CM2) {
            print("narrow:<fmt> reads the cm2 stamps; run on a coopmat2 device with DASLLAMA_COOPMAT=cm2\n")
            g_probe_exit = 1
            return
        }
        if (cm2_fmt < 0 || !kq_sb(cm2_fmt)) {
            print("narrow:<fmt> needs a kq superblock format name ({cm2_fmt_names()})\n")
            g_probe_exit = 1
            return
        }
        verify(cm2_cls_ensure(cm2_fmt, 256l) && cm2_cls_ensure(cm2_fmt, 128l) && cm2_cls_ensure(cm2_fmt, 32l)
            && (!probe_stwin_has(cm2_fmt) || probe_stwin_ensure(cm2_fmt)) && kq_batch_cls_ensure(cm2_fmt, false),
            "narrow:<fmt> probe pipelines (the l, m and s stamps, the twin, the kq tile) must engage")
        print("ATTRIBUTION SWEEP narrow:{cm2_fmt_names()}: the narrow-GEMM s rule's shapes ({g_gpu.sm_count} SMs, {g_gpu.decvec_on ? "four-wide" : "scalar"} decode), timing-only rows\n")
        for (round in range(2)) {
            //! the gemma-4 E2B k/v at K 1536 (256 and 512 wide), the widest plane the rule takes at 512 rows on 82 SMs (640) and the
            //! first it leaves to the wave model (768); 512 rows and a 300-row window; overlapped, then one dispatch at a time
            for (d in fixed_array(256, 512, 640, 768)) {
                for (cnt in fixed_array(512, 300)) {
                    run_cm2_fmt_shape(cm2_fmt, "r{round} d{d} K1536 rows{cnt}", d, 1536, cnt)
                    run_cm2_fmt_shape(cm2_fmt, "r{round} d{d} K1536 rows{cnt}", d, 1536, cnt, false, true)
                }
            }
        }
        return
    }
    if (only == "kqst:") {
        if (!g_gpu.has_coopmat2 || g_gpu.coopmat_mode != COOPMAT_CM2 || !khr_kq_tile_on()) {
            print("kqst:<fmt> races the cm2 stamps against the staged KHR tile: run on a coopmat2 device at subgroup 32 with DASLLAMA_COOPMAT=cm2\n")
            g_probe_exit = 1
            return
        }
        if (cm2_fmt < 0 || !kq_sb(cm2_fmt)) {
            print("kqst:<fmt> needs a kq superblock format name ({cm2_fmt_names()})\n")
            g_probe_exit = 1
            return
        }
        verify(cm2_cls_ensure(cm2_fmt, 256l) && cm2_cls_ensure(cm2_fmt, 128l) && cm2_cls_ensure(cm2_fmt, 32l) && khr_cls_ensure(cm2_fmt),
            "kqst:<fmt> probe pipelines (the l, m and s stamps, the staged tile) must engage")
        print("ATTRIBUTION SWEEP kqst:{cm2_fmt_names()}: the cm2 stamps ({g_gpu.decvec_on ? "four-wide decode" : "scalar decode"}) against the staged tile, timing-only rows\n")
        //! gemma-4 E2B's role shapes at 512 rows (dim 1536, ffn 6144 and the doubled 12288, q 2048, kv 256, ple 256), then the 4B's
        run_kqst_shape(cm2_fmt, "gate     ", 6144, 1536, 512)
        run_kqst_shape(cm2_fmt, "gate@500 ", 6144, 1536, 500)   //! a token count off every column: the partial-tile store path
        run_kqst_shape(cm2_fmt, "gate2x   ", 12288, 1536, 512)
        run_kqst_shape(cm2_fmt, "down     ", 1536, 6144, 512)
        run_kqst_shape(cm2_fmt, "down2x   ", 1536, 12288, 512)
        run_kqst_shape(cm2_fmt, "q        ", 2048, 1536, 512)
        run_kqst_shape(cm2_fmt, "wo       ", 1536, 2048, 512)
        run_kqst_shape(cm2_fmt, "kv|pgate ", 256, 1536, 512)
        run_kqst_shape(cm2_fmt, "ple_proj ", 1536, 256, 512)
        run_kqst_shape(cm2_fmt, "4B gate  ", 9728, 2560, 512)
        run_kqst_shape(cm2_fmt, "4B down  ", 2560, 9728, 512)
        run_kqst_shape(cm2_fmt, "1B up    ", 8192, 2048, 512)
        run_kqst_shape(cm2_fmt, "1B down  ", 2048, 8192, 512)
        run_kqst_shape(cm2_fmt, "ref      ", 4096, 14336, 512)
        return
    }
    if (only == "ts:" || only == "cold:") {
        if (!g_gpu.has_coopmat2 || g_gpu.coopmat_mode != COOPMAT_CM2) {
            print("{only}<fmt> reads the cm2 m stamp; run on a coopmat2 device with DASLLAMA_COOPMAT=cm2\n")
            g_probe_exit = 1
            return
        }
        if (cm2_fmt < 0 || !kq_sb(cm2_fmt)) {
            print("{only}<fmt> needs a kq superblock format name ({cm2_fmt_names()})\n")
            g_probe_exit = 1
            return
        }
        verify(cm2_cls_ensure(cm2_fmt, 256l) && cm2_cls_ensure(cm2_fmt, 128l) && cm2_cls_ensure(cm2_fmt, 32l), "the l, m and s stamps' probe pipelines must engage")
        print("ATTRIBUTION SWEEP {only}{cm2_fmt_names()}: timing-only rows, no output compared\n")
        if (only == "ts:") {
            run_ts_pair(cm2_fmt, 512, 2048, 512)
            run_ts_pair(cm2_fmt, 2048, 512, 512)
        } else {
            run_cold_shape(cm2_fmt, "shexp", 512, 2048, 512)
            run_cold_shape(cm2_fmt, "shdown", 2048, 512, 512)
        }
        return
    }
    if (only == "moe:" || only == "moesk:" || only == "moefn:") {
        if (!g_gpu.has_coopmat2) {
            print("no coopmat2 on this device\n")
            g_probe_exit = 1
            return
        }
        let fn = only == "moefn:"
        let per32 = cm2_fmt >= 0 && cm2_fmt != int(KqFmt.q8) && !kq_sb(cm2_fmt)
        if (cm2_fmt < 0 || (per32 && !fn)) {
            print("{only}<fmt> needs q8 or a kq superblock format name ({cm2_fmt_names()})\n")
            g_probe_exit = 1
            return
        }
        if (g_gpu.coopmat_mode != COOPMAT_CM2) {
            print("{only}<fmt> reads the cm2 stamps; off cm2 mode the class ladders route to the KHR tile - run with DASLLAMA_COOPMAT=cm2\n")
            return
        }
        print("ATTRIBUTION SWEEP {only}{cm2_fmt_names()}: timing-only rows, no output compared\n")
        twin_rounds() $(round, _arm, _arms; tag) {
            verify(cm2_cls_ensure(cm2_fmt, 32l) && (per32 || (cm2_cls_ensure(cm2_fmt, 128l) && cm2_cls_ensure(cm2_fmt, CM2_TC_E)
                && (!probe_stwin_has(cm2_fmt) || probe_stwin_ensure(cm2_fmt)))), "moe:<fmt> probe pipelines must engage")
            if (fn) {
                //! the 512-expert carrier at a 3000-row prompt, top-10: the gate/up shape and the down shape over the trace's skew
                let cnt <- moefn_bucket_counts(512, 30000)
                run_moe_fmt_shape(cm2_fmt, "r{round} {tag} fn gate/up", 640, 2560, cnt, "3k-skew")
                run_moe_fmt_shape(cm2_fmt, "r{round} {tag} fn down   ", 2560, 640, cnt, "3k-skew")
            } else {
                let skew = only == "moesk:"
                let cnt <- moe_bucket_counts(skew)
                run_moe_fmt_shape(cm2_fmt, "r{round} {tag} gate/up", 768, 2048, cnt, skew ? "skewed " : "uniform")
                run_moe_fmt_shape(cm2_fmt, "r{round} {tag} down   ", 2048, 768, cnt, skew ? "skewed " : "uniform")
            }
        }
        return
    }
    if (only == "k6x") {
        if (!g_gpu.has_coopmat2) {
            print("no coopmat2 on this device\n")
            return
        }
        verify(ensure_kq_batch_k6_cm2l_cls() && ensure_kq_batch_k6_cm2m_cls()
            && kq_batch_cls_ensure(int(KqFmt.k6), false)
            && ensure_k6px_nil() && ensure_k6px_flat() && ensure_k6px_ql()
            && ensure_k6px_pair() && ensure_k6px_pair16(), "k6x probe pipelines must engage")
        run_k6_shape("q6k gate", 9728, 2560, 512, true)
        run_k6_shape("q6k down", 2560, 9728, 512, true)
        return
    }
    if (only == "k6") {
        if (!g_gpu.has_coopmat2) {
            print("no coopmat2 on this device\n")
            return
        }
        verify(ensure_kq_batch_k6_cm2l_cls() && ensure_kq_batch_k6_cm2m_cls()
            && kq_batch_cls_ensure(int(KqFmt.k6), false), "k6 probe pipelines must engage")
        run_k6_shape("q6k gate", 9728, 2560, 512)
        run_k6_shape("q6k down", 2560, 9728, 512)
        run_k6_shape("q6k kv  ", 1024, 2560, 512)
        return
    }
    if (only == "k4") {
        // Qwen3-4B role shapes (dim 2560, hidden 9728, qd 4096, kvd 1024) - k4 cm2 vs the kq tile
        if (!g_gpu.has_coopmat2) {
            print("no coopmat2 on this device\n")
            return
        }
        verify(ensure_kq_batch_k4_cm2l_cls() && ensure_kq_batch_k4_cm2m_cls()
            && kq_batch_cls_ensure(int(KqFmt.k4), false), "k4 probe pipelines must engage")
        run_k4_shape("q4k gate", 9728, 2560, 512)
        run_k4_shape("q4k down", 2560, 9728, 512)
        run_k4_shape("q4k q/wo", 4096, 2560, 512)
        run_k4_shape("q4k kv  ", 2048, 2560, 512)
        return
    }
    if (only == "ref") {
        if (!g_gpu.has_coopmat2) {
            print("no coopmat2 on this device\n")
            return
        }
        verify(ensure_cm2px_ref() && ensure_cm2px_ref2() && ensure_cm2px_min(), "ref-blob pipelines must engage")
        run_ref_gemm(8192, 3072, 256)
        return
    }
    if (only == "tl") {
        // tinyllama-1.1B role shapes (dim 2048, hidden 5632, kvd 256) - the small-model tile pick data
        run_shape("tl gate", 5632, 2048, 512)
        run_shape("tl down", 2048, 5632, 512)
        run_shape("tl q/wo", 2048, 2048, 512)
        run_shape("tl k/v ", 256, 2048, 512)
        return
    }
    if (only == "g3") {
        // gemma-3-1b role shapes (dim 1152, hidden 6912, qd 1024, kvd 256): the skinny-output down and wo, and the down under the split-k ladder
        run_shape("g3 gate", 6912, 1152, 512)
        run_shape("g3 down", 1152, 6912, 512)
        run_shape("g3 q   ", 1024, 1152, 512)
        run_shape("g3 wo  ", 1152, 1024, 512)
        run_shape("g3 k/v ", 256, 1152, 512)
        for (sk in [2, 4, 8]) {
            run_shape_split("g3 down", 1152, 6912, 512, sk)
        }
        run_shape_split("g3 wo  ", 1152, 1024, 512, 2)
        return
    }
    if (only == "wh") {
        if (!g_gpu.has_coopmat2 || g_gpu.coopmat_mode != COOPMAT_CM2) {
            print("wh reads the cm2 stamps alone - it needs a coopmat2 device in cm2 mode (DASLLAMA_COOPMAT=cm2)\n")
            g_probe_exit = 1
            return
        }
        run_shape("wh qkvo", 1280, 1280, 1500, with_sdot4_mm = false)
        run_shape("wh fc1 ", 5120, 1280, 1500, with_sdot4_mm = false)
        run_shape("wh fc2 ", 1280, 5120, 1500, with_sdot4_mm = false)
        for (sk in [2, 4]) {
            run_shape_split("wh fc2 ", 1280, 5120, 1500, sk)
        }
        run_shape_split("wh qkvo", 1280, 1280, 1500, 2)
        run_shape("wh1536 qkvo", 1280, 1280, 1536, with_sdot4_mm = false)
        run_shape("wh1536 fc1 ", 5120, 1280, 1536, with_sdot4_mm = false)
        run_shape("wh1536 fc2 ", 1280, 5120, 1536, with_sdot4_mm = false)
        for (sk in [2, 4]) {
            run_shape_split("wh1536 fc2 ", 1280, 5120, 1536, sk)
        }
        return
    }
    if (only == "gemma") {
        // the other gemma carriers' q8 role shapes at 512 tokens: E2B (dim 1536, hidden 6144 / 12288, qd 2048), E4B (2560, 8192 / 16384, 2048),
        // gemma-2-2b (2304, 9216, 2048) and gemma-4-12B (3840, 15360, 4096) - the tile each shape wants
        run_shape("e2b gate6k ", 6144, 1536, 512)
        run_shape("e2b gate12k", 12288, 1536, 512)
        run_shape("e2b down6k ", 1536, 6144, 512)
        run_shape("e2b down12k", 1536, 12288, 512)
        run_shape("e2b q      ", 2048, 1536, 512)
        run_shape("e2b wo     ", 1536, 2048, 512)
        run_shape("e4b gate8k ", 8192, 2560, 512)
        run_shape("e4b gate16k", 16384, 2560, 512)
        run_shape("e4b down8k ", 2560, 8192, 512)
        run_shape("e4b down16k", 2560, 16384, 512)
        run_shape("e4b q      ", 2048, 2560, 512)
        run_shape("e4b wo     ", 2560, 2048, 512)
        run_shape("g2 gate    ", 9216, 2304, 512)
        run_shape("g2 down    ", 2304, 9216, 512)
        run_shape("g2 q       ", 2048, 2304, 512)
        run_shape("g12 gate   ", 15360, 3840, 512)
        run_shape("g12 down   ", 3840, 15360, 512)
        run_shape("g12 q      ", 4096, 3840, 512)
        for (sk in [3, 4]) {
            run_shape_split("e2b down12k", 1536, 12288, 512, sk)
            run_shape_split("e4b down16k", 2560, 16384, 512, sk)
            run_shape_split("g12 down   ", 3840, 15360, 512, sk)
        }
        return
    }
    if (only == "splitk") {
        // the split arm against the whole GEMM at the same chunk count: one chunk through the split arm (ksplit = K) isolates the arm's own cost from the extra workgroups
        run_shape("g3 down    ", 1152, 6912, 512)
        run_shape("e2b down12k", 1536, 12288, 512)
        for (sk in [1, 2, 3, 4]) {
            run_shape_split("g3 down    ", 1152, 6912, 512, sk)
            run_shape_split("e2b down12k", 1536, 12288, 512, sk)
            run_shape_split("e4b down16k", 2560, 16384, 512, sk)
        }
        // the short-K and the one-wave shapes the wave model calls close: E2B's wo at K 2048, gemma-2's down, E4B's 8192-deep down
        run_shape("e2b wo     ", 1536, 2048, 512)
        run_shape("g2 down    ", 2304, 9216, 512)
        run_shape("e4b down8k ", 2560, 8192, 512)
        for (sk in [2, 3]) {
            run_shape_split("e2b wo     ", 1536, 2048, 512, sk)
            run_shape_split("g2 down    ", 2304, 9216, 512, sk)
            run_shape_split("e4b down8k ", 2560, 8192, 512, sk)
        }
        return
    }
    if (only == "q8i8") {
        if (!g_gpu.has_coopmat || !ensure_q8_batch_cmi8_cls()) {
            print("q8i8 reads the int8 KHR tile: it needs KHR cooperative matrices at subgroup 32\n")
            g_probe_exit = 1
            return
        }
        print("ATTRIBUTION SWEEP q8i8: the int8 KHR tile over a Q8_0 plane at a verify's rows, the 27B's gate and down, timing-only rows\n")
        for (round in range(2)) {
            for (rows in [16, 32]) {
                run_shape("r{round} gate@{rows}", 17408, 5120, rows, false, true)
                run_shape("r{round} down@{rows}", 5120, 17408, rows, false, true)
            }
        }
        return
    }
    if (only == "mmqsg") {
        run_mmq_sg()
        return
    }
    if (only == "mmqlay") {
        run_mmq_layout()
        return
    }
    if (only == "moeq" || only == "mmqd") {
        if (g_gpu.coopmat_mode != COOPMAT_MM) {
            print("{only} reads the KHR arm - run with DASLLAMA_COOPMAT=mm\n")
            g_probe_exit = 1
            return
        }
        let k4 = int(KqFmt.k4)
        let k5 = int(KqFmt.k5)
        let q8 = int(KqFmt.q8)
        for (f in fixed_array(k4, k5, int(KqFmt.k6), q8)) {
            verify(cm2_cls_ensure(f, 32l) && cm2_cls_ensure(f, CM2_TC_E) && mmq_cls_ensure(f, false) && mmq_cls_ensure(f, true), "the int8 probe cells' pipelines must engage")
        }
        verify(ensure_mmq_feed_cls() && ensure_mmq_feed16_cls(), "the int8 probe cells' feeds must engage")
        for (round in range(2)) {
            if (only == "moeq") {   // the 35B's routed block: gate / up Q4_K over the window's rows, down Q5_K and Q6_K over the hidden rows
                var cnt <- moe35_bucket_counts()
                run_moeq_shape(k4, "r{round} 35B gate/up k4", 512, 2048, 512, cnt)
                run_moeq_shape(k5, "r{round} 35B down k5   ", 2048, 512, 0, cnt)
                run_moeq_shape(int(KqFmt.k6), "r{round} 35B down k6   ", 2048, 512, 0, cnt)
                delete cnt
            } else {   //! its dense Q8_0 sites at a 512-row window: the recurrent qkv, z and out planes, an attention q
                var one <- [512]
                for (shape in fixed_array((name = "qkv 8192x2048", d = 8192, n = 2048), (name = "z   4096x2048", d = 4096, n = 2048),
                        (name = "out 2048x4096", d = 2048, n = 4096), (name = "q   2048x2048", d = 2048, n = 2048))) {
                    run_moeq_shape(q8, "r{round} q8 {shape.name}", shape.d, shape.n, 0, one)
                }
                delete one
            }
        }
        return
    }
    if (only == "moeq20" || only == "moeq10") {
        if (g_gpu.coopmat_mode != COOPMAT_MM) {
            print("{only} reads the KHR arm - run with DASLLAMA_COOPMAT=mm\n")
            g_probe_exit = 1
            return
        }
        let q10 = only == "moeq10"
        let fmt = int(q10 ? KqFmt.q10 : KqFmt.q20)
        let q20 = int(KqFmt.q20)
        verify(cm2_cls_ensure(fmt, 32l) && cm2_cls_ensure(fmt, CM2_TC_E) && mmq_cls_ensure(fmt, false) && mmq_cls_ensure(fmt, true)
            && ensure_mmq_feed_cls() && ensure_mmq_feed16_cls(), "the low-bit window race's pipelines must engage")
        verify(!q10 || (ensure_probe_q10_mmq01_cls() && ensure_probe_q10_mmqs01_cls() && cm2_cls_ensure(q20, 32l) && cm2_cls_ensure(q20, CM2_TC_E)
            && mmq_cls_ensure(q20, false) && mmq_cls_ensure(q20, true)), "the q10 race's alternate and q20 pipelines must engage")
        let more = q10 ? "; the int8 tile's +-1 staging against its 0/1 staging; the dense 4096 x 14336 rows at 512 tokens, one plane (cache-resident) and 13 planes (past the cache), q20 beside" : ""
        print("RACE {only}: the {kq_fmt_of_slot(fmt)} routed block's f16 KHR tile against its int8 tile, the window's expert schedule{more}\n")
        for (round in range(2)) {
            for (alt in range(q10 ? 2 : 1)) {
                g_moeq_alt01 = alt == 1
                let tag = q10 ? (alt == 1 ? " i8 0/1" : " i8 +-1") : ""
                for (toks in [32, 77, 128]) {   // 77: a window off the token tile's multiples
                    var cnt <- moefn_bucket_counts(60, toks * 4)
                    run_moeq_shape(fmt, "r{round}{tag} qmoe t{toks} gate/up", 1408, 2048, toks, cnt)
                    run_moeq_shape(fmt, "r{round}{tag} qmoe t{toks} down   ", 2048, 1408, 0, cnt)
                    delete cnt
                }
                var cfn <- moefn_bucket_counts(512, 1280)
                run_moeq_shape(fmt, "r{round}{tag} fnext t128 gate/up", 640, 2560, 128, cfn)
                run_moeq_shape(fmt, "r{round}{tag} fnext t128 down   ", 2560, 640, 0, cfn)
                delete cfn
            }
            g_moeq_alt01 = false
            if (q10) {
                var one <- [512]
                var ring <- [for (_i in range(13)); 512]
                for (f in fixed_array(fmt, q20)) {
                    run_moeq_shape(f, "r{round} {kq_fmt_of_slot(f)} dense 4096x14336 t512 one plane  ", 4096, 14336, 0, one)
                    run_moeq_shape(f, "r{round} {kq_fmt_of_slot(f)} dense 4096x14336 t512 13 planes", 4096, 14336, 0, ring)
                }
                delete one
                delete ring
            }
        }
        return
    }
    if (only == "moekhr") {
        if (g_gpu.coopmat_mode != COOPMAT_MM) {
            print("moekhr reads the KHR arm - run with DASLLAMA_COOPMAT=mm\n")
            g_probe_exit = 1
            return
        }
        let fmts = fixed_array(int(KqFmt.k2), int(KqFmt.tq2), int(KqFmt.tq1))
        for (f in fmts) {
            verify(cm2_cls_ensure(f, 32l) && cm2_cls_ensure(f, CM2_TC_E) && moeq_rot_ensure(f), "the KHR window race's pipelines must engage")
        }
        print("RACE moekhr: the k2, tq2 and tq1 KHR window tile against its rotated K walk (alternate stamps {vk_alt_stamps()}), the routed block's expert schedule and the dense 4096 x 14336 rows, one plane and 13 planes\n")
        g_moeq_rot = true
        for (round in range(2)) {
            for (f in fmts) {
                for (toks in [32, 77, 128]) {   // 77: a window off the token tile's multiples
                    var cnt <- moefn_bucket_counts(60, toks * 4)
                    run_moeq_shape(f, "r{round} {kq_fmt_of_slot(f)} qmoe t{toks} gate/up", 1408, 2048, toks, cnt)
                    run_moeq_shape(f, "r{round} {kq_fmt_of_slot(f)} qmoe t{toks} down   ", 2048, 1408, 0, cnt)
                    delete cnt
                }
                for (toks in [32, 77, 128, 512]) {
                    var one <- [toks]
                    var ring <- [for (_i in range(13)); toks]
                    run_moeq_shape(f, "r{round} {kq_fmt_of_slot(f)} dense 4096x14336 t{toks} one plane  ", 4096, 14336, 0, one)
                    run_moeq_shape(f, "r{round} {kq_fmt_of_slot(f)} dense 4096x14336 t{toks} 13 planes", 4096, 14336, 0, ring)
                    delete one
                    delete ring
                }
            }
        }
        g_moeq_rot = false
        return
    }
    if (only == "moeiq" || only == "moeiq:") {
        if (g_gpu.coopmat_mode != COOPMAT_MM) {
            print("moeiq reads the KHR arm - run with DASLLAMA_COOPMAT=mm\n")
            g_probe_exit = 1
            return
        }
        let gu = fixed_array(int(KqFmt.iq4xs), int(KqFmt.iq3s4), int(KqFmt.iq3s), int(KqFmt.iq3xxs), int(KqFmt.iq2s), int(KqFmt.k4), int(KqFmt.k5), int(KqFmt.k6), int(KqFmt.q8))
        let dn = fixed_array(int(KqFmt.iq4nl32), int(KqFmt.q20))
        let one = only == "moeiq:"
        if (one && find_index(gu, cm2_fmt) < 0 && find_index(dn, cm2_fmt) < 0) {
            print("moeiq:<fmt> takes iq4xs, iq3s4, iq3s, iq3xxs, iq2s, k4, k5, k6 or q8 (gate and up), iq4nl32 or q20 (down)\n")
            g_probe_exit = 1
            return
        }
        for (f in gu) {
            verify((one && f != cm2_fmt) || (cm2_cls_ensure(f, 32l) && cm2_cls_ensure(f, CM2_TC_E) && moeq_rot_ensure(f)), "the IQ window race's pipelines must engage")
        }
        for (f in dn) {
            verify((one && f != cm2_fmt) || (cm2_cls_ensure(f, 32l) && cm2_cls_ensure(f, CM2_TC_E) && moeq_rot_ensure(f)), "the IQ window race's pipelines must engage")
        }
        print("RACE moeiq: the codebook and grid members' KHR window tile against its rotated K walk at Flash-Next's expert shapes, a 4096-token window top-10 over 256 experts, {one ? "one round" : "two rounds"}\n")
        g_moeq_rot = true
        g_moeq_quick = one
        for (round in range(one ? 1 : 2)) {
            var cnt <- moefn_bucket_counts(256, 40960)
            for (f in gu) {
                if (!one || f == cm2_fmt) {
                    run_moeq_shape(f, "r{round} {kq_fmt_of_slot(f)} fnext t4096 gate/up", 640, 2560, 4096, cnt)
                }
            }
            for (f in dn) {
                if (!one || f == cm2_fmt) {
                    run_moeq_shape(f, "r{round} {kq_fmt_of_slot(f)} fnext t4096 down   ", 2560, 640, 0, cnt)
                }
            }
            delete cnt
        }
        g_moeq_rot = false
        g_moeq_quick = false
        return
    }
    if (only == "khrsk") {
        // the q8 dense GEMM race on the KHR arm, both forms in ONE process, two rounds so drift shows: the q8-fed mul_mm
        // L-tile (run_shape's whole arm) against the KHR kq tile whole (split1) and under 2, 3 and 4 k chunks with the
        // reduce, at the shapes the wave model decides - gemma-3-1b's down, E2B's gate/up (wide, shallow), its downs and
        // wo (the shortest K the path takes), E4B's downs (the deepest)
        if (g_gpu.coopmat_mode != COOPMAT_MM) {
            print("khrsk reads the KHR arm - run with DASLLAMA_COOPMAT=mm\n")
            g_probe_exit = 1
            return
        }
        for (round in range(2)) {
            for (shape in fixed_array((name = "g3 down    ", d = 1152, n = 6912), (name = "e2b gate/up", d = 6144, n = 1536), (name = "e2b down6k ", d = 1536, n = 6144),
                    (name = "e2b down12k", d = 1536, n = 12288), (name = "e2b wo     ", d = 1536, n = 2048), (name = "e4b down8k ", d = 2560, n = 8192), (name = "e4b down16k", d = 2560, n = 16384))) {
                run_shape("r{round} {shape.name}", shape.d, shape.n, 512)
                for (sk in [1, 2, 3, 4]) {
                    run_shape_split("r{round} {shape.name}", shape.d, shape.n, 512, sk, true)
                }
            }
        }
        return
    }
    if (only == "small") {
        for (dim in [1152, 2560, 3840]) {
            run_small_kernels(dim)
        }
        return
    }
    if (only == "barform") {
        verify(ensure_cls_ar(), "the add+rms class rail must engage")
        run_barrier_forms(1152)
        run_barrier_forms(2560)
        return
    }
    if (only == "lastwg") {
        verify(ensure_px_lw_gemv() && ensure_px_lw_gemv_last() && ensure_cls_ar(), "the last-workgroup probe's class rails must engage")
        for (dim in [1152, 2560, 3840]) {
            run_lastwg(dim)
        }
        return
    }
    if (only == "mmqx") {
        verify(ensure_mmqpx_k4() && ensure_mmqpx_k4b() && ensure_mmqpx_k4c() && ensure_mmqpx_k4d() && kq_batch_cls_ensure(int(KqFmt.k4), false), "integer probe pipelines must engage")
        run_mmq_shape("q4k gate", 9728, 2560, 512)
        run_mmq_shape("q4k down", 2560, 9728, 512)
        run_mmq_shape("q4k q/wo", 4096, 2560, 512)
        return
    }
    if (only == "khrx") {
        verify(ensure_khrpx_nil() && ensure_khrpx_ship() && ensure_khrpx_dec4() && ensure_kq_batch_k4_khr_cls()
            && ensure_khrpx_f32a() && ensure_khrpx_strip() && ensure_khrpx_wg128()
            && kq_batch_cls_ensure(int(KqFmt.k4), false), "KHR probe pipelines must engage")
        run_khr_shape("q4k gate", 9728, 2560, 512)
        run_khr_shape("q4k down", 2560, 9728, 512)
        run_khr_shape("q4k q/wo", 4096, 2560, 512)
        run_khr_shape("q4k gate 300", 9728, 2560, 300)   //! a partial window: the last token tile takes the edge store
        return
    }
    if (only == "khrprof") {
        verify(ensure_khrpx_nil() && ensure_khrpx_ship() && ensure_khrpx_dec4() && ensure_kq_batch_k4_khr_cls()
            && ensure_khrpx_f32a() && ensure_khrpx_strip() && ensure_khrpx_wg128()
            && kq_batch_cls_ensure(int(KqFmt.k4), false), "KHR probe pipelines must engage")
        run_khr_shape("q4k gate", 9728, 2560, 512, true)
        return
    }
    if (only == "cm2x") {
        if (!g_gpu.has_coopmat2) {
            print("no coopmat2 on this device\n")
            return
        }
        verify(ensure_cm2px_nil() && ensure_cm2px_flat() && ensure_cm2px_lit() && ensure_cm2px_f16a()
            && ensure_cm2px_push(), "cm2 probe pipelines must engage")
        run_cm2x_shape("gate/up", 8192, 3072, 512)
        run_cm2x_shape("down   ", 3072, 8192, 512)
        return
    }
    if (only == "gate" || only == "") {
        run_shape("gate/up", 8192, 3072, 512)
    }
    if (only == "down" || only == "") {
        run_shape("down   ", 3072, 8192, 512)
    }
    if (only == "q" || only == "") {
        run_shape("q/wo   ", 3072, 3072, 512)
    }
    if (only == "kv" || only == "") {
        run_shape("k/v    ", 1024, 3072, 512)
    }
    if (only == "kvm" || only == "") {
        run_shape("k+v mrg", 2048, 3072, 512)
    }
    if (only == "qkv" || only == "") {
        run_shape("qkv mrg", 5120, 3072, 512)
    }
}

[export]
def main : int {
    run_probe()
    return g_probe_exit
}
