options gen2
options _comment_hygiene = true
options _metal_manual_dispatch = true   // PERMANENT opt-out: single-dispatch synchronous donor BELOW the engine-graph layer (kn_*/hz live in dasllama_metal_common, which requires dasllama_common -> this module — a cycle). No graph, no intra-encoder hazard surface; the same cycle forces this module's OWN device/queue (the one-device-per-family rule's licensed exception). Moving kn_* into das_metal_boost would lift this.
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward

module dasllama_metal_gemm shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_math
require metal/msl_shader
require metal/das_metal_boost
require dasllama/dasllama_env        // the dump knob
require dasllama/dasllama_gpu_tier   // kernel_dump_save

// The Metal Q8 GEMM kernels: y[ntok x d] = X[ntok x n] . W[d x n]^T over Q8 blocks with f32 scales. Two kernels, both 128
// threads (4 simdgroups) per threadgroup: a 32x32-C-block kernel for small grids and a 64x64 one that wins ~1.6x on every
// big shape but starves below ~128 threadgroups (`gemm_use64`). Per 32-k step each kernel dequantizes Q8 activation and
// weight blocks into f16 threadgroup tiles with run-staging, barriers, and runs 8x8 simdgroup tiles via the mixed mac
// (f32 accumulators, f16 operands): pinned runs compare against the CPU within relative tolerance, not bit-exact.
// No model serves through them: the fixture entry uploads a test's or a lab's planes for one call (the kernel labs read
// the MSL text directly), and the module's [init] registers the Metal home's device witness.

class MetalQ8Gemm {
    @ssbo @binding = 0 wq : array<byte4>    // W [d x n] row-major Q8 quants (byte4 view — 4-wide loads)
    @ssbo @binding = 1 ws : array<float>    // W scales [d x n/32]
    @ssbo @binding = 2 xq : array<byte4>    // X [M' x n] Q8 quants (M' = 64-padded ntok)
    @ssbo @binding = 3 xs : array<float>    // X scales [M' x n/32]
    @ssbo @binding = 4 y : array<float>     // Y [M' x d]
    @uniform @binding = 5 kdim : uint       // n (K)
    @uniform @binding = 6 ndim : uint       // d (N)
    @workgroup ta : float16[1024]           // A block: 32 tokens x 32 k, dequantized
    @workgroup tb : float16[1024]           // B block: 32 k x 32 outputs, dequantized + transposed

    [metal_kernel(name="metal_q8_gemm_msl")]
    def metal_q8_gemm {
        let lid = gl_LocalInvocationID.x
        let sg = gl_SubgroupID
        let ntileN = ndim / 32u
        let mBase = (gl_WorkGroupID.x / ntileN) * 32u
        let nBase = (gl_WorkGroupID.x % ntileN) * 32u
        let qm = (sg / 2u) * 16u            // this simdgroup's 16x16 quadrant of the C block
        let qn = (sg % 2u) * 16u
        var c00, c01, c10, c11 : simdgroup_float8x8
        let kdim4 = kdim / 4u
        let run = lid % 64u                 // 64 A runs on threads 0-63, 64 B runs on 64-127
        let rr = run / 2u                   // row within the 32-row tile
        let c0 = (run % 2u) * 16u           // k offset within the 32-k block
        var kb = 0u
        while (kb * 32u < kdim) {
            let k40 = (kb * 32u + c0) / 4u
            if (lid < 64u) {
                let s = xs[(mBase + rr) * (kdim / 32u) + kb]
                let src = (mBase + rr) * kdim4 + k40
                let dst = rr * 32u + c0
                var i4 = 0u
                while (i4 < 4u) {
                    let v = float4(int4(xq[src + i4])) * s
                    let o = dst + i4 * 4u
                    ta[o] = float16(v.x)
                    ta[o + 1u] = float16(v.y)
                    ta[o + 2u] = float16(v.z)
                    ta[o + 3u] = float16(v.w)
                    i4++
                }
            } else {
                let s = ws[(nBase + rr) * (kdim / 32u) + kb]
                let src = (nBase + rr) * kdim4 + k40
                var i4 = 0u
                while (i4 < 4u) {
                    let v = float4(int4(wq[src + i4])) * s
                    let o = c0 + i4 * 4u
                    tb[o * 32u + rr] = float16(v.x)
                    tb[(o + 1u) * 32u + rr] = float16(v.y)
                    tb[(o + 2u) * 32u + rr] = float16(v.z)
                    tb[(o + 3u) * 32u + rr] = float16(v.w)
                    i4++
                }
            }
            barrier()
            var k8 = 0u
            while (k8 < 32u) {
                var a0, a1, b0, b1 : simdgroup_half8x8
                simdgroup_load(a0, ta, qm * 32u + k8, 32u)
                simdgroup_load(a1, ta, (qm + 8u) * 32u + k8, 32u)
                simdgroup_load(b0, tb, k8 * 32u + qn, 32u)
                simdgroup_load(b1, tb, k8 * 32u + (qn + 8u), 32u)
                simdgroup_multiply_accumulate(c00, a0, b0, c00)
                simdgroup_multiply_accumulate(c01, a0, b1, c01)
                simdgroup_multiply_accumulate(c10, a1, b0, c10)
                simdgroup_multiply_accumulate(c11, a1, b1, c11)
                k8 += 8u
            }
            barrier()
            kb++
        }
        let row0 = mBase + qm
        let col0 = nBase + qn
        simdgroup_store(c00, y, row0 * ndim + col0, ndim)
        simdgroup_store(c01, y, row0 * ndim + (col0 + 8u), ndim)
        simdgroup_store(c10, y, (row0 + 8u) * ndim + col0, ndim)
        simdgroup_store(c11, y, (row0 + 8u) * ndim + (col0 + 8u), ndim)
    }
}

// 64x64 C block per threadgroup: halves device re-read vs 32x32, 16 macs per 8 tile loads.
// Requires d % 64 == 0 and a big grid; driver falls back to MetalQ8Gemm otherwise.
class MetalQ8Gemm64 {
    @ssbo @binding = 0 wq : array<byte4>    // W [d x n] row-major Q8 quants (byte4 view)
    @ssbo @binding = 1 ws : array<float>    // W scales [d x n/32]
    @ssbo @binding = 2 xq : array<byte4>    // X [M' x n] Q8 quants (M' = 64-padded ntok)
    @ssbo @binding = 3 xs : array<float>    // X scales [M' x n/32]
    @ssbo @binding = 4 y : array<float>     // Y [M' x d]
    @uniform @binding = 5 kdim : uint       // n (K)
    @uniform @binding = 6 ndim : uint       // d (N)
    @workgroup ta : float16[2048]           // A block: 64 tokens x 32 k, dequantized
    @workgroup tb : float16[2048]           // B block: 32 k x 64 outputs, dequantized + transposed

    [metal_kernel(name="metal_q8_gemm64_msl")]
    def metal_q8_gemm64 {
        let lid = gl_LocalInvocationID.x
        let sg = gl_SubgroupID
        let ntileN = ndim / 64u
        let mBase = (gl_WorkGroupID.x / ntileN) * 64u
        let nBase = (gl_WorkGroupID.x % ntileN) * 64u
        let qm = (sg / 2u) * 32u            // this simdgroup's 32x32 quadrant of the C block
        let qn = (sg % 2u) * 32u
        var mc : simdgroup_float8x8[16]     // 4x4 tile quadrant
        let kdim4 = kdim / 4u
        let ra = lid / 2u                   // one A run and one B run per thread
        let c0a = (lid % 2u) * 16u
        var kb = 0u
        while (kb * 32u < kdim) {
            {
                let s = xs[(mBase + ra) * (kdim / 32u) + kb]
                let src = (mBase + ra) * kdim4 + (kb * 32u + c0a) / 4u
                let dst = ra * 32u + c0a
                var i4 = 0u
                while (i4 < 4u) {
                    let v = float4(int4(xq[src + i4])) * s
                    let o = dst + i4 * 4u
                    ta[o] = float16(v.x)
                    ta[o + 1u] = float16(v.y)
                    ta[o + 2u] = float16(v.z)
                    ta[o + 3u] = float16(v.w)
                    i4++
                }
            }
            {
                let sw = ws[(nBase + ra) * (kdim / 32u) + kb]
                let srcw = (nBase + ra) * kdim4 + (kb * 32u + c0a) / 4u
                var j4 = 0u
                while (j4 < 4u) {
                    let v = float4(int4(wq[srcw + j4])) * sw
                    let o = c0a + j4 * 4u
                    tb[o * 64u + ra] = float16(v.x)
                    tb[(o + 1u) * 64u + ra] = float16(v.y)
                    tb[(o + 2u) * 64u + ra] = float16(v.z)
                    tb[(o + 3u) * 64u + ra] = float16(v.w)
                    j4++
                }
            }
            barrier()
            // math ROLLED over matrix arrays + das-pointer tile bumps (hand-unrolled
            // spelling measured max_threads 704 — an occupancy tier down)
            var ma, mb : simdgroup_half8x8[4]
            var acur = unsafe(addr(ta[qm * 32u]))
            var bcur = unsafe(addr(tb[qn]))
            for [unroll_full] (_k8 in range(4)) {
                for [unroll_full] (i in range(4)) {
                    simdgroup_load(ma[i], acur, uint(i) * 256u, 32u)
                }
                for [unroll_full] (i in range(4)) {
                    simdgroup_load(mb[i], bcur, uint(i) * 8u, 64u)
                }
                for [unroll_full] (i in range(16)) {
                    simdgroup_multiply_accumulate(mc[i], ma[i / 4], mb[i % 4], mc[i])
                }
                acur = unsafe(acur + 8)
                bcur = unsafe(bcur + 512)
            }
            barrier()
            kb++
        }
        let row0 = mBase + qm
        let col0 = nBase + qn
        for [unroll_full] (i in range(16)) {
            simdgroup_store(mc[i], y, (row0 + uint(i / 4) * 8u) * ndim + col0 + uint(i % 4) * 8u, ndim)
        }
    }
}

//! Pick the 64x64 kernel when the shape divides evenly and the grid is big enough to fill the
//! GPU (below ~128 threadgroups the 32x32 kernel's occupancy wins — lab-measured on M1 Max).
//! Shared with the resident-prefill driver so both dispatch paths agree.
def public gemm_use64(mp, d : int64) : bool => (d % 64l) == 0l && (mp / 64l) * (d / 64l) >= 128l

// ===== host driver =====

var private g_dev : MetalDevice?
var private g_queue : MetalCommandQueue?
var private g_pso : MetalComputePipeline?
var private g_pso64 : MetalComputePipeline?
var private g_failed = false

//! Release every GPU object the driver holds (pipelines, queue, device) - the tests' leak-gate rail. The next fixture call
//! re-initializes lazily.
def public metal_gemm_shutdown {
    if (g_pso != null) {
        metal_release(g_pso)
        g_pso = null
    }
    if (g_pso64 != null) {
        metal_release(g_pso64)
        g_pso64 = null
    }
    if (g_queue != null) {
        metal_release(g_queue)
        g_queue = null
    }
    if (g_dev != null) {
        metal_release(g_dev)
        g_dev = null
    }
    g_failed = false
}

//! this context's GEMM driver down at its end, as the decode and prefill drivers' `metal_context_shutdown`
[finalize, arch(at="../ARCHITECTURE_GPU_METAL_LIFECYCLE.md#metal-family-lifecycle")]
def private metal_gemm_context_shutdown {
    return if (g_dev == null)
    metal_gemm_shutdown()
}

def private metal_gemm_init : bool {
    if (g_pso != null) {
        return true
    }
    if (g_failed) {
        return false
    }
    g_dev = metal_create_system_default_device()
    if (g_dev == null) {
        g_failed = true
        return false
    }
    g_queue = metal_new_command_queue(g_dev)
    var err : string
    kernel_dump_save(g_env_metal.msl_dump, "{metal_q8_gemm_msl_entry}.metal", "DASLLAMA_METAL_MSL_DUMP", metal_q8_gemm_msl)
    kernel_dump_save(g_env_metal.msl_dump, "{metal_q8_gemm64_msl_entry}.metal", "DASLLAMA_METAL_MSL_DUMP", metal_q8_gemm64_msl)
    g_pso = pipeline_from_source(g_dev, metal_q8_gemm_msl, metal_q8_gemm_msl_entry, metal_q8_gemm_msl_fastmath, err)
    if (g_pso != null) {
        g_pso64 = pipeline_from_source(g_dev, metal_q8_gemm64_msl, metal_q8_gemm64_msl_entry, metal_q8_gemm64_msl_fastmath, err)
    }
    if (g_pso == null || g_pso64 == null) {
        to_log(LOG_ERROR, "dasLLAMA metal: kernel compile failed - {err}\n")
        if (g_pso != null) {
            metal_release(g_pso)
            g_pso = null
        }
        metal_release(g_queue)
        g_queue = null
        metal_release(g_dev)
        g_dev = null
        g_failed = true
        return false
    }
    return true
}

//! a buffer of `cap` bytes holding `bytes` from `src`, the rest zero (the kernels have no edge masking)
def private upload(src : void?; bytes, cap : uint64) : MetalBuffer? {
    var buf = metal_new_buffer(g_dev, cap)
    unsafe {
        memset8(metal_buffer_contents(buf), 0u8, int(cap))
        memcpy(metal_buffer_contents(buf), src, bytes)
    }
    return buf
}

//! The kernels' fixture entry: `y`[ntok x d] = X[ntok x n] . W[d x n]^T on the device, every operand uploaded for this
//! call and released after it. Answers "" where it ran, else the reason: a shape off the 32-wide tiles, no device or no
//! pipelines, a failed dispatch
def public metal_q8_gemm_fixture(var y : array<float>; var wq : array<int8>; var ws : array<float>; var xq : array<int8>;
                                 var xs : array<float>; n, d, ntok : int64) : string {
    return "the GEMM is {d} x {n}, off the 32-wide tiles" if ((n % 32l) != 0l || (d % 32l) != 0l)
    return "no Metal device, or its pipelines did not build" if (!metal_gemm_init())
    let nb = n / 32l
    let mp = ((ntok + 63l) / 64l) * 64l
    var kd = uint(n)
    var nd = uint(d)
    var bufs <- [upload(unsafe(addr<void?>(wq[0])), uint64(d * n), uint64(d * n)),
        upload(unsafe(addr<void?>(ws[0])), uint64(d * nb * 4l), uint64(d * nb * 4l)),
        upload(unsafe(addr<void?>(xq[0])), uint64(ntok * n), uint64(mp * n)),
        upload(unsafe(addr<void?>(xs[0])), uint64(ntok * nb * 4l), uint64(mp * nb * 4l)),
        upload(null, 0ul, uint64(mp * d * 4l)),
        upload(unsafe(addr<void?>(kd)), 4ul, 4ul),
        upload(unsafe(addr<void?>(nd)), 4ul, 4ul)]
    var err : string
    let use64 = gemm_use64(mp, d)
    let groups = uint(use64 ? (mp / 64l) * (d / 64l) : (mp / 32l) * (d / 32l))
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {
        metal_set_pipeline(enc, use64 ? g_pso64 : g_pso)
        metal_set_threadgroup_memory_length(enc, use64 ? metal_q8_gemm64_msl_tgmem : metal_q8_gemm_msl_tgmem, 0)
        for (b, i in bufs, count()) {
            metal_set_buffer(enc, b, 0ul, i)
        }
        metal_dispatch_threadgroups(enc, uint3(groups, 1u, 1u), uint3(128u, 1u, 1u))
    }
    if (ran) {
        y |> resize(ntok * d)
        unsafe {
            memcpy(addr<void?>(y[0]), metal_buffer_contents(bufs[4]), uint64(ntok * d * 4l))
        }
    }
    for (b in bufs) {
        metal_release(b)
    }
    unsafe {
        delete bufs   //! the handled buffers were released above: the delete frees the array alone
    }
    return ran ? "" : "the dispatch failed ({err})"
}

//! the Metal home's device witness: a system default device exists on this box
def private metal_device_probe : bool {
    if (g_pso != null) {
        return true
    }
    let dev = metal_create_system_default_device()
    if (dev == null) {
        return false
    }
    metal_release(dev)
    return true
}

[init]
def private dasllama_metal_gemm_register {
    register_metal_device_witness(@@metal_device_probe)
}
