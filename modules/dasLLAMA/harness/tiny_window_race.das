options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0
options disable_forward

// A prompt window under one sixteen-key step from position 0 - the window the key-split flash cannot walk - at heads of 64
// and 128: the device pair (QK into the score slab, the row softmax, AV) against the decode's fused attention (`MetalSqAttnD`,
// a route row a window row, then `MetalSqAttnCombD`), which reads each row's keys in place. Outputs compared every element.
// Run alone: bin/daslang -jit modules/dasLLAMA/harness/tiny_window_race.das

require math
require daslib/f16_cvt
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill
require _metal_race_fixture
require dasllama/dasllama_metal_lens

let REPS = 5

[export]
def main {   // nolint:STYLE038 — one-shot race harness
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var pso_qk = race_pso(dev, MetalAttnQKDev_metal_attn_qk_dev_msl, MetalAttnQKDev_metal_attn_qk_dev_msl_entry, MetalAttnQKDev_metal_attn_qk_dev_msl_fastmath)
        var pso_px = race_pso(dev, metal_attn_pexp_msl, metal_attn_pexp_msl_entry, metal_attn_pexp_msl_fastmath)
        var pso_av = race_pso(dev, MetalAttnAVDev_metal_attn_av_dev_msl, MetalAttnAVDev_metal_attn_av_dev_msl_entry, MetalAttnAVDev_metal_attn_av_dev_msl_fastmath)
        var pso_d = race_pso(dev, MetalSqAttnDF16_metal_sq_attn_d_msl, MetalSqAttnDF16_metal_sq_attn_d_msl_entry, MetalSqAttnDF16_metal_sq_attn_d_msl_fastmath)
        var pso_c = race_pso(dev, metal_sq_attn_comb_d_msl, metal_sq_attn_comb_d_msl_entry, metal_sq_attn_comb_d_msl_fastmath)
        return if (pso_qk == null || pso_px == null || pso_av == null || pso_d == null || pso_c == null)
        print("head, heads / kv | window rows (= keys) | pair ms | decode fused ms (x pair) | max |d| / max\n")
        for (hc in [(hs = 64, heads = 32, kvmul = 4), (hs = 128, heads = 32, kvmul = 4)]) {
            let qd = hc.heads * hc.hs
            let kvd = (hc.heads / hc.kvmul) * hc.hs
            for (n in [1, 4, 8, 15]) {
                let mp = 32
                let nk64 = 64
                var qh <- race_halves(int64(mp * qd), 0x1234567u, 1.0 / sqrt(float(hc.hs)))
                var qf : array<float>
                qf |> resize(n * qd)
                for (i in range(n * qd)) {
                    qf[i] = f16_to_f32(uint(qh[i]))
                }
                var kh <- race_halves(int64(nk64 * kvd), 0x89abcdeu, 1.0)
                var vh <- race_halves(int64(nk64 * kvd), 0x3141592u, 1.0)
                for (i in range(n * kvd, nk64 * kvd)) {   // rows past the last key: the pair's span skips them, the decode never reads them
                    kh[i] = uint16(0)
                    vh[i] = uint16(0)
                }
                var bq = metal_buffer_from(dev, uint64(mp * qd * 2), unsafe(addr<void?>(qh[0])))
                var bqf = metal_buffer_from(dev, uint64(n * qd * 4), unsafe(addr<void?>(qf[0])))
                var bk = metal_buffer_from(dev, uint64(nk64 * kvd * 2), unsafe(addr<void?>(kh[0])))
                var bv = metal_buffer_from(dev, uint64(nk64 * kvd * 2), unsafe(addr<void?>(vh[0])))
                var bref = metal_buffer_from(dev, uint64(mp * qd * 4), null)
                var bout = metal_buffer_from(dev, uint64(n * qd * 4), null)
                var batt = metal_buffer_from(dev, uint64(hc.heads * mp * nk64 * 2), null)
                var bstat = metal_buffer_from(dev, uint64(hc.heads * mp * 2 * 4), null)
                var ones <- [for (_h in range(hc.heads)); 1.0]
                var bsink = metal_buffer_from(dev, uint64(hc.heads * 4), unsafe(addr<void?>(ones[0])))
                var ka = AttnArgs(qd = uint(qd), kv_dim = uint(kvd), head_size = uint(hc.hs), kv_mul = uint(hc.kvmul), npos = uint(n),
                    np32 = uint(nk64), scale = 1.0, qoff = 0u, qrows = uint(mp))
                let nsgs = attn_d_groups(int64(n))
                var bpart = metal_buffer_from(dev, uint64(attn_d_part_floats(int64(n), int64(hc.heads), int64(hc.hs), nsgs) * 4l), null)
                var rts <- [for (r in range(n)); RouteAt(koff = 0ul, voff = 0ul, cap = int64(nk64), cnt = int64(r + 1))]
                var brt = route_table_buffer(dev, rts)
                var da = SqAttnDArgs(lay = 0u, kstride = uint(kvd), nheads = uint(hc.heads), kv_mul = uint(hc.kvmul), hs = uint(hc.hs), scale = 1.0,
                    qstride = uint(qd), nsgs = uint(nsgs), qhs = uint(hc.hs))
                var ca = SqAttnCombDArgs(nchmax = uint(nsgs), nheads = uint(hc.heads), hs = uint(hc.hs), hass = 0u, hdiv = 1u)
                var t_pair = -1.0lf
                var t_d = -1.0lf
                race_pair_ms(queue, REPS, t_pair, t_d, $(enc) {
                    kn_pipeline(enc, pso_qk)
                    kn_buffer(enc, bq, 0ul, 0)
                    kn_buffer(enc, bk, 0ul, 1)
                    kn_buffer(enc, batt, 0ul, 2)
                    kn_kargs(enc, ka, 3)
                    kn_dispatch(enc, uint3(uint(mp / 32), uint(nk64 / 64), uint(hc.heads)), uint3(128u, 1u, 1u))
                    kn_pipeline(enc, pso_px)
                    kn_tgmem(enc, metal_attn_pexp_msl_tgmem, 0)
                    kn_buffer(enc, batt, 0ul, 0)
                    kn_kargs(enc, ka, 1)
                    kn_buffer(enc, bstat, 0ul, 2)
                    kn_buffer(enc, bsink, 0ul, 20)
                    kn_dispatch(enc, uint3(uint(n), uint(hc.heads), 1u), uint3(128u, 1u, 1u))
                    kn_pipeline(enc, pso_av)
                    kn_buffer(enc, batt, 0ul, 0)
                    kn_buffer(enc, bv, 0ul, 1)
                    kn_buffer(enc, bref, 0ul, 2)
                    kn_kargs(enc, ka, 3)
                    kn_buffer(enc, bstat, 0ul, 4)
                    kn_dispatch(enc, uint3(uint(mp / 32), uint(hc.hs / 64), uint(hc.heads)), uint3(128u, 1u, 1u))
                }, $(enc) {
                    kn_pipeline(enc, pso_d)
                    kn_tgmem(enc, MetalSqAttnDF16_metal_sq_attn_d_msl_tgmem, 0)
                    kn_buffer(enc, bk, 0ul, 0)
                    kn_buffer(enc, bv, 0ul, 1)
                    kn_buffer(enc, bqf, 0ul, 2)
                    kn_buffer(enc, bpart, 0ul, 3)
                    kn_buffer(enc, brt, 0ul, 4)
                    kn_kargs(enc, da, 5)
                    kn_dispatch(enc, uint3(uint(hc.heads), uint(max(nsgs / 4l, 1l)), uint(n)), uint3(128u, 1u, 1u))
                    kn_pipeline(enc, pso_c)
                    kn_tgmem(enc, metal_sq_attn_comb_d_msl_tgmem, 0)
                    kn_buffer(enc, bpart, 0ul, 0)
                    kn_buffer(enc, bout, 0ul, 1)
                    kn_buffer(enc, brt, 0ul, 2)
                    kn_kargs(enc, ca, 3)
                    kn_buffer(enc, bsink, 0ul, 20)
                    kn_dispatch(enc, uint3(uint(hc.heads), uint(n), 1u), uint3(128u, 1u, 1u))
                })
                var mx = 0.0
                var dm = 0.0
                let pr = floats_of(bref)
                let po = floats_of(bout)
                for (i in range(n * qd)) {
                    mx = max(mx, abs(unsafe(pr[i])))
                    dm = max(dm, abs(unsafe(po[i]) - unsafe(pr[i])))
                }
                print("{hc.hs}, {hc.heads} / {hc.heads / hc.kvmul} | {n} | {fmt(":.4f", t_pair)} | {fmt(":.4f", t_d)} ({fmt(":.2f", t_d / t_pair)}) | {dm / max(mx, 1e-6)}\n")
                for (b in [bq, bqf, bk, bv, bref, bout, batt, bstat, bsink, bpart, brt]) {
                    metal_release(b)
                }
                delete qh
                delete qf
                delete kh
                delete vh
                delete ones
                delete rts
            }
        }
    }
}
