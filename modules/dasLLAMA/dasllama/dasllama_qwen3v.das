options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_qwen3v shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require daslib/fio
require strings
require daslib/apply
require daslib/archive
require dasllama/dasllama_gguf
require dasllama/dasllama_math
require dasllama/dasllama_common   // apply_box_profile_runtime for the tower-image identity
require dasllama/dasllama_image   // the dlim rail: mapped planes, no allocation or work at load
require dasllama/dasllama_tower_image
require dasllama/dasllama_tower_flavor   // [tower_flavor]: the family's GPU flavor seat
require dasllama/dasllama_plane public
require dasllama/dasllama_tower   // shared encoder-tower pieces: LN, bias, attention, im2col
require dasllama/dasllama_par   // maybe_parallel_for: the position-table resize's rows
require dasllama/dasllama_rope    // build_rope_tabs_vision — the (h, w) ladder table
require dasllama/dasllama_vision   // encode_image_: geometry + letterbox + normalize ahead of the tower
require dasllama/dasllama_env     // g_env_engine.image — the dlim-rail switch
require math

//! The qwen3vl vision tower (Omni AND dense Qwen3-VL): temporal-pair conv folded at load →
//! spatial-merge reorder → +bias +bilinearly-resized 48×48 pos table → pre-LN blocks (fused
//! qkv, vision-mrope, scaled bidirectional attention, GELU-tanh FFN) → post-LN → 2×2 merger
//! MLP to proj_dim soft tokens. Dense carriers add DEEPSTACK taps: after each tap block, a
//! LayerNorm→fc1→GELU→fc2 merger over the ×4-merged rows emits one more proj_dim slice, and
//! the output rows widen to (1+n_deepstack)·proj_dim (slice 0 = the main merger). No clamp —
//! the files carry no ClippableLinear sidecars. Oracle: llama-mtmd-debug -p encode on the
//! f32-widened mmproj (`qwen3vl_plan.md`, dumps in models/qwen3vl-vision-oracle/).
//! CPU serving default: the block GEMMs serve as Q8_0 planes (read-time transcode, the
//! gemma3v recipe); the f32 exact lane serves the Metal tower / float-batch tier and is the
//! parity rail.

let QWEN3V_ROPE_THETA = 10000.0   // fixed for the family - not in the gguf
// the family's dynamic-resolution token budget
let QWEN3V_MIN_TOKENS = 8
let QWEN3V_MAX_TOKENS = 4096

// per-block GEMM order — the block GEMM plane stride follows it
let QWEN3V_GEMM_QKV = 0l
let QWEN3V_GEMM_O = 1l
let QWEN3V_GEMM_UP = 2l
let QWEN3V_GEMM_DOWN = 3l
let QWEN3V_GEMMS = 4l

struct Qwen3vTower {
    n_embd : int64       // 1152 — the tower width
    n_layer : int64      // 27
    n_head : int64       // 16 (head width 72)
    n_ff : int64         // 4304
    proj_dim : int64     // the merger's output width — the soft-token width (decoder width)
    patch : int64        // 16 px
    patch_dim : int64    // patch² × 3 — the im2col row (768)
    merge : int64        // spatial merge (2): one soft token per merge×merge patches
    pos_side : int64     // the learned pos table's side (48) — resized to the actual grid
    eps : float
    // per-tensor plane choice follows the file; the folded patch conv is always f32 (a sum
    // of two on-disk tensors is a computed plane, not the file's bytes)
    blk_bf16 : bool
    mm_bf16 : bool
    // q8: the 4·n_layer block GEMMs SERVE as Q8_0 planes (read-time transcode) and layer_w
    // indexes qblob; the CPU's exact lane serves them as f32 in blob (a GPU home's: `wblob`'s
    // halfwords). The FFN pair serves padded to ff_pad in BOTH lanes (n_ff is not 32-aligned).
    q8 : bool
    ff_pad : int64       // n_ff rounded up to 64 — the served FFN width, both lanes
    blob : PlaneF = PlaneF()
    wblob : PlaneU16 = PlaneU16()   //! a GPU home's exact image of a halfword file: the block, merger and tap GEMMs as the file's halfwords (`blk_bf16` their family, `blob` holds none); empty otherwise
    qblob : PlaneI8 = PlaneI8()
    qscales : PlaneF = PlaneF()
    patch_w : int64      // [n_embd × patch_dim] f32 — W0 + W1 folded (stills eval both convs on one frame)
    patch_b : int64      // [n_embd]
    pos_w : int64        // [pos_side² × n_embd] f32, row = y·side + x
    post_ln_w : int64; post_ln_b : int64   // [n_embd]
    mm0_w : int64        // [4·n_embd → 4·n_embd]
    mm0_b : int64
    mm2_w : int64        // [4·n_embd → proj_dim]
    mm2_b : int64
    layer_f : int64      // per-block f32 region; stride: ln1 w+b, ln2 w+b [d ×4], qkv_b [3d], out_b [d], up_b [ff_pad, zero tail], down_b [d]
    layer_f_stride : int64
    layer_w : int64      // per-block GEMM region (qblob when q8, else f32 in blob); stride layer_w_stride
    layer_w_stride : int64
    // deepstack (dense Qwen3-VL): up to three tap mergers — output rows widen to
    // (1+n_deepstack)·proj_dim; 0 taps = the Omni tower, narrow rows
    n_deepstack : int64
    ds_l0 : int64        // tap block indices in encounter order (-1 = unused seat)
    ds_l1 : int64
    ds_l2 : int64
    ds_f : int64         // per-tap f32 region; stride: norm w+b [4d ×2], fc1_b [4d], fc2_b [proj]
    ds_f_stride : int64
    ds_w : int64         // per-tap GEMM region (mm plane type): fc1 [4d×4d], fc2 [4d×proj]
    ds_w_stride : int64
    dev_backend : TowerDev    //! the GPU flavor whose device block the image carries (`#tower-dev-block`); `none` on the CPU image
    dev : PlaneU8 = PlaneU8()
    devplan : PlaneI64 = PlaneI64()
    image_map : void?
    image_bytes : uint64
}

//! Per-encode scratch, caller-owned; sized to the largest canvas seen.
struct Qwen3vState {
    @scratch @exact_size x0 : array<float>    // [npos × patch_dim] im2col rows
    @scratch @exact_size xn : array<float>    // conv out, natural patch order [npos × d]
    @scratch @exact_size x : array<float>     // residual stream, merge-reordered [npos × d]
    @scratch @exact_size xb : array<float>    // norm / GEMM out [npos × d]
    @scratch @exact_size xb2 : array<float>   // attention out [npos × d]
    @scratch @exact_size qkv : array<float>   // fused qkv GEMM out [npos × 3d]
    @scratch @exact_size qq : array<float>
    @scratch @exact_size kk : array<float>
    @scratch @exact_size vv : array<float>
    @scratch @exact_size hp : array<float>
    @scratch @exact_size att : array<float>
    @scratch @exact_size hu : array<float>    // ffn up, GELU'd in place [npos × ff]
    @scratch @exact_size m0 : array<float>    // merger mid [nout × 4d]
    @scratch @exact_size ds_mid : array<float>    // deepstack tap: LayerNorm out [nout × 4d] (m0 takes the fc1 out)
    @scratch @exact_size ds_slice : array<float>  // deepstack tap / main-merger staging [nout × proj]
    @scratch @exact_size pos_rs : array<float>   // the pos table resized to the grid [npos × d]
    @pool @exact_size cos_t : array<float>; @pool @exact_size sin_t : array<float>
    @scratch @exact_size ds_stash : array<float>  // GPU arm: each tap merger's proj output [n_ds × nout × proj]
    @scratch @exact_size xqi : array<int8>    // q8 lane: the requantized GEMM input, grown per site
    @scratch @exact_size xsi : array<float>   // its per-32-block scales
    @scratch pos2 : array<int2>      // per reordered row: (patch row, patch column)
    grid_w : int64
    grid_h : int64
}

def finalize(var t : Qwen3vTower) {
    if (t.image_map != null) {
        image_backing_release(t.image_map, t.image_bytes)
        t.image_map = null
        t.image_bytes = 0ul
    }
}

def finalize(var s : Qwen3vState) {
    delete s.x0
    delete s.xn
    delete s.x
    delete s.xb
    delete s.xb2
    delete s.qkv
    delete s.qq
    delete s.kk
    delete s.vv
    delete s.hp
    delete s.att
    delete s.hu
    delete s.m0
    delete s.ds_mid
    delete s.ds_slice
    delete s.ds_stash
    delete s.pos_rs
    delete s.cos_t
    delete s.sin_t
    delete s.xqi
    delete s.xsi
    delete s.pos2
}

// serialize_image_meta(Qwen3vTower) covers 35 fields; image_map + image_bytes are deliberate
// skips (the planes are sections, not meta)
let private QWEN3V_META_FIELDS = 36 + 2

def private serialize_image_meta(var arch : Archive; var t : Qwen3vTower) {
    verify(count_meta_fields(t) == QWEN3V_META_FIELDS)   // grew Qwen3vTower? extend this list
    arch |> serialize_raw(t.n_embd)
    arch |> serialize_raw(t.n_layer)
    arch |> serialize_raw(t.n_head)
    arch |> serialize_raw(t.n_ff)
    arch |> serialize_raw(t.proj_dim)
    arch |> serialize_raw(t.patch)
    arch |> serialize_raw(t.patch_dim)
    arch |> serialize_raw(t.merge)
    arch |> serialize_raw(t.pos_side)
    arch |> serialize_raw(t.eps)
    arch |> serialize_raw(t.blk_bf16)
    arch |> serialize_raw(t.mm_bf16)
    arch |> serialize_raw(t.q8)
    arch |> serialize_raw(t.ff_pad)
    arch |> serialize_raw(t.patch_w)
    arch |> serialize_raw(t.patch_b)
    arch |> serialize_raw(t.pos_w)
    arch |> serialize_raw(t.post_ln_w)
    arch |> serialize_raw(t.post_ln_b)
    arch |> serialize_raw(t.mm0_w)
    arch |> serialize_raw(t.mm0_b)
    arch |> serialize_raw(t.mm2_w)
    arch |> serialize_raw(t.mm2_b)
    arch |> serialize_raw(t.layer_f)
    arch |> serialize_raw(t.layer_f_stride)
    arch |> serialize_raw(t.layer_w)
    arch |> serialize_raw(t.layer_w_stride)
    arch |> serialize_raw(t.n_deepstack)
    arch |> serialize_raw(t.ds_l0)
    arch |> serialize_raw(t.ds_l1)
    arch |> serialize_raw(t.ds_l2)
    arch |> serialize_raw(t.ds_f)
    arch |> serialize_raw(t.ds_f_stride)
    arch |> serialize_raw(t.ds_w)
    arch |> serialize_raw(t.ds_w_stride)
    arch |> serialize_raw(t.dev_backend)
}

[unused_argument(t)]
def private image_post_load(var t : Qwen3vTower) {}

//! The mint-side carrier (see dasllama_gemma4v's staging notes — section names bind by name).
struct Qwen3vStaging {
    t : Qwen3vTower = Qwen3vTower()
    blob : array<float>
    wblob : array<uint16>
    qblob : array<int8>       // q8 lane: the block GEMMs as Q8_0 (repacked for the active backend)
    qscales : array<float>
    @exact_size qscales16 : array<uint16>   //!< a GPU flavor's q8 scales in their source form (`TowerSrc`), never in an image
    @exact_size dev : array<uint8>       //!< a GPU-flavored mint's device block (`TowerDevBuild`)
    @exact_size devplan : array<int64>   //!< ... and its plan
}

def private serialize_image_meta(var arch : Archive; var st : Qwen3vStaging) {
    serialize_image_meta(arch, st.t)
}

def finalize(var st : Qwen3vStaging) {
    delete_staging(st)
}

[unused_argument(st)]
def private image_post_load(var st : Qwen3vStaging) {}

// two lanes: "qwen3v-q8" serves the block GEMMs as Q8_0 (the CPU serving default); "qwen3v"
// keeps every plane as the file has it (the parity rail)
let private QWEN3V_TAG = "qwen3v"
let private QWEN3V_TAG_Q8 = "qwen3v-q8"

[init]
def private register_qwen3v_image_tags {
    register_image_family_tag(QWEN3V_TAG, true)   // config-free: the exact lane's planes are the file's own, no box property shapes them
    register_image_family_tag(QWEN3V_TAG_Q8)
    register_tower_dev_tags(QWEN3V_TAG_Q8)
    register_tower_dev_tags(QWEN3V_TAG)
}

// the lane policy follows the fastest GEMM path on the box: a serving GPU chain or the armed
// accelerate float-batch tier prefers f32 planes; else q8. A pin overrides.
var private g_q3v_q8_pin = GemmLane.unset

typedef Qwen3vGpuChainFn = function<(t : Qwen3vTower; var s : Qwen3vState; planes : array<float>; w, h, npos : int64) : bool>   //! the whole chain from the planes
var private g_q3v_gpu : Qwen3vGpuChainFn
var private g_q3v_seat = GpuLaneSeat()

//! The whole-chain seat ([init]): the fn runs the stem off the planes, the blocks, the tap mergers and the tail on the
//! device, landing proj outputs in `s.ds_stash`/`s.ds_slice` (caller-sized) - false = decline, the CPU loop serves a CPU image and a GPU image refuses by name; `serves`
//! answers the knob so the encode skips the CPU im2col; `f32_lane` says whether the policy prefers the file's planes over the q8 image (true where the device's f32 tiles are its faster lane).
def register_qwen3v_gpu(fn : Qwen3vGpuChainFn; serves : function<() : bool>; f32_lane : bool = true) {
    g_q3v_gpu = fn
    g_q3v_seat = GpuLaneSeat(set = true, f32_lane = f32_lane, serves = serves)
}

//! The deepstack tap index of block `l`, -1 off the taps.
def qwen3v_tap_of(t : Qwen3vTower; l : int64) : int64 => l == t.ds_l0 ? 0l : (l == t.ds_l1 ? 1l : (l == t.ds_l2 ? 2l : -1l))

//! The block deepstack tap `k` (0..2) reads, `qwen3v_tap_of`'s inverse.
def qwen3v_tap_layer(t : Qwen3vTower; k : int64) : int64 => k == 0l ? t.ds_l0 : (k == 1l ? t.ds_l1 : t.ds_l2)

//! whether a deepstack tap of `t` sits at or past its block count, a tap the block loop never writes
def qwen3v_tap_unreached(t : Qwen3vTower) : bool {
    for (k in range64(t.n_deepstack)) {
        return true if (qwen3v_tap_layer(t, k) >= t.n_layer)
    }
    return false
}

//! the GPU tower would serve this encode on the file's planes - the lane policy's clause: with it false the policy's default is the q8 image
def qwen3v_gpu_exact_serves() : bool => gpu_exact_serves(g_q3v_seat)

def private q3v_serve_q8() : bool => lane_serves_q8(g_q3v_q8_pin, !(qwen3v_gpu_exact_serves() || float_batch_override_active()))

//! Pin the qwen3v tower's block-GEMM format for subsequent loads: q8 (the CPU serving default)
//! vs the file's own planes (the parity rail). Each lane is its own prepared image.
//! ``reset_qwen3v_q8`` returns to the policy default.
def set_qwen3v_q8(on : bool) {
    g_q3v_q8_pin = lane_pin(on)
}

def reset_qwen3v_q8() {
    g_q3v_q8_pin = GemmLane.unset
}

//! Would the next load serve the block GEMMs as q8 — the pin when set, the policy otherwise.
def qwen3v_serves_q8() : bool => q3v_serve_q8()


def private q3v_tag() : string => q3v_serve_q8() ? QWEN3V_TAG_Q8 : QWEN3V_TAG

// the lane changes what a load mints and serves, so the load says which and why
def private q3v_announce_lane() {
    to_log(LOG_INFO, "dasLLAMA qwen3v: block GEMM lane {q3v_serve_q8() ? "q8" : "exact planes"} - {lane_why(g_q3v_seat, g_q3v_q8_pin != GemmLane.unset)}\n")
}

// the block GEMM tensors in QWEN3V_GEMM_* order; every per-GEMM list follows it
let private Q3V_BLK_GEMM_NAMES <- [ "attn_qkv", "attn_out", "ffn_up", "ffn_down" ]

def private q3v_gemm_sizes(d, ff : int64) : array<int64> => <- [ 3l * d * d, d * d, d * ff, ff * d ]

def private q3v_verify_tensors(m : GGUFMeta; t : Qwen3vTower; gemm_sizes : array<int64>) {
    let d = t.n_embd
    gguf_expect_elems(m, "v.patch_embd.weight", t.patch_dim * d, "dasLLAMA qwen3v")
    gguf_expect_elems(m, "v.patch_embd.weight.1", t.patch_dim * d, "dasLLAMA qwen3v")
    gguf_expect_elems(m, "v.patch_embd.bias", d, "dasLLAMA qwen3v")
    gguf_expect_elems(m, "v.post_ln.weight", d, "dasLLAMA qwen3v")
    gguf_expect_elems(m, "v.post_ln.bias", d, "dasLLAMA qwen3v")
    gguf_expect_elems(m, "mm.0.weight", 16l * d * d, "dasLLAMA qwen3v")
    gguf_expect_elems(m, "mm.0.bias", 4l * d, "dasLLAMA qwen3v")
    gguf_expect_elems(m, "mm.2.weight", 4l * d * t.proj_dim, "dasLLAMA qwen3v")
    gguf_expect_elems(m, "mm.2.bias", t.proj_dim, "dasLLAMA qwen3v")
    for (k in range64(t.n_deepstack)) {
        let dl = qwen3v_tap_layer(t, k)
        let p = "v.deepstack.{dl}"
        gguf_expect_elems(m, "{p}.norm.weight", 4l * d, "dasLLAMA qwen3v")
        gguf_expect_elems(m, "{p}.norm.bias", 4l * d, "dasLLAMA qwen3v")
        gguf_expect_elems(m, "{p}.fc1.weight", 16l * d * d, "dasLLAMA qwen3v")
        gguf_expect_elems(m, "{p}.fc1.bias", 4l * d, "dasLLAMA qwen3v")
        gguf_expect_elems(m, "{p}.fc2.weight", 4l * d * t.proj_dim, "dasLLAMA qwen3v")
        gguf_expect_elems(m, "{p}.fc2.bias", t.proj_dim, "dasLLAMA qwen3v")
        let fc1_type = gguf_tensor_type(m, "{p}.fc1.weight")
        if ((fc1_type == GGML_TYPE_BF16) != t.mm_bf16) {
            panic("dasLLAMA qwen3v: '{p}.fc1.weight' ({fc1_type}) is not the element type of mm.0.weight ({t.mm_bf16 ? GGML_TYPE_BF16 : GGML_TYPE_F32}) - mixed merger types are not supported")
        }
    }
    let biases <- [ 3l * d, d, t.n_ff, d ]
    for (l in range64(t.n_layer)) {
        let p = "v.blk.{l}"
        gguf_expect_elems(m, "{p}.ln1.weight", d, "dasLLAMA qwen3v")
        gguf_expect_elems(m, "{p}.ln1.bias", d, "dasLLAMA qwen3v")
        gguf_expect_elems(m, "{p}.ln2.weight", d, "dasLLAMA qwen3v")
        gguf_expect_elems(m, "{p}.ln2.bias", d, "dasLLAMA qwen3v")
        for (g in range64(QWEN3V_GEMMS)) {
            let name = "{p}.{Q3V_BLK_GEMM_NAMES[g]}.weight"
            gguf_expect_elems(m, name, gemm_sizes[g], "dasLLAMA qwen3v")
            gguf_expect_elems(m, "{p}.{Q3V_BLK_GEMM_NAMES[g]}.bias", biases[g], "dasLLAMA qwen3v")
            if ((gguf_tensor_type(m, name) == GGML_TYPE_BF16) != t.blk_bf16) {
                panic("dasLLAMA qwen3v: '{name}' ({gguf_tensor_type(m, name)}) is not the element type of v.blk.0.attn_qkv.weight ({t.blk_bf16 ? GGML_TYPE_BF16 : GGML_TYPE_F32}) - mixed block GEMM types are not supported")
            }
        }
    }
}

//! `n` elements of an exact-lane GEMM at the cursor of its plane: `wblob`'s on the halfword lane (`half`), else `blob`'s
def private q3v_gemm_at(half : bool; var off : int64&; var woff : int64&; n : int64) : int64 {
    if (half) {
        let at = woff
        woff += n
        return at
    }
    let at = off
    off += n
    return at
}

def private q3v_layout(var t : Qwen3vTower; half : bool; var off : int64&; var woff : int64&; var qo : int64&) {
    let d = t.n_embd
    let ffs = t.ff_pad   // the served FFN width, BOTH lanes: %64 fits Metal tiles, %32 quantizes
    t.patch_w = off; off += t.patch_dim * d
    t.patch_b = off; off += d
    t.pos_w = off; off += t.pos_side * t.pos_side * d
    t.post_ln_w = off; off += d
    t.post_ln_b = off; off += d
    t.mm0_w = q3v_gemm_at(half, off, woff, 16l * d * d)   // merger/tap GEMMs stage on the blocks' exact plane
    t.mm0_b = off; off += 4l * d
    t.mm2_w = q3v_gemm_at(half, off, woff, 4l * d * t.proj_dim)
    t.mm2_b = off; off += t.proj_dim
    t.layer_f_stride = 4l * d + 3l * d + d + t.ff_pad + d   // the up-bias slot is ff_pad both lanes (zero tail)
    t.layer_f = off; off += t.n_layer * t.layer_f_stride
    t.layer_w_stride = 4l * d * d + 2l * d * ffs
    if (t.q8) {
        t.layer_w = qo
        qo += t.n_layer * t.layer_w_stride
    } else {
        t.layer_w = q3v_gemm_at(half, off, woff, t.n_layer * t.layer_w_stride)
    }
    if (t.n_deepstack > 0l) {
        t.ds_f_stride = 12l * d + t.proj_dim
        t.ds_f = off; off += t.n_deepstack * t.ds_f_stride
        t.ds_w_stride = 16l * d * d + 4l * d * t.proj_dim
        t.ds_w = q3v_gemm_at(half, off, woff, t.n_deepstack * t.ds_w_stride)
    }
}

// gemm_sizes here are the SERVED sizes (the q8 lane's FFN pair at ff_pad); the file expectations
// were checked with the file's own sizes in q3v_verify_tensors
[mint_only(root = true, description = "this mints qwen3v's block planes off the file")]
def private q3v_read_planes(m : GGUFMeta; bytes : array<uint8> | #; var st : Qwen3vStaging; gemm_sizes : array<int64>; half : bool) {
    let d = st.t.n_embd
    let ff = st.t.n_ff
    let rep = st.t.q8 && tower_repack_backend()   //! each block GEMM laid once in the CPU backend's interleave
    var wscratch : array<float>   // the q8 transcode's f32 staging, one GEMM at a time
    var rowscratch : array<float>   // the down GEMM's unpadded file rows ahead of the expand
    tower_read_conv_pair_folded(m, bytes, "v.patch_embd.weight", st.blob, st.t.patch_w, st.t.patch_dim * d)
    gguf_read_tensor_f32(m, bytes, "v.patch_embd.bias", st.blob, st.t.patch_b, d)
    gguf_read_tensor_f32(m, bytes, "v.position_embd.weight", st.blob, st.t.pos_w, st.t.pos_side * st.t.pos_side * d)
    gguf_read_tensor_f32(m, bytes, "v.post_ln.weight", st.blob, st.t.post_ln_w, d)
    gguf_read_tensor_f32(m, bytes, "v.post_ln.bias", st.blob, st.t.post_ln_b, d)
    q3v_read_gemm(m, bytes, "mm.0.weight", st, half, st.t.mm0_w, 16l * d * d)
    gguf_read_tensor_f32(m, bytes, "mm.0.bias", st.blob, st.t.mm0_b, 4l * d)
    q3v_read_gemm(m, bytes, "mm.2.weight", st, half, st.t.mm2_w, 4l * d * st.t.proj_dim)
    gguf_read_tensor_f32(m, bytes, "mm.2.bias", st.blob, st.t.mm2_b, st.t.proj_dim)
    for (k in range64(st.t.n_deepstack)) {
        let dl = qwen3v_tap_layer(st.t, k)
        let p = "v.deepstack.{dl}"
        var dfo = st.t.ds_f + k * st.t.ds_f_stride
        gguf_read_tensor_f32(m, bytes, "{p}.norm.weight", st.blob, dfo, 4l * d); dfo += 4l * d
        gguf_read_tensor_f32(m, bytes, "{p}.norm.bias", st.blob, dfo, 4l * d); dfo += 4l * d
        gguf_read_tensor_f32(m, bytes, "{p}.fc1.bias", st.blob, dfo, 4l * d); dfo += 4l * d
        gguf_read_tensor_f32(m, bytes, "{p}.fc2.bias", st.blob, dfo, st.t.proj_dim)
        let dwo = st.t.ds_w + k * st.t.ds_w_stride
        q3v_read_gemm(m, bytes, "{p}.fc1.weight", st, half, dwo, 16l * d * d)
        q3v_read_gemm(m, bytes, "{p}.fc2.weight", st, half, dwo + 16l * d * d, 4l * d * st.t.proj_dim)
    }
    for (l in range64(st.t.n_layer)) {
        let p = "v.blk.{l}"
        var fo = st.t.layer_f + l * st.t.layer_f_stride
        gguf_read_tensor_f32(m, bytes, "{p}.ln1.weight", st.blob, fo, d); fo += d
        gguf_read_tensor_f32(m, bytes, "{p}.ln1.bias", st.blob, fo, d); fo += d
        gguf_read_tensor_f32(m, bytes, "{p}.ln2.weight", st.blob, fo, d); fo += d
        gguf_read_tensor_f32(m, bytes, "{p}.ln2.bias", st.blob, fo, d); fo += d
        gguf_read_tensor_f32(m, bytes, "{p}.attn_qkv.bias", st.blob, fo, 3l * d); fo += 3l * d
        gguf_read_tensor_f32(m, bytes, "{p}.attn_out.bias", st.blob, fo, d); fo += d
        gguf_read_tensor_f32(m, bytes, "{p}.ffn_up.bias", st.blob, fo, ff)
        tower_zero_span(st.blob, fo + ff, st.t.ff_pad - ff)   // the padded up bias: zero tail
        fo += st.t.ff_pad
        gguf_read_tensor_f32(m, bytes, "{p}.ffn_down.bias", st.blob, fo, d)
        var wo = st.t.layer_w + l * st.t.layer_w_stride
        for (g in range64(QWEN3V_GEMMS)) {
            let wname = "{p}.{Q3V_BLK_GEMM_NAMES[g]}.weight"
            if (half) {
                q3v_put_halves(m, bytes, wname, st, g, wo, gemm_sizes[g])
            } elif (!st.t.q8) {
                q3v_stage_gemm_f32(m, bytes, wname, st.t, g, st.blob, rowscratch, wo, gemm_sizes[g])
            } elif (g == QWEN3V_GEMM_UP) {
                tower_stage_q8_zero_rows(m, bytes, wname, st.qblob, st.qscales, wscratch, wo, ff, st.t.ff_pad, d, rep, "dasLLAMA qwen3v q8")
            } elif (g == QWEN3V_GEMM_DOWN) {
                tower_stage_q8_pad_cols(m, bytes, wname, st.qblob, st.qscales, wscratch, rowscratch, wo, d, ff, st.t.ff_pad, rep, "dasLLAMA qwen3v q8")
            } else {
                tower_read_gemm_q8_laid(m, bytes, wname, st.qblob, st.qscales, wscratch, wo, d, gemm_sizes[g], rep, "dasLLAMA qwen3v q8")
            }
            wo += gemm_sizes[g]
        }
    }
    delete wscratch
    delete rowscratch
}

//! exact-lane block GEMM `g` (`name`) as f32 into `dst` at `wo`, the FFN pair at its padded width
def private q3v_stage_gemm_f32(m : GGUFMeta; bytes : array<uint8> | #; name : string; t : Qwen3vTower; g : int64; var dst : array<float>;
                               @scratch var rowscratch : array<float>; wo, n : int64) {
    if (g == QWEN3V_GEMM_UP) {
        tower_stage_f32_zero_rows(m, bytes, name, dst, wo, t.n_ff, t.ff_pad, t.n_embd)
    } elif (g == QWEN3V_GEMM_DOWN) {
        tower_stage_f32_pad_cols(m, bytes, name, dst, rowscratch, wo, t.n_embd, t.n_ff, t.ff_pad)
    } else {
        gguf_read_tensor_f32(m, bytes, name, dst, wo, n)
    }
}

//! exact-lane block GEMM `g` (`name`, `n` served elements) as the file's halfwords into `wblob` at `wo`, the FFN pair at its
//! padded width (`tower_put_halves`)
[mint_only(root = true, description = "this mints a qwen3v exact-lane GEMM as the file's halfwords")]
def private q3v_put_halves(m : GGUFMeta; bytes : array<uint8> | #; name : string; var st : Qwen3vStaging; g, wo, n : int64) {
    let d = st.t.n_embd
    if (g == QWEN3V_GEMM_UP) {
        tower_put_halves(m, bytes, name, st.wblob, wo, st.t.n_ff, d, st.t.ff_pad, d, st.t.blk_bf16)
    } elif (g == QWEN3V_GEMM_DOWN) {
        tower_put_halves(m, bytes, name, st.wblob, wo, d, st.t.n_ff, d, st.t.ff_pad, st.t.blk_bf16)
    } else {
        tower_put_halves(m, bytes, name, st.wblob, wo, 1l, n, 1l, n, st.t.blk_bf16)
    }
}

//! an exact-lane merger or tap GEMM `name` (`n` elements) onto its plane at `wo`: the file's halfwords into `wblob` on the halfword lane, else f32 in `blob`
[mint_only(root = true, description = "this mints a qwen3v merger or tap GEMM onto its plane")]
def private q3v_read_gemm(m : GGUFMeta; bytes : array<uint8> | #; name : string; var st : Qwen3vStaging; half : bool; wo, n : int64) {
    if (half) {
        tower_put_halves(m, bytes, name, st.wblob, wo, 1l, n, 1l, n, st.t.blk_bf16)
    } else {
        gguf_read_tensor_f32(m, bytes, name, st.blob, wo, n)
    }
}

// collect the deepstack tap layers from the TENSOR list, never the metadata (is_deepstack_layers
// flags are converter boilerplate on the Omni file, which carries zero merger tensors)
def private q3v_scan_deepstack(m : GGUFMeta; var t : Qwen3vTower; path : string) {
    t.ds_l0 = -1l
    t.ds_l1 = -1l
    t.ds_l2 = -1l
    for (l in range64(t.n_layer)) {
        if (gguf_find_tensor(m, "v.deepstack.{l}.fc1.weight") >= 0) {
            if (t.n_deepstack >= 3l) {
                panic("dasLLAMA qwen3v: '{path}' carries more than three deepstack taps - not served")
            }
            if (t.n_deepstack == 0l) {
                t.ds_l0 = l
            } elif (t.n_deepstack == 1l) {
                t.ds_l1 = l
            } else {
                t.ds_l2 = l
            }
            t.n_deepstack ++
        }
    }
}

//! Read the tower off an mmproj gguf into owned staging arrays — the mint side of the image
//! rail. No staged-size cap: the Omni mmproj (2.1 GB, both towers in one file) already stages
//! its audio half the same way; the streaming mint is followup_general #24's item.
def stage_qwen3v_tower(path : string) : Qwen3vStaging {
    q3v_announce_lane()   // the lane decides what this stage MINTS - announce on every entry
    var st = Qwen3vStaging()
    st.t.q8 = q3v_serve_q8()
    let f = fopen(path, "rb")
    if (f == null) {
        panic("dasLLAMA: cannot open mmproj gguf '{path}'")
    }
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        // the Omni converter scopes the key under vision; the dense Qwen3-VL one does not
        let proj_key = gguf_has(m, "clip.vision.projector_type") ? "clip.vision.projector_type" : "clip.projector_type"
        let proj = gguf_str(m, bytes, proj_key)
        if (proj != "qwen3vl_merger") {
            panic("dasLLAMA: mmproj projector '{proj}' is not qwen3vl_merger")
        }
        st.t.patch = gguf_int(m, bytes, "clip.vision.patch_size")
        st.t.patch_dim = st.t.patch * st.t.patch * 3l
        st.t.n_embd = gguf_int(m, bytes, "clip.vision.embedding_length")
        st.t.n_layer = gguf_int(m, bytes, "clip.vision.block_count")
        st.t.n_head = gguf_int(m, bytes, "clip.vision.attention.head_count")
        st.t.n_ff = gguf_int(m, bytes, "clip.vision.feed_forward_length")
        st.t.proj_dim = gguf_int(m, bytes, "clip.vision.projection_dim")
        st.t.eps = gguf_f32(m, bytes, "clip.vision.attention.layer_norm_epsilon")
        st.t.merge = 2l
        if (gguf_has(m, "clip.vision.spatial_merge_size")) {
            st.t.merge = gguf_int(m, bytes, "clip.vision.spatial_merge_size")
        }
        let d = st.t.n_embd
        if (d <= 0l || st.t.n_head <= 0l || d % st.t.n_head != 0l || (d / st.t.n_head) % 4l != 0l) {
            panic("dasLLAMA qwen3v: embedding_length {d} / head_count {st.t.n_head} - the head width must be a positive multiple of 4 (two vision-rope ladders of pairs)")
        }
        if (st.t.merge != 2l) {
            panic("dasLLAMA qwen3v: spatial_merge_size {st.t.merge} - only the 2x2 merger is implemented")
        }
        q3v_scan_deepstack(m, st.t, path)
        let pos_ti = gguf_find_tensor(m, "v.position_embd.weight")
        if (pos_ti < 0) {
            panic("dasLLAMA qwen3v: mmproj is missing tensor 'v.position_embd.weight'")
        }
        let pos_rows = m.tensors[pos_ti].n_elem / d
        st.t.pos_side = 0l
        for (side in range64(1l, 257l)) {
            if (side * side == pos_rows) {
                st.t.pos_side = side
            }
        }
        if (st.t.pos_side == 0l) {
            panic("dasLLAMA qwen3v: 'v.position_embd.weight' has {pos_rows} rows - not a square grid")
        }
        st.t.blk_bf16 = gguf_tensor_type(m, "v.blk.0.attn_qkv.weight") == GGML_TYPE_BF16
        st.t.mm_bf16 = gguf_tensor_type(m, "mm.0.weight") == GGML_TYPE_BF16
        st.t.ff_pad = (st.t.n_ff + 63l) / 64l * 64l   // %64 fits future GPU tiles, %32 quantizes
        let file_sizes <- q3v_gemm_sizes(d, st.t.n_ff)
        q3v_verify_tensors(m, st.t, file_sizes)
        let serve_sizes <- q3v_gemm_sizes(d, st.t.ff_pad)   // both lanes pad the FFN pair
        let half = (!st.t.q8 && tower_exact_halves(tower_staging_dev(), "qwen3v") && (!st.t.blk_bf16 || st.t.n_deepstack == 0l)
            && q3v_gemm_types_uniform(m, st.t, st.t.blk_bf16 ? GGML_TYPE_BF16 : GGML_TYPE_F16))
        var off = 0l
        var woff = 0l
        var qo = 0l
        q3v_layout(st.t, half, off, woff, qo)
        st.blob |> reserve_resize(off)
        st.wblob |> reserve_resize(woff)
        st.qblob |> reserve_resize(qo)
        st.qscales |> reserve_resize(qo / 32l)
        q3v_read_planes(m, bytes, st, serve_sizes, half)
        tower_stage_scales_src(st.qscales, st.qscales16)
    }
    fclose(f)
    return <- st
}

// every GEMM tensor the halfword twin route serves: the block set at every layer, the merger
// pair, and each deepstack tap's fc1/fc2. A sample of two would let a mixed file bake a twin
// the route reads as one type.
[arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane")]
def private q3v_gemm_types_uniform(m : GGUFMeta; t : Qwen3vTower; gt : int) : bool {
    if (gguf_tensor_type(m, "mm.0.weight") != gt || gguf_tensor_type(m, "mm.2.weight") != gt) {
        return false
    }
    for (k in range64(t.n_deepstack)) {
        let p = "v.deepstack.{qwen3v_tap_layer(t, k)}"
        if (gguf_tensor_type(m, "{p}.fc1.weight") != gt || gguf_tensor_type(m, "{p}.fc2.weight") != gt) {
            return false
        }
    }
    for (l in range64(t.n_layer)) {
        for (nm in Q3V_BLK_GEMM_NAMES) {
            if (gguf_tensor_type(m, "v.blk.{l}.{nm}.weight") != gt) {
                return false
            }
        }
    }
    return true
}

//! Load the qwen3v tower, image-backed (`dasllama_gemma4v`'s load shape: a prepared `.dlim`
//! maps and every plane borrows; missing or stale, one is minted from the source mmproj).
def load_qwen3v_tower(path : string) : Qwen3vTower {
    // a .dlim named directly: no mmproj to regenerate from, so a wrong identity panics; the lane is
    // the file's (its baked tag), not the pin's - a served tower reads its q8 flag from the meta
    let tag = image_path_lane(path, q3v_tag(), QWEN3V_TAG)
    if (path |> ends_with(".dlim")) {
        // a named image serves the lane it was BAKED with, so the policy has no say here
        to_log(LOG_INFO, "dasLLAMA qwen3v: block GEMM lane {tag == QWEN3V_TAG_Q8 ? "q8" : "f32 planes"} - the named image's baked tag\n")
    } else {
        q3v_announce_lane()
    }
    let dev = tower_load_dev(g_qwen3v_flavor, tag == QWEN3V_TAG_Q8, path)
    if (dev != TowerDev.none) {
        return <- load_staged_image_src(path, tag, "qwen3v-tower", "source mmproj gguf", type<Qwen3vTower>, dev, g_qwen3v_flavor.bake, QWEN3V_DEV_CONSUMED) {
            return <- stage_qwen3v_tower(path)
        }
    }
    return <- load_staged_image(path, tag, "qwen3v-tower", "source mmproj gguf", type<Qwen3vTower>, $ {
        return <- stage_qwen3v_tower(path)
    }, $ [unused_argument(t)] (t : Qwen3vTower) => true, $(t : Qwen3vTower; src : string) {
        q3v_check_planes(t, src)
    })
}

//! A GPU driver's qwen3v flavor (`#tower-dev-block`): the backend whose image it mints, whether its chain serves a lane, and
//! the bake that writes the driver's device block off the image's planes and the GEMMs' source form (`TowerSrc`)
[tower_flavor(family = "qwen3v", model = "Qwen3vTower")]
struct Qwen3vFlavor {}

let private QWEN3V_DEV_CONSUMED <- ["qblob", "qscales16"]   //! the planes a qwen3v bake converts: a GPU flavor carries their device forms instead

//! Mint a served tower from a staged read WITHOUT touching disk — the off-rail control for suites.
//! `dev` names the GPU flavor (the staging read under `with_tower_dev_staging(dev)`), `none` the CPU image (`tower_mint_flavor_src`).
def mint_qwen3v_tower(var st : Qwen3vStaging; var out : Qwen3vTower; dev : TowerDev = TowerDev.none) {
    tower_mint_flavor_src(st, out, st.t.q8 ? QWEN3V_TAG_Q8 : QWEN3V_TAG, "qwen3v-tower", dev, g_qwen3v_flavor, QWEN3V_DEV_CONSUMED)
}

// the bind walk skips a missing section silently, so the flag=>plane invariant must be checked
// once the carrier is live, or the kernel derefs null
def private q3v_check_planes(t : Qwen3vTower; src : string) {
    if (t.q8 && (t.dev_backend == TowerDev.none ? empty(t.qblob) || empty(t.qscales) : empty(t.dev))) {
        panic("dasLLAMA qwen3v: '{src}' declares q8 block GEMMs but carries no {t.dev_backend == TowerDev.none ? "qblob/qscales sections" : "device block"} - the image is corrupt or hand-edited")
    }
}

// the (h, w) walk order after the spatial merge: 2×2 partners adjacent, groups row-major -
// the positions fill and the merge permute follow the same walk
def q3v_reorder_src(r, pw : int64) : int64 {
    let g = r / 4l
    let sub = r % 4l
    let gcols = pw / 2l
    let sy = (g / gcols) * 2l + sub / 2l
    let sx = (g % gcols) * 2l + sub % 2l
    return sy * pw + sx
}

// the rope tables + positions for a pw × ph patch grid, rebuilt only when the grid changes
def private q3v_rope_tables(t : Qwen3vTower; var s : Qwen3vState; pw, ph : int64) {
    if (s.grid_w == pw && s.grid_h == ph) {
        return
    }
    let npos = pw * ph
    let hd = t.n_embd / t.n_head
    if (long_length(s.pos2) < npos) {   // inline: PERF026 can't see @scratch through reserve_resize
        s.pos2 |> reserve(npos)
        s.pos2 |> resize(npos)
    }
    let pwi = int(pw)
    for (r in range64(npos)) {
        let src = int(q3v_reorder_src(r, pw))
        s.pos2[r] = int2(src / pwi, src % pwi)
    }
    build_rope_tabs_vision(s.cos_t, s.sin_t, QWEN3V_ROPE_THETA, s.pos2, npos, hd)
    s.grid_w = pw
    s.grid_h = ph
}

//! One block's offsets (elements): the f32 rows in ``blob``, the four GEMM regions in the
//! block GEMM plane (QWEN3V_GEMM_* order).
struct Qwen3vBlockOffs {
    ln1_w : int64; ln1_b : int64
    ln2_w : int64; ln2_b : int64
    qkv_b : int64
    out_b : int64
    up_b : int64
    down_b : int64
    w : int64[4]
}

def qwen3v_block_offs(t : Qwen3vTower; l : int64) : Qwen3vBlockOffs {
    let d = t.n_embd
    let fo = t.layer_f + l * t.layer_f_stride
    var o = Qwen3vBlockOffs(ln1_w = fo, ln1_b = fo + d, ln2_w = fo + 2l * d, ln2_b = fo + 3l * d,
        qkv_b = fo + 4l * d, out_b = fo + 7l * d, up_b = fo + 8l * d, down_b = fo + 8l * d + t.ff_pad)
    let sizes <- q3v_gemm_sizes(d, t.ff_pad)   // the SERVED sizes — the FFN pair pads both lanes
    var at = t.layer_w + l * t.layer_w_stride
    for (g in range64(QWEN3V_GEMMS)) {
        o.w[g] = at
        at += sizes[g]
    }
    return o
}

//! the block's q8 GEMM regions in GEMM order (the fused qkv rows one region) - the site order both tower drivers read
def qwen3v_block_regions(t : Qwen3vTower; l : int64; var out : Q8Region[int(QWEN3V_GEMMS)]) {
    let d = t.n_embd
    let o = qwen3v_block_offs(t, l)
    out[QWEN3V_GEMM_QKV] = Q8Region(woff = o.w[QWEN3V_GEMM_QKV], n = d, rows = 3l * d)
    out[QWEN3V_GEMM_O] = Q8Region(woff = o.w[QWEN3V_GEMM_O], n = d, rows = d)
    out[QWEN3V_GEMM_UP] = Q8Region(woff = o.w[QWEN3V_GEMM_UP], n = d, rows = t.ff_pad)
    out[QWEN3V_GEMM_DOWN] = Q8Region(woff = o.w[QWEN3V_GEMM_DOWN], n = t.ff_pad, rows = d)
}

//! every block's q8 GEMM regions in GEMM order, the whole tower - the list both tower drivers gather
def qwen3v_all_regions(t : Qwen3vTower) : array<Q8Region> {
    var @exact_size regions : array<Q8Region>
    regions |> reserve(t.n_layer * QWEN3V_GEMMS)
    var recs : Q8Region[int(QWEN3V_GEMMS)]
    for (l in range64(t.n_layer)) {
        qwen3v_block_regions(t, l, recs)
        regions |> push_from(recs)
    }
    return <- regions
}

// one block GEMM on the lane the load picked: requant + the q8q8 batch kernel when q8, the
// file's bf16/f32 plane otherwise
def private q3v_gemm_blk(var y : array<float>; t : Qwen3vTower; var s : Qwen3vState; off : int64;
                         x : array<float>; n, d_out, npos : int64) {
    if (t.q8) {
        requant_rows_q8_sized(x, n, npos, s.xqi, s.xsi)
        matmul_q8q8_batch(y, t.qblob, t.qscales, off, s.xqi, s.xsi, n, d_out, npos)
    } else {
        mm_plane_b(y, false, t.wblob, t.blob, off, x, n, d_out, npos)   // exact lane = f32 in blob
    }
}

// split the fused qkv rows [npos × 3d] into contiguous q/k/v [npos × d]
def private q3v_split_qkv(var s : Qwen3vState; d, npos : int64) {
    unsafe {
        let src = addr<float const?>(s.qkv[0])
        var qp = addr(s.qq[0])
        var kp = addr(s.kk[0])
        var vp = addr(s.vv[0])
        for (r in range64(npos)) {
            let row = src + r * 3l * d
            for (i in range64(d)) {
                qp[r * d + i] = row[i]
                kp[r * d + i] = row[d + i]
                vp[r * d + i] = row[2l * d + i]
            }
        }
    }
}

// one pre-LN block over the residual stream s.x (npos rows)
def private q3v_block(t : Qwen3vTower; var s : Qwen3vState; l, npos : int64) {
    let d = t.n_embd
    let ff = t.ff_pad   // the served FFN width — the pad lanes are zero by construction
    let hd = d / t.n_head
    let o = qwen3v_block_offs(t, l)
    var tp = ref_time_ticks()
    layernorm_batch(s.xb, s.x, t.blob, o.ln1_w, o.ln1_b, d, npos, t.eps)
    asr_prof_add("q3v.norm", tp)
    tp = ref_time_ticks()
    q3v_gemm_blk(s.qkv, t, s, o.w[QWEN3V_GEMM_QKV], s.xb, d, 3l * d, npos)
    add_bias_rows(s.qkv, t.blob, o.qkv_b, 3l * d, npos)
    asr_prof_add("q3v.attn_mm", tp)
    tp = ref_time_ticks()
    q3v_split_qkv(s, d, npos)
    rope_neox_tab_rows(s.qq, npos, t.n_head, hd, s.cos_t, s.sin_t)
    rope_neox_tab_rows(s.kk, npos, t.n_head, hd, s.cos_t, s.sin_t)
    asr_prof_add("q3v.qkv_rope", tp)
    tp = ref_time_ticks()
    attention_bidir(s.xb2, s.qq, s.kk, s.vv, s.hp, s.att, npos, d, t.n_head, 1.0 / sqrt(float(hd)))
    asr_prof_add("q3v.attn_core", tp)
    tp = ref_time_ticks()
    q3v_gemm_blk(s.xb, t, s, o.w[QWEN3V_GEMM_O], s.xb2, d, d, npos)
    add_bias_rows(s.xb, t.blob, o.out_b, d, npos)
    add_inplace_rows(s.x, s.xb, npos * d)
    asr_prof_add("q3v.attn_mm", tp)
    tp = ref_time_ticks()
    layernorm_batch(s.xb, s.x, t.blob, o.ln2_w, o.ln2_b, d, npos, t.eps)
    asr_prof_add("q3v.norm", tp)
    tp = ref_time_ticks()
    q3v_gemm_blk(s.hu, t, s, o.w[QWEN3V_GEMM_UP], s.xb, d, ff, npos)
    add_bias_rows(s.hu, t.blob, o.up_b, ff, npos)
    gelu_tanh_lut_batch(s.hu, ff, npos)
    q3v_gemm_blk(s.xb, t, s, o.w[QWEN3V_GEMM_DOWN], s.hu, ff, d, npos)
    add_bias_rows(s.xb, t.blob, o.down_b, d, npos)
    add_inplace_rows(s.x, s.xb, npos * d)
    asr_prof_add("q3v.ffn", tp)
}

//! Bilinear resize of a channel-inner grid [sh×sw rows × d] to [dh×dw rows × d] with the corners aligned: output sample i
//! of a row reads source x = i / scale_x, scale_x = (dw - 1) / (sw - 1), so the first and the last land on the source's own. Single
//! precision throughout: the scale a float, a coordinate the index divided by it, the four neighbours one summed expression.
def interpolate_grid_bilinear_corners(@scratch @exact_size var out : array<float>; src : PlaneF; src_off : int64;
                                      sw, sh, dw, dh, d : int64) {
    if (long_length(out) < dw * dh * d) {
        out |> reserve(dw * dh * d)
        out |> resize(dw * dh * d)
    }
    let scale_x = dw > 1l && sw > 1l ? float(dw - 1l) / float(sw - 1l) : float(dw) / float(sw)
    let scale_y = dh > 1l && sh > 1l ? float(dh - 1l) / float(sh - 1l) : float(dh) / float(sh)
    unsafe {
        let sp = plane_at(src, src_off)
        var op = addr(out[0])
        maybe_parallel_for(0, int(dh), lanes_for_work(dw * dh * d * 8l, 0)) $(yb, ye) {
            unsafe {
                for (i1 in range64(int64(yb), int64(ye))) {
                    let y = float(i1) / scale_y
                    let y0 = clamp(int64(floor(y)), 0l, sh - 1l)
                    let y1 = clamp(int64(floor(y)) + 1l, 0l, sh - 1l)
                    let wy = clamp(y - float(y0), 0.0, 1.0)
                    for (i0 in range64(dw)) {
                        let x = float(i0) / scale_x
                        let x0 = clamp(int64(floor(x)), 0l, sw - 1l)
                        let x1 = clamp(int64(floor(x)) + 1l, 0l, sw - 1l)
                        let wx = clamp(x - float(x0), 0.0, 1.0)
                        let ra = sp + (y0 * sw + x0) * d
                        let rb = sp + (y0 * sw + x1) * d
                        let rc = sp + (y1 * sw + x0) * d
                        let rd = sp + (y1 * sw + x1) * d
                        var orow = op + (i1 * dw + i0) * d
                        for (c in range64(d)) {
                            orow[c] = ra[c] * (1.0 - wx) * (1.0 - wy) + rb[c] * wx * (1.0 - wy) + rc[c] * (1.0 - wx) * wy + rd[c] * wx * wy
                        }
                    }
                }
            }
        }
    }
}

//! the stem's column half, both routes: the CPU route's im2col, the pos table resized off-grid, and the block scratch on a CPU
//! image alone - a GPU image's chain reads the planes and the pos table, and the CPU chain refuses that image
def private q3v_stem_cols(t : Qwen3vTower; var s : Qwen3vState; planes : array<float>; w, h, pw, ph : int64; im2col : bool) : int64 {
    let d = t.n_embd
    let npos = im2col ? im2col_rgb_patches(planes, w, h, t.patch, s.x0) : pw * ph
    if (t.dev_backend == TowerDev.none) {
        ensure_length(s.xn, npos * d)
        ensure_length(s.x, npos * d)
        ensure_length(s.xb, npos * d)
        ensure_length(s.xb2, npos * d)
        ensure_length(s.qkv, npos * 3l * d)
        ensure_length(s.qq, npos * d)
        ensure_length(s.kk, npos * d)
        ensure_length(s.vv, npos * d)
        ensure_length(s.hu, npos * t.ff_pad)
        ensure_length(s.m0, (npos / 4l) * 4l * d)
    }
    if (pw != t.pos_side || ph != t.pos_side) {
        interpolate_grid_bilinear_corners(s.pos_rs, t.blob, t.pos_w, t.pos_side, t.pos_side, pw, ph, d)
    }
    return npos
}

//! Whether the last [[q3v_stem_cols]] left the position rows in ``s.pos_rs`` (grid off the
//! learned side) - the GPU stem reads them there; on-plane grids read ``t.pos_w`` directly.
def qwen3v_pos_resized(t : Qwen3vTower; s : Qwen3vState) : bool =>
    s.grid_w != t.pos_side || s.grid_h != t.pos_side

//! the stem's compute half, the CPU route: patch GEMM + the merge-walk assemble into s.x
def private q3v_stem_finish(t : Qwen3vTower; var s : Qwen3vState; npos, pw, ph : int64) {
    let d = t.n_embd
    mm_plane_b(s.xn, false, t.wblob, t.blob, t.patch_w, s.x0, t.patch_dim, d, npos)
    var pos_base = t.pos_w
    var from_plane = true
    if (pw != t.pos_side || ph != t.pos_side) {
        from_plane = false
        pos_base = 0l
    }
    unsafe {
        var xp = addr(s.x[0])
        let np = addr<float const?>(s.xn[0])
        let bp = plane_at(t.blob, t.patch_b)
        let pp = from_plane ? plane_at(t.blob, pos_base) : addr<float const?>(s.pos_rs[0])
        for (r in range64(npos)) {
            let src = q3v_reorder_src(r, pw)
            var row = xp + r * d
            let crow = np + src * d
            let prow = pp + src * d
            for (i in range64(d)) {
                row[i] = (crow[i] + bp[i]) + prow[i]
            }
        }
    }
}

//! The soft-token row width this tower emits: proj_dim, widened by the deepstack slices.
def qwen3v_row_width(t : Qwen3vTower) : int64 => t.proj_dim * (1l + t.n_deepstack)

// one deepstack tap merger over the tap layer's residual `x` (rows merge-adjacent, so the ×4
// reshape is flat): LayerNorm → fc1 → GELU → fc2 into the wide out at slice k+1
def private q3v_deepstack_tap(t : Qwen3vTower; var s : Qwen3vState; x : array<float>; k, npos : int64; var out : array<float>) {
    let d = t.n_embd
    let nout = npos / 4l
    let fo = t.ds_f + k * t.ds_f_stride
    let wo = t.ds_w + k * t.ds_w_stride
    layernorm_batch(s.ds_mid, x, t.blob, fo, fo + 4l * d, 4l * d, nout, t.eps)
    mm_plane_b(s.m0, false, t.wblob, t.blob, wo, s.ds_mid, 4l * d, 4l * d, nout)
    add_bias_rows(s.m0, t.blob, fo + 8l * d, 4l * d, nout)
    gelu_tanh_lut_batch(s.m0, 4l * d, nout)
    mm_plane_b(s.ds_slice, false, t.wblob, t.blob, wo + 16l * d * d, s.m0, 4l * d, t.proj_dim, nout)
    add_bias_rows(s.ds_slice, t.blob, fo + 12l * d, t.proj_dim, nout)
    q3v_scatter_slice(t, s.ds_slice, out, k + 1l, nout)
}

// copy a [nout × proj] slice (at `soff` in src) into the wide out rows at slice index `sl`
def private q3v_scatter_slice(t : Qwen3vTower; src : array<float>; var out : array<float>; sl, nout : int64; soff : int64 = 0l) {
    let w = qwen3v_row_width(t)
    unsafe {
        let sp = addr<float const?>(src[soff])
        var op = addr(out[0])
        for (r in range64(nout)) {
            copy_floats(op + r * w + sl * t.proj_dim, sp + r * t.proj_dim, t.proj_dim)
        }
    }
}

// the tail: post-LN, then the 2×2 merger MLP (rows are already merge-adjacent, so the ×4
// reshape is a flat reinterpretation) into out; returns nout
def private q3v_tail(t : Qwen3vTower; var s : Qwen3vState; npos : int64; @scratch var out : array<float>) : int64 {
    tower_cpu_refuse(t, "dasLLAMA qwen3v", "tail")
    let d = t.n_embd
    let nout = npos / 4l
    layernorm_batch(s.xb, s.x, t.blob, t.post_ln_w, t.post_ln_b, d, npos, t.eps)
    mm_plane_b(s.m0, false, t.wblob, t.blob, t.mm0_w, s.xb, 4l * d, 4l * d, nout)
    add_bias_rows(s.m0, t.blob, t.mm0_b, 4l * d, nout)
    gelu_tanh_lut_batch(s.m0, 4l * d, nout)
    ensure_length(out, nout * t.proj_dim)
    mm_plane_b(out, false, t.wblob, t.blob, t.mm2_w, s.m0, 4l * d, t.proj_dim, nout)
    add_bias_rows(out, t.blob, t.mm2_b, t.proj_dim, nout)
    return nout
}


//! Encode a letterboxed, normalized canvas (`vision_normalize(0.5, 0.5)` planes, w×h) into
//! `out` = [nout × qwen3v_row_width] soft tokens (deepstack: slice 0 = the main merger,
//! slice k+1 = tap k); returns nout = (w/32)×(h/32). Oracle fixtures skip the normalize.
[hot_path]
def qwen3v_encode(t : Qwen3vTower; var s : Qwen3vState; planes : array<float>; w, h : int64;
                  @scratch var out : array<float>) : int64 {
    let span = t.patch * t.merge
    if (w % span != 0l || h % span != 0l) {
        panic("dasLLAMA qwen3v: canvas {w}x{h} is not a multiple of the {span}px merged patch - letterbox first")
    }
    let pw = w / t.patch
    let ph = h / t.patch
    dispatch_phase_encode(pw * ph)
    var tp = ref_time_ticks()
    q3v_rope_tables(t, s, pw, ph)
    let chain = g_q3v_seat.set
    let npos = q3v_stem_cols(t, s, planes, w, h, pw, ph, !chain)
    asr_prof_add("q3v.stem", tp)
    let nds = t.n_deepstack
    if (nds > 0l) {
        ensure_length(out, (npos / 4l) * qwen3v_row_width(t))
        if (t.dev_backend == TowerDev.none) {   //! the CPU taps' LayerNorm rows
            ensure_length(s.ds_mid, (npos / 4l) * 4l * t.n_embd)
        }
        ensure_length(s.ds_slice, (npos / 4l) * t.proj_dim)
    }
    var gpu_served = false
    if (chain) {
        let nout4 = npos / 4l
        ensure_length(s.ds_slice, nout4 * t.proj_dim)
        if (nds > 0l) {
            ensure_length(s.ds_stash, nds * nout4 * t.proj_dim)
        }
        //! the driver reads the planes and s.pos_rs, never s.x
        gpu_served = invoke(g_q3v_gpu, t, s, planes, w, h, npos)
    }
    if (!gpu_served) {
        tower_cpu_refuse(t, "dasLLAMA qwen3v", "chain")
        tp = ref_time_ticks()
        if (chain) {
            im2col_rgb_patches(planes, w, h, t.patch, s.x0)
        }
        q3v_stem_finish(t, s, npos, pw, ph)
        asr_prof_add("q3v.stem", tp)
    }
    if (gpu_served) {
        let nout4 = npos / 4l
        if (nds > 0l) {
            for (k in range64(nds)) {
                q3v_scatter_slice(t, s.ds_stash, out, k + 1l, nout4, k * nout4 * t.proj_dim)
            }
            q3v_scatter_slice(t, s.ds_slice, out, 0l, nout4)
        } else {
            ensure_length(out, nout4 * t.proj_dim)
            unsafe {
                memcpy(addr(out[0]), addr(s.ds_slice[0]), nout4 * t.proj_dim * 4l)
            }
        }
        asr_prof_add("q3v.tail", tp)
        return nout4
    } else {
        for (l in range64(t.n_layer)) {
            q3v_block(t, s, l, npos)
            if (nds > 0l) {
                let k = qwen3v_tap_of(t, l)
                if (k >= 0l) {
                    q3v_deepstack_tap(t, s, s.x, k, npos, out)
                }
            }
        }
    }
    tp = ref_time_ticks()
    var nout = 0l
    if (nds > 0l) {
        nout = q3v_tail(t, s, npos, s.ds_slice)
        q3v_scatter_slice(t, s.ds_slice, out, 0l, nout)
    } else {
        nout = q3v_tail(t, s, npos, out)
    }
    asr_prof_add("q3v.tail", tp)
    return nout
}

//! The whole image path in one call: geometry → letterbox → normalize(0.5, 0.5) →
//! `qwen3v_encode` into `out` (returns nout). The token budget is the FAMILY's [8, 4096],
//! not the gemma-scoped DASLLAMA_VISION_* knobs.
def encode_image_(t : Qwen3vTower; var s : Qwen3vState; img : VisionImage; tag : string;
                  @scratch var out : array<float>) : int64 {
    if (img.width <= 0 || img.height <= 0) {
        panic("dasLLAMA qwen3v: encode_image_ got an empty image (decode failed?)")
    }
    let align = int(t.patch * t.merge)
    let target = vision_target_size(img.width, img.height, align, QWEN3V_MIN_TOKENS, QWEN3V_MAX_TOKENS)
    var inscope boxed <- vision_letterbox(img, target)
    maybe_dump_vision(boxed, tag)
    var inscope planes <- vision_normalize(boxed, 0.5, 0.5)
    return qwen3v_encode(t, s, planes, int64(target.x), int64(target.y), out)
}
