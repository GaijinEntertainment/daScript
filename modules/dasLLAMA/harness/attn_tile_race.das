options gen2
options _dasllama_internal = true
options _function_length = 0   // the race's main is one flat ladder: the planes once, then a row count and a depth a pair of rows

// THE STEP'S ATTENTION AT DEPTH, FUSED AGAINST TILE - the two forms a decode or verify step's full-context layer can take
// (`ARCHITECTURE_GPU_BATCH.md#metal-attn-tile`), each with the shipped combine, on `rows` rows of one stream, each a key
// deeper than the last and none on a whole 64-key step, over an f16 mirror: ROWS x DEPTHS in one process, so both sides
// of the far count are timed side by side at every row count. The baseline arm is `fused` (`MetalSqAttnD*F16`); `tile` is
// `MetalSqAttnTileF16`, or `tile-packed` (`MetalSqAttnTilePkF16`) where a K/V head's q heads are no multiple of eight or
// the trailing `pack` asks. The compare region is the deepest row's output, every head: `fused` is held to a CPU softmax
// attention over the same halves, the tile arm to `fused`. Both arms dispatch the shipped stamps through their generated
// builders on the race's own planes; the K/V planes hold the deepest depth once, and a shallower depth walks them a slot a
// round, each arm on its own count, so its rows stream past the device's last-level cache. A pair burns 150 ms of both
// arms, drops its first round and reports each arm's best of five.
//
//   bin/daslang -jit modules/dasLLAMA/harness/attn_tile_race.das [-- <heads> <hs> <kv_heads> [pack]]

require math
require strings
require daslib/fio
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require _race_fixture

let DEPTHS <- [2048, 4096, 8192, 16384, 32768, 65536, 131072]
let ROWS <- [1, 2, 3, 4, 8]
let HELD_REL = 0.02      //! the compare region's bound, of its largest reference element
let TAIL_SHY = 7         //! the keys the deepest row stops short of its slot: every row ends inside a step

//! row `cnt - 1`'s attention over keys `[0, cnt)` of a slot at element `base`, every head: softmax(q K^T x scale) V on the halves
def private cpu_attn(q : array<float>; qoff : int; kh, vh : array<float16>; base, cnt : int; sh : AttnRaceShape) : array<float> {
    var out : array<float>
    out |> resize(sh.qd)
    var p : array<float>
    p |> resize(cnt)
    let scale = 1.0 / sqrt(float(sh.hs))
    for (h in range(sh.heads)) {
        let kvo = (h / sh.kv_mul) * sh.hs
        var top = -3.0e38
        for (j in range(cnt)) {
            var dot = 0.0
            let kr = base + j * sh.kv_dim + kvo
            for (d in range(sh.hs)) {
                dot += q[qoff + h * sh.hs + d] * float(kh[kr + d])
            }
            p[j] = dot * scale
            top = max(top, p[j])
        }
        var sum = 0.0
        for (j in range(cnt)) {
            p[j] = exp(p[j] - top)
            sum += p[j]
        }
        for (j in range(cnt)) {
            let w = p[j] / sum
            let vr = base + j * sh.kv_dim + kvo
            for (d in range(sh.hs)) {
                out[h * sh.hs + d] += w * float(vh[vr + d])
            }
        }
    }
    delete p
    return <- out
}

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
def main : int {   // nolint:STYLE037 - one race sweep: shapes x depths x arms share the buffers and PSOs to the release tail
    var tally_ = RaceTally()
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let argv <- get_command_line_arguments()
        var inscope args <- [for (a in argv); a; where a != "pack" && !starts_with(a, "cut") && a != "one" && a != "whole" && a != "planar" && a != "nocomb" && a != "deep" && a != "lazy" && a != "idx32" && a != "base64" && a != "frag" && !starts_with(a, "pcap") && !starts_with(a, "tcap") && !starts_with(a, "row")]
        let asked = find_index(argv, "pack") >= 0
        var cut = 0   //! the prototype's stage knockout (`cut<N>`), and `one`: 1 and 8 rows at 32768 keys alone
        for (a in argv) {
            if (starts_with(a, "cut")) {
                cut = to_int(slice(a, 3))
            }
        }
        let one = find_index(argv, "one") >= 0
        let whole = find_index(argv, "whole") >= 0   //! the prototype's tile-a-simdgroup form: 128 threads a threadgroup
        let planar = find_index(argv, "planar") >= 0   //! the prototype over planes a K/V head (a slot's heads one after another)
        let nocomb = find_index(argv, "nocomb") >= 0   //! the prototype's kernel alone, no combine after it
        let deep = find_index(argv, "deep") >= 0       //! eight rows at 65536 and 131072 keys alone
        let lazy = find_index(argv, "lazy") >= 0       //! the prototype's lagging softmax reference
        let frag = find_index(argv, "frag") >= 0       //! the prototype's sums in 16 x 16 x 16 register fragments
        let idx32 = find_index(argv, "idx32") >= 0     //! the prototype's K/V addresses in 32 bits (64-bit as written)
        let base64 = find_index(argv, "base64") >= 0   //! ... or the slice's pointer in 64 bits once, the walk inside it in 32
        var pcap = 128                                  //! the prototype's piece cap (`pcap<N>`, with `nocomb`: the combine reads 128 at most)
        var deep_rows = 8                               //! the deep pair's rows (`row<N>`)
        for (a in argv) {
            if (starts_with(a, "row")) {
                deep_rows = to_int(slice(a, 3))
            }
        }
        var tcap = 128                                  //! the tile arm's pieces at depth (`tcap<N>`, 128 at most)
        for (a in argv) {
            if (starts_with(a, "pcap")) {
                pcap = to_int(slice(a, 4))
            }
            if (starts_with(a, "tcap")) {
                tcap = to_int(slice(a, 4))
            }
        }
        let dims <- race_int_args(args, [8, 512, 1])   // gemma-4-E2B's full-context layer
        let sh = attn_race_shape(dims[0], dims[1], dims[2])
        let pack = asked || sh.kv_mul % 8 != 0
        if (!attn_tile_layer_ok(int64(sh.hs), int64(sh.kv_mul), 0u, 0u, pack)) {
            print("attn_tile_race: no {pack ? "packed " : ""}tile stamp serves {sh.heads} heads of {sh.hs} over {sh.kvh} K/V heads\n")
            return race_exit(tally_, "attn_tile_race")
        }
        let arm = pack ? "tile-packed" : "tile"
        let halves = int(attn_d_halves(int64(sh.hs)))
        let maxd = DEPTHS[length(DEPTHS) - 1]
        let maxr = ROWS[length(ROWS) - 1]
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var err = ""
        var pd = (sh.hs == 512 ? pipeline_from_source(dev, MetalSqAttnDXF16_metal_sq_attn_d_msl, MetalSqAttnDXF16_metal_sq_attn_d_msl_entry, MetalSqAttnDXF16_metal_sq_attn_d_msl_fastmath, err)
            : sh.hs == 256 ? pipeline_from_source(dev, MetalSqAttnDWF16_metal_sq_attn_d_msl, MetalSqAttnDWF16_metal_sq_attn_d_msl_entry, MetalSqAttnDWF16_metal_sq_attn_d_msl_fastmath, err)
            : pipeline_from_source(dev, MetalSqAttnDF16_metal_sq_attn_d_msl, MetalSqAttnDF16_metal_sq_attn_d_msl_entry, MetalSqAttnDF16_metal_sq_attn_d_msl_fastmath, err))
        var pt = (pack ? pipeline_from_source(dev, metal_sq_attn_tile_pk_msl, metal_sq_attn_tile_pk_msl_entry, metal_sq_attn_tile_pk_msl_fastmath, err)
            : pipeline_from_source(dev, metal_sq_attn_tile_msl, metal_sq_attn_tile_msl_entry, metal_sq_attn_tile_msl_fastmath, err))
        var pc = pipeline_from_source(dev, metal_sq_attn_comb_d_msl, metal_sq_attn_comb_d_msl_entry, metal_sq_attn_comb_d_msl_fastmath, err)
        //! the all-queries prototype (`attn_all.metal`): a head of 256 under eight q heads a K/V head
        var pall : MetalComputePipeline?
        if (sh.hs == 256 && sh.kv_mul == 8) {
            var aerr = ""
            pall = pipeline_from_source(dev, "#define CUT {cut}\n{whole ? "#define WHOLE 1\n" : ""}{planar ? "#define PLANAR 1\n" : ""}{lazy ? "#define LAZY 1\n" : ""}{frag ? "#define FRAG 1\n" : ""}{idx32 ? "#define IDX32 1\n" : ""}{base64 ? "#define BASE64 1\n" : ""}#define PCAP {pcap}u\n" + fread("modules/dasLLAMA/harness/attn_all.metal"), "attn_all_256", true, aerr)
            if (pall == null) {
                print("attn_tile_race: the all-queries prototype did not build: {aerr}\n")
            }
        }
        if (pd == null || pt == null || pc == null) {
            print("attn_tile_race: REFUSED: a pipeline did not build ({err})\n")
            tally(tally_, -1)
            return race_exit(tally_, "attn_tile_race")
        }
        print("step attention, fused against {arm}: {sh.heads} heads of {sh.hs} over {sh.kvh} K/V heads (kv_mul {sh.kv_mul}), kv_dim {sh.kv_dim}, rows of one stream\n")
        var kh <- half_of(race_fill(maxd * sh.kv_dim, 2, 0.5, 0.0, 7u))
        var vh <- half_of(race_fill(maxd * sh.kv_dim, 3, 0.5, 0.0, 10u))
        var qf <- race_fill(maxr * sh.qstride, 1, 0.5, 0.0, 3u)
        var bkh = metal_buffer_from(dev, uint64(long_length(kh)) * 2ul, unsafe(addr<void?>(kh[0])))
        var bvh = metal_buffer_from(dev, uint64(long_length(vh)) * 2ul, unsafe(addr<void?>(vh[0])))
        var bq = metal_buffer_from(dev, uint64(long_length(qf)) * 4ul, unsafe(addr<void?>(qf[0])))
        let entries_mx = attn_d_entries(attn_d_groups(int64(maxd)), int64(maxd))
        let part_bytes = uint64(attn_d_part_floats(int64(maxr), int64(sh.heads), int64(sh.hs), entries_mx) * 4l)
        var bpart_a = metal_buffer_from(dev, part_bytes, null)
        var bpart_b = metal_buffer_from(dev, part_bytes, null)
        var by_a = metal_buffer_from(dev, uint64(maxr) * uint64(sh.qd) * 4ul, null)
        var by_b = metal_buffer_from(dev, uint64(maxr) * uint64(sh.qd) * 4ul, null)
        var bpart_c = metal_buffer_from(dev, part_bytes * uint64(max(pcap, 128) / 128 + 1), null)   //! the prototype's pair: its own partials and rows
        var bpart_d = metal_buffer_from(dev, part_bytes, null)
        var by_c = metal_buffer_from(dev, uint64(maxr) * uint64(sh.qd) * 4ul, null)
        var by_d = metal_buffer_from(dev, uint64(maxr) * uint64(sh.qd) * 4ul, null)
        var ones <- [for (_ in range(sh.heads * halves)); 1.0]
        var bsink = metal_buffer_from(dev, uint64(sh.heads * halves * 4), unsafe(addr<void?>(ones[0])))   // the combine's sink plane, unread with hass 0
        let scale = 1.0 / sqrt(float(sh.hs))
        print("arm | rows | depth | slots | ms | Gfma/ms | lead | compare\n")
        for (nrows in ROWS) {
            for (depth in DEPTHS) {
                continue if (one && (depth != 32768 || (nrows != 1 && nrows != 8)) || deep && (nrows != deep_rows || depth < 65536))
                let nsgs = attn_d_groups(int64(depth))
                let pieces = min(attn_tile_pieces(int64(depth)), int64(tcap))
                let nslots = maxd / depth
                // a route table a slot: one stream's rows at the slot's base, row r a key deeper than row r - 1, the last at `depth`
                var rts : array<MetalBuffer?>   // released below; the array holds borrowed handles, so it is cleared, never deleted
                rts |> reserve(nslots)
                for (slot in range(nslots)) {
                    var inscope rt <- [for (r in range(nrows)); uint4(route_entry(uint64(slot * depth * sh.kv_dim) * 2ul), route_entry(uint64(slot * depth * sh.kv_dim) * 2ul), uint(depth), uint(depth - TAIL_SHY - nrows + 1 + r))]
                    rts |> push(metal_buffer_from(dev, uint64(nrows) * 16ul, unsafe(addr<void?>(rt[0]))))
                }
                var kad = SqAttnDArgs(lay = 0u, layr = 0u, ring = 0u, kstride = uint(sh.kv_dim), nheads = uint(sh.heads), kv_mul = uint(sh.kv_mul),
                    hs = uint(sh.hs), scale = scale, qstride = uint(sh.qstride), nsgs = uint(nsgs), window = 0u, softcap = 0.0, qhs = 0u, gated = 0u)
                var kacd = SqAttnCombDArgs(nchmax = uint(nsgs), nheads = uint(sh.heads * halves), hs = uint(sh.hs / halves), hass = 0u, hdiv = uint(halves))
                var kat = SqAttnTileArgs(lay = 0u, layr = 0u, kstride = uint(sh.kv_dim), nheads = uint(sh.heads), kv_mul = uint(sh.kv_mul),
                    hs = uint(sh.hs), scale = scale, qstride = uint(sh.qstride), keys = uint(depth), rows = uint(nrows), np = uint(pieces))
                var kact = SqAttnCombDArgs(nchmax = uint(pieces), nheads = uint(sh.heads * halves), hs = uint(sh.hs / halves), hass = 0u, hdiv = uint(halves))
                var td = -1.0lf
                var tt = -1.0lf
                var sa = 0   // each arm walks the slots on its own count: the two arms' last rounds land on the same slot
                var sb = 0
                race_pair_ms(queue, 5, td, tt, $(enc) {
                    sa = (sa + 1) % nslots
                    if (sh.hs == 512) {
                        enc_attndx16_c_pso(enc, pd, bkh, bvh, bq, bpart_a, rts[sa], 0ul, kad, int64(sh.heads), nsgs, int64(nrows))
                    } elif (sh.hs == 256) {
                        enc_attndw16_c_pso(enc, pd, bkh, bvh, bq, bpart_a, rts[sa], 0ul, kad, int64(sh.heads), nsgs, int64(nrows))
                    } else {
                        enc_attnd16_c_pso(enc, pd, bkh, bvh, bq, bpart_a, rts[sa], 0ul, kad, int64(sh.heads), nsgs, int64(nrows))
                    }
                    enc_attncombd_c_pso(enc, pc, bpart_a, by_a, 0ul, rts[sa], 0ul, kacd, bsink, int64(sh.heads * halves), int64(nrows))
                }, $(enc) {
                    sb = (sb + 1) % nslots
                    if (pack) {
                        enc_attn_tilepk16_c_pso(enc, pt, bkh, bvh, bq, bpart_b, rts[sb], 0ul, kat, pieces,
                            int64(sh.kvh) * attn_tile_pack_chunks(int64(nrows), int64(sh.kv_mul)))
                    } else {
                        enc_attn_tile16_c_pso(enc, pt, bkh, bvh, bq, bpart_b, rts[sb], 0ul, kat, pieces, int64(sh.heads / 8), int64(nrows))
                    }
                    enc_attncombd_c_pso(enc, pc, bpart_b, by_b, 0ul, rts[sb], 0ul, kact, bsink, int64(sh.heads * halves), int64(nrows))
                })
                var tall = -1.0lf
                var tdd = -1.0lf
                var sc = 0
                var sd = 0
                var inscope got_c : array<float>
                if (pall != null) {
                    var bka = metal_buffer_from(dev, uint64(typeinfo sizeof(kat)), unsafe(addr<void?>(kat)))
                    //! the prototype's q table: halves under the scale and log2(e), a K/V head's four tiles of 16 queries (two
                    //! rows by its eight q heads), a query a whole head; the rows past the step's are zero
                    var inscope qt <- [for (_ in range(sh.kvh * 4 * 16 * sh.hs)); 0.0]
                    for (kv in range(sh.kvh)) {
                        for (r in range(nrows)) {
                            for (h in range(8)) {
                                for (d in range(sh.hs)) {
                                    qt[((kv * 4 + r / 2) * 16 + (r % 2) * 8 + h) * sh.hs + d] = qf[r * sh.qstride + (kv * 8 + h) * sh.hs + d] * scale * 1.4426950408889634
                                }
                            }
                        }
                    }
                    //! planar planes for this depth: slot s's head h at s * depth * kv_dim + h * depth * hs
                    var bkp = bkh
                    var bvp = bvh
                    if (planar) {
                        var kp, vp : array<float16>
                        kp |> reserve(maxd * sh.kv_dim)
                        vp |> reserve(maxd * sh.kv_dim)
                        kp |> resize(maxd * sh.kv_dim)
                        vp |> resize(maxd * sh.kv_dim)
                        for (sl in range(nslots)) {
                            for (kv in range(sh.kvh)) {
                                for (key in range(depth)) {
                                    let src = (sl * depth + key) * sh.kv_dim + kv * sh.hs
                                    let dst = sl * depth * sh.kv_dim + (kv * depth + key) * sh.hs
                                    for (d in range(sh.hs)) {
                                        kp[dst + d] = kh[src + d]
                                        vp[dst + d] = vh[src + d]
                                    }
                                }
                            }
                        }
                        bkp = metal_buffer_from(dev, uint64(long_length(kp)) * 2ul, unsafe(addr<void?>(kp[0])))
                        bvp = metal_buffer_from(dev, uint64(long_length(vp)) * 2ul, unsafe(addr<void?>(vp[0])))
                        delete kp
                        delete vp
                    }
                    var qth <- half_of(qt)
                    var bqh = metal_buffer_from(dev, uint64(long_length(qth)) * 2ul, unsafe(addr<void?>(qth[0])))
                    race_pair_ms(queue, 5, tdd, tall, $(enc) {
                        sd = (sd + 1) % nslots
                        enc_attndw16_c_pso(enc, pd, bkh, bvh, bq, bpart_d, rts[sd], 0ul, kad, int64(sh.heads), nsgs, int64(nrows))
                        enc_attncombd_c_pso(enc, pc, bpart_d, by_d, 0ul, rts[sd], 0ul, kacd, bsink, int64(sh.heads * halves), int64(nrows))
                    }, $(enc) {
                        sc = (sc + 1) % nslots
                        metal_set_pipeline(enc, pall)
                        metal_set_buffer(enc, bkp, 0ul, 0)
                        metal_set_buffer(enc, bvp, 0ul, 1)
                        metal_set_buffer(enc, bq, 0ul, 2)
                        metal_set_buffer(enc, bpart_c, 0ul, 3)
                        metal_set_buffer(enc, rts[sc], 0ul, 4)
                        metal_set_buffer(enc, bka, 0ul, 5)
                        metal_set_buffer(enc, bqh, 0ul, 6)
                        metal_dispatch_threadgroups(enc, uint3(uint(clamp((depth + 63) / 64, 1, pcap)), uint(sh.kvh), 1u), uint3(whole ? 128u : 256u, 1u, 1u))
                        if (!nocomb) {
                            enc_attncombd_c_pso(enc, pc, bpart_c, by_c, 0ul, rts[sc], 0ul, kact, bsink, int64(sh.heads * halves), int64(nrows))
                        }
                    })
                    got_c <- plane_floats(by_c, (nrows - 1) * sh.qd, sh.qd)   // nolint:PERF030 - got_c is still the empty declaration here
                    metal_release(bka)
                    metal_release(bqh)
                    if (planar) {
                        metal_release(bkp)
                        metal_release(bvp)
                    }
                    delete qth
                }
                for (b in rts) {
                    metal_release(b)
                }
                rts |> clear()
                let head = "| {nrows} | {depth} | {nslots} |"
                if (td < 0.0lf || tt < 0.0lf) {
                    print("fused {head} REFUSED: dispatch failed\n{arm} {head} REFUSED: dispatch failed\n")
                    tally(tally_, -1)
                    continue
                }
                // both arms' last rounds read slot `sa`; the compare region is the deepest row's output
                var inscope want <- cpu_attn(qf, (nrows - 1) * sh.qstride, kh, vh, sa * depth * sh.kv_dim, depth - TAIL_SHY, sh)
                var inscope got_a <- plane_floats(by_a, (nrows - 1) * sh.qd, sh.qd)
                var inscope got_b <- plane_floats(by_b, (nrows - 1) * sh.qd, sh.qd)
                let ha = held(got_a, want, HELD_REL)
                let hb = held(got_b, got_a, HELD_REL)
                let gfma = double(nrows * sh.heads) * double(depth) * double(sh.hs) * 2.0lf / 1.0e9lf
                let region = "the deepest row's {sh.qd} outputs"
                if (ha.ok) {
                    print("fused {head} {td} | {gfma / td} | | {compare_words(ha, "the CPU attention", region)}\n")
                } else {
                    print("fused {head} {compare_words(ha, "the CPU attention", region)}\n")
                }
                if (pall != null && tall >= 0.0lf) {   //! the prototype's last round read slot `sc`: held to the CPU attention over that slot
                    var inscope want_c <- cpu_attn(qf, (nrows - 1) * sh.qstride, kh, vh, sc * depth * sh.kv_dim, depth - TAIL_SHY, sh)
                    let hc = held(got_c, want_c, HELD_REL)
                    print("all {head} {tall} | {gfma / tall} | {tdd / tall} | {compare_words(hc, "the CPU attention", region)}\n")
                }
                if (ha.ok && hb.ok) {
                    print("{arm} {head} {tt} | {gfma / tt} | {td / tt} | {compare_words(hb, "fused", region)}\n")
                    tally(tally_, 2)
                } else {
                    print("{arm} {head} {compare_words(hb, "fused", region)}\n")
                    tally(tally_, -1)
                }
            }
        }
    } else {
        print("attn_tile_race: das_metal is not built on this platform\n")
    }
    return race_exit(tally_, "attn_tile_race")
}
