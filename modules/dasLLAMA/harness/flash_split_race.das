options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0
options disable_forward

// The prefill window's f16 attention at every head the stocked models carry: the score slab's device pair (QK into the slab,
// the row softmax, AV - pieced by `attn_slab_rows` as the window pieces it) against the one-pass flash with its key walk cut
// into splits merged by the decode combine - the engine's `MetalAttnFlashSplit*` stamps and the lab's lost layouts
// (`LabFlash*`) - the splits sized to bring the grid to `TARGET_TGS` threadgroups. Each arm's output against the pair's,
// every element. Rounds: `race_pair_ms`, best of REPS.
// Run alone: bin/daslang -jit modules/dasLLAMA/harness/flash_split_race.das

require math
require strings
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill
require _metal_race_fixture
require dasllama/dasllama_metal_lens
require _flash_split_kernels

let REPS = 3
let BAR = 2.0e-2
let TARGET_TGS = int(PF_ATTN_SPLIT_TGS)

//! whether the `n` floats at `a` are all finite
def private all_finite_ptr(a : float const?; n : int64) : bool {
    for (i in range64(n)) {
        return false if (!is_finite(unsafe(a[i])))
    }
    return true
}

def private find_value_after(args : array<string>; key : string) : string {
    for (i in range(length(args) - 1)) {
        return args[i + 1] if (args[i] == key)
    }
    return "0"
}

//! a shape the engine's stamps run beyond the base walk: a grid target, a sliding window, sinks
struct SweepShape {
    tgs : int
    window : int
    hass : bool
    min_keys : int = 0   //!< 0: the engine's floor
}

//! a head class the race walks: the model shape, and the split stamp's pipeline and layout
struct HeadCase {
    name : string
    hsi : int
    heads : int
    kvmul : int
    pso : MetalComputePipeline?
    tgmem : uint64
    ds : int
    spd : int
    rg : int
    hsh : bool   //!< the tile's rows are the query heads of one K/V head
    engine : bool   //!< the engine's stamp, its `AttnFlashArgs`; the lab's take `FlashSplitArgs`
}

[export]
def main {   // nolint:STYLE037,STYLE038 — one-shot race harness
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        g_lab_pso_h128r1 = race_pso(dev, LabFlashH128R1_lab_flash_split_msl, LabFlashH128R1_lab_flash_split_msl_entry, LabFlashH128R1_lab_flash_split_msl_fastmath)
        g_lab_pso_h256r1 = race_pso(dev, LabFlashH256R1_lab_flash_split_msl, LabFlashH256R1_lab_flash_split_msl_entry, LabFlashH256R1_lab_flash_split_msl_fastmath)
        g_lab_pso_h512k4 = race_pso(dev, LabFlashH512K4_lab_flash_split_msl, LabFlashH512K4_lab_flash_split_msl_entry, LabFlashH512K4_lab_flash_split_msl_fastmath)
        g_lab_pso_h128r4 = race_pso(dev, LabFlashH128R4_lab_flash_split_msl, LabFlashH128R4_lab_flash_split_msl_entry, LabFlashH128R4_lab_flash_split_msl_fastmath)
        g_lab_pso_st512r2 = race_pso(dev, LabFlashSt512R2_lab_flash_st_msl, LabFlashSt512R2_lab_flash_st_msl_entry, LabFlashSt512R2_lab_flash_st_msl_fastmath)
        g_lab_pso_st512r3 = race_pso(dev, LabFlashSt512R3_lab_flash_st_msl, LabFlashSt512R3_lab_flash_st_msl_entry, LabFlashSt512R3_lab_flash_st_msl_fastmath)
        g_lab_pso_kp512 = race_pso(dev, LabFlashKP512_lab_flash_kp_msl, LabFlashKP512_lab_flash_kp_msl_entry, LabFlashKP512_lab_flash_kp_msl_fastmath)
        g_lab_pso_h512s = race_pso(dev, LabFlashH512S_lab_flash_split_msl, LabFlashH512S_lab_flash_split_msl_entry, LabFlashH512S_lab_flash_split_msl_fastmath)
        g_lab_pso_h512s2 = race_pso(dev, LabFlashH512S2_lab_flash_split_msl, LabFlashH512S2_lab_flash_split_msl_entry, LabFlashH512S2_lab_flash_split_msl_fastmath)
        g_lab_pso_h256s = race_pso(dev, LabFlashH256S_lab_flash_split_msl, LabFlashH256S_lab_flash_split_msl_entry, LabFlashH256S_lab_flash_split_msl_fastmath)
        var pso_e64 = race_pso(dev, metal_attn_flash_split64_msl, metal_attn_flash_split64_msl_entry, metal_attn_flash_split64_msl_fastmath)
        var pso_e96 = race_pso(dev, metal_attn_flash_split96_msl, metal_attn_flash_split96_msl_entry, metal_attn_flash_split96_msl_fastmath)
        var pso_e128 = race_pso(dev, metal_attn_flash_split128_msl, metal_attn_flash_split128_msl_entry, metal_attn_flash_split128_msl_fastmath)
        var pso_e256 = race_pso(dev, metal_attn_flash_split256_msl, metal_attn_flash_split256_msl_entry, metal_attn_flash_split256_msl_fastmath)
        var pso_e512 = race_pso(dev, metal_attn_flash_split512_msl, metal_attn_flash_split512_msl_entry, metal_attn_flash_split512_msl_fastmath)
        var pso_comb = race_pso(dev, metal_sq_attn_comb_d_msl, metal_sq_attn_comb_d_msl_entry, metal_sq_attn_comb_d_msl_fastmath)
        var pso_qk128 = race_pso(dev, MetalAttnQKDev128_metal_attn_qk_dev_msl, MetalAttnQKDev128_metal_attn_qk_dev_msl_entry, MetalAttnQKDev128_metal_attn_qk_dev_msl_fastmath)
        var pso_qk32 = race_pso(dev, MetalAttnQKDev_metal_attn_qk_dev_msl, MetalAttnQKDev_metal_attn_qk_dev_msl_entry, MetalAttnQKDev_metal_attn_qk_dev_msl_fastmath)
        var pso_px = race_pso(dev, metal_attn_pexp_msl, metal_attn_pexp_msl_entry, metal_attn_pexp_msl_fastmath)
        var pso_av128 = race_pso(dev, MetalAttnAVDev128_metal_attn_av_dev_msl, MetalAttnAVDev128_metal_attn_av_dev_msl_entry, MetalAttnAVDev128_metal_attn_av_dev_msl_fastmath)
        var pso_av32 = race_pso(dev, MetalAttnAVDev_metal_attn_av_dev_msl, MetalAttnAVDev_metal_attn_av_dev_msl_entry, MetalAttnAVDev_metal_attn_av_dev_msl_fastmath)
        var pso_avt128 = race_pso(dev, MetalAttnAVDev128Tail_metal_attn_av_dev_msl, MetalAttnAVDev128Tail_metal_attn_av_dev_msl_entry, MetalAttnAVDev128Tail_metal_attn_av_dev_msl_fastmath)
        var pso_avt32 = race_pso(dev, MetalAttnAVDevTail_metal_attn_av_dev_msl, MetalAttnAVDevTail_metal_attn_av_dev_msl_entry, MetalAttnAVDevTail_metal_attn_av_dev_msl_fastmath)
        if (pso_e64 == null || pso_e96 == null || pso_e128 == null || pso_e256 == null || pso_e512 == null || g_lab_pso_h128r4 == null || g_lab_pso_h128r1 == null || g_lab_pso_h256r1 == null || g_lab_pso_h512k4 == null
                || g_lab_pso_kp512 == null || g_lab_pso_st512r2 == null || g_lab_pso_st512r3 == null || g_lab_pso_h512s == null || g_lab_pso_h512s2 == null || g_lab_pso_h256s == null || pso_comb == null || pso_qk128 == null || pso_qk32 == null || pso_px == null || pso_av128 == null
                || pso_av32 == null || pso_avt128 == null || pso_avt32 == null) {
            return
        }
        var cases <- [
            HeadCase(name = "head 64, 32 q / 8 kv (Llama-3.2-1B)", hsi = 64, heads = 32, kvmul = 4, pso = pso_e64, tgmem = metal_attn_flash_split64_msl_tgmem, engine = true, ds = 64, spd = 1, rg = 2),
            HeadCase(name = "head 96, 32 q / 32 kv (Phi-3)", hsi = 96, heads = 32, kvmul = 1, pso = pso_e96, tgmem = metal_attn_flash_split96_msl_tgmem, engine = true, ds = 96, spd = 1, rg = 2),
            HeadCase(name = "head 128, 32 q / 8 kv (Llama-3.1-8B)", hsi = 128, heads = 32, kvmul = 4, pso = pso_e128, tgmem = metal_attn_flash_split128_msl_tgmem, engine = true, ds = 128, spd = 1, rg = 2),
            HeadCase(name = "head 128, 16-row tile", hsi = 128, heads = 32, kvmul = 4, pso = g_lab_pso_h128r1, tgmem = LabFlashH128R1_lab_flash_split_msl_tgmem, ds = 128, spd = 1, rg = 1),
            HeadCase(name = "head 128, 64-row tile", hsi = 128, heads = 32, kvmul = 4, pso = g_lab_pso_h128r4, tgmem = LabFlashH128R4_lab_flash_split_msl_tgmem, ds = 128, spd = 1, rg = 4),
            HeadCase(name = "head 256, 16 q / 2 kv (Qwen4-35B)", hsi = 256, heads = 16, kvmul = 8, pso = pso_e256, tgmem = metal_attn_flash_split256_msl_tgmem, engine = true, ds = 128, spd = 2, rg = 2),
            HeadCase(name = "head 256, 16-row tile", hsi = 256, heads = 16, kvmul = 8, pso = g_lab_pso_h256r1, tgmem = LabFlashH256R1_lab_flash_split_msl_tgmem, ds = 128, spd = 2, rg = 1),
            HeadCase(name = "head 256, head-sharing, 32-row tile", hsi = 256, heads = 16, kvmul = 8, pso = g_lab_pso_h256s, tgmem = LabFlashH256S_lab_flash_split_msl_tgmem, ds = 128, spd = 2, rg = 2, hsh = true),
            HeadCase(name = "head 512, dims split, 16 rows (gemma-4 full layers)", hsi = 512, heads = 16, kvmul = 8, pso = pso_e512, tgmem = metal_attn_flash_split512_msl_tgmem, engine = true, ds = 128, spd = 4, rg = 1),
            HeadCase(name = "head 512, head-sharing, 16-row tile", hsi = 512, heads = 16, kvmul = 8, pso = g_lab_pso_h512s, tgmem = LabFlashH512S_lab_flash_split_msl_tgmem, ds = 128, spd = 4, rg = 1, hsh = true),
            HeadCase(name = "head 512, head-sharing, 32-row tile", hsi = 512, heads = 16, kvmul = 8, pso = g_lab_pso_h512s2, tgmem = LabFlashH512S2_lab_flash_split_msl_tgmem, ds = 128, spd = 4, rg = 2, hsh = true),
            HeadCase(name = "head 512, scores exchanged every 64 keys", hsi = 512, heads = 16, kvmul = 8, pso = g_lab_pso_h512k4, tgmem = LabFlashH512K4_lab_flash_split_msl_tgmem, ds = 128, spd = 4, rg = 1),
            HeadCase(name = "head 512, keys split", hsi = 512, heads = 16, kvmul = 8, pso = g_lab_pso_kp512, tgmem = LabFlashKP512_lab_flash_kp_msl_tgmem, ds = 128, spd = 4, rg = 1),
            HeadCase(name = "head 512, staged K/V, 32 rows", hsi = 512, heads = 16, kvmul = 8, pso = g_lab_pso_st512r2, tgmem = LabFlashSt512R2_lab_flash_st_msl_tgmem, ds = 128, spd = 4, rg = 2),
            HeadCase(name = "head 512, staged K/V, 48 rows", hsi = 512, heads = 16, kvmul = 8, pso = g_lab_pso_st512r3, tgmem = LabFlashSt512R3_lab_flash_st_msl_tgmem, ds = 128, spd = 4, rg = 3)]
        let sweep = has_value(get_command_line_arguments(), "sweep") || has_value(get_command_line_arguments(), "floors")   //! the engine's stamps alone: short windows, grid targets, features
        let floors = has_value(get_command_line_arguments(), "floors")   //! the split plan's key floor: 16 (none) to 512, with and without a window
        var inscope shapes <- (floors ? [SweepShape(tgs = TARGET_TGS, window = 0, min_keys = 16), SweepShape(tgs = TARGET_TGS, window = 0, min_keys = 128), SweepShape(tgs = TARGET_TGS, window = 0, min_keys = 256), SweepShape(tgs = TARGET_TGS, window = 0, min_keys = 512), SweepShape(tgs = TARGET_TGS, window = 1024, min_keys = 16), SweepShape(tgs = TARGET_TGS, window = 1024, min_keys = 128), SweepShape(tgs = TARGET_TGS, window = 1024, min_keys = 256), SweepShape(tgs = TARGET_TGS, window = 1024, min_keys = 512)]
            : sweep ? [SweepShape(tgs = 512), SweepShape(tgs = TARGET_TGS), SweepShape(tgs = 2048),
            SweepShape(tgs = TARGET_TGS, window = 1024), SweepShape(tgs = TARGET_TGS, hass = true)] : [SweepShape(tgs = TARGET_TGS)])
        var inscope rows_list <- (sweep ? [1, 3, 64, 256, 1024, 4096] : [64, 256, 1024, 4096])
        var inscope qoffs <- (sweep ? [8192, 61440, 122880] : [8192, 122880])
        let only_hs = to_int(get_command_line_arguments() |> find_value_after("hs"))   //! `hs <n>`: one head size alone, 0 every one
        for (hc in cases) {
          continue if ((sweep && !hc.engine) || (only_hs != 0 && hc.hsi != only_hs))
          for (sh in shapes) {
            let qd = hc.heads * hc.hsi
            let kvd = (hc.heads / hc.kvmul) * hc.hsi
            let scale = 1.0 / sqrt(float(hc.hsi))
            print("{hc.name}, grid {sh.tgs}, window {sh.window}, sinks {sh.hass}, key floor {sh.min_keys}: window rows / keys behind | pair ms | split flash ms (x pair) [splits]\n")
            for (mp in rows_list) {
                for (qoff in qoffs) {
                    let nk = qoff + mp
                    let nk64 = (nk + 63) / 64 * 64
                    let ka = AttnArgs(qd = uint(qd), kv_dim = uint(kvd), head_size = uint(hc.hsi), kv_mul = uint(hc.kvmul), npos = uint(nk),
                        np32 = uint(nk64), scale = 1.0, qoff = uint(qoff), qrows = uint(mp), window = uint(sh.window), softcap = 0.0,
                        hass = sh.hass ? 1u : 0u, uend = 0u,
                        ulo = 0u, ring = 0u)
                    var qh <- race_halves(int64(mp) * int64(qd), 0x1234567u, scale)
                    let kvrows = int64(nk64 + 64)
                    var kh <- race_halves(kvrows * int64(kvd), 0x89abcdeu, 1.0)
                    var vh <- race_halves(kvrows * int64(kvd), 0x3141592u, 1.0)
                    let kvb = uint64(kvrows * int64(kvd) * 2l)
                    var bq = metal_buffer_from(dev, uint64(mp * qd * 2), unsafe(addr<void?>(qh[0])))
                    var bk = metal_buffer_from(dev, kvb, unsafe(addr<void?>(kh[0])))
                    var bv = metal_buffer_from(dev, kvb, unsafe(addr<void?>(vh[0])))
                    var bref = metal_buffer_from(dev, uint64((mp + 127) / 128 * 128 * qd * 4), null)   //! the pair writes whole row tiles
                    var bout = metal_buffer_from(dev, uint64(mp * qd * 4), null)
                    let slab = attn_slab_rows(int64(hc.heads), int64(nk64))
                    let pmx = min(int64(mp), slab)
                    var batt = metal_buffer_from(dev, uint64(int64(hc.heads) * ((pmx + 31l) / 32l * 32l) * int64(nk64) * 2l), null)
                    var bstat = metal_buffer_from(dev, uint64(hc.heads * mp * 2 * 4), null)
                    var ones <- [for (_h in range(hc.heads)); 1.0]
                    var bsink = metal_buffer_from(dev, uint64(hc.heads * 4), unsafe(addr<void?>(ones[0])))
                    let grow = hc.hsh ? mp * hc.kvmul : mp   //! the tile rows: a token's query heads under head-sharing
                    let gy = hc.hsh ? hc.heads / hc.kvmul : hc.heads
                    let tgs = ((grow + hc.rg * 16 - 1) / (hc.rg * 16)) * gy
                    let plan = attn_flash_split_plan(int64(hc.hsi), int64(hc.heads), int64(mp), int64(nk), int64(sh.window), int64(sh.tgs), int64(sh.min_keys))
                    let nsplit = hc.engine ? int(plan.nsplit) : clamp((sh.tgs + tgs - 1) / tgs, 1, (nk + 15) / 16)
                    let split_keys = int(hc.engine ? plan.split_keys : attn_flash_split_keys(int64(nk), int64(nsplit)))
                    let writes_rows = hc.engine && nsplit == 1 && !sh.hass   //! the engine's one split writes the rows, no merge
                    var sa = FlashSplitArgs(qd = uint(qd), kv_dim = uint(kvd), kv_mul = uint(hc.kvmul), heads = uint(hc.heads), qoff = uint(qoff),
                        qrows = uint(mp), ch = uint(split_keys), nsplit = uint(nsplit))
                    var bpart = metal_buffer_from(dev, max(plan.part_bytes, uint64(int64(mp) * int64(hc.heads * hc.spd) * int64(nsplit) * int64(hc.ds + 4) * 4l)), null)
                    var rts <- [for (_r in range(mp)); RouteAt(koff = 0ul, voff = 0ul, cap = 0l, cnt = int64(nsplit * 32))]
                    var brt = route_table_buffer(dev, rts)
                    var ca = SqAttnCombDArgs(nchmax = uint(nsplit), nheads = uint(hc.heads * hc.spd), hs = uint(hc.ds), hass = sh.hass ? 1u : 0u,
                        hdiv = uint(hc.spd))
                    var t_pair = -1.0lf
                    var t_split = -1.0lf
                    race_pair_ms(queue, REPS, t_pair, t_split, $(enc) {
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
                            let w128 = pmp % 128 == 0
                            let mt = w128 ? 128 : 32
                            kn_pipeline(enc, w128 ? pso_qk128 : pso_qk32)
                            kn_buffer(enc, bq, uint64(p0 * qd * 2), 0)
                            kn_buffer(enc, bk, 0ul, 1)
                            kn_buffer(enc, batt, 0ul, 2)
                            kn_kargs(enc, pka, 3)
                            kn_dispatch(enc, uint3(uint(pmp / mt), uint(pnk64 / 64), uint(hc.heads)), uint3(128u, 1u, 1u))
                            kn_pipeline(enc, pso_px)
                            kn_tgmem(enc, metal_attn_pexp_msl_tgmem, 0)
                            kn_buffer(enc, batt, 0ul, 0)
                            kn_kargs(enc, pka, 1)
                            kn_buffer(enc, bstat, 0ul, 2)
                            kn_buffer(enc, bsink, 0ul, 20)
                            kn_dispatch(enc, uint3(uint(pn), uint(hc.heads), 1u), uint3(128u, 1u, 1u))
                            kn_pipeline(enc, w128 ? pso_av128 : pso_av32)
                            kn_buffer(enc, batt, 0ul, 0)
                            kn_buffer(enc, bv, 0ul, 1)
                            kn_buffer(enc, bref, uint64(p0 * qd * 4), 2)
                            kn_kargs(enc, pka, 3)
                            kn_buffer(enc, bstat, 0ul, 4)
                            kn_dispatch(enc, uint3(uint(pmp / mt), uint(hc.hsi / 64), uint(hc.heads)), uint3(128u, 1u, 1u))
                            if (hc.hsi % 64 != 0) {
                                kn_pipeline(enc, w128 ? pso_avt128 : pso_avt32)
                                kn_buffer(enc, batt, 0ul, 0)
                                kn_buffer(enc, bv, 0ul, 1)
                                kn_buffer(enc, bref, uint64(p0 * qd * 4), 2)
                                kn_kargs(enc, pka, 3)
                                kn_buffer(enc, bstat, 0ul, 4)
                                kn_dispatch(enc, uint3(uint(pmp / mt), 1u, uint(hc.heads)), uint3(128u, 1u, 1u))
                            }
                            p0 += pn
                        }
                    }, $(enc) {
                        kn_pipeline(enc, hc.pso)
                        kn_tgmem(enc, hc.tgmem, 0)
                        kn_buffer(enc, bq, 0ul, 0)
                        kn_buffer(enc, bk, 0ul, 1)
                        kn_buffer(enc, bv, 0ul, 2)
                        kn_buffer(enc, writes_rows ? bout : bpart, 0ul, 3)
                        if (hc.engine) {
                            var ea = attn_flash_split_args(ka, uint(split_keys), uint(nsplit))
                            kn_kargs(enc, ea, 4)
                        } else {
                            kn_kargs(enc, sa, 4)
                        }
                        kn_dispatch(enc, uint3(uint((grow + hc.rg * 16 - 1) / (hc.rg * 16)), uint(gy), uint(nsplit)), uint3(uint(32 * hc.spd * hc.rg), 1u, 1u))
                        return if (writes_rows)
                        kn_pipeline(enc, pso_comb)
                        kn_tgmem(enc, metal_sq_attn_comb_d_msl_tgmem, 0)
                        kn_buffer(enc, bpart, 0ul, 0)
                        kn_buffer(enc, bout, 0ul, 1)
                        kn_buffer(enc, brt, 0ul, 2)
                        kn_kargs(enc, ca, 3)
                        kn_buffer(enc, bsink, 0ul, 20)
                        kn_dispatch(enc, uint3(uint(hc.heads * hc.spd), uint(mp), 1u), uint3(128u, 1u, 1u))
                    })
                    let rel = ptr_maxrel(floats_of(bout), floats_of(bref), int64(mp) * int64(qd))
                    let side = !is_finite(rel) ? (all_finite_ptr(floats_of(bref), int64(mp) * int64(qd)) ? " (the split's)" : " (the pair's)") : ""
                    print("  {mp} / {qoff} | {fmt(":.3f", t_pair)} | {race_cell(t_split, t_pair, rel, BAR)}{side} [{nsplit}]\n")
                    metal_release(bq)
                    metal_release(bk)
                    metal_release(bv)
                    metal_release(bref)
                    metal_release(bout)
                    metal_release(batt)
                    metal_release(bstat)
                    metal_release(bsink)
                    metal_release(bpart)
                    metal_release(brt)
                    delete rts
                    delete qh
                    delete kh
                    delete vh
                    delete ones
                }
            }
          }
        }
        cases |> clear()
    } else {
        print("no das_metal on this build\n")
    }
}
