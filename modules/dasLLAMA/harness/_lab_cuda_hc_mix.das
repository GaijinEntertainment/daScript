options gen2
options indenting = 4
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
options disable_auto_inline

module _lab_cuda_hc_mix shared public

//! The mixer lab's candidate (`cuda_hc_mix_lab.das`): a hyper-connection mixer site over up to sixteen rows as ONE launch

require dasllama/dasllama_lint public
require cuda/cuda_kernel public
require cuda/cuda_intrinsics
require spirv/spirv_markers
require dasllama/dasllama_cuda_common public
require dasllama/dasllama_cuda_dispatch
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_kernels_common public
require dasllama/dasllama_gpu_kernels_discrete public
require daslib/templates
require daslib/typemacro_boost
require math

struct HcMixOneArgs {
    dim : uint       //! a stream's width, whole 32-blocks
    hc : uint        //! the residual streams, four at most
    lr : uint        //! the low rank, whole 32-blocks
    rows : uint      //! the live rows, sixteen at most
    nctas : uint     //! the grid: every block is resident at once
    woff : uint      //! the site's gamma rows in wn
    ioff : uint      //! the site's scatter rows in winj
    inj_on : uint    //! the site has scatter logits (the head mixer has none)
    dblk : uint      //! the down plane's first 32-block
    ublk : uint      //! the up plane's first 32-block
    eps : float
    inv_hc : float
    stop : uint      //! the lab's knockout: the passes run, 1 to 3; 4 = the whole site less pass D's products; 9 = the meets alone; 0 = the whole site
}

let HMO_ROWS = 16u             //! the rows a product holds
let HMO_SPIN = 2000000u        //! the passes a grid wait takes before it gives up and marks `cnt[4]`

//! the scratch words a site of `dim` x `hc` at low rank `lr` takes: the down feed's and the up feed's
def hc_mix_one_words(dim, hc, lr : int64) : int64 => (hc * dim / 32l + lr / 32l) * 128l

//! ... and its scratch floats: both feeds' scales, the streams' squares, the scatter dots, the low-rank sums a stream
def hc_mix_one_floats(dim, hc, lr : int64) : int64 => (hc * dim / 32l + lr / 32l) * 16l + 16l * (hc + hc * hc + hc * lr)

//! A mixer site in one launch: the grid is `nctas` blocks, all resident, that meet three times on counters in device
//! memory; every tile stores outputs no other tile writes, so no sum crosses blocks.
//! Pass A, a tile a (row, stream): the stream under its gammas quantized into the down product's feed (the grouped norm's
//! inverse is a scalar a stream, so it multiplies the sums afterwards and the Q8_0 codes are the normed row's own), its
//! sum of squares and its scatter dots.
//! Pass B, a tile a (stream, sixteen down rows): the int8 tensor product over the stream's K, eight warps a K split.
//! Pass C, a tile a row: silu(lo / hc) under the inverse norms as Q8_0 blocks, the up product's feed, and the row's
//! scatter logits.
//! Pass D, a tile two groups of sixteen outputs by the streams: a warp multiplies its sixteen up rows by the low-rank
//! rows and gates its stream's normed elements, and the tile's first two warps store the streams' mean
[cuda_dispatch(name = "lab_hc_mix_one", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuLabHcMixOne {
    @ssbo @binding = 0 @readonly res : array<float>          //! the wide rows, [rows x hc x dim]
    @ssbo @binding = 1 @readonly wn : array<float>           //! the gamma rows
    @ssbo @binding = 2 @readonly winj : array<float>         //! the scatter rows
    @ssbo @binding = 3 @readonly wdq4 : array<uint4>         //! the down plane's Q8_0 blocks as 16-byte words
    @ssbo @binding = 4 @readonly wdsh : array<float16>       //! ... its block scales
    @ssbo @binding = 5 @readonly wuq4 : array<uint4>         //! the up plane's
    @ssbo @binding = 6 @readonly wush : array<float16>
    @ssbo @binding = 7 sq : array<uint>                      //! the feeds in the product's lane order, 128 words a 32-block: the down product's, then the up product's
    @ssbo @binding = 7 sq4 : array<uint4>
    @ssbo @binding = 8 sf : array<float>                     //! the feeds' scales (sixteen a block, in feed slots), squares [16 x hc], scatter dots [16 x hc x hc], lo [16 x hc x lr]
    @ssbo @binding = 8 sf4 : array<float4>
    @ssbo @binding = 9 cnt : array<uint>                     //! the three meets' counters, the exit's, and a stalled meet's mark
    @ssbo @binding = 10 inj : array<float>                   //! the scatter logits, [rows x hc]
    @ssbo @binding = 11 xb : array<float>                    //! the block input rows, [rows x dim]
    @kargs pa : HcMixOneArgs
    @workgroup red : float[2048]    //! a tile's accumulators or gated elements, [warp][lane][element]
    @workgroup sinv : float[64]     //! the streams' inverse norms, [16 x hc]
    @workgroup part : float[64]     //! pass A's partials, five a warp

    //! every block of the grid has stored its pass before any goes on
    def grid_sync(i : uint) {
        barrier()
        if (gl_LocalInvocationID.x == 0u) {
            atomicAdd(cnt[i], 1u)
            var n = 0u
            while (volatile_load(cnt[i]) < pa.nctas && n < HMO_SPIN) {
                n += 1u
            }
            if (n >= HMO_SPIN) {
                cnt[4] = 1u
            }
        }
        barrier()
    }

    //! the lane's Q8_0 quant of `x` in its 32-lane block, the block's scale in `d`
    def quant_lane(x : float; var d : float&) : uint {
        d = q8k_amax5(abs(x)) / 127.0
        let id = d != 0.0 ? 1.0 / d : 0.0
        return uint(int(round(x * id))) & 255u
    }

    //! the lanes' quants `q` of row `col` of 32-block `blk` into the feed at `base`, the block's scale `d` into its slot at `sbase`
    def feed_store(base, sbase, blk, col, lane, q : uint; d : float) {
        let w = q | (gk_subgroup_xor_u(q, 1u) << 8u) | (gk_subgroup_xor_u(q, 2u) << 16u) | (gk_subgroup_xor_u(q, 3u) << 24u)
        if ((lane & 3u) == 0u) {
            sq[base + blk * 128u + (4u * (col % 8u) + (lane % 16u) / 4u) * 4u + (col / 8u) * 2u + lane / 16u] = w
        }
        if (lane == 0u) {
            sf[sbase + blk * 16u + gk_feed_slot(col)] = d
        }
    }

    [cuda_kernel(local_size_x = 256, name = "lab_hc_mix_one_cuda")]
    def run {   // nolint:STYLE037,STYLE038 - one kernel: its passes share the feeds and the sums
        let pid = gl_WorkGroupID.x
        let tid = gl_LocalInvocationID.x
        let warp = tid >> 5u
        let lane = tid & 31u
        let g = lane >> 2u
        let t = lane & 3u
        let hcd = pa.hc * pa.dim
        let nbk = hcd / 32u          // K's 32-blocks
        let nbs = pa.dim / 32u       // a stream's
        let nbl = pa.lr / 32u        // the low rank's
        let fu = nbk * 128u          // the up feed's first word
        let su = nbk * 16u           // ... its scales' first float
        let ss_base = su + nbl * 16u
        let inj_base = ss_base + HMO_ROWS * pa.hc
        let lo_base = inj_base + HMO_ROWS * pa.hc * pa.hc
        // pass A
        var tile = pid
        while (tile < pa.rows * pa.hc && pa.stop != 9u) {
            let row = tile / pa.hc
            let c = tile % pa.hc
            var ssq = 0.0
            var a0 = 0.0
            var a1 = 0.0
            var a2 = 0.0
            var a3 = 0.0
            var sb = warp
            while (sb < nbs) {
                // eight of the warp's blocks a turn, their loads issued together
                var v, gm, w0, w1, w2, w3 : float[8]
                for [unroll] (u in range(8)) {
                    let e = (c * nbs + min(sb + uint(u) * 8u, nbs - 1u)) * 32u + lane
                    v[u] = res[row * hcd + e]
                    gm[u] = wn[pa.woff + e]
                    if (pa.inj_on != 0u) {
                        w0[u] = winj[pa.ioff + e]
                        w1[u] = winj[pa.ioff + min(1u, pa.hc - 1u) * hcd + e]
                        w2[u] = winj[pa.ioff + min(2u, pa.hc - 1u) * hcd + e]
                        w3[u] = winj[pa.ioff + min(3u, pa.hc - 1u) * hcd + e]
                    } else {
                        w0[u] = 0.0
                        w1[u] = 0.0
                        w2[u] = 0.0
                        w3[u] = 0.0
                    }
                }
                for [unroll] (u in range(8)) {
                    if (sb + uint(u) * 8u < nbs) {
                        let x = v[u] * gm[u]
                        ssq += v[u] * v[u]
                        a0 += x * w0[u]
                        a1 += x * w1[u]
                        a2 += x * w2[u]
                        a3 += x * w3[u]
                        var d = 0.0
                        let q = quant_lane(x, d)
                        feed_store(0u, 0u, c * nbs + sb + uint(u) * 8u, row, lane, q, d)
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
            if (tid < 5u) {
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
        grid_sync(0u)
        // pass B
        let nrg = (pa.lr + 15u) / 16u
        tile = pid
        while (tile < pa.hc * nrg && pa.stop != 1u && pa.stop != 9u) {
            let c = tile / nrg
            let m0 = (tile % nrg) * 16u
            let wa0 = pa.dblk + min(m0 + g, pa.lr - 1u) * nbk + c * nbs
            let wb0 = pa.dblk + min(m0 + g + 8u, pa.lr - 1u) * nbk + c * nbs
            var f : coopmatAcc_f32_16x16
            var sb = warp
            while (sb < nbs) {
                var qa, qb : uint2[4]
                var sc : float2[4]
                var xv : uint4[4]
                var cs : float4[4]
                for [unroll] (u in range(4)) {
                    let bl = min(sb + uint(u) * 8u, nbs - 1u)
                    qa[u] = uint2(wdq4[(wa0 + bl) * 2u][t], wdq4[(wa0 + bl) * 2u + 1u][t])
                    qb[u] = uint2(wdq4[(wb0 + bl) * 2u][t], wdq4[(wb0 + bl) * 2u + 1u][t])
                    sc[u] = float2(float(wdsh[wa0 + bl]), float(wdsh[wb0 + bl]))
                    xv[u] = sq4[(c * nbs + bl) * 32u + lane]
                    cs[u] = sf4[(c * nbs + bl) * 4u + t]
                }
                for [unroll] (u in range(4)) {
                    if (sb + uint(u) * 8u < nbs) {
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
        grid_sync(1u)
        // pass C
        tile = pid
        while (tile < pa.rows && pa.stop != 1u && pa.stop != 2u && pa.stop != 9u) {
            let col = tile
            let i0 = rms_inv(sf[ss_base + col * pa.hc] / float(pa.dim) + pa.eps, false)
            let i1 = rms_inv(sf[ss_base + col * pa.hc + min(1u, pa.hc - 1u)] / float(pa.dim) + pa.eps, false)
            let i2 = rms_inv(sf[ss_base + col * pa.hc + min(2u, pa.hc - 1u)] / float(pa.dim) + pa.eps, false)
            let i3 = rms_inv(sf[ss_base + col * pa.hc + min(3u, pa.hc - 1u)] / float(pa.dim) + pa.eps, false)
            var bq = warp
            while (bq < nbl) {
                let el = lo_base + col * pa.hc * pa.lr + bq * 32u + lane
                var lo = i0 * sf[el]
                if (pa.hc > 1u) {
                    lo += i1 * sf[el + pa.lr]
                }
                if (pa.hc > 2u) {
                    lo += i2 * sf[el + 2u * pa.lr]
                }
                if (pa.hc > 3u) {
                    lo += i3 * sf[el + 3u * pa.lr]
                }
                var d = 0.0
                let q = quant_lane(silu_f32(lo * pa.inv_hc), d)
                feed_store(fu, su, bq, col, lane, q, d)
                bq += 8u
            }
            if (pa.inj_on != 0u && tid < pa.hc) {
                let ib = inj_base + (col * pa.hc + tid) * pa.hc
                var s = i0 * sf[ib]
                if (pa.hc > 1u) {
                    s += i1 * sf[ib + 1u]
                }
                if (pa.hc > 2u) {
                    s += i2 * sf[ib + 2u]
                }
                if (pa.hc > 3u) {
                    s += i3 * sf[ib + 3u]
                }
                inj[col * pa.hc + tid] = s
            }
            tile += pa.nctas
        }
        grid_sync(2u)
        // pass D
        if (tid < HMO_ROWS * pa.hc) {
            sinv[tid] = rms_inv(sf[ss_base + tid] / float(pa.dim) + pa.eps, false)
        }
        barrier()
        let njg = (pa.dim + 15u) / 16u
        tile = pid
        while (tile < (njg + 1u) / 2u && (pa.stop == 0u || pa.stop == 4u)) {
            let jg = tile * 2u + (warp >> 2u)
            let c = warp & 3u
            if (jg < njg && c < pa.hc) {
                let m0 = c * pa.dim + jg * 16u
                let wa0 = pa.ublk + min(m0 + g, hcd - 1u) * nbl
                let wb0 = pa.ublk + min(m0 + g + 8u, hcd - 1u) * nbl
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
                while (blk < nbl && pa.stop != 4u) {
                    var qa, qb : uint2[4]
                    var sc : float2[4]
                    var xv : uint4[4]
                    var cs : float4[4]
                    for [unroll] (u in range(4)) {
                        let bl = min(blk + uint(u), nbl - 1u)
                        qa[u] = uint2(wuq4[(wa0 + bl) * 2u][t], wuq4[(wa0 + bl) * 2u + 1u][t])
                        qb[u] = uint2(wuq4[(wb0 + bl) * 2u][t], wuq4[(wb0 + bl) * 2u + 1u][t])
                        sc[u] = float2(float(wush[wa0 + bl]), float(wush[wb0 + bl]))
                        xv[u] = sq4[fu / 4u + bl * 32u + lane]
                        cs[u] = sf4[su / 4u + bl * 4u + t]
                    }
                    for [unroll] (u in range(4)) {
                        if (blk + uint(u) < nbl) {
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
                        xb[col * pa.dim + j] = v * pa.inv_hc
                    }
                }
            }
            barrier()
            tile += pa.nctas
        }
        if (tid == 0u) {
            let ticket = atomicAdd(cnt[3], 1u)
            if (ticket == pa.nctas - 1u) {
                cnt[0] = 0u
                cnt[1] = 0u
                cnt[2] = 0u
                cnt[3] = 0u
            }
        }
    }
}
