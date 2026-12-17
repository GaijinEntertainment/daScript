options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0
options disable_forward

// The prefill window's attention on a box without the matrix unit's flash (M1-M4, or the M5 under DASLLAMA_METAL_TENSOR=0):
// the score slab's staged trio (QK into the slab over f32 panels, the row statistics, AV) against the key-split flash on 8x8
// simdgroup matrices over the f16 rows in place - the engine's `MetalAttnFlashSg*` stamps on their split plan and the lab's
// lost layouts (`LabFlashSg*`, stamps of the same template) on a split that brings the grid to `TARGET_TGS` threadgroups -
// merged by the engine's `MetalAttnFlashComb`. Every arm of a head races in one race: the arms in turn, `BURN` untimed rounds
// of each, then the best of `REPS` timed ones; a line an arm, its output's largest difference from the trio's within `BAR` of
// the trio's peak.
// The trio's time leaves out the f16 -> f32 panel copy it needs. A missed bar or a failed chain exits nonzero.
// Run alone: bin/daslang -jit modules/dasLLAMA/harness/flash_sg_race.das [-- sweep] [-- hs <n>]

require math
require strings
require daslib/f16_cvt
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill
require _metal_race_fixture
require dasllama/dasllama_metal_lens
require _flash_sg_kernels

let REPS = 3
let BURN = 2
let BAR = 2.0e-2
let TARGET_TGS = 1024
let MIN_SPLIT_KEYS = 256

def private floats_from_halves(h : array<uint16>) : array<float> => <- [for (x in h); f16_to_f32(uint(x))]

struct SgShape {
    window : int
    hass : bool
    softcap : float
}

//! one candidate of a head: its pipeline, rows and threads a threadgroup, and whether it is the engine's stamp, on the
//! engine's split plan (`attn_flash_split_plan`)
struct SgArm {
    arm_name : string
    pso : MetalComputePipeline?
    tgmem : uint64
    tile_rows : int
    tg_threads : int
    engine : bool
}

struct SgHead {
    name : string
    hsi : int
    heads : int
    kvmul : int
    arms : array<SgArm>
}

[export]
def main {   // nolint:STYLE037,STYLE038 — one-shot race harness
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var pso_e64 = race_pso(dev, metal_attn_flash_sg64_msl, metal_attn_flash_sg64_msl_entry, metal_attn_flash_sg64_msl_fastmath)
        var pso_e96 = race_pso(dev, metal_attn_flash_sg96_msl, metal_attn_flash_sg96_msl_entry, metal_attn_flash_sg96_msl_fastmath)
        var pso_e128 = race_pso(dev, metal_attn_flash_sg128_msl, metal_attn_flash_sg128_msl_entry, metal_attn_flash_sg128_msl_fastmath)
        var pso_e256 = race_pso(dev, metal_attn_flash_sg256_msl, metal_attn_flash_sg256_msl_entry, metal_attn_flash_sg256_msl_fastmath)
        var pso_e512 = race_pso(dev, metal_attn_flash_sg512_msl, metal_attn_flash_sg512_msl_entry, metal_attn_flash_sg512_msl_fastmath)
        g_lab_pso_sg64 = race_pso(dev, LabFlashSg64_lab_flash_sg_msl, LabFlashSg64_lab_flash_sg_msl_entry, LabFlashSg64_lab_flash_sg_msl_fastmath)
        g_lab_pso_sg96 = race_pso(dev, LabFlashSg96_lab_flash_sg_msl, LabFlashSg96_lab_flash_sg_msl_entry, LabFlashSg96_lab_flash_sg_msl_fastmath)
        g_lab_pso_sg128 = race_pso(dev, LabFlashSg128_lab_flash_sg_msl, LabFlashSg128_lab_flash_sg_msl_entry, LabFlashSg128_lab_flash_sg_msl_fastmath)
        g_lab_pso_sg256 = race_pso(dev, LabFlashSg256_lab_flash_sg_msl, LabFlashSg256_lab_flash_sg_msl_entry, LabFlashSg256_lab_flash_sg_msl_fastmath)
        g_lab_pso_sg512 = race_pso(dev, LabFlashSg512_lab_flash_sg_msl, LabFlashSg512_lab_flash_sg_msl_entry, LabFlashSg512_lab_flash_sg_msl_fastmath)
        g_lab_pso_sg64r2 = race_pso(dev, LabFlashSg64R2_lab_flash_sg_msl, LabFlashSg64R2_lab_flash_sg_msl_entry, LabFlashSg64R2_lab_flash_sg_msl_fastmath)
        g_lab_pso_sg96r2 = race_pso(dev, LabFlashSg96R2_lab_flash_sg_msl, LabFlashSg96R2_lab_flash_sg_msl_entry, LabFlashSg96R2_lab_flash_sg_msl_fastmath)
        g_lab_pso_sg128r2 = race_pso(dev, LabFlashSg128R2_lab_flash_sg_msl, LabFlashSg128R2_lab_flash_sg_msl_entry, LabFlashSg128R2_lab_flash_sg_msl_fastmath)
        g_lab_pso_sg256r2 = race_pso(dev, LabFlashSg256R2_lab_flash_sg_msl, LabFlashSg256R2_lab_flash_sg_msl_entry, LabFlashSg256R2_lab_flash_sg_msl_fastmath)
        g_lab_pso_sg512r2 = race_pso(dev, LabFlashSg512R2_lab_flash_sg_msl, LabFlashSg512R2_lab_flash_sg_msl_entry, LabFlashSg512R2_lab_flash_sg_msl_fastmath)
        var pso_comb = race_pso(dev, metal_attn_flash_comb_msl, metal_attn_flash_comb_msl_entry, metal_attn_flash_comb_msl_fastmath)
        var pso_qk = race_pso(dev, metal_attn_qk_msl, metal_attn_qk_msl_entry, metal_attn_qk_msl_fastmath)
        var pso_rs = race_pso(dev, metal_attn_rowstat_msl, metal_attn_rowstat_msl_entry, metal_attn_rowstat_msl_fastmath)
        var pso_av = race_pso(dev, metal_attn_av_msl, metal_attn_av_msl_entry, metal_attn_av_msl_fastmath)
        if (pso_e64 == null || pso_e96 == null || pso_e128 == null || pso_e256 == null || pso_e512 == null || g_lab_pso_sg64 == null
                || g_lab_pso_sg96 == null || g_lab_pso_sg128 == null || g_lab_pso_sg256 == null || g_lab_pso_sg512 == null
                || g_lab_pso_sg64r2 == null || g_lab_pso_sg96r2 == null || g_lab_pso_sg128r2 == null || g_lab_pso_sg256r2 == null
                || g_lab_pso_sg512r2 == null || pso_comb == null || pso_qk == null || pso_rs == null || pso_av == null) {
            panic("flash_sg_race: a pipeline did not build - the race ran no arm")
        }
        var heads_list <- [
            SgHead(name = "head 64, 32 q / 8 kv (Llama-3.2-1B)", hsi = 64, heads = 32, kvmul = 4, arms <- [
                SgArm(arm_name = "engine", pso = pso_e64, tgmem = metal_attn_flash_sg64_msl_tgmem, tile_rows = 32, tg_threads = 128, engine = true),
                SgArm(arm_name = "8 rows", pso = g_lab_pso_sg64, tgmem = LabFlashSg64_lab_flash_sg_msl_tgmem, tile_rows = 8, tg_threads = 128),
                SgArm(arm_name = "16 rows", pso = g_lab_pso_sg64r2, tgmem = LabFlashSg64R2_lab_flash_sg_msl_tgmem, tile_rows = 16, tg_threads = 128)]),
            SgHead(name = "head 96, 32 q / 32 kv (Phi-3)", hsi = 96, heads = 32, kvmul = 1, arms <- [
                SgArm(arm_name = "engine", pso = pso_e96, tgmem = metal_attn_flash_sg96_msl_tgmem, tile_rows = 32, tg_threads = 128, engine = true),
                SgArm(arm_name = "8 rows", pso = g_lab_pso_sg96, tgmem = LabFlashSg96_lab_flash_sg_msl_tgmem, tile_rows = 8, tg_threads = 128),
                SgArm(arm_name = "16 rows", pso = g_lab_pso_sg96r2, tgmem = LabFlashSg96R2_lab_flash_sg_msl_tgmem, tile_rows = 16, tg_threads = 128)]),
            SgHead(name = "head 128, 32 q / 8 kv (Llama-3.1-8B)", hsi = 128, heads = 32, kvmul = 4, arms <- [
                SgArm(arm_name = "engine", pso = pso_e128, tgmem = metal_attn_flash_sg128_msl_tgmem, tile_rows = 32, tg_threads = 128, engine = true),
                SgArm(arm_name = "8 rows", pso = g_lab_pso_sg128, tgmem = LabFlashSg128_lab_flash_sg_msl_tgmem, tile_rows = 8, tg_threads = 128),
                SgArm(arm_name = "16 rows", pso = g_lab_pso_sg128r2, tgmem = LabFlashSg128R2_lab_flash_sg_msl_tgmem, tile_rows = 16, tg_threads = 128)]),
            SgHead(name = "head 256, 16 q / 2 kv (Qwen4-35B)", hsi = 256, heads = 16, kvmul = 8, arms <- [
                SgArm(arm_name = "engine", pso = pso_e256, tgmem = metal_attn_flash_sg256_msl_tgmem, tile_rows = 32, tg_threads = 128, engine = true),
                SgArm(arm_name = "8 rows", pso = g_lab_pso_sg256, tgmem = LabFlashSg256_lab_flash_sg_msl_tgmem, tile_rows = 8, tg_threads = 128),
                SgArm(arm_name = "16 rows", pso = g_lab_pso_sg256r2, tgmem = LabFlashSg256R2_lab_flash_sg_msl_tgmem, tile_rows = 16, tg_threads = 128)]),
            SgHead(name = "head 512, 16 q / 2 kv (gemma-4 full layers)", hsi = 512, heads = 16, kvmul = 8, arms <- [
                SgArm(arm_name = "engine, 8 simdgroups", pso = pso_e512, tgmem = metal_attn_flash_sg512_msl_tgmem, tile_rows = 16, tg_threads = 256, engine = true),
                SgArm(arm_name = "4 simdgroups, 8 rows", pso = g_lab_pso_sg512, tgmem = LabFlashSg512_lab_flash_sg_msl_tgmem, tile_rows = 8, tg_threads = 128),
                SgArm(arm_name = "4 simdgroups, 16 rows", pso = g_lab_pso_sg512r2, tgmem = LabFlashSg512R2_lab_flash_sg_msl_tgmem, tile_rows = 16, tg_threads = 128)])]
        let args = get_command_line_arguments()
        let sweep = has_value(args, "sweep")
        var inscope shapes <- (sweep ? [SgShape(window = 0), SgShape(window = 1024), SgShape(window = 0, hass = true), SgShape(window = 0, softcap = 50.0)]
            : [SgShape(window = 0)])
        var inscope rows_list <- (sweep ? [1, 3, 64, 256, 1024, 4096] : [64, 256, 1024, 4096])
        var inscope qoffs <- (sweep ? [0, 8192, 61440, 122880] : [0, 8192, 122880])
        let only_hs = to_int(args |> find_value_after("hs"))
        var bad = 0
        var lines = 0
        for (hd in heads_list) {
          continue if (only_hs != 0 && hd.hsi != only_hs)
          for (sh in shapes) {
            let qd = hd.heads * hd.hsi
            let kvd = (hd.heads / hd.kvmul) * hd.hsi
            let scale = 1.0 / sqrt(float(hd.hsi))
            let part_dims = min(hd.hsi, 128)
            let head_parts = hd.hsi / part_dims
            print("{hd.name}, window {sh.window}, sinks {sh.hass}, softcap {sh.softcap}: window rows / keys behind, then an arm a line: ms | of the trio | largest difference from the trio over its peak (bar {BAR}) [splits]\n")
            for (mp in rows_list) {
                for (qoff in qoffs) {
                    let nk = qoff + mp
                    continue if (nk < 64)   //! a window under one 64-key block takes the decode's fused attention
                    let nk64 = (nk + 63) / 64 * 64
                    let ka = AttnArgs(qd = uint(qd), kv_dim = uint(kvd), head_size = uint(hd.hsi), kv_mul = uint(hd.kvmul), npos = uint(nk),
                        np32 = uint(nk64), scale = 1.0, qoff = uint(qoff), qrows = uint(mp), window = uint(sh.window), softcap = sh.softcap,
                        hass = sh.hass ? 1u : 0u, uend = 0u, ulo = 0u, ring = 0u)
                    var qh <- race_halves(int64(mp) * int64(qd), 0x1234567u, scale)
                    let kvrows = int64(nk64 + 64)
                    var kh <- race_halves(kvrows * int64(kvd), 0x89abcdeu, 1.0)
                    var vh <- race_halves(kvrows * int64(kvd), 0x3141592u, 1.0)
                    var qf <- floats_from_halves(qh)
                    var kf <- floats_from_halves(kh)
                    var vf <- floats_from_halves(vh)
                    let mp32 = (mp + 31) / 32 * 32
                    var bq = metal_buffer_from(dev, uint64(mp * qd * 2), unsafe(addr<void?>(qh[0])))
                    var bk = metal_buffer_from(dev, uint64(kvrows * int64(kvd) * 2l), unsafe(addr<void?>(kh[0])))
                    var bv = metal_buffer_from(dev, uint64(kvrows * int64(kvd) * 2l), unsafe(addr<void?>(vh[0])))
                    qf |> resize(mp32 * qd)   //! the trio reads whole 32-row tiles
                    var bqf = metal_buffer_from(dev, uint64(mp32 * qd * 4), unsafe(addr<void?>(qf[0])))
                    var bkf = metal_buffer_from(dev, uint64(kvrows * int64(kvd) * 4l), unsafe(addr<void?>(kf[0])))
                    var bvf = metal_buffer_from(dev, uint64(kvrows * int64(kvd) * 4l), unsafe(addr<void?>(vf[0])))
                    var bref = metal_buffer_from(dev, uint64(mp32 * qd * 4), null)
                    let slab = attn_slab_rows(int64(hd.heads), int64(nk64))
                    let pmx32 = (min(int64(mp), slab) + 31l) / 32l * 32l
                    var batt = metal_buffer_from(dev, uint64(int64(hd.heads) * pmx32 * int64(nk64) * 2l), null)
                    var bstat = metal_buffer_from(dev, uint64(int64(hd.heads) * pmx32 * 2l * 4l), null)
                    var ones <- [for (_h in range(hd.heads)); 1.0]
                    var bsink = metal_buffer_from(dev, uint64(hd.heads * 4), unsafe(addr<void?>(ones[0])))
                    let narms = length(hd.arms)
                    var nsplits, split_keys_of, tiles_of : array<int>
                    var bouts, bparts : array<MetalBuffer?>
                    nsplits |> reserve(narms)
                    split_keys_of |> reserve(narms)
                    tiles_of |> reserve(narms)
                    bouts |> reserve(narms)
                    bparts |> reserve(narms)
                    for (arm in hd.arms) {
                        let tiles = (mp + arm.tile_rows - 1) / arm.tile_rows
                        let tile_walk_keys = sh.window > 0 ? min(nk, sh.window + arm.tile_rows + 64) : nk
                        let want = clamp((TARGET_TGS + tiles * hd.heads - 1) / (tiles * hd.heads), 1, (tile_walk_keys + 63) / 64)
                        let plan = attn_flash_split_plan(AttnSplitBackEnd.simdgroup, int64(hd.hsi), int64(hd.heads), int64(mp), int64(nk), int64(sh.window))
                        let split_keys = int(arm.engine ? plan.split_keys : attn_flash_split_keys(int64(tile_walk_keys), int64(want), 64l))
                        let nsplit = arm.engine ? int(plan.nsplit) : (tile_walk_keys + split_keys - 1) / split_keys
                        nsplits |> push(nsplit)
                        split_keys_of |> push(split_keys)
                        tiles_of |> push(tiles)
                        bouts |> push(metal_buffer_from(dev, uint64(mp * qd * 4), null))
                        bparts |> push(metal_buffer_from(dev, uint64(int64(mp) * int64(hd.heads * head_parts) * int64(nsplit) * int64(part_dims + 4) * 4l), null))
                    }
                    var inscope us <- rounds_in_turn(queue, RaceClock(sites = 1, rounds = REPS, burn = BURN), narms + 1) $(enc; a, _i) {
                        if (a == 0) {
                            var p0 = 0
                            while (p0 < mp) {
                                let pn = int(min(int64(mp - p0), slab))
                                let pmp = (pn + 31) / 32 * 32
                                let pnk64 = (qoff + p0 + pn + 63) / 64 * 64
                                var pka = ka
                                pka.qoff = uint(qoff + p0)
                                pka.qrows = uint(pmp)
                                pka.npos = uint(qoff + p0 + pn)
                                pka.np32 = uint(pnk64)
                                kn_pipeline(enc, pso_qk)
                                kn_tgmem(enc, metal_attn_qk_msl_tgmem, 0)
                                kn_buffer(enc, bqf, uint64(p0 * qd * 4), 0)
                                kn_buffer(enc, bkf, 0ul, 1)
                                kn_buffer(enc, batt, 0ul, 2)
                                kn_kargs(enc, pka, 3)
                                kn_dispatch(enc, uint3(uint(pmp / 32), uint(pnk64 / 32), uint(hd.heads)), uint3(128u, 1u, 1u))
                                kn_pipeline(enc, pso_rs)
                                kn_tgmem(enc, metal_attn_rowstat_msl_tgmem, 0)
                                kn_buffer(enc, batt, 0ul, 0)
                                kn_kargs(enc, pka, 1)
                                kn_buffer(enc, bstat, 0ul, 2)
                                kn_buffer(enc, bsink, 0ul, 20)
                                kn_dispatch(enc, uint3(uint(pn), uint(hd.heads), 1u), uint3(128u, 1u, 1u))
                                kn_pipeline(enc, pso_av)
                                kn_tgmem(enc, metal_attn_av_msl_tgmem, 0)
                                kn_buffer(enc, batt, 0ul, 0)
                                kn_buffer(enc, bvf, 0ul, 1)
                                kn_buffer(enc, bref, uint64(p0 * qd * 4), 2)
                                kn_kargs(enc, pka, 3)
                                kn_buffer(enc, bstat, 0ul, 4)
                                kn_dispatch(enc, uint3(uint(pmp / 32), uint(hd.hsi / 32), uint(hd.heads)), uint3(128u, 1u, 1u))
                                p0 += pn
                            }
                            return
                        }
                        let k = a - 1
                        let arm = hd.arms[k]
                        let nsplit = nsplits[k]
                        let writes_rows = nsplit == 1 && !sh.hass
                        kn_pipeline(enc, arm.pso)
                        kn_tgmem(enc, arm.tgmem, 0)
                        kn_buffer(enc, bq, 0ul, 0)
                        kn_buffer(enc, bk, 0ul, 1)
                        kn_buffer(enc, bv, 0ul, 2)
                        kn_buffer(enc, writes_rows ? bouts[k] : bparts[k], 0ul, 3)
                        var ea = attn_flash_split_args(ka, uint(split_keys_of[k]), uint(nsplit))
                        kn_kargs(enc, ea, 4)
                        kn_dispatch(enc, uint3(uint(tiles_of[k]), uint(hd.heads), uint(nsplit)), uint3(uint(arm.tg_threads), 1u, 1u))
                        if (!writes_rows) {
                            var ca = SqAttnCombDArgs(nchmax = uint(nsplit), nheads = uint(hd.heads * head_parts), hs = uint(part_dims),
                                hass = sh.hass ? 1u : 0u, hdiv = uint(head_parts))
                            enc_attn_flash_comb_c_pso(enc, pso_comb, bparts[k], bouts[k], 0ul, ca, bsink, int64(hd.heads * head_parts), int64(mp))
                        }
                    }
                    let trio_us = best_us(us[0])
                    print("  {mp} / {qoff} | trio {trio_us < 0.0lf ? "a chain failed" : fmt(":.3f", trio_us / 1000.0lf)}\n")
                    lines++
                    bad += trio_us < 0.0lf ? 1 : 0
                    for (k in range(narms)) {
                        let arm_us = best_us(us[k + 1])
                        let rel = ptr_peak_rel(floats_of(bouts[k]), floats_of(bref), int64(mp) * int64(qd))
                        if (arm_us < 0.0lf || trio_us < 0.0lf) {
                            print("    {hd.arms[k].arm_name}: a chain failed, no time\n")
                            bad++
                        } elif (!(rel <= BAR)) {
                            print("    {hd.arms[k].arm_name}: WRONG - largest difference {rel} of the trio's peak, over the bar {BAR}\n")
                            bad++
                        } else {
                            print("    {hd.arms[k].arm_name} | {fmt(":.3f", arm_us / 1000.0lf)} | {fmt(":.2f", arm_us / trio_us)} | {rel} [{nsplits[k]}]\n")
                        }
                        lines++
                    }
                    for (b in bouts) {
                        metal_release(b)
                    }
                    for (b in bparts) {
                        metal_release(b)
                    }
                    metal_release(bq)
                    metal_release(bk)
                    metal_release(bv)
                    metal_release(bqf)
                    metal_release(bkf)
                    metal_release(bvf)
                    metal_release(bref)
                    metal_release(batt)
                    metal_release(bstat)
                    metal_release(bsink)
                    delete qh
                    delete kh
                    delete vh
                    delete qf
                    delete kf
                    delete vf
                    delete ones
                    delete nsplits
                    delete split_keys_of
                    delete tiles_of
                    bouts |> clear()
                    bparts |> clear()
                }
            }
          }
        }
        heads_list |> clear()
        if (bad > 0 || lines == 0) {
            panic("flash_sg_race: {bad} line(s) missed the bar or failed a chain, {lines} printed")
        }
    } else {
        print("no das_metal on this build\n")
    }
}

//! the best of an arm's timed rounds in us, -1 where a round's chain failed
def private best_us(rounds : array<double>) : double {
    var best = -1.0lf
    for (r in rounds) {
        return -1.0lf if (r < 0.0lf)
        best = best < 0.0lf ? r : min(best, r)
    }
    return best
}
