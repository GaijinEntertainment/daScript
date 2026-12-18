options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0
options disable_forward

// The prefill window's f16 attention at a head of 256 (16 query heads over 2 KV heads): the engine's unsplit one-pass flash
// (`MetalAttnFlash`, the baseline) against its key-split stamp (`MetalAttnFlashSplit256`), splits by the engine's rule
// (`PF_ATTN_SPLIT_TGS`), one split writing the rows and more merged by `MetalAttnFlashComb`. Compare region: every output
// element of the window, the split arm against the baseline's. Rounds: `race_pair_ms`, best of REPS.
// Run alone: bin/daslang -jit modules/dasLLAMA/harness/flash_one_split_race.das

require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill
require dasllama/dasllama_kv_dtype
require _metal_race_fixture
require dasllama/dasllama_metal_lens

let REPS = 3
let BAR = 2.0e-2

[export]
def main {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var pf = race_pso(dev, metal_attn_flash_msl, metal_attn_flash_msl_entry, metal_attn_flash_msl_fastmath)
        var ps = race_pso(dev, metal_attn_flash_split256_msl, metal_attn_flash_split256_msl_entry, metal_attn_flash_split256_msl_fastmath)
        var pc = race_pso(dev, metal_attn_flash_comb_msl, metal_attn_flash_comb_msl_entry, metal_attn_flash_comb_msl_fastmath)
        return if (pf == null || ps == null || pc == null)
        let heads = 16
        let kvmul = 8
        let hs = 256
        let qd = heads * hs
        let kvd = (heads / kvmul) * hs
        print("window rows / keys behind | flash ms | split ms (x flash) [splits]\n")
        for (mp in [256, 1024, 4096]) {
            for (qoff in [8192, 122880]) {
                let nk = qoff + mp
                var qh <- race_halves(int64(mp) * int64(qd), 0x1234567u, 0.0625)
                let kvrows = int64(nk + 64)
                var kh <- race_halves(kvrows * int64(kvd), 0x89abcdeu, 1.0)
                var vh <- race_halves(kvrows * int64(kvd), 0x3141592u, 1.0)
                var bq = metal_buffer_from(dev, uint64(mp * qd * 2), unsafe(addr<void?>(qh[0])))
                var bk = metal_buffer_from(dev, uint64(kvrows * int64(kvd) * 2l), unsafe(addr<void?>(kh[0])))
                var bv = metal_buffer_from(dev, uint64(kvrows * int64(kvd) * 2l), unsafe(addr<void?>(vh[0])))
                var bref = metal_buffer_from(dev, uint64(mp * qd * 4), null)
                var bout = metal_buffer_from(dev, uint64(mp * qd * 4), null)
                let ka = AttnArgs(qd = uint(qd), kv_dim = uint(kvd), head_size = uint(hs), kv_mul = uint(kvmul), npos = uint(nk), np32 = uint(nk),
                    scale = 1.0, qoff = uint(qoff), qrows = uint(mp))
                let sp = attn_flash_split_plan(AttnSplitBackEnd.matrix_unit, KVDtype.f16, int64(hs), int64(heads), int64(mp), int64(nk), 0l)
                let lay = attn_flash_split_layout(AttnSplitBackEnd.matrix_unit, KVDtype.f16, int64(hs))
                let (tiles, nsplit) = (int(sp.tiles), int(sp.nsplit))
                var sa = attn_flash_split_args(ka, uint(sp.split_keys), uint(nsplit))
                var kw = attn_flash_whole_args(ka)
                var bpart = metal_buffer_from(dev, sp.part_bytes, null)
                var ones <- [for (_h in range(heads)); 1.0]
                var bsink = metal_buffer_from(dev, uint64(heads * 4), unsafe(addr<void?>(ones[0])))
                var ca = SqAttnCombDArgs(nchmax = uint(nsplit), nheads = uint(heads * int(lay.head_parts)), hs = uint(lay.part_dims), hass = 0u, hdiv = uint(lay.head_parts))
                var t_f = -1.0lf
                var t_s = -1.0lf
                race_pair_ms(queue, REPS, t_f, t_s, $(enc) {
                    enc_attn_flash_c_pso(enc, pf, bq, 0ul, bk, 0ul, bv, 0ul, bref, 0ul, kw, int64(tiles), int64(heads))
                }, $(enc) {
                    enc_attn_flash_split256_c_pso(enc, ps, bq, 0ul, bk, 0ul, bv, 0ul, nsplit == 1 ? bout : bpart, 0ul, sa, int64(tiles), int64(heads),
                        int64(nsplit))
                    if (nsplit > 1) {
                        enc_attn_flash_comb_c_pso(enc, pc, bpart, bout, 0ul, ca, bsink, int64(heads) * lay.head_parts, int64(mp))
                    }
                })
                let rel = ptr_maxrel(floats_of(bout), floats_of(bref), int64(mp) * int64(qd))
                print("  {mp} / {qoff} | {fmt(":.3f", t_f)} | {race_cell(t_s, t_f, rel, BAR)} [{nsplit}]\n")
                for (b in [bq, bk, bv, bref, bout, bpart, bsink]) {
                    metal_release(b)
                }
                delete qh
                delete kh
                delete vh
                delete ones
            }
        }
    } else {
        print("no das_metal on this build\n")
    }
}
