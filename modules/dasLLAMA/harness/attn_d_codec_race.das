options gen2
options _dasllama_internal = true
options _function_length = 0   // the race's main is one flat ladder: the planes once, then a depth a row

// THE FUSED DECODE ATTENTION BY K/V CODEC AT DEPTH - the shipped single-pass stamps (attn_d + the combine) timed on one
// decode step's attention of a Qwen3-30B-A3B-shaped layer (32 query heads of 128 over 4 K/V heads, two rows) at depths
// 64 to 16384, the f16 mirror against the q8_0, tq4 and nvfp4 block codecs. Every arm dispatches the shipped stamps through
// their generated builders on the race's own planes; the figure a codec earns is the bytes its K/V rows hold a key over
// its time - the slope the per-step decode trace reads as the codec's cost past 512 keys. The K/V planes are a ring of
// RING_SLABS slabs at the deepest depth, every round of a pair on the next slot of its own, so a shallow depth streams
// its rows past the device's last-level cache rather than re-reading one slab from it.
//
//   bin/daslang -jit modules/dasLLAMA/harness/attn_d_codec_race.das [-- <rows> <heads> <hs> <kv_heads>]

require math
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_common   // kv_store_row: the shipped store of a codec
require dasllama/dasllama_kv_dtype   // kv_row_bytes: a codec's bytes a row
require _race_fixture

let DEPTHS <- [64, 512, 2048, 8192, 16384]
let RING_SLABS = 8   //! slabs of the deepest depth a plane holds: 256 MiB of f16 rows a plane on the 30B shape

//! `copies` of `src` back to back
def private tiled(src : array<float>; copies : int) : array<float> {
    var out : array<float>
    out |> reserve(length(src) * copies)   // the ring's planes pass the unreserved-growth guard
    out |> resize(length(src) * copies)
    for (c in range(copies)) {
        unsafe {
            memcpy(addr(out[c * length(src)]), addr(src[0]), long_length(src) * 4l)
        }
    }
    return <- out
}

//! a K or V slab of `rows` keys a stream over `nrows` streams, every element pseudo-random in [-0.5, 0.5)
def private slab_rows(nrows, rows, kv_dim, salt : int) : array<float> => race_fill(nrows * rows * kv_dim, salt, 0.5, 0.0, uint(3 * salt + 1))

//! the rows' route table on the device: row r's K and V planes at unit `base + r * stride` of `unit` bytes (2 under f16, 1 under
//! a block codec), its capacity `cap` and its count `cnt`
def private route_buf(dev : MetalDevice?; nrows, stride, cap, cnt, base, unit : int) : MetalBuffer? {
    return route_table_buffer(dev, [for (r in range(nrows));
        RouteAt(koff = uint64(base + r * stride) * uint64(unit), voff = uint64(base + r * stride) * uint64(unit), cap = int64(cap), cnt = int64(cnt))])
}

//! the slab quantized through the shipped codec store: the rows are contiguous, so one call quantizes every block
def private slab_blocks(src : array<float>; nrow_total, kv_dim : int; dt : KVDtype) : array<uint8> {
    var out : array<uint8>
    out |> reserve(int(kv_row_bytes(dt, int64(kv_dim))) * nrow_total)
    out |> resize(int(kv_row_bytes(dt, int64(kv_dim))) * nrow_total)
    unsafe {
        kv_store_row(addr(out[0]), dt, int64(kv_dim), 0l, 0l, int64(nrow_total * kv_dim), addr(src[0]))
    }
    return <- out
}

let CODECS = fixed_array(KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4)   //! the block codecs raced against the f16 mirror, in the table's column order

//! block codec `dt`'s fused stamp over its slabs; `pso` untyped: the Apple half alone instantiates it
def private enc_attnd_codec(enc : MetalComputeEncoder?; dt : KVDtype; pso; bk, bv, bq, bpart, brt : MetalBuffer?; var ka : SqAttnDArgs;
                            heads, nsgs, nrows : int64) {
    if (dt == KVDtype.q8_0) {
        enc_attnd_q8_c_pso(enc, pso, bk, bk, bv, bv, bq, 0ul, bpart, brt, 0ul, ka, heads, nsgs, nrows)
    } elif (dt == KVDtype.tq4) {
        enc_attnd_tq4_c_pso(enc, pso, bk, bk, bv, bv, bq, 0ul, bpart, brt, 0ul, ka, heads, nsgs, nrows)
    } else {
        enc_attnd_nv4_c_pso(enc, pso, bk, bk, bv, bv, bq, 0ul, bpart, brt, 0ul, ka, heads, nsgs, nrows)
    }
}

[export]
def main {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let args <- get_command_line_arguments()
        let dims <- race_int_args(args, [2, 32, 128, 4])
        let nrows = dims[0]
        let sh = attn_race_shape(dims[1], dims[2], dims[3])
        let (heads, hs, kvh, kv_dim, kv_mul, qd, qstride) = (sh.heads, sh.hs, sh.kvh, sh.kv_dim, sh.kv_mul, sh.qd, sh.qstride)
        let maxd = DEPTHS[length(DEPTHS) - 1]
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var err = ""
        var p16 = pipeline_from_source(dev, MetalSqAttnDF16_metal_sq_attn_d_msl, MetalSqAttnDF16_metal_sq_attn_d_msl_entry, MetalSqAttnDF16_metal_sq_attn_d_msl_fastmath, err)
        var psos <- [pipeline_from_source(dev, MetalSqAttnDQ8_metal_sq_attn_d_msl, MetalSqAttnDQ8_metal_sq_attn_d_msl_entry, MetalSqAttnDQ8_metal_sq_attn_d_msl_fastmath, err),
            pipeline_from_source(dev, MetalSqAttnDTq4_metal_sq_attn_d_msl, MetalSqAttnDTq4_metal_sq_attn_d_msl_entry, MetalSqAttnDTq4_metal_sq_attn_d_msl_fastmath, err),
            pipeline_from_source(dev, MetalSqAttnDNv4_metal_sq_attn_d_msl, MetalSqAttnDNv4_metal_sq_attn_d_msl_entry, MetalSqAttnDNv4_metal_sq_attn_d_msl_fastmath, err)]
        var pc = pipeline_from_source(dev, metal_sq_attn_comb_d_msl, metal_sq_attn_comb_d_msl_entry, metal_sq_attn_comb_d_msl_fastmath, err)
        if (p16 == null || psos[0] == null || psos[1] == null || psos[2] == null || pc == null) {
            print("pso: {err}\n")
            return
        }
        print("fused decode attention by codec: {nrows} rows, {heads} heads of {hs} over {kvh} K/V heads (kv_mul {kv_mul}), kv_dim {kv_dim}, a ring of {RING_SLABS} slabs of {maxd} keys\n")
        // the planes: a ring of RING_SLABS slabs at the deepest depth; a shallower depth packs more slots into the same bytes
        var kf <- tiled(slab_rows(nrows, maxd, kv_dim, 2), RING_SLABS)
        var vf <- tiled(slab_rows(nrows, maxd, kv_dim, 3), RING_SLABS)
        var kh <- half_of(kf)
        var vh <- half_of(vf)
        var bkh = metal_buffer_from(dev, uint64(long_length(kh)) * 2ul, unsafe(addr<void?>(kh[0])))
        var bvh = metal_buffer_from(dev, uint64(long_length(vh)) * 2ul, unsafe(addr<void?>(vh[0])))
        var bks, bvs : array<MetalBuffer?>   // a codec's K and V slabs on the device, in `CODECS`' order; borrowed handles, never deleted
        bks |> reserve(length(CODECS))
        bvs |> reserve(length(CODECS))
        for (dt in CODECS) {
            var inscope kq <- slab_blocks(kf, nrows * maxd * RING_SLABS, kv_dim, dt)
            var inscope vq <- slab_blocks(vf, nrows * maxd * RING_SLABS, kv_dim, dt)
            bks |> push(metal_buffer_from(dev, uint64(long_length(kq)), unsafe(addr<void?>(kq[0]))))
            bvs |> push(metal_buffer_from(dev, uint64(long_length(vq)), unsafe(addr<void?>(vq[0]))))
        }
        var qf <- race_fill(nrows * qstride, 1, 0.5, 0.0, 3u)
        var bq = metal_buffer_from(dev, uint64(long_length(qf)) * 4ul, unsafe(addr<void?>(qf[0])))
        let nsg_max = int(attn_d_groups(int64(maxd)))
        let part_bytes = uint64(nrows) * uint64(heads) * uint64(nsg_max) * uint64(hs + 4) * 4ul
        var bpart_a = metal_buffer_from(dev, part_bytes, null)
        var bpart_b = metal_buffer_from(dev, part_bytes, null)
        var by_a = metal_buffer_from(dev, uint64(nrows) * uint64(qd) * 4ul, null)
        var by_b = metal_buffer_from(dev, uint64(nrows) * uint64(qd) * 4ul, null)
        var ones <- [for (_ in range(heads)); 1.0]
        var bsink = metal_buffer_from(dev, uint64(heads * 4), unsafe(addr<void?>(ones[0])))   // the combine's sink plane, unread with hass 0
        let scale = 1.0 / sqrt(float(hs))
        print("depth | nsgs | slots | f16 ms | q8_0 ms | tq4 ms | nvfp4 ms | f16 GB/s | q8_0 GB/s | tq4 GB/s | nvfp4 GB/s\n")
        for (depth in DEPTHS) {
            let nsgs = int(attn_d_groups(int64(depth)))
            let nslots = RING_SLABS * maxd / depth   // the ring's slots at this depth: a slot a row's region of `depth` keys
            var ka16 = SqAttnDArgs(lay = 0u, layr = 0ul, ring = 0u, kstride = uint(kv_dim), nheads = uint(heads), kv_mul = uint(kv_mul), hs = uint(hs),
                scale = scale, qstride = uint(qstride), nsgs = uint(nsgs), window = 0u, softcap = 0.0, qhs = 0u, gated = 0u)
            var kaq = ka16
            kaq.kstride = uint(kv_dim / 32)
            var kac = SqAttnCombDArgs(nchmax = uint(nsgs), nheads = uint(heads), hs = uint(hs), hass = 0u, hdiv = 1u)
            // a route table a slot: the rows' K and V bases (elements under f16, bytes under a block codec), capacity and count
            var rt16 <- [for (slot in range(nslots)); route_buf(dev, nrows, depth * kv_dim, depth, depth, slot * nrows * depth * kv_dim, 2)]
            var tf = -1.0lf
            var tq, gbq : double[3]
            let keys = double(nrows * depth)
            for (dt, ai in CODECS, count()) {
                let rowb = int(kv_row_bytes(dt, int64(kv_dim)))   // a row's bytes under the codec
                var rtq <- [for (slot in range(nslots)); route_buf(dev, nrows, depth * rowb, depth, depth, slot * nrows * depth * rowb, 1)]
                var t16 = -1.0lf
                tq[ai] = -1.0lf
                var sa = 0   // each arm walks the ring on its own count: the two arms' last rounds land on the same slot
                var sb = 0
                race_pair_ms(queue, 5, t16, tq[ai], $(enc) {
                    sa = (sa + 1) % nslots
                    enc_attnd16_c_pso(enc, p16, bkh, bvh, bq, 0ul, bpart_a, rt16[sa], 0ul, ka16, int64(heads), int64(nsgs), int64(nrows))
                    enc_attncombd_c_pso(enc, pc, bpart_a, by_a, 0ul, rt16[sa], 0ul, kac, bsink, int64(heads), int64(nrows))
                }, $(enc) {
                    sb = (sb + 1) % nslots
                    enc_attnd_codec(enc, dt, psos[ai], bks[ai], bvs[ai], bq, bpart_b, rtq[sb], kaq, int64(heads), int64(nsgs), int64(nrows))
                    enc_attncombd_c_pso(enc, pc, bpart_b, by_b, 0ul, rtq[sb], 0ul, kac, bsink, int64(heads), int64(nrows))
                })
                tf = tf < 0.0lf ? t16 : min(tf, t16)
                gbq[ai] = keys * double(rowb) * 2.0lf / 1.0e9lf / (tq[ai] / 1000.0lf)
                for (b in rtq) {
                    metal_release(b)
                }
                rtq |> clear()   // borrowed handles: cleared, never deleted
            }
            let gb16 = keys * double(kv_dim) * 2.0lf * 2.0lf / 1.0e9lf
            print("{depth} | {nsgs} | {nslots} | {tf} | {tq[0]} | {tq[1]} | {tq[2]} | {gb16 / (tf / 1000.0lf)} | {gbq[0]} | {gbq[1]} | {gbq[2]}\n")
            for (b in rt16) {
                metal_release(b)
            }
            rt16 |> clear()
        }
    } else {
        print("attn_d_codec_race: das_metal is not built on this platform\n")
    }
}
