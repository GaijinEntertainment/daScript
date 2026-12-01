options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gemma4a shared public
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
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gguf
require dasllama/dasllama_convert   // cvt_f32_to_f16_sat: the f16 lane's halfwords
require dasllama/dasllama_plane public   // PlaneF — the borrowed weight planes; re-exported so requirers can delete an encoder
require dasllama/dasllama_asr_types public   // TranscribeSegment/AsrCaps — the shared ASR floor
require dasllama/dasllama_audio
require dasllama/dasllama_tower
require dasllama/dasllama_blocks   // embed_text_rows/eval_embd_ — the ASR turn drives the Gemma-4 decoder
require dasllama/dasllama_common   // apply_box_profile_runtime for the gemma4a-image identity
require dasllama/dasllama_image
require dasllama/dasllama_tower_image
require dasllama/dasllama_tower_flavor   // [tower_flavor]: the family's GPU flavor seat

// Gemma-4 E-series audio front end: the `gemma4a` Conformer encoder + the audio multimodal
// embedder, read straight from the bf16 audio mmproj GGUF (mmproj-gemma-4-E{2,4}B-it-bf16.gguf,
// no conversion). 12 blocks, audio d_model 1024, FFN 4096, 8 heads, 128 mel bins; projects into
// the text embedding (1536 E2B / 2560 E4B). Structure: subsample
// Conv2D ×2 (stride 2) + LayerNorm(channels)+ReLU + input proj -> per block { half-step macaron
// FFN (SiLU) · causal sliding-window (12) self-attn with sinusoidal RPE + softcap 50 · conv
// module (pw1 -> GLU -> causal depthwise k=5 -> RMSNorm -> SiLU -> pw2) · half-step macaron FFN }
// -> output proj -> RMSNorm -> mm input proj. fp32, correctness-first (encode runs once per clip,
// not the perf gate). 🔑 the conv/attn/ffn matmuls carry per-op activation-quant CALIBRATION
// ranges (input_max/min, output_max/min) — honored via clamp-in/clamp-out around each matmul.
// Oracle = llama-mtmd-cli greedy (--temp 0 --jinja), token-for-token.

let GEMMA4A_NORM_EPS = 1.0e-6      // fixed for this encoder, NOT the 1e-5 metadata value
let private G4A_N_FFT = 512l
let private G4A_WINDOW = 320l      // 20 ms frame (Hann), zero-padded to the 512 FFT
let private G4A_HOP = 160l
let private G4A_MEL_FLOOR = 0.001lf
let private G4A_CHUNK = 12l        // chunked local attention: chunk size
let private G4A_PAST = 12l         // max past horizon (window = self + 11 previous)
let private G4A_SOFTCAP = 50.0
let private G4A_RES_W = 0.5        // macaron half-step residual weight

//! Per-layer weight offsets into ``blob`` + the clamp ranges of the clamped matmuls.
struct G4aLayer {
    ff_norm : int64
    ff_up : int64; ff_down : int64; ff_post_norm : int64
    c_ff_up : Clamp; c_ff_down : Clamp
    attn_pre_norm : int64
    q : int64; k : int64; v : int64; o : int64
    c_q : Clamp; c_k : Clamp; c_v : Clamp; c_o : Clamp
    per_dim_scale : int64
    attn_k_rel : int64
    attn_post_norm : int64
    norm_conv : int64
    conv_pw1 : int64; conv_dw : int64; conv_norm : int64; conv_pw2 : int64
    c_pw1 : Clamp; c_pw2 : Clamp
    ff_norm_1 : int64
    ff_up_1 : int64; ff_down_1 : int64; ff_post_norm_1 : int64
    c_ff_up_1 : Clamp; c_ff_down_1 : Clamp
    ln2 : int64
}

//! Loaded gemma4a encoder: hparams, HTK mel filterbank + 512 Hann + DFT twiddles, all-fp32 weights
//! in one ``blob``, and the projector into the decoder embedding space (``proj_dim``).
struct Gemma4aEncoder {
    d_model : int64
    n_layer : int64
    n_head : int64
    n_ff : int64
    n_mel : int64
    d_head : int64
    proj_dim : int64
    sub_ch0 : int64    // conv0 out channels (= n_mel, 128)
    sub_ch1 : int64    // conv1 out channels (32)
    n_bins : int64     // n_fft/2 + 1 = 257
    eps : float = GEMMA4A_NORM_EPS
    // q8: the GEMM set transcodes to Q8_0 at read and the offset fields index qblob/qscales
    // instead of blob (the canary pattern); convs, norms, biases and the RPE table stay fp32
    q8 : bool
    gemm_f16 : bool    //! the exact pick's halfword lane: the GEMM set as f16 halfwords in ``wblob``, the offset fields indexing it
    filters : PlaneF = PlaneF()    // [n_mel × n_bins] HTK, no area norm
    hann : PlaneF = PlaneF()       // [512]: 320 Hann at the front, zeros to 512
    twiddles : PlaneF = PlaneF()   // DFT twiddle matrix [n_fft × (n_bins·2)]
    pos_emb : PlaneF = PlaneF()    // sinusoidal RPE table [13 × d_model]
    ones : PlaneF = PlaneF()       // [mid] weight for the final weightless RMSNorm; its length IS the encoder's own output width (gemma4a_mid_dim)
    blob : PlaneF = PlaneF()
    qblob : PlaneI8 = PlaneI8()
    qscales : PlaneF = PlaneF()
    wblob : PlaneU16 = PlaneU16()
    // subsample conv frontend + input projection
    c0_w : int64; norm0_w : int64
    c1_w : int64; norm1_w : int64
    inproj_w : int64
    // output projection + audio multimodal embedder
    outproj_w : int64; outproj_b : int64
    mmproj_w : int64
    layers : G4aLayerPlane = G4aLayerPlane()
    dev_backend : TowerDev    //! the GPU flavor whose device block the image carries (`#tower-dev-block`); `none` on the CPU image
    dev : PlaneU8 = PlaneU8()
    devplan : PlaneI64 = PlaneI64()
    image_map : void?         // non-null when the planes borrow a mapped .dlim (dasllama_image)
    image_bytes : uint64
}

// the per-layer offset table is a plane like any other; PlaneF covers the scalar element
// types, a POD-struct plane needs its own accessors
struct G4aLayerPlane {
    borrowed_plane : bool = true
    p : G4aLayer const? = null
    n : int64 = 0l
}

def length(pl : G4aLayerPlane) : int64 => pl.n

def operator [] (pl : G4aLayerPlane; i : int64) : G4aLayer {
    if (uint64(i) >= uint64(pl.n)) {
        panic("dasLLAMA gemma4a: layer {i} outside [0,{pl.n})")
    }
    return unsafe(pl.p[i])
}

def finalize(var pl : G4aLayerPlane) {
    pl.p = null
    pl.n = 0l
}

def plane_bind(var pl : G4aLayerPlane; base : uint8 const?; off, nbytes : int64) : bool {
    let esz = int64(typeinfo sizeof(type<G4aLayer>))
    if (nbytes % esz != 0l) {
        return false
    }
    unsafe {
        pl.p = reinterpret<G4aLayer const?>(base + off)
    }
    pl.n = nbytes / esz
    return true
}

// the encoder owns exactly one thing — its image backing. Every plane borrows.
def finalize(var t : Gemma4aEncoder) {
    if (t.image_map != null) {
        image_backing_release(t.image_map, t.image_bytes)
        t.image_map = null
        t.image_bytes = 0ul
    }
}

// the tripwire: serialize_image_meta(Gemma4aEncoder) covers 22 fields; image_map + image_bytes
// are deliberate skips (the nine planes and the layer table are sections, not meta).
let private GEMMA4A_META_FIELDS = 22 + 2

// every meta-carried Gemma4aEncoder field, explicitly, both directions (see dasllama_image)
def private serialize_image_meta(var arch : Archive; var t : Gemma4aEncoder) {
    verify(count_meta_fields(t) == GEMMA4A_META_FIELDS)   // grew Gemma4aEncoder? extend this list
    arch |> serialize_raw(t.d_model)
    arch |> serialize_raw(t.n_layer)
    arch |> serialize_raw(t.n_head)
    arch |> serialize_raw(t.n_ff)
    arch |> serialize_raw(t.n_mel)
    arch |> serialize_raw(t.d_head)
    arch |> serialize_raw(t.proj_dim)
    arch |> serialize_raw(t.sub_ch0)
    arch |> serialize_raw(t.sub_ch1)
    arch |> serialize_raw(t.n_bins)
    arch |> serialize_raw(t.eps)
    arch |> serialize_raw(t.q8)
    arch |> serialize_raw(t.gemm_f16)
    arch |> serialize_raw(t.c0_w)
    arch |> serialize_raw(t.norm0_w)
    arch |> serialize_raw(t.c1_w)
    arch |> serialize_raw(t.norm1_w)
    arch |> serialize_raw(t.inproj_w)
    arch |> serialize_raw(t.outproj_w)
    arch |> serialize_raw(t.outproj_b)
    arch |> serialize_raw(t.mmproj_w)
    arch |> serialize_raw(t.dev_backend)
}

[unused_argument(t)]
def private image_post_load(var t : Gemma4aEncoder) {}   // no derived state — offsets ARE the meta

//! The mint-side carrier: ``e`` holds every scalar the meta blob carries, the arrays beside it
//! hold the plane bytes until the writer has them. Public because reading the source gguf off-rail
//! is the only way a suite can check a served encoder against something not itself image-backed.
struct Gemma4aStaging {
    e : Gemma4aEncoder = Gemma4aEncoder()
    filters : array<float>
    hann : array<float>
    twiddles : array<float>
    pos_emb : array<float>
    ones : array<float>
    blob : array<float>
    qblob : array<int8>       // section names must match the served plane fields (bind-by-name)
    qscales : array<float>
    @exact_size qscales16 : array<uint16>   //!< a GPU flavor's q8 scales in their source form (`TowerSrc`), never in an image
    @exact_size wblob : array<uint16>
    layers : array<G4aLayer>
    @exact_size dev : array<uint8>       //!< a GPU-flavored mint's device block (`TowerDevBuild`)
    @exact_size devplan : array<int64>   //!< ... and its plan
    @exact_size devrows : array<float>   //!< a GPU staging's two subsample conv weights, c0 then c1: the front piece's source (`tower_front_rows_piece`), never in an image
}

def private serialize_image_meta(var arch : Archive; var st : Gemma4aStaging) {
    serialize_image_meta(arch, st.e)
}

def finalize(var st : Gemma4aStaging) {
    delete_staging(st)
}

[unused_argument(st)]
def private image_post_load(var st : Gemma4aStaging) {}

[init]
def private register_gemma4a_image_tags {
    register_image_family_tag("gemma4a-f32", config_free = true)
    register_image_family_tag("gemma4a-q8")
    register_image_family_tag("gemma4a-f16", config_free = true)
    register_tower_dev_tags("gemma4a-q8")
    register_tower_dev_tags("gemma4a-f16")
}

//! Hot-path scratch for one clip encode — a transcribe allocates nothing per call.
struct Gemma4aState {
    // mel
    @scratch @exact_size mel : array<float>        // frame-major [n_len × n_mel]
    n_len : int64
    pre : array<float>
    @scratch @exact_size padded : array<float>
    @scratch @exact_size xw : array<float>
    @scratch @exact_size reim : array<float>
    // subsample
    @scratch @exact_size col : array<float>
    @scratch @exact_size y0 : array<float>
    @scratch @exact_size y1 : array<float>
    // encoder
    @scratch @exact_size x : array<float>          // residual stream [npos × d_model]
    @scratch @exact_size xb : array<float>         // norm scratch
    @scratch @exact_size xc : array<float>         // clamp-input scratch (sized to max width)
    @scratch @exact_size h : array<float>          // ff hidden [npos × n_ff]
    @scratch @exact_size glu : array<float>        // conv GLU output [npos × d_model]
    @scratch @exact_size cvd : array<float>        // depthwise conv output [npos × d_model]
    @scratch @exact_size qq : array<float>
    @scratch @exact_size kk : array<float>
    @scratch @exact_size vv : array<float>
    @scratch @exact_size ao : array<float>         // attention output [npos × d_model]
    @scratch @exact_size prpe : array<float>       // projected RPE [13 × d_model]
    @scratch @exact_size sc : array<float>         // per-query score window
    @scratch @exact_size out : array<float>        // projected soft tokens [npos × proj_dim]
    out_ready : bool          //! the device blocks hook ran the projector tail and filled `out`: the CPU tail stands down
    @scratch @exact_size tmp : array<float>        // output-proj scratch [npos × proj_dim]
    @scratch @exact_size xqi : array<int8>         // q8 activation image — per-site requant (clamps differ per site)
    @scratch @exact_size xsi : array<float>
    @scratch @exact_size posf : array<float>       // RPE table copy + its q8 image, requantized once per encode
    @scratch @exact_size posq : array<int8>
    @scratch @exact_size poss : array<float>
}

// ===== loader =====

//! HTK triangular mel filterbank ``[n_mel][n_bins]`` (fmin=0, fmax=sr/2, no area normalization).
//! Double internally, float out.
def private g4a_htk_filterbank(n_mel, n_fft, sample_rate : int64) : array<float> {
    let n_bins = n_fft / 2l + 1l
    let fmax = 0.5lf * double(sample_rate)
    let m_hi = 2595.0lf * log10(1.0lf + fmax / 700.0lf)
    var hz_pts : array<double>
    hz_pts |> resize(n_mel + 2l)
    for (i in range64(n_mel + 2l)) {
        let mel = m_hi * double(i) / double(n_mel + 1l)   // m_lo = hz_to_mel(0) = 0
        hz_pts[i] = 700.0lf * (pow(10.0lf, mel / 2595.0lf) - 1.0lf)
    }
    let bin_hz_step = double(sample_rate) / double(n_fft)
    var out : array<float>
    out |> resize(n_mel * n_bins)
    for (mm in range64(n_mel)) {
        let f_left = hz_pts[mm]
        let f_center = hz_pts[mm + 1l]
        let f_right = hz_pts[mm + 2l]
        let denom_l = max(1e-30lf, f_center - f_left)
        let denom_r = max(1e-30lf, f_right - f_center)
        for (k in range64(n_bins)) {
            let f = double(k) * bin_hz_step
            var w = 0.0lf
            if (f >= f_left && f <= f_center) {
                w = (f - f_left) / denom_l
            } elif (f > f_center && f <= f_right) {
                w = (f_right - f) / denom_r
            }
            out[mm * n_bins + k] = float(w)
        }
    }
    return <- out
}

//! the image tag of a lane: q8, the exact pick's halfwords (`f16`), or the file's f32
def gemma4a_lane_tag(q8, f16 : bool) : string => tower_lane_tag("gemma4a", q8, f16)

//! Load a gemma4a audio mmproj GGUF: the q8 lane transcodes the GEMMs to Q8_0, the exact lane keeps fp32 (f16 on a GPU flavor); image caching as ``load_model``.
def load_gemma4a_encoder(path : string) : Gemma4aEncoder {
    let q8 = g4a_serve_q8()
    let dev = path |> ends_with(".dlim") ? tower_dlim_dev(g_gemma4a_flavor) : tower_dev_flavor_announced(g_gemma4a_flavor, q8, path, "gemma4a")
    let f16 = tower_load_f16(path, q8, dev)
    let tag = gemma4a_lane_tag(q8, f16)
    announce_lane("gemma4a encoder", q8, f16, "set_gemma4a_q8", g_g4a_pin != GemmLane.unset, false)
    if (dev != TowerDev.none) {
        return <- load_staged_image_src(path, tag, "gemma4a-encoder", "source mmproj gguf", type<Gemma4aEncoder>, dev, g_gemma4a_flavor.bake, GEMMA4A_DEV_CONSUMED) {
            return <- stage_gemma4a_encoder(path, q8, f16)
        }
    }
    return <- load_staged_image(path, tag, "gemma4a-encoder", "source mmproj gguf", type<Gemma4aEncoder>, $ {
        return <- stage_gemma4a_encoder(path, q8, f16)
    }, $(t : Gemma4aEncoder) {
        // an image minted off a widening embedder read as a square one carries the encoder's width as the decoder's: mint again
        return t.proj_dim == gemma4a_probe_proj_dim(path)
    }, $ [unused_argument(t, src)] (t : Gemma4aEncoder; src : string) {})
}

//! A GPU driver's gemma4a flavor (`#tower-dev-block`): the backend whose image it mints, whether its chain serves a lane, and
//! the bake that writes the driver's device block off the image's planes and the GEMMs' source form (`TowerSrc`)
[tower_flavor(family = "gemma4a", model = "Gemma4aEncoder")]
struct Gemma4aFlavor {}

let private GEMMA4A_DEV_CONSUMED <- ["qblob", "qscales16"]   //! the planes a gemma4a bake converts: a GPU flavor carries their device forms instead

//! The device flavor a load on the `q8` lane takes: the registered driver's where its chain serves the lane, else `none` - the
//! CPU image
def gemma4a_dev_flavor(q8 : bool) : TowerDev => tower_dev_flavor(g_gemma4a_flavor, q8)

//! A GPU-flavored encoder reached a CPU path at `stage`: the device seat declined what the load handed it, and the CPU never
//! runs that image (`#tower-dev-block`)
def private g4a_cpu_refuse(enc : Gemma4aEncoder; stage : string) => tower_cpu_refuse(enc, "dasLLAMA gemma4a", stage)

//! Mint a served encoder from a staged read - with no `img`, WITHOUT touching disk: the off-rail control for suites (no `.dlim`
//! written, no sibling-lane GC); with one, the image written there under this box's identity, whatever the image rail says.
//! `dev` names the GPU flavor of an in-memory mint (the staging read under `with_tower_dev_staging(dev)`, `tower_mint_flavor_src`).
def mint_gemma4a_encoder(var st : Gemma4aStaging; var out : Gemma4aEncoder; img : string = ""; dev : TowerDev = TowerDev.none) {
    // the tag is the staging's own precision — a caller-supplied flag could bake a lying tag
    let lane = gemma4a_lane_tag(st.e.q8, st.e.gemm_f16)
    if (dev != TowerDev.none) {
        tower_mint_flavor_src(st, out, lane, "gemma4a-encoder", dev, g_gemma4a_flavor, GEMMA4A_DEV_CONSUMED)
    } else {
        cache_via_image_staged(st, out, img, lane)
    }
}

//! META-only probe of an mmproj gguf: the gemma4a audio encoder's projection width, or 0 for no
//! gemma4a audio tower (wrong family, vision-only, unreadable, a `.dlim`). Gates on the audio
//! TENSOR — converters write the `clip.audio.*` keys unconditionally, tower or not.
def gemma4a_probe_proj_dim(path : string) : int64 {
    if (path |> ends_with(".dlim")) {
        return 0l
    }
    let f = fopen(path, "rb")
    if (f == null) {
        return 0l
    }
    var dim = 0l
    fmap(f) $(var bytes : array<uint8>#) {
        if (long_length(bytes) < 4l || !(int(bytes[0]) == 'G' && int(bytes[1]) == 'G' && int(bytes[2]) == 'U' && int(bytes[3]) == 'F')) {
            return
        }
        var inscope m <- parse_gguf_meta(bytes)
        let out_proj = gguf_find_tensor(m, "a.pre_encode.out.weight")
        let embedder = gguf_find_tensor(m, "mm.a.input_projection.weight")
        if (out_proj >= 0 && embedder >= 0 && gguf_has(m, "clip.audio.embedding_length")) {
            let d = gguf_int(m, bytes, "clip.audio.embedding_length")
            let mid = d > 0l ? m.tensors[out_proj].n_elem / d : 0l
            if (mid > 0l) {
                dim = m.tensors[embedder].n_elem / mid   // the embedder's rows: the decoder's width
            }
        }
    }
    fclose(f)
    return dim
}

//! a GEMM read: q8 into qblob/qscales (a Q8_0 tensor's blocks as stored, else quantized), f16 into wblob's halfwords (the fp32
//! blob holds neither), fp32 reads it as a plain tensor
[mint_only(root = true, description = "this mints a gemma4a GEMM onto its lane's plane")]
def private g4a_read_gemm(m : GGUFMeta; b : array<uint8> | #; name : string; var st : Gemma4aStaging;
                          @scratch var wscratch : array<float>; woff, n_elem : int64) {
    if (!st.e.q8 && !st.e.gemm_f16) {
        gguf_read_tensor_f32(m, b, name, st.blob, woff, n_elem)
        return
    }
    if (st.e.q8 && n_elem % kq_elems(KqFmt.q8) != 0l) {
        panic("dasLLAMA gemma4a q8: GEMM tensor '{name}' has {n_elem} elements - not 32-aligned")
    }
    if (long_length(wscratch) < n_elem) {
        wscratch |> reserve(n_elem)
        wscratch |> resize(n_elem)
    }
    if (!st.e.gemm_f16 && gguf_tensor_type(m, name) == GGML_TYPE_Q8_0) {
        gguf_transcode_q8_0(m, b, name, st.qblob, st.qscales, woff, woff / 32l, n_elem)
        return
    }
    gguf_read_tensor_f32(m, b, name, wscratch, 0l, n_elem)
    if (st.e.gemm_f16) {
        unsafe {
            cvt_f32_to_f16_sat(addr(st.wblob[woff]), addr<float const?>(wscratch[0]), n_elem)
        }
        return
    }
    quantize_q8_0_into(wscratch, n_elem, st.qblob, st.qscales, woff, woff / 32l)
}

// repack one GEMM region for the active backend (scales index at woff/32)
[mint_only(description = "this converts a gemma4a GEMM region's row-major Q8_0 planes into the active backend's interleave")]
def private g4a_repack(var st : Gemma4aStaging; woff, n, d : int64) {
    if (woff % 32l != 0l) {
        panic("dasLLAMA gemma4a q8: GEMM weight at {woff} is not 32-aligned")
    }
    if (n % 32l != 0l) {
        // n_elem%32==0 does not imply per-row alignment — straddling blocks serve wrong scales
        panic("dasLLAMA gemma4a q8: GEMM row width {n} is not 32-aligned - Q8_0 blocks would straddle rows")
    }
    repack_q8q8_weight(st.qblob, st.qscales, woff, n, d)
}

// repack every GEMM region for the active backend's q8q8 kernels; without a selected
// backend matmul_q8q8_batch reads the flat Q8_0 image as-is
[mint_only(description = "this converts every gemma4a GEMM region into the active backend's interleave")]
def private g4a_repack_all(var st : Gemma4aStaging; mid : int64) {
    if (!st.e.q8 || !tower_repack_backend()) {
        return
    }
    let d = st.e.d_model
    let ff = st.e.n_ff
    let feat = st.e.sub_ch1 * (st.e.n_mel / 4l)
    g4a_repack(st, st.e.inproj_w, feat, d)
    g4a_repack(st, st.e.outproj_w, d, mid)
    g4a_repack(st, st.e.mmproj_w, mid, st.e.proj_dim)
    for (l in range64(st.e.n_layer)) {
        let lo = st.layers[l]
        g4a_repack(st, lo.ff_up, d, ff)
        g4a_repack(st, lo.ff_down, ff, d)
        g4a_repack(st, lo.q, d, d)
        g4a_repack(st, lo.k, d, d)
        g4a_repack(st, lo.v, d, d)
        g4a_repack(st, lo.o, d, d)
        g4a_repack(st, lo.attn_k_rel, d, d)
        g4a_repack(st, lo.conv_pw1, d, 2l * d)
        g4a_repack(st, lo.conv_pw2, d, d)
        g4a_repack(st, lo.ff_up_1, d, ff)
        g4a_repack(st, lo.ff_down_1, ff, d)
    }
}

//! The mmproj-gguf reader proper on the policy's lane under the running staging's flavor (`tower_load_f16`).
[mint_only(root = true, description = "this mints the gemma4a encoder's staging off the mmproj gguf")]
def stage_gemma4a_encoder(path : string) : Gemma4aStaging {
    let q8 = g4a_serve_q8()
    return <- stage_gemma4a_encoder(path, q8, tower_load_f16(path, q8, tower_staging_dev()))
}

//! The mmproj-gguf reader proper: scalars land in the served encoder, plane bytes in the staging
//! arrays beside it. Nothing here is servable — the image build is what produces a live encoder.
[mint_only(root = true, description = "this mints the gemma4a encoder's staging off the mmproj gguf")]
def stage_gemma4a_encoder(path : string; q8, f16 : bool) : Gemma4aStaging {
    var st = Gemma4aStaging()
    st.e.q8 = q8
    st.e.gemm_f16 = f16
    let f = fopen(path, "rb")
    if (f == null) {
        panic("dasLLAMA gemma4a: cannot open mmproj gguf '{path}'")
    }
    var mid = 0l   //! the encoder's own output width: the out projection's rows, the weightless norm's, the embedder's columns
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        let proj = (gguf_has(m, "clip.audio.projector_type")
            ? gguf_str(m, bytes, "clip.audio.projector_type")
            : gguf_str(m, bytes, "clip.projector_type"))
        if (proj != "gemma4a") {
            panic("dasLLAMA gemma4a: mmproj projector type is '{proj}', expected 'gemma4a'")
        }
        st.e.n_mel = gguf_int(m, bytes, "clip.audio.num_mel_bins")
        st.e.d_model = gguf_int(m, bytes, "clip.audio.embedding_length")
        st.e.n_head = gguf_int(m, bytes, "clip.audio.attention.head_count")
        st.e.n_layer = gguf_int(m, bytes, "clip.audio.block_count")
        st.e.n_ff = gguf_int(m, bytes, "clip.audio.feed_forward_length")
        st.e.d_head = st.e.d_model / st.e.n_head
        st.e.n_bins = G4A_N_FFT / 2l + 1l
        let d = st.e.d_model
        let ff = st.e.n_ff

        // subsample channel counts from the conv tensor sizes ([3,3,cin,cout])
        let i0 = gguf_find_tensor(m, "a.conv1d.0.weight")
        let i1 = gguf_find_tensor(m, "a.conv1d.1.weight")
        if (i0 < 0 || i1 < 0) {
            panic("dasLLAMA gemma4a: missing a.conv1d.0/1.weight")
        }
        st.e.sub_ch0 = m.tensors[i0].n_elem / 9l            // cin = 1
        st.e.sub_ch1 = m.tensors[i1].n_elem / (9l * st.e.sub_ch0)
        let ip = gguf_find_tensor(m, "mm.a.input_projection.weight")
        if (ip < 0) {
            panic("dasLLAMA gemma4a: missing mm.a.input_projection.weight")
        }
        let op = gguf_find_tensor(m, "a.pre_encode.out.weight")
        if (op < 0) {
            panic("dasLLAMA gemma4a: missing a.pre_encode.out.weight")
        }
        // the encoder's own output width, then the decoder's: the audio multimodal embedder is square on E2B and widens on E4B
        mid = m.tensors[op].n_elem / d                      // out proj [d × mid]
        st.e.proj_dim = m.tensors[ip].n_elem / mid          // mm.a.input_projection [mid × proj_dim]

        // blob layout: subsample + output first, then per-layer. GEMM fields ride the q cursor
        // on a q8 or an f16 load (the field then indexes qblob or wblob); convs, norms, biases stay on the blob
        let gemms_own_plane = q8 || f16
        var o = 0l
        var qo = 0l
        let convs_piece = tower_front_rows_piece()
        let n_c0 = st.e.sub_ch0 * 9l
        let n_c1 = st.e.sub_ch1 * st.e.sub_ch0 * 9l
        st.e.c0_w = convs_piece ? -1l : o; o += convs_piece ? 0l : n_c0     // im2col n=9 — the conv exception
        st.e.norm0_w = o; o += st.e.sub_ch0
        st.e.c1_w = convs_piece ? -1l : o; o += convs_piece ? 0l : n_c1
        st.e.norm1_w = o; o += st.e.sub_ch1
        let feat = st.e.sub_ch1 * (st.e.n_mel / 4l)          // 32 × 32 = 1024
        st.e.inproj_w = take_cursor(gemms_own_plane, o, qo, d * feat)
        st.e.outproj_w = take_cursor(gemms_own_plane, o, qo, mid * d)
        st.e.outproj_b = o; o += mid
        st.e.mmproj_w = take_cursor(gemms_own_plane, o, qo, st.e.proj_dim * mid)
        st.layers |> resize(st.e.n_layer)
        for (l in range64(st.e.n_layer)) {
            var lo = G4aLayer()
            lo.ff_norm = o; o += d
            lo.ff_up = take_cursor(gemms_own_plane, o, qo, ff * d)
            lo.ff_down = take_cursor(gemms_own_plane, o, qo, d * ff)
            lo.ff_post_norm = o; o += d
            lo.attn_pre_norm = o; o += d
            lo.q = take_cursor(gemms_own_plane, o, qo, d * d)
            lo.k = take_cursor(gemms_own_plane, o, qo, d * d)
            lo.v = take_cursor(gemms_own_plane, o, qo, d * d)
            lo.o = take_cursor(gemms_own_plane, o, qo, d * d)
            lo.per_dim_scale = o; o += st.e.d_head
            lo.attn_k_rel = take_cursor(gemms_own_plane, o, qo, d * d)
            lo.attn_post_norm = o; o += d
            lo.norm_conv = o; o += d
            lo.conv_pw1 = take_cursor(gemms_own_plane, o, qo, 2l * d * d)
            lo.conv_dw = o; o += 5l * d
            lo.conv_norm = o; o += d
            lo.conv_pw2 = take_cursor(gemms_own_plane, o, qo, d * d)
            lo.ff_norm_1 = o; o += d
            lo.ff_up_1 = take_cursor(gemms_own_plane, o, qo, ff * d)
            lo.ff_down_1 = take_cursor(gemms_own_plane, o, qo, d * ff)
            lo.ff_post_norm_1 = o; o += d
            lo.ln2 = o; o += d
            st.layers[l] = lo
        }
        st.blob |> reserve(o)
        st.blob |> resize(o)
        if (f16) {
            st.wblob |> reserve_resize(qo)
        } elif (q8) {
            st.qblob |> reserve(qo)
            st.qblob |> resize(qo)
            st.qscales |> reserve(qo / 32l)
            st.qscales |> resize(qo / 32l)
        }

        // read weights (GEMM set via the q8 transcode; everything else straight into the blob)
        var inscope wscratch : array<float>
        if (convs_piece) {
            st.devrows |> reserve_resize(n_c0 + n_c1)
            gguf_read_tensor_f32(m, bytes, "a.conv1d.0.weight", st.devrows, 0l, n_c0)
            gguf_read_tensor_f32(m, bytes, "a.conv1d.1.weight", st.devrows, n_c0, n_c1)
        } else {
            gguf_read_tensor_f32(m, bytes, "a.conv1d.0.weight", st.blob, st.e.c0_w, n_c0)
            gguf_read_tensor_f32(m, bytes, "a.conv1d.1.weight", st.blob, st.e.c1_w, n_c1)
        }
        gguf_read_tensor_f32(m, bytes, "a.conv1d.0.norm.weight", st.blob, st.e.norm0_w, st.e.sub_ch0)
        gguf_read_tensor_f32(m, bytes, "a.conv1d.1.norm.weight", st.blob, st.e.norm1_w, st.e.sub_ch1)
        g4a_read_gemm(m, bytes, "a.input_projection.weight", st, wscratch, st.e.inproj_w, d * feat)
        g4a_read_gemm(m, bytes, "a.pre_encode.out.weight", st, wscratch, st.e.outproj_w, mid * d)
        gguf_read_tensor_f32(m, bytes, "a.pre_encode.out.bias", st.blob, st.e.outproj_b, mid)
        g4a_read_gemm(m, bytes, "mm.a.input_projection.weight", st, wscratch, st.e.mmproj_w, st.e.proj_dim * mid)
        for (l in range64(st.e.n_layer)) {
            let lo = st.layers[l]
            let p = "a.blk.{l}"
            gguf_read_tensor_f32(m, bytes, "{p}.ffn_norm.weight", st.blob, lo.ff_norm, d)
            g4a_read_gemm(m, bytes, "{p}.ffn_up.weight", st, wscratch, lo.ff_up, ff * d)
            g4a_read_gemm(m, bytes, "{p}.ffn_down.weight", st, wscratch, lo.ff_down, d * ff)
            gguf_read_tensor_f32(m, bytes, "{p}.ffn_post_norm.weight", st.blob, lo.ff_post_norm, d)
            gguf_read_tensor_f32(m, bytes, "{p}.attn_pre_norm.weight", st.blob, lo.attn_pre_norm, d)
            g4a_read_gemm(m, bytes, "{p}.attn_q.weight", st, wscratch, lo.q, d * d)
            g4a_read_gemm(m, bytes, "{p}.attn_k.weight", st, wscratch, lo.k, d * d)
            g4a_read_gemm(m, bytes, "{p}.attn_v.weight", st, wscratch, lo.v, d * d)
            g4a_read_gemm(m, bytes, "{p}.attn_out.weight", st, wscratch, lo.o, d * d)
            gguf_read_tensor_f32(m, bytes, "{p}.per_dim_scale.weight", st.blob, lo.per_dim_scale, st.e.d_head)
            g4a_read_gemm(m, bytes, "{p}.attn_k_rel.weight", st, wscratch, lo.attn_k_rel, d * d)
            gguf_read_tensor_f32(m, bytes, "{p}.attn_post_norm.weight", st.blob, lo.attn_post_norm, d)
            // 🔑 conv_norm / norm_conv are name-swapped in the GGUF (a naming defect we must honor):
            // the PRE-conv RMSNorm reads the tensor named "conv_norm", the POST-depthwise one "norm_conv"
            gguf_read_tensor_f32(m, bytes, "{p}.conv_norm.weight", st.blob, lo.norm_conv, d)
            g4a_read_gemm(m, bytes, "{p}.conv_pw1.weight", st, wscratch, lo.conv_pw1, 2l * d * d)
            gguf_read_tensor_f32(m, bytes, "{p}.conv_dw.weight", st.blob, lo.conv_dw, 5l * d)
            gguf_read_tensor_f32(m, bytes, "{p}.norm_conv.weight", st.blob, lo.conv_norm, d)
            g4a_read_gemm(m, bytes, "{p}.conv_pw2.weight", st, wscratch, lo.conv_pw2, d * d)
            gguf_read_tensor_f32(m, bytes, "{p}.ffn_norm_1.weight", st.blob, lo.ff_norm_1, d)
            g4a_read_gemm(m, bytes, "{p}.ffn_up_1.weight", st, wscratch, lo.ff_up_1, ff * d)
            g4a_read_gemm(m, bytes, "{p}.ffn_down_1.weight", st, wscratch, lo.ff_down_1, d * ff)
            gguf_read_tensor_f32(m, bytes, "{p}.ffn_post_norm_1.weight", st.blob, lo.ff_post_norm_1, d)
            gguf_read_tensor_f32(m, bytes, "{p}.ln2.weight", st.blob, lo.ln2, d)
            // clamp ranges of the clamped matmuls
            var lc = st.layers[l]
            lc.c_ff_up = read_clamp(m, bytes, "{p}.ffn_up")
            lc.c_ff_down = read_clamp(m, bytes, "{p}.ffn_down")
            lc.c_q = read_clamp(m, bytes, "{p}.attn_q")
            lc.c_k = read_clamp(m, bytes, "{p}.attn_k")
            lc.c_v = read_clamp(m, bytes, "{p}.attn_v")
            lc.c_o = read_clamp(m, bytes, "{p}.attn_out")
            lc.c_pw1 = read_clamp(m, bytes, "{p}.conv_pw1")
            lc.c_pw2 = read_clamp(m, bytes, "{p}.conv_pw2")
            lc.c_ff_up_1 = read_clamp(m, bytes, "{p}.ffn_up_1")
            lc.c_ff_down_1 = read_clamp(m, bytes, "{p}.ffn_down_1")
            st.layers[l] = lc
        }
    }
    fclose(f)
    tower_stage_scales_src(st.qscales, st.qscales16)
    g4a_repack_all(st, mid)

    // HTK filterbank, 512 Hann (320 at the front, zeros to 512), DFT twiddles, RPE table, ones
    st.filters <- g4a_htk_filterbank(st.e.n_mel, G4A_N_FFT, AUDIO_SAMPLE_RATE)
    st.hann |> resize(G4A_N_FFT)
    for (i in range64(G4A_WINDOW)) {
        st.hann[i] = float(0.5lf - 0.5lf * double(cos(float(2.0lf * DBL_PI * double(i) / double(G4A_WINDOW)))))
    }
    st.twiddles <- build_dft_twiddles(G4A_N_FFT)
    let num_ts = st.e.d_model / 2l
    let log_ts_inc = log(10000.0) / float(max(num_ts - 1l, 1l))
    st.pos_emb |> resize((G4A_PAST + 1l) * st.e.d_model)
    for (pp in range64(G4A_PAST + 1l)) {
        let position = float(G4A_PAST - pp)
        for (i in range64(num_ts)) {
            let inv_ts = exp(-float(i) * log_ts_inc)
            let scaled = position * inv_ts
            st.pos_emb[pp * st.e.d_model + i] = sin(scaled)
            st.pos_emb[pp * st.e.d_model + i + num_ts] = cos(scaled)
        }
    }
    st.ones |> resize(mid)
    for (i in range64(mid)) {
        st.ones[i] = 1.0
    }
    return <- st
}

// ===== mel (gemma4a: no preemphasis, natural-log magnitude, HTK, no per-feature norm) =====

//! the whole-chunk GPU hook: DFT -> mel -> subsample convs -> inproj -> blocks off g4a_window_frames
//! (st.x filled); returns npos, or -1 to decline
typedef Gemma4aGpuChunkFn = function<(t : Gemma4aEncoder; var s : Gemma4aState; n_len : int64) : int64>
var private g_g4a_chunk : Gemma4aGpuChunkFn
var private g_g4a_chunk_set = false

[arch(at="../ARCHITECTURE_MEDIA.md#tower-gpu-hook")]
def register_gemma4a_chunk_gpu(fn : Gemma4aGpuChunkFn) {
    g_g4a_chunk = fn
    g_g4a_chunk_set = true
}

//! the attention scales as this chain rounds them - every rail and cell reads them here: the query scale ahead of the per-dim scale
//! and the key scale, both into the log2-domain softmax
def gemma4a_attn_scales(hs : int64) : tuple<qscale : float; kscale : float> =>
    (qscale = (1.0 / sqrt(float(hs))) / log(2.0), kscale = log(1.0 + exp(1.0)) / log(2.0))

//! The causal attention horizon (window = self + past - 1 previous rows) — the GPU driver's
//! kernel sizes its score window off this.
def gemma4a_attn_past() : int64 => G4A_PAST

//! The attention-score soft cap — the GPU driver mirrors the CPU form.
def gemma4a_softcap() : float => G4A_SOFTCAP

//! The macaron half-step residual weight.
def gemma4a_res_w() : float => G4A_RES_W

//! The log-mel floor — the GPU chunk driver's log stage mirrors the CPU form.
def gemma4a_mel_floor() : float => float(G4A_MEL_FLOOR)

var private g_g4a_pin = GemmLane.unset

[arch(at="../ARCHITECTURE_MEDIA.md#tower-weight-lane")]
def private g4a_serve_q8() : bool => audio_lane_serves_q8(g_g4a_pin, true)

//! Pin the gemma4a tower's weight format for subsequent loads: q8 (the default on every home) vs
//! the exact lane (the halfword lane on a GPU home, the f32 planes on the CPU; also the parity legs).
//! ``reset_gemma4a_q8`` returns to the policy default.
def set_gemma4a_q8(on : bool) {
    g_g4a_pin = lane_pin(on)
}

def reset_gemma4a_q8() {
    g_g4a_pin = GemmLane.unset
}

//! The lane subsequent loads would take — the facade's exec_fmt and the tests read it.
def gemma4a_serves_q8() : bool => g4a_serve_q8()

//! The tower's precision half of the facade's [[asr_exec_fmt]] stamp (the decoder tag comes
//! from the facade, which owns the shared LLM) - read off the LOADED encoder, not the lane
//! policy, which a `reset_gemma4a_q8` after the load moves out from under the stamp.
def gemma4a_exec_fmt(enc : Gemma4aEncoder; dec_fmt : string) : string =>
    "{tower_lane_fmt(enc.q8, enc.gemm_f16)}/{dec_fmt}"

//! Gemma4a's encode-total ``asr_prof`` bucket (the facade's [[asr_encode_bucket]] arm);
//! the `g4a.mel` + `g4a.enc.*` sites split it under asr_stage_probe.
def gemma4a_encode_bucket : string => "g4a.encode"

//! The mel's CPU half for one ≤30 s chunk: semicausal left-pad (window/2) + right-pad to the
//! PyTorch frame count, 512 Hann (320-front) windowed frames into ``st.xw`` (fills ``st.n_len``).
//! The spectrum half follows — CPU via [[gemma4a_log_mel]], or the GPU chunk driver's head.
[hot_path]
def g4a_window_frames(enc : Gemma4aEncoder; samples : array<float> | #; off, len : int64; var st : Gemma4aState) {
    let pad_left = G4A_WINDOW / 2l
    let n_with_left = len + pad_left
    let pt_frames = max((n_with_left - (G4A_WINDOW + 1l)) / G4A_HOP + 1l, 1l)
    let n_padded_needed = (pt_frames - 1l) * G4A_HOP + G4A_N_FFT
    let total_pad = max(n_padded_needed - len, pad_left)
    let n_padded = total_pad + len
    ensure_length(st.padded, n_padded)
    for (i in range64(n_padded)) {
        st.padded[i] = 0.0
    }
    for (i in range64(len)) {
        st.padded[pad_left + i] = samples[off + i]
    }

    let n_full = (n_padded - G4A_N_FFT) / G4A_HOP + 1l
    st.n_len = min(n_full, pt_frames)
    let n_len = st.n_len
    ensure_length(st.xw, n_len * G4A_N_FFT)
    for (i in range64(n_len * G4A_N_FFT)) {
        st.xw[i] = 0.0
    }
    for (i in range64(n_len)) {
        let base = i * G4A_HOP
        let valid = min(G4A_N_FFT, n_padded - base)
        for (j in range64(valid)) {
            st.xw[i * G4A_N_FFT + j] = enc.hann[j] * st.padded[base + j]
        }
    }
}

//! gemma4a log-mel for one ≤30 s chunk: the windowing half above, then DFT (twiddle gemm),
//! magnitude spectrum, HTK mel dot, natural log(sum, floor 0.001). Frame-major
//! ``[n_len × n_mel]``; ``n_len`` trimmed to the PyTorch frame count.
[hot_path]
def gemma4a_log_mel(enc : Gemma4aEncoder; samples : array<float> | #; off, len : int64; var st : Gemma4aState) {
    g4a_window_frames(enc, samples, off, len, st)
    mel_spectrum_rows(st.xw, plane_at(enc.twiddles, 0l), plane_at(enc.filters, 0l), st.n_len, G4A_N_FFT, enc.n_bins, enc.n_mel,
                      MelForm(magnitude = true, log = MelLog.ln_max, floor = G4A_MEL_FLOOR), st.reim, st.mel)
}

// ===== subsample conv (Conv2D k3 s2 p1 + LayerNorm over channels + ReLU) =====

// im2col a [ih × iw × cin] image (k3 s2 p1) into st.col, then mm + LayerNorm(cout) + ReLU into out.
// Weight flat [cout][cin][kh][kw] (= im2col column order). LayerNorm has weight only (no bias).
def private g4a_conv_stage(enc : Gemma4aEncoder; var st : Gemma4aState; @scratch var out : array<float>;
                           x : array<float>; w_off, norm_off, iw, ih, cin, cout : int64) {
    let ow = conv_s2_out(iw)
    let oh = conv_s2_out(ih)
    let kdim = cin * 9l
    let rows = oh * ow
    ensure_length(st.col, rows * kdim)
    unsafe {
        im2col_k3s2p1(addr(st.col[0]), addr<float const?>(x[0]), iw, ih, cin)
    }
    ensure_length(out, rows * cout)
    mm_blob_b(out, enc.blob, w_off, st.col, kdim, cout, rows)
    // LayerNorm over the cout channels per spatial row (mean/var, biased), weight only, then ReLU
    let eps = enc.eps
    for (r in range64(rows)) {
        var mean = 0.0lf
        for (c in range64(cout)) {
            mean += double(out[r * cout + c])
        }
        mean /= double(cout)
        var vv = 0.0lf
        for (c in range64(cout)) {
            let dv = double(out[r * cout + c]) - mean
            vv += dv * dv
        }
        vv /= double(cout)
        let inv = 1.0lf / sqrt(vv + double(eps))
        for (c in range64(cout)) {
            let nv = float((double(out[r * cout + c]) - mean) * inv) * enc.blob[norm_off + c]
            out[r * cout + c] = max(nv, 0.0)
        }
    }
}

// ===== encoder helpers =====

// the RPE table is layer-invariant — copy the plane and requant its q8 image once per encode
def private g4a_requant_rpe(enc : Gemma4aEncoder; var st : Gemma4aState; d : int64) {
    if (!enc.q8) {
        return
    }
    ensure_length(st.posf, (G4A_PAST + 1l) * d)
    unsafe {
        let pp = plane_at(enc.pos_emb, 0l)
        var fp = addr(st.posf[0])
        for (i in range64((G4A_PAST + 1l) * d)) {
            fp[i] = pp[i]
        }
    }
    requant_rows_q8_sized(st.posf, d, G4A_PAST + 1l, st.posq, st.poss)
}

// clamped matmul: y = W · clamp(x); then clamp(y). x is [npos × n], y is [npos × d].
def private g4a_mm_clamped(enc : Gemma4aEncoder; var st : Gemma4aState; var y : array<float>;
                           w_off : int64; x : array<float>; n, d, npos : int64; c : Clamp) {
    if (!c.active) {
        tower_mm_rq(enc, y, w_off, x, st.xqi, st.xsi, n, d, npos)
        return
    }
    ensure_length(st.xc, n * npos)
    clamp_rows(st.xc, x, n * npos, c.imin, c.imax)
    tower_mm_rq(enc, y, w_off, st.xc, st.xqi, st.xsi, n, d, npos)
    clamp_rows(y, y, d * npos, c.omin, c.omax)
}

// RMSNorm each d-wide row of src into dst against a blob weight (weight-multiply, gemma4a eps).
def private g4a_rms_rows(enc : Gemma4aEncoder; var dst : array<float>; src : array<float>;
                         w_off, d, npos : int64) {
    unsafe {
        var dp = addr(dst[0])
        let sp = addr<float const?>(src[0])
        let wp = plane_at(enc.blob, w_off)
        for (r in range64(npos)) {
            rmsnorm(dp + r * d, sp + r * d, wp, d, enc.eps)
        }
    }
}

// half-step macaron FFN: RMSNorm -> up (clamp) -> SiLU -> down (clamp) -> post-RMSNorm -> res += 0.5·y
def private g4a_ffn(enc : Gemma4aEncoder; var st : Gemma4aState; norm_off, up_off, down_off,
                    post_off : int64; c_up, c_down : Clamp; d, ff, npos : int64) {
    g4a_rms_rows(enc, st.xb, st.x, norm_off, d, npos)
    g4a_mm_clamped(enc, st, st.h, up_off, st.xb, d, ff, npos, c_up)
    silu(st.h, ff * npos)
    g4a_mm_clamped(enc, st, st.xb, down_off, st.h, ff, d, npos, c_down)
    g4a_rms_rows(enc, st.xb, st.xb, post_off, d, npos)
    for (i in range64(npos * d)) {
        st.x[i] += G4A_RES_W * st.xb[i]
    }
}

// ===== encode =====

//! Encode ``st.mel`` (frame-major, one chunk) to soft tokens in ``st.out`` (``proj_dim`` wide);
//! returns the token count = subsample(n_len). Subsample -> 12 Conformer blocks -> out proj ->
//! RMSNorm -> mm input proj.
[hot_path]
def gemma4a_encode(enc : Gemma4aEncoder; var st : Gemma4aState) : int64 {
    let d = enc.d_model
    let ff = enc.n_ff
    let n_head = enc.n_head
    let dh = enc.d_head
    let n_mel = enc.n_mel
    // the conformer block loop walks the twice-subsampled frame count
    dispatch_phase_encode(conv_s2_out(conv_s2_out(st.n_len)))

    g4a_cpu_refuse(enc, "encode")
    var tprof = ref_time_ticks()
    // subsample: mel [n_len × n_mel] as image [ih=n_len][iw=n_mel][c=1]
    g4a_conv_stage(enc, st, st.y0, st.mel, enc.c0_w, enc.norm0_w, n_mel, st.n_len, 1l, enc.sub_ch0)
    let t1 = conv_s2_out(st.n_len)
    let w1 = conv_s2_out(n_mel)
    g4a_conv_stage(enc, st, st.y1, st.y0, enc.c1_w, enc.norm1_w, w1, t1, enc.sub_ch0, enc.sub_ch1)
    let t2 = conv_s2_out(t1)
    let w2 = conv_s2_out(w1)
    let npos = t2
    let feat = w2 * enc.sub_ch1     // 32 × 32 = 1024; y1 rows are already [freq·32 + channel]

    // input projection: feat -> d_model
    ensure_length(st.x, npos * d)
    tower_mm_rq(enc, st.x, enc.inproj_w, st.y1, st.xqi, st.xsi, feat, d, npos)
    asr_prof_add("g4a.enc.front", tprof)

    ensure_length(st.xb, npos * d)
    ensure_length(st.xc, max(2l * d, ff) * npos)
    ensure_length(st.h, npos * ff)
    ensure_length(st.glu, npos * d)
    ensure_length(st.cvd, npos * d)
    ensure_length(st.qq, npos * d)
    ensure_length(st.kk, npos * d)
    ensure_length(st.vv, npos * d)
    ensure_length(st.ao, npos * d)
    ensure_length(st.prpe, (G4A_PAST + 1l) * d)
    ensure_length(st.sc, G4A_PAST + 1l)

    let sc = gemma4a_attn_scales(dh)
    let q_scale = sc.qscale
    let k_scale = sc.kscale
    let inv_softcap = 1.0 / G4A_SOFTCAP

    st.out_ready = false
    g4a_requant_rpe(enc, st, d)

    for (l in range64(enc.n_layer)) {
        let lo = enc.layers[l]

        // FFN1 (macaron half)
        tprof = ref_time_ticks()
        g4a_ffn(enc, st, lo.ff_norm, lo.ff_up, lo.ff_down, lo.ff_post_norm, lo.c_ff_up, lo.c_ff_down, d, ff, npos)
        asr_prof_add("g4a.enc.ffn", tprof)

        // self-attention (causal sliding window 12, sinusoidal RPE, softcap 50)
        tprof = ref_time_ticks()
        g4a_rms_rows(enc, st.xb, st.x, lo.attn_pre_norm, d, npos)
        g4a_mm_clamped(enc, st, st.qq, lo.q, st.xb, d, d, npos, lo.c_q)
        g4a_mm_clamped(enc, st, st.kk, lo.k, st.xb, d, d, npos, lo.c_k)
        g4a_mm_clamped(enc, st, st.vv, lo.v, st.xb, d, d, npos, lo.c_v)
        asr_prof_add("g4a.enc.attn_mm", tprof)
        tprof = ref_time_ticks()
        // scale Q (q_scale · per_dim_scale) and K (k_scale)
        for (i in range64(npos)) {
            for (hh in range64(n_head)) {
                for (j in range64(dh)) {
                    st.qq[i * d + hh * dh + j] *= q_scale * enc.blob[lo.per_dim_scale + j]
                }
            }
        }
        for (i in range64(npos * d)) {
            st.kk[i] *= k_scale
        }
        // project the RPE table: prpe [13 × d] — the q8 image was requantized before the loop
        tower_mm(enc, st.prpe, lo.attn_k_rel, enc.pos_emb, st.posq, st.poss, d, d, G4A_PAST + 1l)
        for (hh in range64(n_head)) {
            let hoff = hh * dh
            for (i in range64(npos)) {
                let j0 = max(0l, i - (G4A_PAST - 1l))
                let cnt = i - j0 + 1l
                for (j in range64(j0, i + 1l)) {
                    let rel = i - j                        // 0..11
                    let rr = (G4A_PAST - rel) * d           // RPE row 12 - d
                    var cs = 0.0
                    var rs = 0.0
                    for (n in range64(dh)) {
                        let qv = st.qq[i * d + hoff + n]
                        cs += qv * st.kk[j * d + hoff + n]
                        rs += qv * st.prpe[rr + hoff + n]
                    }
                    var score = cs + rs
                    score = G4A_SOFTCAP * tanh(score * inv_softcap)
                    st.sc[j - j0] = score
                }
                softmax(st.sc, cnt)
                for (n in range64(dh)) {
                    var acc = 0.0
                    for (j in range64(j0, i + 1l)) {
                        acc += st.sc[j - j0] * st.vv[j * d + hoff + n]
                    }
                    st.ao[i * d + hoff + n] = acc
                }
            }
        }
        asr_prof_add("g4a.enc.attn_core", tprof)
        tprof = ref_time_ticks()
        g4a_mm_clamped(enc, st, st.xb, lo.o, st.ao, d, d, npos, lo.c_o)
        g4a_rms_rows(enc, st.xb, st.xb, lo.attn_post_norm, d, npos)
        add_inplace_rows(st.x, st.xb, npos * d)
        asr_prof_add("g4a.enc.attn_mm", tprof)

        // conv module: RMSNorm -> pw1 (clamp) -> GLU -> causal depthwise k=5 -> RMSNorm -> SiLU -> pw2 (clamp)
        tprof = ref_time_ticks()
        g4a_rms_rows(enc, st.xb, st.x, lo.norm_conv, d, npos)
        g4a_mm_clamped(enc, st, st.h, lo.conv_pw1, st.xb, d, 2l * d, npos, lo.c_pw1)
        for (t in range64(npos)) {
            for (c in range64(d)) {
                let sig = st.h[t * 2l * d + c]
                let gate = st.h[t * 2l * d + d + c]
                st.glu[t * d + c] = sig * sigmoid_f32(gate)
            }
        }
        for (t in range64(npos)) {
            for (c in range64(d)) {
                var acc = 0.0
                for (k in range64(5l)) {
                    let src = t - 4l + k
                    if (src >= 0l) {
                        acc += enc.blob[lo.conv_dw + c * 5l + k] * st.glu[src * d + c]
                    }
                }
                st.cvd[t * d + c] = acc
            }
        }
        g4a_rms_rows(enc, st.cvd, st.cvd, lo.conv_norm, d, npos)
        silu(st.cvd, npos * d)
        g4a_mm_clamped(enc, st, st.xb, lo.conv_pw2, st.cvd, d, d, npos, lo.c_pw2)
        add_inplace_rows(st.x, st.xb, npos * d)
        asr_prof_add("g4a.enc.convmod", tprof)

        // FFN2 (macaron half)
        tprof = ref_time_ticks()
        g4a_ffn(enc, st, lo.ff_norm_1, lo.ff_up_1, lo.ff_down_1, lo.ff_post_norm_1, lo.c_ff_up_1, lo.c_ff_down_1, d, ff, npos)

        // per-layer output norm
        g4a_rms_rows(enc, st.x, st.x, lo.ln2, d, npos)
        asr_prof_add("g4a.enc.ffn", tprof)
    }

    return g4a_projector_tail(enc, st, npos)
}

def private g4a_tail_after_gpu(enc : Gemma4aEncoder; var st : Gemma4aState; npos : int64) : int64
    => st.out_ready ? npos : g4a_projector_tail(enc, st, npos)

//! The encoder's own output width - the out projection's rows and the audio embedder's columns; `proj_dim` is the
//! embedder's rows, the decoder's width. Equal on E2B, 1536 against 2560 on E4B.
def gemma4a_mid_dim(enc : Gemma4aEncoder) : int64 => length(enc.ones)

let G4A_GEMMS = 11l   //! a Conformer block's GEMMs, in the order below - the order every GPU home's sites and q8 regions read
let G4A_FF_UP = 0l
let G4A_FF_DOWN = 1l
let G4A_Q = 2l
let G4A_K = 3l
let G4A_V = 4l
let G4A_O = 5l
let G4A_REL = 6l
let G4A_PW1 = 7l
let G4A_PW2 = 8l
let G4A_FF_UP_1 = 9l
let G4A_FF_DOWN_1 = 10l

//! a Conformer block's GEMM regions in the record order
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL.md#g4a-chains")]
def gemma4a_block_regions(lo : G4aLayer; d, ff : int64; var out : Q8Region[int(G4A_GEMMS)]) {
    out[G4A_FF_UP] = Q8Region(woff = lo.ff_up, n = d, rows = ff)
    out[G4A_FF_DOWN] = Q8Region(woff = lo.ff_down, n = ff, rows = d)
    out[G4A_Q] = Q8Region(woff = lo.q, n = d, rows = d)
    out[G4A_K] = Q8Region(woff = lo.k, n = d, rows = d)
    out[G4A_V] = Q8Region(woff = lo.v, n = d, rows = d)
    out[G4A_O] = Q8Region(woff = lo.o, n = d, rows = d)
    out[G4A_REL] = Q8Region(woff = lo.attn_k_rel, n = d, rows = d)
    out[G4A_PW1] = Q8Region(woff = lo.conv_pw1, n = d, rows = 2l * d)
    out[G4A_PW2] = Q8Region(woff = lo.conv_pw2, n = d, rows = d)
    out[G4A_FF_UP_1] = Q8Region(woff = lo.ff_up_1, n = d, rows = ff)
    out[G4A_FF_DOWN_1] = Q8Region(woff = lo.ff_down_1, n = ff, rows = d)
}

//! gemma4a's q8 regions as every GPU home's bake gathers them: the blocks' GEMMs, the input projection, the tail's out projection and embedder
def gemma4a_all_regions(t : Gemma4aEncoder) : array<Q8Region> {
    let d = t.d_model
    let mid = gemma4a_mid_dim(t)
    var @exact_size regions : array<Q8Region>
    regions |> reserve(t.n_layer * G4A_GEMMS + 3l)
    var recs : Q8Region[int(G4A_GEMMS)]
    for (l in range64(t.n_layer)) {
        gemma4a_block_regions(t.layers[l], d, t.n_ff, recs)
        regions |> push_from(recs)
    }
    regions |> push(Q8Region(woff = t.inproj_w, n = d, rows = d))
    regions |> push(Q8Region(woff = t.outproj_w, n = d, rows = mid))
    regions |> push(Q8Region(woff = t.mmproj_w, n = mid, rows = t.proj_dim))
    return <- regions
}

def private g4a_projector_tail(enc : Gemma4aEncoder; var st : Gemma4aState; npos : int64) : int64 {
    g4a_cpu_refuse(enc, "projector tail")
    let d = enc.d_model
    let mid = gemma4a_mid_dim(enc)
    let tprof = ref_time_ticks()
    ensure_length(st.tmp, npos * mid)
    ensure_length(st.out, npos * enc.proj_dim)
    tower_mm_rq(enc, st.tmp, enc.outproj_w, st.x, st.xqi, st.xsi, d, mid, npos)
    add_bias_rows(st.tmp, enc.blob, enc.outproj_b, mid, npos)
    unsafe {
        var tp = addr(st.tmp[0])
        let wp = plane_at(enc.ones, 0l)
        for (r in range64(npos)) {
            rmsnorm(tp + r * mid, tp + r * mid, wp, mid, enc.eps)
        }
    }
    tower_mm_rq(enc, st.out, enc.mmproj_w, st.tmp, st.xqi, st.xsi, mid, enc.proj_dim, npos)
    asr_prof_add("g4a.enc.proj", tprof)
    return npos
}

//! Soft tokens for the whole clip: encode every ≤30 s chunk and append its rows (``proj_dim``
//! wide) to ``rows``. Returns the total token count.
def gemma4a_encode_all(enc : Gemma4aEncoder; var st : Gemma4aState; samples : array<float> | #;
                       var rows : array<float>) : int64 {
    let n_in = long_length(samples)
    let chunk = 30l * AUDIO_SAMPLE_RATE
    var total = 0l
    var off = 0l
    while (off < n_in) {
        let len = min(chunk, n_in - off)
        var n = -1l
        if (g_g4a_chunk_set) {
            let tg = ref_time_ticks()
            g4a_window_frames(enc, samples, off, len, st)
            st.out_ready = false
            n = invoke(g_g4a_chunk, enc, st, st.n_len)
            if (n >= 0l) {
                asr_prof_add("g4a.enc.chunk.gpu", tg)
                n = g4a_tail_after_gpu(enc, st, n)
            }
        }
        if (n < 0l) {
            let tmel = ref_time_ticks()
            gemma4a_log_mel(enc, samples, off, len, st)
            asr_prof_add("g4a.mel", tmel)
            n = gemma4a_encode(enc, st)
        }
        rows |> ensure_capacity(int(long_length(rows) + n * enc.proj_dim))
        for (i in range64(n * enc.proj_dim)) {
            rows |> push(st.out[i])   // nolint:PERF006,LINT019 — ensure_capacity above IS the reserve; exact reserve() defeats geometric growth (O(chunks^2)); PERF006 fires at the downstream instantiation
        }
        total += n
        off += chunk
    }
    return total
}

//! One gemma4a transcription stream: the Gemma-4 decoder session + the Conformer encoder scratch.
struct Gemma4aAsrSession {
    qctx : Session = Session()
    g4st : Gemma4aState = Gemma4aState()
}

//! Gemma-4 E-series audio: multimodal chat model; the ASR rail drives a greedy transcription
//! turn. No timestamps; the model reasons then transcribes.
def gemma4a_asr_caps() : AsrCaps {
    var c = AsrCaps(translate = false, timestamps = AsrTimestamps.none,
                    streaming = false, prompt = false, default_lang = "en")
    c.languages <- ["en"]
    return <- c
}

//! The facade's session arm: a fresh decoder session (no language conditioning).
def create_gemma4a_asr_session(dec : Model; kv : KVDtype = KVDtype.automatic) : Gemma4aAsrSession =>
    <- Gemma4aAsrSession(qctx <- create_session_(dec, kv, kv))

// Gemma-4 E-series audio transcription: gemma4a Conformer encode + mm embedder, soft tokens spliced
// into the gemma-4 chat template, greedy decode until `<turn|>`/`<eos>` (emitted into the ids). The
// reasoning `<|channel>...<channel|>` prefix is stripped. Token-for-token vs llama-mtmd-cli --temp 0 --jinja.
def gemma4a_transcribe(dec : Model; enc : Gemma4aEncoder; var s : Gemma4aAsrSession;
                       samples : array<float> | #; blk : block<(seg : TranscribeSegment)>;
                       var detected_lang : string&) : int {
    var tp = ref_time_ticks()
    var inscope rows : array<float>
    let n_audio = gemma4a_encode_all(enc, s.g4st, samples, rows)
    asr_prof_add("g4a.encode", tp)

    let dim = dec.config.dim
    var inscope nl <- encode_(dec, "\n", false, false)
    // no-think turn: a bare user turn (no system/`<|think|>`) yields a deterministic transcription
    // — the reasoning channel is near-tie-brittle across float engines, so it is disabled here.
    var inscope head : array<int64>
    head |> push(special_id(dec, "<bos>"))
    head |> push(special_id(dec, "<|turn>"))
    head |> push_from(encode_(dec, "user", false, false))
    head |> push_from(nl)
    var inscope tmpl <- arch_chat("gemma4")
    head |> push(special_id(dec, tmpl.audio_pre.parts[0].s))
    var inscope tail : array<int64>
    tail |> push(special_id(dec, tmpl.audio_post.parts[0].s))
    tail |> push_from(encode_(dec, "Transcribe this audio.", false, false))
    tail |> push(special_id(dec, "<turn|>"))
    tail |> push_from(nl)
    tail |> push(special_id(dec, "<|turn>"))
    tail |> push_from(encode_(dec, "model", false, false))
    tail |> push_from(nl)

    let n_head = long_length(head)
    let npos = n_head + n_audio + long_length(tail)
    asr_ctx_guard(n_audio, npos, dec.config.seq_len)
    var inscope embd : array<float>
    media_body_rows_(dec, s.qctx, head, rows, n_audio, dim, tail, embd)

    s.qctx.n_past = 0l   // fresh sequence per transcribe
    tp = ref_time_ticks()
    eval_embd_body_(dec, s.qctx, embd, npos, 0l, 0l, int2(0))
    asr_prof_add("g4a.prefill", tp)

    let turn_end = special_id(dec, "<turn|>")
    let eos = special_id(dec, "<eos>")
    let max_new = dec.config.seq_len - npos - 1l
    var inscope one : array<int64>
    one |> resize(1)
    var inscope toks : array<int>
    var inscope raw : array<string>
    toks |> reserve(512)
    raw |> reserve(512)
    tp = ref_time_ticks()
    for (_i in range64(max_new)) {
        let ti = ref_time_ticks()
        let best = int(parallel_argmax(s.qctx.logits, long_length(s.qctx.logits)))
        toks |> push(best)
        if (int64(best) == turn_end || int64(best) == eos) {   // EOG: emitted into the ids, then stop
            break
        }
        raw |> push(piece_(dec, int64(best)))
        one[0] = int64(best)
        eval_(dec, s.qctx, one)
        asr_prof_add("g4a.dec.tok", ti)
    }
    asr_prof_add("g4a.decode", tp)

    // strip the reasoning channel: keep the text after the last `<channel|>` (the final transcription)
    let full = join(raw, "")
    var text = full
    let mark = rfind(full, "<channel|>")
    if (mark >= 0) {
        text = slice(full, mark + length("<channel|>"), length(full))
    }
    var inscope seg = TranscribeSegment(t0 = 0l, t1 = long_length(samples) * 100l / AUDIO_SAMPLE_RATE,
        text = strip(text))
    seg.tokens := toks
    detected_lang = "en"
    blk |> invoke(seg)
    return 1
}
