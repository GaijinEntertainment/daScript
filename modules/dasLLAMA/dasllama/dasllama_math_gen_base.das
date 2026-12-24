options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_base shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_math
require daslib/tune public  // PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_convert
require daslib/jobque_boost public
require dasllama/dasllama_par

//! the tokens one amx bf16 tile call covers
def amx_bf16_tile_tokens() : int64 => 32l

//! One bf16 walk over row groups [ub, ue) and tokens [tb0, tend) in blocks of `tb` tokens: a whole tile unit of `ngr` groups builds its panel once a block (`panel`) and runs the tile `ts` tokens at a time (`tile`);
//! a block's token tail and a group tail short of the unit go four tokens at a time to the vector tile (`tile4`, one group a call), then a token at a time to the rows core (`rows`, over `gn` groups).
def bf16_walk(ub, ue, ngr, tb0, tend, tb, ts : int64; panel : block<(g : int64) : void>;
              tile : block<(g, tk : int64) : void>; tile4 : block<(g, tk : int64) : void>;
              rows : block<(g, gn, tk : int64) : void>) {
    var t0 = tb0
    while (t0 < tend) {
        let tbe = min(t0 + tb, tend)
        let tbs = t0 + ((tbe - t0) / ts) * ts
        var g = ub
        while (g < ue) {
            let gn = min(ngr, ue - g)
            var tk = t0
            if (tk < tbs && gn == ngr) {
                invoke(panel, g)
                while (tk < tbs) {
                    invoke(tile, g, tk)
                    tk += ts
                }
            }
            while (tk + 4l <= tbe) {
                for (gi in range64(g, g + gn)) {
                    invoke(tile4, gi, tk)
                }
                tk += 4l
            }
            while (tk < tbe) {
                invoke(rows, g, gn, tk)
                tk++
            }
            g += gn
        }
        t0 += tb
    }
}

//! the tile units `ng` row groups make at `form` groups a unit, the last one short where `form` does not divide `ng`
def bf16_units(ng, form : int64) : int => int((ng + form - 1l) / form)

//! the first row group of tile unit `u`, `ng` for the unit past the last
def bf16_unit_group(u : int; form, ng : int64) : int => int(min(int64(u) * form, ng))

//! bf16 round-to-nearest-even of an f32 bit pattern; the operands are finite products, a NaN payload is not preserved
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#jit-partition-inlining")]
def bf16_bits(f : auto) : uint16 {
    let v : float = f
    let u = unsafe(reinterpret<uint>(v))
    return uint16((u + 0x7FFFu + ((u >> 16u) & 1u)) >> 16u)
}

//! the 64-byte boundary at or after a bf16 plane pointer; the plane carries 32 spare elements for it
def bf16_align64(var p : uint16?) : uint16? => unsafe(p + ((32l - (int64(intptr(p) >> 1ul) & 31l)) & 31l))

var private @scratch @exact_size g_kq_xbf16 : array<uint16>
var private @scratch @exact_size g_walk_panel : array<uint8>

//! the batch walk's panels in the calling context's scratch - one of `bytes` per dispatch slot, each on a cache line with a line to spare; slot s starts at `base + s * stride`
def walk_panels(bytes : int64) : tuple<base : uint8?; stride : int64> {
    let stride = round_up(bytes, 64l) + 64l
    g_walk_panel |> overwrite_resize(stride * int64(get_dispatch_slot_bound()) + 64l)
    unsafe {
        var p = addr(g_walk_panel[0])
        p += int64((64ul - (intptr(p) & 63ul)) & 63ul)
        return (base = p, stride = stride)
    }
}

//! one bf16 panel of `ngr` row groups, in bytes
def bf16_panel_bytes(n, ngr : int64) : int64 => ngr * 16l * n * 2l

//! the activation plane as bf16 bits in the 64-aligned scratch: token t's element i is `x[t * n + i]`
//! times its block scale `xsp[t * nblk + i / bsz]`, or the element itself under a null `xsp`
def xbf16_build(xqp : auto const?; xsp : float const?; n, ntok, bsz : int64) : uint8 const? {
    let nblk = n / bsz
    g_kq_xbf16 |> overwrite_resize(ntok * n + 32l)
    unsafe {
        var hx = bf16_align64(addr(g_kq_xbf16[0]))
        let jobs = is_job_que_available() ? int(min(ntok, 16l)) : 1
        maybe_parallel_for(0, int(ntok), jobs) $(tb, te) {
            unsafe {
                for (t in range(tb, te)) {
                    let xrow = xqp + int64(t) * n
                    let srow = xsp + int64(t) * nblk
                    var hrow = hx + int64(t) * n
                    for (bi in range64(nblk)) {
                        let s = xsp == null ? 1.0 : srow[bi]
                        for (i in range64(bi * bsz, bi * bsz + bsz)) {
                            hrow[i] = bf16_bits(float(xrow[i]) * s)
                        }
                    }
                }
            }
        }
        return reinterpret<uint8 const?>(hx)
    }
}

//! The batch GEMM over an f16 weight plane [d x n]: Y [ntok x d] token-major. Each lane widens a four-row group of the
//! plane into its walk panel and runs the f32 tile and the f32 `dot` over it, so every output is the f32 batch walk's over
//! the widened plane - the widen is exact - and the plane is read at half the bytes.
[hot_path, arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#f32-batch-tile-lattice")]
def matmul_f16_batch(var yp : float?; wp : uint16 const?; xp : float const?; n, d, ntok : int64) {
    let row_tiles = int((d + 3l) / 4l)
    let rch = matmul_chunks(row_tiles, get_q8_batch_chunks_per_job(), n * d * ntok)
    let fit = min(get_q8_l2_budget(), get_f32_batch_x_block()) / max(n * 4l, 1l)
    let x_block_tok = clamp((fit / 4l) * 4l, 4l, max(ntok, 4l))
    var panels = walk_panels(4l * n * 4l)
    var pbase = panels.base
    let pstride = panels.stride
    var myp = yp
    maybe_parallel_for_indexed(0, row_tiles, rch) $(slot, rb, re) {
        unsafe {
            f16_tile_block(myp, wp, xp, n, d, int64(rb) * 4l, min(int64(re) * 4l, d), ntok, x_block_tok, reinterpret<float?>(pbase + int64(slot) * pstride))
        }
    }
}

//! rows [r0, r1) by every token in token blocks of `x_block_tok`, one lane: per block, each four-row group widened into
//! `pan` once, then the f32 tile over whole four-token tiles and the f32 `dot` over the tails
[unsafe_deref, hint(noalias = yp, noalias = wp, noalias = xp, noalias = pan)]
def private f16_tile_block(var yp : float?; wp : uint16 const?; xp : float const?; n, d, r0, r1, ntok, x_block_tok : int64; var pan : float?) {
    var tbeg = 0l
    while (tbeg < ntok) {
        let tend = min(tbeg + x_block_tok, ntok)
        let t4 = tbeg + ((tend - tbeg) / 4l) * 4l
        var i = r0
        while (i < r1) {
            let g = min(4l, r1 - i)
            unsafe {
                cvt_f16_to_f32(pan, wp + i * n, g * n)
                let tiled = g == 4l ? t4 : tbeg
                var tk = tbeg
                while (tk < tiled) {
                    f32_batch_tile(yp + tk * d + i, pan, xp + tk * n, n, d)
                    tk += 4l
                }
                for (q in range64(g)) {
                    for (t in range64(tiled, tend)) {
                        yp[t * d + i + q] = dot(pan + q * n, xp + t * n, n)
                    }
                }
            }
            i += 4l
        }
        tbeg = tend
    }
}

//! the bf16 walk's token block: the knob or the floor, whichever is larger, in whole tiles and under no L2 clamp - the walk builds a row group's panel once per block, so a block the clamp cuts pays a second panel and a token tail
def bf16_token_block() : int64 {
    let ts = amx_bf16_tile_tokens()
    return (max(g_q8_token_block, bf16_token_block_floor()) / ts) * ts
}
