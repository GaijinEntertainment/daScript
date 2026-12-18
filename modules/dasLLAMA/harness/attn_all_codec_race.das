options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0
options disable_forward

// The decode step's all-queries attention over a block codec's region (`MetalSqAttnAllQ8`, `Tq4`, `Nv4`, the rows decoded as
// the stamp stages them) at a head of 256, sixteen q heads over two K/V heads: a verify round's rows of one stream, each a key
// deeper than the last, behind its Q table pass and with the shipped combine. `-- dump <dir>` writes the three stamps' MSL
// into `<dir>` and races nothing; `-- prior <dir>` races the stamps a dump left there - another tree's form of the same stamps,
// over the same bindings - beside the shipped ones, arm by arm in one race: `BURN` untimed rounds of each, then the best of
// `REPS` timed ones, each arm's output rows' checksum beside its time.
// Run alone: bin/daslang -jit modules/dasLLAMA/harness/attn_all_codec_race.das [-- dump <dir> | -- prior <dir>]

require math
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require _metal_race_fixture
require daslib/fio

let REPS = 15
let BURN = 5
let HS = 256
let KVH = 2
let KV_MUL = 8
let ROWS = fixed_array(2, 5, 9)
let DEPTHS = fixed_array(4096, 32768)
let CODECS = fixed_array("q8_0", "tq4", "nvfp4")
let BLOCK_BYTES = fixed_array(34, 18, 36)
let BLOCK_ELEMS = fixed_array(32, 32, 64)

//! the sum of an arm's `n` output floats: two forms of a stamp agree on it to the last bit where their arithmetic agrees
def out_sum(b : MetalBuffer?; n : int) : double {
    let o = floats_of(b)
    var sum = 0.0lf
    for (i in range(n)) {
        sum += double(unsafe(o[i]))
    }
    return sum
}

[export]
def main {   // nolint:STYLE037,STYLE038 — one-shot race harness
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let args <- get_command_line_arguments()
        let srcs = fixed_array(metal_sq_attn_all_q8_msl, metal_sq_attn_all_tq4_msl, metal_sq_attn_all_nv4_msl)
        let entries = fixed_array(metal_sq_attn_all_q8_msl_entry, metal_sq_attn_all_tq4_msl_entry, metal_sq_attn_all_nv4_msl_entry)
        let fms = fixed_array(metal_sq_attn_all_q8_msl_fastmath, metal_sq_attn_all_tq4_msl_fastmath, metal_sq_attn_all_nv4_msl_fastmath)
        let dump = find_value_after(args, "dump") != "0" ? find_value_after(args, "dump") : ""
        if (!empty(dump)) {
            for (c in range(3)) {
                fopen(path_join(dump, "{CODECS[c]}.metal"), "wb") $(f) {
                    fwrite(f, srcs[c])
                }
            }
            print("wrote the three stamps' MSL into {dump}\n")
            return
        }
        let prior = find_value_after(args, "prior") != "0" ? find_value_after(args, "prior") : ""
        let narms = empty(prior) ? 3 : 6
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var psos : array<MetalComputePipeline?>
        psos |> reserve(narms)
        for (a in range(narms)) {
            var src = srcs[a % 3]
            if (a >= 3) {
                fopen(path_join(prior, "{CODECS[a % 3]}.metal"), "rb") $(f) {
                    src = fread(f)
                }
            }
            psos |> push(race_pso(dev, src, entries[a % 3], fms[a % 3]))
        }
        var pso_q = race_pso(dev, metal_sq_attn_all_q_msl, metal_sq_attn_all_q_msl_entry, metal_sq_attn_all_q_msl_fastmath)
        var pso_c = race_pso(dev, metal_sq_attn_comb_d_msl, metal_sq_attn_comb_d_msl_entry, metal_sq_attn_comb_d_msl_fastmath)
        let nheads = KVH * KV_MUL
        let qd = nheads * HS
        let kvdim = KVH * HS
        let halves = HS / 128
        print("all-queries codec race: head {HS}, {nheads} q heads over {KVH} K/V heads; us per step, best of {REPS}\n")
        print("  rows / keys | codec | us{empty(prior) ? "" : " | prior us | prior / shipped"} | checksum{empty(prior) ? "" : " | prior checksum"}\n")
        for (depth in DEPTHS) {
            for (nrows in ROWS) {
                let deepest = depth + nrows
                let pieces = attn_step_pieces(int64(deepest), 0l, 1l)
                let rgroups = attn_all_rgroups(int64(nrows), int64(KV_MUL))
                var qv <- [for (i in range(nrows * qd)); float((i * 7 + 3) % 29 - 14) / 64.0]
                var bq = metal_buffer_from(dev, uint64(nrows * qd * 4), unsafe(addr<void?>(qv[0])))
                var bqh = metal_buffer_from(dev, uint64(attn_all_q_halves(int64(nrows), int64(KVH), int64(KV_MUL))) * 2ul, null)
                var bsink = metal_buffer_from(dev, uint64(nheads * halves * 4), null)
                var kb, vb, parts, outs : array<MetalBuffer?>
                kb |> reserve(3)
                vb |> reserve(3)
                parts |> reserve(3)
                outs |> reserve(narms)
                var rts : array<array<uint64>>
                rts |> reserve(3)
                for (c in range(3)) {
                    let rowb = kvdim / BLOCK_ELEMS[c] * BLOCK_BYTES[c]
                    var bytes <- [for (i in range(deepest * rowb)); uint8(0x10 + (i * 13) % 0x40)]   //! scales and quants finite and small
                    kb |> push(metal_buffer_from(dev, uint64(long_length(bytes)), unsafe(addr<void?>(bytes[0]))))
                    vb |> push(metal_buffer_from(dev, uint64(long_length(bytes)), unsafe(addr<void?>(bytes[0]))))
                    delete bytes
                    parts |> push(metal_buffer_from(dev, uint64(nrows * nheads * halves) * uint64(pieces) * 132ul * 4ul, null))
                    outs |> push(metal_buffer_from(dev, uint64(nrows * qd * 4), null))
                    rts |> emplace(route_table([for (r in range(nrows)); RouteAt(koff = 0ul, voff = 0ul, cap = int64(deepest), cnt = int64(depth + r + 1))]))
                }
                for (_a in range(3, narms)) {
                    outs |> push(metal_buffer_from(dev, uint64(nrows * qd * 4), null))
                }
                var brts : array<MetalBuffer?>
                brts |> reserve(3)
                for (c in range(3)) {
                    brts |> push(metal_buffer_from(dev, uint64(long_length(rts[c])) * 8ul, unsafe(addr<void?>(rts[c][0]))))
                }
                var kat = SqAttnTileArgs(lay = 0u, layr = 0ul, kstride = uint(kvdim / 32), nheads = uint(nheads), kv_mul = uint(KV_MUL),
                    hs = uint(HS), scale = 1.0 / sqrt(float(HS)), qstride = uint(qd), keys = uint(deepest), rows = uint(nrows), qhs = 0u,
                    gated = 0u, np = uint(pieces))
                var kac = SqAttnCombDArgs(nchmax = uint(pieces), nheads = uint(nheads * halves), hs = 128u, hass = 0u, hdiv = uint(halves))
                var inscope us <- rounds_in_turn(queue, RaceClock(sites = 1, rounds = REPS, burn = BURN), narms) $(enc : MetalComputeEncoder?; a, _i : int) {
                    let c = a % 3
                    enc_attn_all_q_c_pso(enc, pso_q, bq, 0ul, bqh, kat, int64(nheads), rgroups * attn_all_rows_tg(int64(KV_MUL)))
                    enc_attn_all_q8_c_pso(enc, psos[a], kb[c], vb[c], bq, parts[c], brts[c], 0ul, kat, bqh, kb[c], vb[c], pieces, int64(KVH), rgroups)
                    enc_attncombd_c_pso(enc, pso_c, parts[c], outs[a], 0ul, brts[c], 0ul, kac, bsink, int64(nheads * halves), int64(nrows))
                }
                for (c in range(3)) {
                    let sum = out_sum(outs[c], nrows * qd)
                    if (empty(prior)) {
                        print("  {nrows} / {depth} | {CODECS[c]} | {fmt(":.1f", best_us(us[c]))} | {sum}\n")
                    } else {
                        let (s_us, p_us) = (best_us(us[c]), best_us(us[c + 3]))
                        print("  {nrows} / {depth} | {CODECS[c]} | {fmt(":.1f", s_us)} | {fmt(":.1f", p_us)} | {fmt(":.3f", p_us / s_us)} | {sum} | {out_sum(outs[c + 3], nrows * qd)}\n")
                    }
                }
                for (c in range(3)) {
                    metal_release(kb[c])
                    metal_release(vb[c])
                    metal_release(parts[c])
                    metal_release(brts[c])
                }
                for (o in outs) {
                    metal_release(o)
                }
                metal_release(bq)
                metal_release(bqh)
                metal_release(bsink)
                delete qv
                delete rts
            }
        }
    } else {
        print("no das_metal on this build\n")
    }
}
