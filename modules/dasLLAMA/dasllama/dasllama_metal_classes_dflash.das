options gen2
options indenting = 4
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
options disable_auto_inline

//! The Metal home's stamps of the block drafter: the shared templates (`GkDflash*`), and the forms this home alone has - the
//! matrix attention, the split walk, the depth, the accept, the pass ahead's pair. No model and no session: a driver binds the rows.
module dasllama_metal_classes_dflash shared public

require dasllama/dasllama_lint public
require metal/msl_shader
require metal/das_metal_boost
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels   // compile_pso, behind compile_stamp
require dasllama/dasllama_metal_lens   // [metal_dispatch], compile_stamp, release_handles
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_kernels_common public
require dasllama/dasllama_metal_rail   // gk_subgroup_*: the lane primitives the templates ride
require daslib/math_bits   // float_bits_to_uint: the confidences land as a float's bits
require daslib/typemacro_boost
require math

//! the dynamic two-tap grouped convolution on the template every home stamps (`GkDflashConv`)
[metal_dispatch(name = "enc_dflash_conv", pso = "g_df_pso_conv", tg = 256, grid = "total/256", params = "total : int64")]
class MetalDflashConv : GkDflashConv {
    [metal_kernel(name = "metal_dflash_conv_msl")]
    def metal_dflash_conv {
        dflash_conv_body()
    }
}

//! the head norm and rope on the template every home stamps (`GkDflashQkn`), a threadgroup of 256 a (head, row), the
//! inverse norm `rsqrt`; `y` may be `x` itself - a threadgroup reads its head's row before it writes it - and the ring
//! where the commit's K rows land
[metal_dispatch(name = "enc_dflash_qkn", pso = "g_df_pso_qkn", tgmem = "metal_dflash_qkn_msl_tgmem", tg = 256, grid = "wgs",
    params = "wgs : int64")]
class MetalDflashQkn : GkDflashQkn {
    override RSQRT = true

    [metal_kernel(name = "metal_dflash_qkn_msl")]
    def metal_dflash_qkn {
        dflash_qkn_body()
    }
}

//! a key tile of the block's attention on the template every home stamps (`GkDflashAttnTile`), a threadgroup of 256 a
//! (row, head, tile)
[metal_dispatch(name = "enc_dflash_attn_tile", pso = "g_df_pso_attn_tile", tgmem = "metal_dflash_attn_tile_msl_tgmem", tg = 256,
    grid = "wgs", params = "wgs : int64")]
class MetalDflashAttnTile : GkDflashAttnTile {
    [metal_kernel(name = "metal_dflash_attn_tile_msl")]
    def metal_dflash_attn_tile {
        dflash_attn_tile_body()
    }
}

//! the attention's tiles joined on the template every home stamps (`GkDflashAttnMerge`), a threadgroup of 256 a (row, head)
[metal_dispatch(name = "enc_dflash_attn_merge", pso = "g_df_pso_attn_merge", tg = 256, grid = "wgs", params = "wgs : int64")]
class MetalDflashAttnMerge : GkDflashAttnMerge {
    [metal_kernel(name = "metal_dflash_attn_merge_msl")]
    def metal_dflash_attn_merge {
        dflash_attn_merge_body()
    }
}

//! the matrix attention's arguments (`MetalDflashFlash`): the ring's positions `lo .. lo + nctx - 1` then the block's `rows`
//! at `pos0 ..`, the keys in `pieces`
struct DfFlashArgs {
    rows : uint
    pos0 : uint
    lo : uint
    nctx : uint
    w : uint        //! the layer's ring slots: a key |q - k| >= w is masked
    nheads : uint
    grp : uint      //! q heads a kv head
    scale : float
    rbase : uint    //! the block's first row of the q, K and V panels (several blocks a panel)
    koff : uint     //! the layer's ring K in `rk`
    voff : uint
    pieces : uint   //! the key pieces a (kv head, chunk of eight queries): a threadgroup a piece, the last the block's own rows too
    direct : uint   //! 1 at one piece: `tp` is the attention rows' plane, [rows][nheads][128], and the kernel writes them joined
    causal : uint   //! 1: a key past the query's own position is masked (a causal drafter)
}

let DF_FLASH_PIECES = 16l   //! the key pieces a (kv head, chunk) at most: the partials plane's depth
let DF_FLASH_STEP = 64l     //! the keys a step of the matrix attention scores; a ring's slots are a multiple of it

//! The block attention at a head of 128 on the matrix unit: a threadgroup of four simdgroups a (key piece, K/V head, chunk of
//! eight (row, head) queries), 64 keys a step over the ring's halves as they lie, then the block's own f32 rows as one more step
//! of the last piece; a piece's max, sum and weighted V row are left in `tp` for the template merge (its tiles the pieces)
[metal_dispatch(name = "enc_dflash_flash", pso = "g_df_pso_flash", tgmem = "metal_dflash_flash_msl_tgmem", tg = 128,
    grid = "pieces, groups", params = "pieces : int64, groups : int64")]
class MetalDflashFlash {
    @ssbo @binding = 0 @role = "read" q : array<float>       //! [rows][nheads][128]
    @ssbo @binding = 1 @role = "read" kb : array<float>      //! the block's K, [rows + 64][nheads / grp][128]
    @ssbo @binding = 2 @role = "read" vb : array<float>
    @ssbo @binding = 3 @role = "read" rk : array<float16>    //! the rings' K as halves, a layer's at `koff`
    @ssbo @binding = 4 @role = "read" rv : array<float16>
    @ssbo @binding = 5 @role = "write" tp : array<float>     //! [rows][nheads][pieces][2 + 128]; under `direct` the attention rows
    @kargs pa : DfFlashArgs
    @workgroup sq : float16[1024]   //! the chunk's eight query rows x 128
    @workgroup so : float[1024]     //! their weighted V rows
    @workgroup ss : float[512]      //! their scores, then their weights, over a step's 64 keys

    [metal_kernel(name = "metal_dflash_flash_msl")]
    def metal_dflash_flash {   // nolint:STYLE037,STYLE038 - the one-pass flash body, barrier-coupled
        let piece = gl_WorkGroupID.x
        let grp = max(1u, pa.grp)
        let nq = pa.rows * grp
        let chunks = (nq + 7u) / 8u
        let chunk = gl_WorkGroupID.y % chunks
        let kvh = gl_WorkGroupID.y / chunks
        let sg = gl_SubgroupID
        let lane = gl_LocalInvocationID.x & 31u
        let kvd = (pa.nheads / grp) * 128u
        let kh = kvh * 128u
        for (jj in range(2)) {
            let j = uint(jj) * 4u + sg
            let qi = chunk * 8u + j
            let qb = (pa.rbase + qi / grp) * pa.nheads * 128u + (kvh * grp + qi % grp) * 128u
            var i = lane
            while (i < 128u) {
                sq[j * 128u + i] = qi < nq ? float16(q[qb + i]) : float16(0.0)
                so[j * 128u + i] = 0.0
                i += 32u
            }
        }
        barrier()
        var s0acc = 0.0
        var s1acc = 0.0
        var m0acc = -3.0e38
        var m1acc = -3.0e38
        let b0 = pa.lo / 64u
        let nb = pa.nctx == 0u ? 0u : (pa.lo + pa.nctx + 63u) / 64u - b0
        let np = max(1u, pa.pieces)
        let bpp = max(1u, (nb + np - 1u) / np)
        let first = piece * bpp
        let ring_steps = first < nb ? min(bpp, nb - first) : 0u
        let steps = ring_steps + (piece + 1u == np ? 1u : 0u)
        var st = 0u
        while (st < steps) {
            let blk = st >= ring_steps
            let p0 = (b0 + first + st) * 64u
            for (cc in range(2)) {
                let key0 = sg * 8u + uint(cc) * 32u
                var mqk : simdgroup_float8x8
                if (blk) {
                    let kb0 = (pa.rbase + key0) * kvd + kh
                    for [unroll_full] (i in range(16)) {
                        var mq : simdgroup_half8x8
                        var mkf : simdgroup_float8x8
                        simdgroup_load(mkf, kb, kb0 + uint(i) * 8u, kvd, true)
                        simdgroup_load(mq, sq, uint(i) * 8u, 128u)
                        simdgroup_multiply_accumulate(mqk, mq, mkf, mqk)
                    }
                } else {
                    let rk0 = pa.koff + ((p0 + key0) % max(1u, pa.w)) * kvd + kh
                    for [unroll_full] (i in range(16)) {
                        var mk, mq : simdgroup_half8x8
                        simdgroup_load(mk, rk, rk0 + uint(i) * 8u, kvd, true)
                        simdgroup_load(mq, sq, uint(i) * 8u, 128u)
                        simdgroup_multiply_accumulate(mqk, mq, mk, mqk)
                    }
                }
                simdgroup_store(mqk, ss, key0, 64u)
            }
            barrier()
            for (jj in range(2)) {
                let j = uint(jj) * 4u + sg
                let qi = chunk * 8u + j
                let qpos = int(pa.pos0 + qi / grp)
                let mold = jj == 0 ? m0acc : m1acc
                let ia = 2u * lane
                let ib = ia + 1u
                let pka = int(blk ? pa.pos0 + ia : p0 + ia)
                let pkb = pka + 1
                let ina = blk ? ia < pa.rows : (p0 + ia >= pa.lo && p0 + ia < pa.lo + pa.nctx)
                let inb = blk ? ib < pa.rows : (p0 + ib >= pa.lo && p0 + ib < pa.lo + pa.nctx)
                let visa = ina && qi < nq && qpos - pka < int(pa.w) && pka - qpos < int(pa.w) && (pa.causal == 0u || pka <= qpos)
                let visb = inb && qi < nq && qpos - pkb < int(pa.w) && pkb - qpos < int(pa.w) && (pa.causal == 0u || pkb <= qpos)
                let sa = visa ? ss[j * 64u + ia] * pa.scale : -3.0e38
                let sb = visb ? ss[j * 64u + ib] * pa.scale : -3.0e38
                let mnew = simd_max(max(mold, max(sa, sb)))
                let ms = exp(mold - mnew)
                let wa = sa <= -1.0e38 ? 0.0 : exp(sa - mnew)
                let wb = sb <= -1.0e38 ? 0.0 : exp(sb - mnew)
                if (jj == 0) {
                    m0acc = mnew
                    s0acc = s0acc * ms + simd_sum(wa + wb)
                } else {
                    m1acc = mnew
                    s1acc = s1acc * ms + simd_sum(wa + wb)
                }
                ss[j * 64u + ia] = wa
                ss[j * 64u + ib] = wb
                var i = lane
                while (i < 128u) {
                    so[j * 128u + i] *= ms
                    i += 32u
                }
            }
            barrier()
            var lo4 : simdgroup_float8x8[4]
            for [unroll_full] (ii in range(4)) {
                simdgroup_load(lo4[ii], so, sg * 8u + uint(ii) * 32u, 128u)
            }
            for (cc in range(8)) {
                var vs : simdgroup_float8x8
                simdgroup_load(vs, ss, uint(cc) * 8u, 64u)
                if (blk) {
                    let vb0 = (pa.rbase + uint(cc) * 8u) * kvd + kh + sg * 8u
                    for [unroll_full] (ii in range(4)) {
                        var mvf : simdgroup_float8x8
                        simdgroup_load(mvf, vb, vb0 + uint(ii) * 32u, kvd)
                        simdgroup_multiply_accumulate(lo4[ii], vs, mvf, lo4[ii])
                    }
                } else {
                    let rv0 = pa.voff + ((p0 + uint(cc) * 8u) % max(1u, pa.w)) * kvd + kh + sg * 8u
                    for [unroll_full] (ii in range(4)) {
                        var mv : simdgroup_half8x8
                        simdgroup_load(mv, rv, rv0 + uint(ii) * 32u, kvd)
                        simdgroup_multiply_accumulate(lo4[ii], vs, mv, lo4[ii])
                    }
                }
            }
            for [unroll_full] (ii in range(4)) {
                simdgroup_store(lo4[ii], so, sg * 8u + uint(ii) * 32u, 128u)
            }
            barrier()
            st++
        }
        for (jj in range(2)) {
            let j = uint(jj) * 4u + sg
            let qi = chunk * 8u + j
            if (qi < nq && pa.direct != 0u) {
                let stot = jj == 0 ? s0acc : s1acc
                let sc = stot == 0.0 ? 0.0 : 1.0 / stot
                let ob = ((pa.rbase + qi / grp) * pa.nheads + kvh * grp + qi % grp) * 128u
                var i = lane
                while (i < 128u) {
                    tp[ob + i] = so[j * 128u + i] * sc
                    i += 32u
                }
            } elif (qi < nq) {
                let base = (((qi / grp) * pa.nheads + kvh * grp + qi % grp) * np + piece) * 130u
                if (lane == 0u) {
                    tp[base] = jj == 0 ? m0acc : m1acc
                    tp[base + 1u] = jj == 0 ? s0acc : s1acc
                }
                var i = lane
                while (i < 128u) {
                    tp[base + 2u + i] = so[j * 128u + i]
                    i += 32u
                }
            }
        }
    }
}

//! the key pieces a (kv head, chunk) of the matrix attention over `nctx` ring positions from `lo`: four steps a piece at least
def df_flash_pieces(lo, nctx : int64) : int64 {
    let nb = nctx == 0l ? 0l : (lo + nctx + DF_FLASH_STEP - 1l) / DF_FLASH_STEP - lo / DF_FLASH_STEP
    return clamp(nb / 4l, 1l, DF_FLASH_PIECES)
}

//! the top-k's two stages on the template every home stamps (`GkDflashTopk`): a threadgroup a (row, slice) for the slices'
//! lists, then a threadgroup a row merging them - the host's `dflash_top_k_row` bit for bit
[metal_dispatch(name = "enc_dflash_topk_slices", pso = "g_df_pso_topk_slices", tgmem = "metal_dflash_topk_slices_msl_tgmem", tg = 256,
    grid = "wgs", params = "wgs : int64")]
class MetalDflashTopkSlices : GkDflashTopk {
    [metal_kernel(name = "metal_dflash_topk_slices_msl")]
    def metal_dflash_topk_slices {
        topk_slices_body()
    }
}

//! the top-k's merge stage (`GkDflashTopk`): a threadgroup a row over its slices' lists
[metal_dispatch(name = "enc_dflash_topk_merge", pso = "g_df_pso_topk_merge", tgmem = "metal_dflash_topk_merge_msl_tgmem", tg = 256,
    grid = "nrows", params = "nrows : int64")]
class MetalDflashTopkMerge : GkDflashTopk {
    [metal_kernel(name = "metal_dflash_topk_merge_msl")]
    def metal_dflash_topk_merge {
        topk_merge_body()
    }
}

//! the selector's greedy walk on the template every home stamps (`GkDflashWalk`): each position's first best slot
[metal_dispatch(name = "enc_dflash_walk", pso = "g_df_pso_walk", tgmem = "metal_dflash_walk_msl_tgmem", tg = 256, grid = "1",
    requires = "ka.pq0 % 2, ka.nq0 % 2")]
class MetalDflashWalk : GkDflashWalk {
    [metal_kernel(name = "metal_dflash_walk_msl")]
    def metal_dflash_walk {
        walk_body()
    }
}

//! the sampled walk (`GkDflashWalk` under `SOFT`): each position's draw from its candidates' softmax at `temp`, its q landed in `qo`
[metal_dispatch(name = "enc_dflash_walk_soft", pso = "g_df_pso_walk_soft", tgmem = "metal_dflash_walk_soft_msl_tgmem", tg = 256, grid = "1",
    requires = "ka.pq0 % 2, ka.nq0 % 2")]
class MetalDflashWalkSoft : GkDflashWalk {
    override SOFT = true

    [metal_kernel(name = "metal_dflash_walk_soft_msl", fastmath = false)]
    def metal_dflash_walk_soft {
        walk_body()
    }
}

//! the greedy walk landing each pick's confidence past the picks (`CONF`): the depth rule's input
[metal_dispatch(name = "enc_dflash_walk_conf", pso = "g_df_pso_walk_conf", tgmem = "metal_dflash_walk_conf_msl_tgmem", tg = 256, grid = "1",
    requires = "ka.pq0 % 2, ka.nq0 % 2")]
class MetalDflashWalkConf : GkDflashWalk {
    override CONF = true

    [metal_kernel(name = "metal_dflash_walk_conf_msl")]
    def metal_dflash_walk_conf {
        walk_body()
    }
}

//! The greedy walk's scores under every predecessor a position can have: a threadgroup a (predecessor slot, position) runs the
//! walk's position body - the predecessor's row, the staged products, a lane a candidate summing them in element order - and
//! lands the first best slot and its confidence at [position][predecessor slot] of `bst` and `cnf`
[metal_dispatch(name = "enc_dflash_walk_split", pso = "g_df_pso_walk_split", tgmem = "metal_dflash_walk_split_msl_tgmem", tg = 256, grid = "k, nd",
    params = "k : int64, nd : int64", requires = "ka.pq0 % 2, ka.nq0 % 2"), arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#walk-split")]
class MetalDflashWalkSplit {
    @ssbo @binding = 0 @role = "read" tok : array<uint>       //! the anchor at `tbase`
    @ssbo @binding = 1 @role = "read" hsel : array<float>     //! [nd][rank]
    @ssbo @binding = 2 @role = "read" cid : array<uint>       //! [nd][k]
    @ssbo @binding = 3 @role = "read" cval : array<float>
    @ssbo @binding = 4 @role = "weight" pq : array<int8>      //! the codebooks' planes, as `GkDflashWalk` binds them
    @ssbo @binding = 5 @role = "weight" pqh : array<float16>
    @ssbo @binding = 6 @role = "weight" ps : array<int8>
    @ssbo @binding = 7 @role = "weight" psh : array<float16>
    @ssbo @binding = 8 @role = "weight" nq : array<int8>
    @ssbo @binding = 9 @role = "weight" nqh : array<float16>
    @ssbo @binding = 10 @role = "weight" ns : array<int8>
    @ssbo @binding = 11 @role = "weight" nsh : array<float16>
    @ssbo @binding = 12 @role = "write" bst : array<uint>     //! [nd][k] the first best slot under a predecessor slot
    @ssbo @binding = 13 @role = "write" cnf : array<float>    //! ... and that pick's confidence
    @kargs ka : GkDflashWalkArgs
    @workgroup arow : float[1024]
    @workgroup prod : float[4096]
    @workgroup scs : float[32]

    [metal_kernel(name = "metal_dflash_walk_split_msl")]
    def metal_dflash_walk_split {
        let lid = gl_LocalInvocationID.x
        let p = gl_WorkGroupID.x
        let r = gl_WorkGroupID.y
        let row = (ka.rbase + r) * ka.k
        var pred = tok[ka.tbase]
        var live = p == 0u   //! position 0 has one predecessor, the anchor
        if (r > 0u) {
            pred = cid[row - ka.k + p]
            live = pred != 0xFFFFFFFFu
        }
        if (live) {
            var i = lid
            while (i < ka.rank) {
                let pa = gk_dflash_cb_at(ka.pfmt, ka.rank, ka.pq0, pred, i)
                let ph = gk_dflash_cb_at_h(ka.pfmt, ka.rank, ka.pq0, pred, i)
                arow[i] = gk_dflash_cb_val(ka.pfmt, ka.rank, pred, i,
                    uint4(uint(int(pq[pa.x])) & 255u, uint(int(pq[pa.y])) & 255u, uint(int(ps[pa.z])) & 255u, uint(int(ps[pa.w])) & 255u),
                    uint(int(ps[ph.x])) & 255u, float4(0.0, float(pqh[ph.y]), float(psh[ph.z]), float(psh[ph.w])))
                i += 256u
            }
        }
        barrier()
        if (live) {
            var x = lid
            while (x < ka.k * ka.rank) {
                let j = x / max(1u, ka.rank)
                let e = x % max(1u, ka.rank)
                let cand = cid[row + j]
                if (cand != 0xFFFFFFFFu) {
                    let na = gk_dflash_cb_at(ka.nfmt, ka.rank, ka.nq0, cand, e)
                    let nh = gk_dflash_cb_at_h(ka.nfmt, ka.rank, ka.nq0, cand, e)
                    let b = gk_dflash_cb_val(ka.nfmt, ka.rank, cand, e,
                        uint4(uint(int(nq[na.x])) & 255u, uint(int(nq[na.y])) & 255u, uint(int(ns[na.z])) & 255u, uint(int(ns[na.w])) & 255u),
                        uint(int(ns[nh.x])) & 255u, float4(0.0, float(nqh[nh.y]), float(nsh[nh.z]), float(nsh[nh.w])))
                    let ah = arow[e] * hsel[(ka.rbase + r) * ka.rank + e]
                    prod[x] = ah * b
                }
                x += 256u
            }
        }
        barrier()
        if (lid < ka.k) {
            var s = -3.4e38
            if (live && cid[row + lid] != 0xFFFFFFFFu) {
                s = cval[row + lid]
                var e = 0u
                while (e < ka.rank) {
                    s = s + prod[lid * ka.rank + e]
                    e++
                }
            }
            scs[lid] = s
        }
        barrier()
        if (lid == 0u) {
            var best = 0u
            var bests = -3.0e38
            var j = 0u
            while (j < ka.k) {
                if (cid[row + j] != 0xFFFFFFFFu && scs[j] > bests) {
                    bests = scs[j]
                    best = j
                }
                j++
            }
            var z = 0.0
            var jc = 0u
            while (jc < ka.k) {
                if (cid[row + jc] != 0xFFFFFFFFu) {
                    z += exp(max(scs[jc] - scs[best], -80.0))
                }
                jc++
            }
            bst[row + p] = best
            cnf[row + p] = z > 0.0 ? 1.0 / z : 0.0
        }
    }
}

struct DflashChaseArgs {
    nd : uint
    k : uint
    tbase : uint   //! the anchor's index in `tok`
    rbase : uint   //! the walk's first row of `cid`, `bst` and `cnf`
    cbase : uint   //! the word of `ids` position 0's confidence lands at
    conf : uint    //! 1: the confidences land too
}

//! The greedy walk over what `MetalDflashWalkSplit` landed: from the anchor, a position's pick is the best slot under the slot
//! picked before it; the anchor and the picks into `ids` as `GkDflashWalk` lays them, the picks' confidences past them under `conf`
[metal_dispatch(name = "enc_dflash_chase", pso = "g_df_pso_chase", tg = 32, grid = "1"), arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#walk-split")]
class MetalDflashChase {
    @ssbo @binding = 0 @role = "read" tok : array<uint>
    @ssbo @binding = 1 @role = "read" cid : array<uint>
    @ssbo @binding = 2 @role = "read" bst : array<uint>
    @ssbo @binding = 3 @role = "read" cnf : array<float>
    @ssbo @binding = 4 @role = "write" ids : array<uint>
    @uniform @binding = 5 ka : DflashChaseArgs

    [metal_kernel(name = "metal_dflash_chase_msl")]
    def metal_dflash_chase {
        if (gl_LocalInvocationID.x == 0u) {
            let at = ka.rbase + ka.rbase / max(1u, ka.nd)
            ids[at] = tok[ka.tbase]
            var p = 0u
            var r = 0u
            while (r < ka.nd) {
                let row = (ka.rbase + r) * ka.k
                let best = bst[row + p]
                if (ka.conf != 0u) {
                    ids[ka.cbase + r] = float_bits_to_uint(cnf[row + p])
                }
                ids[at + r + 1u] = cid[row + best]
                p = best
                r++
            }
        }
    }
}

//! the depth rule's arguments: the round's drafts, the confidences' first word of the ids, the cut (0 = every draft)
struct DflashDepthArgs {
    nd : uint
    cbase : uint
    cut : float
}

//! The round's kept depth on the device: the verify's live rows - the anchor and the leading drafts whose confidences' running
//! product stays at or above the cut, the first draft always - into `live[0]`
[metal_dispatch(name = "enc_dflash_depth", pso = "g_df_pso_depth", tg = 32, grid = "1"),
    arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-device-depth")]
class MetalDflashDepth {
    @ssbo @binding = 0 @role = "read" ids : array<uint>     //! the walk's ids, each pick's confidence as a float's bits from `ka.cbase`
    @ssbo @binding = 1 @role = "write" live : array<uint>
    @uniform @binding = 2 ka : DflashDepthArgs

    [metal_kernel(name = "metal_dflash_depth_msl")]
    def metal_dflash_depth {
        if (gl_LocalInvocationID.x == 0u) {
            var keep = ka.nd
            if (ka.cut > 0.0) {
                keep = 0u
                var p = 1.0
                var open = true
                while (keep < ka.nd && open) {
                    p *= uint_bits_to_float(ids[ka.cbase + keep])
                    if (p < ka.cut) {
                        open = false
                    } else {
                        keep++
                    }
                }
            }
            live[0] = 1u + max(keep, 1u)
        }
    }
}

//! the accept's arguments: the verify's `nr` rows, `vocab` logits a row
struct DflashAcceptArgs {
    nr : uint
    vocab : uint
}

//! The greedy accept over the verify's rows: every lane reads n = the leading run where row r's pick equals the id row r + 1
//! verified (r < the live rows - 1) and copies its element of row n's logits into `row`; the first lane lands n, row n's pick
//! and every row's pick into `words`
[metal_dispatch(name = "enc_dflash_accept", pso = "g_df_pso_accept", tg = 256, grid = "vocab/256", params = "vocab : int64")]
class MetalDflashAccept {
    @ssbo @binding = 0 @role = "read" lg : array<float>      //! [nr][vocab] the verify's logits
    @ssbo @binding = 1 @role = "read" pick : array<uint>     //! [nr] each row's argmax
    @ssbo @binding = 2 @role = "read" ids : array<uint>      //! [nr] the rows' ids: the anchor, then the drafts
    @ssbo @binding = 3 @role = "write" row : array<float>    //! [vocab] row n's logits
    @ssbo @binding = 4 @role = "write" words : array<uint>   //! [2 + nr] n, row n's pick, every row's pick
    @uniform @binding = 5 ka : DflashAcceptArgs
    @ssbo @binding = 6 @role = "read" live : array<uint>     //! the round's live rows (`MetalDflashDepth`): the rows past them were never verified

    [metal_kernel(name = "metal_dflash_accept_msl")]
    def metal_dflash_accept {
        let gid = gl_GlobalInvocationID.x
        let nr = min(ka.nr, live[0])
        var n = 0u
        while (n + 1u < nr && pick[n] == ids[n + 1u]) {
            n++
        }
        if (gid < ka.vocab) {
            row[gid] = lg[n * ka.vocab + gid]
        }
        if (gid == 0u) {
            words[0] = n
            words[1] = pick[n]
            var r = 0u
            while (r < ka.nr) {
                words[2u + r] = pick[r]
                r++
            }
        }
    }
}

struct DflashNextArgs {
    nr : uint       //! the verify's rows
    blk : uint      //! the words of a candidate's kargs the pass reads
    stride : uint   //! the words from a candidate's block to the next
    nstop : uint    //! the stop ids
}

//! The round's count on the device, for the pass committed behind the verify: n = the leading run where row r's pick equals the id
//! row r + 1 verified (r < the live rows - 1), cut past the first accepted draft among `stops`. Candidate n's kargs block lands
//! in `args`, row n's pick as the next pass's anchor in `tok[0]`, and n and that pick in `words`
[metal_dispatch(name = "enc_dflash_next", pso = "g_df_pso_next", tg = 256, grid = "blk/256", params = "blk : int64"),
    arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#pass-ahead")]
class MetalDflashNext {
    @ssbo @binding = 0 @role = "read" pick : array<uint>     //! [nr] each row's argmax
    @ssbo @binding = 1 @role = "read" ids : array<uint>      //! [nr] the rows' ids: the anchor, then the drafts
    @ssbo @binding = 2 @role = "read" live : array<uint>     //! the round's live rows
    @ssbo @binding = 3 @role = "read" stops : array<uint>    //! [nstop]
    @ssbo @binding = 4 @role = "read" cand : array<uint>     //! [nr][stride] a count's kargs block
    @ssbo @binding = 5 @role = "write" args : array<uint>    //! [blk]
    @ssbo @binding = 6 @role = "write" tok : array<uint>     //! the next pass's token rows: the anchor at 0
    @ssbo @binding = 7 @role = "write" words : array<uint>   //! n, row n's pick
    @uniform @binding = 8 ka : DflashNextArgs

    [metal_kernel(name = "metal_dflash_next_msl")]
    def metal_dflash_next {
        let gid = gl_GlobalInvocationID.x
        let nr = min(ka.nr, live[0])
        var n = 0u
        while (n + 1u < nr && pick[n] == ids[n + 1u]) {
            n++
        }
        var j = 0u
        while (j < n) {   //! draft j + 1 a stop: the round commits through it, so no later draft is read
            var k = 0u
            while (k < ka.nstop) {
                if (ids[j + 1u] == stops[k]) {
                    n = j + 1u
                }
                k++
            }
            j++
        }
        if (gid < ka.blk) {
            args[gid] = cand[n * ka.stride + gid]
        }
        if (gid == 0u) {
            tok[0] = pick[n]
            words[0] = n
            words[1] = pick[n]
        }
    }
}

struct DflashCapArgs {
    rows : uint    //! the image's rows a slot
    slots : uint
    dim : uint
    nr : uint      //! the rows taken
}

//! A step's capture image, [slot][rows][dim], as the commit's rows, [row][slot][dim]
[metal_dispatch(name = "enc_dflash_cap_rows", pso = "g_df_pso_cap_rows", tg = 256, grid = "total/256", params = "total : int64"),
    arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#pass-ahead")]
class MetalDflashCapRows {
    @ssbo @binding = 0 @role = "read" img : array<float>
    @ssbo @binding = 1 @role = "write" dst : array<float>
    @uniform @binding = 2 ka : DflashCapArgs

    [metal_kernel(name = "metal_dflash_cap_rows_msl")]
    def metal_dflash_cap_rows {
        let gid = gl_GlobalInvocationID.x
        let w = ka.slots * ka.dim
        if (gid < ka.nr * w) {
            let r = gid / w
            let e = gid - r * w
            let sl = e / ka.dim
            dst[gid] = img[(sl * ka.rows + r) * ka.dim + (e - sl * ka.dim)]
        }
    }
}

//! A trunk layer's rows into their part of the wide rows the drafter's context is joined from (`GkClampRows`): `rown` values
//! every `hxs`, as they are
[metal_dispatch(name = "enc_dflash_take", pso = "g_df_pso_take", tg = 64, grid = "total/64", params = "total : int64")]
class MetalDflashTake : GkClampRows {
    override COPY = true
    override STRIDED = true

    [metal_kernel(name = "metal_dflash_take_msl")]
    def metal_dflash_take {
        clamp_rows_body()
    }
}

//! ... as halves (`GkClampRows`), the form a window's wide rows are multiplied in
[metal_dispatch(name = "enc_dflash_take_half", pso = "g_df_pso_take_half", tg = 64, grid = "total/64", params = "total : int64")]
class MetalDflashTakeHalf : GkClampRows {
    override OUT16 = true
    override STRIDED = true

    [metal_kernel(name = "metal_dflash_take_half_msl")]
    def metal_dflash_take_half {
        clamp_rows_body()
    }
}

//! what a take of `rows` rows of `d` values reads: a row lands every `stride` values, its values times `scale`
def dflash_take_args(rows, d, stride : int64; scale : float) : GkClampArgs
    => GkClampArgs(nelem = uint(rows * d), lo = -FLT_MAX, hi = FLT_MAX, scale = scale, rown = uint(d), hxs = uint(stride))

var g_df_pso_conv : MetalComputePipeline?
var g_df_pso_qkn : MetalComputePipeline?
var g_df_pso_attn_tile : MetalComputePipeline?
var g_df_pso_attn_merge : MetalComputePipeline?
var g_df_pso_flash : MetalComputePipeline?   //! the matrix attention; null where it failed to build (the scalar tiles serve)
var g_df_pso_topk_slices : MetalComputePipeline?
var g_df_pso_topk_merge : MetalComputePipeline?
var g_df_pso_walk : MetalComputePipeline?
var g_df_pso_walk_soft : MetalComputePipeline?
var g_df_pso_accept : MetalComputePipeline?
var g_df_pso_walk_conf, g_df_pso_depth : MetalComputePipeline?   //! the depth rule's pair: the walk landing confidences, the kept depth
var g_df_pso_next, g_df_pso_cap_rows : MetalComputePipeline?     //! the pass ahead's pair: the round's count, the captures' rows
var g_df_pso_walk_split, g_df_pso_chase : MetalComputePipeline?  //! the greedy walk's split form: every predecessor's scores, the walk over them
var g_df_pso_take, g_df_pso_take_half : MetalComputePipeline?    //! a trunk layer's rows into the commit's
var private g_df_kernels_tried = false

//! the drafter's pipelines compiled into the slots above, once until `metal_dflash_kernels_release`; whether the four every pass
//! runs built - a slot whose stamp failed stays null, for its caller to read
[cold_path]
def metal_dflash_kernels_init : bool {
    if (!g_df_kernels_tried) {
        g_df_kernels_tried = true
        var ok = true
        g_df_pso_conv = compile_stamp(metal_dflash_conv_msl, ok)
        g_df_pso_qkn = compile_stamp(metal_dflash_qkn_msl, ok)
        g_df_pso_attn_tile = compile_stamp(metal_dflash_attn_tile_msl, ok)
        g_df_pso_attn_merge = compile_stamp(metal_dflash_attn_merge_msl, ok)
        var flash_ok = true
        g_df_pso_flash = compile_stamp(metal_dflash_flash_msl, flash_ok)
        var sel_ok = true
        g_df_pso_topk_slices = compile_stamp(metal_dflash_topk_slices_msl, sel_ok)
        g_df_pso_topk_merge = compile_stamp(metal_dflash_topk_merge_msl, sel_ok)
        g_df_pso_walk = compile_stamp(metal_dflash_walk_msl, sel_ok)
        var soft_ok = true
        g_df_pso_walk_soft = compile_stamp(metal_dflash_walk_soft_msl, soft_ok)
        var acc_ok = true
        g_df_pso_accept = compile_stamp(metal_dflash_accept_msl, acc_ok)
        var depth_ok = true
        g_df_pso_walk_conf = compile_stamp(metal_dflash_walk_conf_msl, depth_ok)
        g_df_pso_depth = compile_stamp(metal_dflash_depth_msl, depth_ok)
        var split_ok = true
        g_df_pso_walk_split = compile_stamp(metal_dflash_walk_split_msl, split_ok)
        g_df_pso_chase = compile_stamp(metal_dflash_chase_msl, split_ok)
        var next_ok = true
        g_df_pso_next = compile_stamp(metal_dflash_next_msl, next_ok)
        g_df_pso_cap_rows = compile_stamp(metal_dflash_cap_rows_msl, next_ok)
        var take_ok = true
        g_df_pso_take = compile_stamp(metal_dflash_take_msl, take_ok)
        g_df_pso_take_half = compile_stamp(metal_dflash_take_half_msl, take_ok)
    }
    return g_df_pso_conv != null && g_df_pso_qkn != null && g_df_pso_attn_tile != null && g_df_pso_attn_merge != null
}

//! the pipelines released and their slots null; the next init compiles them again
def metal_dflash_kernels_release {
    release_handles(g_df_pso_conv, g_df_pso_qkn, g_df_pso_attn_tile, g_df_pso_attn_merge, g_df_pso_flash)
    release_handles(g_df_pso_topk_slices, g_df_pso_topk_merge, g_df_pso_walk, g_df_pso_walk_soft, g_df_pso_accept)
    release_handles(g_df_pso_walk_conf, g_df_pso_depth, g_df_pso_next, g_df_pso_cap_rows)
    release_handles(g_df_pso_walk_split, g_df_pso_chase, g_df_pso_take, g_df_pso_take_half)
    g_df_kernels_tried = false
}
