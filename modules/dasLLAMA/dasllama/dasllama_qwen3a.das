options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_qwen3a shared public
options _function_length = 0   // model forward/serialize walks mirror the model schema

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require math
require daslib/fio
require strings
require daslib/strings_boost
require daslib/apply
require daslib/archive
require dasllama/dasllama_env
require dasllama/dasllama_plane public   // PlaneF/PlaneI8 — the borrowed weight planes; re-exported for deleters
require dasllama/dasllama_asr_types public   // TranscribeSegment/AsrCaps — the shared ASR floor
require dasllama/dasllama_math
require dasllama/dasllama_gguf
require dasllama/dasllama_audio
require dasllama/dasllama_tower
require dasllama/dasllama_convert   // quantize_q8_0_into — the cblob q8 image
require dasllama/dasllama_common   // apply_box_profile_runtime for the qwen3a-image identity
require dasllama/dasllama_blocks   // embed_text_rows/eval_embd_ — the ASR turn drives the qwen3 decoder
require dasllama/dasllama_image
require dasllama/dasllama_tower_image
require dasllama/dasllama_tower_flavor   // [tower_flavor]: the family's GPU flavor seat

// Qwen3-ASR audio encoder (mtmd projector type `qwen3a`): 128-mel input processed in
// 100-frame chunks — 3 stride-2 conv2d blocks per chunk (100×128×1 -> 13×16×480), features
// flattened to 7680 and projected to d_model, per-chunk positional rows 0..12, then a
// standard pre-LN transformer over an 800-frame window's positions (13 tokens per chunk)
// and a GELU MLP projector into the decoder's embedding space. The transformer reuses
// dasllama_audio's block loop (qwen3a adds a k bias, which the shared layout carries).

let QWEN3A_CHUNK = 100l         // mel frames per conv sub-chunk (n_window * 2)
let QWEN3A_WINDOW = 800l        // mel frames per encoder forward (n_window_infer)
let QWEN3A_TOK_PER_CHUNK = 13l  // conv output frames per chunk (100 -> 50 -> 25 -> 13)

//! The qwen3a tower: the shared AudioTower core carries the transformer blocks + post-LN
//! (`encoder_blocks` runs them); the conv2d frontend, per-chunk positions, and the MLP
//! projector live in `cblob`, with the GEMM trio (cout/mm1/mm2) served q8 from `qcblob`.
struct Qwen3aTower {
    core : AudioTower = AudioTower()   // d_model/heads/blocks/post_ln; has_k_bias; n_ctx = window positions
    proj_dim : int64                   // decoder embedding width (mm2 output)
    n_ch : int64                       // conv channel count (480)
    cq8 : bool = false                 // cblob GEMM trio (cout/mm1/mm2) quantized: qcblob/qcscales armed
    cblob : PlaneF = PlaneF()
    qcblob : PlaneI8 = PlaneI8()       // dense trio Q8_0 planes (cblob keeps just the non-GEMM rest)
    qcscales : PlaneF = PlaneF()       // per-32-block scales, indexed at woff/32
    cf16 : bool = false                //! a GPU home's f16 lane: the trio f16 halfwords dense in `wcblob` at the q8 lane's offsets
    wcblob : PlaneU16 = PlaneU16()
    c1_w_off : int64                   // conv2d weights, file order [oc][ic][kh][kw] (= im2col col order)
    c1_b_off : int64
    c2_w_off : int64
    c2_b_off : int64
    c3_w_off : int64
    c3_b_off : int64
    cout_w_off : int64                 // [d_model][16·n_ch]
    cout_b_off : int64
    pos_off : int64                    // 13 rows × d_model (positions reset per chunk)
    mm1_w_off : int64
    mm1_b_off : int64
    mm2_w_off : int64
    mm2_b_off : int64
    image_map : void?                  // non-null when the planes borrow a mapped .dlim (dasllama_image)
    image_bytes : uint64
}

// the tower owns exactly one thing — its image backing. Every plane borrows.
def finalize(var t : Qwen3aTower) {
    if (t.image_map != null) {
        image_backing_release(t.image_map, t.image_bytes)
        t.image_map = null
        t.image_bytes = 0ul
    }
}

// the tripwire: serialize_image_meta(Qwen3aTower) covers 18 fields (core reuses AudioTower's
// list); image_map + image_bytes are deliberate skips.
let private QWEN3A_TOWER_META_FIELDS = 18 + 2

// every meta-carried Qwen3aTower field, explicitly, both directions (see dasllama_image)
def private serialize_image_meta(var arch : Archive; var t : Qwen3aTower) {
    verify(count_meta_fields(t) == QWEN3A_TOWER_META_FIELDS)   // grew Qwen3aTower? extend this list
    serialize_image_meta(arch, t.core)
    arch |> serialize_raw(t.proj_dim)
    arch |> serialize_raw(t.n_ch)
    arch |> serialize_raw(t.cq8)
    arch |> serialize_raw(t.cf16)
    arch |> serialize_raw(t.c1_w_off)
    arch |> serialize_raw(t.c1_b_off)
    arch |> serialize_raw(t.c2_w_off)
    arch |> serialize_raw(t.c2_b_off)
    arch |> serialize_raw(t.c3_w_off)
    arch |> serialize_raw(t.c3_b_off)
    arch |> serialize_raw(t.cout_w_off)
    arch |> serialize_raw(t.cout_b_off)
    arch |> serialize_raw(t.pos_off)
    arch |> serialize_raw(t.mm1_w_off)
    arch |> serialize_raw(t.mm1_b_off)
    arch |> serialize_raw(t.mm2_w_off)
    arch |> serialize_raw(t.mm2_b_off)
}

[unused_argument(t)]
def private image_post_load(var t : Qwen3aTower) {}   // no derived state — offsets ARE the meta

//! The mint-side carrier: ``e`` holds every scalar the meta blob carries; ``core`` is the nested
//! tower's byte group (sections `core.fblob`). Public for the off-rail suites.
struct Qwen3aStaging {
    e : Qwen3aTower = Qwen3aTower()
    cblob : array<float>
    qcblob : array<int8>
    qcscales : array<float>
    @exact_size qcscales16 : array<uint16>   //!< a GPU flavor's trio q8 scales in their source form (`TowerSrc`), never in an image
    @exact_size wcblob : array<uint16>
    core : AudioTowerPlanes = AudioTowerPlanes()
    @exact_size devrows : array<float>   //!< a Metal staging's three convs, each weights then bias (`tower_rows_piece_only`), a discrete staging's three convs' weights (`tower_rows_discrete`): the front piece's source, never in an image
}

def private serialize_image_meta(var arch : Archive; var st : Qwen3aStaging) {
    serialize_image_meta(arch, st.e)
}

def finalize(var st : Qwen3aStaging) {
    delete_staging(st)
}

[unused_argument(st)]
def private image_post_load(var st : Qwen3aStaging) {}

[init]
def private register_qwen3a_image_tags {
    register_image_family_tag("qwen3a-f32", config_free = true)
    register_image_family_tag("qwen3a-q8")
    register_image_family_tag("qwen3a-f16", config_free = true)
    register_tower_dev_tags("qwen3a-q8")
    register_tower_dev_tags("qwen3a-f32")
    register_tower_dev_tags("qwen3a-f16")
}

//! a qwen3a tower's lane tag: q8, a GPU home's f16, else the exact f32 planes
def private qwen3a_lane_tag(q8, f16 : bool) : string => tower_lane_tag("qwen3a", q8, f16)

//! a staged tower's own lane tag
def private qwen3a_tag(t : Qwen3aTower) : string => qwen3a_lane_tag(t.core.q8, t.core.gemm_f16)

//! A GPU driver's qwen3a flavor (`#tower-dev-block`): the backend whose image it mints, whether its chains serve a load's lane, and
//! the bake that writes the driver's device block off the image's planes and the GEMMs' source form (`TowerSrc`: the core's in
//! `q` / `s16`, the trio's in `xq` / `xs16`) - the core's pieces and the front's and projector's in the core's one block
[tower_flavor(family = "qwen3a", model = "Qwen3aTower")]
struct Qwen3aFlavor {}

let private QWEN3A_DEV_CONSUMED <- ["core.qblob", "core.qscales16", "qcblob", "qcscales16"]   //! the planes a qwen3a bake converts

//! the GPU projector hook: the MLP projector over the normed rows in `s.xb` into `s.out` - a GPU-flavored tower's, whose planes
//! the CPU never reads
typedef Qwen3aProjGpuFn = function<(t : Qwen3aTower; var s : EncoderState; npos : int64) : bool>
var private g_q3a_proj_gpu : Qwen3aProjGpuFn
var private g_q3a_proj_gpu_set = false

[arch(at="../ARCHITECTURE_MEDIA.md#tower-gpu-hook")]
def register_qwen3a_proj_gpu(fn : Qwen3aProjGpuFn) {
    g_q3a_proj_gpu = fn
    g_q3a_proj_gpu_set = true
}

var private g_q3a_pin = GemmLane.unset

[arch(at="../ARCHITECTURE_MEDIA.md#tower-weight-lane")]
def private q3a_serve_q8() : bool => audio_lane_serves_q8(g_q3a_pin, true)

//! Pin the qwen3a tower's weight format for subsequent loads: q8 (the default on every home) vs
//! the exact lane (the halfword lane on a GPU home, the f32 planes on the CPU; also the fp32 reference-route parity legs).
//! ``reset_qwen3a_q8`` returns to the policy default.
def set_qwen3a_q8(on : bool) {
    g_q3a_pin = lane_pin(on)
}

def reset_qwen3a_q8() {
    g_q3a_pin = GemmLane.unset
}

//! Would the next load serve the tower q8 — the pin when set, the policy otherwise.
def qwen3a_serves_q8() : bool => q3a_serve_q8()

//! Load a Qwen3-ASR mmproj GGUF (projector type `qwen3a`, bf16/f16/f32 tensors). Like
//! ``load_model``, caches a box/knob-specific PREPARED IMAGE for fast reload;
//! ``DASLLAMA_IMAGE=0`` disables it, a ``.dlim`` path loads one directly.
def load_qwen3a_tower(path : string) : Qwen3aTower {
    let q8 = q3a_serve_q8()
    let dev = path |> ends_with(".dlim") ? tower_dlim_dev(g_qwen3a_flavor) : tower_dev_flavor_announced(g_qwen3a_flavor, q8, path, "qwen3a")
    let f16 = tower_load_f16(path, q8, dev)
    let tag = qwen3a_lane_tag(q8, f16)
    announce_lane("qwen3a tower", q8, f16, "set_qwen3a_q8", g_q3a_pin != GemmLane.unset, false)
    if (dev != TowerDev.none) {
        return <- load_staged_image_src(path, tag, "qwen3a-tower", "source mmproj gguf", type<Qwen3aTower>, dev, g_qwen3a_flavor.bake,
                                        QWEN3A_DEV_CONSUMED) {
            return <- stage_qwen3a_tower(path, q8, f16)
        }
    }
    return <- load_staged_image(path, tag, "qwen3a-tower", "source mmproj gguf", type<Qwen3aTower>) {
        return <- stage_qwen3a_tower(path, q8, f16)
    }
}

//! Mint a served tower from a staged read WITHOUT touching disk — the off-rail control for suites
//! (no `.dlim` written, no sibling-lane GC); the tag is the staging's own lane.
//! `dev` names the GPU flavor (the staging read under `with_tower_dev_staging(dev)`), `none` the CPU image (`tower_mint_flavor`).
def mint_qwen3a_tower(var st : Qwen3aStaging; var out : Qwen3aTower; dev : TowerDev = TowerDev.none) {
    if (dev == TowerDev.none && st.e.c1_w_off < 0l) {
        panic("dasLLAMA qwen3a: the staging was read for a GPU home - its front convs ride the device piece alone, and the CPU image cannot be minted from it")
    }
    tower_mint_flavor_src(st, out, qwen3a_tag(st.e), "qwen3a-tower", dev, g_qwen3a_flavor, QWEN3A_DEV_CONSUMED)
}

//! The mmproj-gguf reader proper on the policy's lane under the running staging's flavor (`tower_staging_f16`).
def stage_qwen3a_tower(path : string) : Qwen3aStaging {
    let q8 = q3a_serve_q8()
    return <- stage_qwen3a_tower(path, q8, tower_staging_f16(q8))
}

//! The mmproj-gguf reader proper: scalars land in the served tower, plane bytes in the staging
//! arrays beside it - the GEMMs as Q8_0 under `q8`, as halfwords under `f16` (the load's lane). Nothing here is servable — the
//! image build is what produces a live tower.
def stage_qwen3a_tower(path : string; q8, f16 : bool) : Qwen3aStaging {
    var st = Qwen3aStaging()
    let f = fopen(path, "rb")
    if (f == null) {
        panic("dasLLAMA: cannot open mmproj gguf '{path}'")
    }
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        // qwen3a mmprojs spell the key clip.audio.projector_type (not clip.projector_type)
        let proj = (gguf_has(m, "clip.audio.projector_type") ? gguf_str(m, bytes, "clip.audio.projector_type")
            : gguf_str(m, bytes, "clip.projector_type"))
        if (proj != "qwen3a") {
            panic("dasLLAMA: qwen3a tower loader got projector type '{proj}'")
        }
        var c = AudioTower()
        c.n_mel = gguf_int(m, bytes, "clip.audio.num_mel_bins")
        c.d_model = gguf_int(m, bytes, "clip.audio.embedding_length")
        c.n_head = gguf_int(m, bytes, "clip.audio.attention.head_count")
        c.n_layer = gguf_int(m, bytes, "clip.audio.block_count")
        c.n_ff = gguf_int(m, bytes, "clip.audio.feed_forward_length")
        if (gguf_has(m, "clip.audio.attention.layer_norm_epsilon")) {
            c.eps = gguf_f32(m, bytes, "clip.audio.attention.layer_norm_epsilon")
        }
        c.has_k_bias = true
        c.n_ctx = (QWEN3A_WINDOW / QWEN3A_CHUNK) * QWEN3A_TOK_PER_CHUNK   // 104 positions per forward
        c.proj_dim = 0l   // the projector lives in cblob, not the core
        let d = c.d_model
        let ff = c.n_ff

        // core blob: the shared per-layer region + post-LN (no convs/pos/projector — offsets 0)
        var o = 0l
        c.layers_off = o
        c.layer_stride = enc_layer_stride(d, ff)
        o += c.n_layer * c.layer_stride
        c.lnp_w_off = o; o += d
        c.lnp_b_off = o; o += d
        st.core.fblob |> reserve_resize(o)
        for (l in range64(c.n_layer)) {
            let lo = enc_layer_offsets(c, l)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.ln1.weight", st.core.fblob, lo.ln1_w, d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.ln1.bias", st.core.fblob, lo.ln1_b, d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.attn_q.weight", st.core.fblob, lo.q_w, d * d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.attn_q.bias", st.core.fblob, lo.q_b, d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.attn_k.weight", st.core.fblob, lo.k_w, d * d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.attn_k.bias", st.core.fblob, lo.k_b, d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.attn_v.weight", st.core.fblob, lo.v_w, d * d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.attn_v.bias", st.core.fblob, lo.v_b, d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.attn_out.weight", st.core.fblob, lo.o_w, d * d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.attn_out.bias", st.core.fblob, lo.o_b, d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.ln2.weight", st.core.fblob, lo.ln2_w, d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.ln2.bias", st.core.fblob, lo.ln2_b, d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.ffn_up.weight", st.core.fblob, lo.fc1_w, ff * d)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.ffn_up.bias", st.core.fblob, lo.fc1_b, ff)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.ffn_down.weight", st.core.fblob, lo.fc2_w, d * ff)
            gguf_read_tensor_f32(m, bytes, "a.blk.{l}.ffn_down.bias", st.core.fblob, lo.fc2_b, d)
        }
        gguf_read_tensor_f32(m, bytes, "a.post_ln.weight", st.core.fblob, c.lnp_w_off, d)
        gguf_read_tensor_f32(m, bytes, "a.post_ln.bias", st.core.fblob, c.lnp_b_off, d)
        st.e.core <- c
        if (q8) {
            var inscope stored <- tower_gguf_stored_q8(m, st.e.core)
            with_tq_stored_q8(bytes, stored) {
                tower_quantize(st.e.core, st.core, st.devrows)   // arm the shared core's q8 rail (encoder_blocks reads core.q8)
            }
        } elif (f16) {
            tower_halve(st.e.core, st.core, st.devrows)
        }

        // conv frontend + projector blob
        let i3 = gguf_find_tensor(m, "a.conv2d.1.weight")
        if (i3 < 0) {
            panic("dasLLAMA: a.conv2d.1.weight missing from qwen3a mmproj")
        }
        let nch = m.tensors[i3].n_elem / 9l          // [3,3,1,nch]
        st.e.n_ch = nch
        let feat = 16l * nch                          // conv3 output H=16 × channels
        let i2 = gguf_find_tensor(m, "mm.a.mlp.2.weight")
        if (i2 < 0) {
            panic("dasLLAMA: mm.a.mlp.2.weight missing from qwen3a mmproj")
        }
        st.e.proj_dim = m.tensors[i2].n_elem / d
        var co = q3a_conv_layout(st.e, nch)
        st.e.cout_w_off = co; co += d * feat
        st.e.cout_b_off = co; co += d
        st.e.pos_off = co; co += QWEN3A_TOK_PER_CHUNK * d
        st.e.mm1_w_off = co; co += d * d
        st.e.mm1_b_off = co; co += d
        st.e.mm2_w_off = co; co += st.e.proj_dim * d
        st.e.mm2_b_off = co; co += st.e.proj_dim
        st.cblob |> reserve_resize(co)
        q3a_read_front_convs(m, bytes, st, nch)
        gguf_read_tensor_f32(m, bytes, "a.conv_out.weight", st.cblob, st.e.cout_w_off, d * feat)
        if (gguf_find_tensor(m, "a.conv_out.bias") >= 0) {   // absent in the shipped mmprojs — region stays zero
            gguf_read_tensor_f32(m, bytes, "a.conv_out.bias", st.cblob, st.e.cout_b_off, d)
        }
        // positions reset per chunk — only rows 0..12 of the stored table are ever used
        gguf_read_tensor_f32(m, bytes, "a.position_embd.weight", st.cblob, st.e.pos_off, QWEN3A_TOK_PER_CHUNK * d)
        gguf_read_tensor_f32(m, bytes, "mm.a.mlp.1.weight", st.cblob, st.e.mm1_w_off, d * d)
        gguf_read_tensor_f32(m, bytes, "mm.a.mlp.1.bias", st.cblob, st.e.mm1_b_off, d)
        gguf_read_tensor_f32(m, bytes, "mm.a.mlp.2.weight", st.cblob, st.e.mm2_w_off, st.e.proj_dim * d)
        gguf_read_tensor_f32(m, bytes, "mm.a.mlp.2.bias", st.cblob, st.e.mm2_b_off, st.e.proj_dim)
        if (q8 || f16) {
            q3a_cblob_compact(st.e, st.cblob, st.qcblob, st.qcscales, st.wcblob, f16)
            tower_stage_scales_src(st.qcscales, st.qcscales16)
        }
    }
    fclose(f)
    return <- st
}

//! the three convs' elements, each weights then bias: the cblob's head on a CPU image, a Metal staging's ``devrows``
def q3a_convs_len(nch : int64) : int64 => nch * 9l + 2l * nch * nch * 9l + 3l * nch

//! the three convs' offsets in `cblob` on the running staging, the length of the span they open the plane with: a Metal
//! staging's convs and biases ride its piece (`tower_rows_piece_only`), a discrete staging's weights its rows (`tower_rows_discrete`)
def private q3a_conv_layout(var e : Qwen3aTower; nch : int64) : int64 {
    let n_c1 = nch * 9l   // cin = 1
    let n_c2 = nch * nch * 9l
    if (tower_rows_piece_only()) {
        e.c1_w_off = -1l
        e.c1_b_off = -1l
        e.c2_w_off = -1l
        e.c2_b_off = -1l
        e.c3_w_off = -1l
        e.c3_b_off = -1l
        return 0l
    }
    if (tower_rows_discrete()) {
        e.c1_w_off = -1l
        e.c2_w_off = -1l
        e.c3_w_off = -1l
        e.c1_b_off = 0l
        e.c2_b_off = nch
        e.c3_b_off = 2l * nch
        return 3l * nch
    }
    e.c1_w_off = 0l
    e.c1_b_off = n_c1
    e.c2_w_off = n_c1 + nch
    e.c2_b_off = n_c1 + nch + n_c2
    e.c3_w_off = n_c1 + 2l * nch + n_c2
    e.c3_b_off = n_c1 + 2l * nch + 2l * n_c2
    return q3a_convs_len(nch)
}

//! the three convs off the file into the running staging's places (`q3a_conv_layout`)
def private q3a_read_front_convs(m : GGUFMeta; bytes : array<uint8> | #; var st : Qwen3aStaging; nch : int64) {
    if (tower_rows_piece_only()) {
        st.devrows |> reserve_resize(q3a_convs_len(nch))
        q3a_read_convs(m, bytes, st.devrows, nch)
    } elif (tower_rows_discrete()) {
        st.devrows |> reserve_resize(q3a_conv_weights_len(nch))
        q3a_read_conv_parts(m, bytes, st.devrows, st.cblob, nch)
    } else {
        q3a_read_convs(m, bytes, st.cblob, nch)
    }
}

//! the three convs' weights alone, c1 then c2 then c3: a discrete staging's rows (`tower_rows_discrete`)
def q3a_conv_weights_len(nch : int64) : int64 => nch * 9l + 2l * nch * nch * 9l

//! the three convs off the file split: their weights into `w` from element 0 (`q3a_conv_weights_len`), their biases into `b` from
//! element 0, c1 then c2 then c3 each
def private q3a_read_conv_parts(m : GGUFMeta; bytes : array<uint8> | #; var w, b : array<float>; nch : int64) {
    var at = 0l
    for (i in range64(1l, 4l)) {
        let nw = i == 1l ? nch * 9l : nch * nch * 9l
        gguf_read_tensor_f32(m, bytes, "a.conv2d.{i}.weight", w, at, nw)
        gguf_read_tensor_f32(m, bytes, "a.conv2d.{i}.bias", b, (i - 1l) * nch, nch)
        at += nw
    }
}

//! the three convs read off the file into `dst` from element 0, each weights then bias (`q3a_convs_len`)
def private q3a_read_convs(m : GGUFMeta; bytes : array<uint8> | #; var dst : array<float>; nch : int64) {
    var at = 0l
    for (i in range64(1l, 4l)) {
        let nw = i == 1l ? nch * 9l : nch * nch * 9l
        gguf_read_tensor_f32(m, bytes, "a.conv2d.{i}.weight", dst, at, nw)
        gguf_read_tensor_f32(m, bytes, "a.conv2d.{i}.bias", dst, at + nw, nch)
        at += nw + nch
    }
}

//! qwen3a's own q8 regions: the conv-out GEMM, and with `proj` the projector's two behind it
def tower_q3a_regions(t : Qwen3aTower; proj : bool) : array<Q8Region> {
    let d = t.core.d_model
    var regions <- [Q8Region(woff = t.cout_w_off, n = 16l * t.n_ch, rows = d)]
    if (proj) {
        regions |> push(Q8Region(woff = t.mm1_w_off, n = d, rows = d))
        regions |> push(Q8Region(woff = t.mm2_w_off, n = d, rows = t.proj_dim))
    }
    return <- regions
}

//! the dense trio planes (cout/mm1/mm2) and the compact cblob: fp32 convs, positions, biases; every offset rewritten to its plane (Q8_0, or halfwords in `wblob` under `f16`)
[mint_only(root = true, description = "this mints qwen3a's dense planes and compact blob")]
def private q3a_cblob_compact(var t : Qwen3aTower; var cblob : array<float>; var qblob : array<int8>; var qscales : array<float>;
                              var wblob : array<uint16>; f16 : bool) {
    let d = t.core.d_model
    let feat = 16l * t.n_ch
    if (d % 32l != 0l || feat % 32l != 0l || t.proj_dim % 32l != 0l) {
        panic("qwen3a cblob q8: d {d} / feat {feat} / proj {t.proj_dim} are not 32-multiples - the compact trio cannot serve this tower")
    }
    let qtotal = d * feat + d * d + t.proj_dim * d
    if (f16) {
        wblob |> reserve_resize(qtotal)
    } else {
        qblob |> reserve_resize(qtotal)
        qscales |> reserve_resize(qtotal / kq_elems(KqFmt.q8))
    }
    var nf : array<float>
    nf |> reserve_resize(long_length(cblob) - qtotal)
    var og = 0l
    var of = 0l
    let nch = t.n_ch
    if (t.c1_w_off >= 0l) {   // a Metal staging's convs ride its piece alone (`tower_rows_piece_only`)
        t.c1_w_off = tq_keep(nf, cblob, of, t.c1_w_off, nch * 9l)
        t.c1_b_off = tq_keep(nf, cblob, of, t.c1_b_off, nch)
        t.c2_w_off = tq_keep(nf, cblob, of, t.c2_w_off, nch * nch * 9l)
        t.c2_b_off = tq_keep(nf, cblob, of, t.c2_b_off, nch)
        t.c3_w_off = tq_keep(nf, cblob, of, t.c3_w_off, nch * nch * 9l)
        t.c3_b_off = tq_keep(nf, cblob, of, t.c3_b_off, nch)
    } elif (t.c1_b_off >= 0l) {   // a discrete staging's weights ride its rows, the biases stay (`tower_rows_discrete`)
        t.c1_b_off = tq_keep(nf, cblob, of, t.c1_b_off, nch)
        t.c2_b_off = tq_keep(nf, cblob, of, t.c2_b_off, nch)
        t.c3_b_off = tq_keep(nf, cblob, of, t.c3_b_off, nch)
    }
    t.cout_w_off = tq_gemm(f16, qblob, qscales, wblob, cblob, og, t.cout_w_off, d * feat)
    t.cout_b_off = tq_keep(nf, cblob, of, t.cout_b_off, d)
    t.pos_off = tq_keep(nf, cblob, of, t.pos_off, QWEN3A_TOK_PER_CHUNK * d)
    t.mm1_w_off = tq_gemm(f16, qblob, qscales, wblob, cblob, og, t.mm1_w_off, d * d)
    t.mm1_b_off = tq_keep(nf, cblob, of, t.mm1_b_off, d)
    t.mm2_w_off = tq_gemm(f16, qblob, qscales, wblob, cblob, og, t.mm2_w_off, t.proj_dim * d)
    t.mm2_b_off = tq_keep(nf, cblob, of, t.mm2_b_off, t.proj_dim)
    verify(og == qtotal)
    delete cblob
    cblob <- nf
    t.cq8 = !f16
    t.cf16 = f16
    if (f16 || !tower_repack_backend()) {
        return   // row-major backend reads the dense Q8_0 planes as-is
    }
    tw_repack(qblob, qscales, t.cout_w_off, feat, d)
    tw_repack(qblob, qscales, t.mm1_w_off, d, d)
    tw_repack(qblob, qscales, t.mm2_w_off, d, t.proj_dim)
}

//! Qwen3-ASR's log-mel (WhisperFeatureExtractor, center=True, truncation=False): 200-sample
//! reflection pad both ends, NO 30s zero tail, clamp max stays in double (unlike the mtmd flavor,
//! no float round-trip); n_len = min((n_padded−400)/160+1, n_in/160+1), mel-major.
def log_mel_qwen3a(samples : array<float> | #; n_mel : int64) : WhisperMel {
    let n_in = long_length(samples)
    let head = AUDIO_N_FFT / 2l                        // 200 reflection each side
    let n_padded = n_in + 2l * head
    var inscope padded : array<float>
    padded |> reserve_resize(int(n_padded))
    for (i in range(int(n_in))) {
        padded[int(head) + i] = samples[i]
    }
    for (i in range64(head)) {                         // reflect start: samples[200..1]
        let src = head - i
        padded[i] = src < n_in ? samples[src] : 0.0
    }
    for (i in range64(head)) {                         // reflect end: samples[n-2..n-201]
        let src = n_in - 2l - i
        padded[n_in + head + i] = src >= 0l ? samples[src] : 0.0
    }

    let n_fft = AUDIO_N_FFT
    let n_bins = n_fft / 2l + 1l
    var m = WhisperMel(n_mel = n_mel)
    let n_full = (n_padded - n_fft) / AUDIO_HOP + 1l
    m.n_len = min(n_full, n_in / AUDIO_HOP + 1l)       // the preprocessor's effective count
    m.n_len_org = m.n_len
    m.data |> reserve_resize(int(n_mel * m.n_len))

    var inscope hann <- build_hann_window(n_fft)
    var inscope twiddles <- build_dft_twiddles(n_fft)
    var inscope filters <- build_mel_filterbank(n_mel, n_fft, AUDIO_SAMPLE_RATE)

    var inscope xw : array<float>
    xw |> reserve_resize(int(m.n_len * n_fft))
    for (i in range64(m.n_len)) {
        let off = i * AUDIO_HOP
        let valid = min(n_fft, n_padded - off)
        for (j in range64(valid)) {
            xw[i * n_fft + j] = hann[j] * padded[off + j]
        }
    }
    let mel_on_gpu = whisper_mel_gpu(xw, m.n_len, n_fft, n_bins, n_mel, twiddles, filters, m)
    if (!mel_on_gpu) {
        var inscope reim : array<float>
        mel_spectrum_rows(xw, unsafe(addr<float const?>(twiddles[0])), unsafe(addr<float const?>(filters[0])),
                          m.n_len, n_fft, n_bins, n_mel, MelForm(sum = MelSum.double_quads, mel_major = true), reim, m.data)
    }

    // global max−8 clamp + (x+4)/4, all in double (qwen3a's preprocessor shape)
    var mmax = -1e20lf
    for (v in m.data) {
        mmax = max(mmax, double(v))
    }
    mmax -= 8.0lf
    for (v in m.data) {
        v = float((max(double(v), mmax) + 4.0lf) / 4.0lf)
    }
    return <- m
}

//! Slice one encoder window off the full mel: frames [off, off+win_eff), zero-padded up to a
//! chunk multiple - pad values are raw 0.0, NOT the clamp floor. Returns a mel-major MelChunk
//! of n_len = ceil(win_eff/100)·100.
def qwen3a_mel_window(m : WhisperMel; off : int64) : MelChunk {
    let win_eff = min(QWEN3A_WINDOW, m.n_len - off)
    let n_chunks = (win_eff + QWEN3A_CHUNK - 1l) / QWEN3A_CHUNK
    var c = MelChunk(n_mel = m.n_mel, n_len = n_chunks * QWEN3A_CHUNK)
    c.data |> resize(m.n_mel * c.n_len)
    for (j in range64(m.n_mel)) {
        for (i in range64(win_eff)) {
            c.data[j * c.n_len + i] = m.data[j * m.n_len + off + i]
        }
    }
    return <- c
}

// conv2d k3 s2 p1 over one [W × H × C] block via im2col + gemm. Input rows [ih][iw][c]
// (c fastest); output rows [oh][ow][c_out]. Weight flat [oc][ic][kh][kw] — the im2col column
// order (ic, kh, kw) matches the file layout, no permute.
def private conv2d_s2(@scratch var out : array<float>; @scratch var col : array<float>;
                      x : array<float>; blob : PlaneF; w_off, b_off : int64;
                      iw, ih, cin, cout : int64) {
    let ow = conv_s2_out(iw)
    let oh = conv_s2_out(ih)
    let kdim = cin * 9l
    let rows = oh * ow
    var tc = ref_time_ticks()
    col |> resize(rows * kdim)
    unsafe {
        im2col_k3s2p1(addr(col[0]), addr<float const?>(x[0]), iw, ih, cin)
    }
    asr_prof_add("q3a.conv.im2col", tc)
    tc = ref_time_ticks()
    out |> resize(rows * cout)
    mm_blob_b(out, blob, w_off, col, kdim, cout, rows)
    add_bias_rows(out, blob, b_off, cout, rows)
    gelu_erf_batch(out, cout, rows)   // the row-threaded twin of gelu_erf: the same erf per element
    asr_prof_add("q3a.conv.mm", tc)
}

//! the GPU front hook: the whole window's convs + shuffle + conv_out + bias/pos into s.x
//! (the q8 cblob lane declines)
typedef Qwen3aFrontGpuFn = function<(t : Qwen3aTower; win : MelChunk; n_chunks : int64; var s : EncoderState) : bool>
var private g_q3a_front_gpu : Qwen3aFrontGpuFn
var private g_q3a_front_gpu_set = false

[arch(at="../ARCHITECTURE_MEDIA.md#tower-gpu-hook")]
def register_qwen3a_front_gpu(fn : Qwen3aFrontGpuFn) {
    g_q3a_front_gpu = fn
    g_q3a_front_gpu_set = true
}

//! Scratch for the qwen3a conv frontend (sized on first use, reused across windows/calls).
struct Qwen3aConvState {
    @scratch xin : array<float>    // chunk input [100·128] as [ih][iw][1]
    @scratch @exact_size col : array<float>
    @scratch @exact_size y1 : array<float>
    @scratch @exact_size y2 : array<float>
    @scratch @exact_size y3 : array<float>
    @scratch feat : array<float>   // [13 × 16·n_ch]
    @scratch crow : array<float>   // conv_out rows for one chunk [13 × d_model]
    // requant image for the cblob trio's activations (sized per encode — never the core's
    // s.xqi, which the encoder pre-sizes and writes through raw pointers)
    @scratch xq : array<int8>
    @scratch xs : array<float>
}

// q8 route for a cblob GEMM (requant-and-multiply against the trio planes; xq/xs pre-sized by
// the encode): falls back to the fp32 cblob when the region wasn't quantizable (same n%32
// condition as the repack)
def private q3a_mm_rq(t : Qwen3aTower; var y : array<float>; woff : int64; x : array<float>;
                      var xq : array<int8>; var xs : array<float>; n, d, npos : int64) {
    if (t.cq8 && n % 32l == 0l) {
        asr_requant_rows_q8(x, n, npos, xq, xs)
        matmul_q8q8_batch(y, t.qcblob, t.qcscales, woff, xq, xs, n, d, npos)
    } else {
        mm_blob_b(y, t.cblob, woff, x, n, d, npos)
    }
}

//! Encode one padded mel window (`qwen3a_mel_window` output) to soft tokens in ``s.out``:
//! ``(n_len/100)·13`` rows × ``proj_dim``. Runs the conv2d frontend per 100-frame chunk,
//! the shared transformer blocks over the window's positions, post-LN, and the MLP projector.
[hot_path]
def qwen3a_encode(t : Qwen3aTower; var s : EncoderState; var cs : Qwen3aConvState; win : MelChunk) {
    let d = t.core.d_model
    let nm = t.core.n_mel
    let nch = t.n_ch
    let n_chunks = win.n_len / QWEN3A_CHUNK
    let npos = n_chunks * QWEN3A_TOK_PER_CHUNK
    dispatch_phase_encode(npos)
    if (npos > t.core.n_ctx) {
        panic("qwen3a_encode: window has {npos} positions, tower sized for {t.core.n_ctx}")
    }
    if (t.cq8 && t.core.dev_backend == TowerDev.none) {   // the CPU chain's requant image for the cblob trio (cout: 13×feat rows; mm1/mm2: npos×d)
        let need = max(QWEN3A_TOK_PER_CHUNK * 16l * nch, npos * d)
        cs.xq |> grow_resize(need)
        cs.xs |> grow_resize(need / 32l)
    }

    // conv frontend -> rows of s.x; the GPU hook serves the whole window's front in one pass
    var tstage = ref_time_ticks()
    let front_on_gpu = g_q3a_front_gpu_set && invoke(g_q3a_front_gpu, t, win, n_chunks, s)
    if (!front_on_gpu) {
        tower_cpu_refuse(t.core, "dasLLAMA qwen3a", "conv front")
        cs.xin |> resize(QWEN3A_CHUNK * nm)
        for (ci in range64(n_chunks)) {
            // chunk input as W=100 (frames), H=128 (mel), C=1: x[ih][iw] = mel[ih][ci·100 + iw]
            for (ih in range64(nm)) {
                for (iw in range64(QWEN3A_CHUNK)) {
                    cs.xin[ih * QWEN3A_CHUNK + iw] = win.data[ih * win.n_len + ci * QWEN3A_CHUNK + iw]
                }
            }
            conv2d_s2(cs.y1, cs.col, cs.xin, t.cblob, t.c1_w_off, t.c1_b_off, QWEN3A_CHUNK, nm, 1l, nch)   // 50×64
            conv2d_s2(cs.y2, cs.col, cs.y1, t.cblob, t.c2_w_off, t.c2_b_off, 50l, 64l, nch, nch)           // 25×32
            conv2d_s2(cs.y3, cs.col, cs.y2, t.cblob, t.c3_w_off, t.c3_b_off, 25l, 32l, nch, nch)           // 13×16
            // features per output frame ow: v[h + 16·c] = y3[oh=h][ow][c]
            let feat = 16l * nch
            cs.feat |> resize(QWEN3A_TOK_PER_CHUNK * feat)
            for (ow in range64(QWEN3A_TOK_PER_CHUNK)) {
                for (h in range64(16l)) {
                    for (ch in range64(nch)) {
                        cs.feat[ow * feat + h + 16l * ch] = cs.y3[(h * QWEN3A_TOK_PER_CHUNK + ow) * nch + ch]
                    }
                }
            }
            // conv_out rows for this chunk, + per-chunk positions 0..12, into the residual stream
            cs.crow |> resize(QWEN3A_TOK_PER_CHUNK * d)
            q3a_mm_rq(t, cs.crow, t.cout_w_off, cs.feat, cs.xq, cs.xs, feat, d, QWEN3A_TOK_PER_CHUNK)
            add_bias_rows(cs.crow, t.cblob, t.cout_b_off, d, QWEN3A_TOK_PER_CHUNK)
            let xbase = ci * QWEN3A_TOK_PER_CHUNK * d
            for (i in range64(QWEN3A_TOK_PER_CHUNK * d)) {
                s.x[xbase + i] = cs.crow[i] + t.cblob[t.pos_off + i]
            }
        }
    }
    asr_prof_add("q3a.conv", tstage)
    tstage = ref_time_ticks()

    if (t.core.dev_backend != TowerDev.none) {
        if (!encoder_blocks_ln_post_gpu(t.core, s, npos) || !g_q3a_proj_gpu_set || !invoke(g_q3a_proj_gpu, t, s, npos)) {
            tower_cpu_refuse(t.core, "dasLLAMA qwen3a", "blocks or projector")
        }
        asr_prof_add("q3a.blocks", tstage)
        return
    }
    // transformer blocks + post-LN over the window's positions
    encoder_blocks(t.core, s, npos)
    layernorm_batch(s.xb, s.x, t.core.fblob, t.core.lnp_w_off, t.core.lnp_b_off, d, npos, t.core.eps)
    asr_prof_add("q3a.blocks", tstage)
    tstage = ref_time_ticks()

    // MLP projector: mm1 + bias -> gelu_erf -> mm2 + bias
    s.ph |> resize(npos * d)
    q3a_mm_rq(t, s.ph, t.mm1_w_off, s.xb, cs.xq, cs.xs, d, d, npos)
    add_bias_rows(s.ph, t.cblob, t.mm1_b_off, d, npos)
    gelu_erf(s.ph, npos * d)
    s.out |> grow_resize(npos * t.proj_dim)
    q3a_mm_rq(t, s.out, t.mm2_w_off, s.ph, cs.xq, cs.xs, d, t.proj_dim, npos)
    add_bias_rows(s.out, t.cblob, t.mm2_b_off, t.proj_dim, npos)
    asr_prof_add("q3a.proj", tstage)
}

//! Soft tokens for the whole clip: run every 800-frame window and append rows (proj_dim
//! wide) to ``rows``. Returns the total token count.
def qwen3a_encode_all(t : Qwen3aTower; var s : EncoderState; var cs : Qwen3aConvState;
                      mel : WhisperMel; var rows : array<float>) : int64 {
    var total = 0l
    var off = 0l
    while (off < mel.n_len) {
        var inscope win <- qwen3a_mel_window(mel, off)
        qwen3a_encode(t, s, cs, win)
        let n = (win.n_len / QWEN3A_CHUNK) * QWEN3A_TOK_PER_CHUNK
        rows |> reserve(long_length(rows) + n * t.proj_dim)
        for (i in range64(n * t.proj_dim)) {
            rows |> push(s.out[i])
        }
        total += n
        off += QWEN3A_WINDOW
    }
    return total
}

//! One qwen3a/qwen3omni transcription stream: the decoder session + the chunked AuT tower scratch.
struct Qwen3aAsrSession {
    qctx : Session = Session()
    qenc : EncoderState = EncoderState()
    qcs : Qwen3aConvState = Qwen3aConvState()
}

//! The tower's precision half of the facade's [[asr_exec_fmt]] stamp (the decoder tag comes
//! from the facade, which owns the shared LLM) - read off the LOADED tower, not the lane
//! policy, which a `reset_qwen3a_q8` after the load moves out from under the stamp.
def qwen3a_exec_fmt(t : Qwen3aTower; dec_fmt : string) : string =>
    "{tower_lane_fmt(t.core.q8, t.core.gemm_f16)}/{dec_fmt}"

//! The family's encode-total ``asr_prof`` bucket (the facade's [[asr_encode_bucket]] arm):
//! the ASR turn and the Omni chat turn time their encodes under different keys.
def qwen3a_encode_bucket(omni : bool) : string => omni ? "q3o.encode" : "q3a.encode"

//! Qwen3-ASR self-detects the language (``languages`` empty) and takes context biasing via the
//! session's ``context``; Qwen3-Omni is a chat model driven as a transcription turn — no prompt.
def qwen3a_asr_caps(omni : bool) : AsrCaps {
    return <- AsrCaps(translate = false, timestamps = AsrTimestamps.none,
                      streaming = false, prompt = !omni, default_lang = "auto")
}

//! The facade's session arm: language validation (Qwen3-ASR only accepts "auto"), a fresh
//! decoder session, and the tower's encoder scratch.
def create_qwen3a_asr_session(dec : Model; t : Qwen3aTower; lang : string; omni : bool;
                              kv : KVDtype = KVDtype.automatic) : Qwen3aAsrSession {
    if (!omni && lang != "auto") {
        panic("dasLLAMA asr: Qwen3-ASR detects the language itself - create the session with lang=\"auto\"")
    }
    return <- Qwen3aAsrSession(qctx <- create_session_(dec, kv, kv), qenc <- make_encoder_state(t.core))
}

// The qwen3a transcription turn: chatml with the audio span in <|audio_start|>/<|audio_end|>,
// the context text after it, greedy decode, and the model's `language {L}<asr_text>{text}`
// response parsed into (detected_lang, text).
def qwen3a_transcribe(dec : Model; t : Qwen3aTower; var s : Qwen3aAsrSession; context : string;
                      samples : array<float> | #; blk : block<(seg : TranscribeSegment)>;
                      var detected_lang : string&) : int {
    let tprof = ref_time_ticks()
    var inscope mel <- log_mel_qwen3a(samples, t.core.n_mel)
    asr_prof_add("q3a.mel", tprof)
    var inscope rows : array<float>
    let n_audio = qwen3a_encode_all(t, s.qenc, s.qcs, mel, rows)
    asr_prof_add("q3a.encode", tprof)

    let dim = dec.config.dim
    let im_start = special_id(dec, "<|im_start|>")
    let im_end = special_id(dec, "<|im_end|>")
    var inscope head : array<int64>
    head |> push(im_start)
    head |> push_from(encode_(dec, "user\n", false, false))
    head |> push(special_id(dec, "<|audio_start|>"))
    var inscope tail : array<int64>
    tail |> push(special_id(dec, "<|audio_end|>"))
    if (!empty(context)) {
        tail |> push_from(encode_(dec, context, false, false))
    }
    tail |> push(im_end)
    tail |> push_from(encode_(dec, "\n", false, false))
    tail |> push(im_start)
    tail |> push_from(encode_(dec, "assistant\n", false, false))

    let n_head = long_length(head)
    let n_tail = long_length(tail)
    let npos = n_head + n_audio + n_tail
    var inscope embd : array<float>
    media_body_rows_(dec, s.qctx, head, rows, n_audio, dim, tail, embd)

    s.qctx.n_past = 0l   // each transcribe is a fresh sequence; the KV rewinds to position 0
    var tp = ref_time_ticks()
    eval_embd_body_(dec, s.qctx, embd, npos, 0l, 0l, int2(0))
    asr_prof_add("q3a.prefill", tp)

    let eot = special_id(dec, "<|endoftext|>")
    let max_new = dec.config.seq_len - npos - 1l
    var inscope one : array<int64>
    one |> resize(1)
    var inscope toks : array<int>
    var plog_sum = 0.0lf
    var inscope raw : array<string>
    tp = ref_time_ticks()
    for (_i in range64(max_new)) {
        let ti = ref_time_ticks()
        // greedy argmax + its logprob (logit − logsumexp) for the confidence signal
        let best = int(parallel_argmax(s.qctx.logits, long_length(s.qctx.logits)))
        let mx = s.qctx.logits[best]
        plog_sum += double(s.qctx.logits[best]) - (log(hlse(s.qctx.logits, mx)) + double(mx))
        if (int64(best) == im_end || int64(best) == eot) {
            break
        }
        toks |> push(best)
        raw |> push(piece_(dec, int64(best)))
        one[0] = int64(best)
        eval_(dec, s.qctx, one)
        asr_prof_add("q3a.dec.tok", ti)
    }
    asr_prof_add("q3a.decode", tp)

    // parse `language {L}<asr_text>{text}` (the marker may detokenize as text or be muted)
    let full = join(raw, "")
    var text = full
    detected_lang = ""
    let mark = find(full, "<asr_text>")
    if (mark >= 0) {
        let pre = slice(full, 0, mark)
        if (starts_with(pre, "language ")) {
            detected_lang = strip(slice(pre, length("language "), length(pre)))
        }
        text = slice(full, mark + length("<asr_text>"), length(full))
    }
    var inscope seg = TranscribeSegment(t0 = 0l, t1 = long_length(samples) * 100l / AUDIO_SAMPLE_RATE, text = text)
    seg.tokens := toks
    if (!empty(toks)) {
        seg.avg_logprob = float(plog_sum / double(length(toks) + 1))   // + the stop token's plog
    }
    blk |> invoke(seg)
    return 1
}

// Qwen3-Omni-30B transcription: the SHARED qwen3a AuT tower encodes the clip; soft tokens splice
// into a plain Qwen chatml turn, greedy-decoded until <|im_end|> (the stop token IS emitted into
// the ids). Token-for-token vs llama-mtmd-cli --temp 0 --jinja on the same Q8 thinker + bf16 mmproj.
def qwen3omni_transcribe(dec : Model; t : Qwen3aTower; var s : Qwen3aAsrSession;
                         samples : array<float> | #; blk : block<(seg : TranscribeSegment)>) : int {
    let tp = ref_time_ticks()
    var inscope mel <- log_mel_qwen3a(samples, t.core.n_mel)
    var inscope arows : array<float>
    let n_audio = qwen3a_encode_all(t, s.qenc, s.qcs, mel, arows)
    asr_prof_add("q3o.encode", tp)

    let dim = dec.config.dim
    let im_start = special_id(dec, "<|im_start|>")
    let im_end = special_id(dec, "<|im_end|>")   // = the EOG (151645)
    var inscope head : array<int64>
    head |> push(im_start)
    head |> push_from(encode_(dec, "user\n", false, false))
    head |> push(special_id(dec, "<|audio_start|>"))
    var inscope tail : array<int64>
    tail |> push(special_id(dec, "<|audio_end|>"))
    tail |> push_from(encode_(dec, "Transcribe the audio.", false, false))
    tail |> push(im_end)
    tail |> push_from(encode_(dec, "\n", false, false))
    tail |> push(im_start)
    tail |> push_from(encode_(dec, "assistant\n", false, false))

    let n_head = long_length(head)
    let npos = n_head + n_audio + long_length(tail)
    asr_ctx_guard(n_audio, npos, dec.config.seq_len)
    var inscope embd : array<float>
    media_body_rows_(dec, s.qctx, head, arows, n_audio, dim, tail, embd)

    s.qctx.n_past = 0l   // fresh sequence per transcribe
    let td = ref_time_ticks()
    eval_embd_body_(dec, s.qctx, embd, npos, 0l, 0l, int2(0))

    let eot = special_id(dec, "<|endoftext|>")
    let max_new = dec.config.seq_len - npos - 1l
    var inscope one : array<int64>
    one |> resize(1)
    var inscope toks : array<int>
    var inscope raw : array<string>
    toks |> reserve(256)
    raw |> reserve(256)
    for (_i in range64(max_new)) {
        var best = 0
        for (i in range(1, length(s.qctx.logits))) {
            if (s.qctx.logits[i] > s.qctx.logits[best]) {
                best = i
            }
        }
        toks |> push(best)
        if (int64(best) == im_end || int64(best) == eot) {   // EOG: emitted into the ids, then stop
            break
        }
        raw |> push(piece_(dec, int64(best)))
        one[0] = int64(best)
        eval_(dec, s.qctx, one)
    }
    asr_prof_add("q3o.decode", td)

    var inscope seg = TranscribeSegment(t0 = 0l, t1 = long_length(samples) * 100l / AUDIO_SAMPLE_RATE,
        text = strip(join(raw, "")))
    seg.tokens := toks
    blk |> invoke(seg)
    return 1
}
