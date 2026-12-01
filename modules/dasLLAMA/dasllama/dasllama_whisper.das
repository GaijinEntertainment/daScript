options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_whisper shared public
options _cyclomatic_complexity = 0   // model forward/serialize walks mirror the model schema
options _function_length = 0   // same

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require math
require dasllama/dasllama_env  // the g_env_* knob globals ([EnvConfig] declarations; ENVIRONMENT.md is generated from them)
require daslib/fio
require daslib/array_boost
require daslib/apply
require daslib/archive
require strings
require dasllama/dasllama_plane public   // PlaneF/PlaneI8 — the borrowed weight planes; re-exported for deleters
require dasllama/dasllama_math
require dasllama/dasllama_par
require dasllama/dasllama_gguf
require dasllama/dasllama_unicode   // bytes_str: a vocabulary piece, a tensor record's name
require dasllama/dasllama_convert
require dasllama/dasllama_asr_types public   // TranscribeSegment/AsrCaps — the shared ASR floor
require dasllama/dasllama_audio
require dasllama/dasllama_tower
require dasllama/dasllama_common   // apply_box_profile_runtime for the whisper-image identity
require dasllama/dasllama_image
require dasllama/dasllama_tower_image
require dasllama/dasllama_tower_flavor   // [tower_flavor]: the family's GPU flavor seat

// Whisper-proper ASR: reads ggerganov/whisper.cpp ggml-*.bin models directly (drop-in HF
// models, no converter), reuses the validated encoder tower from dasllama_audio, adds the
// text decoder with cross-attention and the greedy transcription driver. Oracle =
// whisper.cpp CPU greedy — see whisper_plan.md for the container layout and driver rules.

// ===== model =====

//! A loaded whisper.cpp model: encoder tower (dasllama_audio's AudioTower, gelu_tanh flavor),
//! decoder weight blob + offsets, byte-level vocab, mel filterbank from the file, and the
//! special-token protocol ids (shifted by the language count on multilingual vocabs).
struct WhisperModel {
    n_vocab : int64
    n_text_ctx : int64
    n_text_state : int64
    n_text_head : int64
    n_text_layer : int64
    eps : float = 1e-5
    multilingual : bool
    n_lang : int64
    tok_eot : int
    tok_sot : int
    tok_translate : int
    tok_transcribe : int
    tok_solm : int
    tok_prev : int
    tok_nosp : int
    tok_not : int
    tok_beg : int
    tok_space : int    // id of " " (suppress_blank's second victim)
    vocab : array<string>    // id -> raw bytes; synthesized tail ids (specials/timestamps) are ""
    filters : PlaneF = PlaneF()   // mel filterbank [n_mel][201], loaded from the file
    mel : WhisperMelPlan = WhisperMelPlan()   // hoisted hann + transposed DFT twiddles
    enc : AudioTower = AudioTower()
    dblob : PlaneF = PlaneF()
    dq8 : bool = false        // decoder GEMMs quantized: dqblob/dqscales carry the Q8_0 image
    dqblob : PlaneI8 = PlaneI8()   // dense GEMM-only Q8_0 planes (dblob keeps just the non-GEMM rest)
    dqscales : PlaneF = PlaneF()   // per-32-block scales, indexed at woff/32
    dqlayers_off : int64 = 0l      // q8 layout: per-layer GEMM base/stride in the dense dqblob
    dqlayer_stride : int64 = 0l
    d_te_q_off : int64 = 0l        // the tied token embedding on the q8 lane, in dqblob once: the logits GEMV and the lookups read it
    d_pe_off : int64
    d_te_off : int64               // the token embedding's fp32 rows in dblob on the f32 decoder; -1 on the q8 lane
    d_ln_w_off : int64
    d_ln_b_off : int64
    dlayers_off : int64
    dlayer_stride : int64
    image_map : void?         // non-null when the planes borrow a .dlim image (dasllama_image)
    image_bytes : uint64
}

// planes borrow; vocab (meta-carried) and the mel plan (rebuilt at load) are owned
def finalize(var t : WhisperModel) {
    apply(t) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo is_array(field)) {
            delete field
        } static_elif (typeinfo is_struct(field)) {
            delete field
        }
    }
    if (t.image_map != null) {
        image_backing_release(t.image_map, t.image_bytes)
        t.image_map = null
        t.image_bytes = 0ul
    }
}

// the tripwire: serialize_image_meta(WhisperModel) covers 27 fields (vocab rides the meta
// blob — string arrays can't be raw planes; enc reuses AudioTower's list); mel (rebuilt at
// load) + image_map + image_bytes are deliberate skips.
let private WHISPER_META_FIELDS = 30 + 3

// every meta-carried WhisperModel field, explicitly, both directions (see dasllama_image)
def private serialize_image_meta(var arch : Archive; var t : WhisperModel) {
    verify(count_meta_fields(t) == WHISPER_META_FIELDS)   // grew WhisperModel? extend this list
    arch |> serialize_raw(t.n_vocab)
    arch |> serialize_raw(t.n_text_ctx)
    arch |> serialize_raw(t.n_text_state)
    arch |> serialize_raw(t.n_text_head)
    arch |> serialize_raw(t.n_text_layer)
    arch |> serialize_raw(t.eps)
    arch |> serialize_raw(t.multilingual)
    arch |> serialize_raw(t.n_lang)
    arch |> serialize_raw(t.tok_eot)
    arch |> serialize_raw(t.tok_sot)
    arch |> serialize_raw(t.tok_translate)
    arch |> serialize_raw(t.tok_transcribe)
    arch |> serialize_raw(t.tok_solm)
    arch |> serialize_raw(t.tok_prev)
    arch |> serialize_raw(t.tok_nosp)
    arch |> serialize_raw(t.tok_not)
    arch |> serialize_raw(t.tok_beg)
    arch |> serialize_raw(t.tok_space)
    serialize_strings(arch, t.vocab)
    serialize_image_meta(arch, t.enc)
    arch |> serialize_raw(t.dq8)
    arch |> serialize_raw(t.d_pe_off)
    arch |> serialize_raw(t.d_te_off)
    arch |> serialize_raw(t.dqlayers_off)
    arch |> serialize_raw(t.dqlayer_stride)
    arch |> serialize_raw(t.d_te_q_off)
    arch |> serialize_raw(t.d_ln_w_off)
    arch |> serialize_raw(t.d_ln_b_off)
    arch |> serialize_raw(t.dlayers_off)
    arch |> serialize_raw(t.dlayer_stride)
}

def private image_post_load(var t : WhisperModel) {
    whisper_te_rows_reader(t)
    t.mel <- build_whisper_mel_plan(AUDIO_N_FFT)   // derived tables — the parse-at-load carve-out
}

//! The mint-side carrier: ``e`` holds every scalar the meta blob carries (vocab included), the
//! arrays hold the plane bytes; ``enc`` is the nested tower's byte group (sections `enc.fblob`).
//! Public because the staged read is the only non-image form a suite can check against.
struct WhisperStaging {
    e : WhisperModel = WhisperModel()
    filters : array<float>
    dblob : array<float>
    dqblob : array<int8>
    dqscales : array<float>
    @exact_size dqscales16 : array<uint16>   //!< a GPU flavor's decoder q8 scales in their source form (`TowerSrc`), never in an image
    enc : AudioTowerPlanes = AudioTowerPlanes()
    @exact_size devrows : array<float>   //!< a GPU staging's encoder stem first conv where its piece takes it (`audio_conv1_piece_only`), never in an image
}

def private serialize_image_meta(var arch : Archive; var st : WhisperStaging) {
    serialize_image_meta(arch, st.e)
}

def finalize(var st : WhisperStaging) {
    delete_staging(st)
}

[unused_argument(st)]
def private image_post_load(var st : WhisperStaging) {}

// Per-layer decoder tensor offsets inside dblob, in layout order (24 tensors: self-attn
// block, cross-attn block, mlp block; both k projections have no bias).
struct DecLayerOffs {
    ln1_w : int64
    ln1_b : int64
    q_w : int64
    q_b : int64
    k_w : int64
    v_w : int64
    v_b : int64
    o_w : int64
    o_b : int64
    cln_w : int64
    cln_b : int64
    cq_w : int64
    cq_b : int64
    ck_w : int64
    cv_w : int64
    cv_b : int64
    co_w : int64
    co_b : int64
    ln2_w : int64
    ln2_b : int64
    fc1_w : int64
    fc1_b : int64
    fc2_w : int64
    fc2_b : int64
}

def dec_layer_offsets(w : WhisperModel; l : int64) : DecLayerOffs {
    let d = w.n_text_state
    let ff = 4l * d
    if (w.dq8) {
        // compact q8 layout — field-for-field the order whisper_dec_quantize's walk writes
        var og = w.dqlayers_off + l * w.dqlayer_stride
        var of = w.dlayers_off + l * w.dlayer_stride
        var q = DecLayerOffs()
        q.ln1_w = of; of += d
        q.ln1_b = of; of += d
        q.q_w = og; og += d * d
        q.q_b = of; of += d
        q.k_w = og; og += d * d
        q.v_w = og; og += d * d
        q.v_b = of; of += d
        q.o_w = og; og += d * d
        q.o_b = of; of += d
        q.cln_w = of; of += d
        q.cln_b = of; of += d
        q.cq_w = og; og += d * d
        q.cq_b = of; of += d
        q.ck_w = og; og += d * d
        q.cv_w = og; og += d * d
        q.cv_b = of; of += d
        q.co_w = og; og += d * d
        q.co_b = of; of += d
        q.ln2_w = of; of += d
        q.ln2_b = of; of += d
        q.fc1_w = og; og += ff * d
        q.fc1_b = of; of += ff
        q.fc2_w = og; og += d * ff
        q.fc2_b = of; of += d
        return q
    }
    var o = w.dlayers_off + l * w.dlayer_stride
    var r = DecLayerOffs()
    r.ln1_w = o; o += d
    r.ln1_b = o; o += d
    r.q_w = o; o += d * d
    r.q_b = o; o += d
    r.k_w = o; o += d * d
    r.v_w = o; o += d * d
    r.v_b = o; o += d
    r.o_w = o; o += d * d
    r.o_b = o; o += d
    r.cln_w = o; o += d
    r.cln_b = o; o += d
    r.cq_w = o; o += d * d
    r.cq_b = o; o += d
    r.ck_w = o; o += d * d
    r.cv_w = o; o += d * d
    r.cv_b = o; o += d
    r.co_w = o; o += d * d
    r.co_b = o; o += d
    r.ln2_w = o; o += d
    r.ln2_b = o; o += d
    r.fc1_w = o; o += ff * d
    r.fc1_b = o; o += ff
    r.fc2_w = o; o += d * ff
    r.fc2_b = o; o += d
    return r
}

// 8 square mats + 2 mlp mats (4d·d each) + 13 d-vectors + fc1 bias (4d)
def dec_layer_stride(d : int64) : int64 => 16l * d * d + 17l * d

// ===== decoder Q8 rail (the tower recipe on dblob: whole-blob Q8_0 image + per-region repack) =====

// repack one decoder GEMM region for the active backend — tw_repack's twin (scales index at
// woff/32 ⇒ woff must be 32-aligned); an n%32!=0 region stays fp32, wm_mm falls back per
// call on the same condition
[mint_only(description = "this converts a whisper decoder GEMM region's row-major Q8_0 planes into the active backend's interleave")]
def private wm_repack(var dqblob : array<int8>; var dqscales : array<float>; woff, n, d : int64) {
    if (n % 32l != 0l) {
        return
    }
    if (woff % 32l != 0l) {
        panic("whisper decoder q8: GEMM weight at {woff} is not 32-aligned")
    }
    repack_q8q8_weight(dqblob, dqscales, woff, n, d)
}

//! The loaded precision as ``<encoder>/<decoder>`` — whisper's half of the facade's
//! [[asr_exec_fmt]] stamp.
def whisper_exec_fmt(w : WhisperModel) : string =>
    "{tower_lane_fmt(w.enc.q8, w.enc.gemm_f16)}/{w.dq8 ? "q8" : "f32"}"

//! Whisper's encode-total ``asr_prof`` bucket (the facade's [[asr_encode_bucket]] arm).
def whisper_encode_bucket : string => "wh.encode_total"

//! Quantizes the decoder's GEMM set to Q8_0 COMPACT planes: per-layer self/cross mats + fc1/fc2
//! dense in dqblob, the tied token embedding there once (the logits GEMV reads it, a lookup
//! dequantizes its row - `whisper_te_rows`); dblob is replaced by the non-GEMM remainder.
[mint_only(root = true, description = "this mints whisper's decoder GEMM set into Q8_0 planes")]
def whisper_dec_quantize(var st : WhisperStaging) {
    let d = st.e.n_text_state
    let ff = 4l * d
    if (d % 32l != 0l) {
        panic("whisper decoder q8: n_text_state {d} is not a 32-multiple - the compact layout cannot serve this decoder")
    }
    let qlayer = 16l * d * d
    let qtotal = st.e.n_text_layer * qlayer + st.e.n_vocab * d
    st.dqblob |> reserve_resize(qtotal)
    st.dqscales |> reserve_resize(qtotal / 32l)
    var nf : array<float>
    nf |> reserve_resize(long_length(st.dblob) - qtotal)
    var og = 0l
    var of = 0l
    st.e.d_pe_off = tq_keep(nf, st.dblob, of, st.e.d_pe_off, st.e.n_text_ctx * d)
    st.e.d_te_q_off = tq_quant(st.dqblob, st.dqscales, st.dblob, og, st.e.d_te_off, st.e.n_vocab * d)
    st.e.d_te_off = -1l
    st.e.dqlayers_off = og
    st.e.dqlayer_stride = qlayer
    let old_base = st.e.dlayers_off
    let old_stride = st.e.dlayer_stride
    let new_base = of
    for (l in range64(st.e.n_text_layer)) {
        var oo = old_base + l * old_stride
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // ln1_w
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // ln1_b
        tq_quant(st.dqblob, st.dqscales, st.dblob, og, oo, d * d); oo += d * d     // q_w
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // q_b
        tq_quant(st.dqblob, st.dqscales, st.dblob, og, oo, d * d); oo += d * d     // k_w
        tq_quant(st.dqblob, st.dqscales, st.dblob, og, oo, d * d); oo += d * d     // v_w
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // v_b
        tq_quant(st.dqblob, st.dqscales, st.dblob, og, oo, d * d); oo += d * d     // o_w
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // o_b
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // cln_w
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // cln_b
        tq_quant(st.dqblob, st.dqscales, st.dblob, og, oo, d * d); oo += d * d     // cq_w
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // cq_b
        tq_quant(st.dqblob, st.dqscales, st.dblob, og, oo, d * d); oo += d * d     // ck_w
        tq_quant(st.dqblob, st.dqscales, st.dblob, og, oo, d * d); oo += d * d     // cv_w
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // cv_b
        tq_quant(st.dqblob, st.dqscales, st.dblob, og, oo, d * d); oo += d * d     // co_w
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // co_b
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // ln2_w
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // ln2_b
        tq_quant(st.dqblob, st.dqscales, st.dblob, og, oo, ff * d); oo += ff * d   // fc1_w
        tq_keep(nf, st.dblob, of, oo, ff); oo += ff                                // fc1_b
        tq_quant(st.dqblob, st.dqscales, st.dblob, og, oo, d * ff); oo += d * ff   // fc2_w
        tq_keep(nf, st.dblob, of, oo, d); oo += d                                  // fc2_b
    }
    st.e.dlayers_off = new_base
    st.e.dlayer_stride = 17l * d
    st.e.d_ln_w_off = tq_keep(nf, st.dblob, of, st.e.d_ln_w_off, d)
    st.e.d_ln_b_off = tq_keep(nf, st.dblob, of, st.e.d_ln_b_off, d)
    verify(og == qtotal)
    delete st.dblob
    st.dblob <- nf
    st.e.dq8 = true
    tower_stage_scales_src(st.dqscales, st.dqscales16)
    if (!tower_repack_backend()) {
        return   // row-major backend reads the dense Q8_0 planes as-is
    }
    wm_repack(st.dqblob, st.dqscales, st.e.d_te_q_off, d, st.e.n_vocab)
    for (l in range64(st.e.n_text_layer)) {
        let lo = dec_layer_offsets(st.e, l)   // dq8 is set: dense offsets
        wm_repack(st.dqblob, st.dqscales, lo.q_w, d, d)
        wm_repack(st.dqblob, st.dqscales, lo.k_w, d, d)
        wm_repack(st.dqblob, st.dqscales, lo.v_w, d, d)
        wm_repack(st.dqblob, st.dqscales, lo.o_w, d, d)
        wm_repack(st.dqblob, st.dqscales, lo.cq_w, d, d)
        wm_repack(st.dqblob, st.dqscales, lo.ck_w, d, d)
        wm_repack(st.dqblob, st.dqscales, lo.cv_w, d, d)
        wm_repack(st.dqblob, st.dqscales, lo.co_w, d, d)
        wm_repack(st.dqblob, st.dqscales, lo.fc1_w, d, 4l * d)
        wm_repack(st.dqblob, st.dqscales, lo.fc2_w, 4l * d, d)
    }
}

// q8 route for a decoder GEMM: activation image (xq, xs) pre-quantized by the caller so
// q/k/v (and every layer's ck/cv off one encode) share one requant; falls back to the fp32
// blob when the region wasn't quantizable (same n%32 condition as wm_repack)
def private wm_mm(w : WhisperModel; var y : array<float>; woff : int64; x : array<float>;
                  xq : array<int8>; xs : array<float>; n, d, npos : int64) {
    if (w.dq8 && n % 32l == 0l) {
        matmul_q8q8_batch(y, w.dqblob, w.dqscales, woff, xq, xs, n, d, npos)
    } else {
        mm_blob_b(y, w.dblob, woff, x, n, d, npos)
    }
}

def private wm_requant(w : WhisperModel; x : array<float>; n, npos : int64; var xq : array<int8>; var xs : array<float>) {
    if (w.dq8 && n % 32l == 0l) {
        asr_requant_rows_q8(x, n, npos, xq, xs)
    }
}

// requant-and-multiply for single-consumer activations
def private wm_mm_rq(w : WhisperModel; var y : array<float>; woff : int64; x : array<float>;
                     var xq : array<int8>; var xs : array<float>; n, d, npos : int64) {
    wm_requant(w, x, n, npos, xq, xs)
    wm_mm(w, y, woff, x, xq, xs, n, d, npos)
}

// ===== ggml bin container parsing =====

// One tensor's location in the bin: ggml ttype (0=f32, 1=f16, 8=q8_0), element count, absolute
// byte offset of the raw data (which follows the name with NO alignment padding).
struct private WTensorRec {
    ttype : int
    n_elem : int64
    off : int64
}

let private GGML_FTYPE_MOSTLY_Q8_0 = 7   //!< the file type whisper.cpp's quantizer stamps a q8_0 bin with

// Read a tensor's raw data (f32, f16 or Q8_0 blocks) into dst[dst_off..) as fp32. Byte-wise reads — the
// bin stores tensor data unaligned.
def private wt_read(recs : table<string; WTensorRec>; b : array<uint8> | #; name : string;
                    var dst : array<float>; dst_off, n : int64) {
    if (!key_exists(recs, name)) {
        panic("dasLLAMA whisper: missing tensor '{name}' in model file")
    }
    let r = recs?[name] ?? default<WTensorRec>
    if (r.n_elem != n) {
        panic("dasLLAMA whisper: tensor '{name}' has {r.n_elem} elements, want {n}")
    }
    ggml_bin_read_f32(b, r.ttype, r.off, n, dst, dst_off)
}

// Conv1d weight (flat [c_out][c_in][k=3], k contiguous — torch layout) permuted to the
// im2col column order W'[o][dk·C + c] the encoder's frontend expects.
def private wt_read_conv_permuted(recs : table<string; WTensorRec>; b : array<uint8> | #; name : string;
                                  var blob : array<float>; off : int64; c_out, c_in : int64) {
    var raw : array<float>
    raw |> reserve_resize(int(c_out * c_in * 3l))
    wt_read(recs, b, name, raw, 0l, c_out * c_in * 3l)
    for (o in range64(c_out)) {
        for (c in range64(c_in)) {
            for (k in range64(3l)) {
                blob[off + o * c_in * 3l + k * c_in + c] = raw[o * c_in * 3l + c * 3l + k]
            }
        }
    }
}

//! the baked-image family tag for an (enc, dec) quant pair; `enc_f16` a GPU home's f16 encoder beside the q8 decoder
def private whisper_tag(enc_q8, dec_q8 : bool; enc_f16 : bool = false) : string {
    if (enc_q8 && !dec_q8) {
        panic("dasLLAMA whisper: enc-q8/dec-f32 is not a served combination")
    }
    return enc_q8 ? "whisper-q8" : (dec_q8 ? (enc_f16 ? "whisper-f16-q8" : "whisper-f32-q8") : "whisper-f32")
}

//! Loads a whisper.cpp ggml-*.bin model (f32/f16 only; verified byte-for-byte against the
//! reference loader). Like ``load_model``, caches a box/knob-specific PREPARED IMAGE for fast
//! reload; ``DASLLAMA_IMAGE=0`` disables it, a ``.dlim`` path loads one directly.
def load_whisper_model(path : string; q8 : bool = false) : WhisperModel =>
    <- load_whisper_model(path, q8, q8)

//! The per-half form: ``enc_q8`` quantizes the encoder, ``dec_q8`` the decoder. The exact encoder beside the q8 decoder is
//! (false, true) - `set_asr_tower_fp32` routes here through the facade; a GPU home serves that encoder on its f16 lane.
def load_whisper_model(path : string; enc_q8, dec_q8 : bool) : WhisperModel {
    let dlim = path |> ends_with(".dlim")
    let dev = dlim ? tower_dlim_dev(g_whisper_flavor) : tower_dev_flavor(g_whisper_flavor, enc_q8)
    if (!dlim && !dec_q8 && dev != TowerDev.none) {
        panic("dasLLAMA whisper: the {tower_dev_home_name(dev)} home is asked, and '{path}' was asked with an f32 decoder - a GPU home's decoder serves the q8 one alone; load it with the q8 decoder")
    }
    let enc_f16 = dec_q8 && (dlim ? !enc_q8 && image_tag_lane(image_family_tag(path)) == whisper_tag(false, true, true) : tower_lane_f16(enc_q8, dev))
    if (dlim && enc_f16) {
        tower_dlim_half_open(dev, "whisper")
    }
    let tag = whisper_tag(enc_q8, dec_q8, enc_f16)
    announce_lane("whisper encoder", enc_q8, enc_f16, "set_asr_tower_fp32 / set_asr_fp32", !enc_q8 && !audio_lane_asked(false), false)
    if (dev != TowerDev.none) {
        var m <- load_staged_image_src(path, tag, "whisper", "source model", type<WhisperModel>, dev, g_whisper_flavor.bake,
                                       WHISPER_DEV_CONSUMED) {
            return <- stage_whisper_model(path, enc_q8, dec_q8, enc_f16)
        }
        audio_conv1_reader(m.enc)
        return <- m
    }
    return <- load_through_image(path, tag, "whisper", "source model", type<WhisperModel>, $(img : string; var out : WhisperModel) {
        return stream_whisper_model(path, enc_q8, dec_q8, img, tag, out)
    }, $ [unused_argument(t)] (t : WhisperModel) => true, $ [unused_argument(t, src)] (t : WhisperModel; src : string) {})
}

//! `load_whisper_model` for a prepared image its host holds in memory (`ARCHITECTURE_IMAGE.md#image-borrowed-memory`): the
//! lane the image was baked on serves, and the bytes stay the host's for as long as the model lives.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-borrowed-memory")]
def load_whisper_model(base : void?; bytes : uint64) : WhisperModel {
    var w <- load_through_memory(base, bytes, "whisper-", "whisper", type<WhisperModel>,
                                 $(m : WhisperModel) => "{m.enc.n_layer} encoder layers, vocab {m.n_vocab}")
    audio_conv1_reader(w.enc)
    return <- w
}

[init]
def private register_whisper_image_tags {
    register_image_family_tag("whisper-q8")
    register_image_family_tag("whisper-f32", true)   // config-free: the exact lane's planes are the file's own, no box property shapes them
    register_image_family_tag("whisper-f32-q8")
    register_image_family_tag("whisper-f16-q8")
    register_tower_dev_tags("whisper-q8")
    register_tower_dev_tags("whisper-f32-q8")
    register_tower_dev_tags("whisper-f16-q8")
}

//! A GPU driver's whisper flavor (`#tower-dev-block`): the backend whose image it mints, whether its chains serve an encoder lane,
//! and the bake that writes the driver's device block off the image's planes and the GEMMs' source form (`TowerSrc`: the
//! encoder's in `q` / `s16`, the decoder's in `xq` / `xs16`) - the encoder's and the decoder's pieces in the encoder tower's one block
[tower_flavor(family = "whisper", model = "WhisperModel")]
struct WhisperFlavor {}

let private WHISPER_DEV_CONSUMED <- ["enc.qblob", "enc.qscales16", "dqblob", "dqscales16"]   //! the planes a whisper bake converts
let WHISPER_DEV_CHUNK = 8l   //! the rows a GPU-flavored model's decode hands the device seat at once: every home's step cap covers it

//! the GPU home whose chains serve the loaded model's encoder on its lane (its image's flavor, where that driver serves the lane), else `none`: the CPU
def whisper_device_home(w : WhisperModel) : TowerDev {
    let dev = w.enc.dev_backend
    return TowerDev.none if (dev == TowerDev.none || g_whisper_flavor.backend != dev || !invoke(g_whisper_flavor.serves, w.enc.q8))
    return dev
}

// One tensor's place in a destination blob — the SAME list drives staged reader and streamed mint.
struct private WFillJob {
    name : string          // tensor name in the bin
    off : int64            // element offset in the destination blob
    n : int64              // element count
    conv_cin : int64 = 0l  // != 0: conv weight, permute [cout][cin][3] -> im2col on the way in
    gemm_n : int64 = 0l    // != 0: a repacked GEMM region with this contraction width
}

def private wjob(var jobs : array<WFillJob>; name : string; off, n : int64;
                 conv_cin : int64 = 0l; gemm_n : int64 = 0l) {
    jobs |> emplace(WFillJob(name = name, off = off, n = n, conv_cin = conv_cin, gemm_n = gemm_n))
}

//! the jobs whose tensor the bin stores Q8_0 and lands unpermuted: the blob ranges `tq_quant` splits as stored
def private wjobs_stored_q8(recs : table<string; WTensorRec>; jobs : array<WFillJob>) : array<TqStoredQ8> {
    return <- [for (j in jobs); TqStoredQ8(off = j.off, n = j.n, at = (recs?[j.name] ?? default<WTensorRec>).off);
        where j.conv_cin == 0l && (recs?[j.name] ?? default<WTensorRec>).ttype == GGML_TYPE_Q8_0]
}

//! a q8 plane's job the bin stores Q8_0 split as stored into `q8s` / `qss` at 0; false = another type, which the mint quantizes
[mint_only(root = true, description = "this mints a whisper q8 job's planes off the bin's Q8_0 blocks")]
def private wjob_split_q8(recs : table<string; WTensorRec>; b : array<uint8> | #; j : WFillJob; var q8s : array<int8>;
                          var qss : array<float>) : bool {
    let r = recs?[j.name] ?? default<WTensorRec>
    return false if (j.conv_cin != 0l || r.ttype != GGML_TYPE_Q8_0)
    if (r.n_elem != j.n) {
        panic("dasLLAMA whisper: tensor '{j.name}' has {r.n_elem} elements, want {j.n}")
    }
    ggml_bin_split_q8_0(b, r.off, j.n, q8s, qss, 0l, 0l)
    return true
}

// replay one job into an owned blob (the staged reader's inner step)
def private wjob_read(recs : table<string; WTensorRec>; b : array<uint8> | #;
                      j : WFillJob; var dst : array<float>; base : int64) {
    if (j.conv_cin != 0l) {
        wt_read_conv_permuted(recs, b, j.name, dst, base + j.off, j.n / (j.conv_cin * 3l), j.conv_cin)
    } else {
        wt_read(recs, b, j.name, dst, base + j.off, j.n)
    }
}

//! Mint a served model from a staged read WITHOUT touching disk — the off-rail control for suites.
def mint_whisper_model(var st : WhisperStaging; var out : WhisperModel; q8 : bool = false) {
    cache_via_image_staged(st, out, "", whisper_tag(q8, q8))
}

//! The per-half mint twin — the staged content (which halves ``stage_whisper_model`` quantized)
//! must match the tag's pair.
//! `dev` names the GPU flavor (the staging read under `with_tower_dev_staging(dev)`), `none` the CPU image (`tower_mint_flavor`).
def mint_whisper_model(var st : WhisperStaging; var out : WhisperModel; enc_q8, dec_q8 : bool; dev : TowerDev = TowerDev.none) {
    let lane = whisper_tag(enc_q8, dec_q8, st.e.enc.gemm_f16)
    tower_mint_flavor_src(st, out, lane, "whisper", dev, g_whisper_flavor, WHISPER_DEV_CONSUMED)
    audio_conv1_reader(out.enc)
}

//! The ggml-bin reader proper: scalars land in the served model, plane bytes in the staging
//! arrays beside it. Nothing here is servable — the image build is what produces a live model.
def stage_whisper_model(path : string; q8 : bool = false) : WhisperStaging =>
    <- stage_whisper_model(path, q8, q8)

//! The per-half staging twin (see ``load_whisper_model``'s per-half form for the pair's meaning), the encoder's halfword lane
//! the running staging's (`tower_staging_f16`).
def stage_whisper_model(path : string; enc_q8, dec_q8 : bool) : WhisperStaging =>
    <- stage_whisper_model(path, enc_q8, dec_q8, dec_q8 && tower_staging_f16(enc_q8))

//! The per-half staging twin with the encoder's halfword lane `enc_f16` handed in (the load's).
def stage_whisper_model(path : string; enc_q8, dec_q8, enc_f16 : bool) : WhisperStaging {
    var st = WhisperStaging()
    let f = fopen(path, "rb")
    if (f == null) {
        panic("dasLLAMA whisper: cannot open model '{path}'")
    }
    fmap(f) $(var bytes : array<uint8>#) {
        var recs : table<string; WTensorRec>
        var encJobs, decJobs : array<WFillJob>
        let sz = whisper_index(bytes, int64(stat(path).size), st, recs, encJobs, decJobs)
        st.enc.fblob |> reserve_resize(sz.enc_len)
        for (j in encJobs) {
            wjob_read(recs, bytes, j, st.enc.fblob, 0l)
        }
        if (enc_q8) {
            var inscope stored <- wjobs_stored_q8(recs, encJobs)
            with_tq_stored_q8(bytes, stored) {
                tower_quantize(st.e.enc, st.enc, st.devrows)
            }
        } elif (enc_f16) {
            tower_halve(st.e.enc, st.enc, st.devrows)
        }
        st.dblob |> reserve_resize(sz.dec_len)
        for (j in decJobs) {
            wjob_read(recs, bytes, j, st.dblob, 0l)
        }
        if (dec_q8) {
            var inscope stored <- wjobs_stored_q8(recs, decJobs)
            with_tq_stored_q8(bytes, stored) {
                whisper_dec_quantize(st)
            }
        }
        delete recs
        delete encJobs
        delete decJobs
    }
    fclose(f)
    return <- st
}

// a job's dense-q8 membership: a marked GEMM whose contraction is a 32-multiple
def private wjob_quantizable(j : WFillJob) : bool => j.gemm_n != 0l && j.gemm_n % 32l == 0l


// quantizable-GEMM element total of a job list — the dense q-plane length
def private wq_total(jobs : array<WFillJob>) : int64 {
    var n = 0l
    for (j in jobs) {
        if (wjob_quantizable(j)) {
            n += j.n
        }
    }
    return n
}

//! the bytes job `j` appends to a streamed plane of `kind` (0 = fp32, 1 = q8 quants, 2 = q8 scales), 0 where the plane skips it:
//! under `q8` the fp32 plane keeps the non-GEMM jobs, and the q kinds take the quantizable GEMM jobs alone
def private wjob_emits(j : WFillJob; kind : int; q8 : bool) : int64 {
    let qz = q8 && wjob_quantizable(j)
    return qz ? 0l : j.n * 4l if (kind == 0)
    return 0l if (!qz)
    return kind == 1 ? j.n : (j.n / 32l) * 4l
}

//! the bytes `wstream_plane` writes for `kind` over `jobs`: every job's own bytes and, on the fp32 plane, the layout holes it zero-fills
[arch(at = "../ARCHITECTURE_IMAGE.md#image-sizing-exactness")]
def private wstream_plane_bytes(jobs : array<WFillJob>; kind : int; q8 : bool) : int64 {
    var cur = 0l
    var bytes = 0l
    for (j in jobs) {
        if (kind == 0) {
            bytes += max(j.off - cur, 0l) * 4l
            cur = j.off + j.n
        }
        bytes += wjob_emits(j, kind, q8)
    }
    return bytes
}

// stream one job list as a plane: per tensor, read+convert (+permute) into scratch, append.
// COMPACT split: fp32 keeps the non-GEMM jobs with the old layout's vector
// holes zero-filled; the q kinds walk only the quantizable GEMM jobs, densely.
def private wstream_plane(recs : table<string; WTensorRec>; b : array<uint8> | #;
                          jobs : array<WFillJob>;
                          kind : int;   // 0 = fp32, 1 = q8 quants, 2 = q8 scales
                          q8 : bool;    // compact split on (an fp32 mint streams every job into kind 0)
                          rep : bool;   // repack GEMM regions — same gate the eager quantizers take
                          var w : ImgWriter; var sections : array<ImgSection>; name : string) : bool {
    w_zeros(w, pad_to_page(w.cur) - w.cur)
    let at = w.cur
    var scratch : array<float>
    var q8s : array<int8>
    var qss : array<float>
    var cur = 0l
    for (j in jobs) {
        if (kind == 0) {
            if (j.off > cur) {
                // a layout hole no tensor fills (whisper's biasless k slots) — kept as zeros
                w_zeros(w, uint64((j.off - cur) * 4l))
            }
            cur = j.off + j.n   // a skipped GEMM advances the old-layout cursor without emitting
        }
        let emits = wjob_emits(j, kind, q8)
        continue if (emits == 0l)
        if (kind != 0 && long_length(q8s) < j.n) {
            q8s |> grow_resize(int(j.n))
            qss |> grow_resize(int(j.n / 32l))
        }
        if (kind == 0 || !wjob_split_q8(recs, b, j, q8s, qss)) {
            if (long_length(scratch) < j.n) {
                scratch |> grow_resize(int(j.n))
            }
            wjob_read(recs, b, j, scratch, -j.off)   // land the tensor at scratch[0]
            if (kind == 0) {
                unsafe {
                    w_append(w, addr<void?>(scratch[0]), uint64(emits))
                }
                continue
            }
            quantize_q8_0_into(scratch, j.n, q8s, qss, 0l, 0l)
        }
        if (rep) {
            repack_q8q8_weight(q8s, qss, 0l, j.gemm_n, j.n / j.gemm_n)
        }
        unsafe {
            if (kind == 1) {
                w_append(w, addr<void?>(q8s[0]), uint64(emits))
            } else {
                w_append(w, addr<void?>(qss[0]), uint64(emits))
            }
        }
    }
    delete scratch
    delete q8s
    delete qss
    sections |> push(ImgSection(name = name, off = at, bytes = w.cur - at))
    return w.ok
}

// offsets-only twin of whisper_dec_quantize's walk for the streamed mint (the
// streamed-vs-staged image cell gates that the two stay identical)
def private whisper_dec_compact_offsets(var e : WhisperModel) {
    let d = e.n_text_state
    var og = 0l
    var of = 0l
    e.d_pe_off = of; of += e.n_text_ctx * d
    e.d_te_q_off = og; og += e.n_vocab * d
    e.d_te_off = -1l
    e.dqlayers_off = og
    e.dqlayer_stride = 16l * d * d
    og += e.n_text_layer * e.dqlayer_stride
    e.dlayers_off = of
    e.dlayer_stride = 17l * d
    of += e.n_text_layer * e.dlayer_stride
    e.d_ln_w_off = of; of += d
    e.d_ln_b_off = of; of += d
    e.dq8 = true
}

//! The STREAMED whisper mint — Phase 3 of the audio rail: the big planes transcode from the
//! source mapping straight into the writer and never materialize. The staging carrier holds
//! only scalars, the vocab, and the filterbank; peak drops from whole-model to one tensor.
def private stream_whisper_model(path : string; enc_q8, dec_q8 : bool; img, tag : string; var out : WhisperModel) : bool {
    let f = fopen(path, "rb")
    if (f == null) {
        panic("dasLLAMA whisper: cannot open model '{path}'")
    }
    var wrote = false
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope st = WhisperStaging()
        var recs : table<string; WTensorRec>
        var encJobs, decJobs : array<WFillJob>
        whisper_index(bytes, int64(stat(path).size), st, recs, encJobs, decJobs)
        // the streamed meta must carry the compact offsets the eager quantizers write
        if (enc_q8) {
            tower_compact_offsets(st.e.enc)
        }
        if (dec_q8) {
            whisper_dec_compact_offsets(st.e)
        }
        // no selected backend = flat Q8_0 image, same repack gate the eager quantizers take
        let bk = tower_repack_backend()
        let rep_enc = enc_q8 && bk
        let rep_dec = dec_q8 && bk
        var extra = section_bytes(wstream_plane_bytes(encJobs, 0, enc_q8)) + section_bytes(wstream_plane_bytes(decJobs, 0, dec_q8))
        if (enc_q8) {
            extra += section_bytes(wstream_plane_bytes(encJobs, 1, true)) + section_bytes(wstream_plane_bytes(encJobs, 2, true))
        }
        if (dec_q8) {
            extra += section_bytes(wstream_plane_bytes(decJobs, 1, true)) + section_bytes(wstream_plane_bytes(decJobs, 2, true))
        }
        wrote = cache_via_image_staged_hooked(st, out, img, extra, tag, "q8") $(name : string;
                                                                                var w : ImgWriter; var sections : array<ImgSection>) {
            if (name == "dblob") {
                return wstream_plane(recs, bytes, decJobs, 0, dec_q8, rep_dec, w, sections, name)
            }
            if (name == "enc.fblob") {
                return wstream_plane(recs, bytes, encJobs, 0, enc_q8, rep_enc, w, sections, name)
            }
            if (dec_q8 && name == "dqblob") {
                return wstream_plane(recs, bytes, decJobs, 1, dec_q8, rep_dec, w, sections, name)
            }
            if (dec_q8 && name == "dqscales") {
                return wstream_plane(recs, bytes, decJobs, 2, dec_q8, rep_dec, w, sections, name)
            }
            if (enc_q8 && name == "enc.qblob") {
                return wstream_plane(recs, bytes, encJobs, 1, enc_q8, rep_enc, w, sections, name)
            }
            if (enc_q8 && name == "enc.qscales") {
                return wstream_plane(recs, bytes, encJobs, 2, enc_q8, rep_enc, w, sections, name)
            }
            return false   // filters (small) and the q8 planes of an fp32 mint stage normally
        }
        delete recs
        delete encJobs
        delete decJobs
    }
    fclose(f)
    return wrote
}

// Parse everything EXCEPT tensor data: hparams, filterbank, vocab, token ids, both blob
// layouts — and emit the fill-job lists that name every tensor's place in them.
def private whisper_index(bytes : array<uint8> | #; n_bytes : int64; var st : WhisperStaging;
                          var recs : table<string; WTensorRec>;
                          var encJobs, decJobs : array<WFillJob>) : tuple<enc_len : int64; dec_len : int64> {
    var o = 0l
    if (rd_u32(bytes, o) != ASR_GGML_MAGIC) {
        panic("dasLLAMA whisper: bad magic (want ggml 0x67676d6c)")
    }
    o += 4l

    // 11 i32 hparams
    st.e.n_vocab = int64(rd_i32(bytes, o)); o += 4l
    let n_audio_ctx = int64(rd_i32(bytes, o)); o += 4l
    let n_audio_state = int64(rd_i32(bytes, o)); o += 4l
    let n_audio_head = int64(rd_i32(bytes, o)); o += 4l
    let n_audio_layer = int64(rd_i32(bytes, o)); o += 4l
    st.e.n_text_ctx = int64(rd_i32(bytes, o)); o += 4l
    st.e.n_text_state = int64(rd_i32(bytes, o)); o += 4l
    st.e.n_text_head = int64(rd_i32(bytes, o)); o += 4l
    st.e.n_text_layer = int64(rd_i32(bytes, o)); o += 4l
    let n_mels = int64(rd_i32(bytes, o)); o += 4l
    let ftype = rd_i32(bytes, o) % 1000; o += 4l
    if (ftype != GGML_TYPE_F32 && ftype != GGML_TYPE_F16 && ftype != GGML_FTYPE_MOSTLY_Q8_0) {
        panic("dasLLAMA whisper: unsupported ftype {ftype} (f32, f16 and q8_0 bins load)")
    }

    // mel filterbank
    let filt_mel = int64(rd_i32(bytes, o)); o += 4l
    let filt_fft = int64(rd_i32(bytes, o)); o += 4l
    if (filt_mel != n_mels || filt_fft != AUDIO_N_FFT / 2l + 1l) {
        panic("dasLLAMA whisper: filterbank is {filt_mel}x{filt_fft}, want {n_mels}x{AUDIO_N_FFT / 2l + 1l}")
    }
    st.filters |> resize(int(filt_mel * filt_fft))
    for (i in range64(filt_mel * filt_fft)) {
        st.filters[i] = rd_f32(bytes, o + i * 4l)
    }
    o += filt_mel * filt_fft * 4l
    st.e.mel <- build_whisper_mel_plan(AUDIO_N_FFT)

    // vocab: raw byte tokens; hparams tail ids (specials/timestamps) have no bytes
    let n_vocab_file = int64(rd_i32(bytes, o)); o += 4l
    st.e.vocab |> resize(int(st.e.n_vocab))
    for (i in range64(n_vocab_file)) {
        let len = int64(rd_u32(bytes, o)); o += 4l
        st.e.vocab[i] = bytes_str(bytes, o, len)
        o += len
    }

    // special-token id math (English-only base ids + multilingual shift)
    st.e.multilingual = st.e.n_vocab >= 51865l
    st.e.n_lang = st.e.n_vocab - 51765l - (st.e.multilingual ? 1l : 0l)
    st.e.tok_eot = 50256
    st.e.tok_sot = 50257
    st.e.tok_translate = 50357
    st.e.tok_transcribe = 50358
    st.e.tok_solm = 50359
    st.e.tok_prev = 50360
    st.e.tok_nosp = 50361
    st.e.tok_not = 50362
    st.e.tok_beg = 50363
    if (st.e.multilingual) {
        st.e.tok_eot++
        st.e.tok_sot++
        let dt = int(st.e.n_lang) - 98
        st.e.tok_translate += dt
        st.e.tok_transcribe += dt
        st.e.tok_solm += dt
        st.e.tok_prev += dt
        st.e.tok_nosp += dt
        st.e.tok_not += dt
        st.e.tok_beg += dt
    }
    st.e.tok_space = -1
    for (i in range64(n_vocab_file)) {
        if (st.e.vocab[i] == " ") {
            st.e.tok_space = int(i)
            break
        }
    }

    // tensor directory: records until EOF, data immediately after each name
    while (o + 12l <= n_bytes) {
        let nd = rd_i32(bytes, o)
        let nl = int64(rd_i32(bytes, o + 4l))
        let tt = rd_i32(bytes, o + 8l)
        o += 12l
        if (tt != GGML_TYPE_F32 && tt != GGML_TYPE_F16 && tt != GGML_TYPE_Q8_0) {
            panic("dasLLAMA whisper: unsupported tensor type {tt} (f32, f16 and q8_0 tensors load)")
        }
        var ne = 1l
        for (_i in range(nd)) {
            ne *= int64(rd_i32(bytes, o))
            o += 4l
        }
        let name = bytes_str(bytes, o, nl)
        o += nl
        recs[name] = WTensorRec(ttype = tt, n_elem = ne, off = o)
        o += ggml_bin_tensor_bytes(tt, ne)
    }

    // encoder tower layout -> AudioTower scalars + one job per tensor, in blob-offset order
    var t = AudioTower()
    t.n_mel = n_mels
    t.d_model = n_audio_state
    t.n_head = n_audio_head
    t.n_layer = n_audio_layer
    t.n_ff = 4l * n_audio_state
    t.n_ctx = n_audio_ctx
    t.proj_dim = 0l
    t.gelu_tanh = true
    let d = t.d_model
    let ff = t.n_ff
    var oe = 0l
    t.conv1_w_off = oe; oe += d * 3l * t.n_mel
    t.conv1_b_off = oe; oe += d
    t.conv2_w_off = oe; oe += d * 3l * d
    t.conv2_b_off = oe; oe += d
    t.pos_off = oe; oe += t.n_ctx * d
    t.layers_off = oe
    t.layer_stride = enc_layer_stride(d, ff)
    oe += t.n_layer * t.layer_stride
    t.lnp_w_off = oe; oe += d
    t.lnp_b_off = oe; oe += d
    t.proj_w_off = oe
    t.proj_b_off = oe

    wjob(encJobs, "encoder.conv1.weight", t.conv1_w_off, d * 3l * t.n_mel, conv_cin = t.n_mel)
    wjob(encJobs, "encoder.conv1.bias", t.conv1_b_off, d)
    wjob(encJobs, "encoder.conv2.weight", t.conv2_w_off, d * 3l * d, conv_cin = d, gemm_n = 3l * d)
    wjob(encJobs, "encoder.conv2.bias", t.conv2_b_off, d)
    wjob(encJobs, "encoder.positional_embedding", t.pos_off, t.n_ctx * d)
    for (l in range64(t.n_layer)) {
        let lo = enc_layer_offsets(t, l)
        wjob(encJobs, "encoder.blocks.{l}.attn_ln.weight", lo.ln1_w, d)
        wjob(encJobs, "encoder.blocks.{l}.attn_ln.bias", lo.ln1_b, d)
        wjob(encJobs, "encoder.blocks.{l}.attn.query.weight", lo.q_w, d * d, gemm_n = d)
        wjob(encJobs, "encoder.blocks.{l}.attn.query.bias", lo.q_b, d)
        wjob(encJobs, "encoder.blocks.{l}.attn.key.weight", lo.k_w, d * d, gemm_n = d)
        wjob(encJobs, "encoder.blocks.{l}.attn.value.weight", lo.v_w, d * d, gemm_n = d)
        wjob(encJobs, "encoder.blocks.{l}.attn.value.bias", lo.v_b, d)
        wjob(encJobs, "encoder.blocks.{l}.attn.out.weight", lo.o_w, d * d, gemm_n = d)
        wjob(encJobs, "encoder.blocks.{l}.attn.out.bias", lo.o_b, d)
        wjob(encJobs, "encoder.blocks.{l}.mlp_ln.weight", lo.ln2_w, d)
        wjob(encJobs, "encoder.blocks.{l}.mlp_ln.bias", lo.ln2_b, d)
        wjob(encJobs, "encoder.blocks.{l}.mlp.0.weight", lo.fc1_w, ff * d, gemm_n = d)
        wjob(encJobs, "encoder.blocks.{l}.mlp.0.bias", lo.fc1_b, ff)
        wjob(encJobs, "encoder.blocks.{l}.mlp.2.weight", lo.fc2_w, d * ff, gemm_n = ff)
        wjob(encJobs, "encoder.blocks.{l}.mlp.2.bias", lo.fc2_b, d)
    }
    wjob(encJobs, "encoder.ln_post.weight", t.lnp_w_off, d)
    wjob(encJobs, "encoder.ln_post.bias", t.lnp_b_off, d)
    st.e.enc <- t

    // decoder blob layout + jobs
    let dd = st.e.n_text_state
    var od = 0l
    st.e.d_pe_off = od; od += st.e.n_text_ctx * dd
    st.e.d_te_off = od; od += st.e.n_vocab * dd
    st.e.dlayers_off = od
    st.e.dlayer_stride = dec_layer_stride(dd)
    od += st.e.n_text_layer * st.e.dlayer_stride
    st.e.d_ln_w_off = od; od += dd
    st.e.d_ln_b_off = od; od += dd

    wjob(decJobs, "decoder.positional_embedding", st.e.d_pe_off, st.e.n_text_ctx * dd)
    wjob(decJobs, "decoder.token_embedding.weight", st.e.d_te_off, st.e.n_vocab * dd, gemm_n = dd)
    for (l in range64(st.e.n_text_layer)) {
        let lo = dec_layer_offsets(st.e, l)
        wjob(decJobs, "decoder.blocks.{l}.attn_ln.weight", lo.ln1_w, dd)
        wjob(decJobs, "decoder.blocks.{l}.attn_ln.bias", lo.ln1_b, dd)
        wjob(decJobs, "decoder.blocks.{l}.attn.query.weight", lo.q_w, dd * dd, gemm_n = dd)
        wjob(decJobs, "decoder.blocks.{l}.attn.query.bias", lo.q_b, dd)
        wjob(decJobs, "decoder.blocks.{l}.attn.key.weight", lo.k_w, dd * dd, gemm_n = dd)
        wjob(decJobs, "decoder.blocks.{l}.attn.value.weight", lo.v_w, dd * dd, gemm_n = dd)
        wjob(decJobs, "decoder.blocks.{l}.attn.value.bias", lo.v_b, dd)
        wjob(decJobs, "decoder.blocks.{l}.attn.out.weight", lo.o_w, dd * dd, gemm_n = dd)
        wjob(decJobs, "decoder.blocks.{l}.attn.out.bias", lo.o_b, dd)
        wjob(decJobs, "decoder.blocks.{l}.cross_attn_ln.weight", lo.cln_w, dd)
        wjob(decJobs, "decoder.blocks.{l}.cross_attn_ln.bias", lo.cln_b, dd)
        wjob(decJobs, "decoder.blocks.{l}.cross_attn.query.weight", lo.cq_w, dd * dd, gemm_n = dd)
        wjob(decJobs, "decoder.blocks.{l}.cross_attn.query.bias", lo.cq_b, dd)
        wjob(decJobs, "decoder.blocks.{l}.cross_attn.key.weight", lo.ck_w, dd * dd, gemm_n = dd)
        wjob(decJobs, "decoder.blocks.{l}.cross_attn.value.weight", lo.cv_w, dd * dd, gemm_n = dd)
        wjob(decJobs, "decoder.blocks.{l}.cross_attn.value.bias", lo.cv_b, dd)
        wjob(decJobs, "decoder.blocks.{l}.cross_attn.out.weight", lo.co_w, dd * dd, gemm_n = dd)
        wjob(decJobs, "decoder.blocks.{l}.cross_attn.out.bias", lo.co_b, dd)
        wjob(decJobs, "decoder.blocks.{l}.mlp_ln.weight", lo.ln2_w, dd)
        wjob(decJobs, "decoder.blocks.{l}.mlp_ln.bias", lo.ln2_b, dd)
        wjob(decJobs, "decoder.blocks.{l}.mlp.0.weight", lo.fc1_w, 4l * dd * dd, gemm_n = dd)
        wjob(decJobs, "decoder.blocks.{l}.mlp.0.bias", lo.fc1_b, 4l * dd)
        wjob(decJobs, "decoder.blocks.{l}.mlp.2.weight", lo.fc2_w, dd * 4l * dd, gemm_n = 4l * dd)
        wjob(decJobs, "decoder.blocks.{l}.mlp.2.bias", lo.fc2_b, dd)
    }
    wjob(decJobs, "decoder.ln.weight", st.e.d_ln_w_off, dd)
    wjob(decJobs, "decoder.ln.bias", st.e.d_ln_b_off, dd)
    return (enc_len = oe, dec_len = od)
}

// ===== encoder =====

//! Whisper encoder over one 30 s mel window: the shared tower core (conv frontend + pos +
//! pre-LN blocks) + ln_post. Output lands in ``s.xb``: ``n_ctx × d_model`` — the memory the
//! decoder's cross-attention reads (via whisper_cross_kv).
[hot_path]
def whisper_encode(t : AudioTower; var s : EncoderState; mel : MelChunk) {
    if (!audio_encode_blocks_ln_post(t, s, mel)) {
        layernorm_batch(s.xb, s.x, t.fblob, t.lnp_w_off, t.lnp_b_off, t.d_model, t.n_ctx, t.eps)
    }
}

// ===== decoder =====

//! One sampled token: greedy argmax id + the most probable timestamp token (``tid`` — segment
//! boundaries read it even off text tokens).
struct SampledTok {
    id : int
    tid : int
    plog : float
}

//! Decoder scratch + caches, sized once per model and reused across windows. Self-attn K/V
//! caches and the per-window cross-attention memory are head-major; K is stored TRANSPOSED
//! (``[hs][T]``) and pre-scaled by hs^-0.25 so attention scores are one gemm per head.
struct DecoderState {
    n_past : int64
    gpu_kv_gen : int64      // 0 until the GPU decode step serves this window's KV (the Metal
                            // driver stamps it; a mid-window eviction then panics loud)
    gpu_uid : uint64        //! the GPU decoder driver's identity for this state (0 until its first cross-KV window, served or declined): an address is not identity
    kcache : array<float>   // [L][H][hs][Tmax]
    vcache : array<float>   // [L][H][Tmax][hs]
    kx : array<float>       // [L][H][hs][Ta] cross keys (from the encoder output, per window)
    vx : array<float>       // [L][H][Ta][hs]
    ckv_tmp : array<float>  // [Ta × d] cross k/v staging (token-major projection out)
    x : array<float>        // residual [ncap × d]
    xb : array<float>       // norm out [ncap × d]
    xb2 : array<float>      // attention scatter out [ncap × d]
    qq : array<float>       // [ncap × d]
    kk : array<float>
    vv : array<float>
    h : array<float>        // mlp hidden [ncap × 4d]
    hp : array<float>       // per-head q/out packs: [H × 2 × ncap × hs]
    att : array<float>      // per-head scores [H × ncap × max(Tmax, Ta)]
    x1 : array<float>       // [d] last-row staging for the tied-logits GEMV
    logits : array<float>   // [n_vocab]
    xqi : array<int8>       // q8 requant image [max(Ta × d, ncap × 4d)] (empty on fp32 decoders)
    xsi : array<float>      // per-32-block scales for xqi
    // window-driver scratch, hoisted so a transcribe allocates nothing (README standing rule)
    mel : WhisperMel = WhisperMel()   // full-clip spectrogram (grows to the longest clip seen)
    @scratch @exact_size mel_padded : array<float>         // log_mel_whisper padding scratch
    win : MelChunk = MelChunk()       // the 3000-frame encoder window
    prompt : array<int>
    toks : array<SampledTok>
    step : array<int>
}

//! A decoder state for `w`: the window driver's scratch and the logits, and the CPU chain's caches and scratch only where the
//! CPU chain decodes - a CPU image; a GPU image's step owns its caches on the device, and the CPU chain refuses that image
//! (`tower_cpu_refuse`)
def make_decoder_state(w : WhisperModel) : DecoderState {
    var ds = DecoderState()
    if (w.enc.dev_backend == TowerDev.none) {
        dec_cpu_buffers(w, ds)
    }
    ds.logits |> resize(w.n_vocab)
    ds.win.n_mel = w.enc.n_mel
    ds.win.n_len = AUDIO_CHUNK_FRAMES
    ds.win.data |> resize(w.enc.n_mel * AUDIO_CHUNK_FRAMES)
    ds.prompt |> reserve(4)
    ds.toks |> reserve(int(w.n_text_ctx / 2l) - 4)   // n_max, the window token cap
    ds.step |> resize(1)
    return <- ds
}

//! the CPU chain's caches and scratch, sized once for `w`
def private dec_cpu_buffers(w : WhisperModel; var ds : DecoderState) {
    let d = w.n_text_state
    let hh = w.n_text_head
    let hs = d / hh
    let tmax = w.n_text_ctx
    let ta = w.enc.n_ctx
    let ncap = tmax
    ds.kcache |> reserve_resize(w.n_text_layer * d * tmax)
    ds.vcache |> reserve_resize(w.n_text_layer * d * tmax)
    ds.kx |> reserve_resize(w.n_text_layer * d * ta)
    ds.vx |> reserve_resize(w.n_text_layer * d * ta)
    ds.ckv_tmp |> resize(ta * d)
    ds.x |> resize(ncap * d)
    ds.xb |> resize(ncap * d)
    ds.xb2 |> resize(ncap * d)
    ds.qq |> resize(ncap * d)
    ds.kk |> resize(ncap * d)
    ds.vv |> resize(ncap * d)
    ds.h |> resize(ncap * 4l * d)
    ds.hp |> resize(hh * 2l * ncap * hs)
    ds.att |> resize(hh * ncap * max(tmax, ta))
    ds.x1 |> resize(d)
    if (w.dq8) {   // largest requant image any decoder GEMM feeds (cross k/v enc_out Ta×d, mlp h ncap×4d)
        let need = max(ta * d, ncap * 4l * d)
        ds.xqi |> resize(need)
        ds.xsi |> resize(need / 32l)
    }
}

//! GPU override for the per-window cross-attention memory: a GPU-flavored model's, into the driver's resident planes, true;
//! false where it declined - a CPU image's window, which the CPU chain below serves (a GPU image refuses it)
typedef WhisperCrossKvGpuFn = function<(w : WhisperModel; var ds : DecoderState; enc_out : array<float>) : bool>
var private g_wh_cross_kv_gpu : WhisperCrossKvGpuFn
var private g_wh_cross_kv_gpu_set = false

def register_whisper_cross_kv_gpu(fn : WhisperCrossKvGpuFn) {
    g_wh_cross_kv_gpu = fn
    g_wh_cross_kv_gpu_set = true
}

//! GPU override for one decode batch: fills ``ds.logits`` (last row) and owns the GPU-side KV;
//! the seam advances ``ds.n_past`` on true. A false is a CPU image's batch, which the CPU chain serves; the
//! driver never mixes engines mid-window.
typedef WhisperDecodeGpuFn = function<(w : WhisperModel; var ds : DecoderState; toks : int const?; n : int64) : bool>
var private g_wh_decode_gpu : WhisperDecodeGpuFn
var private g_wh_decode_gpu_set = false

def register_whisper_decode_gpu(fn : WhisperDecodeGpuFn) {
    g_wh_decode_gpu = fn
    g_wh_decode_gpu_set = true
}

//! the decoder's key pre-scale as this chain rounds it, hs^-0.25 - every rail and cell reads it here
def wdec_kscale(hs : int64) : float => 1.0 / sqrt(sqrt(float(hs)))

//! Precompute the cross-attention memory for one encoded window (``enc_out`` =
//! whisper_encode's ``s.xb``, ``n_ctx × d``): per layer K = W_k·enc (no bias, pre-scaled
//! hs^-0.25), V = W_v·enc + b. Resets the sequence.
[hot_path]
def whisper_cross_kv(w : WhisperModel; var ds : DecoderState; enc_out : array<float>) {
    if (g_wh_cross_kv_gpu_set && empty(g_audio_ref_dir) && invoke(g_wh_cross_kv_gpu, w, ds, enc_out)) {
        ds.n_past = 0l
        return
    }
    tower_cpu_refuse(w.enc, "dasLLAMA whisper", "cross-attention memory")
    let d = w.n_text_state
    let hh = w.n_text_head
    let hs = d / hh
    let ta = w.enc.n_ctx
    let kscale = wdec_kscale(hs)
    wm_requant(w, enc_out, d, ta, ds.xqi, ds.xsi)   // every layer's ck & cv share this one requant
    for (l in range64(w.n_text_layer)) {
        let lo = dec_layer_offsets(w, l)
        wm_mm(w, ds.ckv_tmp, lo.ck_w, enc_out, ds.xqi, ds.xsi, d, d, ta)
        // kx: 4x4 register-blocked transpose, t-block outer so the 4 source rows stream
        // contiguously; threaded over t-blocks — pure scatter, bit-exact under any chunking
        // (cross_kv_bench: 3.5-4.5x over the scalar form even single-lane)
        unsafe {
            let sp = addr<float const?>(ds.ckv_tmp[0])
            var op = addr(ds.kx[l * d * ta])
            let nblk = ta / 4l
            maybe_parallel_for(0, int(nblk), lanes_for_work(ta * d, 0)) $(bb, be) {
                unsafe {
                    for (blk in range64(int64(bb), int64(be))) {
                        let t = blk * 4l
                        let r0 = sp + t * d
                        let r1 = sp + (t + 1l) * d
                        let r2 = sp + (t + 2l) * d
                        let r3 = sp + (t + 3l) * d
                        for (h in range64(hh)) {
                            let hoff = h * hs
                            let base = h * hs * ta + t
                            var j = 0l
                            while (j + 3l < hs) {
                                let a = (*reinterpret<float4 const?>(r0 + hoff + j)) * kscale
                                let b = (*reinterpret<float4 const?>(r1 + hoff + j)) * kscale
                                let c = (*reinterpret<float4 const?>(r2 + hoff + j)) * kscale
                                let e = (*reinterpret<float4 const?>(r3 + hoff + j)) * kscale
                                *reinterpret<float4?>(op + base + j * ta) = float4(a.x, b.x, c.x, e.x)
                                *reinterpret<float4?>(op + base + (j + 1l) * ta) = float4(a.y, b.y, c.y, e.y)
                                *reinterpret<float4?>(op + base + (j + 2l) * ta) = float4(a.z, b.z, c.z, e.z)
                                *reinterpret<float4?>(op + base + (j + 3l) * ta) = float4(a.w, b.w, c.w, e.w)
                                j += 4l
                            }
                            while (j < hs) {   // hs tail (whisper hs=64; generic safety)
                                op[base + j * ta] = r0[hoff + j] * kscale
                                op[base + j * ta + 1l] = r1[hoff + j] * kscale
                                op[base + j * ta + 2l] = r2[hoff + j] * kscale
                                op[base + j * ta + 3l] = r3[hoff + j] * kscale
                                j++
                            }
                        }
                    }
                }
            }
            for (t in range64(nblk * 4l, ta)) {   // t tail (ta=1500 is 4-aligned; generic safety)
                for (h in range64(hh)) {
                    for (j in range64(hs)) {
                        op[h * hs * ta + j * ta + t] = sp[t * d + h * hs + j] * kscale
                    }
                }
            }
        }
        wm_mm(w, ds.ckv_tmp, lo.cv_w, enc_out, ds.xqi, ds.xsi, d, d, ta)
        add_bias_rows(ds.ckv_tmp, w.dblob, lo.cv_b, d, ta)
        // vx: t-major f4 copy — each source row streams once, hh contiguous hs-chunks fan
        // out; threaded over t (cross_kv_bench: 4.3-5.1x single-lane)
        unsafe {
            let sp = addr<float const?>(ds.ckv_tmp[0])
            var op = addr(ds.vx[l * d * ta])
            maybe_parallel_for(0, int(ta), lanes_for_work(ta * d, 0)) $(tb, te) {
                unsafe {
                    for (t in range64(int64(tb), int64(te))) {
                        let src = sp + t * d
                        for (h in range64(hh)) {
                            var dst = op + h * ta * hs + t * hs
                            let hoff = h * hs
                            var j = 0l
                            while (j + 3l < hs) {
                                *reinterpret<float4?>(dst + j) = *reinterpret<float4 const?>(src + hoff + j)
                                j += 4l
                            }
                            while (j < hs) {
                                dst[j] = src[hoff + j]
                                j++
                            }
                        }
                    }
                }
            }
        }
    }
    ds.n_past = 0l
}

def private scale_inplace(var x : array<float>; n : int64; s : float) {
    for (i in range64(n)) {
        x[i] *= s
    }
}

// Self-attention over the K/V caches, causal (row r sees positions 0..p0+r), parallel over heads.
// No extra score scale — the hs^-0.25 factor is folded into the q/k rows instead. Caches gemm at
// full Tmax width; softmax is row-length-limited, tail probabilities zeroed — stale columns never contribute.
def private dec_self_attn(w : WhisperModel; var ds : DecoderState; l, n, p0 : int64) {
    let d = w.n_text_state
    let hh = w.n_text_head
    let hs = d / hh
    let tmax = w.n_text_ctx
    let tbig = max(tmax, w.enc.n_ctx)
    unsafe {
        let qp = addr<float const?>(ds.qq[0])
        let kcp = addr<float const?>(ds.kcache[0])
        let vcp = addr<float const?>(ds.vcache[0])
        var hpp = addr(ds.hp[0])
        var attp = addr(ds.att[0])
        var aop = addr(ds.xb2[0])
        let ncap = w.n_text_ctx
        maybe_parallel_for(0, int(hh), get_dispatch_lanes()) $(hb, he) {
            unsafe {
                for (h in range(hb, he)) {
                    let hoff = int64(h) * hs
                    var qh = hpp + int64(h) * 2l * ncap * hs
                    var oh = qh + ncap * hs
                    for (r in range64(n)) {
                        for (j in range64(hs)) {
                            qh[r * hs + j] = qp[r * d + hoff + j]
                        }
                    }
                    let kt = kcp + (l * hh + int64(h)) * hs * tmax
                    let vh = vcp + (l * hh + int64(h)) * tmax * hs
                    var ah = attp + int64(h) * ncap * tbig
                    for (i in range64(n * tmax)) {
                        ah[i] = 0.0
                    }
                    gemm_f32(ah, qh, kt, n, hs, tmax)
                    for (r in range64(n)) {
                        var row = ah + r * tmax
                        let len = p0 + r + 1l
                        softmax(row, len)
                        for (i in range64(len, tmax)) {
                            row[i] = 0.0
                        }
                    }
                    for (i in range64(n * hs)) {
                        oh[i] = 0.0
                    }
                    gemm_f32(oh, ah, vh, n, tmax, hs)
                    for (r in range64(n)) {
                        for (j in range64(hs)) {
                            aop[r * d + hoff + j] = oh[r * hs + j]
                        }
                    }
                }
            }
        }
    }
}

// Cross-attention against the per-window kx/vx memory: non-causal over all Ta positions,
// scores scaled hs^-0.25 before softmax (the other hs^-0.25 half lives in the pre-scaled keys).
def private dec_cross_attn(w : WhisperModel; var ds : DecoderState; l, n : int64) {
    let d = w.n_text_state
    let hh = w.n_text_head
    let hs = d / hh
    let ta = w.enc.n_ctx
    let tbig = max(w.n_text_ctx, ta)
    let sm_scale = 1.0 / sqrt(sqrt(float(hs)))
    unsafe {
        let qp = addr<float const?>(ds.qq[0])
        let kxp = addr<float const?>(ds.kx[0])
        let vxp = addr<float const?>(ds.vx[0])
        var hpp = addr(ds.hp[0])
        var attp = addr(ds.att[0])
        var aop = addr(ds.xb2[0])
        let ncap = w.n_text_ctx
        maybe_parallel_for(0, int(hh), get_dispatch_lanes()) $(hb, he) {
            unsafe {
                for (h in range(hb, he)) {
                    let hoff = int64(h) * hs
                    var qh = hpp + int64(h) * 2l * ncap * hs
                    var oh = qh + ncap * hs
                    for (r in range64(n)) {
                        for (j in range64(hs)) {
                            qh[r * hs + j] = qp[r * d + hoff + j]
                        }
                    }
                    let kt = kxp + (l * hh + int64(h)) * hs * ta
                    let vh = vxp + (l * hh + int64(h)) * ta * hs
                    var ah = attp + int64(h) * ncap * tbig
                    for (i in range64(n * ta)) {
                        ah[i] = 0.0
                    }
                    gemm_f32(ah, qh, kt, n, hs, ta)
                    for (r in range64(n)) {
                        var row = ah + r * ta
                        for (i in range64(ta)) {
                            row[i] *= sm_scale
                        }
                        softmax(row, ta)
                    }
                    for (i in range64(n * hs)) {
                        oh[i] = 0.0
                    }
                    gemm_f32(oh, ah, vh, n, ta, hs)
                    for (r in range64(n)) {
                        for (j in range64(hs)) {
                            aop[r * d + hoff + j] = oh[r * hs + j]
                        }
                    }
                }
            }
        }
    }
}

//! the decoder's input rows: each token's embedding plus its learned absolute position row, `n` rows from position `p0` into `dst`
def whisper_embed_rows(w : WhisperModel; toks : int const?; n, p0 : int64; var dst : float?) {
    let d = w.n_text_state
    whisper_te_rows(w, toks, n, dst)
    for (r in range64(n)) {
        let pe = w.d_pe_off + (p0 + r) * d
        for (j in range64(d)) {
            unsafe(dst[r * d + j]) += w.dblob[pe + j]
        }
    }
}

//! The token-table rows of `n` token ids into `dst` [n][d]: the f32 decoder's rows in dblob; the q8 lane's one table, the
//! logits GEMV's - on the CPU image each row off dqblob at the interleave the load selected (read here, the calling
//! thread), on a GPU image off that home's device piece through its registered reader (`register_whisper_te_rows_gpu`)
def whisper_te_rows(w : WhisperModel; toks : int const?; n : int64; var dst : float?) {
    let d = w.n_text_state
    for (r in range64(n)) {
        let tok = int64(unsafe(toks[r]))
        if (tok < 0l || tok >= w.n_vocab) {
            panic("dasLLAMA whisper: token {tok} is outside the {w.n_vocab}-row token table")
        }
    }
    if (!w.dq8) {
        unsafe {
            for (r in range64(n)) {
                memcpy(dst + r * d, plane_at(w.dblob, w.d_te_off + int64(toks[r]) * d), d * 4l)
            }
        }
    } elif (w.enc.dev_backend == TowerDev.none) {
        let lay = active_q8_repack_layout(g_active_needs_repack)
        unsafe {
            let q = plane_at(w.dqblob, w.d_te_q_off)
            let s = plane_at(w.dqscales, w.d_te_q_off / 32l)
            for (r in range64(n)) {
                q8_plane_row_f32(q, s, d, w.n_vocab, lay, int64(toks[r]), dst + r * d)
            }
        }
    } else {
        if (g_wh_te_rows_home != w.enc.dev_backend) {
            whisper_te_rows_reader(w)
        }
        invoke(g_wh_te_rows_gpu, w, toks, n, dst)
    }
}

//! A GPU home's token-table reader: the rows of `n` token ids off the q8 table in that home's device piece, into `dst` [n][d]
typedef WhisperTeRowsGpuFn = function<(w : WhisperModel; toks : int const?; n : int64; var dst : float?) : void>
var private g_wh_te_rows_gpu : WhisperTeRowsGpuFn
var private g_wh_te_rows_home = TowerDev.none

//! `home`'s token-table reader (`WhisperTeRowsGpuFn`): a q8 image of that home has no other copy of the table
def register_whisper_te_rows_gpu(home : TowerDev; fn : WhisperTeRowsGpuFn) {
    g_wh_te_rows_gpu = fn
    g_wh_te_rows_home = home
}

//! the GPU home whose token-table reader this build registered (`register_whisper_te_rows_gpu`), `none` with none
def whisper_te_rows_home : TowerDev => g_wh_te_rows_home

//! "" where `w`'s token-table rows have a reader, else the refusal: a q8 GPU image whose home registered no reader
//! (`register_whisper_te_rows_gpu`) has no other copy of the table to look its rows up in
[cold_path]
def whisper_te_rows_refusal(w : WhisperModel) : string {
    let home = tower_dev_home_name(w.enc.dev_backend)
    return "" if (!w.dq8 || w.enc.dev_backend == TowerDev.none || g_wh_te_rows_home == w.enc.dev_backend)
    return "dasLLAMA whisper: the {home} image keeps its token table once, in the device piece, and this build registers no {home} reader for its rows (register_whisper_te_rows_gpu)"
}

[cold_path]
def private whisper_te_rows_reader(w : WhisperModel) {
    let why = whisper_te_rows_refusal(w)
    if (!empty(why)) {
        panic(why)
    }
}

[cold_path]
def private whisper_te_pieces_short(piece : string; n_vocab : int64) {
    panic("dasLLAMA whisper: the device block's '{piece}' pieces do not hold the {n_vocab}-row token table")
}

//! the token-table rows of `n` token ids off a discrete home's q8 pieces `wq_piece` / `ws_piece` (`tower_bake_q8`'s `<prefix>.wq`
//! / `<prefix>.ws`: row-major quants and halfword scales at the region's element offsets), into `dst` [n][d] - the reader a
//! discrete home registers; the names come whole, as the decode step reads them every token
def whisper_te_rows_halves(w : WhisperModel; wq_piece, ws_piece : string; toks : int const?; n : int64; var dst : float?) {
    let d = w.n_text_state
    let pq = tower_dev_find(w.enc.devplan, wq_piece)
    let ps = tower_dev_find(w.enc.devplan, ws_piece)
    if (pq.off < 0l || ps.off < 0l || w.d_te_q_off + w.n_vocab * d > pq.bytes || (w.d_te_q_off + w.n_vocab * d) / 32l * 2l > ps.bytes) {
        whisper_te_pieces_short(wq_piece, w.n_vocab)
    }
    unsafe {
        let q = reinterpret<int8 const?>(plane_at(w.enc.dev, pq.off + w.d_te_q_off))
        let s = reinterpret<uint16 const?>(plane_at(w.enc.dev, ps.off + w.d_te_q_off / 32l * 2l))
        for (r in range64(n)) {
            q8_half_row_f32(q, s, d, int64(toks[r]), dst + r * d)
        }
    }
}

//! Decode a batch of tokens at positions n_past..n_past+n-1 (prompt prefill and single-step
//! generation share this path). Leaves next-token logits (for the LAST row, tied token
//! embedding) in ``ds.logits`` and advances ``ds.n_past``.
[hot_path]
def whisper_decode_batch(w : WhisperModel; var ds : DecoderState; tokens : array<int> | #) {
    let n = long_length(tokens)
    let d = w.n_text_state
    let hh = w.n_text_head
    let hs = d / hh
    let tmax = w.n_text_ctx
    let p0 = ds.n_past
    if (n <= 0l) {
        panic("whisper_decode_batch: empty batch")
    }
    if (p0 + n > tmax) {
        panic("whisper_decode_batch: {p0}+{n} tokens exceed n_text_ctx {tmax}")
    }
    let gpu = w.enc.dev_backend != TowerDev.none
    if (gpu && empty(g_audio_ref_dir) && n > WHISPER_DEV_CHUNK) {   // a long first batch rides the device a chunk at a time: the last row's logits are the batch's
        var c = 0l
        while (c < n) {
            let m = min(WHISPER_DEV_CHUNK, n - c)
            if (!g_wh_decode_gpu_set || !invoke(g_wh_decode_gpu, w, ds, unsafe(addr(tokens[c])), m)) {
                tower_cpu_refuse(w.enc, "dasLLAMA whisper", "decode")
            }
            ds.n_past += m
            c += m
        }
        return
    }
    if (g_wh_decode_gpu_set && empty(g_audio_ref_dir) && invoke(g_wh_decode_gpu, w, ds, unsafe(addr(tokens[0])), n)) {
        ds.n_past += n
        return
    }
    tower_cpu_refuse(w.enc, "dasLLAMA whisper", "decode")

    whisper_embed_rows(w, unsafe(addr(tokens[0])), n, p0, unsafe(addr(ds.x[0])))

    let kq_scale = 1.0 / sqrt(sqrt(float(hs)))
    for (l in range64(w.n_text_layer)) {
        let lo = dec_layer_offsets(w, l)
        var td = ref_time_ticks()

        // self-attention (q and k pre-scaled hs^-0.25, k/v appended to the caches)
        layernorm_batch(ds.xb, ds.x, w.dblob, lo.ln1_w, lo.ln1_b, d, n, w.eps)
        wm_requant(w, ds.xb, d, n, ds.xqi, ds.xsi)   // q/k/v share the post-LN activation: one requant
        wm_mm(w, ds.qq, lo.q_w, ds.xb, ds.xqi, ds.xsi, d, d, n)
        add_bias_rows(ds.qq, w.dblob, lo.q_b, d, n)
        scale_inplace(ds.qq, n * d, kq_scale)
        wm_mm(w, ds.kk, lo.k_w, ds.xb, ds.xqi, ds.xsi, d, d, n)
        scale_inplace(ds.kk, n * d, kq_scale)
        wm_mm(w, ds.vv, lo.v_w, ds.xb, ds.xqi, ds.xsi, d, d, n)
        add_bias_rows(ds.vv, w.dblob, lo.v_b, d, n)
        for (r in range64(n)) {
            for (h in range64(hh)) {
                for (j in range64(hs)) {
                    ds.kcache[((l * hh + h) * hs + j) * tmax + p0 + r] = ds.kk[r * d + h * hs + j]
                    ds.vcache[((l * hh + h) * tmax + p0 + r) * hs + j] = ds.vv[r * d + h * hs + j]
                }
            }
        }
        dec_self_attn(w, ds, l, n, p0)
        wm_mm_rq(w, ds.xb, lo.o_w, ds.xb2, ds.xqi, ds.xsi, d, d, n)
        add_bias_rows(ds.xb, w.dblob, lo.o_b, d, n)
        add_inplace_rows(ds.x, ds.xb, n * d)
        asr_prof_add("wh.dec.self", td)
        td = ref_time_ticks()

        // cross-attention (q unscaled; keys pre-scaled; softmax applies the other half)
        layernorm_batch(ds.xb, ds.x, w.dblob, lo.cln_w, lo.cln_b, d, n, w.eps)
        wm_mm_rq(w, ds.qq, lo.cq_w, ds.xb, ds.xqi, ds.xsi, d, d, n)
        add_bias_rows(ds.qq, w.dblob, lo.cq_b, d, n)
        dec_cross_attn(w, ds, l, n)
        wm_mm_rq(w, ds.xb, lo.co_w, ds.xb2, ds.xqi, ds.xsi, d, d, n)
        add_bias_rows(ds.xb, w.dblob, lo.co_b, d, n)
        add_inplace_rows(ds.x, ds.xb, n * d)
        asr_prof_add("wh.dec.cross", td)
        td = ref_time_ticks()

        // mlp
        layernorm_batch(ds.xb, ds.x, w.dblob, lo.ln2_w, lo.ln2_b, d, n, w.eps)
        wm_mm_rq(w, ds.h, lo.fc1_w, ds.xb, ds.xqi, ds.xsi, d, 4l * d, n)
        add_bias_rows(ds.h, w.dblob, lo.fc1_b, 4l * d, n)
        gelu_tanh_lut(ds.h, n * 4l * d)
        wm_mm_rq(w, ds.xb, lo.fc2_w, ds.h, ds.xqi, ds.xsi, 4l * d, d, n)
        add_bias_rows(ds.xb, w.dblob, lo.fc2_b, d, n)
        add_inplace_rows(ds.x, ds.xb, n * d)
        asr_prof_add("wh.dec.ffn", td)
    }
    ds.n_past += n

    // final LN, then tied-embedding logits for the last row only (greedy single decoder)
    let tl = ref_time_ticks()
    layernorm_batch(ds.xb, ds.x, w.dblob, w.d_ln_w_off, w.d_ln_b_off, d, n, w.eps)
    for (j in range64(d)) {
        ds.x1[j] = ds.xb[(n - 1l) * d + j]
    }
    wm_mm_rq(w, ds.logits, w.dq8 ? w.d_te_q_off : w.d_te_off, ds.x1, ds.xqi, ds.xsi, d, w.n_vocab, 1l)
    asr_prof_add("wh.dec.logits", tl)
}

// ===== greedy driver (single-decoder temp-0 path, fallback disabled) =====

let private NEG_INF_LOGIT = -1e30
let private MAX_INITIAL_TS = 1.0    // reference default: first timestamp can't exceed 1 s

// driver trace (debug rail, set_audio_encode_ref_dir's sibling): per-window seek/no-speech
// state and every sampled (id, tid, plog)
var private g_whisper_trace = false

def set_whisper_trace(on : bool) {
    g_whisper_trace = on
}

// The logit-filter suite for one sampling step, in the fixed order parity requires. ``n_sampled`` /
// ``last_id`` / ``penult_id`` describe the window's sampled-so-far state (pairs rule),
// ``has_ts``/``seek_delta`` drive the non-decreasing rule.
def private whisper_filter_logits(w : WhisperModel; var logits : array<float>; no_timestamps : bool;
                                  n_sampled : int; last_id, penult_id : int; has_ts : bool; seek_delta : int64) {
    let n_vocab = int(w.n_vocab)
    let is_initial = n_sampled == 0
    if (is_initial) {                    // suppress_blank (CLI default true)
        logits[w.tok_eot] = NEG_INF_LOGIT
        if (w.tok_space >= 0) {
            logits[w.tok_space] = NEG_INF_LOGIT
        }
    }
    logits[w.tok_not] = NEG_INF_LOGIT
    if (no_timestamps) {
        for (i in range(w.tok_beg, n_vocab)) {
            logits[i] = NEG_INF_LOGIT
        }
    }
    logits[w.tok_sot] = NEG_INF_LOGIT
    logits[w.tok_nosp] = NEG_INF_LOGIT
    logits[w.tok_solm] = NEG_INF_LOGIT   // tdrz disabled
    logits[w.tok_translate] = NEG_INF_LOGIT
    logits[w.tok_transcribe] = NEG_INF_LOGIT
    logits[w.tok_prev] = NEG_INF_LOGIT
    for (i in range(100)) {              // the reference suppresses a fixed 100 language slots - n_lang may be 99
        logits[w.tok_sot + 1 + i] = NEG_INF_LOGIT
    }
    if (no_timestamps) {
        return
    }

    // timestamps appear in pairs, except directly before eot
    let last_was_ts = n_sampled > 0 && last_id >= w.tok_beg
    let penult_was_ts = n_sampled < 2 || penult_id >= w.tok_beg
    if (last_was_ts) {
        if (penult_was_ts) {
            for (i in range(w.tok_beg, n_vocab)) {
                logits[i] = NEG_INF_LOGIT
            }
        } else {
            for (i in range(w.tok_eot)) {
                logits[i] = NEG_INF_LOGIT
            }
        }
    }

    // the initial timestamp can't exceed MAX_INITIAL_TS
    if (is_initial) {
        let precision = 30.0 / float(w.enc.n_ctx)
        let tid0 = int(floor(MAX_INITIAL_TS / precision + 0.5))
        for (i in range(w.tok_beg + tid0 + 1, n_vocab)) {
            logits[i] = NEG_INF_LOGIT
        }
    }

    // condition timestamps to be non-decreasing within the window
    if (has_ts) {
        let tid0 = int(seek_delta / 2l)
        for (i in range(w.tok_beg, min(w.tok_beg + tid0, n_vocab))) {
            logits[i] = NEG_INF_LOGIT
        }
    }

}

// f4 sum of exp(x[i] − m): exp4 fast-path with a −80 clamp so banned NEG_INF_LOGIT entries
// stay in range (each contributes e⁻⁸⁰ ≈ 1.8e-35 instead of scalar-exp's exact 0 — nothing
// at fp32 next to the ≥ 1 max-entry term). Two lane accumulators (exp4 ~7x, see dasllama_math).
def private exp_sum4(p : float const?; n : int64; m : float) : float {
    unsafe {
        let pf4 = reinterpret<float4 const?>(p)
        let mm = float4(m, m, m, m)
        let lo = float4(-80.0, -80.0, -80.0, -80.0)
        var acc0 = float4(0.0, 0.0, 0.0, 0.0)
        var acc1 = acc0
        let n8 = n / 8l
        for (k in 0l..n8) {
            acc0 += exp4(max(pf4[2l * k] - mm, lo))
            acc1 += exp4(max(pf4[2l * k + 1l] - mm, lo))
        }
        let acc = acc0 + acc1
        var sum = acc.x + acc.y + acc.z + acc.w
        for (i in n8 * 8l .. n) {
            sum += exp(max(p[i] - m, -80.0))
        }
        return sum
    }
}

// the last filter rule, applied AFTER the logprob normalizer is captured: if the
// probability mass over timestamps beats every text token, force a timestamp. logprob
// comparison == raw-logit comparison (log_softmax is a monotone shift).
def private whisper_force_ts_rule(w : WhisperModel; var logits : array<float>) {
    let n_ts = long_length(logits) - int64(w.tok_beg)
    unsafe {
        let p = addr<float const?>(logits[0])
        let ts_max = hmax(p + int64(w.tok_beg), n_ts)   // bit-identical to the scalar max fold
        if (ts_max > NEG_INF_LOGIT * 0.5) {
            let ts_logsumexp = log(exp_sum4(p + int64(w.tok_beg), n_ts, ts_max)) + ts_max
            let text_max = hmax(p, int64(w.tok_beg))
            if (ts_logsumexp > text_max) {
                for (i in range(w.tok_beg)) {
                    logits[i] = NEG_INF_LOGIT
                }
            }
        }
    }
}

// log-sum-exp over the current logits — the logprob normalizer, captured between the main
// filter suite and the force-timestamp rule (plog = logit − this)
def private logits_lse(logits : array<float>) : float {
    let n = long_length(logits)
    let p = unsafe(addr<float const?>(logits[0]))
    let m = hmax(p, n)
    return log(exp_sum4(p, n, m)) + m
}

// greedy argmax over all filtered logits + argmax over the timestamp region (tid); plog uses
// the pre-force-ts normalizer ``lse`` (the sampled id is unbanned in both phases). Full argmax
// = hmax + first-index-at-max scan — identical to the strict-> scalar fold (earliest max wins).
def private sample_greedy(w : WhisperModel; logits : array<float>; lse : float) : SampledTok {
    var r = SampledTok(id = 0, tid = w.tok_beg)
    unsafe {
        let p = addr<float const?>(logits[0])
        let bestv = hmax(p, long_length(logits))
        for (i in range64(long_length(logits))) {
            if (p[i] == bestv) {
                r.id = int(i)
                break
            }
        }
    }
    var bestts = logits[w.tok_beg]
    for (i in range(w.tok_beg + 1, length(logits))) {
        if (logits[i] > bestts) {
            bestts = logits[i]
            r.tid = i
        }
    }
    if (r.id >= w.tok_beg) {
        r.tid = r.id
    }
    r.plog = logits[r.id] - lse
    return r
}

// softmax probability of one token id over RAW (pre-filter) logits — the no-speech gate
// reads p[nosp] off the prompt decode before any filtering
def private token_prob(logits : array<float>; id : int) : float {
    let n = long_length(logits)
    let p = unsafe(addr<float const?>(logits[0]))
    let m = hmax(p, n)
    return exp(logits[id] - m) / exp_sum4(p, n, m)
}

// Build and emit one segment off toks[i0..i1) at [t0, t1] — text = concat of the text-range
// token bytes; a segment with no text (bare timestamps) is dropped, the reference rule.
def private emit_segment(w : WhisperModel; toks : array<SampledTok>; i0, i1 : int; t0, t1 : int64;
                         blk : block<(seg : TranscribeSegment)>) {
    let text = build_string() $(writer) {
        for (j in range(i0, i1)) {
            if (toks[j].id < w.tok_eot) {
                writer |> write(w.vocab[toks[j].id])
            }
        }
    }
    if (empty(text)) {
        return
    }
    var seg = TranscribeSegment(t0 = t0, t1 = t1, text = text)
    seg.tokens |> reserve(i1 - i0)
    var plog_sum = 0.0
    for (j in range(i0, i1)) {
        seg.tokens |> push(toks[j].id)
        plog_sum += toks[j].plog
    }
    seg.avg_logprob = plog_sum / float(i1 - i0)
    blk |> invoke(seg)
}

// The window loop (single-decoder temp-0 path, no carried context): 30 s windows advanced by
// decoded timestamps under the logit-filter + segment-splitting rules. Reads ``ds.mel``,
// scratch rides ``ds`` (no per-window alloc). ``complete_only`` stops before a partial-audio window (drain path).
def private transcribe_mel_windows(w : WhisperModel; var es : EncoderState; var ds : DecoderState;
                                   lang_id : int; no_timestamps, translate : bool;
                                   t_base : int64; complete_only : bool;
                                   blk : block<(seg : TranscribeSegment)>) : int64 {
    let seek_end = ds.mel.n_len_org
    let delta_min = 10l                  // ignore anything under 100 ms
    var seek = 0l
    let n_max = int(w.n_text_ctx / 2l) - 4

    while (seek + delta_min < seek_end && (!complete_only || seek + AUDIO_CHUNK_FRAMES <= ds.mel.n_len_org)) {
        whisper_mel_window(ds.mel, seek, ds.win)
        var tw = ref_time_ticks()
        whisper_encode(w.enc, es, ds.win)
        asr_prof_add("wh.encode_total", tw)
        tw = ref_time_ticks()
        whisper_cross_kv(w, ds, es.xb)
        asr_prof_add("wh.cross_kv", tw)
        tw = ref_time_ticks()

        ds.prompt |> clear()
        ds.prompt |> push(w.tok_sot)
        if (w.multilingual) {
            ds.prompt |> push(w.tok_sot + 1 + lang_id)
            ds.prompt |> push(translate ? w.tok_translate : w.tok_transcribe)
        }
        if (no_timestamps) {
            ds.prompt |> push(w.tok_not)
        }
        whisper_decode_batch(w, ds, ds.prompt)
        let no_speech_prob = token_prob(ds.logits, w.tok_nosp)

        ds.toks |> clear()
        var seek_delta = 100l * 30l      // full window unless a timestamp moves it
        var has_ts = false
        var result_len = 0
        for (i in range(n_max)) {
            let n_sampled = length(ds.toks)
            let last_id = n_sampled > 0 ? ds.toks[n_sampled - 1].id : -1
            let penult_id = n_sampled > 1 ? ds.toks[n_sampled - 2].id : -1
            whisper_filter_logits(w, ds.logits, no_timestamps, n_sampled, last_id, penult_id, has_ts, seek_delta)
            let lse = logits_lse(ds.logits)
            if (!no_timestamps) {
                whisper_force_ts_rule(w, ds.logits)
            }
            let t = sample_greedy(w, ds.logits, lse)
            ds.toks |> push(t)   // nolint:PERF006,LINT019 — reserved to n_max in make_decoder_state, capacity survives clear(); fires only in downstream compiles of this generic
            if (g_whisper_trace) {
                print("  [{i}] id {t.id} tid {t.tid} plog {t.plog} has_ts {has_ts} seek_delta {seek_delta}\n")
            }

            if (t.id > w.tok_beg) {      // timestamp token (strictly above <|0.00|>) moves the window
                let seek_delta_new = 2l * int64(t.id - w.tok_beg)
                if (has_ts && seek_delta > seek_delta_new && result_len < i) {
                    break                // "do not go back in time" — the reference decoder fails here instead
                }
                seek_delta = seek_delta_new
                result_len = i + 1
                has_ts = true
            }
            if (t.id == w.tok_eot || (has_ts && seek + seek_delta + delta_min >= seek_end)) {
                if (result_len == 0 && !no_timestamps && seek + seek_delta + delta_min >= seek_end) {
                    result_len = i + 1
                }
                if (no_timestamps) {     // single_segment/no_timestamps: keep everything
                    result_len = i + 1
                    seek_delta = 100l * 30l
                }
                break
            }
            ds.step[0] = t.id
            whisper_decode_batch(w, ds, ds.step)
        }
        asr_prof_add("wh.decode_total", tw)

        // the no-speech gate: a confident nosp read on the prompt logits + low avg logprob
        // over the kept tokens drops the window's segments (reference defaults 0.6 / −1.0)
        var avg_logprobs = NEG_INF_LOGIT
        if (result_len > 0) {
            var sum = 0.0
            for (i in range(result_len)) {
                sum += ds.toks[i].plog
            }
            avg_logprobs = sum / float(result_len)
        }
        let is_no_speech = no_speech_prob > 0.6 && avg_logprobs < -1.0
        if (g_whisper_trace) {
            print("window seek {seek} seek_end {seek_end}: {length(ds.toks)} sampled, result_len {result_len}, seek_delta {seek_delta}, nosp {no_speech_prob}, avg_lp {avg_logprobs}, no_speech {is_no_speech}\n")
        }

        // split [0, result_len) into segments at timestamp tokens
        if (result_len > 0 && !is_no_speech) {
            var i0 = 0
            var t0 = seek + 2l * int64(ds.toks[0].tid - w.tok_beg)
            var i = 0
            while (i < result_len) {
                let t = ds.toks[i]
                if (t.id > w.tok_beg) {
                    let t1 = seek + 2l * int64(t.tid - w.tok_beg)
                    emit_segment(w, ds.toks, i0, i + 1, t_base + t0, t_base + t1, blk)
                    t0 = t1
                    while (i + 1 < result_len && ds.toks[i + 1].id > w.tok_beg) {
                        i++
                        t0 = seek + 2l * int64(ds.toks[i].tid - w.tok_beg)
                    }
                    i0 = i + 1
                }
                i++
            }
            emit_segment(w, ds.toks, i0, result_len, t_base + t0, t_base + seek + seek_delta, blk)
        }

        // a window whose kept tokens end text-then-SINGLE-timestamp (no closing pair) covered
        // everything it could hear — skip the entire remaining chunk
        let single_ts_ending = (result_len > 1
            && ds.toks[result_len - 2].id < w.tok_beg
            && ds.toks[result_len - 1].id > w.tok_beg)
        if (single_ts_ending) {
            seek_delta = min(seek_end - seek, 100l * 30l)
        }
        seek += seek_delta
    }
    return min(seek, ds.mel.n_len_org)
}

//! Full greedy transcription into a segment array — the probe/test-facing form; the public
//! ``transcribe``/session API below wraps the same window loop. Times in centiseconds.
def whisper_transcribe_run(w : WhisperModel; var es : EncoderState; var ds : DecoderState;
                           samples : array<float> | #; lang : string;
                           no_timestamps : bool = false; translate : bool = false) : array<TranscribeSegment> {
    var segments : array<TranscribeSegment>
    var lang_id = whisper_lang_id(lang)
    let tm = ref_time_ticks()
    log_mel_whisper(samples, w.mel, w.filters, w.enc.n_mel, ds.mel_padded, ds.mel)
    asr_prof_add("wh.mel", tm)
    if (lang == "auto") {
        lang_id = whisper_detect_language(w, es, ds)
    } elif (lang_id < 0) {
        panic("dasLLAMA whisper: unknown language '{lang}'")
    }
    transcribe_mel_windows(w, es, ds, lang_id, no_timestamps, translate, 0l, false) $(seg) {
        segments |> push_clone(seg)
    }
    return <- segments
}

// ===== public API: sessions, one-shot, block, and push-chunks feed/drain =====

//! One transcription stream over a loaded model: encoder/decoder scratch, language/task
//! options, and the fed-but-not-yet-transcribed audio (the push-chunks rail). A model serves
//! many sessions.
struct WhisperSession {
    es : EncoderState = EncoderState()
    ds : DecoderState = DecoderState()
    lang : string = "en"
    lang_id : int = -1       // resolved language id; -1 = not yet detected ("auto")
    translate : bool = false
    no_timestamps : bool = false
    pending : array<float>   // fed 16 kHz mono samples awaiting transcription
    t_base : int64           // centiseconds already consumed off the front of the stream
}

def create_session(w : WhisperModel; lang : string = "en") : WhisperSession {
    //! Creates a session (encoder + decoder scratch) for ``w``. ``lang`` is the spoken language,
    //! or "auto" to detect it from the first transcribed audio (multilingual only; costs one
    //! extra encode+decode). Set ``translate``/``no_timestamps`` on the returned session.
    var s = WhisperSession(lang = lang)
    if (lang == "auto") {
        if (!w.multilingual) {
            panic("dasLLAMA whisper: lang=\"auto\" needs a multilingual model (this one is English-only)")
        }
    } else {
        s.lang_id = whisper_lang_id(lang)
        if (s.lang_id < 0) {
            panic("dasLLAMA whisper: unknown language '{lang}'")
        }
        if (!w.multilingual && lang != "en") {
            panic("dasLLAMA whisper: this model is English-only - lang=\"{lang}\" is not available")
        }
        // the language token is tok_sot+1+lang_id — an id past n_lang lands on the shifted
        // task tokens (translate/transcribe) and silently corrupts the prompt
        if (int64(s.lang_id) >= w.n_lang) {
            panic("dasLLAMA whisper: this model has {w.n_lang} languages - '{lang}' (id {s.lang_id}) needs the large-v3 family")
        }
    }
    s.es <- make_encoder_state(w.enc)
    s.ds <- make_decoder_state(w)
    return <- s
}

//! Language auto-detect: encode the stream's first 30 s window (from the spectrogram the
//! caller left in ``ds.mel``), decode a bare [sot] prompt, and pick the language token with
//! the highest probability. Returns the language-table id.
def whisper_detect_language(w : WhisperModel; var es : EncoderState; var ds : DecoderState) : int {
    whisper_mel_window(ds.mel, 0l, ds.win)
    whisper_encode(w.enc, es, ds.win)
    whisper_cross_kv(w, ds, es.xb)
    ds.prompt |> clear()
    ds.prompt |> push(w.tok_sot)
    whisper_decode_batch(w, ds, ds.prompt)
    var best = 0
    let n_lang = int(w.n_lang)
    for (i in range(1, n_lang)) {   // argmax over raw logits == argmax over their softmax
        if (ds.logits[w.tok_sot + 1 + i] > ds.logits[w.tok_sot + 1 + best]) {
            best = i
        }
    }
    return best
}

// Resolve the session's language id, running auto-detect on the first audio that reaches a
// driver. Detection reuses the session scratch; the main loop re-encodes window 0 (the
// reference pays the same extra encode for auto).
def private resolve_lang_id(w : WhisperModel; var s : WhisperSession) : int {
    if (s.lang_id < 0) {
        s.lang_id = whisper_detect_language(w, s.es, s.ds)
    }
    return s.lang_id
}

def transcribe(w : WhisperModel; var s : WhisperSession; samples : array<float> | #;
               blk : block<(seg : TranscribeSegment)>) : int {
    //! Transcribe ``samples`` (16 kHz mono f32 PCM), invoking the trailing block per segment as
    //! each 30 s window completes. Segment times are centiseconds. Returns the segment count.
    //! Does not touch the session's fed/pending stream — one-shot and push-chunks coexist.
    var count = 0
    let tm = ref_time_ticks()
    log_mel_whisper(samples, w.mel, w.filters, w.enc.n_mel, s.ds.mel_padded, s.ds.mel)
    asr_prof_add("wh.mel", tm)
    let lang_id = resolve_lang_id(w, s)
    transcribe_mel_windows(w, s.es, s.ds, lang_id, s.no_timestamps, s.translate, 0l, false) $(seg) {
        count++
        blk |> invoke(seg)
    }
    return count
}

def transcribe(w : WhisperModel; var s : WhisperSession; samples : array<float> | #) : string {
    //! One-shot: transcribe ``samples`` and return the full text (concatenated segments).
    return build_string() $(writer) {
        transcribe(w, s, samples) $(seg) {
            writer |> write(seg.text)
        }
    }
}

def feed(var s : WhisperSession; samples : array<float> | #) {
    //! Push a chunk of 16 kHz mono f32 PCM onto the session's stream. Pair with ``drain``
    //! (transcribe complete 30 s windows) and ``flush`` (transcribe the remaining tail).
    s.pending |> push_from(samples)
}

def drain(w : WhisperModel; var s : WhisperSession; blk : block<(seg : TranscribeSegment)>) : int {
    //! Transcribes every COMPLETE 30 s window of the fed stream, invoking the block per segment
    //! (stream-absolute centiseconds). Consumed audio drops from the stream; a sub-window tail
    //! stays pending. Returns the segment count — 0 until at least 30 s is buffered.
    var count = 0
    // no complete window yet -> nothing will transcribe; hold auto-detect for real audio too
    if (long_length(s.pending) < AUDIO_CHUNK_FRAMES * AUDIO_HOP) {
        return 0
    }
    log_mel_whisper(s.pending, w.mel, w.filters, w.enc.n_mel, s.ds.mel_padded, s.ds.mel)
    let lang_id = resolve_lang_id(w, s)
    let consumed = transcribe_mel_windows(w, s.es, s.ds, lang_id,
                                          s.no_timestamps, s.translate, s.t_base, true) $(seg) {
        count++
        blk |> invoke(seg)
    }
    if (consumed > 0l) {
        let keep = long_length(s.pending) - consumed * AUDIO_HOP
        var rest : array<float>
        rest |> resize(int(max(keep, 0l)))
        for (i in range(int(max(keep, 0l)))) {
            rest[i] = s.pending[int(consumed * AUDIO_HOP) + i]
        }
        s.pending <- rest
        s.t_base += consumed
    }
    return count
}

def flush(w : WhisperModel; var s : WhisperSession; blk : block<(seg : TranscribeSegment)>) : int {
    //! Transcribe everything left on the fed stream (including the sub-30 s tail), then clear
    //! it. The session stays usable — subsequent feeds continue the stream timeline.
    var count = 0
    log_mel_whisper(s.pending, w.mel, w.filters, w.enc.n_mel, s.ds.mel_padded, s.ds.mel)
    let lang_id = resolve_lang_id(w, s)
    transcribe_mel_windows(w, s.es, s.ds, lang_id,
                           s.no_timestamps, s.translate, s.t_base, false) $(seg) {
        count++
        blk |> invoke(seg)
    }
    s.t_base += s.ds.mel.n_len_org
    s.pending |> clear()
    return count
}

//! Token ids -> text (raw byte concat; ids at/above eot have no bytes and are skipped).
def whisper_detokenize(w : WhisperModel; toks : array<int> | #) : string {
    return build_string() $(writer) {
        for (t in toks) {
            if (t < w.tok_eot) {
                writer |> write(w.vocab[t])
            }
        }
    }
}

//! The whisper language codes, in language-token id order (index == language id).
def whisper_lang_list() : array<string> {
    return <- [
        "en", "zh", "de", "es", "ru", "ko", "fr", "ja", "pt", "tr",
        "pl", "ca", "nl", "ar", "sv", "it", "id", "hi", "fi", "vi",
        "he", "uk", "el", "ms", "cs", "ro", "da", "hu", "ta", "no",
        "th", "ur", "hr", "bg", "lt", "la", "mi", "ml", "cy", "sk",
        "te", "fa", "lv", "bn", "sr", "az", "sl", "kn", "et", "mk",
        "br", "eu", "is", "hy", "ne", "mn", "bs", "kk", "sq", "sw",
        "gl", "mr", "pa", "si", "km", "sn", "yo", "so", "af", "oc",
        "ka", "be", "tg", "sd", "gu", "am", "yi", "lo", "uz", "fo",
        "ht", "ps", "tk", "nn", "mt", "sa", "lb", "my", "bo", "tl",
        "mg", "as", "tt", "haw", "ln", "ha", "ba", "jw", "su", "yue"]
}

//! lang string ("en", "zh", ...) -> whisper language id (the table order above). -1 when unknown.
def whisper_lang_id(lang : string) : int {
    let langs <- whisper_lang_list()
    for (i in range(length(langs))) {
        if (langs[i] == lang) {
            return i
        }
    }
    return -1
}

//! Whisper's capability sheet: its own language set, translation, segment timestamps.
def whisper_asr_caps(w : WhisperModel) : AsrCaps {
    var c = AsrCaps(translate = w.multilingual,
                    timestamps = AsrTimestamps.segment,
                    streaming = false,
                    prompt = false,
                    default_lang = "en")
    if (w.multilingual) {
        c.languages <- whisper_lang_list()
        if (long_length(c.languages) > w.n_lang) {   // 99-lang models predate "yue"
            c.languages |> resize(w.n_lang)
        }
    } else {
        c.languages <- ["en"]
    }
    return <- c
}

//! The facade's transcribe arm: forward the shared options, transcribe, report the
//! resolved language ("" until auto-detect ran).
def whisper_asr_transcribe(w : WhisperModel; var s : WhisperSession; translate, no_timestamps : bool;
                           samples : array<float> | #; blk : block<(seg : TranscribeSegment)>;
                           var detected_lang : string&) : int {
    s.translate = translate
    s.no_timestamps = no_timestamps
    let n = transcribe(w, s, samples, blk)
    if (s.lang_id >= 0) {
        detected_lang = whisper_lang_list()[s.lang_id]
    }
    return n
}
