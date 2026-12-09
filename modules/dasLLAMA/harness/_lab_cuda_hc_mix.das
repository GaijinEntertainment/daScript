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
    lr : uint        //! the low rank, whole 32-blocks, 512 at most
    rows : uint      //! the live rows, sixteen at most
    nctas : uint     //! the grid: every block is resident at once, so at most a block an SM
    woff : uint      //! the site's gamma rows in wn
    ioff : uint      //! the site's scatter rows in winj
    inj_on : uint    //! the site has scatter logits (the head mixer has none)
    dblk : uint      //! the down plane's first 32-block
    ublk : uint      //! the up plane's first 32-block
    kb : uint        //! the 32-blocks of K a down tile walks: 1, 2, 4 or 8, a divisor of a stream's blocks
    eps : float
    inv_hc : float
    stop : uint      //! the lab's knockout: 1 = the zeroing and the meets alone, 2 = with pass 1, 3 = with pass 2's staged rows, 0 = the whole site
}

let HMO_ROWS = 16u             //! the rows a product holds
let HMO_SPIN = 2000000u        //! the passes a grid wait takes before it gives up and marks `cnt[3]`

//! A mixer site in one launch: the grid is `nctas` blocks, all resident, that meet twice on a counter in device memory.
//! Pass 1 walks K in tiles of `kb` 32-blocks by eight groups of sixteen down rows: a warp quantizes one block of the
//! streams under their gammas (the grouped norm's inverse is a scalar a stream, so it multiplies the sums afterwards and
//! the Q8_0 codes are the normed rows' own), adds the block's sum of squares and scatter dots to the row's accumulators,
//! and every warp multiplies its sixteen down rows by the tile's blocks on the int8 tensor product, its sums added a stream.
//! Pass 2 holds silu(lo / hc) of every row as Q8_0 blocks in shared memory and walks the output in tiles of two groups of
//! sixteen elements by the streams: a warp multiplies its sixteen up rows by the low-rank rows and gates its stream's
//! normed elements, and the tile's first two warps store the streams' mean
[cuda_dispatch(name = "lab_hc_mix_one", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuLabHcMixOne {
    @ssbo @binding = 0 @readonly res : array<float>          //! the wide rows, [rows x hc x dim]
    @ssbo @binding = 1 @readonly wn : array<float>           //! the gamma rows
    @ssbo @binding = 2 @readonly winj : array<float>         //! the scatter rows
    @ssbo @binding = 3 @readonly wdq4 : array<uint4>         //! the down plane's Q8_0 blocks as 16-byte words
    @ssbo @binding = 4 @readonly wdsh : array<float16>       //! ... its block scales
    @ssbo @binding = 5 @readonly wuq4 : array<uint4>         //! the up plane's
    @ssbo @binding = 6 @readonly wush : array<float16>
    @ssbo @binding = 7 acc : array<float>                    //! the accumulators: lo [16 x hc x lr], squares [16 x hc], scatter dots [16 x hc x hc]
    @ssbo @binding = 8 cnt : array<uint>                     //! the two meets' counters and the exit's
    @ssbo @binding = 9 inj : array<float>                    //! the scatter logits, [rows x hc]
    @ssbo @binding = 10 xb : array<float>                    //! the block input rows, [rows x dim]
    @kargs pa : HcMixOneArgs
    @workgroup stq : uint[2048]     //! the staged feed, a 32-block 128 words in the product's lane order
    @workgroup sts : float[256]     //! ... its scales, sixteen rows a block
    @workgroup sinv : float[64]     //! the streams' inverse norms, [16 x hc]
    @workgroup smix : float[2048]   //! a tile's gated elements, [warp][lane][element]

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
                cnt[3] = 1u
            }
        }
        barrier()
    }

    //! the lane's sixteen rows' quants of one element, four rows a word, into the staged block `sb` in the product's lane order
    def stage_words(sb, lane : uint; pk0, pk1, pk2, pk3 : uint) {
        for [unroll] (i in range(4)) {
            let own = i == 0 ? pk0 : (i == 1 ? pk1 : (i == 2 ? pk2 : pk3))
            let x1 = gk_subgroup_xor_u(own, 1u)
            let x2 = gk_subgroup_xor_u(own, 2u)
            let x3 = gk_subgroup_xor_u(own, 3u)
            for [unroll] (j in range(4)) {
                let c = uint(i * 4 + j)
                let sh = uint(j * 8)
                let w = ((own >> sh) & 255u) | (((x1 >> sh) & 255u) << 8u) | (((x2 >> sh) & 255u) << 16u) | (((x3 >> sh) & 255u) << 24u)
                if ((lane & 3u) == 0u) {
                    stq[sb * 128u + (4u * (c % 8u) + (lane % 16u) / 4u) * 4u + (c / 8u) * 2u + lane / 16u] = w
                }
            }
        }
    }

    [cuda_kernel(local_size_x = 256, name = "lab_hc_mix_one_cuda")]
    def run {   // nolint:STYLE037,STYLE038 - one kernel: its passes share the staged feed and the accumulators
        let pid = gl_WorkGroupID.x
        let tid = gl_LocalInvocationID.x
        let warp = tid >> 5u
        let lane = tid & 31u
        let g = lane >> 2u
        let t = lane & 3u
        let hcd = pa.hc * pa.dim
        let ss_base = HMO_ROWS * pa.hc * pa.lr
        let inj_base = ss_base + HMO_ROWS * pa.hc
        let nacc = inj_base + HMO_ROWS * pa.hc * pa.hc
        var z = pid * 256u + tid
        while (z < nacc) {
            acc[z] = 0.0
            z += pa.nctas * 256u
        }
        grid_sync(0u)
        let nbk = hcd / 32u
        let nrg = (pa.lr + 15u) / 16u
        let nro = (nrg + 7u) / 8u
        let nta = (nbk / pa.kb) * nro
        var tile = pid
        while (tile < nta && pa.stop != 1u) {
            let kc = tile / nro
            let ro = tile % nro
            let b0 = kc * pa.kb
            let c = (b0 * 32u) / pa.dim
            if (warp < pa.kb) {
                let e = (b0 + warp) * 32u + lane
                let gm = wn[pa.woff + e]
                var wj0 = 0.0
                var wj1 = 0.0
                var wj2 = 0.0
                var wj3 = 0.0
                if (pa.inj_on != 0u && ro == 0u) {
                    wj0 = winj[pa.ioff + e]
                    wj1 = winj[pa.ioff + min(1u, pa.hc - 1u) * hcd + e]
                    wj2 = winj[pa.ioff + min(2u, pa.hc - 1u) * hcd + e]
                    wj3 = winj[pa.ioff + min(3u, pa.hc - 1u) * hcd + e]
                }
                var pk0 = 0u
                var pk1 = 0u
                var pk2 = 0u
                var pk3 = 0u
                for [unroll] (r in range(16)) {
                    var v = 0.0
                    if (uint(r) < pa.rows) {
                        v = res[uint(r) * hcd + e]
                    }
                    let x = v * gm
                    if (ro == 0u && uint(r) < pa.rows) {
                        // a row's five sums go out on two lanes, so no lane chains more than three adds
                        let ss = gk_subgroup_add(v * v)
                        let p0 = gk_subgroup_add(x * wj0)
                        let p1 = gk_subgroup_add(x * wj1)
                        let p2 = gk_subgroup_add(x * wj2)
                        let p3 = gk_subgroup_add(x * wj3)
                        let ib = inj_base + uint(r) * pa.hc * pa.hc + c
                        if (lane == uint(r)) {
                            atomicAdd(acc[ss_base + uint(r) * pa.hc + c], ss)
                            if (pa.inj_on != 0u && pa.hc > 1u) {
                                atomicAdd(acc[ib + pa.hc], p1)
                            }
                            if (pa.inj_on != 0u && pa.hc > 3u) {
                                atomicAdd(acc[ib + 3u * pa.hc], p3)
                            }
                        }
                        if (lane == uint(16 + r) && pa.inj_on != 0u) {
                            atomicAdd(acc[ib], p0)
                            if (pa.hc > 2u) {
                                atomicAdd(acc[ib + 2u * pa.hc], p2)
                            }
                        }
                    }
                    let d = q8k_amax5(abs(x)) / 127.0
                    let id = d != 0.0 ? 1.0 / d : 0.0
                    let q = uint(int(round(x * id))) & 255u
                    if (r < 4) {
                        pk0 |= q << uint(r * 8)
                    } elif (r < 8) {
                        pk1 |= q << uint((r - 4) * 8)
                    } elif (r < 12) {
                        pk2 |= q << uint((r - 8) * 8)
                    } else {
                        pk3 |= q << uint((r - 12) * 8)
                    }
                    if (lane == 0u) {
                        sts[warp * 16u + uint(r)] = d
                    }
                }
                stage_words(warp, lane, pk0, pk1, pk2, pk3)
            }
            barrier()
            let rg = ro * 8u + warp
            if (rg < nrg) {
                let m0 = rg * 16u
                let wa0 = pa.dblk + min(m0 + g, pa.lr - 1u) * nbk
                let wb0 = pa.dblk + min(m0 + g + 8u, pa.lr - 1u) * nbk
                var f : coopmatAcc_f32_16x16
                var bb = 0u
                while (bb < pa.kb) {
                    // four blocks a turn, their loads issued together ahead of the products
                    var qa, qb : uint2[4]
                    var sc : float2[4]
                    for [unroll] (u in range(4)) {
                        let blk = b0 + min(bb + uint(u), pa.kb - 1u)
                        qa[u] = uint2(wdq4[(wa0 + blk) * 2u][t], wdq4[(wa0 + blk) * 2u + 1u][t])
                        qb[u] = uint2(wdq4[(wb0 + blk) * 2u][t], wdq4[(wb0 + blk) * 2u + 1u][t])
                        sc[u] = float2(float(wdsh[wa0 + blk]), float(wdsh[wb0 + blk]))
                    }
                    for [unroll] (u in range(4)) {
                        if (bb + uint(u) < pa.kb) {
                            var a : coopmatA_s8_16x32
                            mma_frag_set(a, 0, qa[u].x)
                            mma_frag_set(a, 1, qb[u].x)
                            mma_frag_set(a, 2, qa[u].y)
                            mma_frag_set(a, 3, qb[u].y)
                            var bx : coopmatB_s8_32x16
                            let fb = (bb + uint(u)) * 128u + lane * 4u
                            mma_frag_set(bx, 0, stq[fb])
                            mma_frag_set(bx, 1, stq[fb + 1u])
                            mma_frag_set(bx, 2, stq[fb + 2u])
                            mma_frag_set(bx, 3, stq[fb + 3u])
                            let sb = (bb + uint(u)) * 16u + t * 2u
                            let cs = float4(sts[sb], sts[sb + 1u], sts[sb + 8u], sts[sb + 9u])
                            var sd : coopmatAcc_s32_16x16
                            sd = coopmatMulAdd(a, bx, sd)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
                            mma_scale_acc(f, sd, sc[u], cs)
                        }
                    }
                    bb += 4u
                }
                for [unroll] (k in range(8)) {
                    let wr = m0 + mma_acc_row(lane, k)
                    let col = mma_acc_col(lane, k)
                    if (wr < pa.lr && col < pa.rows) {
                        atomicAdd(acc[(col * pa.hc + c) * pa.lr + wr], mma_acc_get(f, k))
                    }
                }
            }
            barrier()
            tile += pa.nctas
        }
        grid_sync(1u)
        if (tid < HMO_ROWS * pa.hc) {
            sinv[tid] = rms_inv(acc[ss_base + tid] / float(pa.dim) + pa.eps, false)
        }
        barrier()
        let nbl = pa.lr / 32u
        var bq = warp
        while (bq < nbl && (pa.stop == 0u || pa.stop == 3u)) {
            let el = bq * 32u + lane
            var pk0 = 0u
            var pk1 = 0u
            var pk2 = 0u
            var pk3 = 0u
            for [unroll] (r in range(16)) {
                var lo = 0.0
                for [unroll] (cc in range(4)) {
                    if (uint(cc) < pa.hc && uint(r) < pa.rows) {
                        lo += sinv[uint(r) * pa.hc + uint(cc)] * acc[(uint(r) * pa.hc + uint(cc)) * pa.lr + el]
                    }
                }
                let x = uint(r) < pa.rows ? silu_f32(lo * pa.inv_hc) : 0.0
                let d = q8k_amax5(abs(x)) / 127.0
                let id = d != 0.0 ? 1.0 / d : 0.0
                let q = uint(int(round(x * id))) & 255u
                if (r < 4) {
                    pk0 |= q << uint(r * 8)
                } elif (r < 8) {
                    pk1 |= q << uint((r - 4) * 8)
                } elif (r < 12) {
                    pk2 |= q << uint((r - 8) * 8)
                } else {
                    pk3 |= q << uint((r - 12) * 8)
                }
                if (lane == 0u) {
                    sts[bq * 16u + uint(r)] = d
                }
            }
            stage_words(bq, lane, pk0, pk1, pk2, pk3)
            bq += 8u
        }
        if (pid == 0u && pa.inj_on != 0u && tid < pa.rows * pa.hc) {
            let row = tid / pa.hc
            let j = tid % pa.hc
            var s = 0.0
            for [unroll] (cc in range(4)) {
                if (uint(cc) < pa.hc) {
                    s += sinv[row * pa.hc + uint(cc)] * acc[inj_base + (row * pa.hc + j) * pa.hc + uint(cc)]
                }
            }
            inj[tid] = s
        }
        barrier()
        let njg = (pa.dim + 15u) / 16u
        let ntb = (njg + 1u) / 2u
        tile = pid
        while (tile < ntb && pa.stop == 0u) {
            let jg = tile * 2u + (warp >> 2u)
            let c = warp & 3u
            if (jg < njg && c < pa.hc) {
                let m0 = c * pa.dim + jg * 16u
                let wa0 = pa.ublk + min(m0 + g, hcd - 1u) * nbl
                let wb0 = pa.ublk + min(m0 + g + 8u, hcd - 1u) * nbl
                var f : coopmatAcc_f32_16x16
                var blk = 0u
                while (blk < nbl) {
                    var qa, qb : uint2[4]
                    var sc : float2[4]
                    for [unroll] (u in range(4)) {
                        let bl = min(blk + uint(u), nbl - 1u)
                        qa[u] = uint2(wuq4[(wa0 + bl) * 2u][t], wuq4[(wa0 + bl) * 2u + 1u][t])
                        qb[u] = uint2(wuq4[(wb0 + bl) * 2u][t], wuq4[(wb0 + bl) * 2u + 1u][t])
                        sc[u] = float2(float(wush[wa0 + bl]), float(wush[wb0 + bl]))
                    }
                    for [unroll] (u in range(4)) {
                        if (blk + uint(u) < nbl) {
                            var a : coopmatA_s8_16x32
                            mma_frag_set(a, 0, qa[u].x)
                            mma_frag_set(a, 1, qb[u].x)
                            mma_frag_set(a, 2, qa[u].y)
                            mma_frag_set(a, 3, qb[u].y)
                            var bx : coopmatB_s8_32x16
                            let fb = (blk + uint(u)) * 128u + lane * 4u
                            mma_frag_set(bx, 0, stq[fb])
                            mma_frag_set(bx, 1, stq[fb + 1u])
                            mma_frag_set(bx, 2, stq[fb + 2u])
                            mma_frag_set(bx, 3, stq[fb + 3u])
                            let sb = (blk + uint(u)) * 16u + t * 2u
                            let cs = float4(sts[sb], sts[sb + 1u], sts[sb + 8u], sts[sb + 9u])
                            var sd : coopmatAcc_s32_16x16
                            sd = coopmatMulAdd(a, bx, sd)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
                            mma_scale_acc(f, sd, sc[u], cs)
                        }
                    }
                    blk += 4u
                }
                for [unroll] (k in range(8)) {
                    let j = jg * 16u + mma_acc_row(lane, k)
                    let col = mma_acc_col(lane, k)
                    var val = 0.0
                    if (col < pa.rows && j < pa.dim) {
                        let x = (res[col * hcd + c * pa.dim + j] * sinv[col * pa.hc + c]) * wn[pa.woff + c * pa.dim + j]
                        val = x * sigmoid_f32(mma_acc_get(f, k))
                    }
                    smix[tid * 8u + uint(k)] = val
                }
            } else {
                for [unroll] (k in range(8)) {
                    smix[tid * 8u + uint(k)] = 0.0
                }
            }
            barrier()
            if (warp < 2u) {
                let jg2 = tile * 2u + warp
                for [unroll] (k in range(8)) {
                    var v = 0.0
                    for [unroll] (cc in range(4)) {
                        v += smix[((warp * 4u + uint(cc)) * 32u + lane) * 8u + uint(k)]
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
            let ticket = atomicAdd(cnt[2], 1u)
            if (ticket == pa.nctas - 1u) {
                cnt[0] = 0u
                cnt[1] = 0u
                cnt[2] = 0u
            }
        }
    }
}
