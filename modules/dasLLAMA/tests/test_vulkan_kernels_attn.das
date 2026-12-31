options gen2
options _function_length = 0   // one flat gate per kernel arm: fixture build, dispatch, compare (the tier suites' shape)
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require math
require strings
require daslib/enum_trait
require dasllama/dasllama_math
require _compares
require _attn_oracle   // the batched decode attention cells' oracle
require _kernel_oracles   // qsa_list_ref, hashed_blocks: the gather cell's lists and picks
require _kv_codec_oracles   // nolint:STYLE030,LINT019 - the block-codec mirrors, read under the vulkan static_if
require _moe_routing_oracles
require _vk_kq_fixtures
require ?vulkan _vkd_toy
require ?vulkan _vkd_oracles
require ?vulkan _vk_codec_attn
require ?vulkan vulkan
require ?vulkan vulkan/vulkan_boost
require ?vulkan dasllama/dasllama_env   // vk_alt_pinned
require ?vulkan dasllama/dasllama_vulkan_common
require ?vulkan dasllama/dasllama_vulkan_classes
require dasllama/dasllama_gpu_math   // the softcap cells' oracle
require dasllama/dasllama_gpu_kernels_discrete   // FA_LAZY_M, FA_MAX_BIAS: the gather cell's replay of its running max
require ?vulkan dasllama/dasllama_vulkan_prefill
require ?vulkan dasllama/dasllama_vulkan_decode   // the batched decode attention classes
require ?vulkan dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema   // nolint:STYLE029,STYLE030,LINT019 — the darwin world reads its kqformat re-export; the vulkan arm requires kqformat itself
require dasllama/dasllama_common
require dasllama/dasllama_arch_qwen35
require daslib/strings_boost
require daslib/math_bits   // nolint:STYLE030,LINT019 — the vulkan cells' NaN sentinel and read-back planes by bit pattern, unused in the darwin world
require daslib/f16_cvt   // nolint:STYLE030,LINT019 — the half conversions of the vulkan cells, unused in the darwin world
require _discrete_cells   // nolint:STYLE030,LINT019 — the cells both homes run, unused in the darwin world

//! The Vulkan tier's attention classes against their CPU oracles, one cell a class family: decode attention over every
//! codec arm and the f32 mirror, the prefill attention class, the cm2 and KHR flash tiles (plain, windowed, with sinks,
//! gated, softcapped, under the indexer's masks), the batched decode and chunked attention tiles, the h128 coopmat tile and the f16-mirror reader
//! stamps. Skips: every cell without dasVulkan or a Vulkan device; the cm2 arms off a coopmat2 device created in cm2 mode;
//! the KHR arms without KHR cooperative matrices at subgroup 32; the batched decode attention cells on a device under the
//! classes' workgroup footprint; the cells that move the KHR flash slots between their stand-ins (the tile-first alternates,
//! the small-tile twins) under a `DASLLAMA_VK_ALT_STAMPS` pin; a class rail a device declines.

//! the kernel cells' approx bar with a poison past the expectation's largest magnitude, outside the bar at any scale
let private BAR_APPROX_CTRL = Bar(rel = APPROX_REL, poison_of_max = true, poison_abs = 0.5)

[test(description = "Decode attention with the Q8_0 or Q8_K requant folded into its store matches the CPU oracle row quantized at 1e-4 relative, unsplit and split, heads of 64, 256 and 512, the two-head slab bit for bit the four-head stamp")]
def test_vkd_da_attn_rqk(t0 : T?) {
    t0 |> run("decode attention with the requant folded into its store == the CPU oracle's row, quantized: Q8_0 and Q8_K, the pass and the combine, the 256 and 512 heads") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!da_attn_stamps_ensure(KVDtype.f32)) {
                t |> skip("no Vulkan device")
                return
            }
            //! the two-head slab on the groups it serves - two heads a group (gemma-4's shape at 256 and 512), one head a group
            //! (the dead lane through the pass's store and through the combine) - each held bit for bit to the four-head stamp
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 64, nheads = 4, kv_mul = 2, fold = Fold.q8_0, g4_twin = true))   //! the pass's own Q8_0 store
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 64, nheads = 4, kv_mul = 2, fold = Fold.q8_0, nsplit = 8, g4_twin = true))   //! the last piece's combine (three empty pieces)
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 256, nheads = 2, kv_mul = 2, keys = 70, fold = Fold.q8_k, g4_twin = true))   //! one superblock a head, the pass
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 256, nheads = 2, kv_mul = 1, keys = 70, fold = Fold.q8_k, g4_twin = true))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 256, nheads = 2, kv_mul = 1, keys = 70, fold = Fold.q8_k, nsplit = 4, g4_twin = true))   //! ... the last piece's combine
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 512, nheads = 2, kv_mul = 2, keys = 70, fold = Fold.q8_k, nsplit = 4, g4_twin = true))   //! the wide head: two superblocks
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 512, nheads = 2, kv_mul = 2, keys = 70, fold = Fold.q8_0))   //! the wide head's Q8_0 blocks, the pass
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 64, nheads = 4, kv_mul = 4, fold = Fold.q8_0))   //! the four-head slab's own store
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 64, nheads = 4, kv_mul = 4, fold = Fold.q8_0, nsplit = 8))   //! ... and its combine's
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "Decode attention over the f32 mirror matches the CPU oracle at 1e-4 relative on every codec arm path, plus a 4.0 softcap and the gpt-oss sink stamps over f32 and f16 mirrors, whole and split")]
def test_vkd_da_attn(t0 : T?) {
    t0 |> run("decode attention class kernel == the CPU oracle (chunk boundary)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(da_attn_stamps_ensure(KVDtype.f32) && da_attn_stamps_ensure(KVDtype.f16))) {
                t |> skip("no Vulkan device")
                return
            }
            codec_attn_arms(t, KVDtype.f32)
            //! a two-head group's softcap (gemma-2's 4.0 cap the scaled scores overrun), whole and in eight key pieces
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 64, nheads = 4, kv_mul = 2, cap = 4.0))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 64, nheads = 4, kv_mul = 2, cap = 4.0, nsplit = 8))
            //! the sink stamp over a two-head group (gpt-oss): the pass folding the sink at its store, and the last piece's
            //! combine seeding it - over the f32 mirror and over the f16 one (the resident driver's kv16 form)
            for (kv in fixed_array(KVDtype.f32, KVDtype.f16)) {
                codec_attn_arm(t, CodecAttn(kv = kv, hs = 64, nheads = 4, kv_mul = 2, sink = true))
                codec_attn_arm(t, CodecAttn(kv = kv, hs = 64, nheads = 4, kv_mul = 2, sink = true, nsplit = 8))
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "Decode attention matches the CPU oracle at 1e-4 relative on ragged key groups, a full four-head slab, a short last slab, a 24-word head and two or four rows a dispatch, split arms resubmitted on reset counters")]
def test_vkd_da_attn_shapes(t0 : T?) {
    t0 |> run("decode attention at the shapes the fixed cells leave out == the CPU oracle: ragged key groups, a full four-head slab, a short last slab, a 24-word head, two rows a dispatch") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!da_attn_stamps_ensure(KVDtype.f32)) {
                t |> skip("no Vulkan device")
                return
            }
            //! every split arm dispatches twice over the counters the first left: the arrival counters the pass resets rearm
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 96, nheads = 4, kv_mul = 1))   //! 21 key groups of 12 words: the ragged group count, no fold
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 96, nheads = 4, kv_mul = 1, nsplit = 4, resubmit = true))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 128, nheads = 8, kv_mul = 4))   //! a full four-head slab (`live` 4): two fold rounds at subgroup 32
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 128, nheads = 8, kv_mul = 4, nsplit = 8, resubmit = true))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 64, nheads = 10, kv_mul = 5))   //! a short last slab: `live` 1 on each kv head's second slab
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 192, nheads = 2, kv_mul = 2, keys = 70))   //! 24 words a V row, not a power of two: no fold
            //! two rows a dispatch, each over its own mirror region: the row index and the slab arithmetic together, the
            //! four-head stamp over the same rows held to the two-head slab bit for bit
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 64, nheads = 4, kv_mul = 2, nrows = 2, g4_twin = true))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 64, nheads = 4, kv_mul = 2, nrows = 2, nsplit = 4, resubmit = true, g4_twin = true))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f32, hs = 64, nheads = 4, kv_mul = 2, nrows = 4, nsplit = 4, resubmit = true))
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The indexer layer's decode attention stamp (da_attn_f16_qsa) walks each row's pick list - the count, then the listed blocks' cells in order, none past the row's own position: over every block it is the plain f16 stamp bit for bit, and over sparse lists - one spanning three 256-cell chunks unsplit and two chunks in each of two key pieces, lists of two or three whole blocks that leave three of four and seven of eight pieces no cell, rows of their own lists, the unfinished block of one key and of three, no unfinished block - it matches the CPU attention over the listed blocks at 1e-4 relative; the oracle over every key, the one without the unfinished block, the one over each row's first keys in order as many as it walks cells, and the runs with a row's token-block count one higher or one lower all miss; the K/V mirror ends at the last row's last key")]
def test_vkd_da_attn_qsa(t0 : T?) {
    t0 |> run("the QSA stamp == the CPU attention over the blocks the rows' lists name plus the unfinished block") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(da_attn_stamps_ensure(KVDtype.f16) && ensure_da_attn_f16_qsa_cls())) {
                t |> skip("no Vulkan device")
                return
            }
            // 301 keys: 75 whole blocks of 4 and the unfinished block's one key (its three cells past the row unwalked); every block listed walks 301 cells, past the 256-cell chunk, so the running max rescales
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, keys = 301, qsa = QsaKeep.all, qsa_chunks = 2))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, keys = 301, nsplit = 4, qsa = QsaKeep.all))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, keys = 301, qsa = QsaKeep.sparse))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 256, nheads = 4, kv_mul = 4, keys = 301, qsa = QsaKeep.sparse))
            // 1501 keys: 151 blocks listed of 376, 601 cells walked - three chunks unsplit, two in each of two pieces
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, keys = 1501, qsa = QsaKeep.sparse, qsa_chunks = 3))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, keys = 1501, nsplit = 2, nrows = 2, qsa = QsaKeep.sparse, qsa_chunks = 2))
            // three or four blocks listed, 13 cells walked or fewer: one piece walks them all
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, keys = 301, nsplit = 4, qsa = QsaKeep.few, qsa_idle = 3))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, keys = 301, nsplit = 8, nrows = 3, qsa = QsaKeep.few, qsa_idle = 7))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, keys = 301, nsplit = 4, nrows = 2, qsa = QsaKeep.sparse))
            // 300 keys: no unfinished block; 303: one of three keys, its one cell past the row's position never walked
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, keys = 300, nsplit = 4, qsa = QsaKeep.sparse))
            codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, keys = 303, qsa = QsaKeep.sparse))
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The decode form of the KHR flash tile with the decode attention's combine-only dispatch matches the CPU attention a row within 2e-3: the rows of one session over one mirror region, each its own count of keys, heads of 512 and 256, one row to eight, the keys whole and in pieces, a gate and a window; every row at the last row's count lands outside the bar; each arm's dispatch, the drivers' grid, is the workgroups counted by hand")]
def test_vkd_da_attn_tile(t0 : T?) {
    t0 |> run("the flash tile's decode form + the combine-only dispatch == the CPU attention a row") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!da_attn_stamps_ensure(KVDtype.f16)) {
                t |> skip("no Vulkan device")
                return
            }
            if (!khr_kq_tile_on()) {
                t |> skip("device lacks KHR cooperative matrices at subgroup 32")
                return
            }
            if (!(ensure_fa_khr_dec_h512_cls() && ensure_fa_khr_dec_h256_cls() && ensure_fa_khr_dec_h128_cls())) {
                t |> skip("the flash tile's decode stamps decline on this device")
                return
            }
            tile_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 512, nheads = 8, kv_mul = 8, nrows = 8), 4l)   // gemma-4 E2B's global layer: 64 pairs, four tiles a kv head
            tile_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 512, nheads = 8, kv_mul = 8, nrows = 8, nsplit = 4), 16l)   // ... the keys in pieces
            tile_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 512, nheads = 8, kv_mul = 8, nrows = 1, keys = 320), 1l)   // one row: half a tile live, the region ending on a step
            tile_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 512, nheads = 8, kv_mul = 8, nrows = 3, nsplit = 8), 16l)   // a short last tile, more pieces than steps: empty pieces
            tile_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 256, nheads = 8, kv_mul = 2, nrows = 8), 4l)   // its sliding layer: four kv heads, a tile each
            tile_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 256, nheads = 8, kv_mul = 2, nrows = 4, nsplit = 2, window = 128), 8l)   // a window: each row's lower limit its own
            tile_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 256, nheads = 4, kv_mul = 4, nrows = 5, nsplit = 3, gated = true), 6l)   // a gate at the combine, a pair count off a tile
            tile_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 8, kv_mul = 4, nrows = 8, nsplit = 4, fixcnt = true), 16l)   // the block drafter's dense layer: every row over the same keys, the token block unread
            tile_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = 128, nheads = 4, kv_mul = 2, nrows = 5, fixcnt = true), 2l)   // ... a short tile
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the cells' dispatch of one flash stamp through the prefill's ladders, the grid from the arm's rows a workgroup; generic so a build without the vulkan module never infers it
def private enc_fa_tile(khr : bool; hs : int; gated, cap, sink, f16 : bool; raw; var h; var s; var pc; nheads, rows : int) {
    fa_stamp_enc(khr, int64(hs), gated, cap, sink, f16, raw, h, s, pc, fa_stamp_wgs(khr, int64(nheads), int64(rows)))
}

def private fa_arm_ensure(khr : bool) : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        for (hs in fixed_array(64l, 128l, 256l, 512l)) {
            if (!fa_stamp_pair_ensure(khr, hs, false, false, false, true)) return false
        }
        let h96_ok = khr || fa_stamp_pair_ensure(false, 96l, false, false, false, true)
        if (!h96_ok || !fa_stamp_pair_ensure(khr, 64l, false, false, true, true)) return false
    }
    return true
}

//! the f16-out twin is held to the f32 stamp's output through the clamp-convert, not to the oracle: the two stamps agree bit for bit
//! on a device that rounds the product to f32 before the f16 store, and within one f16 ulp on one that rounds the fused
//! multiply-convert once (RDNA3's compiler), where an f32 product on an f16 midpoint lands one step apart - `f16_store_rounds_once`
//! reads which off the device
def private f16_store_rounds_once : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (!ensure_vkd_mulcvt()) {
            return false
        }
        let n = 64
        //! a times b is 1 + 2^-11 + 2^-34 - 2^-46: past the f16 midpoint 1 + 2^-11 by less than half an f32 ulp, so an f32 product sits on
        //! the midpoint and ties to even (1), while the exact product rounds up (1 + 2^-10)
        var xs, ys : array<float>
        xs |> resize(n)
        ys |> resize(n)
        for (i in range(n)) {
            xs[i] = 1.0 + 0.00048828125 - 0.00000011920928955078125
            ys[i] = 1.0 + 0.00000011920928955078125
        }
        var hs : array<float16>
        with_cell_planes() $(var cp : CellPlanes) {
            let px = cp |> in_(xs)
            let py = cp |> in_(ys)
            let ph = cp |> out_words(int64(n) * 2l, NAN_SENTINEL_BITS)
            var s = cp |> cls_set(fixed_array(px, py, ph), @@set_vkd_mulcvt)
            var pc = VdArgs(n = uint(n))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_vkd_mulcvt(raw, h, s, pc, int64(n))
            }
            delete hs
            hs <- cp |> plane_as(ph, type<float16>, n)
        }
        let once = float(hs[0]) > 1.0
        to_log(LOG_INFO, "the f16 store probe: (1 + 2^-11 - 2^-23) x (1 + 2^-23) stores as {float(hs[0])} - the device rounds the product {once ? "once" : "to f32 first"}\n")
        delete xs
        delete ys
        delete hs
        return once
    } else {
        return false
    }
}

//! one f16 ulp at `v`
def private f16_ulp(v : float) : float => v == 0.0 ? 0.0 : exp2(floor(log2(abs(v))) - 10.0)

//! a ring arm's control holds: the ring's rows read a position a row (`flat`, empty on an arm with no ring) miss the oracle
def private fa_ring_control(t : T?; tag : string; flat, want : array<float>) {
    return if (empty(flat))
    t |> success(mismatch_approx(flat, want) > 0, "{tag} control: the ring's rows read a position a row miss the oracle")
}

//! a ring arm's control: the flash tile's dispatch again with `ring` 0, its out plane read back; nothing off an arm with no ring
def private fa_flat_read(var cp; khr : bool; hs : int; sink : bool; var sfa; pcf; nheads, rows, py : int) : array<float> {
    return <- array<float>() if (pcf.ring == 0u)
    var pflat = pcf
    pflat.ring = 0u
    cp |> plane_refill(py)
    cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
        enc_fa_tile(khr, hs, false, false, sink, false, raw2, h2, sfa, pflat, nheads, rows)
    }
    return <- cp |> plane_run(py)
}

//! `form` names the stand-in the KHR slots serve, in every message of the run
def private fa_tile_run(t : T?; khr : bool; form : string = "") {   // nolint:STYLE037,LINT019 — one arm table over both flash arms; the head-96 skip is its one branch past the limit
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let tag = khr ? "fa_khr{form}" : "fa_cm2"
        let once = f16_store_rounds_once()
        let nheads = 4
        let kv_mul = 2
        let rows = 77    // partial 64-tile: q0=64 has 13 valid rows — clamp loads + store discard run (the KHR tile: five 16-row tiles, the last 13 deep)
        let w0 = 64      // nonzero window base: the causal bound crosses K tiles mid-window
        let scale = 0.125
        //! the sink arms (gpt-oss): the h64 stamps seeded with a per-head sink logit, whole and under a sliding window
        //! the lead arm: the rows sit `lead` rows into the q and out planes (`FaArgs.row0`, a segment's window row base), the lead rows poison the tile must leave
        //! the ring arms: the K/V planes hold the last `ring` positions at their `kv_ring_row` slots, the rows past the ring the slack's value
        for (arm in fixed_array((hs = 64, window = 0, sink = false, lead = 0, ring = 0), (hs = 128, window = 0, sink = false, lead = 0, ring = 0),
                (hs = 256, window = 0, sink = false, lead = 0, ring = 0), (hs = 512, window = 0, sink = false, lead = 0, ring = 0),
                (hs = 128, window = 40, sink = false, lead = 0, ring = 0), (hs = 64, window = 0, sink = true, lead = 0, ring = 0),
                (hs = 64, window = 40, sink = true, lead = 0, ring = 0), (hs = 64, window = 0, sink = false, lead = 8, ring = 0),
                (hs = 128, window = 40, sink = false, lead = 0, ring = 128), (hs = 256, window = 40, sink = false, lead = 0, ring = 128),
                (hs = 96, window = 0, sink = false, lead = 0, ring = 0), (hs = 96, window = 40, sink = false, lead = 0, ring = 0))) {
            let hs = arm.hs
            continue if (khr && hs == 96)   // the KHR flash tile has no head-96 stamp (../ARCHITECTURE_GPU_SHARED_ATTN.md#flash-attn-tile)
            let window = arm.window   //! a sliding layer's arm: the queries attend the `window` positions up to their own
            let sink = arm.sink
            let lead = arm.lead
            let ring = arm.ring
            let qrows = lead + rows
            let stag = sink ? " sink" : (lead > 0 ? " row0 {lead}" : (ring > 0 ? " ring {ring}" : ""))
            var inscope sinkh : array<float>
            sinkh |> resize(nheads)
            for (hh in range(nheads)) {
                sinkh[hh] = 0.45 * float(hh) - 0.3   //! sink logits inside the scaled scores' range, one under and the rest over the row's typical max
            }
            let qd = nheads * hs
            let kvd = (nheads / kv_mul) * hs
            let kpos = w0 + rows
            let kpad = kpos + FA_MIRROR_SLACK_ROWS
            var inscope qh <- row_fill(rows * qd, 41, 0, 0.05, 1.8, 73)
            var inscope qfull : array<float>   //! the q plane the tile reads: `lead` rows of poison, then the rows
            qfull |> resize(qrows * qd)
            for (i in range(qrows * qd)) {
                qfull[i] = i < lead * qd ? 10000.0 : qh[i - lead * qd]
            }
            var inscope kh <- row_fill(kpos * kvd, 17, 0, 0.03, 1.4, 97)
            var inscope vh <- row_fill(kpos * kvd, 53, 0, 0.04, 1.7, 89)
            kh |> resize(kpad * kvd)
            vh |> resize(kpad * kvd)
            for (i in range(kpos * kvd, kpad * kvd)) {   //! the slack rows carry a large finite value, not zero: a masked probability that is not exactly zero would drag it into the output
                kh[i] = 10000.0
                vh[i] = 10000.0
            }
            var inscope kplane <- ring_laid_rows(kh, 1, kpad, kpos, kvd, ring, 0, 10000.0)
            var inscope vplane <- ring_laid_rows(vh, 1, kpad, kpos, kvd, ring, 0, 10000.0)
            var inscope y_cls : array<float>
            var inscope y_flat_read : array<float>   //! a ring arm's control: the ring's rows read a position a row
            var inscope y16_fused, y16_split : array<float16>
            with_cell_planes() $(var cp : CellPlanes) {
                let pq = cp |> in_(qfull)
                let pk = cp |> in_(kplane)
                let pv = cp |> in_(vplane)
                let pk_shadow16 = cp |> out_words(int64(kpad * kvd) * 2l, NAN_SENTINEL_BITS)
                let pv_shadow16 = cp |> out_words(int64(kpad * kvd) * 2l, NAN_SENTINEL_BITS)
                let py = cp |> out_(qrows * qd)
                //! the compared f16 planes under a NaN in both halves: a dead leg on either side reads as a mismatch
                let py16f = cp |> out_words(int64(qrows * qd) * 2l, NAN_SENTINEL_BITS)   // the f16-out twin's plane
                let py16s = cp |> out_words(int64(qrows * qd) * 2l, NAN_SENTINEL_BITS)   // the split pair's: f32 out -> the clamp-convert
                let psink = cp |> in_(sinkh)
                var sck = cp |> cls_set(fixed_array(pk, pk_shadow16), @@set_tower_clamp_cvt_cls)
                var scv = cp |> cls_set(fixed_array(pv, pv_shadow16), @@set_tower_clamp_cvt_cls)
                var sfa = fa_cell_set(cp, khr, sink, fixed_array(pq, pk_shadow16, pv_shadow16, py), psink)
                var sfa16 = fa_cell_set(cp, khr, sink, fixed_array(pq, pk_shadow16, pv_shadow16, py16f), psink)
                var scy = cp |> cls_set(fixed_array(py, py16s), @@set_tower_clamp_cvt_cls)
                var pcv = gk_f16_rows_args(uint(kpad * kvd))
                let cvtwgs = int64((kpad * kvd / 4 + 255) / 256)
                var pcf = FaArgs(rows = uint(rows), w0 = uint(w0), qd = uint(qd),
                    kvd = uint(kvd), kv_mul = uint(kv_mul), kvbase = 0u, scale = scale, window = uint(window), sinkoff = 0u, row0 = uint(lead),
                    ring = uint(ring))
                var pcy = gk_f16_rows_args(uint(qrows * qd))
                cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                    enc_tower_clamp_cvt_cls(raw2, h2, sck, pcv, cvtwgs)
                    enc_tower_clamp_cvt_cls(raw2, h2, scv, pcv, cvtwgs)
                    enc_fa_tile(khr, hs, false, false, sink, false, raw2, h2, sfa, pcf, nheads, rows)
                    enc_fa_tile(khr, hs, false, false, sink, true, raw2, h2, sfa16, pcf, nheads, rows)
                    enc_tower_clamp_cvt_cls(raw2, h2, scy, pcy, int64((qrows * qd / 4 + 255) / 256))   // the split pair's own convert over the f32 out: the fused twin's true peer
                }
                delete y_cls
                delete y16_fused
                delete y16_split
                var inscope y_full <- cp |> plane_run(py)
                var inscope y16f_full <- cp |> plane_as(py16f, type<float16>, qrows * qd)
                var inscope y16s_full <- cp |> plane_as(py16s, type<float16>, qrows * qd)
                var lead_moved = 0
                var lead_first = -1
                for (i in range(lead * qd)) {   //! the lead rows stay the out plane's NaN sentinel: the tile wrote nothing under its row base
                    if (unsafe(reinterpret<uint>(y_full[i])) != NAN_SENTINEL_BITS) {
                        lead_first = lead_first < 0 ? i : lead_first
                        lead_moved++
                    }
                }
                t |> equal(lead_moved, 0, "{tag} hs {hs}{stag}: the {lead} lead rows under the row base stay untouched ({lead_moved} elements written, the first at {lead_first})")
                y_cls <- [for (i in range(rows * qd)); y_full[lead * qd + i]]
                y16_fused <- [for (i in range(rows * qd)); y16f_full[lead * qd + i]]
                y16_split <- [for (i in range(rows * qd)); y16s_full[lead * qd + i]]
                delete y_flat_read
                y_flat_read <- fa_flat_read(cp, khr, hs, sink, sfa, pcf, nheads, rows, py)
            }
            // oracle mirrors the kernel's f16 grid: q pre-scales then rounds (the kernel's
            // MatrixTimesScalar-then-convert), K/V round through the shadow; softmax stays f32. The cm2 kernel's
            // O accumulates in f16 under the row-max bias (every P at an eighth or under, the normalized row a
            // convex combination of V rows with |v| <= 1 on this fixture), so the f16 running sum's rounding
            // stays under the 2e-3 relative bar mismatch_approx holds against the f32 oracle, and the f16 O
            // twin against the f32 stamp pins the same bar - the bound is this fixture's magnitudes, not a proof.
            // The KHR kernel rounds P to f16, sums each 64-key step in f32 and rounds the step once to f16 before its f32 o row: the same bar.
            var inscope nosink : array<float>
            var inscope y_ref <- sink ? fa_oracle(qh, kh, vh, rows, w0, nheads, hs, kv_mul, kvd, scale, window, false, sinkh) : fa_oracle(qh, kh, vh, rows, w0, nheads, hs, kv_mul, kvd, scale, window, false, nosink)
            check_rows(t, "{tag} hs {hs} window {window}{stag} against the CPU oracle", y_cls, y_ref, BAR_APPROX_CTRL, qd, hs)
            fa_ring_control(t, "{tag} hs {hs} window {window}{stag}", y_flat_read, y_ref)
            if (sink) {   //! the sink control: the sink-free oracle over the same rows must miss - the phantom key carries mass
                var inscope y_nosink <- fa_oracle(qh, kh, vh, rows, w0, nheads, hs, kv_mul, kvd, scale, window, false, nosink)
                check_exceeds(t, "{tag} hs {hs} window {window} sink control: the sink moves the output off the sink-free oracle", y_cls, y_nosink, BAR_APPROX)
            }
            var bad16 = 0
            var one_off = 0
            for (i in range(rows * qd)) {
                let fused = float(y16_fused[i])
                let split = float(y16_split[i])
                if (fused != split) {
                    if (once && abs(fused - split) <= f16_ulp(split)) {
                        one_off++
                        continue
                    }
                    if (bad16 < 6) {
                        to_log(LOG_INFO, "  {tag} hs {hs}{stag} f16-out twin differs at [{i}]: fused {fused} split {split}, the f32 stamp's {y_cls[i]} (bits {unsafe(reinterpret<uint>(y_cls[i]))})\n")
                    }
                    bad16++
                }
            }
            let how = once ? " within one f16 ulp (the device rounds the store once; {one_off} one step apart)" : ""
            t |> success(bad16 == 0, "{tag} hs {hs}{stag} f16-out twin == the f32 stamp's clamp-convert{how} ({bad16} of {rows * qd} off)")
            delete sinkh
            delete qh
            delete kh
            delete vh
            delete y_ref
            delete y_cls
            delete y16_fused
            delete y16_split
        }
    }
}

[test(description = "The cm2 flash tile at heads 64 to 512 matches the f16-grid oracle within 2e-3 plain, windowed, with sinks, at a row base past poison lead rows and over a ring, its f16-out twin equal to the f32 stamp converted")]
def test_vkd_fa_cm2(t0 : T?) {
    t0 |> run("cm2 flash-attention family == the CPU oracle (h64 + h128 + h256, clamp-convert-staged planes)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_tower_clamp_cvt_cls()) {   // engage the device without touching coopmat rails
                t |> skip("no Vulkan device")
                return
            }
            if (!g_gpu.has_coopmat2_fa) {
                t |> skip("device lacks the cm2 flash-attention trio")
                return
            }
            verify(fa_arm_ensure(false), "the fa class rails and their f16-out twins must engage on an fa-capable device")
            fa_tile_run(t, false)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The KHR flash tile at heads 64 to 512 matches the f16-grid oracle within 2e-3 plain, windowed, with sinks, at a row base past poison lead rows and over a ring, its f16-out twin equal to the f32 stamp converted")]
def test_vkd_fa_khr(t0 : T?) {
    t0 |> run("KHR flash-attention family == the CPU oracle (h64 + h128 + h256 + h512, the window arm, clamp-convert-staged planes)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_tower_clamp_cvt_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!khr_kq_tile_on()) {
                t |> skip("device lacks KHR cooperative matrices at subgroup 32")
                return
            }
            if (!fa_arm_ensure(true)) {
                t |> skip("the KHR fa stamps decline on this device: their 38912 B of workgroup memory is past its floor")
                return
            }
            fa_tile_run(t, true)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

let private FA_KHR_STEMS = fixed_array("h64", "h64_f16", "h64_sink", "h64_sink_f16", "h128", "h128_f16", "h256", "h256_f16", "h256_g", "h256_g_f16",
    "h256_cap", "h256_cap_f16", "h512", "h512_f16")   //! every KHR flash slot of the prefill's ladder; the two bidirectional slots are the tower file's

//! whether a cell that moves the KHR flash slots between their stand-ins can run on this device; where not, its skip is registered
def private fa_khr_slot_cell_on(t : T?) : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (!ensure_tower_clamp_cvt_cls()) {
            t |> skip("no Vulkan device")
            return false
        }
        if (!khr_kq_tile_on()) {
            t |> skip("device lacks KHR cooperative matrices at subgroup 32")
            return false
        }
        if (vk_alt_pinned()) {
            t |> skip("DASLLAMA_VK_ALT_STAMPS pins the set: the slot legs cannot toggle it")
            return false
        }
        return true
    } else {
        t |> skip("dasVulkan not present")
        return false
    }
}

//! the KHR flash family with every slot on one stand-in - `suffix` "tf_cls" the tile-first alternates, "cls_s" the small-tile
//! twins, `what` the stand-in's name in a message: every slot names its stand-in, the plain, gated and softcap cells hold on
//! it, and every stand-in takes dispatches (the counts start at zero once the slots are built); a cap that holds no twin skips
def private fa_khr_stand_in_cells(t : T?; suffix, what : string) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (!(fa_arm_ensure(true) && fa_stamp_pair_ensure(true, 256l, true, false, false, true) && fa_stamp_pair_ensure(true, 256l, false, true, false, true))) {
            if (g_gpu.max_wg_bytes >= ROW_SLAB_SMALL_WG_BYTES) {
                t |> failure("a shared-memory cap of {int(g_gpu.max_wg_bytes)} B holds every {what}: a slot that declines there has lost its stand-in")
            } else {
                t |> skip("the device's shared-memory cap ({int(g_gpu.max_wg_bytes)} B) is under the KHR flash twins' footprint")
            }
            return
        }
        for (stem in FA_KHR_STEMS) {
            t |> equal(vkd_slot_kernel("fa_khr_{stem}_cls_spv"), "fa_khr_{stem}_{suffix}_spv", "the {stem} slot serves its {what}")
        }
        vk_kernel_coverage_reset()
        fa_tile_run(t, true, ", the {what}s")
        fa_h256_gated_cell(t, "fa_khr h256 gated, the {what}s", 4, 2, 77, 64, true)
        fa_h256_softcap_cell(t, true, ", the {what}s")
        for (stem in FA_KHR_STEMS) {
            let kernel = "fa_khr_{stem}_{suffix}_spv"
            let runs = vk_kernel_coverage_of(kernel)
            t |> success(runs > 0l, "the {stem} slot's {what} `{kernel}` took the slot's dispatches ({runs})")
        }
    }
}

[test(description = "Under `VK_ALT_FA_TFIRST` every KHR flash slot serves its tile-first alternate - a workgroup's index counting the heads of one query tile before the next tile - the gated and the softcap h256 slots among them, each alternate takes its slot's dispatches, and the family matches the f16-grid oracle within 2e-3 plain, windowed, with sinks, at a row base past poison lead rows, over a ring, gated and under the softcap, as the slots' own stamps do; with the bit off no slot serves an alternate")]
def test_vkd_fa_khr_tfirst(t0 : T?) {
    t0 |> run("the tile-first KHR flash alternates serve their slots under the bit and == the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            return if (!fa_khr_slot_cell_on(t))
            with_fa_khr_slots(true, g_gpu.max_wg_bytes) {
                fa_khr_stand_in_cells(t, "tf_cls", "tile-first alternate")
            }
            with_fa_khr_slots(false, g_gpu.max_wg_bytes) {
                if (fa_arm_ensure(true)) {
                    for (stem in fixed_array("h64", "h128", "h256", "h512")) {
                        t |> success(vkd_slot_kernel("fa_khr_{stem}_cls_spv") != "fa_khr_{stem}_tf_cls_spv", "control: with the bit off the {stem} slot serves no alternate")
                    }
                }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "Under a shared-memory cap below the KHR flash tile's footprint, with no alternate in the served set, every KHR flash slot builds its small-tile twin, each twin takes its slot's dispatches, and the family matches the f16-grid oracle within 2e-3 plain, windowed, with sinks, at a row base past poison lead rows, over a ring, gated and under the softcap")]
def test_vkd_fa_khr_small_twins(t0 : T?) {
    t0 |> run("the KHR flash tiles' small-tile twins serve their slots under the cap and == the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            return if (!fa_khr_slot_cell_on(t))
            with_fa_khr_slots(false, ROW_SLAB_SMALL_WG_BYTES) {
                fa_khr_stand_in_cells(t, "cls_s", "small-tile twin")
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the h256 flash stamps at one geometry, the f32 and f16-out twins against the CPU oracle over the kernel's f16 grid. `gated`:
//! a [q | gate] q panel (per-head stride 2 x hs), the oracle scaled by the sigmoid of the gate half - the Qwen3.5 attention shape;
//! else the softcap stamps at gemma-2's shape, wide q and k values whose scaled scores run past `cap`, the oracle under the same
//! cap. The control is the plain oracle - ungated, or uncapped - which must miss the kernel. Returns (f32 mismatches, f16-vs-f32
//! mismatches, outputs compared - 0 when the control does not miss, f32 mismatches with one oracle element poisoned, f16-vs-f32
//! mismatches with one f32 element poisoned, and the out planes' elements past the rows the last tile covers that moved).
def private fa_h256_run(nheads, kv_mul, rows, w0 : int; gated : bool; cap : float; khr : bool; wide : bool = false) : tuple<bad : int; bad16 : int; n : int; poisoned : int; poisoned16 : int; slack_moved : int> {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let tile_rows = wide ? 128 : 64   // the cm2 tile covers 64 rows (its wide stamps 128), the KHR tile 16: the out planes carry the larger tile's rows past `rows`
        let rows_pad = ((rows + tile_rows - 1) / tile_rows) * tile_rows
        var slack_moved = 0
        let hs = 256
        let qhs = gated ? 2 * hs : hs
        let scale = 0.0625
        let qd = nheads * hs
        let qrow = nheads * qhs
        let kvd = (nheads / kv_mul) * hs
        let kpos = w0 + rows
        let kpad = kpos + FA_MIRROR_SLACK_ROWS
        //! the softcap fixture's wide q and k values: the scaled scores run past the cap, so the cap is load-bearing
        var qp <- row_fill(rows * qrow, 41, 0, gated ? 0.05 : 0.25, gated ? 1.8 : 9.0, 73)
        var kh <- row_fill(kpos * kvd, 17, 0, gated ? 0.03 : 0.15, gated ? 1.4 : 7.0, 97)
        var vh <- row_fill(kpos * kvd, 53, 0, 0.04, 1.7, 89)
        kh |> resize(kpad * kvd)
        vh |> resize(kpad * kvd)
        var y_cls : array<float>
        var y16 : array<float16>
        with_cell_planes() $(var cp : CellPlanes) {
            let pq = cp |> in_(qp)
            let pk = cp |> in_(kh)
            let pv = cp |> in_(vh)
            let pk_shadow16 = cp |> out_words(int64(kpad * kvd) * 2l, NAN_SENTINEL_BITS)
            let pv_shadow16 = cp |> out_words(int64(kpad * kvd) * 2l, NAN_SENTINEL_BITS)
            let py = cp |> out_(rows * qd, 0, (rows_pad - rows) * qd)   //! the last tile's rows past `rows` stay under the sentinel
            let py16 = cp |> out_words(int64(rows_pad * qd) * 2l, NAN_SENTINEL_BITS)
            var sck = cp |> cls_set(fixed_array(pk, pk_shadow16), @@set_tower_clamp_cvt_cls)
            var scv = cp |> cls_set(fixed_array(pv, pv_shadow16), @@set_tower_clamp_cvt_cls)
            var sfa = fa_cell_set(cp, khr, false, fixed_array(pq, pk_shadow16, pv_shadow16, py), -1)
            var sfa16 = fa_cell_set(cp, khr, false, fixed_array(pq, pk_shadow16, pv_shadow16, py16), -1)
            var pcv = gk_f16_rows_args(uint(kpad * kvd))
            let cvtwgs = int64((kpad * kvd / 4 + 255) / 256)
            var pcf = FaArgs(rows = uint(rows), w0 = uint(w0), qd = uint(qd), kvd = uint(kvd), kv_mul = uint(kv_mul), kvbase = 0u,
                scale = scale, cap = cap, qstride = gated ? uint(qrow) : 0u, qhs = gated ? uint(qhs) : 0u)
            let capped = !gated && !wide
            let wide_wgs = fa_stamp_wgs(false, int64(nheads), int64(rows), true)
            cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                enc_tower_clamp_cvt_cls(raw2, h2, sck, pcv, cvtwgs)
                enc_tower_clamp_cvt_cls(raw2, h2, scv, pcv, cvtwgs)
                if (wide) {
                    fa_stamp_enc(false, 256l, gated, false, false, false, raw2, h2, sfa, pcf, wide_wgs, false, true)
                    fa_stamp_enc(false, 256l, gated, false, false, true, raw2, h2, sfa16, pcf, wide_wgs, false, true)
                } else {
                    enc_fa_tile(khr, hs, gated, capped, false, false, raw2, h2, sfa, pcf, nheads, rows)
                    enc_fa_tile(khr, hs, gated, capped, false, true, raw2, h2, sfa16, pcf, nheads, rows)
                }
            }
            delete y_cls
            delete y16
            y_cls <- cp |> plane_run(py)
            y16 <- cp |> plane_as(py16, type<float16>, rows * qd)
            if (rows_pad > rows) {   //! a whole number of tiles leaves no slack to read
                var inscope y_whole <- cp |> plane_whole(py)
                var inscope slack16 <- cp |> plane_as(py16, type<uint>, (rows_pad - rows) * qd / 2, rows * qd / 2)
                for (i in range(rows * qd, rows_pad * qd)) {
                    slack_moved += float_bits_to_uint(y_whole[i]) != NAN_SENTINEL_BITS ? 1 : 0
                }
                for (w in slack16) {
                    slack_moved += w != NAN_SENTINEL_BITS ? 1 : 0
                }
            }
        }
        // oracle: q (the gate halves too) pre-scales and rounds to f16 like the kernel, K / V round through the shadow; the gate reads the f32 panel
        let nosink : array<float>
        var y_ref <- fa_oracle(qp, kh, vh, rows, w0, nheads, hs, kv_mul, kvd, scale, 0, gated, nosink, cap)
        var qplain <- q_halves(qp, rows, nheads, hs, qhs)
        var y_plain <- fa_oracle(qplain, kh, vh, rows, w0, nheads, hs, kv_mul, kvd, scale, 0, false, nosink)   //! the plain rows: ungated, uncapped
        let bad = mismatch_approx(y_cls, y_ref)
        // the largest difference, pass or fail - the worst (row, head) by relative error and how much of it sits off: a whole
        // row-head off is its softmax, one column its store
        var worst = 0.0
        var worst_at = 0
        for (i in range(rows * qd)) {
            let rel = abs(y_cls[i] - y_ref[i]) / max(abs(y_ref[i]), 1e-3)
            if (rel > worst) {
                worst = rel
                worst_at = i
            }
        }
        let wr = worst_at / qd
        let wh = (worst_at % qd) / hs
        var past = 0
        var rel_sum = 0.0
        for (c in range(hs)) {
            let i = wr * qd + wh * hs + c
            let rel = abs(y_cls[i] - y_ref[i]) / max(abs(y_ref[i]), 1e-3)
            rel_sum += rel
            past += rel > 1e-2 ? 1 : 0
        }
        let at = element_at(worst_at, Shape(row_width = qd, head_width = hs))
        to_log(LOG_INFO, "  fa h256 {khr ? "khr" : "cm2"}{gated ? " gated" : ""} cap {cap}: the largest difference {at} kernel {y_cls[worst_at]} oracle {y_ref[worst_at]} ({worst} relative, {bad} of {rows * qd} past the bar); that row-head's mean relative error {rel_sum / float(hs)}, {past} of {hs} columns past 1e-2\n")
        let bad_plain = mismatch_approx(y_cls, y_plain)   //! the control: the same rows without the gate or the cap must miss, or the fixture never reached them
        y_ref[hs + 3] += 0.5
        let poisoned = mismatch_approx(y_cls, y_ref)
        y_ref[hs + 3] -= 0.5
        // the f16 twin's 2e-3 bar: the cm2 arm accumulates O in f16 under the row-max bias; the KHR arm packs P to f16 and rounds
        // each 64-key step's partial sum to f16 once before its f32 row - on this fixture |v| <= 1.7, every row a convex
        // combination of V rows, so one f16 rounding of a partial sum is under 1.7 * 2^-11 = 8.3e-4 and the steps' roundings
        // carry both signs; the bar is this fixture's magnitudes, not a proof (test_vkd_fa_cm2's oracle note says the same)
        let bad16 = f16_twin_off(y16, y_cls)
        y_cls[hs + 5] += 0.5   //! the control: one poisoned f32 element reds the f16 compare by exactly one
        let poisoned16 = f16_twin_off(y16, y_cls)
        y_cls[hs + 5] -= 0.5
        delete qp
        delete kh
        delete vh
        delete qplain
        delete y_ref
        delete y_plain
        delete y_cls
        delete y16
        return (bad = bad, bad16 = bad16, n = bad_plain > 0 ? rows * qd : 0, poisoned = poisoned, poisoned16 = poisoned16, slack_moved = slack_moved)
    } else {
        return (bad = 0, bad16 = 0, n = 0, poisoned = 0, poisoned16 = 0, slack_moved = 0)
    }
}

//! the f16-out twin's elements off the f32 stamp past 2e-3 of the larger magnitude
def private f16_twin_off(y16 : array<float16>; y : array<float>) : int {
    var off = 0
    for (h, v in y16, y) {
        if (!(abs(float(h) - v) <= 2e-3 * max(1.0, abs(v)))) {
            off++
        }
    }
    return off
}

//! a gated h256 cell at one geometry on the cm2 tile or the KHR one (`khr`): the gate moves the output, the kernel matches the
//! gated oracle, the bar reds one poisoned oracle element, the f16-out twin matches the f32 stamp rounded
def private fa_h256_gated_cell(t : T?; tag : string; nheads, kv_mul, rows, w0 : int; khr : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (!ensure_tower_clamp_cvt_cls()) {
            t |> skip("no Vulkan device")
            return
        }
        if (khr ? !(g_gpu.has_coopmat && khr_kq_tile_on()) : !g_gpu.has_coopmat2_fa) {
            t |> skip(khr ? "device lacks KHR cooperative matrices at subgroup 32" : "device lacks the cm2 flash-attention trio")
            return
        }
        verify(fa_stamp_pair_ensure(khr, 256l, true, false, false, true), "the gated h256 fa rails must engage on a device that serves the tile")
        let r = fa_h256_run(nheads, kv_mul, rows, w0, true, 0.0, khr)
        t |> success(r.n > 0, "{tag}: the gate moves the output (the ungated oracle misses the kernel)")
        t |> success(r.bad == 0, "{tag}: matches the CPU oracle ({r.bad} of {r.n} off)")
        t |> equal(r.poisoned, 1, "{tag}: the bar reds one poisoned oracle element")
        t |> success(r.bad16 == 0, "{tag}: f16-out twin == the f32 stamp rounded ({r.bad16} of {r.n} off)")
        t |> equal(r.poisoned16, r.bad16 + 1, "{tag}: the f16 bar reds one poisoned f32 element")
        t |> equal(r.slack_moved, 0, "{tag}: the out planes' rows past the last tile's rows stay under the sentinel ({r.slack_moved} moved)")
    } else {
        t |> skip("dasVulkan not present")
    }
}

[test(description = "The cm2 gated h256 flash stamp, q at the head stride and the output under the sigmoid gate, matches the gated oracle within 2e-3 on a partial tile while the ungated oracle misses, its f16 twin within 2e-3")]
def test_vkd_fa_cm2_h256_gated(t0 : T?) {
    t0 |> run("cm2 flash-attention h256 gated == the CPU oracle (q at the head's stride, sigmoid gate on the output)") <| @(t : T?) {
        fa_h256_gated_cell(t, "fa_cm2 h256 gated", 4, 2, 77, 64, false)   // partial 64-tile, a nonzero window base
    }
}

//! the wide cm2 h256 stamps at 141 rows from position 64 - a full 128-row tile and a partial one - plain or gated: the kernel
//! matches the oracle, the gated rows miss the ungated one, the bar reds one poisoned element, the f16-out twin matches the f32
//! stamp rounded, the slack rows stay under the sentinel
def private fa_h256_wide_cell(t : T?; gated : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (!ensure_tower_clamp_cvt_cls()) {
            t |> skip("no Vulkan device")
            return
        }
        if (!g_gpu.has_coopmat2_fa) {
            t |> skip("device lacks the cm2 flash-attention trio")
            return
        }
        let tag = "fa_cm2 h256 wide{gated ? " gated" : ""}"
        verify(fa_stamp_wide_ensure(gated, true), "the wide h256 fa stamps must build on a device that serves the cm2 tile")
        let r = fa_h256_run(4, 2, 141, 64, gated, 0.0, false, true)
        t |> success(r.n > 0 || !gated, "{tag}: the gate moves the output (the ungated oracle misses the kernel)")
        t |> success(r.bad == 0, "{tag}: matches the CPU oracle ({r.bad} off)")
        t |> equal(r.poisoned, 1, "{tag}: the bar reds one poisoned oracle element")
        t |> success(r.bad16 == 0, "{tag}: f16-out twin == the f32 stamp rounded ({r.bad16} off)")
        t |> equal(r.poisoned16, r.bad16 + 1, "{tag}: the f16 bar reds one poisoned f32 element")
        t |> equal(r.slack_moved, 0, "{tag}: the out planes' rows past the last tile's rows stay under the sentinel ({r.slack_moved} moved)")
    } else {
        t |> skip("dasVulkan not present")
    }
}

[test(description = "The wide cm2 h256 flash stamps (128 query rows a workgroup), plain and gated, match the CPU oracle within 2e-3 on 141 rows from position 64 (a full tile and a partial one), the gated rows off the ungated oracle, the f16-out twins within 2e-3 of the f32 stamps, the slack rows untouched")]
def test_vkd_fa_cm2_h256_wide(t0 : T?) {
    t0 |> run("cm2 flash-attention h256 at 128 query rows a workgroup, plain and gated == the CPU oracle") <| @(t : T?) {
        fa_h256_wide_cell(t, false)
        fa_h256_wide_cell(t, true)
    }
}

[test(description = "The KHR gated h256 flash stamp matches the gated oracle within 2e-3 on a partial tile and at the 35B-A3B geometry, the ungated oracle missing, its f16 twin within 2e-3 and the slack rows untouched")]
def test_vkd_fa_khr_h256_gated(t0 : T?) {
    t0 |> run("KHR flash-attention h256 gated == the CPU oracle (q at the head's stride, sigmoid gate on the output)") <| @(t : T?) {
        fa_h256_gated_cell(t, "fa_khr h256 gated", 4, 2, 77, 64, true)   // a partial 16-row tile, a nonzero window base
    }
    t0 |> run("KHR flash-attention h256 gated at the 35B-A3B geometry (16 heads / 2 kv, 512 rows at w0 0) == the CPU oracle") <| @(t : T?) {
        fa_h256_gated_cell(t, "fa_khr h256 gated 35B", 16, 8, 512, 0, true)
    }
}

let private FAQ_HS = 256
let private FAQ_HEADS = 4
let private FAQ_KV_MUL = 2
let private FAQ_ROWS = 77     //! five 16-row tiles, the last 13 deep
let private FAQ_W0 = 130      //! the rows' first position: the keys under it are the mirror's, and a block edge sits off the window's start
let private FAQ_LEAD = 3      //! the rows' first row in the q, out and mask planes (`FaArgs.row0`): lead rows of poison, zero mask words
let private FAQ_RATIO = 4     //! the indexer's cells a block
let private FAQ_MW = 3        //! a row's mask words: 96 blocks, past the last key's; off the driver's 256, so the row stride is the push's
let private FAQ_SCALE = 0.0625
let private FAQ_QD = FAQ_HEADS * FAQ_HS
let private FAQ_QROW = 2 * FAQ_QD   //! a gated [q | gate] row
let private FAQ_KVD = (FAQ_HEADS / FAQ_KV_MUL) * FAQ_HS
let private FAQ_KPOS = FAQ_W0 + FAQ_ROWS
let private FAQ_TAIL = ((FAQ_ROWS + 15) / 16) * 16 - FAQ_ROWS   //! the last tile's rows past the rows: the out planes carry them under the sentinel
let private FAQ_CM2_TAIL = ((FAQ_ROWS + 63) / 64) * 64 - FAQ_ROWS   //! ... the cm2 tile's and the block codecs' KHR one's, at 64 rows a tile
let private FAQ_CM2_CHUNK = 64    //! the cm2 window's smallest chunk (`pf_qsa_cm2_attn`): one query tile, so the window takes two
let private FAQ_CM2_WHOLE = 128   //! a chunk past the window's rows: the window in one dispatch

//! the K/V mirrors' rows: the keys and the slack rows the driver's mirrors carry past their planes
def private faq_kpad : int {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return FAQ_KPOS + FA_MIRROR_SLACK_ROWS
    } else {
        return FAQ_KPOS
    }
}

//! row `r`'s keep of block `b`, a block it sees whole, by the row's kind `r % 6`: every block (a row before the indexer
//! picks); the first 64-key step dropped whole; the first two steps; blocks 13 to 18 (keys 52 to 75, across the step at 64);
//! about a third kept; two blocks alone
def private faq_keeps(r, b : int) : bool {
    let kind = r % 6
    return true if (kind == 0)
    return (b >= 16 && (b * 7 + r) % 3 != 0) if (kind == 1)
    return (b >= 32 && (b + r) % 4 != 1) if (kind == 2)
    return ((b < 13 || b > 18) && (b * 5 + r) % 7 != 2) if (kind == 3)
    return ((b * 13 + r * 7) % 3 == 0) if (kind == 4)
    return b == 20 || b == 29
}

//! bit `b` of row `r` of a mask `FAQ_MW` words a row
def private faq_bit(mask : array<uint>; r, b : int) : bool => ((mask[r * FAQ_MW + b / 32] >> uint(b % 32)) & 1u) != 0u

//! the fixture's mask rows: every bit set under `ones`; else a seen block's bit its keep (`faq_keeps`), the unfinished block's
//! set on some rows and clear on others, the bits past it hashed
def private faq_mask(ones : bool) : array<uint> {
    var m : array<uint>
    m |> resize(FAQ_ROWS * FAQ_MW)
    for (r in range(FAQ_ROWS)) {
        let seen = (FAQ_W0 + r + 1) / FAQ_RATIO
        for (b in range(FAQ_MW * 32)) {
            var on = b < seen ? faq_keeps(r, b) : (hash_weight(r * 97 + b, 61, 1.0) > 0.0)
            on = b == seen ? ((r * 5 / 3) % 2 == 1) : on
            if (ones || on) {
                m[r * FAQ_MW + b / 32] |= 1u << uint(b % 32)
            }
        }
    }
    return <- m
}

//! the sparse mask holds the rows the cell claims: the first 64-key step cleared whole, the first two, a run of cleared blocks
//! across the step at 64 behind a kept block, every seen block kept, and rows with unfinished keys under a clear bit and a set one
def private faq_mask_claims(t : T?; mask : array<uint>) {
    var one_step = 0
    var two_steps = 0
    var straddle = 0
    var whole = 0
    var tail_off = 0
    var tail_on = 0
    for (r in range(FAQ_ROWS)) {
        let gq = FAQ_W0 + r
        let seen = (gq + 1) / FAQ_RATIO
        let first16 = length([for (b in range(16)); b; where faq_bit(mask, r, b)])
        let first32 = length([for (b in range(32)); b; where faq_bit(mask, r, b)])
        one_step += first16 == 0 ? 1 : 0
        two_steps += first32 == 0 ? 1 : 0
        straddle += (faq_bit(mask, r, 0) && !faq_bit(mask, r, 15) && !faq_bit(mask, r, 16)) ? 1 : 0
        whole += length([for (b in range(seen)); b; where faq_bit(mask, r, b)]) == seen ? 1 : 0
        if ((gq + 1) % FAQ_RATIO != 0) {
            tail_off += faq_bit(mask, r, seen) ? 0 : 1
            tail_on += faq_bit(mask, r, seen) ? 1 : 0
        }
    }
    to_log(LOG_INFO, "the masked flash cells' mask: {one_step} rows drop the first step, {two_steps} the first two, {straddle} a run across key 64, {whole} keep every block; unfinished keys under a clear bit on {tail_off} rows, a set one on {tail_on}\n")
    t |> success(one_step > 0 && two_steps > 0 && straddle > 0 && whole > 0 && tail_off > 0 && tail_on > 0,
        "the sparse mask holds every row kind: {one_step} first step dropped, {two_steps} two steps, {straddle} across key 64, {whole} whole, {tail_off} / {tail_on} unfinished under a clear / set bit")
}

//! the masked flash tile's attention on the CPU over the kernel's f16 grid (`fa_oracle`'s): row `r` at position `FAQ_W0 + r`
//! attends every key up to its own but those of a block it sees whole whose bit `mask` clears; under `tail` off the unfinished
//! block's keys follow their bit too (the tail rule's control); under `gated` each head's row under its gate half's sigmoid
def private faq_oracle(qp, kh, vh : array<float>; mask : array<uint>; tail, gated : bool) : array<float> {
    let qhs = 2 * FAQ_HS
    let qh2 <- [for (i in range(FAQ_ROWS * FAQ_QROW)); float(float16(qp[i] * FAQ_SCALE))]
    let kh2 <- [for (i in range(FAQ_KPOS * FAQ_KVD)); float(float16(kh[i]))]
    let vh2 <- [for (i in range(FAQ_KPOS * FAQ_KVD)); float(float16(vh[i]))]
    var y : array<float>
    y |> resize(FAQ_ROWS * FAQ_QD)
    for (r in range(FAQ_ROWS)) {
        let cnt = FAQ_W0 + r + 1
        let seen = cnt / FAQ_RATIO
        for (hh in range(FAQ_HEADS)) {
            let khoff = (hh / FAQ_KV_MUL) * FAQ_HS
            attn_row_scored(vh2, khoff, FAQ_KVD, FAQ_HS, 0, cnt, y, r * FAQ_QD + hh * FAQ_HS, false, 0.0) $(j : int) : float {
                let blk = j / FAQ_RATIO
                return -3.0e38 if ((blk < seen || !tail) && !faq_bit(mask, r, blk))
                var s = 0.0
                for (e in range(FAQ_HS)) {
                    s += qh2[r * FAQ_QROW + hh * qhs + e] * kh2[j * FAQ_KVD + khoff + e]
                }
                return s
            }
            if (gated) {
                for (i in range(FAQ_HS)) {
                    y[r * FAQ_QD + hh * FAQ_HS + i] *= sigmoid_f32(qp[r * FAQ_QROW + hh * qhs + FAQ_HS + i])
                }
            }
        }
    }
    return <- y
}

//! one masked-flash run's rows: the f32 stamp's and, on the gated stamps (`gated`), the f16-out stamp's (as floats), and the
//! out planes' words off their sentinel under the row base and past the rows the last tile covers (`tail` rows)
struct private FaqRun {
    y : array<float>
    y16 : array<float>
    lead_moved : int
    slack_moved : int
    tail : int
    gated : bool
    tf : bool   //! the KHR gated pair's tile-first alternates dispatched through their own encoders
}

//! a masked arm's tag: the tile, the stamp with no gate where `gated` is off, the tile-first alternates under `tf`
def private faq_tag(cm2, gated : bool; tf : bool = false) : string =>
    "{cm2 ? "fa_cm2" : "fa_khr"} qsa{gated ? "" : " with no gate"}{tf ? ", the tile-first alternates" : ""}"

//! the masked flash stamps of the KHR tile or the cm2 one (`cm2`, with the bias plane's class) - the gated pair (f32 and f16
//! out), or under `gated` off the one ungated stamp (f32 out) - the plain h256 stamps of the same gate form and the
//! clamp-convert the fixture stages through, built; under `tf` the KHR gated pair's tile-first alternates too
def private faq_ensure(cm2 : bool = false; gated : bool = true; tf : bool = false) : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        var masked = false
        if (tf) {
            masked = !cm2 && gated && ensure_fa_khr_h256_g_qsa_tf_cls() && ensure_fa_khr_h256_g_f16_qsa_tf_cls()
        }
        return false if (tf && !masked)
        if (cm2) {
            masked = ensure_qsa_bias_cls() && (gated ? (ensure_fa_cm2_h256_g_qsa_cls() && ensure_fa_cm2_h256_g_f16_qsa_cls()) : ensure_fa_cm2_h256_qsa_cls())
        } else {
            masked = gated ? (ensure_fa_khr_h256_g_qsa_cls() && ensure_fa_khr_h256_g_f16_qsa_cls()) : ensure_fa_khr_h256_qsa_cls()
        }
        return ensure_tower_clamp_cvt_cls() && masked && fa_stamp_pair_ensure(!cm2, 256l, gated, false, false, gated)
    } else {
        return false
    }
}

//! the window's chunks as `pf_qsa_cm2_attn` walks them at `chunk` rows a chunk: (first row, rows) each, the last one short
def private faq_chunks(chunk : int) : array<int2> {
    var cs : array<int2>
    var r0 = 0
    while (r0 < FAQ_ROWS) {
        let n = min(chunk, FAQ_ROWS - r0)
        cs |> push(int2(r0, n))
        r0 += n
    }
    return <- cs
}

//! the flash set over the planes `p` (q, the K and V mirrors, the out plane): under `qsa` the masked stamps' with `p4` at binding
//! 4 - the mask plane on the KHR tile, the bias plane on the cm2 one - else the plain gated pair's; generic so a build without
//! the vulkan module never infers it
def private faq_set(cp; cm2, qsa : bool; p; p4 : int) {
    return fa_cell_set(cp, !cm2, false, p, -1) if (!qsa)
    let p5 = fixed_array(p[0], p[1], p[2], p[3], p4)
    return cm2 ? cls_set(cp, p5, @@set_fa_cm2_qsa_cls) : cls_set(cp, p5, @@set_fa_khr_qsa_cls)
}

//! the masked stamp of the gate form over `rows` rows, and under `gated` its f16-out twin, over an f16 mirror's rows or (`blk`) a
//! block codec's; generic so a build without the vulkan module never infers it
def private faq_masked_enc(khr, gated, blk : bool; raw; var h; var sfa; var sfa16; var pc; rows : int) {
    let wgs = fa_stamp_wgs(khr, int64(FAQ_HEADS), int64(rows), false, blk ? int64(FAQ_HS) : 0l)
    fa_qsa_stamp_enc(khr, gated, false, blk, raw, h, sfa, pc, wgs)
    if (gated) {
        fa_qsa_stamp_enc(khr, true, true, blk, raw, h, sfa16, pc, wgs)
    }
}

//! the fixture's K/V rows as a block codec's mirror, behind them the slack rows at 0xFF, NaN under every codec's scale: a read past
//! the window's end reds the compares
def private faq_codec_rows(kv : KVDtype; rows : array<float>) : tuple<bytes : array<uint8>; deq : array<float>> {
    var m <- codec_mirror_of_stored(kv, rows, FAQ_KPOS, FAQ_KVD, 0)
    m.bytes |> resize(((faq_kpad() * int(kv_row_bytes(kv, int64(FAQ_KVD))) + 7) / 4) * 4)
    nan_past_rows(m.bytes, kv, 0, FAQ_KPOS, FAQ_KVD)
    return <- m
}

//! the cm2 window's masked attention as `pf_qsa_cm2_attn` records it, `chunk` rows (whole query tiles) at a time: the chunk's
//! mask rows expanded to the bias plane, then the f32 and f16-out tiles over the chunk's rows as a segment of the window, the
//! bias plane's rows the chunk's own, the ungated tile alone under `gated` off; generic so a build without the vulkan module
//! never infers it
def private faq_cm2_enc(raw; var h; var sbias; var sfa; var sfa16; pcf; chunk : int; gated, blk : bool) {
    var inscope cs <- faq_chunks(chunk)
    for (c in cs) {
        var pb = GkQsaArgs(rows = uint(c.y), row0 = uint(FAQ_LEAD + c.x), pos0 = uint(FAQ_W0 + c.x), ratio = uint(FAQ_RATIO), cap = uint(FAQ_MW * 32),
            kvlen = uint(FAQ_KPOS))
        enc_qsa_bias_cls(raw, h, sbias, pb, int64((c.y * FAQ_KPOS + 255) / 256))
        var pc = pcf
        pc.rows = uint(c.y)
        pc.w0 = uint(FAQ_W0 + c.x)
        pc.row0 = uint(FAQ_LEAD + c.x)
        pc.qsa_mw = uint(FAQ_KPOS)
        faq_masked_enc(false, gated, blk, raw, h, sfa, sfa16, pc, c.y)
    }
}

//! the fixture through the gated h256 pair of the KHR tile, or of the cm2 tile (`cm2`), at the driver's grid - the masked
//! stamps (`qsa`) over `mask`, behind `FAQ_LEAD` rows of zero words, else the plain ones; the cm2 masked stamps `chunk` rows
//! at a time (`faq_cm2_enc`) - the K/V rows staged to halves through the clamp-convert. Under `gated` off the ungated f32
//! stamp alone over the same `[q | gate]` panel at its stride, as the driver runs a tq4 window on a gated model. Under `tf` the
//! KHR gated masked pair's tile-first alternates, each through its own set and encoder at the base pair's grid. Under a block
//! codec `kv` the mirrors are its rows and the masked stamps its own
def private faq_run(qp, kh, vh : array<float>; mask : array<uint>; qsa : bool; cm2 : bool = false; chunk : int = FAQ_CM2_WHOLE;
                    gated : bool = true; tf : bool = false; kv : KVDtype = KVDtype.f16) : FaqRun {
    var out : FaqRun
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let qrows = FAQ_LEAD + FAQ_ROWS
        let tail = cm2 || kv_block_codec(kv) ? FAQ_CM2_TAIL : FAQ_TAIL
        out.tail = tail
        out.gated = gated
        out.tf = tf
        let qfull <- [for (i in range(qrows * FAQ_QROW)); i < FAQ_LEAD * FAQ_QROW ? 10000.0 : qp[i - FAQ_LEAD * FAQ_QROW]]
        let mfull <- [for (i in range(qrows * FAQ_MW)); i < FAQ_LEAD * FAQ_MW ? 0u : mask[i - FAQ_LEAD * FAQ_MW]]
        with_cell_planes() $(var cp : CellPlanes) {
            let pq = cp |> in_(qfull)
            let pk = cp |> in_(kh)
            let pv = cp |> in_(vh)
            let kpad = faq_kpad()
            let blk = kv_block_codec(kv)
            var inscope km <- faq_codec_rows(blk ? kv : KVDtype.q8_0, kh)
            var inscope vm <- faq_codec_rows(blk ? kv : KVDtype.q8_0, vh)
            let pk16 = blk ? cp |> in_plain(km.bytes) : cp |> out_words(int64(kpad * FAQ_KVD) * 2l, NAN_SENTINEL_BITS)
            let pv16 = blk ? cp |> in_plain(vm.bytes) : cp |> out_words(int64(kpad * FAQ_KVD) * 2l, NAN_SENTINEL_BITS)
            let py = cp |> out_((qrows + tail) * FAQ_QD)
            let py16 = cp |> out_words(int64((qrows + tail) * FAQ_QD) * 2l, NAN_SENTINEL_BITS)
            let pm = cp |> in_plain(mfull)
            var p4 = pm
            var sbias : VkDescriptorSet
            if (cm2 && qsa) {
                p4 = cp |> out_words(int64(min(chunk, FAQ_ROWS)) * int64(FAQ_KPOS) * 4l, NAN_SENTINEL_BITS)   // the bias plane: a chunk's rows over every key
                sbias = cp |> cls_set(fixed_array(pm, p4), @@set_qsa_bias_cls)
            }
            var sck = cp |> cls_set(fixed_array(pk, pk16), @@set_tower_clamp_cvt_cls)
            var scv = cp |> cls_set(fixed_array(pv, pv16), @@set_tower_clamp_cvt_cls)
            var sfa = (tf ? cp |> cls_set(fixed_array(pq, pk16, pv16, py, p4), @@set_fa_khr_h256_g_qsa_tf_cls)
                : faq_set(cp, cm2, qsa, fixed_array(pq, pk16, pv16, py), p4))
            var sfa16 = (tf ? cp |> cls_set(fixed_array(pq, pk16, pv16, py16, p4), @@set_fa_khr_h256_g_f16_qsa_tf_cls)
                : faq_set(cp, cm2, qsa, fixed_array(pq, pk16, pv16, py16), p4))
            var pcv = gk_f16_rows_args(uint(kpad * FAQ_KVD))
            let cvtwgs = int64((kpad * FAQ_KVD / 4 + 255) / 256)
            var pcf = FaArgs(rows = uint(FAQ_ROWS), w0 = uint(FAQ_W0), qd = uint(FAQ_QD), kvd = uint(FAQ_KVD), kv_mul = uint(FAQ_KV_MUL), kvbase = 0u,
                scale = FAQ_SCALE, qstride = uint(FAQ_QROW), qhs = uint(2 * FAQ_HS), row0 = uint(FAQ_LEAD), qsa_ratio = uint(FAQ_RATIO), qsa_mw = uint(FAQ_MW))
            let wgs = fa_stamp_wgs(true, int64(FAQ_HEADS), int64(FAQ_ROWS))
            cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                if (!blk) {
                    enc_tower_clamp_cvt_cls(raw2, h2, sck, pcv, cvtwgs)
                    enc_tower_clamp_cvt_cls(raw2, h2, scv, pcv, cvtwgs)
                }
                if (qsa && cm2) {
                    faq_cm2_enc(raw2, h2, sbias, sfa, sfa16, pcf, chunk, gated, blk)
                } elif (qsa && tf) {
                    enc_fa_khr_h256_g_qsa_tf_cls(raw2, h2, sfa, pcf, wgs)
                    enc_fa_khr_h256_g_f16_qsa_tf_cls(raw2, h2, sfa16, pcf, wgs)
                } elif (qsa) {
                    faq_masked_enc(true, gated, blk, raw2, h2, sfa, sfa16, pcf, FAQ_ROWS)
                } else {
                    enc_fa_tile(!cm2, FAQ_HS, gated, false, false, false, raw2, h2, sfa, pcf, FAQ_HEADS, FAQ_ROWS)
                    if (gated) {
                        enc_fa_tile(!cm2, FAQ_HS, true, false, false, true, raw2, h2, sfa16, pcf, FAQ_HEADS, FAQ_ROWS)
                    }
                }
            }
            let yw <- cp |> plane_whole(py)
            let w16 <- cp |> plane_as(py16, type<uint>, (qrows + tail) * FAQ_QD / 2)
            let live0 = FAQ_LEAD * FAQ_QD
            let live1 = qrows * FAQ_QD
            for (i in range(length(yw))) {
                let off = float_bits_to_uint(yw[i]) != NAN_SENTINEL_BITS ? 1 : 0
                out.lead_moved += i < live0 ? off : 0
                out.slack_moved += i >= live1 ? off : 0
            }
            for (i in range(length(w16))) {
                let off = w16[i] != NAN_SENTINEL_BITS ? 1 : 0
                out.lead_moved += i < live0 / 2 ? off : 0
                out.slack_moved += i >= live1 / 2 ? off : 0
            }
            out.y <- copy_span(yw, live0, FAQ_ROWS * FAQ_QD)
            if (gated) {
                let h16 <- cp |> plane_as(py16, type<float16>, FAQ_ROWS * FAQ_QD, FAQ_LEAD * FAQ_QD)
                out.y16 <- [for (v in h16); float(v)]
            }
        }
    }
    return <- out
}

struct private FaqFixture {
    qp : array<float>
    kh : array<float>
    vh : array<float>
}

//! the fixture's q, K and V rows: `fa_h256_run`'s gated planes at the masked cells' shape, the K/V mirrors' slack rows zero
def private faq_fixture : FaqFixture {
    var qp <- row_fill(FAQ_ROWS * FAQ_QROW, 41, 0, 0.05, 1.8, 73)
    var kh <- row_fill(FAQ_KPOS * FAQ_KVD, 17, 0, 0.03, 1.4, 97)
    var vh <- row_fill(FAQ_KPOS * FAQ_KVD, 53, 0, 0.04, 1.7, 89)
    kh |> resize(faq_kpad() * FAQ_KVD)
    vh |> resize(faq_kpad() * FAQ_KVD)
    return <- FaqFixture(qp <- qp, kh <- kh, vh <- vh)
}

//! the floor fixture's mask and V rows: the sparse mask with the first 64 keys' blocks cleared on every row, and those keys' V
//! rows at 4000
struct private FaqFloor {
    mask : array<uint>
    vh : array<float>
}

def private faq_floor(sparse : array<uint>; vh : array<float>) : FaqFloor {
    var mask := sparse
    for (r in range(FAQ_ROWS)) {
        mask[r * FAQ_MW] &= 0xFFFF0000u
    }
    var loud := vh
    for (i in range(64 * FAQ_KVD)) {
        loud[i] = 4000.0
    }
    return <- FaqFloor(mask <- mask, vh <- loud)
}

//! a masked run's rows held to the masked oracle `want`: the f32 rows within the approx bar, a gated run's f16-out rows within
//! 2e-3 of them
def private faq_held(t : T?; tag : string; r : FaqRun; want : array<float>) {
    check_rows(t, "{tag}: the f32 rows vs the masked CPU attention", r.y, want, BAR_APPROX_CTRL, FAQ_QD, FAQ_HS)
    if (r.gated) {
        check_rows(t, "{tag}: the f16-out rows vs its f32 rows", r.y16, r.y, BAR_APPROX, FAQ_QD, FAQ_HS)
    }
}

//! the masked KHR slots' stems: the gated pair's (f32 and f16 out), or the ungated stamp's
def private faq_stems(gated : bool) : array<string> {
    if (gated) {
        return <- ["h256_g_qsa", "h256_g_f16_qsa"]
    }
    return <- ["h256_qsa"]
}

//! a run's out planes untouched under the row base and past the last tile's rows
def private faq_planes_kept(t : T?; tag : string; r : FaqRun) {
    t |> equal(r.lead_moved, 0, "{tag}: the {FAQ_LEAD} lead rows of both out planes stay under the sentinel ({r.lead_moved} words moved)")
    t |> equal(r.slack_moved, 0, "{tag}: the {r.tail} rows past the last tile's rows stay under the sentinel ({r.slack_moved} words moved)")
}

//! the masked stamps with their slots on one stand-in (`with_fa_khr_slots`) - `suffix` "tf_cls" the tile-first alternates
//! under the bit, "cls_s" the small-tile twins under `cap` - against `base`, the slots' own stamps' rows over the same planes:
//! each slot names its stand-in, the stand-in takes the slot's dispatches, and its rows are the base rows; the gated pair's
//! slots, or under `base.gated` off the ungated stamp's
def private faq_stand_in(t : T?; suffix, what : string; tfirst : bool; cap : uint; qp, kh, vh : array<float>; mask : array<uint>; base : FaqRun) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let gated = base.gated
        let tag = faq_tag(false, gated)
        with_fa_khr_slots(tfirst, cap) {
            if (!faq_ensure(false, gated)) {
                if (g_gpu.max_wg_bytes >= ROW_SLAB_SMALL_WG_BYTES) {
                    t |> failure("a shared-memory cap of {int(g_gpu.max_wg_bytes)} B holds the masked stamps' {what}s: a slot that declines there has lost its stand-in")
                } else {
                    t |> skip("the device's shared-memory cap ({int(g_gpu.max_wg_bytes)} B) is under the masked stamps' {what}s' footprint")
                }
                return
            }
            var inscope stems <- faq_stems(gated)
            var before : array<int64>
            for (stem in stems) {
                t |> equal(vkd_slot_kernel("fa_khr_{stem}_cls_spv"), "fa_khr_{stem}_{suffix}_spv", "the {stem} slot serves its {what}")
                before |> push(vk_kernel_coverage_of("fa_khr_{stem}_{suffix}_spv"))
            }
            var inscope got <- faq_run(qp, kh, vh, mask, true, false, FAQ_CM2_WHOLE, gated)
            for (stem, n0 in stems, before) {
                let runs = vk_kernel_coverage_of("fa_khr_{stem}_{suffix}_spv") - n0
                t |> success(runs > 0l, "the {stem} slot's {what} `fa_khr_{stem}_{suffix}_spv` took the slot's dispatches ({runs})")
            }
            let twin = vk_rounds_alike() ? "bit for bit" : "within 2e-3 (the device rounds a shader at a time)"
            check_rows(t, "{tag}, the {what}: the f32 rows vs the base stamp's {twin}", got.y, base.y, twin_bar(), FAQ_QD, FAQ_HS)
            if (gated) {
                check_rows(t, "{tag}, the {what}: the f16-out rows vs the base stamp's {twin}", got.y16, base.y16, twin_bar(), FAQ_QD, FAQ_HS)
            }
            faq_planes_kept(t, "{tag}, the {what}", got)
            delete before
        }
    }
}

//! the plain stamps' rows held to the unmasked oracle `want_all` (a gated run's f16-out rows to its f32 rows), and the masked
//! stamps' rows under an all-ones mask to the plain ones' of the same gate form, bit for bit where the device rounds alike
def private faq_ones_held(t : T?; cm2 : bool; plain, all_kept : FaqRun; want_all : array<float>) {
    let gated = plain.gated
    let ptag = "{cm2 ? "fa_cm2" : "fa_khr"} h256{gated ? " gated" : ""} (the plain stamp)"
    let tag = faq_tag(cm2, gated, all_kept.tf)
    check_rows(t, "{ptag} vs the CPU oracle", plain.y, want_all, BAR_APPROX_CTRL, FAQ_QD, FAQ_HS)
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let twin = vk_rounds_alike() ? "bit for bit" : "within 2e-3 (the device rounds a shader at a time)"
        check_rows(t, "{tag}, all-ones: the f32 rows vs the plain stamp's {twin}", all_kept.y, plain.y, twin_bar(), FAQ_QD, FAQ_HS)
        if (gated) {
            check_rows(t, "{ptag}: the f16-out rows vs its f32 rows", plain.y16, plain.y, BAR_APPROX, FAQ_QD, FAQ_HS)
            check_rows(t, "{tag}, all-ones: the f16-out rows vs the plain f16 stamp's {twin}", all_kept.y16, plain.y16, twin_bar(), FAQ_QD, FAQ_HS)
        }
    }
}

//! the oracle of the gate form `picked` does not run missing its rows: the gate half's sigmoid on the panel moves every row
def private faq_other_gate_missed(t : T?; tag : string; fx : FaqFixture; mask : array<uint>; picked : FaqRun) {
    var inscope other <- faq_oracle(fx.qp, fx.kh, fx.vh, mask, true, !picked.gated)
    check_exceeds(t, "{tag} control: the oracle {picked.gated ? "with no gate" : "under the gate half's sigmoid"}", picked.y, other, BAR_APPROX)
}

//! the sparse run held to its masked oracle, the unmasked oracle `want_all`, the one that drops a clear unfinished block and the
//! one of the other gate form missing
def private faq_sparse_held(t : T?; cm2 : bool; fx : FaqFixture; sparse : array<uint>; picked : FaqRun; want_all : array<float>) {
    let tag = faq_tag(cm2, picked.gated, picked.tf)
    var inscope want <- faq_oracle(fx.qp, fx.kh, fx.vh, sparse, true, picked.gated)
    faq_held(t, "{tag}, sparse", picked, want)
    check_exceeds(t, "{tag} control: the unmasked oracle", picked.y, want_all, BAR_APPROX)
    var inscope no_tail <- faq_oracle(fx.qp, fx.kh, fx.vh, sparse, false, picked.gated)
    check_exceeds(t, "{tag} control: the oracle that drops an unfinished block under a clear bit", picked.y, no_tail, BAR_APPROX)
    faq_other_gate_missed(t, tag, fx, sparse, picked)
}

//! the floor fixture (`faq_floor`) through the masked stamps of the tile and gate form (`tf` the tile-first alternates), held
//! to its masked oracle
def private faq_floor_held(t : T?; cm2, gated, tf : bool; fx : FaqFixture; sparse : array<uint>; what : string) {
    let tag = faq_tag(cm2, gated, tf)
    var inscope fl <- faq_floor(sparse, fx.vh)
    var inscope floor_run <- faq_run(fx.qp, fx.kh, fl.vh, fl.mask, true, cm2, FAQ_CM2_WHOLE, gated, tf)
    faq_planes_kept(t, "{tag}, {what}", floor_run)
    var inscope want_floor <- faq_oracle(fx.qp, fx.kh, fl.vh, fl.mask, true, gated)
    faq_held(t, "{tag}, {what} over V rows of 4000", floor_run, want_floor)
}

//! the masked h256 arm on the KHR tile or the cm2 one (`cm2`, the rows' masks expanded to the bias plane) - the gated pair, or
//! under `gated` off the ungated stamp over the same panel, or under `tf` the KHR gated pair's tile-first alternates through
//! their own encoders: all-ones (a zero bias) == the plain stamps of the same gate form, sparse == the masked CPU attention, on
//! cm2 two chunks == one dispatch, the floor rule held
def private faq_arm(t : T?; cm2, gated : bool; tf : bool = false) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (!ensure_tower_clamp_cvt_cls()) {
            t |> skip("no Vulkan device")
            return
        }
        if (cm2 ? !g_gpu.has_coopmat2_fa : !khr_kq_tile_on()) {
            t |> skip(cm2 ? "device lacks the cm2 flash-attention trio" : "device lacks KHR cooperative matrices at subgroup 32")
            return
        }
        let tag = faq_tag(cm2, gated, tf)
        if (!faq_ensure(cm2, gated, tf)) {
            t |> skip("the {tag} stamps decline on this device")
            return
        }
        var inscope fx <- faq_fixture()
        var inscope ones <- faq_mask(true)
        var inscope sparse <- faq_mask(false)
        faq_mask_claims(t, sparse)
        var inscope plain <- faq_run(fx.qp, fx.kh, fx.vh, ones, false, cm2, FAQ_CM2_WHOLE, gated)
        var inscope all_kept <- faq_run(fx.qp, fx.kh, fx.vh, ones, true, cm2, FAQ_CM2_WHOLE, gated, tf)
        var inscope picked <- faq_run(fx.qp, fx.kh, fx.vh, sparse, true, cm2, FAQ_CM2_WHOLE, gated, tf)
        faq_planes_kept(t, "{cm2 ? "fa_cm2" : "fa_khr"} h256{gated ? " gated" : ""} (the plain stamps)", plain)
        faq_planes_kept(t, "{tag}, all-ones", all_kept)
        faq_planes_kept(t, "{tag}, sparse", picked)
        // the bar is `fa_h256_run`'s: P packs to f16 (KHR: a 64-key step's partial sum rounds to f16 once; cm2: O accumulates in f16 under the row-max bias), every row a convex combination of V rows with |v| <= 1.7; a mask only removes keys
        var inscope want_all <- faq_oracle(fx.qp, fx.kh, fx.vh, ones, true, gated)
        faq_ones_held(t, cm2, plain, all_kept, want_all)
        faq_sparse_held(t, cm2, fx, sparse, picked, want_all)
        if (cm2) {
            var inscope chunks <- faq_chunks(FAQ_CM2_CHUNK)
            t |> success(length(chunks) == 2 && chunks[0] == int2(0, 64) && chunks[1] == int2(64, 13),
                "the window walks as two chunks, 64 rows then 13 from row 64 ({chunks})")
            var inscope halves <- faq_run(fx.qp, fx.kh, fx.vh, sparse, true, true, FAQ_CM2_CHUNK, gated)
            faq_planes_kept(t, "{tag}, sparse in two chunks", halves)
            // a chunk's tiles are the one dispatch's tiles over the same keys in the same steps, their bias rows the same values
            check_exact(t, "{tag}, sparse in two chunks: the f32 rows vs the one dispatch's", halves.y, picked.y)
            if (gated) {
                check_exact(t, "{tag}, sparse in two chunks: the f16-out rows vs the one dispatch's", halves.y16, picked.y16)
            }
        }
        // the floor rule: a dropped key read at full mass while the running max sits at its floor overflows the f16 P x V stash (KHR, 64 x 4000) or the f16 O accumulator (cm2, 32 x 4000), and the next step's zero rescale makes it NaN
        faq_floor_held(t, cm2, gated, tf, fx, sparse, cm2 ? "the first 64 keys dropped on every row" : "the first step dropped on every row")
    } else {
        t |> skip("dasVulkan not present")
    }
}

//! the masked KHR slots' tile-first alternates and small-tile twins against their base stamp's rows under the sparse mask - the
//! gated pair's slots, or under `gated` off the ungated stamp's
def private faq_khr_slots_arm(t : T?; gated : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return if (!fa_khr_slot_cell_on(t))
        let tag = faq_tag(false, gated)
        var inscope fx <- faq_fixture()
        var inscope sparse <- faq_mask(false)
        var inscope stems <- faq_stems(gated)
        let slot = "fa_khr_{stems[0]}_cls"
        var inscope base : FaqRun
        var built = false
        with_fa_khr_slots(false, g_gpu.max_wg_bytes) {
            built = faq_ensure(false, gated)
            if (built) {
                // a device whose cap is under the tile's footprint serves the slot's small-tile twin at its own cap too
                let own = g_gpu.max_wg_bytes >= FA_KHR_WG_BYTES ? "{slot}_spv" : "{slot}_s_spv"
                t |> equal(vkd_slot_kernel("{slot}_spv"), own, "with the bit out and the device's cap the masked slot serves the stamp that cap admits: its own, or its small-tile twin under {FA_KHR_WG_BYTES} B")
                delete base
                base <- faq_run(fx.qp, fx.kh, fx.vh, sparse, true, false, FAQ_CM2_WHOLE, gated)
            }
        }
        if (!built) {
            t |> skip("the {tag} stamps decline on this device")
            return
        }
        var inscope want <- faq_oracle(fx.qp, fx.kh, fx.vh, sparse, true, gated)
        check_rows(t, "{tag}, the base stamp: the f32 rows vs the masked CPU attention", base.y, want, BAR_APPROX_CTRL, FAQ_QD, FAQ_HS)
        faq_other_gate_missed(t, "{tag}, the base stamp", fx, sparse, base)
        faq_stand_in(t, "tf_cls", "tile-first alternate", true, g_gpu.max_wg_bytes, fx.qp, fx.kh, fx.vh, sparse, base)
        faq_stand_in(t, "cls_s", "small-tile twin", false, ROW_SLAB_SMALL_WG_BYTES, fx.qp, fx.kh, fx.vh, sparse, base)
    } else {
        t |> skip("dasVulkan not present")
    }
}

[test(description = "The KHR h256 flash tile's masked stamps over 77 rows from position 130 behind 3 lead rows - the gated pair (fa_khr_h256_g_qsa_cls, f32 and f16 out) and the ungated stamp a tq4 window takes (fa_khr_h256_qsa_cls, f32 out, reading q off the same [q | gate] panel at its stride, the gate half holding values whose sigmoid moves every row): under an all-ones mask the plain stamps of the same gate form bit for bit where the device rounds alike; under a sparse mask - rows that drop the first 64-key step whole or the first two, rows whose dropped blocks run across key 64, rows that keep every block, the unfinished block's keys attending under a clear bit and a set one - the masked causal CPU attention of the same gate form within 2e-3, the gated f16-out rows within 2e-3 of the f32 ones, the unmasked oracle, the one that drops a clear unfinished block and the oracle of the other gate form missing; with the first 64-key step dropped on every row over V rows of 4000 (a dropped key at full mass under the floor max overflows the f16 P x V stash) the masked oracle still; the gated pair's tile-first alternates (fa_khr_h256_g_qsa_tf_cls, f32 and f16 out), dispatched through their own encoders at the base pair's grid, hold every one of those compares and controls; each form's tile-first alternates and small-tile twins take their slots' dispatches and land the base stamps' rows")]
def test_vkd_fa_khr_qsa(t0 : T?) {
    t0 |> run("the masked gated KHR h256 stamps over 77 rows from position 130 behind 3 lead rows: all-ones == the plain stamps, sparse == the masked CPU attention") <| @(t : T?) {
        faq_arm(t, false, true)
    }
    t0 |> run("the masked KHR h256 stamp with no gate (a tq4 window's) over the gated panel: all-ones == the plain ungated stamp, sparse == the masked CPU attention with no gate") <| @(t : T?) {
        faq_arm(t, false, false)
    }
    t0 |> run("the masked gated KHR h256 pair's tile-first alternates (fa_khr_h256_g_qsa_tf_cls, fa_khr_h256_g_f16_qsa_tf_cls) through their own encoders: all-ones == the plain stamps, sparse == the masked CPU attention") <| @(t : T?) {
        faq_arm(t, false, true, true)
    }
    t0 |> run("the masked stamps' tile-first alternates (VK_ALT_FA_TFIRST) and small-tile twins (a shared-memory cap of 32768 B) == the base stamps' rows under the sparse mask") <| @(t : T?) {
        faq_khr_slots_arm(t, true)
    }
    t0 |> run("the ungated masked stamp's tile-first alternate and small-tile twin == its base stamp's rows under the sparse mask") <| @(t : T?) {
        faq_khr_slots_arm(t, false)
    }
}

[test(description = "The cm2 h256 flash tile's masked stamps over 77 rows from position 130 behind 3 lead rows, the rows' masks expanded to the bias plane by qsa_bias_cls as the driver records it - the gated pair (fa_cm2_h256_g_qsa_cls, f32 and f16 out) and the ungated stamp a tq4 window takes (fa_cm2_h256_qsa_cls, f32 out, reading q off the same [q | gate] panel at its stride, the gate half holding values whose sigmoid moves every row): under an all-ones mask (a zero bias) the plain cm2 stamps of the same gate form bit for bit where the device rounds alike; under a sparse mask - rows that drop the first two 32-key steps whole or the first four, rows whose dropped blocks run across key 64, rows that keep every block, the unfinished block's keys attending under a clear bit and a set one - the masked causal CPU attention of the same gate form within 2e-3, the gated f16-out rows within 2e-3 of the f32 ones, the unmasked oracle, the one that drops a clear unfinished block and the oracle of the other gate form missing; the window in two chunks (64 rows, then 13 from row 64, each with its own bias rows) bit for bit the one dispatch; with the first 64 keys dropped on every row over V rows of 4000 the masked oracle still")]
def test_vkd_fa_cm2_qsa(t0 : T?) {
    t0 |> run("the masked gated cm2 h256 stamps over 77 rows from position 130 behind 3 lead rows: a zero bias == the plain stamps, the sparse mask's bias == the masked CPU attention, two chunks == one dispatch") <| @(t : T?) {
        faq_arm(t, true, true)
    }
    t0 |> run("the masked cm2 h256 stamp with no gate (a tq4 window's) over the gated panel: a zero bias == the plain ungated stamp, the sparse mask's bias == the masked CPU attention with no gate, two chunks == one dispatch") <| @(t : T?) {
        faq_arm(t, true, false)
    }
}

//! the masked stamps over a block codec's mirrors on the KHR tile or the cm2 one, gated and not: the sparse mask's rows the
//! masked CPU attention over the dequantized rows, the unmasked oracle missing
def private faq_codec_arm(t : T?; cm2 : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (!ensure_tower_clamp_cvt_cls()) {
            t |> skip("no Vulkan device")
            return
        }
        if (cm2 ? !g_gpu.has_coopmat2_fa : !khr_kq_tile_on()) {
            t |> skip(cm2 ? "device lacks the cm2 flash-attention trio" : "device lacks KHR cooperative matrices at subgroup 32")
            return
        }
        if (!faq_ensure(cm2, true) || !faq_ensure(cm2, false)) {
            t |> skip("the {faq_tag(cm2, true)} stamps decline on this device")
            return
        }
        var inscope fx <- faq_fixture()
        var inscope ones <- faq_mask(true)
        var inscope sparse <- faq_mask(false)
        for (kv in fixed_array(KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4)) {
            with_kv_codec(kv) {
                var inscope km <- faq_codec_rows(kv, fx.kh)
                var inscope vm <- faq_codec_rows(kv, fx.vh)
                for (gated in fixed_array(true, false)) {
                    let tag = "{faq_tag(cm2, gated)} over {kv}"
                    t |> success(fa_qsa_stamp_ensure(!cm2, gated, false, true) && (!gated || fa_qsa_stamp_ensure(!cm2, true, true, true)), "{tag}: the stamps build")
                    var inscope got <- faq_run(fx.qp, fx.kh, fx.vh, sparse, true, cm2, FAQ_CM2_WHOLE, gated, false, kv)
                    faq_planes_kept(t, tag, got)
                    var inscope want <- faq_oracle(fx.qp, km.deq, vm.deq, sparse, true, gated)
                    faq_held(t, tag, got, want)
                    var inscope want_all <- faq_oracle(fx.qp, km.deq, vm.deq, ones, true, gated)
                    check_exceeds(t, "{tag} control: the unmasked oracle", got.y, want_all, BAR_APPROX)
                }
            }
        }
    } else {
        t |> skip("dasVulkan not present")
    }
}

[test(description = "The h256 flash tiles' masked stamps over q8_0, tq4 and nvfp4 mirrors, on the cm2 tile (fa_cm2_h256_g_qsa_blk_cls) and the KHR one (fa_khr_h256_g_qsa_blk_cls), gated with f32 and f16 out and ungated, hold the masked CPU attention over the dequantized rows within 2e-3 over 77 rows from position 130, the mirror's rows past the window's end NaN; the unmasked oracle the control")]
def test_vkd_fa_qsa_codec(t0 : T?) {
    t0 |> run("the cm2 tile's masked stamps over a block codec's mirror == the masked CPU attention over the dequantized rows") <| @(t : T?) {
        faq_codec_arm(t, true)
    }
    t0 |> run("the KHR tile's masked stamps over a block codec's mirror == the masked CPU attention over the dequantized rows") <| @(t : T?) {
        faq_codec_arm(t, false)
    }
}

let private FGA_HS = 256
let private FGA_RATIO = 4
let private FGA_MW = 3        //! a mask row's words: 96 blocks, past every row's unfinished block
let private FGA_SCALE = 0.0625
let private FGA_SLACK = 4     //! the out planes' rows past the rows: a tile row past `kv_mul` on the last row's second K/V head lands there
let private FGA_KHR_TAIL = 16   //! ... the masked KHR stamp's: its last 16-row tile
let private FGA_POISON = 30.0   //! the halves ahead of the layer's base in the mirrors: a read off the base reds every compare

//! one gather fixture: `heads` query heads, `kv_mul` a K/V head, `rows` rows at positions from `w0`, behind `lead` rows of the q,
//! mask, list and out planes (`row0`), the layer's rows `kvbase_rows` rows of the mirror in (`kvbase`), `keep` blocks a row
struct private FgaShape {
    heads : int
    kv_mul : int
    rows : int
    w0 : int
    lead : int
    kvbase_rows : int
    keep : int
}

def private fga_qd(s : FgaShape) : int => s.heads * FGA_HS

def private fga_kvd(s : FgaShape) : int => (s.heads / s.kv_mul) * FGA_HS

def private fga_kpos(s : FgaShape) : int => s.w0 + s.rows

def private fga_lw(s : FgaShape) : int => (s.keep + 2 + 15) / 16 * 16   //! a row's list words as `pf_qsa_planes` sizes them

def private fga_slack_rows : int {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return FA_MIRROR_SLACK_ROWS
    } else {
        return 0
    }
}

struct private FgaFixture {
    qp : array<float>
    kh : array<float>
    vh : array<float>
}

def private fga_fixture(s : FgaShape) : FgaFixture {
    let kn = fga_kpos(s) * fga_kvd(s)
    return <- FgaFixture(qp <- row_fill(s.rows * 2 * fga_qd(s), 41, 0, 0.05, 1.8, 73), kh <- row_fill(kn, 17, 0, 0.03, 1.4, 97),
        vh <- row_fill(kn, 53, 0, 0.04, 1.7, 89))
}

//! row `r`'s kept blocks of the `seen` it sees whole by its kind `r % 6`, none more than `keep`: `keep` hashed; five hashed; the
//! last nine (a list whose first step sits far from block 0); block 0 alone; thirteen hashed; seventeen hashed
def private fga_picks(r, seen, keep : int) : array<int> {
    let kind = r % 6
    return <- hashed_blocks(0, seen, keep, r + 3) if (kind == 0)
    return <- hashed_blocks(0, seen, 5, r + 5) if (kind == 1)
    return <- [for (b in range(seen - 9, seen)); b] if (kind == 2)
    return <- [0] if (kind == 3)
    return <- hashed_blocks(0, seen, min(13, keep), r + 7) if (kind == 4)
    return <- hashed_blocks(0, seen, min(17, keep), r + 11)
}

//! the fixture's mask rows behind `lead` rows of zero words: a row's picks (`fga_picks`), and past its seen blocks every bit on
//! a kind-4 row and hashed bits on the others - the unfinished block's among them, which both tiles attend whatever its bit
def private fga_mask(s : FgaShape) : array<uint> {
    var m : array<uint>
    m |> resize((s.lead + s.rows) * FGA_MW)
    for (r in range(s.rows)) {
        let seen = (s.w0 + r + 1) / FGA_RATIO
        let mr = s.lead + r
        var inscope picks <- fga_picks(r, seen, s.keep)
        for (b in picks) {
            m[mr * FGA_MW + b / 32] |= 1u << uint(b % 32)
        }
        for (b in range(seen, FGA_MW * 32)) {
            if (r % 6 == 4 || hash_weight(b, r + 29, 1.0) > 0.0) {
                m[mr * FGA_MW + b / 32] |= 1u << uint(b % 32)
            }
        }
    }
    return <- m
}

//! the fixture's lists off its mask, `QsaListT`'s CPU form, a row past the rows: the gather's input and `qsa_list_cls`'s
//! expectation
def private fga_lists(s : FgaShape; mask : array<uint>) : array<uint>
    => <- qsa_list_ref(mask, FGA_MW, s.rows, s.lead, s.w0, FGA_RATIO, s.keep, fga_lw(s), s.lead + s.rows + 1, NAN_SENTINEL_BITS)

//! the control's lists: each row's first kept block traded for the lowest seen block its list misses
def private fga_one_changed(s : FgaShape; lst : array<uint>) : array<uint> {
    var out := lst
    let lw = fga_lw(s)
    for (r in range(s.rows)) {
        let pos = s.w0 + r
        let seen = (pos + 1) / FGA_RATIO
        let lb = (s.lead + r) * lw
        let kept = int(lst[lb]) - ((pos + 1) % FGA_RATIO != 0 ? 1 : 0)
        continue if (kept == 0)
        for (b in range(seen)) {
            let listed = !empty([for (e in range(kept)); e; where int(lst[lb + 1 + e]) == b])
            if (!listed) {
                out[lb + 1] = uint(b)
                break
            }
        }
    }
    return <- out
}

//! a lift of `lift` on row `row`'s head `head` at the first cell of its list's step `step` (eight entries a step)
struct private FgaSpike {
    row : int
    head : int
    step : int
    lift : float
}

//! the lifts of the arm whose running max moves after the first step, a K/V head's twelve heads four tile rows a subgroup: lone
//! jumps beside heads that stand, a head that moves twice, a wait about 8 over the max (a weight near e^8), a jump on the
//! unfinished block's one live cell, and a head rising 5 a step whose max waits through passes of 3 and 8 between its moves
def private fga_moving_spikes() : array<FgaSpike> {
    return <- [
        FgaSpike(row = 0, head = 1, step = 3, lift = 20.0),
        FgaSpike(row = 0, head = 5, step = 1, lift = 14.0),
        FgaSpike(row = 0, head = 5, step = 4, lift = 28.0),
        FgaSpike(row = 0, head = 7, step = 2, lift = 10.25),
        FgaSpike(row = 0, head = 9, step = 6, lift = 20.0),
        FgaSpike(row = 6, head = 12, step = 1, lift = 20.0),
        FgaSpike(row = 6, head = 14, step = 1, lift = 5.0),
        FgaSpike(row = 6, head = 14, step = 2, lift = 10.0),
        FgaSpike(row = 6, head = 14, step = 3, lift = 15.0),
        FgaSpike(row = 6, head = 14, step = 4, lift = 20.0),
        FgaSpike(row = 6, head = 14, step = 5, lift = 25.0),
        FgaSpike(row = 6, head = 14, step = 6, lift = 30.0),
        FgaSpike(row = 6, head = 23, step = 5, lift = 18.0)
    ]
}

//! the cell a lift lands on: its step's first entry's first cell, -1 where the row's list holds no such entry
def private fga_spike_cell(s : FgaShape; lst : array<uint>; sp : FgaSpike) : int {
    let lb = (s.lead + sp.row) * fga_lw(s)
    let e = sp.step * 8
    return e < int(lst[lb]) ? int(lst[lb + 1 + e]) * FGA_RATIO : -1
}

//! the lifted (row, head) pairs in order of first appearance: pair `i` owns dim `FGA_HS - 1 - i`
def private fga_spike_pairs(spikes : array<FgaSpike>) : array<int2> {
    var pairs : array<int2>
    for (sp in spikes) {
        let p = int2(sp.row, sp.head)
        if (find_index(pairs, p) < 0) {
            pairs |> push(p)
        }
    }
    return <- pairs
}

//! `f` with `spikes` written in: each lifted pair owns a dim the arm clears on every q head and K row, its q 16 (1 once scaled)
//! and each lift its cell's K value there, so a lift adds to that one head's score alone and exactly; the lifted heads' q noise
//! cut to an eighth, so their other scores sit near zero and the moves fall where the lifts put them
def private fga_spiked(s : FgaShape; f : FgaFixture; lst : array<uint>; spikes : array<FgaSpike>) : FgaFixture {
    var out := f
    let qrow = 2 * fga_qd(s)
    let kvd = fga_kvd(s)
    var inscope pairs <- fga_spike_pairs(spikes)
    for (i in range(length(pairs))) {
        let d = FGA_HS - 1 - i
        for (r in range(s.rows)) {
            for (hh in range(s.heads)) {
                out.qp[r * qrow + hh * 2 * FGA_HS + d] = 0.0
            }
        }
        for (j in range(fga_kpos(s))) {
            for (kh in range(s.heads / s.kv_mul)) {
                out.kh[j * kvd + kh * FGA_HS + d] = 0.0
            }
        }
    }
    for (p, i in pairs, range(length(pairs))) {
        let qb = p.x * qrow + p.y * 2 * FGA_HS
        for (e in range(FGA_HS)) {
            out.qp[qb + e] *= 0.125
        }
        out.qp[qb + FGA_HS - 1 - i] = 1.0 / FGA_SCALE
    }
    for (sp in spikes) {
        let cell = fga_spike_cell(s, lst, sp)
        if (cell >= 0) {
            let d = FGA_HS - 1 - find_index(pairs, int2(sp.row, sp.head))
            out.kh[cell * kvd + (sp.head / s.kv_mul) * FGA_HS + d] = sp.lift
        }
    }
    return <- out
}

//! the kernel's operands as the CPU reads them, in double: the scaled q halves on the f16 grid, the K and V mirrors' halves, and
//! the gate half's sigmoid, each at its fixture index
struct private FgaGrid {
    q : array<double>
    k : array<double>
    v : array<double>
    gate : array<double>
}

def private fga_grid(f : FgaFixture) : FgaGrid {
    return <- FgaGrid(q <- [for (x in f.qp); double(float(float16(x * FGA_SCALE)))], k <- [for (x in f.kh); double(float(float16(x)))],
        v <- [for (x in f.vh); double(float(float16(x)))], gate <- [for (x in f.qp); 1.0lf / (1.0lf + exp(-double(x)))])
}

//! row `r`'s head `hh` against key `j`
def private fga_score(s : FgaShape; g : FgaGrid; r, hh, j : int) : double {
    let qb = r * 2 * fga_qd(s) + hh * 2 * FGA_HS
    let kb = j * fga_kvd(s) + (hh / s.kv_mul) * FGA_HS
    var sc = 0.0lf
    for (e in range(FGA_HS)) {
        sc += g.q[qb + e] * g.k[kb + e]
    }
    return sc
}

//! row `r`'s listed cells at or under its position, in list order, each with its step of eight entries (`y`)
def private fga_listed(s : FgaShape; lst : array<uint>; r : int) : array<int2> {
    var cells : array<int2>
    let lb = (s.lead + r) * fga_lw(s)
    for (e in range(int(lst[lb]))) {
        for (c in range(FGA_RATIO)) {
            let j = int(lst[lb + 1 + e]) * FGA_RATIO + c
            if (j <= s.w0 + r) {
                cells |> push(int2(j, e / 8))
            }
        }
    }
    return <- cells
}

//! the softmax of row `r`'s head `hh` over `cells` with each cell's weight read off its own max (`mstep`, a cell's index into it
//! `steps`): `mstep` the row's final max gives the attention; a max a step gives what the kernel would hold if a flush left
//! its rows unscaled. Into `y` under the head's gate
def private fga_head_row(s : FgaShape; g : FgaGrid; r, hh : int; cells, steps : array<int>; mstep : array<double>; var y : array<double>) {
    var inscope sc <- [for (j in cells); fga_score(s, g, r, hh, j)]
    var mm = -1.0e300lf
    for (v in sc) {
        mm = max(mm, v)
    }
    var tot = 0.0lf
    for (v in sc) {
        tot += exp(v - mm)
    }
    var inscope w <- [for (k in range(length(sc))); exp(sc[k] - mstep[steps[k]])]
    let final_over_own = exp(mm - mstep[length(mstep) - 1])
    let kb = (hh / s.kv_mul) * FGA_HS
    let kvd = fga_kvd(s)
    let ob = r * fga_qd(s) + hh * FGA_HS
    let gb = r * 2 * fga_qd(s) + hh * 2 * FGA_HS + FGA_HS
    for (i in range(FGA_HS)) {
        var acc = 0.0lf
        for (j, wj in cells, w) {
            acc += wj * g.v[j * kvd + kb + i]
        }
        y[ob + i] = acc / (tot * final_over_own) * g.gate[gb + i]
    }
}

//! the gather's attention on the CPU in double over the kernel's f16 grid: row `r` at position `w0 + r` attends exactly the
//! cells of its list row (`lst`) at or under its position - a softmax over them - or under `dense` every key to its position
//! (the control); each head's row under its gate half's sigmoid
def private fga_oracle(s : FgaShape; g : FgaGrid; lst : array<uint>; dense : bool) : array<double> {
    var y : array<double>
    y |> resize(s.rows * fga_qd(s))
    for (r in range(s.rows)) {
        var inscope cells <- fga_attended(s, lst, r, dense)
        var inscope steps <- [for (_j in cells); 0]
        for (hh in range(s.heads)) {
            var inscope mm <- [fga_row_max(s, g, r, hh, cells)]
            fga_head_row(s, g, r, hh, cells, steps, mm, y)
        }
    }
    return <- y
}

//! the keys row `r` attends: its listed cells at or under its position, or under `dense` every key to its position
def private fga_attended(s : FgaShape; lst : array<uint>; r : int; dense : bool) : array<int> {
    return <- [for (j in range(s.w0 + r + 1)); j] if (dense)
    var inscope listed <- fga_listed(s, lst, r)
    return <- [for (c in listed); c.x]
}

//! row `r`'s head `hh`'s largest score over `cells`
def private fga_row_max(s : FgaShape; g : FgaGrid; r, hh : int; cells : array<int>) : double {
    var mm = -1.0e300lf
    for (j in cells) {
        mm = max(mm, fga_score(s, g, r, hh, j))
    }
    return mm
}

//! the kernel's running max on a fixture, replayed in double: the moves off a real max past step 0 (`later`), the
//! workgroups' flushes, the heads a flush carries at alpha exactly 1 in a moving head's subgroup (`still_same`) and in a
//! subgroup with none moving (`still_other`), the heads that move twice, the moves in step 1 and in a row's last step, the
//! steps whose best score passes the max by more than 5 and waits, the widest such pass (`peak`: the largest weight is
//! e^peak), and the closest any step's best score comes to the move threshold (`margin`)
struct private FgaLazy {
    later : int
    flushes : int
    still_same : int
    still_other : int
    twice : int
    second : int
    last : int
    waited : int
    peak : double
    margin : double
}

//! the replay's claims, and the rows the kernel would hold if a flush left its rows unscaled (each step's weights at that
//! step's own max)
struct private FgaLazyRun {
    claims : FgaLazy
    unscaled : array<double>
}

//! a head's running max after a step, and the step's best score
struct private FgaStepMax {
    m : double
    best : double
}

//! one head's running max through its row's steps as the kernel moves it: set at the first step, and moved where the step's
//! best score passes it by `FA_LAZY_M`, to that score plus `FA_MAX_BIAS`
def private fga_head_maxes(s : FgaShape; g : FgaGrid; r, hh, nsteps : int; listed : array<int2>) : array<FgaStepMax> {
    var bests <- [for (_t in range(nsteps)); -3.0e38lf]
    for (c in listed) {
        bests[c.y] = max(bests[c.y], fga_score(s, g, r, hh, c.x))
    }
    var out : array<FgaStepMax>
    out |> reserve(nsteps)
    var m = -3.0e38lf
    for (b in bests) {
        if (m < -1.0e37lf || b > m + double(FA_LAZY_M)) {
            m = max(m, b + double(FA_MAX_BIAS))
        }
        out |> push(FgaStepMax(m = m, best = b))
    }
    delete bests
    return <- out
}

//! a workgroup's step `t` of `nsteps` added to the claims `c`, its tile rows' maxes `tr_m`: each row's move or wait, and where
//! a row moved, the flush with the rows that stand through it (a subgroup four tile rows)
def private fga_tally_step(var c : FgaLazy; tr_m : array<array<FgaStepMax>>; t, nsteps : int) {
    var moved_sg : uint
    for (tr, hm in range(length(tr_m)), tr_m) {
        let m_old = hm[t - 1].m
        let best = hm[t].best
        if (hm[t].m != m_old) {
            moved_sg |= 1u << uint(tr / 4)
            c.later++
            c.second += t == 1 ? 1 : 0
            c.last += t == nsteps - 1 ? 1 : 0
        } elif (best > -1.0e37lf) {
            c.waited += best > m_old + 5.0lf ? 1 : 0
            c.peak = max(c.peak, best - m_old)
        }
        if (best > -1.0e37lf) {
            c.margin = min(c.margin, abs(best - m_old - double(FA_LAZY_M)))
        }
    }
    return if (moved_sg == 0u)
    c.flushes++
    for (tr, hm in range(length(tr_m)), tr_m) {
        continue if (hm[t].m != hm[t - 1].m)
        if ((moved_sg & (1u << uint(tr / 4))) != 0u) {
            c.still_same++
        } else {
            c.still_other++
        }
    }
}

//! the replay over every workgroup of a fixture: a (row, K/V head) each
def private fga_lazy(s : FgaShape; g : FgaGrid; lst : array<uint>) : FgaLazyRun {
    var run : FgaLazyRun
    run.claims.margin = 1.0e30lf
    run.unscaled |> resize(s.rows * fga_qd(s))
    for (r in range(s.rows)) {
        var inscope listed <- fga_listed(s, lst, r)
        var inscope cells <- [for (c in listed); c.x]
        var inscope steps <- [for (c in listed); c.y]
        let nsteps = (int(lst[(s.lead + r) * fga_lw(s)]) + 7) / 8
        for (kvh in range(s.heads / s.kv_mul)) {
            var inscope tr_m : array<array<FgaStepMax>>
            tr_m |> reserve(s.kv_mul)
            for (tr in range(s.kv_mul)) {
                var inscope hm <- fga_head_maxes(s, g, r, kvh * s.kv_mul + tr, nsteps, listed)
                var inscope ms <- [for (mb in hm); mb.m]
                fga_head_row(s, g, r, kvh * s.kv_mul + tr, cells, steps, ms, run.unscaled)
                let moves = length([for (t in range(1, nsteps)); t; where hm[t].m != hm[t - 1].m])
                run.claims.twice += moves >= 2 ? 1 : 0
                tr_m |> emplace(hm)
            }
            for (t in range(1, nsteps)) {
                fga_tally_step(run.claims, tr_m, t, nsteps)
            }
        }
    }
    return <- run
}

//! the rows the fixture's lists hold, counted: a length off the 8-entry step, rows whose list ends in the unfinished block with
//! one, two and three live cells, and lists whose first step lies past block 8. A list never opens on a step of dead cells - its
//! first entry is a block the row sees whole, or the unfinished block, which holds a live cell - so no fixture can hold one
struct private FgaClaims {
    off_step : int
    live1 : int
    live2 : int
    live3 : int
    far_first : int
}

def private fga_claims(s : FgaShape; lst : array<uint>) : FgaClaims {
    var c : FgaClaims
    let lw = fga_lw(s)
    for (r in range(s.rows)) {
        let lb = (s.lead + r) * lw
        let n = int(lst[lb])
        let live = (s.w0 + r + 1) % FGA_RATIO
        c.off_step += n % 8 != 0 ? 1 : 0
        c.live1 += live == 1 ? 1 : 0
        c.live2 += live == 2 ? 1 : 0
        c.live3 += live == 3 ? 1 : 0
        c.far_first += n > 0 && lst[lb + 1] >= 8u ? 1 : 0
    }
    return c
}

//! one gather run's planes read back: `qsa_list_cls`'s lists off the mask; the gather's f32 and f16-out rows over the CPU
//! lists, and its f32 rows over `qsa_list_cls`'s; the masked KHR stamp's f32 rows over the mask; the words the gathers' out
//! planes moved off their sentinel outside the rows' heads (the lead and slack rows), and the KHR plane's
struct private FgaRun {
    lst : array<uint>
    y : array<float>
    y16 : array<float>
    yd : array<float>
    yk : array<float>
    moved : int
    moved_khr : int
}

//! the words of `w` off `sentinel` outside `[lo, hi)`
def private fga_moved(w : array<uint>; lo, hi : int; sentinel : uint) : int
    => length([for (i in range(length(w))); i; where(i < lo || i >= hi) && w[i] != sentinel])

//! the fixture through one command: `qsa_list_cls` off the mask, the gather (f32 and f16 out) over the CPU lists `lst`, the
//! gather over `qsa_list_cls`'s lists, and the masked KHR stamp over the mask - the mirrors as halves behind `kvbase` halves of
//! poison and the driver's slack rows past them. Under a block codec `kv` the mirrors are its rows and the gather runs alone
def private fga_run(s : FgaShape; f : FgaFixture; mask, lst : array<uint>; kv : KVDtype = KVDtype.f16) : FgaRun {
    var out : FgaRun
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let qd = fga_qd(s)
        let kvd = fga_kvd(s)
        let qrow = 2 * qd
        let lw = fga_lw(s)
        let kvbase = s.kvbase_rows * kvd
        let nkv = s.heads / s.kv_mul
        let lrows = s.lead + s.rows + 1
        let poison = uint16(f32_to_f16(FGA_POISON))
        let qfull <- [for (i in range((s.lead + s.rows) * qrow)); i < s.lead * qrow ? 10000.0 : f.qp[i - s.lead * qrow]]
        let tail = fga_slack_rows() * kvd
        let k16 <- [for (i in range(kvbase + length(f.kh) + tail)); i < kvbase ? poison : (i < kvbase + length(f.kh) ? uint16(f32_to_f16(f.kh[i - kvbase])) : uint16(0))]
        let v16 <- [for (i in range(kvbase + length(f.vh) + tail)); i < kvbase ? poison : (i < kvbase + length(f.vh) ? uint16(f32_to_f16(f.vh[i - kvbase])) : uint16(0))]
        let ylen = (s.lead + s.rows + FGA_SLACK) * qd
        let yklen = (s.lead + s.rows + FGA_KHR_TAIL) * qd
        let blk = kv_block_codec(kv)
        let kpos = fga_kpos(s)
        let base = s.kvbase_rows * kvd / 32
        var inscope km <- codec_mirror_of_stored(blk ? kv : KVDtype.q8_0, f.kh, kpos, kvd, base)
        var inscope vm <- codec_mirror_of_stored(blk ? kv : KVDtype.q8_0, f.vh, kpos, kvd, base)
        with_cell_planes() $(var cp : CellPlanes) {
            let pq = cp |> in_(qfull)
            let pk = blk ? cp |> in_plain(km.bytes) : cp |> in_plain(k16)
            let pv = blk ? cp |> in_plain(vm.bytes) : cp |> in_plain(v16)
            let pm = cp |> in_plain(mask)
            let pl = cp |> in_plain(lst)
            let pdl = cp |> out_words(int64(lrows * lw) * 4l, NAN_SENTINEL_BITS)
            let py = cp |> out_(ylen)
            let py16 = cp |> out_words(int64(ylen) * 2l, NAN_SENTINEL_BITS)
            let pyd = cp |> out_(ylen)
            let pyk = cp |> out_(yklen)
            var slist = cp |> cls_set(fixed_array(pm, pdl), @@set_qsa_list_cls)
            var sga = cp |> cls_set(fixed_array(pq, pk, pv, py, pl), @@set_fa_gather_cls)
            var sga16 = cp |> cls_set(fixed_array(pq, pk, pv, py16, pl), @@set_fa_gather_cls)
            var sgd = cp |> cls_set(fixed_array(pq, pk, pv, pyd, pdl), @@set_fa_gather_cls)
            var skhr = cp |> cls_set(fixed_array(pq, pk, pv, pyk, pm), @@set_fa_khr_qsa_cls)
            var pa = GkQsaArgs(ratio = uint(FGA_RATIO), keep = uint(s.keep), rows = uint(s.rows), cap = uint(FGA_MW * 32), pos0 = uint(s.w0),
                row0 = uint(s.lead), lw = uint(lw))
            var pcf = FaArgs(rows = uint(s.rows), w0 = uint(s.w0), qd = uint(qd), kvd = uint(kvd), kv_mul = uint(s.kv_mul), kvbase = uint(blk ? base : kvbase),
                scale = FGA_SCALE, qstride = uint(qrow), qhs = uint(2 * FGA_HS), row0 = uint(s.lead), qsa_ratio = uint(FGA_RATIO), qsa_mw = uint(lw))
            var pck = pcf
            pck.qsa_mw = uint(FGA_MW)
            let gwgs = int64(s.rows * nkv)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                if (blk) {
                    enc_fa_gather_h256_g_blk_cls(raw, h, sga, pcf, gwgs)
                    enc_fa_gather_h256_g_f16_blk_cls(raw, h, sga16, pcf, gwgs)
                } else {
                    enc_qsa_list_cls(raw, h, slist, pa, int64(s.rows))
                    enc_fa_gather_h256_g_cls(raw, h, sga, pcf, gwgs)
                    enc_fa_gather_h256_g_f16_cls(raw, h, sga16, pcf, gwgs)
                    enc_fa_gather_h256_g_cls(raw, h, sgd, pcf, gwgs)
                    enc_fa_khr_h256_g_qsa_cls(raw, h, skhr, pck, fa_stamp_wgs(true, int64(s.heads), int64(s.rows)))
                }
            }
            let live0 = s.lead * qd
            let live1 = (s.lead + s.rows) * qd
            out.lst <- cp |> plane_as(pdl, type<uint>, lrows * lw)
            let yw <- cp |> plane_whole(py)
            let w16 <- cp |> plane_as(py16, type<uint>, ylen / 2)
            let ydw <- cp |> plane_whole(pyd)
            let ykw <- cp |> plane_whole(pyk)
            let h16 <- cp |> plane_as(py16, type<float16>, s.rows * qd, live0)
            out.moved = (fga_moved([for (v in yw); float_bits_to_uint(v)], live0, live1, NAN_SENTINEL_BITS)
                + fga_moved(w16, live0 / 2, live1 / 2, NAN_SENTINEL_BITS)
                + (blk ? 0 : fga_moved([for (v in ydw); float_bits_to_uint(v)], live0, live1, NAN_SENTINEL_BITS)))
            out.moved_khr = blk ? 0 : fga_moved([for (v in ykw); float_bits_to_uint(v)], live0, live1, NAN_SENTINEL_BITS)
            out.y <- copy_span(yw, live0, s.rows * qd)
            out.y16 <- [for (v in h16); float(v)]
            out.yd <- copy_span(ydw, live0, s.rows * qd)
            out.yk <- copy_span(ykw, live0, s.rows * qd)
        }
    }
    return <- out
}

//! the gather's stamps, the list class, the masked KHR stamp, built
def private fga_ensure : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return (ensure_qsa_list_cls() && ensure_fa_gather_h256_g_cls() && ensure_fa_gather_h256_g_f16_cls() && ensure_fa_khr_h256_g_qsa_cls())
    } else {
        return false
    }
}

//! the gather against the masked KHR stamp over the lists' mask: both stage f16 operands and round P to f16 (2^-11 of a weight
//! whatever its size, so weights up to e^9 between max moves cost no more than weights near 1); the gather sums P x V in f32 across
//! steps of eight blocks, the KHR tile rounds each 64-key step's to f16 - each within 2e-3 of the CPU, the two apart by roundings alone
let private FGA_TWIN_BAR = BAR_APPROX

//! the moving-max arm's claims on its replay: every case its lifts name holds, the widest wait keeps its weight a half float
//! (the kernel's promise, a pass of at most `FA_LAZY_M`: e^9 = 8103 under the half's 65504), and every step's best score
//! sits at least a quarter from the move threshold, so the device's f32 scores move the max where the replay does
def private fga_lazy_held(t : T?; tag : string; c : FgaLazy) {
    t |> success(c.later > 0 && c.flushes > 0 && c.still_same > 0 && c.still_other > 0 && c.twice > 0 && c.second > 0 && c.last > 0
        && c.waited > 0, "{tag}: the running max moves after the first step in every claimed case: {c}")
    t |> success(c.peak <= double(FA_LAZY_M), "{tag}: the widest pass the max waits through is {c.peak}, at most {FA_LAZY_M}")
    t |> success(c.margin >= 0.25lf, "{tag}: every step's best score sits {c.margin} or more from the move threshold")
}

//! the mirror rows `rows` as codec `kv` reads them back
def private fga_decoded(s : FgaShape; kv : KVDtype; var rows : array<float>) {
    var inscope m <- codec_mirror_of_stored(kv, rows, fga_kpos(s), fga_kvd(s), 0)
    rows := m.deq
}

def private fga_arm(t : T?; tag : string; s : FgaShape; spikes : array<FgaSpike>; kv : KVDtype = KVDtype.f16) {
    t |> success(s.kvbase_rows * fga_kvd(s) % 8 == 0, "{tag}: the layer's base sits on a 16-byte word of the mirrors")
    var inscope mask <- fga_mask(s)
    var inscope lst <- fga_lists(s, mask)
    var inscope f0 <- fga_fixture(s)
    var inscope f <- fga_spiked(s, f0, lst, spikes)
    let landed = length([for (sp in spikes); sp; where fga_spike_cell(s, lst, sp) >= 0])
    t |> equal(landed, length(spikes), "{tag}: every lift lands on a listed cell ({landed} of {length(spikes)})")
    let c = fga_claims(s, lst)
    to_log(LOG_INFO, "{tag}: the lists hold {c}\n")
    t |> success(c.off_step > 0 && c.live1 > 0 && c.live2 > 0 && c.live3 > 0 && c.far_first > 0,
        "{tag}: the lists hold every claimed row: {c}")
    var inscope r <- fga_run(s, f, mask, lst, kv)
    if (kv_block_codec(kv)) {   // what the mirrors hold from here on: the codec's values
        fga_decoded(s, kv, f.kh)
        fga_decoded(s, kv, f.vh)
    }
    let qd = fga_qd(s)
    let rows = Shape(row_width = qd, head_width = FGA_HS)
    var inscope g <- fga_grid(f)
    var inscope want <- fga_oracle(s, g, lst, false)
    check(t, "{tag}: the gather's f32 rows vs the CPU attention over the listed cells", r.y, want, BAR_APPROX_CTRL, rows)
    check_rows(t, "{tag}: the gather's f16-out rows vs its f32 rows", r.y16, r.y, BAR_APPROX, qd, FGA_HS)
    t |> equal(r.moved, 0, "{tag}: the gathers' lead and slack rows keep their sentinel ({r.moved} words moved)")
    if (!kv_block_codec(kv)) {
        check_exact(t, "{tag}: qsa_list_cls's lists off the mask vs the CPU lists", r.lst, lst)
        check_exact(t, "{tag}: the gather over qsa_list_cls's lists vs over the CPU lists", r.yd, r.y)
        check(t, "{tag}: the masked KHR stamp vs the CPU attention over the listed cells", r.yk, want, BAR_APPROX_CTRL, rows)
        check_rows(t, "{tag}: the gather vs the masked KHR stamp fed the mask the lists came from", r.y, r.yk, FGA_TWIN_BAR, qd, FGA_HS)
        t |> equal(r.moved_khr, 0, "{tag}: the masked KHR stamp's lead and tail rows keep their sentinel ({r.moved_khr} words moved)")
    }
    var inscope dense <- fga_oracle(s, g, lst, true)
    check_exceeds(t, "{tag} control: the dense attention", r.y, dense, BAR_APPROX)
    var inscope changed <- fga_one_changed(s, lst)
    var inscope moved_one <- fga_oracle(s, g, changed, false)
    check_exceeds(t, "{tag} control: the lists with one block a row changed", r.y, moved_one, BAR_APPROX)
    var inscope lz <- fga_lazy(s, g, lst)
    to_log(LOG_INFO, "{tag}: the running max on the fixture: {lz.claims}\n")
    if (!empty(spikes)) {
        fga_lazy_held(t, tag, lz.claims)
        check_exceeds(t, "{tag} control: the attention a flush that leaves its rows unscaled would give", r.y, lz.unscaled, BAR_APPROX)
    }
}

//! the gather cells' three fixtures: 4 heads over 2 K/V heads behind lead rows with the layer into
//! the mirrors, the model's 24 heads over 2 K/V heads, and the same with lifted scores that move the running max between steps
def private fga_arms(t : T?; name : string; kv : KVDtype = KVDtype.f16) {
    let still : array<FgaSpike>
    fga_arm(t, "{name} 4 heads / 2 kv", FgaShape(heads = 4, kv_mul = 2, rows = 77, w0 = 130, lead = 3, kvbase_rows = 5, keep = 24), still, kv)
    fga_arm(t, "{name} 24 heads / 2 kv", FgaShape(heads = 24, kv_mul = 12, rows = 21, w0 = 300, lead = 1, kvbase_rows = 0, keep = 40), still, kv)
    var inscope spikes <- fga_moving_spikes()
    fga_arm(t, "{name} 24 heads / 2 kv, the running max moved", FgaShape(heads = 24, kv_mul = 12, rows = 21, w0 = 300, lead = 2,
        kvbase_rows = 3, keep = 48), spikes, kv)
}

[test(description = "The indexer layer's gather attention (fa_gather_h256_g_cls, f32 and f16 out: a workgroup a row and K/V head, eight listed blocks a step) attends exactly a row's listed cells at or under its position: the CPU softmax over them within 2e-3, the f16-out rows within 2e-3 of the f32 ones; the same rows over qsa_list_cls's lists off the mask bit for bit, and within 2e-3 of the masked KHR stamp (fa_khr_h256_g_qsa_cls) fed that mask - 4 heads over 2 K/V heads at 77 rows from position 130 behind 3 lead rows, the layer 5 rows into the mirrors, and 24 heads over 2 K/V heads (12 a K/V head, the model's) at 21 rows from 300; list lengths off the 8-entry step, lists that end in the unfinished block with one, two and three live cells, the tile rows past kv_mul writing nothing; the same 24 heads at 48 blocks a row with lifted scores whose running max moves after the first step (the workgroup's flush, heads in the mover's subgroup and in others standing through it at alpha 1, a head that moves twice, moves in the second and in the last step, a rise of 5 a step the max waits through until it passes by 9, every wait's weight at most e^9); the dense attention, lists with one block changed, and the attention whose flushes leave a step's weights at that step's own max the controls that miss")]
def test_vkd_fa_gather(t0 : T?) {
    t0 |> run("the gather attention over a row's listed cells == the CPU attention over them == the masked KHR stamp over their mask") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_tower_clamp_cvt_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!khr_kq_tile_on()) {
                t |> skip("device lacks KHR cooperative matrices at subgroup 32")
                return
            }
            if (!fga_ensure()) {
                t |> skip("the gather attention's stamps decline on this device (its planes take 29 KB of workgroup memory; the device allows {int(g_gpu.max_wg_bytes)} B)")
                return
            }
            fga_arms(t, "fa_gather")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The indexer layer's gather attention over q8_0, tq4 and nvfp4 mirrors (fa_gather_h256_g_blk_cls, f32 and f16 out) attends a row's listed cells as the CPU softmax over the dequantized rows does within 2e-3, the running max moved between steps too, the rows beside the pass left alone")]
def test_vkd_fa_gather_codec(t0 : T?) {
    t0 |> run("the gather attention over a block codec's mirror == the CPU attention over the dequantized rows") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_tower_clamp_cvt_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!khr_kq_tile_on() || !fga_ensure()) {
                t |> skip("the gather fixture's KHR stamps decline on this device")
                return
            }
            for (kv in fixed_array(KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4)) {
                with_kv_codec(kv) {
                    verify(ensure_fa_gather_h256_g_blk_cls() && ensure_fa_gather_h256_g_f16_blk_cls(), "a block-codec gather stamp declined where the f16 one builds")
                    fga_arms(t, "fa_gather {kv}", kv)
                }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the h256 softcap stamps under cap 50 on the cm2 tile or the KHR one (`khr`), 4 heads over 2 kv heads at 77 rows from
//! position 64 (a partial 64-tile, a nonzero window base): the capped oracle matches, the uncapped one misses, the f16-out twin
//! matches the f32 stamp rounded
def private fa_h256_softcap_cell(t : T?; khr : bool; form : string = "") {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (!ensure_tower_clamp_cvt_cls()) {
            t |> skip("no Vulkan device")
            return
        }
        if (khr ? !(g_gpu.has_coopmat && khr_kq_tile_on()) : !g_gpu.has_coopmat2_fa) {
            t |> skip(khr ? "device lacks KHR cooperative matrices at subgroup 32" : "device lacks the cm2 flash-attention trio")
            return
        }
        let tag = khr ? "fa_khr{form}" : "fa_cm2"
        verify(fa_stamp_pair_ensure(khr, 256l, false, true, false, true), "the softcap h256 fa rails must engage on a device that serves the tile")
        let r = fa_h256_run(4, 2, 77, 64, false, 50.0, khr)
        t |> success(r.n > 0, "{tag} h256 softcap: the fixture's scores reach the cap (the uncapped oracle misses the kernel)")
        t |> success(r.bad == 0, "{tag} h256 softcap matches the capped CPU oracle ({r.bad} of {r.n} off)")
        t |> equal(r.poisoned, 1, "{tag} h256 softcap: the bar reds one poisoned oracle element")
        t |> success(r.bad16 == 0, "{tag} h256 softcap f16-out twin == the f32 stamp rounded ({r.bad16} of {r.n} off)")
        t |> equal(r.poisoned16, r.bad16 + 1, "{tag} h256 softcap: the f16 bar reds one poisoned f32 element")
        t |> equal(r.slack_moved, 0, "{tag} h256 softcap: the out planes' rows past the last tile's rows stay under the sentinel ({r.slack_moved} moved)")
    } else {
        t |> skip("dasVulkan not present")
    }
}

[test(description = "The cm2 h256 softcap flash stamp matches the oracle capped at 50 within 2e-3 on scores that reach the cap, the uncapped oracle missing, its f16-out twin within 2e-3 of the f32 stamp")]
def test_vkd_fa_cm2_h256_softcap(t0 : T?) {
    t0 |> run("cm2 flash-attention h256 softcap stamps == the CPU oracle under cap 50 (gemma-2's shape; the uncapped oracle as the control)") <| @(t : T?) {
        fa_h256_softcap_cell(t, false)
    }
}

[test(description = "The KHR h256 softcap flash stamp matches the oracle capped at 50 within 2e-3 on scores that reach the cap, the uncapped oracle missing, its f16-out twin within 2e-3 of the f32 stamp")]
def test_vkd_fa_khr_h256_softcap(t0 : T?) {
    t0 |> run("KHR flash-attention h256 softcap stamps == the CPU oracle under cap 50 (gemma-2's shape; the uncapped oracle as the control)") <| @(t : T?) {
        fa_h256_softcap_cell(t, true)
    }
}

// the 9B's own shape: 16 heads over 4 kv heads, a full 512-row window from position 0
[test(description = "The cm2 gated h256 flash stamp at the 9B geometry, 16 heads over 4 kv and 512 rows from position 0, matches the gated oracle within 2e-3, the ungated oracle missing")]
def test_vkd_fa_cm2_h256_9b(t0 : T?) {
    t0 |> run("cm2 flash-attention h256 gated at the 9B geometry (16 heads / 4 kv, 512 rows at w0 0) == the CPU oracle") <| @(t : T?) {
        fa_h256_gated_cell(t, "fa_cm2 h256 gated 9B", 16, 4, 512, 0, false)
    }
}

let private DAB_B = 0          //! the batched decode attention stamps: the 8-row tile, the wide-head 4-row tile, the h128 coopmat tile, and the f16-mirror twins of all three
let private DAB_BW = 1
let private DAB_H128 = 2
let private DAB_B_F16 = 3
let private DAB_H128_F16 = 4
let private DAB_BW_F16 = 5

//! whether a DAB_* stamp reads f16 mirrors
def private dab_f16(stamp : int) : bool => stamp == DAB_B_F16 || stamp == DAB_H128_F16 || stamp == DAB_BW_F16

//! a batched decode attention fixture: `npos` query rows over mirrors holding positions [0, w0 + npos) past `kbase` / `vbase` words
struct private DaAttnBFix {
    qh, kh, vh : array<float>
    gate : array<float>   //! a gated model's gate half beside each head's q (`npos` x `nheads` x `hs`); empty = ungated
    npos, nheads, kv_mul, hs, w0, kbase, vbase : int
}

//! q at (i * 41) % 73 x `qm` - `qa`, K at (i * 17) % 97 x `km` - `ka`, V at (i * 53) % 89 x 0.04 - 1.7; `f16` puts K and V on the f16 grid the f16 mirrors hold
def private da_attn_b_fix(npos, nheads, kv_mul, hs, w0, kbase, vbase : int; qm, qa, km, ka : float; f16 : bool) : DaAttnBFix {
    let qd = nheads * hs
    let kvd = (nheads / kv_mul) * hs
    let kpos = w0 + npos
    var f = DaAttnBFix(npos = npos, nheads = nheads, kv_mul = kv_mul, hs = hs, w0 = w0, kbase = kbase, vbase = vbase)
    f.qh <- [for (i in range(npos * qd)); float((i * 41) % 73) * qm - qa]
    f.kh <- [for (i in range(kbase + kpos * kvd)); f16 ? f16r(float((i * 17) % 97) * km - ka) : float((i * 17) % 97) * km - ka]
    f.vh <- [for (i in range(vbase + kpos * kvd)); f16 ? f16r(float((i * 53) % 89) * 0.04 - 1.7) : float((i * 53) % 89) * 0.04 - 1.7]
    return <- f
}

//! the batched cells' oracle over the offset mirrors: row r attends [kstart, w0 + r], kstart the `window`'s start, every score under `cap`
def private da_attn_b_ref(f : DaAttnBFix; scale : float; window : int; cap : float) : array<float> {
    let qd = f.nheads * f.hs
    let kvd = (f.nheads / f.kv_mul) * f.hs
    var y : array<float>
    y |> resize(f.npos * qd)
    for (r in range(f.npos)) {
        let cnt = f.w0 + r + 1
        let kstart = window > 0 && cnt > window ? cnt - window : 0
        attn_heads_oracle(f.qh, r * qd, f.kh, f.kbase, f.vh, f.vbase, kvd, f.nheads, f.hs, f.kv_mul, cnt, scale, y, r * qd, kstart, cap)
    }
    if (!empty(f.gate)) {
        for (i in range(length(y))) {
            y[i] = sig_gate(y[i], f.gate[i])
        }
    }
    return <- y
}

//! the [q | gate] panel a gated model's q rows take: each head's `hs` q values, then its `hs` gate values
def private gated_q_panel(f : DaAttnBFix) : array<float> {
    let hs = f.hs
    return <- [for (i in range(2 * length(f.qh))); (i / hs) % 2 == 0 ? f.qh[(i / (2 * hs)) * hs + i % hs] : f.gate[(i / (2 * hs)) * hs + i % hs]]
}

//! one batched decode attention dispatch through `stamp` (a DAB_*) over the fixture: q, the K and V mirrors (f16 halves on an f16
//! stamp), the out plane under the sentinel, a workgroup a head per stamp tile of rows; the rows come back
//! under `lead` > 0 the rows sit `lead` rows into the q and out planes (`DaAttnBArgs.row0`, a segment's window row base) behind
//! poison rows, and the WHOLE out plane comes back - the lead rows at the NaN sentinel, then the rows
//! `lead` poison rows ahead of the rows and `trail` behind them in the q and out planes (a co-segment's rows, left alone)
def private da_attn_b_run(f : DaAttnBFix; stamp : int; scale, cap : float; window : int; lead : int = 0; trail : int = 0; ring : int = 0) : array<float> {
    var y : array<float>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let f16 = dab_f16(stamp)
        let tile = stamp == DAB_BW || stamp == DAB_BW_F16 ? 4 : (stamp == DAB_H128 || stamp == DAB_H128_F16 ? 32 : 8)
        let qd = f.nheads * f.hs
        let kvd = (f.nheads / f.kv_mul) * f.hs
        let gated = !empty(f.gate)
        let qrow = gated ? 2 * qd : qd
        var qlead <- [for (_i in range(lead * qrow)); 10000.0]
        with_cell_planes() $(var cp : CellPlanes) {
            var qrows <- gated ? gated_q_panel(f) : clone_to_move(f.qh)
            qlead |> push_from(qrows)
            for (_i in range(trail * qrow)) {
                qlead |> push(10000.0)
            }
            let pq = cp |> in_(qlead)
            let pk = f16 ? in_plain(cp, pack_f16(f.kh)) : in_(cp, f.kh)
            let pv = f16 ? in_plain(cp, pack_f16(f.vh)) : in_(cp, f.vh)
            let py = cp |> out_((lead + f.npos + trail) * qd)
            let planes = fixed_array(pq, pk, pv, py)
            let bufs = gather_planes(cp.dev, planes)
            let sizes = gather_planes(cp.bytes, planes)
            let bits = gather_planes(cp.hazard_bit, planes)
            var pc = DaAttnBArgs(npos = uint(f.npos), nh = uint(f.nheads), kvd = uint(kvd), hs = uint(f.hs), kv_mul = uint(f.kv_mul),
                kbase = uint(f.kbase), vbase = uint(f.vbase), w0 = uint(f.w0), scale = scale, window = uint(window), cap = cap,
                qhs = gated ? uint(2 * f.hs) : 0u, gated = gated ? 1u : 0u, row0 = uint(lead), ring = uint(ring))
            let wgs = at_attn_tile_wgs(int64(f.nheads), int64(f.npos), int64(tile))
            cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                if (stamp == DAB_B) {
                    var sc = set_da_attn_b_cls(bufs, sizes, bits)
                    enc_da_attn_b_cls(raw2, h2, sc, pc, wgs)
                } elif (stamp == DAB_BW) {
                    var sc = set_da_attn_bw_cls(bufs, sizes, bits)
                    enc_da_attn_bw_cls(raw2, h2, sc, pc, wgs)
                } elif (stamp == DAB_H128) {
                    var sc = set_da_attn_b_h128_cls(bufs, sizes, bits)
                    enc_da_attn_b_h128_cls(raw2, h2, sc, pc, wgs)
                } elif (stamp == DAB_B_F16) {
                    var sc = set_da_attn_b_f16_cls(bufs, sizes, bits)
                    enc_da_attn_b_f16_cls(raw2, h2, sc, pc, wgs)
                } elif (stamp == DAB_BW_F16) {
                    var sc = set_da_attn_bw_f16_cls(bufs, sizes, bits)
                    enc_da_attn_bw_f16_cls(raw2, h2, sc, pc, wgs)
                } else {
                    var sc = set_da_attn_b_h128_f16_cls(bufs, sizes, bits)
                    enc_da_attn_b_h128_f16_cls(raw2, h2, sc, pc, wgs)
                }
            }
            y <- cp |> plane_run(py) // nolint:PERF030,LINT019 - fresh; Vulkan cell runs once
        }
    }
    return <- y
}

//! the batched decode attention at a row base past zero on the three stamps with a row-base expression of their own - the 8-row
//! tile, the wide-head tile and the h128 coopmat tile: the rows sit three rows into the q and out planes behind poison, the lead
//! rows of the out plane stay at the sentinel and the rows read the oracle's
[test(description = "The 8-row, wide and h128 batched decode attention tiles at a row base three rows in match the CPU oracle, the lead rows and the two trailing segment rows left at their NaN sentinel")]
def test_vkd_da_attn_b_row0(t0 : T?) {
    t0 |> run("da_attn_b at a row base: the lead rows untouched, the rows from row0 the CPU oracle's") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!ensure_da_attn_b_cls()) {
                t |> skip("da_attn_b class declined on this device (workgroup cap)")
                return
            }
            let lead = 3
            let trail = 2   //! the rows of a segment behind this one: the tile's padded store must stop at the segment's last row
            for (stamp in fixed_array(DAB_B, DAB_BW, DAB_H128)) {
                let tag = stamp == DAB_BW ? "da_attn_bw" : (stamp == DAB_H128 ? "da_attn_b_h128" : "da_attn_b")
                if (stamp == DAB_BW && !ensure_da_attn_bw_cls()) {
                    t |> skip("{tag} declined on this device (workgroup cap)")
                    continue
                }
                if (stamp == DAB_H128 && !h128_twin_on()) {
                    t |> skip("{tag}: the h128 twin serves on a coopmat device at subgroup 32 alone")
                    continue
                }
                verify(stamp != DAB_H128 || ensure_da_attn_b_h128_cls(), "the h128 class rail must engage on a coopmat device")
                let wide = stamp == DAB_BW   //! the gemma-4 global heads' shape and score scale on the wide tile, the 128-head shape on the others
                let scale = wide ? 1.0 : 0.125
                var f <- wide ? da_attn_b_fix(13, 4, 4, 512, 32, 64, 160, 0.005, 0.18, 0.003, 0.14, false) : da_attn_b_fix(13, 4, 2, 128, 32, 64, 160, 0.05, 1.8, 0.03, 1.4, false)
                let qd = f.nheads * f.hs
                var inscope y_full <- da_attn_b_run(f, stamp, scale, 0.0, 0, lead, trail)
                var inscope y_ref <- da_attn_b_ref(f, scale, 0, 0.0)
                var lead_moved = 0
                var lead_first = -1
                for (i in range(lead * qd)) {
                    if (unsafe(reinterpret<uint>(y_full[i])) != NAN_SENTINEL_BITS) {
                        lead_first = lead_first < 0 ? i : lead_first
                        lead_moved++
                    }
                }
                t |> equal(lead_moved, 0, "{tag}: the {lead} lead rows under the row base stay at the sentinel ({lead_moved} elements written, the first at {lead_first})")
                var trail_moved = 0
                var trail_first = -1
                for (i in range((lead + f.npos) * qd, (lead + f.npos + trail) * qd)) {
                    if (unsafe(reinterpret<uint>(y_full[i])) != NAN_SENTINEL_BITS) {
                        trail_first = trail_first < 0 ? i : trail_first
                        trail_moved++
                    }
                }
                t |> equal(trail_moved, 0, "{tag}: the {trail} rows past the segment stay at the sentinel ({trail_moved} elements written, the first at {trail_first})")
                var inscope y_cls <- [for (i in range(f.npos * qd)); y_full[lead * qd + i]]
                check_rows(t, "{tag} at row0 {lead} against the CPU oracle", y_cls, y_ref, stamp == DAB_H128 ? cm_bar(y_ref) : BAR_APPROX_CTRL, qd, f.hs)
                delete f
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The 8-row batched decode attention over offset mirrors matches the CPU oracle within 2e-3 at heads 32, 128 and 256 on a partial tile, and under a 4.0 softcap that moves the uncapped rows")]
def test_vkd_da_attn_b(t0 : T?) {
    t0 |> run("batched decode attention class kernel == the CPU oracle (mirror offsets)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!ensure_da_attn_b_cls()) {
                t |> skip("da_attn_b class declined on this device (workgroup cap)")
                return
            }
            let scale = 0.125
            for (hs in [32, 128, 256]) {   // dpl 1 / 4 / 8 — every guarded accumulator arm
                //! 13 rows: a partial 8-tile, q0 = 8 has 5 valid rows - the row masks run; w0 32: kend crosses the 32-position K
                //! tile, the alpha rescale runs; the mirrors' word offsets 64 / 160 - the offset plumbing must survive the port
                var f <- da_attn_b_fix(13, 4, 2, hs, 32, 64, 160, 0.05, 1.8, 0.03, 1.4, false)
                let n = length(f.qh)
                var inscope y_cls <- da_attn_b_run(f, DAB_B, scale, 0.0, 0)
                var inscope y_ref <- da_attn_b_ref(f, scale, 0, 0.0)
                let bad = mismatch_approx(y_cls, y_ref)
                t |> success(bad == 0, "da_attn_b hs {hs} matches the CPU oracle ({bad} of {n} off)")
                // the softcap arm (gemma-2): the same tile under a cap the scaled scores overrun
                let cap = 4.0
                var inscope y_cap <- da_attn_b_run(f, DAB_B, scale, cap, 0)
                let moved = mismatch_approx(y_cap, y_ref)
                t |> success(moved > 0, "control: the {cap} cap moves the uncapped rows ({moved} of {n})")
                var inscope y_ref_cap <- da_attn_b_ref(f, scale, 0, cap)
                let badc = mismatch_approx(y_cap, y_ref_cap)
                t |> success(badc == 0, "da_attn_b hs {hs} under a {cap} softcap matches the CPU oracle ({badc} of {n} off)")
                delete f
                delete y_ref
                delete y_cls
                delete y_cap
                delete y_ref_cap
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

// the wide-head twin (heads past 256): the 4-row q tile over 16-position K/V stages, at 384 (the
// guarded eighth dim lane) and 512, with the window mask on the long arm
[test(description = "The wide-head batched decode attention at heads 384 and 512 over offset mirrors matches the CPU oracle within 2e-3, one arm under a 24-position window, its f16-mirror twin beside every arm")]
def test_vkd_da_attn_bw(t0 : T?) {
    t0 |> run("wide-head batched decode attention class kernel == the CPU oracle (mirror offsets, the window)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!ensure_da_attn_bw_cls()) {
                t |> skip("da_attn_bw class declined on this device (workgroup cap)")
                return
            }
            if (!ensure_da_attn_bw_f16_cls()) {
                t |> skip("da_attn_bw_f16 class declined on this device (workgroup cap) - the f16-mirror arms")
            }
            let scale = 1.0     // the gemma-4 score scale
            let f16_on = ensure_da_attn_bw_f16_cls()   //! the f16-mirror twin (the gemma-4 global heads on the f16 mirror) runs beside every arm
            for (arm in range(4)) {
                let hs = arm == 0 ? 384 : 512
                let npos = arm >= 2 ? 120 : 13    //! 13: a partial 4-tile and a stage crossing; 120: thirty 4-tiles over a 620-position mirror (the second prefill window's shape)
                let w0 = arm >= 2 ? 500 : 32
                let window = arm == 3 ? 24 : 0    //! the last arm slides: every row sees the 24 positions up to its own
                //! four heads over one kv head, the gemma-4 global layers' shape; the mirrors' word offsets 64 / 160
                var f <- da_attn_b_fix(npos, 4, 4, hs, w0, 64, 160, 0.005, 0.18, 0.003, 0.14, false)
                var inscope y_cls <- da_attn_b_run(f, DAB_BW, scale, 0.0, window)
                var inscope y_ref <- da_attn_b_ref(f, scale, window, 0.0)
                let bad = mismatch_approx(y_cls, y_ref)
                t |> success(bad == 0, "da_attn_bw hs {hs} npos {npos} window {window} matches the CPU oracle ({bad} of {length(y_ref)} off)")
                y_ref[0] += 0.5
                t |> success(mismatch_approx(y_cls, y_ref) > 0, "da_attn_bw hs {hs} npos {npos} window {window}: the bar reds a poisoned oracle element")
                if (f16_on) {
                    var f16 <- da_attn_b_fix(npos, 4, 4, hs, w0, 64, 160, 0.005, 0.18, 0.003, 0.14, true)
                    var inscope y16 <- da_attn_b_run(f16, DAB_BW_F16, scale, 0.0, window)
                    var inscope y16_ref <- da_attn_b_ref(f16, scale, window, 0.0)
                    check_rows(t, "da_attn_bw_f16 hs {hs} npos {npos} window {window} against the CPU oracle", y16, y16_ref, BAR_APPROX_CTRL, 4 * hs, hs)
                    delete f16
                    delete y16
                    delete y16_ref
                }
                delete f
                delete y_ref
                delete y_cls
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the chunked prefill tiles over a sliding layer's ring: 120 rows at w0 500 under a 40-position window over a 192-row ring (the
//! window's keys across the slots' wrap), each stamp against the CPU oracle over the flat rows, the same rows read a position a row
//! (`ring` 0) missing it as the control
[test(description = "The 8-row, wide and h128 chunked attention tiles reading a 192-row ring under a 40-position window match the oracle over flat positions, and the same rows read a position a row miss it")]
def test_vkd_da_attn_b_ring(t0 : T?) {
    t0 |> run("the chunked attention tiles read a sliding layer's ring == the CPU oracle over the positions") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!(ensure_da_attn_b_cls() && ensure_da_attn_bw_cls())) {
                t |> skip("da_attn_b classes declined on this device (workgroup cap)")
                return
            }
            for (stamp in fixed_array(DAB_B, DAB_BW, DAB_H128)) {
                if (stamp == DAB_H128 && !h128_twin_on()) {
                    t |> skip("da_attn_b_h128: the h128 twin serves on a coopmat device at subgroup 32 alone")
                    continue
                }
                verify(stamp != DAB_H128 || ensure_da_attn_b_h128_cls(), "the h128 class rail must engage on a coopmat device")
                let wide = stamp == DAB_BW
                let tag = wide ? "da_attn_bw" : (stamp == DAB_H128 ? "da_attn_b_h128" : "da_attn_b")
                let scale = wide ? 1.0 : 0.125
                var f <- wide ? da_attn_b_fix(120, 4, 4, 512, 500, 64, 160, 0.005, 0.18, 0.003, 0.14, false) : da_attn_b_fix(120, 4, 2, 128, 500, 64, 160, 0.05, 1.8, 0.03, 1.4, false)
                var g := f   //! `f`'s K and V mirrors as rings of 192 rows past their bases
                let kvd = (f.nheads / f.kv_mul) * f.hs
                g.kh <- ring_laid_rows(f.kh, 1, f.w0 + f.npos, f.w0 + f.npos, kvd, 192, f.kbase, 0.0)
                g.vh <- ring_laid_rows(f.vh, 1, f.w0 + f.npos, f.w0 + f.npos, kvd, 192, f.vbase, 0.0)
                var inscope y <- da_attn_b_run(g, stamp, scale, 0.0, 40, 0, 0, 192)
                var inscope y_ref <- da_attn_b_ref(f, scale, 40, 0.0)
                let bar = stamp == DAB_H128 ? cm_bar(y_ref) : BAR_APPROX_CTRL
                check_rows(t, "{tag} over a 192-row ring, a 40-position window, against the CPU oracle", y, y_ref, bar, 4 * f.hs, f.hs)
                var inscope y_flat <- da_attn_b_run(g, stamp, scale, 0.0, 40)
                t |> success(check_count(y_flat, y_ref, bar) > 0, "{tag} control: the ring's rows read a position a row miss the oracle")
                delete f
                delete g
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The h128 coopmat attention tile matches the CPU oracle at the coopmat bar over two q tiles, and under a 40-key window, a 0.5 softcap and both, the unmasked uncapped oracle missing each")]
def test_vkd_da_attn_b_h128(t0 : T?) {
    t0 |> run("h128 coopmat attention class kernel == the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!ensure_da_attn_b_cls()) {   // probe via the NON-coopmat twin — a cm pipeline build
                t |> skip("da_attn_b class declined on this device (workgroup cap)")   // on a no-coopmat device panics, not feints
                return
            }
            if (!h128_twin_on()) {
                t |> skip("the h128 twin serves on a coopmat device at subgroup 32 alone")
                return
            }
            verify(ensure_da_attn_b_h128_cls(), "the h128 class rail must engage on a coopmat device")
            let scale = 0.125
            var f <- da_attn_b_fix(45, 4, 2, 128, 32, 64, 160, 0.05, 1.8, 0.03, 1.4, false)   // 45 rows, two q tiles: the second has 13 valid rows - the row masks run
            var y_cls <- da_attn_b_run(f, DAB_H128, scale, 0.0, 0)
            // the h128 twin stages q/K/V through f16 pairs for the MMAs — floor-barred like the
            // cm GEMMs (softmax weights bound the V fold, so the peak floor is generous enough)
            var y_ref <- da_attn_b_ref(f, scale, 0, 0.0)
            check_rows(t, "da_attn_b_h128 against the CPU oracle", y_cls, y_ref, cm_bar(y_ref), 4 * 128, 128)
            delete f
            delete y_ref
            delete y_cls
            //! a sliding window and the logit softcap, alone and together, over 120 rows at w0 500: the plain oracle misses each arm
            for (arm in range(3)) {
                let window = arm == 1 ? 0 : 40
                let cap = arm == 0 ? 0.0 : 0.5
                var fw <- da_attn_b_fix(120, 4, 2, 128, 500, 64, 160, 0.05, 1.8, 0.03, 1.4, false)
                var inscope yw <- da_attn_b_run(fw, DAB_H128, scale, cap, window)
                var inscope yw_ref <- da_attn_b_ref(fw, scale, window, cap)
                let tag = "da_attn_b_h128 window {window} cap {cap}"
                check_rows(t, "{tag} against the CPU oracle", yw, yw_ref, cm_bar(yw_ref), 4 * 128, 128)
                var inscope yw_plain <- da_attn_b_ref(fw, scale, 0, 0.0)
                t |> success(check_count(yw, yw_plain, cm_bar(yw_plain)) > 0, "{tag}: the unmasked, uncapped oracle misses the kernel")
                delete fw
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! one gated chunked-attention arm: q read at the head's [q | gate] stride, the output under the sigmoid of the gate half -
//! the gated oracle matches, the ungated one misses, the bar reds a poisoned element
//! `bar_of` reads the bar off the oracle rows: a stamp staging q/K/V through halves takes `cm_bar`, the f32 stamps a fixed bar
def private da_attn_b_gated_arm(t : T?; tag : string; stamp, npos, kv_mul, hs, w0 : int; qm, qa, km, ka : float; bar_of : block<(want : array<float>) : Bar>) {
    var f <- da_attn_b_fix(npos, 4, kv_mul, hs, w0, 64, 160, qm, qa, km, ka, dab_f16(stamp))
    f.gate <- [for (i in range(length(f.qh))); float((i * 29) % 61) * 0.08 - 2.4]
    let scale = hs > 256 ? 1.0 : 0.125
    var y_cls <- da_attn_b_run(f, stamp, scale, 0.0, 0)
    var y_ref <- da_attn_b_ref(f, scale, 0, 0.0)
    let bar = invoke(bar_of, y_ref)
    check_rows(t, tag, y_cls, y_ref, bar, 4 * hs, hs)
    delete f.gate
    var y_plain <- da_attn_b_ref(f, scale, 0, 0.0)
    t |> success(check_count(y_cls, y_plain, bar) > 0, "{tag}: the gate moves the output (the ungated oracle misses the kernel)")
    delete f
    delete y_cls
    delete y_ref
    delete y_plain
}

[test(description = "Gated chunked attention, q at the head [q | gate] stride and the output under the gate sigmoid, matches the gated oracle on the 8-row, wide, wide-f16 and h128 tiles while the ungated oracle misses")]
def test_vkd_da_attn_b_gated(t0 : T?) {
    t0 |> run("gated chunked attention == the gated CPU oracle on the 8-row, wide and h128 stamps") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!(ensure_da_attn_b_cls() && ensure_da_attn_bw_cls())) {
                t |> skip("da_attn_b classes declined on this device (workgroup cap)")
                return
            }
            da_attn_b_gated_arm(t, "da_attn_b gated hs 128", DAB_B, 13, 2, 128, 32, 0.05, 1.8, 0.03, 1.4) $(want : array<float>) : Bar {
                return BAR_APPROX
            }
            da_attn_b_gated_arm(t, "da_attn_bw gated hs 512", DAB_BW, 13, 4, 512, 32, 0.005, 0.18, 0.003, 0.14) $(want : array<float>) : Bar {
                return BAR_APPROX
            }
            if (ensure_da_attn_bw_f16_cls()) {
                da_attn_b_gated_arm(t, "da_attn_bw_f16 gated hs 512", DAB_BW_F16, 13, 4, 512, 32, 0.005, 0.18, 0.003, 0.14) $(want : array<float>) : Bar {
                    return BAR_APPROX_CTRL
                }
            } else {
                t |> skip("da_attn_bw_f16 class declined on this device (workgroup cap) - the f16 gated arm")
            }
            if (!h128_twin_on()) {
                t |> skip("the h128 twin serves on a coopmat device at subgroup 32 alone - the h128 gated arm")
                return
            }
            if (!ensure_da_attn_b_h128_cls()) {
                t |> failure("the h128 class rail must engage on a coopmat device")
                return
            }
            da_attn_b_gated_arm(t, "da_attn_b_h128 gated", DAB_H128, 45, 2, 128, 32, 0.05, 1.8, 0.03, 1.4) $(want : array<float>) : Bar {
                return cm_bar(want)   //! the h128 stamp stages q/K/V through f16 pairs for its MMAs
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

// f32 -> f16 rows for upload (the session/mirror codec form)
def private pack_f16(src : array<float>) : array<float16> {
    var out : array<float16>
    out |> resize(length(src))
    for (s, o in src, out) {
        o = float16(s)
    }
    return <- out
}

[test(description = "The f16-mirror reader stamps match the CPU oracle: decode attention on every codec arm path and heads 64 to 512 at 1e-4 relative, the batched tile within 2e-3, the h128 coopmat twin at the coopmat bar")]
def test_vkd_kv16_readers(t0 : T?) {
    t0 |> run("f16-mirror reader instances == the CPU oracle (da_attn / da_attn_b / h128)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!(da_attn_stamps_ensure(KVDtype.f16) && ensure_da_attn_b_f16_cls())) {
                t |> skip("f16 attention classes declined on this device")
                return
            }
            // --- da_attn_f16: hs 64 the scalar head, 256 the one-word lane, 512 the two-word lane ---
            codec_attn_arms(t, KVDtype.f16)
            for (hs in [64, 256, 512]) {
                codec_attn_arm(t, CodecAttn(kv = KVDtype.f16, hs = hs, nheads = 4, kv_mul = 2, g4_twin = true))
            }
            // --- da_attn_b_f16: batched window over f16 mirrors (dpl 1 and 8 arms) ---
            for (hs in [32, 256]) {
                var f <- da_attn_b_fix(13, 4, 2, hs, 32, 64, 160, 0.05, 1.8, 0.03, 1.4, true)
                var inscope y_cls <- da_attn_b_run(f, DAB_B_F16, 0.125, 0.0, 0)
                var inscope y_ref <- da_attn_b_ref(f, 0.125, 0, 0.0)
                check_rows(t, "da_attn_b_f16 hs {hs} against the CPU oracle", y_cls, y_ref, BAR_APPROX_CTRL, 4 * hs, hs)
                delete f
                delete y_ref
                delete y_cls
            }
            // --- da_attn_b_h128_f16: the coopmat twin over f16 mirrors ---
            if (h128_twin_on()) {
                verify(ensure_da_attn_b_h128_f16_cls(), "the h128 f16 class rail must engage on a coopmat device")
                var f <- da_attn_b_fix(45, 4, 2, 128, 32, 64, 160, 0.05, 1.8, 0.03, 1.4, true)
                var y_cls <- da_attn_b_run(f, DAB_H128_F16, 0.125, 0.0, 0)
                var y_ref <- da_attn_b_ref(f, 0.125, 0, 0.0)
                check_rows(t, "da_attn_b_h128_f16 against the CPU oracle", y_cls, y_ref, cm_bar(y_ref), 4 * 128, 128)
                delete f
                delete y_ref
                delete y_cls
            } else {
                t |> skip("the h128 twin serves on a coopmat device at subgroup 32 alone - the h128 f16 arm")
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}
