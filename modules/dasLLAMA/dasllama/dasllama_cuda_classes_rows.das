options gen2
options indenting = 4
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
options disable_auto_inline

module dasllama_cuda_classes_rows shared public

//! The rows tensor leaf's family: the decode GEMV on the tensor cores at up to sixteen token rows a tile, or thirty-two, its feed's writers, and the
//! format templates that stamp it. The module is the family's carveout policy too (`cud_class_fn`): every tile re-reads the
//! rows' feed, so its kernels leave the L1 / shared split to the driver

require dasllama/dasllama_lint public
require cuda/cuda_kernel public
require cuda/cuda_intrinsics
require spirv/spirv_markers
require dasllama/dasllama_cuda_common public
require dasllama/dasllama_cuda_dispatch
require dasllama/dasllama_cuda_classes   // nv4_prmt_split: the e2m1 decode through the byte permute
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_kernels_common public
require dasllama/dasllama_gpu_kernels_discrete public
require daslib/templates
require daslib/typemacro_boost
require math
require daslib/math_bits   // uint_bits_to_float: the NVFP4 plane's factor

//! the feed's grid over a width of `n`: sixteen tokens by its superblocks (a Q8_0 row's last one may be short), a subgroup each
def public rows_mma_feed_wgs(n : int64) : int64 => 2l * ((n + 255l) / 256l)

//! the feed off rows already quantized, re-laid in the product's lane order - the quants and scales as they are, so a site
//! reads the feed its N-column leaf would: `ncols` rows of Q8_K quants (a row `n` bytes, a scale a superblock) with their
//! block sums, or under `Q8_0` rows of Q8_0 quants, a scale a 32-block and no sums
struct RowsMmaRelayArgs {
    n : uint
    ncols : uint
}

[ |> template_struct_instance]
class template RowsMmaRelayT {
    @template_constant Q8_0 : bool = false   //!< the source rows are Q8_0: a scale a 32-block at (block, slot), no block sums
    @ssbo @binding = 0 @readonly srcq : array<int8>
    @ssbo @binding = 1 @readonly srcs : array<float>
    @ssbo @binding = 2 outq : array<int8>
    @ssbo @binding = 3 outs : array<float>
    @ssbo @binding = 4 outsum : array<float>
    @kargs pa : RowsMmaRelayArgs

    [spirv_inline]
    def relay_body {
        let nsb = (pa.n + 255u) / 256u   // a Q8_0 row is whole 32-blocks: its last superblock may hold fewer than eight
        let nblk = pa.n / 32u
        let gid = gl_GlobalInvocationID.x
        let lane = gid % 32u
        let wi = gid / 32u
        let c = wi / nsb
        let sb = wi % nsb
        if (c < 16u) {
            let live = c < pa.ncols
            let slot = gk_feed_slot(c)
            var d = 0.0
            static_if (!Q8_0) {
                if (live) {
                    d = srcs[c * nsb + sb]
                }
                if (lane == 0u) {
                    outs[sb * 16u + slot] = d
                }
            }
            for [unroll] (r in range(8)) {
                let blk = sb * 8u + uint(r)
                var q = 0
                if (live && blk < nblk) {
                    q = int(srcq[c * pa.n + blk * 32u + lane])
                }
                if (blk < nblk) {
                    outq[gk_feed_byte(blk, c, lane)] = int8(q)
                }
                static_if (Q8_0) {
                    if (lane == 0u && blk < nblk) {
                        outs[blk * 16u + slot] = live ? srcs[c * nblk + blk] : 0.0
                    }
                } else {
                    let bs = gk_subgroup_add(float(q))
                    if (lane == 0u) {
                        outsum[blk * 16u + slot] = d * bs
                    }
                }
            }
        }
    }
}

[cuda_dispatch(name = "rows_mma_relay", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuRowsMmaRelay : RowsMmaRelayT {
    [cuda_kernel(local_size_x = 256, name = "rows_mma_relay_cuda")]
    def run {
        relay_body()
    }
}

[cuda_dispatch(name = "rows_mma_relay_q8", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuRowsMmaRelayQ8 : RowsMmaRelayT {
    override Q8_0 = true

    [cuda_kernel(local_size_x = 256, name = "rows_mma_relay_q8_cuda")]
    def run {
        relay_body()
    }
}

//! A decode GEMV on the tensor cores at up to sixteen token rows - thirty-two under `COLS32` - one weight pass, the body every format stamps: a block of
//! eight warps owns sixteen weight rows, warp w the 32-blocks w, w + 8, .. of the row - K split inside the block, so the
//! warps stream neighbouring lines of the same sixteen rows - and each 32-block is the int8 product m16n8k32 twice, sixteen
//! rows by sixteen tokens. The weight fragment fills from registers: lane (g, t) holds bytes 4t..4t+3 and 16+4t.. of rows
//! g and g + 8 of the block (`w_quants`, the format's own load: no staged tile). The activation fragment is one 16-byte
//! load off the feed (`RowsMmaFeedT`, `RowsMmaRelayT`). A block's s32 products scale by the row's block scale and the
//! token's feed scale (`x_scale_at`: a superblock's on a Q8_K feed, the block's on a Q8_0 one) into the f32 accumulators;
//! a format with a min term (`mins`) takes -min times the feed's block sum, a multiply-add an element. The warps'
//! accumulators meet in shared memory after one barrier and warp 0 stores the sums. A row past the plane redoes the last
//! one, never stored; a row's width is whole superblocks, or on the Q8_0 member whole 32-blocks
[ |> template_struct_instance]
class template RowsMmaT {
    @template_constant SITE_SCALE : bool = false   //!< the plane has a scale its blocks' own leave out: the store multiplies a row by `plane_site_scale`
    @ssbo @binding = 2 @readonly regions : array<uint>                //! (rel_wblock, xblock) pairs per region; the feed is the whole dispatch's
    @ssbo @binding = 3 @readonly xq4 : array<uint4>                   //! the feed's quants: a 32-block's lane L at blk * 32 + L
    @ssbo @binding = 4 @readonly cs4 : array<float4>                  //! the feed's scales, lane t's four columns at `x_scale_at`
    @ssbo @binding = 5 y : array<float>
    @ssbo @binding = 6 @readonly xm4 : array<float4>                  //! the feed's block sums, lane t's four columns at blk * 4 + t
    @kargs pa : GemvArgs
    @template_constant COLS32 : bool = false   //!< thirty-two token columns a weight pass: a block's weight fragment against a second activation fragment, off the feed set of columns 16 on, into a second accumulator
    @template_constant RED_FLOATS : uint = 2048u   //!< the warps' accumulators in shared memory, [warp][lane][element]: eight elements a lane, sixteen under `COLS32`
    @ssbo @binding = 7 @readonly @template_gate = COLS32 xq4b : array<uint4>    //! the feed set of columns 16 to 31: its quants, laid out as `xq4`
    @ssbo @binding = 8 @readonly @template_gate = COLS32 cs4b : array<float4>   //! ... its scales, as `cs4`
    @ssbo @binding = 9 @readonly @template_gate = COLS32 xm4b : array<float4>   //! ... its block sums, as `xm4`
    @workgroup red : float[int(RED_FLOATS)]

    def abstract w_row_units : uint                             //! the plane units a weight row spans (a region record counts in them)
    def abstract x_scale_at(blk, t : uint) : uint               //! where lane t's column scales of block `blk` sit in the feed
    def x_scale_paired : bool => false                          //! a turn's pair of neighbour blocks reads one feed scale (a superblock's)
    def abstract mins : bool                                    //! the format carries a min term: `w_scale_min`'s second value its factor
    def abstract halves : bool                                  //! the block's two 16-element halves carry scales of their own, `w_scale_min`'s two values: two products a block
    def abstract warp_blk(warp, i : uint) : uint                //! the i-th block warp `warp` of eight owns, ascending in i: the eight warps' blocks are the row's, each once
    def tile_begin : void {}                                    //! a format's own staging ahead of the walk (a decode table in shared memory), its barrier its own
    //! A turn's blocks come in pairs of neighbours: `w_pair_raw` loads the plane words a pair shares once (the default loads
    //! none), and a block's scales and quants read off them and whatever the block alone holds. A plane word loaded twice is
    //! a second wait on its stream: the loads a turn issues bound the leaf
    def w_pair_raw(wrow, blk, t : uint) : uint4 => uint4(0u)
    def abstract w_scale_min(raw : uint4; wrow, blk : uint) : float2      //! the block's scale and its min term's factor, or its two halves' scales
    def abstract w_quants(raw : uint4; wrow, blk, t : uint) : uint2       //! the lane's words of block `blk` of the row at `wrow`: its k 4t.., its k 16 + 4t..
    //! a format whose block scale is one word may load a turn's four in one load - a row's lane t loads block t's, shuffles
    //! hand them around the row (`turn_scales` true, `w_turn_scales` the four) - in place of a load a block
    def turn_scales : bool => false

    def w_turn_scales(wrow, b0, b1, b2, b3, t : uint) : float4 => float4(0.0)

    //! the scale a plane's blocks share and their own leave out (nv4's per-tensor one), of the plane whose first unit is
    //! `wrow0`: a region is one plane, so its rows read one word; a `SITE_SCALE` stamp's store multiplies it in
    def plane_site_scale(wrow0 : uint) : float => 1.0

    [spirv_inline, arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA_ROWS.md#cuda-rows-leaf")]
    def rows_mma_body {   // nolint:STYLE037,STYLE038 - one register-coupled product loop: the fragments, their scales and the accumulators ride the same lanes, both column halves
        let nblk = pa.n / 32u
        let tid = gl_LocalInvocationID.x
        let warp = tid >> 5u
        let lane = tid & 31u
        let g = lane >> 2u
        let t = lane & 3u
        let total = pa.nreg * pa.d
        let m0 = gl_WorkGroupID.x * 16u
        let ra = min(m0 + g, total - 1u)
        let rb = min(m0 + g + 8u, total - 1u)
        let wa0 = regions[(ra / pa.d) * 2u] + (ra % pa.d) * w_row_units()
        let wb0 = regions[(rb / pa.d) * 2u] + (rb % pa.d) * w_row_units()
        tile_begin()
        var f, f_hi_cols : coopmatAcc_f32_16x16
        var bi = 0u
        while (warp_blk(warp, bi) < nblk) {
            // four of the warp's blocks a turn, their loads issued together ahead of the products: the memory in flight a warp
            var qa, qb : uint2[4]
            var sma, smb : float2[4]
            var xv : uint4[4]
            var xm, cs : float4[4]
            var swa, swb : uint4[2]
            for [unroll] (p in range(2)) {
                let blk = min(warp_blk(warp, bi + uint(p * 2)), nblk - 1u)
                swa[p] = w_pair_raw(wa0, blk, t)
                swb[p] = w_pair_raw(wb0, blk, t)
            }
            for [unroll] (u in range(4)) {
                let blk = min(warp_blk(warp, bi + uint(u)), nblk - 1u)   // a turn past the row loads its last block, never multiplied
                qa[u] = w_quants(swa[u / 2], wa0, blk, t)
                qb[u] = w_quants(swb[u / 2], wb0, blk, t)
                if (!turn_scales()) {
                    sma[u] = w_scale_min(swa[u / 2], wa0, blk)
                    smb[u] = w_scale_min(swb[u / 2], wb0, blk)
                }
                xv[u] = xq4[blk * 32u + lane]
                if (x_scale_paired() && (u & 1) != 0) {   // a pair's blocks share a superblock: its feed scale loaded once
                    cs[u] = cs[u - 1]
                } else {
                    cs[u] = cs4[x_scale_at(blk, t)]
                }
                if (mins()) {
                    xm[u] = xm4[blk * 4u + t]
                }
            }
            if (turn_scales()) {   // after the turn's every load is issued: the shuffles wait on their word
                let b0 = min(warp_blk(warp, bi), nblk - 1u)
                let b1 = min(warp_blk(warp, bi + 1u), nblk - 1u)
                let b2 = min(warp_blk(warp, bi + 2u), nblk - 1u)
                let b3 = min(warp_blk(warp, bi + 3u), nblk - 1u)
                let tsa = w_turn_scales(wa0, b0, b1, b2, b3, t)
                let tsb = w_turn_scales(wb0, b0, b1, b2, b3, t)
                sma[0] = float2(tsa.x, 0.0)
                sma[1] = float2(tsa.y, 0.0)
                sma[2] = float2(tsa.z, 0.0)
                sma[3] = float2(tsa.w, 0.0)
                smb[0] = float2(tsb.x, 0.0)
                smb[1] = float2(tsb.y, 0.0)
                smb[2] = float2(tsb.z, 0.0)
                smb[3] = float2(tsb.w, 0.0)
            }
            for [unroll] (u in range(4)) {
                if (warp_blk(warp, bi + uint(u)) < nblk) {
                    var a : coopmatA_s8_16x32
                    mma_frag_set(a, 0, qa[u].x)
                    mma_frag_set(a, 1, qb[u].x)
                    mma_frag_set(a, 2, qa[u].y)
                    mma_frag_set(a, 3, qb[u].y)
                    var bx : coopmatB_s8_32x16
                    mma_frag_set(bx, 0, xv[u].x)
                    mma_frag_set(bx, 1, xv[u].y)
                    mma_frag_set(bx, 2, xv[u].z)
                    mma_frag_set(bx, 3, xv[u].w)
                    if (halves()) {   // the low half's product under its scale, then the high half's: a fragment's other half zero
                        mma_frag_set(a, 2, 0u)
                        mma_frag_set(a, 3, 0u)
                        var sl : coopmatAcc_s32_16x16
                        sl = coopmatMulAdd(a, bx, sl)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
                        mma_scale_acc(f, sl, float2(sma[u].x, smb[u].x), cs[u])
                        mma_frag_set(a, 0, 0u)
                        mma_frag_set(a, 1, 0u)
                        mma_frag_set(a, 2, qa[u].y)
                        mma_frag_set(a, 3, qb[u].y)
                        var sh : coopmatAcc_s32_16x16
                        sh = coopmatMulAdd(a, bx, sh)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
                        mma_scale_acc(f, sh, float2(sma[u].y, smb[u].y), cs[u])
                    } else {
                        var sd : coopmatAcc_s32_16x16
                        sd = coopmatMulAdd(a, bx, sd)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
                        mma_scale_acc(f, sd, float2(sma[u].x, smb[u].x), cs[u])
                    }
                    if (mins()) {
                        mma_acc_set(f, 0, mma_acc_get(f, 0) - sma[u].y * xm[u].x)
                        mma_acc_set(f, 1, mma_acc_get(f, 1) - sma[u].y * xm[u].y)
                        mma_acc_set(f, 2, mma_acc_get(f, 2) - smb[u].y * xm[u].x)
                        mma_acc_set(f, 3, mma_acc_get(f, 3) - smb[u].y * xm[u].y)
                        mma_acc_set(f, 4, mma_acc_get(f, 4) - sma[u].y * xm[u].z)
                        mma_acc_set(f, 5, mma_acc_get(f, 5) - sma[u].y * xm[u].w)
                        mma_acc_set(f, 6, mma_acc_get(f, 6) - smb[u].y * xm[u].z)
                        mma_acc_set(f, 7, mma_acc_get(f, 7) - smb[u].y * xm[u].w)
                    }
                    static_if (COLS32) {
                        let blkb = warp_blk(warp, bi + uint(u))
                        let xb = xq4b[blkb * 32u + lane]
                        let cb = cs4b[x_scale_at(blkb, t)]
                        var bxb : coopmatB_s8_32x16
                        mma_frag_set(bxb, 0, xb.x)
                        mma_frag_set(bxb, 1, xb.y)
                        mma_frag_set(bxb, 2, xb.z)
                        mma_frag_set(bxb, 3, xb.w)
                        if (halves()) {   // the low half's product, then the high half's, as columns 0 to 15 take them: a column's sum is the sixteen-column leaf's bit for bit
                            mma_frag_set(a, 0, qa[u].x)
                            mma_frag_set(a, 1, qb[u].x)
                            mma_frag_set(a, 2, 0u)
                            mma_frag_set(a, 3, 0u)
                            var slb : coopmatAcc_s32_16x16
                            slb = coopmatMulAdd(a, bxb, slb)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
                            mma_scale_acc(f_hi_cols, slb, float2(sma[u].x, smb[u].x), cb)
                            mma_frag_set(a, 0, 0u)
                            mma_frag_set(a, 1, 0u)
                            mma_frag_set(a, 2, qa[u].y)
                            mma_frag_set(a, 3, qb[u].y)
                            var shb : coopmatAcc_s32_16x16
                            shb = coopmatMulAdd(a, bxb, shb)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
                            mma_scale_acc(f_hi_cols, shb, float2(sma[u].y, smb[u].y), cb)
                        } else {
                            var sdb : coopmatAcc_s32_16x16
                            sdb = coopmatMulAdd(a, bxb, sdb)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
                            mma_scale_acc(f_hi_cols, sdb, float2(sma[u].x, smb[u].x), cb)
                        }
                        if (mins()) {
                            let mb = xm4b[blkb * 4u + t]
                            mma_acc_set(f_hi_cols, 0, mma_acc_get(f_hi_cols, 0) - sma[u].y * mb.x)
                            mma_acc_set(f_hi_cols, 1, mma_acc_get(f_hi_cols, 1) - sma[u].y * mb.y)
                            mma_acc_set(f_hi_cols, 2, mma_acc_get(f_hi_cols, 2) - smb[u].y * mb.x)
                            mma_acc_set(f_hi_cols, 3, mma_acc_get(f_hi_cols, 3) - smb[u].y * mb.y)
                            mma_acc_set(f_hi_cols, 4, mma_acc_get(f_hi_cols, 4) - sma[u].y * mb.z)
                            mma_acc_set(f_hi_cols, 5, mma_acc_get(f_hi_cols, 5) - sma[u].y * mb.w)
                            mma_acc_set(f_hi_cols, 6, mma_acc_get(f_hi_cols, 6) - smb[u].y * mb.z)
                            mma_acc_set(f_hi_cols, 7, mma_acc_get(f_hi_cols, 7) - smb[u].y * mb.w)
                        }
                    }
                }
            }
            bi += 4u
        }
        static_if (COLS32) {
            for [unroll] (k in range(8)) {
                red[tid * 16u + uint(k)] = mma_acc_get(f, k)
                red[tid * 16u + 8u + uint(k)] = mma_acc_get(f_hi_cols, k)
            }
            barrier()
            if (warp == 0u) {
                for [unroll] (k in range(16)) {
                    var v = 0.0
                    for [unroll] (w in range(8)) {
                        v += red[(uint(w) * 32u + lane) * 16u + uint(k)]
                    }
                    let row = m0 + mma_acc_row(lane, k & 7)
                    let col = uint(k >> 3) * 16u + mma_acc_col(lane, k & 7)
                    if (row < total && col < pa.ncols) {
                        static_if (SITE_SCALE) {
                            y[pa.ybase + col * pa.ystride + row] = v * plane_site_scale(regions[(row / max(1u, pa.d)) * 2u])
                        } else {
                            y[pa.ybase + col * pa.ystride + row] = v
                        }
                    }
                }
            }
        } else {
            for [unroll] (k in range(8)) {
                red[tid * 8u + uint(k)] = mma_acc_get(f, k)
            }
            barrier()
            if (warp == 0u) {
                for [unroll] (k in range(8)) {
                    var v = 0.0
                    for [unroll] (w in range(8)) {
                        v += red[(uint(w) * 32u + lane) * 8u + uint(k)]
                    }
                    let row = m0 + mma_acc_row(lane, k)
                    let col = mma_acc_col(lane, k)
                    if (row < total && col < pa.ncols) {
                        static_if (SITE_SCALE) {
                            y[pa.ybase + col * pa.ystride + row] = v * plane_site_scale(regions[(row / max(1u, pa.d)) * 2u])
                        } else {
                            y[pa.ybase + col * pa.ystride + row] = v
                        }
                    }
                }
            }
        }
    }
}

//! the grid of the rows tensor leaf: a block a tile of sixteen weight rows
def public rows_mma_wgs(rows : int64) : int64 => (rows + 15l) / 16l

//! a superblock format whose 32-block is sixteen nibble bytes, over a Q8_K feed: the plane's words and scale rows, a row's
//! span, the feed's superblock scales, and the warps' blocks - a block is half a memory sector, so a warp owns a pair of
//! neighbours in every other superblock (a sector one warp's, a superblock's scale row four warps')
[ |> template_struct_instance]
class template Sb16RowsMmaT : RowsMmaT {
    @ssbo @binding = 0 @readonly @role = "weight" wq4 : array<uint4>   //! the superblocks as 16-byte words (an arena past 2^32 words stays in reach): block b's 16 nibble bytes at wsb * (sb_words / 4) + b
    @ssbo @binding = 1 @readonly @role = "weight" wsu : array<uint>   //! the scale rows, five words a superblock

    def override w_row_units : uint => pa.n / 256u

    def override x_scale_at(blk, t : uint) : uint => (blk / 8u) * 4u + t

    def override x_scale_paired : bool => true

    def override warp_blk(warp, i : uint) : uint => ((i / 2u) * 2u + (warp >> 2u)) * 8u + (warp & 3u) * 2u + (i & 1u)

    def sb_words : uint => 32u   //! a superblock's quant words: its eight blocks' nibbles, then whatever the format keeps past them

    //! the lane's word of block `blk` of the row at `wrow`: its low nibbles the block's k 4t.., its high nibbles its k 16 + 4t..
    def blk_word(wrow, blk, t : uint) : uint => wq4[(wrow + blk / 8u) * (sb_words() / 4u) + (blk & 7u)][t]

    //! the scale word a pair of neighbour blocks shares under the f16-d scale row (Q4_0, IQ4_NL): two d a word
    def d16_word(wrow, blk : uint) : uint => wsu[(wrow + blk / 8u) * 5u + (blk & 7u) / 2u]
}

//! the K formats under the d | dmin scale row (d | dmin, eight sc bytes, eight mn bytes): a block's scale d x sc and its min
//! term dmin x mn. A pair's raw words: the superblock's d | dmin, the quarter's sc and mn words
[ |> template_struct_instance]
class template KmRowsMmaT : Sb16RowsMmaT {
    def override w_pair_raw(wrow, blk, t : uint) : uint4 {
        let h = (wrow + blk / 8u) * 5u
        let q = (blk & 7u) / 4u
        return uint4(wsu[h], wsu[h + 1u + q], wsu[h + 3u + q], 0u)
    }

    def override w_scale_min(raw : uint4; wrow, blk : uint) : float2 => k4_scale_min(unpackHalf2x16(raw.x), raw.y, raw.z, blk & 7u)

    def override mins : bool => true

    def override halves : bool => false
}

//! Q4_K on the rows tensor leaf: the nibbles as they are
[ |> template_struct_instance]
class template K4RowsMmaT : KmRowsMmaT {
    def override w_quants(raw : uint4; wrow, blk, t : uint) : uint2 {
        let w = blk_word(wrow, blk, t)
        return uint2(nib_word(w, 0u), nib_word(w, 4u))
    }
}

//! Q5_K on the rows tensor leaf: the nibbles with their fifth bits, a block's 32 of them one word past the superblock's
//! nibbles - byte lane t's low four the bits of the block's k 4t.., its high four of its k 16 + 4t.. (`k5_word`)
[ |> template_struct_instance]
class template K5RowsMmaT : KmRowsMmaT {
    def override sb_words : uint => 40u

    def override w_quants(raw : uint4; wrow, blk, t : uint) : uint2 {
        let w = blk_word(wrow, blk, t)
        let qh = wq4[(wrow + blk / 8u) * 10u + 8u + ((blk & 7u) >> 2u)][blk & 3u] >> (t * 8u)
        return uint2(k5_word(w, qh, 0u), k5_word(w, qh >> 4u, 4u))
    }
}

//! Q6_K on the rows tensor leaf: the nibbles with their two high bits - the qh words past the superblock's nibbles, a 2-bit
//! lane a block of each byte (`k6_word`) - less the format's offset of 32 as signed bytes, so no min term; each 16-element
//! half under its own signed sub-scale and the superblock's d: two products a block. A pair's raw words: its sub-scale word,
//! the superblock's d, and the lane's two qh words (a quarter's four blocks share them)
[ |> template_struct_instance]
class template K6RowsMmaT : Sb16RowsMmaT {
    def override sb_words : uint => 48u

    //! four 6-bit quants (a byte each, 0 .. 63) less 32 as signed bytes, no carry across the lanes
    def k6_centered(q : uint) : uint => ((q | 0x80808080u) - 0x20202020u) ^ 0x80808080u

    def override w_pair_raw(wrow, blk, t : uint) : uint4 {
        let h = (wrow + blk / 8u) * 5u
        let b = blk & 7u
        let qh = (wrow + blk / 8u) * 12u + 8u + (b / 4u) * 2u
        return uint4(wsu[h + b / 2u], wsu[h + 4u], wq4[qh][t], wq4[qh + 1u][t])
    }

    def override w_scale_min(raw : uint4; wrow, blk : uint) : float2 {
        let d = unpackHalf2x16(raw.y).x
        return float2(d * float(k6_sc(raw.x, (blk & 1u) * 2u)), d * float(k6_sc(raw.x, (blk & 1u) * 2u + 1u)))
    }

    def override w_quants(raw : uint4; wrow, blk, t : uint) : uint2 {
        let w = blk_word(wrow, blk, t)
        let sh = (blk & 3u) * 2u
        return uint2(k6_centered(k6_word(nib_word(w, 0u), raw.z, sh)), k6_centered(k6_word(nib_word(w, 4u), raw.w, sh)))
    }

    def override mins : bool => false

    def override halves : bool => true
}

//! NVFP4 on the rows tensor leaf: the e2m1 nibbles as signed bytes of their doubled magnitudes through the byte permute
//! (`nv4_prmt_split`), each of the block's two 16-element halves under its own UE4M3 scale - read off a table of the 256
//! codes the block stages once - and the plane's factor (the scale plane's word a superblock): two products a block, no min
//! term. The device unit is nine quads: a block's quad in the file's pairing (word 0 and 1 the first sub-block's elements,
//! low nibbles 0-7 and high 8-15; word 2 and 3 the second's), then the scale quad. A pair's raw word: its scale word
[ |> template_struct_instance]
class template Nv4RowsMmaT : Sb16RowsMmaT {
    override SITE_SCALE = true
    @workgroup ue4 : float[256]   //! the UE4M3 codes at half their value (`ue4m3_half_f32`)

    def override tile_begin : void {
        ue4[gl_LocalInvocationID.x] = ue4m3_half_f32(gl_LocalInvocationID.x)
        barrier()
    }

    def override sb_words : uint => NV4_UNIT_QUADS * 4u

    def override w_pair_raw(wrow, blk, t : uint) : uint4
        => uint4(wq4[(wrow + blk / 8u) * NV4_UNIT_QUADS + NV4_SCALE_QUAD][int((blk & 7u) >> 1u)], 0u, 0u, 0u)

    def override w_scale_min(raw : uint4; wrow, blk : uint) : float2 {
        let sw = raw.x >> ((blk & 1u) * 16u)
        return float2(ue4[sw & 0xFFu], ue4[(sw >> 8u) & 0xFFu])
    }

    [arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
    def override plane_site_scale(wrow0 : uint) : float => uint_bits_to_float(wsu[wrow0])

    def override w_quants(raw : uint4; wrow, blk, t : uint) : uint2 {
        var lo = 0u
        var hi = 0u
        // the lane's k 4t.. sit in the first sub-block's word t % 2 and its k 16 + 4t.. in the second's, low nibbles for t < 2 and high past it: the two runs paired into one word for the split
        let q = wq4[(wrow + blk / 8u) * NV4_UNIT_QUADS + (blk & 7u)]
        let sh = (t >> 1u) * 4u
        let w = ((q[int(t & 1u)] >> sh) & 0x0F0F0F0Fu) | (((q[int(2u + (t & 1u))] >> sh) & 0x0F0F0F0Fu) << 4u)
        nv4_prmt_split(w, lo, hi)
        return uint2(lo, hi)
    }

    def override mins : bool => false

    def override halves : bool => true
}

//! the codebook formats - a block one scale over signed nibble codes, no min term: the lane's word through the format's
//! code map (`code_word`), the block's scale off the pair's raw words (`blk_scale`)
[ |> template_struct_instance]
class template CodeRowsMmaT : Sb16RowsMmaT {
    def abstract code_word(n : uint) : uint                    //! four nibble codes (a byte each) as the format's signed int8 values
    def abstract blk_scale(raw : uint4; blk : uint) : float    //! block `blk`'s scale off its pair's raw words

    def override w_scale_min(raw : uint4; wrow, blk : uint) : float2 => float2(blk_scale(raw, blk & 7u), 0.0)

    def override w_quants(raw : uint4; wrow, blk, t : uint) : uint2 {
        let w = blk_word(wrow, blk, t)
        return uint2(code_word(nib_word(w, 0u)), code_word(nib_word(w, 4u)))
    }

    def override mins : bool => false

    def override halves : bool => false
}

//! Q4_0 on the rows tensor leaf: the nibbles as they are under the block's f16 d, the format's offset of 8 a min term of
//! 8 d against the feed's block sum - a pair's two d one word
[ |> template_struct_instance]
class template Q40RowsMmaT : Sb16RowsMmaT {
    def override w_pair_raw(wrow, blk, t : uint) : uint4 => uint4(d16_word(wrow, blk), 0u, 0u, 0u)

    def override w_scale_min(raw : uint4; wrow, blk : uint) : float2 {
        let d = q40_d_of(raw.x, blk & 7u)
        return float2(d, 8.0 * d)
    }

    def override w_quants(raw : uint4; wrow, blk, t : uint) : uint2 {
        let w = blk_word(wrow, blk, t)
        return uint2(nib_word(w, 0u), nib_word(w, 4u))
    }

    def override mins : bool => true

    def override halves : bool => false
}

//! IQ4_NL on the rows tensor leaf: Q4_0's scale row under the codebook's bytes, through the byte permute (`cud_iq4_word`)
[ |> template_struct_instance]
class template Iq4nlRowsMmaT : CodeRowsMmaT {
    def override w_pair_raw(wrow, blk, t : uint) : uint4 => uint4(d16_word(wrow, blk), 0u, 0u, 0u)

    def override blk_scale(raw : uint4; blk : uint) : float => q40_d_of(raw.x, blk)

    def override code_word(n : uint) : uint => cud_iq4_word(n)
}

//! IQ4_XS on the rows tensor leaf: the codebook's bytes under the superblock's d and the block's signed 6-bit sub-scale,
//! the scale row's two words a pair's raw words
[ |> template_struct_instance]
class template Iq4xsRowsMmaT : CodeRowsMmaT {
    def override w_pair_raw(wrow, blk, t : uint) : uint4 => uint4(wsu[(wrow + blk / 8u) * 2u], wsu[(wrow + blk / 8u) * 2u + 1u], 0u, 0u)

    def override blk_scale(raw : uint4; blk : uint) : float => unpackHalf2x16(raw.x).x * float(iq4xs_sc(raw.x, raw.y, blk))

    def override code_word(n : uint) : uint => cud_iq4_word(n)
}

//! IQ3_S4 on the rows tensor leaf: IQ4_XS's tiling under the odd codebook 2q - 15 and the grid row's (1 + 2s) sub-scale
[ |> template_struct_instance]
class template Iq3s4RowsMmaT : Iq4xsRowsMmaT {
    def override blk_scale(raw : uint4; blk : uint) : float => unpackHalf2x16(raw.x).x * float(grid_sc(raw.y, blk))

    def override code_word(n : uint) : uint => iq3s4_word(n)
}

//! Q8_0 on the rows tensor leaf, over a Q8_0 feed: a block's 32 quants eight words, the lane's two its k 4t.. and its
//! k 16 + 4t.., the block's f16 scale, no min term
[ |> template_struct_instance]
class template Q8RowsMmaT : RowsMmaT {
    @ssbo @binding = 0 @readonly @role = "weight" wq4 : array<uint4>     //! Q8_0 blocks as 16-byte words: block wb's 32 quants at (wb * 2, wb * 2 + 1)
    @ssbo @binding = 1 @readonly @role = "weight" wsh : array<float16>   //! per-block f16 weight scales

    def override w_row_units : uint => pa.n / 32u

    def override w_quants(raw : uint4; wrow, blk, t : uint) : uint2 => uint2(wq4[(wrow + blk) * 2u][t], wq4[(wrow + blk) * 2u + 1u][t])

    @template_constant COOP : bool = false   //!< the big-plane stamp: a turn's four block scales in one load, shuffled around the row

    def override w_scale_min(raw : uint4; wrow, blk : uint) : float2 => float2(float(wsh[wrow + blk]), 0.0)

    def override turn_scales : bool => COOP

    def override w_turn_scales(wrow, b0, b1, b2, b3, t : uint) : float4 {
        let own = float(wsh[wrow + (t == 0u ? b0 : (t == 1u ? b1 : (t == 2u ? b2 : b3)))])
        let row0 = gl_SubgroupInvocationID & 0xFFFFFFFCu
        return float4(subgroupShuffle(own, row0), subgroupShuffle(own, row0 + 1u), subgroupShuffle(own, row0 + 2u), subgroupShuffle(own, row0 + 3u))
    }

    def override x_scale_at(blk, t : uint) : uint => blk * 4u + t

    def override mins : bool => false

    def override halves : bool => false

    def override warp_blk(warp, i : uint) : uint => i * 8u + warp   //! a block is a memory sector: K split a block a warp
}

[cuda_dispatch(name = "kq_rows_k4_mma", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaK4 : K4RowsMmaT {
    [cuda_kernel(local_size_x = 256, name = "kq_rows_k4_mma_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_k5_mma", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaK5 : K5RowsMmaT {
    [cuda_kernel(local_size_x = 256, name = "kq_rows_k5_mma_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_k6_mma", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaK6 : K6RowsMmaT {
    [cuda_kernel(local_size_x = 256, name = "kq_rows_k6_mma_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_nv4_mma", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaNv4 : Nv4RowsMmaT {
    [cuda_kernel(local_size_x = 256, name = "kq_rows_nv4_mma_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_q40_mma", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaQ40 : Q40RowsMmaT {
    [cuda_kernel(local_size_x = 256, name = "kq_rows_q40_mma_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_iq4nl_mma", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaIq4nl : Iq4nlRowsMmaT {
    [cuda_kernel(local_size_x = 256, name = "kq_rows_iq4nl_mma_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_iq4xs_mma", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaIq4xs : Iq4xsRowsMmaT {
    [cuda_kernel(local_size_x = 256, name = "kq_rows_iq4xs_mma_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_iq3s4_mma", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaIq3s4 : Iq3s4RowsMmaT {
    [cuda_kernel(local_size_x = 256, name = "kq_rows_iq3s4_mma_cuda")]
    def run {
        rows_mma_body()
    }
}

//! the leaf at thirty-two token columns a weight pass (`COLS32`), a stamp a format: a tile of the rows past sixteen
[cuda_dispatch(name = "kq_rows_k4_mma32", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaK432 : K4RowsMmaT {
    override COLS32 = true
    override RED_FLOATS = 4096u

    [cuda_kernel(local_size_x = 256, name = "kq_rows_k4_mma32_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_k5_mma32", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaK532 : K5RowsMmaT {
    override COLS32 = true
    override RED_FLOATS = 4096u

    [cuda_kernel(local_size_x = 256, name = "kq_rows_k5_mma32_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_k6_mma32", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaK632 : K6RowsMmaT {
    override COLS32 = true
    override RED_FLOATS = 4096u

    [cuda_kernel(local_size_x = 256, name = "kq_rows_k6_mma32_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_nv4_mma32", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaNv432 : Nv4RowsMmaT {
    override COLS32 = true
    override RED_FLOATS = 4096u

    [cuda_kernel(local_size_x = 256, name = "kq_rows_nv4_mma32_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_q40_mma32", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaQ4032 : Q40RowsMmaT {
    override COLS32 = true
    override RED_FLOATS = 4096u

    [cuda_kernel(local_size_x = 256, name = "kq_rows_q40_mma32_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_iq4nl_mma32", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaIq4nl32 : Iq4nlRowsMmaT {
    override COLS32 = true
    override RED_FLOATS = 4096u

    [cuda_kernel(local_size_x = 256, name = "kq_rows_iq4nl_mma32_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_iq4xs_mma32", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaIq4xs32 : Iq4xsRowsMmaT {
    override COLS32 = true
    override RED_FLOATS = 4096u

    [cuda_kernel(local_size_x = 256, name = "kq_rows_iq4xs_mma32_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "kq_rows_iq3s4_mma32", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuKqRowsMmaIq3s432 : Iq3s4RowsMmaT {
    override COLS32 = true
    override RED_FLOATS = 4096u

    [cuda_kernel(local_size_x = 256, name = "kq_rows_iq3s4_mma32_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "q8_rows_mma_n32", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuQ8RowsMmaN32 : Q8RowsMmaT {
    override COLS32 = true
    override RED_FLOATS = 4096u

    [cuda_kernel(local_size_x = 256, name = "q8_rows_mma_n32_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "q8_rows_mma_w32", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuQ8RowsMmaW32 : Q8RowsMmaT {
    override COOP = true
    override COLS32 = true
    override RED_FLOATS = 4096u

    [cuda_kernel(local_size_x = 256, name = "q8_rows_mma_w32_cuda")]
    def run {
        rows_mma_body()
    }
}

[cuda_dispatch(name = "q8_rows_mma_n", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuQ8RowsMmaN : Q8RowsMmaT {
    [cuda_kernel(local_size_x = 256, name = "q8_rows_mma_n_cuda")]
    def run {
        rows_mma_body()
    }
}

//! the Q8_0 leaf's big-plane stamp (`COOP`): wide rows of a plane that waits on memory, where one scale load a turn wins
[cuda_dispatch(name = "q8_rows_mma_w", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuQ8RowsMmaW : Q8RowsMmaT {
    override COOP = true

    [cuda_kernel(local_size_x = 256, name = "q8_rows_mma_w_cuda")]
    def run {
        rows_mma_body()
    }
}

//! the plane the Q8_0 leaf's big-plane stamp takes: rows wide enough for whole turns and bytes enough to wait on memory. It
//! wins a tenth on an 85 MB plane of 5120-wide rows and loses on a 2B model's planes - its 9 MB ones, and its 400 MB
//! classifier of 1536-wide rows, a turn and a half a warp
let CUD_Q8_ROWS_COOP_N = 4096u
let CUD_Q8_ROWS_COOP_BYTES = 16l * 1024l * 1024l

//! both Q8_0 leaf stamps made ready
def ensure_q8_rows_mma : bool => ensure_q8_rows_mma_n() && ensure_q8_rows_mma_w()

//! the Q8_0 leaf's launch: the big-plane stamp from `CUD_Q8_ROWS_COOP_N` wide and `CUD_Q8_ROWS_COOP_BYTES` of quants
def enc_q8_rows_mma(var s : void?; bufs : uint64 const[7]; var pc : GemvArgs; wgs : int64) {
    if (pc.n >= CUD_Q8_ROWS_COOP_N && int64(pc.n) * int64(pc.d) * int64(pc.nreg) >= CUD_Q8_ROWS_COOP_BYTES) {
        enc_q8_rows_mma_w(s, bufs, pc, wgs)
    } else {
        enc_q8_rows_mma_n(s, bufs, pc, wgs)
    }
}

//! both Q8_0 thirty-two-column stamps made ready
def ensure_q8_rows_mma32 : bool => ensure_q8_rows_mma_n32() && ensure_q8_rows_mma_w32()

//! the Q8_0 leaf's thirty-two-column launch, the big-plane stamp by `enc_q8_rows_mma`'s rule
def enc_q8_rows_mma32(var s : void?; bufs : uint64 const[10]; var pc : GemvArgs; wgs : int64) {
    if (pc.n >= CUD_Q8_ROWS_COOP_N && int64(pc.n) * int64(pc.d) * int64(pc.nreg) >= CUD_Q8_ROWS_COOP_BYTES) {
        enc_q8_rows_mma_w32(s, bufs, pc, wgs)
    } else {
        enc_q8_rows_mma_n32(s, bufs, pc, wgs)
    }
}

//! the formats with no rows tensor leaf: the superblock formats off the sixteen-nibble block (Q3_K, Q2_K), the grid formats
//! (a codebook the leaf binds no plane for), the per-32 formats and MXFP4 (no dense plane)
let private CUD_ROWS_MMA_SKIP = "k3 k2 tq2 tq1 iq3s iq3xxs iq2s iq2xs iq2xxs iq1s iq1m q51 q4032 q5032 iq4nl32 mx4 q20 q10"
let private CUD_ROWS_MMA_TAILS = "mma"

//! format `fmt` has a rows tensor leaf
def cud_rows_mma_stamped(fmt : int) : bool {
    let tail = 0
    return kq_tile_stamped(fmt, CUD_ROWS_MMA_SKIP, tail, CUD_ROWS_MMA_TAILS)
}

//! the feed a format's leaf reads is the Q8_0 one (a scale a 32-block, no block sums): else the Q8_K one
def cud_rows_mma_q8_feed(fmt : int) : bool => kq_fmt_of_slot(fmt) == KqFmt.q8

//! the leaf's stamp of `fmt` made ready, with the feed's re-lay of its class
def cud_rows_mma_ensure(fmt : int) : bool {
    return false if (!cud_rows_mma_stamped(fmt) || !(cud_rows_mma_q8_feed(fmt) ? ensure_rows_mma_relay_q8() : ensure_rows_mma_relay()))
    var r = false
    kq_tile_stamp(fmt, CUD_ROWS_MMA_SKIP, "rows") <| $() {
        r = tile_ensure_mma()
    }
    return r
}

//! the leaf's launch of `fmt` over its seven planes
def cud_rows_mma_enc(fmt : int; var s : void?; bufs : uint64 const[7]; var pc : GemvArgs; wgs : int64) {
    kq_tile_stamp(fmt, CUD_ROWS_MMA_SKIP, "rows") <| $() {
        tile_enc_mma(s, bufs, pc, wgs)
    }
}

//! the leaf's thirty-two-column stamp of `fmt` made ready
def cud_rows_mma_ensure32(fmt : int) : bool {
    return false if (!cud_rows_mma_ensure(fmt))
    var r = false
    kq_tile_stamp(fmt, CUD_ROWS_MMA_SKIP, "rows") <| $() {
        r = tile_ensure_mma32()
    }
    return r
}

//! the leaf's thirty-two-column launch of `fmt` over its ten planes: the sixteen-column leaf's seven, then the feed set of
//! columns 16 on
def cud_rows_mma_enc32(fmt : int; var s : void?; bufs : uint64 const[10]; var pc : GemvArgs; wgs : int64) {
    kq_tile_stamp(fmt, CUD_ROWS_MMA_SKIP, "rows") <| $() {
        tile_enc_mma32(s, bufs, pc, wgs)
    }
}

//! the bytes one feed set of `n`-wide rows spans in each feed plane - the quants, the scales, the block sums: sixteen
//! columns' quants, and a float a 32-block a column at the most (a Q8_0 feed's scales, a superblock row's sums)
def rows_mma_feed_set_bytes(n : int64) : tuple<q : int64; s : int64; m : int64> => (q = n * 16l, s = (n / 32l) * 64l, m = (n / 32l) * 64l)

//! the feed sets `ncols` token rows fill: a set sixteen columns
def rows_mma_feed_sets(ncols : int64) : int64 => (ncols + 15l) / 16l

//! The leaf of `fmt` over `pc.ncols` token rows of any count, a tile sixteen columns - or under `cols32` thirty-two, one weight
//! pass - each tile reading its own feed sets, set k of the planes `feed` at k sets' bytes (`rows_mma_feed_set_bytes`). With
//! `relay` the rows (xq, xs) are first re-laid into the sets, a launch a set; without it the sets stand as the caller left
//! them. A tile's rows land at its first column's y rows
def cud_rows_mma_tiles_enc(fmt : int; var s : void?; wq, ws, regs, xq, xs, y : uint64; feed : uint64 const[3]; var pc : GemvArgs; relay, cols32 : bool) {
    let n = int64(pc.n)
    let ncols = int64(pc.ncols)
    let ybase = pc.ybase
    let sets = rows_mma_feed_sets(ncols)
    let fb = rows_mma_feed_set_bytes(n)
    let row_scales = cud_rows_mma_q8_feed(fmt) ? n / 32l : (n + 255l) / 256l
    if (relay) {
        for (k in range64(sets)) {
            let src = fixed_array(xq + uint64(k * 16l * n), xs + uint64(k * 16l * row_scales * 4l), feed[0] + uint64(k * fb.q), feed[1] + uint64(k * fb.s), feed[2] + uint64(k * fb.m))
            cud_rows_mma_relay_enc(fmt, s, src, n, uint(min(16l, ncols - k * 16l)))
        }
    }
    let wgs = rows_mma_wgs(int64(pc.nreg) * int64(pc.d))
    var k = 0l
    while (k < sets) {
        let left = ncols - k * 16l
        let wide = cols32 && left > 16l
        pc.ybase = ybase + uint(k * 16l) * pc.ystride
        pc.ncols = uint(min(wide ? 32l : 16l, left))
        let fq = feed[0] + uint64(k * fb.q)
        let fs = feed[1] + uint64(k * fb.s)
        let fm = feed[2] + uint64(k * fb.m)
        if (wide) {
            cud_rows_mma_enc32(fmt, s, fixed_array(wq, ws, regs, fq, fs, y, fm, fq + uint64(fb.q), fs + uint64(fb.s), fm + uint64(fb.m)), pc, wgs)
        } else {
            cud_rows_mma_enc(fmt, s, fixed_array(wq, ws, regs, fq, fs, y, fm), pc, wgs)
        }
        k += wide ? 2l : 1l
    }
    pc.ybase = ybase
    pc.ncols = uint(ncols)
}

//! the re-lay of rows already quantized into the leaf's feed, in the feed class `fmt`'s leaf reads
def cud_rows_mma_relay_enc(fmt : int; var s : void?; bufs : uint64 const[5]; n : int64; ncols : uint) {
    var pcr = RowsMmaRelayArgs(n = uint(n), ncols = ncols)
    if (cud_rows_mma_q8_feed(fmt)) {
        enc_rows_mma_relay_q8(s, bufs, pcr, rows_mma_feed_wgs(n))
    } else {
        enc_rows_mma_relay(s, bufs, pcr, rows_mma_feed_wgs(n))
    }
}

//! the requants that write the leaf's feed beside their rows (`RqPlainT` and `ActRqT` under `OUT_FEED`): the float rows into Q8_0 blocks,
//! into Q8_K superblocks, and the gate / up pair's activation into either - a producer's one launch where a requant and a
//! re-lay were two
[cuda_dispatch(name = "cls_dn_rq_feed", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDnRequantFeed : RqPlainT {
    override OUT_FEED = true

    [cuda_kernel(local_size_x = 256, name = "cls_dn_rq_feed_cuda")]
    def run {
        rq_body()
    }
}

//! `RqPlainT` writing the leaf's feed beside its Q8_K superblocks
[cuda_dispatch(name = "cls_q8k_rq_feed", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuQ8kRequantFeed : RqPlainT {
    override KBLK = true
    override OUT_FEED = true

    [cuda_kernel(local_size_x = 256, name = "cls_q8k_rq_feed_cuda")]
    def run {
        rq_body()
    }
}

//! `ArRqBase`'s rows form writing the rows tensor leaf's feed beside its Q8_0 blocks (`GkQ8BlockStore`'s `OUT_FEED`): a row
//! a workgroup, the row its token row of the feed
[ |> template_struct_instance]
class template ArRqFeedT : ArRqBase {
    override OUT_FEED = true
    @ssbo @binding = 4 @role = "write" fq : array<int8>     //! the feed's quants in lane order
    @ssbo @binding = 5 @role = "write" fs : array<float>    //! ... the scales
    @ssbo @binding = 6 @role = "write" fm : array<float>    //! ... the block sums (a Q8_K feed's; unwritten here)

    def override feed_units : uint => pa.dim / KQ_B32_ELEMS_U
}

//! the residual step fused with its Q8_0 requant over token rows, writing the leaf's feed in the same launch (`ArRqBase` through `ArRqFeedT`)
[cuda_dispatch(name = "cls_ar_rq_feed_b", kernel = "run", grid = "nrows", params = "nrows : int64")]
class CuArRqFeedB : ArRqFeedT {
    override LANES = 1024u
    [cuda_kernel(local_size_x = 1024, name = "cls_ar_rq_feed_b_cuda")]
    def run {
        rq_b_body()
    }
}

//! `ActRqT` writing the leaf's feed beside its Q8_0 blocks
[cuda_dispatch(name = "q8_actrq_feed_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuQ8ActRqFeed : ActRqT {
    override OUT_FEED = true

    [cuda_kernel(local_size_x = 256, name = "q8_actrq_feed_cls_cuda")]
    def run {
        rq_body()
    }
}

//! `ActRqT` writing the leaf's feed beside its Q8_K superblocks
[cuda_dispatch(name = "q8k_actrq_feed_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuQ8kActRqFeed : ActRqT {
    override KBLK = true
    override OUT_FEED = true

    [cuda_kernel(local_size_x = 256, name = "q8k_actrq_feed_cls_cuda")]
    def run {
        rq_body()
    }
}

struct HcMixOneArgs {
    dim : uint       //! a stream's width, whole 32-blocks
    hc : uint        //! the residual streams, four at most
    lr : uint        //! the low rank, whole 32-blocks
    rows : uint      //! the live rows, sixteen at most a launch (`hc_mix_one_rows_enc` tiles a step's rows)
    nctas : uint     //! the grid: every block resident at once (`cud_kernel_grid_cap`)
    woff : uint      //! the site's gamma rows in wn
    ioff : uint      //! the site's scatter rows in winj; a site with no logits passes rows inside the plane
    inj_on : uint    //! the site has scatter logits (a head mixer has none)
    dblk : uint      //! the down plane's first unit
    ublk : uint      //! the up plane's first unit
    eps : float
}

let HC_MIX_ONE_ROWS = 16l       //! the rows a product holds
let HC_MIX_ONE_ROWS_U = 16u     //! ... as the kernel reads it
let HC_MIX_ONE_COUNTERS = 8l    //! the counter words a site's launches share: three meets, the exit, a stalled meet's mark
let private HC_MIX_ONE_EXIT = 3 //! ... the exit's word
let HC_MIX_ONE_STALL = 4        //! ... the mark's word
let private HC_MIX_ONE_SPIN = 2000000u   //! the passes a meet takes before it gives up and sets the mark

//! whether `HcMixOneT` serves a mixer site of `hc` streams of `dim` at low rank `lr`: whole 32-blocks, four streams at most
def hc_mix_one_fits(dim, hc, lr : int64) : bool => hc >= 1l && hc <= 4l && dim % 32l == 0l && lr % 32l == 0l && lr >= 32l

//! the scratch words a site takes: the down product's feed and the up product's, 128 a 32-block
def hc_mix_one_words(dim, hc, lr : int64) : int64 => (hc * dim / 32l + lr / 32l) * 128l

//! ... and its scratch floats: both feeds' scales, the up feed's block sums, the streams' squares, the scatter dots, the
//! low-rank sums a stream
def hc_mix_one_floats(dim, hc, lr : int64) : int64 => (hc * dim / 32l + 2l * (lr / 32l)) * 16l + HC_MIX_ONE_ROWS * (hc + hc * hc + hc * lr)

//! the most tiles a pass of `HcMixOneT` walks: a grid past it only idles blocks at the meets
def hc_mix_one_tiles(dim, hc, lr : int64) : int64 => max(max(hc * (lr / 16l), (dim / 16l + 1l) / 2l), HC_MIX_ONE_ROWS * hc)

//! The up plane's member comes through the `u_` hooks (a format with a min term takes it off the up feed's block sums); the
//! down side is Q8_0's alone, and a superblock down member widens the `d_` hooks the same way
[ |> template_struct_instance]
class template HcMixOneT : GkWgReduce {
    @ssbo @binding = 0 @readonly res : array<float>                     //! the wide rows, [rows x hc x dim]
    @ssbo @binding = 1 @readonly @role = "weight" wn : array<float>     //! the gamma rows
    @ssbo @binding = 2 @readonly @role = "weight" winj : array<float>   //! the scatter rows
    @ssbo @binding = 7 sq : array<uint>      //! the feeds, 128 words a 32-block: the down product's, then the up product's
    @ssbo @binding = 7 sq4 : array<uint4>
    @ssbo @binding = 8 sf : array<float>     //! the feeds' scales and the up feed's block sums (sixteen a block, in feed slots), squares [16 x hc], scatter dots [16 x hc x hc], lo [16 x hc x lr]
    @ssbo @binding = 8 sf4 : array<float4>
    @ssbo @binding = 9 cnt : array<uint>     //! the meets' counters, the exit's, and a stalled meet's mark
    @ssbo @binding = 10 inj : array<float>   //! the scatter logits, [rows x hc]
    @ssbo @binding = 11 xb : array<float>    //! the block input rows, [rows x dim]
    @kargs pa : HcMixOneArgs
    @workgroup red : float[2048]    //! a tile's accumulators or gated elements, [warp][lane][element]
    @workgroup sinv : float[64]     //! the streams' inverse norms, [16 x hc]

    def abstract d_quants(wrow, blk, t : uint) : uint2   //! the lane's words of block `blk` of the down row at `wrow`: its k 4t.., its k 16 + 4t..
    def abstract d_scale(wrow, blk : uint) : float       //! ... the block's scale
    def abstract u_row_units : uint                                   //! the plane units an up row spans
    def u_raw(wrow, blk, t : uint) : uint4 => uint4(0u)               //! the scale words a block's reads share, loaded once (the default loads none)
    def abstract u_scale_min(raw : uint4; wrow, blk : uint) : float2  //! the up block's scale and its min term's factor
    def abstract u_quants(raw : uint4; wrow, blk, t : uint) : uint2   //! the lane's words of the up block: its k 4t.., its k 16 + 4t..
    def abstract u_mins : bool                                        //! the up format carries a min term

    def grid_meet(i : uint) {
        barrier()
        if (gl_LocalInvocationID.x == 0u) {
            atomicAdd(cnt[i], 1u)
            var n = 0u
            while (volatile_load(cnt[i]) < pa.nctas && n < HC_MIX_ONE_SPIN) {
                n += 1u
            }
            if (n >= HC_MIX_ONE_SPIN) {
                cnt[HC_MIX_ONE_STALL] = 1u
            }
        }
        barrier()
    }

    def feed_store(feed_base, scale_base, blk, col, lane, q : uint; d : float) {
        let w = q | (gk_subgroup_xor_u(q, 1u) << 8u) | (gk_subgroup_xor_u(q, 2u) << 16u) | (gk_subgroup_xor_u(q, 3u) << 24u)
        if ((lane & 3u) == 0u) {
            sq[feed_base + gk_feed_byte(blk, col, lane) / 4u] = w
        }
        if (lane == 0u) {
            sf[scale_base + blk * 16u + gk_feed_slot(col)] = d
        }
    }

    [spirv_inline, arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#cuda-hc-mix-one")]
    def hc_mix_one_body {   // nolint:STYLE037,STYLE038 - one kernel: its passes share the feeds and the sums
        let pid = gl_WorkGroupID.x
        let tid = gl_LocalInvocationID.x
        let warp = tid >> 5u
        let lane = tid & 31u
        let g = lane >> 2u
        let t = lane & 3u
        let hcd = pa.hc * pa.dim
        let k_blocks = hcd / 32u
        let stream_blocks = pa.dim / 32u
        let lr_blocks = pa.lr / 32u
        let up_feed_base = k_blocks * 128u
        let up_scale_base = k_blocks * 16u
        let up_sum_base = up_scale_base + lr_blocks * 16u
        let ss_base = up_sum_base + lr_blocks * 16u
        let inj_base = ss_base + HC_MIX_ONE_ROWS_U * pa.hc
        let lo_base = inj_base + HC_MIX_ONE_ROWS_U * pa.hc * pa.hc
        let h1 = min(1u, pa.hc - 1u)   // a stream past the model's redoes the last one, never stored
        let h2 = min(2u, pa.hc - 1u)
        let h3 = min(3u, pa.hc - 1u)
        let inv_hc = 1.0 / float(pa.hc)
        // pass A
        var tile = pid
        while (tile < pa.rows * pa.hc) {
            let row = tile / pa.hc
            let c = tile % pa.hc
            var ssq = 0.0
            var a0 = 0.0
            var a1 = 0.0
            var a2 = 0.0
            var a3 = 0.0
            var sb = warp
            while (sb < stream_blocks) {
                // eight of the warp's blocks a turn, their loads issued together
                var v, gm, w0, w1, w2, w3 : float[8]
                for [unroll] (u in range(8)) {
                    let e = (c * stream_blocks + min(sb + uint(u) * 8u, stream_blocks - 1u)) * 32u + lane
                    v[u] = res[row * hcd + e]
                    gm[u] = wn[pa.woff + e]
                    w0[u] = winj[pa.ioff + e]
                    w1[u] = winj[pa.ioff + h1 * hcd + e]
                    w2[u] = winj[pa.ioff + h2 * hcd + e]
                    w3[u] = winj[pa.ioff + h3 * hcd + e]
                }
                for [unroll] (u in range(8)) {
                    if (sb + uint(u) * 8u < stream_blocks) {
                        let x = v[u] * gm[u]
                        ssq += v[u] * v[u]
                        a0 += x * w0[u]
                        a1 += x * w1[u]
                        a2 += x * w2[u]
                        a3 += x * w3[u]
                        let scale = q8_lane_scale(x)
                        feed_store(0u, 0u, c * stream_blocks + sb + uint(u) * 8u, row, lane, uint(q8_quant1(x, scale.y)) & 255u, scale.x)
                    }
                }
                sb += 64u
            }
            ssq = gk_subgroup_add(ssq)
            a0 = gk_subgroup_add(a0)
            a1 = gk_subgroup_add(a1)
            a2 = gk_subgroup_add(a2)
            a3 = gk_subgroup_add(a3)
            if (lane == 0u) {
                part[warp * 8u] = ssq
                part[warp * 8u + 1u] = a0
                part[warp * 8u + 2u] = a1
                part[warp * 8u + 3u] = a2
                part[warp * 8u + 4u] = a3
            }
            barrier()
            if (tid < 5u) {   // thread q sums partial q of the eight warps
                var s = 0.0
                for [unroll] (w in range(8)) {
                    s += part[uint(w) * 8u + tid]
                }
                if (tid == 0u) {
                    sf[ss_base + row * pa.hc + c] = s
                } elif (tid - 1u < pa.hc) {
                    sf[inj_base + (row * pa.hc + (tid - 1u)) * pa.hc + c] = s
                }
            }
            barrier()
            tile += pa.nctas
        }
        grid_meet(0u)
        // pass B
        let nrg = (pa.lr + 15u) / 16u
        tile = pid
        while (tile < pa.hc * nrg) {
            let c = tile / nrg
            let m0 = (tile % nrg) * 16u
            let wa0 = pa.dblk + min(m0 + g, pa.lr - 1u) * k_blocks + c * stream_blocks
            let wb0 = pa.dblk + min(m0 + g + 8u, pa.lr - 1u) * k_blocks + c * stream_blocks
            var f : coopmatAcc_f32_16x16
            var sb = warp
            while (sb < stream_blocks) {
                var qa, qb : uint2[4]
                var sc : float2[4]
                var xv : uint4[4]
                var cs : float4[4]
                for [unroll] (u in range(4)) {
                    let bl = min(sb + uint(u) * 8u, stream_blocks - 1u)
                    qa[u] = d_quants(wa0, bl, t)
                    qb[u] = d_quants(wb0, bl, t)
                    sc[u] = float2(d_scale(wa0, bl), d_scale(wb0, bl))
                    xv[u] = sq4[(c * stream_blocks + bl) * 32u + lane]
                    cs[u] = sf4[(c * stream_blocks + bl) * 4u + t]
                }
                for [unroll] (u in range(4)) {
                    if (sb + uint(u) * 8u < stream_blocks) {
                        var a : coopmatA_s8_16x32
                        mma_frag_set(a, 0, qa[u].x)
                        mma_frag_set(a, 1, qb[u].x)
                        mma_frag_set(a, 2, qa[u].y)
                        mma_frag_set(a, 3, qb[u].y)
                        var bx : coopmatB_s8_32x16
                        mma_frag_set(bx, 0, xv[u].x)
                        mma_frag_set(bx, 1, xv[u].y)
                        mma_frag_set(bx, 2, xv[u].z)
                        mma_frag_set(bx, 3, xv[u].w)
                        var sd : coopmatAcc_s32_16x16
                        sd = coopmatMulAdd(a, bx, sd)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
                        mma_scale_acc(f, sd, sc[u], cs[u])
                    }
                }
                sb += 32u
            }
            for [unroll] (k in range(8)) {
                red[tid * 8u + uint(k)] = mma_acc_get(f, k)
            }
            barrier()
            if (warp == 0u) {
                for [unroll] (k in range(8)) {
                    var s = 0.0
                    for [unroll] (w in range(8)) {
                        s += red[(uint(w) * 32u + lane) * 8u + uint(k)]
                    }
                    let wr = m0 + mma_acc_row(lane, k)
                    let col = mma_acc_col(lane, k)
                    if (wr < pa.lr && col < pa.rows) {
                        sf[lo_base + (col * pa.hc + c) * pa.lr + wr] = s
                    }
                }
            }
            barrier()
            tile += pa.nctas
        }
        grid_meet(1u)
        // pass C
        tile = pid
        while (tile < pa.rows) {
            let col = tile
            let i0 = rms_inv(sf[ss_base + col * pa.hc] / float(pa.dim) + pa.eps, RSQRT)
            let i1 = pa.hc > 1u ? rms_inv(sf[ss_base + col * pa.hc + h1] / float(pa.dim) + pa.eps, RSQRT) : 0.0
            let i2 = pa.hc > 2u ? rms_inv(sf[ss_base + col * pa.hc + h2] / float(pa.dim) + pa.eps, RSQRT) : 0.0
            let i3 = pa.hc > 3u ? rms_inv(sf[ss_base + col * pa.hc + h3] / float(pa.dim) + pa.eps, RSQRT) : 0.0
            var bq = warp
            while (bq < lr_blocks) {
                let el = lo_base + col * pa.hc * pa.lr + bq * 32u + lane
                let lo = i0 * sf[el] + i1 * sf[el + h1 * pa.lr] + i2 * sf[el + h2 * pa.lr] + i3 * sf[el + h3 * pa.lr]
                let act = silu_f32(lo * inv_hc)
                let scale = q8_lane_scale(act)
                let q = uint(q8_quant1(act, scale.y)) & 255u
                feed_store(up_feed_base, up_scale_base, bq, col, lane, q, scale.x)
                if (u_mins()) {
                    let bsum = gk_subgroup_add(float(int(q << 24u) >> 24))
                    if (lane == 0u) {
                        sf[up_sum_base + bq * 16u + gk_feed_slot(col)] = scale.x * bsum
                    }
                }
                bq += 8u
            }
            if (pa.inj_on != 0u && tid < pa.hc) {
                let ib = inj_base + (col * pa.hc + tid) * pa.hc
                inj[col * pa.hc + tid] = i0 * sf[ib] + i1 * sf[ib + h1] + i2 * sf[ib + h2] + i3 * sf[ib + h3]
            }
            tile += pa.nctas
        }
        grid_meet(2u)
        // pass D
        if (tid < HC_MIX_ONE_ROWS_U * pa.hc) {
            sinv[tid] = rms_inv(sf[ss_base + tid] / float(pa.dim) + pa.eps, RSQRT)
        }
        barrier()
        let njg = (pa.dim + 15u) / 16u
        tile = pid
        while (tile < (njg + 1u) / 2u) {
            let jg = tile * 2u + (warp >> 2u)
            let c = warp & 3u
            if (jg < njg && c < pa.hc) {
                let m0 = c * pa.dim + jg * 16u
                let wa0 = pa.ublk + min(m0 + g, hcd - 1u) * u_row_units()
                let wb0 = pa.ublk + min(m0 + g + 8u, hcd - 1u) * u_row_units()
                // the gate's operands ride the first turn's loads
                var xn : float[8]
                for [unroll] (k in range(8)) {
                    let j = jg * 16u + mma_acc_row(lane, k)
                    let col = mma_acc_col(lane, k)
                    xn[k] = 0.0
                    if (col < pa.rows && j < pa.dim) {
                        xn[k] = (res[col * hcd + c * pa.dim + j] * sinv[col * pa.hc + c]) * wn[pa.woff + c * pa.dim + j]
                    }
                }
                var f : coopmatAcc_f32_16x16
                var blk = 0u
                while (blk < lr_blocks) {
                    var qa, qb : uint2[4]
                    var sma, smb : float2[4]
                    var xv : uint4[4]
                    var cs, xm : float4[4]
                    for [unroll] (u in range(4)) {
                        let bl = min(blk + uint(u), lr_blocks - 1u)
                        let ra = u_raw(wa0, bl, t)
                        let rb = u_raw(wb0, bl, t)
                        qa[u] = u_quants(ra, wa0, bl, t)
                        qb[u] = u_quants(rb, wb0, bl, t)
                        sma[u] = u_scale_min(ra, wa0, bl)
                        smb[u] = u_scale_min(rb, wb0, bl)
                        xv[u] = sq4[up_feed_base / 4u + bl * 32u + lane]
                        cs[u] = sf4[up_scale_base / 4u + bl * 4u + t]
                        if (u_mins()) {
                            xm[u] = sf4[up_sum_base / 4u + bl * 4u + t]
                        }
                    }
                    for [unroll] (u in range(4)) {
                        if (blk + uint(u) < lr_blocks) {
                            var a : coopmatA_s8_16x32
                            mma_frag_set(a, 0, qa[u].x)
                            mma_frag_set(a, 1, qb[u].x)
                            mma_frag_set(a, 2, qa[u].y)
                            mma_frag_set(a, 3, qb[u].y)
                            var bx : coopmatB_s8_32x16
                            mma_frag_set(bx, 0, xv[u].x)
                            mma_frag_set(bx, 1, xv[u].y)
                            mma_frag_set(bx, 2, xv[u].z)
                            mma_frag_set(bx, 3, xv[u].w)
                            var sd : coopmatAcc_s32_16x16
                            sd = coopmatMulAdd(a, bx, sd)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
                            mma_scale_acc(f, sd, float2(sma[u].x, smb[u].x), cs[u])
                            if (u_mins()) {
                                mma_acc_set(f, 0, mma_acc_get(f, 0) - sma[u].y * xm[u].x)
                                mma_acc_set(f, 1, mma_acc_get(f, 1) - sma[u].y * xm[u].y)
                                mma_acc_set(f, 2, mma_acc_get(f, 2) - smb[u].y * xm[u].x)
                                mma_acc_set(f, 3, mma_acc_get(f, 3) - smb[u].y * xm[u].y)
                                mma_acc_set(f, 4, mma_acc_get(f, 4) - sma[u].y * xm[u].z)
                                mma_acc_set(f, 5, mma_acc_get(f, 5) - sma[u].y * xm[u].w)
                                mma_acc_set(f, 6, mma_acc_get(f, 6) - smb[u].y * xm[u].z)
                                mma_acc_set(f, 7, mma_acc_get(f, 7) - smb[u].y * xm[u].w)
                            }
                        }
                    }
                    blk += 4u
                }
                for [unroll] (k in range(8)) {
                    red[tid * 8u + uint(k)] = xn[k] * sigmoid_f32(mma_acc_get(f, k))
                }
            } else {
                for [unroll] (k in range(8)) {
                    red[tid * 8u + uint(k)] = 0.0
                }
            }
            barrier()
            if (warp < 2u) {
                let jg2 = tile * 2u + warp
                for [unroll] (k in range(8)) {
                    var v = 0.0
                    for [unroll] (cc in range(4)) {
                        v += red[((warp * 4u + uint(cc)) * 32u + lane) * 8u + uint(k)]
                    }
                    let j = jg2 * 16u + mma_acc_row(lane, k)
                    let col = mma_acc_col(lane, k)
                    if (jg2 < njg && col < pa.rows && j < pa.dim) {
                        xb[col * pa.dim + j] = v * inv_hc
                    }
                }
            }
            barrier()
            tile += pa.nctas
        }
        if (tid == 0u) {
            let ticket = atomicAdd(cnt[HC_MIX_ONE_EXIT], 1u)
            if (ticket == pa.nctas - 1u) {
                cnt[0] = 0u
                cnt[1] = 0u
                cnt[2] = 0u
                cnt[HC_MIX_ONE_EXIT] = 0u
            }
        }
    }
}

//! `HcMixOneT` over a Q8_0 down plane: a block's 32 quants two 16-byte words, its f16 scale
[ |> template_struct_instance]
class template Q8DownHcMixOneT : HcMixOneT {
    @ssbo @binding = 3 @readonly @role = "weight" wdq4 : array<uint4>     //! the down plane's Q8_0 blocks as 16-byte words: block wb's at (wb * 2, wb * 2 + 1)
    @ssbo @binding = 4 @readonly @role = "weight" wdsh : array<float16>   //! ... its block scales

    def override d_quants(wrow, blk, t : uint) : uint2 => uint2(wdq4[(wrow + blk) * 2u][t], wdq4[(wrow + blk) * 2u + 1u][t])

    def override d_scale(wrow, blk : uint) : float => float(wdsh[wrow + blk])
}

//! ... and a Q8_0 up plane
[ |> template_struct_instance]
class template Q8HcMixOneT : Q8DownHcMixOneT {
    @ssbo @binding = 5 @readonly @role = "weight" wuq4 : array<uint4>
    @ssbo @binding = 6 @readonly @role = "weight" wush : array<float16>

    def override u_row_units : uint => pa.lr / 32u

    def override u_scale_min(raw : uint4; wrow, blk : uint) : float2 => float2(float(wush[wrow + blk]), 0.0)

    def override u_quants(raw : uint4; wrow, blk, t : uint) : uint2 => uint2(wuq4[(wrow + blk) * 2u][t], wuq4[(wrow + blk) * 2u + 1u][t])

    def override u_mins : bool => false
}

//! ... and a Q4_K up plane, the rows tensor leaf's reads of it (`KmRowsMmaT`, `K4RowsMmaT`): the superblocks' nibbles as
//! 16-byte words, a scale row of five words a superblock (d | dmin, the sc bytes, the mn bytes), a row whole superblocks
[ |> template_struct_instance]
class template Q8K4HcMixOneT : Q8DownHcMixOneT {
    @ssbo @binding = 5 @readonly @role = "weight" wuq4 : array<uint4>
    @ssbo @binding = 6 @readonly @role = "weight" wusu : array<uint>

    def override u_row_units : uint => pa.lr / 256u

    def override u_raw(wrow, blk, t : uint) : uint4 {
        let h = (wrow + blk / 8u) * 5u
        let q = (blk & 7u) / 4u
        return uint4(wusu[h], wusu[h + 1u + q], wusu[h + 3u + q], 0u)
    }

    def override u_scale_min(raw : uint4; wrow, blk : uint) : float2 => k4_scale_min(unpackHalf2x16(raw.x), raw.y, raw.z, blk & 7u)

    def override u_quants(raw : uint4; wrow, blk, t : uint) : uint2 {
        let w = wuq4[(wrow + blk / 8u) * 8u + (blk & 7u)][t]
        return uint2(nib_word(w, 0u), nib_word(w, 4u))
    }

    def override u_mins : bool => true
}

[cuda_dispatch(name = "hc_mix_one_q8", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuHcMixOneQ8 : Q8HcMixOneT {
    [cuda_kernel(local_size_x = 256, name = "hc_mix_one_q8_cuda")]
    def run {
        hc_mix_one_body()
    }
}

[cuda_dispatch(name = "hc_mix_one_q8_k4", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuHcMixOneQ8K4 : Q8K4HcMixOneT {
    [cuda_kernel(local_size_x = 256, name = "hc_mix_one_q8_k4_cuda")]
    def run {
        hc_mix_one_body()
    }
}

//! whether `HcMixOneT` has a stamp for a site whose down plane is in format slot `fdown` and its up plane in `fup`
def hc_mix_one_stamped(fdown, fup : int) : bool => fdown == int(KqFmt.q8) && (fup == int(KqFmt.q8) || fup == int(KqFmt.k4))

//! the stamps of a site's formats made ready, and the narrowest grid cap among them; 0 where one did not build
def hc_mix_one_grid_cap : int64 {
    return 0l if (!ensure_hc_mix_one_q8() || !ensure_hc_mix_one_q8_k4())
    return min(cud_kernel_grid_cap("hc_mix_one_q8_cuda"), cud_kernel_grid_cap("hc_mix_one_q8_k4_cuda"))
}

//! the site's launch over its twelve planes, on the stamp of its up plane's format `fup`
def hc_mix_one_enc(fup : int; var s : void?; bufs : uint64 const[12]; var pc : HcMixOneArgs; grid : int64) {
    if (fup == int(KqFmt.k4)) {
        enc_hc_mix_one_q8_k4(s, bufs, pc, grid)
    } else {
        enc_hc_mix_one_q8(s, bufs, pc, grid)
    }
}

//! The one launch over `pc.rows` rows of any count: a launch every `HC_MIX_ONE_ROWS` rows, a tile's wide rows, scatter
//! logits and block input rows bound at its first row - the three planes are a row after a row - over the feeds and the
//! counters each launch leaves as it found them
def hc_mix_one_rows_enc(fup : int; var s : void?; bufs : uint64 const[12]; var pc : HcMixOneArgs; grid : int64) {
    let rows = int64(pc.rows)
    let hc = int64(pc.hc)
    let dim = int64(pc.dim)
    var tile : uint64[12]
    for (to, from in tile, bufs) {
        to = from
    }
    each_row_tile(rows, HC_MIX_ONE_ROWS) $(row0, n) {
        pc.rows = uint(n)
        tile[0] = bufs[0] + uint64(row0 * hc * dim * 4l)
        tile[10] = bufs[10] + uint64(row0 * hc * 4l)
        tile[11] = bufs[11] + uint64(row0 * dim * 4l)
        hc_mix_one_enc(fup, s, tile, pc, grid)
    }
    pc.rows = uint(rows)
}
