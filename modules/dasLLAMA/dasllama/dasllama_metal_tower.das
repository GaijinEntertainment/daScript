options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_metal_tower shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require math
require dasllama/dasllama_env
require dasllama/dasllama_common
require dasllama/dasllama_math   // ensure_length - the tower scratch sizing
require dasllama/dasllama_metal_shapes
require dasllama/dasllama_gemma4uv
require dasllama/dasllama_gemma4v   // Gemma4vTower/Gemma4vState — the ViT block loop
require dasllama/dasllama_gemma3v   // Gemma3vTower/Gemma3vState — the SigLIP block loop
require dasllama/dasllama_qwen3v   // Qwen3vTower/Qwen3vState — the qwen3vl ViT block loop (+ deepstack stashes)
require dasllama/dasllama_qwen25v   // Qwen25vTower/Qwen25vState — the window-attention ViT block loop
require dasllama/dasllama_audio   // AudioTower/EncoderState — the whisper-class block loop
require dasllama/dasllama_qwen3a   // Qwen3aTower — the conv2d frontend hook
require dasllama/dasllama_gemma4a   // Gemma4aEncoder/Gemma4aState — the Conformer block loop
require dasllama/dasllama_canary    // CanaryEncoder/CanaryState — the FastConformer block loop
require dasllama/dasllama_parakeet  // ParakeetModel/ParakeetState — the same chain, parakeet's blob layout
require daslib/cmp   // cmp_by: the q8 slab's regions in offset order
require daslib/algorithm   // lower_bound: a GEMM record's region and seat by its offset
require dasllama/dasllama_gigaam
require dasllama/dasllama_gigaam_zap   // GigaamZap, ZapAct: the Zapformer's record and its activation
require dasllama/dasllama_vad   // VadModel/VadState - the silero VAD seat
require dasllama/dasllama_styletts2
require dasllama/dasllama_pocket
require dasllama/dasllama_kqformat
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema   // Q8_BLOCK_ELEMS, Q8_QPB, Q8_SPB - the q8 blob's block shape
require dasllama/dasllama_layout   // metal_kq_scale_form - the kq lane's scale planes in the Metal form
require daslib/apply
require dasllama/dasllama_tower   // Clamp — the calibration record the gemma4a sites carry
require dasllama/dasllama_tower_image   // cpu_flavor_pinned: a CPU-home run declines every seat
require metal/das_metal_boost
require dasllama/dasllama_metal_common
require dasllama/dasllama_gpu_math   // the row stamps' activation codes
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_sites   // the stored-plane and conv tile ladders the shared driver's Metal sites dispatch too
require dasllama/dasllama_metal_prefill   // pf_enc_bf16_mm + the attention trio — the crowned builders
require dasllama/dasllama_tower_chains_zap   // the Zapformer's GEMM records, front slabs and seats, and its chain body: its Metal image and seat
require dasllama/dasllama_tower_chains_fc   // tower_fc_kq_fmts_piece, TowerFcSeat: the chain body's kq lane words
require dasllama/dasllama_gpu_rail   // TowerBuf, rail_seat: the Zapformer seat's planes
require dasllama/dasllama_metal_rail   // MtRail, mtl_rail_shot: the Zapformer seat's rail
require dasllama/dasllama_metal_classes_tower   // the tower stamps the Zapformer's chain body dispatches on the Metal rail
require dasllama/dasllama_gpu_tier   // TILE_READ_SLACK: the Zapformer's f16 feed's read slack

// The tower/embedder Metal driver: feed-forward encodes with no session and no mirror - one shot a
// call, the Pocket frame loop's per-voice device K/V slot the one state kept across calls. Serves the
// vision and audio block loops, the StyleTTS2 synthesis and the Pocket TTS codec and frame loop.
// Declines by its hook's refusal value (false, or a count below zero); under the Metal mode every decline
// panics naming its reason. Engage evidence is counter deltas (metal_tower_stats), never "the model ran".

var private g_tw_failed = false
var private g_tw_pool : MetalBufferPool
var private g_tw_env_tower_flash = true
var private g_tw_ones : MetalBuffer?      // [TW_ONES_DIM] ones — the weightless-rms weight bind
let private TW_ONES_DIM = 8192

//! Engage/decline counters (the counts live in dasllama_metal_common, the counting home);
//! `blocks` = transformer blocks run (n_layer per whisper-class encode; 0 for gemma4uv).
//! Model-level gates assert DELTAS on these.
def metal_tower_stats : tuple<encodes : int64; rows : int64; blocks : int64; convs : int64; declines : int64> {
    return (encodes = g_tower_encodes, rows = g_tower_rows, blocks = g_tower_blocks,
        convs = g_tower_convs, declines = g_tower_declines.total)
}

//! The declines-by-reason table (a copy), keyed by `MetalTowerDecline` value names.
def metal_tower_declines : table<string; int64> => <- clone_to_move(g_tower_declines.by_reason)


def get_metal_tower_flash : bool => g_tw_env_tower_flash

//! The tower-flash route's A/B seat (DASLLAMA_METAL_TOWER_FLASH's in-process twin).
def set_metal_tower_flash(on : bool) {
    g_tw_env_tower_flash = on
}

//! Encodes whose block/merger GEMMs rode the f16-W shadow route — the engage witness.
def metal_tower_f16_encodes() : int64 => g_tower_f16_encodes

//! whisper-preprocessor mels (Qwen3-ASR's, the chat towers' chunked one) the device served
def metal_tower_mel_encodes() : int64 => g_tower_mels

//! whisper-class encodes whose projector tail ran on the device behind the blocks, and qwen3a projector passes on the device
def metal_tower_tail_encodes() : int64 => g_tower_tail_encodes

//! the vision q8 slab sits on the device (a q8 vision tower attached it; a weight drop or the shutdown frees it)
def metal_tower_vis_slab_live() : bool => g_tw_q8_vis.buf != null

[cold_path]   // the decline leg IS the fall-off-the-GPU path; its bookkeeping is not hot
def private tw_decline(why : MetalTowerDecline) : bool {
    note_decline(g_tower_declines, "tower", "{why}")
    return false
}

//! a whole-encode seat's first gates, each decline counted: a CPU-home run, a model not the Metal-flavored image (`dev`); every lane a Metal image carries serves
def private tw_seat_gate(dev : TowerDev) : bool {
    return tw_decline(MetalTowerDecline.flavor) if (cpu_flavor_pinned() || dev != TowerDev.metal)
    return true
}

//! Release the tower's own GPU objects (the ones buffer + the scratch pool) — the tests'
//! leak-gate rail, beside metal_decode_shutdown. The borrowed and registry PSOs are owned by
//! their homes; lazily re-initializes on the next served encode.
def metal_tower_shutdown {
    residency_reset()   // the set references pooled buffers the drain below releases
    tw_weights_drop()
    release_handle(g_tw_ones)
    pool_drain(g_tw_pool)
    g_tw_failed = false
}

//! this context's tower down at its end, as the decode and prefill drivers' `metal_context_shutdown`
[finalize, arch(at="../ARCHITECTURE_GPU_METAL_LIFECYCLE.md#metal-family-lifecycle")]
def private metal_tower_context_shutdown {
    metal_tower_shutdown()
}

[cold_path]   // per-encode bring-up: the registry/prefill inits are latched-flag cheap
def metal_tower_init : bool {
    // the registry owns the tower PSOs (metal_decode_init compiles them, via the prefill seat)
    if (g_tw_failed || !metal_common_init() || !metal_prefill_pso_init() || g_pso_ln == null) {
        return false
    }
    if (g_tw_ones == null) {
        g_tw_ones = metal_new_buffer(g_dev, uint64(TW_ONES_DIM * 4))
        unsafe {
            var p = reinterpret<float?>(metal_buffer_contents(g_tw_ones))
            for (i in range(TW_ONES_DIM)) {
                p[i] = 1.0
            }
        }
    }
    return true
}

//! the device buffers' pad rows stay zero so the GEMM pins their outputs at 0; the LN and posadd grids cover the logical rows alone
[hot_path, unused_argument(s)]
def private metal_gemma4uv_encode(t : Gemma4uvEmbedder; var s : Gemma4uvState; planes : array<float>; w, h, npos, n_cols : int64; var out : array<float>) : bool {
    return tw_decline(MetalTowerDecline.flavor) if (cpu_flavor_pinned())
    if (t.dev_backend != TowerDev.metal) {
        tw_decline(MetalTowerDecline.flavor)
        panic(own_home_refusal("dasLLAMA metal tower: gemma4uv", "Metal", tower_dev_home_name(t.dev_backend)))
    }
    let unserved = uv_unserved(t)   // per-encode: the device re-arms after any shutdown seat
    if (unserved != MetalTowerDecline.none) {
        tw_decline(unserved)
        panic(uv_refusal(unserved))
    }
    let d = t.n_embd
    residency_flush()   // pin/commit before the first submission (the post-CPU-window slack)
    let mp = round_up(npos, 32l)
    let mapped = t.image_map != null
    var bblob = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.blob, 0l))), uint64(length(t.blob) * 4l), mapped)
    var bx0 = pool_acquire_pinned(g_tw_pool, g_dev, uint64(mp * t.patch_dim * 4l))
    var bx1 = pool_acquire_pinned(g_tw_pool, g_dev, uint64(mp * d * 4l))
    var bout = pool_acquire_pinned(g_tw_pool, g_dev, uint64(mp * t.proj_dim * 4l))
    var bplanes = tw_planes_up(planes, w, h)
    var u_pdim = uniform_u32(uint(t.patch_dim))   // also the patch GEMM's k
    var u_d = uniform_u32(uint(d))                // also the patch GEMM's n and the proj GEMM's k
    var u_nproj = uniform_u32(uint(t.proj_dim))
    var pos2d = GkPosAdd2DArgs(dim = uint(d), ncols = uint(n_cols), pos_entries = uint(t.pos_entries), total = uint(npos * d), tboff = uint(t.pos_w))
    var err = ""
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        tw_patch_im2col(enc, bplanes, bx0, w, t.patch, t.patch_dim, npos, mp, 1.0, 0.0)
        // ln1 over the im2col rows, in place
        enc_ln(enc, bx0, bx0, bblob, gk_ln_args(uint(t.patch_dim), uint(npos), GEMMA4UV_LN_EPS, uint(t.ln1_w), uint(t.ln1_b)), npos)
        // the patch GEMM: per-plane format (gemma-4's shipped mmproj is MIXED)
        if (t.patch_bf16) {
            var bwblob = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wblob, 0l))), uint64(length(t.wblob) * 2l), mapped)
            pf_enc_bf16_mm(enc, bwblob, uint64(t.patch_w * 2l), bx0, bx1, u_pdim, u_d, mp, d, kdim = t.patch_dim)
        } else {
            enc_f32_mm(enc, bblob, uint64(t.patch_w * 4l), bx0, bx1, 0ul, u_pdim, u_d, mp, d)
        }
        tw_bias(enc, bx1, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(t.patch_b), act = BIAS_ACT_NONE))
        enc_ln(enc, bx1, bx1, bblob, gk_ln_args(uint(d), uint(npos), GEMMA4UV_LN_EPS, uint(t.ln2_w), uint(t.ln2_b)), npos)
        enc_posadd2d(enc, bx1, bblob, pos2d, npos * d)
        enc_ln(enc, bx1, bx1, bblob, gk_ln_args(uint(d), uint(npos), GEMMA4UV_LN_EPS, uint(t.ln3_w), uint(t.ln3_b)), npos)
        enc_tw_rms(enc, bx1, bx1, g_tw_ones, gk_rms_args(uint(d), uint(npos), t.rms_eps, 0u), npos)
        if (t.proj_bf16) {
            var bwblob2 = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wblob, 0l))), uint64(length(t.wblob) * 2l), mapped)
            pf_enc_bf16_mm(enc, bwblob2, uint64(t.proj_w * 2l), bx1, bout, u_d, u_nproj, mp, t.proj_dim, kdim = d)
        } else {
            enc_f32_mm(enc, bblob, uint64(t.proj_w * 4l), bx1, bout, 0ul, u_d, u_nproj, mp, t.proj_dim)
        }
    }
    var served = false
    if (ran) {
        unsafe {
            memcpy(addr(out[0]), metal_buffer_contents(bout), uint64(npos * t.proj_dim * 4l))
        }
        g_tower_encodes++
        g_tower_rows += npos
        served = true
    }
    pool_release(g_tw_pool, bx0, uint64(mp * t.patch_dim * 4l))
    pool_release(g_tw_pool, bplanes, tw_planes_bytes(w, h))
    pool_release(g_tw_pool, bx1, uint64(mp * d * 4l))
    pool_release(g_tw_pool, bout, uint64(mp * t.proj_dim * 4l))
    pool_release(g_upool, u_pdim, 4ul)
    pool_release(g_upool, u_d, 4ul)
    pool_release(g_upool, u_nproj, 4ul)
    if (!served) {
        tw_decline(MetalTowerDecline.gpu_error)
        panic(uv_refusal(MetalTowerDecline.gpu_error))
    }
    return true
}

//! what keeps the gemma4uv chain from serving `t`: the geometry (`shape`) or the device (`device`); `none` where nothing does
def private uv_unserved(t : Gemma4uvEmbedder) : MetalTowerDecline {
    let d = t.n_embd
    if (d % 64l != 0l || t.proj_dim % 64l != 0l || t.patch_dim % 32l != 0l || d % 32l != 0l
            || d > int64(TW_ONES_DIM) || t.patch_w % 4l != 0l || t.proj_w % 8l != 0l || t.pos_w % 4l != 0l) {
        return MetalTowerDecline.shape
    }
    return metal_tower_init() ? MetalTowerDecline.none : MetalTowerDecline.device
}

//! the refusal of an embedder the Metal chain cannot serve, naming `why`
def private uv_refusal(why : MetalTowerDecline) : string
    => "dasLLAMA metal tower: gemma4uv is asked on the Metal home and the chain cannot serve it ({why}); it never falls to the CPU"

//! The gemma4uv load gate (`register_gemma4uv_gpu_gate`): the CPU home asks nothing, else the refusal of what the chain cannot serve
def private metal_gemma4uv_load_why(t : Gemma4uvEmbedder) : string {
    return "" if (cpu_flavor_pinned())
    let why = uv_unserved(t)
    return why == MetalTowerDecline.none ? "" : uv_refusal(why)
}

var private g_tw_q8 : St2SlabBase            //!< the served whisper-class tower's q8 GEMM planes as one device blob, resident until the weights drop
var private @exact_size g_tw_q8_boffs : array<uint64>    //!< a layer's regions in that blob, TW_Q8_MATS a layer: q, k, v, o, fc1, fc2
var private g_tw_q8_conv2 = 0ul              //!< the stem's second conv in that blob
let private TW_Q8_MATS = 6l
let private TW_Q8_VIS_SITES = 6l   //! a vision block's q8 regions a layer: q, k, v, o, up, down (qwen3v's fused qkv split in three)
let private TW_Q8_BLOCK_BYTES = Q8_QPB + Q8_SPB

var private g_tw_q8_vis : St2SlabBase            //!< the served vision tower's q8 block GEMM planes as one device blob, beside the audio one
var private @exact_size g_tw_q8_vis_boffs : array<uint64>    //!< its regions' byte offsets, the family's count a layer

var private g_tw_bake_src = TowerSrc()   //! a source-form bake runs (`#tower-dev-block`): the slabs take its GEMMs as the file holds them

//! the running bake's q8 slab key: its source form's quants and halfword scales (`g_tw_bake_src`)
def private tw_src_key() : uint64 {
    let q = g_tw_bake_src.q
    let s16 = g_tw_bake_src.s16
    return hash_combine64(hash_combine64(intptr(plane_at(q, 0l)), uint64(q.n)), hash_combine64(intptr(plane_at(s16, 0l)), uint64(s16.n)))
}

//! a Metal image's device block by identity: its bytes' address and length - the key its bound slabs carry
def private tw_dev_key(dev : PlaneU8) : uint64 => hash_combine64(intptr(plane_at(dev, 0l)), uint64(dev.n))

//! the vision chains' q8 guard: an f32 tower needs no slab, a q8 one its Metal image's piece bound (once an image)
def private tw_q8_vis_ready(t : auto(TT)) : bool {
    return true if (!t.q8)
    return t.dev_backend == TowerDev.metal && (st2_slab_current(g_tw_q8_vis, tw_dev_key(t.dev)) || tw_vis_dev_bind(t))
}

let private TW_VIS_Q8_PIECE = "mt.vis.q8"            //! a vision tower's q8 block GEMM slab in a Metal device block
let private TW_VIS_Q8_OFFS_PIECE = "mt.vis.q8.offs"  //! ... its regions' byte offsets, a word each

//! a Metal-flavored vision tower's q8 slab wrapping its piece, the region offsets read back from theirs (`#tower-dev-block`)
[cold_path]
def private tw_vis_dev_bind(t : auto(TT)) : bool {
    let key = tw_dev_key(t.dev)
    st2_slab_free(g_tw_q8_vis)
    var q8 = tw_dev_buffer(t.dev, t.devplan, TW_VIS_Q8_PIECE, t.image_map != null)
    return false if (q8 == null)
    g_tw_q8_vis = St2SlabBase(buf = q8, key = key, borrowed = true)
    var inscope offs <- tw_dev_words(t.dev, t.devplan, TW_VIS_Q8_OFFS_PIECE)
    g_tw_q8_vis_boffs |> reserve_resize(long_length(offs))
    for (bo, o in g_tw_q8_vis_boffs, offs) {
        bo = uint64(o)
    }
    return true
}

//! A vision tower's Metal device block (`#tower-dev-block`): the q8 lane's block GEMM slab off the GEMMs' source form `src`, and
//! its offsets; an exact lane's image carries its planes alone, its f16 halfwords (`f16_gemms`) riding the half tensor GEMM
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block"), mint_only(description = "this converts a vision tower's q8 GEMMs into its Metal device block")]
def private metal_vision_bake(t : auto(TT); src : TowerSrc; var b : TowerDevBuild; f16_gemms : bool) : bool {
    return false if (!metal_tower_init())
    static_if (typeinfo has_field<q8>(t)) {
        return tw_vis_q8_bake(t, src, b) if (t.q8)
    }
    return !f16_gemms || tw_half_pick("vision")
}

//! a q8 vision lane's Metal slab off the GEMMs' source form `src`, and its offsets, into the device block
[cold_path, mint_only(description = "this converts a q8 vision lane's GEMMs into its Metal slab and offsets")]
def private tw_vis_q8_bake(t : auto(TT); src : TowerSrc; var b : TowerDevBuild) : bool {
    g_tw_bake_src = src
    let ok = tw_q8_attach_slab(g_tw_q8_vis, g_tw_q8_vis_boffs, tw_q8_regions(t))
    g_tw_bake_src = TowerSrc()
    return false if (!ok)
    tw_dev_put_slab(b, TW_VIS_Q8_PIECE, g_tw_q8_vis)
    var inscope offs <- [for (o in g_tw_q8_vis_boffs); int64(o)]
    tower_dev_put(b, TW_VIS_Q8_OFFS_PIECE, offs)
    st2_slab_free(g_tw_q8_vis)   // the staging the slab was keyed by goes away after the bake
    return true
}

[mint_only(root = true, description = "this mints gemma3v's Metal device block")]
def private metal_gemma3v_bake(t : Gemma3vTower; src : TowerSrc; var b : TowerDevBuild) : bool => metal_vision_bake(t, src, b, g3v_half(t))
[mint_only(root = true, description = "this mints qwen3v's Metal device block")]
def private metal_qwen3v_bake(t : Qwen3vTower; src : TowerSrc; var b : TowerDevBuild) : bool => metal_vision_bake(t, src, b, q3v_half(t) && !t.blk_bf16)
[mint_only(root = true, description = "this mints gemma4v's Metal device block")]
def private metal_gemma4v_bake(t : Gemma4vTower; src : TowerSrc; var b : TowerDevBuild) : bool => metal_vision_bake(t, src, b, false)
[mint_only(root = true, description = "this mints gemma4uv's Metal device block")]
def private metal_gemma4uv_bake(t : Gemma4uvEmbedder; src : TowerSrc; var b : TowerDevBuild) : bool => metal_vision_bake(t, src, b, false)
[mint_only(root = true, description = "this mints qwen25v's Metal device block")]
def private metal_qwen25v_bake(t : Qwen25vTower; src : TowerSrc; var b : TowerDevBuild) : bool => metal_vision_bake(t, src, b, q25v_half(t) && !t.blk_bf16)

//! a GPU home's exact image of a halfword file: its GEMMs are the halfwords in `wblob` and `blob` holds none
def private g3v_half(t : Gemma3vTower) : bool => !t.q8 && length(t.wblob) > 0l
def private q3v_half(t : Qwen3vTower) : bool => !t.q8 && length(t.wblob) > 0l
def private q25v_half(t : Qwen25vTower) : bool => length(t.wblob) > 0l

//! a vision chain's lanes take the Metal flavor: each lane's Metal image, its planes bound as stored
[unused_argument(q8)]
def private metal_vision_serves_model(q8 : bool) : bool => tw_device_up("vision")

var private g_tw_hmm_off_ = false

//! Test seam: the half tensor GEMM read as not compiled (a toolchain without tensor ops); answers the setting it replaced
def set_metal_tower_hmm_off_(on : bool) : bool {
    let was = g_tw_hmm_off_
    g_tw_hmm_off_ = on
    return was
}

//! the half tensor GEMM an f16 lane's halfwords need, compiled (the toolchain's tensor ops)
def private tw_half_ready() : bool => !g_tw_hmm_off_ && pf_hmm_ready()

//! `family`'s exact-lane pick on the half tensor GEMM (`tw_half_ready`), else the load fails naming it - the Metal home
//! never maps the CPU image in its place
def private tw_half_pick(family : string) : bool {
    return tw_half_ready() || tower_flavor_fails(TowerDev.metal, family,
        "the exact lane's halfwords ride the half tensor GEMM, which this box's Metal toolchain did not compile (it carries no tensor ops); the q8 lane serves on this device")
}

//! the Metal home's halfword gate (`register_tower_half_gate`): a halfword image opened on it rides the half tensor GEMM
def private metal_tower_half_gate(dev : TowerDev; family : string) : bool => dev != TowerDev.metal || tw_half_pick(family)

//! the Metal tower device stood up for `family`'s load, else the load fails naming it
def tw_device_up(family : string) : bool
    => tower_flavor_needs(TowerDev.metal, family, metal_tower_init(), "the Metal tower device did not stand up on this device")

//! the lanes `family`'s Metal audio tower image carries: q8 off a q8 slab, the f16 lane on the half tensor GEMM (`tw_half_pick`)
def private metal_tower_lane_ok(family : string; q8 : bool) : bool => tw_device_up(family) && (q8 || tw_half_pick(family))

//! the chat audio towers' Metal flavor pick: the lane
def private metal_audio_tower_serves_model(q8 : bool) : bool => metal_tower_lane_ok("audio tower", q8)

//! qwen3a's Metal flavor pick: the lane and the front's pipelines
def private metal_qwen3a_serves_model(q8 : bool) : bool
    => metal_tower_lane_ok("qwen3a", q8) && tower_flavor_needs(TowerDev.metal, "qwen3a", pf_q3a_front_ready(), "the front's pipelines did not stand up on this device")

//! canary's Metal flavor pick: the lane, the FastConformer block pipelines and the device front's
def private metal_canary_serves_model(q8 : bool) : bool
    => metal_tower_lane_ok("canary", q8) && tower_flavor_needs(TowerDev.metal, "canary", pf_fc_ready(false) && pf_cn_front_ready(), "the block and front pipelines did not stand up on this device")

//! parakeet's Metal flavor pick: the lane, the FastConformer block pipelines on the tap-major taps and the subsample front's
def private metal_parakeet_serves_model(e : ParakeetModel) : bool {
    let lane = e.kq_lane ? tw_device_up("parakeet") && tw_fc_kq_tiles("parakeet") : metal_tower_lane_ok("parakeet", e.q8)
    return lane && tower_flavor_needs(TowerDev.metal, "parakeet", pf_fc_ready(true) && pf_pk_front_ready(), "the block and front pipelines did not stand up on this device")
}

//! gemma4a's Metal flavor pick: the lane, the Conformer block pipelines and the whole-chunk front's
def private metal_gemma4a_serves_model(q8 : bool) : bool
    => metal_tower_lane_ok("gemma4a", q8) && tower_flavor_needs(TowerDev.metal, "gemma4a", pf_g4a_ready() && pf_g4a_front_ready(), "the block and front pipelines did not stand up on this device")

//! a tower's q8 block GEMM slab off the running bake's source form (`g_tw_bake_src`): `regions` as the file's 34-byte blocks at a
//! byte offset each in `boffs`; true where the slab already holds them, false where the bake runs none or the buffer cannot be made
[cold_path, arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains"), mint_only(description = "this converts a tower's q8 GEMM regions off the bake's source form into the Metal 34-byte block slab")]
def private tw_q8_attach_slab(var slab : St2SlabBase; var boffs : array<uint64>; regions : array<Q8Region>) : bool {
    return false if (g_tw_bake_src.q.n == 0l)
    let key = tw_src_key()
    return true if (st2_slab_current(slab, key))
    st2_slab_free(slab)
    var elems = 0l
    for (rg in regions) {
        elems += rg.n * rg.rows
    }
    var @exact_size staging : array<uint8>
    staging |> reserve_resize((elems / Q8_BLOCK_ELEMS) * TW_Q8_BLOCK_BYTES + 16l * long_length(regions))
    boffs |> reserve_resize(long_length(regions))
    var cur = 0ul
    for (i, rg in range64(long_length(regions)), regions) {
        boffs[i] = q8_src_region_append(g_tw_bake_src.q, g_tw_bake_src.s16, rg.woff, rg.n, rg.rows, staging, cur)
    }
    var blob = metal_new_buffer(g_dev, cur)
    if (blob != null) {
        unsafe {
            memcpy(metal_buffer_contents(blob), addr(staging[0]), cur)
        }
        slab.buf = blob
        slab.key = key
        slab.bytes = cur
    }
    delete staging
    return blob != null
}

//! the whisper-class chains' q8 guard: the Metal image's slab bound for the tower (once an image)
def private tw_q8_ready(t : AudioTower) : bool
    => t.dev_backend == TowerDev.metal && (st2_slab_current(g_tw_q8, tw_dev_key(t.dev)) || tw_aud_dev_bind(t))

let private TW_AUD_Q8_PIECE = "mt.aud.q8"            //! a whisper-class tower's q8 slab in a Metal device block
let private TW_AUD_Q8_OFFS_PIECE = "mt.aud.q8.offs"  //! ... its regions' byte offsets, a word each, the stem's second conv last

//! a Metal-flavored whisper-class tower's q8 slab wrapping its piece, the region offsets read back from theirs (`#tower-dev-block`)
[cold_path]
def private tw_aud_dev_bind(t : AudioTower) : bool {
    let key = tw_dev_key(t.dev)
    st2_slab_free(g_tw_q8)
    var q8 = tw_dev_buffer(t.dev, t.devplan, TW_AUD_Q8_PIECE, t.image_map != null)
    return false if (q8 == null)
    g_tw_q8 = St2SlabBase(buf = q8, key = key, borrowed = true)
    var inscope offs <- tw_dev_words(t.dev, t.devplan, TW_AUD_Q8_OFFS_PIECE)
    g_tw_q8_boffs |> reserve_resize(long_length(offs))
    for (bo, o in g_tw_q8_boffs, offs) {
        bo = uint64(o)
    }
    g_tw_q8_conv2 = long_length(offs) > t.n_layer * TW_Q8_MATS ? g_tw_q8_boffs[t.n_layer * TW_Q8_MATS] : 0ul
    return true
}

//! A whisper-class tower's pieces into a Metal device block (`#tower-dev-block`): the q8 slab off the GEMMs' source form `src`
//! (`q` / `s16`) and its offsets on the q8 lane, the stem's first conv padded off `src.rows` where `stem` and its columns pad
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block"), mint_only(description = "this converts a whisper-class tower's source form into a Metal device block")]
def metal_audio_tower_bake_into(t : AudioTower; src : TowerSrc; stem : bool; var b : TowerDevBuild) : bool {
    return false if (!metal_tower_init())
    if (t.d_model % 64l != 0l || t.n_ff % 64l != 0l || (t.d_model / t.n_head) % 64l != 0l) {
        panic("dasLLAMA metal tower: a whisper-class tower's d_model {t.d_model} / n_ff {t.n_ff} / head {t.d_model / t.n_head} is off the Metal chain's 64-wide grid - the Metal home cannot serve it")
    }
    if (t.q8) {
        g_tw_bake_src = TowerSrc(q = src.q, s16 = src.s16)
        var inscope rg <- tw_q8_regions(t)
        let ok = tw_q8_attach_slab(g_tw_q8, g_tw_q8_boffs, rg)
        g_tw_bake_src = TowerSrc()
        return false if (!ok)
        tw_dev_put_slab(b, TW_AUD_Q8_PIECE, g_tw_q8)
        var inscope offs <- [for (o in g_tw_q8_boffs); int64(o)]
        tower_dev_put(b, TW_AUD_Q8_OFFS_PIECE, offs)
        st2_slab_free(g_tw_q8)   // the staging the slab was keyed by goes away after the bake
    }
    let k = 3l * t.n_mel
    let k1 = round_up(k, 32l)
    return true if (!stem || k1 == k || g_tw_conv1_piece_fault)
    return false if (t.conv1_w_off >= 0l || src.rows.n != t.d_model * k)
    var inscope pad : array<float>
    pad |> reserve_resize(t.d_model * k1)
    for (r in range64(t.d_model)) {
        for (c in range64(k1)) {
            pad[r * k1 + c] = c < k ? src.rows[r * k + c] : 0.0
        }
    }
    tower_dev_put(b, AUDIO_CONV1_PIECE, pad)
    return true
}

//! the standalone tower's Metal device block: its pieces, the stem's among them
[cold_path, mint_only(root = true, description = "this mints a standalone audio tower's Metal device block")]
def private metal_audio_tower_bake(t : AudioTower; src : TowerSrc; var b : TowerDevBuild) : bool => metal_audio_tower_bake_into(t, src, true, b)

//! a whisper encoder's Metal chain serves the encoder lane `q8` (`metal_tower_lane_ok`)
def metal_whisper_tower_serves(q8 : bool) : bool => metal_tower_lane_ok("whisper", q8)

//! a whisper-class tower's q8 slab regions: the blocks' TW_Q8_MATS a layer, the stem's second conv, then the projector tail's
//! GEMMs where both sit on the q8 plane (`tw_q8_proj_site`)
def private tw_q8_regions(t : AudioTower) : array<Q8Region> {
    var @exact_size rg : array<Q8Region>
    let d = t.d_model
    rg |> reserve(t.n_layer * TW_Q8_MATS + 3l)
    var recs : Q8Region[int(LN_BLOCK_GEMMS)]
    for (l in range64(t.n_layer)) {
        ln_block_regions(enc_layer_offsets(t, l), d, t.n_ff, recs)
        rg |> push_from(recs)
    }
    rg |> push(Q8Region(woff = t.conv2_w_off, n = 3l * d, rows = d))
    if (tw_q8_proj_dense(t)) {
        if (t.proj_kind == AudioProjKind.qwen2a) {
            rg |> push(Q8Region(woff = t.proj_w_off, n = d, rows = t.proj_dim))
        } else {
            rg |> push(Q8Region(woff = t.proj_w_off, n = d * t.stack_factor, rows = t.mm1_out))
            rg |> push(Q8Region(woff = t.mm2_w_off, n = audio_proj_mid_width(t), rows = t.proj_dim))
        }
    }
    return <- rg
}

//! every projector GEMM of the tower sits on its q8 plane: the compact walk quantizes a GEMM whose contraction is a 32-multiple
def private tw_q8_proj_dense(t : AudioTower) : bool
    => t.proj_dim > 0l && (t.proj_kind == AudioProjKind.qwen2a || ((t.d_model * t.stack_factor) % 32l == 0l && audio_proj_mid_width(t) % 32l == 0l))

//! the q8 slab site of projector GEMM `i` (0 the first, 1 the second), behind the blocks' and the stem's
def private tw_q8_proj_site(t : AudioTower; i : int64) : int64 => t.n_layer * TW_Q8_MATS + 1l + i

//! one block GEMM of a tower chain: region `site` of the q8 slab (the vision one under `vis`, else the whisper-class one) on a q8
//! tower, tw_mm's forms on an f32 one
def private wt_mm(enc : MetalComputeEncoder?; vis, q8 : bool; site : int64; f16w, bf16w : bool; bwh, bblob : MetalBuffer?; welem : int64;
                  bx, bxh, by : MetalBuffer?; bk, bn : MetalBuffer?; rows, nd, kdim : int64; cvt : bool) {
    if (q8) {
        if (bxh != null && cvt) {
            tw_half(enc, bx, bxh, rows * kdim)
        }
        pf_enc_q8_mm(enc, vis ? g_tw_q8_vis.buf : g_tw_q8.buf, vis ? g_tw_q8_vis_boffs[site] : g_tw_q8_boffs[site], bx, bxh, by, bk, bn, rows, nd, kdim)
    } else {
        tw_mm(enc, f16w, bf16w, bwh, bblob, welem, bx, bxh, by, 0ul, bk, bn, rows, nd, kdim, cvt)
    }
}

def private tw_q8_regions(t : Gemma3vTower) : array<Q8Region> => <- gemma3v_all_regions(t)

//! the family's list with the fused qkv region split three ways - q, then k at d x d, v at 2d x d - the chain's three GEMMs
def private tw_q8_regions(t : Qwen3vTower) : array<Q8Region> {
    var @exact_size rg : array<Q8Region>
    let d = t.n_embd
    rg |> reserve(t.n_layer * TW_Q8_VIS_SITES)
    var recs : Q8Region[int(QWEN3V_GEMMS)]
    for (l in range64(t.n_layer)) {
        qwen3v_block_regions(t, l, recs)
        for (g in range64(QWEN3V_GEMMS)) {
            if (g == QWEN3V_GEMM_QKV) {
                for (k in range64(3l)) {
                    rg |> push(Q8Region(woff = recs[g].woff + k * d * d, n = d, rows = d))
                }
            } else {
                rg |> push(recs[g])
            }
        }
    }
    return <- rg
}

def private tw_q8_regions(t : Gemma4vTower) : array<Q8Region> => <- gemma4v_all_regions(t)

// The whisper-class block loop as ONE command buffer; the attention trio rides uend = npos (the
// non-causal uniform span). The mel's spectrum and the projector tail ride their own seats. Pad-row garbage is
// CONTAINED: QK/AV zero k/v rows >= npos, softmax zeroes [uend, np32), pad outputs go unread.
[hot_path, arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane")]
def private metal_tower_blocks(t : AudioTower; var s : EncoderState; npos : int64) : bool
    => metal_tower_blocks_form(t, s, npos, TwForm.blocks)

//! the blocks with the tower's post-norm behind them in the same command buffer: the normed rows land in `s.xb`
[hot_path]
def private metal_tower_blocks_ln_post(t : AudioTower; var s : EncoderState; npos : int64) : bool
    => metal_tower_blocks_form(t, s, npos, TwForm.ln_post)

//! the blocks with the projector tail behind them in the same command buffer where the tail's shapes ride the device (the soft
//! tokens land in `s.out`), the blocks alone where they do not
[hot_path]
def private metal_tower_blocks_tail(t : AudioTower; var s : EncoderState; npos : int64) : TowerTailServed {
    if (tw_tail_shape_ok(t, npos)) {
        return metal_tower_blocks_form(t, s, npos, TwForm.tail) ? TowerTailServed.tail : TowerTailServed.declined
    }
    return metal_tower_blocks_form(t, s, npos, TwForm.blocks) ? TowerTailServed.blocks : TowerTailServed.declined
}

//! what follows the whisper-class block loop in its command buffer
enum private TwForm {
    blocks
    ln_post   // the tower's post-norm: whisper's encoder output
    tail      // the projector tail: the chat towers' soft tokens
}

//! Whether the projector tail rides the device: the tail's kernels compiled, a q8 tower's projector GEMMs in its slab
//! (`tw_q8_proj_dense`), every GEMM on the tiles' lattice (K a multiple of 32, N of 64) and the rms rows inside the ones row.
def private tw_tail_shape_ok(t : AudioTower; npos : int64) : bool {
    return false if (!pf_tw_tail_ready() || npos % 2l != 0l || (t.q8 && !tw_q8_proj_dense(t)))
    if (t.proj_kind == AudioProjKind.qwen2a) {
        return t.d_model % 32l == 0l && t.proj_dim % 64l == 0l
    }
    let m1in = t.d_model * t.stack_factor
    let mm2_in = audio_proj_mid_width(t)
    return m1in % 32l == 0l && t.mm1_out % 64l == 0l && mm2_in % 32l == 0l && t.proj_dim % 64l == 0l
}

//! the projector tail's device rows and uniforms
struct private TwTail {
    rows : int64        //!< soft tokens a chunk
    mpr : int64         //!< `rows` on the GEMM's 32-row lattice
    bin : MetalBuffer?  //!< the first GEMM's input rows, padded to `mpr`
    bhid : MetalBuffer? //!< the MLP projectors' hidden rows
    bgate : MetalBuffer?//!< ultravox: the gated half rows, the second GEMM's input
    bout : MetalBuffer? //!< the soft tokens
    bn1 : MetalBuffer?  //!< ultravox: the pre-norm's weight row
    bn2 : MetalBuffer?  //!< ultravox: the mid-norm's weight row
    bytes_in : uint64
    bytes_hid : uint64
    bytes_gate : uint64
    bytes_out : uint64
    bytes_n1 : uint64
    bytes_n2 : uint64
    u_in : MetalBuffer?
    u_hid : MetalBuffer?
    u_gate : MetalBuffer?
    u_proj : MetalBuffer?
    u_tot : MetalBuffer?
    m1in : int64   //! the first GEMM's input width (the stacked rows)
    half : int64   //! the gated half's width
}

def private tw_tail_make(t : AudioTower; npos : int64) : TwTail {
    let d = t.d_model
    let rows = audio_tokens_per_chunk(t)
    let mpr = round_up(rows, 32l)
    let mlp = t.proj_kind != AudioProjKind.qwen2a
    let uv = t.proj_kind == AudioProjKind.ultravox
    let m1in = mlp ? d * t.stack_factor : d
    let half = t.mm1_out / 2l
    var tl = TwTail(rows = rows, mpr = mpr, m1in = m1in, half = half,
        bytes_in = uint64(max(mpr * m1in, npos * d) * 4l), bytes_hid = uint64(mpr * t.mm1_out * 4l),
        bytes_gate = uint64(mpr * half * 4l), bytes_out = uint64(mpr * t.proj_dim * 4l),
        bytes_n1 = uint64(m1in * 4l), bytes_n2 = uint64(half * 4l))
    tl.bin = pool_acquire_pinned(g_tw_pool, g_dev, tl.bytes_in)
    tl.bout = pool_acquire_pinned(g_tw_pool, g_dev, tl.bytes_out)
    zero_rows(tl.bin, rows, mpr, m1in)   //! the tail's kernels write the live rows alone and the GEMMs read the row pad: the buffers are pooled
    tl.u_in = uniform_u32(uint(m1in))
    tl.u_proj = uniform_u32(uint(t.proj_dim))
    tl.u_tot = uniform_u32(uint(rows * (mlp ? t.mm1_out : t.proj_dim)))
    if (mlp) {
        tl.bhid = pool_acquire_pinned(g_tw_pool, g_dev, tl.bytes_hid)
        tl.u_hid = uniform_u32(uint(t.mm1_out))
    }
    if (uv) {
        tl.bgate = pool_acquire_pinned(g_tw_pool, g_dev, tl.bytes_gate)
        zero_rows(tl.bgate, rows, mpr, half)
        tl.bn1 = pool_acquire_pinned(g_tw_pool, g_dev, tl.bytes_n1)
        tl.bn2 = pool_acquire_pinned(g_tw_pool, g_dev, tl.bytes_n2)
        tl.u_gate = uniform_u32(uint(half))
        unsafe {
            memcpy(metal_buffer_contents(tl.bn1), plane_at(t.fblob, t.normpre_off), tl.bytes_n1)
            memcpy(metal_buffer_contents(tl.bn2), plane_at(t.fblob, t.normmid_off), tl.bytes_n2)
        }
    }
    return tl
}

//! The projector tail behind the blocks, the CPU tail's steps at its widths: `bx` holds the blocks' rows, `bs` is a scratch
//! row plane of the blocks' size; each GEMM on the tower's lane (`wt_mm`: the q8 slab, the halfwords in `bwh` under `f16w`, else
//! the f32 blob), `bxh` the half feed.
[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private tw_tail_body(enc : MetalComputeEncoder?; t : AudioTower; tl : TwTail; f16w : bool; bblob, bwh, bxh, bx, bs : MetalBuffer?; npos : int64) {
    let d = t.d_model
    let rows = tl.rows
    let p1 = tw_q8_proj_site(t, 0l)
    let p2 = tw_q8_proj_site(t, 1l)
    if (t.proj_kind == AudioProjKind.ultravox) {   // post-norm over every position, the stacked rows normed, gated MLP
        let half = t.mm1_out / 2l
        enc_ln(enc, bx, bs, bblob, gk_ln_args(uint(t.d_model), uint(npos), t.eps, uint(t.lnp_w_off), uint(t.lnp_b_off)), npos)
        enc_tw_rms(enc, bs, tl.bin, tl.bn1, gk_rms_args(uint(tl.m1in), uint(rows), ULTRAVOX_NORM_EPS, 0u), rows)
        wt_mm(enc, false, t.q8, p1, f16w, false, bwh, bblob, t.proj_w_off, tl.bin, bxh, tl.bhid, tl.u_in, tl.u_hid, tl.mpr, t.mm1_out, tl.m1in, true)
        enc_tw_swiglu_rows(enc, tl.bhid, tl.bgate, GkGatedRowsArgs(d = uint(half), nelem = uint(rows * half)), rows * half)
        enc_tw_rms(enc, tl.bgate, tl.bgate, tl.bn2, gk_rms_args(uint(tl.half), uint(rows), ULTRAVOX_NORM_EPS, 0u), rows)
        wt_mm(enc, false, t.q8, p2, f16w, false, bwh, bblob, t.mm2_w_off, tl.bgate, bxh, tl.bout, tl.u_gate, tl.u_proj, tl.mpr, t.proj_dim, tl.half, true)
        return
    }
    let tp = npos / 2l   // the pair pool BEFORE the post-norm
    enc_tw_pool2(enc, bx, bs, GkPoolRowsArgs(width = uint(d), total = uint(tp * d)), tp * d)
    enc_ln(enc, bs, tl.bin, bblob, gk_ln_args(uint(t.d_model), uint(tp), t.eps, uint(t.lnp_w_off), uint(t.lnp_b_off)), tp)
    if (t.proj_kind == AudioProjKind.qwen2a) {
        wt_mm(enc, false, t.q8, p1, f16w, false, bwh, bblob, t.proj_w_off, tl.bin, bxh, tl.bout, tl.u_in, tl.u_proj, tl.mpr, t.proj_dim, tl.m1in, true)
        tw_bias(enc, tl.bout, bblob, GkBiasActArgs(d = uint(t.proj_dim), nelem = uint(rows * t.proj_dim), boff = uint(t.proj_b_off), act = BIAS_ACT_NONE))
    } else {   // voxtral: the stacked rows through the GELU MLP
        wt_mm(enc, false, t.q8, p1, f16w, false, bwh, bblob, t.proj_w_off, tl.bin, bxh, tl.bhid, tl.u_in, tl.u_hid, tl.mpr, t.mm1_out, tl.m1in, true)
        tw_act(enc, tl.bhid, GkBiasActArgs(d = 0u, nelem = uint(rows * t.mm1_out), boff = 0u, act = BIAS_ACT_GELU_ERF))
        wt_mm(enc, false, t.q8, p2, f16w, false, bwh, bblob, t.mm2_w_off, tl.bhid, bxh, tl.bout, tl.u_hid, tl.u_proj, tl.mpr, t.proj_dim, t.mm1_out, true)
    }
}

//! the half feed's elements the tail's GEMMs convert: its rows on their lattice by the widest contraction
def private tw_tail_feed(t : AudioTower; tl : TwTail) : int64 => tl.mpr * max(max(tl.m1in, t.mm1_out), tl.half)

//! the tail's soft tokens into `s.out` where the command buffer ran; the tail's buffers released
def private tw_tail_land(t : AudioTower; var tl : TwTail; ran : bool; var s : EncoderState) {
    if (ran) {
        unsafe {
            memcpy(addr(s.out[0]), metal_buffer_contents(tl.bout), uint64(tl.rows * t.proj_dim * 4l))
        }
        g_tower_tail_encodes++
    }
    pool_release(g_tw_pool, tl.bin, tl.bytes_in)
    pool_release(g_tw_pool, tl.bout, tl.bytes_out)
    pool_release(g_upool, tl.u_in, 4ul)
    pool_release(g_upool, tl.u_proj, 4ul)
    pool_release(g_upool, tl.u_tot, 4ul)
    if (tl.bhid != null) {
        pool_release(g_tw_pool, tl.bhid, tl.bytes_hid)
        pool_release(g_upool, tl.u_hid, 4ul)
    }
    if (tl.bgate != null) {
        pool_release(g_tw_pool, tl.bgate, tl.bytes_gate)
        pool_release(g_tw_pool, tl.bn1, tl.bytes_n1)
        pool_release(g_tw_pool, tl.bn2, tl.bytes_n2)
        pool_release(g_upool, tl.u_gate, 4ul)
    }
}

[hot_path, arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane"), arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_tower_blocks_form(t : AudioTower; var s : EncoderState; npos : int64; form : TwForm) : bool {   // nolint:STYLE038 — the dispatch chain is the shape
    return tw_decline(MetalTowerDecline.flavor) if (cpu_flavor_pinned() || t.dev_backend != TowerDev.metal)
    let d = t.d_model
    let hs = d / t.n_head
    if (d % 64l != 0l || t.n_ff % 64l != 0l || hs % 64l != 0l || t.layers_off % 4l != 0l || t.layer_stride % 4l != 0l) {
        return tw_decline(MetalTowerDecline.shape)
    }
    if (!metal_tower_init() || (t.q8 && !tw_q8_ready(t)) || (t.gemm_f16 && !tw_half_ready())) {   // per-encode: re-arms after any shutdown seat
        return tw_decline(MetalTowerDecline.device)
    }
    residency_flush()   // pin/commit before the first submission (the post-CPU-window slack)
    let mp = round_up(npos, 32l)
    let nk64 = round_up(npos, 64l)
    let ff = t.n_ff
    let mapped = t.image_map != null
    var bblob = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.fblob, 0l))), uint64(length(t.fblob) * 4l), mapped)
    let bytes_row = uint64(mp * d * 4l)
    let bytes_h = uint64(mp * ff * 4l)
    let bytes_att = uint64(t.n_head * mp * nk64 * 2l)
    let bytes_rowk = uint64(nk64 * d * 4l)   //! K panel: the QK grid walks nk64 key rows, past mp
    let bytes_stat = uint64(t.n_head * mp * 2l * 4l)
    var tl = form == TwForm.tail ? tw_tail_make(t, npos) : TwTail()
    let bytes_xh = uint64(max(mp * ff, form == TwForm.tail ? tw_tail_feed(t, tl) : 0l) * 2l)
    var bxh = (t.gemm_f16 || (t.q8 && pf_q8_mm_half())) ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_xh) : null
    var bwh = t.gemm_f16 ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wblob, 0l))), uint64(length(t.wblob) * 2l), mapped) : null
    let f16w = t.gemm_f16 && bwh != null && bxh != null
    if (t.gemm_f16 && !f16w) {
        if (bxh != null) {
            pool_release(g_tw_pool, bxh, bytes_xh)
        }
        if (form == TwForm.tail) {
            tw_tail_land(t, tl, false, s)
        }
        return tw_decline(MetalTowerDecline.memory)
    }
    var bx = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bxb = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bxb2 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bq = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bk = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowk)
    var bv = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bh = pool_acquire_pinned(g_tw_pool, g_dev, bytes_h)
    var batt = pool_acquire_pinned(g_tw_pool, g_dev, bytes_att)
    var bstat = pool_acquire_pinned(g_tw_pool, g_dev, bytes_stat)
    upload_rows_padded(bx, unsafe(addr(s.x[0])), npos, mp, d)
    zero_rows(bk, npos, nk64, d)
    var u_d = uniform_u32(uint(d))
    var u_ff = uniform_u32(uint(ff))
    var ka = AttnArgs(qd = uint(d), kv_dim = uint(d), head_size = uint(hs), kv_mul = 1u,
        npos = uint(npos), np32 = uint(nk64), scale = 1.0 / sqrt(float(hs)),
        qoff = 0u, qrows = uint(mp), window = 0u, softcap = 0.0, hass = 0u, uend = uint(npos))
    var err = ""
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        if (t.n_layer > 0l) {
            let lo0 = enc_layer_offsets(t, 0l)
            enc_ln(enc, bx, bxb, bblob, gk_ln_args(uint(d), uint(npos), t.eps, uint(lo0.ln1_w), uint(lo0.ln1_b)), npos)
        }
        for (l in range64(t.n_layer)) {
            let lo = enc_layer_offsets(t, l)
            let last = l + 1l == t.n_layer
            let nx = last ? lo : enc_layer_offsets(t, l + 1l)
            let post = last && form == TwForm.ln_post
            wt_mm(enc, false, t.q8, l * TW_Q8_MATS, f16w, false, bwh, bblob, lo.q_w, bxb, bxh, bq, u_d, u_d, mp, d, d, true)
            tw_bias(enc, bq, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(lo.q_b), act = BIAS_ACT_NONE))
            wt_mm(enc, false, t.q8, l * TW_Q8_MATS + 1l, f16w, false, bwh, bblob, lo.k_w, bxb, bxh, bk, u_d, u_d, mp, d, d, false)
            if (t.has_k_bias) {
                tw_bias(enc, bk, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(lo.k_b), act = BIAS_ACT_NONE))
            }
            wt_mm(enc, false, t.q8, l * TW_Q8_MATS + 2l, f16w, false, bwh, bblob, lo.v_w, bxb, bxh, bv, u_d, u_d, mp, d, d, false)
            tw_bias(enc, bv, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(lo.v_b), act = BIAS_ACT_NONE))
            enc_qk_mm(enc, bq, bk, batt, ka, mp, nk64, t.n_head)
            enc_rowstat(enc, batt, ka, bstat, null, npos, t.n_head)
            enc_av_mm(enc, batt, bv, bxb2, ka, bstat, mp, t.n_head, hs)
            wt_mm(enc, false, t.q8, l * TW_Q8_MATS + 3l, f16w, false, bwh, bblob, lo.o_w, bxb2, bxh, bxb, u_d, u_d, mp, d, d, true)
            var sm_o = gk_add_ln_args(uint(d), uint(npos), t.eps, uint(lo.o_b), true, uint(lo.ln2_w), uint(lo.ln2_b))
            enc_tw_add_ln(enc, bx, bxb, bxb, bblob, sm_o, npos)
            wt_mm(enc, false, t.q8, l * TW_Q8_MATS + 4l, f16w, false, bwh, bblob, lo.fc1_w, bxb, bxh, bh, u_d, u_ff, mp, ff, d, true)
            tw_bias(enc, bh, bblob, GkBiasActArgs(d = uint(ff), nelem = uint(npos * ff), boff = uint(lo.fc1_b), act = t.gelu_tanh ? BIAS_ACT_GELU_TANH : BIAS_ACT_GELU_ERF))
            wt_mm(enc, false, t.q8, l * TW_Q8_MATS + 5l, f16w, false, bwh, bblob, lo.fc2_w, bh, bxh, bxb2, u_ff, u_d, mp, d, ff, true)
            var sm_d = gk_add_ln_args(uint(d), uint(npos), t.eps, uint(lo.fc2_b), !last || post,
                uint(post ? t.lnp_w_off : nx.ln1_w), uint(post ? t.lnp_b_off : nx.ln1_b))
            enc_tw_add_ln(enc, bx, bxb2, bxb, bblob, sm_d, npos)
        }
        if (form == TwForm.ln_post && t.n_layer == 0l) {
            enc_ln(enc, bx, bxb, bblob, gk_ln_args(uint(d), uint(npos), t.eps, uint(t.lnp_w_off), uint(t.lnp_b_off)), npos)
        } elif (form == TwForm.tail) {
            tw_tail_body(enc, t, tl, f16w, bblob, bwh, bxh, bx, bxb, npos)
        }
    }
    if (form == TwForm.tail) {
        tw_tail_land(t, tl, ran, s)
    }
    var served = false
    if (ran) {
        unsafe {   // the post-norm seat lands the normed rows where the CPU post-norm would: `s.xb`; the tail seat landed `s.out`
            if (form == TwForm.ln_post) {
                memcpy(addr(s.xb[0]), metal_buffer_contents(bxb), uint64(npos * d * 4l))
            } elif (form == TwForm.blocks) {
                memcpy(addr(s.x[0]), metal_buffer_contents(bx), uint64(npos * d * 4l))
            }
        }
        tw_count_encode(npos, t.n_layer, f16w)
        served = true
    }
    pool_release(g_tw_pool, bx, bytes_row)
    pool_release(g_tw_pool, bxb, bytes_row)
    pool_release(g_tw_pool, bxb2, bytes_row)
    pool_release(g_tw_pool, bq, bytes_row)
    pool_release(g_tw_pool, bk, bytes_rowk)
    pool_release(g_tw_pool, bv, bytes_row)
    pool_release(g_tw_pool, bh, bytes_h)
    pool_release(g_tw_pool, batt, bytes_att)
    pool_release(g_tw_pool, bstat, bytes_stat)
    if (bxh != null) {
        pool_release(g_tw_pool, bxh, bytes_xh)
    }
    pool_release(g_upool, u_d, 4ul)
    pool_release(g_upool, u_ff, 4ul)
    if (!served) {
        return tw_decline(MetalTowerDecline.gpu_error)
    }
    return true
}

//! one clamped gemma4a GEMM, `kdim` into `ndim`: clamp-in to `bxc`, the GEMM on the image's lane (`g4a_mm`), clamp-out in place; an inactive record skips both
def private g4a_mm_site(enc : MetalComputeEncoder?; g : G4aGpuCtx; c : Clamp; bsrc, bdst : MetalBuffer?; woff : int64;
                        u_k, u_n : MetalBuffer?; kdim, ndim : int64) {
    if (c.active) {
        tw_clamp_copy(enc, bsrc, g.bxc, c.imin, c.imax, g.npos * kdim)
        g4a_mm(enc, g, woff, g.bxc, bdst, u_k, u_n, g.mp, ndim, kdim)
        tw_clamp(enc, bdst, c.omin, c.omax, g.npos * ndim)
    } else {
        g4a_mm(enc, g, woff, bsrc, bdst, u_k, u_n, g.mp, ndim, kdim)
    }
}

//! one weighted GEMM of the gemma4a chain on the image's lane (`fc_lane_mm` over the encoder's q8 slab)
def private g4a_mm(enc : MetalComputeEncoder?; g : G4aGpuCtx; woff : int64; bx, by, bk, bn : MetalBuffer?; rows, nd, kdim : int64)
    => fc_lane_mm(enc, g_tw_q8_g4a, g.q8, g.f16w, g.bwh, g.bblob, g.bxh, woff, bx, by, bk, bn, rows, nd, kdim)

//! The tower context every encoder-family driver shares - the blob, the row / hidden /
//! position panels, the eight uniforms and the geometry; a family derives it with its extras.
struct private TwGpuCtx {
    bblob : MetalBuffer?
    bx : MetalBuffer?
    bxb : MetalBuffer?
    bq : MetalBuffer?
    bk : MetalBuffer?
    bv : MetalBuffer?
    bao : MetalBuffer?
    bglu : MetalBuffer?
    bcvd : MetalBuffer?
    bh : MetalBuffer?
    bpos : MetalBuffer?
    u_d : MetalBuffer?
    u_2d : MetalBuffer?
    u_ff : MetalBuffer?
    eps : float
    u_totd : MetalBuffer?
    u_tot2d : MetalBuffer?
    half : float          //!< the macaron half-step's residual scale
    mp : int64
    np64 : int64
    npos : int64
    bytes_row : uint64
    bytes_ff : uint64
    bytes_pos : uint64
}

def private tw_ctx_make(var c : TwGpuCtx; blob : void?; blob_bytes : uint64; mapped : bool;
                        npos, d, n_ff : int64; eps, half : float; bytes_pos : uint64) {
    c.mp = round_up(npos, 32l)
    c.np64 = (npos + 63l) / 64l
    c.npos = npos
    c.bblob = plane_buffer(g_dev, blob, blob_bytes, mapped)
    c.bytes_row = uint64(c.mp * d * 4l)
    c.bytes_ff = uint64(c.mp * n_ff * 4l)
    c.bytes_pos = bytes_pos
    c.bx = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_row)
    c.bxb = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_row)
    c.bq = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_row)
    c.bk = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_row)
    c.bv = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_row)
    c.bao = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_row)
    c.bglu = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_row)
    c.bcvd = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_row)
    c.bh = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_ff)
    c.bpos = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_pos)
    c.u_d = uniform_u32(uint(d))
    c.u_2d = uniform_u32(uint(2l * d))
    c.u_ff = uniform_u32(uint(n_ff))
    c.eps = eps
    c.u_totd = uniform_u32(uint(npos * d))
    c.u_tot2d = uniform_u32(uint(npos * 2l * d))
    c.half = half
}

def private tw_ctx_release(var c : TwGpuCtx) {
    if (c.bx != null) {   //! a held encode's rows left the context (`tw_rows_keep`)
        pool_release(g_tw_pool, c.bx, c.bytes_row)
    }
    pool_release(g_tw_pool, c.bxb, c.bytes_row)
    pool_release(g_tw_pool, c.bq, c.bytes_row)
    pool_release(g_tw_pool, c.bk, c.bytes_row)
    pool_release(g_tw_pool, c.bv, c.bytes_row)
    pool_release(g_tw_pool, c.bao, c.bytes_row)
    pool_release(g_tw_pool, c.bglu, c.bytes_row)
    pool_release(g_tw_pool, c.bcvd, c.bytes_row)
    pool_release(g_tw_pool, c.bh, c.bytes_ff)
    pool_release(g_tw_pool, c.bpos, c.bytes_pos)
    pool_release(g_upool, c.u_d, 4ul)
    pool_release(g_upool, c.u_2d, 4ul)
    pool_release(g_upool, c.u_ff, 4ul)
    pool_release(g_upool, c.u_totd, 4ul)
    pool_release(g_upool, c.u_tot2d, 4ul)
}

struct private G4aGpuCtx : TwGpuCtx {
    bxc : MetalBuffer?
    bprpe : MetalBuffer?
    q8 : bool               //!< the GEMMs serve off the encoder's q8 slab (`g_tw_q8_g4a`)
    f16w : bool             //!< ... else on the half tensor GEMM over the staged halfwords in `bwh`
    bwh : MetalBuffer?
    bxh : MetalBuffer?      //!< the GEMMs' half feed: the f16 lane's, and the q8 ladder's where it reads one
    bytes_xh : uint64
}

//! the chain's widths on its lattices (the blocks', the tail's two, the norm's inside the ones row) and the attention's compiled window and cap
def private g4a_shape_ok(t : Gemma4aEncoder) : bool {
    let d = t.d_model
    return (d % 64l == 0l && t.n_ff % 64l == 0l && t.n_head * t.d_head == d
        && gemma4a_attn_past() == int64(GK_G4A_ATTN_PAST) && gemma4a_softcap() == GK_G4A_ATTN_CAP && gemma4a_mid_dim(t) % 64l == 0l && t.proj_dim % 64l == 0l && gemma4a_mid_dim(t) <= int64(TW_ONES_DIM))
}

//! a Metal image's GEMM planes on its lane: the q8 slab bound off its piece, or the half tensor GEMM the halfwords need
def private g4a_weights_ready(t : Gemma4aEncoder) : bool {
    if (t.q8) {
        return true if (g_tw_q8_g4a.slab.key == tw_dev_key(t.dev) && g_tw_q8_g4a.slab.buf != null)
        return tw_q8_rg_dev_bind(g_tw_q8_g4a, t.dev, t.devplan, t.image_map != null)
    }
    return !t.gemm_f16 || tw_half_ready()
}

//! the context on the encoder's lane; on the f16 lane `f16w` stands only where the halfwords and the half feed bound, the chunk declining without it
def private g4a_ctx_make(t : Gemma4aEncoder; npos : int64) : G4aGpuCtx {
    let d = t.d_model
    let past = gemma4a_attn_past()
    var c : G4aGpuCtx
    tw_ctx_make(c, unsafe(reinterpret<void?>(plane_at(t.blob, 0l))), uint64(length(t.blob) * 4l), t.image_map != null,
        npos, d, t.n_ff, t.eps, gemma4a_res_w(), uint64(32l * d * 4l))
    c.bxc = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_ff)
    c.bprpe = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_pos)
    upload_rows_padded(c.bpos, unsafe(reinterpret<void?>(plane_at(t.pos_emb, 0l))), past + 1l, 32l, d)   // the RPE table, zero-padded to the GEMM's 32-row floor
    c.q8 = t.q8
    c.bytes_xh = uint64(max(c.mp * max(max(t.n_ff, 2l * d), gemma4a_mid_dim(t)), 32l * d) * 2l)
    if (t.gemm_f16 || (t.q8 && pf_q8_mm_half())) {
        c.bxh = pool_acquire_pinned(g_tw_pool, g_dev, c.bytes_xh)
    }
    if (t.gemm_f16) {
        c.bwh = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wblob, 0l))), uint64(length(t.wblob) * 2l), t.image_map != null)
        c.f16w = c.bwh != null && c.bxh != null
    }
    return c
}

def private g4a_ctx_release(var c : G4aGpuCtx) {
    pool_release(g_tw_pool, c.bxc, c.bytes_ff)
    pool_release(g_tw_pool, c.bprpe, c.bytes_pos)
    if (c.bxh != null) {
        pool_release(g_tw_pool, c.bxh, c.bytes_xh)
    }
    tw_ctx_release(c)
}

//! the projector tail's device rows and uniforms: the encoder-width rows the out projection lands, the decoder-width soft tokens
struct private G4aTail {
    btmp : MetalBuffer?
    bout : MetalBuffer?
    u_mid : MetalBuffer?
    u_proj : MetalBuffer?
    u_totmid : MetalBuffer?
    bytes_tmp : uint64
    bytes_out : uint64
}

def private g4a_tail_make(t : Gemma4aEncoder; c : G4aGpuCtx) : G4aTail {
    let mid = gemma4a_mid_dim(t)
    let bytes_tmp = uint64(c.mp * mid * 4l)
    let bytes_out = uint64(c.mp * t.proj_dim * 4l)
    return G4aTail(bytes_tmp = bytes_tmp, bytes_out = bytes_out,
        btmp = pool_acquire_pinned(g_tw_pool, g_dev, bytes_tmp), bout = pool_acquire_pinned(g_tw_pool, g_dev, bytes_out),
        u_mid = uniform_u32(uint(mid)), u_proj = uniform_u32(uint(t.proj_dim)), u_totmid = uniform_u32(uint(c.npos * mid)))
}

//! The projector tail behind the blocks, in the blocks' command buffer: the out projection and its bias, the weightless
//! norm, the audio embedder - the CPU tail's four steps at its widths.
[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private g4a_tail_body(enc : MetalComputeEncoder?; t : Gemma4aEncoder; c : G4aGpuCtx; tl : G4aTail) {
    let mid = gemma4a_mid_dim(t)
    g4a_mm(enc, c, t.outproj_w, c.bx, tl.btmp, c.u_d, tl.u_mid, c.mp, mid, t.d_model)
    tw_bias(enc, tl.btmp, c.bblob, GkBiasActArgs(d = uint(mid), nelem = uint(c.npos * mid), boff = uint(t.outproj_b), act = BIAS_ACT_NONE))
    enc_tw_rms(enc, tl.btmp, tl.btmp, g_tw_ones, gk_rms_args(uint(mid), uint(c.npos), c.eps, 0u), c.npos)
    g4a_mm(enc, c, t.mmproj_w, tl.btmp, tl.bout, tl.u_mid, tl.u_proj, c.mp, t.proj_dim, mid)
}

//! the tail's soft tokens into `s.out` where the command buffer ran, the CPU tail told to stand down; the tail's buffers released
def private g4a_tail_land(t : Gemma4aEncoder; c : G4aGpuCtx; var tl : G4aTail; ran : bool; var s : Gemma4aState) {
    if (ran) {
        s.out |> grow_resize(c.npos * t.proj_dim)   // the clip's rows exactly: a shorter clip's soft tokens are fewer than the last one's
        unsafe {
            memcpy(addr(s.out[0]), metal_buffer_contents(tl.bout), uint64(c.npos * t.proj_dim * 4l))
        }
        s.out_ready = true
    }
    pool_release(g_tw_pool, tl.btmp, tl.bytes_tmp)
    pool_release(g_tw_pool, tl.bout, tl.bytes_out)
    pool_release(g_upool, tl.u_mid, 4ul)
    pool_release(g_upool, tl.u_proj, 4ul)
    pool_release(g_upool, tl.u_totmid, 4ul)
}

//! The 12-block dispatch chain on an already-armed context - the blocks-only and whole-chunk drivers share it.
[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private g4a_blocks_body(enc : MetalComputeEncoder?; t : Gemma4aEncoder; c : G4aGpuCtx) {
    let d = t.d_model
    let ff = t.n_ff
    let npos = c.npos
    let sc = gemma4a_attn_scales(t.d_head)
    var ka = GkG4aAttnArgs(d = uint(d), npos = uint(npos), hs = uint(t.d_head), pdsoff = 0u, cap = gemma4a_softcap(), qscale = sc.qscale, kscale = sc.kscale)
    for (l in range64(t.n_layer)) {
        let lo = t.layers[l]
        var bw_ffn = upload_region(unsafe(reinterpret<void?>(plane_at(t.blob, lo.ff_norm))), uint64(d * 4l))
        var bw_ffp = upload_region(unsafe(reinterpret<void?>(plane_at(t.blob, lo.ff_post_norm))), uint64(d * 4l))
        var bw_apre = upload_region(unsafe(reinterpret<void?>(plane_at(t.blob, lo.attn_pre_norm))), uint64(d * 4l))
        var bw_apost = upload_region(unsafe(reinterpret<void?>(plane_at(t.blob, lo.attn_post_norm))), uint64(d * 4l))
        var bw_ncv = upload_region(unsafe(reinterpret<void?>(plane_at(t.blob, lo.norm_conv))), uint64(d * 4l))
        var bw_cvn = upload_region(unsafe(reinterpret<void?>(plane_at(t.blob, lo.conv_norm))), uint64(d * 4l))
        var bw_ffn1 = upload_region(unsafe(reinterpret<void?>(plane_at(t.blob, lo.ff_norm_1))), uint64(d * 4l))
        var bw_ffp1 = upload_region(unsafe(reinterpret<void?>(plane_at(t.blob, lo.ff_post_norm_1))), uint64(d * 4l))
        var bw_ln2 = upload_region(unsafe(reinterpret<void?>(plane_at(t.blob, lo.ln2))), uint64(d * 4l))
        ka.pdsoff = uint(lo.per_dim_scale)
        enc_tw_rms(enc, c.bx, c.bxb, bw_ffn, gk_rms_args(uint(d), uint(npos), c.eps, 0u), npos)
        g4a_mm_site(enc, c, lo.c_ff_up, c.bxb, c.bh, lo.ff_up, c.u_d, c.u_ff, d, ff)
        tw_act(enc, c.bh, GkBiasActArgs(d = 0u, nelem = uint(npos * ff), boff = 0u, act = BIAS_ACT_SILU))
        g4a_mm_site(enc, c, lo.c_ff_down, c.bh, c.bxb, lo.ff_down, c.u_ff, c.u_d, ff, d)
        enc_tw_rms(enc, c.bxb, c.bxb, bw_ffp, gk_rms_args(uint(d), uint(npos), c.eps, 0u), npos)
        enc_g4a_axpy(enc, c.bx, c.bxb, GkAxpyArgs(nelem = uint(npos * d), scale = c.half, zero = 0u), npos * d)
        enc_tw_rms(enc, c.bx, c.bxb, bw_apre, gk_rms_args(uint(d), uint(npos), c.eps, 0u), npos)
        g4a_mm_site(enc, c, lo.c_q, c.bxb, c.bq, lo.q, c.u_d, c.u_d, d, d)
        g4a_mm_site(enc, c, lo.c_k, c.bxb, c.bk, lo.k, c.u_d, c.u_d, d, d)
        g4a_mm_site(enc, c, lo.c_v, c.bxb, c.bv, lo.v, c.u_d, c.u_d, d, d)
        g4a_mm(enc, c, lo.attn_k_rel, c.bpos, c.bprpe, c.u_d, c.u_d, 32l, d, d)
        enc_g4a_attn(enc, c.bq, c.bk, c.bv, c.bao, c.bprpe, c.bblob, ka, npos * t.n_head)
        g4a_mm_site(enc, c, lo.c_o, c.bao, c.bxb, lo.o, c.u_d, c.u_d, d, d)
        enc_tw_rms(enc, c.bxb, c.bxb, bw_apost, gk_rms_args(uint(d), uint(npos), c.eps, 0u), npos)
        enc_add(enc, c.bx, 0ul, c.bxb, 0ul, c.u_totd, npos * d)
        enc_tw_rms(enc, c.bx, c.bxb, bw_ncv, gk_rms_args(uint(d), uint(npos), c.eps, 0u), npos)
        g4a_mm_site(enc, c, lo.c_pw1, c.bxb, c.bh, lo.conv_pw1, c.u_d, c.u_2d, d, 2l * d)
        enc_g4a_glu(enc, c.bh, c.bglu, GkGatedRowsArgs(d = uint(d), nelem = uint(npos * d)), npos * d)
        enc_g4a_dw(enc, c.bglu, c.bcvd, c.bblob, GkDwConvRowsArgs(c = uint(d), t_in = uint(npos), woff = uint(lo.conv_dw)), npos * d)
        enc_tw_rms(enc, c.bcvd, c.bcvd, bw_cvn, gk_rms_args(uint(d), uint(npos), c.eps, 0u), npos)
        tw_act(enc, c.bcvd, GkBiasActArgs(d = 0u, nelem = uint(npos * d), boff = 0u, act = BIAS_ACT_SILU))
        g4a_mm_site(enc, c, lo.c_pw2, c.bcvd, c.bxb, lo.conv_pw2, c.u_d, c.u_d, d, d)
        enc_add(enc, c.bx, 0ul, c.bxb, 0ul, c.u_totd, npos * d)
        enc_tw_rms(enc, c.bx, c.bxb, bw_ffn1, gk_rms_args(uint(d), uint(npos), c.eps, 0u), npos)
        g4a_mm_site(enc, c, lo.c_ff_up_1, c.bxb, c.bh, lo.ff_up_1, c.u_d, c.u_ff, d, ff)
        tw_act(enc, c.bh, GkBiasActArgs(d = 0u, nelem = uint(npos * ff), boff = 0u, act = BIAS_ACT_SILU))
        g4a_mm_site(enc, c, lo.c_ff_down_1, c.bh, c.bxb, lo.ff_down_1, c.u_ff, c.u_d, ff, d)
        enc_tw_rms(enc, c.bxb, c.bxb, bw_ffp1, gk_rms_args(uint(d), uint(npos), c.eps, 0u), npos)
        enc_g4a_axpy(enc, c.bx, c.bxb, GkAxpyArgs(nelem = uint(npos * d), scale = c.half, zero = 0u), npos * d)
        enc_tw_rms(enc, c.bx, c.bx, bw_ln2, gk_rms_args(uint(d), uint(npos), c.eps, 0u), npos)
    }
}

//! The slab key of a device buffer built from `plane`: it stands while the plane's base address and length do.
def private tw_plane_key(plane : PlaneF) : uint64 => hash_combine64(intptr(plane_at(plane, 0l)), uint64(length(plane)))

let private FC_MAX_HEADS = 16   //!< the per-head uniform seats; the shape gate holds n_head to it

//! What a FastConformer-shaped family's block runs: the depthwise taps' layout, the attention's position form - the
//! Transformer-XL rel table, or rotary on the normed input rows - and the conv module's norm - the BatchNorm folded into the
//! depthwise stamp, or a LayerNorm after it.
struct private FcForm {
    tap_major : bool      //!< parakeet's and gigaam's tap-major taps, or canary's channel-major
    rotary : bool         //!< gigaam: the rope over the attention's normed input rows, the slab trio over restrided heads
    conv_ln : bool        //!< gigaam: the biased depthwise conv, then a LayerNorm over the channels and the SiLU
    holds_rows : bool     //!< a transducer family: a served encode's rows stay on the device for the decode (`metal_tower_enc_rows`)
    prof : string         //!< the family's asr_prof prefix the chain's device time reports under
}

//! The rotary form's attention scratch: the head-padded q, k, v and output panels, the score slab, the row stats and the rope tables.
struct private FcRotPlanes {
    hs_pad : int64
    nk64 : int64
    ka : AttnArgs
    rs_q : GkRestrideArgs
    rs_kv : GkRestrideArgs
    rope : GkRopeTabArgs
    bqp : MetalBuffer?
    bkp : MetalBuffer?
    bvp : MetalBuffer?
    bop : MetalBuffer?
    batt : MetalBuffer?
    bstat : MetalBuffer?
    bcos : MetalBuffer?
    bsin : MetalBuffer?
}

//! The FastConformer driver's shared GPU context (canary, parakeet and gigaam) - g4a's shape with the rel table or the rotary planes in place of the windowed RPE, and no clamp records.
struct private FcGpuCtx : TwGpuCtx {
    bposl : MetalBuffer?
    nk : int64            //!< the conv module's depthwise taps
    ka : FcAttnArgs
    wwp : int64
    ww : int64
    n_head : int64
    form : FcForm
    rot : FcRotPlanes
    nkp : int64
    wwpad : int64
    bqu : MetalBuffer?
    bqv : MetalBuffer?
    bkh : MetalBuffer?
    bvt : MetalBuffer?
    bph : MetalBuffer?
    bsc : MetalBuffer?
    bsr : MetalBuffer?
    bp : MetalBuffer?
    boh : MetalBuffer?
    u_heads : MetalBuffer? [FC_MAX_HEADS]
    u_hs : MetalBuffer?
    u_nkp : MetalBuffer?
    u_wwpad : MetalBuffer?
    bytes_head : uint64
    bwh : MetalBuffer?      //!< the family's own halfword GEMM plane (`wplane`), where the half tensor GEMM serves
    bxh : MetalBuffer?      //!< its activation panel, or the q8 GEMM's
    f16w : bool
    wplane : bool           //!< the GEMMs live in the family's halfword plane alone: the f32 blob holds none
    btaps : MetalBuffer?    //!< the depthwise taps' halfword plane (`TwFc.taps`), where the family's taps are f16
    q8 : bool               //!< the GEMMs serve off the q8 slab (`g_tw_q8_fc`)
    kq : bool               //!< the kq lane: each GEMM off its seat - a Q8_0 seat in the q8 slab, a K-quant seat in the kq slab (`g_tw_kq_fc`)
    dev : FcDevPlanes       //!< the all-heads attention's scratch, in the per-head scratch's place where it serves
    dev_on : bool
    scratch : MetalBufSet
}

let private FC_DEV_SLAB_MAX_BYTES = 268435456ul   //!< the all-heads score slabs' ceiling (about three minutes of audio at eight heads); past it the per-head loop's reused scratch serves

var private g_tw_fc_dev = true
var private g_tw_fc_dev_encodes = 0l

//! Serve the FastConformer attention over every head at once where the device pair is crowned (`on`), or
//! keep the per-head loop; answers the setting it replaced.
def set_metal_fc_attn_dev(on : bool) : bool {
    let was = g_tw_fc_dev
    g_tw_fc_dev = on
    return was
}

//! Encodes whose FastConformer attention rode the all-heads device form - the engage witness.
def metal_tower_fc_dev_encodes() : int64 => g_tw_fc_dev_encodes

//! the all-heads attention's planes where the device pair serves and its score slabs fit; false leaves the context on the per-head scratch
def private fc_dev_attach(var c : FcGpuCtx; d : int64) : bool {
    let bytes_sch = uint64(c.n_head * c.mp * c.nkp * 2l)
    let bytes_srh = uint64(c.n_head * c.mp * c.wwpad * 2l)
    if (!g_tw_fc_dev || !pf_fc_dev_ready() || bytes_sch + bytes_srh > FC_DEV_SLAB_MAX_BYTES) {
        return false
    }
    let bytes_qh = uint64(c.mp * d * 2l)
    let bytes_kvh = uint64(c.nkp * d * 2l)
    c.dev.quh = buf_set_take(c.scratch, g_tw_pool, bytes_qh)
    c.dev.qvh = buf_set_take(c.scratch, g_tw_pool, bytes_qh)
    c.dev.kh = buf_set_take(c.scratch, g_tw_pool, bytes_kvh)
    c.dev.vh = buf_set_take(c.scratch, g_tw_pool, bytes_kvh)
    c.dev.ph = buf_set_take(c.scratch, g_tw_pool, uint64(c.wwpad * d * 2l))
    c.dev.sc = buf_set_take(c.scratch, g_tw_pool, bytes_sch)
    c.dev.sr = buf_set_take(c.scratch, g_tw_pool, bytes_srh)
    c.dev.stat = buf_set_take(c.scratch, g_tw_pool, uint64(c.n_head * c.mp * 4l))
    return true
}

let private TW_FC_CONV0_PIECE = "mt.fc.conv0"   //! the subsample front's first conv as its im2col GEMM's [ch][CONV0_KDP] panel

//! The subsample front's first conv panel into its piece (`#tower-dev-block`): the host stager's [ch][CONV0_KDP] taps off the
//! staging's source rows (`TowerSrc.rows`, the conv's [nch][9] alone); false where the staging holds none
[cold_path, mint_only(description = "this converts the subsample front's first conv into its im2col GEMM panel")]
def private tw_fc_conv0_bake(rows : PlaneF; nch : int64; tap_major : bool; var b : TowerDevBuild) : bool {
    return false if (rows.n != nch * 9l)
    var inscope host : array<float>
    tower_stage_conv0_panel(host, rows, 0l, nch, CONV0_KDP, tap_major)
    tower_dev_put(b, TW_FC_CONV0_PIECE, unsafe(addr<uint8 const?>(host[0])), long_length(host) * 4l)
    return true
}

//! one weighted GEMM of the chain on its route (`fc_route_mm`)
def private fc_mm(enc : MetalComputeEncoder?; c : FcGpuCtx; woff : int64; bx, by, bk, bn : MetalBuffer?; rows, nd, kdim : int64) {
    fc_route_mm(enc, c.kq, c.q8, c.f16w, c.bwh, c.bblob, c.bxh, woff, bx, by, bk, bn, rows, nd, kdim)
}

//! one GEMM of a FastConformer chain or front on its route: the kq lane's seat at `woff` (`fc_kq_mm`), else the family's lane (`fc_lane_mm`); `bxh` the half feed
def private fc_route_mm(enc : MetalComputeEncoder?; kq, q8, f16w : bool; bwh, bblob, bxh : MetalBuffer?; woff : int64; bx, by, bk, bn : MetalBuffer?; rows, nd, kdim : int64) {
    if (kq) {
        fc_kq_mm(enc, woff, bxh, bx, by, bk, bn, rows, nd, kdim)
        return
    }
    fc_lane_mm(enc, g_tw_q8_fc, q8, f16w, bwh, bblob, bxh, woff, bx, by, bk, bn, rows, nd, kdim)
}

//! one kq-lane GEMM off the seat at the chain's offset `woff`: a Q8_0 seat in the q8 slab, a K-quant seat in the kq slab; `bxh` the half feed where the ladder reads one
def private fc_kq_mm(enc : MetalComputeEncoder?; woff : int64; bxh, bx, by, bk, bn : MetalBuffer?; rows, nd, kdim : int64) {
    let b = tw_fc_kq_bind(woff)
    if (bxh != null) {
        tw_half(enc, bx, bxh, rows * kdim)
    }
    if (b.fmt == KqFmt.q8) {
        pf_enc_q8_mm(enc, g_tw_q8_fc.slab.buf, b.qoff, bx, bxh, by, bk, bn, rows, nd, kdim)
    } else {
        pf_enc_kq_mm(enc, b.fmt, int64(b.qoff), (buf = g_tw_kq_fc.buf, qoff = b.qoff), (buf = g_tw_kq_fc.buf, soff = b.soff, doff = b.doff),
            bx, bxh, by, bk, bn, rows, nd, kdim)
    }
}

//! one GEMM on a family's lane: slab `q`'s region at `woff` (`q8`, `bxh` its half feed), the half tensor GEMM over `bwh` (`f16w`), else the f32 tile over `bblob`
def private fc_lane_mm(enc : MetalComputeEncoder?; q : TwQ8Rg; q8, f16w : bool; bwh, bblob, bxh : MetalBuffer?; woff : int64; bx, by, bk, bn : MetalBuffer?;
                       rows, nd, kdim : int64) {
    if (q8) {
        if (bxh != null) {
            tw_half(enc, bx, bxh, rows * kdim)
        }
        pf_enc_q8_mm(enc, q.slab.buf, tw_q8_rg_boff(q, woff), bx, bxh, by, bk, bn, rows, nd, kdim)
        return
    }
    tw_mm(enc, f16w, false, bwh, bblob, woff, bx, bxh, by, 0ul, bk, bn, rows, nd, kdim, true)
}

//! A family's q8 GEMM planes as one device blob its chain names a region of by the region's element offset in the family's
//! ``qblob``, resident until the weights drop
struct private TwQ8Rg {
    slab : St2SlabBase
    @exact_size boffs : array<uint64>   //!< the regions' byte offsets in the blob, by ascending element offset
    @exact_size woffs : array<int64>    //!< those element offsets, ascending
}

var private g_tw_q8_fc : TwQ8Rg    //!< the served FastConformer family's
var private g_tw_q8_g4a : TwQ8Rg   //!< the served gemma4a encoder's
var private g_tw_q8_q3a : TwQ8Rg   //!< the served qwen3a tower's conv-out and projector GEMMs (`tower_q3a_regions`)

//! the slab byte offset of the region at element offset `woff` of the family's ``qblob``
def private tw_q8_rg_boff(q : TwQ8Rg; woff : int64) : uint64 {
    let i = tw_q8_rg_at(q.woffs, woff)
    assert(i >= 0, "a tower GEMM names no region of its q8 slab")
    return q.boffs[i]
}

//! the index of the region at element offset `woff` among `woffs`, ascending; -1 where none is
def private tw_q8_rg_at(woffs : array<int64>; woff : int64) : int {
    let i = lower_bound(woffs, woff)
    return i < length(woffs) && woffs[i] == woff ? i : -1
}

//! a Metal image's q8 regions read back from their offsets piece (`#tower-dev-block`): each region's element offset and its
//! slab byte offset, ascending
def private tw_q8_offs_read(var woffs : array<int64>; var boffs : array<uint64>; dev : PlaneU8; plan : PlaneI64) {
    var inscope offs <- tw_dev_words(dev, plan, TW_FC_Q8_OFFS_PIECE)
    let n = long_length(offs) / 2l
    woffs |> reserve_resize(n)
    boffs |> reserve_resize(n)
    for (i in range64(n)) {
        woffs[i] = offs[2l * i]
        boffs[i] = uint64(offs[2l * i + 1l])
    }
}

//! the regions `rg` of the running bake's source form written into `q`, ascending by offset; true where the slab holds them, false
//! where the buffer fails
[cold_path, arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains"), mint_only(description = "this converts a family's q8 GEMM regions off the bake's source form into its Metal slab")]
def private tw_q8_rg_attach(var q : TwQ8Rg; var rg : array<Q8Region>) : bool {
    return true if (st2_slab_current(q.slab, tw_src_key()))
    rg |> sort() <| cmp_by(_.woff)
    let ok = tw_q8_attach_slab(q.slab, q.boffs, rg)
    q.woffs |> reserve_resize(long_length(rg))
    for (i, r in range64(long_length(rg)), rg) {
        q.woffs[i] = r.woff
    }
    return ok
}

//! a q8 lane's slab and its regions' piece offsets (`#tower-dev-block`) off the running bake's source form; false where the slab cannot be made
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block"), mint_only(description = "this converts a q8 lane's GEMM regions into its Metal slab and offset pieces")]
def private tw_q8_rg_bake(var q : TwQ8Rg; var rg : array<Q8Region>; var b : TowerDevBuild) : bool {
    let built = tw_q8_rg_attach(q, rg)
    return false if (!built)
    tw_dev_put_slab(b, TW_FC_Q8_PIECE, q.slab)
    var inscope offs : array<int64>
    for (w, o in q.woffs, q.boffs) {
        offs |> push_from([w, int64(o)])
    }
    tower_dev_put(b, TW_FC_Q8_OFFS_PIECE, offs)
    st2_slab_free(q.slab)   // the staging the slab was keyed by goes away after the bake
    return true
}

//! a Metal image's q8 slab wrapping its piece (`#tower-dev-block`), the region offsets read back; false where the image carries none (the slab stays empty)
[cold_path]
def private tw_q8_rg_dev_bind(var q : TwQ8Rg; dev : PlaneU8; plan : PlaneI64; mapped : bool) : bool {
    st2_slab_free(q.slab)
    var buf = tw_dev_buffer(dev, plan, TW_FC_Q8_PIECE, mapped)
    q.slab = St2SlabBase(buf = buf, key = tw_dev_key(dev), borrowed = true)
    return false if (buf == null)
    tw_q8_offs_read(q.woffs, q.boffs, dev, plan)
    return true
}

//! a kq-lane GEMM record's bind, keyed by the chain's virtual offset: a Q8_0 seat's byte offset in the q8 slab, a K-quant
//! seat's quant bind and its scale pair (`kq_scales_of`'s form) in the kq slab
struct private TwKqBind {
    woff : int64
    fmt : KqFmt
    qoff : uint64
    soff : uint64
    doff : uint64
}

var private g_tw_kq_fc : St2SlabBase                     //!< the served kq lane's K-quant members' planes as one device blob: each member's superblocks, then its Metal-form scale plane
var private @exact_size g_tw_kq_fc_binds : array<TwKqBind>   //!< every GEMM record's bind, by ascending chain offset - a virtual element offset, or a seat number (`tw_fc_kq_bind`)
var private @scratch @exact_size g_tw_fc_gseats : array<TowerGemmSeat>   //!< the kq lane's seat a GEMM record (eleven a block in the chain's order, a rel-form front's three behind them)

def private tw_fc_kq_bind(woff : int64) : TwKqBind {
    let i = tw_kq_bind_at(g_tw_kq_fc_binds, woff)
    if (i < 0) {
        panic("dasLLAMA metal tower: the FastConformer GEMM at {woff} names no seat of the kq lane")
    }
    return g_tw_kq_fc_binds[i]
}

//! the index of the bind at chain offset `woff` among `binds`, ascending; -1 where none is
def private tw_kq_bind_at(binds : array<TwKqBind>; woff : int64) : int {
    let i = lower_bound(binds, woff) $(b : TwKqBind; w : int64) => b.woff < w
    return i < length(binds) && binds[i].woff == woff ? i : -1
}

//! a Metal image's kq binds read back from their piece (`#tower-dev-block`), ascending by chain offset
def private tw_kq_binds_read(var binds : array<TwKqBind>; dev : PlaneU8; plan : PlaneI64) {
    var inscope words <- tw_dev_words(dev, plan, TW_FC_KQ_BINDS_PIECE)
    let n = long_length(words) / TW_KQ_BIND_WORDS
    binds |> reserve(n)
    binds |> resize(n)
    for (i in range64(n)) {
        let w = i * TW_KQ_BIND_WORDS
        binds[i] = TwKqBind(woff = words[w], fmt = kq_fmt_of_slot(int(words[w + 1l])), qoff = uint64(words[w + 2l]),
            soff = uint64(words[w + 3l]), doff = uint64(words[w + 4l]))
    }
}

def private tw_kq_key(fc : TwFc) : uint64 {
    let planes = hash_combine64(hash_combine64(intptr(plane_at(fc.kq, 0l)), uint64(fc.kq.n)), hash_combine64(intptr(plane_at(fc.ks, 0l)), uint64(fc.ks.n)))
    return hash_combine64(planes, tw_src_key())
}

//! one K-quant member's seats staged at `cur` of `staging` - its superblocks, then its Metal-form scale rows - each record's bind set; returns the cursor past the member
[cold_path, mint_only(root = true, description = "this mints a FastConformer K-quant member's Metal staging")]
def private tw_kq_stage_member(fc : TwFc; recs : array<Q8Region>; kf : KqFmt; var staging : array<uint8>; cur : int64) : int64 {
    let nrec = long_length(recs)
    let qsb = kq_qsb(kf)
    let ssb = kq_ssb(kf)
    var nsb_total = 0l
    for (rid in range64(nrec)) {
        continue if (recs[rid].rows == 0l || g_tw_fc_gseats[rid].fmt != kf)
        nsb_total += recs[rid].rows * (recs[rid].n / KQ_SB_ELEMS)
    }
    let qbase = round_up(cur, 16l)
    staging |> reserve_resize(qbase + nsb_total * qsb)
    var @exact_size ks : array<uint8>
    ks |> reserve_resize(nsb_total * ssb)
    var sb = 0l
    for (rid in range64(nrec)) {
        continue if (recs[rid].rows == 0l || g_tw_fc_gseats[rid].fmt != kf)
        let seat = g_tw_fc_gseats[rid]
        let nsb = recs[rid].rows * (recs[rid].n / KQ_SB_ELEMS)
        assert(sb % 2l == 0l, "a kq-lane seat's superblock base must be even: the split scale plane's d tail binds on words")
        unsafe {
            memcpy(addr(staging[qbase + sb * qsb]), plane_at(fc.kq, seat.qoff), uint64(nsb * qsb))
            memcpy(addr(ks[sb * ssb]), plane_at(fc.ks, seat.soff), uint64(nsb * ssb))
        }
        g_tw_kq_fc_binds[rid].qoff = uint64(qbase + sb * qsb)
        g_tw_kq_fc_binds[rid].soff = uint64(sb * metal_kq_scale_row(kf))
        g_tw_kq_fc_binds[rid].doff = uint64(kq_scale_doff(kf, nsb_total, sb))
        sb += nsb
    }
    metal_kq_scale_form(kf, ks)
    let sbase = round_up(qbase + nsb_total * qsb, 16l)
    staging |> reserve_resize(sbase + long_length(ks))
    unsafe {
        memcpy(addr(staging[sbase]), addr(ks[0]), uint64(long_length(ks)))
    }
    for (rid in range64(nrec)) {
        continue if (recs[rid].rows == 0l || g_tw_fc_gseats[rid].fmt != kf)
        g_tw_kq_fc_binds[rid].soff += uint64(sbase)
        g_tw_kq_fc_binds[rid].doff += uint64(sbase)
    }
    let past = sbase + long_length(ks)
    delete ks
    return past
}

//! a kq lane's GEMM records `recs` at their seats (`g_tw_fc_gseats`, a record each) into the Metal kq slab - each K-quant member's
//! superblocks and Metal-form scales - and the Q8_0 seats into the q8 slab, every record's bind set; false where a device buffer
//! cannot be made
[cold_path, arch(at="../ARCHITECTURE_GPU_TOWER_FC.md#tower-fc-kq"), mint_only(description = "this converts a kq lane's seats into the Metal kq slab, its Q8_0 seats into the q8 slab")]
def private tw_kq_records_attach(fc : TwFc; recs : array<Q8Region>) : bool {
    assert(!fc.kq_repacked, "the Metal kq slab stages disk-order superblocks alone; the seat declines an interleaved carrier ahead of this")
    let key = tw_kq_key(fc)
    return true if (st2_slab_current(g_tw_kq_fc, key) && (fc.qblob.n == 0l || st2_slab_current(g_tw_q8_fc.slab, tw_src_key())))
    st2_slab_free(g_tw_kq_fc)
    let nrec = long_length(recs)
    g_tw_kq_fc_binds |> reserve(nrec)
    g_tw_kq_fc_binds |> resize(nrec)
    var @exact_size q8rg : array<Q8Region>
    var @exact_size q8rid : array<int64>
    for (rid in range64(nrec)) {
        let seat = g_tw_fc_gseats[rid]
        g_tw_kq_fc_binds[rid] = TwKqBind(woff = recs[rid].woff, fmt = seat.fmt)
        continue if (recs[rid].rows == 0l || seat.fmt != KqFmt.q8)
        q8rg |> push(Q8Region(woff = seat.qoff, n = recs[rid].n, rows = recs[rid].rows))
        q8rid |> push(rid)
    }
    if (!empty(q8rg)) {
        return false if (!tw_q8_attach_slab(g_tw_q8_fc.slab, g_tw_q8_fc.boffs, q8rg))
        for (i, rid in range64(long_length(q8rid)), q8rid) {
            g_tw_kq_fc_binds[rid].qoff = g_tw_q8_fc.boffs[i]
        }
    }
    var @exact_size staging : array<uint8>
    var cur = 0l
    for (fmt in range(KQ_FMT_COUNT)) {
        continue if ((fc.kq_fmts & (1u << uint(fmt))) == 0u)
        cur = tw_kq_stage_member(fc, recs, kq_fmt_of_slot(fmt), staging, cur)
    }
    g_tw_kq_fc_binds |> sort() <| cmp_by(_.woff)
    var blob = metal_new_buffer(g_dev, uint64(max(cur, 16l)))
    if (blob != null && cur > 0l) {
        unsafe {
            memcpy(metal_buffer_contents(blob), addr(staging[0]), uint64(cur))
        }
    }
    delete staging
    g_tw_kq_fc.buf = blob
    g_tw_kq_fc.key = blob != null ? key : 0ul
    g_tw_kq_fc.bytes = uint64(max(cur, 16l))
    return blob != null
}

let TW_FC_Q8_PIECE = "fc.q8"              //! the q8 slab: the q8 lane's GEMMs, or the kq lane's Q8_0 seats
let TW_FC_Q8_OFFS_PIECE = "fc.q8.offs"    //! ... its regions, two words each: the element offset in the family's qblob, the slab byte offset
let TW_FC_KQ_PIECE = "fc.kq"              //! the kq slab: the K-quant members' superblocks and Metal-form scales
let TW_FC_KQ_BINDS_PIECE = "fc.kq.binds"  //! ... every GEMM record's bind, `TW_KQ_BIND_WORDS` words each
let TW_GA_MEL_PIECE = "ga.mel"            //! GigaAM's mel panel: the twiddles, the window and the filterbank
let TW_GA_CTC_PIECE = "ga.ctc"            //! GigaAM's f32 CTC head padded to 64 rows, its bias behind
let TW_KQ_BIND_WORDS = 5l                 //! a bind's words: the virtual offset, the format slot, the quant, scale and d offsets

//! A device-block piece as a Metal buffer: zero-copy on a mapped image, copied once otherwise; null where the block holds none
def tw_dev_buffer(dev : PlaneU8; plan : PlaneI64; name : string; mapped : bool) : MetalBuffer? {
    let p = tower_dev_find(plan, name)
    return null if (p.off < 0l || p.bytes <= 0l)
    return plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(dev, p.off))), uint64(p.bytes), mapped)
}

//! a piece's int64 words, copied out - the bind tables the chain's lookups read
def tw_dev_words(dev : PlaneU8; plan : PlaneI64; name : string) : array<int64> {
    var words : array<int64>
    let p = tower_dev_find(plan, name)
    if (p.off >= 0l && p.bytes > 0l) {
        words |> resize(p.bytes / 8l)
        unsafe {
            memcpy(addr(words[0]), plane_at(dev, p.off), p.bytes)
        }
    }
    return <- words
}

//! a slab's buffer copied into the piece `name` of `b`
[cold_path]
def private tw_dev_put_slab(var b : TowerDevBuild; name : string; slab : St2SlabBase) {
    tower_dev_put(b, name, unsafe(reinterpret<uint8 const?>(metal_buffer_contents(slab.buf))), int64(slab.bytes))
}

//! The FastConformer chain's weights off a Metal image's pieces (`#tower-dev-block`): the q8 and kq slabs wrap their pieces,
//! the region offsets and the binds read back from theirs - no conversion; false where the lane's piece is missing
[cold_path]
def private tw_fc_dev_bind(fc : TwFc) : bool {
    let key = tw_dev_key(fc.dev)
    st2_slab_free(g_tw_kq_fc)
    let q8 = tw_q8_rg_dev_bind(g_tw_q8_fc, fc.dev, fc.devplan, fc.mapped)
    if (fc.kq_lane) {
        var kq = tw_dev_buffer(fc.dev, fc.devplan, TW_FC_KQ_PIECE, fc.mapped)
        return false if (kq == null)
        g_tw_kq_fc = St2SlabBase(buf = kq, key = key, borrowed = true)
        tw_kq_binds_read(g_tw_kq_fc_binds, fc.dev, fc.devplan)
    }
    return q8 || !fc.q8
}

//! GigaAM's Metal chain serves a carrier on its lane (`e`, the lane's meta), else the load fails by name (`#tower-dev-block`): a
//! Zapformer meta's carrier's shape on the chain (`tower_zap_flavor_shape`, `ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-chain`) and
//! the chain's classes among what it asks
def private metal_gigaam_serves_model(e : GigaamModel) : bool {
    return false if (!tw_device_up("gigaam"))
    if (gigaam_is_zap(e)) {
        return false if (!tower_zap_flavor_shape(TowerDev.metal, e.zap)
            || !tower_flavor_needs(TowerDev.metal, "gigaam", tw_zap_chain_ready(), "the Zapformer's rail classes, its mel or the attention trio did not stand up on this device"))
    }
    if (e.ctc_f16 && !tw_half_ready()) {
        return tower_flavor_fails(TowerDev.metal, "gigaam", "its F16 CTC head rides the half tensor GEMM on every lane, which this box's Metal toolchain did not compile (it carries no tensor ops)")
    }
    return tw_fc_kq_tiles("GigaAM") if (e.kq_lane)
    return true if (e.q8)
    return tw_half_pick("gigaam") if (e.gemm_f16)
    return tower_flavor_fails(TowerDev.metal, "gigaam", "the exact lane of a carrier widened to f32 holds f32 block GEMMs, which no Metal chain reads; the q8 lane serves on this device")
}

//! a base mul_mm tile for every superblock member a carrier's kq lane can hold; false, said once, where `family`'s lane declines
def private tw_fc_kq_tiles(family : string) : bool {
    for (fmt in range(KQ_FMT_COUNT)) {
        let f = kq_fmt_of_slot(fmt)
        if (kq_sb(f) && !(kq_fmt_gpu_supported(f) && kq_has_mm_base_tile(f))) {
            return tower_flavor_fails(TowerDev.metal, family, "the kq lane's {f} member has no Metal tile on this device")
        }
    }
    return true
}

//! a FastConformer kq lane's slabs and binds into their pieces over its GEMM records (`fc_kq_records`, `tw_kq_bake`)
[cold_path, mint_only(description = "this converts a FastConformer kq lane's seats into its Metal slab, bind and q8 pieces")]
def private tw_fc_kq_bake(fc : TwFc; var b : TowerDevBuild) : bool {
    var inscope recs <- fc_kq_records(g_tw_fc_offs, fc.n_layer, fc.d, fc.ff, fc.front)
    return tw_kq_bake(fc, recs, b)
}

//! a kq lane's slabs and binds into their pieces (`#tower-dev-block`) over its GEMM records `recs`: the kq slab, every record's
//! bind, the Q8_0 seats' slab; false where a slab cannot be made
[cold_path, mint_only(description = "this converts a kq lane's seats into its Metal slab, bind and q8 pieces")]
def private tw_kq_bake(fc : TwFc; recs : array<Q8Region>; var b : TowerDevBuild) : bool {
    let built = tw_kq_records_attach(fc, recs)
    return false if (!built)
    tw_dev_put_slab(b, TW_FC_KQ_PIECE, g_tw_kq_fc)
    var inscope words : array<int64>
    for (bind in g_tw_kq_fc_binds) {
        words |> push_from([bind.woff, int64(int(bind.fmt)), int64(bind.qoff), int64(bind.soff), int64(bind.doff)])
    }
    tower_dev_put(b, TW_FC_KQ_BINDS_PIECE, words)
    if (g_tw_q8_fc.slab.buf != null && fc.qblob.n > 0l) {
        tw_dev_put_slab(b, TW_FC_Q8_PIECE, g_tw_q8_fc.slab)
    }
    return true
}

//! GigaAM's Metal device block (`#tower-dev-block`) off the GEMMs' source form `src` and the image's own planes `m`: the q8
//! slab and its regions, the kq slab and its binds, the mel panel, an f32 CTC head's panel - each into its piece; a Zapformer
//! carrier's with its front's slabs (`tw_zap_bake`)
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block")]
def private metal_gigaam_bake(m : GigaamModel; src : TowerSrc; var b : TowerDevBuild) : bool {
    g_tw_bake_src = src
    let ok = gigaam_is_zap(m) ? tw_zap_bake(m, src, b) : tw_ga_bake(m, src, b)
    g_tw_bake_src = TowerSrc()
    return ok
}

//! The Zapformer's Metal device block: the front's slabs off the leading rows of `src.rows` (`tower_zap_slabs_bake`), its GEMM
//! records in seat order (`tower_zap_recs`) - the q8 lane's slab and regions, the kq lane's slabs and a bind a record, the f16
//! lane none - the mel panel, and an f32 CTC head's panel off the rows behind the convs
[cold_path, mint_only(root = true, description = "this mints the Zapformer's Metal device block")]
def private tw_zap_bake(m : GigaamModel; src : TowerSrc; var b : TowerDevBuild) : bool {
    return false if (!metal_tower_init())
    let z = m.zap
    let nfront = min(zap_front_rows_n(z), src.rows.n)
    tower_zap_slabs_bake(m, PlaneF(p = src.rows.p, n = nfront), b, tower_zap_home(TowerDev.metal))
    var inscope recs <- tower_zap_recs(z)
    if (m.kq_lane) {
        var fc = TwFc(qblob = src.q, kq = src.kq, ks = src.ks, kq_lane = true, kq_repacked = m.kq_repacked)
        fc.kq_fmts = tower_zap_stage_seats(m, long_length(recs), g_tw_fc_gseats)
        return false if (!tw_kq_bake(fc, recs, b))
    } elif (m.q8) {
        return false if (!tw_q8_rg_bake(g_tw_q8_fc, recs, b))
    }
    let g = tw_ga_mel_geo(m)
    return false if (tw_ga_mel_panel(m, g) == null)
    tw_dev_put_slab(b, TW_GA_MEL_PIECE, g_tw_ga_mel_panel)
    if (m.head == GigaamHead.ctc && !m.ctc_f16) {
        return false if (!metal_gigaam_ctc_bake(m, PlaneF(p = plane_at(src.rows, nfront), n = src.rows.n - nfront), b))
    }
    st2_slab_free(g_tw_q8_fc.slab)
    st2_slab_free(g_tw_kq_fc)
    st2_slab_free(g_tw_ga_mel_panel)
    return true
}

[cold_path, mint_only(root = true, description = "this mints GigaAM's Metal device block")]
def private tw_ga_bake(m : GigaamModel; src : TowerSrc; var b : TowerDevBuild) : bool {
    return false if (!metal_tower_init())
    var fc = tw_fc_of_ga(m)
    fc.qblob = src.q
    fc.kq = src.kq
    fc.ks = src.ks
    if (fc.kq_lane) {
        return false if (!tw_fc_kq_bake(fc, b))
    } elif (!tw_fc_q8_bake(fc, b)) {
        return false
    }
    let g = tw_ga_mel_geo(m)
    return false if (tw_ga_mel_panel(m, g) == null)
    tw_dev_put_slab(b, TW_GA_MEL_PIECE, g_tw_ga_mel_panel)
    if (m.head == GigaamHead.ctc && !m.ctc_f16) {
        return false if (!metal_gigaam_ctc_bake(m, src.rows, b))
    }
    st2_slab_free(g_tw_q8_fc.slab)
    st2_slab_free(g_tw_kq_fc)
    st2_slab_free(g_tw_ga_mel_panel)
    return true
}

//! a FastConformer q8 lane's slab and region offsets into their pieces (`#tower-dev-block`); true with nothing put on another lane, false where it fails
[cold_path, mint_only(description = "this converts a FastConformer q8 lane's GEMMs into its Metal slab and offset pieces")]
def private tw_fc_q8_bake(fc : TwFc; var b : TowerDevBuild) : bool {
    return true if (!fc.q8)
    var inscope rg <- fc_q8_regions(g_tw_fc_offs, fc.n_layer, fc.d, fc.ff, fc.front, fc.proj)
    return tw_q8_rg_bake(g_tw_q8_fc, rg, b)
}

//! a Metal image's chain weights bound off its pieces; the f16-only planes need the half tensor form, the f32 blob serves without it
def private fc_weights_ready(fc : TwFc) : bool {
    return false if (fc.dev_backend != TowerDev.metal)
    let key = tw_dev_key(fc.dev)
    let bound = g_tw_q8_fc.slab.key == key && (!fc.q8 || g_tw_q8_fc.slab.buf != null) && (!fc.kq_lane || g_tw_kq_fc.key == key)
    return false if (!bound && !tw_fc_dev_bind(fc))
    return fc.q8 || fc.kq_lane || empty(fc.wblob) || tw_half_ready()
}

[arch(at="../ARCHITECTURE_GPU_TOWER_FC.md#tower-fc-rotary")]
def private fc_rot_attach(var c : FcGpuCtx; d, n_head, npos : int64) {
    let hs = d / n_head
    var r = FcRotPlanes(hs_pad = max(64l, round_up(hs, 32l)), nk64 = round_up(npos, 64l))
    let dp = n_head * r.hs_pad
    r.rs_q = GkRestrideArgs(rows = uint(npos), rows_pad = uint(c.mp), nheads = uint(n_head), hs = uint(hs), hsp = uint(r.hs_pad), sstride = uint(d))
    r.rs_kv = r.rs_q
    r.rs_kv.rows_pad = uint(r.nk64)
    r.ka = AttnArgs(qd = uint(dp), kv_dim = uint(dp), head_size = uint(r.hs_pad), kv_mul = 1u, npos = uint(npos), np32 = uint(r.nk64),
        scale = 1.0 / sqrt(float(hs)), qoff = 0u, qrows = uint(c.mp), window = 0u, softcap = 0.0, hass = 0u, uend = uint(npos))
    r.rope = GkRopeTabArgs(rows = uint(npos), qs = uint(d), col = 0u, d = uint(d), dh = uint(hs), coff = 0u, soff = 0u)
    r.bqp = buf_set_take(c.scratch, g_tw_pool, uint64(c.mp * dp * 4l))
    r.bkp = buf_set_take(c.scratch, g_tw_pool, uint64(r.nk64 * dp * 4l))
    r.bvp = buf_set_take(c.scratch, g_tw_pool, uint64(r.nk64 * dp * 4l))
    r.bop = buf_set_take(c.scratch, g_tw_pool, uint64(c.mp * dp * 4l))
    r.batt = buf_set_take(c.scratch, g_tw_pool, uint64(n_head * c.mp * r.nk64 * 2l))
    r.bstat = buf_set_take(c.scratch, g_tw_pool, uint64(n_head * c.mp * 2l * 4l))
    r.bcos = buf_set_take(c.scratch, g_tw_pool, uint64(npos * (hs / 2l) * 4l))
    r.bsin = buf_set_take(c.scratch, g_tw_pool, uint64(npos * (hs / 2l) * 4l))
    c.rot = r
}

//! the rope tables into the rotary planes; the family builds them for the encode's frames (`gigaam_rope_tables`), as its own
//! CPU blocks read them
[arch(at="../ARCHITECTURE_GPU_TOWER_FC.md#tower-fc-rotary")]
def private fc_rot_tables(c : FcGpuCtx; cos_t, sin_t : array<float>) {
    let n = c.npos * int64(c.rot.rope.dh / 2u)
    assert(long_length(cos_t) >= n && long_length(sin_t) >= n, "the rope tables hold fewer rows than the encode's frames")
    unsafe {
        memcpy(metal_buffer_contents(c.rot.bcos), addr(cos_t[0]), uint64(n * 4l))
        memcpy(metal_buffer_contents(c.rot.bsin), addr(sin_t[0]), uint64(n * 4l))
    }
}

//! false with the context ready to record - its scratch whole and, on the rotary form, the rope tables in; else true with the
//! context released and, where `counted`, the `memory` decline counted - a whole-encode chain's -1 counts nothing, the block
//! seat behind it answering for itself
def private fc_ctx_declined(var c : FcGpuCtx; rope_cos, rope_sin : array<float>; counted : bool = true) : bool {
    if (!c.scratch.short) {
        if (c.form.rotary) {
            fc_rot_tables(c, rope_cos, rope_sin)
        }
        return false
    }
    fc_ctx_release(c)
    if (counted) {
        tw_decline(MetalTowerDecline.memory)
    }
    return true
}

//! `fc_ctx_declined` on a form with no rope tables
def private fc_ctx_declined(var c : FcGpuCtx; counted : bool = true) : bool {
    let none : array<float>
    return fc_ctx_declined(c, none, none, counted)
}

def private fc_ctx_make(fc : TwFc; npos, ww : int64) : FcGpuCtx {
    let d = fc.d
    let n_head = fc.n_head
    let n_ff = fc.ff
    let form = fc.form
    let dh = d / n_head
    var c = FcGpuCtx(wwp = round_up(ww, 32l), ww = ww, n_head = n_head, form = form,
        nkp = round_up(npos, 64l), wwpad = round_up(ww, 64l))
    tw_ctx_make(c, unsafe(reinterpret<void?>(plane_at(fc.blob, 0l))), uint64(length(fc.blob) * 4l), fc.mapped,
        npos, d, n_ff, fc.eps, 0.5, uint64(max(c.wwp, 1l) * d * 4l))
    c.nk = fc.nk
    if (form.rotary) {
        fc_rot_attach(c, d, n_head, npos)
    } else {
        c.bposl = buf_set_take(c.scratch, g_tw_pool, c.bytes_pos)
        c.ka = fc_attn_args(d, dh, npos)
        c.dev_on = fc_dev_attach(c, d)
    }
    if (!c.dev_on && !form.rotary) {
        c.bytes_head = uint64(c.mp * dh * 4l)
        let bytes_kh = uint64(c.nkp * dh * 4l)
        let bytes_sc = uint64(c.mp * c.nkp * 4l)
        c.bqu = buf_set_take(c.scratch, g_tw_pool, c.bytes_head)
        c.bqv = buf_set_take(c.scratch, g_tw_pool, c.bytes_head)
        c.bkh = buf_set_take(c.scratch, g_tw_pool, bytes_kh)
        c.bvt = buf_set_take(c.scratch, g_tw_pool, bytes_kh)
        c.bph = buf_set_take(c.scratch, g_tw_pool, uint64(c.wwpad * dh * 4l))
        c.bsc = buf_set_take(c.scratch, g_tw_pool, bytes_sc)
        c.bsr = buf_set_take(c.scratch, g_tw_pool, uint64(c.mp * c.wwpad * 4l))
        c.bp = buf_set_take(c.scratch, g_tw_pool, bytes_sc)
        c.boh = buf_set_take(c.scratch, g_tw_pool, uint64(n_head * c.mp * dh * 4l))
        for (h in range64(n_head)) {
            c.u_heads[h] = uniform_u32(uint(h))
        }
        c.u_hs = uniform_u32(uint(dh))
        c.u_nkp = uniform_u32(uint(c.nkp))
        c.u_wwpad = uniform_u32(uint(c.wwpad))
    }
    if (!empty(fc.taps)) {
        c.btaps = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(fc.taps, 0l))), uint64(length(fc.taps) * 2l), fc.mapped)
        c.scratch.short = c.scratch.short || c.btaps == null   //! no f32 taps stand behind the halfword plane
    }
    let bytes_xh = uint64(max(c.mp * max(n_ff, 2l * d), c.wwp * d) * 2l)
    if (fc.q8 || fc.kq_lane) {
        c.q8 = fc.q8
        c.kq = fc.kq_lane
        c.bxh = pf_q8_mm_half() ? buf_set_take(c.scratch, g_tw_pool, bytes_xh, false) : null
    } elif (!empty(fc.wblob)) {
        c.wplane = true
        c.bwh = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(fc.wblob, 0l))), uint64(length(fc.wblob) * 2l), fc.mapped)
        c.bxh = buf_set_take(c.scratch, g_tw_pool, bytes_xh)
        c.f16w = c.bwh != null && c.bxh != null
        c.scratch.short = c.scratch.short || !c.f16w   //! no f32 GEMM stands behind the halfword plane
    }
    return <- c
}

def private fc_ctx_release(var c : FcGpuCtx) {
    buf_set_release(c.scratch, g_tw_pool)
    if (!c.dev_on && !c.form.rotary) {
        for (h in range64(c.n_head)) {
            pool_release(g_upool, c.u_heads[h], 4ul)
        }
        pool_release(g_upool, c.u_hs, 4ul)
        pool_release(g_upool, c.u_nkp, 4ul)
        pool_release(g_upool, c.u_wwpad, 4ul)
    }
    tw_ctx_release(c)
}

//! a GEMM's bias row-add, skipped where the family has none (a negative offset - parakeet's GEMMs carry no bias)
def private fc_bias(enc : MetalComputeEncoder?; c : FcGpuCtx; buf : MetalBuffer?; boff, d, n : int64) {
    if (boff >= 0l) {
        tw_bias(enc, buf, c.bblob, GkBiasActArgs(d = uint(d), nelem = uint(n), boff = uint(boff), act = BIAS_ACT_NONE))
    }
}

[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private fc_attention(enc : MetalComputeEncoder?; c : FcGpuCtx; lo : CanaryLayerOffs) {
    var ka = c.ka
    if (c.dev_on) {
        pf_enc_fc_attn_dev(enc, c.bq, c.bk, c.bv, c.bposl, c.bblob, uint64(lo.bias_u * 4l), uint64(lo.bias_v * 4l), c.dev, c.bao, ka, c.n_head)
        return
    }
    let dh = int64(ka.hs)
    let mp = c.mp
    for (h in range64(c.n_head)) {
        enc_fc_pack(enc, c.bq, c.bk, c.bv, c.bposl, c.bblob, uint64(lo.bias_u * 4l), c.bblob, uint64(lo.bias_v * 4l),
            c.bqu, c.bqv, c.bkh, c.bvt, c.bph, ka, c.u_heads[h], c.wwpad * dh)
        enc_f32_mm(enc, c.bkh, 0ul, c.bqu, c.bsc, 0ul, c.u_hs, c.u_nkp, mp, c.nkp)
        enc_f32_mm(enc, c.bph, 0ul, c.bqv, c.bsr, 0ul, c.u_hs, c.u_wwpad, mp, c.wwpad)
        enc_fc_softmax(enc, c.bsc, c.bsr, c.bp, ka, mp)
        enc_f32_mm(enc, c.bvt, 0ul, c.bp, c.boh, uint64(h) * c.bytes_head, c.u_nkp, c.u_hs, mp, dh)
    }
    enc_fc_unpack(enc, c.boh, c.bao, ka, mp * int64(ka.d))
}

[arch(at="../ARCHITECTURE_GPU_TOWER_FC.md#tower-fc-rotary")]
def private fc_rot_attention(enc : MetalComputeEncoder?; c : FcGpuCtx) {
    var ka = c.rot.ka
    var rs_q = c.rot.rs_q
    var rs_kv = c.rot.rs_kv
    let per_row = c.n_head * c.rot.hs_pad
    enc_head_pad(enc, c.bq, c.rot.bqp, rs_q, c.mp * per_row)
    enc_head_pad(enc, c.bk, c.rot.bkp, rs_kv, c.rot.nk64 * per_row)
    enc_head_pad(enc, c.bv, c.rot.bvp, rs_kv, c.rot.nk64 * per_row)
    tw_pad_attention(enc, c.rot.bqp, c.rot.bkp, c.rot.bvp, c.rot.batt, c.rot.bstat, c.rot.bop, c.bao, ka, rs_q,
        c.mp, c.rot.nk64, c.npos, c.n_head, c.rot.hs_pad)
}

//! The padded slab attention over head-padded q/k/v panels - the score slab, its row stats, the value GEMM - then the
//! unpad of the `npos` live rows into `bout`: the FastConformer rotary form's and the vision towers' unfused arm.
def private tw_pad_attention(enc : MetalComputeEncoder?; bq, bk, bv, batt, bstat, bop, bout : MetalBuffer?; var ka : AttnArgs;
                             var rs : GkRestrideArgs; mp, nk64, npos, n_head, hs_pad : int64) {
    enc_qk_mm(enc, bq, bk, batt, ka, mp, nk64, n_head)
    enc_rowstat(enc, batt, ka, bstat, null, npos, n_head)
    enc_av_mm(enc, batt, bv, bop, ka, bstat, mp, n_head, hs_pad)
    enc_head_unpad(enc, bop, bout, rs, npos * n_head * hs_pad)
}

//! the attention sublayer's projections and attention off the normed rows in ``bxb`` into ``bao``, in the form's projection order
def private fc_attn_sublayer(enc : MetalComputeEncoder?; c : FcGpuCtx; lo : CanaryLayerOffs; d : int64) {
    let npos = c.npos
    let mp = c.mp
    if (c.form.rotary) {
        fc_mm(enc, c, lo.v_w, c.bxb, c.bv, c.u_d, c.u_d, mp, d, d)
        fc_bias(enc, c, c.bv, lo.v_b, d, npos * d)
        var rope = c.rot.rope
        enc_tw_rope_tab(enc, c.bxb, c.rot.bcos, c.rot.bsin, rope, npos * d / 2l)
        fc_mm(enc, c, lo.q_w, c.bxb, c.bq, c.u_d, c.u_d, mp, d, d)
        fc_bias(enc, c, c.bq, lo.q_b, d, npos * d)
        fc_mm(enc, c, lo.k_w, c.bxb, c.bk, c.u_d, c.u_d, mp, d, d)
        fc_bias(enc, c, c.bk, lo.k_b, d, npos * d)
        fc_rot_attention(enc, c)
        return
    }
    fc_mm(enc, c, lo.q_w, c.bxb, c.bq, c.u_d, c.u_d, mp, d, d)
    fc_bias(enc, c, c.bq, lo.q_b, d, npos * d)
    fc_mm(enc, c, lo.k_w, c.bxb, c.bk, c.u_d, c.u_d, mp, d, d)
    fc_bias(enc, c, c.bk, lo.k_b, d, npos * d)
    fc_mm(enc, c, lo.v_w, c.bxb, c.bv, c.u_d, c.u_d, mp, d, d)
    fc_bias(enc, c, c.bv, lo.v_b, d, npos * d)
    fc_mm(enc, c, lo.pos_w, c.bpos, c.bposl, c.u_d, c.u_d, c.wwp, d, d)
    fc_attention(enc, c, lo)
}

//! the conv module's depthwise conv and norm off the GLU rows in ``bglu`` into ``bcvd``, the SiLU applied
[arch(at="../ARCHITECTURE_GPU_TOWER_FC.md#tower-fc-conv-ln")]
def private fc_conv_dw(enc : MetalComputeEncoder?; c : FcGpuCtx; lo : CanaryLayerOffs; d : int64) {
    let npos = c.npos
    if (c.form.conv_ln) {
        var dwa = GkDwConvRowsArgs(c = uint(d), k = uint(c.nk), t_in = uint(npos), woff = uint(lo.dw_w), boff = uint(lo.dw_b))
        if (c.btaps != null) {
            enc_ga_dwh(enc, c.bglu, c.bcvd, c.bblob, c.btaps, dwa, npos * d)
        } else {
            enc_ga_dw(enc, c.bglu, c.bcvd, c.bblob, dwa, npos * d)
        }
        enc_ln(enc, c.bcvd, c.bcvd, c.bblob, gk_ln_args(uint(d), uint(npos), c.eps, uint(lo.bn_w), uint(lo.bn_b)), npos)
        tw_act(enc, c.bcvd, GkBiasActArgs(d = 0u, nelem = uint(npos * d), boff = 0u, act = BIAS_ACT_SILU))
        return
    }
    var dwa = GkDwConvRowsArgs(c = uint(d), k = uint(c.nk), t_in = uint(npos), woff = uint(lo.dw_w), bnwoff = uint(lo.bn_w), bnboff = uint(lo.bn_b))
    if (c.form.tap_major) {
        enc_pk_dw(enc, c.bglu, c.bcvd, c.bblob, dwa, npos * d)
    } else {
        enc_cn_dw(enc, c.bglu, c.bcvd, c.bblob, dwa, npos * d)
    }
}

[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private fc_block(enc : MetalComputeEncoder?; c : FcGpuCtx; lo : CanaryLayerOffs; d, ff : int64) {
    let npos = c.npos
    let mp = c.mp
    enc_ln(enc, c.bx, c.bxb, c.bblob, gk_ln_args(uint(d), uint(npos), c.eps, uint(lo.nf1_w), uint(lo.nf1_b)), npos)
    fc_mm(enc, c, lo.ff1a_w, c.bxb, c.bh, c.u_d, c.u_ff, mp, ff, d)
    fc_bias(enc, c, c.bh, lo.ff1a_b, ff, npos * ff)
    tw_act(enc, c.bh, GkBiasActArgs(d = 0u, nelem = uint(npos * ff), boff = 0u, act = BIAS_ACT_SILU))
    fc_mm(enc, c, lo.ff1b_w, c.bh, c.bxb, c.u_ff, c.u_d, mp, d, ff)
    fc_bias(enc, c, c.bxb, lo.ff1b_b, d, npos * d)
    enc_g4a_axpy(enc, c.bx, c.bxb, GkAxpyArgs(nelem = uint(npos * d), scale = c.half, zero = 0u), npos * d)
    enc_ln(enc, c.bx, c.bxb, c.bblob, gk_ln_args(uint(d), uint(npos), c.eps, uint(lo.nat_w), uint(lo.nat_b)), npos)
    fc_attn_sublayer(enc, c, lo, d)
    fc_mm(enc, c, lo.o_w, c.bao, c.bxb, c.u_d, c.u_d, mp, d, d)
    fc_bias(enc, c, c.bxb, lo.o_b, d, npos * d)
    enc_add(enc, c.bx, 0ul, c.bxb, 0ul, c.u_totd, npos * d)
    enc_ln(enc, c.bx, c.bxb, c.bblob, gk_ln_args(uint(d), uint(npos), c.eps, uint(lo.ncv_w), uint(lo.ncv_b)), npos)
    fc_mm(enc, c, lo.pw1_w, c.bxb, c.bh, c.u_d, c.u_2d, mp, 2l * d, d)
    fc_bias(enc, c, c.bh, lo.pw1_b, 2l * d, npos * 2l * d)
    enc_g4a_glu(enc, c.bh, c.bglu, GkGatedRowsArgs(d = uint(d), nelem = uint(npos * d)), npos * d)
    fc_conv_dw(enc, c, lo, d)
    fc_mm(enc, c, lo.pw2_w, c.bcvd, c.bxb, c.u_d, c.u_d, mp, d, d)
    fc_bias(enc, c, c.bxb, lo.pw2_b, d, npos * d)
    enc_add(enc, c.bx, 0ul, c.bxb, 0ul, c.u_totd, npos * d)
    enc_ln(enc, c.bx, c.bxb, c.bblob, gk_ln_args(uint(d), uint(npos), c.eps, uint(lo.nf2_w), uint(lo.nf2_b)), npos)
    fc_mm(enc, c, lo.ff2a_w, c.bxb, c.bh, c.u_d, c.u_ff, mp, ff, d)
    fc_bias(enc, c, c.bh, lo.ff2a_b, ff, npos * ff)
    tw_act(enc, c.bh, GkBiasActArgs(d = 0u, nelem = uint(npos * ff), boff = 0u, act = BIAS_ACT_SILU))
    fc_mm(enc, c, lo.ff2b_w, c.bh, c.bxb, c.u_ff, c.u_d, mp, d, ff)
    fc_bias(enc, c, c.bxb, lo.ff2b_b, d, npos * d)
    enc_g4a_axpy(enc, c.bx, c.bxb, GkAxpyArgs(nelem = uint(npos * d), scale = c.half, zero = 0u), npos * d)
    enc_ln(enc, c.bx, c.bx, c.bblob, gk_ln_args(uint(d), uint(npos), c.eps, uint(lo.nout_w), uint(lo.nout_b)), npos)
}

def private fc_shape_ok(d, n_ff, n_head, nk, npos, ww : int64) : bool {
    let dh = n_head > 0l ? d / n_head : 0l
    return (d % 64l == 0l && n_ff % 64l == 0l && n_head * dh == d
        && dh % 64l == 0l && n_head <= int64(FC_MAX_HEADS) && nk % 2l == 1l && npos >= 1l && ww == 2l * npos - 1l)
}

[arch(at="../ARCHITECTURE_GPU_TOWER_FC.md#tower-fc-rotary")]
def private fc_rot_shape_ok(d, n_ff, n_head, nk, npos : int64) : bool {
    let dh = n_head > 0l ? d / n_head : 0l
    let slab = uint64(n_head * round_up(npos, 32l) * round_up(npos, 64l) * 2l)
    return (d % 64l == 0l && n_ff % 64l == 0l && n_head * dh == d && dh % 2l == 0l && dh <= 128l
        && nk % 2l == 1l && npos >= 1l && slab <= FC_DEV_SLAB_MAX_BYTES)
}

def private fc_form_shape_ok(form : FcForm; d, n_ff, n_head, nk, npos, ww : int64) : bool => (form.rotary
    ? fc_rot_shape_ok(d, n_ff, n_head, nk, npos) : fc_shape_ok(d, n_ff, n_head, nk, npos, ww))

def private fc_form_ready(form : FcForm) : bool => form.rotary ? pf_ga_ready() : pf_fc_ready(form.tap_major)

def private tw_count_encode(npos, n_layer : int64; f16 : bool) {
    g_tower_encodes++
    g_tower_rows += npos
    g_tower_blocks += n_layer
    if (f16) {
        g_tower_f16_encodes++
    }
}

//! A served encode's tail: the residual rows back to the host and the engage counters; false when the command buffer failed.
def private tw_readback(c : TwGpuCtx; ran : bool; var x : array<float>; d, n_layer : int64; f16 : bool = false) : bool {
    if (!ran) {
        return false
    }
    unsafe {
        memcpy(addr(x[0]), metal_buffer_contents(c.bx), uint64(c.npos * d * 4l))
    }
    tw_count_encode(c.npos, n_layer, f16)
    return true
}

var private g_tw_fc_replay = false
var private g_tw_said : table<string>   //! the overrides' announces already made

//! Under the asr_prof rail, replay the rotary chain's head restrides and slab trio after the encode for their device time
//! (`on`); the replay's two command buffers land inside the encode's host wall. Answers the setting it replaced.
def set_metal_fc_prof_replay(on : bool) : bool {
    let was = g_tw_fc_replay
    g_tw_fc_replay = on
    return was
}

//! The chain's device time under the asr_prof rail: its command buffer's GPU and recording ms, then, with the replay armed,
//! on the rotary form the head restrides and the slab trio over the last block's panels, `n_layer` times each in a command
//! buffer of its own.
[cold_path, arch(at="../ARCHITECTURE_GPU_TOWER_FC.md#tower-fc-rotary")]
def private fc_prof_device(c : FcGpuCtx; gpu_ms, rec_ms : double; n_layer : int64) {
    let p = c.form.prof
    asr_prof_add_ms("{p}.encode.gpu", gpu_ms)
    asr_prof_add_ms("{p}.encode.record", rec_ms)
    return if (!c.form.rotary || !g_tw_fc_replay)
    gpu_said_once(g_tw_said, LOG_INFO, "metal tower: ", "set_metal_fc_prof_replay(true) - the rotary chain replays its head restrides and slab trio after each encode, inside the encode's host wall")
    let per_row = c.n_head * c.rot.hs_pad
    var err = ""
    var ms = 0.0lf
    let restrided = with_compute_encoder_timed(g_queue, err, ms) $(enc : MetalComputeEncoder?) {
        var rs_q = c.rot.rs_q
        var rs_kv = c.rot.rs_kv
        for (_l in range64(n_layer)) {
            enc_head_pad(enc, c.bq, c.rot.bqp, rs_q, c.mp * per_row)
            enc_head_pad(enc, c.bk, c.rot.bkp, rs_kv, c.rot.nk64 * per_row)
            enc_head_pad(enc, c.bv, c.rot.bvp, rs_kv, c.rot.nk64 * per_row)
            enc_head_unpad(enc, c.rot.bop, c.bao, rs_q, c.npos * per_row)
        }
    }
    if (restrided) {
        asr_prof_add_ms("{p}.encode.gpu.restride", ms)
    }
    let attended = with_compute_encoder_timed(g_queue, err, ms) $(enc : MetalComputeEncoder?) {
        var ka = c.rot.ka
        for (_l in range64(n_layer)) {
            enc_qk_mm(enc, c.rot.bqp, c.rot.bkp, c.rot.batt, ka, c.mp, c.rot.nk64, c.n_head)
            enc_rowstat(enc, c.rot.batt, ka, c.rot.bstat, null, c.npos, c.n_head)
            enc_av_mm(enc, c.rot.batt, c.rot.bvp, c.rot.bop, ka, c.rot.bstat, c.mp, c.n_head, c.rot.hs_pad)
        }
    }
    if (attended) {
        asr_prof_add_ms("{p}.encode.gpu.attn", ms)
    }
}

//! The FastConformer chain's one command buffer as `encode` records it, then the readback into `x` with each route's engage counted and the context released; false where the command buffer failed, the decline counted where `counted`.
def private fc_submit(var c : FcGpuCtx; @scratch var x : array<float>; d, n_layer : int64; counted : bool; encode : block<(enc : MetalComputeEncoder?) : void>) : bool {
    var err = ""
    var gpu_ms = 0.0lf
    var rec_ms = 0.0lf
    let ran = with_compute_encoder_timed(g_queue, err, gpu_ms, rec_ms) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        if (!c.form.rotary) {
            enc_tw_rel_sincos(enc, c.bpos, GkRelSinCosArgs(d = uint(d), tt = uint(c.npos), rows_pad = uint(c.wwp)), c.wwp * d)
        }
        invoke(encode, enc)
    }
    if (ran) {
        ensure_length(x, c.npos * d)
    }
    let served = tw_readback(c, ran, x, d, n_layer, c.f16w)
    if (served && c.dev_on) {
        g_tw_fc_dev_encodes++
    }
    if (served && g_asr_prof_on) {
        fc_prof_device(c, gpu_ms, rec_ms, n_layer)
    }
    if (served && c.form.holds_rows) {
        tw_rows_keep(c.bx, c.bytes_row, c.npos * d)
    }
    fc_ctx_release(c)
    return served || (counted && tw_decline(MetalTowerDecline.gpu_error))
}

var private g_tw_rows : MetalBuffer?   //!< the last served encode's rows [mp][d] - a FastConformer's or the Zapformer's - held past the encode for the head's decode
var private g_tw_rows_bytes = 0ul
var private g_tw_rows_elems = 0l
var private g_tw_rows_gen = 0ul        //!< the served encodes that held their rows, counted: each hold's generation
var private g_tw_rows_held_gen = 0ul   //!< the held rows' generation, 0 where none are held

//! The held rows given back to the pool: an encode is starting, or the driver is shutting down.
def private tw_rows_drop {
    if (g_tw_rows != null) {
        pool_release(g_tw_pool, g_tw_rows, g_tw_rows_bytes)
        g_tw_rows = null
    }
    g_tw_rows_elems = 0l
    g_tw_rows_held_gen = 0ul
}

//! A served encode's `elems` rows in the pool's `buf` of `bytes` held on the device under a new generation; the encode gives up
//! its buffer (`buf` left null), the previous hold goes back to the pool.
def private tw_rows_keep(var buf : MetalBuffer?&; bytes : uint64; elems : int64) {
    tw_rows_drop()
    g_tw_rows = buf
    g_tw_rows_bytes = bytes
    g_tw_rows_elems = elems
    g_tw_rows_gen++
    g_tw_rows_held_gen = g_tw_rows_gen
    buf = null
}

//! The generation of the encoder rows the tower holds on the device, 0 where it holds none - what a family session records
//! right after its encode (`register_tower_rows_gen`).
def metal_tower_rows_gen() : uint64 => g_tw_rows != null ? g_tw_rows_held_gen : 0ul

//! The device buffer holding the encoder rows of generation `gen` (`elems` floats, row-padded to whole 32-row tiles) where the
//! tower still holds them - no encode has started since the one the session recorded; else null.
def metal_tower_enc_rows(gen : uint64; elems : int64) : MetalBuffer?
    => (gen != 0ul && g_tw_rows != null && g_tw_rows_held_gen == gen && g_tw_rows_elems == elems) ? g_tw_rows : null

//! The element count of the encoder rows the tower holds on the device for a transducer decode, 0 where it holds none.
def metal_tower_held_rows_elems() : int64 => g_tw_rows != null ? g_tw_rows_elems : 0l

//! the FastConformer chain from the shape gate on as ONE command buffer on the image's lane, the projector behind it under `fc.proj` (its rows into `out`)
def private fc_run(fc : TwFc; @scratch var x : array<float>; @scratch var out : array<float>; npos, ww : int64) : bool {
    let d = fc.d
    let pn = fc.proj.rows
    if (!fc_form_shape_ok(fc.form, d, fc.ff, fc.n_head, fc.nk, npos, ww) || pn % 64l != 0l) {
        return tw_decline(MetalTowerDecline.shape)
    }
    if (!metal_tower_init() || !fc_form_ready(fc.form) || !fc_weights_ready(fc)) {   //! per-encode: re-arms after any shutdown seat
        return tw_decline(MetalTowerDecline.device)
    }
    residency_flush()   //! pin/commit before the first submission (the post-CPU-front slack)
    var c <- fc_ctx_make(fc, npos, ww)
    return false if (fc_ctx_declined(c))
    let bytes_p = uint64(c.mp * pn * 4l)
    var bp = pn > 0l ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_p) : null
    var u_p = pn > 0l ? uniform_u32(uint(pn)) : null
    upload_rows_padded(c.bx, unsafe(addr(x[0])), npos, c.mp, d)
    let served = fc_submit(c, x, d, fc.n_layer, true) $(enc) {
        for (l in range64(fc.n_layer)) {
            fc_block(enc, c, g_tw_fc_offs[l], d, fc.ff)
        }
        if (bp != null) {
            fc_mm(enc, c, fc.proj.woff, c.bx, bp, c.u_d, u_p, c.mp, pn, d)
            fc_bias(enc, c, bp, fc.proj_b, pn, npos * pn)
        }
    }
    if (bp != null) {
        if (served) {
            out |> resize(npos * pn)   // the encode's rows exactly: a shorter window's soft tokens are fewer than the last one's
            unsafe {
                memcpy(addr(out[0]), metal_buffer_contents(bp), uint64(npos * pn * 4l))
            }
        }
        pool_release(g_tw_pool, bp, bytes_p)
        pool_release(g_upool, u_p, 4ul)
    }
    return served
}

//! A FastConformer family as the Metal chain reads it, the twin of Vulkan's `VtFc`: the f32 blob, the block dims and the
//! form; its block offsets ride `g_tw_fc_offs`, mapped onto canary's record.
struct private TwFc {
    blob : PlaneF = PlaneF()
    wblob : PlaneU16 = PlaneU16()   //!< the GEMMs as the family's own halfwords, where the f32 blob holds none; empty otherwise
    taps : PlaneU16 = PlaneU16()    //!< the conv_ln form's depthwise taps as the family's own halfwords, the layer offsets indexing it; empty: in the f32 blob
    qblob : PlaneI8 = PlaneI8()     //!< the q8 lane's GEMM planes on a CPU-form model, the bake's source; a Metal image carries the slab instead
    qscales : PlaneF = PlaneF()
    mapped : bool
    q8 : bool
    front : Q8Region[3]             //!< a rel-form front's GEMMs in the lane's planes (`fc_front_records`); no rows where the front is not the chain's
    proj : Q8Region                 //!< canary's projector behind the blocks, `rows` wide; no rows where the family has none
    proj_b : int64 = -1l
    kq_lane : bool                 //!< the block GEMMs are the carrier's own planes (GigaAM's kq lane): each a seat in `g_tw_fc_gseats`
    kq_repacked : bool              //!< ... in the CPU backend's interleave, which the chain reads no GEMM over: it declines
    kq : PlaneU8 = PlaneU8()        //!< ... the K-quant planes the seats index
    ks : PlaneU8 = PlaneU8()
    kq_fmts : uint                  //!< ... the K-quant members' format slots, a bit each
    dev_backend : TowerDev          //!< the device block the model's image carries (`#tower-dev-block`): `metal` binds its pieces
    dev : PlaneU8 = PlaneU8()
    devplan : PlaneI64 = PlaneI64()
    d : int64
    ff : int64
    n_head : int64
    nk : int64
    n_layer : int64
    eps : float
    form : FcForm
}

var private @scratch @exact_size g_tw_fc_offs : array<CanaryLayerOffs>   //!< the FastConformer encode's block offsets, the family's record mapped onto canary's

def private tw_fc_offs_size(n_layer : int64) {
    g_tw_fc_offs |> reserve(n_layer)
    g_tw_fc_offs |> resize(n_layer)
}

def private tw_fc_of_cn(t : CanaryEncoder) : TwFc {
    tw_fc_offs_size(t.n_layer)
    for (l in range64(t.n_layer)) {
        g_tw_fc_offs[l] = t.layers[l]
    }
    return TwFc(blob = t.blob, wblob = t.gemm_f16 ? t.wblob : PlaneU16(), qblob = t.qblob, qscales = t.qscales, mapped = t.image_map != null,
        q8 = t.q8, front = fc_front_records(t.c3_w, t.c6_w, t.pre_w, t.n_sub_ch, t.n_mel, t.d_model),
        proj = Q8Region(woff = t.proj_w, n = t.d_model, rows = t.proj_dim), proj_b = t.proj_b,
        dev_backend = t.dev_backend, dev = t.dev, devplan = t.devplan, d = t.d_model, ff = t.n_ff, n_head = t.n_head,
        nk = t.conv_kernel, n_layer = t.n_layer, eps = t.eps, form = FcForm(prof = "cn"))
}

//! parakeet's block offsets in the shared chain's layout: the same regions, no GEMM biases (-1)
def private tw_fc_of_pk(t : ParakeetModel) : TwFc {
    tw_fc_offs_size(t.n_layer)
    for (l in range64(t.n_layer)) {
        g_tw_fc_offs[l] = pk_fc_layer(pk_layer_offsets(t, l))
    }
    let nseats = parakeet_fc_seat_count(t)   // a Metal image's binds stand in for the seats
    g_tw_fc_gseats |> reserve(nseats)
    g_tw_fc_gseats |> resize(nseats)
    let kq_fmts = nseats > 0l ? parakeet_fc_record_seats(t, g_tw_fc_gseats) : 0u
    return TwFc(blob = t.blob, wblob = t.gemm_f16 ? t.wblob : PlaneU16(), qblob = t.qblob, qscales = t.qscales, mapped = t.image_map != null,
        kq_lane = t.kq_lane, kq_repacked = t.kq_repacked, kq = t.kq_lane ? t.kq : PlaneU8(), ks = t.kq_lane ? t.ks : PlaneU8(), kq_fmts = kq_fmts,
        q8 = t.q8, front = fc_front_records(t.c3_w, t.c6_w, t.pre_w, t.n_sub_ch, t.n_mel, t.n_state),
        dev_backend = t.dev_backend, dev = t.dev, devplan = t.devplan, d = t.n_state, ff = 4l * t.n_state, n_head = t.n_head,
        nk = t.n_conv_kernel, n_layer = t.n_layer, eps = t.eps, form = FcForm(tap_major = true, holds_rows = true, prof = "pk"))
}

def private tw_fc_of_ga(m : GigaamModel) : TwFc {
    tw_fc_offs_size(m.n_layer)
    for (l in range64(m.n_layer)) {
        g_tw_fc_offs[l] = gigaam_layer_offsets(m, l)
    }
    let nseats = m.kq_lane && m.dev_backend == TowerDev.none ? m.n_layer * FC_GEMM_RECORDS : 0l   // a Metal image's binds stand in for the seats
    g_tw_fc_gseats |> reserve(nseats)
    g_tw_fc_gseats |> resize(nseats)
    let kq_fmts = nseats > 0l ? gigaam_fc_record_seats(m, g_tw_fc_gseats) : 0u
    return TwFc(blob = m.blob, wblob = m.gemm_f16 ? m.wblob : PlaneU16(), taps = m.dw_f16 ? m.wblob : PlaneU16(), qblob = m.qblob, qscales = m.qscales, mapped = m.image_map != null,
        q8 = m.q8, kq_lane = m.kq_lane, kq_repacked = m.kq_repacked, dev_backend = m.dev_backend, dev = m.dev, devplan = m.devplan,
        kq = m.kq_lane ? m.kq : PlaneU8(), ks = m.kq_lane ? m.ks : PlaneU8(), kq_fmts = kq_fmts,
        d = m.d_model, ff = m.n_ff, n_head = m.n_head, nk = m.conv_kernel, n_layer = m.n_layer, eps = m.eps,
        form = FcForm(tap_major = true, rotary = true, conv_ln = true, holds_rows = true, prof = "ga"))
}

//! the canary block loop and projector as ONE command buffer on the image's lane, soft tokens into `st.out`; the knob and flavor declines come first
[hot_path]
def private metal_canary_blocks(t : CanaryEncoder; var st : CanaryState; npos, ww : int64) : bool {
    tw_rows_drop()
    return tw_seat_gate(t.dev_backend) && fc_run(tw_fc_of_cn(t), st.x, st.out, npos, ww)
}

//! One GEMM of a projector: the weight's and bias's float offsets in the f32 blob, its output width, the activation behind its bias
struct private TwProjStage {
    w : int64
    b : int64
    n : int64
    act : uint
}

//! A tower's projector on the device (`#tower-dev-block`): the `d`-wide rows `x` through stage `a`, then `b` where it has a width,
//! each GEMM on the image's lane (`fc_lane_mm`: slab `q`'s region under `q8`, the halfwords in `bwh` where it is bound, else the f32
//! blob) with its bias from `bblob`, read back into `out`; false with the decline counted where it cannot serve
[hot_path]
def private tw_proj_rows(q : TwQ8Rg; q8 : bool; bwh, bblob : MetalBuffer?; x : array<float>; @scratch var out : array<float>; npos, d : int64;
                         a : TwProjStage; b : TwProjStage = TwProjStage()) : bool {
    let pdim = b.n > 0l ? b.n : a.n
    if (d % 64l != 0l || a.n % 64l != 0l || pdim % 64l != 0l || long_length(x) < npos * d) {
        return tw_decline(MetalTowerDecline.shape)
    }
    return tw_decline(MetalTowerDecline.device) if (bblob == null || !metal_tower_init())
    let f16w = bwh != null
    let mp = round_up(npos, 32l)
    let bytes_x = uint64(mp * d * 4l)
    let bytes_h = uint64(mp * a.n * 4l)
    let bytes_y = uint64(mp * pdim * 4l)
    let bytes_xh = uint64(mp * max(d, a.n) * 2l)
    var bx = pool_acquire_pinned(g_tw_pool, g_dev, bytes_x)
    var bh = pool_acquire_pinned(g_tw_pool, g_dev, bytes_h)
    var by = b.n > 0l ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_y) : bh
    var bxh = (f16w || (q8 && pf_q8_mm_half())) ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_xh) : null
    unsafe {
        memcpy(metal_buffer_contents(bx), addr<void const?>(x[0]), uint64(npos * d * 4l))
    }
    var u_d = uniform_u32(uint(d))
    var u_a = uniform_u32(uint(a.n))
    var u_p = uniform_u32(uint(pdim))
    var err = ""
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        fc_lane_mm(enc, q, q8, f16w, bwh, bblob, bxh, a.w, bx, bh, u_d, u_a, mp, a.n, d)
        tw_bias(enc, bh, bblob, GkBiasActArgs(d = uint(a.n), nelem = uint(npos * a.n), boff = uint(a.b), act = a.act))
        if (b.n > 0l) {
            fc_lane_mm(enc, q, q8, f16w, bwh, bblob, bxh, b.w, bh, by, u_a, u_p, mp, b.n, a.n)
            tw_bias(enc, by, bblob, GkBiasActArgs(d = uint(b.n), nelem = uint(npos * b.n), boff = uint(b.b), act = b.act))
        }
    }
    if (ran) {
        out |> resize(npos * pdim)   // the encode's rows exactly: a shorter window's soft tokens are fewer than the last one's
        unsafe {
            memcpy(addr(out[0]), metal_buffer_contents(by), uint64(npos * pdim * 4l))
        }
    }
    pool_release(g_tw_pool, bx, bytes_x)
    pool_release(g_tw_pool, bh, bytes_h)
    if (b.n > 0l) {
        pool_release(g_tw_pool, by, bytes_y)
    }
    if (bxh != null) {
        pool_release(g_tw_pool, bxh, bytes_xh)
    }
    pool_release(g_upool, u_d, 4ul)
    pool_release(g_upool, u_a, 4ul)
    pool_release(g_upool, u_p, 4ul)
    return ran || tw_decline(MetalTowerDecline.device)
}

var private @scratch g_tw_cn_bufs : array<MetalBuffer?>   //!< the canary front's pooled buffers of one encode, taken and given back inside it
let private TW_MEL_FLOOR = 5.960464477539063e-08   //! 2^-24, the CPU fronts' log guard
let private CONV0_KDP = 32l   //! the fronts' first conv's column width: its nine taps on the GEMM's k lattice

//! One FastConformer subsample front's convs on the device, canary's and parakeet's: the first conv as the im2col GEMM, the two
//! depthwise stride-2 convs on the family's tap layout, the 1x1 convs and the pre-projection on the family's GEMM route
struct private TwFcFront {
    tap_major : bool        //! parakeet's [9][ch] taps on the depthwise stamp; canary's are channel-major
    q8 : bool               //! the 1x1 convs and the pre-projection off the q8 slab, `bfxh` the half feed where the ladder reads one
    kq : bool               //! ... off their kq-lane seats (`fc_kq_mm`), the same feed
    f16w : bool             //! ... else on the half tensor GEMM over the halfwords in `bwh`
    bwh : MetalBuffer?
    bblob : MetalBuffer?
    bfxh : MetalBuffer?
    bw0 : MetalBuffer?      //! the first conv's [ch][CONV0_KDP] panel
    c0_b : int64
    c3_w : int64
    c3_b : int64
    c6_w : int64
    c6_b : int64
    pre_w : int64
    pre_b : int64
    n_mel : int64
    n_len : int64
    rows0 : int64
    mp0 : int64
    rows2 : int64
    mp2 : int64
    rows3 : int64
    mp3 : int64
    mpt : int64
    nch : int64
    feat : int64
    d : int64
    tt : int64
    d2 : GkDwConv2dArgs
    d5 : GkDwConv2dArgs
    axf : GkFeatShuffleArgs
    u_k0 : MetalBuffer?
    u_nch : MetalBuffer?
    u_feat : MetalBuffer?
    u_d : MetalBuffer?
}

//! one of the front's GEMMs on the family's route (`fc_route_mm`)
def private tw_fc_front_mm(enc : MetalComputeEncoder?; f : TwFcFront; woff : int64; bx, by, bk, bn : MetalBuffer?; rows, nd, kdim : int64) {
    fc_route_mm(enc, f.kq, f.q8, f.f16w, f.bwh, f.bblob, f.bfxh, woff, bx, by, bk, bn, rows, nd, kdim)
}

def private tw_fc_front_convs(enc : MetalComputeEncoder?; var f : TwFcFront; bmel, bcol0, y0, y2, y3, y5, y6, xf, out : MetalBuffer?) {
    enc_im2col2d(enc, bmel, bcol0, GkIm2col2dArgs(iw = uint(f.n_mel), ih = uint(f.n_len), cin = 1u, sstride = 1u, kdp = uint(CONV0_KDP), rows = uint(f.rows0), soff = 0u), f.rows0 * CONV0_KDP)
    enc_f32_mm(enc, f.bw0, 0ul, bcol0, y0, 0ul, f.u_k0, f.u_nch, f.mp0, f.nch)
    tw_bias(enc, y0, f.bblob, GkBiasActArgs(d = uint(f.nch), nelem = uint(f.rows0 * f.nch), boff = uint(f.c0_b), act = BIAS_ACT_RELU))
    if (f.tap_major) {
        enc_pk_dw2d(enc, y0, y2, f.bblob, f.d2, f.rows2 * f.nch)
    } else {
        enc_cn_dw2d(enc, y0, y2, f.bblob, f.d2, f.rows2 * f.nch)
    }
    tw_fc_front_mm(enc, f, f.c3_w, y2, y3, f.u_nch, f.u_nch, f.mp2, f.nch, f.nch)
    tw_bias(enc, y3, f.bblob, GkBiasActArgs(d = uint(f.nch), nelem = uint(f.rows2 * f.nch), boff = uint(f.c3_b), act = BIAS_ACT_RELU))
    if (f.tap_major) {
        enc_pk_dw2d(enc, y3, y5, f.bblob, f.d5, f.rows3 * f.nch)
    } else {
        enc_cn_dw2d(enc, y3, y5, f.bblob, f.d5, f.rows3 * f.nch)
    }
    tw_fc_front_mm(enc, f, f.c6_w, y5, y6, f.u_nch, f.u_nch, f.mp3, f.nch, f.nch)
    tw_bias(enc, y6, f.bblob, GkBiasActArgs(d = uint(f.nch), nelem = uint(f.rows3 * f.nch), boff = uint(f.c6_b), act = BIAS_ACT_RELU))
    enc_pk_xf(enc, y6, xf, f.axf, f.mpt * f.feat)
    tw_fc_front_mm(enc, f, f.pre_w, xf, out, f.u_feat, f.u_d, f.mpt, f.d, f.feat)
    tw_bias(enc, out, f.bblob, GkBiasActArgs(d = uint(f.d), nelem = uint(f.tt * f.d), boff = uint(f.pre_b), act = BIAS_ACT_NONE))
}

//! The canary front whole, off the windowed frames `st.xw`, as ONE command buffer: the mel, the subsample stack and the
//! input projection into `st.x`, the CPU front's stages in its order. A stage's valid rows are its conv's image height:
//! a row past them reads as the zero the CPU masks it to. Answers the encoder rows, or -1 where it declined: the CPU front runs a CPU image's, a Metal image's refuses by name.
[hot_path, arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_canary_front(t : CanaryEncoder; var st : CanaryState) : int64 {   // nolint:STYLE038 — the dispatch chain is the shape
    if (cpu_flavor_pinned() || t.dev_backend != TowerDev.metal) {
        return -1l
    }
    let d = t.d_model
    let nch = t.n_sub_ch
    let n_mel = t.n_mel
    let n_fft = t.n_fft
    let n_bins = t.n_fb
    let n_len = st.n_len
    let t1 = conv_s2_out(n_len)
    let w1 = conv_s2_out(n_mel)
    let t2 = conv_s2_out(t1)
    let w2 = conv_s2_out(w1)
    let tt = conv_s2_out(t2)
    let w3 = conv_s2_out(w2)
    let l0 = conv_s2_out(st.n_valid)   //! the valid rows of each stage: the CPU front's length mask
    let l2 = conv_s2_out(l0)
    let feat = w3 * nch
    let bytes_y0 = uint64(t1 * w1 * nch * 4l)
    if (n_len < 1l || nch % 64l != 0l || feat % 32l != 0l || n_mel % 64l != 0l || n_fft % 32l != 0l || d % 64l != 0l
            || bytes_y0 > uint64(PK_FRONT_MAX_BYTES) || !metal_tower_init() || !pf_cn_front_ready()) {
        return -1l
    }
    let mapped = t.image_map != null
    let lay = cn_front_lay(t)
    var bw0 = tw_dev_buffer(t.dev, t.devplan, TW_FC_CONV0_PIECE, mapped)
    var bfront = tw_dev_buffer(t.dev, t.devplan, TW_CN_FRONT_PIECE, mapped)
    var bwh = t.gemm_f16 ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wblob, 0l))), uint64(length(t.wblob) * 2l), mapped) : null
    if (bw0 == null || bfront == null || (t.gemm_f16 && bwh == null) || !fc_weights_ready(tw_fc_of_cn(t))) {
        tw_decline(MetalTowerDecline.device)
        return -1l
    }
    residency_flush()
    let mp = round_up(n_len, 32l)
    let rows0 = t1 * w1
    let mp0 = round_up(rows0, 32l)
    let rows2 = t2 * w2
    let rows3 = tt * w3
    let mp2 = round_up(rows2, 32l)
    let mp3 = round_up(rows3, 32l)
    let mpt = round_up(tt, 32l)
    let dft_out_pad = round_up(2l * n_bins, 64l)
    let ldpow = round_up(n_bins, 32l)
    var bblob = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.blob, 0l))), uint64(length(t.blob) * 4l), t.image_map != null)
    let sizes = fixed_array(uint64(mp * n_fft * 4l), uint64(mp * dft_out_pad * 4l), uint64(mp * ldpow * 4l), uint64(mp * n_mel * 4l),
        uint64(mp0 * nch * 4l), uint64(mp2 * nch * 4l), uint64(mp2 * nch * 4l), uint64(mp3 * nch * 4l), uint64(mp3 * nch * 4l),
        uint64(mpt * feat * 4l), uint64(mpt * d * 4l), uint64(mp0 * CONV0_KDP * 4l), uint64(max(mp2 * nch, mpt * feat) * 2l))
    g_tw_cn_bufs |> resize(length(sizes))
    assume bufs = g_tw_cn_bufs
    for (b, n in bufs, sizes) {
        b = pool_acquire_pinned(g_tw_pool, g_dev, n)
    }
    upload_rows_strided(bufs[0], unsafe(addr<float const?>(st.xw[0])), n_len, n_fft, n_fft)
    zero_rows(bufs[0], n_len, mp, n_fft)
    unsafe {   //! the depthwise convs write their live rows alone, and the GEMM behind each reads the row pad: zero it, the buffers are pooled
        memset8(reinterpret<uint8?>(metal_buffer_contents(bufs[5])) + rows2 * nch * 4l, 0u8, int((mp2 - rows2) * nch * 4l))
        memset8(reinterpret<uint8?>(metal_buffer_contents(bufs[7])) + rows3 * nch * 4l, 0u8, int((mp3 - rows3) * nch * 4l))
    }
    var u_kfft = uniform_u32(uint(n_fft))
    var u_dft = uniform_u32(uint(dft_out_pad))
    var u_nbins = uniform_u32(uint(n_bins))
    var u_ldpow = uniform_u32(uint(ldpow))
    var u_totpow = uniform_u32(uint(mp * ldpow))
    var u_nmel = uniform_u32(uint(n_mel))
    var u_nch = uniform_u32(uint(nch))
    var u_k0 = uniform_u32(uint(CONV0_KDP))
    var u_feat = uniform_u32(uint(feat))
    var u_d = uniform_u32(uint(d))
    var u_tot2 = uniform_u32(uint(rows2 * nch))
    var u_tot3 = uniform_u32(uint(rows3 * nch))
    var u_totd = uniform_u32(uint(tt * d))
    var kn = GkMelNormArgs(n_mel = uint(n_mel), n_frames = uint(n_len), valid = uint(min(st.n_valid, n_len)), mfloor = TW_MEL_FLOOR)   //! 2^-24, the CPU form's log guard
    let d2 = GkDwConv2dArgs(iw = uint(w1), ih = uint(t1), ih_valid = uint(min(l0, t1)), ch = uint(nch), woff = uint(t.c2_w), boff = uint(t.c2_b))
    let d5 = GkDwConv2dArgs(iw = uint(w2), ih = uint(t2), ih_valid = uint(min(l2, t2)), ch = uint(nch), woff = uint(t.c5_w), boff = uint(t.c5_b))
    let axf = GkFeatShuffleArgs(w = uint(w3), ch = uint(nch), t = uint(tt), rows_pad = uint(mpt))
    let half_feed = t.gemm_f16 || (t.q8 && pf_q8_mm_half())
    var front = TwFcFront(tap_major = false, q8 = t.q8, f16w = t.gemm_f16, bwh = bwh, bblob = bblob, bfxh = half_feed ? bufs[12] : null, bw0 = bw0, c0_b = t.c0_b, c3_w = t.c3_w, c3_b = t.c3_b,
        c6_w = t.c6_w, c6_b = t.c6_b, pre_w = t.pre_w, pre_b = t.pre_b, n_mel = n_mel, n_len = n_len, rows0 = rows0, mp0 = mp0, rows2 = rows2, mp2 = mp2,
        rows3 = rows3, mp3 = mp3, mpt = mpt, nch = nch, feat = feat, d = d, tt = tt, d2 = d2, d5 = d5, axf = axf, u_k0 = u_k0, u_nch = u_nch, u_feat = u_feat, u_d = u_d)
    var err = ""
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        enc_f32_mm(enc, bfront, uint64(lay.tw), bufs[0], bufs[1], 0ul, u_kfft, u_dft, mp, dft_out_pad)
        enc_q3a_pow(enc, bufs[1], bufs[2], u_nbins, u_dft, u_ldpow, u_totpow, mp * ldpow)
        enc_f32_mm(enc, bfront, uint64(lay.fil), bufs[2], bufs[3], 0ul, u_ldpow, u_nmel, mp, n_mel)
        enc_cn_melnorm(enc, bufs[3], kn, n_mel)
        tw_fc_front_convs(enc, front, bufs[3], bufs[11], bufs[4], bufs[5], bufs[6], bufs[7], bufs[8], bufs[9], bufs[10])
    }
    if (ran) {
        ensure_length(st.x, tt * d)
        unsafe {
            memcpy(addr(st.x[0]), metal_buffer_contents(bufs[10]), uint64(tt * d * 4l))
        }
        g_tower_convs++
    }
    for (b, n in bufs, sizes) {
        pool_release(g_tw_pool, b, n)
    }
    for (u in fixed_array(u_kfft, u_dft, u_nbins, u_ldpow, u_totpow, u_nmel, u_nch, u_k0, u_feat, u_d, u_tot2, u_tot3, u_totd)) {
        pool_release(g_upool, u, 4ul)
    }
    return ran ? tt : -1l
}

let private PK_FRONT_MAX_BYTES = 1073741824l   //!< the first conv's output a clip may ask of the device (~5 minutes of audio): a longer clip's encode refuses by name

//! The parakeet encode whole - the subsample front, the pre-projection and the block loop - as ONE command
//! buffer off the mel, the CPU chain's stages in its order. Answers the frame count, or -1 with nothing counted
//! where the front cannot serve: the CPU chain runs a CPU image's then (a Metal image's refuses by name), and the block seat answers for itself.
[hot_path, arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_parakeet_encode(t : ParakeetModel; var st : ParakeetState) : int64 {   // nolint:STYLE038 — the dispatch chain is the shape
    return -1l if (!tw_seat_gate(t.dev_backend))
    let d = t.n_state
    let nch = t.n_sub_ch
    let n_len = st.mel.n_len
    let y0_geo = pk_front_args(t.n_mel, n_len, nch)   //! mel -> y0 [t1 x w1 x nch]
    let t1 = int64(y0_geo.oh)
    let w1 = int64(y0_geo.ow)
    let y2_geo = pk_front_args(w1, t1, nch)           //! -> y2 [t2 x w2 x nch], the first 1x1 conv's rows
    let rows2 = int64(y2_geo.oh) * int64(y2_geo.ow)
    let y5_geo = pk_front_args(int64(y2_geo.ow), int64(y2_geo.oh), nch)   //! -> y5 [tt x w3 x nch], the second's
    let tt = int64(y5_geo.oh)
    let w3 = int64(y5_geo.ow)
    let rows3 = tt * w3
    let feat = w3 * nch
    let ww = 2l * tt - 1l
    let rows0 = t1 * w1
    let mp0 = round_up(rows0, 32l)
    let bytes_y0 = uint64(rows0 * nch * 4l)
    if (n_len < 1l || tt > parakeet_max_frames() || nch % 64l != 0l || feat % 32l != 0l || bytes_y0 > uint64(PK_FRONT_MAX_BYTES)
            || !fc_shape_ok(d, 4l * d, t.n_head, t.n_conv_kernel, tt, ww)
            || !metal_tower_init() || !pf_fc_ready(true) || !pf_pk_front_ready()) {
        return -1l
    }
    if (!fc_weights_ready(tw_fc_of_pk(t))) {
        tw_decline(MetalTowerDecline.device)
        return -1l
    }
    var bw0 = tw_dev_buffer(t.dev, t.devplan, TW_FC_CONV0_PIECE, t.image_map != null)
    return -1l if (bw0 == null)
    residency_flush()
    var c <- fc_ctx_make(tw_fc_of_pk(t), tt, ww)
    let mp2 = round_up(rows2, 32l)
    let mp3 = round_up(rows3, 32l)
    let bytes_mel = uint64(n_len * t.n_mel * 4l)
    let bytes_y2 = uint64(mp2 * nch * 4l)
    let bytes_y5 = uint64(mp3 * nch * 4l)
    var bmel = buf_set_take(c.scratch, g_tw_pool, bytes_mel)
    var bcol0 = buf_set_take(c.scratch, g_tw_pool, uint64(mp0 * CONV0_KDP * 4l))
    var by0 = buf_set_take(c.scratch, g_tw_pool, uint64(mp0 * nch * 4l))
    var by2 = buf_set_take(c.scratch, g_tw_pool, bytes_y2)
    var by3 = buf_set_take(c.scratch, g_tw_pool, bytes_y2)
    var by5 = buf_set_take(c.scratch, g_tw_pool, bytes_y5)
    var by6 = buf_set_take(c.scratch, g_tw_pool, bytes_y5)
    var bxf = buf_set_take(c.scratch, g_tw_pool, uint64(c.mp * feat * 4l))
    var bfxh = (c.f16w || ((c.q8 || c.kq) && c.bxh != null)) ? buf_set_take(c.scratch, g_tw_pool, uint64(max(mp2 * nch, c.mp * feat) * 2l), c.wplane) : null
    return -1l if (fc_ctx_declined(c, false))
    unsafe {
        memcpy(metal_buffer_contents(bmel), addr(st.mel.data[0]), bytes_mel)
        //! the depthwise convs write their live rows alone, and the GEMM behind each reads the row pad: zero it, the buffers are pooled
        memset8(reinterpret<uint8?>(metal_buffer_contents(by2)) + rows2 * nch * 4l, 0u8, int((mp2 - rows2) * nch * 4l))
        memset8(reinterpret<uint8?>(metal_buffer_contents(by5)) + rows3 * nch * 4l, 0u8, int((mp3 - rows3) * nch * 4l))
    }
    var u_nch = uniform_u32(uint(nch))
    var u_k0 = uniform_u32(uint(CONV0_KDP))
    var u_feat = uniform_u32(uint(feat))
    var u_tot2 = uniform_u32(uint(rows2 * nch))
    var u_tot3 = uniform_u32(uint(rows3 * nch))
    let axf = GkFeatShuffleArgs(w = y5_geo.ow, ch = y5_geo.ch, t = y5_geo.oh, rows_pad = uint(c.mp))
    let d2 = GkDwConv2dArgs(iw = y2_geo.iw, ih = y2_geo.ih, ih_valid = y2_geo.ih, ch = y2_geo.ch, woff = uint(t.c2_w), boff = uint(t.c2_b))
    let d5 = GkDwConv2dArgs(iw = y5_geo.iw, ih = y5_geo.ih, ih_valid = y5_geo.ih, ch = y5_geo.ch, woff = uint(t.c5_w), boff = uint(t.c5_b))
    var front = TwFcFront(tap_major = true, q8 = c.q8, kq = c.kq, f16w = c.f16w, bwh = c.bwh, bblob = c.bblob, bfxh = bfxh, bw0 = bw0, c0_b = t.c0_b, c3_w = t.c3_w, c3_b = t.c3_b,
        c6_w = t.c6_w, c6_b = t.c6_b, pre_w = t.pre_w, pre_b = t.pre_b, n_mel = t.n_mel, n_len = n_len, rows0 = rows0, mp0 = mp0, rows2 = rows2, mp2 = mp2,
        rows3 = rows3, mp3 = mp3, mpt = c.mp, nch = nch, feat = feat, d = d, tt = tt, d2 = d2, d5 = d5, axf = axf, u_k0 = u_k0, u_nch = u_nch, u_feat = u_feat, u_d = c.u_d)
    let served = fc_submit(c, st.x, d, t.n_layer, false) $(enc) {
        tw_fc_front_convs(enc, front, bmel, bcol0, by0, by2, by3, by5, by6, bxf, c.bx)
        for (l in range64(t.n_layer)) {
            fc_block(enc, c, g_tw_fc_offs[l], d, 4l * d)
        }
    }
    pool_release(g_upool, u_nch, 4ul)
    pool_release(g_upool, u_k0, 4ul)
    pool_release(g_upool, u_feat, 4ul)
    pool_release(g_upool, u_tot2, 4ul)
    pool_release(g_upool, u_tot3, 4ul)
    if (!served) {
        return -1l
    }
    g_tower_convs++
    return tt
}

var private g_tw_ga_mel_panel : St2SlabBase   //!< the served gigaam model's mel planes as one buffer: the DFT's twiddle panel, the window, the filters
var private g_tw_ga_mels = 0l                 //!< gigaam log-mels the device computed

//! The gigaam log-mels the device computed - the encode chain's and the mel seat's (`metal_gigaam_mel`); cells assert deltas.
def metal_tower_ga_mels() : int64 => g_tw_ga_mels

//! the gigaam mel's planes in one device buffer: the DFT tile's transposed twiddle panel [dft_pad][n_fft] (its output rows
//! padded to the tile's 64-row step), then the window at `woff`, then the filters [n_mel][n_bins] at `foff`
struct private TwGaMelGeo {
    n_fft : int64
    hop : int64
    n_bins : int64
    n_mel : int64
    dft_pad : int64
    woff : int64
    foff : int64
}

def private tw_ga_mel_geo(m : GigaamModel) : TwGaMelGeo {
    let n_bins = m.n_fft / 2l + 1l
    let dft_pad = round_up(2l * n_bins, 64l)
    return TwGaMelGeo(n_fft = m.n_fft, hop = m.hop, n_bins = n_bins, n_mel = m.n_mel, dft_pad = dft_pad, woff = dft_pad * m.n_fft,
        foff = dft_pad * m.n_fft + m.n_fft)
}

//! the device can cut `n_len` frames off `n_in` samples: the DFT tile's K lattice, the planes the geometry reads
def private tw_ga_mel_shape_ok(m : GigaamModel; g : TwGaMelGeo; n_in, n_len : int64) : bool {
    return (n_len >= 1l && g.n_fft % 32l == 0l && g.hop >= 1l && (n_len - 1l) * g.hop + g.n_fft <= n_in
        && long_length(m.tabs.twiddles) >= g.n_fft * 2l * g.n_bins && length(m.window) >= g.n_fft
        && length(m.filters) >= g.n_mel * g.n_bins)
}

//! the mel planes' buffer, built once a model; null where it cannot be made
def private tw_ga_mel_panel(m : GigaamModel; g : TwGaMelGeo) : MetalBuffer? {
    return tw_dev_buffer(m.dev, m.devplan, TW_GA_MEL_PIECE, m.image_map != null) if (m.dev_backend == TowerDev.metal)
    let tw_key = hash_combine64(intptr(unsafe(addr(m.tabs.twiddles[0]))), uint64(long_length(m.tabs.twiddles)))
    let key = hash_combine64(hash_combine64(tw_plane_key(m.window), tw_plane_key(m.filters)), tw_key)
    return g_tw_ga_mel_panel.buf if (st2_slab_current(g_tw_ga_mel_panel, key))
    return tw_ga_mel_panel_build(m, g, key)
}

[cold_path]
def private tw_ga_mel_panel_build(m : GigaamModel; g : TwGaMelGeo; key : uint64) : MetalBuffer? {
    st2_slab_free(g_tw_ga_mel_panel)
    var panel = metal_new_buffer(g_dev, uint64((g.foff + g.n_mel * g.n_bins) * 4l))
    return null if (panel == null)
    tw_twiddle_panel(panel, unsafe(addr<float const?>(m.tabs.twiddles[0])), g.n_bins, g.n_fft, g.n_fft, g.dft_pad)
    unsafe {
        let p = reinterpret<float?>(metal_buffer_contents(panel))
        memcpy(p + g.woff, reinterpret<void?>(plane_at(m.window, 0l)), uint64(g.n_fft * 4l))
        memcpy(p + g.foff, reinterpret<void?>(plane_at(m.filters, 0l)), uint64(g.n_mel * g.n_bins * 4l))
    }
    g_tw_ga_mel_panel.buf = panel
    g_tw_ga_mel_panel.key = key
    g_tw_ga_mel_panel.bytes = uint64((g.foff + g.n_mel * g.n_bins) * 4l)
    return panel
}

//! one gigaam log-mel's device record off the raw samples (`#gigaam-log-mel`): the frame window, the exact DFT tile against
//! the twiddle panel, the power spectrum and the clamped-log filterbank into frame-major mel rows
struct private TwGaMel {
    bsamp : MetalBuffer?
    bpan : MetalBuffer?
    bxw : MetalBuffer?
    breim : MetalBuffer?
    bpow : MetalBuffer?
    u_kfft : MetalBuffer?
    u_dft : MetalBuffer?
    u_nbins : MetalBuffer?
    u_tot : MetalBuffer?
    fw : GkFrameWindowArgs
    ml : GkMelLogArgs
    mp : int64
    dft_pad : int64
    n_bins : int64
}

//! the record's scratch out of `s` with the samples uploaded; `s` reads short where a buffer is missing
def private tw_ga_mel_take(var s : MetalBufSet; g : TwGaMelGeo; var bpan : MetalBuffer?; samples : float const?; n_in, n_len : int64) : TwGaMel {
    let mp = round_up(n_len, 32l)
    var r = TwGaMel(bpan = bpan, mp = mp, dft_pad = g.dft_pad, n_bins = g.n_bins,
        fw = GkFrameWindowArgs(n_fft = uint(g.n_fft), hop = uint(g.hop), frames = uint(n_len), rows = uint(mp), woff = uint(g.woff)),
        ml = GkMelLogArgs(n_bins = uint(g.n_bins), n_mel = uint(g.n_mel), frames = uint(n_len), foff = uint(g.foff)))
    r.bsamp = buf_set_take(s, g_tw_pool, uint64(n_in * 4l))
    r.bxw = buf_set_take(s, g_tw_pool, uint64(mp * g.n_fft * 4l))
    r.breim = buf_set_take(s, g_tw_pool, uint64(mp * g.dft_pad * 4l))
    r.bpow = buf_set_take(s, g_tw_pool, uint64(mp * g.n_bins * 4l))
    if (r.bsamp != null) {
        unsafe {
            memcpy(metal_buffer_contents(r.bsamp), reinterpret<void?>(samples), uint64(n_in * 4l))
        }
    }
    r.u_kfft = uniform_u32(uint(g.n_fft))
    r.u_dft = uniform_u32(uint(g.dft_pad))
    r.u_nbins = uniform_u32(uint(g.n_bins))
    r.u_tot = uniform_u32(uint(mp * g.n_bins))
    return r
}

def private tw_ga_mel_enc(enc : MetalComputeEncoder?; var r : TwGaMel; bmel : MetalBuffer?) {
    enc_ga_frames(enc, r.bsamp, r.bpan, r.bxw, r.fw, r.mp * int64(r.fw.n_fft))
    enc_f32_exact_mm(enc, r.bpan, 0ul, r.bxw, r.breim, 0ul, r.u_kfft, r.u_dft, r.mp, r.dft_pad)
    enc_q3a_pow(enc, r.breim, r.bpow, r.u_nbins, r.u_dft, r.u_nbins, r.u_tot, r.mp * r.n_bins)
    enc_ga_mel(enc, r.bpow, r.bpan, bmel, r.ml, int64(r.ml.frames) * int64(r.ml.n_mel))
}

def private tw_ga_mel_release(var r : TwGaMel) {
    for (u in fixed_array(r.u_kfft, r.u_dft, r.u_nbins, r.u_tot)) {
        if (u != null) {
            pool_release(g_upool, u, 4ul)
        }
    }
}

//! The gigaam log-mel of `samples` on the device alone, read back frame-major into `mel` - the encode chain's mel dispatches in
//! a command buffer of their own, the twin's seat; under the asr_prof rail its device time lands in `ga.mel.gpu`. Answers the
//! frame count, or -1 where the device cannot serve it.
def metal_gigaam_mel(m : GigaamModel; samples : array<float>; @exact_size var mel : array<float>) : int64 {
    let g = tw_ga_mel_geo(m)
    let n_in = long_length(samples)
    let n_len = gigaam_mel_frames(m, n_in)
    if (cpu_flavor_pinned() || !tw_ga_mel_shape_ok(m, g, n_in, n_len) || !metal_tower_init() || !pf_ga_mel_ready()) {
        return -1l
    }
    var bpan = tw_ga_mel_panel(m, g)
    return -1l if (bpan == null)
    var s = MetalBufSet()
    let bytes_mel = uint64(n_len * g.n_mel * 4l)
    var bmel = buf_set_take(s, g_tw_pool, bytes_mel)
    var r = tw_ga_mel_take(s, g, bpan, unsafe(addr<float const?>(samples[0])), n_in, n_len)
    var ran = false
    if (!s.short) {
        var err = ""
        var gpu_ms = 0.0lf
        ran = with_compute_encoder_timed(g_queue, err, gpu_ms) $(enc : MetalComputeEncoder?) {
            tw_ga_mel_enc(enc, r, bmel)
        }
        if (ran) {
            mel |> reserve(n_len * g.n_mel)
            mel |> resize(n_len * g.n_mel)
            unsafe {
                memcpy(addr(mel[0]), metal_buffer_contents(bmel), bytes_mel)
            }
            g_tw_ga_mels++
            if (g_asr_prof_on) {
                asr_prof_add_ms("ga.mel.gpu", gpu_ms)
            }
        }
    }
    tw_ga_mel_release(r)
    buf_set_release(s, g_tw_pool)
    return ran ? n_len : -1l
}

var private g_tw_zap_rl : MtRail   //! the Zapformer seat's rail, its kq lane's seats and its site picks
var private @scratch @exact_size g_tw_zap_seats : array<TowerFcSeat>
var private @scratch @exact_size g_tw_zap_sites : array<MtPick>
var private g_tw_zap_recs_key = 0ul   //! the image and slab buffers the rail's GEMM records bind (`tw_zap_recs_bind`), 0 for none
let private TW_ZAP_FRONT16_PIECE = tower_front16_piece(tower_zap_home(TowerDev.metal), "zap")   //! the Zapformer front's slabs and the kq lane's format word, named once
let private TW_ZAP_FNORM_PIECE = tower_zap_fnorm_piece(tower_zap_home(TowerDev.metal))
let private TW_ZAP_KQ_FMTS_PIECE = tower_fc_kq_fmts_piece(tower_zap_home(TowerDev.metal))

//! every class the Zapformer front dispatches on the Metal rail, on the activation `act`: the im2cols, the f16 GEMM's
//! compaction and - off the half tensor GEMM (`hmm`) - its widening, the biases and activations, the ConvNeXt's depthwise conv
//! and seam, the f32 tile and the shuffle
def private tw_zap_front_classes(act : ZapAct; hmm : bool) : bool {
    let acts = act == ZapAct.swish ? ensure_tower_bias_act_swr_cls() && ensure_tower_bias_act_swl_cls() : ensure_tower_bias_act_cls()
    return (acts && ensure_tower_im2col_zk1_cls() && ensure_tower_im2col_zk2_cls() && ensure_tower_dw_conv_zk1_cls() && ensure_f32_gemm_cls()
        && ensure_f32_gemm_b_cls() && ensure_tower_post_add_ln_cls() && ensure_tower_feat_shuffle_cls() && ensure_tts_pk_rows_cls()
        && (hmm || ensure_tower_widen16_cls()))
}

//! every class the Zapformer stacks dispatch on the Metal rail: the f16 feed, the seams and norms, the plane copy and zero, the
//! rope, the gates, the attention's restrides and its trio, the column mean, the depthwise conv, the activation `act`
//! and a language-conditioned carrier's fusion concat (`fuse`)
def private tw_zap_block_classes(act : ZapAct; fuse : bool) : bool {
    let acts = act == ZapAct.swish ? ensure_tower_bias_act_swr_cls() && ensure_tower_act_swr_cls() : ensure_tower_act_cls()
    return (acts && (!fuse || ensure_tts_concat_cls()) && ensure_tower_bias_act_cls() && ensure_tower_clamp_cvt_cls() && ensure_tower_post_add_ln_cls()
        && ensure_tower_rms_cls() && ensure_tower_post_add_plain_cls() && ensure_tts_axpy_cls() && ensure_tower_affine_rows_cls()
        && ensure_tts_pk_rope_cls() && ensure_tower_gate_span_cls() && ensure_tower_gate_span_row_cls() && ensure_tower_hpad_cls()
        && ensure_tower_hunpad_cls() && ensure_tts_colpart_sum_cls() && ensure_tts_colreduce_mean_cls() && ensure_tts_pk_row_scale_cls()
        && ensure_tower_ga_dw_cls() && ensure_tts_pk_rows_cls() && ensure_rail_zero_cls() && pf_ga_ready())
}

//! the Zapformer's whole chain on the Metal rail stands up, whatever the carrier: both activations' front and stack classes, the
//! late fusion's, the f16 GEMM's widening where the half tensor GEMM did not compile, and the device mel - the flavor pick's ask
def private tw_zap_chain_ready() : bool {
    let hmm = tw_half_ready()
    return (metal_tower_init() && tw_zap_front_classes(ZapAct.swish, hmm) && tw_zap_front_classes(ZapAct.silu, hmm)
        && tw_zap_block_classes(ZapAct.swish, true) && tw_zap_block_classes(ZapAct.silu, true) && pf_ga_mel_ready())
}

//! A Metal image's GEMM records on the seat's rail in seat order (`MtRail.recs`, `tower_zap_recs`) off its pieces without a copy
//! (`ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-metal-seat`), and the kq lane's seat a record; kept while the image and its slabs'
//! buffers stay; false where a piece or a record's row is missing
def private tw_zap_recs_bind(m : GigaamModel; kq_lane : bool) : bool {
    let mapped = m.image_map != null
    let bq8 = tw_dev_buffer(m.dev, m.devplan, TW_FC_Q8_PIECE, mapped)
    let bkq = kq_lane ? tw_dev_buffer(m.dev, m.devplan, TW_FC_KQ_PIECE, mapped) : null
    let key = hash_combine64(tw_dev_key(m.dev), hash_combine64(intptr(bq8), intptr(bkq)))
    return key == g_tw_zap_recs_key || tw_zap_recs_build(m, kq_lane, key, bq8, bkq)
}

//! the records and seats rebuilt off the image's q8 and kq slab buffers `bq8` / `bkq`, kept under `key`
[cold_path]
def private tw_zap_recs_build(m : GigaamModel; kq_lane : bool; key : uint64; bq8, bkq : MetalBuffer?) : bool {
    g_tw_zap_recs_key = 0ul
    return false if (kq_lane ? bkq == null : bq8 == null)
    let q8 = RailBuf(dev = intptr(bq8), bytes = tower_dev_find(m.devplan, TW_FC_Q8_PIECE).bytes)
    let kq = RailBuf(dev = intptr(bkq), bytes = tower_dev_find(m.devplan, TW_FC_KQ_PIECE).bytes)
    var inscope recs <- tower_zap_recs(m.zap)
    var inscope woffs : array<int64>
    var inscope boffs : array<uint64>
    var inscope binds : array<TwKqBind>
    if (kq_lane) {
        tw_kq_binds_read(binds, m.dev, m.devplan)
    } else {
        tw_q8_offs_read(woffs, boffs, m.dev, m.devplan)
    }
    let n = long_length(recs)
    var rl & = g_tw_zap_rl
    rl.recs |> reserve(n)
    rl.recs |> resize(n)
    g_tw_zap_seats |> grow_resize(n)
    for (rid in range64(n)) {
        if (!kq_lane) {
            let i = tw_q8_rg_at(woffs, recs[rid].woff)
            return false if (i < 0)
            rl.recs[rid] = MtKqRec(fmt = KqFmt.q8, wq = q8, qoff = boffs[i])
        } else {
            let i = tw_kq_bind_at(binds, recs[rid].woff)
            return false if (i < 0)
            let b = binds[i]
            let wq = b.fmt == KqFmt.q8 ? q8 : kq
            return false if (wq.dev == 0ul)
            rl.recs[rid] = MtKqRec(fmt = b.fmt, wq = wq, qoff = b.qoff, ws = kq, soff = b.soff, doff = b.doff)
        }
        g_tw_zap_seats[rid] = TowerFcSeat(fmt = rl.recs[rid].fmt)
    }
    g_tw_zap_recs_key = key
    return true
}

//! a plane of `bytes` off the tower's pool into `s`, seated on the rail at `role`
def private tw_zap_take(var s : MetalBufSet; var rl : MtRail; role : TowerBuf; bytes : int64) : MetalBuffer? {
    var b = buf_set_take(s, g_tw_pool, uint64(bytes))
    rail_seat(rl, role, intptr(b), bytes, 0u)
    return b
}

//! The Zapformer stacks' planes off the tower's pool into `s`, seated on the rail at the cap rows of `tt` frames and the widest
//! stack's widths, K and V as f32, the attention's score and statistics planes at the widest head count; answers the rope tables'
//! plane (`tabs`)
def private tw_zap_stack_planes(var s : MetalBufSet; var rl : MtRail; zc : TowerZap; tt : int64) : MetalBuffer? {
    let cap = tower_cap_rows(tt)
    let w = tower_zap_widths(zc.z)
    let bx = cap * w.dim * 4l
    let bp = cap * w.dp * 4l
    for (role in fixed_array(TowerBuf.x, TowerBuf.xb, TowerBuf.v, TowerBuf.att, TowerBuf.yo, TowerBuf.yd, TowerBuf.hu, TowerBuf.layer_in, TowerBuf.bypass)) {
        tw_zap_take(s, rl, role, bx)
    }
    for (role in fixed_array(TowerBuf.qp, TowerBuf.attp, TowerBuf.kp, TowerBuf.vp)) {
        tw_zap_take(s, rl, role, bp)
    }
    tw_zap_take(s, rl, TowerBuf.xh, (cap + TILE_READ_SLACK) * w.hidden * 2l)
    tw_zap_take(s, rl, TowerBuf.hg, cap * w.hidden * 4l)
    tw_zap_take(s, rl, TowerBuf.qkv, cap * w.vg * 4l)
    tw_zap_take(s, rl, TowerBuf.col_stats, tts_stats_floats(cap, w.dim) * 4l)
    var heads = 0l
    for (i in range64(zc.z.n_stack)) {
        heads = max(heads, zc.z.stacks[i].n_head)
    }
    let mp = round_up(tt, 32l)
    let att = heads * mp * round_up(tt, 64l) * 2l
    let stat = heads * mp * 8l
    rl.fa_att = RailBuf(dev = intptr(buf_set_take(s, g_tw_pool, uint64(att))), bytes = att)
    rl.fa_stat = RailBuf(dev = intptr(buf_set_take(s, g_tw_pool, uint64(stat))), bytes = stat)
    return tw_zap_take(s, rl, TowerBuf.tabs, cap * w.qd * 4l)
}

var private g_tw_zap_lang : MetalBuffer?   //! the seat's `lang` plane, resident across encodes (`#zap-lang-plane`)
var private g_tw_zap_lang_bytes = 0l
var private g_tw_zap_lang_key = 0ul        //! the image and session slot whose rows the plane holds, 0 for none

//! the `lang` plane released, its rows' key cleared: a weights drop, the tower's shutdown, a plane that grows
def private tw_zap_lang_release {
    if (g_tw_zap_lang != null) {
        metal_release(g_tw_zap_lang)
        g_tw_zap_lang = null
    }
    g_tw_zap_lang_bytes = 0l
    g_tw_zap_lang_key = 0ul
}

//! the `lang` plane remade to hold `bytes`, its rows' key cleared; false with none kept where it cannot be made
[cold_path]
def private tw_zap_lang_plane(bytes : int64) : bool {
    tw_zap_lang_release()
    g_tw_zap_lang = metal_new_buffer(g_dev, uint64(bytes))
    return false if (g_tw_zap_lang == null)
    residency_note(g_tw_zap_lang)
    g_tw_zap_lang_bytes = bytes
    return true
}

//! A language-conditioned carrier's session language on the seat's `lang` plane, seated on the rail: the slot's rows filled on
//! the host where it moved (`zap_lang_ready`), written in place as the state holds them where the plane holds another slot's or
//! another image's, counted (`tower_zap_lang_count_upload`); false where the plane cannot be made
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-lang-plane")]
def private tw_zap_lang(var rl : MtRail; m : GigaamModel; var st : GigaamState) : bool {
    let bytes = tower_zap_lang_fill(m, st)
    return true if (bytes == 0l)
    return false if (g_tw_zap_lang_bytes < bytes && !tw_zap_lang_plane(bytes))
    rail_seat(rl, TowerBuf.lang, intptr(g_tw_zap_lang), g_tw_zap_lang_bytes, 0u)
    let plane = g_tw_zap_lang
    let key = hash_combine64(tw_dev_key(m.dev), uint64(st.zap.lang_at + 1l))
    tower_zap_lang_put(m.zap, st.zap, g_tw_zap_lang_key, key) $(off, src, n) {
        unsafe {
            memcpy(reinterpret<uint8?>(metal_buffer_contents(plane)) + off, src, n)
        }
    }
    return true
}

//! the Zapformer encode's gates, each decline counted: the clip on the front's stamps and - past a front stop - on the stacks'
//! (`tower_zap_shape_ok`); the samples or mel rows it reads; the device and every class its stages dispatch
def private tw_zap_gate(m : GigaamModel; st : GigaamState; zc : TowerZap; blocks, dev_mel : bool; n_in : int64) : bool {
    if (!tower_zap_clip_ok(zc, m, st, blocks, dev_mel, TOWER_ZAP_ROWS_UNCAPPED)
            || (dev_mel && !tw_ga_mel_shape_ok(m, tw_ga_mel_geo(m), n_in, st.n_len))) {
        return tw_decline(MetalTowerDecline.shape)
    }
    if (!metal_tower_init() || !tw_zap_front_classes(zc.z.act, tw_half_ready()) || (blocks && !tw_zap_block_classes(zc.z.act, zc.z.lang.n_slot > 0l))
            || (dev_mel && !pf_ga_mel_ready())) {
        return tw_decline(MetalTowerDecline.device)
    }
    return true
}

//! the Metal image's planes the chain reads, seated on the rail without a copy: the f32 plane as the norms, the front's slabs, on the
//! f16 lane the carrier's halfwords and on the q8 and kq lanes - past a front stop - its GEMM records (`tw_zap_recs_bind`); false
//! where one is missing
def private tw_zap_weights(var rl : MtRail; m : GigaamModel; zc : TowerZap; blocks : bool) : bool {
    let mapped = m.image_map != null
    let fw = tower_dev_find(m.devplan, TW_ZAP_FRONT16_PIECE)
    let fn = tower_dev_find(m.devplan, TW_ZAP_FNORM_PIECE)
    let bfw = tw_dev_buffer(m.dev, m.devplan, TW_ZAP_FRONT16_PIECE, mapped)
    let bfn = tw_dev_buffer(m.dev, m.devplan, TW_ZAP_FNORM_PIECE, mapped)
    let bblob = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(m.blob, 0l))), uint64(length(m.blob) * 4l), mapped)
    let nwh = zc.f16w ? length(m.wblob) * 2l : 0l
    let bwh = zc.f16w ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(m.wblob, 0l))), uint64(nwh), mapped) : null
    if (bfw == null || bfn == null || bblob == null || (zc.f16w && bwh == null) || (blocks && !zc.f16w && !tw_zap_recs_bind(m, zc.kq_lane))) {
        return false
    }
    rail_seat(rl, TowerBuf.norms, intptr(bblob), length(m.blob) * 4l, 0u)
    rail_seat(rl, TowerBuf.fw16, intptr(bfw), fw.bytes, 0u)
    rail_seat(rl, TowerBuf.fnorm, intptr(bfn), fn.bytes, 0u)
    rail_seat(rl, TowerBuf.wb, intptr(bwh), nwh, 0u)
    return true
}

//! The Zapformer encode's own planes off the tower's pool: the set its scratch rides, the mel rows, the rope tables (none on a front
//! stop) and the output rows apart from the set - a whole encode's rows held past it for the head (`tw_rows_keep`)
struct private TwZapPlanes {
    bufs : MetalBufSet
    mel : MetalBuffer?
    tabs : MetalBuffer?
    rows : MetalBuffer?
    rows_bytes : int64
}

//! the encode's planes over `n_len` mel frames, seated on the rail: the mel rows and the front's stages at the clip's frames
//! (`tower_zap_front_bytes`), past a front stop the stacks' (`tw_zap_stack_planes`) and the output rows at their cap rows with the
//! fold's pad row behind; the set reads short where one is missing
def private tw_zap_planes(var rl : MtRail; zc : TowerZap; n_len : int64; blocks : bool) : TwZapPlanes {
    let fb = tower_zap_front_bytes(zc, n_len)
    let tt = tower_zap_front_geom(n_len, zc.n_mel).t3
    var p = TwZapPlanes(rows_bytes = blocks ? (tower_cap_rows(tt) + 1l) * zc.z.d_model * 4l : fb.rows_out)
    p.mel = tw_zap_take(p.bufs, rl, TowerBuf.mel, fb.mel)
    for (role, n in fixed_array(TowerBuf.col, TowerBuf.stage1, TowerBuf.stage2, TowerBuf.stage3, TowerBuf.stage4, TowerBuf.stage5, TowerBuf.feat),
            fixed_array(fb.col, fb.stage1, fb.stage2, fb.stage3, fb.stage4, fb.stage5, fb.feat)) {
        tw_zap_take(p.bufs, rl, role, n)
    }
    p.tabs = blocks ? tw_zap_stack_planes(p.bufs, rl, zc, tt) : null
    p.rows = pool_acquire_pinned(g_tw_pool, g_dev, uint64(p.rows_bytes))
    rail_seat(rl, TowerBuf.rows_out, intptr(p.rows), p.rows_bytes, 0u)
    p.bufs.short = p.bufs.short || p.rows == null
    return p
}

//! the encode's planes back to the pool, the output rows among them unless a hold took them
def private tw_zap_planes_release(var p : TwZapPlanes) {
    buf_set_release(p.bufs, g_tw_pool)
    if (p.rows != null) {
        pool_release(g_tw_pool, p.rows, uint64(p.rows_bytes))
        p.rows = null
    }
}

//! the stream's rope tables for `tt` frames into `tabs` (`zap_rope_fill`): the cosine rows, then the sine rows
def private tw_zap_rope(var st : GigaamState; m : GigaamModel; tabs : MetalBuffer?; tt : int64) {
    tower_zap_rope_put(m.zap, st.zap, tt) $(off, src, n) {
        unsafe {
            memcpy(reinterpret<uint8?>(metal_buffer_contents(tabs)) + off, src, n)
        }
    }
}

//! The Zapformer encode on its Metal image (`ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-metal-seat`) off the device mel of `samples`
//! (``st.mel`` where null), one command buffer: its rows into ``st.x`` and held on the device for the head; a test's stage stop
//! lands that stage's rows (`tower_zap_stop_land`) and holds none; answers the rows' count, -1 with the decline counted
[hot_path, arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-metal-seat")]
def private tw_zap_encode(m : GigaamModel; var st : GigaamState; samples : float const?; n_in : int64) : int64 {
    return -1l if (!tw_seat_gate(m.dev_backend))
    tw_rows_drop()
    let stop = tower_zap_dev_stop()
    let film = tower_zap_dev_film()
    let blocks = stop != TowerZapStop.front
    let zc = tower_zap_of(m, TW_ZAP_KQ_FMTS_PIECE)
    let n_len = st.n_len
    let dev_mel = samples != null
    return -1l if (!tw_zap_gate(m, st, zc, blocks, dev_mel, n_in))
    var rl & = g_tw_zap_rl
    rail_begin(rl, rail_lane_of(zc.f16w))
    rl.hmm = tw_half_ready()
    let g = tw_ga_mel_geo(m)
    var bpan = dev_mel ? tw_ga_mel_panel(m, g) : null
    if (!tw_zap_weights(rl, m, zc, blocks) || (dev_mel && bpan == null) || (blocks && !tw_zap_lang(rl, m, st))) {
        tw_decline(MetalTowerDecline.memory)
        return -1l
    }
    var p = tw_zap_planes(rl, zc, n_len, blocks)
    var mr = dev_mel ? tw_ga_mel_take(p.bufs, g, bpan, samples, n_in, n_len) : TwGaMel()
    if (p.bufs.short) {
        tw_ga_mel_release(mr)
        tw_zap_planes_release(p)
        tw_decline(MetalTowerDecline.memory)
        return -1l
    }
    if (!dev_mel) {
        unsafe {
            memcpy(metal_buffer_contents(p.mel), addr(st.mel[0]), n_len * m.n_mel * 4l)
        }
    }
    let tt = tower_zap_front_geom(n_len, m.n_mel).t3
    if (blocks) {
        tw_zap_rope(st, m, p.tabs, tt)
        g_tw_zap_sites |> grow_resize(zc.z.n_stack * int64(RAIL_SITES))
    }
    mtl_rail_shot(rl, "gigaam-zap", blocks ? zc.n_layer : 1l, tt) $ {
        if (dev_mel) {
            tw_ga_mel_enc(rl.enc, mr, p.mel)
        }
        tower_zap_encode(rl, zc, g_tw_zap_seats, g_tw_zap_sites, n_len, false, stop, film)
    }
    let land = tower_zap_stop_land(zc.z, stop, film, tt)
    ensure_length(st.x, land.rows * land.width)
    rail_tts_take(rl, rail_buf(rl, land.plane), 0l, unsafe(addr(st.x[0])), land.rows * land.width * 4l)
    tw_ga_mel_release(mr)
    if (stop == TowerZapStop.none) {
        tw_rows_keep(p.rows, uint64(p.rows_bytes), tt * m.d_model)
        tw_count_encode(tt, zc.n_layer, zc.f16w)
    }
    tw_zap_planes_release(p)
    if (dev_mel) {
        g_tw_ga_mels++
    }
    g_tower_convs++
    return land.rows
}

//! The GigaAM encode whole as ONE command buffer: off the raw samples the device mel (`samples` non-null), else the uploaded
//! ``st.mel``, then the conv front and the block loop; -1 with nothing counted where the chain cannot serve.
[hot_path, arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains"), arch(at="../ARCHITECTURE_GPU_TOWER_FC.md#tower-fc-rotary")]
def private metal_gigaam_encode(m : GigaamModel; var st : GigaamState; samples : float const?; n_in : int64) : int64 {
    return -1l if (!tw_seat_gate(m.dev_backend))
    let d = m.d_model
    let k = m.subs_kernel
    let nch = m.n_sub_ch
    let n_len = st.n_len
    let t1 = gigaam_conv_out(n_len, k)
    let tt = gigaam_conv_out(t1, k)
    let k0 = k * m.n_mel
    let k2 = k * nch
    let dev_mel = samples != null
    let g = tw_ga_mel_geo(m)
    let fc = tw_fc_of_ga(m)
    if (n_len < 1l || t1 < 1l || tt < 1l || k0 % 32l != 0l || k2 % 32l != 0l || nch % 64l != 0l
            || !fc_rot_shape_ok(d, m.n_ff, m.n_head, m.conv_kernel, tt) || !metal_tower_init() || !pf_ga_ready()
            || !fc_weights_ready(fc) || (dev_mel && (!tw_ga_mel_shape_ok(m, g, n_in, n_len) || !pf_ga_mel_ready()))) {
        return -1l
    }
    var bpan = dev_mel ? tw_ga_mel_panel(m, g) : null
    return -1l if (dev_mel && bpan == null)
    gigaam_rope_tables(m, st, tt)
    residency_flush()
    var c <- fc_ctx_make(fc, tt, 0l)
    let mp1 = round_up(t1, 32l)
    let bytes_mel = uint64(n_len * m.n_mel * 4l)
    var bmel = buf_set_take(c.scratch, g_tw_pool, bytes_mel)
    var bcol0 = buf_set_take(c.scratch, g_tw_pool, uint64(mp1 * k0 * 4l))
    var by1 = buf_set_take(c.scratch, g_tw_pool, uint64(mp1 * nch * 4l))
    var bcol2 = buf_set_take(c.scratch, g_tw_pool, uint64(c.mp * k2 * 4l))
    var bcolh = c.f16w && !c.wplane ? buf_set_take(c.scratch, g_tw_pool, uint64(c.mp * k2 * 2l), false) : null
    var mr = dev_mel ? tw_ga_mel_take(c.scratch, g, bpan, samples, n_in, n_len) : TwGaMel()
    if (fc_ctx_declined(c, st.rope_cos, st.rope_sin, false)) {
        tw_ga_mel_release(mr)
        return -1l
    }
    if (!dev_mel) {
        unsafe {
            memcpy(metal_buffer_contents(bmel), addr(st.mel[0]), bytes_mel)
        }
    }
    var u_k0 = uniform_u32(uint(k0))
    var u_k2 = uniform_u32(uint(k2))
    var u_nch = uniform_u32(uint(nch))
    let pad = uint((k - 1l) / 2l)
    var a0 = GkIm2col1dArgs(cin = uint(m.n_mel), tin = uint(n_len), tout = uint(t1), k = uint(k), stride = 2u, pad_l = pad, dilation = 1u,
        transposed = 0u, kdim = uint(k0), xoff = 0u, coloff = 0u, row_major = 1u, r0 = 0u, mp = uint(mp1))
    var a2 = GkIm2col1dArgs(cin = uint(nch), tin = uint(t1), tout = uint(tt), k = uint(k), stride = 2u, pad_l = pad, dilation = 1u,
        transposed = 0u, kdim = uint(k2), xoff = 0u, coloff = 0u, row_major = 1u, r0 = 0u, mp = uint(c.mp))
    let f16w = c.f16w && !c.wplane && bcolh != null   //! the front's conv is f32 in the blob, never in the family's halfword plane
    let served = fc_submit(c, st.x, d, m.n_layer, false) $(enc) {
        if (dev_mel) {
            tw_ga_mel_enc(enc, mr, bmel)
        }
        enc_st2_im2col(enc, bmel, bcol0, a0, mp1 * k0)
        enc_f32_mm(enc, c.bblob, uint64(m.c0_w * 4l), bcol0, by1, 0ul, u_k0, u_nch, mp1, nch)
        tw_bias(enc, by1, c.bblob, GkBiasActArgs(d = uint(nch), nelem = uint(t1 * nch), boff = uint(m.c0_b), act = BIAS_ACT_RELU))
        enc_st2_im2col(enc, by1, bcol2, a2, c.mp * k2)
        tw_mm(enc, f16w, false, c.bwh, c.bblob, m.c2_w, bcol2, bcolh, c.bx, 0ul, u_k2, c.u_d, c.mp, d, k2, true)
        tw_bias(enc, c.bx, c.bblob, GkBiasActArgs(d = uint(d), nelem = uint(tt * d), boff = uint(m.c2_b), act = BIAS_ACT_RELU))
        for (l in range64(fc.n_layer)) {
            fc_block(enc, c, g_tw_fc_offs[l], d, fc.ff)
        }
    }
    pool_release(g_upool, u_k0, 4ul)
    pool_release(g_upool, u_k2, 4ul)
    pool_release(g_upool, u_nch, 4ul)
    tw_ga_mel_release(mr)
    if (!served) {
        return -1l
    }
    if (dev_mel) {
        g_tw_ga_mels++
    }
    g_tower_convs++
    return tt
}

var private g_tw_ga_ctcs = 0l                 //!< gigaam CTC heads the device served
var private g_tw_ga_ctc_handoffs = 0l         //!< ... off the encode's rows the tower held on the device (`metal_tower_enc_rows`)
var private g_tw_ga_ctc_uploads = 0l          //!< ... off rows uploaded from the host

//! The gigaam CTC heads the device served (`metal_gigaam_ctc`); cells assert deltas.
def metal_tower_ga_ctcs() : int64 => g_tw_ga_ctcs

//! the gigaam CTC heads the device served, those off the encode's held device rows and those off uploaded rows; cells assert deltas
def metal_tower_ga_ctc_stats : tuple<heads : int64; handoffs : int64; uploads : int64>
    => (heads = g_tw_ga_ctcs, handoffs = g_tw_ga_ctc_handoffs, uploads = g_tw_ga_ctc_uploads)

//! the Metal image's CTC head piece; null where the image holds none
def private tw_ga_ctc_panel(m : GigaamModel) : MetalBuffer? => tw_dev_buffer(m.dev, m.devplan, TW_GA_CTC_PIECE, m.image_map != null)

//! The f32 CTC head's piece off the staging's source rows (`TowerSrc.rows`: the weights [nc][d], the bias [nc]): the weights'
//! rows padded to the GEMM's 64-row column tile with zero rows, the bias behind them at `ncp * d`; false where the staging holds none
[cold_path, mint_only(description = "this converts GigaAM's f32 CTC head into its 64-row padded Metal piece")]
def metal_gigaam_ctc_bake(m : GigaamModel; rows : PlaneF; var b : TowerDevBuild) : bool {
    let d = m.d_model
    let nc = m.n_classes
    let ncp = round_up(nc, 64l)
    return false if (m.ctc_w >= 0l || rows.n != nc * d + nc)
    var inscope p : array<float>
    p |> reserve_resize(ncp * d + nc)
    unsafe {
        memcpy(addr(p[0]), plane_at(rows, 0l), nc * d * 4l)
        memcpy(addr(p[ncp * d]), plane_at(rows, nc * d), nc * 4l)
    }
    tower_dev_put(b, TW_GA_CTC_PIECE, p)
    return true
}

//! GigaAM's CTC head as ONE command buffer (`#gigaam-planes`): the GEMM over the head's own plane and the encode's rows, then
//! the pick - each frame's biased argmax and plog read back into ``st.picks`` / ``st.plogs``. False declines, the knob uncounted.
[hot_path, arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_gigaam_ctc(m : GigaamModel; var st : GigaamState; n_frames : int64) : bool {
    return tw_decline(MetalTowerDecline.flavor) if (cpu_flavor_pinned() || m.dev_backend != TowerDev.metal)
    let d = m.d_model
    let nc = m.n_classes
    let ncp = round_up(nc, 64l)
    if (n_frames < 1l || d % 32l != 0l || long_length(st.x) < n_frames * d) {
        return tw_decline(MetalTowerDecline.shape)
    }
    let half = m.ctc_f16
    if (!metal_tower_init() || !pf_ctc_pick_ready() || (half ? !tw_half_ready() : g_pso_f32_exact_mm == null)) {
        return tw_decline(MetalTowerDecline.device)
    }
    let mapped = m.image_map != null
    var bw = half ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(m.wblob, 0l))), uint64(length(m.wblob) * 2l), mapped) : tw_ga_ctc_panel(m)
    var bb = half ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(m.blob, 0l))), uint64(length(m.blob) * 4l), mapped) : bw
    if (bw == null || bb == null) {
        return tw_decline(MetalTowerDecline.memory)
    }
    let mp = round_up(n_frames, 32l)
    var s = MetalBufSet()
    var brows = metal_tower_enc_rows(st.enc_gen, n_frames * d)
    let handoff = brows != null
    if (!handoff) {
        brows = buf_set_take(s, g_tw_pool, uint64(mp * d * 4l))
        if (brows != null) {
            upload_rows_padded(brows, unsafe(addr(st.x[0])), n_frames, mp, d)
        }
    }
    var bxh = half ? buf_set_take(s, g_tw_pool, uint64(mp * d * 2l)) : null
    var blg = buf_set_take(s, g_tw_pool, uint64(mp * ncp * 4l))
    var bpk = buf_set_take(s, g_tw_pool, uint64(n_frames * 8l))
    var ran = false
    if (!s.short) {
        var u_d = uniform_u32(uint(d))
        var u_ncp = uniform_u32(uint(ncp))
        var err = ""
        ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
            if (half) {
                tw_half(enc, brows, bxh, mp * d)
                pf_enc_hmm(enc, bw, bxh, blg, 0ul, u_d, u_ncp, mp, ncp, ncp, d, uint64(m.ctc_w * 2l))
                enc_ctc_pick(enc, blg, bb, bpk, GkCtcPickArgs(nc = uint(nc), ldl = uint(ncp), boff = uint(m.ctc_b)), n_frames)
            } else {
                enc_f32_exact_mm(enc, bw, 0ul, brows, blg, 0ul, u_d, u_ncp, mp, ncp)
                enc_ctc_pick(enc, blg, bw, bpk, GkCtcPickArgs(nc = uint(nc), ldl = uint(ncp), boff = uint(ncp * d)), n_frames)
            }
        }
        pool_release(g_upool, u_d, 4ul)
        pool_release(g_upool, u_ncp, 4ul)
        if (ran) {
            unsafe {
                let pp = reinterpret<uint const?>(metal_buffer_contents(bpk))
                for (t in range64(n_frames)) {
                    st.picks[t] = int(pp[2l * t])
                    st.plogs[t] = reinterpret<float>(pp[2l * t + 1l])
                }
            }
            g_tw_ga_ctcs++
            if (handoff) {
                g_tw_ga_ctc_handoffs++
            } else {
                g_tw_ga_ctc_uploads++
            }
        }
    }
    let short = s.short
    buf_set_release(s, g_tw_pool)
    if (!ran) {
        return tw_decline(short ? MetalTowerDecline.memory : MetalTowerDecline.gpu_error)
    }
    return true
}

//! A mel front's panels as one buffer, at byte offsets on a 256 lattice: the DFT's transposed twiddles [dft_out_pad][n_fft], the
//! filterbank k-padded [n_mel][mag_k_pad], then the family's conv panels - gemma4a's first conv taps [sub_ch0][32] and second conv
//! rows [cout_pad][9 sub_ch0]; canary's front holds none
struct private TwFrontLay {
    tw : int64
    fil : int64
    w0 : int64
    w1 : int64
    total : int64
}

let private TW_G4A_FRONT_PIECE = "mt.g4a.front"   //! gemma4a's front panels (`TwFrontLay`) in a Metal device block
let private TW_CN_FRONT_PIECE = "mt.cn.front"     //! canary's ...

def private tw_front_lay(n_bins, n_fft, n_mel, bw0, bw1 : int64) : TwFrontLay {
    let btw = round_up(2l * n_bins, 64l) * n_fft * 4l
    let bfil = n_mel * round_up(n_bins, 32l) * 4l
    let fil = round_up(btw, 256l)
    let w0 = fil + round_up(bfil, 256l)
    let w1 = w0 + round_up(bw0, 256l)
    return TwFrontLay(tw = 0l, fil = fil, w0 = w0, w1 = w1, total = w1 + bw1)
}

def private g4a_front_lay(t : Gemma4aEncoder) : TwFrontLay
    => tw_front_lay(t.n_bins, (t.n_bins - 1l) * 2l, t.n_mel, t.sub_ch0 * 32l * 4l, round_up(t.sub_ch1, 64l) * t.sub_ch0 * 9l * 4l)

def private cn_front_lay(t : CanaryEncoder) : TwFrontLay => tw_front_lay(t.n_fb, t.n_fft, t.n_mel, 0l, 0l)

//! A front's DFT and filterbank panels laid by their stagers into `scratch` and copied to their offsets in `host`, sized `lay.total`
[cold_path, mint_only(description = "this converts a front's twiddle and filterbank planes into the Metal panels' padded rows")]
def private tw_front_bake_mel(var host : array<uint8>; var scratch : MetalBuffer?; lay : TwFrontLay; twiddles, filters : PlaneF; n_bins, n_fft, n_mel : int64) {
    host |> reserve_resize(lay.total)
    unsafe {
        let sp = reinterpret<uint8 const?>(metal_buffer_contents(scratch))
        tw_twiddle_panel(scratch, plane_at(twiddles, 0l), n_bins, n_fft, n_fft, round_up(2l * n_bins, 64l))
        memcpy(addr(host[lay.tw]), sp, lay.fil - lay.tw)
        upload_rows_strided(scratch, plane_at(filters, 0l), n_mel, n_bins, round_up(n_bins, 32l))
        memcpy(addr(host[lay.fil]), sp, n_mel * round_up(n_bins, 32l) * 4l)
    }
}

//! Canary's Metal device block (`#tower-dev-block`) off the GEMMs' source form `src`: the front's DFT and filterbank panels, its first conv panel, the q8 lane's slab
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block")]
def private metal_canary_bake(t : CanaryEncoder; src : TowerSrc; var b : TowerDevBuild) : bool {
    g_tw_bake_src = src
    let ok = tw_cn_bake(t, src, b)
    g_tw_bake_src = TowerSrc()
    return ok
}

[cold_path, mint_only(root = true, description = "this mints the canary encoder's Metal device block")]
def private tw_cn_bake(t : CanaryEncoder; src : TowerSrc; var b : TowerDevBuild) : bool {
    return false if (!metal_tower_init())
    let lay = cn_front_lay(t)
    var scratch = metal_new_buffer(g_dev, uint64(lay.total))
    return false if (scratch == null)
    var inscope host : array<uint8>
    tw_front_bake_mel(host, scratch, lay, t.twiddles, t.filters, t.n_fb, t.n_fft, t.n_mel)
    release_handle(scratch)
    tower_dev_put(b, TW_CN_FRONT_PIECE, unsafe(addr<uint8 const?>(host[0])), lay.total)
    return false if (!tw_fc_conv0_bake(src.rows, t.n_sub_ch, false, b))
    var fc = tw_fc_of_cn(t)
    fc.qblob = src.q
    return tw_fc_q8_bake(fc, b)
}

//! Parakeet's Metal device block (`#tower-dev-block`) off the GEMMs' source form `src`: the front's first conv panel, the q8 lane's slab or the kq lane's slabs and binds
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block")]
def private metal_parakeet_bake(t : ParakeetModel; src : TowerSrc; var b : TowerDevBuild) : bool {
    g_tw_bake_src = src
    let ok = tw_pk_bake(t, src, b)
    g_tw_bake_src = TowerSrc()
    return ok
}

[cold_path, mint_only(root = true, description = "this mints parakeet's Metal device block")]
def private tw_pk_bake(t : ParakeetModel; src : TowerSrc; var b : TowerDevBuild) : bool {
    return false if (!metal_tower_init() || !tw_fc_conv0_bake(src.rows, t.n_sub_ch, true, b))
    var fc = tw_fc_of_pk(t)
    fc.qblob = src.q
    fc.kq = src.kq
    fc.ks = src.ks
    return tw_fc_q8_bake(fc, b) if (!fc.kq_lane)
    let baked = tw_fc_kq_bake(fc, b)
    st2_slab_free(g_tw_q8_fc.slab)
    st2_slab_free(g_tw_kq_fc)
    return baked
}

//! gemma4a's Metal device block (`#tower-dev-block`): the chunk's front panels, each staged into scratch and copied to its offset, then the q8 slab
//! off the GEMMs' source form `src`
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block"), mint_only(root = true, description = "this mints gemma4a's Metal device block")]
def private metal_gemma4a_bake(t : Gemma4aEncoder; src : TowerSrc; var b : TowerDevBuild) : bool {
    let n_c0 = t.sub_ch0 * 9l
    return false if (!metal_tower_init() || src.rows.n != n_c0 + t.sub_ch1 * n_c0)
    let lay = g4a_front_lay(t)
    var scratch = metal_new_buffer(g_dev, uint64(lay.total))
    return false if (scratch == null)
    var host : array<uint8>
    tw_front_bake_mel(host, scratch, lay, t.twiddles, t.filters, t.n_bins, (t.n_bins - 1l) * 2l, t.n_mel)
    unsafe {
        let sp = reinterpret<uint8 const?>(metal_buffer_contents(scratch))
        upload_rows_strided(scratch, plane_at(src.rows, 0l), t.sub_ch0, 9l, 32l)
        memcpy(addr(host[lay.w0]), sp, t.sub_ch0 * 32l * 4l)
        upload_rows_padded(scratch, reinterpret<void?>(plane_at(src.rows, n_c0)), t.sub_ch1, round_up(t.sub_ch1, 64l), n_c0)
        memcpy(addr(host[lay.w1]), sp, lay.total - lay.w1)
    }
    release_handle(scratch)
    tower_dev_put(b, TW_G4A_FRONT_PIECE, unsafe(addr<uint8 const?>(host[0])), lay.total)
    delete host
    return true if (!t.q8)
    var inscope rg <- gemma4a_all_regions(t)
    g_tw_bake_src = src
    let ok = tw_q8_rg_bake(g_tw_q8_g4a, rg, b)
    g_tw_bake_src = TowerSrc()
    return ok
}

//! the DFT's transposed twiddle panel [rows_pad x kstride]: row n (a bin, real rows then imaginary) the twiddles' column n, pads zero
def private tw_twiddle_panel(var buf : MetalBuffer?; twiddles : float const?; n_bins, n_fft, kstride, rows_pad : int64) {
    unsafe {
        var tp = reinterpret<float?>(metal_buffer_contents(buf))
        for (i in range64(rows_pad * kstride)) {
            tp[i] = 0.0
        }
        for (n in range64(2l * n_bins)) {
            for (k in range64(n_fft)) {
                tp[n * kstride + k] = twiddles[k * 2l * n_bins + n]
            }
        }
    }
}

//! The whole-chunk gemma4a driver: from the CPU-windowed st.xw frames, ONE command buffer runs
//! DFT -> magnitude -> mel -> both subsample convs -> inproj -> the 12 blocks; st.x readback.
//! Returns npos, or -1 declined.
[hot_path, arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_gemma4a_chunk(t : Gemma4aEncoder; var s : Gemma4aState; n_len : int64) : int64 {   // nolint:STYLE038 — the dispatch chain is the shape
    return -1l if (!tw_seat_gate(t.dev_backend))
    if (!g4a_shape_ok(t) || n_len < 1l) {
        tw_decline(MetalTowerDecline.shape)
        return -1l
    }
    let lay = g4a_front_lay(t)
    var bfront = tw_dev_buffer(t.dev, t.devplan, TW_G4A_FRONT_PIECE, t.image_map != null)
    if (bfront == null || !g4a_weights_ready(t)) {
        tw_decline(MetalTowerDecline.device)
        return -1l
    }
    let n_mel = t.n_mel
    let n_bins = t.n_bins
    let n_fft = (n_bins - 1l) * 2l
    let t1 = conv_s2_out(n_len)
    let w1 = conv_s2_out(n_mel)
    let t2 = conv_s2_out(t1)
    let w2 = conv_s2_out(w1)
    let feat = w2 * t.sub_ch1
    let npos = t2
    if (n_fft % 32l != 0l || feat % 32l != 0l || feat != t.d_model || t.sub_ch0 % 64l != 0l || t.sub_ch0 != n_mel
            || !metal_tower_init() || !pf_g4a_ready() || !pf_g4a_front_ready()) {
        return -1l
    }
    residency_flush()
    let d = t.d_model
    let mpd = round_up(n_len, 32l)
    let dft_out_pad = round_up(2l * n_bins, 64l)
    let mag_k_pad = round_up(n_bins, 32l)
    let rows0 = t1 * w1
    let mp0 = round_up(rows0, 32l)
    let conv0_k_pad = 32l
    let rows1 = t2 * w2
    let mp1 = round_up(rows1, 32l)
    let kd1 = t.sub_ch0 * 9l
    let conv1_cout_pad = round_up(t.sub_ch1, 64l)
    var c <- g4a_ctx_make(t, npos)
    if (t.gemm_f16 && !c.f16w) {
        g4a_ctx_release(c)
        tw_decline(MetalTowerDecline.memory)
        return -1l
    }
    var tl <- g4a_tail_make(t, c)
    let bytes_xw = uint64(mpd * n_fft * 4l)
    let bytes_reim = uint64(mpd * dft_out_pad * 4l)
    let bytes_mag = uint64(mpd * mag_k_pad * 4l)
    let bytes_mel = uint64(mpd * n_mel * 4l)
    let bytes_c0 = uint64(mp0 * conv0_k_pad * 4l)
    let bytes_y0 = uint64(mp0 * t.sub_ch0 * 4l)
    let bytes_c1 = uint64(mp1 * kd1 * 4l)
    let bytes_y1p = uint64(mp1 * conv1_cout_pad * 4l)
    var bxw = pool_acquire_pinned(g_tw_pool, g_dev, bytes_xw)
    var breim = pool_acquire_pinned(g_tw_pool, g_dev, bytes_reim)
    var bmag = pool_acquire_pinned(g_tw_pool, g_dev, bytes_mag)
    var bmel = pool_acquire_pinned(g_tw_pool, g_dev, bytes_mel)
    var bcol0 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_c0)
    var by0 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_y0)
    var bcol1 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_c1)
    var by1p = pool_acquire_pinned(g_tw_pool, g_dev, bytes_y1p)
    upload_rows_padded(bxw, unsafe(addr(s.xw[0])), n_len, mpd, n_fft)   // the DFT GEMM walks mpd rows
    var u_kfft = uniform_u32(uint(n_fft))
    var u_dft_out_pad = uniform_u32(uint(dft_out_pad))
    var u_nbins = uniform_u32(uint(n_bins))
    var u_mag_k_pad = uniform_u32(uint(mag_k_pad))
    var u_totmag = uniform_u32(uint(mpd * mag_k_pad))
    var u_nmel = uniform_u32(uint(n_mel))
    var u_totmel = uniform_u32(uint(n_len * n_mel))
    var u_floor = uniform_f32(gemma4a_mel_floor())
    var u_conv0_k_pad = uniform_u32(uint(conv0_k_pad))
    var u_ch0 = uniform_u32(uint(t.sub_ch0))
    var u_kd1 = uniform_u32(uint(kd1))
    var u_conv1_cout_pad = uniform_u32(uint(conv1_cout_pad))
    var u_feat = uniform_u32(uint(feat))
    var err = ""
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        enc_f32_exact_mm(enc, bfront, uint64(lay.tw), bxw, breim, 0ul, u_kfft, u_dft_out_pad, mpd, dft_out_pad)
        enc_g4a_mag(enc, breim, bmag, u_nbins, u_dft_out_pad, u_mag_k_pad, u_totmag, mpd * mag_k_pad)
        enc_f32_exact_mm(enc, bfront, uint64(lay.fil), bmag, bmel, 0ul, u_mag_k_pad, u_nmel, mpd, n_mel)
        enc_g4a_logmel(enc, bmel, u_totmel, u_floor, n_len * n_mel)
        //! subsample conv0 over the mel image [n_len x n_mel x 1]
        enc_im2col2d(enc, bmel, bcol0, GkIm2col2dArgs(iw = uint(n_mel), ih = uint(n_len), cin = 1u, sstride = 1u, kdp = uint(conv0_k_pad), rows = uint(rows0), soff = 0u), rows0 * conv0_k_pad)
        enc_f32_mm(enc, bfront, uint64(lay.w0), bcol0, by0, 0ul, u_conv0_k_pad, u_ch0, mp0, t.sub_ch0)
        enc_g4a_lnrelu(enc, by0, by0, c.bblob, GkLnReluRowsArgs(cout = uint(t.sub_ch0), ldin = uint(t.sub_ch0), ldout = uint(t.sub_ch0),
            rows = uint(rows0), woff = uint(t.norm0_w), eps = t.eps), rows0)
        //! subsample conv1 over the y0 image [t1 x w1 x sub_ch0], compact 32-wide out
        enc_im2col2d(enc, by0, bcol1, GkIm2col2dArgs(iw = uint(w1), ih = uint(t1), cin = uint(t.sub_ch0), sstride = uint(t.sub_ch0), kdp = uint(kd1), rows = uint(rows1), soff = 0u), rows1 * kd1)
        enc_f32_mm(enc, bfront, uint64(lay.w1), bcol1, by1p, 0ul, u_kd1, u_conv1_cout_pad, mp1, conv1_cout_pad)
        enc_g4a_lnrelu(enc, by1p, c.bxb, c.bblob, GkLnReluRowsArgs(cout = uint(t.sub_ch1), ldin = uint(conv1_cout_pad), ldout = uint(t.sub_ch1),
            rows = uint(rows1), woff = uint(t.norm1_w), eps = t.eps), rows1)
        //! input projection: [npos x feat] -> [npos x d]
        g4a_mm(enc, c, t.inproj_w, c.bxb, c.bx, u_feat, c.u_d, c.mp, d, feat)
        g4a_blocks_body(enc, t, c)
        g4a_tail_body(enc, t, c, tl)
    }
    g4a_tail_land(t, c, tl, ran, s)
    var served = false
    if (ran) {
        ensure_length(s.x, npos * d)
        unsafe {
            memcpy(addr(s.x[0]), metal_buffer_contents(c.bx), uint64(npos * d * 4l))
        }
        tw_count_encode(npos, t.n_layer, c.f16w)
        g_tower_convs++
        served = true
    }
    pool_release(g_tw_pool, bxw, bytes_xw)
    pool_release(g_tw_pool, breim, bytes_reim)
    pool_release(g_tw_pool, bmag, bytes_mag)
    pool_release(g_tw_pool, bmel, bytes_mel)
    pool_release(g_tw_pool, bcol0, bytes_c0)
    pool_release(g_tw_pool, by0, bytes_y0)
    pool_release(g_tw_pool, bcol1, bytes_c1)
    pool_release(g_tw_pool, by1p, bytes_y1p)
    pool_release(g_upool, u_kfft, 4ul)
    pool_release(g_upool, u_dft_out_pad, 4ul)
    pool_release(g_upool, u_nbins, 4ul)
    pool_release(g_upool, u_mag_k_pad, 4ul)
    pool_release(g_upool, u_totmag, 4ul)
    pool_release(g_upool, u_nmel, 4ul)
    pool_release(g_upool, u_totmel, 4ul)
    pool_release(g_upool, u_floor, 4ul)
    pool_release(g_upool, u_conv0_k_pad, 4ul)
    pool_release(g_upool, u_ch0, 4ul)
    pool_release(g_upool, u_kd1, 4ul)
    pool_release(g_upool, u_conv1_cout_pad, 4ul)
    pool_release(g_upool, u_feat, 4ul)
    g4a_ctx_release(c)
    if (!served) {
        tw_decline(MetalTowerDecline.gpu_error)
        return -1l
    }
    return npos
}

//! the gemma4v chain's two ends on the device: the stem's columns and position rows ahead of the blocks, the projector
//! tail's rows behind them
struct private G4vEnds {
    tail : bool             //!< the tail rides this encode's command buffer
    n_cols : int64          //!< the patch grid's width
    nout : int64            //!< soft tokens: the pooled grid's rows
    mpo : int64             //!< `nout` on the GEMM's 32-row lattice
    bx0 : MetalBuffer?      //!< the stem's columns [mp x patch_dim], the im2col's output
    bplanes : MetalBuffer?  //!< the image planes, the im2col's input
    w : int64               //!< the canvas
    h : int64
    bpool : MetalBuffer?    //!< the pooled rows [mpo x d]
    bclamp : MetalBuffer?   //!< their clamped copy, the projection's input
    bout : MetalBuffer?     //!< the soft tokens [mpo x proj_dim]
    u_pd : MetalBuffer?
    u_proj : MetalBuffer?
    u_totpool : MetalBuffer?
    u_totout : MetalBuffer?
    bytes_x0 : uint64
    bytes_pool : uint64
    bytes_out : uint64
}

//! The stem's operands up, and the tail's rows where the lever allows, its kernels are compiled, the grid pools whole and
//! the projection sits on its GEMM's lattice.
def private g4v_ends_make(t : Gemma4vTower; s : Gemma4vState; planes : array<float>; w, h, mp : int64) : G4vEnds {
    let d = t.n_embd
    let n_cols = s.grid_w
    var e = G4vEnds(n_cols = n_cols, w = w, h = h, bytes_x0 = uint64(mp * t.patch_dim * 4l))
    e.bx0 = pool_acquire_pinned(g_tw_pool, g_dev, e.bytes_x0)
    e.bplanes = tw_planes_up(planes, w, h)
    e.u_pd = uniform_u32(uint(t.patch_dim))
    e.tail = (pf_tw_tail_ready() && n_cols % t.merge == 0l && s.grid_h % t.merge == 0l
        && d <= int64(TW_ONES_DIM) && t.proj_dim % 64l == 0l)
    return e if (!e.tail)
    e.nout = (n_cols / t.merge) * (s.grid_h / t.merge)
    e.mpo = round_up(e.nout, 32l)
    e.bytes_pool = uint64(e.mpo * d * 4l)
    e.bytes_out = uint64(e.mpo * t.proj_dim * 4l)
    e.bpool = pool_acquire_pinned(g_tw_pool, g_dev, e.bytes_pool)
    e.bclamp = pool_acquire_pinned(g_tw_pool, g_dev, e.bytes_pool)
    zero_rows(e.bpool, e.nout, e.mpo, d)   //! the pool and the clamp write the live rows alone and the projection reads the row pad: the buffers are pooled
    zero_rows(e.bclamp, e.nout, e.mpo, d)
    e.bout = pool_acquire_pinned(g_tw_pool, g_dev, e.bytes_out)
    e.u_proj = uniform_u32(uint(t.proj_dim))
    e.u_totpool = uniform_u32(uint(e.nout * d))
    e.u_totout = uniform_u32(uint(e.nout * t.proj_dim))
    return e
}

//! the image planes [h][w][3] up for the stem's patch im2col; released by the chain with `tw_planes_bytes`
def private tw_planes_up(planes : array<float>; w, h : int64) : MetalBuffer? {
    var b = pool_acquire_pinned(g_tw_pool, g_dev, tw_planes_bytes(w, h))
    unsafe {
        memcpy(metal_buffer_contents(b), addr(planes[0]), w * h * 3l * 4l)
    }
    return b
}

def private tw_planes_bytes(w, h : int64) : uint64 => uint64(w * h * 3l * 4l)

[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private tw_patch_im2col(enc : MetalComputeEncoder?; bplanes, bx0 : MetalBuffer?; w, patch, row_dim, npos, mp : int64; scale, shift : float) {
    var pa = GkPatchIm2colArgs(w = uint(w), p = uint(patch), row_dim = uint(row_dim),
        npos = uint(npos), total = uint(mp * row_dim), scale = scale, shift = shift)
    enc_tw_patch_im2col(enc, bplanes, bx0, pa, mp * row_dim)
}

//! The stem on the device: the patch conv over the columns, then each row's position rows.
[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private g4v_stem_body(enc : MetalComputeEncoder?; t : Gemma4vTower; e : G4vEnds; bblob, bwblob, bx : MetalBuffer?;
                          u_d : MetalBuffer?; mp, npos : int64) {
    let d = t.n_embd
    tw_patch_im2col(enc, e.bplanes, e.bx0, e.w, t.patch, t.patch_dim, npos, mp, 2.0, -1.0)   //! inp_raw_scaled: [0, 1] -> [-1, 1]
    tw_mm(enc, false, t.patch_bf16, bwblob, bblob, t.patch_w, e.bx0, null, bx, 0ul, e.u_pd, u_d, mp, d, t.patch_dim, false)
    var pos2d = GkPosAdd2DArgs(dim = uint(d), ncols = uint(e.n_cols), pos_entries = uint(t.pos_entries), total = uint(npos * d), tboff = uint(t.pos_w))
    enc_posadd2d(enc, bx, bblob, pos2d, npos * d)
}

//! The CPU tail's steps behind the blocks: the grid mean pool, the sqrt(d) scale and the standardize, the weightless
//! rms, then the projection between its two clamps.
[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private g4v_tail_body(enc : MetalComputeEncoder?; t : Gemma4vTower; e : G4vEnds; bblob, bwblob, bx, u_d : MetalBuffer?) {
    return if (!e.tail)
    let d = t.n_embd
    let nout = e.nout
    let cl = gemma4v_clamp_at(t, t.proj_clamp)
    var pool = GkPool2dArgs(width = uint(d), gw = uint(e.n_cols), k = uint(t.merge), total = uint(nout * d))
    enc_tw_pool2d(enc, bx, e.bpool, pool, nout * d)
    var affine = GkAffineRowsArgs(width = uint(d), total = uint(nout * d), scale = sqrt(float(d)), boff = uint(t.has_std ? t.std_bias : 0l),
        moff = uint(t.has_std ? t.std_scale : 0l), std = t.has_std ? 1u : 0u)
    enc_tw_affine_rows(enc, e.bpool, bblob, bblob, affine, nout * d)
    enc_tw_rms(enc, e.bpool, e.bpool, g_tw_ones, gk_rms_args(uint(d), uint(nout), t.eps, 0u), nout)
    tw_clamp_copy(enc, e.bpool, e.bclamp, cl.imin, cl.imax, nout * d)
    tw_mm(enc, false, t.proj_bf16, bwblob, bblob, t.proj_w, e.bclamp, null, e.bout, 0ul, u_d, e.u_proj, e.mpo, t.proj_dim, d, false)
    tw_clamp(enc, e.bout, cl.omin, cl.omax, nout * t.proj_dim)
}

//! the tail's soft tokens into `s.tail` where the command buffer ran, the CPU tail told to stand down; the ends' buffers released
def private g4v_ends_land(t : Gemma4vTower; var e : G4vEnds; ran : bool; var s : Gemma4vState) {
    pool_release(g_tw_pool, e.bx0, e.bytes_x0)
    pool_release(g_tw_pool, e.bplanes, tw_planes_bytes(e.w, e.h))
    pool_release(g_upool, e.u_pd, 4ul)
    return if (!e.tail)
    if (ran) {
        ensure_length(s.tail, e.nout * t.proj_dim)
        unsafe {
            memcpy(addr(s.tail[0]), metal_buffer_contents(e.bout), uint64(e.nout * t.proj_dim * 4l))
        }
        s.tail_ready = true
        g_tower_tail_encodes++
    }
    pool_release(g_tw_pool, e.bpool, e.bytes_pool)
    pool_release(g_tw_pool, e.bclamp, e.bytes_pool)
    pool_release(g_tw_pool, e.bout, e.bytes_out)
    pool_release(g_upool, e.u_proj, 4ul)
    pool_release(g_upool, e.u_totpool, 4ul)
    pool_release(g_upool, e.u_totout, 4ul)
}

// The gemma4v ViT block loop as ONE command buffer on the file's planes (bf16 GEMMs through the
// bf16 mul_mm, f32 norms/clamps) — the CPU g4v_block chain dispatch for dispatch, the attention
// trio at uend = npos / scale 1. The stem and the tail ride the same command buffer (`g4v_ends_make`); both lanes serve.
[hot_path, arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_gemma4v_blocks(t : Gemma4vTower; var s : Gemma4vState; planes : array<float>; w, h, npos : int64) : bool {   // nolint:STYLE038 — the dispatch chain is the shape
    return false if (!tw_seat_gate(t.dev_backend))
    let d = t.n_embd
    let hs = d / t.n_head
    let ff = t.n_ff
    //! the block GEMMs bf16 or q8, the bf16 regions bound as ushort4 views (8-aligned halfword offsets); hs 64 = one attention K-slab
    if ((!t.q8 && (!t.blk_bf16 || t.layer_w % 8l != 0l || t.layer_w_stride % 8l != 0l)) || d % 64l != 0l || ff % 64l != 0l || hs != 64l
            || t.patch_dim % 32l != 0l || s.grid_w * s.grid_h != npos) {
        return tw_decline(MetalTowerDecline.shape)
    }
    if (!metal_tower_init() || !tw_q8_vis_ready(t)) {   // per-encode: re-arms after any shutdown seat
        return tw_decline(MetalTowerDecline.device)
    }
    residency_flush()   // pin/commit before the first submission (the post-CPU-window slack)
    let mp = round_up(npos, 32l)
    let nk64 = round_up(npos, 64l)
    let pairs = hs / 4l   // rotated pairs per rope axis = one packed table row
    let mapped = t.image_map != null
    var bblob = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.blob, 0l))), uint64(length(t.blob) * 4l), mapped)
    var bwblob = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wblob, 0l))), uint64(length(t.wblob) * 2l), mapped)
    let bytes_row = uint64(mp * d * 4l)
    let bytes_h = uint64(mp * ff * 4l)
    let bytes_att = uint64(t.n_head * mp * nk64 * 2l)
    let bytes_rowk = uint64(nk64 * d * 4l)   //! K panel: the QK grid walks nk64 key rows, past mp
    let bytes_stat = uint64(t.n_head * mp * 2l * 4l)
    let bytes_xh = uint64(mp * max(d, ff) * 2l)
    var bxh = (t.q8 && pf_q8_mm_half()) ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_xh) : null
    let bytes_tabs = uint64(npos * 4l * pairs * 4l)
    var bx = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bxb = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bxb2 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bq = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bk = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowk)
    var bv = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bhg = pool_acquire_pinned(g_tw_pool, g_dev, bytes_h)
    var bhu = pool_acquire_pinned(g_tw_pool, g_dev, bytes_h)
    var batt = pool_acquire_pinned(g_tw_pool, g_dev, bytes_att)
    var bstat = pool_acquire_pinned(g_tw_pool, g_dev, bytes_stat)
    var btabs = pool_acquire_pinned(g_tw_pool, g_dev, bytes_tabs)
    var ends = g4v_ends_make(t, s, planes, w, h, mp)
    zero_rows(bk, npos, nk64, d)
    gemma4v_pack_rope_tabs(s, npos, pairs, unsafe(reinterpret<float?>(metal_buffer_contents(btabs))))
    var u_d = uniform_u32(uint(d))
    var u_ff = uniform_u32(uint(ff))
    var ka = AttnArgs(qd = uint(d), kv_dim = uint(d), head_size = uint(hs), kv_mul = 1u,
        npos = uint(npos), np32 = uint(nk64), scale = 1.0,
        qoff = 0u, qrows = uint(mp), window = 0u, softcap = 0.0, hass = 0u, uend = uint(npos))
    var err = ""
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        g4v_stem_body(enc, t, ends, bblob, bwblob, bx, u_d, mp, npos)
        if (t.n_layer > 0l) {
            enc_tw_rms(enc, bx, bxb, bblob, gk_rms_args(uint(d), uint(npos), t.eps, uint(gemma4v_block_offs(t, 0l).ln1)), npos)
        }
        for (l in range64(t.n_layer)) {
            let o = gemma4v_block_offs(t, l)
            let cl_q = gemma4v_clamp_at(t, o.clamp[GEMMA4V_GEMM_Q])
            let cl_k = gemma4v_clamp_at(t, o.clamp[GEMMA4V_GEMM_K])
            let cl_v = gemma4v_clamp_at(t, o.clamp[GEMMA4V_GEMM_V])
            let cl_o = gemma4v_clamp_at(t, o.clamp[GEMMA4V_GEMM_O])
            let cl_gate = gemma4v_clamp_at(t, o.clamp[GEMMA4V_GEMM_GATE])
            let cl_up = gemma4v_clamp_at(t, o.clamp[GEMMA4V_GEMM_UP])
            let cl_down = gemma4v_clamp_at(t, o.clamp[GEMMA4V_GEMM_DOWN])
            let last = l + 1l == t.n_layer
            let nx = last ? o : gemma4v_block_offs(t, l + 1l)
            // each of q/k/v clamps its own copy of the normed input into bxb2 (the bounds differ per GEMM)
            tw_clamp_copy(enc, bxb, bxb2, cl_q.imin, cl_q.imax, npos * d)
            wt_mm(enc, true, t.q8, l * GEMMA4V_GEMMS + GEMMA4V_GEMM_Q, false, t.blk_bf16, bwblob, bblob, o.w[GEMMA4V_GEMM_Q], bxb2, t.q8 ? bxh : null, bq, u_d, u_d, mp, d, d, true)
            tw_clamp(enc, bq, cl_q.omin, cl_q.omax, npos * d)
            tw_clamp_copy(enc, bxb, bxb2, cl_k.imin, cl_k.imax, npos * d)
            wt_mm(enc, true, t.q8, l * GEMMA4V_GEMMS + GEMMA4V_GEMM_K, false, t.blk_bf16, bwblob, bblob, o.w[GEMMA4V_GEMM_K], bxb2, t.q8 ? bxh : null, bk, u_d, u_d, mp, d, d, true)
            tw_clamp(enc, bk, cl_k.omin, cl_k.omax, npos * d)
            tw_clamp_copy(enc, bxb, bxb2, cl_v.imin, cl_v.imax, npos * d)
            wt_mm(enc, true, t.q8, l * GEMMA4V_GEMMS + GEMMA4V_GEMM_V, false, t.blk_bf16, bwblob, bblob, o.w[GEMMA4V_GEMM_V], bxb2, t.q8 ? bxh : null, bv, u_d, u_d, mp, d, d, true)
            tw_clamp(enc, bv, cl_v.omin, cl_v.omax, npos * d)
            enc_tw_rms(enc, bq, bq, bblob, gk_rms_args(uint(hs), uint(npos * t.n_head), t.eps, uint(o.q_norm)), npos * t.n_head)
            enc_tw_rms(enc, bk, bk, bblob, gk_rms_args(uint(hs), uint(npos * t.n_head), t.eps, uint(o.k_norm)), npos * t.n_head)
            enc_tw_rms(enc, bv, bv, g_tw_ones, gk_rms_args(uint(hs), uint(npos * t.n_head), t.eps, 0u), npos * t.n_head)
            enc_rope2d(enc, bq, btabs, GkRope2dArgs(nheads = uint(t.n_head), hs = uint(hs), rows = uint(npos)), npos * t.n_head * pairs)
            enc_rope2d(enc, bk, btabs, GkRope2dArgs(nheads = uint(t.n_head), hs = uint(hs), rows = uint(npos)), npos * t.n_head * pairs)
            enc_qk_mm(enc, bq, bk, batt, ka, mp, nk64, t.n_head)
            enc_rowstat(enc, batt, ka, bstat, null, npos, t.n_head)
            enc_av_mm(enc, batt, bv, bxb2, ka, bstat, mp, t.n_head, hs)
            // o-proj (clamped both sides) → post-norm in place → residual
            tw_clamp(enc, bxb2, cl_o.imin, cl_o.imax, npos * d)
            wt_mm(enc, true, t.q8, l * GEMMA4V_GEMMS + GEMMA4V_GEMM_O, false, t.blk_bf16, bwblob, bblob, o.w[GEMMA4V_GEMM_O], bxb2, t.q8 ? bxh : null, bxb, u_d, u_d, mp, d, d, true)
            tw_clamp(enc, bxb, cl_o.omin, cl_o.omax, npos * d)
            var sm_o = gk_add_post_rms_args(uint(d), uint(npos), t.eps, uint(o.attn_post), true, uint(o.ln2))
            enc_tw_add_post_rms(enc, bx, bxb, bxb, bblob, sm_o, npos)
            tw_clamp_copy(enc, bxb, bxb2, cl_gate.imin, cl_gate.imax, npos * d)
            wt_mm(enc, true, t.q8, l * GEMMA4V_GEMMS + GEMMA4V_GEMM_GATE, false, t.blk_bf16, bwblob, bblob, o.w[GEMMA4V_GEMM_GATE], bxb2, t.q8 ? bxh : null, bhg, u_d, u_ff, mp, ff, d, true)
            tw_clamp_copy(enc, bxb, bxb2, cl_up.imin, cl_up.imax, npos * d)
            wt_mm(enc, true, t.q8, l * GEMMA4V_GEMMS + GEMMA4V_GEMM_UP, false, t.blk_bf16, bwblob, bblob, o.w[GEMMA4V_GEMM_UP], bxb2, t.q8 ? bxh : null, bhu, u_d, u_ff, mp, ff, d, true)
            var gg = GkGegluArgs(nelem = uint(npos * ff), glo = cl_gate.omin, ghi = cl_gate.omax, ulo = cl_up.omin, uhi = cl_up.omax,
                dlo = cl_down.imin, dhi = cl_down.imax)
            enc_geglu_quick(enc, bhg, bhu, gg, (npos * ff + 3l) / 4l)
            wt_mm(enc, true, t.q8, l * GEMMA4V_GEMMS + GEMMA4V_GEMM_DOWN, false, t.blk_bf16, bwblob, bblob, o.w[GEMMA4V_GEMM_DOWN], bhg, t.q8 ? bxh : null, bxb, u_ff, u_d, mp, d, ff, true)
            tw_clamp(enc, bxb, cl_down.omin, cl_down.omax, npos * d)
            var sm_d = gk_add_post_rms_args(uint(d), uint(npos), t.eps, uint(o.ffn_post), !last, uint(nx.ln1))
            enc_tw_add_post_rms(enc, bx, bxb, bxb, bblob, sm_d, npos)
        }
        g4v_tail_body(enc, t, ends, bblob, bwblob, bx, u_d)
    }
    var served = false
    if (ran) {
        if (!ends.tail) {   // with the tail on the device the soft tokens alone come back
            unsafe {
                memcpy(addr(s.x[0]), metal_buffer_contents(bx), uint64(npos * d * 4l))
            }
        }
        tw_count_encode(npos, t.n_layer, false)
        g_tower_convs++
        served = true
    }
    g4v_ends_land(t, ends, ran, s)
    if (bxh != null) {
        pool_release(g_tw_pool, bxh, bytes_xh)
    }
    pool_release(g_tw_pool, bx, bytes_row)
    pool_release(g_tw_pool, bxb, bytes_row)
    pool_release(g_tw_pool, bxb2, bytes_row)
    pool_release(g_tw_pool, bq, bytes_row)
    pool_release(g_tw_pool, bk, bytes_rowk)
    pool_release(g_tw_pool, bv, bytes_row)
    pool_release(g_tw_pool, bhg, bytes_h)
    pool_release(g_tw_pool, bhu, bytes_h)
    pool_release(g_tw_pool, batt, bytes_att)
    pool_release(g_tw_pool, bstat, bytes_stat)
    pool_release(g_tw_pool, btabs, bytes_tabs)
    pool_release(g_upool, u_d, 4ul)
    pool_release(g_upool, u_ff, 4ul)
    if (!served) {
        return tw_decline(MetalTowerDecline.gpu_error)
    }
    return true
}

def private metal_tower_serves() : bool => !cpu_flavor_pinned()

//! GigaAM's exact lane serves on this device: the tower on and the half tensor GEMM its halfword planes read through compiled
def private metal_gigaam_exact_serves() : bool => metal_tower_init() && tw_half_ready()

//! the gemma3v projector tail's device rows: the pooled rows, the soft tokens, the soft-norm's weight row
struct private G3vTail {
    on : bool           //!< the tail rides this encode's command buffer
    n_side : int64      //!< the patch grid's side
    nout : int64        //!< soft tokens: the pooled grid's rows
    mpo : int64         //!< `nout` on the GEMM's 32-row lattice
    bpool : MetalBuffer?
    bout : MetalBuffer?
    bsoft : MetalBuffer?
    u_proj : MetalBuffer?
    bytes_pool : uint64
    bytes_out : uint64
    bytes_soft : uint64
}

//! The tail rides the chain where the lever allows, its kernels compiled, its GEMM on the f32 tile's lattice (K a multiple
//! of 32, N of 64) and the patch grid pools whole.
def private g3v_tail_make(t : Gemma3vTower; npos : int64) : G3vTail {
    let d = t.n_embd
    let n_side = t.image_px / t.patch
    var tl = G3vTail(n_side = n_side, nout = (n_side / t.merge) * (n_side / t.merge))
    tl.on = (pf_tw_tail_ready() && d % 32l == 0l && t.proj_dim % 64l == 0l
        && n_side * n_side == npos && n_side % t.merge == 0l)
    return tl if (!tl.on)
    tl.mpo = round_up(tl.nout, 32l)
    tl.bytes_pool = uint64(tl.mpo * d * 4l)
    tl.bytes_out = uint64(tl.mpo * t.proj_dim * 4l)
    tl.bytes_soft = uint64(d * 4l)
    tl.bpool = pool_acquire_pinned(g_tw_pool, g_dev, tl.bytes_pool)
    tl.bout = pool_acquire_pinned(g_tw_pool, g_dev, tl.bytes_out)
    zero_rows(tl.bpool, tl.nout, tl.mpo, d)   //! the pool writes the live rows alone and the projection reads the row pad: the buffers are pooled
    tl.bsoft = pool_acquire_pinned(g_tw_pool, g_dev, tl.bytes_soft)
    tl.u_proj = uniform_u32(uint(t.proj_dim))
    unsafe(memcpy(metal_buffer_contents(tl.bsoft), plane_at(t.blob, t.soft_norm_w), tl.bytes_soft))
    return tl
}

//! The CPU tail's four steps behind the blocks: the post-norm, the grid mean pool, the weighted rms, the projection.
[arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private g3v_tail_body(enc : MetalComputeEncoder?; t : Gemma3vTower; tl : G3vTail; bblob, bx, bs, u_d : MetalBuffer?; npos : int64) {
    return if (!tl.on)
    let d = t.n_embd
    enc_ln(enc, bx, bs, bblob, gk_ln_args(uint(d), uint(npos), t.eps, uint(t.post_ln_w), uint(t.post_ln_b)), npos)
    var pool = GkPool2dArgs(width = uint(d), gw = uint(tl.n_side), k = uint(t.merge), total = uint(tl.nout * d))
    enc_tw_pool2d(enc, bs, tl.bpool, pool, tl.nout * d)
    enc_tw_rms(enc, tl.bpool, tl.bpool, tl.bsoft, gk_rms_args(uint(d), uint(tl.nout), t.eps, 0u), tl.nout)
    enc_f32_mm(enc, bblob, uint64(t.proj_w * 4l), tl.bpool, tl.bout, 0ul, u_d, tl.u_proj, tl.mpo, t.proj_dim)
}

//! the tail's soft tokens into `s.tail` where the command buffer ran, the CPU tail told to stand down; its buffers released
def private g3v_tail_land(t : Gemma3vTower; var tl : G3vTail; ran : bool; var s : Gemma3vState) {
    return if (!tl.on)
    if (ran) {
        ensure_length(s.tail, tl.nout * t.proj_dim)
        unsafe {
            memcpy(addr(s.tail[0]), metal_buffer_contents(tl.bout), uint64(tl.nout * t.proj_dim * 4l))
        }
        s.tail_ready = true
        g_tower_tail_encodes++
    }
    pool_release(g_tw_pool, tl.bpool, tl.bytes_pool)
    pool_release(g_tw_pool, tl.bout, tl.bytes_out)
    pool_release(g_tw_pool, tl.bsoft, tl.bytes_soft)
    pool_release(g_upool, tl.u_proj, 4ul)
}

// The gemma3v SigLIP block loop as ONE command buffer on the f32 blob — LN(w,b), biased f32 GEMMs,
// scaled attention, GELU. The 72-wide heads restride to the attention tiles' 128 (zero pads exact,
// scale stays 1/sqrt(72)); ffn serves at the layout's ff_pad. The stem and the tail ride the same command buffer (`g3v_tail_make`); both lanes serve.
[hot_path, arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane"), arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-attn-routes"), arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_gemma3v_blocks(t : Gemma3vTower; var s : Gemma3vState; planes : array<float>; w, h, npos : int64) : bool {   // nolint:STYLE038 — the dispatch chain is the shape
    return false if (!tw_seat_gate(t.dev_backend))
    let d = t.n_embd
    let hs = d / t.n_head
    let ff = t.ff_pad
    let hs_pad = max(64l, round_up(hs, 32l))
    var rs_args = GkRestrideArgs(rows = uint(npos), rows_pad = uint(npos), nheads = uint(t.n_head), hs = uint(hs), hsp = uint(hs_pad), sstride = uint(d), soff = 0u, boff = 0u)
    if (d % 64l != 0l || ff % 64l != 0l || hs > 128l) {
        return tw_decline(MetalTowerDecline.shape)
    }
    if (!metal_tower_init() || !tw_q8_vis_ready(t) || (g3v_half(t) && !tw_half_ready())) {   // per-encode: re-arms after any shutdown seat
        return tw_decline(MetalTowerDecline.device)
    }
    residency_flush()   // pin/commit before the first submission (the post-CPU-window slack)
    let mp = round_up(npos, 32l)
    let nk64 = round_up(npos, 64l)
    let dp = t.n_head * hs_pad   // the padded attention width
    let mapped = t.image_map != null
    var bblob = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.blob, 0l))), uint64(length(t.blob) * 4l), mapped)
    let f16_route = g3v_half(t)
    let flash = g_tw_env_tower_flash && hs == 72l && npos % 64l == 0l && pf_tower_flash_ready()
    let bytes_row = uint64(mp * d * 4l)
    let bytes_rowp = uint64(mp * dp * 4l)
    let bytes_rowk = uint64(nk64 * dp * 4l)   //! K panel: the QK grid walks nk64 key rows, past mp
    let bytes_h = uint64(mp * ff * 4l)
    let bytes_att = flash ? 64ul : uint64(t.n_head * mp * nk64 * 2l)
    let bytes_stat = uint64(t.n_head * mp * 2l * 4l)
    let bytes_xh = uint64(mp * ff * 2l)
    let bytes_hc = uint64(t.n_head * npos * hs * 2l + 512l)   //! per-head-contiguous f16 K/V (+ the flash's V tail slack)
    var bxh = (f16_route || (t.q8 && pf_q8_mm_half())) ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_xh) : null
    var bwh = f16_route ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wblob, 0l))), uint64(length(t.wblob) * 2l), mapped) : null
    let f16w = f16_route && bwh != null && bxh != null
    var bkhc = flash ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_hc) : null
    var bvhc = flash ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_hc) : null
    let pd = gemma3v_patch_pad(t)
    let bytes_x0 = uint64(mp * pd * 4l)
    var bx0 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_x0)   //! im2col rows - the GPU stem's input
    var bx = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bxb = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bxb2 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var braw = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)   // GEMM output ahead of the head restride
    var bq = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowp)
    var bk = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowk)
    var bv = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowp)
    var bo_p = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowp)   // padded AV output ahead of the compact
    var bh = pool_acquire_pinned(g_tw_pool, g_dev, bytes_h)
    var batt = pool_acquire_pinned(g_tw_pool, g_dev, bytes_att)
    var bstat = pool_acquire_pinned(g_tw_pool, g_dev, bytes_stat)
    var bplanes = tw_planes_up(planes, w, h)
    zero_rows(bk, npos, nk64, dp)
    var u_d = uniform_u32(uint(d))
    var u_ff = uniform_u32(uint(ff))
    var u_totd = uniform_u32(uint(npos * d))
    var u_hs = uniform_u32(uint(hs))
    var u_np = uniform_u32(uint(npos))
    var u_pd = uniform_u32(uint(pd))
    var ka = AttnArgs(qd = uint(dp), kv_dim = uint(dp), head_size = uint(hs_pad), kv_mul = 1u,
        npos = uint(npos), np32 = uint(nk64), scale = 1.0 / sqrt(float(hs)),
        qoff = 0u, qrows = uint(mp), window = 0u, softcap = 0.0, hass = 0u, uend = uint(npos))
    var kaf = AttnArgs(qd = uint(d), kv_dim = uint(d), head_size = uint(hs), kv_mul = 1u,
        npos = uint(npos), np32 = uint(npos), scale = 1.0 / sqrt(float(hs)),
        qoff = 0u, qrows = uint(mp), window = 0u, softcap = 0.0, hass = 0u, uend = uint(npos))
    var tl = g3v_tail_make(t, npos)
    var err = ""
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        tw_patch_im2col(enc, bplanes, bx0, w, t.patch, pd, npos, mp, 1.0, 0.0)
        enc_f32_mm(enc, bblob, uint64(t.patch_w * 4l), bx0, bx, 0ul, u_pd, u_d, mp, d)
        tw_bias(enc, bx, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(t.patch_b), act = BIAS_ACT_NONE))
        enc_add(enc, bx, 0ul, bblob, uint64(t.pos_w * 4l), u_totd, npos * d)
        if (t.n_layer > 0l) {
            let o0 = gemma3v_block_offs(t, 0l)
            enc_ln(enc, bx, bxb, bblob, gk_ln_args(uint(d), uint(npos), t.eps, uint(o0.ln1_w), uint(o0.ln1_b)), npos)
        }
        for (l in range64(t.n_layer)) {
            let o = gemma3v_block_offs(t, l)
            let last = l + 1l == t.n_layer
            let nx = last ? o : gemma3v_block_offs(t, l + 1l)
            //! the flash reads Q compact, so its Q GEMM lands in bq directly (braw is reused by K/V)
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES, f16w, false, bwh, bblob, o.w[GEMMA3V_GEMM_Q], bxb, bxh, flash ? bq : braw, u_d, u_d, mp, d, d, true)
            tw_bias(enc, flash ? bq : braw, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(o.b[GEMMA3V_GEMM_Q]), act = BIAS_ACT_NONE))
            if (!flash) {
                enc_head_pad(enc, braw, bq, rs_args, npos * t.n_head * hs_pad)
            }
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES + 1l, f16w, false, bwh, bblob, o.w[GEMMA3V_GEMM_K], bxb, bxh, braw, u_d, u_d, mp, d, d, false)
            tw_bias(enc, braw, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(o.b[GEMMA3V_GEMM_K]), act = BIAS_ACT_NONE))
            if (!flash) {
                enc_head_pad(enc, braw, bk, rs_args, npos * t.n_head * hs_pad)
            } else {
                enc_tower_kv_hc(enc, braw, bkhc, u_hs, u_d, u_np, u_totd, npos * d)
            }
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES + 2l, f16w, false, bwh, bblob, o.w[GEMMA3V_GEMM_V], bxb, bxh, braw, u_d, u_d, mp, d, d, false)
            tw_bias(enc, braw, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(o.b[GEMMA3V_GEMM_V]), act = BIAS_ACT_NONE))
            if (!flash) {
                enc_head_pad(enc, braw, bv, rs_args, npos * t.n_head * hs_pad)
                tw_pad_attention(enc, bq, bk, bv, batt, bstat, bo_p, bxb2, ka, rs_args, mp, nk64, npos, t.n_head, hs_pad)
            } else {
                enc_tower_kv_hc(enc, braw, bvhc, u_hs, u_d, u_np, u_totd, npos * d)
                enc_tower_flash(enc, bq, bkhc, bvhc, bxb2, kaf, mp, t.n_head)
            }
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES + 3l, f16w, false, bwh, bblob, o.w[GEMMA3V_GEMM_O], bxb2, bxh, bxb, u_d, u_d, mp, d, d, true)
            var sm_o = gk_add_ln_args(uint(d), uint(npos), t.eps, uint(o.b[GEMMA3V_GEMM_O]), true, uint(o.ln2_w), uint(o.ln2_b))
            enc_tw_add_ln(enc, bx, bxb, bxb, bblob, sm_o, npos)
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES + 4l, f16w, false, bwh, bblob, o.w[GEMMA3V_GEMM_UP], bxb, bxh, bh, u_d, u_ff, mp, ff, d, true)
            tw_bias(enc, bh, bblob, GkBiasActArgs(d = uint(ff), nelem = uint(npos * ff), boff = uint(o.b[GEMMA3V_GEMM_UP]), act = BIAS_ACT_GELU_TANH))
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES + 5l, f16w, false, bwh, bblob, o.w[GEMMA3V_GEMM_DOWN], bh, bxh, bxb2, u_ff, u_d, mp, d, ff, true)
            var sm_d = gk_add_ln_args(uint(d), uint(npos), t.eps, uint(o.b[GEMMA3V_GEMM_DOWN]), !last, uint(nx.ln1_w), uint(nx.ln1_b))
            enc_tw_add_ln(enc, bx, bxb2, bxb, bblob, sm_d, npos)
        }
        g3v_tail_body(enc, t, tl, bblob, bx, bxb, u_d, npos)
    }
    var served = false
    if (ran) {
        if (!tl.on) {   // with the tail on the device the soft tokens alone come back: the block rows stay there
            unsafe {
                memcpy(addr(s.x[0]), metal_buffer_contents(bx), uint64(npos * d * 4l))
            }
        }
        tw_count_encode(npos, t.n_layer, f16w)
        served = true
    }
    g3v_tail_land(t, tl, ran, s)
    pool_release(g_tw_pool, bx, bytes_row)
    pool_release(g_tw_pool, bxb, bytes_row)
    pool_release(g_tw_pool, bxb2, bytes_row)
    pool_release(g_tw_pool, braw, bytes_row)
    pool_release(g_tw_pool, bq, bytes_rowp)
    pool_release(g_tw_pool, bk, bytes_rowk)
    pool_release(g_tw_pool, bv, bytes_rowp)
    pool_release(g_tw_pool, bo_p, bytes_rowp)
    pool_release(g_tw_pool, bh, bytes_h)
    pool_release(g_tw_pool, batt, bytes_att)
    pool_release(g_tw_pool, bstat, bytes_stat)
    if (bxh != null) {
        pool_release(g_tw_pool, bxh, bytes_xh)
    }
    if (bkhc != null) {
        pool_release(g_tw_pool, bkhc, bytes_hc)
    }
    if (bvhc != null) {
        pool_release(g_tw_pool, bvhc, bytes_hc)
    }
    pool_release(g_tw_pool, bx0, bytes_x0)
    pool_release(g_tw_pool, bplanes, tw_planes_bytes(w, h))
    pool_release(g_upool, u_pd, 4ul)
    pool_release(g_upool, u_hs, 4ul)
    pool_release(g_upool, u_np, 4ul)
    pool_release(g_upool, u_d, 4ul)
    pool_release(g_upool, u_ff, 4ul)
    pool_release(g_upool, u_totd, 4ul)
    if (!served) {
        return tw_decline(MetalTowerDecline.gpu_error)
    }
    return true
}

//! One block/merger GEMM: f16/bf16 read W from the image's halfword plane at the GEMM's element
//! offset (bytes x2), X converting into the shared xh panel where the form takes it; f32 =
//! enc_f32_mm. `cvt` false reuses the panel a previous site converted.
[arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane")]
def private tw_mm(enc : MetalComputeEncoder?; f16w, bf16w : bool; bwh, bblob : MetalBuffer?; welem : int64;
                  bx, bxh, by : MetalBuffer?; yoff : uint64; bk, bn : MetalBuffer?;
                  rows, nd, kdim : int64; cvt : bool) {
    if ((f16w || (bf16w && bxh != null)) && cvt) {
        tw_half(enc, bx, bxh, rows * kdim)
    }
    if (f16w) {
        pf_enc_hmm(enc, bwh, bxh, by, yoff, bk, bn, rows, nd, nd, kdim, uint64(welem * 2l))
    } elif (bf16w && yoff == 0ul) {   //! the bf16 builder has no y-offset seat; only the deepstack tap offsets, and no bf16 deepstack file exists
        pf_enc_bf16_mm(enc, bwh, uint64(welem * 2l), bx, by, bk, bn, rows, nd, bxh, kdim)
    } else {
        enc_f32_mm(enc, bblob, uint64(welem * 4l), bx, by, yoff, bk, bn, rows, nd)
    }
}

// The qwen3vl ViT: gemma3v's chain + the vision NEOX rope (enc_rope on compact q/k) + the
// fused qkv as three weight-offset GEMMs; tap chains encode inline over the live residual
// (hazard-ordered), the tail merger follows, ONE readback lands proj outputs for the scatter.
[hot_path, arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane"), arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-attn-routes"), arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_qwen3v_blocks(t : Qwen3vTower; var s : Qwen3vState; planes : array<float>; w, h, npos : int64) : bool {   // nolint:STYLE038 — the dispatch chain is the shape
    return false if (!tw_seat_gate(t.dev_backend))
    let d = t.n_embd
    let hs = d / t.n_head
    let ff = t.ff_pad
    let proj = t.proj_dim
    let hs_pad = max(64l, round_up(hs, 32l))
    var rs_args = GkRestrideArgs(rows = uint(npos), rows_pad = uint(npos), nheads = uint(t.n_head), hs = uint(hs), hsp = uint(hs_pad), sstride = uint(d), soff = 0u, boff = 0u)
    //! %4 npos: the x4 merge reshape is the tap/tail GEMMs' row view; %64 patch_dim: the stem GEMM's K
    if (d % 64l != 0l || ff % 64l != 0l || hs > 128l || hs % 2l != 0l || proj % 64l != 0l || npos % 4l != 0l || t.patch_dim % 64l != 0l) {
        return tw_decline(MetalTowerDecline.shape)
    }
    if (!metal_tower_init() || !tw_q8_vis_ready(t) || (q3v_half(t) && !t.blk_bf16 && !tw_half_ready())) {   // per-encode: re-arms after any shutdown seat
        return tw_decline(MetalTowerDecline.device)
    }
    residency_flush()   // pin/commit before the first submission (the post-CPU-window slack)
    let mp = round_up(npos, 32l)
    let nk64 = round_up(npos, 64l)
    let dp = t.n_head * hs_pad   // the padded attention width
    let half = hs / 2l
    let nout = npos / 4l
    let mp4 = round_up(nout, 32l)
    let rows_ext = max(mp, mp4 * 4l)   // bx/bxb double as the [nout x 4d] merged view - pad rows beyond mp
    let mapped = t.image_map != null
    let blob_ptr = unsafe(reinterpret<void?>(plane_at(t.blob, 0l)))
    var bblob = plane_buffer(g_dev, blob_ptr, uint64(length(t.blob) * 4l), mapped)
    let bytes_row = uint64(rows_ext * d * 4l)
    let bytes_rowp = uint64(mp * dp * 4l)
    let bytes_rowk = uint64(nk64 * dp * 4l)   //! K panel: the QK grid walks nk64 key rows, past mp
    let bytes_h = uint64(mp * ff * 4l)
    let bytes_att = uint64(t.n_head * mp * nk64 * 2l)
    let bytes_stat = uint64(t.n_head * mp * 2l * 4l)
    let bytes_tab = uint64(npos * half * 4l)
    let bytes_m4 = uint64(mp4 * 4l * d * 4l)
    let bytes_pr = uint64(mp4 * proj * 4l)
    let nds = t.n_deepstack
    var bx = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bxb = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bxb2 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var braw = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)   // GEMM output ahead of rope + the head restride
    var bq = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowp)
    var bk = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowk)
    var bv = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowp)
    var bo_p = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowp)   // padded AV output ahead of the compact
    var bh = pool_acquire_pinned(g_tw_pool, g_dev, bytes_h)
    var batt = pool_acquire_pinned(g_tw_pool, g_dev, bytes_att)
    var bstat = pool_acquire_pinned(g_tw_pool, g_dev, bytes_stat)
    var bcos = pool_acquire_pinned(g_tw_pool, g_dev, bytes_tab)
    var bsin = pool_acquire_pinned(g_tw_pool, g_dev, bytes_tab)
    var bm4 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_m4)     // tap/tail LN out, the [nout x 4d] merged view
    var bm4b = pool_acquire_pinned(g_tw_pool, g_dev, bytes_m4)    // fc1/mm0 out, GELU'd in place
    var btail = pool_acquire_pinned(g_tw_pool, g_dev, bytes_pr)
    var btap = nds > 0l ? pool_acquire_pinned(g_tw_pool, g_dev, uint64(nds) * bytes_pr) : null
    let f16_route = q3v_half(t) && !t.blk_bf16
    //! the bf16 builder has no y-offset seat, so the mint keeps a tapped bf16 tower's GEMMs f32 (no `wblob`)
    let bf16_route = q3v_half(t) && t.blk_bf16
    let bytes_xh = uint64(max(mp * ff, mp4 * 4l * d) * 2l)
    var bxh = (f16_route || (bf16_route && pf_bf16_half_ready()) || (t.q8 && pf_q8_mm_half())) ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_xh) : null
    var bwh = (f16_route || bf16_route) ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wblob, 0l))), uint64(length(t.wblob) * 2l), mapped) : null
    let bytes_x0 = uint64(mp * t.patch_dim * 4l)
    var bx0 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_x0)   //! im2col rows - the GPU stem's input
    let pos_resized = qwen3v_pos_resized(t, s)
    var bposr = pos_resized ? pool_acquire_pinned(g_tw_pool, g_dev, uint64(npos * d * 4l)) : null
    var bplanes = tw_planes_up(planes, w, h)
    unsafe {
        zero_rows(bk, npos, nk64, dp)
        zero_rows(bx, npos, rows_ext, d)
        if (btap != null && qwen3v_tap_unreached(t)) {   // the CPU chain leaves those rows zero
            memset8(reinterpret<uint8?>(metal_buffer_contents(btap)), 0u8, int(uint64(nds) * bytes_pr))
        }
        if (bposr != null) {
            memcpy(metal_buffer_contents(bposr), addr(s.pos_rs[0]), npos * d * 4l)
        }
        memcpy(metal_buffer_contents(bcos), addr(s.cos_t[0]), npos * half * 4l)
        memcpy(metal_buffer_contents(bsin), addr(s.sin_t[0]), npos * half * 4l)
    }
    var u_d = uniform_u32(uint(d))
    var u_d4 = uniform_u32(uint(4l * d))
    var u_ff = uniform_u32(uint(ff))
    var u_pr = uniform_u32(uint(proj))
    var pc_rope = GkRopeTabArgs(rows = uint(npos), qs = uint(d), col = 0u, d = uint(d), dh = uint(hs), coff = 0u, soff = 0u)
    var u_pd = uniform_u32(uint(t.patch_dim))
    var ka = AttnArgs(qd = uint(dp), kv_dim = uint(dp), head_size = uint(hs_pad), kv_mul = 1u,
        npos = uint(npos), np32 = uint(nk64), scale = 1.0 / sqrt(float(hs)),
        qoff = 0u, qrows = uint(mp), window = 0u, softcap = 0.0, hass = 0u, uend = uint(npos))
    residency_flush()   // commit THIS encode's own notes before its first submission
    var err = ""
    let f16w = f16_route && bwh != null && bxh != null
    let bf16w = bf16_route && bwh != null
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        tw_patch_im2col(enc, bplanes, bx0, w, t.patch, t.patch_dim, npos, mp, 1.0, 0.0)
        enc_f32_mm(enc, bblob, uint64(t.patch_w * 4l), bx0, braw, 0ul, u_pd, u_d, mp, d)
        if (bposr != null) {
            var asm_r = GkStemAsmArgs(dim = uint(d), pw = uint(s.grid_w), total = uint(npos * d), boff = uint(t.patch_b), poff = 0u)
            enc_q3v_stem(enc, braw, bblob, bposr, bx, asm_r, npos * d)
        } else {
            var asm_t = GkStemAsmArgs(dim = uint(d), pw = uint(s.grid_w), total = uint(npos * d), boff = uint(t.patch_b), poff = uint(t.pos_w))
            enc_q3v_stem(enc, braw, bblob, bblob, bx, asm_t, npos * d)
        }
        if (t.n_layer > 0l) {
            let o0 = qwen3v_block_offs(t, 0l)
            enc_ln(enc, bx, bxb, bblob, gk_ln_args(uint(d), uint(npos), t.eps, uint(o0.ln1_w), uint(o0.ln1_b)), npos)
        }
        for (l in range64(t.n_layer)) {
            let o = qwen3v_block_offs(t, l)
            let last = l + 1l == t.n_layer
            let nx = last ? o : qwen3v_block_offs(t, l + 1l)
            let wqe = o.w[QWEN3V_GEMM_QKV]   //! the fused qkv rows: q, then k at d·d, v at 2d·d
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES, f16w, bf16w, bwh, bblob, wqe, bxb, bxh, braw, u_d, u_d, mp, d, d, true)
            tw_bias(enc, braw, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(o.qkv_b), act = BIAS_ACT_NONE))
            enc_tw_rope_tab(enc, braw, bcos, bsin, pc_rope, npos * d / 2l)
            enc_head_pad(enc, braw, bq, rs_args, npos * t.n_head * hs_pad)
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES + 1l, f16w, bf16w, bwh, bblob, wqe + d * d, bxb, bxh, braw, u_d, u_d, mp, d, d, false)
            tw_bias(enc, braw, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint((o.qkv_b + d)), act = BIAS_ACT_NONE))
            enc_tw_rope_tab(enc, braw, bcos, bsin, pc_rope, npos * d / 2l)
            enc_head_pad(enc, braw, bk, rs_args, npos * t.n_head * hs_pad)
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES + 2l, f16w, bf16w, bwh, bblob, wqe + 2l * d * d, bxb, bxh, braw, u_d, u_d, mp, d, d, false)
            tw_bias(enc, braw, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint((o.qkv_b + 2l * d)), act = BIAS_ACT_NONE))
            enc_head_pad(enc, braw, bv, rs_args, npos * t.n_head * hs_pad)
            tw_pad_attention(enc, bq, bk, bv, batt, bstat, bo_p, bxb2, ka, rs_args, mp, nk64, npos, t.n_head, hs_pad)
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES + 3l, f16w, bf16w, bwh, bblob, o.w[QWEN3V_GEMM_O], bxb2, bxh, bxb, u_d, u_d, mp, d, d, true)
            var sm_o = gk_add_ln_args(uint(d), uint(npos), t.eps, uint(o.out_b), true, uint(o.ln2_w), uint(o.ln2_b))
            enc_tw_add_ln(enc, bx, bxb, bxb, bblob, sm_o, npos)
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES + 4l, f16w, bf16w, bwh, bblob, o.w[QWEN3V_GEMM_UP], bxb, bxh, bh, u_d, u_ff, mp, ff, d, true)
            tw_bias(enc, bh, bblob, GkBiasActArgs(d = uint(ff), nelem = uint(npos * ff), boff = uint(o.up_b), act = BIAS_ACT_GELU_TANH))
            wt_mm(enc, true, t.q8, l * TW_Q8_VIS_SITES + 5l, f16w, bf16w, bwh, bblob, o.w[QWEN3V_GEMM_DOWN], bh, bxh, bxb2, u_ff, u_d, mp, d, ff, true)
            var sm_d = gk_add_ln_args(uint(d), uint(npos), t.eps, uint(o.down_b), !last, uint(nx.ln1_w), uint(nx.ln1_b))
            enc_tw_add_ln(enc, bx, bxb2, bxb, bblob, sm_d, npos)
            let k = qwen3v_tap_of(t, l)
            if (k >= 0l) {   // the tap merger chain over the live residual's [nout x 4d] merged view
                let fo = t.ds_f + k * t.ds_f_stride
                let wo = t.ds_w + k * t.ds_w_stride
                enc_ln(enc, bx, bm4, bblob, gk_ln_args(uint(4l * d), uint(nout), t.eps, uint(fo), uint(fo + 4l * d)), nout)
                tw_mm(enc, f16w, bf16w, bwh, bblob, wo, bm4, bxh, bm4b, 0ul, u_d4, u_d4, mp4, 4l * d, 4l * d, true)
                tw_bias(enc, bm4b, bblob, GkBiasActArgs(d = uint(4l * d), nelem = uint(nout * 4l * d), boff = uint((fo + 8l * d)), act = BIAS_ACT_GELU_TANH))
                tw_mm(enc, f16w, bf16w, bwh, bblob, wo + 16l * d * d, bm4b, bxh, btap, uint64(k * mp4 * proj * 4l), u_d4, u_pr, mp4, proj, 4l * d, true)
                tw_bias(enc, btap, bblob, GkBiasActArgs(d = uint(proj), nelem = uint(nout * proj), boff = uint((fo + 12l * d)), act = BIAS_ACT_NONE, xoff = uint(k * mp4 * proj)))
            }
        }
        // the tail: post-LN over [npos x d], then the merger MLP over the [nout x 4d] view
        enc_ln(enc, bx, bxb, bblob, gk_ln_args(uint(d), uint(npos), t.eps, uint(t.post_ln_w), uint(t.post_ln_b)), npos)
        tw_mm(enc, f16w, bf16w, bwh, bblob, t.mm0_w, bxb, bxh, bm4b, 0ul, u_d4, u_d4, mp4, 4l * d, 4l * d, true)
        tw_bias(enc, bm4b, bblob, GkBiasActArgs(d = uint(4l * d), nelem = uint(nout * 4l * d), boff = uint(t.mm0_b), act = BIAS_ACT_GELU_TANH))
        tw_mm(enc, f16w, bf16w, bwh, bblob, t.mm2_w, bm4b, bxh, btail, 0ul, u_d4, u_pr, mp4, proj, 4l * d, true)
        tw_bias(enc, btail, bblob, GkBiasActArgs(d = uint(proj), nelem = uint(nout * proj), boff = uint(t.mm2_b), act = BIAS_ACT_NONE))
    }
    var served = false
    if (ran) {
        unsafe {
            memcpy(addr(s.ds_slice[0]), metal_buffer_contents(btail), uint64(nout * proj * 4l))
            for (k in range64(nds)) {
                memcpy(addr(s.ds_stash[k * nout * proj]),
                       reinterpret<uint8?>(metal_buffer_contents(btap)) + k * mp4 * proj * 4l, uint64(nout * proj * 4l))
            }
        }
        tw_count_encode(npos, t.n_layer, f16w || bf16w)
        served = true
    }
    pool_release(g_tw_pool, bx, bytes_row)
    pool_release(g_tw_pool, bxb, bytes_row)
    pool_release(g_tw_pool, bxb2, bytes_row)
    pool_release(g_tw_pool, braw, bytes_row)
    pool_release(g_tw_pool, bq, bytes_rowp)
    pool_release(g_tw_pool, bk, bytes_rowk)
    pool_release(g_tw_pool, bv, bytes_rowp)
    pool_release(g_tw_pool, bo_p, bytes_rowp)
    pool_release(g_tw_pool, bh, bytes_h)
    pool_release(g_tw_pool, batt, bytes_att)
    pool_release(g_tw_pool, bstat, bytes_stat)
    pool_release(g_tw_pool, bcos, bytes_tab)
    pool_release(g_tw_pool, bsin, bytes_tab)
    pool_release(g_tw_pool, bm4, bytes_m4)
    pool_release(g_tw_pool, bm4b, bytes_m4)
    pool_release(g_tw_pool, btail, bytes_pr)
    if (btap != null) {
        pool_release(g_tw_pool, btap, uint64(nds) * bytes_pr)
    }
    if (bxh != null) {
        pool_release(g_tw_pool, bxh, bytes_xh)
    }
    pool_release(g_tw_pool, bx0, bytes_x0)
    pool_release(g_tw_pool, bplanes, tw_planes_bytes(w, h))
    if (bposr != null) {
        pool_release(g_tw_pool, bposr, uint64(npos * d * 4l))
    }
    pool_release(g_upool, u_pd, 4ul)
    pool_release(g_upool, u_d, 4ul)
    pool_release(g_upool, u_d4, 4ul)
    pool_release(g_upool, u_ff, 4ul)
    pool_release(g_upool, u_pr, 4ul)
    if (!served) {
        return tw_decline(MetalTowerDecline.gpu_error)
    }
    return true
}

//! The qwen25v window ViT as ONE command buffer: conv + window-sort gather stem, RMS-normed
//! blocks, swiglu FFN at ff_pad, the merger tail; ONE readback lands sorted proj rows in s.mout.
[hot_path, arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane"), arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-attn-routes"), arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_qwen25v_blocks(t : Qwen25vTower; var s : Qwen25vState; planes : array<float>; w, h, npos : int64) : bool {   // nolint:STYLE038 — the dispatch chain is the shape
    return tw_decline(MetalTowerDecline.flavor) if (cpu_flavor_pinned())
    let d = t.n_embd
    let hs = d / t.n_head
    let ff = t.ff_pad
    let proj = t.proj_dim
    let hs_pad = max(64l, round_up(hs, 32l))
    var rs_args = GkRestrideArgs(rows = uint(npos), rows_pad = uint(npos), nheads = uint(t.n_head), hs = uint(hs), hsp = uint(hs_pad), sstride = uint(d), soff = 0u, boff = 0u)
    let nwin = long_length(s.win_lo) - 1l
    let max_wr = qwen25v_window_widest(s)
    let pd = q25v_patch_pad(t)
    //! hs/max_wr cap = the window kernel's tgmem tile (64 rows x 80); %4 npos = the merged row view
    if (d % 64l != 0l || ff % 64l != 0l || hs != 80l || proj % 64l != 0l
            || npos % 4l != 0l || pd % 64l != 0l || max_wr > 64l) {
        return tw_decline(MetalTowerDecline.shape)
    }
    if (!metal_tower_init() || !pf_tower_win_ready() || (q25v_half(t) && !t.blk_bf16 && !tw_half_ready())) {   // per-encode: re-arms after any shutdown seat
        return tw_decline(MetalTowerDecline.device)
    }
    residency_flush()   // pin/commit before the first submission (the post-CPU-window slack)
    let mp = round_up(npos, 32l)
    let nk64 = round_up(npos, 64l)
    let dp = t.n_head * hs_pad   // the padded attention width (the full layers' slab)
    let half = hs / 2l
    let nout = npos / 4l
    let mp4 = round_up(nout, 32l)
    let rows_ext = max(mp, mp4 * 4l)   //! bx/bxb double as the [nout x 4d] merged view - pad rows beyond mp
    let mapped = t.image_map != null
    var bblob = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.blob, 0l))), uint64(length(t.blob) * 4l), mapped)
    let f16_route = q25v_half(t) && !t.blk_bf16
    let bf16_route = q25v_half(t) && t.blk_bf16
    let bytes_row = uint64(rows_ext * d * 4l)
    let bytes_rowp = uint64(mp * dp * 4l)
    let bytes_rowk = uint64(nk64 * dp * 4l)   //! K panel: the QK grid walks nk64 key rows, past mp
    let bytes_h = uint64(mp * ff * 4l)
    let bytes_att = uint64(t.n_head * mp * nk64 * 2l)
    let bytes_stat = uint64(t.n_head * mp * 2l * 4l)
    let bytes_tab = uint64(npos * half * 4l)
    let bytes_m4 = uint64(mp4 * 4l * d * 4l)
    let bytes_pr = uint64(mp4 * proj * 4l)
    let bytes_x0 = uint64(mp * pd * 4l)
    let bytes_idx = uint64(npos * 4l)
    let bytes_wlo = uint64((nwin + 1l) * 4l)
    var bx = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bxb = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var bxb2 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)
    var braw = pool_acquire_pinned(g_tw_pool, g_dev, bytes_row)   // GEMM output ahead of rope + the head restride
    var bq = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowp)
    var bk = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowk)
    var bv = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowp)
    var bo_p = pool_acquire_pinned(g_tw_pool, g_dev, bytes_rowp)   // padded AV output ahead of the compact
    var bh = pool_acquire_pinned(g_tw_pool, g_dev, bytes_h)       // ffn gate (swiglu'd in place)
    var bhu = pool_acquire_pinned(g_tw_pool, g_dev, bytes_h)      // ffn up
    var batt = pool_acquire_pinned(g_tw_pool, g_dev, bytes_att)
    var bstat = pool_acquire_pinned(g_tw_pool, g_dev, bytes_stat)
    var bcos = pool_acquire_pinned(g_tw_pool, g_dev, bytes_tab)
    var bsin = pool_acquire_pinned(g_tw_pool, g_dev, bytes_tab)
    var bm4b = pool_acquire_pinned(g_tw_pool, g_dev, bytes_m4)    // mm0 out, GELU'd in place
    var btail = pool_acquire_pinned(g_tw_pool, g_dev, bytes_pr)
    var bx0 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_x0)     //! im2col rows - the GPU stem's input
    var bsrc = pool_acquire_pinned(g_tw_pool, g_dev, bytes_idx)   //! the window-sort gather indices
    var bwlo = pool_acquire_pinned(g_tw_pool, g_dev, bytes_wlo)   //! per-window first row + total sentinel
    let bytes_xh = uint64(max(mp * ff, mp4 * 4l * d) * 2l)
    var bxh = (f16_route || (bf16_route && pf_bf16_half_ready())) ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_xh) : null
    var bwh = (f16_route || bf16_route) ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wblob, 0l))), uint64(length(t.wblob) * 2l), mapped) : null
    var bplanes = tw_planes_up(planes, w, h)
    zero_rows(bk, npos, nk64, dp)
    unsafe {
        memcpy(metal_buffer_contents(bcos), addr(s.cos_t[0]), npos * half * 4l)
        memcpy(metal_buffer_contents(bsin), addr(s.sin_t[0]), npos * half * 4l)
        var sp = reinterpret<uint?>(metal_buffer_contents(bsrc))
        for (r in range64(npos)) {
            sp[r] = uint(s.src_of[r])
        }
        qwen25v_window_table(s, reinterpret<uint?>(metal_buffer_contents(bwlo)))
        zero_rows(bx, npos, rows_ext, d)
    }
    var u_d = uniform_u32(uint(d))
    var u_d4 = uniform_u32(uint(4l * d))
    var u_ff = uniform_u32(uint(ff))
    var u_pr = uniform_u32(uint(proj))
    var pc_rope = GkRopeTabArgs(rows = uint(npos), qs = uint(d), col = 0u, d = uint(d), dh = uint(hs), coff = 0u, soff = 0u)
    var u_pd = uniform_u32(uint(pd))
    var ka = AttnArgs(qd = uint(dp), kv_dim = uint(dp), head_size = uint(hs_pad), kv_mul = 1u,
        npos = uint(npos), np32 = uint(nk64), scale = 1.0 / sqrt(float(hs)),
        qoff = 0u, qrows = uint(mp), window = 0u, softcap = 0.0, hass = 0u, uend = uint(npos))
    var pc_win = GkWinAttnArgs(nheads = uint(t.n_head), hs = uint(hs), scale = 1.0 / sqrt(float(hs)))
    residency_flush()   // commit THIS encode's own notes before its first submission
    var err = ""
    let f16w = f16_route && bwh != null && bxh != null
    let bf16w = bf16_route && bwh != null
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        tw_patch_im2col(enc, bplanes, bx0, w, t.patch, pd, npos, mp, 1.0, 0.0)
        enc_f32_mm(enc, bblob, uint64(t.patch_w * 4l), bx0, braw, 0ul, u_pd, u_d, mp, d)
        var kg = GkRowGatherArgs(c = uint(d), rows = uint(npos), aoff = 0u, boff = 0u, coff = 0u, out_off = 0u, add_b = 0u, add_c = 0u, scale = 1.0)
        enc_row_gather(enc, braw, bsrc, g_one, g_one, bx, kg, npos * d)
        if (t.n_layer > 0l) {
            enc_tw_rms(enc, bx, bxb, bblob, gk_rms_args(uint(d), uint(npos), t.eps, uint(qwen25v_block_offs(t, 0l).ln1_w)), npos)
        } else {
            enc_tw_rms(enc, bx, bxb, bblob, gk_rms_args(uint(d), uint(npos), t.eps, uint(t.post_ln_w)), npos)
        }
        for (l in range64(t.n_layer)) {
            let o = qwen25v_block_offs(t, l)
            let full = qwen25v_layer_full(t, l)
            let last = l + 1l == t.n_layer
            let next_ln = last ? t.post_ln_w : qwen25v_block_offs(t, l + 1l).ln1_w
            //! the window kernel reads q/k/v compact (bq/bk/bv direct); full layers restride from braw
            tw_mm(enc, f16w, bf16w, bwh, bblob, o.w[QWEN25V_GEMM_Q], bxb, bxh, full ? braw : bq, 0ul, u_d, u_d, mp, d, d, true)
            tw_bias(enc, full ? braw : bq, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(o.b[QWEN25V_GEMM_Q]), act = BIAS_ACT_NONE))
            enc_tw_rope_tab(enc, full ? braw : bq, bcos, bsin, pc_rope, npos * d / 2l)
            if (full) {
                enc_head_pad(enc, braw, bq, rs_args, npos * t.n_head * hs_pad)
            }
            tw_mm(enc, f16w, bf16w, bwh, bblob, o.w[QWEN25V_GEMM_K], bxb, bxh, full ? braw : bk, 0ul, u_d, u_d, mp, d, d, false)
            tw_bias(enc, full ? braw : bk, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(o.b[QWEN25V_GEMM_K]), act = BIAS_ACT_NONE))
            enc_tw_rope_tab(enc, full ? braw : bk, bcos, bsin, pc_rope, npos * d / 2l)
            if (full) {
                enc_head_pad(enc, braw, bk, rs_args, npos * t.n_head * hs_pad)
            }
            tw_mm(enc, f16w, bf16w, bwh, bblob, o.w[QWEN25V_GEMM_V], bxb, bxh, full ? braw : bv, 0ul, u_d, u_d, mp, d, d, false)
            tw_bias(enc, full ? braw : bv, bblob, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(o.b[QWEN25V_GEMM_V]), act = BIAS_ACT_NONE))
            if (full) {
                enc_head_pad(enc, braw, bv, rs_args, npos * t.n_head * hs_pad)
                tw_pad_attention(enc, bq, bk, bv, batt, bstat, bo_p, bxb2, ka, rs_args, mp, nk64, npos, t.n_head, hs_pad)
            } else {
                enc_tower_win_attn(enc, bq, bk, bv, bxb2, bwlo, pc_win, nwin * t.n_head)
            }
            tw_mm(enc, f16w, bf16w, bwh, bblob, o.w[QWEN25V_GEMM_O], bxb2, bxh, bxb, 0ul, u_d, u_d, mp, d, d, true)
            var sm_o = gk_add_ln_args(uint(d), uint(npos), t.eps, uint(o.b[QWEN25V_GEMM_O]), true, uint(o.ln2_w), 0u)
            enc_tw_add_rms(enc, bx, bxb, bxb, bblob, sm_o, npos)
            tw_mm(enc, f16w, bf16w, bwh, bblob, o.w[QWEN25V_GEMM_GATE], bxb, bxh, bh, 0ul, u_d, u_ff, mp, ff, d, true)
            tw_mm(enc, f16w, bf16w, bwh, bblob, o.w[QWEN25V_GEMM_UP], bxb, bxh, bhu, 0ul, u_d, u_ff, mp, ff, d, false)
            var bg = GkBiasGateArgs(d = uint(ff), nelem = uint(npos * ff), goff = uint(o.b[QWEN25V_GEMM_GATE]), uoff = uint(o.b[QWEN25V_GEMM_UP]))
            enc_tw_bias_gate(enc, bh, bhu, bblob, bg, (npos * ff + 3l) / 4l)
            tw_mm(enc, f16w, bf16w, bwh, bblob, o.w[QWEN25V_GEMM_DOWN], bh, bxh, bxb2, 0ul, u_ff, u_d, mp, d, ff, true)
            var sm_d = gk_add_ln_args(uint(d), uint(npos), t.eps, uint(o.b[QWEN25V_GEMM_DOWN]), true, uint(next_ln), 0u)
            enc_tw_add_rms(enc, bx, bxb2, bxb, bblob, sm_d, npos)
        }
        tw_mm(enc, f16w, bf16w, bwh, bblob, t.mm0_w, bxb, bxh, bm4b, 0ul, u_d4, u_d4, mp4, 4l * d, 4l * d, true)
        tw_bias(enc, bm4b, bblob, GkBiasActArgs(d = uint(4l * d), nelem = uint(nout * 4l * d), boff = uint(t.mm0_b), act = BIAS_ACT_GELU_TANH))
        tw_mm(enc, f16w, bf16w, bwh, bblob, t.mm2_w, bm4b, bxh, btail, 0ul, u_d4, u_pr, mp4, proj, 4l * d, true)
        tw_bias(enc, btail, bblob, GkBiasActArgs(d = uint(proj), nelem = uint(nout * proj), boff = uint(t.mm2_b), act = BIAS_ACT_NONE))
    }
    var served = false
    if (ran) {
        unsafe {
            memcpy(addr(s.mout[0]), metal_buffer_contents(btail), uint64(nout * proj * 4l))
        }
        tw_count_encode(npos, t.n_layer, f16w || bf16w)
        served = true
    }
    pool_release(g_tw_pool, bx, bytes_row)
    pool_release(g_tw_pool, bxb, bytes_row)
    pool_release(g_tw_pool, bxb2, bytes_row)
    pool_release(g_tw_pool, braw, bytes_row)
    pool_release(g_tw_pool, bq, bytes_rowp)
    pool_release(g_tw_pool, bk, bytes_rowk)
    pool_release(g_tw_pool, bv, bytes_rowp)
    pool_release(g_tw_pool, bo_p, bytes_rowp)
    pool_release(g_tw_pool, bh, bytes_h)
    pool_release(g_tw_pool, bhu, bytes_h)
    pool_release(g_tw_pool, batt, bytes_att)
    pool_release(g_tw_pool, bstat, bytes_stat)
    pool_release(g_tw_pool, bcos, bytes_tab)
    pool_release(g_tw_pool, bsin, bytes_tab)
    pool_release(g_tw_pool, bm4b, bytes_m4)
    pool_release(g_tw_pool, btail, bytes_pr)
    pool_release(g_tw_pool, bx0, bytes_x0)
    pool_release(g_tw_pool, bplanes, tw_planes_bytes(w, h))
    pool_release(g_tw_pool, bsrc, bytes_idx)
    pool_release(g_tw_pool, bwlo, bytes_wlo)
    if (bxh != null) {
        pool_release(g_tw_pool, bxh, bytes_xh)
    }
    pool_release(g_upool, u_pd, 4ul)
    pool_release(g_upool, u_d, 4ul)
    pool_release(g_upool, u_d4, 4ul)
    pool_release(g_upool, u_ff, 4ul)
    pool_release(g_upool, u_pr, 4ul)
    if (!served) {
        return tw_decline(MetalTowerDecline.gpu_error)
    }
    return true
}

var private g_tw_conv1_pad : St2SlabBase   //!< the served whisper-class tower's first conv with its columns zero-padded to the 32 lattice
var private g_tw_conv1_piece_fault = false

//! Test seat: a whisper-class bake leaves its stem's first conv piece out of the block, as a malformed image would; old seat back
[cold_path]
def set_metal_conv1_piece_fault_(on : bool) : bool {
    let was = g_tw_conv1_piece_fault
    g_tw_conv1_piece_fault = on
    return was
}

//! The Metal image's first conv piece (`AUDIO_CONV1_PIECE`: the weight rows at the 32 lattice, the file's 3 x n_mel and zeros
//! past them), bound once a tower; null where the image holds none
[cold_path]
def private tw_conv1_pad_attach(t : AudioTower) : MetalBuffer? {
    let key = hash_combine64(intptr(plane_at(t.dev, 0l)), uint64(t.dev.n))
    return g_tw_conv1_pad.buf if (st2_slab_current(g_tw_conv1_pad, key))
    st2_slab_free(g_tw_conv1_pad)
    var piece = tw_dev_buffer(t.dev, t.devplan, AUDIO_CONV1_PIECE, t.image_map != null)
    g_tw_conv1_pad = St2SlabBase(buf = piece, key = key, borrowed = true)
    return piece
}

//! the stem's second conv as a GEMM over its im2col rows: the device q8 blob's region on a q8 tower, the halfwords in `bwh` on
//! the f16 lane, the f32 blob otherwise
def private conv2_mm(enc : MetalComputeEncoder?; t : AudioTower; bblob, bwh, bx2, bx2h, bxo, u_3d, u_d : MetalBuffer?; mp2 : int64) {
    let d = t.d_model
    if (!t.q8) {
        tw_mm(enc, t.gemm_f16, false, bwh, bblob, t.conv2_w_off, bx2, bx2h, bxo, 0ul, u_3d, u_d, mp2, d, 3l * d, true)
        return
    }
    if (bx2h != null) {
        tw_half(enc, bx2, bx2h, mp2 * 3l * d)
    }
    pf_enc_q8_mm(enc, g_tw_q8.buf, g_tw_q8_conv2, bx2, bx2h, bxo, u_3d, u_d, mp2, d, 3l * d)
}

// The whisper conv frontend for one mel chunk: im2col + conv GEMMs + bias + GELU + pos-add,
// one command buffer, s.x readback. BEST-EFFORT inside the tower knob: any decline is a
// silent false (no counter noise — the CPU conv serves and the blocks still ride the GPU).
[hot_path, arch(at = "../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_conv_frontend(t : AudioTower; var s : EncoderState; mel : MelChunk) : bool {
    if (cpu_flavor_pinned() || t.dev_backend != TowerDev.metal) {
        return false
    }
    let tin = AUDIO_CHUNK_FRAMES
    let tt = t.n_ctx
    let d = t.d_model
    let nm = t.n_mel
    // the first conv's 3 x n_mel columns ride the GEMM's 32 lattice: 80 mels' 240 pad to 256 through a padded weight copy
    let k1 = round_up(3l * nm, 32l)
    if (d % 64l != 0l || (3l * d) % 32l != 0l || !metal_tower_init() || (t.q8 && !tw_q8_ready(t)) || (t.gemm_f16 && !tw_half_ready())) {
        return false
    }
    var bw1 = k1 == 3l * nm ? null : tw_conv1_pad_attach(t)
    if (k1 != 3l * nm && bw1 == null) {
        return false
    }
    let mp1 = round_up(tin, 32l)
    let mp2 = round_up(tt, 32l)
    let mapped = t.image_map != null
    var bblob = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.fblob, 0l))), uint64(length(t.fblob) * 4l), mapped)
    var bwh = t.gemm_f16 ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wblob, 0l))), uint64(length(t.wblob) * 2l), mapped) : null
    return false if (t.gemm_f16 && bwh == null)
    let bytes_mel = uint64(nm * tin * 4l)
    let bytes_x1 = uint64(mp1 * k1 * 4l)
    let bytes_y1 = uint64(mp1 * d * 4l)
    let bytes_x2 = uint64(mp2 * 3l * d * 4l)
    let bytes_xo = uint64(mp2 * d * 4l)
    var bmel = pool_acquire_pinned(g_tw_pool, g_dev, bytes_mel)
    var bx1 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_x1)
    var by1 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_y1)
    var bx2 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_x2)
    var bxo = pool_acquire_pinned(g_tw_pool, g_dev, bytes_xo)
    var bx2h = (t.gemm_f16 || (t.q8 && pf_q8_mm_half())) ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_x2 / 2ul) : null
    unsafe {
        memcpy(metal_buffer_contents(bmel), addr(mel.data[0]), bytes_mel)
    }
    var u_nm3 = uniform_u32(uint(k1))
    var u_d = uniform_u32(uint(d))
    var u_3d = uniform_u32(uint(3l * d))
    var ka1 = GkIm2col1dArgs(cin = uint(nm), tin = uint(tin), tout = uint(tin), k = 3u, stride = 1u, pad_l = 1u, dilation = 1u, transposed = 0u, kdim = uint(k1),
        xoff = 0u, coloff = 0u, row_major = 0u, r0 = 0u, mp = uint(mp1))
    var ka2 = GkIm2col1dArgs(cin = uint(d), tin = uint(tin), tout = uint(tt), k = 3u, stride = 2u, pad_l = 1u, dilation = 1u, transposed = 0u, kdim = uint(3l * d),
        xoff = 0u, coloff = 0u, row_major = 1u, r0 = 0u, mp = uint(mp2))
    var err = ""
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        enc_st2_im2col(enc, bmel, bx1, ka1, mp1 * k1)
        if (bw1 != null) {
            enc_f32_mm(enc, bw1, 0ul, bx1, by1, 0ul, u_nm3, u_d, mp1, d)
        } else {
            enc_f32_mm(enc, bblob, uint64(t.conv1_w_off * 4l), bx1, by1, 0ul, u_nm3, u_d, mp1, d)
        }
        tw_bias(enc, by1, bblob, GkBiasActArgs(d = uint(d), nelem = uint(tin * d), boff = uint(t.conv1_b_off), act = t.gelu_tanh ? BIAS_ACT_GELU_TANH : BIAS_ACT_GELU_ERF))
        enc_st2_im2col(enc, by1, bx2, ka2, mp2 * 3l * d)
        conv2_mm(enc, t, bblob, bwh, bx2, bx2h, bxo, u_3d, u_d, mp2)
        tw_bias(enc, bxo, bblob, GkBiasActArgs(d = uint(d), nelem = uint(tt * d), boff = uint(t.conv2_b_off), act = t.gelu_tanh ? BIAS_ACT_GELU_TANH : BIAS_ACT_GELU_ERF))
        tw_bias(enc, bxo, bblob, GkBiasActArgs(d = uint(tt * d), nelem = uint(tt * d), boff = uint(t.pos_off), act = BIAS_ACT_NONE))
    }
    var served = false
    if (ran) {
        unsafe {
            memcpy(addr(s.x[0]), metal_buffer_contents(bxo), uint64(tt * d * 4l))
        }
        g_tower_convs++
        served = true
    }
    pool_release(g_tw_pool, bmel, bytes_mel)
    pool_release(g_tw_pool, bx1, bytes_x1)
    pool_release(g_tw_pool, by1, bytes_y1)
    pool_release(g_tw_pool, bx2, bytes_x2)
    pool_release(g_tw_pool, bxo, bytes_xo)
    if (bx2h != null) {
        pool_release(g_tw_pool, bx2h, bytes_x2 / 2ul)
    }
    pool_release(g_upool, u_nm3, 4ul)
    pool_release(g_upool, u_d, 4ul)
    pool_release(g_upool, u_3d, 4ul)
    return served
}

// The qwen3a conv frontend needs PADDED weights for the tile GEMM (n_ch=480 fails ndim%64,
// conv1's kdim=9 fails %32): a driver-owned buffer minted once per tower — out-channels
// padded to ncp=pad64(n_ch), conv1's K padded to 32, biases padded with zeros.
var private g_tw_q3a_wpad : St2SlabBase

//! the Metal image's padded conv piece bound once a tower; false where the image holds none
[cold_path]
def private q3a_wpad_attach(t : Qwen3aTower) : bool {
    let key = hash_combine64(intptr(plane_at(t.core.dev, 0l)), uint64(t.core.dev.n))
    return true if (st2_slab_current(g_tw_q3a_wpad, key))
    st2_slab_free(g_tw_q3a_wpad)
    var piece = tw_dev_buffer(t.core.dev, t.core.devplan, TW_Q3A_WPAD_PIECE, t.image_map != null)
    g_tw_q3a_wpad = St2SlabBase(buf = piece, key = key, borrowed = true)
    return piece != null
}

//! The padded conv piece off the staging's source rows (`TowerSrc.rows`, `q3a_convs_len`: each conv's weights then bias): c1
//! [ncp][32] with 9 real K columns, c2 / c3 [ncp][9 nch], then the three biases at ncp each, zeros elsewhere; false where the
//! staging holds no such rows
[cold_path, mint_only(description = "this converts qwen3a's conv source rows into the padded Metal conv piece")]
def private q3a_wpad_bake(t : Qwen3aTower; rows : PlaneF; var b : TowerDevBuild) : bool {
    let nch = t.n_ch
    return false if (t.c1_w_off >= 0l || rows.n != q3a_convs_len(nch))
    let ncp = round_up(nch, 64l)
    let ka2 = 9l * nch
    let r1b = nch * 9l
    let r2w = r1b + nch
    let r2b = r2w + nch * ka2
    let r3w = r2b + nch
    let r3b = r3w + nch * ka2
    var inscope p : array<float>
    p |> reserve_resize(ncp * 32l + 2l * ncp * ka2 + 3l * ncp)
    for (oc in range64(nch)) {   // c1: [ncp][32], 9 real K columns
        for (k in range64(9l)) {
            p[oc * 32l + k] = rows[oc * 9l + k]
        }
    }
    let o2 = ncp * 32l
    let o3 = o2 + ncp * ka2
    for (oc in range64(nch)) {   // c2/c3: [ncp][9*nch], dense K
        for (k in range64(ka2)) {
            p[o2 + oc * ka2 + k] = rows[r2w + oc * ka2 + k]
            p[o3 + oc * ka2 + k] = rows[r3w + oc * ka2 + k]
        }
    }
    let o4 = o3 + ncp * ka2
    for (oc in range64(nch)) {   // padded biases
        p[o4 + oc] = rows[r1b + oc]
        p[o4 + ncp + oc] = rows[r2b + oc]
        p[o4 + 2l * ncp + oc] = rows[r3b + oc]
    }
    tower_dev_put(b, TW_Q3A_WPAD_PIECE, p)
    return true
}

let private TW_Q3A_WPAD_PIECE = "mt.q3a.wpad"   //! qwen3a's padded conv weights and biases in a Metal device block

//! qwen3a's Metal device block (`#tower-dev-block`) off the GEMMs' source form `src`: the core's pieces, the front's padded conv
//! weights the attach builds, and on the q8 lane the conv-out and projector GEMMs' slab (`src.xq` / `src.xs16`)
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block"), mint_only(root = true, description = "this mints qwen3a's Metal device block")]
def private metal_qwen3a_bake(t : Qwen3aTower; src : TowerSrc; var b : TowerDevBuild) : bool {
    return false if (!metal_audio_tower_bake_into(t.core, src, false, b) || !q3a_wpad_bake(t, src.rows, b))
    return true if (!t.cq8)
    var inscope rg <- tower_q3a_regions(t, true)
    g_tw_bake_src = TowerSrc(q = src.xq, s16 = src.xs16)
    let ok = tw_q8_rg_bake(g_tw_q8_q3a, rg, b)
    g_tw_bake_src = TowerSrc()
    return ok
}

//! a Metal qwen3a image's conv-out and projector GEMMs on its lane: the q8 slab bound off its piece, or the half tensor GEMM the halfwords need
def private q3a_weights_ready(t : Qwen3aTower) : bool {
    if (t.cq8) {
        return true if (g_tw_q8_q3a.slab.key == tw_dev_key(t.core.dev) && g_tw_q8_q3a.slab.buf != null)
        return tw_q8_rg_dev_bind(g_tw_q8_q3a, t.core.dev, t.core.devplan, t.image_map != null)
    }
    return !t.cf16 || tw_half_ready()
}

//! qwen3a's MLP projector on the device (`#tower-dev-block`) on the image's lane: the normed rows in `s.xb`, mm1 with its bias and
//! erf GELU, mm2 with its bias, read back into `s.out`; false with the decline counted where it cannot serve
[hot_path]
def private metal_q3a_proj(t : Qwen3aTower; var s : EncoderState; npos : int64) : bool {
    return tw_decline(MetalTowerDecline.flavor) if (t.core.dev_backend != TowerDev.metal)
    return tw_decline(MetalTowerDecline.device) if (!metal_tower_init() || !q3a_weights_ready(t))
    let d = t.core.d_model
    let mapped = t.image_map != null
    var bcb = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.cblob, 0l))), uint64(length(t.cblob) * 4l), mapped)
    var bwh = t.cf16 ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wcblob, 0l))), uint64(length(t.wcblob) * 2l), mapped) : null
    return tw_decline(MetalTowerDecline.memory) if (t.cf16 && bwh == null)
    let ran = tw_proj_rows(g_tw_q8_q3a, t.cq8, bwh, bcb, s.xb, s.out, npos, d, TwProjStage(w = t.mm1_w_off, b = t.mm1_b_off, n = d, act = BIAS_ACT_GELU_ERF),
        TwProjStage(w = t.mm2_w_off, b = t.mm2_b_off, n = t.proj_dim, act = BIAS_ACT_NONE))
    if (ran) {
        g_tower_tail_encodes++
    }
    return ran
}

// one conv2d stage: padded im2col + the f32 tile GEMM + padded bias + erf-GELU
def private q3a_stage(enc : MetalComputeEncoder?; bsrc, bcol, bout : MetalBuffer?; yoff : uint64; im : GkIm2col2dArgs;
                      u_kdim, u_ncp : MetalBuffer?; tm, mp, ncp : int64; woff, boff : uint64) {
    var ima = im
    enc_im2col2d(enc, bsrc, bcol, ima, int64(im.rows * im.kdp))
    enc_f32_mm(enc, g_tw_q3a_wpad.buf, woff, bcol, bout, yoff, u_kdim, u_ncp, mp, ncp)
    tw_bias(enc, bout, g_tw_q3a_wpad.buf, GkBiasActArgs(d = uint(ncp), nelem = uint(tm), boff = uint(boff / 4ul), act = BIAS_ACT_GELU_ERF, xoff = uint(yoff / 4ul)))
}

//! The qwen3a front for one WINDOW: chunk convs + feature shuffle + conv_out on the image's lane + bias/positions
//! in one command buffer, s.x readback.
[hot_path, arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_q3a_front(t : Qwen3aTower; win : MelChunk; n_chunks : int64; var s : EncoderState) : bool {   // nolint:STYLE038 — the dispatch chain is the shape
    let nm = t.core.n_mel
    let nch = t.n_ch
    let ncp = round_up(nch, 64l)
    let k2 = 9l * nch
    let d = t.core.d_model
    let featw = 16l * nch
    let npos = n_chunks * QWEN3A_TOK_PER_CHUNK
    //! the shape gates run first so a forever-declining tower never mints the padded slab
    if (k2 % 32l != 0l || featw % 32l != 0l || d % 64l != 0l || t.core.dev_backend != TowerDev.metal
            || cpu_flavor_pinned() || !metal_tower_init() || !pf_q3a_front_ready() || !q3a_weights_ready(t) || !q3a_wpad_attach(t)) {
        return false
    }
    let xin_n = QWEN3A_CHUNK * nm
    let y3_rows = 16l * QWEN3A_TOK_PER_CHUNK   // 208 per chunk
    let mp3 = round_up(y3_rows, 32l)      // the stage-3 GEMM pads to 224 rows
    let mpn = round_up(npos, 32l)
    let o2 = ncp * 32l
    let o3 = o2 + ncp * k2
    let o4 = o3 + ncp * k2
    let mapped = t.image_map != null
    var bcb = plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.cblob, 0l))), uint64(length(t.cblob) * 4l), mapped)
    var bwh = t.cf16 ? plane_buffer(g_dev, unsafe(reinterpret<void?>(plane_at(t.wcblob, 0l))), uint64(length(t.wcblob) * 2l), mapped) : null
    return false if (t.cf16 && bwh == null)
    let bytes_xin = uint64(n_chunks * xin_n * 4l)
    let bytes_col = uint64(max(3200l * 32l, 800l * k2) * 4l)
    let bytes_y1 = uint64(3200l * ncp * 4l)
    let bytes_y2 = uint64(800l * ncp * 4l)
    let bytes_y3 = uint64(n_chunks * mp3 * ncp * 4l)
    let bytes_feat = uint64(mpn * featw * 4l)
    let bytes_x = uint64(mpn * d * 4l)
    var bxin = pool_acquire_pinned(g_tw_pool, g_dev, bytes_xin)
    var bcol = pool_acquire_pinned(g_tw_pool, g_dev, bytes_col)
    var by1 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_y1)
    var by2 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_y2)
    var by3 = pool_acquire_pinned(g_tw_pool, g_dev, bytes_y3)
    var bfeat = pool_acquire_pinned(g_tw_pool, g_dev, bytes_feat)
    var bx = pool_acquire_pinned(g_tw_pool, g_dev, bytes_x)
    let bytes_feath = uint64(mpn * featw * 2l)
    var bfeath = (t.cf16 || (t.cq8 && pf_q8_mm_half())) ? pool_acquire_pinned(g_tw_pool, g_dev, bytes_feath) : null
    unsafe {   // the per-chunk [ih][iw] extract from the window's mel-major plane, straight into the mapped slab
        var p = reinterpret<float?>(metal_buffer_contents(bxin))
        for (ci in range64(n_chunks)) {
            for (ih in range64(nm)) {
                for (iw in range64(QWEN3A_CHUNK)) {
                    p[ci * xin_n + ih * QWEN3A_CHUNK + iw] = win.data[ih * win.n_len + ci * QWEN3A_CHUNK + iw]
                }
            }
        }
    }
    var u_nch = uniform_u32(uint(nch))
    var u_ncp = uniform_u32(uint(ncp))
    var u_kd32 = uniform_u32(32u)
    var u_k2 = uniform_u32(uint(k2))
    var u_featw = uniform_u32(uint(featw))
    var u_d = uniform_u32(uint(d))
    var err = ""
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        for (ci in range64(n_chunks)) {
            q3a_stage(enc, bxin, bcol, by1, 0ul,
                GkIm2col2dArgs(iw = uint(QWEN3A_CHUNK), ih = uint(nm), cin = 1u, sstride = 1u, kdp = 32u, rows = 3200u, soff = uint(ci * xin_n)),
                u_kd32, u_ncp, 3200l * ncp, 3200l, ncp, 0ul, uint64(o4 * 4l))
            q3a_stage(enc, by1, bcol, by2, 0ul,
                GkIm2col2dArgs(iw = 50u, ih = 64u, cin = uint(nch), sstride = uint(ncp), kdp = uint(k2), rows = 800u, soff = 0u),
                u_k2, u_ncp, 800l * ncp, 800l, ncp, uint64(o2 * 4l), uint64((o4 + ncp) * 4l))
            q3a_stage(enc, by2, bcol, by3, uint64(ci * mp3 * ncp * 4l),
                GkIm2col2dArgs(iw = 25u, ih = 32u, cin = uint(nch), sstride = uint(ncp), kdp = uint(k2), rows = uint(y3_rows), soff = 0u),
                u_k2, u_ncp, y3_rows * ncp, mp3, ncp, uint64(o3 * 4l), uint64((o4 + 2l * ncp) * 4l))
        }
        enc_q3a_shuffle(enc, by3, bfeat, GkQ3aShuffleArgs(nch = uint(nch), ncp = uint(ncp), chunk_stride = uint(mp3 * ncp), npos = uint(npos)), npos * featw)
        fc_lane_mm(enc, g_tw_q8_q3a, t.cq8, t.cf16, bwh, bcb, bfeath, t.cout_w_off, bfeat, bx, u_featw, u_d, mpn, d, featw)
        tw_bias(enc, bx, bcb, GkBiasActArgs(d = uint(d), nelem = uint(npos * d), boff = uint(t.cout_b_off), act = BIAS_ACT_NONE))
        tw_bias(enc, bx, bcb, GkBiasActArgs(d = uint(QWEN3A_TOK_PER_CHUNK * d), nelem = uint(npos * d), boff = uint(t.pos_off), act = BIAS_ACT_NONE))
    }
    var served = false
    if (ran) {
        unsafe {
            memcpy(addr(s.x[0]), metal_buffer_contents(bx), uint64(npos * d * 4l))
        }
        g_tower_convs += n_chunks
        served = true
    }
    pool_release(g_tw_pool, bxin, bytes_xin)
    pool_release(g_tw_pool, bcol, bytes_col)
    pool_release(g_tw_pool, by1, bytes_y1)
    pool_release(g_tw_pool, by2, bytes_y2)
    pool_release(g_tw_pool, by3, bytes_y3)
    pool_release(g_tw_pool, bfeat, bytes_feat)
    pool_release(g_tw_pool, bx, bytes_x)
    if (bfeath != null) {
        pool_release(g_tw_pool, bfeath, bytes_feath)
    }
    pool_release(g_upool, u_nch, 4ul)
    pool_release(g_upool, u_ncp, 4ul)
    pool_release(g_upool, u_kd32, 4ul)
    pool_release(g_upool, u_k2, 4ul)
    pool_release(g_upool, u_featw, 4ul)
    pool_release(g_upool, u_d, 4ul)
    return served
}

//! The qwen3a mel: DFT (transposed-twiddle GEMM) -> power -> mel-filter GEMM -> the mel-major
//! log10 store, one command buffer off the CPU-windowed xw frames; m.data readback. The global
//! max−8 clamp stays with the caller.
[hot_path, arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def private metal_q3a_mel(xw : array<float>; n_len, n_fft, n_bins, n_mel : int64;
                          twiddles, filters : array<float>; var m : WhisperMel) : bool {
    if (n_mel % 64l != 0l || n_len < 1l || cpu_flavor_pinned() || !metal_tower_init() || !pf_q3a_mel_ready()) {
        return false
    }
    let mp = round_up(n_len, 32l)
    let kfp = round_up(n_fft, 32l)
    let dft_out_pad = round_up(2l * n_bins, 64l)
    let ldpow = round_up(n_bins, 32l)
    let bytes_xw = uint64(mp * kfp * 4l)
    let bytes_tw = uint64(dft_out_pad * kfp * 4l)
    let bytes_re = uint64(mp * dft_out_pad * 4l)
    let bytes_pow = uint64(mp * ldpow * 4l)
    let bytes_fil = uint64(n_mel * ldpow * 4l)
    let bytes_raw = uint64(mp * n_mel * 4l)
    let bytes_out = uint64(n_mel * n_len * 4l)
    var bxw = pool_acquire_pinned(g_tw_pool, g_dev, bytes_xw)
    var btw = pool_acquire_pinned(g_tw_pool, g_dev, bytes_tw)
    var bre = pool_acquire_pinned(g_tw_pool, g_dev, bytes_re)
    var bpow = pool_acquire_pinned(g_tw_pool, g_dev, bytes_pow)
    var bfil = pool_acquire_pinned(g_tw_pool, g_dev, bytes_fil)
    var braw = pool_acquire_pinned(g_tw_pool, g_dev, bytes_raw)
    var bout = pool_acquire_pinned(g_tw_pool, g_dev, bytes_out)
    upload_rows_strided(bxw, unsafe(addr<float const?>(xw[0])), n_len, n_fft, kfp)   // xw rows at the padded k stride, zero tails; pad rows zeroed
    zero_rows(bxw, n_len, mp, kfp)
    tw_twiddle_panel(btw, unsafe(addr<float const?>(twiddles[0])), n_bins, n_fft, kfp, dft_out_pad)
    upload_rows_strided(bfil, unsafe(addr<float const?>(filters[0])), n_mel, n_bins, ldpow)   // the mel filterbank [n_mel x ldpow], k-padded
    var u_kfp = uniform_u32(uint(kfp))
    var u_dft_out_pad = uniform_u32(uint(dft_out_pad))
    var u_nbins = uniform_u32(uint(n_bins))
    var u_ldpow = uniform_u32(uint(ldpow))
    var u_totpow = uniform_u32(uint(mp * ldpow))
    var u_nmel = uniform_u32(uint(n_mel))
    var u_nlen = uniform_u32(uint(n_len))
    var u_floor = uniform_f32(TW_MEL_FLOOR)   // the whisper preprocessor's 2^-24 floor
    var u_scale = uniform_f32(0.43429448190325176)     // log10 e — the CPU stores log10
    var u_totm = uniform_u32(uint(n_len * n_mel))
    var err = ""
    let ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
        // the float tiles: a quiet bin sits 80 dB under the frame's loud ones, below what a half tile resolves
        enc_f32_exact_mm(enc, btw, 0ul, bxw, bre, 0ul, u_kfp, u_dft_out_pad, mp, dft_out_pad)
        enc_q3a_pow(enc, bre, bpow, u_nbins, u_dft_out_pad, u_ldpow, u_totpow, mp * ldpow)
        enc_f32_exact_mm(enc, bfil, 0ul, bpow, braw, 0ul, u_ldpow, u_nmel, mp, n_mel)
        enc_q3a_logmel_t(enc, braw, bout, u_nmel, u_nlen, u_floor, u_scale, u_totm, n_len * n_mel)
    }
    var served = false
    if (ran) {
        unsafe {
            memcpy(addr(m.data[0]), metal_buffer_contents(bout), uint64(n_mel * n_len * 4l))
        }
        g_tower_mels++
        served = true
    }
    pool_release(g_tw_pool, bxw, bytes_xw)
    pool_release(g_tw_pool, btw, bytes_tw)
    pool_release(g_tw_pool, bre, bytes_re)
    pool_release(g_tw_pool, bpow, bytes_pow)
    pool_release(g_tw_pool, bfil, bytes_fil)
    pool_release(g_tw_pool, braw, bytes_raw)
    pool_release(g_tw_pool, bout, bytes_out)
    pool_release(g_upool, u_kfp, 4ul)
    pool_release(g_upool, u_dft_out_pad, 4ul)
    pool_release(g_upool, u_nbins, 4ul)
    pool_release(g_upool, u_ldpow, 4ul)
    pool_release(g_upool, u_totpow, 4ul)
    pool_release(g_upool, u_nmel, 4ul)
    pool_release(g_upool, u_nlen, 4ul)
    pool_release(g_upool, u_floor, 4ul)
    pool_release(g_upool, u_scale, 4ul)
    pool_release(g_upool, u_totm, 4ul)
    return served
}

struct private St2SlabBase {
    buf : MetalBuffer?
    key : uint64
    bytes : uint64     //!< the buffer's bytes, where a bake copies it into a device-block piece
    borrowed : bool    //!< the buffer wraps an image's device-block piece (the region cache owns it): freeing the slab drops the view alone
}

//! Untracked: the slab is GPU-read-only and written once here, as the model weights are.
[cold_path]
def private st2_slab_upload(var base : St2SlabBase; host : array<float>; key : uint64) : bool {
    let bytes = uint64(long_length(host) * 4l)
    base.buf = metal_new_buffer_untracked(g_dev, bytes)
    if (base.buf == null) {
        return false
    }
    unsafe {
        memcpy(metal_buffer_contents(base.buf), addr(host[0]), bytes)
    }
    base.key = key
    return true
}

def private st2_release_any(var b : MetalBuffer?) {
    release_handle(b)
}

def private st2_release_any(var a : array<auto(TT)>) {
    for (e in a) {
        st2_release_any(e)
    }
}

def private st2_release_any(var x : auto(TT)) {
    static_if (typeinfo is_struct(type<TT>)) {
        apply(x) $(name, field) {
            st2_release_any(field)
        }
    }
}

def private st2_slab_free(var base : auto(TT)) {
    if (!base.borrowed) {
        st2_release_any(base)
    }
    unsafe {
        delete base
    }
    base.key = 0ul
}

//! The slab for `key` stands: its buffer is up under that key.
def private st2_slab_current(base : St2SlabBase; key : uint64) : bool => base.buf != null && base.key == key

// ===== the silero VAD seat: the encoder over every chunk of a call, then the recurrence over them in one threadgroup =====

var private g_tw_vad_w : St2SlabBase   //!< the VAD's weight slab on the device, keyed by its content hash
var private g_tw_vad_calls = 0l
var private g_tw_vad_chunks = 0l

//! The VAD calls and chunks the device served.
def metal_tower_vad_stats : tuple<calls : int64; chunks : int64> => (calls = g_tw_vad_calls, chunks = g_tw_vad_chunks)

def private tw_vad_release {
    st2_slab_free(g_tw_vad_w)
}

def private tw_vad_attach(m : VadModel) : bool {
    return true if (st2_slab_current(g_tw_vad_w, m.slab_key))
    return tw_vad_attach_build(m)
}

//! ... uploaded on a new model's slab
[cold_path]
def private tw_vad_attach_build(m : VadModel) : bool {
    tw_vad_release()
    return st2_slab_upload(g_tw_vad_w, m.slab, m.slab_key)
}

let private TW_VAD_LSTM_LANES = 1024u   //! the recurrence's one threadgroup (`MetalVadLstm`'s tg): a lane a gate row
var private g_tw_vad_lanes_probe = 0u   //! a test's stand-in for the recurrence pipeline's thread cap; 0 = the pipeline's

//! A test's stand-in for the VAD recurrence pipeline's largest threadgroup (`lanes`; 0 reads the pipeline's again) - the
//! `device` decline's seam on a GPU whose cap sits under the kernel's 1024 lanes. Answers the stand-in it replaced.
def set_metal_vad_lanes_probe_(lanes : uint) : uint {
    let was = g_tw_vad_lanes_probe
    g_tw_vad_lanes_probe = lanes
    return was
}

def private tw_vad_lstm_lanes : uint => g_tw_vad_lanes_probe != 0u ? g_tw_vad_lanes_probe : pf_vad_lstm_lanes()

//! the n samples at `src` as ceil(n / 512) chunks behind the stream's 64-sample context, one command buffer: the encoder a
//! threadgroup a chunk, the recurrence walking them all; the probabilities and the stream's h and c read back once
[hot_path, arch(at="../ARCHITECTURE_MEDIA.md#tower-gpu-hook")]
def private metal_vad_chunks(m : VadModel; var st : VadState; src : float const?; n : int64; var probs : array<float>) : bool {
    return tw_decline(MetalTowerDecline.flavor) if (cpu_flavor_pinned())
    if (!gk_vad_shape_ok(m, st, n)) {
        return tw_decline(MetalTowerDecline.shape)
    }
    if (!metal_tower_init() || !pf_vad_ready() || tw_vad_lstm_lanes() < TW_VAD_LSTM_LANES || !tw_vad_attach(m)) {
        return tw_decline(MetalTowerDecline.device)
    }
    let nch = (n + GK_VAD_CHUNK - 1l) / GK_VAD_CHUNK
    let bytes_p = uint64(nch * 4l)
    var s = MetalBufSet()
    var bx = buf_set_take(s, g_tw_pool, uint64((64l + nch * GK_VAD_CHUNK) * 4l))
    var bgx = buf_set_take(s, g_tw_pool, uint64(nch * 4l * GK_VAD_HIDDEN * 4l))
    var bst = buf_set_take(s, g_tw_pool, uint64(2l * GK_VAD_HIDDEN * 4l))
    var bp = buf_set_take(s, g_tw_pool, bytes_p)
    let short = s.short
    var ran = false
    if (!short) {
        unsafe {
            gk_vad_stage(reinterpret<float?>(metal_buffer_contents(bx)), st, src, n, nch)
            var sp = reinterpret<float?>(metal_buffer_contents(bst))
            memcpy(sp, addr(st.h[0]), uint64(GK_VAD_HIDDEN * 4l))
            memcpy(sp + GK_VAD_HIDDEN, addr(st.c[0]), uint64(GK_VAD_HIDDEN * 4l))
        }
        var ka = gk_vad_args(m.slab_offs, nch)
        var err = ""
        ran = with_compute_encoder(g_queue, err) $(enc : MetalComputeEncoder?) {   // nolint:PERF026 — the error-text fetch runs only on the failure leg
            enc_vad_enc(enc, bx, g_tw_vad_w.buf, bgx, ka, nch)
            enc_vad_lstm(enc, bgx, g_tw_vad_w.buf, bst, bp, ka)
        }
        if (ran) {
            let p0 = length(probs)
            probs |> resize(p0 + int(nch))   // nolint:PERF026 — the caller's probability row grows by the call's chunks: the seat's one output
            unsafe {
                let xp = reinterpret<float const?>(metal_buffer_contents(bx))
                memcpy(addr(st.context[0]), xp + nch * GK_VAD_CHUNK, 256ul)
                let sp = reinterpret<float const?>(metal_buffer_contents(bst))
                memcpy(addr(st.h[0]), sp, uint64(GK_VAD_HIDDEN * 4l))
                memcpy(addr(st.c[0]), sp + GK_VAD_HIDDEN, uint64(GK_VAD_HIDDEN * 4l))
                memcpy(addr(probs[p0]), metal_buffer_contents(bp), bytes_p)
            }
            g_tw_vad_calls++
            g_tw_vad_chunks += nch
        }
    }
    buf_set_release(s, g_tw_pool)
    if (!ran) {
        return tw_decline(short ? MetalTowerDecline.memory : MetalTowerDecline.gpu_error)
    }
    return true
}

//! The q3a pad and the StyleTTS2 slabs key on host plane addresses, which a weights-epoch drop makes lie;
//! the held encoder rows and the VAD slab outlive their model otherwise.
def private tw_weights_drop {
    st2_slab_free(g_tw_q3a_wpad)
    st2_slab_free(g_tw_q8)
    st2_slab_free(g_tw_q8_vis)
    st2_slab_free(g_tw_q8_fc.slab)
    st2_slab_free(g_tw_q8_g4a.slab)
    st2_slab_free(g_tw_q8_q3a.slab)
    st2_slab_free(g_tw_kq_fc)
    g_tw_kq_fc_binds |> clear()
    st2_slab_free(g_tw_conv1_pad)
    st2_slab_free(g_tw_ga_mel_panel)
    tw_rows_drop()
    g_tw_zap_recs_key = 0ul
    tw_zap_lang_release()
    tw_vad_release()
}

[init]
def dasllama_metal_tower_register {
    register_reload_prep(@@tw_weights_drop)
    register_tower_half_gate(@@metal_tower_half_gate)
    g_tw_env_tower_flash = g_env_metal.tower_flash
    if (!g_tw_env_tower_flash) {
        to_log(LOG_INFO, "dasLLAMA metal tower: DASLLAMA_METAL_TOWER_FLASH=0 - the dk72 one-pass attention stays off, the slab trio serves\n")
    }
    register_gemma4uv_gpu(@@metal_gemma4uv_encode)
    register_gemma4uv_gpu_gate(@@metal_gemma4uv_load_why)
    register_gemma4uv_flavor(TowerDev.metal, @@metal_vision_serves_model, @@metal_gemma4uv_bake)
    register_gemma4v_gpu(@@metal_gemma4v_blocks, @@metal_tower_serves)
    register_gemma3v_gpu(@@metal_gemma3v_blocks, @@metal_tower_serves)
    register_qwen3v_gpu(@@metal_qwen3v_blocks, @@metal_tower_serves)
    register_qwen25v_gpu(@@metal_qwen25v_blocks)
    register_tower_blocks_gpu(@@metal_tower_blocks)
    register_tower_blocks_ln_post_gpu(@@metal_tower_blocks_ln_post)
    register_tower_blocks_tail_gpu(@@metal_tower_blocks_tail)
    register_tower_conv_gpu(@@metal_conv_frontend)
    register_qwen3a_front_gpu(@@metal_q3a_front)
    register_gemma3v_flavor(TowerDev.metal, @@metal_vision_serves_model, @@metal_gemma3v_bake)
    register_qwen3v_flavor(TowerDev.metal, @@metal_vision_serves_model, @@metal_qwen3v_bake)
    register_gemma4v_flavor(TowerDev.metal, @@metal_vision_serves_model, @@metal_gemma4v_bake)
    register_qwen25v_flavor(TowerDev.metal, @@metal_vision_serves_model, @@metal_qwen25v_bake)
    register_qwen3a_flavor(TowerDev.metal, @@metal_qwen3a_serves_model, @@metal_qwen3a_bake)
    register_qwen3a_proj_gpu(@@metal_q3a_proj)
    register_whisper_mel_gpu(@@metal_q3a_mel)
    register_gemma4a_chunk_gpu(@@metal_gemma4a_chunk)
    register_gemma4a_flavor(TowerDev.metal, @@metal_gemma4a_serves_model, @@metal_gemma4a_bake)
    register_canary_gpu(@@metal_canary_blocks)
    register_canary_front_gpu(@@metal_canary_front)
    register_canary_flavor(TowerDev.metal, @@metal_canary_serves_model, @@metal_canary_bake)
    register_parakeet_gpu_encode(@@metal_parakeet_encode)
    register_parakeet_flavor(TowerDev.metal, @@metal_parakeet_serves_model, @@metal_parakeet_bake)
    register_gigaam_gpu(@@metal_tower_serves, true)
    register_gigaam_gpu_exact(@@metal_gigaam_exact_serves)
    register_gigaam_gpu_encode(@@metal_gigaam_encode)
    register_gigaam_zap_gpu_encode(@@tw_zap_encode)
    register_gigaam_gpu_ctc(@@metal_gigaam_ctc)
    register_gigaam_flavor(TowerDev.metal, @@metal_gigaam_serves_model, @@metal_gigaam_bake)
    register_audio_tower_flavor(TowerDev.metal, @@metal_audio_tower_serves_model, @@metal_audio_tower_bake)
    register_tower_rows_gen(@@metal_tower_rows_gen)
    register_vad_gpu(@@metal_vad_chunks)
}
