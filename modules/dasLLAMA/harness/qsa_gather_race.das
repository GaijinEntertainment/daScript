options gen2
options _dasllama_internal = true
options _function_length = 0   // the race's main is one flat ladder: the planes once, then a row count and a piece count a pair

// THE INDEXER'S GATHER ATTENTION BY ITS PIECES - the decode step's attention over a row's pick list at Flash-Next's shape (24 q
// heads over two K/V heads of 256, an f16 mirror), each row walking 2051 keys: 512 listed blocks of four cells and three tail
// cells, through the all-queries form's `QSA` stamp (`MetalSqAttnGatherF16`, `ARCHITECTURE_GPU_BATCH.md#metal-attn-all`) with
// its Q table's pass and the shipped combine. The baseline arm is the driver's pieces (`acquire_qsa`); each twin another piece
// count, held to the baseline on every row's outputs. A pair burns 150 ms of both arms, drops its first round and reports
// each arm's best of five. The rows of `ROWS` are one stream's - a verify round, every row over the same K/V planes; the rows
// of `STREAM_ROWS` are a batched step's, each row a stream over K/V planes of its own.
//
//   bin/daslang -jit modules/dasLLAMA/harness/qsa_gather_race.das

require math
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require _race_fixture

let ROWS <- [1, 2, 4, 8]
let STREAM_ROWS <- [8, 16]
let BLOCKS = 512           //! the listed blocks a row keeps: Flash-Next's top-k over its block of four
let RATIO = 4
let COUNT = 8191           //! a row's keys: 2047 whole blocks and three tail cells
let HELD_REL = 0.02

//! `count` floats of a device plane from float `first` on
def private plane_floats(buf : MetalBuffer?; first, count : int) : array<float> {
    var out : array<float>
    out |> resize(count)
    unsafe {
        memcpy(addr(out[0]), reinterpret<float?>(metal_buffer_contents(buf)) + first, int64(count) * 4l)
    }
    return <- out
}

[export]
def main : int {
    var tally_ = RaceTally()
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let sh = attn_race_shape(24, 256, 2)
        let maxr = STREAM_ROWS[length(STREAM_ROWS) - 1]
        let lw = (BLOCKS + 2 + 15) / 16 * 16
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var err = ""
        var pg = pipeline_from_source(dev, metal_sq_attn_gather_msl, metal_sq_attn_gather_msl_entry, metal_sq_attn_gather_msl_fastmath, err)
        var pq = pipeline_from_source(dev, metal_sq_attn_gather_q_msl, metal_sq_attn_gather_q_msl_entry, metal_sq_attn_gather_q_msl_fastmath, err)
        var pc = pipeline_from_source(dev, metal_sq_attn_comb_d_msl, metal_sq_attn_comb_d_msl_entry, metal_sq_attn_comb_d_msl_fastmath, err)
        if (pg == null || pq == null || pc == null) {
            print("qsa_gather_race: REFUSED: a pipeline did not build ({err})\n")
            tally(tally_, -1)
            return race_exit(tally_, "qsa_gather_race")
        }
        print("the gather attention by its pieces: {sh.heads} heads of {sh.hs} over {sh.kvh} K/V heads, {BLOCKS} listed blocks and three tail cells a row ({BLOCKS * RATIO + 3} keys)\n")
        var kh <- half_of(race_fill(maxr * COUNT * sh.kv_dim, 2, 0.5, 0.0, 7u))   //! a stream's planes a region: the one-stream rows read the first
        var vh <- half_of(race_fill(maxr * COUNT * sh.kv_dim, 3, 0.5, 0.0, 10u))
        var qf <- race_fill(maxr * sh.qstride, 1, 0.5, 0.0, 3u)
        var lst <- [for (_ in range(maxr * lw)); 0u]
        for (r in range(maxr)) {
            lst[r * lw] = uint(BLOCKS + 1)
            for (i in range(BLOCKS)) {
                lst[r * lw + 1 + i] = uint(i * 4 + r % 4)   //! ascending, a block in four
            }
            lst[r * lw + 1 + BLOCKS] = uint(COUNT / RATIO)
        }
        var bkh = metal_buffer_from(dev, uint64(long_length(kh)) * 2ul, unsafe(addr<void?>(kh[0])))
        var bvh = metal_buffer_from(dev, uint64(long_length(vh)) * 2ul, unsafe(addr<void?>(vh[0])))
        var bq = metal_buffer_from(dev, uint64(long_length(qf)) * 4ul, unsafe(addr<void?>(qf[0])))
        var bl = metal_buffer_from(dev, uint64(long_length(lst)) * 4ul, unsafe(addr<void?>(lst[0])))
        var bqh = metal_buffer_from(dev, uint64(attn_gather_q_halves(int64(maxr), int64(sh.kvh), 256l)) * 2ul, null)
        var rt <- [for (_ in range(maxr)); uint4(route_entry(0ul), route_entry(0ul), 0u, uint(COUNT))]
        var brt = metal_buffer_from(dev, uint64(maxr) * 16ul, unsafe(addr<void?>(rt[0])))
        let plane_bytes = uint64(COUNT * sh.kv_dim) * 2ul
        var rts <- [for (r in range(maxr)); uint4(route_entry(uint64(r) * plane_bytes), route_entry(uint64(r) * plane_bytes), 0u, uint(COUNT))]
        var brts = metal_buffer_from(dev, uint64(maxr) * 16ul, unsafe(addr<void?>(rts[0])))
        let part_bytes = uint64(maxr * sh.heads * 2 * 64 * 132 * 4)
        var bpart_a = metal_buffer_from(dev, part_bytes, null)
        var bpart_b = metal_buffer_from(dev, part_bytes, null)
        var by_a = metal_buffer_from(dev, uint64(maxr * sh.qd) * 4ul, null)
        var by_b = metal_buffer_from(dev, uint64(maxr * sh.qd) * 4ul, null)
        var ones <- [for (_ in range(sh.heads * 2)); 1.0]
        var bsink = metal_buffer_from(dev, uint64(sh.heads * 2 * 4), unsafe(addr<void?>(ones[0])))
        let scale = 1.0 / sqrt(float(sh.hs))
        print("arm | rows | streams | pieces | ms | base / arm | compare\n")
        for (ri in range(length(ROWS) + length(STREAM_ROWS))) {
            let own = ri >= length(ROWS)
            let nrows = own ? STREAM_ROWS[ri - length(ROWS)] : ROWS[ri]
            let nstreams = own ? nrows : 1
            var brow = own ? brts : brt
            let gp = metal_qsa_gather_pieces(int64(BLOCKS * RATIO + RATIO - 1), 64l)
            for (ap in [4l, 8l, 16l, 64l]) {
                var kag = SqAttnTileArgs(lay = 0u, layr = 0u, kstride = uint(sh.kv_dim), nheads = uint(sh.heads), kv_mul = uint(sh.kv_mul),
                    hs = uint(sh.hs), scale = scale, qstride = uint(sh.qstride), np = uint(gp), lw = uint(lw), ratio = uint(RATIO))
                var kacg = SqAttnCombDArgs(nchmax = uint(gp), nheads = uint(sh.heads * 2), hs = 128u, hass = 0u, hdiv = 2u)
                var kaa = kag
                kaa.np = uint(ap)
                var kaca = kacg
                kaca.nchmax = uint(ap)
                var tg = -1.0lf
                var ta = -1.0lf
                race_pair_ms(queue, 5, tg, ta, $(enc) {
                    enc_attn_gather_q_c_pso(enc, pq, bq, 0ul, bqh, kag, int64(sh.heads), int64(nrows))
                    enc_attn_gather16_c_pso(enc, pg, bkh, bvh, bq, bpart_a, brow, 0ul, kag, bqh, bl, gp, int64(sh.kvh), int64(nrows))
                    enc_attncombd_c_pso(enc, pc, bpart_a, by_a, 0ul, brow, 0ul, kacg, bsink, int64(sh.heads * 2), int64(nrows))
                }, $(enc) {
                    enc_attn_gather_q_c_pso(enc, pq, bq, 0ul, bqh, kaa, int64(sh.heads), int64(nrows))
                    enc_attn_gather16_c_pso(enc, pg, bkh, bvh, bq, bpart_b, brow, 0ul, kaa, bqh, bl, ap, int64(sh.kvh), int64(nrows))
                    enc_attncombd_c_pso(enc, pc, bpart_b, by_b, 0ul, brow, 0ul, kaca, bsink, int64(sh.heads * 2), int64(nrows))
                })
                var inscope got_a <- plane_floats(by_a, 0, nrows * sh.qd)
                var inscope got_b <- plane_floats(by_b, 0, nrows * sh.qd)
                let hb = held(got_b, got_a, HELD_REL)
                let region = "every row's outputs"
                print("driver | {nrows} | {nstreams} | {gp} | {tg} | | \n")
                print("pieces | {nrows} | {nstreams} | {ap} | {ta} | {tg / ta} | {compare_words(hb, "the driver's pieces", region)}\n")
                tally(tally_, hb.ok ? 2 : -1)
            }
        }
        metal_release(bkh)
        metal_release(bvh)
        metal_release(bq)
        metal_release(bl)
        metal_release(bqh)
        metal_release(brt)
        metal_release(brts)
        metal_release(bpart_a)
        metal_release(bpart_b)
        metal_release(by_a)
        metal_release(by_b)
        metal_release(bsink)
    } else {
        print("qsa_gather_race: das_metal is not built on this platform\n")
    }
    return race_exit(tally_, "qsa_gather_race")
}
