options gen2
options _keep_kernel_classes = true    // the cells run these classes on the CPU as the reference
options indenting = 4

// Metal-4 tensor ops (mpp::tensor_ops::matmul2d) through the das kernel rail: each tmm2d_*
// call lowers to a generated preamble helper building tensor_inline views over the plain
// buffer binds (no host MTLTensor). Data is integer-valued (and scales are powers of two),
// so every float accumulation order is exact — GPU must equal the CPU-replayed stub EXACTLY.
// The emitted-source asserts run on every platform; the dispatch half is Apple-only.

require dastest/testing_boost public
require strings
require metal/msl_shader
require daslib/math_bits   // float_bits_to_uint — bf16 halfword construction
require daslib/f16_cvt   // f32_to_f16 — the f16s scale plane
require _metal_common  // nolint:STYLE030,LINT019 — used only inside the Apple static_if half; off-Apple lint sees the branch compiled out

let M = 8
let N = 16
let KK = 64
let NB = KK / 32
let SGS = 2u

class TmmKernels {
    @ssbo @binding = 0 xa : array<float>     // A: M x KK f32 activations (bf16 case)
    @ssbo @binding = 1 wb : array<uint16>    // W: N x KK bf16 halfwords
    @ssbo @binding = 2 oc : array<float>     // C: M x N
    @ssbo @binding = 3 aq : array<int8>      // A: M x KK int8 quants (q8 case)
    @ssbo @binding = 4 asf : array<float>    // as: M x NB activation block scales
    @ssbo @binding = 5 wq : array<int8>      // W: N x KK int8 quants
    @ssbo @binding = 6 wsf : array<float>    // ws: N x NB weight block scales
    @ssbo @binding = 7 wsh : array<uint16>   // ws as binary16 halfwords (the f16s twin)
    @ssbo @binding = 8 bsh : array<float16>  // q8b: 34B-interleaved W blob, half-scale view
    @ssbo @binding = 9 bqb : array<int8>     // q8b: the SAME blob layout, byte view
    @ssbo @binding = 10 och : array<float16> // C half twin (the store_half arm)
    @ssbo @binding = 11 xah : array<float16> // A half twin (the q8uh half-stream arm)
    @ssbo @binding = 12 wh : array<float16>  // W: N x KK device-half panel (the hw/hwh arms)

    [metal_kernel(name="tmm_bf16_msl", float_a_ok=true), marker(no_coverage)]
    def tmm_bf16_k {
        let ap = unsafe(addr(xa[0]))
        let wp = unsafe(addr(wb[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_f32_bf16_f32(8u, 16u, 2u, ap, 64u, wp, 64u, cp, 16u, 64u)
    }

    [metal_kernel(name="tmm_q8_msl"), marker(no_coverage)]
    def tmm_q8_k {
        let ap = unsafe(addr(aq[0]))
        let sp = unsafe(addr(asf[0]))
        let wp = unsafe(addr(wq[0]))
        let vp = unsafe(addr(wsf[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8_f32(8u, 16u, 2u, ap, 64u, sp, 2u, wp, 64u, vp, 2u, cp, 16u, 64u)
    }

    [metal_kernel(name="tmm_q8h_msl"), marker(no_coverage)]
    def tmm_q8h_k {
        let ap = unsafe(addr(aq[0]))
        let sp = unsafe(addr(asf[0]))
        let wp = unsafe(addr(wq[0]))
        let vp = unsafe(addr(wsh[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8_f16s(8u, 16u, 2u, ap, 64u, sp, 2u, wp, 64u, vp, 2u, cp, 16u, 64u)
    }

    @workgroup tga : float16[256]    // tg protocol: 8 x 32 flat A chunk
    @workgroup tgb : float16[512]    // 16 x 32 flat B chunk

    [metal_kernel(name="tmm_tg_msl"), marker(no_coverage)]
    def tmm_tg_k {
        var acc : float[128]
        let ap = unsafe(addr(xa[0]))
        let wp = unsafe(addr(wb[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_tg_begin(acc, 8u, 16u, 2u, 32u)
        var kb = 0u
        while (kb < 2u) {
            var i = gl_LocalInvocationID.x
            while (i < 256u) {
                tga[i] = float16(unsafe(ap[(i / 32u) * 64u + kb * 32u + i % 32u]))
                i += gl_WorkGroupSize.x
            }
            i = gl_LocalInvocationID.x
            while (i < 512u) {
                tgb[i] = float16(uint_bits_to_float(uint(unsafe(wp[(i / 32u) * 64u + kb * 32u + i % 32u])) << 16u))
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step(acc, tga, tgb, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
    }

    [metal_kernel(name="tmm_q8b_msl", float_a_ok=true), marker(no_coverage)]   // q8b has no half-A twin - the license is the only form
    def tmm_q8b_k {
        let sp = unsafe(addr(bsh[0]))
        let wp = unsafe(addr(bqb[2]))
        let ap = unsafe(addr(xa[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8b_f32(8u, 16u, 2u, sp, wp, ap, 64u, cp, 16u, 64u, 2u)
    }

    @workgroup tqu : float16[512]    // q8u: 16 wcols x 32 k dequant-staged W chunk

    @workgroup tgc : float16[512]    // nt protocol: 32 x 16 flat B chunk, NATURAL [kk][n]

    [metal_kernel(name="tmm_nt_msl"), marker(no_coverage)]
    def tmm_nt_k {
        var acc : float[128]
        let ap = unsafe(addr(xa[0]))
        let wp = unsafe(addr(wb[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_tg_begin_nt(acc, 8u, 16u, 2u, 32u)
        var kb = 0u
        while (kb < 2u) {
            var i = gl_LocalInvocationID.x
            while (i < 256u) {
                tga[i] = float16(unsafe(ap[(i / 32u) * 64u + kb * 32u + i % 32u]))
                i += gl_WorkGroupSize.x
            }
            i = gl_LocalInvocationID.x
            while (i < 512u) {
                // NATURAL layout: tgc[k][j] = W[j][k] — the mm must read it un-transposed
                let k = i / 16u
                let j = i % 16u
                tgc[i] = float16(uint_bits_to_float(uint(unsafe(wp[j * 64u + kb * 32u + k])) << 16u))
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step_nt(acc, tga, tgc, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
    }

    [metal_kernel(name="tmm_nth_msl"), marker(no_coverage)]
    def tmm_nth_k {
        var acc : float[128]
        let ap = unsafe(addr(xa[0]))
        let wp = unsafe(addr(wb[0]))
        var cp = unsafe(addr(och[0]))
        tmm2d_tg_begin_nt(acc, 8u, 16u, 2u, 32u)
        var kb = 0u
        while (kb < 2u) {
            var i = gl_LocalInvocationID.x
            while (i < 256u) {
                tga[i] = float16(unsafe(ap[(i / 32u) * 64u + kb * 32u + i % 32u]))
                i += gl_WorkGroupSize.x
            }
            i = gl_LocalInvocationID.x
            while (i < 512u) {
                let k = i / 16u
                let j = i % 16u
                tgc[i] = float16(uint_bits_to_float(uint(unsafe(wp[j * 64u + kb * 32u + k])) << 16u))
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step_nt(acc, tga, tgc, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_store_half(acc, cp, 8u, 16u, 16u)
    }

    [metal_kernel(name="tmm_devant_msl", float_a_ok=true), marker(no_coverage)]
    def tmm_devant_k {
        var acc : float[128]
        let wp = unsafe(addr(wb[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_tg_begin_devant(acc, 8u, 16u, 2u, 32u)
        var kb = 0u
        while (kb < 2u) {
            var i = gl_LocalInvocationID.x
            while (i < 512u) {
                let k = i / 16u
                let j = i % 16u
                tgc[i] = float16(uint_bits_to_float(uint(unsafe(wp[j * 64u + kb * 32u + k])) << 16u))
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step_devant(acc, unsafe(addr(xa[kb * 32u])), 64u, tgc, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
    }

    [metal_kernel(name="tmm_deva_msl", float_a_ok=true), marker(no_coverage)]
    def tmm_deva_k {
        var acc : float[128]
        let wp = unsafe(addr(wb[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_tg_begin_deva(acc, unsafe(addr(xa[0])), 8u, 16u, 2u, 32u)
        var kb = 0u
        while (kb < 2u) {
            var i = gl_LocalInvocationID.x
            while (i < 512u) {
                tgb[i] = float16(uint_bits_to_float(uint(unsafe(wp[(i / 32u) * 64u + kb * 32u + i % 32u])) << 16u))
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step_deva(acc, unsafe(addr(xa[kb * 32u])), 64u, tgb, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
    }

    [metal_kernel(name="tmm_devah_msl"), marker(no_coverage)]
    def tmm_devah_k {
        var acc : float[128]
        let wp = unsafe(addr(wb[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_tg_begin_deva(acc, unsafe(addr(xah[0])), 8u, 16u, 2u, 32u)
        var kb = 0u
        while (kb < 2u) {
            var i = gl_LocalInvocationID.x
            while (i < 512u) {
                tgb[i] = float16(uint_bits_to_float(uint(unsafe(wp[(i / 32u) * 64u + kb * 32u + i % 32u])) << 16u))
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step_deva(acc, unsafe(addr(xah[kb * 32u])), 64u, tgb, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
    }

    [metal_kernel(name="tmm_bfh_msl"), marker(no_coverage)]
    def tmm_bfh_k {
        let ap = unsafe(addr(xah[0]))
        let wp = unsafe(addr(wb[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_f32_bf16_f32(8u, 16u, 2u, ap, 64u, wp, 64u, cp, 16u, 64u)
    }

    [metal_kernel(name="tmm_hw_msl", float_a_ok=true), marker(no_coverage)]
    def tmm_hw_k {
        let ap = unsafe(addr(xa[0]))
        let wp = unsafe(addr(wh[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_f16w_f32(8u, 16u, 2u, ap, 64u, wp, 64u, cp, 16u, 64u)
    }

    [metal_kernel(name="tmm_hwh_msl"), marker(no_coverage)]
    def tmm_hwh_k {
        let ap = unsafe(addr(xah[0]))
        let wp = unsafe(addr(wh[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_f16w_f32(8u, 16u, 2u, ap, 64u, wp, 64u, cp, 16u, 64u)
    }

    [metal_kernel(name="tmm_q8u_msl", float_a_ok=true), marker(no_coverage)]
    def tmm_q8u_k {
        let sp = unsafe(addr(bsh[0]))
        let wp = unsafe(addr(bqb[2]))
        let ap = unsafe(addr(xa[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8u_f32(8u, 16u, 2u, tqu, sp, wp, ap, 64u, cp, 16u, 64u, 2u, gl_LocalInvocationIndex)
    }

    [metal_kernel(name="tmm_q8uh_msl"), marker(no_coverage)]
    def tmm_q8uh_k {
        let sp = unsafe(addr(bsh[0]))
        let wp = unsafe(addr(bqb[2]))
        let ap = unsafe(addr(xah[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8u_f32(8u, 16u, 2u, tqu, sp, wp, ap, 64u, cp, 16u, 64u, 2u, gl_LocalInvocationIndex)
    }
}

// The staged-footprint (bk) sweep. `bk` picks the emitted helper body; the das reference body
// ignores it entirely, so ONE CPU replay per K width is the oracle for every bk — a bk body that
// stages or walks the tile wrong disagrees with a replay that knows nothing about staging.
// `kk` and `ldwb` arrive as RUNTIME arguments (read from `dims`), so one kernel per bk covers the
// whole K sweep by dispatch. The W blob always carries LDWB blocks per column and a narrower kk
// reads the leading ones, so the same upload serves every width.
let KMAX = 128
let LDWB = KMAX / 32
let NCELL = 9

// cell index -> the K width it runs: cells 0-3 are bk = 64 and 4-7 bk = 128, both over
// 32/64/96/128 (so each bk meets a full 64-deep walk, a bare 32-deep tail, and both together);
// the last cell is the deva 72-half tile, which is a kk = 64 shape by construction
def private cell_kk(ci : int) : uint => ci == NCELL - 1 ? 64u : 32u * uint(ci % 4 + 1)

class TmmBkKernels {
    @ssbo @binding = 0 xah : array<float16>   // A: M x KMAX f16 activations, row stride KMAX
    @ssbo @binding = 1 wh : array<float16>    // W: N x KMAX device-half panel (the deva arm)
    @ssbo @binding = 2 bsh : array<float16>   // interleaved q8_0 blob, half-scale view
    @ssbo @binding = 3 bqb : array<int8>      // the SAME blob, byte view (quants pre-offset +2)
    @ssbo @binding = 4 oc : array<float>      // C: M x N
    @ssbo @binding = 5 dims : array<uint>     // dims[0] = kk, dims[1] = ldwb
    @workgroup tq64 : float16[1152]           // n*72: one 64-deep chunk
    @workgroup tq128 : float16[2304]          // n*144: two ping-pong 64-deep chunks
    @workgroup tgb : float16[1152]            // deva B tile, [n][72] — the padded-row arm

    [metal_kernel(name="tmm_bk64_msl"), marker(no_coverage)]
    def tmm_bk64_k {
        let sp = unsafe(addr(bsh[0]))
        let wp = unsafe(addr(bqb[2]))
        let ap = unsafe(addr(xah[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8u_f32(8u, 16u, 2u, tq64, sp, wp, ap, 128u, cp, 16u, dims[0], dims[1], gl_LocalInvocationIndex, 64u)
    }

    [metal_kernel(name="tmm_bk128_msl"), marker(no_coverage)]
    def tmm_bk128_k {
        let sp = unsafe(addr(bsh[0]))
        let wp = unsafe(addr(bqb[2]))
        let ap = unsafe(addr(xah[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8u_f32(8u, 16u, 2u, tq128, sp, wp, ap, 128u, cp, 16u, dims[0], dims[1], gl_LocalInvocationIndex, 128u)
    }

    // the deva arm at kk = 64: both sides stage [n][72] padded rows, so the step's B extent and
    // the das body's ldb have to agree on 72 or the tile reads the wrong halves
    [metal_kernel(name="tmm_deva72_msl"), marker(no_coverage)]
    def tmm_deva72_k {
        var acc : float[128]
        var cp = unsafe(addr(oc[0]))
        tmm2d_tg_begin_deva(acc, unsafe(addr(xah[0])), 8u, 16u, 2u, 64u)
        var i = gl_LocalInvocationID.x
        while (i < 1024u) {
            tgb[(i / 64u) * 72u + i % 64u] = wh[(i / 64u) * 128u + i % 64u]
            i += gl_WorkGroupSize.x
        }
        barrier()
        tmm2d_tg_step_deva(acc, unsafe(addr(xah[0])), 128u, tgb, 8u, 16u, 64u)
        barrier()
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
    }
}

def private fill_bk_oracle(var o : TmmBkKernels?) {
    o.xah |> resize(M * KMAX)
    o.wh |> resize(N * KMAX)
    o.oc |> resize(M * N)
    o.dims |> resize(2)
    for (i in range(M * KMAX)) {
        o.xah[i] = float16(float(i % 7 - 3))   // integer-valued -> f16-exact, any sum order exact
    }
    for (i in range(N * KMAX)) {
        o.wh[i] = float16(float(i % 9 - 4))
    }
    o.bsh |> resize(N * LDWB * 17)
    o.bqb |> resize(N * LDWB * 34)
    for (blk in range(N * LDWB)) {
        o.bsh[blk * 17] = float16(0.5 * float(1 << (blk % 3)))   // powers of two fold exact
        for (k in range(32)) {
            o.bqb[blk * 34 + 2 + k] = int8((blk * 7 + k * 3) % 19 - 9)
        }
    }
}

// Metal-4 availability probe: the tensor ops need the MPP framework + MSL 4.0 (macOS 26) —
// absent on older runners, where the GPU half must skip (a compile failure there is not a
// regression; on a Metal-4 box the real kernels still assert loudly).
def private metal4_available(dev) : bool {   // untyped: instantiated only inside the Apple half
    var err = ""
    let src = "#include <metal_stdlib>\n#include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>\nusing namespace metal;\nkernel void probe() \{\}\n"
    var lib = metal_new_library_from_source(dev, src, false, err)
    if (lib == null) {
        return false
    }
    metal_release(lib)
    return true
}

def private fill_oracle(var o : TmmKernels?) {
    o.xa |> resize(M * KK)
    o.wb |> resize(N * KK)
    o.oc |> resize(M * N)
    o.aq |> resize(M * KK)
    o.och |> resize(M * N)
    o.xah |> resize(M * KK)
    o.asf |> resize(M * NB)
    o.wq |> resize(N * KK)
    o.wsf |> resize(N * NB)
    o.wsh |> resize(N * NB)
    for (i in range(M * KK)) {
        o.xa[i] = float(i % 7 - 3)             // integer-valued -> exact in any sum order
        o.xah[i] = float16(o.xa[i])
        o.aq[i] = int8(i % 17 - 8)
    }
    o.wh |> resize(N * KK)
    for (i in range(N * KK)) {
        // bf16 halfword of an integer value: float bits >> 16 (values here are bf16-exact)
        o.wb[i] = uint16(float_bits_to_uint(float(i % 5 - 2)) >> 16u)
        o.wq[i] = int8((i * 3) % 15 - 7)
        o.wh[i] = float16(float(i % 9 - 4))    // integer-valued half panel: f16-exact
    }
    for (i in range(M * NB)) {
        o.asf[i] = float(1 << (i % 3))         // powers of two: scale folds exact
    }
    for (i in range(N * NB)) {
        let v = 0.5 * float(1 << (i % 4))
        o.wsf[i] = v
        o.wsh[i] = uint16(f32_to_f16(v))       // powers of two are f16-exact
    }
    // q8b blob: block (j*NB+b) = 2B f16 scale + 32 int8 quants, integer-valued and pow2-scaled
    o.bsh |> resize(N * NB * 17)
    o.bqb |> resize(N * NB * 34)
    for (blk in range(N * NB)) {
        o.bsh[blk * 17] = float16(0.5 * float(1 << (blk % 3)))
        for (k in range(32)) {
            o.bqb[blk * 34 + 2 + k] = int8((blk * 7 + k * 3) % 19 - 9)
        }
    }
}

[test(description = "tmm2d lowering generates the helpers and the MPP preamble, and the GPU result equals the CPU replay exactly.")]
def test_tensor_ops(t : T?) { // nolint:STYLE038 - flat list of generated-source assertions
    t |> run("tmm2d lowering: generated helpers + MPP preamble") @(t : T?) {
        t |> success(find(tmm_bf16_msl, "__das_tmm2d_bf_8_16_2") >= 0, "bf helper generated")
        t |> success(find(tmm_q8_msl, "__das_tmm2d_q8_8_16_2") >= 0, "q8 helper generated")
        t |> success(find(tmm_q8h_msl, "__das_tmm2d_q8h_8_16_2") >= 0, "q8h helper generated")
        t |> success(find(tmm_q8b_msl, "__das_tmm2d_q8b_8_16_2") >= 0, "q8b helper generated")
        t |> success(find(tmm_q8u_msl, "__das_tmm2d_q8u_8_16_2") >= 0, "q8u helper generated")
        t |> success(find(tmm_q8uh_msl, "__das_tmm2d_q8uh_8_16_2") >= 0, "q8uh (half-A) helper picked by the activation pointer type")
        t |> success(find(tmm_q8uh_msl, "device const half * a") >= 0 || find(tmm_q8uh_msl, "device half") >= 0, "q8uh streams a device-half A")
        t |> success(find(tmm_bfh_msl, "__das_tmm2d_bfh_8_16_2") >= 0, "bfh (half-A) helper picked by the activation pointer type")
        t |> success(find(tmm_bfh_msl, "device const half * a") >= 0, "bfh streams a device-half A")
        t |> success(find(tmm_hw_msl, "__das_tmm2d_hw_8_16_2") >= 0, "hw (device f16 W) helper generated")
        t |> success(find(tmm_hw_msl, "device const half * wv") >= 0, "hw takes a device-half W panel")
        t |> success(find(tmm_hw_msl, "threadgroup") < 0 || find(tmm_hw_msl, "threadgroup") > find(tmm_hw_msl, "kernel void"), "hw helper is all-device - no threadgroup staging, no barriers (class tgmem decls sit past the kernel sig)")
        t |> success(find(tmm_hwh_msl, "__das_tmm2d_hwh_8_16_2") >= 0, "hwh (half-A) helper picked by the activation pointer type")
        t |> success(find(tmm_hwh_msl, "device const half * a") >= 0, "hwh streams a device-half A")
        t |> success(find(tmm_deva_msl, "tensor<device float") >= 0, "deva float witness types a float A operand")
        t |> success(find(tmm_devah_msl, "tensor<device half") >= 0, "deva half witness types a half A operand")
        t |> success(find(tmm_devah_msl, "(device half *)") >= 0, "deva half step casts the stream to half")
        t |> success(find(tmm_q8u_msl, "multiply_accumulate") >= 0, "q8u holds an accumulate-mode C")
        // the RP law in the EMITTED words (the REVIEW.das cell greps the emitter's das source;
        // this pins the descriptor text itself): transpose flags + relaxed_precision=true
        t |> success(find(tmm_q8u_msl, ", false, true, true, matmul2d_descriptor::mode::multiply_accumulate") >= 0, "q8u descriptor carries relaxed_precision=true")
        t |> success(find(tmm_bf16_msl, ", false, true, true)") >= 0, "bf descriptor carries relaxed_precision=true")
        t |> success(find(tmm_hw_msl, ", false, true, true)") >= 0, "hw descriptor carries relaxed_precision=true")
        t |> success(find(tmm_tg_msl, "__tgop_acc.run(") >= 0, "tg protocol op emitted")
        t |> success(find(tmm_tg_msl, "multiply_accumulate") >= 0, "tg protocol runs in accumulate mode")
        t |> success(find(tmm_tg_msl, "__tgf_acc[__i] += ") < 0, "tg protocol per-element fold removed")
        t |> success(find(tmm_nth_msl, "half(__tgf_acc[__i])") >= 0, "store_half narrows per owned element")
        t |> success(find(tmm_tg_msl, "float acc[") < 0, "acc local suppressed on GPU")
        t |> success(find(tmm_bf16_msl, "MetalPerformancePrimitives") >= 0, "MPP include present")
        t |> success(find(tmm_bf16_msl, "mpp::tensor_ops") >= 0, "namespace present")
        t |> success(find(tmm_bf16_msl, "__das_tmm2d_bf_8_16_2(") < find(tmm_bf16_msl, "kernel void"), "helper precedes the kernel")
    }
    t |> run("tmm2d: GPU == CPU-replay exact") @(t : T?) {
        var oracle = new TmmKernels()
        fill_oracle(oracle)
        gl_LocalInvocationID = uint3(0u, 0u, 0u)
        gl_WorkGroupSize = uint3(1u, 1u, 1u)   // width-1 replay: staging strides cover whole tiles
        var want_bf, want_q8, want_q8h : array<float>
        oracle->tmm_bf16_k()
        want_bf := oracle.oc
        oracle->tmm_q8_k()
        want_q8 := oracle.oc
        oracle->tmm_q8h_k()
        want_q8h := oracle.oc
        var want_q8b : array<float>
        oracle->tmm_q8b_k()
        want_q8b := oracle.oc
        var want_q8u : array<float>
        oracle->tmm_q8u_k()
        want_q8u := oracle.oc
        var want_q8uh : array<float>
        oracle->tmm_q8uh_k()
        want_q8uh := oracle.oc
        var want_nt : array<float>
        oracle->tmm_nt_k()
        want_nt := oracle.oc
        var want_nth : array<float16>
        oracle->tmm_nth_k()
        want_nth := oracle.och
        var want_dv : array<float>
        oracle->tmm_devant_k()
        want_dv := oracle.oc
        var want_deva : array<float>
        oracle->tmm_deva_k()
        want_deva := oracle.oc
        var want_devah : array<float>
        oracle->tmm_devah_k()
        want_devah := oracle.oc
        var want_bfh : array<float>
        oracle->tmm_bfh_k()
        want_bfh := oracle.oc
        var want_hw : array<float>
        oracle->tmm_hw_k()
        want_hw := oracle.oc
        var want_hwh : array<float>
        oracle->tmm_hwh_k()
        want_hwh := oracle.oc
        var want_tg : array<float>
        oracle->tmm_tg_k()
        want_tg := oracle.oc
        var nz = 0
        for (v in want_q8) {
            nz += v != 0.0 ? 1 : 0
        }
        t |> success(nz > M * N / 2, "q8 reference is non-trivial")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            var gpu_bad = -1
            with_metal_device() $(dev : MetalDevice?) {
                if (dev == null) {
                    feint("no Metal device on this box; GPU compare skipped\n")
                    return
                }
                if (!metal4_available(dev)) {
                    feint("Metal-4 tensor ops unavailable (needs macOS 26 / MSL 4.0); GPU compare skipped\n")
                    return
                }
                // macOS-26 CI runners pass the SDK probe above, but their PARAVIRTUAL device
                // cannot lower cooperative tensors — pipeline builds fail with the
                // "deferred-static-alloca-size" signature. That exact signature is a capability
                // skip; any other compile error still fails loudly in the loop below.
                var perr0 : string
                var pso0 = pipeline_from_source(dev, tmm_bf16_msl, tmm_bf16_msl_entry, false, perr0)
                if (pso0 == null && find(perr0, "deferred-static-alloca-size") >= 0) {
                    feint("Metal-4 cooperative tensors unsupported by this device (paravirtual runner); GPU compare skipped\n")
                    return
                }
                if (pso0 != null) {
                    metal_release(pso0)
                }
                var queue = metal_new_command_queue(dev)
                var bxa = buf_upload(dev, oracle.xa)
                var bwb = buf_upload(dev, oracle.wb)
                var baq = buf_upload(dev, oracle.aq)
                var basf = buf_upload(dev, oracle.asf)
                var bwq = buf_upload(dev, oracle.wq)
                var bwsf = buf_upload(dev, oracle.wsf)
                var bwsh = buf_upload(dev, oracle.wsh)
                var bbsh = buf_upload(dev, oracle.bsh)
                var bbqb = buf_upload(dev, oracle.bqb)
                var bxah = buf_upload(dev, oracle.xah)
                var bwh = buf_upload(dev, oracle.wh)
                gpu_bad = 0
                for (which in range(15)) {
                    let src = which == 0 ? tmm_bf16_msl : (which == 1 ? tmm_q8_msl : (which == 2 ? tmm_q8h_msl : (which == 3 ? tmm_q8b_msl : (which == 4 ? tmm_tg_msl : (which == 5 ? tmm_q8u_msl : (which == 6 ? tmm_nt_msl : (which == 7 ? tmm_devant_msl : (which == 8 ? tmm_nth_msl : (which == 9 ? tmm_q8uh_msl : (which == 10 ? tmm_deva_msl : (which == 11 ? tmm_devah_msl : (which == 12 ? tmm_bfh_msl : (which == 13 ? tmm_hw_msl : tmm_hwh_msl)))))))))))))
                    let entry = which == 0 ? tmm_bf16_msl_entry : (which == 1 ? tmm_q8_msl_entry : (which == 2 ? tmm_q8h_msl_entry : (which == 3 ? tmm_q8b_msl_entry : (which == 4 ? tmm_tg_msl_entry : (which == 5 ? tmm_q8u_msl_entry : (which == 6 ? tmm_nt_msl_entry : (which == 7 ? tmm_devant_msl_entry : (which == 8 ? tmm_nth_msl_entry : (which == 9 ? tmm_q8uh_msl_entry : (which == 10 ? tmm_deva_msl_entry : (which == 11 ? tmm_devah_msl_entry : (which == 12 ? tmm_bfh_msl_entry : (which == 13 ? tmm_hw_msl_entry : tmm_hwh_msl_entry)))))))))))))
                    var perr : string
                    var pso = pipeline_from_source(dev, src, entry, false, perr)
                    t |> success(pso != null, "pipeline {entry}: {perr}")
                    if (pso == null) {
                        gpu_bad++
                        continue
                    }
                    var boc = buf_fill(dev, M * N, 0.0)
                    var boch = buf_fill(dev, M * N, float16(0.0))
                    let tew = metal_pipeline_thread_execution_width(pso)
                    var bufs <- [bxa, bwb, boc, baq, basf, bwq, bwsf, bwsh, bbsh, bbqb, boch, bxah, bwh]
                    var rerr : string
                    let tpg = tew * SGS
                    let ran = run_compute_1d(queue, pso, bufs, tpg, tpg, rerr, which == 4 ? tmm_tg_msl_tgmem : (which == 5 ? tmm_q8u_msl_tgmem : (which == 6 ? tmm_nt_msl_tgmem : (which == 7 ? tmm_devant_msl_tgmem : (which == 8 ? tmm_nth_msl_tgmem : (which == 9 ? tmm_q8uh_msl_tgmem : (which == 10 ? tmm_deva_msl_tgmem : (which == 11 ? tmm_devah_msl_tgmem : 0ul))))))))
                    t |> success(ran, "dispatch {entry}: {rerr}")
                    if (ran && which == 8) {
                        // the half arm: integer-valued data is f16-exact, so the RNE narrow is
                        // bit-exact against the CPU replay's float16 conversions
                        let badh = buf_mismatch_exact(boch, want_nth)
                        t |> equal(badh, 0)
                        gpu_bad += badh
                    } elif (ran) {
                        let bad = buf_mismatch_exact(boc, which == 0 ? want_bf : (which == 1 ? want_q8 : (which == 2 ? want_q8h : (which == 3 ? want_q8b : (which == 4 ? want_tg : (which == 5 ? want_q8u : (which == 6 ? want_nt : (which == 7 ? want_dv : (which == 9 ? want_q8uh : (which == 10 ? want_deva : (which == 11 ? want_devah : (which == 12 ? want_bfh : (which == 13 ? want_hw : want_hwh)))))))))))))
                        if (bad != 0) {
                            var got <- buf_download(boc, M * N, type<float>)
                            let wref & = unsafe(which == 0 ? want_bf : (which == 1 ? want_q8 : (which == 2 ? want_q8h : (which == 3 ? want_q8b : (which == 4 ? want_tg : (which == 5 ? want_q8u : (which == 6 ? want_nt : (which == 7 ? want_dv : (which == 9 ? want_q8uh : (which == 10 ? want_deva : (which == 11 ? want_devah : (which == 12 ? want_bfh : (which == 13 ? want_hw : want_hwh)))))))))))))
                            var shown = 0
                            for (i in range(M * N)) {
                                if (got[i] != wref[i] && shown < 4) {
                                    print("MISMATCH {entry} [{i / N},{i % N}] gpu={got[i]} want={wref[i]}\n")
                                    shown++
                                }
                            }
                            delete got
                        }
                        t |> equal(bad, 0)
                        gpu_bad += bad
                    } else {
                        gpu_bad++
                    }
                    bufs |> clear()             // non-owning handles — clear() skips pointee finalize
                    unsafe {
                        delete bufs
                    }
                    metal_release(boc)
                    metal_release(boch)
                    metal_release(pso)
                }
                metal_release(bxa)
                metal_release(bwb)
                metal_release(baq)
                metal_release(basf)
                metal_release(bwq)
                metal_release(bwsf)
                metal_release(bwsh)
                metal_release(bbsh)
                metal_release(bbqb)
                metal_release(bxah)
                metal_release(bwh)
                metal_release(queue)
            }
            if (gpu_bad >= 0) {
                t |> equal(gpu_bad, 0)
            }
            t |> equal(metal_live_object_count(), 0l)
        } else {
            feint("das_metal is not built on this platform; CPU-reference half only\n")
        }
        unsafe {
            delete oracle
        }
    }
}

[test(description = "tmm2d with bk 64 and 128 across the K sweep and the 72-half deva tile is exactly the CPU replay.")]
def test_tmm2d_bk_shapes(t : T?) { // nolint:STYLE038 - one flat cell sweep over (bk, kk)
    t |> run("tmm2d bk = 64/128 across the K sweep + the deva 72-half tile: GPU == CPU-replay exact") @(t : T?) {
        var oracle = new TmmBkKernels()
        fill_bk_oracle(oracle)
        gl_LocalInvocationID = uint3(0u, 0u, 0u)
        gl_WorkGroupSize = uint3(1u, 1u, 1u)   // width-1 replay: staging strides cover whole tiles
        var wants : array<float>
        wants |> resize(NCELL * M * N)
        for (ci in range(NCELL)) {
            oracle.dims[0] = cell_kk(ci)
            oracle.dims[1] = uint(LDWB)
            if (ci == NCELL - 1) {
                oracle->tmm_deva72_k()
            } elif (ci < 4) {
                oracle->tmm_bk64_k()
            } else {
                oracle->tmm_bk128_k()
            }
            for (i in range(M * N)) {
                wants[ci * M * N + i] = oracle.oc[i]
            }
        }
        var nz = 0
        for (v in wants) {
            nz += v != 0.0 ? 1 : 0
        }
        t |> success(nz > NCELL * M * N / 2, "the bk reference sweep is non-trivial")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            var gpu_bad = -1
            with_metal_device() $(dev : MetalDevice?) {
                if (dev == null) {
                    feint("no Metal device on this box; GPU compare skipped\n")
                    return
                }
                if (!metal4_available(dev)) {
                    feint("Metal-4 tensor ops unavailable (needs macOS 26 / MSL 4.0); GPU compare skipped\n")
                    return
                }
                var perr0 : string
                var pso0 = pipeline_from_source(dev, tmm_bk64_msl, tmm_bk64_msl_entry, false, perr0)
                if (pso0 == null && find(perr0, "deferred-static-alloca-size") >= 0) {
                    feint("Metal-4 cooperative tensors unsupported by this device (paravirtual runner); GPU compare skipped\n")
                    return
                }
                if (pso0 != null) {
                    metal_release(pso0)
                }
                var queue = metal_new_command_queue(dev)
                var bxah = buf_upload(dev, oracle.xah)
                var bwh = buf_upload(dev, oracle.wh)
                var bbsh = buf_upload(dev, oracle.bsh)
                var bbqb = buf_upload(dev, oracle.bqb)
                gpu_bad = 0
                for (ci in range(NCELL)) {
                    let deva = ci == NCELL - 1
                    let src = deva ? tmm_deva72_msl : (ci < 4 ? tmm_bk64_msl : tmm_bk128_msl)
                    let entry = deva ? tmm_deva72_msl_entry : (ci < 4 ? tmm_bk64_msl_entry : tmm_bk128_msl_entry)
                    let tgm = deva ? tmm_deva72_msl_tgmem : (ci < 4 ? tmm_bk64_msl_tgmem : tmm_bk128_msl_tgmem)
                    let kkv = cell_kk(ci)
                    var inscope dv : array<uint>
                    dv |> resize(2)
                    dv[0] = kkv
                    dv[1] = uint(LDWB)
                    var bdims = buf_upload(dev, dv)
                    var perr : string
                    var pso = pipeline_from_source(dev, src, entry, false, perr)
                    t |> success(pso != null, "pipeline {entry} kk={int(kkv)}: {perr}")
                    if (pso == null) {
                        gpu_bad++
                        metal_release(bdims)
                        continue
                    }
                    var boc = buf_fill(dev, M * N, 0.0)
                    let tew = metal_pipeline_thread_execution_width(pso)
                    var bufs <- [bxah, bwh, bbsh, bbqb, boc, bdims]
                    var rerr : string
                    let tpg = tew * SGS
                    let ran = run_compute_1d(queue, pso, bufs, tpg, tpg, rerr, tgm)
                    t |> success(ran, "dispatch {entry} kk={int(kkv)}: {rerr}")
                    if (ran) {
                        var inscope wref : array<float>
                        wref |> resize(M * N)
                        for (i in range(M * N)) {
                            wref[i] = wants[ci * M * N + i]
                        }
                        let bad = buf_mismatch_exact(boc, wref)
                        if (bad != 0) {
                            var got <- buf_download(boc, M * N, type<float>)
                            var shown = 0
                            for (i in range(M * N)) {
                                if (got[i] != wref[i] && shown < 4) {
                                    print("MISMATCH {entry} kk={int(kkv)} [{i / N},{i % N}] gpu={got[i]} want={wref[i]}\n")
                                    shown++
                                }
                            }
                            delete got
                        }
                        t |> equal(bad, 0)
                        gpu_bad += bad
                    } else {
                        gpu_bad++
                    }
                    bufs |> clear()             // non-owning handles — clear() skips pointee finalize
                    unsafe {
                        delete bufs
                    }
                    metal_release(boc)
                    metal_release(bdims)
                    metal_release(pso)
                }
                metal_release(bxah)
                metal_release(bwh)
                metal_release(bbsh)
                metal_release(bbqb)
                metal_release(queue)
            }
            if (gpu_bad >= 0) {
                t |> equal(gpu_bad, 0)
            }
            t |> equal(metal_live_object_count(), 0l)
        } else {
            feint("das_metal is not built on this platform; CPU-reference half only\n")
        }
        unsafe {
            delete oracle
        }
    }
}

let DV_LD = 56
let DV_K0 = 40
let DV_K1 = 8

class TmmDevabKernels {
    @ssbo @binding = 0 xah : array<float16>
    @ssbo @binding = 1 wh : array<float16>
    @ssbo @binding = 2 oc : array<float>
    @ssbo @binding = 3 dims : array<uint>

    [metal_kernel(name="tmm_devab_msl"), marker(no_coverage)]
    def tmm_devab_k {
        var acc : float[128]
        var cp = unsafe(addr(oc[0]))
        let k0 = dims[0]
        tmm2d_tg_begin_devab(acc, 8u, 16u, 2u)
        tmm2d_tg_step_devab(acc, unsafe(addr(xah[0])), 56u, unsafe(addr(wh[0])), 56u, 8u, 16u, k0)
        tmm2d_tg_step_devab(acc, unsafe(addr(xah[k0])), 56u, unsafe(addr(wh[k0])), 56u, 8u, 16u, dims[1])
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
    }

    [metal_kernel(name="tmm_devabnt_msl"), marker(no_coverage)]
    def tmm_devabnt_k {
        var acc : float[128]
        var cp = unsafe(addr(oc[0]))
        let k0 = dims[0]
        tmm2d_tg_begin_devabnt(acc, 8u, 16u, 2u)
        tmm2d_tg_step_devabnt(acc, unsafe(addr(xah[0])), 56u, unsafe(addr(wh[0])), 56u, 8u, 16u, k0)
        tmm2d_tg_step_devabnt(acc, unsafe(addr(xah[k0])), 56u, unsafe(addr(wh[k0 * 56u])), 56u, 8u, 16u, dims[1])
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
    }
}

def private fill_devab_oracle(var o : TmmDevabKernels?) {
    o.xah |> resize(M * DV_LD)
    o.wh |> resize((DV_K0 + DV_K1) * DV_LD)
    o.oc |> resize(M * N)
    o.dims <- [uint(DV_K0), uint(DV_K1)]
    for (i in range(M * DV_LD)) {
        o.xah[i] = float16(float(i % 7 - 3))
    }
    for (i in range((DV_K0 + DV_K1) * DV_LD)) {
        o.wh[i] = float16(float(i % 9 - 4))
    }
}

//! the B element at output column 5, reduction step 44 - inside the second step's kk range
def private devab_poison_index(natural : bool) : int => natural ? 44 * DV_LD + 5 : 5 * DV_LD + 44

def private devab_replay(var o : TmmDevabKernels?; natural : bool) : array<float> {
    if (natural) {
        o->tmm_devabnt_k()
    } else {
        o->tmm_devab_k()
    }
    return <- clone_to_move(o.oc)
}

let RX_K = 64
let RX_LANES = 32

class TmmRxKernels {
    @ssbo @binding = 0 xah : array<float16>   // the table: 8 token rows, RX_K long
    @ssbo @binding = 1 oc : array<float>      // a lane's 8 destination slots, pads at the sentinel
    @ssbo @binding = 2 lv : array<float16>    // the one value every left element takes

    [metal_kernel(name="tmm_rx_msl"), marker(no_coverage)]
    def tmm_rx_k {
        var acc : float[128]
        tmm2d_rx_begin(acc, unsafe(addr(xah[0])), 64u, 16u, 8u, 32u)
        var i = 0u
        while (i < tmm2d_rx_left_count(acc)) {
            tmm2d_rx_left(acc, i, lv[0])
            i++
        }
        tmm2d_rx_run(acc, 0u)
        var part : float[8]
        i = 0u
        while (i < 8u) {
            part[i] = tmm2d_rx_dest_valid(acc, i) ? tmm2d_rx_dest(acc, i) : 0.0
            i++
        }
        tmm2d_rx_run(acc, 32u)
        i = 0u
        while (i < 8u) {
            if (tmm2d_rx_dest_valid(acc, i)) {
                oc[gl_LocalInvocationID.x * 8u + i] = part[i] + tmm2d_rx_dest(acc, i)
            }
            i++
        }
    }
}

class TmmRx8Kernels {
    @ssbo @binding = 0 xah : array<float16>   // the table: 8 token rows, RX_K long
    @ssbo @binding = 1 oc : array<float>      // a lane's 8 destination slots, pads at the sentinel
    @ssbo @binding = 2 lw : array<uint>       // the word every left element takes a signed byte of

    [metal_kernel(name="tmm_rx8_msl"), marker(no_coverage)]
    def tmm_rx8_k {
        var acc : float[128]
        tmm2d_rx_begin_i8(acc, unsafe(addr(xah[0])), 64u, 16u, 8u, 16u)
        var i = 0u
        while (i < tmm2d_rx_left_count(acc)) {
            tmm2d_rx_left4(acc, i, lw[0])
            i += 4u
        }
        var part : float[8]
        i = 0u
        while (i < 8u) {
            part[i] = 0.0
            i++
        }
        var koff = 0u
        while (koff < 64u) {
            tmm2d_rx_run(acc, koff)
            i = 0u
            while (i < 8u) {
                part[i] += tmm2d_rx_dest_valid(acc, i) ? tmm2d_rx_dest(acc, i) : 0.0
                i++
            }
            koff += 16u
        }
        i = 0u
        while (i < 8u) {
            if (tmm2d_rx_dest_valid(acc, i)) {
                oc[gl_LocalInvocationID.x * 8u + i] = part[i]
            }
            i++
        }
    }
}

//! the table's integer rows: x[t][k]
def private rx_x(t, k : int) : float => float((t * 7 + k * 3) % 11 - 5)

//! every valid destination value a lane wrote, sorted - layout-free
def private rx_values(oc : array<float>) : array<float> {
    var vs <- [for (v in oc); v; where v > -900.0]
    vs |> sort()
    return <- vs
}

//! sixteen copies of each token row's sum times the left value
def private rx_expected(xs : array<float16>; lv : float) : array<float> {
    var vs : array<float>
    vs |> reserve(128)
    for (t in range(8)) {
        var sum = 0.0
        for (k in range(RX_K)) {
            sum += float(xs[t * RX_K + k])
        }
        for (_r in range(16)) {
            vs |> push(sum * lv)
        }
    }
    vs |> sort()
    return <- vs
}

// untyped: instantiated only inside the Apple half
def private rx_gpu(t : T?; dev; queue; var bxah, blv; src, entry : string) : array<float> {
    var got : array<float>
    var perr : string
    var pso = pipeline_from_source(dev, src, entry, false, perr)
    t |> success(pso != null, "pipeline {entry}: {perr}")
    if (pso == null) {
        return <- got
    }
    var boc = buf_fill(dev, RX_LANES * 8, -1000.0)
    var bufs <- [bxah, boc, blv]
    var rerr : string
    let ran = run_compute_1d(queue, pso, bufs, uint(RX_LANES), uint(RX_LANES), rerr)
    t |> success(ran, "dispatch {entry}: {rerr}")
    if (ran) {
        got <- buf_download(boc, RX_LANES * 8, type<float>)
    }
    bufs |> clear()
    unsafe {
        delete bufs
    }
    metal_release(boc)
    metal_release(pso)
    return <- got
}

//! the int8 flavor over the table `xs` (uploaded as `bxah`): every
//! left element one signed code, -3 then 5, four runs 16 deep;
//! untyped: instantiated only inside the Apple half
def private rx8_arm(t : T?; dev; queue; var bxah; xs : array<float16>) {
    for (code in [-3, 5]) {
        let byte = uint(code) & 0xFFu
        var inscope lws <- [byte * 0x01010101u]
        var blw = buf_upload(dev, lws)
        var inscope got <- rx_gpu(t, dev, queue, bxah, blw, tmm_rx8_msl, tmm_rx8_msl_entry)
        metal_release(blw)
        var inscope vals <- rx_values(got)
        var inscope want <- rx_expected(xs, float(code))
        var inscope unsigned <- rx_expected(xs, float(byte))
        t |> equal(length(vals), 128,
            "int8 code {code}: 16 rows x 8 tokens of valid destination elements")
        t |> equal(diff_count(vals, want), 0,
            "int8 code {code}: the valid elements are the token rows' sums times the signed code")
        if (code < 0) {
            t |> success(diff_count(vals, unsigned) > 0,
                "int8 code {code}: the byte read unsigned is the control the sign must miss")
        }
    }
}

//! layout-free: every valid destination element is a token row's sum
//! times the left value or int8 code, sixteen a row, whatever the
//! device's layout
[test(description = "tmm2d rx with a register-filled left operand against a device half table matches the reference regardless of layout.")]
def test_tmm2d_rx(t : T?) {
    t |> run("tmm2d rx: register-filled left operand x device half table, layout-free") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_device() $(dev : MetalDevice?) {
                if (dev == null) {
                    feint("no Metal device on this box; GPU compare skipped\n")
                    return
                }
                if (!metal4_available(dev)) {
                    feint("Metal-4 tensor ops unavailable (needs macOS 26 / MSL 4.0); " +
                        "GPU compare skipped\n")
                    return
                }
                var perr0 : string
                var pso0 = pipeline_from_source(dev, tmm_rx_msl, tmm_rx_msl_entry, false, perr0)
                if (pso0 == null && find(perr0, "deferred-static-alloca-size") >= 0) {
                    feint("Metal-4 cooperative tensors unsupported by this device " +
                        "(paravirtual runner); GPU compare skipped\n")
                    return
                }
                if (pso0 != null) {
                    metal_release(pso0)
                }
                var queue = metal_new_command_queue(dev)
                var xs : array<float16>
                xs |> resize(8 * RX_K)
                for (tk in range(8)) {
                    for (k in range(RX_K)) {
                        xs[tk * RX_K + k] = float16(rx_x(tk, k))
                    }
                }
                var bxah = buf_upload(dev, xs)
                for (lvv in [1.0, 2.0]) {
                    var inscope lvs <- [float16(lvv)]
                    var blv = buf_upload(dev, lvs)
                    var inscope got <- rx_gpu(t, dev, queue, bxah, blv, tmm_rx_msl,
                        tmm_rx_msl_entry)
                    metal_release(blv)
                    var inscope vals <- rx_values(got)
                    var inscope want <- rx_expected(xs, lvv)
                    t |> equal(length(vals), 128,
                        "left value {lvv}: 16 rows x 8 tokens of valid destination elements")
                    t |> equal(diff_count(vals, want), 0,
                        "left value {lvv}: the valid elements are the token rows' sums, 16 each")
                }
                rx8_arm(t, dev, queue, bxah, xs)
                metal_release(bxah)
                var xsp := xs
                xsp[3 * RX_K + 17] = float16(float(xsp[3 * RX_K + 17]) + 5.0)
                var bxp = buf_upload(dev, xsp)
                let lvs1 <- [float16(1.0)]
                var blv1 = buf_upload(dev, lvs1)
                var inscope gotp <- rx_gpu(t, dev, queue, bxp, blv1, tmm_rx_msl, tmm_rx_msl_entry)
                metal_release(blv1)
                metal_release(bxp)
                var inscope valsp <- rx_values(gotp)
                var inscope wantp <- rx_expected(xsp, 1.0)
                t |> equal(diff_count(valsp, wantp), 0, "the poisoned table's products follow it")
                var moved = 0
                for (tk in range(8)) {
                    var s0 = 0.0
                    var s1 = 0.0
                    for (k in range(RX_K)) {
                        s0 += float(xs[tk * RX_K + k])
                        s1 += float(xsp[tk * RX_K + k])
                    }
                    moved += s0 != s1 ? 1 : 0
                }
                t |> equal(moved, 1,
                    "the poison moves one token row's sum, so the two expectations differ")
                metal_release(queue)
            }
        } else {
            feint("das_metal is not built on this platform; GPU-only flavor\n")
        }
    }
}

//! the whole-tile CPU replay OVERWRITES its scratch - the one tmm2d form that takes no begin
[test(description = "The tmm2d_tile_tg CPU replay is the tile product and the scratch's old contents are gone.")]
def test_tmm2d_tile_tg_replay(t : T?) {
    t |> run("tmm2d_tile_tg: the CPU replay is the tile product, the scratch's old contents gone") @(t : T?) {
        var ta : float16[256]
        var tb : float16[512]
        var so : float[128]
        for (i in range(256)) {
            ta[i] = float16(float(i % 7 - 3))
        }
        for (i in range(512)) {
            tb[i] = float16(float(i % 9 - 4))
        }
        for (v in so) {
            v = 1000.0
        }
        gl_LocalInvocationID = uint3(0u, 0u, 0u)
        tmm2d_tile_tg(ta, tb, so, 8u, 16u, 2u, 32u)
        var bad = 0
        var stale = 0
        for (r in range(M)) {
            for (j in range(N)) {
                var want = 0.0
                for (k in range(32)) {
                    want += float(ta[r * 32 + k]) * float(tb[j * 32 + k])
                }
                bad += so[r * N + j] != want ? 1 : 0
                stale += so[r * N + j] == want + 1000.0 ? 1 : 0
            }
        }
        t |> equal(bad, 0, "every element is the product alone")
        t |> equal(stale, 0, "none carries the scratch's old value")
    }
}

def private diff_count(a, b : array<float>) : int {
    var bad = 0
    for (x, y in a, b) {
        bad += x != y ? 1 : 0
    }
    return bad
}

def private devab_gpu(t : T?; dev; queue; src, entry : string; var bxah, bwh, bdims) : array<float> {   // untyped: instantiated only inside the Apple half
    var got : array<float>
    var perr : string
    var pso = pipeline_from_source(dev, src, entry, false, perr)
    t |> success(pso != null, "pipeline {entry}: {perr}")
    if (pso == null) {
        return <- got
    }
    var boc = buf_fill(dev, M * N, 0.0)
    var bufs <- [bxah, bwh, boc, bdims]
    var rerr : string
    let tpg = metal_pipeline_thread_execution_width(pso) * SGS
    let ran = run_compute_1d(queue, pso, bufs, tpg, tpg, rerr)
    t |> success(ran, "dispatch {entry}: {rerr}")
    if (ran) {
        got <- buf_download(boc, M * N, type<float>)
    }
    bufs |> clear()
    unsafe {
        delete bufs
    }
    metal_release(boc)
    metal_release(pso)
    return <- got
}

[test(description = "tmm2d devab and devabnt over two device-half steps at kk 40 and 8 with ldb 56 equal the CPU replay exactly.")]
def test_tmm2d_devab(t : T?) { // nolint:STYLE038 - both flavors x clean/poisoned in one device session
    t |> run("tmm2d devab / devabnt: two device-half steps at kk = 40 + 8, ldb = 56: GPU == CPU-replay exact") @(t : T?) {
        var oracle = new TmmDevabKernels()
        fill_devab_oracle(oracle)
        gl_LocalInvocationID = uint3(0u, 0u, 0u)
        gl_WorkGroupSize = uint3(1u, 1u, 1u)
        var want, want_poisoned : array<array<float>>
        var wh_poisoned : array<array<float16>>
        want |> reserve(2)
        want_poisoned |> reserve(2)
        wh_poisoned |> reserve(2)
        for (fl in range(2)) {
            let natural = fl == 1
            want |> emplace(devab_replay(oracle, natural))
            var inscope whp := oracle.wh
            whp[devab_poison_index(natural)] = float16(60.0)
            var inscope clean <- oracle.wh
            oracle.wh <- whp
            want_poisoned |> emplace(devab_replay(oracle, natural))
            wh_poisoned |> emplace(oracle.wh)
            oracle.wh <- clean
            t |> success(diff_count(want[fl], want_poisoned[fl]) > 0, "flavor {fl}: the poisoned B element moves the CPU replay")
        }
        t |> success(diff_count(want[0], want[1]) > 0, "the two B layouts replay different products")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            var gpu_bad = -1
            with_metal_device() $(dev : MetalDevice?) {
                if (dev == null) {
                    feint("no Metal device on this box; GPU compare skipped\n")
                    return
                }
                if (!metal4_available(dev)) {
                    feint("Metal-4 tensor ops unavailable (needs macOS 26 / MSL 4.0); GPU compare skipped\n")
                    return
                }
                var perr0 : string
                var pso0 = pipeline_from_source(dev, tmm_devab_msl, tmm_devab_msl_entry, false, perr0)
                if (pso0 == null && find(perr0, "deferred-static-alloca-size") >= 0) {
                    feint("Metal-4 cooperative tensors unsupported by this device (paravirtual runner); GPU compare skipped\n")
                    return
                }
                if (pso0 != null) {
                    metal_release(pso0)
                }
                var queue = metal_new_command_queue(dev)
                var bxah = buf_upload(dev, oracle.xah)
                var bdims = buf_upload(dev, oracle.dims)
                gpu_bad = 0
                for (fl in range(2)) {
                    let src = fl == 1 ? tmm_devabnt_msl : tmm_devab_msl
                    let entry = fl == 1 ? tmm_devabnt_msl_entry : tmm_devab_msl_entry
                    var bwh = buf_upload(dev, oracle.wh)
                    var inscope got <- devab_gpu(t, dev, queue, src, entry, bxah, bwh, bdims)
                    metal_release(bwh)
                    var bwhp = buf_upload(dev, wh_poisoned[fl])
                    var inscope gotp <- devab_gpu(t, dev, queue, src, entry, bxah, bwhp, bdims)
                    metal_release(bwhp)
                    if (length(got) != M * N || length(gotp) != M * N) {
                        gpu_bad++
                        continue
                    }
                    let bad = diff_count(got, want[fl])
                    t |> equal(bad, 0)
                    gpu_bad += bad
                    let badp = diff_count(gotp, want_poisoned[fl])
                    t |> equal(badp, 0)
                    gpu_bad += badp
                    t |> success(diff_count(gotp, want[fl]) > 0, "{entry}: the poisoned B element moves the GPU output")
                }
                metal_release(bxah)
                metal_release(bdims)
                metal_release(queue)
            }
            if (gpu_bad >= 0) {
                t |> equal(gpu_bad, 0)
            }
            t |> equal(metal_live_object_count(), 0l)
        } else {
            feint("das_metal is not built on this platform; CPU-reference half only\n")
        }
        unsafe {
            delete oracle
        }
    }
}
