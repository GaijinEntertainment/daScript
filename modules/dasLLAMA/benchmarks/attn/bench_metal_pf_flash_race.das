options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward

// The prefill window's attention at a head of 256 behind a long context: a race of the three-pass device pair the engine
// serves (QK into the f16 score slab, the row softmax over it, AV) against one-pass forms that keep the scores in a
// 16 KB tile a threadgroup - `LabFlashT`, a threadgroup a tile of MT query rows walking its KV head's keys NT a step:
// S = Q K^T into a cooperative tensor, stored as halves in the tile, the online softmax a thread a row, P V accumulated
// under the row rescale. Its stamps differ in the rows a key walk serves and in what a row is:
//   per head (G = 1): MT tokens of one query head (the CUDA home's flash tile shape);
//   head-sharing (G = 8): MT / 8 tokens of the eight query heads that share one KV head.
// Shape: 16 query heads of 256 over 2 KV heads (Qwen3.6-35B-A3B's attention layers), a window of `mp` rows at position
// `qoff`. Baseline arm: the three-pass. Rounds: `race_pair_ms`' interleaved pairs, best of `REPS` after its warmup round
// and burn. Compare region: every output element of the window; at the small shape each arm against a CPU reference in
// double over the same halves, at the deep shapes each one-pass arm against the three-pass arm's output.
// Run alone: bin/daslang -jit modules/dasLLAMA/benchmarks/attn/bench_metal_pf_flash_race.das

require math
require daslib/f16_cvt
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_prefill
require dasllama/dasllama_metal_lens
require _lab_flash_kernels

let REPS = 3
let HEADS = 16
let KVMUL = 8
let HSI = 256
let QD = HEADS * HSI
let KVD = (HEADS / KVMUL) * HSI
let SCALE = 0.0625   //! 1 / sqrt(256), folded into the Q halves
let FLASH_MAXREL = 2.0e-2   //! the f16 attention bound: an f16 score tile and f16 P against a double reference

//! `n` halves off a fixed generator, each a multiple of 1/64 in [-amp, amp): exact as a half
def private halves(n : int64; seed : uint; amp : float) : array<uint16> {
    var a : array<uint16>
    a |> reserve(n)
    a |> resize(n)
    var s = seed
    for (i in range64(n)) {
        s = s * 1664525u + 1013904223u
        let u = float((s >> 12u) & 1023u) / 512.0 - 1.0
        a[i] = uint16(f32_to_f16(floor(u * amp * 64.0) / 64.0))
    }
    return <- a
}

//! the causal attention of the window's rows in double over the halves' own values: row `t` head `h` into o[t][h][HS]
def private cpu_reference(q, k, v : array<uint16>; mp, qoff : int) : array<float> {
    var o : array<float>
    o |> resize(mp * QD)
    var kf, vf : array<float>
    let nk = qoff + mp
    kf |> resize(nk * KVD)
    vf |> resize(nk * KVD)
    for (i in range(nk * KVD)) {
        kf[i] = f16_to_f32(uint(k[i]))
        vf[i] = f16_to_f32(uint(v[i]))
    }
    var s : array<double>
    s |> resize(nk)
    var qf : array<float>
    qf |> resize(HSI)
    for (t in range(mp)) {
        for (h in range(HEADS)) {
            let kvo = (h / KVMUL) * HSI
            for (d in range(HSI)) {
                qf[d] = f16_to_f32(uint(q[t * QD + h * HSI + d]))
            }
            let cnt = qoff + t + 1
            var m = -1.0e300lf
            for (j in range(cnt)) {
                var acc = 0.0lf
                for (d in range(HSI)) {
                    acc += double(qf[d]) * double(kf[j * KVD + kvo + d])
                }
                s[j] = acc
                m = max(m, acc)
            }
            var tot = 0.0lf
            for (j in range(cnt)) {
                s[j] = exp(s[j] - m)
                tot += s[j]
            }
            for (d in range(HSI)) {
                var acc = 0.0lf
                for (j in range(cnt)) {
                    acc += s[j] * double(vf[j * KVD + kvo + d])
                }
                o[t * QD + h * HSI + d] = float(acc / tot)
            }
        }
    }
    delete kf
    delete vf
    delete s
    delete qf
    return <- o
}

//! the largest relative difference of `n` floats at `a` from `want`, under a floor of 1e-3
def private maxrel_of(a : float const?; want : array<float>) : float {
    var m = 0.0
    for (i in range(length(want))) {
        m = max(m, abs(unsafe(a[i]) - want[i]) / max(abs(want[i]), 1e-3))
    }
    return m
}

//! one-pass output element (token, head, d) in the plane-major layout of a stamp with `g` rows a token
def private flash_at(mp, g, t, h, d : int) : int {
    let plane = g == 1 ? h : h / KVMUL
    let sub = g == 1 ? 0 : h % KVMUL
    return ((plane * mp + t) * g + sub) * HSI + d
}

struct FlashArm {
    name : string
    pso : MetalComputePipeline?
    tgmem : uint64
    mt : int
    g : int
    nt : int
    tg : int
    sg : bool = false   //!< the simdgroup-scope form: Q and the output in the three-pass layout, no score tile
    hm : bool = false   //!< ... over the head-major K and V planes
}

[export]
def main {   // nolint:STYLE037,STYLE038 — one-shot race harness; buffers and pipelines stay live to the release tail
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var err = ""
        g_lab_pso_b64 = pipeline_from_source(dev, LabFlashB64_lab_flash_msl, LabFlashB64_lab_flash_msl_entry, LabFlashB64_lab_flash_msl_fastmath, err)
        if (g_lab_pso_b64 == null) {
            print("b64 pso: {err}\n")
            return
        }
        g_lab_pso_b32 = pipeline_from_source(dev, LabFlashB32_lab_flash_msl, LabFlashB32_lab_flash_msl_entry, LabFlashB32_lab_flash_msl_fastmath, err)
        if (g_lab_pso_b32 == null) {
            print("b32 pso: {err}\n")
            return
        }
        g_lab_pso_b32x = pipeline_from_source(dev, LabFlashB32X_lab_flash_msl, LabFlashB32X_lab_flash_msl_entry, LabFlashB32X_lab_flash_msl_fastmath, err)
        if (g_lab_pso_b32x == null) {
            print("b32x pso: {err}\n")
            return
        }
        g_lab_pso_b32w = pipeline_from_source(dev, LabFlashB32W_lab_flash_msl, LabFlashB32W_lab_flash_msl_entry, LabFlashB32W_lab_flash_msl_fastmath, err)
        if (g_lab_pso_b32w == null) {
            print("b32w pso: {err}\n")
            return
        }
        g_lab_pso_b32ws8 = pipeline_from_source(dev, LabFlashB32WS8_lab_flash_msl, LabFlashB32WS8_lab_flash_msl_entry, LabFlashB32WS8_lab_flash_msl_fastmath, err)
        if (g_lab_pso_b32ws8 == null) {
            print("b32ws8 pso: {err}\n")
            return
        }
        g_lab_pso_b64ws8 = pipeline_from_source(dev, LabFlashB64WS8_lab_flash_msl, LabFlashB64WS8_lab_flash_msl_entry, LabFlashB64WS8_lab_flash_msl_fastmath, err)
        if (g_lab_pso_b64ws8 == null) {
            print("b64ws8 pso: {err}\n")
            return
        }
        g_lab_pso_b16w = pipeline_from_source(dev, LabFlashB16W_lab_flash_msl, LabFlashB16W_lab_flash_msl_entry, LabFlashB16W_lab_flash_msl_fastmath, err)
        if (g_lab_pso_b16w == null) {
            print("b16w pso: {err}\n")
            return
        }
        g_lab_pso_b16x = pipeline_from_source(dev, LabFlashB16X_lab_flash_msl, LabFlashB16X_lab_flash_msl_entry, LabFlashB16X_lab_flash_msl_fastmath, err)
        if (g_lab_pso_b16x == null) {
            print("b16x pso: {err}\n")
            return
        }
        g_lab_pso_a32 = pipeline_from_source(dev, LabFlashA32_lab_flash_msl, LabFlashA32_lab_flash_msl_entry, LabFlashA32_lab_flash_msl_fastmath, err)
        if (g_lab_pso_a32 == null) {
            print("a32 pso: {err}\n")
            return
        }
        g_lab_pso_a32w = pipeline_from_source(dev, LabFlashA32W_lab_flash_msl, LabFlashA32W_lab_flash_msl_entry, LabFlashA32W_lab_flash_msl_fastmath, err)
        if (g_lab_pso_a32w == null) {
            print("a32w pso: {err}\n")
            return
        }
        g_lab_pso_sg8g8 = pipeline_from_source(dev, LabFlashSg8G8_lab_flash_sg_msl, LabFlashSg8G8_lab_flash_sg_msl_entry, LabFlashSg8G8_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_sg8g8 == null) {
            print("sg8g8 pso: {err}\n")
            return
        }
        g_lab_pso_sg4g8 = pipeline_from_source(dev, LabFlashSg4G8_lab_flash_sg_msl, LabFlashSg4G8_lab_flash_sg_msl_entry, LabFlashSg4G8_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_sg4g8 == null) {
            print("sg4g8 pso: {err}\n")
            return
        }
        g_lab_pso_sg16g8 = pipeline_from_source(dev, LabFlashSg16G8_lab_flash_sg_msl, LabFlashSg16G8_lab_flash_sg_msl_entry, LabFlashSg16G8_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_sg16g8 == null) {
            print("sg16g8 pso: {err}\n")
            return
        }
        g_lab_pso_sg8g1 = pipeline_from_source(dev, LabFlashSg8G1_lab_flash_sg_msl, LabFlashSg8G1_lab_flash_sg_msl_entry, LabFlashSg8G1_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_sg8g1 == null) {
            print("sg8g1 pso: {err}\n")
            return
        }
        g_lab_pso_sg4g1 = pipeline_from_source(dev, LabFlashSg4G1_lab_flash_sg_msl, LabFlashSg4G1_lab_flash_sg_msl_entry, LabFlashSg4G1_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_sg4g1 == null) {
            print("sg4g1 pso: {err}\n")
            return
        }
        g_lab_pso_st4g8 = pipeline_from_source(dev, LabFlashSt4G8_lab_flash_sg_msl, LabFlashSt4G8_lab_flash_sg_msl_entry, LabFlashSt4G8_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_st4g8 == null) {
            print("st4g8 pso: {err}\n")
            return
        }
        g_lab_pso_st8g8 = pipeline_from_source(dev, LabFlashSt8G8_lab_flash_sg_msl, LabFlashSt8G8_lab_flash_sg_msl_entry, LabFlashSt8G8_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_st8g8 == null) {
            print("st8g8 pso: {err}\n")
            return
        }
        g_lab_pso_st16g8 = pipeline_from_source(dev, LabFlashSt16G8_lab_flash_sg_msl, LabFlashSt16G8_lab_flash_sg_msl_entry, LabFlashSt16G8_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_st16g8 == null) {
            print("st16g8 pso: {err}\n")
            return
        }
        g_lab_pso_st8g1 = pipeline_from_source(dev, LabFlashSt8G1_lab_flash_sg_msl, LabFlashSt8G1_lab_flash_sg_msl_entry, LabFlashSt8G1_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_st8g1 == null) {
            print("st8g1 pso: {err}\n")
            return
        }
        g_lab_pso_hm4g1 = pipeline_from_source(dev, LabFlashHm4G1_lab_flash_sg_msl, LabFlashHm4G1_lab_flash_sg_msl_entry, LabFlashHm4G1_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_hm4g1 == null) {
            print("hm4g1 pso: {err}\n")
            return
        }
        g_lab_pso_hm8g1 = pipeline_from_source(dev, LabFlashHm8G1_lab_flash_sg_msl, LabFlashHm8G1_lab_flash_sg_msl_entry, LabFlashHm8G1_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_hm8g1 == null) {
            print("hm8g1 pso: {err}\n")
            return
        }
        g_lab_pso_hm8g8 = pipeline_from_source(dev, LabFlashHm8G8_lab_flash_sg_msl, LabFlashHm8G8_lab_flash_sg_msl_entry, LabFlashHm8G8_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_hm8g8 == null) {
            print("hm8g8 pso: {err}\n")
            return
        }
        g_lab_pso_hms8g8 = pipeline_from_source(dev, LabFlashHmS8G8_lab_flash_sg_msl, LabFlashHmS8G8_lab_flash_sg_msl_entry, LabFlashHmS8G8_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_hms8g8 == null) {
            print("hms8g8 pso: {err}\n")
            return
        }
        g_lab_pso_hms16g8 = pipeline_from_source(dev, LabFlashHmS16G8_lab_flash_sg_msl, LabFlashHmS16G8_lab_flash_sg_msl_entry, LabFlashHmS16G8_lab_flash_sg_msl_fastmath, err)
        if (g_lab_pso_hms16g8 == null) {
            print("hms16g8 pso: {err}\n")
            return
        }
        var pso_qk = pipeline_from_source(dev, MetalAttnQKDev128_metal_attn_qk_dev_msl, MetalAttnQKDev128_metal_attn_qk_dev_msl_entry, MetalAttnQKDev128_metal_attn_qk_dev_msl_fastmath, err)
        var pso_px = pipeline_from_source(dev, metal_attn_pexp_msl, metal_attn_pexp_msl_entry, metal_attn_pexp_msl_fastmath, err)
        var pso_av = pipeline_from_source(dev, MetalAttnAVDev128_metal_attn_av_dev_msl, MetalAttnAVDev128_metal_attn_av_dev_msl_entry, MetalAttnAVDev128_metal_attn_av_dev_msl_fastmath, err)
        if (pso_qk == null || pso_px == null || pso_av == null) {
            print("pso: {err}\n")
            return
        }
        var arms <- [FlashArm(name = "simdgroup head-sharing 64 rows a tile, 16 keys, tg 256", pso = g_lab_pso_sg8g8, tgmem = LabFlashSg8G8_lab_flash_sg_msl_tgmem, mt = 64, g = 8, nt = 16, tg = 256, sg = true),
            FlashArm(name = "simdgroup head-sharing 32 rows a tile, 16 keys, tg 128", pso = g_lab_pso_sg4g8, tgmem = LabFlashSg4G8_lab_flash_sg_msl_tgmem, mt = 32, g = 8, nt = 16, tg = 128, sg = true),
            FlashArm(name = "simdgroup per-head 32 rows a tile, 16 keys, tg 128", pso = g_lab_pso_sg4g1, tgmem = LabFlashSg4G1_lab_flash_sg_msl_tgmem, mt = 32, g = 1, nt = 16, tg = 128, sg = true),
            FlashArm(name = "simdgroup staged head-sharing 64 rows a tile, 16 keys, tg 256", pso = g_lab_pso_st8g8, tgmem = LabFlashSt8G8_lab_flash_sg_msl_tgmem, mt = 64, g = 8, nt = 16, tg = 256, sg = true),
            FlashArm(name = "simdgroup head-major per-head 32 rows a tile, 16 keys, tg 128", pso = g_lab_pso_hm4g1, tgmem = LabFlashHm4G1_lab_flash_sg_msl_tgmem, mt = 32, g = 1, nt = 16, tg = 128, sg = true, hm = true),
            FlashArm(name = "simdgroup head-major per-head 64 rows a tile, 16 keys, tg 256", pso = g_lab_pso_hm8g1, tgmem = LabFlashHm8G1_lab_flash_sg_msl_tgmem, mt = 64, g = 1, nt = 16, tg = 256, sg = true, hm = true),
            FlashArm(name = "simdgroup head-major head-sharing 64 rows a tile, 16 keys, tg 256", pso = g_lab_pso_hm8g8, tgmem = LabFlashHm8G8_lab_flash_sg_msl_tgmem, mt = 64, g = 8, nt = 16, tg = 256, sg = true, hm = true),
            FlashArm(name = "simdgroup head-major staged head-sharing 64 rows a tile, 16 keys, tg 256", pso = g_lab_pso_hms8g8, tgmem = LabFlashHmS8G8_lab_flash_sg_msl_tgmem, mt = 64, g = 8, nt = 16, tg = 256, sg = true, hm = true),
            FlashArm(name = "simdgroup head-major staged head-sharing 128 rows a tile, 16 keys, tg 512", pso = g_lab_pso_hms16g8, tgmem = LabFlashHmS16G8_lab_flash_sg_msl_tgmem, mt = 128, g = 8, nt = 16, tg = 512, sg = true, hm = true)]
        for (shape in [(mp = 256, qoff = 256, oracle = true), (mp = 1024, qoff = 3072, oracle = false),
                       (mp = 1024, qoff = 31744, oracle = false), (mp = 1024, qoff = 119808, oracle = false)]) {
            let mp = shape.mp
            let qoff = shape.qoff
            let nk = qoff + mp
            let nk64 = (nk + 63) / 64 * 64
            var ka = AttnArgs(qd = uint(QD), kv_dim = uint(KVD), head_size = uint(HSI), kv_mul = uint(KVMUL),
                npos = uint(nk), np32 = uint(nk64), scale = 1.0, qoff = uint(qoff), qrows = uint(mp),
                window = 0u, softcap = 0.0, hass = 0u, uend = 0u, ulo = 0u, ring = 0u)
            var qh <- halves(int64(mp) * int64(QD), 0x1234567u, SCALE)
            var kh <- halves(int64(nk64 + 512) * int64(KVD), 0x89abcdeu, 1.0)
            var vh <- halves(int64(nk64 + 512) * int64(KVD), 0x3141592u, 1.0)
            for (i in range64(int64(nk) * int64(KVD), int64(nk64 + 512) * int64(KVD))) {   // the rows past the last key read as zero
                kh[i] = uint16(0)
                vh[i] = uint16(0)
            }
            //! Q plane-major for each rows-a-token count: [head][token][HS], and [kv head][token][g][HS]
            var q1, q8 : array<uint16>
            q1 |> resize(mp * QD)
            q8 |> resize(mp * QD)
            for (t in range(mp)) {
                for (h in range(HEADS)) {
                    for (d in range(HSI)) {
                        let e = qh[t * QD + h * HSI + d]
                        q1[flash_at(mp, 1, t, h, d)] = e
                        q8[flash_at(mp, 8, t, h, d)] = e
                    }
                }
            }
            let kvb = uint64(int64(nk64 + 512) * int64(KVD) * 2l)
            //! K and V head-major: [kv head][nk64 + 512 rows][256]
            let hrows = nk64 + 512
            var km, vm : array<uint16>
            km |> reserve(int64(hrows) * int64(KVD))
            km |> resize(int64(hrows) * int64(KVD))
            vm |> reserve(int64(hrows) * int64(KVD))
            vm |> resize(int64(hrows) * int64(KVD))
            for (r in range(hrows)) {
                for (hk in range(HEADS / KVMUL)) {
                    for (d in range(HSI)) {
                        km[(int64(hk) * int64(hrows) + int64(r)) * int64(HSI) + int64(d)] = kh[int64(r) * int64(KVD) + int64(hk * HSI + d)]
                        vm[(int64(hk) * int64(hrows) + int64(r)) * int64(HSI) + int64(d)] = vh[int64(r) * int64(KVD) + int64(hk * HSI + d)]
                    }
                }
            }
            var bkm = metal_buffer_from(dev, kvb, unsafe(addr<void?>(km[0])))
            var bvm = metal_buffer_from(dev, kvb, unsafe(addr<void?>(vm[0])))
            var kah = ka
            kah.ring = uint(hrows)   //! the head-major stamps read a head's row count here
            var bq = metal_buffer_from(dev, uint64(mp * QD * 2), unsafe(addr<void?>(qh[0])))
            var bq1 = metal_buffer_from(dev, uint64(mp * QD * 2), unsafe(addr<void?>(q1[0])))
            var bq8 = metal_buffer_from(dev, uint64(mp * QD * 2), unsafe(addr<void?>(q8[0])))
            var bk = metal_buffer_from(dev, kvb, unsafe(addr<void?>(kh[0])))
            var bv = metal_buffer_from(dev, kvb, unsafe(addr<void?>(vh[0])))
            var bref = metal_buffer_from(dev, uint64(mp * QD * 4), null)
            var bout = metal_buffer_from(dev, uint64(mp * QD * 4), null)
            var batt = metal_buffer_from(dev, uint64(int64(HEADS) * int64(mp) * int64(nk64) * 2l), null)
            var bstat = metal_buffer_from(dev, uint64(HEADS * mp * 4), null)
            var ones <- [for (_h in range(HEADS)); 1.0]
            var bsink = metal_buffer_from(dev, uint64(HEADS * 4), unsafe(addr<void?>(ones[0])))
            var bsp = metal_buffer_from(dev, uint64(HEADS * mp * 512 * 2), null)   // planes x tiles x MT x NT halves: MT rows a tile, at most 512 keys a step
            var want <- shape.oracle ? cpu_reference(qh, kh, vh, mp, qoff) : default<array<float>>
            print("window {mp} rows behind {qoff} keys ({HEADS} heads of {HSI}, {HEADS / KVMUL} KV heads):\n")
            for (arm in arms) {
                let tiles = (mp * arm.g + arm.mt - 1) / arm.mt
                let planes = arm.g == 1 ? HEADS : HEADS / KVMUL
                var t_ref = -1.0lf
                var t_arm = -1.0lf
                race_pair_ms(queue, REPS, t_ref, t_arm, $(enc) {
                    kn_pipeline(enc, pso_qk)
                    kn_buffer(enc, bq, 0ul, 0)
                    kn_buffer(enc, bk, 0ul, 1)
                    kn_buffer(enc, batt, 0ul, 2)
                    kn_kargs(enc, ka, 3)
                    kn_dispatch(enc, uint3(uint(mp / 128), uint(nk64 / 64), uint(HEADS)), uint3(128u, 1u, 1u))
                    kn_pipeline(enc, pso_px)
                    kn_tgmem(enc, metal_attn_pexp_msl_tgmem, 0)
                    kn_buffer(enc, batt, 0ul, 0)
                    kn_kargs(enc, ka, 1)
                    kn_buffer(enc, bstat, 0ul, 2)
                    kn_buffer(enc, bsink, 0ul, 20)
                    kn_dispatch(enc, uint3(uint(mp), uint(HEADS), 1u), uint3(128u, 1u, 1u))
                    kn_pipeline(enc, pso_av)
                    kn_buffer(enc, batt, 0ul, 0)
                    kn_buffer(enc, bv, 0ul, 1)
                    kn_buffer(enc, bref, 0ul, 2)
                    kn_kargs(enc, ka, 3)
                    kn_buffer(enc, bstat, 0ul, 4)
                    kn_dispatch(enc, uint3(uint(mp / 128), uint(HSI / 64), uint(HEADS)), uint3(128u, 1u, 1u))
                }, $(enc) {
                    kn_pipeline(enc, arm.pso)
                    kn_tgmem(enc, arm.tgmem, 0)
                    kn_buffer(enc, arm.sg ? bq : (arm.g == 1 ? bq1 : bq8), 0ul, 0)
                    kn_buffer(enc, arm.hm ? bkm : bk, 0ul, 1)
                    kn_buffer(enc, arm.hm ? bvm : bv, 0ul, 2)
                    kn_buffer(enc, bout, 0ul, 3)
                    if (!arm.sg) {
                        kn_buffer(enc, bsp, 0ul, 4)
                    } else {   //! K and V again for the staged stamps' word copies
                        kn_buffer(enc, arm.hm ? bkm : bk, 0ul, 6)
                        kn_buffer(enc, arm.hm ? bvm : bv, 0ul, 7)
                    }
                    if (arm.hm) {
                        kn_kargs(enc, kah, 5)
                    } else {
                        kn_kargs(enc, ka, 5)
                    }
                    kn_dispatch(enc, uint3(uint(tiles), uint(planes), 1u), uint3(uint(arm.tg), 1u, 1u))
                })
                //! the arm's output back in the three-pass layout, then the two compares
                var got : array<float>
                got |> resize(mp * QD)
                unsafe {
                    let po = reinterpret<float?>(metal_buffer_contents(bout))
                    for (t in range(mp)) {
                        for (h in range(HEADS)) {
                            for (d in range(HSI)) {
                                got[t * QD + h * HSI + d] = po[arm.sg ? t * QD + h * HSI + d : flash_at(mp, arm.g, t, h, d)]
                            }
                        }
                    }
                }
                var ref_rel = -1.0
                var arm_rel = -1.0
                var pair_rel = 0.0
                unsafe {
                    let pr = reinterpret<float?>(metal_buffer_contents(bref))
                    pair_rel = maxrel_of(pr, got)
                    if (shape.oracle) {
                        ref_rel = maxrel_of(pr, want)
                        arm_rel = maxrel_of(addr(got[0]), want)
                    }
                }
                let verdict = (shape.oracle ? arm_rel <= max(FLASH_MAXREL, 1.25 * ref_rel) : pair_rel <= FLASH_MAXREL) ? "ok" : "WRONG"   //! at the small shape the bar is the three-pass arm's own distance from the reference
                print("  {arm.name}: three-pass {t_ref} ms, one-pass {t_arm} ms, ratio {t_arm / t_ref}; maxrel vs three-pass {pair_rel}")
                if (shape.oracle) {
                    print(", vs cpu: three-pass {ref_rel}, one-pass {arm_rel}")
                }
                print(" [{verdict}]\n")
                delete got
            }
            metal_release(bq)
            metal_release(bq1)
            metal_release(bq8)
            metal_release(bk)
            metal_release(bkm)
            metal_release(bvm)
            metal_release(bv)
            metal_release(bref)
            metal_release(bout)
            metal_release(batt)
            metal_release(bstat)
            metal_release(bsink)
            metal_release(bsp)
            delete qh
            delete kh
            delete km
            delete vm
            delete vh
            delete q1
            delete q8
            delete want
            delete ones
        }
        arms |> clear()
    } else {
        print("no das_metal on this build\n")
    }
}
