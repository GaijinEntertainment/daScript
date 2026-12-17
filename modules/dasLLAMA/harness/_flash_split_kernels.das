options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward

// The key-split one-pass attention `flash_split_race.das` races - not a benchmark. A module of its own: a class template in a
// JIT'd main program links a second function table beside the prefill module's.
module _flash_split_kernels shared public

require math
require daslib/typemacro_boost
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill
require dasllama/dasllama_metal_lens

//! the split flash's uniform: the window's shape and the keys a split walks
struct FlashSplitArgs {
    qd : uint
    kv_dim : uint
    kv_mul : uint
    heads : uint    //!< query heads
    qoff : uint     //!< the window's first row's position
    qrows : uint    //!< the window's live rows
    ch : uint       //!< keys a split walks, a multiple of 16
    nsplit : uint   //!< splits a tile: the partial plane's entries a row and head part
}

var g_lab_pso_h128r4 : MetalComputePipeline?
var g_lab_pso_h128r1 : MetalComputePipeline?
var g_lab_pso_h256r1 : MetalComputePipeline?
var g_lab_pso_h512k4 : MetalComputePipeline?
var g_lab_pso_h512s : MetalComputePipeline?
var g_lab_pso_h512s2 : MetalComputePipeline?
var g_lab_pso_h256s : MetalComputePipeline?

//! The flash of `MetalAttnFlashT` at any head of the stocked models with its key walk cut into `ch`-key splits, a threadgroup a
//! (tile, head, split). A head is `SPD` simdgroups of `DS` dimensions each, a tile `RG` groups of sixteen rows; each simdgroup
//! writes its `DS`-wide part of a row's unnormalized sums, max and total into the decode combine's partial plane - entry
//! ((row x heads x SPD + head x SPD + part) x nsplit + split) of `DS` floats and a float4 (max, total).
[ |> template_struct_instance]
class template LabFlashSplitT {
    @ssbo @binding = 0 @role = "read" q : array<float16>
    @ssbo @binding = 1 @role = "read" k : array<float16>
    @ssbo @binding = 2 @role = "read" v : array<float16>
    @ssbo @binding = 3 @role = "write" part : array<float>
    @uniform @binding = 4 ka : FlashSplitArgs
    @workgroup xs : float[2048]
    @template_constant DS : int = 128    //!< a simdgroup's head dimensions: 64, 96 or 128
    @template_constant SPD : int = 2     //!< simdgroups a head
    @template_constant RG : int = 2      //!< sixteen-row groups a tile
    @template_constant KS : int = 1      //!< sixteen-key steps a score exchange
    @template_constant HSH : bool = false   //!< the tile's rows are the query heads sharing one K/V head, token by token

    def split_body {   // nolint:STYLE037,STYLE038 — one kernel body, barrier-coupled
        let sg = gl_SubgroupID
        let lane = gl_SubgroupInvocationID
        let dpart = sg % uint(SPD)
        let rg = sg / uint(SPD)
        let hs = DS * uint(SPD)
        let d0 = dpart * DS
        let hy = gl_WorkGroupID.y   // a query head, or under `HSH` a K/V head whose query heads are the tile's rows
        let g = HSH ? ka.kv_mul : 1u
        let sp = gl_WorkGroupID.z
        let tile0 = gl_WorkGroupID.x * uint(RG * 16)
        let r0 = tile0 + rg * 16u + rows8_m0(lane)
        let kc = 4u * rows8_kq(lane)
        let nrows = ka.qrows * g
        var tk, lim, qb, hq : uint[2]
        for [unroll_full] (i in range(2)) {
            let r = min(r0 + 8u * uint(i), nrows - 1u)
            let t = r / g
            hq[i] = HSH ? hy * g + r % g : hy
            tk[i] = r0 + 8u * uint(i)
            lim[i] = ka.qoff + t
            qb[i] = t * ka.qd + hq[i] * hs + d0
        }
        let tgl = ka.qoff + min(tile0 + uint(RG * 16) - 1u, nrows - 1u) / g
        let lo = sp * ka.ch
        let hi = min(lo + ka.ch, tgl + 1u)   //! one past the split's last key
        var sacc : float[256]
        tmm2d_rxp_begin(sacc, 16u, 16u, DS)
        for [unroll_full] (e in range(int(DS) / 2)) {
            let kd = 32u * uint(e >> 4) + 16u * uint((e >> 3) & 1) + kc + uint(e & 3)
            tmm2d_rx_left(sacc, uint(e), q[qb[(e >> 2) & 1] + kd])
        }
        var pacc : float[256]
        tmm2d_rxp_begin_nt(pacc, 16u, 16u, 16u)
        var o : float[int(DS) / 2]
        for [unroll_full] (c in range(int(DS) / 2)) {
            o[c] = 0.0
        }
        var mx, ls : float[2]
        for [unroll_full] (i in range(2)) {
            mx[i] = -1.0e30
            ls[i] = 0.0
        }
        let khead = (HSH ? hy : hy / ka.kv_mul) * hs + d0
        let xme = sg * uint(256 * KS) + lane * uint(8 * KS)
        var nb = lo
        while (nb < hi) {
            barrier()
            var s : float[8 * KS]
            var kbs : uint[KS]
            for [unroll_full] (st in range(KS)) {
                let k0 = nb + 16u * uint(st)
                kbs[st] = k0 + 16u <= hi ? k0 : (hi >= 16u ? hi - 16u : 0u)   // a partial last step ends on the split's last key
                if (k0 < hi) {
                    tmm2d_rxp_run(sacc, unsafe(addr(k[kv_at(kbs[st], ka.kv_dim, khead)])), ka.kv_dim)
                    for [unroll_full] (d in range(8)) {
                        s[st * 8 + d] = tmm2d_rx_dest(sacc, uint(d))
                    }
                } else {
                    for [unroll_full] (d in range(8)) {
                        s[st * 8 + d] = 0.0
                    }
                }
                for [unroll_full] (d in range(8)) {
                    xs[xme + uint(st * 8 + d)] = s[st * 8 + d]
                }
            }
            barrier()
            for [unroll_full] (pp in range(SPD - 1)) {
                let other = (rg * uint(SPD) + (dpart + uint(pp) + 1u) % uint(SPD)) * uint(256 * KS) + lane * uint(8 * KS)
                for [unroll_full] (d in range(8 * KS)) {
                    s[d] += xs[other + uint(d)]
                }
            }
            for [unroll_full] (st in range(KS)) {
                let k0 = nb + 16u * uint(st)
                if (k0 < hi) {
                    let kb = kbs[st]
                    var corr : float[2]
                    for [unroll_full] (i in range(2)) {
                        var m = -1.0e30
                        for [unroll_full] (j in range(4)) {
                            var val = s[st * 8 + 4 * i + j]
                            let key = kb + kc + uint(j)
                            if (key > lim[i] || key < k0) {
                                val = -1.0e30
                            }
                            s[st * 8 + 4 * i + j] = val
                            m = max(m, val)
                        }
                        m = max(m, simd_shuffle_xor(m, 1u))
                        m = max(m, simd_shuffle_xor(m, 8u))
                        let mn = max(mx[i], m)
                        corr[i] = exp(mx[i] - mn)
                        mx[i] = mn
                        var ps = 0.0
                        for [unroll_full] (j in range(4)) {
                            let sv = s[st * 8 + 4 * i + j]
                            let pv = sv > -1.0e29 ? exp(sv - mn) : 0.0   // a row with no key in the step keeps no weight
                            s[st * 8 + 4 * i + j] = pv
                            ps += pv
                        }
                        ps += simd_shuffle_xor(ps, 1u)
                        ps += simd_shuffle_xor(ps, 8u)
                        ls[i] = ls[i] * corr[i] + ps
                    }
                    for [unroll_full] (e in range(8)) {
                        tmm2d_rx_left(pacc, uint(e), float16(s[st * 8 + e]))
                    }
                    let vp = unsafe(addr(v[kv_at(kb, ka.kv_dim, khead)]))
                    for [unroll_full] (c in range(int(DS) / 16)) {
                        tmm2d_rxp_run(pacc, unsafe(vp + c * 16), ka.kv_dim)
                        for [unroll_full] (e in range(8)) {
                            o[c * 8 + e] = o[c * 8 + e] * corr[e >> 2] + tmm2d_rx_dest(pacc, uint(e))
                        }
                    }
                }
            }
            nb += uint(16 * KS)
        }
        for [unroll_full] (i in range(2)) {
            if (tk[i] < nrows) {
                let eb = (((tk[i] / g) * (ka.heads * uint(SPD)) + hq[i] * uint(SPD) + dpart) * ka.nsplit + sp) * (DS + 4u)
                for [unroll_full] (c in range(int(DS) / 16)) {
                    for [unroll_full] (j in range(4)) {
                        part[eb + uint(c) * 16u + kc + uint(j)] = o[c * 8 + 4 * i + j]
                    }
                }
                if (kc == 0u) {
                    part[eb + DS] = mx[i]
                    part[eb + DS + 1u] = ls[i]
                }
            }
        }
    }
}

[metal_dispatch(name = "lab_enc_flash_h128r1", pso = "g_lab_pso_h128r1", tgmem = "LabFlashH128R1_lab_flash_split_msl_tgmem", tg = 32,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashH128R1 : LabFlashSplitT {
    override DS = 128u
    override SPD = 1
    override RG = 1

    [metal_kernel]
    def lab_flash_split {
        split_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_h256r1", pso = "g_lab_pso_h256r1", tgmem = "LabFlashH256R1_lab_flash_split_msl_tgmem", tg = 64,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashH256R1 : LabFlashSplitT {
    override DS = 128u
    override SPD = 2
    override RG = 1

    [metal_kernel]
    def lab_flash_split {
        split_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_h512k4", pso = "g_lab_pso_h512k4", tgmem = "LabFlashH512K4_lab_flash_split_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashH512K4 : LabFlashSplitT {
    override DS = 128u
    override SPD = 4
    override RG = 1
    override KS = 4

    [metal_kernel]
    def lab_flash_split {
        split_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_h128r4", pso = "g_lab_pso_h128r4", tgmem = "LabFlashH128R4_lab_flash_split_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashH128R4 : LabFlashSplitT {
    override DS = 128u
    override SPD = 1
    override RG = 4

    [metal_kernel]
    def lab_flash_split {
        split_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_h512s", pso = "g_lab_pso_h512s", tgmem = "LabFlashH512S_lab_flash_split_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashH512S : LabFlashSplitT {
    override DS = 128u
    override SPD = 4
    override RG = 1
    override HSH = true

    [metal_kernel]
    def lab_flash_split {
        split_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_h512s2", pso = "g_lab_pso_h512s2", tgmem = "LabFlashH512S2_lab_flash_split_msl_tgmem", tg = 256,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashH512S2 : LabFlashSplitT {
    override DS = 128u
    override SPD = 4
    override RG = 2
    override HSH = true

    [metal_kernel]
    def lab_flash_split {
        split_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_h256s", pso = "g_lab_pso_h256s", tgmem = "LabFlashH256S_lab_flash_split_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashH256S : LabFlashSplitT {
    override DS = 128u
    override SPD = 2
    override RG = 2
    override HSH = true

    [metal_kernel]
    def lab_flash_split {
        split_body()
    }
}

var g_lab_pso_kp512 : MetalComputePipeline?

//! The split flash at a head of 512 with its keys split across the simdgroups: a threadgroup a tile of sixteen rows of one
//! query head, four simdgroups; a step is 64 keys, each simdgroup scoring its own sixteen over the whole head (no partial
//! score summed across simdgroups), the scores meeting in threadgroup memory, then every simdgroup taking the step's softmax
//! for its rows and accumulating its 128-wide slice of the output over all 64 keys. Partials as `LabFlashSplitT`'s, a head
//! four parts of 128.
[ |> template_struct_instance]
class template LabFlashKPT {
    @ssbo @binding = 0 @role = "read" q : array<float16>
    @ssbo @binding = 1 @role = "read" k : array<float16>
    @ssbo @binding = 2 @role = "read" v : array<float16>
    @ssbo @binding = 3 @role = "write" part : array<float>
    @uniform @binding = 4 ka : FlashSplitArgs
    @workgroup ps : float[1024]   //!< [16 rows][64 keys] the step's raw scores

    def kp_body {   // nolint:STYLE037,STYLE038 — one kernel body, barrier-coupled
        let sg = gl_SubgroupID
        let lane = gl_SubgroupInvocationID
        let d0 = sg * 128u
        let h = gl_WorkGroupID.y
        let sp = gl_WorkGroupID.z
        let tile0 = gl_WorkGroupID.x * 16u
        let m0 = rows8_m0(lane)
        let kc = 4u * rows8_kq(lane)
        var tk, lim, qb : uint[2]
        for [unroll_full] (i in range(2)) {
            let r = tile0 + m0 + 8u * uint(i)
            let t = min(r, ka.qrows - 1u)
            tk[i] = r
            lim[i] = ka.qoff + t
            qb[i] = t * ka.qd + h * 512u
        }
        let tgl = ka.qoff + min(tile0 + 15u, ka.qrows - 1u)
        let lo = sp * ka.ch
        let hi = min(lo + ka.ch, tgl + 1u)
        var sacc : float[256]
        tmm2d_rxp_begin(sacc, 16u, 16u, 512u)
        for [unroll_full] (e in range(256)) {
            let kd = 32u * uint(e >> 4) + 16u * uint((e >> 3) & 1) + kc + uint(e & 3)
            tmm2d_rx_left(sacc, uint(e), q[qb[(e >> 2) & 1] + kd])
        }
        var pacc : float[256]
        tmm2d_rxp_begin_nt(pacc, 16u, 16u, 16u)
        var o : float[64]
        for [unroll_full] (c in range(64)) {
            o[c] = 0.0
        }
        var mx, ls : float[2]
        for [unroll_full] (i in range(2)) {
            mx[i] = -1.0e30
            ls[i] = 0.0
        }
        let khead = (h / ka.kv_mul) * 512u
        var nb = lo
        while (nb < hi) {
            barrier()
            let k0 = nb + 16u * sg   //! this simdgroup's sixteen keys of the step
            if (k0 < hi) {
                let kb = k0 + 16u <= hi ? k0 : hi - 16u
                tmm2d_rxp_run(sacc, unsafe(addr(k[kv_at(kb, ka.kv_dim, khead)])), ka.kv_dim)
                for [unroll_full] (i in range(2)) {
                    for [unroll_full] (j in range(4)) {
                        let key = kb + kc + uint(j)
                        let sv = tmm2d_rx_dest(sacc, uint(4 * i + j))
                        ps[(m0 + 8u * uint(i)) * 64u + sg * 16u + kc + uint(j)] = (key > lim[i] || key < k0) ? -1.0e30 : sv
                    }
                }
            } else {
                for [unroll_full] (i in range(2)) {
                    for [unroll_full] (j in range(4)) {
                        ps[(m0 + 8u * uint(i)) * 64u + sg * 16u + kc + uint(j)] = -1.0e30
                    }
                }
            }
            barrier()
            var s : float[32]   // [block][i][j]: the lane's rows' scores of the step's four blocks
            for [unroll_full] (b in range(4)) {
                for [unroll_full] (i in range(2)) {
                    for [unroll_full] (j in range(4)) {
                        s[b * 8 + i * 4 + j] = ps[(m0 + 8u * uint(i)) * 64u + uint(b) * 16u + kc + uint(j)]
                    }
                }
            }
            var corr : float[2]
            for [unroll_full] (i in range(2)) {
                var m = -1.0e30
                for [unroll_full] (b in range(4)) {
                    for [unroll_full] (j in range(4)) {
                        m = max(m, s[b * 8 + i * 4 + j])
                    }
                }
                m = max(m, simd_shuffle_xor(m, 1u))
                m = max(m, simd_shuffle_xor(m, 8u))
                let mn = max(mx[i], m)
                corr[i] = exp(mx[i] - mn)
                mx[i] = mn
                var psum = 0.0
                for [unroll_full] (b in range(4)) {
                    for [unroll_full] (j in range(4)) {
                        let sv = s[b * 8 + i * 4 + j]
                        let pv = sv > -1.0e29 ? exp(sv - mn) : 0.0
                        s[b * 8 + i * 4 + j] = pv
                        psum += pv
                    }
                }
                psum += simd_shuffle_xor(psum, 1u)
                psum += simd_shuffle_xor(psum, 8u)
                ls[i] = ls[i] * corr[i] + psum
            }
            for [unroll_full] (c in range(8)) {
                for [unroll_full] (e in range(8)) {
                    o[c * 8 + e] = o[c * 8 + e] * corr[e >> 2]
                }
            }
            for [unroll_full] (b in range(4)) {
                let kb0 = nb + 16u * uint(b)
                if (kb0 < hi) {
                    let kb = kb0 + 16u <= hi ? kb0 : hi - 16u
                    for [unroll_full] (e in range(8)) {
                        tmm2d_rx_left(pacc, uint(e), float16(s[b * 8 + e]))
                    }
                    let vp = unsafe(addr(v[kv_at(kb, ka.kv_dim, khead + d0)]))
                    for [unroll_full] (c in range(8)) {
                        tmm2d_rxp_run(pacc, unsafe(vp + c * 16), ka.kv_dim)
                        for [unroll_full] (e in range(8)) {
                            o[c * 8 + e] += tmm2d_rx_dest(pacc, uint(e))
                        }
                    }
                }
            }
            nb += 64u
        }
        for [unroll_full] (i in range(2)) {
            if (tk[i] < ka.qrows) {
                let eb = ((tk[i] * (ka.heads * 4u) + h * 4u + sg) * ka.nsplit + sp) * 132u
                for [unroll_full] (c in range(8)) {
                    for [unroll_full] (j in range(4)) {
                        part[eb + uint(c) * 16u + kc + uint(j)] = o[c * 8 + 4 * i + j]
                    }
                }
                if (kc == 0u) {
                    part[eb + 128u] = mx[i]
                    part[eb + 129u] = ls[i]
                }
            }
        }
    }
}

[metal_dispatch(name = "lab_enc_flash_kp512", pso = "g_lab_pso_kp512", tgmem = "LabFlashKP512_lab_flash_kp_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashKP512 : LabFlashKPT {
    [metal_kernel]
    def lab_flash_kp {
        kp_body()
    }
}

var g_lab_pso_st512r2 : MetalComputePipeline?
var g_lab_pso_st512r3 : MetalComputePipeline?

//! The split flash at a head of 512 the CUDA home's wide-tile way: `RG` groups of sixteen rows, each four simdgroups of 128
//! dimensions, a 16-key step's K rows staged into threadgroup memory once for every row group, the partial scores summed
//! across a group's simdgroups, then the step's V rows staged into the same tile for the P V products. Partials as
//! `LabFlashSplitT`'s, a head four parts of 128.
[ |> template_struct_instance]
class template LabFlashStT {
    @ssbo @binding = 0 @role = "read" q : array<float16>
    @ssbo @binding = 1 @role = "read" k : array<float16>
    @ssbo @binding = 2 @role = "read" v : array<float16>
    @ssbo @binding = 3 @role = "write" part : array<float>
    @uniform @binding = 4 ka : FlashSplitArgs
    @workgroup kvt : float16[8192]   //!< [16 keys][512] the step's K rows, then its V rows
    @workgroup xs : float[3072]
    @template_constant RG : int = 2

    def st_body {   // nolint:STYLE037,STYLE038 — one kernel body, barrier-coupled
        let sg = gl_SubgroupID
        let lane = gl_SubgroupInvocationID
        let tid = gl_LocalInvocationID.x
        let nthr = uint(RG * 128)
        let dpart = sg & 3u
        let rg = sg >> 2u
        let d0 = dpart * 128u
        let h = gl_WorkGroupID.y
        let sp = gl_WorkGroupID.z
        let tile0 = gl_WorkGroupID.x * uint(RG * 16)
        let r0 = tile0 + rg * 16u + rows8_m0(lane)
        let kc = 4u * rows8_kq(lane)
        var tk, lim, qb : uint[2]
        for [unroll_full] (i in range(2)) {
            let r = r0 + 8u * uint(i)
            let t = min(r, ka.qrows - 1u)
            tk[i] = r
            lim[i] = ka.qoff + t
            qb[i] = t * ka.qd + h * 512u + d0
        }
        let tgl = ka.qoff + min(tile0 + uint(RG * 16) - 1u, ka.qrows - 1u)
        let lo = sp * ka.ch
        let hi = min(lo + ka.ch, tgl + 1u)
        var sacc : float[256]
        tmm2d_rxp_begin_tg(sacc, 16u, 16u, 128u)
        for [unroll_full] (e in range(64)) {
            let kd = 32u * uint(e >> 4) + 16u * uint((e >> 3) & 1) + kc + uint(e & 3)
            tmm2d_rx_left(sacc, uint(e), q[qb[(e >> 2) & 1] + kd])
        }
        var pacc : float[256]
        tmm2d_rxp_begin_tg_nt(pacc, 16u, 16u, 16u)
        var o : float[64]
        for [unroll_full] (c in range(64)) {
            o[c] = 0.0
        }
        var mx, ls : float[2]
        for [unroll_full] (i in range(2)) {
            mx[i] = -1.0e30
            ls[i] = 0.0
        }
        let khead = (h / ka.kv_mul) * 512u
        let xme = sg * 256u + lane * 8u
        var nb = lo
        while (nb < hi) {
            let kb = nb + 16u <= hi ? nb : hi - 16u
            barrier()
            var w = tid
            while (w < 1024u) {   // the step's K rows, eight halves a thread a turn
                let row = w >> 6u
                let col = (w & 63u) * 8u
                tg_copy_half8(kvt, row * 512u + col, unsafe(addr(k[kv_at(kb + row, ka.kv_dim, khead + col)])), true)
                w += nthr
            }
            barrier()
            tmm2d_rxp_run(sacc, unsafe(addr(kvt[d0])), 512u)
            var s : float[8]
            for [unroll_full] (d in range(8)) {
                s[d] = tmm2d_rx_dest(sacc, uint(d))
                xs[xme + uint(d)] = s[d]
            }
            barrier()
            for [unroll_full] (pp in range(3)) {
                let other = (rg * 4u + ((dpart + uint(pp) + 1u) & 3u)) * 256u + lane * 8u
                for [unroll_full] (d in range(8)) {
                    s[d] += xs[other + uint(d)]
                }
            }
            w = tid
            while (w < 1024u) {   // the step's V rows into the same tile: every group's K run is behind the barrier
                let row = w >> 6u
                let col = (w & 63u) * 8u
                tg_copy_half8(kvt, row * 512u + col, unsafe(addr(v[kv_at(kb + row, ka.kv_dim, khead + col)])), true)
                w += nthr
            }
            var corr : float[2]
            for [unroll_full] (i in range(2)) {
                var m = -1.0e30
                for [unroll_full] (j in range(4)) {
                    var val = s[4 * i + j]
                    let key = kb + kc + uint(j)
                    if (key > lim[i] || key < nb) {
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
                var psum = 0.0
                for [unroll_full] (j in range(4)) {
                    let sv = s[4 * i + j]
                    let pv = sv > -1.0e29 ? exp(sv - mn) : 0.0
                    s[4 * i + j] = pv
                    psum += pv
                }
                psum += simd_shuffle_xor(psum, 1u)
                psum += simd_shuffle_xor(psum, 8u)
                ls[i] = ls[i] * corr[i] + psum
            }
            for [unroll_full] (e in range(8)) {
                tmm2d_rx_left(pacc, uint(e), float16(s[e]))
            }
            barrier()
            for [unroll_full] (c in range(8)) {
                tmm2d_rxp_run(pacc, unsafe(addr(kvt[d0 + uint(c) * 16u])), 512u)
                for [unroll_full] (e in range(8)) {
                    o[c * 8 + e] = o[c * 8 + e] * corr[e >> 2] + tmm2d_rx_dest(pacc, uint(e))
                }
            }
            nb += 16u
        }
        for [unroll_full] (i in range(2)) {
            if (tk[i] < ka.qrows) {
                let eb = ((tk[i] * (ka.heads * 4u) + h * 4u + dpart) * ka.nsplit + sp) * 132u
                for [unroll_full] (c in range(8)) {
                    for [unroll_full] (j in range(4)) {
                        part[eb + uint(c) * 16u + kc + uint(j)] = o[c * 8 + 4 * i + j]
                    }
                }
                if (kc == 0u) {
                    part[eb + 128u] = mx[i]
                    part[eb + 129u] = ls[i]
                }
            }
        }
    }
}

[metal_dispatch(name = "lab_enc_flash_st512r2", pso = "g_lab_pso_st512r2", tgmem = "LabFlashSt512R2_lab_flash_st_msl_tgmem", tg = 256,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSt512R2 : LabFlashStT {
    override RG = 2

    [metal_kernel]
    def lab_flash_st {
        st_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_st512r3", pso = "g_lab_pso_st512r3", tgmem = "LabFlashSt512R3_lab_flash_st_msl_tgmem", tg = 384,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSt512R3 : LabFlashStT {
    override RG = 3

    [metal_kernel]
    def lab_flash_st {
        st_body()
    }
}
