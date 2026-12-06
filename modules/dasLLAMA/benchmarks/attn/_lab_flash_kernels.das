options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward

// The one-pass attention stamps `bench_metal_pf_flash_race.das` races - not a benchmark. A module of its own: a class
// template in a JIT'd main program links a second function table beside the prefill module's.
module _lab_flash_kernels shared public

require math
require daslib/typemacro_boost
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels   // rows8_m0, rows8_kq: the rows8 matrix unit's lane layout
require dasllama/dasllama_metal_prefill   // AttnArgs
require dasllama/dasllama_metal_lens

var g_lab_pso_b64 : MetalComputePipeline?
var g_lab_pso_b32 : MetalComputePipeline?
var g_lab_pso_b32x : MetalComputePipeline?
var g_lab_pso_b32w : MetalComputePipeline?
var g_lab_pso_b32ws8 : MetalComputePipeline?
var g_lab_pso_b64ws8 : MetalComputePipeline?
var g_lab_pso_b16w : MetalComputePipeline?
var g_lab_pso_b16x : MetalComputePipeline?
var g_lab_pso_a32 : MetalComputePipeline?
var g_lab_pso_a32w : MetalComputePipeline?
var g_lab_pso_sg8g8 : MetalComputePipeline?
var g_lab_pso_sg4g8 : MetalComputePipeline?
var g_lab_pso_sg16g8 : MetalComputePipeline?
var g_lab_pso_sg8g1 : MetalComputePipeline?
var g_lab_pso_sg4g1 : MetalComputePipeline?
var g_lab_pso_st4g8 : MetalComputePipeline?
var g_lab_pso_st8g8 : MetalComputePipeline?
var g_lab_pso_st16g8 : MetalComputePipeline?
var g_lab_pso_st8g1 : MetalComputePipeline?
var g_lab_pso_hm4g1 : MetalComputePipeline?
var g_lab_pso_hm8g1 : MetalComputePipeline?
var g_lab_pso_hm8g8 : MetalComputePipeline?
var g_lab_pso_hms8g8 : MetalComputePipeline?
var g_lab_pso_hms16g8 : MetalComputePipeline?

//! One-pass causal attention at a head of `HS`: a threadgroup a tile of MT rows of plane `gl_WorkGroupID.y` - a query head
//! (G = 1) or a KV head's G query heads a token (G > 1) - over the plane's KV head. Q, the output and the score tile are
//! plane-major with a row a head-sized run: Q and xb [plane][token][g][HS], sp [plane][tile][MT][NT].
[ |> template_struct_instance]
class template LabFlashT {
    @template_constant MT : uint = 128u    //!< query rows a key walk serves
    @template_constant G : uint = 1u       //!< rows a token: the query heads sharing the plane's KV head
    @template_constant NT : uint = 64u     //!< keys a step
    @template_constant SGS : uint = 4u     //!< simdgroups a threadgroup
    @template_constant HS : uint = 256u
    @ssbo @binding = 0 @role = "read" q : array<float16>
    @ssbo @binding = 1 @role = "read" k : array<float16>    //!< [keys x kv_dim], a step's rows past the last key zero
    @ssbo @binding = 2 @role = "read" v : array<float16>
    @ssbo @binding = 3 @role = "write" xb : array<float>
    @ssbo @binding = 4 sp : array<float16>                  //!< the score tiles: S, then P in place
    @uniform @binding = 5 ka : AttnArgs
    @workgroup tl : float[128]     //!< a row's running sum
    @workgroup tm : float[128]     //!< a row's running max
    @workgroup trs : float[128]    //!< a row's rescale this step, then 1 / sum

    def flash_body {   // nolint:STYLE038 — one kernel body, barrier-coupled
        let plane = gl_WorkGroupID.y
        let tile = gl_WorkGroupID.x
        let lid = gl_LocalInvocationID.x
        let tpt = MT / G                        // tokens a tile
        let tok0 = tile * tpt
        let kvh = G == 1u ? plane / ka.kv_mul : plane
        let rows_plane = ka.qrows * G
        let qbase = (plane * rows_plane + tok0 * G) * HS
        let sbase = (plane * (ka.qrows / tpt) + tile) * MT * NT
        let kvoff = kvh * HS
        var oacc : float[32768]
        var r0 = lid
        while (r0 < MT) {
            tm[r0] = -3.0e38
            tl[r0] = 0.0
            r0 += gl_WorkGroupSize.x
        }
        barrier()
        tmm2d_tg_begin_devabnt(oacc, MT, HS, SGS)
        let kend = min(ka.qoff + tok0 + tpt, ka.npos)
        var nb = 0u
        while (nb < kend) {
            var sacc : float[8192]
            tmm2d_tg_begin_devab(sacc, MT, NT, SGS)
            tmm2d_tg_step_devab(sacc, unsafe(addr(q[qbase])), HS, unsafe(addr(k[nb * ka.kv_dim + kvoff])), ka.kv_dim, MT, NT, HS)
            tmm2d_tg_store_half(sacc, unsafe(addr(sp[sbase])), MT, NT, NT)
            memoryBarrierBuffer()
            var r = lid
            while (r < MT) {
                let qpos = ka.qoff + tok0 + r / G
                let rowb = sbase + r * NT
                var tmax = -3.0e38
                for (j in range(int(NT))) {
                    let jg = nb + uint(j)
                    if (jg <= qpos && jg < ka.npos) {
                        tmax = max(tmax, float(sp[rowb + uint(j)]))
                    }
                }
                let mold = tm[r]
                let mnew = max(mold, tmax)
                let resc = mnew > -3.0e38 ? exp(max(mold - mnew, -80.0)) : 1.0
                var psum = 0.0
                for (j in range(int(NT))) {
                    let jg = nb + uint(j)
                    var pv = 0.0
                    if (jg <= qpos && jg < ka.npos) {
                        pv = exp(float(sp[rowb + uint(j)]) - mnew)
                    }
                    sp[rowb + uint(j)] = float16(pv)
                    psum += pv
                }
                tm[r] = mnew
                tl[r] = tl[r] * resc + psum
                trs[r] = resc
                r += gl_WorkGroupSize.x
            }
            memoryBarrierBuffer()
            barrier()
            tmm2d_tg_rowscale(oacc, trs, MT, HS)
            tmm2d_tg_step_devabnt(oacc, unsafe(addr(sp[sbase])), NT, unsafe(addr(v[nb * ka.kv_dim + kvoff])), ka.kv_dim, MT, HS, NT)
            barrier()
            nb += NT
        }
        var rf = lid
        while (rf < MT) {
            trs[rf] = tl[rf] > 0.0 ? 1.0 / tl[rf] : 0.0
            rf += gl_WorkGroupSize.x
        }
        barrier()
        tmm2d_tg_rowscale(oacc, trs, MT, HS)
        tmm2d_tg_store(oacc, unsafe(addr(xb[qbase])), MT, HS, HS)
    }
}

//! 64 rows a key walk, 1 a token, 64 keys a step, 4 simdgroups
[metal_dispatch(name = "lab_enc_flash_b64", pso = "g_lab_pso_b64", tgmem = "LabFlashB64_lab_flash_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashB64 : LabFlashT {
    override MT = 64u

    [metal_kernel]
    def lab_flash {
        flash_body()
    }
}

//! 32 rows a key walk, 1 a token, 64 keys a step, 4 simdgroups
[metal_dispatch(name = "lab_enc_flash_b32", pso = "g_lab_pso_b32", tgmem = "LabFlashB32_lab_flash_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashB32 : LabFlashT {
    override MT = 32u

    [metal_kernel]
    def lab_flash {
        flash_body()
    }
}

//! 32 rows a key walk, 1 a token, 128 keys a step, 4 simdgroups
[metal_dispatch(name = "lab_enc_flash_b32x", pso = "g_lab_pso_b32x", tgmem = "LabFlashB32X_lab_flash_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashB32X : LabFlashT {
    override MT = 32u
    override NT = 128u

    [metal_kernel]
    def lab_flash {
        flash_body()
    }
}

//! 32 rows a key walk, 1 a token, 256 keys a step, 4 simdgroups
[metal_dispatch(name = "lab_enc_flash_b32w", pso = "g_lab_pso_b32w", tgmem = "LabFlashB32W_lab_flash_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashB32W : LabFlashT {
    override MT = 32u
    override NT = 256u

    [metal_kernel]
    def lab_flash {
        flash_body()
    }
}

//! 32 rows a key walk, 1 a token, 256 keys a step, 8 simdgroups
[metal_dispatch(name = "lab_enc_flash_b32ws8", pso = "g_lab_pso_b32ws8", tgmem = "LabFlashB32WS8_lab_flash_msl_tgmem", tg = 256, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashB32WS8 : LabFlashT {
    override MT = 32u
    override NT = 256u
    override SGS = 8u

    [metal_kernel]
    def lab_flash {
        flash_body()
    }
}

//! 64 rows a key walk, 1 a token, 128 keys a step, 8 simdgroups
[metal_dispatch(name = "lab_enc_flash_b64ws8", pso = "g_lab_pso_b64ws8", tgmem = "LabFlashB64WS8_lab_flash_msl_tgmem", tg = 256, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashB64WS8 : LabFlashT {
    override MT = 64u
    override NT = 128u
    override SGS = 8u

    [metal_kernel]
    def lab_flash {
        flash_body()
    }
}

//! 16 rows a key walk, 1 a token, 256 keys a step, 4 simdgroups
[metal_dispatch(name = "lab_enc_flash_b16w", pso = "g_lab_pso_b16w", tgmem = "LabFlashB16W_lab_flash_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashB16W : LabFlashT {
    override MT = 16u
    override NT = 256u

    [metal_kernel]
    def lab_flash {
        flash_body()
    }
}

//! 16 rows a key walk, 1 a token, 512 keys a step, 4 simdgroups
[metal_dispatch(name = "lab_enc_flash_b16x", pso = "g_lab_pso_b16x", tgmem = "LabFlashB16X_lab_flash_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashB16X : LabFlashT {
    override MT = 16u
    override NT = 512u

    [metal_kernel]
    def lab_flash {
        flash_body()
    }
}

//! 32 rows a key walk, 8 a token, 64 keys a step, 4 simdgroups
[metal_dispatch(name = "lab_enc_flash_a32", pso = "g_lab_pso_a32", tgmem = "LabFlashA32_lab_flash_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashA32 : LabFlashT {
    override MT = 32u
    override G = 8u

    [metal_kernel]
    def lab_flash {
        flash_body()
    }
}

//! 32 rows a key walk, 8 a token, 256 keys a step, 4 simdgroups
[metal_dispatch(name = "lab_enc_flash_a32w", pso = "g_lab_pso_a32w", tgmem = "LabFlashA32W_lab_flash_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashA32W : LabFlashT {
    override MT = 32u
    override G = 8u
    override NT = 256u

    [metal_kernel]
    def lab_flash {
        flash_body()
    }
}

//! One-pass causal attention at a head of 256 on simdgroup-scope products: a pair of simdgroups a tile of 16 rows - rows run
//! token-major over a KV head's G query heads (G = 1: a query head's tokens) - each simdgroup one half of the head's 256
//! dims. A lane keeps its part of Q in the score product's left operand and 64 floats of O; a step is 16 keys: the pair's
//! two partial score tiles meet in threadgroup memory, each simdgroup runs the row softmax over its lanes, and P - a lane's
//! own eight scores - is the left operand of eight 16-dim products against V. Q and the output are [token][head][256]; the
//! lane layout is the rows8 matrix unit's (`rows8_m0`, `rows8_kq`).
[ |> template_struct_instance]
class template LabFlashSgT {
    @template_constant NS : uint = 8u     //!< simdgroups a threadgroup: NS / 2 pairs, 8 NS rows
    @template_constant G : uint = 8u      //!< rows a token
    @template_constant STAGED : bool = false   //!< a step's K and V tiles read once a threadgroup into threadgroup memory, every pair's products off that copy
    @template_constant HM : bool = false       //!< K and V head-major - [kv head][`ka.ring` rows][256] - where the mirror's rows are [position][kv_dim]
    @workgroup @template_gate = STAGED kt : uint4[512]   //!< the step's K tile, 16 keys x 256 halves, copied eight halves a word
    @workgroup @template_gate = STAGED vt : uint4[512]
    @ssbo @binding = 6 @role = "read" @template_gate = STAGED k4 : array<uint4>   //!< K and V again, eight halves a word
    @ssbo @binding = 7 @role = "read" @template_gate = STAGED v4 : array<uint4>
    @ssbo @binding = 0 @role = "read" q : array<float16>    //!< the softmax scale folded
    @ssbo @binding = 1 @role = "read" k : array<float16>    //!< [keys x kv_dim], a step's rows past the last key zero
    @ssbo @binding = 2 @role = "read" v : array<float16>
    @ssbo @binding = 3 @role = "write" xb : array<float>
    @uniform @binding = 5 ka : AttnArgs
    @workgroup xs : float[4096]    //!< a simdgroup's partial scores, a lane's eight at lane 8: 256 a simdgroup

    def flash_sg_body {   // nolint:STYLE037,STYLE038 — one kernel body, barrier-coupled
        let sg = gl_SubgroupID
        let lane = gl_SubgroupInvocationID
        let np = NS / 2u
        let d0 = (sg & 1u) * 128u
        let plane = gl_WorkGroupID.y
        let kvh = G == 1u ? plane / ka.kv_mul : plane
        let hs = ka.head_size
        let tile0 = gl_WorkGroupID.x * np * 16u
        let r0 = tile0 + (sg >> 1u) * 16u + rows8_m0(lane)
        let kc = 4u * rows8_kq(lane)
        var tk, lim, qb : uint[2]
        for [unroll_full] (i in range(2)) {
            let r = r0 + 8u * uint(i)
            let t = min(r / G, ka.qrows - 1u)
            let hd = G == 1u ? plane : kvh * G + r % G
            tk[i] = r / G
            lim[i] = ka.qoff + t
            qb[i] = t * ka.qd + hd * hs + d0
        }
        let tgl = ka.qoff + min((tile0 + np * 16u - 1u) / G, ka.qrows - 1u)
        var sacc : float[256]
        static_if (STAGED) {
            tmm2d_rxp_begin_tg(sacc, 16u, 16u, 128u)
        } else {
            tmm2d_rxp_begin(sacc, 16u, 16u, 128u)
        }
        for [unroll_full] (e in range(64)) {
            let kd = 32u * uint(e >> 4) + 16u * uint((e >> 3) & 1) + kc + uint(e & 3)
            tmm2d_rx_left(sacc, uint(e), q[qb[(e >> 2) & 1] + kd])
        }
        var pacc : float[256]
        static_if (STAGED) {
            tmm2d_rxp_begin_tg_nt(pacc, 16u, 16u, 16u)
        } else {
            tmm2d_rxp_begin_nt(pacc, 16u, 16u, 16u)
        }
        var o : float[64]
        for [unroll_full] (c in range(64)) {
            o[c] = 0.0
        }
        var mx, ls : float[2]
        for [unroll_full] (i in range(2)) {
            mx[i] = -1.0e30
            ls[i] = 0.0
        }
        let kstride = HM ? 256u : ka.kv_dim            // halves from a key's row to the next
        let khead = HM ? kvh * ka.ring * 256u : kvh * hs   // the KV head's first half of key 0
        let xme = sg * 256u + lane * 8u
        let xpa = (sg ^ 1u) * 256u + lane * 8u
        var nb = 0u
        while (nb <= tgl) {
            barrier()
            static_if (STAGED) {
                var si = gl_LocalInvocationID.x
                while (si < 512u) {
                    let sr = nb + si / 32u
                    let src = (sr * kstride + khead) / 8u + si % 32u
                    kt[si] = sr <= tgl ? k4[src] : uint4(0u)
                    vt[si] = sr <= tgl ? v4[src] : uint4(0u)
                    si += gl_WorkGroupSize.x
                }
                barrier()
                tmm2d_rxp_run(sacc, unsafe(addr(kt[d0 / 8u])), 256u)
            } else {
                tmm2d_rxp_run(sacc, unsafe(addr(k[nb * kstride + khead + d0])), kstride)
            }
            var s : float[8]
            for [unroll_full] (d in range(8)) {
                s[d] = tmm2d_rx_dest(sacc, uint(d))
                xs[xme + uint(d)] = s[d]
            }
            barrier()
            var corr : float[2]
            for [unroll_full] (i in range(2)) {
                var m = -1.0e30
                for [unroll_full] (j in range(4)) {
                    var val = s[4 * i + j] + xs[xpa + uint(4 * i + j)]
                    if (nb + kc + uint(j) > lim[i]) {
                        val = -1.0e30
                    }
                    s[4 * i + j] = val
                    m = max(m, val)
                }
                m = max(m, simd_shuffle_xor(m, 1u))
                m = max(m, simd_shuffle_xor(m, 8u))
                let mn = max(mx[i], m)
                corr[i] = exp(mx[i] - mn)
                mx[i] = mn
                var ps = 0.0
                for [unroll_full] (j in range(4)) {
                    let pv = exp(s[4 * i + j] - mn)
                    s[4 * i + j] = pv
                    ps += pv
                }
                ps += simd_shuffle_xor(ps, 1u)
                ps += simd_shuffle_xor(ps, 8u)
                ls[i] = ls[i] * corr[i] + ps
            }
            for [unroll_full] (e in range(8)) {
                tmm2d_rx_left(pacc, uint(e), float16(s[e]))
            }
            for [unroll_full] (c in range(8)) {
                static_if (STAGED) {
                    tmm2d_rxp_run(pacc, unsafe(addr(vt[(d0 + uint(c) * 16u) / 8u])), 256u)
                } else {
                    tmm2d_rxp_run(pacc, unsafe(addr(v[nb * kstride + khead + d0 + uint(c) * 16u])), kstride)
                }
                for [unroll_full] (e in range(8)) {
                    o[c * 8 + e] = o[c * 8 + e] * corr[e >> 2] + tmm2d_rx_dest(pacc, uint(e))
                }
            }
            nb += 16u
        }
        for [unroll_full] (i in range(2)) {
            if (tk[i] < ka.qrows) {
                let inv = ls[i] > 0.0 ? 1.0 / ls[i] : 0.0
                for [unroll_full] (c in range(8)) {
                    for [unroll_full] (j in range(4)) {
                        xb[qb[i] + uint(c) * 16u + kc + uint(j)] = o[c * 8 + 4 * i + j] * inv
                    }
                }
            }
        }
    }
}

//! simdgroup-scope: 8 simdgroups, 8 rows a token
[metal_dispatch(name = "lab_enc_flash_sg8g8", pso = "g_lab_pso_sg8g8", tgmem = "LabFlashSg8G8_lab_flash_sg_msl_tgmem", tg = 256, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashSg8G8 : LabFlashSgT {
    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope: 4 simdgroups, 8 rows a token
[metal_dispatch(name = "lab_enc_flash_sg4g8", pso = "g_lab_pso_sg4g8", tgmem = "LabFlashSg4G8_lab_flash_sg_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashSg4G8 : LabFlashSgT {
    override NS = 4u

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope: 16 simdgroups, 8 rows a token
[metal_dispatch(name = "lab_enc_flash_sg16g8", pso = "g_lab_pso_sg16g8", tgmem = "LabFlashSg16G8_lab_flash_sg_msl_tgmem", tg = 512, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashSg16G8 : LabFlashSgT {
    override NS = 16u

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope: 8 simdgroups, 1 rows a token
[metal_dispatch(name = "lab_enc_flash_sg8g1", pso = "g_lab_pso_sg8g1", tgmem = "LabFlashSg8G1_lab_flash_sg_msl_tgmem", tg = 256, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashSg8G1 : LabFlashSgT {
    override G = 1u

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope: 4 simdgroups, 1 rows a token
[metal_dispatch(name = "lab_enc_flash_sg4g1", pso = "g_lab_pso_sg4g1", tgmem = "LabFlashSg4G1_lab_flash_sg_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashSg4G1 : LabFlashSgT {
    override NS = 4u
    override G = 1u

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope, staged K/V tiles: 4 simdgroups, 8 rows a token
[metal_dispatch(name = "lab_enc_flash_st4g8", pso = "g_lab_pso_st4g8", tgmem = "LabFlashSt4G8_lab_flash_sg_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashSt4G8 : LabFlashSgT {
    override STAGED = true
    override NS = 4u

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope, staged K/V tiles: 8 simdgroups, 8 rows a token
[metal_dispatch(name = "lab_enc_flash_st8g8", pso = "g_lab_pso_st8g8", tgmem = "LabFlashSt8G8_lab_flash_sg_msl_tgmem", tg = 256, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashSt8G8 : LabFlashSgT {
    override STAGED = true

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope, staged K/V tiles: 16 simdgroups, 8 rows a token
[metal_dispatch(name = "lab_enc_flash_st16g8", pso = "g_lab_pso_st16g8", tgmem = "LabFlashSt16G8_lab_flash_sg_msl_tgmem", tg = 512, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashSt16G8 : LabFlashSgT {
    override STAGED = true
    override NS = 16u

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope, staged K/V tiles: 8 simdgroups, 1 rows a token
[metal_dispatch(name = "lab_enc_flash_st8g1", pso = "g_lab_pso_st8g1", tgmem = "LabFlashSt8G1_lab_flash_sg_msl_tgmem", tg = 256, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashSt8G1 : LabFlashSgT {
    override STAGED = true
    override G = 1u

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope over head-major K/V: 4 simdgroups, 1 rows a token
[metal_dispatch(name = "lab_enc_flash_hm4g1", pso = "g_lab_pso_hm4g1", tgmem = "LabFlashHm4G1_lab_flash_sg_msl_tgmem", tg = 128, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashHm4G1 : LabFlashSgT {
    override HM = true
    override NS = 4u
    override G = 1u

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope over head-major K/V: 8 simdgroups, 1 rows a token
[metal_dispatch(name = "lab_enc_flash_hm8g1", pso = "g_lab_pso_hm8g1", tgmem = "LabFlashHm8G1_lab_flash_sg_msl_tgmem", tg = 256, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashHm8G1 : LabFlashSgT {
    override HM = true
    override G = 1u

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope over head-major K/V: 8 simdgroups, 8 rows a token
[metal_dispatch(name = "lab_enc_flash_hm8g8", pso = "g_lab_pso_hm8g8", tgmem = "LabFlashHm8G8_lab_flash_sg_msl_tgmem", tg = 256, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashHm8G8 : LabFlashSgT {
    override HM = true

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope over head-major K/V, staged: 8 simdgroups, 8 rows a token
[metal_dispatch(name = "lab_enc_flash_hms8g8", pso = "g_lab_pso_hms8g8", tgmem = "LabFlashHmS8G8_lab_flash_sg_msl_tgmem", tg = 256, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashHmS8G8 : LabFlashSgT {
    override HM = true
    override STAGED = true

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}

//! simdgroup-scope over head-major K/V, staged: 16 simdgroups, 8 rows a token
[metal_dispatch(name = "lab_enc_flash_hms16g8", pso = "g_lab_pso_hms16g8", tgmem = "LabFlashHmS16G8_lab_flash_sg_msl_tgmem", tg = 512, grid = "tiles, planes", params = "tiles : int64, planes : int64")]
class LabFlashHmS16G8 : LabFlashSgT {
    override HM = true
    override STAGED = true
    override NS = 16u

    [metal_kernel]
    def lab_flash_sg {
        flash_sg_body()
    }
}
