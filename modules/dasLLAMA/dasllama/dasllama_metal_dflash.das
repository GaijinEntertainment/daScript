options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward

module dasllama_metal_dflash shared private

require dasllama/dasllama_lint public
require math
require daslib/typemacro_boost
require metal/msl_shader
require metal/das_metal_boost
require dasllama/dasllama_common
require dasllama/dasllama_math   // reserve_resize - the landing's sizing
require dasllama/dasllama_dflash
require dasllama/dasllama_batch   // verify_batch_groups: the joint round's verify
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_lens   // release_handles, compile_stamp
require dasllama/dasllama_gpu_math   // the shared templates' helpers
require dasllama/dasllama_gpu_kernels_common   // the GkDflash* templates: the drafter's kernels every home stamps
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill   // the rows8 form and the eight-row tensor stamps the pass's rows ride
require dasllama/dasllama_metal_decode   // enc_block_cls_rows - the trunk's classifier over the draft rows
require dasllama/dasllama_layout   // metal_kq_scale_form - a K-quant plane's device scale form
require dasllama/dasllama_env   // g_env_metal.rows_mm8 - the eight-row stamps' A/B rail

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
struct public DfFlashArgs {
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

let private DF_FLASH_PIECES = 16l   //! the key pieces a (kv head, chunk) at most: the partials plane's depth
let private DF_FLASH_STEP = 64l     //! the keys a step of the matrix attention scores; a ring's slots are a multiple of it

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
def public df_flash_pieces(lo, nctx : int64) : int64 {
    let nb = nctx == 0l ? 0l : (lo + nctx + DF_FLASH_STEP - 1l) / DF_FLASH_STEP - lo / DF_FLASH_STEP
    return clamp(nb / 4l, 1l, DF_FLASH_PIECES)
}

//! the matrix attention's threadgroup rows over `rows` block rows: a (kv head, chunk of eight queries) each
def public df_flash_groups(rows, n_heads, n_kv : int64) : int64 => n_kv * ((rows * (n_heads / n_kv) + 7l) / 8l)

let private DFLASH_SEL_K = 32         //! the candidates a position the device selector keeps at most
let private DFLASH_SEL_RANK = 1024    //! the codebook rank the walk stages at most
let private DFLASH_SEL_PRODS = 4096   //! the (candidate, i) products the walk stages a position, top-k x rank at most
let private DFLASH_SEL_NONE = 0xFFFFFFFFu   //! a candidate slot no id filled (a row narrower than the top-k)
let private DFLASH_Q8_BLOCK = 32l           //! a Q8_0 block's elements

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

struct public DflashChaseArgs {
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
struct public DflashDepthArgs {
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
struct public DflashAcceptArgs {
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

struct public DflashNextArgs {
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

struct public DflashCapArgs {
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

var private g_df_pso_conv : MetalComputePipeline?
var private g_df_pso_qkn : MetalComputePipeline?
var private g_df_pso_attn_tile : MetalComputePipeline?
var private g_df_pso_attn_merge : MetalComputePipeline?
var private g_df_pso_flash : MetalComputePipeline?   //! the matrix attention; null where it failed to build (the scalar tiles serve)
var private g_df_pso_topk_slices : MetalComputePipeline?
var private g_df_pso_topk_merge : MetalComputePipeline?
var private g_df_pso_walk : MetalComputePipeline?
var private g_df_pso_walk_soft : MetalComputePipeline?
var private g_df_pso_accept : MetalComputePipeline?
var private g_df_pso_walk_conf, g_df_pso_depth : MetalComputePipeline?   //! the depth rule's pair: the walk landing confidences, the kept depth
var private g_df_pso_next, g_df_pso_cap_rows : MetalComputePipeline?     //! the pass ahead's pair: the round's count, the captures' rows
var private g_df_pso_walk_split, g_df_pso_chase : MetalComputePipeline?  //! the greedy walk's split form: every predecessor's scores, the walk over them
var private g_df_cut = 0.0   //! the next held greedy round's cut (`df_depth_cut`)
var private g_df_tried = false
var private g_df_select = g_env_metal.dflash_select   //! the device selector serves where the drafter's shapes let it
var private g_df_soft = g_env_metal.dflash_soft_pick   //! ... and draws a sampled round's drafts
var private g_df_accept = g_env_metal.dflash_accept   //! a held pass's verify lands the accept on the device
var private g_df_ahead = g_env_metal.verify_ahead     //! 1: a sampled round whose verify reads no drafted id on the host holds too; 2: a late verify's model too
var private g_df_pass_ahead = g_env_metal.pass_ahead  //! a greedy held round commits the next round's pass behind its verify
var private g_df_walk_split = g_env_metal.dflash_walk_split   //! the greedy walk scores every predecessor side by side

//! a session's context ring on the device: a layer's K and V rows a slot as halves, the engine's layout (`dflash_ring_off`)
struct private DflashRing {
    bk : MetalBuffer?
    bv : MetalBuffer?
    cap : int64   //! the slots a dense layer holds: grown as the context does
}

let private DF_JOINT_PASS_STREAMS = 4l   //! the streams one joint pass carries at most

//! A session's staged commit: its captured rows of one ring run, encoded at the head of the next pass
struct private DflashPend {
    uid : uint64
    pos0 : int64             //! the run's first position
    rows : int64             //! rows staged in `bcaps` (0 = the slot is free)
    bcaps : MetalBuffer?     //! [cap][ncap][dim] the captured layer outputs
    cap : int64
}

let private DF_PEND_SLOTS = 4   //! the sessions whose commits stay staged together; one more flushes them all

//! The attached drafter on the device: its planes uploaded once, the pass's row buffers at the block's rows, the commit's at the
//! widest commit so far, the width uniforms, and a ring a session
struct private DflashGpu {
    plain : bool   //! a DFlash file's pass: no convs, no selector - each draft its row's best id, into `bcid`
    ready : bool
    bblob : MetalBuffer?    //! the q8 planes, a view of the image's; null where the drafter carries none
    bfblob : MetalBuffer?   //! the f32 planes (the same)
    bbook_q : MetalBuffer?  //! the selector's codebooks' quant bytes (the same)
    kq_q : array<MetalBuffer?>   //! [KQ_FMT_COUNT] a K-quant format's quant plane (the same)
    kq_s : array<MetalBuffer?>   //! ... its scale plane, the image's in the Metal form
    kq_nsb : array<int64>        //! ... its superblocks
    binvf : MetalBuffer?    //! [hs/2] the rope's inverse frequencies
    btok : MetalBuffer?     //! [nblock] the pass's token ids
    bdx : MetalBuffer?      //! [nblock][dim] a joint pass's draft rows, a stream after a stream
    bx : MetalBuffer?       //! [nblock][dim] the residual rows
    bhn : MetalBuffer?      //! [nblock][dim] the normed rows
    bhc : MetalBuffer?      //! [nblock][dim] the normed rows after the input convolution
    bdyn : MetalBuffer?     //! [nblock][projw] a sublayer's dynamic coefficients
    bq : MetalBuffer?       //! [nblock][qd]
    bk : MetalBuffer?       //! [nblock][kvd]
    bv : MetalBuffer?
    batt : MetalBuffer?     //! [nblock][qd]
    btp : MetalBuffer?      //! the attention's tile partials of one block, [nblock][n_heads][tiles][2 + hs]
    bo : MetalBuffer?       //! [nblock][dim] a sublayer's output
    boc : MetalBuffer?      //! ... after the output convolution
    bg : MetalBuffer?       //! [nblock][hidden] the gate, then silu(gate) * up
    bu : MetalBuffer?       //! [nblock][hidden] the up (the separate gate and up sites' arm; the fused ladder needs none)
    bhsel : MetalBuffer?    //! [nblock - 1][rank]
    blog : MetalBuffer?     //! [nblock - 1][vocab]
    bcid : MetalBuffer?     //! [nblock - 1][topk] the device selector's candidates, best first
    bcval : MetalBuffer?    //! ... their logits
    bpid : MetalBuffer?     //! [nblock - 1][sel_nsl][topk] the top-k's slice lists
    bpval : MetalBuffer?
    sel_nsl : int64         //! the slices a draft row's logits split into
    bids : MetalBuffer?     //! [nblock] the walk's rows: the anchor, then the picks
    bbst : MetalBuffer?     //! [nblock - 1][topk] the split walk's first best slot under each predecessor slot
    bcnf : MetalBuffer?     //! ... and that pick's confidence
    bsq : MetalBuffer?      //! [nblock - 1][topk] the sampled walk's q a position
    brng : MetalBuffer?     //! [4] the stream's LCG state the sampled walk steps
    sel_pq : MetalBuffer?   //! the predecessor codebook's quant bytes (`bbook_q`)
    sel_pqoff : uint64
    sel_ps : MetalBuffer?   //! ... its scale rows off the book's, in the walk's form (a K-quant codebook)
    sel_nq : MetalBuffer?   //! the successor codebook's
    sel_nqoff : uint64
    sel_ns : MetalBuffer?
    sel_args : GkDflashWalkArgs
    sel_ok : bool           //! the device selector serves this drafter's shapes
    blive : MetalBuffer?        //! [1] a held pass's kept depth: its verify's live rows (`MetalDflashDepth`)
    bacc_words : MetalBuffer?   //! [nblock + 2] the device accept's landing: the count, the next anchor, every row's pick
    bacc_row : MetalBuffer?     //! [vocab] ... the committed row's logits
    bnx_cand : MetalBuffer?     //! [nblock][DF_NEXT_BLOCK] the pass ahead's kargs, a block a count the round can land
    bnx_args : MetalBuffer?     //! [DF_NEXT_BLOCK] ... the landed count's block: what the pass's kernels bind
    bnx_words : MetalBuffer?    //! [2] ... that count and the next anchor
    bnx_stops : MetalBuffer?    //! [DF_NEXT_STOPS] the round's stop ids
    bnx_caps : MetalBuffer?     //! [nblock][ncap][dim] the verify's captures as the commit's rows
    pends : DflashPend[DF_PEND_SLOTS]   //! the staged commits, a session a slot
    bfc : MetalBuffer?      //! [caps_rows][dim] fc's rows of the commit being encoded
    bck : MetalBuffer?      //! [caps_rows + 8][kvd] a layer's K rows of the commit, normed and roped here, then into the ring as halves
    bcv : MetalBuffer?      //! ... and its V rows
    bcr : MetalBuffer?      //! ... normed
    caps_rows : int64
    u_d : MetalBuffer?
    u_projw : MetalBuffer?
    u_qd : MetalBuffer?
    u_kvd : MetalBuffer?
    u_hidden : MetalBuffer?
    u_rank : MetalBuffer?
    u_fcn : MetalBuffer?    //! fc's input width, ncap * dim
    u_vocab : MetalBuffer?
    cls : int64             //! the classifier rows a device-selected pass scores: the draft cut (`metal_draft_rows`, read at the attach)
    u_cls : MetalBuffer?    //! ... as a uniform, `u_vocab` itself where the cut is the vocabulary
    u_eps : MetalBuffer?
    u_act : MetalBuffer?    //! 0: the fused gate's silu
    u_escale : MetalBuffer?
    u_tot : array<MetalBuffer?>   //! rows * dim a row count, index rows
    u_toth : array<MetalBuffer?>  //! rows * hidden a row count, index rows
    rings : table<uint64; DflashRing>
    vocab : int64
    us_gpu : int64
    us_commit : int64       //! the device time of the commits run in a command buffer of their own (`df_flush`)
    us_encode : int64
    passes : int64
    commits : int64
    grows : int64           //! the times a session's ring grew its dense layers
    selected : int64        //! the passes the device selector ended
    held : int64            //! ... committed unwaited, their picks the verify's rows
    soft : int64            //! ... that drew a sampled round's drafts
    accepts : int64         //! the verifies that landed the accept on the device
    ahead : int64           //! the held passes only `g_df_ahead` held: a sampled round's, or a late verify's
    nexts : int64           //! the passes committed behind a verify that the next round took as its own
    next_lost : int64       //! ... that it did not: waited and dropped
    next_declined : int64   //! the rounds whose counts' passes differ in more than their kargs: none was built
    depth_rows : int64      //! the live rows the depth rule kept over `depth_rounds` held rounds
    depth_rounds : int64
}

var private g_df : DflashGpu
var private g_df_held : MetalCommandBuffer?   //! a pass committed unwaited, its picks the verify's rows
var private g_df_held_submit_us = 0l          //! ... its encode and commit on the host
var private g_df_held_soft = false            //! ... drawn: its candidates, q and stepped rng land with the picks

let private DF_NEXT_BLOCK = 65536ul   //! a count's kargs block, bytes
let private DF_NEXT_STOPS = 32l       //! the stop ids the count's kernel reads at most

//! the last greedy pass held for a verify off device rows: what the pass behind that verify continues
struct private DflashLast {
    on : bool
    @do_not_delete dr : DflashDrafter const?
    uid : uint64
    pos : int64
    rows : int64
    nd : int64
    lo : int64
    nctx : int64
    dlo : int64
}

//! The next round's pass, built before a verify's encode and committed behind it
struct private DflashNext {
    cb : MetalCommandBuffer?   //! null = none
    committed : bool
    rows_in : bool   //! the round's commit named the rows this pass stored
    uid : uint64
    pos : int64      //! the verified round's position: the first row this pass commits
    nr : int64       //! that verify's rows: the pass commits 1 .. nr of them
    rows : int64
    nd : int64
    dlo : int64
    cut : float
    blk : int64      //! the words of kargs the pass binds
    nstop : int64
}

var private g_df_last : DflashLast
var private g_df_next : DflashNext
var private g_df_early = false                      //! the held pass landed ahead of its verify's wait (`df_next_committed`)
var private g_df_early_ms = 0.0lf                   //! ... its GPU milliseconds, negative where it failed
var private @scratch @exact_size g_df_early_ids : array<int64>  //! ... its drafts, as the round's `s.mtp_vbatch` takes them
var private g_df_cands_kept = false                 //! ... and its candidate lists are the host copies: the pass behind the verify writes the device's
var private @scratch @exact_size g_df_kept_cid : array<uint>
var private @scratch @exact_size g_df_kept_cval : array<float>
var private g_df_sites : int64[KQ_FMT_COUNT]
var private g_df_rows8_sites : int64[KQ_FMT_COUNT]

//! the pass's device-busy and host-encode microseconds, and the passes and commits they cover, since the attach
//! the device time of the commits run apart from a pass: a prompt's rows
def public metal_dflash_commit_us : int64 => g_df.us_commit

def public metal_dflash_stats : tuple<gpu_us : int64; encode_us : int64; passes : int64; commits : int64>
    => (gpu_us = g_df.us_gpu, encode_us = g_df.us_encode, passes = g_df.passes, commits = g_df.commits)

//! the passes the device selector ended, and of them those committed unwaited with the verify reading their picks, since the attach
def public metal_dflash_selected : tuple<selected : int64; held : int64> => (selected = g_df.selected, held = g_df.held)

//! the times a session's ring grew its dense layers, since the attach
def public metal_dflash_ring_grows : int64 => g_df.grows

//! the passes whose device selector drew a sampled round's drafts, since the attach
def public metal_dflash_soft_picked : int64 => g_df.soft

//! the verifies that landed their accept on the device - the count, the picks and the committed row alone - since the attach
def public metal_dflash_accepted : int64 => g_df.accepts

//! the rounds whose pass only the verify-ahead knob held - a sampled round's, or a late verify's - since the attach
def public metal_verify_ahead_rounds : int64 => g_df.ahead

//! the verify-ahead level's announce clause
def private df_ahead_words(level : int) : string {
    return "only a greedy round of a model with no side input holds its pass" if (level <= 0)
    return "a side-input model's verify is encoded after its pass" if (level == 1)
    return "a sampled round and a side-input model's round hold their pass too"
}

//! the verify-ahead level: 0 holds the greedy round of a model whose verify takes device rows alone, 1 (default) a sampled round
//! whose verify reads no drafted id on the host too, 2 also a hyper-connection or n-gram model's round, its verify encoded ahead
//! and committed once the picks land (`metal_verify_takes_device_rows_late`)
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#verify-ahead")]
def public set_metal_verify_ahead(level : int) {
    if (level != g_df_ahead) {
        to_log(LOG_WARNING, "dasLLAMA metal dflash: set_metal_verify_ahead({level}) - {df_ahead_words(level)}\n")
    }
    g_df_ahead = level
}

def public get_metal_verify_ahead : int => g_df_ahead

//! the depth rule's held rounds and the live rows it kept over them, since the attach
def public metal_dflash_depth_stats : tuple<rounds : int64; rows : int64> => (rounds = g_df.depth_rounds, rows = g_df.depth_rows)

//! the next held greedy round's cut (`DflashDeviceSeams.depth_cut`)
def private df_depth_cut(cut : float) {
    g_df_cut = cut
}

//! the pass's and the commits' weight sites encoded over a plane of format `fmt`, since the attach
def public metal_dflash_sites(fmt : KqFmt) : int64 => g_df_sites[int(fmt)]

//! the pass's and the commits' weight sites the rows8 matrix-unit form served, since the attach
def public metal_dflash_rows8_sites : int64 {
    var total = 0l
    for (s in g_df_rows8_sites) {
        total += s
    }
    return total
}

//! the pass's and the commits' weight sites over a plane of format `fmt` the rows8 matrix-unit form served, since the attach
def public metal_dflash_rows8_sites_of(fmt : KqFmt) : int64 => g_df_rows8_sites[int(fmt)]

//! the drafter's environment overrides off their defaults, one line each as the device drafter first comes up
[cold_path]
def private df_env_announce {
    if (!g_env_metal.dflash_select) {
        to_log(LOG_WARNING, "dasLLAMA metal dflash: DASLLAMA_METAL_DFLASH_SELECT=0 - the drafter's selector walks the landed logits on the host after a waited pass\n")
    }
    if (!g_env_metal.dflash_soft_pick) {
        to_log(LOG_WARNING, "dasLLAMA metal dflash: DASLLAMA_METAL_DFLASH_SOFT_PICK=0 - a sampled round's drafts are drawn on the host off the landed logits\n")
    }
    if (!g_env_metal.dflash_accept) {
        to_log(LOG_WARNING, "dasLLAMA metal dflash: DASLLAMA_METAL_DFLASH_ACCEPT=0 - a held pass's greedy accept lands every row's logits for the host\n")
    }
    if (g_env_metal.verify_ahead != 2) {
        to_log(LOG_WARNING, "dasLLAMA metal dflash: DASLLAMA_METAL_VERIFY_AHEAD={g_env_metal.verify_ahead} - {df_ahead_words(g_env_metal.verify_ahead)}\n")
    }
    if (!g_env_metal.dflash_walk_split) {
        to_log(LOG_WARNING, "dasLLAMA metal dflash: DASLLAMA_METAL_DFLASH_WALK_SPLIT=0 - the selector's greedy walk steps its positions in one threadgroup\n")
    }
    if (!g_env_metal.pass_ahead) {
        to_log(LOG_WARNING, "dasLLAMA metal dflash: DASLLAMA_METAL_PASS_AHEAD=0 - a round's pass is encoded after the verify before it lands\n")
    }
}

[cold_path]
def private df_init : bool {
    return false if (!metal_common_init() || !metal_decode_init())
    if (!g_df_tried) {
        g_df_tried = true
        df_env_announce()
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
    }
    return g_df_pso_conv != null && g_df_pso_qkn != null && g_df_pso_attn_tile != null && g_df_pso_attn_merge != null
}

//! the device selector on (default) or the host's walk over the landed logits on the device pass (the A/B rail)
def public set_metal_dflash_select(on : bool) {
    if (on != g_df_select) {
        to_log(LOG_WARNING, "dasLLAMA metal dflash: set_metal_dflash_select({on}) - the drafter's selector {on ? "runs on the device" : "walks the landed logits on the host after a waited pass"}\n")
    }
    g_df_select = on
}

//! the knob `set_metal_dflash_select` last wrote
def public get_metal_dflash_select : bool => g_df_select

//! the device selector draws a sampled round's drafts (default) or stands down for the host's walk over the landed logits (the
//! A/B rail)
def public set_metal_dflash_soft_pick(on : bool) {
    if (on != g_df_soft) {
        to_log(LOG_WARNING, "dasLLAMA metal dflash: set_metal_dflash_soft_pick({on}) - a sampled round's drafts are drawn {on ? "on the device selector" : "on the host off the landed logits"}\n")
    }
    g_df_soft = on
}

//! the knob `set_metal_dflash_soft_pick` last wrote
def public get_metal_dflash_soft_pick : bool => g_df_soft

//! the device selector serves the attached drafter's round, a sampled one's drafts (`soft`) included: the knobs on, its pipelines
//! built, its shapes the kernels'
[no_env, arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-sampled-drafts")]
def private df_selects(soft : bool) : bool {
    return false if (!g_df_select || !g_df.ready || !g_df.sel_ok)
    return !soft || (g_df_soft && g_df_pso_walk_soft != null && g_df.bsq != null && g_df.brng != null)
}

//! a held pass's verify lands the accept on the device (default) or every row's logits for the host's walk (the A/B rail)
def public set_metal_dflash_accept(on : bool) {
    if (on != g_df_accept) {
        to_log(LOG_WARNING, "dasLLAMA metal dflash: set_metal_dflash_accept({on}) - a held pass's greedy accept {on ? "runs on the device" : "lands every row's logits for the host"}\n")
    }
    g_df_accept = on
}

//! the knob `set_metal_dflash_accept` last wrote
def public get_metal_dflash_accept : bool => g_df_accept

//! a held pass arms its verify's device accept: the knob on, its pipeline built, its landing made
def private df_accepts : bool => g_df_accept && g_df_pso_accept != null && g_df.bacc_words != null && g_df.bacc_row != null

//! the device accept onto the verify's encoder, after its rows' picks: `nr` rows of `blog` against the ids in `ids`
def private df_encode_accept(enc : MetalComputeEncoder?; blog, bvarg, ids : MetalBuffer?; nr : int64) {
    var g & = g_df
    var ka = DflashAcceptArgs(nr = uint(nr), vocab = uint(g.vocab))
    enc_dflash_accept(enc, blog, bvarg, ids, g.bacc_row, g.bacc_words, ka, g.blive, g.vocab)
    g.accepts++
}

def private df_ring_release(var r : DflashRing) {
    release_handles(r.bk, r.bv)
}

[cold_path]
def private df_release(var g : DflashGpu) {
    if (g_df_held != null) {
        metal_wait_until_completed(g_df_held)
        metal_release(g_df_held)
        g_df_held = null
    }
    g_df_held_soft = false
    df_next_settle()
    g_df_last = DflashLast()
    g_df_early = false
    metal_verify_accept_unregister()
    metal_verify_early_land_unregister()
    metal_verify_next_unregister()
    release_handles(g.bacc_words, g.bacc_row, g.blive)
    release_handles(g.bnx_cand, g.bnx_args, g.bnx_words, g.bnx_stops, g.bnx_caps)
    release_handles(g.binvf, g.btok, g.bx, g.bhn, g.bhc, g.bdyn)
    release_handles(g.bq, g.bk, g.bv, g.batt, g.bo, g.boc)
    release_handle(g.btp)
    release_handles(g.bg, g.bu, g.bhsel, g.blog, g.bfc, g.bcr, g.bdx)
    release_handles(g.bck, g.bcv)
    for (pd in g.pends) {
        release_handle(pd.bcaps)
        pd.rows = 0l
        pd.cap = 0l
    }
    release_handles(g.bcid, g.bcval, g.bpid, g.bpval, g.bids, g.sel_ps, g.sel_ns)
    release_handles(g.bsq, g.brng, g.bbst, g.bcnf)
    g.sel_pq = null
    g.sel_nq = null
    g.sel_ok = false
    release_handles(g.u_d, g.u_projw, g.u_qd, g.u_kvd, g.u_hidden, g.u_rank)
    if (g.u_cls != g.u_vocab) {
        release_handle(g.u_cls)
    }
    g.u_cls = null
    release_handles(g.u_fcn, g.u_vocab, g.u_eps, g.u_act, g.u_escale)
    for (u in g.u_tot) {
        metal_release(u)
    }
    g.u_tot |> clear()
    for (u in g.u_toth) {
        metal_release(u)
    }
    g.u_toth |> clear()
    for (r in values(g.rings)) {
        df_ring_release(r)
    }
    g.rings |> clear()
    for (b in g.kq_q) {
        release_handle(b)
    }
    for (b in g.kq_s) {
        release_handle(b)
    }
    g.kq_q |> clear()
    g.kq_s |> clear()
    g.kq_nsb |> clear()
    release_handles(g.bblob, g.bfblob, g.bbook_q)
    g.caps_rows = 0l
    g.ready = false
}

//! the commit's scratch rows at `rows` rows at least (nothing staged reads them)
def private df_caps_rows(dr : DflashDrafter; var g : DflashGpu; rows : int64) {
    return if (g.caps_rows >= rows)
    release_handles(g.bfc, g.bcr, g.bck, g.bcv)
    let d = dr.dim
    g.caps_rows = max(rows, 2l * g.caps_rows)
    g.bfc = metal_new_buffer(g_dev, uint64(g.caps_rows * d * 4l))
    g.bcr = metal_new_buffer(g_dev, uint64(g.caps_rows * d * 4l))
    g.bck = metal_new_buffer(g_dev, uint64((g.caps_rows + 8l) * dr.n_kv * dr.hs * 4l))   // eight rows past: the eight-row forms write whole panels
    g.bcv = metal_new_buffer(g_dev, uint64((g.caps_rows + 8l) * dr.n_kv * dr.hs * 4l))
}

//! whether the block attention rides the matrix kernel: a head of 128, a window its steps divide, the stamp built
def private df_flash_on(dr : DflashDrafter) : bool => g_df_pso_flash != null && dr.hs == 128l && dr.window % DF_FLASH_STEP == 0l

//! "" where the Metal arm takes the trunk `t` and the drafter, else what refuses it: the trunk, the planes' lane, the
//! pipelines, the shape
def private df_refusal(t : Model; dr : DflashDrafter) : string {
    return "the trunk is not the metal-blob flavor the decode serves" if (!t.metal_blob)
    return "the trunk's token table is not gathered on the device" if (!emb_dev_gather_ok(t))
    return "the planes are the {dr.lane} image's, the Metal arm reads the {DFLASH_LANE_METAL} image's" if (dr.lane != DFLASH_LANE_METAL)
    return "the drafter's pipelines did not build" if (!df_init())
    return "a plane carries a per-tensor scale no stamp of the Metal arm applies" if (dflash_scaled(dr))
    return "a head of {dr.hs} is past the row kernels' {GK_DFLASH_HS}" if (dr.hs > int64(GK_DFLASH_HS) || dr.hs % 2l != 0l)
    return "a dense layer rides the matrix attention, which serves a head of 128" if (dr.ring.n_win < dr.n_layers && !df_flash_on(dr))
    return ""
}

//! a buffer over the drafter's plane at `base` of `bytes`: a view of the image's pages where the image backs the drafter (a
//! section starts on its page, the image pads its last), else a copy
def private df_plane(dr : DflashDrafter; base : void?; bytes : uint64) : MetalBuffer? {
    return metal_buffer_from(g_dev, bytes, base) if (dr.image_map == null)
    return unsafe(metal_new_buffer_no_copy_untracked(g_dev, base, (bytes + 16383ul) & ~16383ul))
}

//! the classifier's rows at the attach: the vocabulary, the device-selected pass's draft cut, and each as a uniform
def private df_ready_vocab(var g : DflashGpu; vocab : int64) {
    g.vocab = vocab
    g.cls = metal_draft_rows(vocab)
    g.u_vocab = ubuf_u32(uint(vocab))
    g.u_cls = g.cls < vocab ? ubuf_u32(uint(g.cls)) : g.u_vocab
}

//! the Metal arm's attach: the image's planes bound as stored, the pass's buffers made; "" = ready, else the refusal - which
//! fails the attach, and under the Metal mode panics naming it: the drafter's pass never moves to the CPU in its place
[cold_path]
def private df_ready(t : Model; dr : DflashDrafter) : string {
    let why = df_refusal(t, dr)
    if (!empty(why)) {
        require_or_panic("the block drafter's pass", why)
        return why
    }
    df_release(g_df)
    var g & = g_df
    let d = dr.dim
    let n = dr.nblock
    let qd = dr.n_heads * dr.hs
    let kvd = dr.n_kv * dr.hs
    let projw = dr.v2 ? 2l * dr.conv_k * (d / dr.conv_g) : 0l
    let ncap = length(dr.target_layers)
    let f4 = 4ul
    g.plain = !dr.v2
    df_ready_vocab(g, t.config.vocab_size)
    let kq_ok = df_bind_planes(dr, g)
    g.binvf = metal_new_buffer(g_dev, uint64(dr.hs / 2l) * f4)
    unsafe {
        memcpy(metal_buffer_contents(g.binvf), addr<void?>(dr.inv_freq[0]), uint64(dr.hs / 2l) * f4)
    }
    g.btok = metal_new_buffer(g_dev, uint64(max(n * DF_JOINT_PASS_STREAMS, DF_PASS_ROWS)) * f4)
    let jr = max(n, DF_JOINT_ROWS)   //! the rows a joint pass's tail holds: every stream's draft rows
    g.bdx = metal_new_buffer(g_dev, uint64(jr * d) * f4)
    let pr = max(n, DF_PASS_ROWS)   //! the rows a joint pass's layers hold: every stream's block
    g.bx = metal_new_buffer(g_dev, uint64(pr * d) * f4)
    g.bhn = metal_new_buffer(g_dev, uint64(max(n, DF_JOINT_ROWS) * d) * f4)
    g.bhc = metal_new_buffer(g_dev, uint64(pr * d) * f4)
    g.bdyn = metal_new_buffer(g_dev, uint64(max(pr * projw, 1l)) * f4)
    g.bq = metal_new_buffer(g_dev, uint64(pr * qd) * f4)
    g.bk = metal_new_buffer(g_dev, uint64((pr + DF_FLASH_STEP) * kvd) * f4)   // a step of rows past: the matrix attention's loads over the block's rows
    g.bv = metal_new_buffer(g_dev, uint64((pr + DF_FLASH_STEP) * kvd) * f4)
    g.batt = metal_new_buffer(g_dev, uint64(pr * qd) * f4)
    g.btp = metal_new_buffer(g_dev, uint64(max(gk_dflash_attn_partials(n, dr.n_heads, dr.hs), n * dr.n_heads * DF_FLASH_PIECES * (dr.hs + 2l))) * f4)
    g.bo = metal_new_buffer(g_dev, uint64(pr * d) * f4)
    g.boc = metal_new_buffer(g_dev, uint64(pr * d) * f4)
    g.bg = metal_new_buffer(g_dev, uint64(pr * dr.hidden) * f4)
    g.bu = metal_new_buffer(g_dev, uint64(pr * dr.hidden) * f4)
    g.bhsel = metal_new_buffer(g_dev, uint64(max(jr * dr.rank, 1l)) * f4)
    g.blog = metal_new_buffer(g_dev, uint64(jr * g.vocab) * f4)
    g.sel_ok = df_ready_select(dr, g)
    g.u_d = ubuf_u32(uint(d))
    g.u_projw = ubuf_u32(uint(projw))
    g.u_qd = ubuf_u32(uint(qd))
    g.u_kvd = ubuf_u32(uint(kvd))
    g.u_hidden = ubuf_u32(uint(dr.hidden))
    g.u_rank = ubuf_u32(uint(dr.rank))
    g.u_fcn = ubuf_u32(uint(ncap) * uint(d))
    g.u_eps = ubuf_f32(dr.eps)
    g.u_act = ubuf_u32(0u)
    g.u_escale = ubuf_f32(t.config.embed_scale)
    g.u_tot |> reserve(pr + 1l)
    g.u_toth |> reserve(pr + 1l)
    for (r in range64(pr + 1l)) {
        g.u_tot |> push(ubuf_u32(uint(r * d)))
        g.u_toth |> push(ubuf_u32(uint(r * dr.hidden)))
    }
    df_caps_rows(dr, g, n)
    g.us_gpu = 0l
    g.us_commit = 0l
    g.us_encode = 0l
    g.passes = 0l
    g.commits = 0l
    g.grows = 0l
    g.selected = 0l
    g.held = 0l
    g.soft = 0l
    g.accepts = 0l
    for (s in g_df_sites) {
        s = 0l
    }
    for (s in g_df_rows8_sites) {
        s = 0l
    }
    g.ready = kq_ok && g.blog != null
    df_ready_accept(g, n)
    df_ready_next(g, dr, n)
    return g.ready ? "" : "the device has no room for the drafter's buffers"
}

//! the device accept's landing for a ready drafter of `nblock` rows, made and registered with the verify
[cold_path]
def private df_ready_accept(var g : DflashGpu; nblock : int64) {
    return if (!g.ready)
    g.bacc_words = metal_new_buffer(g_dev, uint64((nblock + 2l) * 4l))
    g.bacc_row = metal_new_buffer(g_dev, uint64(g.vocab * 4l))
    if (g.bacc_words != null && g.bacc_row != null) {
        metal_verify_accept_register(MetalVerifyAccept(encode = @@df_encode_accept, words = g.bacc_words, row = g.bacc_row))
    }
    metal_verify_early_land_register(@@df_land_early)
}

//! the pass ahead's buffers for a ready drafter of `nblock` rows, and its seat with the verify
[cold_path]
def private df_ready_next(var g : DflashGpu; dr : DflashDrafter; nblock : int64) {
    g.nexts = 0l
    g.next_lost = 0l
    g.next_declined = 0l
    return if (!g.ready || g_df_pso_next == null || g_df_pso_cap_rows == null || g.blive == null || g_df_pso_depth == null)
    g.bnx_cand = metal_new_buffer(g_dev, uint64(nblock) * DF_NEXT_BLOCK)
    g.bnx_args = metal_new_buffer(g_dev, DF_NEXT_BLOCK)
    g.bnx_words = metal_new_buffer(g_dev, 16ul)
    g.bnx_stops = metal_new_buffer(g_dev, uint64(DF_NEXT_STOPS * 4l))
    g.bnx_caps = metal_new_buffer(g_dev, uint64(nblock * long_length(dr.target_layers) * dr.dim * 4l))
    if (g.bnx_cand != null && g.bnx_args != null && g.bnx_words != null && g.bnx_stops != null && g.bnx_caps != null) {
        metal_verify_next_register(MetalVerifyNext(prepare = @@df_next_prepare, tail = @@df_next_tail, committed = @@df_next_committed))
    }
}

//! a selector codebook's binds off the book planes: its quant bytes (bound four-aligned, `q0` the bytes past the bind) and, for
//! a K-quant codebook, its own scale rows copied out as the walk reads them
def private sel_codebook(dr : DflashDrafter; var g : DflashGpu; w : DflashW) : tuple<q : MetalBuffer?; qoff : uint64; q0 : uint; s : MetalBuffer?; ok : bool> {
    if (w.fmt == KqFmt.q8) {
        return (q = g.bbook_q, qoff = uint64(w.off & ~3l), q0 = uint(w.off & 3l), s = null, ok = g.bbook_q != null && dr.rank % DFLASH_Q8_BLOCK == 0l)
    }
    let e = kq_elems(w.fmt)
    if (dflash_walk_fmt_code(w.fmt) < 0 || dr.rank % e != 0l || w.off % e != 0l || g.bbook_q == null) {
        return (q = null, qoff = 0ul, q0 = 0u, s = null, ok = false)
    }
    let sb0 = w.off / e
    let sbytes = (dr.vocab * dr.rank / e) * kq_ssb(w.fmt)
    var bs = metal_buffer_from(g_dev, uint64(sbytes), unsafe(addr<void?>(dr.book_s[sb0 * kq_ssb(w.fmt)])))
    return (q = g.bbook_q, qoff = uint64(sb0 * kq_qsb(w.fmt)), q0 = 0u, s = bs, ok = bs != null)
}

//! the device selector's buffers and the walk's codebook binds; false where a shape is past the kernels' or a pipeline failed
[cold_path]
def private df_ready_select(dr : DflashDrafter; var g : DflashGpu) : bool {
    if (!dr.v2) {   //! a DFlash file: the rows' argmax is the whole select
        g.bcid = metal_new_buffer(g_dev, uint64(max(dr.nblock, DF_JOINT_ROWS) * 4l))
        return g.bcid != null
    }
    return false if (g_df_pso_topk_slices == null || g_df_pso_topk_merge == null || g_df_pso_walk == null
        || dr.topk > int64(DFLASH_SEL_K) || dr.rank > int64(DFLASH_SEL_RANK) || dr.topk * dr.rank > int64(DFLASH_SEL_PRODS))
    let nd = max(dr.nblock, DF_JOINT_ROWS)   //! a joint pass's draft rows over every stream
    g.sel_nsl = gk_dflash_topk_slices(g.cls)
    g.bcid = metal_new_buffer(g_dev, uint64(nd * dr.topk * 4l))
    g.bcval = metal_new_buffer(g_dev, uint64(nd * dr.topk * 4l))
    g.bbst = metal_new_buffer(g_dev, uint64(nd * dr.topk * 4l))
    g.bcnf = metal_new_buffer(g_dev, uint64(nd * dr.topk * 4l))
    g.bpid = metal_new_buffer(g_dev, uint64(nd * g.sel_nsl * dr.topk * 4l))
    g.bpval = metal_new_buffer(g_dev, uint64(nd * g.sel_nsl * dr.topk * 4l))
    g.bids = metal_new_buffer(g_dev, uint64(2l * nd * 4l))   //! a stream's anchor and picks, then - under the depth rule - its picks' confidences
    g.blive = metal_new_buffer(g_dev, 16ul)
    unsafe {
        reinterpret<uint?>(metal_buffer_contents(g.blive))[0] = 0xFFFFu   //! every row live until a held pass writes its depth
    }
    g.bsq = metal_new_buffer(g_dev, uint64(nd * dr.topk * 4l))
    g.brng = metal_new_buffer(g_dev, 16ul)
    var p = sel_codebook(dr, g, dr.sel_prev)
    var nx = sel_codebook(dr, g, dr.sel_next)
    g.sel_pq = p.q
    g.sel_pqoff = p.qoff
    g.sel_ps = p.s
    g.sel_nq = nx.q
    g.sel_nqoff = nx.qoff
    g.sel_ns = nx.s
    g.sel_args = GkDflashWalkArgs(rank = uint(dr.rank), k = uint(dr.topk), pfmt = uint(dflash_walk_fmt_code(dr.sel_prev.fmt)),
        nfmt = uint(dflash_walk_fmt_code(dr.sel_next.fmt)), pq0 = uint(p.qoff) + p.q0, nq0 = uint(nx.qoff) + nx.q0)   //! the codebooks' rows as byte offsets into their whole bindings
    return p.ok && nx.ok && g.bcid != null && g.bcval != null && g.bpid != null && g.bpval != null && g.bids != null
}

//! the image's planes bound as stored: the q8 blob, the f32 planes, the codebooks' quants and the K-quant planes; false where
//! a buffer failed
[cold_path]
def private df_bind_planes(dr : DflashDrafter; var g : DflashGpu) : bool {
    if (!empty(dr.blob)) {
        g.bblob = df_plane(dr, unsafe(addr<void?>(dr.blob[0])), uint64(long_length(dr.blob)))
    }
    g.bfblob = df_plane(dr, unsafe(addr<void?>(dr.fblob[0])), uint64(long_length(dr.fblob)) * 4ul)
    if (!empty(dr.book_q)) {
        g.bbook_q = df_plane(dr, unsafe(addr<void?>(dr.book_q[0])), uint64(long_length(dr.book_q)))
    }
    let kq_ok = df_upload_kq(dr, g)
    return kq_ok && (empty(dr.blob) || g.bblob != null) && g.bfblob != null && (empty(dr.book_q) || g.bbook_q != null)
}

//! the drafter's K-quant planes bound as the Metal image stores them - a format's quants verbatim, its scale plane in the
//! Metal form; false where a buffer failed
[cold_path]
def private df_upload_kq(dr : DflashDrafter; var g : DflashGpu) : bool {
    g.kq_q |> resize(KQ_FMT_COUNT)
    g.kq_s |> resize(KQ_FMT_COUNT)
    g.kq_nsb |> resize(KQ_FMT_COUNT)
    var ok = true
    for (i in range(KQ_FMT_COUNT)) {
        continue if (empty(dr.kq[i].q))
        let f = kq_fmt_of_slot(i)
        g.kq_q[i] = df_plane(dr, unsafe(addr<void?>(dr.kq[i].q[0])), uint64(long_length(dr.kq[i].q)))
        g.kq_s[i] = df_plane(dr, unsafe(addr<void?>(dr.kq[i].s[0])), uint64(long_length(dr.kq[i].s)))
        g.kq_nsb[i] = long_length(dr.kq[i].q) / kq_qsb(f)
        ok = ok && g.kq_q[i] != null && g.kq_s[i] != null
    }
    return ok
}

[cold_path]
def private df_detach {
    df_release(g_df)
    if (g_df_ws_ok) {
        delete g_df_ws
        g_df_ws_ok = false
    }
}

//! Release the drafter driver's device objects - the attached pass's buffers and the driver's own pipelines; the leak gate's
//! rail, as `metal_decode_shutdown`. The next attach compiles the pipelines again.
def public metal_dflash_shutdown {
    df_detach()
    release_handles(g_df_pso_conv, g_df_pso_qkn, g_df_pso_attn_tile, g_df_pso_attn_merge, g_df_pso_flash)
    release_handles(g_df_pso_topk_slices, g_df_pso_topk_merge, g_df_pso_walk, g_df_pso_walk_soft, g_df_pso_accept)
    release_handles(g_df_pso_walk_conf, g_df_pso_depth, g_df_pso_next, g_df_pso_cap_rows)
    release_handles(g_df_pso_walk_split, g_df_pso_chase)
    g_df_tried = false
}

//! this context's drafter driver down at its end, as the decode and prefill drivers' `metal_context_shutdown`
[finalize, arch(at="../ARCHITECTURE_GPU_METAL_LIFECYCLE.md#metal-family-lifecycle")]
def private metal_dflash_context_shutdown {
    metal_dflash_shutdown()
}

var private g_df_ws : BatchWorkspace   //! the joint round's verify workspace, made at the first round of an attach
var private g_df_ws_ok = false
var private @scratch g_df_gw : MtpRoundGather   //! the tick's warm streams, a verify group each
var private @scratch g_df_gw_toks : array<int64>
var private g_df_joint_rounds = 0l
var private g_df_joint_max = 0l
var private g_df_joint_held = 0l   //! passes held for the verify seat inside a tick that drafts several streams

//! the joint rounds since load, and the most streams one verify carried
def public metal_dflash_joint_rounds() : tuple<rounds : int64; streams_max : int64; held : int64>
    => (rounds = g_df_joint_rounds, streams_max = g_df_joint_max, held = g_df_joint_held)

//! the joint round's verify serves `t`: a served image on the device (a hybrid's groups ride the verify seat, each with its
//! own shadow recurrent region)
def private df_joint_serves(t : Model) : bool
    => g_dev != null && t.metal_blob

//! a stream the joint round cannot carry at `pos`: no region, a round past the context, or a region short of the position or
//! of the round's rows
def private df_round_cold(t : Model; s : Session; pos, k : int64) : bool =>
    pos + k + 1l > t.config.seq_len || mtp_region_short(s, pos, k)

def private df_plain_step(t : Model; var s : Session; tok, pos : int64) {
    forward(t, s, tok, pos)
    s.n_past = pos + 1l
}

let private DF_ROW_BUDGET = 8l      //! a tick's verify rows over every stream on the batch rail: the rows the eight-row forms carry
let private DF_PASS_ROWS = METAL_BATCH_TILED_ROWS    //! the rows a joint pass's layers carry: every stream's block as row tiles of one weight pass
let private DF_JOINT_ROWS = METAL_BATCH_TILED_ROWS   //! the draft rows over every stream one joint pass's classifier and selector carry
let private DF_JOINT_STREAMS = 2l          //! the streams a drafted tick carries on a trunk with no recurrent layers: a wider tick's plain batched step outruns its rounds (gemma-4 E2B)
let private DF_JOINT_STREAMS_HYBRID = 4l   //! ... on a hybrid, whose verify is one weight pass at any row count (Qwen3.8-27B)

var private g_df_split : DflashTickSplit

def public metal_dflash_tick_split : DflashTickSplit => g_df_split

//! a hybrid's gathered streams on the verify seat's joint step: every stream's rows a group of one step, each stream's accept,
//! its group's recurrent replay on a reject, its commit; where the seat declines the groups each stream verifies its own rows
//! on the seat in turn
def private df_rounds_seat(t : Model; ng : int64; var acc : array<int64>) : int64 {
    let c = t.config
    var even = true
    for (nr in g_df_gw.nr) {
        even = even && nr == g_df_gw.nr[0]
    }
    let tv = ref_time_ticks()
    let joint = even && metal_mtp_verify_groups(t, g_df_gw.sessions, g_df_gw.pos, g_df_gw.nr[0])
    g_df_split.verify_us += get_time_nsec(tv) / 1000l
    for (gi in range64(ng)) {
        var s & = unsafe(*g_df_gw.sessions[gi])
        let pos = g_df_gw.pos[gi]
        let kd = g_df_gw.nr[gi] - 1l
        if (!joint && !mtp_block_verify_alone(t, s, kd + 1l, pos)) {
            df_plain_step(t, s, s.mtp_vbatch[0], pos)
            continue
        }
        let a = mtp_accept_walk(s, kd, c.vocab_size) $(vr) => s.mtp_picks[vr]
        mtp_round_take(s, a, kd, mtp_h_dim(c))
        if (a < kd) {
            let tr = ref_time_ticks()
            let rolled = joint ? metal_mtp_rollback_group(t, s, pos, a) : mtp_block_rollback_alone(t, s, pos, a)
            g_df_split.rollback_us += get_time_nsec(tr) / 1000l
            verify(rolled, "dasLLAMA metal dflash: a joint round's reject found no parked verify to roll back - engine bug")
        }
        mtp_round_commit(s, pos, kd, a)
        let tc = ref_time_ticks()
        mtp_block_commit(t, s, pos, a + 1l)
        g_df_split.commit_us += get_time_nsec(tc) / 1000l
        acc[g_df_gw.idx[gi]] = a
    }
    if (joint) {
        g_df_joint_rounds++
        g_df_joint_max = max(g_df_joint_max, ng)
    }
    g_df_gw.sessions |> clear()   // borrowed handles
    return joint ? ng : 0l
}

//! The block drafter's joint round over a tick's streams at depth `k`: every warm stream drafts its block from its own anchor,
//! one verify carries each stream's [token, drafts] as a group, then each stream's accept walk, commit and context commit; a
//! stream the round cannot carry takes one plain step. `acc[i]` is stream i's accepted count; returns the streams carried
[hot_path, arch(at="../ARCHITECTURE_GPU_MTP_ASSISTANT.md#assistant-drafter-rounds")]
def private df_rounds(t : Model; var sessions : array<Session?>; toks : array<int64>; k : int64; var acc : array<int64>) : int64 {
    let t0 = ref_time_ticks()
    let joined = df_rounds_run(t, sessions, toks, k, acc)
    g_df_split.round_us += get_time_nsec(t0) / 1000l
    g_df_split.rounds++
    return joined
}

[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-tick-rounds")]
def private df_rounds_run(t : Model; var sessions : array<Session?>; toks : array<int64>; k : int64; var acc : array<int64>) : int64 {
    let c = t.config
    if (!g_df_ws_ok) {
        df_ws_make(t)
    }
    let n = long_length(sessions)
    let form = metal_rows8_on()
    if (n > df_tick_joins(c, form)) {   //! past the streams a drafted tick pays for, the tick is one plain batched step
        acc |> resize(n)   // nolint:PERF026 — grows to the stream count once, the callers pass reused scratch
        for (a in acc) {
            a = 0l
        }
        eval_batch_(t, g_df_ws, sessions, toks)   // nolint:PERF026 — the workspace's rows grow to the stream count once
        return 0l
    }
    let kb = df_tick_depth(n, k, form)
    let together = n > 1l   //! several streams draft in one joint pass, after the gather
    let td = ref_time_ticks()
    let ng = mtp_round_gather(g_df_gw, sessions, toks, kb, acc) $(var s : Session; i, pos, ki : int64) : int64 {
        if (!df_round_cold(t, s, pos, ki)) {
            mtp_block_prepare(s, c)
            if (together) {
                return 0l if (dflash_ctx_reaches(s, pos))   // nolint:PERF026 — a stream's sequence slot is made at its first commit
            } else {
                return 0l if (mtp_block_draft_landed(t, s, toks[i], pos, ki) == ki)
            }
        }
        df_plain_step(t, s, toks[i], pos)
        return -1l
    }
    return 0l if (ng == 0l)
    if (together) {
        let held0 = g_df.held
        df_tick_drafts(t, ng)
        g_df_joint_held += g_df.held - held0
    }
    g_df_split.draft_us += get_time_nsec(td) / 1000l
    return c.recr_mask != 0ul ? df_rounds_seat(t, ng, acc) : df_rounds_rail(t, ng, acc)
}

//! the joint round's verify workspace, made at the first round of an attach
[cold_path]
def private df_ws_make(t : Model) {
    g_df_ws <- create_batch_workspace_(t)   // nolint:PERF030 — fresh: the detach deleted the attach before's
    g_df_ws_ok = true
}

//! the streams a drafted tick carries: off the matrix-unit form (`form`) a verify's rows each cost near a plain step, so a
//! round pays for one stream alone; a hybrid of routed experts on one residual stream joins two, its plain batched step of
//! three rows and up riding the eight-row forms and outrunning its rounds (Qwen3.6-35B-A3B)
def private df_tick_joins(c : Config; form : bool) : int64 {
    let wide = c.recr_mask != 0ul && (c.n_expert == 0l || c.hyper_conn)
    return !form ? 1l : wide ? DF_JOINT_STREAMS_HYBRID : DF_JOINT_STREAMS
}

//! the drafts a stream of a tick of `n` takes at the asked depth `k`: the tick's verify rows within one weight pass, a row
//! tile for every two streams - about four rows a stream, past which a draft lands too seldom for the tile it opens; a pinned
//! depth takes the pass whole
def private df_tick_depth(n, k : int64; form : bool) : int64 {
    let pinned = mtp_depth_pin().pinned
    let pass_rows = form ? METAL_VERIFY_TILED_ROWS : DF_ROW_BUDGET
    let budget = pinned ? pass_rows : min(DF_ROW_BUDGET * ((n + 1l) / 2l), pass_rows)
    return clamp(budget / n - 1l, 1l, min(k, form || pinned ? 7l : METAL_ROWS_DRAFTS))
}

//! the gathered streams' drafts in one joint pass at the shortest ask among them - a stream near its budget asks for fewer,
//! and one depth keeps the tick one pass and one verify - else a stream at a time
def private df_tick_drafts(t : Model; ng : int64) {
    var shortest = g_df_gw.nr[0]
    for (nr in g_df_gw.nr) {
        shortest = min(shortest, nr)
    }
    for (nr in g_df_gw.nr) {
        nr = shortest
    }
    return if (shortest >= 2l && dflash_draft_joint(t, g_df_gw.sessions, g_df_gw.pos, shortest - 1l))   // nolint:PERF026 — a stream's sequence slot is made at its first commit
    for (gi in range64(ng)) {   //! a stream whose pass fails verifies its own token again and accepts none
        var s & = unsafe(*g_df_gw.sessions[gi])
        let kd = g_df_gw.nr[gi] - 1l
        if (mtp_block_draft_landed(t, s, s.mtp_vbatch[0], g_df_gw.pos[gi], kd) != kd) {
            for (r in range64(kd)) {
                s.mtp_vbatch[r + 1l] = s.mtp_vbatch[0]
            }
        }
    }
}

//! the gathered streams' rows as one same-slab batch verify, then each stream's accept, commit and context commit; a verify
//! the rail declines leaves every stream one plain step. Returns the streams the verify carried
def private df_rounds_rail(t : Model; ng : int64; var acc : array<int64>) : int64 {
    let tv = ref_time_ticks()
    finish_pending_step()
    mtp_round_rows(g_df_gw, g_df_gw_toks)
    let vok = verify_batch_groups(t, g_df_ws, g_df_gw.sessions, g_df_gw_toks, g_df_gw.pos, g_df_gw.nr)
    finish_pending_step()
    g_df_split.verify_us += get_time_nsec(tv) / 1000l
    var row = 0l
    for (gi in range64(ng)) {
        var s & = unsafe(*g_df_gw.sessions[gi])
        let pos = g_df_gw.pos[gi]
        if (!vok) {
            df_plain_step(t, s, s.mtp_vbatch[0], pos)
            continue
        }
        let a = mtp_round_accept(t.config, s, pos, g_df_gw.nr[gi] - 1l, row)
        let tc = ref_time_ticks()
        mtp_block_commit(t, s, pos, a + 1l)
        g_df_split.commit_us += get_time_nsec(tc) / 1000l
        acc[g_df_gw.idx[gi]] = a
        row += g_df_gw.nr[gi]
    }
    g_df_gw.sessions |> clear()   // borrowed handles
    return 0l if (!vok)
    g_df_joint_rounds++
    g_df_joint_max = max(g_df_joint_max, ng)
    return ng
}

def private df_drop(uid : uint64) {
    df_next_settle()
    g_df_last.on = false
    if (key_exists(g_df.rings, uid)) {
        df_ring_release(g_df.rings[uid])
        g_df.rings |> erase(uid)
    }
    for (pd in g_df.pends) {
        if (pd.rows > 0l && pd.uid == uid) {
            pd.rows = 0l
        }
    }
}

//! session `uid`'s ring, made at its first commit
def private df_ring(dr : DflashDrafter; uid : uint64) : DflashRing {
    if (!key_exists(g_df.rings, uid)) {
        let cap = dflash_ring_first(dr)
        g_df.rings[uid] = DflashRing(bk = metal_new_buffer(g_dev, df_ring_bytes(dr, cap)), bv = metal_new_buffer(g_dev, df_ring_bytes(dr, cap)), cap = cap)
    }
    return g_df.rings[uid]
}

//! a ring plane's bytes for dense layers of `cap` slots: the engine's, no block rows joined - its slack is what a step's loads
//! may read past the last layer (masked)
def private df_ring_bytes(dr : DflashDrafter; cap : int64) : uint64 {
    static_assert(DF_FLASH_STEP <= DFLASH_RING_SLACK, "a step of the matrix attention's ring loads fits the ring's slack")
    return uint64(dflash_ring_bytes(dr, cap, 0l))
}

//! session `uid`'s ring holds positions under `need`: every staged commit and the held pass landed first, then its dense
//! layers' slots grown into new planes, the rows copied to their new places; false where a staged commit failed
[cold_path]
def private df_ring_grow(dr : DflashDrafter; uid : uint64; need : int64) : bool {
    df_next_settle()
    return false if (!df_flush(dr))
    if (g_df_held != null) {
        metal_wait_until_completed(g_df_held)
    }
    var old = df_ring(dr, uid)
    let cap = dflash_ring_grown(dr, old.cap, need)
    var grown = DflashRing(bk = metal_new_buffer(g_dev, df_ring_bytes(dr, cap)), bv = metal_new_buffer(g_dev, df_ring_bytes(dr, cap)), cap = cap)
    unsafe {
        let sk = reinterpret<uint8?>(metal_buffer_contents(old.bk))
        let sv = reinterpret<uint8?>(metal_buffer_contents(old.bv))
        var dk = reinterpret<uint8?>(metal_buffer_contents(grown.bk))
        var dv = reinterpret<uint8?>(metal_buffer_contents(grown.bv))
        dflash_ring_moves(dr, old.cap, cap) $(from, to, n) {
            memcpy(reinterpret<void?>(dk + to * 2l), reinterpret<void?>(sk + from * 2l), uint64(n * 2l))
            memcpy(reinterpret<void?>(dv + to * 2l), reinterpret<void?>(sv + from * 2l), uint64(n * 2l))
        }
    }
    df_ring_release(old)
    g_df.rings[uid] = grown
    g_df.grows++
    return true
}

//! a norm weight row of the f32 planes as its own buffer (the region cache keys it on the pointer)
def private fw(dr : DflashDrafter; off, n : int64) : MetalBuffer? => upload_region(unsafe(addr<void?>(dr.fblob[off])), uint64(n * 4l))

//! the conv's arguments over the base coefficients at element `boff` of the f32 planes
def private conv_args(dr : DflashDrafter; side : uint; rows, boff : int64; blk : int64 = 0l) : GkDflashConvArgs {
    return GkDflashConvArgs(dim = uint(dr.dim), g = uint(dr.conv_g), side = side, convk = uint(dr.conv_k), rows = uint(rows),
        blk = uint(blk), boff = uint(boff))
}

//! the head norm and rope of `nheads` heads a row, the rows `xs` wide at element `off` of both planes (in place), the norm
//! weights at element `woff` of the f32 planes
def private qkn_args(dr : DflashDrafter; nheads, xs, pos0, off, woff : int64) : GkDflashQknArgs =>
    GkDflashQknArgs(hs = uint(dr.hs), nheads = uint(nheads), xs = uint(xs), ys = uint(xs), pos0 = uint(pos0), xoff = uint(off),
        woff = uint(woff), yoff = uint(off), eps = dr.eps)

//! `rows` rows of x (n wide, a panel of eight rows at least) through plane `w` into y rows `d` apart at `yoff`. Where `wide8`
//! lets a form write whole panels: whole tiles of eight past eight rows on the rows8 form over row tiles, the eight-row forms'
//! row counts (`rows8_rows`) on that form, then the eight-row tensor stamps; else, or where they decline, the row forms
def private df_mm(enc : MetalComputeEncoder?; g : DflashGpu; w : DflashW; bx, by, u_n, u_d : MetalBuffer?; n, d, rows : int64; yoff : uint64 = 0ul;
                  wide8 : bool = true) {
    g_df_sites[int(w.fmt)]++
    let eight = wide8 && rows8_rows(rows)
    if (w.fmt != KqFmt.q8) {
        df_mm_kq(enc, g, w, bx, by, u_n, u_d, n, d, rows, yoff, eight)
        return
    }
    let boff = uint64(w.off)
    if (wide8 && rows > 8l && rows % 8l == 0l) {   //! whole row tiles past eight rows: one dispatch, the plane streamed once
        if (pf_enc_rows8_q8(enc, g.bblob, boff, bx, by, yoff, u_n, u_d, n, d, d, null, null, rows / 8l)) {
            g_df_rows8_sites[int(w.fmt)]++
            return
        }
    }
    if (eight) {
        if (pf_enc_rows8_q8(enc, g.bblob, boff, bx, by, yoff, u_n, u_d, n, d, d)) {
            g_df_rows8_sites[int(w.fmt)]++
            return
        }
        return if (g_env_metal.rows_mm8 && pf_enc_q8_mm8(enc, g.bblob, boff, bx, by, yoff, u_n, u_d, u_d, n, d, d))
        if (pf_enc_rows8_mma_q8(enc, g.bblob, boff, bx, by, yoff, n, d, d, rows)) {
            g_df_rows8_sites[int(w.fmt)]++
            return
        }
        if (pf_enc_rows8_q8p(enc, g.bblob, boff, bx, by, yoff, u_n, u_d, n, d, d)) {
            g_df_rows8_sites[int(w.fmt)]++
            return
        }
    }
    enc_gemv_rows(enc, rows, g.bblob, boff, bx, by, u_n, u_d, u_d, n, d, d, yoff)
}

//! `df_mm` over a K-quant plane, every form reading the plane's own binds: the rows8 form (k4, k6), the format's eight-row tensor
//! stamps, then the f32-x rows route the trunk's K-quant sites take at these row counts
def private df_mm_kq(enc : MetalComputeEncoder?; g : DflashGpu; w : DflashW; bx, by, u_n, u_d : MetalBuffer?; n, d, rows : int64; yoff : uint64;
                     eight : bool) {
    let i = int(w.fmt)
    let at = kq_bind_offs(w.fmt, g.kq_nsb[i], w.off)
    if (rows > 8l && rows % 8l == 0l) {   //! whole row tiles past eight rows: one dispatch, the plane streamed once
        if (pf_enc_rows8_kq_planes(enc, w.fmt, g.kq_q[i], at.qoff, g.kq_s[i], at.soff, at.doff, d, n, d, bx, by, yoff, u_n, u_d, null, null, null, rows / 8l)) {
            g_df_rows8_sites[i]++
            return
        }
    }
    if (eight) {
        if (pf_enc_rows8_kq_planes(enc, w.fmt, g.kq_q[i], at.qoff, g.kq_s[i], at.soff, at.doff, d, n, d, bx, by, yoff, u_n, u_d)) {
            g_df_rows8_sites[int(w.fmt)]++
            return
        }
        return if (g_env_metal.rows_mm8 && pf_enc_kq_mm8_planes(enc, w.fmt, g.kq_q[i], at.qoff, g.kq_s[i], at.soff, at.doff, d, n, d, bx, by, yoff, u_n, u_d, u_d))
        if (pf_enc_rows8_kq_planes_p(enc, w.fmt, g.kq_q[i], at.qoff, g.kq_s[i], at.soff, at.doff, d, n, d, bx, by, yoff, u_n, u_d)) {
            g_df_rows8_sites[int(w.fmt)]++
            return
        }
    }
    enc_kq_rows_f32(enc, w.fmt, g.kq_q[i], at.qoff, g.kq_s[i], at.soff, at.doff, bx, by, yoff, u_n, u_d, d, n, n, d, rows)
}

let private DF_CONCURRENT = true   //! the drafter's command buffers on the concurrent encoder, the range tracker placing the barriers

//! one command buffer; no join on the trunk's step queued ahead: nothing here reads its writes
def private df_run_cb(commit : bool = false; blk : block<(enc : MetalComputeEncoder?) : void>) : bool {
    var err = ""
    var gpu_ms = 0.0lf
    var encode_ms = 0.0lf
    hz_arm(DF_CONCURRENT)
    let ok = with_compute_encoder_timed(g_queue, err, gpu_ms, encode_ms, DF_CONCURRENT) $(enc) {
        invoke(blk, enc)
    }
    hz_arm(false)
    if (commit) {
        g_df.us_commit += int64(gpu_ms * 1000.0lf)
    } else {
        g_df.us_gpu += int64(gpu_ms * 1000.0lf)
    }
    g_df.us_encode += int64(encode_ms * 1000.0lf)
    if (!ok) {
        to_log(LOG_ERROR, "dasLLAMA metal dflash: dispatch failed ({err})\n")
    }
    return ok
}

let private DF_PEND_CAP = 512l   //! the rows one staged commit holds at most; a longer plain stretch flushes

//! the staged commit's `rows` rows of captures at `pos0 ..` (one ring run): c = norm(fc . caps), a layer's K rows normed and roped
//! in place in the ring, its V rows straight into the ring
def private df_encode_commit(enc : MetalComputeEncoder?; dr : DflashDrafter; g : DflashGpu; ring : DflashRing; bcaps : MetalBuffer?; rows, pos0 : int64;
                             kept : int64 = -1l) {
    let d = dr.dim
    let stored = kept < 0l ? rows : kept   //! the pass ahead computes every verified row and stores the ones its round commits
    let kvd = dr.n_kv * dr.hs
    let ncap = long_length(dr.target_layers)
    df_mm(enc, g, dr.fc, bcaps, g.bfc, g.u_fcn, g.u_d, ncap * d, d, rows)
    enc_rms_b(enc, g.bfc, 0ul, fw(dr, dr.hnorm_off, d), g.bcr, g.u_d, g.u_eps, rows)
    for (l in range64(dr.n_layers)) {
        let at = uint64(dflash_ring_off(dr, l, ring.cap) + (pos0 % dflash_ring_slots(dr, l, ring.cap)) * kvd)
        df_mm(enc, g, dr.wk[l], g.bcr, g.bck, g.u_d, g.u_kvd, d, kvd, rows)
        if (dr.biased) {
            df_bias(enc, dr, g, g.bck, 0ul, dr.bk_offs[l], kvd, rows)
        }
        var kka = qkn_args(dr, dr.n_kv, kvd, pos0, 0l, dr.kn_offs[l])
        enc_dflash_qkn(enc, g.bck, g.bfblob, g.binvf, g.bck, kka, dr.n_kv * rows)
        tw_half(enc, g.bck, ring.bk, stored * kvd, 1.0, at, [grid_n = rows * kvd])   //! the grid stays the rows' whatever count the kargs carry
        df_mm(enc, g, dr.wv[l], g.bcr, g.bcv, g.u_d, g.u_kvd, d, kvd, rows)
        if (dr.biased) {
            df_bias(enc, dr, g, g.bcv, 0ul, dr.bv_offs[l], kvd, rows)
        }
        tw_half(enc, g.bcv, ring.bv, stored * kvd, 1.0, at, [grid_n = rows * kvd])
    }
}

//! every staged commit onto `enc`, then nothing is staged
def private df_encode_pending(enc : MetalComputeEncoder?; dr : DflashDrafter) {
    var g & = g_df
    for (pd in g.pends) {
        continue if (pd.rows <= 0l)
        df_encode_commit(enc, dr, g, df_ring(dr, pd.uid), pd.bcaps, pd.rows, pd.pos0)
        g.commits++
        pd.rows = 0l
    }
}

//! a commit is staged
def private df_pending : bool {
    for (pd in g_df.pends) {
        return true if (pd.rows > 0l)
    }
    return false
}

//! the slot `uid`'s commit stages in: its own where it holds one, else a free one, else -1 (every slot is another session's)
def private df_pend_slot(uid : uint64) : int {
    var free = -1
    for (i in range(DF_PEND_SLOTS)) {
        return i if (g_df.pends[i].rows > 0l && g_df.pends[i].uid == uid)
        if (free < 0 && g_df.pends[i].rows == 0l) {
            free = i
        }
    }
    return free
}

//! the staged commit in a command buffer of its own: a commit that cannot join it, or a pass that must see it, comes next
def private df_flush(dr : DflashDrafter) : bool {
    return true if (!df_pending())
    return df_run_cb(true) $(enc) {
        df_encode_pending(enc, dr)
    }
}

let private DF_BULK_ROWS = 64l   //! a staged commit of this many rows is a prompt's, not a round's: it runs ahead of the pass

//! a prompt's staged rows committed in a command buffer of their own ahead of a pass, so the pass carries a round's commit alone
def private df_flush_bulk(dr : DflashDrafter) : bool {
    for (pd in g_df.pends) {
        return df_flush(dr) if (pd.rows >= DF_BULK_ROWS)
    }
    return true
}

//! the commit seam: the captures staged on the device behind the commits before them where the rows continue them in the same
//! session within one ring run, else after those ran; the staged run is encoded at the head of the next pass
[no_env]
def private df_commit(dr : DflashDrafter; uid : uint64; caps : array<float>; rows, pos0 : int64) : bool {
    return false if (!g_df.ready)
    if (g_df_next.committed && !g_df_next.rows_in && g_df_next.uid == uid) {
        g_df_next.rows_in = true
        if (pos0 == g_df_next.pos && rows == df_next_count() + 1l) {   //! the pass behind the verify stored these rows
            g_df.commits++
            return true
        }
        df_next_settle()   //! the ring holds rows this commit does not name: the context starts over past them
        g_df.next_lost++
        return false
    }
    if (dflash_ring_short(dr, df_ring(dr, uid).cap, pos0 + rows)) {
        return false if (!df_ring_grow(dr, uid, pos0 + rows))
    }
    var g & = g_df
    let d = dr.dim
    let w = dr.window
    let ncap = long_length(dr.target_layers)
    var done = 0l
    while (done < rows) {
        let p = pos0 + done
        let run = min(rows - done, w - p % w)
        var si = df_pend_slot(uid)
        //! a run joins its session's staged one where it continues it inside the ring's run, the slot's rows and the cap
        let joins = (si >= 0 && g.pends[si].rows > 0l && g.pends[si].pos0 + g.pends[si].rows == p
            && g.pends[si].pos0 % w + g.pends[si].rows + run <= w
            && g.pends[si].rows + run <= DF_PEND_CAP && g.pends[si].rows + run <= g.pends[si].cap)
        if (si < 0 || (g.pends[si].rows > 0l && !joins)) {
            return false if (!df_flush(dr))
            si = 0
        }
        var pd & = unsafe(g.pends[si])
        if (pd.rows == 0l && pd.cap < run) {
            release_handle(pd.bcaps)
            pd.cap = max(run, 2l * pd.cap)
            pd.bcaps = metal_new_buffer(g_dev, uint64(pd.cap * ncap * d * 4l))
        }
        df_caps_rows(dr, g, pd.rows + run)
        unsafe {
            let dst = reinterpret<float?>(metal_buffer_contents(pd.bcaps)) + pd.rows * ncap * d
            memcpy(reinterpret<void?>(dst), addr<void?>(caps[done * ncap * d]), uint64(run * ncap * d * 4l))
        }
        if (pd.rows == 0l) {
            pd.uid = uid
            pd.pos0 = p
        }
        pd.rows += run
        done += run
    }
    return true
}

//! the bias row at `boff` of the f32 planes onto `rows` rows of `w` in `by` at byte `yoff` (a file with no biases: nothing)
def private df_bias(enc : MetalComputeEncoder?; dr : DflashDrafter; g : DflashGpu; by : MetalBuffer?; yoff : uint64; boff, w, rows : int64) {
    return if (!dr.biased)
    tw_bias(enc, by, g.bfblob, GkBiasActArgs(d = uint(w), nelem = uint(rows * w), boff = uint(boff), xoff = uint(yoff / 4ul), act = BIAS_ACT_NONE))
}

//! one drafter layer over the block's `rows` in `bx`, at `pos ..` against `ring`'s positions in view
def private df_encode_layer(enc : MetalComputeEncoder?; dr : DflashDrafter; g : DflashGpu; ring : DflashRing; l, rows, pos, dlo : int64; var ka : GkDflashAttnArgs) {
    df_layer_head(enc, dr, g, l, rows, 0l)
    df_layer_attn(enc, dr, g, ring, l, rows, 0l, pos, dlo, ka)
    df_layer_tail(enc, dr, g, l, rows, 0l)
}

//! one drafter layer over `nb` streams' blocks of `n` rows each in `bx` (block b's rows b n ..): every weight site over all the
//! rows at once - the row tiles of one weight pass - the head norm and rope, and the attention, a block at a time against its
//! own ring and positions
def private df_encode_layer_blocks(enc : MetalComputeEncoder?; dr : DflashDrafter; g : DflashGpu; uids : array<uint64>; l, n, nb : int64;
                                   pos, dlo : array<int64>; kas : array<GkDflashAttnArgs>) {
    df_layer_head(enc, dr, g, l, n * nb, n)
    for (b in range64(nb)) {
        var ka = kas[b]
        df_layer_attn(enc, dr, g, df_ring(dr, uids[b]), l, n, b, pos[b], dlo[b], ka)
    }
    df_layer_tail(enc, dr, g, l, n * nb, n)
}

//! a layer's attention inputs over `rows` rows of `bx` (conv blocks of `blk` rows, 0 = one block): the norm and the q, k and
//! v projections
def private df_layer_head(enc : MetalComputeEncoder?; dr : DflashDrafter; g : DflashGpu; l, rows, blk : int64) {
    let d = dr.dim
    let qd = dr.n_heads * dr.hs
    let kvd = dr.n_kv * dr.hs
    let bhc = dr.v2 ? g.bhc : g.bhn   //! a DFlash file's sites read the normed rows and add their outputs as they are
    enc_rms_b(enc, g.bx, 0ul, fw(dr, dr.attn_norm_offs[l], d), g.bhn, g.u_d, g.u_eps, rows)
    if (dr.v2) {
        var cin = conv_args(dr, 0u, rows, dr.aconv_base_offs[l], blk)
        df_mm(enc, g, dr.aconv_proj[l], g.bhn, g.bdyn, g.u_d, g.u_projw, d, 2l * dr.conv_k * (d / dr.conv_g), rows)
        enc_dflash_conv(enc, g.bhn, g.bhc, g.bdyn, g.bfblob, cin, rows * d)
    }
    df_mm(enc, g, dr.wq[l], bhc, g.bq, g.u_d, g.u_qd, d, qd, rows)
    df_mm(enc, g, dr.wk[l], bhc, g.bk, g.u_d, g.u_kvd, d, kvd, rows)
    df_mm(enc, g, dr.wv[l], bhc, g.bv, g.u_d, g.u_kvd, d, kvd, rows)
    if (dr.biased) {
        df_bias(enc, dr, g, g.bq, 0ul, dr.bq_offs[l], qd, rows)
        df_bias(enc, dr, g, g.bk, 0ul, dr.bk_offs[l], kvd, rows)
        df_bias(enc, dr, g, g.bv, 0ul, dr.bv_offs[l], kvd, rows)
    }
}

//! block `b`'s `n` rows at `pos ..` through the head norm and rope, then its attention against `ring`'s positions in view
[arch(at="../ARCHITECTURE_GPU_SHARED_DRAFTER.md#dflash-metal-matrix")]
def private df_layer_attn(enc : MetalComputeEncoder?; dr : DflashDrafter; g : DflashGpu; ring : DflashRing; l, n, b, pos, dlo : int64; var ka : GkDflashAttnArgs) {
    let qd = dr.n_heads * dr.hs
    let kvd = dr.n_kv * dr.hs
    var qka = qkn_args(dr, dr.n_heads, qd, pos, b * n * qd, dr.qn_offs[l])
    var kka = qkn_args(dr, dr.n_kv, kvd, pos, b * n * kvd, dr.kn_offs[l])
    enc_dflash_qkn(enc, g.bq, g.bfblob, g.binvf, g.bq, qka, dr.n_heads * n)
    enc_dflash_qkn(enc, g.bk, g.bfblob, g.binvf, g.bk, kka, dr.n_kv * n)
    let span = dflash_layer_span(dr, l, int64(ka.lo), int64(ka.nctx), dlo)
    ka.lo = uint(span.lo)
    ka.nctx = uint(span.nctx)
    ka.w = uint(dflash_ring_slots(dr, l, ring.cap))
    ka.koff = uint(dflash_ring_off(dr, l, ring.cap))
    ka.voff = ka.koff
    if (df_flash_on(dr)) {
        let pieces = df_flash_pieces(span.lo, span.nctx)
        var fa = DfFlashArgs(rows = ka.rows, pos0 = ka.pos0, lo = ka.lo, nctx = ka.nctx, w = ka.w, nheads = ka.nheads, grp = ka.grp,
            scale = ka.scale, rbase = ka.rbase, koff = ka.koff, voff = ka.voff, pieces = uint(pieces), causal = ka.causal)
        if (pieces == 1l) {   // one piece: the kernel joins its own rows
            fa.direct = 1u
            enc_dflash_flash(enc, g.bq, g.bk, g.bv, ring.bk, ring.bv, g.batt, fa, 1l, df_flash_groups(n, dr.n_heads, dr.n_kv))
            return
        }
        enc_dflash_flash(enc, g.bq, g.bk, g.bv, ring.bk, ring.bv, g.btp, fa, pieces, df_flash_groups(n, dr.n_heads, dr.n_kv))
        var km = ka   // the merge reads the pieces as its key tiles
        km.nctx = uint(pieces * int64(GK_DFLASH_ATTN_TILE) - n)
        enc_dflash_attn_merge(enc, g.btp, g.batt, km, dr.n_heads * n)
        return
    }
    let tiles = gk_dflash_attn_tiles(int64(ka.nctx) + n)
    enc_dflash_attn_tile(enc, g.bq, g.bk, g.bv, ring.bk, ring.bv, g.btp, ka, gk_dflash_attn_tile_wgs(n, dr.n_heads, dr.n_heads / dr.n_kv, tiles))
    enc_dflash_attn_merge(enc, g.btp, g.batt, ka, dr.n_heads * n)
}

//! a layer past its attention over `rows` rows (conv blocks of `blk` rows, 0 = one block): the output projection and its
//! residual, the FFN and its residual - the fused q8 ladder off the eight-row forms, to twelve rows
def private df_layer_tail(enc : MetalComputeEncoder?; dr : DflashDrafter; g : DflashGpu; l, rows, blk : int64) {
    let d = dr.dim
    let v2 = dr.v2
    let qd = dr.n_heads * dr.hs
    let total = rows * d
    let u_tot = g.u_tot[rows]
    var aout = v2 ? conv_args(dr, 1u, rows, dr.aconv_base_offs[l], blk) : GkDflashConvArgs()   //! the attention sublayer's output conv
    var cin = v2 ? conv_args(dr, 0u, rows, dr.fconv_base_offs[l], blk) : GkDflashConvArgs()    //! the FFN sublayer's input conv
    var cout = v2 ? conv_args(dr, 1u, rows, dr.fconv_base_offs[l], blk) : GkDflashConvArgs()   //! ... and its output conv
    let bhc = v2 ? g.bhc : g.bhn
    let boc = v2 ? g.boc : g.bo
    df_mm(enc, g, dr.wo[l], g.batt, g.bo, g.u_qd, g.u_d, qd, d, rows)
    if (dr.biased) {
        df_bias(enc, dr, g, g.bo, 0ul, dr.bo_offs[l], d, rows)
    }
    if (v2) {
        enc_dflash_conv(enc, g.bo, g.boc, g.bdyn, g.bfblob, aout, total)
    }
    enc_add(enc, g.bx, 0ul, boc, 0ul, u_tot, total)
    enc_rms_b(enc, g.bx, 0ul, fw(dr, dr.ffn_norm_offs[l], d), g.bhn, g.u_d, g.u_eps, rows)
    if (v2) {
        df_mm(enc, g, dr.fconv_proj[l], g.bhn, g.bdyn, g.u_d, g.u_projw, d, 2l * dr.conv_k * (d / dr.conv_g), rows)
        enc_dflash_conv(enc, g.bhn, g.bhc, g.bdyn, g.bfblob, cin, total)
    }
    if (blk == 0l && (!rows8_rows(rows) || !metal_rows8_on()) && rows <= 12l && dr.w1[l].fmt == KqFmt.q8 && dr.w3[l].fmt == KqFmt.q8) {
        enc_gemv_w13sw_rows(enc, rows, g.bblob, uint64(dr.w1[l].off), uint64(dr.w3[l].off), bhc, g.bg, g.u_d, g.u_hidden, g.u_act, d, dr.hidden)
    } else {
        df_mm(enc, g, dr.w1[l], bhc, g.bg, g.u_d, g.u_hidden, d, dr.hidden, rows)
        df_mm(enc, g, dr.w3[l], bhc, g.bu, g.u_d, g.u_hidden, d, dr.hidden, rows)
        enc_swiglu(enc, g.bg, 0ul, g.bu, 0ul, g.u_toth[rows], rows * dr.hidden)
    }
    df_mm(enc, g, dr.w2[l], g.bg, g.bo, g.u_hidden, g.u_d, dr.hidden, d, rows)
    if (v2) {
        enc_dflash_conv(enc, g.bo, g.boc, g.bdyn, g.bfblob, cout, total)
    }
    enc_add(enc, g.bx, 0ul, boc, 0ul, u_tot, total)
}

//! the block's token rows poked into `btok` (the anchor, then the masks) and the block attention's arguments
def private df_pass_args(dr : DflashDrafter; g : DflashGpu; tok, pos, rows, lo, nctx : int64; tbase : int64 = 0l) : GkDflashAttnArgs {
    unsafe {
        var tp = reinterpret<uint?>(metal_buffer_contents(g.btok))
        tp[tbase] = uint(tok)
        for (r in range64(1l, rows)) {
            tp[tbase + r] = uint(dr.mask_id)
        }
    }
    return df_attn_args(dr, pos, rows, lo, nctx)
}

//! the block attention's arguments of a pass of `rows` rows at `pos` over `nctx` ring positions from `lo`
def private df_attn_args(dr : DflashDrafter; pos, rows, lo, nctx : int64) : GkDflashAttnArgs
    => GkDflashAttnArgs(rows = uint(rows), pos0 = uint(pos), lo = uint(lo), nctx = uint(nctx), w = uint(dr.window), hs = uint(dr.hs),
        nheads = uint(dr.n_heads), grp = uint(dr.n_heads / dr.n_kv), scale = dr.attn_scale, causal = dr.causal ? 1u : 0u)

//! the pass onto `enc`: the staged commit, the block's token rows off the trunk's table, the layers, the first `nd` draft rows
//! normed, the trunk's classifier (under the draft cut where `cut`) and the selector's projection over them
def private df_encode_pass(enc : MetalComputeEncoder?; t : Model; dr : DflashDrafter; ring : DflashRing; pos, rows, nd, dlo : int64; var ka : GkDflashAttnArgs;
                           cut : bool) {
    let g & = g_df
    let d = dr.dim
    df_encode_pending(enc, dr)
    enc_embed_dev(enc, t, g.btok, 0ul, g.bx, 0ul, rows, g.u_d, g.u_escale)
    for (l in range64(dr.n_layers)) {
        df_encode_layer(enc, dr, g, ring, l, rows, pos, dlo, ka)
    }
    df_encode_draft_rows(enc, t, dr, g.bx, uint64(d * 4l), nd, cut)
}

//! `nr` draft rows at `xoff` of `bx` normed, the trunk's classifier over them (row tiles past eight) and the selector's
//! projection where the file carries one
def private df_encode_draft_rows(enc : MetalComputeEncoder?; t : Model; dr : DflashDrafter; bx : MetalBuffer?; xoff : uint64; nr : int64; cut : bool) {
    let g & = g_df
    enc_rms_b(enc, bx, xoff, fw(dr, dr.norm_off, dr.dim), g.bhn, g.u_d, g.u_eps, nr)
    //! a device-selected pass scores the draft cut's rows, its logits rows `g.cls` wide; a pass landed for the host the vocabulary
    let rows = cut && g.cls < g.vocab ? g.cls : 0l
    let u_rows = rows > 0l ? g.u_cls : g.u_vocab
    if (nr > 8l) {
        metal_rows_tiled_scope() {
            enc_block_cls_rows(enc, t, g.bhn, g.blog, g.u_d, u_rows, nr, rows)
        }
    } else {
        enc_block_cls_rows(enc, t, g.bhn, g.blog, g.u_d, u_rows, nr, rows)
    }
    if (dr.v2) {
        df_mm(enc, g, dr.sel_h, g.bhn, g.bhsel, g.u_d, g.u_rank, dr.dim, dr.rank, nr)
    }
}

//! the device selector after the pass on `enc` over `ns` streams' `nd` draft rows each (blocks of `rows` token rows): each
//! draft row's top-k over its logits - a list a slice, the slices' lists merged - then a stream's walk into `bids`, greedy, or
//! at `temp` above 0 drawn off the LCG state in `brng` with each position's q into `bsq`
def private df_encode_select(enc : MetalComputeEncoder?; g : DflashGpu; nd : int64; temp : float; ns : int64 = 1l; rows : int64 = 0l) {
    if (g.plain) {
        enc_argmax_two_pass(enc, g.blog, g.bcid, g.u_cls, ns * nd)
        return
    }
    df_encode_topk(enc, g, ns * nd)
    for (b in range64(ns)) {
        df_encode_walk(enc, g, nd, temp, uint(b * rows), uint(b * nd))
    }
}

//! the depth rule serves: its pair built and the live rows' word made
def private df_depth_on : bool => g_df_pso_walk_conf != null && g_df_pso_depth != null && g_df.blive != null

//! a held pass's select over one stream: the walk - under a greedy round's cut the stamp landing each pick's confidence past the
//! ids - then the kept depth into `blive`, the verify's live rows (every draft's where no cut stands or the walk is sampled)
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-device-depth")]
def private df_encode_select_held(enc : MetalComputeEncoder?; g : DflashGpu; nd : int64; temp : float) {
    let cut = temp > 0.0 || g.plain || !df_depth_on() ? 0.0 : g_df_cut
    if (cut <= 0.0) {
        df_encode_select(enc, g, nd, temp)
    } else {
        df_encode_topk(enc, g, nd)
        var wka = g.sel_args
        wka.nd = uint(nd)
        wka.temp = temp
        wka.tbase = 0u
        wka.rbase = 0u
        wka.cbase = uint(nd + 1l)
        let ps = g.sel_ps != null ? g.sel_ps : g.sel_pq
        let ns = g.sel_ns != null ? g.sel_ns : g.sel_nq
        if (df_walk_splits(g)) {
            df_encode_walk_split(enc, g, wka, true)
        } else {
            enc_dflash_walk_conf(enc, g.btok, g.bhsel, g.bcid, g.bcval, g.sel_pq, g.sel_pq, ps, ps, g.sel_nq, g.sel_nq, ns, ns, g.bids, wka)
        }
    }
    if (g.blive != null && g_df_pso_depth != null) {
        enc_dflash_depth(enc, g.bids, g.blive, DflashDepthArgs(nd = uint(nd), cbase = uint(nd + 1l), cut = cut))
    }
}

//! each of `rows` draft rows' top-k over its logits: a list a slice, the slices' lists merged
def private df_encode_topk(enc : MetalComputeEncoder?; g : DflashGpu; rows : int64) {
    var ka = gk_dflash_topk_args(g.cls, int64(g.sel_args.k))
    enc_dflash_topk_slices(enc, g.blog, g.blog, g.bpid, g.bpval, ka.slices, g.sel_nsl * rows)
    enc_dflash_topk_merge(enc, g.bpval, g.bpid, g.bcid, g.bcval, ka.merge, rows)
}

//! the walk over `nd` positions from the anchor at `tbase` of `btok`, the rows from `rbase`, into its stream's slots of `bids`
def private df_encode_walk(enc : MetalComputeEncoder?; g : DflashGpu; nd : int64; temp : float; tbase, rbase : uint) {
    var wka = g.sel_args
    wka.nd = uint(nd)
    wka.temp = temp
    wka.tbase = tbase
    wka.rbase = rbase
    let ps = g.sel_ps != null ? g.sel_ps : g.sel_pq
    let ns = g.sel_ns != null ? g.sel_ns : g.sel_nq
    if (temp > 0.0) {
        enc_dflash_walk_soft(enc, g.btok, g.bhsel, g.bcid, g.bcval, g.sel_pq, g.sel_pq, ps, ps, g.sel_nq, g.sel_nq, ns, ns, g.bids, g.bsq, g.brng, wka)
    } elif (df_walk_splits(g)) {
        df_encode_walk_split(enc, g, wka, false)
    } else {
        enc_dflash_walk(enc, g.btok, g.bhsel, g.bcid, g.bcval, g.sel_pq, g.sel_pq, ps, ps, g.sel_nq, g.sel_nq, ns, ns, g.bids, wka)
    }
}

//! the greedy walk takes its split form: the lever, the pair built, its landing made
def private df_walk_splits(g : DflashGpu) : bool => g_df_walk_split && g_df_pso_walk_split != null && g_df_pso_chase != null && g.bbst != null && g.bcnf != null

//! the greedy walk of `wka` as its split form: every (position, predecessor slot)'s best slot and confidence side by side, then
//! the walk over them into `bids`, the confidences past the picks under `conf`
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#walk-split")]
def private df_encode_walk_split(enc : MetalComputeEncoder?; g : DflashGpu; var wka : GkDflashWalkArgs; conf : bool) {
    g_df_walk_split_encodes++
    let ps = g.sel_ps != null ? g.sel_ps : g.sel_pq
    let ns = g.sel_ns != null ? g.sel_ns : g.sel_nq
    enc_dflash_walk_split(enc, g.btok, g.bhsel, g.bcid, g.bcval, g.sel_pq, g.sel_pq, ps, ps, g.sel_nq, g.sel_nq, ns, ns, g.bbst, g.bcnf, wka,
        int64(wka.k), int64(wka.nd))
    var ca = DflashChaseArgs(nd = wka.nd, k = wka.k, tbase = wka.tbase, rbase = wka.rbase, cbase = wka.cbase, conf = conf ? 1u : 0u)
    enc_dflash_chase(enc, g.btok, g.bcid, g.bbst, g.bcnf, g.bids, ca)
}

var private g_df_walk_split_encodes = 0l

//! the split walk's encodes since the process began, a pass-ahead round's dry encodes among them
def public metal_dflash_walk_split_encodes : int64 => g_df_walk_split_encodes

//! the greedy walk's split form (default), or the one threadgroup stepping the positions in series (the A/B rail)
def public set_metal_dflash_walk_split(on : bool) {
    g_df_walk_split = on
}

def public get_metal_dflash_walk_split : bool => g_df_walk_split

//! a sampled walk's landing: every position's candidates into cids[r * topk ..] (an empty slot as -1), their q into
//! qs[r * topk ..], and the LCG state the walk stepped back into `rng`
def private df_land_soft(g : DflashGpu; nd : int64; var rng : int4&; var cids : array<int64>; var qs : array<float>) {
    let k = int64(g.sel_args.k)
    cids |> reserve_resize(nd * k)
    qs |> reserve_resize(nd * k)
    unsafe {
        let cp = reinterpret<uint const?>(metal_buffer_contents(g.bcid))
        for (i in range64(nd * k)) {
            cids[i] = cp[i] == DFLASH_SEL_NONE ? -1l : int64(cp[i])
        }
        memcpy(addr<void?>(qs[0]), metal_buffer_contents(g.bsq), uint64(nd * k * 4l))
        rng.x = *reinterpret<int const?>(metal_buffer_contents(g.brng))
    }
}

//! stream `b`'s `nd` picks into out[at .. at + nd) (a slot no id filled as -1)
def private df_land_ids(g : DflashGpu; var out : array<int64>; nd : int64; at : int64 = 1l; b : int64 = 0l) {
    unsafe {
        let ip = reinterpret<uint const?>(metal_buffer_contents(g.plain ? g.bcid : g.bids))
        let first = g.plain ? b * nd : b * (nd + 1l) + 1l   //! a walk's picks stand past its anchor; a DFlash file's rows' best ids from the first
        for (r in range64(nd)) {
            let id = ip[r + first]
            out[at + r] = id == DFLASH_SEL_NONE ? -1l : int64(id)
        }
    }
}

//! the pass in a command buffer committed with no wait: the verify committed after it reads its picks, ordered by the queue and
//! the tracked `bids` (a hazard tracker starts fresh a command buffer and orders nothing across two)
def private df_submit_cb(blk : block<(enc : MetalComputeEncoder?) : void>) : MetalCommandBuffer? {
    var cb = metal_new_command_buffer(g_queue)
    var enc = DF_CONCURRENT ? metal_new_compute_encoder_concurrent(cb) : metal_new_compute_encoder(cb)
    let ts = ref_time_ticks()
    hz_arm(DF_CONCURRENT)
    invoke(blk, enc)
    hz_arm(false)
    metal_end_encoding(enc)
    g_df.us_encode += get_time_nsec(ts) / 1000l
    metal_release(enc)
    metal_commit(cb)
    return cb
}

//! the select seam: the pass and the device selector in one command buffer, held unwaited as the verify's rows where `may_hold`
//! and the verify takes its rows off the device, else waited, the picks into drafts[1 ..]; at `temp` above 0 the selector draws
//! off `rng`, the candidates and q into `cids` / `qs` (by the land where held); `may_hold_ahead` holds a sampled round's pass too
[no_env, arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-sampled-drafts")]
def private df_select(t : Model; dr : DflashDrafter; uid : uint64; tok, pos, rows, nd, lo, nctx, dlo : int64; may_hold, may_hold_ahead : bool; temp : float;
                      var rng : int4&; var drafts : array<int64>; var cids : array<int64>; var qs : array<float>) : DflashSelect {
    let soft = temp > 0.0
    let greedy_hold = may_hold && !soft && !g_df.plain   //! a held pass's picks are the walk's rows in `bids`
    let takes = metal_verify_takes_device_rows(t)
    let last = DflashLast(on = greedy_hold && takes, dr = unsafe(addr(dr)), uid = uid, pos = pos, rows = rows, nd = nd, lo = lo, nctx = nctx, dlo = dlo)
    g_df_last.on = false
    g_df_cands_kept = false
    if (g_df_next.cb != null && df_next_adopt(dr, last, tok, df_selects(false))) {
        g_df_last = last
        return DflashSelect.held
    }
    return DflashSelect.failed if (!df_selects(soft) || g_df_held != null || rows > dr.nblock || nd < 1l || nd >= rows || nctx + rows > int64(GK_DFLASH_ATTN_KEYS)
        || !df_flush_bulk(dr))
    var g & = g_df
    let ring = df_ring(dr, uid)
    var ka = df_pass_args(dr, g, tok, pos, rows, lo, nctx)
    if (soft) {
        *unsafe(reinterpret<int?>(metal_buffer_contents(g.brng))) = rng.x
    }
    let late = !takes && g_df_ahead >= 2 && metal_verify_takes_device_rows_late(t)
    if ((greedy_hold || (g_df_ahead >= 1 && may_hold_ahead)) && (takes || late)) {
        let ts = ref_time_ticks()
        g_df_held = df_submit_cb() $(enc) {
            df_encode_pass(enc, t, dr, ring, pos, rows, nd, dlo, ka, true)
            df_encode_select_held(enc, g, nd, temp)
        }
        g.passes++
        g.selected++
        g.held++
        if (!greedy_hold || late) {
            g.ahead++
        }
        if (soft) {
            g.soft++
        }
        g_df_held_soft = soft
        metal_verify_rows_on_device(g.bids, df_accepts(), late, g.blive)
        g_df_held_submit_us = get_time_nsec(ts) / 1000l
        g_df_last = last
        return DflashSelect.held
    }
    let ok = df_run_cb() $(enc) {
        df_encode_pass(enc, t, dr, ring, pos, rows, nd, dlo, ka, true)
        df_encode_select(enc, g, nd, temp)
    }
    return DflashSelect.failed if (!ok)
    g.passes++
    g.selected++
    df_land_ids(g, drafts, nd)
    if (soft) {
        g.soft++
        df_land_soft(g, nd, rng, cids, qs)
    }
    return DflashSelect.landed
}

//! The joint select: every stream's pass in one command buffer - its block through the layers, its first `nd` draft rows
//! gathered a stream after a stream - then one norm, one classifier pass and one select over all of them, waited once; stream
//! b's picks into picks[b * nd ..]. False where the selector, the shapes or the buffer declines (a stream drafts at a time)
[no_env]
def private df_select_joint(t : Model; dr : DflashDrafter; uids : array<uint64>; toks, pos, lo, nctx, dlo : array<int64>; rows, nd : int64;
                            var picks : array<int64>) : bool {
    let ns = long_length(uids)
    df_next_settle()
    g_df_last.on = false
    g_df_cands_kept = false
    return false if (!df_selects(false) || g_df_held != null || ns < 1l || ns > DF_JOINT_PASS_STREAMS || rows != dr.nblock || nd < 1l || nd >= rows
        || ns * nd > DF_JOINT_ROWS || g_df.bdx == null)
    for (b in range64(ns)) {
        return false if (nctx[b] + rows > int64(GK_DFLASH_ATTN_KEYS))
    }
    return false if (!df_flush_bulk(dr))
    var g & = g_df
    let d = dr.dim
    let r_all = ns * nd
    let ok = df_run_cb() $(enc) {
        df_encode_pending(enc, dr)
        if (ns > 1l && ns * rows <= DF_PASS_ROWS && (ns * rows) % 8l == 0l) {   //! every stream's block through the layers together
            g_df_kas |> resize(ns)
            for (b in range64(ns)) {
                g_df_kas[b] = df_pass_args(dr, g, toks[b], pos[b], rows, lo[b], nctx[b], b * rows)
                g_df_kas[b].rbase = uint(b * rows)
            }
            enc_embed_dev(enc, t, g.btok, 0ul, g.bx, 0ul, ns * rows, g.u_d, g.u_escale)
            for (l in range64(dr.n_layers)) {
                df_encode_layer_blocks(enc, dr, g, uids, l, rows, ns, pos, dlo, g_df_kas)
            }
            for (b in range64(ns)) {
                enc_copy_row(enc, g.bx, uint64((b * rows + 1l) * d * 4l), g.bdx, uint64(b * nd * d * 4l), g.u_tot[nd], nd * d)
            }
        } else {
            for (b in range64(ns)) {
                let ring = df_ring(dr, uids[b])
                var ka = df_pass_args(dr, g, toks[b], pos[b], rows, lo[b], nctx[b], b * rows)
                enc_embed_dev(enc, t, g.btok, uint64(b * rows * 4l), g.bx, 0ul, rows, g.u_d, g.u_escale)
                for (l in range64(dr.n_layers)) {
                    df_encode_layer(enc, dr, g, ring, l, rows, pos[b], dlo[b], ka)
                }
                enc_copy_row(enc, g.bx, uint64(d * 4l), g.bdx, uint64(b * nd * d * 4l), g.u_tot[nd], nd * d)
            }
        }
        df_encode_draft_rows(enc, t, dr, g.bdx, 0ul, r_all, true)
        df_encode_select(enc, g, nd, 0.0, ns, rows)
    }
    return false if (!ok)
    g.passes += ns
    g.selected += ns
    picks |> resize(r_all)
    for (b in range64(ns)) {
        df_land_ids(g, picks, nd, b * nd, b)
    }
    return true
}

var private @scratch g_df_kas : array<GkDflashAttnArgs>   //! a joint pass's blocks' attention arguments

//! the pass built or committed ahead waited and dropped: nothing in flight reads the drafter's buffers, and no round takes it
def private df_next_settle() {
    return if (g_df_next.cb == null)
    if (g_df_next.committed) {
        metal_wait_until_completed(g_df_next.cb)
    }
    metal_release(g_df_next.cb)
    g_df_next = DflashNext()
}

//! the count the verify behind which the pass was committed landed: the drafts its round accepts
def private df_next_count() : int64 => int64(df_next_word(0))

//! word `i` of that landing: the count, then the next anchor
def private df_next_word(i : int) : uint {
    unsafe {
        return reinterpret<uint const?>(metal_buffer_contents(g_df.bnx_words))[i]
    }
}

//! count `c`'s kargs block on the host
def private df_next_block(c : int64) : void? {
    unsafe {
        return reinterpret<void?>(reinterpret<uint8?>(metal_buffer_contents(g_df.bnx_cand)) + c * int64(DF_NEXT_BLOCK))
    }
}

//! The next round's pass onto `enc` as it stands where the verified round of `nr` rows at `pos` accepts `c` drafts: the commit of
//! that round's rows 0 .. c off the verify's captures - every row computed, c + 1 stored - then the block's pass at `pos + c + 1`
//! with its select, the anchor read off the device
def private df_encode_next(enc : MetalComputeEncoder?; t : Model; dr : DflashDrafter; ring : DflashRing; la : DflashLast; nr, c : int64) {
    var g & = g_df
    let p1 = la.pos + c + 1l
    let span = dflash_span(la.dlo, p1, p1, la.rows, dr.window)
    var ka = df_attn_args(dr, p1, la.rows, span.lo, span.nctx)
    df_encode_commit(enc, dr, g, ring, g.bnx_caps, nr, la.pos, c + 1l)
    df_encode_pass(enc, t, dr, ring, p1, la.rows, la.nd, la.dlo, ka, true)
    df_encode_select_held(enc, g, la.nd, 0.0)
}

//! The verify of `n` rows at `pos` is about to be encoded behind the held greedy pass: the next round's pass built into a command
//! buffer of its own, its kargs bound from the block the verify's tail fills, a kargs block recorded a count the round can
//! land. False = no pass this round
[no_env, arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#pass-ahead")]
def private df_next_prepare(t : Model; var s : Session; pos, n : int64) : bool {
    df_next_settle()
    var g & = g_df
    let la = g_df_last
    return false if (!g_df_pass_ahead || !la.on || la.dr == null || g_df_held == null || g_df_held_soft || g.bnx_cand == null || la.uid != s.uid
        || la.pos != pos || la.nd + 1l != n || la.lo + la.nctx != pos || df_pending() || !metal_verify_takes_device_rows(t))
    let dr & = unsafe(*la.dr)
    let w = dr.window
    let ring = df_ring(dr, la.uid)
    let nstop = s.spec_stops != null ? long_length(*s.spec_stops) : 0l
    return false if (pos % w + n > w || dflash_ring_short(dr, ring.cap, pos + n) || nstop > DF_NEXT_STOPS)
    for (c in range64(n)) {
        let p1 = pos + c + 1l
        return false if (dflash_span(la.dlo, p1, p1, la.rows, w).nctx + la.rows > int64(GK_DFLASH_ATTN_KEYS))
    }
    df_caps_rows(dr, g, n)
    unsafe {
        var sp = reinterpret<uint?>(metal_buffer_contents(g.bnx_stops))
        for (i in range64(nstop)) {
            sp[i] = uint((*s.spec_stops)[i])
        }
    }
    let ts = ref_time_ticks()
    let full = n - 1l
    var cb = metal_new_command_buffer(g_queue)
    var enc = DF_CONCURRENT ? metal_new_compute_encoder_concurrent(cb) : metal_new_compute_encoder(cb)
    let turn = pf_split_k_turn()   //! a dry encode takes the split-K scratch planes in the real encode's order
    hz_arm(DF_CONCURRENT)
    kargs_block_begin(g.bnx_args, df_next_block(full), DF_NEXT_BLOCK, false)
    df_encode_next(enc, t, dr, ring, la, n, full)
    let real = kargs_block_end()
    hz_arm(false)
    metal_end_encoding(enc)
    metal_release(enc)
    let turn_after = pf_split_k_turn()
    var same = real.fits
    for (c in range64(full)) {
        break if (!same)
        pf_split_k_turn_set(turn)
        hz_arm(DF_CONCURRENT)
        kargs_block_begin(null, df_next_block(c), DF_NEXT_BLOCK, true)
        df_encode_next(null, t, dr, ring, la, n, c)
        let dry = kargs_block_end()
        hz_arm(false)
        same = dry.sum == real.sum && dry.bytes == real.bytes
    }
    pf_split_k_turn_set(turn_after)
    g.us_encode += get_time_nsec(ts) / 1000l
    if (!same) {
        metal_release(cb)
        g.next_declined++
        return false
    }
    g_df_next = DflashNext(cb = cb, uid = la.uid, pos = pos, nr = n, rows = la.rows, nd = la.nd, dlo = la.dlo, cut = g_df_cut,
        blk = int64((real.bytes / 4ul + 255ul) / 256ul * 256ul), nstop = nstop)
    return true
}

//! the verify's tail: its capture image as the commit's rows, then the round's count with the block and the anchor it selects
[hot_path]
def private df_next_tail(enc : MetalComputeEncoder?; picks, ids, bcap : MetalBuffer?; nr : int64) {
    var g & = g_df
    let nx = g_df_next
    let dr & = unsafe(*g_df_last.dr)
    let ncap = long_length(dr.target_layers)
    var ca = DflashCapArgs(rows = uint(nr), slots = uint(ncap), dim = uint(dr.dim), nr = uint(nr))
    enc_dflash_cap_rows(enc, bcap, g.bnx_caps, ca, nr * ncap * dr.dim)
    var na = DflashNextArgs(nr = uint(nr), blk = uint(nx.blk), stride = uint(DF_NEXT_BLOCK / 4ul), nstop = uint(nx.nstop))
    enc_dflash_next(enc, picks, ids, g.blive, g.bnx_stops, g.bnx_cand, g.bnx_args, g.btok, g.bnx_words, na, nx.blk)
}

//! the landed pass's first `n` candidate ids and logits off the device, ahead of the pass that writes them next
def private df_cands_keep(n : int64) {
    g_df_kept_cid |> overwrite_resize(n)    // nolint:PERF026,LINT019 - the scratch grows to the block's lists once
    g_df_kept_cval |> overwrite_resize(n)   // nolint:PERF026,LINT019 - the same
    unsafe {
        memcpy(addr<void?>(g_df_kept_cid[0]), metal_buffer_contents(g_df.bcid), uint64(n * 4l))
        memcpy(addr<void?>(g_df_kept_cval[0]), metal_buffer_contents(g_df.bcval), uint64(n * 4l))
    }
    g_df_cands_kept = true
}

//! the verify is committed: the held pass is waited and its picks taken off the device - the pass behind the verify writes the
//! same lists - then that pass is committed, so the device runs it as the verify ends
[no_env]
def private df_next_committed() {
    return if (g_df_next.cb == null)
    g_df_early_ids |> reserve_resize(g_df_next.nd + 1l)   // nolint:PERF026,LINT019 - the scratch grows to the block's drafts once
    g_df_early_ms = df_held_land(g_df_early_ids, g_df_next.nd)
    g_df_early = true
    if (g_df_early_ms < 0.0lf) {
        df_next_settle()
        return
    }
    df_cands_keep(g_df_next.rows * int64(g_df.sel_args.k))
    metal_commit(g_df_next.cb)
    g_df_next.committed = true
}

//! The round asking `ask` from the anchor `tok` takes the pass committed behind the last verify as its held pass where that
//! pass is the one the ask would encode: the count the verify landed puts it at the ask's position off the ask's anchor, over
//! the ask's rows, drafts, span and cut, and its commit was the round's. Else the pass is waited and dropped, false
[no_env]
def private df_next_adopt(dr : DflashDrafter; ask : DflashLast; tok : int64; selects : bool) : bool {
    var g & = g_df
    let nx = g_df_next
    var fits = (ask.on && selects && nx.committed && nx.rows_in && g_df_held == null && nx.uid == ask.uid && nx.rows == ask.rows && nx.nd == ask.nd
        && nx.dlo == ask.dlo && nx.cut == g_df_cut)
    if (fits) {
        let span = dflash_span(ask.dlo, ask.pos, ask.pos, ask.rows, dr.window)
        fits = ask.pos == nx.pos + df_next_count() + 1l && tok == int64(df_next_word(1)) && span.lo == ask.lo && span.nctx == ask.nctx
    }
    if (!fits) {
        g.next_lost++
        df_next_settle()
        return false
    }
    g_df_held = g_df_next.cb
    g_df_next = DflashNext()
    g_df_held_soft = false
    g_df_held_submit_us = 0l
    g.passes++
    g.selected++
    g.held++
    g.nexts++
    metal_verify_rows_on_device(g.bids, df_accepts(), false, g.blive)
    return true
}

//! the passes committed behind a verify since the attach: the ones the next round took, the ones it dropped, and the rounds
//! that built none because their counts' passes differ in shape
def public metal_pass_ahead_rounds : tuple<taken : int64; lost : int64; declined : int64>
    => (taken = g_df.nexts, lost = g_df.next_lost, declined = g_df.next_declined)

//! the next round's pass committed behind a greedy held round's verify (default), or encoded after the verify lands (the A/B rail)
def public set_metal_pass_ahead(on : bool) {
    df_next_settle()
    g_df_pass_ahead = on
}

def public get_metal_pass_ahead : bool => g_df_pass_ahead

var private g_df_trace_prev_end = 0.0lf   //! the traced round before's verify GPU end (seconds), 0 = none

//! a held round's split printed: the host's pass submit, its way to the verify seat, the seat's prep, the verify's encode, wait
//! and landing, the pass's wait at the land; the GPU's pass, its idle to the verify's start, the verify's driver window (its
//! commit's residency pass) and its queue time, and the verify (`gs` / `ge` the pass's GPU window, `ks` / `ke` its driver window)
[cold_path]
def private df_trace_split(gs, ge, ks, ke : double; land_wait_us : int) {
    let v = metal_verify_split()
    let ms = 1000.0lf
    let gap = g_df_trace_prev_end > 0.0lf ? (gs - g_df_trace_prev_end) * ms : -1.0lf
    let cgap = g_df_trace_prev_end > 0.0lf ? (ks - g_df_trace_prev_end) * ms : -1.0lf
    g_df_trace_prev_end = v.gpu_end
    print("  held round host: pass submit {double(g_df_held_submit_us) / ms} ms, to seat {double(v.to_seat_us) / ms}, seat prep {double(v.prep_us) / ms} (retire {double(v.retire_us) / ms}, recurrent slot {double(v.dn_us) / ms}), verify encode {double(v.enc_us) / ms}, verify wait {double(v.wait_us) / ms}, verify land {double(v.land_us) / ms}, pass wait at land {double(land_wait_us) / ms} | GPU: last verify to pass {gap} ms (pass drv {(ke - ks) * ms}, queue {(gs - ke) * ms}, last verify to pass commit {cgap}), pass {(ge - gs) * ms} ms, idle to verify {(v.gpu_start - ge) * ms} ms, verify drv {(v.kernel_end - v.kernel_start) * ms} ms, verify queue {(v.gpu_start - v.kernel_end) * ms} ms, verify {(v.gpu_end - v.gpu_start) * ms} ms\n")
}

//! the held pass's device times, for the round's split: its GPU window, its driver window, the host's wait for it
struct private DflashHeldTimes {
    gs : double
    ge : double
    ks : double
    ke : double
    wait_us : int
    have : bool
}
var private g_df_held_times : DflashHeldTimes

[cold_path]
def private df_held_failed(cb : MetalCommandBuffer?) {
    to_log(LOG_ERROR, "dasLLAMA metal dflash: the held pass failed ({metal_command_buffer_error(cb)})\n")
}

//! the held pass waited, its picks into drafts[1 .. nd]; the pass's GPU milliseconds back, negative where it failed (a drawn
//! pass's candidates, q and rng are the caller's to land)
[no_env]
def private df_held_land(var drafts : array<int64>; nd : int64) : double {
    var cb = g_df_held
    g_df_held_times.have = false
    g_df_cands_kept = false
    return -1.0lf if (cb == null)
    g_df_held = null
    let ts_wait = ref_time_ticks()
    metal_wait_until_completed(cb)
    let land_wait_us = get_time_usec(ts_wait)
    let failed = metal_command_buffer_failed(cb)
    let gs = metal_command_buffer_gpu_start_time(cb)
    let ge = metal_command_buffer_gpu_end_time(cb)
    let gpu_ms = (ge - gs) * 1000.0lf
    g_df_held_times = DflashHeldTimes(gs = gs, ge = ge, ks = metal_command_buffer_kernel_start_time(cb), ke = metal_command_buffer_kernel_end_time(cb),
        wait_us = land_wait_us, have = true)
    if (failed) {
        df_held_failed(cb)
    }
    metal_release(cb)
    g_df.us_gpu += int64(gpu_ms * 1000.0lf)
    return -1.0lf if (failed)
    df_land_ids(g_df, drafts, nd)
    if (g_df.blive != null && g_df_pso_depth != null) {   //! the drafts past the kept depth were never verified: the walk accepts none of them
        var live = nd + 1l
        unsafe {
            live = int64(reinterpret<uint const?>(metal_buffer_contents(g_df.blive))[0])
        }
        for (r in range64(max(live - 1l, 1l), nd)) {
            drafts[1l + r] = -1l
        }
        g_df.depth_rows += live
        g_df.depth_rounds++
    }
    return gpu_ms
}

//! the land seam: the held pass waited (the verify after it already was) - or landed ahead of that verify's wait, where the next
//! round's pass was committed behind it - its picks into drafts[1 .. nd]; the pass's GPU milliseconds back, negative where it failed
[no_env]
def private df_land(var drafts : array<int64>; nd : int64; var rng : int4&; var cids : array<int64>; var qs : array<float>) : double {
    metal_verify_rows_on_device(null)
    var gpu_ms = 0.0lf
    if (g_df_early) {
        g_df_early = false
        gpu_ms = g_df_early_ms
        if (gpu_ms >= 0.0lf) {
            for (r in range64(nd)) {
                drafts[1l + r] = g_df_early_ids[1l + r]
            }
        }
    } else {
        let soft = g_df_held_soft
        gpu_ms = df_held_land(drafts, nd)
        if (soft && gpu_ms >= 0.0lf) {
            df_land_soft(g_df, nd, rng, cids, qs)
        }
    }
    g_df_held_soft = false
    if (g_df_held_times.have && dflash_trace_on()) {
        let ht = g_df_held_times
        df_trace_split(ht.gs, ht.ge, ht.ks, ht.ke, ht.wait_us)
    }
    return gpu_ms
}

//! a late verify's early land: the held pass waited and its `nd` picks into drafts[1 ..] before the verify commits; the pass stays
//! held, so the round's land still lands what it owes (false = no held pass, or it failed)
def private df_land_early(var drafts : array<int64>; nd : int64) : bool {
    return false if (g_df_held == null)
    metal_wait_until_completed(g_df_held)
    return false if (!empty(metal_command_buffer_error(g_df_held)))
    df_land_ids(g_df, drafts, nd)
    return true
}

//! the pass seam: the pass, its first `nd` draft rows' logits and selector projections landed for the host's walk
[no_env]
def private df_pass(t : Model; dr : DflashDrafter; uid : uint64; tok, pos, rows, nd, lo, nctx, dlo : int64; var logits : array<float>; var hsel : array<float>) : bool {
    df_next_settle()
    g_df_last.on = false
    g_df_cands_kept = false
    return false if (!g_df.ready || g_df_held != null || rows > dr.nblock || nd < 1l || nd >= rows || nctx + rows > int64(GK_DFLASH_ATTN_KEYS)
        || !df_flush_bulk(dr))
    var g & = g_df
    let ring = df_ring(dr, uid)
    var ka = df_pass_args(dr, g, tok, pos, rows, lo, nctx)
    let ok = df_run_cb() $(enc) {
        df_encode_pass(enc, t, dr, ring, pos, rows, nd, dlo, ka, false)
    }
    return false if (!ok)
    g.passes++
    logits |> reserve_resize(nd * g.vocab)
    hsel |> reserve_resize(nd * dr.rank)
    unsafe {
        memcpy(addr<void?>(logits[0]), metal_buffer_contents(g.blog), uint64(nd * g.vocab * 4l))
        if (dr.v2) {
            memcpy(addr<void?>(hsel[0]), metal_buffer_contents(g.bhsel), uint64(nd * dr.rank * 4l))
        }
    }
    return true
}

let private DF_VERIFY_TILE = 8l   //! the rows a tile of the verify's eight-row products holds (`MetalRows8T`)

//! the cands seam: the last waited pass's candidate lists of `nd` draft rows from row `at`, `k` a row - a DFlash file's
//! rows' argmax in slot 0 (the rest empty, logit 0)
def private df_cands(nd, at, k : int64; var cids : array<int64>; var cvals : array<float>) : bool {
    var g & = g_df
    return false if (g.bcid == null || g_df_held != null || (!g.plain && g.bcval == null))
    cids |> reserve_resize(nd * k)
    cvals |> reserve_resize(nd * k)
    unsafe {
        let kept = g_df_cands_kept && (at + nd) * k <= long_length(g_df_kept_cid)
        let ip = kept ? addr<uint const?>(g_df_kept_cid[0]) : reinterpret<uint const?>(metal_buffer_contents(g.bcid))
        let vp = g.plain ? null : kept ? addr<float const?>(g_df_kept_cval[0]) : reinterpret<float const?>(metal_buffer_contents(g.bcval))
        for (r in range64(nd)) {
            for (j in range64(k)) {
                let i = r * k + j
                let src = g.plain ? (j == 0l ? at + r : -1l) : (at + r) * k + j
                let w = src < 0l ? DFLASH_SEL_NONE : ip[src]
                cids[i] = w == DFLASH_SEL_NONE ? -1l : int64(w)
                cvals[i] = vp == null || src < 0l ? 0.0 : vp[src]
            }
        }
    }
    return true
}

[init]
def metal_dflash_init {
    register_dflash_device("metal", DflashDeviceSeams(lane = DFLASH_LANE_METAL, ready = @@df_ready, commit = @@df_commit, draft_pass = @@df_pass, selects = @@df_selects,
        select_pass = @@df_select, land = @@df_land, drop = @@df_drop, detach = @@df_detach, cands = @@df_cands,
        select_depth = true, depth_cut = @@df_depth_cut, verify_tile = DF_VERIFY_TILE))
    register_dflash_joint(@@df_select_joint)
    register_mtp_block_rounds("metal", MtpBlockRoundSeams(serves = @@df_joint_serves, seat_serves = @@metal_mtp_seat_shape_ok, rounds = @@df_rounds))
}
