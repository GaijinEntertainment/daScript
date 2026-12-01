options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gemma3v shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require daslib/fio
require strings
require daslib/apply
require daslib/archive
require dasllama/dasllama_gguf
require dasllama/dasllama_math   // matmul_q8q8_batch + the backend repack — the q8 block-GEMM lane
require dasllama/dasllama_common   // apply_box_profile_runtime for the tower-image identity
require dasllama/dasllama_image   // the dlim rail: mapped planes, no allocation or work at load
require dasllama/dasllama_tower_image
require dasllama/dasllama_tower_flavor   // [tower_flavor]: the family's GPU flavor seat
require dasllama/dasllama_plane public   // PlaneF/PlaneI8 — re-exported so requirers can delete a tower
require dasllama/dasllama_tower   // the shared encoder-tower pieces: layernorm, biases, gelu, attention, pool
require dasllama/dasllama_vision   // encode_image_: letterbox + normalize ahead of the tower
require dasllama/dasllama_env     // g_env_vision: the dump knob the image path reads
require math

//! The gemma3 vision tower (SigLIP-400M; gemma-3-4b is the tested pair): 27-block pre-norm
//! LayerNorm ViT over 14 px patches on a FIXED 896² canvas — x·2−1 → patch conv + bias → learned
//! position add → blocks (biased GEMMs, scaled bidirectional attention, GELU-tanh) → post-LN →
//! 4×4 average pool → weighted RMS → projection. This forward clamps nowhere — the mmproj
//! carries no clamp sidecar scalars (SigLIP has no ClippableLinear). Oracle: llama-mtmd-debug
//! -p encode on the f32-widened mmproj, CPU, -fa off (gemma3-vision-oracle/mint_gemma3.sh).

let private GEMMA3V_MERGE_DEFAULT = 4l

// per-block GEMM order — the block GEMM plane stride follows it
let GEMMA3V_GEMM_Q = 0l
let GEMMA3V_GEMM_K = 1l
let GEMMA3V_GEMM_V = 2l
let GEMMA3V_GEMM_O = 3l
let GEMMA3V_GEMM_UP = 4l
let GEMMA3V_GEMM_DOWN = 5l
let GEMMA3V_GEMMS = 6l

struct Gemma3vTower {
    n_embd : int64       // 1152 — the tower width
    n_layer : int64      // 27
    n_head : int64       // 16 (head width 72)
    n_ff : int64         // 4304 — the FILE's ffn width (tensor sizes and bias reads use it)
    ff_pad : int64       // n_ff rounded up to 64 (4352) — the SERVED ffn width (zero pads, exact)
    proj_dim : int64     // mm.input_projection output width — the soft-token width (decoder width)
    patch : int64        // 14 px
    patch_dim : int64    // patch² × 3 — the im2col row (588)
    merge : int64        // pooling kernel (4): one soft token per merge×merge patches
    image_px : int64     // the FIXED canvas edge (896) — the learned position table covers exactly this grid
    eps : float          // meta layer_norm_epsilon — every norm in the tower
    // q8: the 162 block GEMMs SERVE as Q8_0 planes (read-time transcode) and layer_w indexes
    // qblob/qscales; everything else is f32 in blob — the file's f16 widens exactly at read
    q8 : bool
    blob : PlaneF = PlaneF()
    wblob : PlaneU16 = PlaneU16()   //! a GPU home's exact image of an f16 file: the block GEMMs as the file's halfwords (layer_w indexes it, `blob` holds none); empty otherwise
    qblob : PlaneI8 = PlaneI8()
    qscales : PlaneF = PlaneF()
    patch_w : int64      // [n_embd × patch_dim]
    patch_b : int64      // [n_embd]
    pos_w : int64        // [(image_px/patch)² × n_embd] — the learned table, one row per patch
    post_ln_w : int64; post_ln_b : int64   // [n_embd] each
    soft_norm_w : int64  // [n_embd] — the projector's RMS weight
    proj_w : int64       // [proj_dim × n_embd] (the file stores it transposed; the stage read untransposes)
    layer_f : int64      // per-block f32 region base; stride layer_f_stride: ln1 w/b, ln2 w/b, q/k/v/o bias [d], up bias [ff], down bias [d]
    layer_f_stride : int64
    layer_w : int64      // per-block GEMM region base (qblob when q8, else blob); stride layer_w_stride
    layer_w_stride : int64
    dev_backend : TowerDev    //! the GPU flavor whose device block the image carries (`#tower-dev-block`); `none` on the CPU image
    dev : PlaneU8 = PlaneU8()
    devplan : PlaneI64 = PlaneI64()
    image_map : void?         // non-null when the planes borrow a mapped .dlim (dasllama_image)
    image_bytes : uint64
}

//! Per-encode scratch, caller-owned like the audio EncoderState; the canvas is fixed so every
//! buffer sizes once on the first encode.
struct Gemma3vState {
    @scratch @exact_size x0 : array<float>    // [npos × patch_dim] im2col rows (scaled to [-1, 1])
    @scratch @exact_size x : array<float>     // residual stream [npos × d]
    @scratch @exact_size xb : array<float>    // norm out / GEMM out [npos × d]
    @scratch @exact_size xb2 : array<float>   // attention out [npos × d]
    @scratch @exact_size qq : array<float>
    @scratch @exact_size kk : array<float>
    @scratch @exact_size vv : array<float>
    @scratch @exact_size hp : array<float>    // attention per-head packs
    @scratch @exact_size att : array<float>   // attention score blocks
    @scratch @exact_size h : array<float>     // ffn hidden [npos × ff]
    @scratch @exact_size pooled : array<float>  // [nout × d]
    @scratch @exact_size tail : array<float>     // [nout × proj_dim] soft tokens a device chain landed behind its blocks
    tail_ready : bool                //! `tail` holds this encode's soft tokens: the CPU tail stands down
    @scratch @exact_size xqi : array<int8>    // q8 lane: the requantized GEMM input, grown per site
    @scratch @exact_size xsi : array<float>   // its per-32-block scales
}

// the tower owns exactly one thing — its image backing. Every plane borrows.
def finalize(var t : Gemma3vTower) {
    if (t.image_map != null) {
        image_backing_release(t.image_map, t.image_bytes)
        t.image_map = null
        t.image_bytes = 0ul
    }
}

def finalize(var s : Gemma3vState) {
    delete s.x0
    delete s.x
    delete s.xb
    delete s.xb2
    delete s.qq
    delete s.kk
    delete s.vv
    delete s.hp
    delete s.att
    delete s.h
    delete s.pooled
    delete s.xqi
    delete s.xsi
}

// the tripwire: serialize_image_meta(Gemma3vTower) covers 24 fields; image_map + image_bytes
// are deliberate skips (the planes are sections, not meta).
let private GEMMA3V_META_FIELDS = 24 + 2

// every meta-carried Gemma3vTower field, explicitly, both directions (see dasllama_image)
def private serialize_image_meta(var arch : Archive; var t : Gemma3vTower) {
    verify(count_meta_fields(t) == GEMMA3V_META_FIELDS)   // grew Gemma3vTower? extend this list
    arch |> serialize_raw(t.n_embd)
    arch |> serialize_raw(t.n_layer)
    arch |> serialize_raw(t.n_head)
    arch |> serialize_raw(t.n_ff)
    arch |> serialize_raw(t.ff_pad)
    arch |> serialize_raw(t.proj_dim)
    arch |> serialize_raw(t.patch)
    arch |> serialize_raw(t.patch_dim)
    arch |> serialize_raw(t.merge)
    arch |> serialize_raw(t.image_px)
    arch |> serialize_raw(t.eps)
    arch |> serialize_raw(t.q8)
    arch |> serialize_raw(t.patch_w)
    arch |> serialize_raw(t.patch_b)
    arch |> serialize_raw(t.pos_w)
    arch |> serialize_raw(t.post_ln_w)
    arch |> serialize_raw(t.post_ln_b)
    arch |> serialize_raw(t.soft_norm_w)
    arch |> serialize_raw(t.proj_w)
    arch |> serialize_raw(t.layer_f)
    arch |> serialize_raw(t.layer_f_stride)
    arch |> serialize_raw(t.layer_w)
    arch |> serialize_raw(t.layer_w_stride)
    arch |> serialize_raw(t.dev_backend)
}

[unused_argument(t)]
def private image_post_load(var t : Gemma3vTower) {}   // no derived state — offsets ARE the meta

//! The mint-side carrier: `t` holds every scalar the meta blob carries, the arrays beside it hold
//! the plane bytes until the writer has them (section names must match the served plane fields —
//! bind-by-name). Public so a suite can check a served tower against a non-image-backed read.
struct Gemma3vStaging {
    t : Gemma3vTower = Gemma3vTower()
    blob : array<float>
    wblob : array<uint16>
    qblob : array<int8>       // q8 lane: the block GEMMs as Q8_0 (repacked for the active backend)
    qscales : array<float>
    @exact_size qscales16 : array<uint16>   //!< a GPU flavor's q8 scales in their source form (`TowerSrc`), never in an image
    @exact_size dev : array<uint8>       //!< a GPU-flavored mint's device block (`TowerDevBuild`)
    @exact_size devplan : array<int64>   //!< ... and its plan
}

def private serialize_image_meta(var arch : Archive; var st : Gemma3vStaging) {
    serialize_image_meta(arch, st.t)
}

// staging owns its plane bytes outright — every array here is heap, none is borrowed
def finalize(var st : Gemma3vStaging) {
    delete_staging(st)
}

[unused_argument(st)]
def private image_post_load(var st : Gemma3vStaging) {}

// two lanes: "gemma3v-q8" serves the block GEMMs as Q8_0 (the CPU serving default); "gemma3v"
// keeps every plane f32 as the file dequants (the parity rail)
let private GEMMA3V_TAG = "gemma3v"
let private GEMMA3V_TAG_Q8 = "gemma3v-q8"

[init]
def private register_gemma3v_image_tags {
    register_image_family_tag(GEMMA3V_TAG, true)   // config-free: the exact lane's planes are the file's own, no box property shapes them
    register_image_family_tag(GEMMA3V_TAG_Q8)
    register_tower_dev_tags(GEMMA3V_TAG_Q8)
    register_tower_dev_tags(GEMMA3V_TAG)
}

typedef Gemma3vGpuChainFn = function<(t : Gemma3vTower; var s : Gemma3vState; planes : array<float>; w, h, npos : int64) : bool>   //! the whole chain from the planes
var private g_g3v_gpu : Gemma3vGpuChainFn
var private g_g3v_seat = GpuLaneSeat()

//! the whole-chain seat: the fn runs the stem, the blocks and the tail on the device off the planes; `serves` answers the knob so
//! the encode skips the CPU im2col; `f32_lane` says whether the policy prefers the file's planes over the q8 image (true where the device's f32 tiles are its faster lane)
def register_gemma3v_gpu(fn : Gemma3vGpuChainFn; serves : function<() : bool>; f32_lane : bool = true) {
    g_g3v_gpu = fn
    g_g3v_seat = GpuLaneSeat(set = true, f32_lane = f32_lane, serves = serves)
}

// The lane policy follows the fastest GEMM path on the box: a serving GPU chain or the armed
// accelerate float-batch tier prefers f32 planes and flips the default to the exact lane; else q8. A pin overrides.
var private g_g3v_q8_pin = GemmLane.unset

//! the GPU tower would serve this encode on the file's planes - the lane policy's clause: with it false the policy's default is the q8 image
def gemma3v_gpu_exact_serves() : bool => gpu_exact_serves(g_g3v_seat)

def private g3v_serve_q8() : bool => lane_serves_q8(g_g3v_q8_pin, !(gemma3v_gpu_exact_serves() || float_batch_override_active()))

//! Pin the gemma3v tower's block-GEMM format for subsequent loads: q8 (the CPU serving default)
//! vs f32 planes (the parity rail). Each lane is its own prepared image. ``reset_gemma3v_q8``
//! returns to the policy default.
def set_gemma3v_q8(on : bool) {
    g_g3v_q8_pin = lane_pin(on)
}

def reset_gemma3v_q8() {
    g_g3v_q8_pin = GemmLane.unset
}

//! Would the next load serve the block GEMMs as q8 — the pin when set, the policy otherwise.
def gemma3v_serves_q8() : bool => g3v_serve_q8()

def private g3v_tag() : string => g3v_serve_q8() ? GEMMA3V_TAG_Q8 : GEMMA3V_TAG

// the lane changes what a load mints and serves, so the load says which and why, by knob spelling
def private g3v_announce_lane() {
    to_log(LOG_INFO, "dasLLAMA gemma3v: block GEMM lane {g3v_serve_q8() ? "q8" : "exact planes"} - {lane_why(g_g3v_seat, g_g3v_q8_pin != GemmLane.unset)}\n")
}

// the block GEMM tensors in GEMMA3V_GEMM_* order (q k v o up down). The shipped mmproj carries
// ffn up/down SWAPPED (a historic converter defect, detectable by ne[0]);
// the stage read resolves the swap once and these lists hold the RESOLVED source names.
def private g3v_gemm_names(swapped : bool) : array<string> {
    return <- [ "attn_q", "attn_k", "attn_v", "attn_out",
                swapped ? "ffn_down" : "ffn_up", swapped ? "ffn_up" : "ffn_down" ]
}

// every GEMM tensor the halfword twin route serves: the block set at every layer, plus the
// input projection. A sample of two would let a mixed file bake a twin the route reads as one type.
[arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane")]
def private g3v_gemm_types_uniform(m : GGUFMeta; names : array<string>; n_layer : int64; gt : int) : bool {
    if (gguf_tensor_type(m, "mm.input_projection.weight") != gt) {
        return false
    }
    for (l in range64(n_layer)) {
        for (nm in names) {
            if (gguf_tensor_type(m, "v.blk.{l}.{nm}.weight") != gt) {
                return false
            }
        }
    }
    return true
}

// the SERVED block GEMM element counts in GEMMA3V_GEMM_* order (the FFN pair at ff_pad; the
// file's tensors are n_ff-sized and the stage read zero-pads them into these regions)
def private g3v_gemm_sizes(d, fp : int64) : array<int64> =>
    <- [ d * d, d * d, d * d, d * d, d * fp, fp * d ]

// every tensor the forward reads, by name and FILE element count, before any layout is committed
def private g3v_verify_tensors(m : GGUFMeta; t : Gemma3vTower; names : array<string>) {
    let d = t.n_embd
    let ff = t.n_ff
    let file_sizes <- [ d * d, d * d, d * d, d * d, d * ff, ff * d ]
    let n_side = t.image_px / t.patch
    gguf_expect_elems(m, "v.patch_embd.weight", t.patch_dim * d, "dasLLAMA gemma3v")
    gguf_expect_elems(m, "v.patch_embd.bias", d, "dasLLAMA gemma3v")
    gguf_expect_elems(m, "v.position_embd.weight", n_side * n_side * d, "dasLLAMA gemma3v")
    gguf_expect_elems(m, "v.post_ln.weight", d, "dasLLAMA gemma3v")
    gguf_expect_elems(m, "v.post_ln.bias", d, "dasLLAMA gemma3v")
    gguf_expect_elems(m, "mm.soft_emb_norm.weight", d, "dasLLAMA gemma3v")
    gguf_expect_elems(m, "mm.input_projection.weight", d * t.proj_dim, "dasLLAMA gemma3v")
    let bias_sizes <- [ d, d, d, d, ff, d ]
    for (l in range64(t.n_layer)) {
        let p = "v.blk.{l}"
        gguf_expect_elems(m, "{p}.ln1.weight", d, "dasLLAMA gemma3v")
        gguf_expect_elems(m, "{p}.ln1.bias", d, "dasLLAMA gemma3v")
        gguf_expect_elems(m, "{p}.ln2.weight", d, "dasLLAMA gemma3v")
        gguf_expect_elems(m, "{p}.ln2.bias", d, "dasLLAMA gemma3v")
        for (g in range64(GEMMA3V_GEMMS)) {
            gguf_expect_elems(m, "{p}.{names[g]}.weight", file_sizes[g], "dasLLAMA gemma3v")
            gguf_expect_elems(m, "{p}.{names[g]}.bias", bias_sizes[g], "dasLLAMA gemma3v")
        }
    }
}

//! The patch conv's SERVED K width: patch_dim (588) padded to the Metal mm tile's %64 - the
//! plane's pad lanes are the resize's zeros, so the padded GEMM is exact on both routes.
[arch(at="../ARCHITECTURE_MEDIA_TOWER.md#tower-padded-widths")]
def gemma3v_patch_pad(t : Gemma3vTower) : int64 => (t.patch_dim + 63l) / 64l * 64l

// the plane layout: fp32 cursor `off` (blob), q8 cursor `qo` (qblob; scales at qo/32)
def private g3v_layout(var t : Gemma3vTower; half : bool; var off : int64&; var woff : int64&; var qo : int64&) {
    let d = t.n_embd
    let n_side = t.image_px / t.patch
    t.patch_w = off; off += gemma3v_patch_pad(t) * d
    t.patch_b = off; off += d
    t.pos_w = off; off += n_side * n_side * d
    t.post_ln_w = off; off += d
    t.post_ln_b = off; off += d
    t.soft_norm_w = off; off += d
    t.proj_w = off; off += d * t.proj_dim
    t.layer_f_stride = 9l * d + t.ff_pad   // ln1 w/b, ln2 w/b, q/k/v/o bias, down bias [d each]; up bias [ff_pad]
    t.layer_f = off; off += t.n_layer * t.layer_f_stride
    // ff_pad = zero up rows / down columns, bit-identical; %64 fits Metal tiles, %32 quantizes
    t.layer_w_stride = 4l * d * d + 2l * d * t.ff_pad
    if (t.q8) {
        t.layer_w = qo
        qo += t.n_layer * t.layer_w_stride
    } elif (half) {
        t.layer_w = woff
        woff += t.n_layer * t.layer_w_stride
    } else {
        t.layer_w = off
        off += t.n_layer * t.layer_w_stride
    }
}

// stage the up GEMM into its padded region: the file's [ff × d] rows land first, then ff_pad−ff
// zero weight rows — the pad outputs are exactly zero
def private g3v_stage_up_q8(m : GGUFMeta; b : array<uint8> | #; name : string; var st : Gemma3vStaging;
                            @scratch var wscratch : array<float>; wo : int64; rep : bool) {
    tower_stage_q8_zero_rows(m, b, name, st.qblob, st.qscales, wscratch, wo, st.t.n_ff, st.t.ff_pad, st.t.n_embd, rep, "dasLLAMA gemma3v q8")
}

// stage the down GEMM into its padded region: each of the file's d rows ([ff] wide) expands to
// [ff_pad] with zero tail columns — the pads multiply the up GEMM's zero pad outputs
def private g3v_stage_down_q8(m : GGUFMeta; b : array<uint8> | #; name : string; var st : Gemma3vStaging;
                              @scratch var wscratch : array<float>; @scratch var rowscratch : array<float>; wo : int64; rep : bool) {
    let d = st.t.n_embd
    tower_stage_q8_pad_cols(m, b, name, st.qblob, st.qscales, wscratch, rowscratch, wo, d, st.t.n_ff, st.t.ff_pad, rep, "dasLLAMA gemma3v q8")
}

//! block GEMM `g` (`name`) as f32 into `dst` at `wo`, the up and down GEMMs at their padded widths
def private g3v_stage_gemm_f32(m : GGUFMeta; b : array<uint8> | #; name : string; t : Gemma3vTower; g : int64; var dst : array<float>;
                               @scratch var rowscratch : array<float>; wo, n : int64) {
    let d = t.n_embd
    if (g == GEMMA3V_GEMM_UP) {
        tower_stage_f32_zero_rows(m, b, name, dst, wo, t.n_ff, t.ff_pad, d)
    } elif (g == GEMMA3V_GEMM_DOWN) {
        tower_stage_f32_pad_cols(m, b, name, dst, rowscratch, wo, d, t.n_ff, t.ff_pad)
    } else {
        gguf_read_tensor_f32(m, b, name, dst, wo, n)
    }
}

//! exact-lane block GEMM `g` (`name`, `n` served elements) as the file's F16 halfwords into `wblob` at `wo`, the FFN pair at its
//! padded width (`tower_put_halves`)
[mint_only(root = true, description = "this mints a gemma3v exact-lane GEMM as the file's halfwords")]
def private g3v_put_halves(m : GGUFMeta; b : array<uint8> | #; name : string; var st : Gemma3vStaging; g, wo, n : int64) {
    let d = st.t.n_embd
    if (g == GEMMA3V_GEMM_UP) {
        tower_put_halves(m, b, name, st.wblob, wo, st.t.n_ff, d, st.t.ff_pad, d, false)
    } elif (g == GEMMA3V_GEMM_DOWN) {
        tower_put_halves(m, b, name, st.wblob, wo, d, st.t.n_ff, d, st.t.ff_pad, false)
    } else {
        tower_put_halves(m, b, name, st.wblob, wo, 1l, n, 1l, n, false)
    }
}

// the reads, in layout order — the per-block f32 region is ln1 w/b ln2 w/b, then the six GEMM
// biases in GEMMA3V_GEMM_* order; the GEMM region follows the same order
[mint_only(root = true, description = "this mints gemma3v's block planes off the file")]
def private g3v_read_planes(m : GGUFMeta; bytes : array<uint8> | #; var st : Gemma3vStaging;
                            names : array<string>; gemm_sizes : array<int64>; half : bool) {
    let d = st.t.n_embd
    let ff = st.t.n_ff
    let fp = st.t.ff_pad
    let n_side = st.t.image_px / st.t.patch
    let rep = st.t.q8 && tower_repack_backend()   //! each block GEMM laid once in the CPU backend's interleave
    var wscratch : array<float>   // the padded-GEMM f32 staging, one GEMM at a time
    var rowscratch : array<float>   // the down GEMM's unpadded file rows ahead of the expand
    wscratch |> reserve_resize(st.t.patch_dim * d)
    gguf_read_tensor_f32(m, bytes, "v.patch_embd.weight", wscratch, 0l, st.t.patch_dim * d)
    tower_stage_f32_pad_row_stride(st.blob, wscratch, st.t.patch_w, d, st.t.patch_dim, gemma3v_patch_pad(st.t))
    gguf_read_tensor_f32(m, bytes, "v.patch_embd.bias", st.blob, st.t.patch_b, d)
    gguf_read_tensor_f32(m, bytes, "v.position_embd.weight", st.blob, st.t.pos_w, n_side * n_side * d)
    gguf_read_tensor_f32(m, bytes, "v.post_ln.weight", st.blob, st.t.post_ln_w, d)
    gguf_read_tensor_f32(m, bytes, "v.post_ln.bias", st.blob, st.t.post_ln_b, d)
    gguf_read_tensor_f32(m, bytes, "mm.soft_emb_norm.weight", st.blob, st.t.soft_norm_w, d)
    g3v_read_projection(m, bytes, st)
    let bias_sizes <- [ d, d, d, d, ff, d ]
    for (l in range64(st.t.n_layer)) {
        let p = "v.blk.{l}"
        var fo = st.t.layer_f + l * st.t.layer_f_stride
        gguf_read_tensor_f32(m, bytes, "{p}.ln1.weight", st.blob, fo, d); fo += d
        gguf_read_tensor_f32(m, bytes, "{p}.ln1.bias", st.blob, fo, d); fo += d
        gguf_read_tensor_f32(m, bytes, "{p}.ln2.weight", st.blob, fo, d); fo += d
        gguf_read_tensor_f32(m, bytes, "{p}.ln2.bias", st.blob, fo, d); fo += d
        var wo = st.t.layer_w + l * st.t.layer_w_stride
        for (g in range64(GEMMA3V_GEMMS)) {
            let wname = "{p}.{names[g]}.weight"
            if (!st.t.q8) {
                if (half) {
                    g3v_put_halves(m, bytes, wname, st, g, wo, gemm_sizes[g])
                } else {
                    g3v_stage_gemm_f32(m, bytes, wname, st.t, g, st.blob, rowscratch, wo, gemm_sizes[g])
                }
            } elif (g == GEMMA3V_GEMM_UP) {
                g3v_stage_up_q8(m, bytes, wname, st, wscratch, wo, rep)
            } elif (g == GEMMA3V_GEMM_DOWN) {
                g3v_stage_down_q8(m, bytes, wname, st, wscratch, rowscratch, wo, rep)
            } else {
                tower_read_gemm_q8_laid(m, bytes, wname, st.qblob, st.qscales, wscratch, wo, d, gemm_sizes[g], rep, "dasLLAMA gemma3v q8")
            }
            wo += gemm_sizes[g]
            gguf_read_tensor_f32(m, bytes, "{p}.{names[g]}.bias", st.blob, fo, bias_sizes[g])
            if (g == GEMMA3V_GEMM_UP) {
                tower_zero_span(st.blob, fo + ff, fp - ff)   // the padded up bias: zero tail
                fo += fp
            } else {
                fo += bias_sizes[g]
            }
        }
    }
}

// mm.input_projection is stored [d rows × proj_dim], transposed at use; the batch
// matmul wants [proj_dim rows × d], so the stage read untransposes once
def private g3v_read_projection(m : GGUFMeta; bytes : array<uint8> | #; var st : Gemma3vStaging) {
    let d = st.t.n_embd
    let pd = st.t.proj_dim
    var pscratch : array<float>
    pscratch |> reserve_resize(d * pd)
    gguf_read_tensor_f32(m, bytes, "mm.input_projection.weight", pscratch, 0l, d * pd)
    unsafe {
        var dst = addr(st.blob[st.t.proj_w])
        let src = addr(pscratch[0])
        for (r in range64(pd)) {
            for (c in range64(d)) {
                dst[r * d + c] = src[c * pd + r]
            }
        }
    }
    delete pscratch
}

//! Read the tower off an mmproj gguf into owned staging arrays - the mint side of the image rail. Planes land f32 in `blob`;
//! the q8 lane transcodes the block GEMMs to Q8_0 at read, a GPU home's exact lane on an f16 file lands them as the file's
//! halfwords in `wblob`.
[arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane")]
def stage_gemma3v_tower(path : string) : Gemma3vStaging {
    var st = Gemma3vStaging()
    st.t.q8 = g3v_serve_q8()
    let f = fopen(path, "rb")
    if (f == null) {
        panic("dasLLAMA: cannot open mmproj gguf '{path}'")
    }
    refuse_staged_source_past_cap(path, "dasLLAMA gemma3v", "serve the f16 mmproj (an f32-widened twin is an oracle artifact, not a serving file)")
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        let proj = (gguf_has(m, "clip.vision.projector_type") ? gguf_str(m, bytes, "clip.vision.projector_type")
            : gguf_str(m, bytes, "clip.projector_type"))
        if (proj != "gemma3") {
            panic("dasLLAMA: mmproj projector '{proj}' is not gemma3 (the gemma-4 families are dasllama_gemma4uv / dasllama_gemma4v)")
        }
        st.t.merge = GEMMA3V_MERGE_DEFAULT
        if (gguf_has(m, "clip.vision.projector.scale_factor")) {
            st.t.merge = gguf_int(m, bytes, "clip.vision.projector.scale_factor")
        }
        st.t.patch = gguf_int(m, bytes, "clip.vision.patch_size")
        st.t.patch_dim = st.t.patch * st.t.patch * 3l
        st.t.image_px = gguf_int(m, bytes, "clip.vision.image_size")
        st.t.n_embd = gguf_int(m, bytes, "clip.vision.embedding_length")
        st.t.n_layer = gguf_int(m, bytes, "clip.vision.block_count")
        st.t.n_head = gguf_int(m, bytes, "clip.vision.attention.head_count")
        st.t.n_ff = gguf_int(m, bytes, "clip.vision.feed_forward_length")
        st.t.proj_dim = gguf_int(m, bytes, "clip.vision.projection_dim")
        st.t.eps = gguf_f32(m, bytes, "clip.vision.attention.layer_norm_epsilon")
        let d = st.t.n_embd
        if (d <= 0l || st.t.n_head <= 0l || d % st.t.n_head != 0l) {
            panic("dasLLAMA gemma3v: embedding_length {d} / head_count {st.t.n_head} - the head width must divide")
        }
        if (st.t.patch <= 0l || st.t.merge <= 0l || st.t.image_px % (st.t.patch * st.t.merge) != 0l) {
            panic("dasLLAMA gemma3v: image_size {st.t.image_px} is not a multiple of patch {st.t.patch} x merge {st.t.merge}")
        }
        // the historic converter swap: the file's ffn_down maps d->ff when swapped (ne[0] == d)
        let dn = gguf_find_tensor(m, "v.blk.0.ffn_down.weight")
        if (dn < 0) {
            panic("dasLLAMA gemma3v: mmproj is missing tensor 'v.blk.0.ffn_down.weight'")
        }
        let swapped = !empty(m.tensors[dn].dims) && m.tensors[dn].dims[0] == d
        let names <- g3v_gemm_names(swapped)
        // this carrier serves ONE f32 plane: any other on-disk type is refused by name, never dequantized silently
        for (l in range64(st.t.n_layer)) {
            for (g in range64(GEMMA3V_GEMMS)) {
                let name = "v.blk.{l}.{names[g]}.weight"
                let gt = gguf_tensor_type(m, name)
                if (gt != GGML_TYPE_F32 && gt != GGML_TYPE_F16 && gt != GGML_TYPE_BF16) {
                    panic("dasLLAMA gemma3v: '{name}' has ggml type {gt} - this carrier serves f32-widened F32/F16/BF16 planes only")
                }
            }
        }
        st.t.ff_pad = (st.t.n_ff + 63l) / 64l * 64l
        let gemm_sizes <- g3v_gemm_sizes(d, st.t.ff_pad)
        g3v_verify_tensors(m, st.t, names)
        let half = (!st.t.q8 && tower_exact_halves(tower_staging_dev(), "gemma3v")
            && g3v_gemm_types_uniform(m, names, st.t.n_layer, GGML_TYPE_F16))
        var off = 0l
        var woff = 0l
        var qo = 0l
        g3v_layout(st.t, half, off, woff, qo)
        st.blob |> reserve_resize(off)
        st.wblob |> reserve_resize(woff)
        st.qblob |> reserve_resize(qo)
        st.qscales |> reserve_resize(qo / 32l)
        g3v_read_planes(m, bytes, st, names, gemm_sizes, half)
        tower_stage_scales_src(st.qscales, st.qscales16)
    }
    fclose(f)
    return <- st
}

//! Load the gemma3v tower, image-backed: a prepared `.dlim` maps and every plane borrows it, so
//! there is no allocation and no processing at load; missing or stale, one is minted from the
//! source mmproj first. Panics on any other projector.
def load_gemma3v_tower(path : string) : Gemma3vTower {
    // a .dlim named directly: no mmproj to regenerate from, so a wrong identity panics; the lane is
    // the file's (its baked tag), not the pin's - a served tower reads its q8 flag from the meta
    let tag = image_path_lane(path, g3v_tag(), GEMMA3V_TAG)
    if (path |> ends_with(".dlim")) {
        // a named image serves the lane it was BAKED with, so the policy has no say here
        to_log(LOG_INFO, "dasLLAMA gemma3v: block GEMM lane {tag == GEMMA3V_TAG_Q8 ? "q8" : "exact planes"} - the named image's baked tag\n")
    } else {
        g3v_announce_lane()
    }
    let dev = tower_load_dev(g_gemma3v_flavor, tag == GEMMA3V_TAG_Q8, path)
    if (dev != TowerDev.none) {
        return <- load_staged_image_src(path, tag, "gemma3v-tower", "source mmproj gguf", type<Gemma3vTower>, dev, g_gemma3v_flavor.bake, GEMMA3V_DEV_CONSUMED) {
            return <- stage_gemma3v_tower(path)
        }
    }
    return <- load_staged_image(path, tag, "gemma3v-tower", "source mmproj gguf", type<Gemma3vTower>, $ {
        return <- stage_gemma3v_tower(path)
    }, $ [unused_argument(t)] (t : Gemma3vTower) => true, $(t : Gemma3vTower; src : string) {
        g3v_check_planes(t, src)
    })
}

//! A GPU driver's gemma3v flavor (`#tower-dev-block`): the backend whose image it mints, whether its chain serves a lane, and
//! the bake that writes the driver's device block off the image's planes and the GEMMs' source form (`TowerSrc`)
[tower_flavor(family = "gemma3v", model = "Gemma3vTower")]
struct Gemma3vFlavor {}

let private GEMMA3V_DEV_CONSUMED <- ["qblob", "qscales16"]   //! the planes a gemma3v bake converts: a GPU flavor carries their device forms instead

//! Mint a served tower from a staged read WITHOUT touching disk — the off-rail control for suites; `dev` names the GPU flavor
//! (the staging read under `with_tower_dev_staging(dev)`), `none` the CPU image (`tower_mint_flavor_src`).
def mint_gemma3v_tower(var st : Gemma3vStaging; var out : Gemma3vTower; dev : TowerDev = TowerDev.none) {
    tower_mint_flavor_src(st, out, st.t.q8 ? GEMMA3V_TAG_Q8 : GEMMA3V_TAG, "gemma3v-tower", dev, g_gemma3v_flavor, GEMMA3V_DEV_CONSUMED)
}

// the bind walk skips a missing section silently, so the flag=>plane invariant must be checked
// once the carrier is live, or the kernel derefs null
def private g3v_check_planes(t : Gemma3vTower; src : string) {
    if (t.q8 && (t.dev_backend == TowerDev.none ? empty(t.qblob) || empty(t.qscales) : empty(t.dev))) {
        panic("dasLLAMA gemma3v: '{src}' declares q8 block GEMMs but carries no {t.dev_backend == TowerDev.none ? "qblob/qscales sections" : "device block"} - the image is corrupt or hand-edited")
    }
}

// one biased GEMM: y = W · x + b; `q8site` routes through the Q8_0 planes — the FFN pair is
// served at ff_pad, so the down GEMM quantizes too
def private g3v_gemm_biased(var y : array<float>; t : Gemma3vTower; var s : Gemma3vState; woff, boff : int64;
                            x : array<float>; n, d, npos : int64; q8site : bool) {
    if (q8site) {
        requant_rows_q8_sized(x, n, npos, s.xqi, s.xsi)
        matmul_q8q8_batch(y, t.qblob, t.qscales, woff, s.xqi, s.xsi, n, d, npos)
    } else {
        mm_blob_b(y, t.blob, woff, x, n, d, npos)
    }
    add_bias_rows(y, t.blob, boff, d, npos)
}

//! One block's offsets (elements): the f32 rows in ``blob``, the six GEMM regions in the block
//! GEMM plane (``qblob`` when q8, ``wblob`` where it is not empty, else ``blob``), in GEMMA3V_GEMM_* order.
struct Gemma3vBlockOffs {
    ln1_w : int64; ln1_b : int64
    ln2_w : int64; ln2_b : int64
    w : int64[6]
    b : int64[6]
}

def gemma3v_block_offs(t : Gemma3vTower; l : int64) : Gemma3vBlockOffs {
    let d = t.n_embd
    let fo = t.layer_f + l * t.layer_f_stride
    var o = Gemma3vBlockOffs(ln1_w = fo, ln1_b = fo + d, ln2_w = fo + 2l * d, ln2_b = fo + 3l * d)
    let bias_sizes <- [ d, d, d, d, t.ff_pad, d ]
    let sizes <- g3v_gemm_sizes(d, t.ff_pad)
    var bo = fo + 4l * d
    var at = t.layer_w + l * t.layer_w_stride
    for (g in range64(GEMMA3V_GEMMS)) {
        o.w[g] = at
        at += sizes[g]
        o.b[g] = bo
        bo += bias_sizes[g]
    }
    return o
}

//! the block as the pre-LN record the whisper-class chains read: its GEMM regions in `ln_block_regions`' order
def gemma3v_ln_offs(t : Gemma3vTower; l : int64) : LayerOffs {
    let o = gemma3v_block_offs(t, l)
    return LayerOffs(ln1_w = o.ln1_w, ln1_b = o.ln1_b, ln2_w = o.ln2_w, ln2_b = o.ln2_b,
        q_w = o.w[GEMMA3V_GEMM_Q], q_b = o.b[GEMMA3V_GEMM_Q], k_w = o.w[GEMMA3V_GEMM_K], k_b = o.b[GEMMA3V_GEMM_K],
        v_w = o.w[GEMMA3V_GEMM_V], v_b = o.b[GEMMA3V_GEMM_V], o_w = o.w[GEMMA3V_GEMM_O], o_b = o.b[GEMMA3V_GEMM_O],
        fc1_w = o.w[GEMMA3V_GEMM_UP], fc1_b = o.b[GEMMA3V_GEMM_UP], fc2_w = o.w[GEMMA3V_GEMM_DOWN], fc2_b = o.b[GEMMA3V_GEMM_DOWN])
}

//! every block's q8 GEMM regions in `ln_block_regions`' order, the whole tower - the list the tower drivers gather
def gemma3v_all_regions(t : Gemma3vTower) : array<Q8Region> {
    var @exact_size regions : array<Q8Region>
    regions |> reserve(t.n_layer * LN_BLOCK_GEMMS)
    var recs : Q8Region[int(LN_BLOCK_GEMMS)]
    for (l in range64(t.n_layer)) {
        ln_block_regions(gemma3v_ln_offs(t, l), t.n_embd, t.ff_pad, recs)
        regions |> push_from(recs)
    }
    return <- regions
}

// one pre-norm block over the residual stream s.x (npos rows)
def private g3v_block(t : Gemma3vTower; var s : Gemma3vState; l, npos : int64) {
    let d = t.n_embd
    let ff = t.ff_pad   // the served ffn width — the pad lanes are zero by construction
    let hd = d / t.n_head
    let o = gemma3v_block_offs(t, l)
    // attention (the g3v.* buckets feed asr_prof_report - the encode split)
    var tp = ref_time_ticks()
    layernorm_batch(s.xb, s.x, t.blob, o.ln1_w, o.ln1_b, d, npos, t.eps)
    asr_prof_add("g3v.norm", tp)
    tp = ref_time_ticks()
    g3v_gemm_biased(s.qq, t, s, o.w[GEMMA3V_GEMM_Q], o.b[GEMMA3V_GEMM_Q], s.xb, d, d, npos, t.q8)
    g3v_gemm_biased(s.kk, t, s, o.w[GEMMA3V_GEMM_K], o.b[GEMMA3V_GEMM_K], s.xb, d, d, npos, t.q8)
    g3v_gemm_biased(s.vv, t, s, o.w[GEMMA3V_GEMM_V], o.b[GEMMA3V_GEMM_V], s.xb, d, d, npos, t.q8)
    asr_prof_add("g3v.attn_mm", tp)
    tp = ref_time_ticks()
    attention_bidir(s.xb2, s.qq, s.kk, s.vv, s.hp, s.att, npos, d, t.n_head, 1.0 / sqrt(float(hd)))
    asr_prof_add("g3v.attn_core", tp)
    tp = ref_time_ticks()
    g3v_gemm_biased(s.xb, t, s, o.w[GEMMA3V_GEMM_O], o.b[GEMMA3V_GEMM_O], s.xb2, d, d, npos, t.q8)
    add_inplace_rows(s.x, s.xb, npos * d)
    asr_prof_add("g3v.attn_mm", tp)
    // ffn
    tp = ref_time_ticks()
    layernorm_batch(s.xb, s.x, t.blob, o.ln2_w, o.ln2_b, d, npos, t.eps)
    asr_prof_add("g3v.norm", tp)
    tp = ref_time_ticks()
    g3v_gemm_biased(s.h, t, s, o.w[GEMMA3V_GEMM_UP], o.b[GEMMA3V_GEMM_UP], s.xb, d, ff, npos, t.q8)
    asr_prof_add("g3v.ffn_mm", tp)
    tp = ref_time_ticks()
    gelu_tanh_lut_batch(s.h, ff, npos)
    asr_prof_add("g3v.gelu", tp)
    tp = ref_time_ticks()
    g3v_gemm_biased(s.xb, t, s, o.w[GEMMA3V_GEMM_DOWN], o.b[GEMMA3V_GEMM_DOWN], s.h, ff, d, npos, t.q8)
    add_inplace_rows(s.x, s.xb, npos * d)
    asr_prof_add("g3v.ffn_mm", tp)
}

def private g3v_im2col(t : Gemma3vTower; var s : Gemma3vState; planes : array<float>; w, h : int64) : int64
    => im2col_rgb_patches(planes, w, h, t.patch, s.x0, gemma3v_patch_pad(t))

//! the residual rows sized on both routes (a device chain whose tail stays off lands its block rows there), the block scratch
//! on a CPU image alone (the CPU chain refuses a GPU image), the CPU im2col only under `im2col`; the planes arrive normalized
//! (encode_image_ owns the mean/std step)
def private g3v_stem_cols(t : Gemma3vTower; var s : Gemma3vState; planes : array<float>; w, h : int64; im2col : bool) : int64 {
    let d = t.n_embd
    let npos = im2col ? g3v_im2col(t, s, planes, w, h) : (w / t.patch) * (h / t.patch)
    ensure_length(s.x, npos * d)
    if (t.dev_backend == TowerDev.none) {
        ensure_length(s.xb, npos * d)
        ensure_length(s.xb2, npos * d)
        ensure_length(s.qq, npos * d)
        ensure_length(s.kk, npos * d)
        ensure_length(s.vv, npos * d)
        ensure_length(s.h, npos * t.ff_pad)
    }
    return npos
}

//! the stem's compute half, the CPU route: padded patch GEMM + bias + the learned positions
def private g3v_stem_finish(t : Gemma3vTower; var s : Gemma3vState; npos : int64) {
    let d = t.n_embd
    mm_blob_b(s.x, t.blob, t.patch_w, s.x0, gemma3v_patch_pad(t), d, npos)
    add_bias_rows(s.x, t.blob, t.patch_b, d, npos)
    unsafe {
        // the learned table is one row per patch in the same row-major walk im2col took
        var xp = addr(s.x[0])
        let tbl = plane_at(t.blob, t.pos_w)
        for (pi in range64(npos)) {
            var row = xp + pi * d
            let ep = tbl + pi * d
            for (i in range64(d)) {
                row[i] += ep[i]
            }
        }
    }
}

// the tail: post-LN → 4×4 mean pool → weighted RMS (soft_emb_norm) → projection into out
def private g3v_tail(t : Gemma3vTower; var s : Gemma3vState; n_side : int64; @scratch var out : array<float>) : int64 {
    tower_cpu_refuse(t, "dasLLAMA gemma3v", "tail")
    let d = t.n_embd
    let npos = n_side * n_side
    layernorm_batch(s.xb, s.x, t.blob, t.post_ln_w, t.post_ln_b, d, npos, t.eps)
    let nout = avg_pool2d_rows(s.pooled, s.xb, n_side, n_side, d, t.merge)
    rms_rows(s.pooled, s.pooled, t.blob, t.soft_norm_w, d, nout, t.eps)
    ensure_length(out, nout * t.proj_dim)
    mm_blob_b(out, t.blob, t.proj_w, s.pooled, d, t.proj_dim, nout)
    return nout
}

//! Encode a letterboxed, normalized canvas (`vision_normalize` planes, w×h) into `out` =
//! [nout × proj_dim] soft tokens. The canvas is FIXED at image_px² (the learned position table
//! covers exactly that grid); returns nout = (image_px / patch / merge)².
[hot_path, arch(at = "../ARCHITECTURE_GPU_TOWER_VULKAN_VISION.md#vk-vision-chains")]
def gemma3v_encode(t : Gemma3vTower; var s : Gemma3vState; planes : array<float>; w, h : int64;
                   @scratch var out : array<float>) : int64 {
    if (w != t.image_px || h != t.image_px) {
        panic("dasLLAMA gemma3v: canvas {w}x{h} - this tower serves exactly {t.image_px}x{t.image_px} (letterbox first)")
    }
    var tp = ref_time_ticks()
    let chain = g_g3v_seat.set
    let npos = g3v_stem_cols(t, s, planes, w, h, !chain)
    dispatch_phase_encode(npos)
    asr_prof_add("g3v.stem", tp)
    var gpu_served = false
    s.tail_ready = false
    if (chain) {
        tp = ref_time_ticks()
        gpu_served = invoke(g_g3v_gpu, t, s, planes, w, h, npos)
        asr_prof_add("g3v.gpu", tp)
    }
    if (!gpu_served) {
        tower_cpu_refuse(t, "dasLLAMA gemma3v", "block loop")
        tp = ref_time_ticks()
        if (chain) {
            g3v_im2col(t, s, planes, w, h)
        }
        g3v_stem_finish(t, s, npos)
        asr_prof_add("g3v.stem", tp)
        for (l in range64(t.n_layer)) {
            g3v_block(t, s, l, npos)
        }
    }
    if (gpu_served && s.tail_ready) {   // the device chain ran the tail behind its blocks
        let n_side = t.image_px / t.patch / t.merge
        let n_out = n_side * n_side
        ensure_length(out, n_out * t.proj_dim)
        unsafe {
            memcpy(addr(out[0]), addr(s.tail[0]), uint64(n_out * t.proj_dim * 4l))
        }
        return n_out
    }
    tp = ref_time_ticks()
    let nout = g3v_tail(t, s, t.image_px / t.patch, out)
    asr_prof_add("g3v.tail", tp)
    return nout
}

//! The whole image path in one call: letterbox to the fixed 896² canvas → normalize →
//! `gemma3v_encode` into `out` = nout × proj_dim soft tokens (returns nout); `tag` names the
//! `DASLLAMA_VISION_DUMP` artifact.
def encode_image_(t : Gemma3vTower; var s : Gemma3vState; img : VisionImage; tag : string;
                  @scratch var out : array<float>) : int64 {
    if (img.width <= 0 || img.height <= 0) {
        panic("dasLLAMA gemma3v: encode_image_ got an empty image (decode failed?)")
    }
    let target = int2(int(t.image_px), int(t.image_px))
    var inscope boxed <- vision_letterbox(img, target)
    maybe_dump_vision(boxed, tag)
    var inscope planes <- vision_normalize(boxed)
    // this family's image_mean/std (0.5/0.5) live in preprocessing: [0,1] -> [-1,1] ahead of the graph
    for (p in planes) {
        p = p * 2.0 - 1.0
    }
    return gemma3v_encode(t, s, planes, t.image_px, t.image_px, out)
}
