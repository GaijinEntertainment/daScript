options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_tts_blocks shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require math
require strings
require daslib/strings_boost
require daslib/archive
require dasllama/dasllama_math
require dasllama/dasllama_math_default   // matmul_kq: the portable K-quant GEMV over disk-order planes
require dasllama/dasllama_par
require dasllama/dasllama_rope
require dasllama/dasllama_plane
require dasllama/dasllama_convert
require dasllama/dasllama_tower
require dasllama/dasllama_gpu_math   // sigmoid_f32 and the STFT scalars: the one form the CPU chain and the kernel homes share
require dasllama/dasllama_common
require dasllama/dasllama_kv_codec   // dot_f16: a vector layer's rows served as the halves its file stores
require dasllama/dasllama_gguf
require dasllama/dasllama_gemm_schema   // Q8K_SUM_ELEMS - the Q8_K activation form's sum block
require dasllama/dasllama_image   // count_meta_fields - the leaf serializers' field tripwire
require daslib/rtti   // this_context().last_exception: the writer stage re-raises a panic it restored state across

//! The StyleTTS2-lineage block home: every operator the TTS families assemble, on f32
//! buffers in one of two layouts - channel-major [C][T] (the reference form, the oracle the
//! parity rail and the block test hold the other form to) or token-major [T][C] (the "rows"
//! form the generator runs: tap-GEMMs on the tiled kernel, row blocks across lanes). One home:
//! a family file re-implementing one of these is a defect.

// ===== weights and the blob =====

//! Where a weight lives in the model's blob plane: `off` floats in, `n` floats long. Beside
//! every weight array: on a served model the array is a borrowed view over that range (bound
//! at post-load, forgotten at finalize); on a staging model it is empty, the bytes sit in the
//! staging blob. An empty span (`n == 0`) is an absent weight.
struct TtsSpan {
    off : int64 = -1l
    n : int64
}

let TTS_SPAN_ON_DEVICE = -2l   //! a span's `off` for a weight a device image's block replaced: `n` elements the host does not hold

//! the elements of a weight the model carries: the array's, or - on a device image, the array dropped - its span's
def tts_held(a : array<auto(ET)>; span : TtsSpan) : int64 => empty(a) && span.off == TTS_SPAN_ON_DEVICE ? span.n : long_length(a)

let BLOB_ALIGN_FLOATS = 64l   // every span starts on a 256-byte boundary, a legal GPU buffer offset

//! `src` appended on the alignment boundary (floats to the float blob, int8 and byte planes byte for byte); its span in blob elements
def blob_push(var blob : array<auto(BT)>; src : array<auto(ST)>) : TtsSpan {
    let n = long_length(src)
    return TtsSpan() if (n == 0l)
    let off = round_up(long_length(blob), BLOB_ALIGN_FLOATS)
    blob |> ensure_capacity(off + n)
    blob |> resize(off + n)
    for (i in range64(n)) {
        static_if (typeinfo stripped_typename(src[0]) == "uint8") {
            blob[off + i] = int8(src[i])
        } else {
            blob[off + i] = src[i]
        }
    }
    return TtsSpan(off = off, n = n)
}

//! bind `a` as a borrowed view over `span` of a served plane: the float plane, or the int8 plane a quant or byte array rides
def bind_span(blob : auto(PT); span : TtsSpan; var a : array<auto(ET)>) {
    return if (span.n == 0l || span.off == TTS_SPAN_ON_DEVICE)
    if (span.off < 0l || span.n > blob.n || span.off > blob.n - span.n) {
        panic("dasLLAMA tts: {typeinfo stripped_typename(a[0])} span {span.off}+{span.n} lies outside the {blob.n}-element blob")
    }
    unsafe {
        _builtin_make_temp_array_i64(a, reinterpret<void?>(plane_at(blob, span.off)), span.n)
    }
}

//! The blob walk's mode: staging moves each weight into `blob` (int8 quants into `qblob`) and
//! records its span; serving binds each weight as a view over `plane` / `qplane` at its span.
struct TtsBlobIo {
    staging : bool
    blob : array<float>?
    qblob : array<int8>?
    spent : table<uint64>?   //! a device image's staging: the data addresses of the arrays its block replaces - each is dropped, its span left empty
    plane : PlaneF = PlaneF()
    qplane : PlaneI8 = PlaneI8()
}

//! A served model's device block as a seat reads it (`ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block`): the pieces' bytes and
//! the plan naming them; empty on a CPU image
struct TtsDevBlock {
    dev : uint64     //! the pieces' bytes, by address: a synthesis carrier holds the block and owns none of it
    dev_n : int64
    plan : uint64    //! the plan's words
    plan_n : int64
    mapped : bool    //! the bytes are a file mapping the model owns (`image_backing_mapped`): a piece's pages go once its upload ends, and read back off the file on a re-arm
}

def tts_dev_block(dev : PlaneU8; plan : PlaneI64; mapped : bool = false) : TtsDevBlock
    => TtsDevBlock(dev = intptr(dev.p), dev_n = dev.n, plan = intptr(plan.p), plan_n = plan.n, mapped = mapped)

//! a TTS stage repacks its Q8_0 planes for the CPU backend on a CPU staging over a repacking backend; a GPU staging keeps
//! disk order. The stage selects the CPU backend either way: the mint's stage-time products run on it
def tts_stage_repacks() : bool {
    let repacks = select_matmul_backend_for_load_()
    return repacks && tower_staging_dev() == TowerDev.none
}

var private g_tts_writer_stage = false   //! `with_tts_writer_stage` runs

//! `blk` run as the writer's stage: the file it writes stores every Q8_0 scale as a half, so the stage holds the halves
def with_tts_writer_stage(blk : block<() : void>) {
    let was = g_tts_writer_stage
    g_tts_writer_stage = true
    try {
        invoke(blk)
    } recover {
        g_tts_writer_stage = was
        panic(this_context().last_exception)
    }
    g_tts_writer_stage = was
}

//! a TTS stage holds its Q8_0 scales as halves, narrowed once (`wqh` beside the quants): a GPU staging's form and the
//! writer's; a CPU staging holds them as floats
def tts_stage_halves() : bool => g_tts_writer_stage || tower_staging_dev() != TowerDev.none

//! a stage whose leaves a device writer lays: a GPU staging's
def tts_stage_device_rows() : bool => tower_staging_dev() != TowerDev.none

//! the conv's inputs sit on the lattice a device writer stores a quant or half plane at as is: 8, a transposed conv's 32
def conv1d_stored_lattice(c : TtsConv1d) : bool => c.cin % (c.transposed ? 32l : 8l) == 0l

//! the conv takes a quant or half form: any on a CPU staging; on a GPU staging only on the stored lattice, off which the
//! device writer would widen the form back to floats - there it keeps the source's floats
def conv1d_reduced_form_served(c : TtsConv1d) : bool => !tts_stage_device_rows() || conv1d_stored_lattice(c)

//! the Q8_0 planes a stage's writer reads sit in the CPU backend's layout (`tts_stage_repacks` held at the stage)
def tts_q8_planes_repacked() : bool => g_active_needs_repack && tower_staging_dev() == TowerDev.none

//! the block's bytes and its plan as planes
def tts_block_dev(b : TtsDevBlock) : PlaneU8 => PlaneU8(p = unsafe(reinterpret<uint8 const?>(b.dev)), n = b.dev_n)
def tts_block_plan(b : TtsDevBlock) : PlaneI64 => PlaneI64(p = unsafe(reinterpret<int64 const?>(b.plan)), n = b.plan_n)

//! one weight through the walk: a float array on the float blob and plane, an int8 or byte (K-quant) array on the int8 ones
def weight_slot(var io : TtsBlobIo; var a : array<auto(ET)>; var span : TtsSpan) {
    if (io.staging && io.spent != null && !empty(a) && key_exists(*io.spent, intptr(unsafe(addr(a[0]))))) {
        span = TtsSpan(off = TTS_SPAN_ON_DEVICE, n = long_length(a))
        delete a
    } elif (io.staging) {
        static_if (typeinfo stripped_typename(a[0]) == "float") {
            span = blob_push(*io.blob, a)
        } else {
            span = blob_push(*io.qblob, a)
        }
        delete a
    } else {
        static_if (typeinfo stripped_typename(a[0]) == "float") {
            bind_span(io.plane, span, a)
        } else {
            bind_span(io.qplane, span, a)
        }
    }
}

//! One named weight of a table through the walk, its span in the table beside it: a staging walk moves the entry `rows`
//! holds, a serving walk binds the entry `spans` names - and neither mints a key the other table does not carry.
def table_slot(var io : TtsBlobIo; var rows : table<string; array<auto(ET)>>; var spans : table<string; TtsSpan>; name : string) {
    return if (io.staging ? !key_exists(rows, name) : !key_exists(spans, name))
    var span = spans?[name] ?? TtsSpan()
    weight_slot(io, rows[name], span)
    spans[name] = span
}

//! A bare weight vector (an embedding table, a Snake alpha, the ISTFT window) with its span.
struct TtsWeight {
    a : array<float>
    span : TtsSpan = TtsSpan()
}

// Every field a TTS leaf struct carries into the image meta is hand-listed in its serialize
// overload; the counts below are the tripwires that catch a field added without a line.
let private TTS_WEIGHT_META_FIELDS = 1
let private TTS_CONV1D_META_FIELDS = 29
let private TTS_LINEAR_META_FIELDS = 14
let private TTS_NORM_META_FIELDS = 2
let private TTS_LSTM_META_FIELDS = 12

def serialize(var arch : Archive; var w : TtsWeight) {
    verify(count_meta_fields(w) == TTS_WEIGHT_META_FIELDS)   // grew TtsWeight? extend this list
    arch |> serialize(w.span)
}

def finalize(var w : TtsWeight) {
    release_plane(w.a)
}

def weights_walk(var io : TtsBlobIo; var w : TtsWeight) {
    weight_slot(io, w.a, w.span)
}

//! One 1-D convolution; `w` is the ONNX layout ([cout][cin][k] forward, [cin][cout][k] transposed)
//! and `conv1d_prepare` mints the one served layout its consumer reads (see the layouts below)
//! - `served_rows` names the consumer: the rows form or the channel-major form.
struct TtsConv1d {
    w : array<float>     // ONNX layout - the channel-major forms' weight (depthwise, im2col)
    wt : array<float>    // [cout*k][cin] - the channel-major transposed conv's GEMM form
    wk : array<float>    // [k][cin][cout_s] - the rows form's per-tap B operand, cout_s on the 16-column tile
    wtr : array<float>   // [cin][k*cout] - the rows form's transposed-conv B operand
    @exact_size wkh : array<uint8>    //! `wk` as the half floats a file stores, two bytes a value - a GPU staging's as the device's rows (`conv1d_half_index`)
    @exact_size wtrh : array<uint8>   //! `wtr` the same way
    wq : array<int8>     // [cout][k*cin] Q8_0 quants, the taps stacked along K, repacked for the backend - the q8 rows form's W
    wqs : array<float>   // the Q8_0 scales of wq, one per 32
    @exact_size wqh : array<uint8>   //! the Q8_0 scales as halves, two bytes a scale: a GPU staging's form, `wqs` empty there
    @exact_size kq : array<uint8>    //! [cout][kq_k] as a K-quant plane pair, the taps stacked along K and K zero-padded to the format's 256, repacked for a backend that carries kq
    @exact_size ks : array<uint8>
    b : array<float>
    w_span : TtsSpan = TtsSpan()
    wt_span : TtsSpan = TtsSpan()
    wk_span : TtsSpan = TtsSpan()
    wtr_span : TtsSpan = TtsSpan()
    wkh_span : TtsSpan = TtsSpan()
    wtrh_span : TtsSpan = TtsSpan()
    wq_span : TtsSpan = TtsSpan()
    wqs_span : TtsSpan = TtsSpan()
    wqh_span : TtsSpan = TtsSpan()
    kq_span : TtsSpan = TtsSpan()
    ks_span : TtsSpan = TtsSpan()
    b_span : TtsSpan = TtsSpan()
    cout : int64
    cout_s : int64
    cin : int64
    k : int64
    stride : int64 = 1l
    pad_l : int64
    pad_r : int64
    dilation : int64 = 1l
    groups : int64 = 1l
    output_padding : int64
    transposed : bool
    served_rows : bool
    q8 : bool
    q8_k : int64         // k*cin
    kq_fmt : int         //! the kernel-layer format id of the kq planes (4 = Q4_K), 0 = the conv has none
    kq_repacked : bool   //! the planes are in the active backend's layout, else disk order
    kq_k : int64         //! k*cin rounded up to 256: the K-quant row's width
}

def serialize(var arch : Archive; var c : TtsConv1d) {
    verify(count_meta_fields(c) == TTS_CONV1D_META_FIELDS)   // grew TtsConv1d? extend this list
    arch |> serialize(c.w_span)
    arch |> serialize(c.wt_span)
    arch |> serialize(c.wk_span)
    arch |> serialize(c.wtr_span)
    arch |> serialize(c.wkh_span)
    arch |> serialize(c.wtrh_span)
    arch |> serialize(c.wq_span)
    arch |> serialize(c.wqs_span)
    arch |> serialize(c.wqh_span)
    arch |> serialize(c.kq_span)
    arch |> serialize(c.ks_span)
    arch |> serialize(c.b_span)
    arch |> serialize_raw(c.cout)
    arch |> serialize_raw(c.cout_s)
    arch |> serialize_raw(c.cin)
    arch |> serialize_raw(c.k)
    arch |> serialize_raw(c.stride)
    arch |> serialize_raw(c.pad_l)
    arch |> serialize_raw(c.pad_r)
    arch |> serialize_raw(c.dilation)
    arch |> serialize_raw(c.groups)
    arch |> serialize_raw(c.output_padding)
    arch |> serialize_raw(c.transposed)
    arch |> serialize_raw(c.served_rows)
    arch |> serialize_raw(c.q8)
    arch |> serialize_raw(c.q8_k)
    arch |> serialize_raw(c.kq_fmt)
    arch |> serialize_raw(c.kq_repacked)
    arch |> serialize_raw(c.kq_k)
}

def finalize(var c : TtsConv1d) {
    release_plane(c.w)
    release_plane(c.wt)
    release_plane(c.wk)
    release_plane(c.wtr)
    release_plane(c.wkh)
    release_plane(c.wtrh)
    release_plane(c.wq)
    release_plane(c.wqs)
    release_plane(c.wqh)
    release_plane(c.kq)
    release_plane(c.ks)
    release_plane(c.b)
}

def weights_walk(var io : TtsBlobIo; var c : TtsConv1d) {
    weight_slot(io, c.w, c.w_span)
    weight_slot(io, c.wt, c.wt_span)
    weight_slot(io, c.wk, c.wk_span)
    weight_slot(io, c.wtr, c.wtr_span)
    weight_slot(io, c.wkh, c.wkh_span)
    weight_slot(io, c.wtrh, c.wtrh_span)
    weight_slot(io, c.wq, c.wq_span)
    weight_slot(io, c.wqs, c.wqs_span)
    weight_slot(io, c.wqh, c.wqh_span)
    weight_slot(io, c.kq, c.kq_span)
    weight_slot(io, c.ks, c.ks_span)
    weight_slot(io, c.b, c.b_span)
}

//! A dense layer, w [nout][nin] with an optional bias; `wt` [nin][nout] is the tiled GEMM's B
//! operand, minted by `linear_prepare` when `nout` sits on the 16-column tile, off a GPU staging.
struct TtsLinear {
    w : array<float>
    wt : array<float>
    @exact_size wh : array<uint8>   //! `w` as the half floats a file stores, two bytes a value: a vector layer served as stored
    wq : array<int8>     // [nout][nin] Q8_0 quants, repacked for the backend - the q8 rows form's W
    wqs : array<float>
    @exact_size wqh : array<uint8>   //! the Q8_0 scales as halves, two bytes a scale: a GPU staging's form, `wqs` empty there
    kq : array<uint8>    // [nout][nin] as a K-quant plane pair (the file's own format), repacked for a backend that carries kq
    ks : array<uint8>
    b : array<float>
    w_span : TtsSpan = TtsSpan()
    wt_span : TtsSpan = TtsSpan()
    wh_span : TtsSpan = TtsSpan()
    wq_span : TtsSpan = TtsSpan()
    wqs_span : TtsSpan = TtsSpan()
    wqh_span : TtsSpan = TtsSpan()
    kq_span : TtsSpan = TtsSpan()
    ks_span : TtsSpan = TtsSpan()
    b_span : TtsSpan = TtsSpan()
    nout : int64
    nin : int64
    q8 : bool
    kq_fmt : int         // the kernel-layer format id of the kq planes (4 = Q4_K), 0 = the layer has none
    kq_repacked : bool   // the planes are in the active backend's layout (matmul_kq_active), else disk order (matmul_kq)
}

def serialize(var arch : Archive; var l : TtsLinear) {
    verify(count_meta_fields(l) == TTS_LINEAR_META_FIELDS)   // grew TtsLinear? extend this list
    arch |> serialize(l.w_span)
    arch |> serialize(l.wt_span)
    arch |> serialize(l.wh_span)
    arch |> serialize(l.wq_span)
    arch |> serialize(l.wqs_span)
    arch |> serialize(l.wqh_span)
    arch |> serialize(l.kq_span)
    arch |> serialize(l.ks_span)
    arch |> serialize(l.b_span)
    arch |> serialize_raw(l.nout)
    arch |> serialize_raw(l.nin)
    arch |> serialize_raw(l.q8)
    arch |> serialize_raw(l.kq_fmt)
    arch |> serialize_raw(l.kq_repacked)
}

def finalize(var l : TtsLinear) {
    release_plane(l.w)
    release_plane(l.wt)
    release_plane(l.wh)
    release_plane(l.wq)
    release_plane(l.wqs)
    release_plane(l.wqh)
    release_plane(l.kq)
    release_plane(l.ks)
    release_plane(l.b)
}

def weights_walk(var io : TtsBlobIo; var l : TtsLinear) {
    weight_slot(io, l.w, l.w_span)
    weight_slot(io, l.wt, l.wt_span)
    weight_slot(io, l.wh, l.wh_span)
    weight_slot(io, l.wq, l.wq_span)
    weight_slot(io, l.wqs, l.wqs_span)
    weight_slot(io, l.wqh, l.wqh_span)
    weight_slot(io, l.kq, l.kq_span)
    weight_slot(io, l.ks, l.ks_span)
    weight_slot(io, l.b, l.b_span)
}

//! A normalization's affine pair; empty arrays mean identity.
struct TtsNorm {
    w : array<float>
    b : array<float>
    w_span : TtsSpan = TtsSpan()
    b_span : TtsSpan = TtsSpan()
}

def serialize(var arch : Archive; var n : TtsNorm) {
    verify(count_meta_fields(n) == TTS_NORM_META_FIELDS)   // grew TtsNorm? extend this list
    arch |> serialize(n.w_span)
    arch |> serialize(n.b_span)
}

def finalize(var n : TtsNorm) {
    release_plane(n.w)
    release_plane(n.b)
}

def weights_walk(var io : TtsBlobIo; var n : TtsNorm) {
    weight_slot(io, n.w, n.w_span)
    weight_slot(io, n.b, n.b_span)
}

//! One LSTM direction, gates in i,f,g,o order: w_ih [4H][nin], w_hh [4H][H], b [4H] (the two
//! bias halves summed at conversion).
struct TtsLstm {
    w_ih : array<float>
    w_hh : array<float>
    @exact_size wq_ih : array<int8>     //! [4 hidden][nin] Q8_0 quants, repacked for the backend - the q8 form's input matrix, in place of `w_ih`
    @exact_size wqs_ih : array<float>
    @exact_size wqh_ih : array<uint8>   //! its scales as halves: a GPU staging's form
    @exact_size wq_hh : array<int8>     //! [4 hidden][hidden] the same for the recurrence, in place of `w_hh`
    @exact_size wqs_hh : array<float>
    @exact_size wqh_hh : array<uint8>   //! its scales as halves: a GPU staging's form
    b : array<float>
    w_ih_span : TtsSpan = TtsSpan()
    w_hh_span : TtsSpan = TtsSpan()
    wq_ih_span : TtsSpan = TtsSpan()
    wqs_ih_span : TtsSpan = TtsSpan()
    wqh_ih_span : TtsSpan = TtsSpan()
    wq_hh_span : TtsSpan = TtsSpan()
    wqs_hh_span : TtsSpan = TtsSpan()
    wqh_hh_span : TtsSpan = TtsSpan()
    b_span : TtsSpan = TtsSpan()
    nin : int64
    hidden : int64
    q8 : bool
}

def serialize(var arch : Archive; var l : TtsLstm) {
    verify(count_meta_fields(l) == TTS_LSTM_META_FIELDS)   // grew TtsLstm? extend this list
    arch |> serialize(l.w_ih_span)
    arch |> serialize(l.w_hh_span)
    arch |> serialize(l.wq_ih_span)
    arch |> serialize(l.wqs_ih_span)
    arch |> serialize(l.wqh_ih_span)
    arch |> serialize(l.wq_hh_span)
    arch |> serialize(l.wqs_hh_span)
    arch |> serialize(l.wqh_hh_span)
    arch |> serialize(l.b_span)
    arch |> serialize_raw(l.nin)
    arch |> serialize_raw(l.hidden)
    arch |> serialize_raw(l.q8)
}

def finalize(var l : TtsLstm) {
    release_plane(l.w_ih)
    release_plane(l.w_hh)
    release_plane(l.wq_ih)
    release_plane(l.wqs_ih)
    release_plane(l.wqh_ih)
    release_plane(l.wq_hh)
    release_plane(l.wqs_hh)
    release_plane(l.wqh_hh)
    release_plane(l.b)
}

def weights_walk(var io : TtsBlobIo; var l : TtsLstm) {
    weight_slot(io, l.w_ih, l.w_ih_span)
    weight_slot(io, l.w_hh, l.w_hh_span)
    weight_slot(io, l.wq_ih, l.wq_ih_span)
    weight_slot(io, l.wqs_ih, l.wqs_ih_span)
    weight_slot(io, l.wqh_ih, l.wqh_ih_span)
    weight_slot(io, l.wq_hh, l.wq_hh_span)
    weight_slot(io, l.wqs_hh, l.wqs_hh_span)
    weight_slot(io, l.wqh_hh, l.wqh_hh_span)
    weight_slot(io, l.b, l.b_span)
}

//! A matrix [nout][nin] of floats as Q8_0 quants and scales, repacked for the backend where `repack` says so; `w` is
//! dropped. The one Q8_0 mint of the TTS leaves: a conv's quant matrix, a linear's, an LSTM's two, a voice pack.
[mint_only(root = true, description = "this mints a TTS matrix of floats into Q8_0 planes")]
def q8_matrix_mint(var w : array<float>; nin, nout : int64; @exact_size var wq : array<int8>; @exact_size var wqs : array<float>; repack : bool) {
    q8_matrix_seat(nin, nout, wq, wqs, repack) $(var q : array<int8>; var qs : array<float>) {
        quantize_q8_0_into(w, nout * nin, q, qs, 0l, 0l)
        for (d in qs) {
            d = f16_to_f32(f32_to_f16(clamp(d, -65504.0, 65504.0)))
        }
    }
    release_plane(w)
}

// The planes of a Q8_0 matrix [nout][nin] sized and filled by `fill` in disk order - where `repack` says so into decode
// temps the backend's repack lays them from, the planes written once: what a mint from floats and a read of a stored tensor share.
[mint_only(description = "this converts a matrix's Q8_0 planes into the active backend's interleave where asked")]
def private q8_matrix_seat(nin, nout : int64; @exact_size var wq : array<int8>; @exact_size var wqs : array<float>; repack : bool;
                           fill : block<(var q : array<int8>; var qs : array<float>) : void>) {
    wq |> reserve_resize(nout * nin)
    wqs |> reserve_resize(nout * nin / Q8_BLOCK_ELEMS)
    if (!repack) {
        invoke(fill, wq, wqs)
        return
    }
    var inscope tq : array<int8>
    var inscope ts : array<float>
    tq |> reserve_resize(nout * nin)
    ts |> reserve_resize(nout * nin / Q8_BLOCK_ELEMS)
    invoke(fill, tq, ts)
    repack_q8q8_weight_from(wq, wqs, 0l, nin, nout, tq, ts)
}

//! A matrix [nout][nin] a file stores as Q8_0 - tensor `name`'s blocks from element `src_off` on - taken as quants and
//! scales, repacked for the backend where `repack` says so: the stored twin of `q8_matrix_mint`, no f32 in between.
[mint_only(root = true, description = "this mints a TTS matrix a file stores as Q8_0 into its planes")]
def q8_matrix_read(m : GGUFMeta; bytes : array<uint8> | #; name : string; nin, nout : int64; @exact_size var wq : array<int8>;
                   @exact_size var wqs : array<float>; repack : bool; src_off : int64 = 0l) {
    if (nin % Q8_BLOCK_ELEMS != 0l) {
        panic("dasLLAMA tts: '{name}' is stored Q8_0 with rows of {nin}, which are not whole blocks of {Q8_BLOCK_ELEMS}")
    }
    q8_matrix_seat(nin, nout, wq, wqs, repack) $(var q : array<int8>; var qs : array<float>) {
        gguf_transcode_q8_0(m, bytes, name, q, qs, 0l, 0l, nout * nin, src_off)
    }
}

//! `q8_matrix_mint` into the staging's form: under a GPU staging (`tts_stage_halves`) the quants in disk order and the scales
//! narrowed once into halves at `wqh`, `wqs` left empty; else the CPU form
[mint_only(root = true, description = "this mints a TTS matrix of floats into Q8_0 planes")]
def q8_matrix_mint(var w : array<float>; nin, nout : int64; @exact_size var wq : array<int8>; @exact_size var wqs : array<float>;
                   @exact_size var wqh : array<uint8>; repack : bool) {
    if (!tts_stage_halves()) {
        q8_matrix_mint(w, nin, nout, wq, wqs, repack)
        return
    }
    let n = nout * nin
    wq |> reserve_resize(n)
    var inscope @exact_size qs : array<float>
    qs |> reserve_resize(n / Q8_BLOCK_ELEMS)
    quantize_q8_0_into(w, n, wq, qs, 0l, 0l)
    wqh |> reserve_resize(long_length(qs) * 2l)
    unsafe {
        var hp = addr<uint16?>(wqh[0])
        for (i in range64(long_length(qs))) {
            hp[i] = uint16(f32_to_f16(clamp(qs[i], -65504.0, 65504.0)))
        }
    }
    release_plane(w)
}

//! `q8_matrix_read` into the staging's form: under a GPU staging the file's quants and its halfword scales as stored, `wqs`
//! left empty; else the CPU form
[mint_only(root = true, description = "this mints a TTS matrix a file stores as Q8_0 into its planes")]
def q8_matrix_read(m : GGUFMeta; bytes : array<uint8> | #; name : string; nin, nout : int64; @exact_size var wq : array<int8>;
                   @exact_size var wqs : array<float>; @exact_size var wqh : array<uint8>; repack : bool; src_off : int64 = 0l) {
    if (!tts_stage_halves()) {
        q8_matrix_read(m, bytes, name, nin, nout, wq, wqs, repack, src_off)
        return
    }
    if (nin % Q8_BLOCK_ELEMS != 0l) {
        panic("dasLLAMA tts: '{name}' is stored Q8_0 with rows of {nin}, which are not whole blocks of {Q8_BLOCK_ELEMS}")
    }
    let n = nout * nin
    wq |> reserve_resize(n)
    var inscope @exact_size h16 : array<uint16>
    h16 |> reserve_resize(n / Q8_BLOCK_ELEMS)
    gguf_transcode_q8_0(m, bytes, name, wq, h16, 0l, 0l, n, src_off)
    wqh |> reserve_resize(long_length(h16) * 2l)
    unsafe {
        memcpy(addr(wqh[0]), addr(h16[0]), long_length(wqh))
    }
}

//! Mint an LSTM direction's Q8_0 form - both matrices, each step's input row and state requantized ahead of a q8 GEMV -
//! where its input and hidden widths quantize per 32; false = the direction keeps its f32 matrices.
def lstm_prepare_q8(var l : TtsLstm; repack : bool) : bool {
    return false if (l.nin % 32l != 0l || l.hidden % 32l != 0l || empty(l.w_ih))
    q8_matrix_mint(l.w_ih, l.nin, 4l * l.hidden, l.wq_ih, l.wqs_ih, l.wqh_ih, repack)
    q8_matrix_mint(l.w_hh, l.hidden, 4l * l.hidden, l.wq_hh, l.wqs_hh, l.wqh_hh, repack)
    l.q8 = true
    return true
}

struct TtsBiLstm {
    fwd : TtsLstm = TtsLstm()
    bwd : TtsLstm = TtsLstm()
}

def weights_walk(var io : TtsBlobIo; var l : TtsBiLstm) {
    weights_walk(io, l.fwd)
    weights_walk(io, l.bwd)
}

//! AdaIN1d: instance norm over time per channel, then (1 + gamma) * x + beta with gamma and
//! beta the two halves of fc(style).
struct TtsAdaIn {
    fc : TtsLinear = TtsLinear()
    norm : TtsNorm = TtsNorm()
}

def weights_walk(var io : TtsBlobIo; var a : TtsAdaIn) {
    weights_walk(io, a.fc)
    weights_walk(io, a.norm)
}

//! AdaLayerNorm: layer norm over channels per position, then the same affine from fc(style).
struct TtsAdaLayerNorm {
    fc : TtsLinear = TtsLinear()
}

def weights_walk(var io : TtsBlobIo; var a : TtsAdaLayerNorm) {
    weights_walk(io, a.fc)
}

//! How a TTS carrier came by its image (`tts_image_origin`).
struct TtsImageOrigin {
    mapped : bool   //! a `.dlim` the image rail mapped; false for an image built in memory - a mint's, or a load's with the rail off
    tag : string    //! the tag the image was baked under, off its own header: the lane, a GPU flavor's suffix after it
}

//! the origin of the image carrier `m` (a `StyleTts2Model`, a `PocketModel`) serves from, off it and the image's header; empty for none
[cold_path]
def tts_image_origin(m) : TtsImageOrigin {
    return TtsImageOrigin() if (m.image_map == null)
    let mapped = image_backing_mapped(m.image_map)
    let tag = (mapped ? image_family_tag_mapped(m.image_map, m.image_bytes)
        : image_family_tag_memory(m.image_map, m.image_bytes))
    return TtsImageOrigin(mapped = mapped, tag = tag)
}

// ===== sizing =====

//! Output length of `c` over `t_in` positions.
def conv1d_out_len(c : TtsConv1d; t_in : int64) : int64 {
    if (c.transposed) {
        return (t_in - 1l) * c.stride - c.pad_l - c.pad_r + c.dilation * (c.k - 1l) + c.output_padding + 1l
    }
    return (t_in + c.pad_l + c.pad_r - c.dilation * (c.k - 1l) - 1l) / c.stride + 1l
}

def conv1d_carry_rows(c : TtsConv1d) : int64 {
    //! the rows a conv sees again ahead of a window: a forward conv its last `k - stride` inputs
    //! (the causal pad's width, zeros before the first window), a transposed one the inputs whose
    //! taps reach past the rows it emitted
    return c.transposed ? (c.k + c.stride - 1l) / c.stride - 1l : c.k - c.stride
}

//! Pad a forward conv's input channels to `cin_s` with zero weights, the ONNX layout kept (a
//! depthwise conv pads its channel count and bias with it), so the conv reads rows padded to
//! the same width - the bake-time transform that puts a concat width on the q8 lane's 32.
[arch(at = "../ARCHITECTURE_TTS.md#tts-padded-input-width")]
def conv1d_pad_cin(var c : TtsConv1d; cin_s : int64) {
    return if (cin_s == c.cin)
    let depthwise = c.groups != 1l
    if (cin_s < c.cin || (depthwise && (c.groups != c.cin || c.cout != c.cin)) || (c.transposed && !depthwise)) {
        panic("dasLLAMA tts: conv1d_pad_cin takes a forward dense conv or a depthwise one and a wider cin; got cin={c.cin} cout={c.cout} -> {cin_s} groups={c.groups} transposed={c.transposed}")
    }
    let k = c.k
    var inscope w : array<float>
    w |> reserve_resize((depthwise ? cin_s : c.cout * cin_s) * k)
    for (v in w) {
        v = 0.0
    }
    if (depthwise) {
        for (i in range64(c.cin * k)) {
            w[i] = c.w[i]
        }
        if (!empty(c.b)) {
            c.b |> reserve_resize(cin_s)
            for (i in range64(c.cin, cin_s)) {
                c.b[i] = 0.0
            }
        }
        c.cout = cin_s
        c.groups = cin_s
    } else {
        for (co in range64(c.cout)) {
            for (ci in range64(c.cin)) {
                for (kk in range64(k)) {
                    w[(co * cin_s + ci) * k + kk] = c.w[(co * c.cin + ci) * k + kk]
                }
            }
        }
    }
    c.cin = cin_s
    c.w <- w
}

//! Pad an AdaIN from `c` to `cs` channels: the two halves of `fc` re-laid at the padded width
//! with zero gamma and beta for the pad, the norm's own affine zeroed there. A pad channel
//! reaches zero only because `concat_rows` writes its input columns zero, never through the norm.
[arch(at = "../ARCHITECTURE_TTS.md#tts-padded-input-width")]
def adain_pad(var a : TtsAdaIn; c, cs : int64) {
    return if (cs == c)
    let nin = a.fc.nin
    var inscope w : array<float>
    w |> reserve_resize(2l * cs * nin)
    for (v in w) {
        v = 0.0
    }
    var inscope b : array<float>
    b |> reserve_resize(2l * cs)
    for (v in b) {
        v = 0.0
    }
    let relay = !empty(a.fc.w)   // a projection a file stores quantized is stored re-laid: its bias and the norm are padded here
    if (!relay && a.fc.nout != 2l * cs) {
        panic("dasLLAMA tts: a stored style projection is {a.fc.nout} wide where its block pads {c} channels to {cs}")
    }
    for (half in range64(2l)) {
        for (ci in range64(c)) {
            if (relay) {
                for (i in range64(nin)) {
                    w[(half * cs + ci) * nin + i] = a.fc.w[(half * c + ci) * nin + i]
                }
            }
            if (!empty(a.fc.b)) {
                b[half * cs + ci] = a.fc.b[half * c + ci]
            }
        }
    }
    if (relay) {
        a.fc.w <- w
    }
    if (!empty(a.fc.b)) {
        a.fc.b <- b
    }
    a.fc.nout = 2l * cs
    if (!empty(a.norm.w)) {
        a.norm.w |> reserve_resize(cs)
        for (i in range64(c, cs)) {
            a.norm.w[i] = 0.0
        }
    }
    if (!empty(a.norm.b)) {
        a.norm.b |> reserve_resize(cs)
        for (i in range64(c, cs)) {
            a.norm.b[i] = 0.0
        }
    }
}

//! row `r` of a Q8_0 matrix [rows][cols] - `repacked` whether it sits in the layout the load repacks to or in disk
//! order - read back as floats at dst[doff ..]
def q8_matrix_row(wq : array<int8>; wqs : array<float>; repacked : bool; cols, rows, r : int64; var dst : array<float>; doff : int64) {
    let layout = active_q8_repack_layout(repacked && g_active_needs_repack)
    unsafe {
        q8_plane_row_f32(addr<int8 const?>(wq[0]), addr<float const?>(wqs[0]), cols, rows, layout, r, addr(dst[doff]))
    }
}

//! row `r` of a K-quant matrix [rows][cols] - `kq_fmt` the planes' kernel-layer format id, `repacked` whether they sit in
//! the active backend's layout or disk order - read back as floats at dst[doff ..]; `who` names the site in a refusal
def kq_matrix_row(kq, ks : array<uint8>; kq_fmt : int; repacked : bool; cols, rows, r : int64; var dst : array<float>; doff : int64; who : string) {
    kq_plane_row_f32(kq_fmt_of_id(kq_fmt, who), kq, ks, cols, rows, repacked ? active_kq_layout_mr(kq_fmt) : 1l, r, dst, doff)
}

// row `r` of a dense conv's quant matrix, Q8_0 or K-quant, its first `n` columns as floats at dst[doff ..]
def private conv1d_quant_matrix_row(c : TtsConv1d; r, n : int64; var dst : array<float>; doff : int64) {
    let rows = conv1d_quant_rows(c)
    if (c.q8 && !empty(c.wqh)) {
        unsafe {
            q8_half_row_f32(addr<int8 const?>(c.wq[0]), addr<uint16 const?>(c.wqh[0]), c.q8_k, r, addr(dst[doff]))
        }
        return
    }
    if (c.q8) {
        q8_matrix_row(c.wq, c.wqs, tts_q8_planes_repacked(), c.q8_k, rows, r, dst, doff)
        return
    }
    var row & = g_quant_row
    row |> reserve_resize(c.kq_k)
    kq_matrix_row(c.kq, c.ks, c.kq_fmt, c.kq_repacked, c.kq_k, rows, r, row, 0l, "a tts conv")
    for (i in range64(n)) {
        dst[doff + i] = row[i]
    }
}

var @scratch @exact_size g_quant_row : array<float>   //! one row of a quant matrix read back as floats

//! the host holds the conv's rows-form B operand as a plane of halves (`wkh`, or `wtrh` on a transposed conv)
def conv1d_host_halves(c : TtsConv1d) : bool => !empty(c.transposed ? c.wtrh : c.wkh)

def conv1d_held_halves(c : TtsConv1d) : bool => (c.transposed ? tts_held(c.wtrh, c.wtrh_span) : tts_held(c.wkh, c.wkh_span)) > 0l

//! the conv carries its weight in the form its lane names, on the host or in a device block
def conv1d_held(c : TtsConv1d) : bool {
    return tts_held(c.wq, c.wq_span) > 0l if (c.q8)
    return tts_held(c.kq, c.kq_span) > 0l if (c.kq_fmt != 0)
    return (tts_held(c.w, c.w_span) > 0l || tts_held(c.wt, c.wt_span) > 0l || conv1d_held_halves(c)
        || (c.transposed ? tts_held(c.wtr, c.wtr_span) : tts_held(c.wk, c.wk_span)) > 0l)
}

//! element `i` of the half plane, widened
def private conv1d_half_at(c : TtsConv1d; i : int64) : float {
    unsafe {
        let hp = addr<uint16 const?>(c.transposed ? c.wtrh[0] : c.wkh[0])
        return f16_to_f32(uint(hp[i]))
    }
}

//! the conv's half plane, null where it holds none
def private conv1d_halves(c : TtsConv1d) : uint16 const? {
    return null if (!conv1d_host_halves(c))
    return unsafe(addr<uint16 const?>(c.transposed ? c.wtrh[0] : c.wkh[0]))
}

//! The rows form's GEMM over a conv's B operand from element `woff`: the f32 plane `wf`, or the half plane `wh` where it is null
def private conv1d_rows_mm(var cp : float?; ap, wf : float const?; wh : uint16 const?; woff, rows, kdim, ndim : int64) {
    unsafe {
        if (wf != null) {
            gemm_f32_jo(cp, ap, wf + woff, rows, kdim, ndim)
        } else {
            gemm_f16w_jo(cp, ap, wh + woff, rows, kdim, ndim)
        }
    }
}

//! the minted rows plane `src` as the halves its file stores, the floats dropped: exact, each float being a half widened
def private rows_narrow(var src : array<float>; var dst : array<uint8>) {
    dst |> reserve_resize(2l * long_length(src))
    unsafe {
        cvt_f32_to_f16(addr<uint16?>(dst[0]), addr<float const?>(src[0]), long_length(src))
    }
    delete src
}

//! row `co` of a dense conv's weight as floats, tap-major at dst[doff + tap * cin + ci], from whichever form the conv holds: `wtr` / `wt`
//! (transposed), `wk` / `w`, or its quant matrix - a forward conv's row `co`, a transposed conv's k lift rows tap * cout + co
def conv1d_weight_row(c : TtsConv1d; co : int64; var dst : array<float>; doff : int64) {
    if ((c.q8 || c.kq_fmt != 0) && !c.transposed) {
        conv1d_quant_matrix_row(c, co, c.k * c.cin, dst, doff)
        return
    }
    if (c.q8 || c.kq_fmt != 0) {
        for (tap in range64(c.k)) {
            conv1d_quant_matrix_row(c, tap * c.cout + co, c.cin, dst, doff + tap * c.cin)
        }
        return
    }
    for (ci in range64(c.cin)) {
        for (tap in range64(c.k)) {
            if (conv1d_host_halves(c)) {
                dst[doff + tap * c.cin + ci] = conv1d_half_at(c, conv1d_half_index(c, co, tap, ci))
                continue
            }
            dst[doff + tap * c.cin + ci] = (c.transposed ? (!empty(c.wtr) ? c.wtr[(ci * c.k + tap) * c.cout + co]
                    : !empty(c.wt) ? c.wt[(co * c.k + tap) * c.cin + ci] : c.w[(ci * c.cout + co) * c.k + tap])
                : (!empty(c.wk) ? c.wk[(tap * c.cin + ci) * c.cout_s + co] : c.w[(co * c.cin + ci) * c.k + tap]))
        }
    }
}

//! where weight (co, tap, ci) sits in the conv's half plane: a GPU staging's device rows [rows][k on 32] (`conv1d_prepare_dev`),
//! else the CPU kernels' B operand - a forward conv's [taps][cin][cout_s], a lift's [cin][taps * cout]
def private conv1d_half_index(c : TtsConv1d; co, tap, ci : int64) : int64 {
    if (tts_stage_device_rows()) {
        let kp = round_up(conv1d_quant_k(c), 32l)
        return c.transposed ? (tap * c.cout + co) * kp + ci : co * kp + tap * c.cin + ci
    }
    return c.transposed ? (ci * c.k + tap) * c.cout + co : (tap * c.cin + ci) * c.cout_s + co
}

//! the layer's rows are a plane of halves (`wh`)
def linear_host_halves(l : TtsLinear) : bool => !empty(l.wh)

//! the layer carries its weight in the form its lane names, on the host or in a device block
def linear_held(l : TtsLinear) : bool {
    return tts_held(l.wq, l.wq_span) > 0l if (l.q8)
    return tts_held(l.kq, l.kq_span) > 0l if (l.kq_fmt != 0)
    return tts_held(l.w, l.w_span) > 0l || tts_held(l.wt, l.wt_span) > 0l || tts_held(l.wh, l.wh_span) > 0l
}

//! Row `o` of a dense layer's weight, dst[doff + i] for the nin inputs, from the layout it serves: `w`, its halves `wh` widened, else the transposed `wt`.
def linear_weight_row(l : TtsLinear; o : int64; var dst : array<float>; doff : int64) {
    if (linear_host_halves(l)) {
        unsafe {
            let hp = addr<uint16 const?>(l.wh[0]) + o * l.nin
            for (i in range64(l.nin)) {
                dst[doff + i] = f16_to_f32(uint(hp[i]))
            }
        }
        return
    }
    for (i in range64(l.nin)) {
        dst[doff + i] = !empty(l.w) ? l.w[o * l.nin + i] : l.wt[i * l.nout + o]
    }
}

//! Can this conv serve the q8 rows form: a dense stride-1 forward conv, or a dense transposed one, whose widths quantize per 32.
def conv1d_q8_eligible(c : TtsConv1d) : bool {
    return false if (c.groups != 1l || c.cin % 32l != 0l)
    return c.transposed ? (c.k * c.cout) % 32l == 0l : (c.stride == 1l && c.cout % 32l == 0l)
}

// A dense conv's quant matrix, the Q8_0 and K-quant forms' one layout. A forward conv's is [cout][k*cin], a row an output
// channel's taps stacked along K; a transposed conv's is its lift [k*cout][cin], row tap * cout + co over the inputs.
def conv1d_quant_rows(c : TtsConv1d) : int64 => c.transposed ? c.k * c.cout : c.cout

def conv1d_quant_k(c : TtsConv1d) : int64 => c.transposed ? c.cin : c.k * c.cin

def private conv1d_quant_row(c : TtsConv1d; j : int64; var dst : array<float>; doff : int64) {
    if (!c.transposed) {
        conv1d_weight_row(c, j, dst, doff)
        return
    }
    let tap = j / c.cout
    let co = j % c.cout
    for (ci in range64(c.cin)) {
        dst[doff + ci] = c.w[(ci * c.cout + co) * c.k + tap]
    }
}

[arch(at = "../ARCHITECTURE_TTS.md#tts-tap-stacking")]
def private conv1d_prepare_q8(var c : TtsConv1d; repack : bool) {
    let kc = conv1d_quant_k(c)
    let rows = conv1d_quant_rows(c)
    var inscope slab : array<float>
    slab |> reserve_resize(rows * kc)
    for (j in range64(rows)) {
        conv1d_quant_row(c, j, slab, j * kc)
    }
    q8_matrix_mint(slab, kc, rows, c.wq, c.wqs, c.wqh, repack)
    c.q8_k = kc
    c.q8 = true
    delete c.w
}

//! Can this conv serve the K-quant rows form: any dense conv, its quant matrix's row zero-padded to the format's 256.
def conv1d_kq_eligible(c : TtsConv1d) : bool => c.groups == 1l

//! Mint a dense conv's K-quant rows form in `fmt` (Q4_K, Q5_K or Q6_K) and drop `w`: its quant matrix with K zero-padded
//! to a whole number of 256-superblocks (`kq_k`), repacked where the backend carries kq kernels.
[arch(at = "../ARCHITECTURE_TTS.md#tts-tap-stacking"), mint_only(root = true, description = "this mints a dense conv's K-quant rows form")]
def conv1d_prepare_kq(var c : TtsConv1d; fmt : KqFmt; repack : bool) {
    if (!conv1d_kq_eligible(c)) {
        panic("dasLLAMA tts: the K-quant form takes a dense conv; got groups={c.groups}")
    }
    let n = conv1d_size_kq(c, fmt)
    var inscope slab : array<float>
    slab |> reserve_resize(n)
    for (j in range64(conv1d_quant_rows(c))) {
        conv1d_quant_row(c, j, slab, j * c.kq_k)
    }
    quantize_kq_plane(fmt, slab, n, c.kq, c.ks, 0l)
    kq_planes_seat(c, kq_schema_id(fmt), c.kq_k, conv1d_quant_rows(c), repack)
    delete c.w
}

// A leaf's K-quant planes [rows][k], filled in disk order, named for the format id `fmt_id` and repacked where the
// backend carries kq kernels: a conv's and a dense layer's one seat.
[mint_only(description = "this converts a leaf's disk-order K-quant planes into the active backend's interleave where asked")]
def private kq_planes_seat(var leaf; fmt_id : int; k, rows : int64; repack : bool) {
    leaf.kq_fmt = fmt_id
    leaf.kq_repacked = false
    if (repack && kernel_backend_has_kq() && tower_staging_dev() == TowerDev.none) {
        repack_kq_weight(fmt_id, leaf.kq, leaf.ks, 0l, k, rows)
        leaf.kq_repacked = true
    }
}

// the plane pair of `n` weights in `fmt`, sized
def private kq_planes_size(fmt : KqFmt; n : int64; @exact_size var kq : array<uint8>; @exact_size var ks : array<uint8>) {
    kq |> reserve_resize(n / KQ_SB_ELEMS * kq_qsb(fmt))
    ks |> reserve_resize(n / KQ_SB_ELEMS * kq_ssb(fmt))
}

// the K-quant row width of the conv's quant matrix set, its planes sized for `fmt`; answers the matrix's element count
def private conv1d_size_kq(var c : TtsConv1d; fmt : KqFmt) : int64 {
    c.cout_s = c.cout
    c.kq_k = round_up(conv1d_quant_k(c), KQ_SB_ELEMS)
    let n = conv1d_quant_rows(c) * c.kq_k
    kq_planes_size(fmt, n, c.kq, c.ks)
    return n
}

//! Give dense conv `c` - its geometry, `cin` and `cout` set - the quant matrix tensor `name` stores: Q8_0 blocks as the
//! q8 rows form's planes (`fmt` = `KqFmt.q8`), or the superblocks of a K-quant `fmt` as its planes, repacked for the
//! backend where `repack` says so. The stored twin of `conv1d_prepare`'s q8 arm and of `conv1d_prepare_kq`.
[arch(at = "../ARCHITECTURE_TTS.md#tts-tap-stacking"), mint_only(root = true, description = "this mints a dense conv's quant matrix off the stored tensor")]
def conv1d_read_quant(var c : TtsConv1d; m : GGUFMeta; bytes : array<uint8> | #; name : string; fmt : KqFmt; repack : bool) {
    if (!conv1d_kq_eligible(c)) {
        panic("dasLLAMA tts: '{name}' is stored quantized; the quant matrix is a dense conv's, got groups={c.groups}")
    }
    if (fmt == KqFmt.q8) {
        c.cout_s = c.cout
        c.q8_k = conv1d_quant_k(c)
        q8_matrix_read(m, bytes, name, c.q8_k, conv1d_quant_rows(c), c.wq, c.wqs, c.wqh, repack)
        c.q8 = true
        return
    }
    let n = conv1d_size_kq(c, fmt)
    gguf_transcode_kq(m, bytes, name, fmt, c.kq, c.ks, 0l, n)
    kq_planes_seat(c, kq_schema_id(fmt), c.kq_k, conv1d_quant_rows(c), repack)
}

//! Mint the one served layout of a dense conv and drop what the consumer never reads: the rows
//! form takes `wk` (forward) or `wtr` (transposed) - or, with `q8`, the quant matrix - and loses `w`;
//! the channel-major form keeps `w`, a transposed one minting `wt` in its place, and takes the quant matrix under `q8_channel_major`.
def conv1d_prepare(var c : TtsConv1d; q8 : bool = false; repack : bool = false; q8_channel_major : bool = false; halves : bool = false) {
    c.cout_s = c.cout
    return if (c.groups != 1l)
    if (q8 && (c.served_rows || q8_channel_major) && conv1d_q8_eligible(c)) {
        conv1d_prepare_q8(c, repack)
        return
    }
    if (c.served_rows && tts_stage_device_rows()) {
        conv1d_prepare_dev(c, halves && conv1d_reduced_form_served(c))
        return
    }
    if (c.transposed) {
        if (c.served_rows) {
            c.wtr |> reserve_resize(c.cin * c.k * c.cout)
        } else {
            c.wt |> reserve_resize(c.cout * c.k * c.cin)
        }
        for (ci in range64(c.cin)) {
            for (co in range64(c.cout)) {
                for (kk in range64(c.k)) {
                    let v = c.w[(ci * c.cout + co) * c.k + kk]
                    if (c.served_rows) {
                        c.wtr[(ci * c.k + kk) * c.cout + co] = v
                    } else {
                        c.wt[(co * c.k + kk) * c.cin + ci] = v
                    }
                }
            }
        }
        delete c.w
    } elif (c.served_rows) {
        c.cout_s = round_up(c.cout, 16l)
        c.wk |> reserve_resize(c.k * c.cin * c.cout_s)
        for (i in range64(c.k * c.cin * c.cout_s)) {
            c.wk[i] = 0.0
        }
        for (co in range64(c.cout)) {
            for (ci in range64(c.cin)) {
                for (kk in range64(c.k)) {
                    c.wk[(kk * c.cin + ci) * c.cout_s + co] = c.w[(co * c.cin + ci) * c.k + kk]
                }
            }
        }
        delete c.w
    }
    if (halves && c.served_rows) {
        if (c.transposed) {
            rows_narrow(c.wtr, c.wtrh)
        } else {
            rows_narrow(c.wk, c.wkh)
        }
    }
}

//! A GPU staging's rows conv: the device writer reads `w` in the source's order, one pass; `halves` narrows it once
//! into the device's rows instead - [rows][k on 32] of its quant matrix (`conv1d_quant_rows` / `conv1d_quant_k`) - and drops `w`.
def private conv1d_prepare_dev(var c : TtsConv1d; halves : bool) {
    if (!c.transposed) {
        c.cout_s = round_up(c.cout, 16l)
    }
    return if (!halves)
    let kc = conv1d_quant_k(c)
    let kp = round_up(kc, 32l)
    var inscope rows : array<float>
    rows |> reserve_resize(conv1d_quant_rows(c) * kp)
    for (j in range64(conv1d_quant_rows(c))) {
        conv1d_quant_row(c, j, rows, j * kp)
        for (i in range64(kc, kp)) {
            rows[j * kp + i] = 0.0
        }
    }
    if (c.transposed) {
        rows_narrow(rows, c.wtrh)
    } else {
        rows_narrow(rows, c.wkh)
    }
    delete c.w
}

// ===== layout =====

//! [T][C] -> [C][T]
def transpose_tc(x : array<float>; t, c : int64; @scratch var y : array<float>) {
    transpose_tc_strided(x, t, c, c, y)
}

//! [T][C] rows of stride `row_stride` (>= c; the served width's padding columns dropped) -> [C][T]
def transpose_tc_strided(x : array<float>; t, c, row_stride : int64; @scratch var y : array<float>) {
    unsafe(scratch_resize(y, c * t))
    for (ti in range64(t)) {
        let row = ti * row_stride
        for (ci in range64(c)) {
            y[ci * t + ti] = x[row + ci]
        }
    }
}

// ===== convolution =====

// ===== kernel-private scratch: module globals, one per buffer (ARCHITECTURE_TTS_MEMORY.md#tts-scratch-carrier) =====
var @scratch g_conv_col : array<float>
var @scratch g_conv_ytm : array<float>
var @scratch g_convt_xtm : array<float>
var @scratch g_convt_v : array<float>
var @scratch g_rows_v : array<float>
var @scratch g_q8_xq : array<int8>
var @scratch g_q8_xs : array<float>
var @scratch g_q8_xst : array<int8>
var @scratch g_q8_xss : array<float>
var @scratch g_rows_xst : array<float>
var @scratch g_adain_h : array<float>
var @scratch g_adain_mean : array<float>
var @scratch g_adain_ssq : array<float>
var @scratch g_adain_scale : array<float>
var @scratch g_adain_shift : array<float>
var @scratch g_colsum_part : array<float>
var @scratch g_lstm_h : array<float>
var @scratch g_lstm_c : array<float>
var @scratch g_lstm_xin : array<float>
var @scratch g_lstm_gates : array<float>
var @scratch g_lstm_gates2 : array<float>
var @scratch @exact_size g_lstm_xq : array<int8>     //! a q8 LSTM step's input row as Q8_0 quants and scales
var @scratch @exact_size g_lstm_xqs : array<float>
var @scratch @exact_size g_lstm_hq : array<int8>     //! ... and its state
var @scratch @exact_size g_lstm_hqs : array<float>
var @scratch g_snake_inv : array<float>
var @scratch g_rope_cos : array<float>
var @scratch g_rope_sin : array<float>
var @scratch @exact_size g_sine_rad : array<float>
var @scratch @exact_size g_sine_low : array<float>
var @scratch @exact_size g_sine_phase : array<float>

let private CONV_IM2COL_ROWS = 1024l

def private conv1d_dense(c : TtsConv1d; x : array<float>; t_in : int64; var y : array<float>) {
    let t_out = conv1d_out_len(c, t_in)
    let kw = c.cin * c.k
    var col & = g_conv_col
    var ytm & = g_conv_ytm
    unsafe(scratch_resize(col, CONV_IM2COL_ROWS * kw))
    unsafe(scratch_resize(ytm, CONV_IM2COL_ROWS * c.cout))
    var t0 = 0l
    while (t0 < t_out) {
        let rows = min(CONV_IM2COL_ROWS, t_out - t0)
        for (r in range64(rows)) {
            let base = (t0 + r) * c.stride - c.pad_l
            for (ci in range64(c.cin)) {
                let xrow = ci * t_in
                let crow = r * kw + ci * c.k
                for (kk in range64(c.k)) {
                    let p = base + kk * c.dilation
                    col[crow + kk] = (p >= 0l && p < t_in) ? x[xrow + p] : 0.0
                }
            }
        }
        matmul_batch(ytm, c.w, col, kw, c.cout, rows)
        for (co in range64(c.cout)) {
            let bias = empty(c.b) ? 0.0 : c.b[co]
            let yrow = co * t_out + t0
            for (r in range64(rows)) {
                y[yrow + r] = ytm[r * c.cout + co] + bias
            }
        }
        t0 += rows
    }
}

def private conv1d_depthwise(c : TtsConv1d; x : array<float>; t_in : int64; var y : array<float>) {
    let t_out = conv1d_out_len(c, t_in)
    for (ch in range64(c.cout)) {
        let bias = empty(c.b) ? 0.0 : c.b[ch]
        let xrow = ch * t_in
        let wrow = ch * c.k
        for (t in range64(t_out)) {
            var acc = bias
            let base = t * c.stride - c.pad_l
            for (kk in range64(c.k)) {
                let p = base + kk * c.dilation
                if (p >= 0l && p < t_in) {
                    acc += c.w[wrow + kk] * x[xrow + p]
                }
            }
            y[ch * t_out + t] = acc
        }
    }
}

def private conv1d_transposed_dense(c : TtsConv1d; x : array<float>; t_in : int64; var y : array<float>) {
    let t_out = conv1d_out_len(c, t_in)
    for (co in range64(c.cout)) {
        let bias = empty(c.b) ? 0.0 : c.b[co]
        for (t in range64(t_out)) {
            y[co * t_out + t] = bias
        }
    }
    let d = c.cout * c.k
    var xtm & = g_convt_xtm
    var v & = g_convt_v
    transpose_ct(x, c.cin, t_in, xtm)
    unsafe(scratch_resize(v, t_in * d))
    matmul_batch(v, c.wt, xtm, c.cin, d, t_in)
    for (t in range64(t_in)) {
        let vrow = t * d
        for (co in range64(c.cout)) {
            let yrow = co * t_out
            for (kk in range64(c.k)) {
                let p = t * c.stride + kk * c.dilation - c.pad_l
                if (p >= 0l && p < t_out) {
                    y[yrow + p] += v[vrow + co * c.k + kk]
                }
            }
        }
    }
}

def private conv1d_transposed_depthwise(c : TtsConv1d; x : array<float>; t_in : int64; var y : array<float>) {
    let t_out = conv1d_out_len(c, t_in)
    for (ch in range64(c.cout)) {
        let bias = empty(c.b) ? 0.0 : c.b[ch]
        let yrow = ch * t_out
        for (t in range64(t_out)) {
            y[yrow + t] = bias
        }
        let xrow = ch * t_in
        let wrow = ch * c.k
        for (t in range64(t_in)) {
            let xv = x[xrow + t]
            for (kk in range64(c.k)) {
                let p = t * c.stride + kk * c.dilation - c.pad_l
                if (p >= 0l && p < t_out) {
                    y[yrow + p] += c.w[wrow + kk] * xv
                }
            }
        }
    }
}

var @scratch @exact_size g_conv_xr : array<float>   //! a quantized channel-major conv's input as rows
var @scratch @exact_size g_conv_yr : array<float>   //! ... and its output

// a dense channel-major conv that holds a quant matrix: the matrix has one layout, so the conv runs as rows between two transposes
def private conv1d_dense_quant(c : TtsConv1d; x : array<float>; t_in, t_out : int64; var y : array<float>) {
    var xr & = g_conv_xr
    var yr & = g_conv_yr
    xr |> overwrite_resize(t_in * c.cin)
    for (ci in range64(c.cin)) {
        for (t in range64(t_in)) {
            xr[t * c.cin + ci] = x[ci * t_in + t]
        }
    }
    conv1d_rows(c, xr, t_in, yr)
    for (co in range64(c.cout)) {
        for (t in range64(t_out)) {
            y[co * t_out + t] = yr[t * c.cout_s + co]
        }
    }
}

//! y [cout][t_out] = conv(x [cin][t_in]); grouped convs are the depthwise case only.
def conv1d(c : TtsConv1d; x : array<float>; t_in : int64; @scratch @exact_size var y : array<float>) {
    let t_out = conv1d_out_len(c, t_in)
    unsafe(scratch_resize(y, c.cout * t_out))
    if (c.groups == 1l && (c.q8 || c.kq_fmt != 0)) {
        conv1d_dense_quant(c, x, t_in, t_out, y)
    } elif (c.groups == 1l) {
        if (c.transposed) {
            conv1d_transposed_dense(c, x, t_in, y)
        } else {
            conv1d_dense(c, x, t_in, y)
        }
    } elif (c.groups == c.cin && c.groups == c.cout) {
        if (c.transposed) {
            conv1d_transposed_depthwise(c, x, t_in, y)
        } else {
            conv1d_depthwise(c, x, t_in, y)
        }
    } else {
        panic("dasLLAMA tts: grouped conv with groups={c.groups} cin={c.cin} cout={c.cout} is not the depthwise shape")
    }
}

// ===== convolution, rows form =====

let private ROWS_OVERSPLIT = 2   // row-block chunks per lane: balance against the tap ranges' ragged ends

//! A row-block edge snapped up to the tile's 4-row group (the last edge stays at `t`), so no
//! lane's block ends in the scalar remainder rows; both ends of every block snap the same way.
def private tile_edge(r, t : int64) : int64 => min(t, round_up(r, 4l))

//! Every rows-form kernel walks channels four at a time.
def private rows_width_check(c : int64; what : string) {
    if (c % 4l != 0l) {
        panic("dasLLAMA tts: {what} needs a channel count divisible by 4, got {c}")
    }
}

//! Rows [r0, r1) of y at row stride `width` start as the bias - its first `nbias` columns, zero past them - for a GEMM to accumulate onto.
def private rows_bias_init(var yp : float?; r0, r1, width, nbias : int64; bp : float const?) {
    for (r in range64(r0, r1)) {
        var yrow = unsafe(yp + r * width)
        for (co in range64(width)) {
            unsafe {
                yrow[co] = co < nbias ? bp[co] : 0.0
            }
        }
    }
}

[arch(at = "../ARCHITECTURE_TTS.md#tts-two-layouts")]
def private conv1d_rows_dense(c : TtsConv1d; x : array<float>; t_in : int64; var y : array<float>) {
    let t_out = conv1d_out_len(c, t_in)
    let cin = c.cin
    let cout = c.cout_s
    let nbias = empty(c.b) ? 0l : c.cout
    let k = c.k
    let dil = c.dilation
    let pad_l = c.pad_l
    var yp = unsafe(addr(y[0]))
    let xp = unsafe(addr<float const?>(x[0]))
    let wp = empty(c.wk) ? null : unsafe(addr<float const?>(c.wk[0]))
    let hp = conv1d_halves(c)
    let bp = nbias > 0l ? unsafe(addr<float const?>(c.b[0])) : null
    let chunks = matmul_chunks(int(t_out), ROWS_OVERSPLIT, t_out * cin * cout * k)
    maybe_parallel_for(0, int(t_out), chunks) $(rb, re) {
        unsafe {
            let rb4 = tile_edge(int64(rb), t_out)
            let re4 = tile_edge(int64(re), t_out)
            rows_bias_init(yp, rb4, re4, cout, nbias, bp)
            for (kk in range64(k)) {
                let shift = kk * dil - pad_l
                let r0 = max(rb4, -shift)
                let r1 = min(re4, t_in - shift)
                continue if (r1 <= r0)
                let ra = min(r1, round_up(r0, 4l))
                if (ra > r0) {
                    conv1d_rows_mm(yp + r0 * cout, xp + (r0 + shift) * cin, wp, hp, kk * cin * cout, ra - r0, cin, cout)
                }
                if (r1 > ra) {
                    conv1d_rows_mm(yp + ra * cout, xp + (ra + shift) * cin, wp, hp, kk * cin * cout, r1 - ra, cin, cout)
                }
            }
        }
    }
}

// A transposed conv's lift over a quant matrix: input rows [q0, q0 + rows) requantized where they sit - to Q8_0, or zero-padded
// to `kq_k` and to Q8_K - then one batched GEMM into v [rows][k*cout]
def private transposed_lift_quant(c : TtsConv1d; xp : float const?; q0, rows : int64; var vp : float?) {
    let cin = c.cin
    let d = c.k * c.cout
    if (c.q8) {
        var xq & = g_q8_xq
        var xs & = g_q8_xs
        unsafe(scratch_resize(xq, rows * cin))
        unsafe(scratch_resize(xs, rows * cin / 32l))
        unsafe {
            quantize_q8_0_into_ptr(xp + q0 * cin, rows * cin, addr(xq[0]), addr(xs[0]), 0l, 0l)
            invoke(g_mm_q8q8_batch, vp, addr<int8 const?>(c.wq[0]), addr<float const?>(c.wqs[0]), addr<int8 const?>(xq[0]),
                   addr<float const?>(xs[0]), cin, d, rows)
        }
        return
    }
    let kk = c.kq_k
    var xq & = g_kq_xq
    var xst & = g_kq_xst
    var xs & = g_kq_xs
    var xbs & = g_kq_xbs
    xst |> overwrite_resize(rows * kk)
    xq |> overwrite_resize(rows * kk)
    xs |> overwrite_resize(rows * kk / KQ_SB_ELEMS)
    xbs |> overwrite_resize(rows * kk / Q8K_SUM_ELEMS)
    stack_tap_rows(unsafe(addr(xst[0])), xp, 0l, rows, q0, 1l, cin, kk, 1l, 1l, 0l, q0 + rows)
    requant_rows_q8k_bs(xst, kk, rows, xq, xs, xbs, rows * kk >= g_requant_par_threshold)
    unsafe {
        matmul_kq_rows_at(c.kq_fmt, c.kq_repacked, vp, addr<uint8 const?>(c.kq[0]), addr<uint8 const?>(c.ks[0]),
                          addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), addr<int const?>(xbs[0]), kk, d, rows)
    }
}

// Transposed dense conv: one GEMM lifts every input row to its k taps [t_in][k*cout], then
// each output row gathers the taps that land on it - disjoint rows, so both halves split
// across lanes.
def private conv1d_rows_transposed(c : TtsConv1d; x : array<float>; t_in : int64; var y : array<float>) {
    let t_out = conv1d_out_len(c, t_in)
    let cin = c.cin
    let cout = c.cout
    let k = c.k
    let dil = c.dilation
    let pad_l = c.pad_l
    let stride = c.stride
    let d = k * cout
    let has_bias = !empty(c.b)
    let quant = c.q8 || c.kq_fmt != 0
    // blocks of input rows from the last down: an output row still takes its taps in kk order
    let lift_rows = clamp(ROWS_STACK_BYTES / (d * 4l) / 4l * 4l, 64l, max(t_in, 64l))
    var v & = g_rows_v
    unsafe(scratch_resize(v, lift_rows * d))
    var vp = unsafe(addr(v[0]))
    let xp = unsafe(addr<float const?>(x[0]))
    let wp = quant || empty(c.wtr) ? null : unsafe(addr<float const?>(c.wtr[0]))
    let hp = conv1d_halves(c)
    var yp = unsafe(addr(y[0]))
    let vcp = unsafe(addr<float const?>(v[0]))
    let b4p = has_bias ? unsafe(addr<float4 const?>(c.b[0])) : null
    let c4 = cout / 4l
    maybe_parallel_for(0, int(t_out), matmul_chunks(int(t_out), ROWS_OVERSPLIT, t_out * cout)) $(rb, re) {
        unsafe {
            for (p in range64(int64(rb), int64(re))) {
                var y4 = reinterpret<float4?>(yp + p * cout)
                for (j in range64(c4)) {
                    y4[j] = has_bias ? b4p[j] : float4(0.0)
                }
            }
        }
    }
    var q1 = t_in
    while (q1 > 0l) {
        let q0 = max(0l, q1 - lift_rows)
        let rows = q1 - q0
        if (quant) {
            transposed_lift_quant(c, xp, q0, rows, vp)
        } else {
            let chunks_in = matmul_chunks(int(rows), ROWS_OVERSPLIT, rows * cin * d)
            maybe_parallel_for(0, int(rows), chunks_in) $(rb, re) {
                unsafe {
                    let rb4 = tile_edge(int64(rb), rows)
                    let re4 = tile_edge(int64(re), rows)
                    for (i in range64(rb4 * d, re4 * d)) {
                        vp[i] = 0.0
                    }
                    if (re4 > rb4) {
                        conv1d_rows_mm(vp + rb4 * d, xp + (q0 + rb4) * cin, wp, hp, 0l, re4 - rb4, cin, d)
                    }
                }
            }
        }
        // the output rows this block's inputs reach
        let p0 = max(0l, q0 * stride - pad_l)
        let p1 = min(t_out, (q1 - 1l) * stride + (k - 1l) * dil - pad_l + 1l)
        if (p1 > p0) {
            let chunks_out = matmul_chunks(int(p1 - p0), ROWS_OVERSPLIT, (p1 - p0) * d)
            maybe_parallel_for(0, int(p1 - p0), chunks_out) $(rb, re) {
                unsafe {
                    for (p in range64(p0 + int64(rb), p0 + int64(re))) {
                        var y4 = reinterpret<float4?>(yp + p * cout)
                        for (kk in range64(k)) {
                            let q = p + pad_l - kk * dil
                            continue if (q < 0l || q % stride != 0l)
                            let qi = q / stride
                            continue if (qi < q0 || qi >= q1)
                            let v4 = reinterpret<float4 const?>(vcp + (qi - q0) * d + kk * cout)
                            for (j in range64(c4)) {
                                y4[j] += v4[j]
                            }
                        }
                    }
                }
            }
        }
        q1 = q0
    }
}

let private ROWS_STACK_BYTES = 4l * 1024l * 1024l   // a stacked chunk stays cache-resident while the GEMM reads it

//! chunk rows [rb, re) from output row r0: tap j reads input row (r0 + r) * stride + j * dil - pad, `width` wide, at dst [row][j * width],
//! a dst row `row` wide - the k taps, then zeros
[arch(at = "../ARCHITECTURE_TTS.md#tts-tap-stacking")]
def private stack_tap_rows(var dst : auto(TT)?; src : TT const?; rb, re, r0, k, width, row, stride, dil, pad, t_in : int64) {
    for (r in range64(rb, re)) {
        for (j in range64(k * width, row)) {
            unsafe(dst[r * row + j]) = TT(0)
        }
        for (kk in range64(k)) {
            let s = (r0 + r) * stride + kk * dil - pad
            var drow = unsafe(dst + (r * row + kk * width))
            if (s >= 0l && s < t_in) {
                unsafe {
                    memcpy(drow, src + s * width, width * int64(typeinfo sizeof(type<TT>)))
                }
            } else {
                for (j in range64(width)) {
                    unsafe(drow[j]) = TT(0)
                }
            }
        }
    }
}

[arch(at = "../ARCHITECTURE_TTS.md#tts-tap-stacking")]
def private conv1d_rows_dense_strided(c : TtsConv1d; x : array<float>; t_in : int64; var y : array<float>) {
    let t_out = conv1d_out_len(c, t_in)
    let cin = c.cin
    let cout = c.cout_s
    let nbias = empty(c.b) ? 0l : c.cout
    let k = c.k
    let kc = k * cin
    let stride = c.stride
    let dil = c.dilation
    let pad = c.pad_l
    var xst & = g_rows_xst
    let chunk = clamp(ROWS_STACK_BYTES / (kc * 4l) / 4l * 4l, 64l, t_out)
    unsafe(scratch_resize(xst, chunk * kc))
    var yp = unsafe(addr(y[0]))
    let xp = unsafe(addr<float const?>(x[0]))
    let wp = empty(c.wk) ? null : unsafe(addr<float const?>(c.wk[0]))
    let hp = conv1d_halves(c)
    let bp = nbias > 0l ? unsafe(addr<float const?>(c.b[0])) : null
    var xstp = unsafe(addr(xst[0]))
    var r0 = 0l
    while (r0 < t_out) {
        let rows = min(chunk, t_out - r0)
        maybe_parallel_for(0, int(rows), lanes_for_work(rows * kc, 0)) $(rb, re) {
            stack_tap_rows(xstp, xp, int64(rb), int64(re), r0, k, cin, kc, stride, dil, pad, t_in)
        }
        let chunks = matmul_chunks(int(rows), ROWS_OVERSPLIT, rows * kc * cout)
        maybe_parallel_for(0, int(rows), chunks) $(rb, re) {
            unsafe {
                let rb4 = tile_edge(int64(rb), rows)
                let re4 = tile_edge(int64(re), rows)
                rows_bias_init(yp, r0 + rb4, r0 + re4, cout, nbias, bp)
                if (re4 > rb4) {
                    conv1d_rows_mm(yp + (r0 + rb4) * cout, xstp + rb4 * kc, wp, hp, 0l, re4 - rb4, kc, cout)
                }
            }
        }
        r0 += rows
    }
}

[arch(at = "../ARCHITECTURE_TTS.md#tts-tap-stacking")]
def private conv1d_rows_dense_q8(c : TtsConv1d; x : array<float>; t_in : int64; var y : array<float>) {
    let t_out = conv1d_out_len(c, t_in)
    let cin = c.cin
    let cout = c.cout_s
    let nb = cin / 32l
    let kc = c.q8_k
    let knb = kc / 32l
    let nbias = empty(c.b) ? 0l : c.cout
    var xq & = g_q8_xq
    var xs & = g_q8_xs
    var xst & = g_q8_xst
    var xss & = g_q8_xss
    unsafe(scratch_resize(xq, t_in * cin))
    unsafe(scratch_resize(xs, t_in * nb))
    quantize_q8_0_into(x, t_in * cin, xq, xs, 0l, 0l)
    let chunk = clamp(ROWS_STACK_BYTES / kc / 4l * 4l, 64l, t_out)
    unsafe(scratch_resize(xst, chunk * kc))
    unsafe(scratch_resize(xss, chunk * knb))
    var yp = unsafe(addr(y[0]))
    let bp = nbias > 0l ? unsafe(addr<float const?>(c.b[0])) : null
    let wqp = unsafe(addr<int8 const?>(c.wq[0]))
    let wsp = unsafe(addr<float const?>(c.wqs[0]))
    let xqp = unsafe(addr<int8 const?>(xq[0]))
    let xsp = unsafe(addr<float const?>(xs[0]))
    var xstp = unsafe(addr(xst[0]))
    var xssp = unsafe(addr(xss[0]))
    let k = c.k
    let dil = c.dilation
    let pad = c.pad_l
    var r0 = 0l
    while (r0 < t_out) {
        let rows = min(chunk, t_out - r0)
        maybe_parallel_for(0, int(rows), lanes_for_work(rows * kc, 0)) $(rb, re) {
            stack_tap_rows(xstp, xqp, int64(rb), int64(re), r0, k, cin, kc, 1l, dil, pad, t_in)
            stack_tap_rows(xssp, xsp, int64(rb), int64(re), r0, k, nb, knb, 1l, dil, pad, t_in)
        }
        invoke(g_mm_q8q8_batch, unsafe(yp + r0 * cout), wqp, wsp, xstp, xssp, kc, cout, rows)
        if (nbias > 0l) {
            add_bias_rows_at(y, bp, cout, rows, r0)
        }
        r0 += rows
    }
}

// The K-quant lane of the rows conv: per chunk of output rows the k shifted input rows stacked side by side as floats, zeros
// past them to `kq_k`, requantized to the Q8_K form at once, then one batched kq GEMM over the repacked or the disk-order planes.
[arch(at = "../ARCHITECTURE_TTS.md#tts-tap-stacking")]
def private conv1d_rows_dense_kq(c : TtsConv1d; x : array<float>; t_in : int64; var y : array<float>) {
    let t_out = conv1d_out_len(c, t_in)
    let cin = c.cin
    let cout = c.cout
    let kk = c.kq_k
    let nbias = empty(c.b) ? 0l : c.cout
    var xst & = g_kq_xst
    var xq & = g_kq_xq
    var xs & = g_kq_xs
    var xbs & = g_kq_xbs
    let chunk = clamp(ROWS_STACK_BYTES / (4l * kk) / 4l * 4l, 64l, max(t_out, 64l))
    xst |> overwrite_resize(chunk * kk)
    xq |> overwrite_resize(chunk * kk)
    xs |> overwrite_resize(chunk * kk / KQ_SB_ELEMS)
    xbs |> overwrite_resize(chunk * kk / Q8K_SUM_ELEMS)
    var yp = unsafe(addr(y[0]))
    let bp = nbias > 0l ? unsafe(addr<float const?>(c.b[0])) : null
    let xp = unsafe(addr<float const?>(x[0]))
    var xstp = unsafe(addr(xst[0]))
    let k = c.k
    let stride = c.stride
    let dil = c.dilation
    let pad = c.pad_l
    var r0 = 0l
    while (r0 < t_out) {
        let rows = min(chunk, t_out - r0)
        maybe_parallel_for(0, int(rows), lanes_for_work(rows * kk, 0)) $(rb, re) {
            stack_tap_rows(xstp, xp, int64(rb), int64(re), r0, k, cin, kk, stride, dil, pad, t_in)
        }
        requant_rows_q8k_bs(xst, kk, rows, xq, xs, xbs, rows * kk >= g_requant_par_threshold)
        unsafe {
            matmul_kq_rows_at(c.kq_fmt, c.kq_repacked, yp + r0 * cout, addr<uint8 const?>(c.kq[0]), addr<uint8 const?>(c.ks[0]),
                              addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), addr<int const?>(xbs[0]), kk, cout, rows)
        }
        if (nbias > 0l) {
            add_bias_rows_at(y, bp, cout, rows, r0)
        }
        r0 += rows
    }
}

//! y [t_out][cout_s] = conv(x [t_in][cin]) in the rows form, the row stride the served width
//! `cout_s`: dense convs only - forward (stride 1 as tap-GEMMs, strided over stacked tap rows)
//! or transposed, a conv minted q8 on the q8 lane; a grouped conv runs the channel-major form.
def conv1d_rows(c : TtsConv1d; x : array<float>; t_in : int64; @scratch @exact_size var y : array<float>) {
    if (c.groups != 1l) {
        panic("dasLLAMA tts: the rows conv takes a dense conv; got groups={c.groups}")
    }
    if (c.q8 && !c.transposed && c.stride != 1l) {
        panic("dasLLAMA tts: the q8 rows form of a forward conv is stride 1; got stride={c.stride}")
    }
    if (!c.q8 && c.kq_fmt == 0 && empty(c.transposed ? c.wtr : c.wk) && !conv1d_host_halves(c)) {
        panic("dasLLAMA tts: a rows conv with no rows layout - a prepared image older than this build's served layouts; delete the .dlim beside the GGUF")
    }
    let t_out = conv1d_out_len(c, t_in)
    unsafe(scratch_resize(y, t_out * c.cout_s))
    if (c.transposed) {
        rows_width_check(c.cout, "conv1d_rows (transposed)")
        conv1d_rows_transposed(c, x, t_in, y)
    } elif (c.kq_fmt != 0) {
        conv1d_rows_dense_kq(c, x, t_in, y)
    } elif (c.q8) {
        conv1d_rows_dense_q8(c, x, t_in, y)
    } elif (c.stride != 1l) {
        conv1d_rows_dense_strided(c, x, t_in, y)
    } else {
        conv1d_rows_dense(c, x, t_in, y)
    }
}

//! y [t_out][c] = depthwise transposed conv of x [t_in][c] in the rows form (the residual
//! block's upsampling pool): every output row gathers the input rows its taps reach, channels
//! four a lane, so a row's sum never depends on how the rows split across workers.
def conv1d_rows_transposed_depthwise(c : TtsConv1d; x : array<float>; t_in : int64; @scratch @exact_size var y : array<float>) {
    if (c.groups != c.cin || c.cin != c.cout || !c.transposed) {
        panic("dasLLAMA tts: the rows depthwise transposed conv takes groups == cin == cout; got groups={c.groups} cin={c.cin} cout={c.cout}")
    }
    let t_out = conv1d_out_len(c, t_in)
    let ch = c.cin
    let k = c.k
    let stride = c.stride
    let dil = c.dilation
    let pad_l = c.pad_l
    let nbias = empty(c.b) ? 0l : ch
    unsafe(scratch_resize(y, t_out * ch))
    var yp = unsafe(addr(y[0]))
    let xp = unsafe(addr<float const?>(x[0]))
    let wp = unsafe(addr<float const?>(c.w[0]))
    let bp = nbias > 0l ? unsafe(addr<float const?>(c.b[0])) : null
    maybe_parallel_for(0, int(t_out), lanes_for_work(t_out * ch * k, 0)) $(rb, re) {
        unsafe {
            rows_bias_init(yp, int64(rb), int64(re), ch, nbias, bp)
            for (p in range64(int64(rb), int64(re))) {
                var yrow = yp + p * ch
                for (kk in range64(k)) {
                    let num = p + pad_l - kk * dil
                    continue if (num < 0l || num % stride != 0l)
                    let t = num / stride
                    continue if (t >= t_in)
                    let xrow = xp + t * ch
                    for (j in range64(ch)) {
                        yrow[j] += wp[j * k + kk] * xrow[j]
                    }
                }
            }
        }
    }
}

// ===== dense =====

// a layer's [nout][nin] weight as its Q8_0 form
def private linear_mint_q8(var l : TtsLinear; repack : bool) {
    q8_matrix_mint(l.w, l.nin, l.nout, l.wq, l.wqs, l.wqh, repack)
    l.q8 = true
}

//! Mint a vector layer's Q8_0 form - `linear_vec`'s GEMV arm - where both its widths quantize per 32; false = the layer keeps `w`.
def linear_vec_prepare_q8(var l : TtsLinear; repack : bool) : bool {
    return false if (l.nin % 32l != 0l || l.nout % 32l != 0l || empty(l.w))
    linear_mint_q8(l, repack)
    return true
}

//! tiled GEMM B `wt` [nin][nout], 16-column tile; `rows_only` drops `w`, `q8` the Q8_0 form, `vec_only` none, `halves` narrows `w` to `wh`;
//! a GPU staging keeps `w`, the slab's row order, unless `host_read` (a layer the host's `linear_rows` reads on every home)
def linear_prepare(var l : TtsLinear; rows_only : bool = false; q8 : bool = false; repack : bool = false;
                   vec_only : bool = false; halves : bool = false; host_read : bool = false) {
    if (vec_only) {
        if (halves && (!tts_stage_device_rows() || l.nin % 32l == 0l)) {   // off the 32 lattice a device writer would widen them back
            rows_narrow(l.w, l.wh)
        }
        return
    }
    if (q8 && rows_only && l.nin % 32l == 0l && l.nout % 32l == 0l) {
        linear_mint_q8(l, repack)
        return
    }
    return if (l.nout % 16l != 0l || (tts_stage_device_rows() && !host_read))
    l.wt |> reserve_resize(l.nin * l.nout)
    for (o in range64(l.nout)) {
        for (i in range64(l.nin)) {
            l.wt[i * l.nout + o] = l.w[o * l.nin + i]
        }
    }
    if (rows_only) {
        delete l.w
    }
}

// The q8 lane of linear_rows: rows quantized Q8_0 per 32 along nin, one backend q8.q8 batch
// GEMM (it splits its weight rows across lanes itself), then the bias.
def private linear_rows_q8(l : TtsLinear; x : array<float>; t : int64; var y : array<float>) {
    let nin = l.nin
    let nout = l.nout
    var xq & = g_q8_xq
    var xs & = g_q8_xs
    unsafe(scratch_resize(xq, t * nin))
    unsafe(scratch_resize(xs, t * nin / 32l))
    quantize_q8_0_into(x, t * nin, xq, xs, 0l, 0l)
    unsafe {
        invoke(g_mm_q8q8_batch, addr(y[0]), addr<int8 const?>(l.wq[0]), addr<float const?>(l.wqs[0]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), nin, nout, t)
    }
    linear_rows_add_bias(l, t, y)
}

def private linear_rows_add_bias(l : TtsLinear; t : int64; var y : array<float>) {
    return if (empty(l.b))
    add_bias_rows(y, l.b, 0l, l.nout, t)
}

// ===== the K-quant lane: a layer whose weights are the file's own K-quant planes =====

var @scratch @exact_size g_kq_xst : array<float>   //! the K-quant rows conv's stacked tap rows, one chunk
var @scratch g_kq_xq : array<int8>
var @scratch g_kq_xs : array<float>
var @scratch g_kq_xbs : array<int>

var private g_tts_dev_release : function<(weights : bool) : void>

//! the GPU TTS driver's release of the device state its owning home holds, set as a home registers
[arch(at = "../ARCHITECTURE_TTS_MEMORY.md#tts-device-release")]
def tts_dev_release_register(release : function<(weights : bool) : void>) {
    g_tts_dev_release = release
}

//! the owning home's device activations given back, with `weights` its slabs and voice slots too;
//! none in a build with no home
[arch(at = "../ARCHITECTURE_TTS_MEMORY.md#tts-device-release")]
def tts_dev_release(weights : bool) {
    if (g_tts_dev_release != null) {
        invoke(g_tts_dev_release, weights)
    }
}

def tts_blocks_release_scratch() {
    //! Free the block home's scratch globals - the tap lift, the requant images, the attention head
    //! rows and the rest; every kernel grows its own back on the next call. For a platform where
    //! idle memory matters more than the allocation a run then pays (`tts_release_scratch`).
    delete g_conv_col
    delete g_quant_row
    delete g_conv_xr
    delete g_conv_yr
    delete g_conv_ytm
    delete g_convt_xtm
    delete g_convt_v
    delete g_rows_v
    delete g_q8_xq
    delete g_q8_xs
    delete g_q8_xst
    delete g_q8_xss
    delete g_rows_xst
    delete g_adain_h
    delete g_adain_mean
    delete g_adain_ssq
    delete g_adain_scale
    delete g_adain_shift
    delete g_colsum_part
    delete g_lstm_h
    delete g_lstm_c
    delete g_lstm_xin
    delete g_lstm_gates
    delete g_lstm_gates2
    delete g_lstm_xq
    delete g_lstm_xqs
    delete g_lstm_hq
    delete g_lstm_hqs
    delete g_snake_inv
    delete g_rope_cos
    delete g_rope_sin
    delete g_sine_rad
    delete g_sine_low
    delete g_sine_phase
    delete g_kq_xst
    delete g_kq_xq
    delete g_kq_xs
    delete g_kq_xbs
    delete g_att_heads
    delete g_catt_heads
}

//! Give a layer the K-quant planes of its [nout][nin] weight (`fmt` the kernel-layer id, 4 =
//! Q4_K; the planes as the GGUF transcoder wrote them) and repack them for the active backend
//! where it carries kq kernels; nin is a whole number of 256-superblocks by the format's rule.
[mint_only(root = true, description = "this mints a TTS linear layer's K-quant planes")]
def linear_take_kq(var l : TtsLinear; fmt : int; var kq, ks : array<uint8>; repack : bool) {
    if (l.nin % 256l != 0l) {
        panic("dasLLAMA tts: a K-quant layer [{l.nout}][{l.nin}] needs nin on 256")
    }
    l.kq <- kq
    l.ks <- ks
    kq_planes_seat(l, fmt, l.nin, l.nout, repack)
    release_plane(l.w)
}

//! Give layer `l` (its `nin` and `nout` set) tensor `name`'s own planes in the superblock format `fmt` the
//! caller admits for it, read off the GGUF and handed to `linear_take_kq`.
def linear_read_kq(var l : TtsLinear; m : GGUFMeta; bytes : array<uint8> | #; name : string; fmt : KqFmt) {
    let n = l.nout * l.nin
    var inscope @exact_size kq : array<uint8>
    var inscope @exact_size ks : array<uint8>
    kq_planes_size(fmt, n, kq, ks)
    gguf_transcode_kq(m, bytes, name, fmt, kq, ks, 0l, n)
    linear_take_kq(l, kq_schema_id(fmt), kq, ks, true)
}

// one row [nin] through the K-quant GEMV: the row requantized to the Q8_K form where it sits,
// then the backend's core over repacked planes or the portable one over disk order
def private kq_gemv_row(l : TtsLinear; x : array<float>; xoff : int64; var y : array<float>; yoff : int64) {
    let nin = l.nin
    var xq & = g_kq_xq
    var xs & = g_kq_xs
    var xbs & = g_kq_xbs
    unsafe(scratch_resize(xq, nin))
    unsafe(scratch_resize(xs, nin / 256l))
    unsafe(scratch_resize(xbs, nin / 16l))
    unsafe {
        quantize_q8_k_into_ptr(addr<float const?>(x[xoff]), nin, addr(xq[0]), addr(xs[0]), addr(xbs[0]), 0l, 0l, 0l)
    }
    if (l.kq_repacked) {
        matmul_kq_active(l.kq_fmt, y, l.kq, l.ks, 0l, xq, xs, xbs, nin, l.nout, yoff)
    } else {
        matmul_kq(l.kq_fmt, y, l.kq, l.ks, 0l, xq, xs, xbs, nin, l.nout, yoff)
    }
}

// The K-quant lane of linear_rows: the rows requantized to the Q8_K form at once and one batched
// kq GEMM over the repacked or the disk-order planes; then the bias.
[arch(at = "../ARCHITECTURE_POCKET.md#pocket-q8-file")]
def private linear_rows_kq(l : TtsLinear; x : array<float>; t : int64; var y : array<float>) {
    let nin = l.nin
    var xq & = g_kq_xq
    var xs & = g_kq_xs
    var xbs & = g_kq_xbs
    unsafe(scratch_resize(xq, t * nin))
    unsafe(scratch_resize(xs, t * nin / KQ_SB_ELEMS))
    unsafe(scratch_resize(xbs, t * nin / Q8K_SUM_ELEMS))
    requant_rows_q8k_bs(x, nin, t, xq, xs, xbs, t * nin >= g_requant_par_threshold)
    unsafe {
        matmul_kq_rows_at(l.kq_fmt, l.kq_repacked, addr(y[0]), addr<uint8 const?>(l.kq[0]), addr<uint8 const?>(l.ks[0]),
                          addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), addr<int const?>(xbs[0]), nin, l.nout, t)
    }
    linear_rows_add_bias(l, t, y)
}

//! y [1][nout] = x [1][nin] . w^T + b for one row - a decode step: the q8 lane's GEMV entry
//! (`matmul_q8q8`) or the K-quant lane's, never a one-row batch; else `linear_rows` at t = 1.
//! The continuous-audio family's frame loop calls this; the phoneme families' rows GEMMs never take it.
def linear_rows_decode(l : TtsLinear; x : array<float>; @scratch @exact_size var y : array<float>) {
    if (l.kq_fmt != 0) {
        unsafe(scratch_resize(y, l.nout))
        kq_gemv_row(l, x, 0l, y, 0l)
        linear_rows_add_bias(l, 1l, y)
        return
    }
    if (!l.q8) {
        linear_rows(l, x, 1l, y)
        return
    }
    let nin = l.nin
    var xq & = g_q8_xq
    var xs & = g_q8_xs
    unsafe(scratch_resize(xq, nin))
    unsafe(scratch_resize(xs, nin / 32l))
    quantize_q8_0_into(x, nin, xq, xs, 0l, 0l)
    unsafe(scratch_resize(y, l.nout))
    matmul_q8q8(y, l.wq, l.wqs, xq, xs, nin, l.nout)
    linear_rows_add_bias(l, 1l, y)
}

//! y [t][nout] = x [t][nin] . w^T + b: the tiled GEMM over row blocks when `wt` was minted,
//! the batched dot form otherwise; a layer minted q8 runs the q8 lane, a layer holding the
//! file's K-quant planes the kq lane.
def linear_rows(l : TtsLinear; x : array<float>; t : int64; @scratch @exact_size var y : array<float>) {
    unsafe(scratch_resize(y, t * l.nout))
    if (l.kq_fmt != 0) {
        linear_rows_kq(l, x, t, y)
        return
    }
    if (l.q8) {
        linear_rows_q8(l, x, t, y)
        return
    }
    if (empty(l.wt)) {
        matmul_batch(y, l.w, x, l.nin, l.nout, t)
        linear_rows_add_bias(l, t, y)
        return
    }
    let nin = l.nin
    let nout = l.nout
    let nbias = empty(l.b) ? 0l : nout
    var yp = unsafe(addr(y[0]))
    let xp = unsafe(addr<float const?>(x[0]))
    let wp = unsafe(addr<float const?>(l.wt[0]))
    let bp = nbias > 0l ? unsafe(addr<float const?>(l.b[0])) : null
    let chunks = matmul_chunks(int(t), ROWS_OVERSPLIT, t * nin * nout)
    maybe_parallel_for(0, int(t), chunks) $(rb, re) {
        unsafe {
            let rb4 = tile_edge(int64(rb), t)
            let re4 = tile_edge(int64(re), t)
            rows_bias_init(yp, rb4, re4, nout, nbias, bp)
            if (re4 > rb4) {
                gemm_f32_jo(yp + rb4 * nout, xp + rb4 * nin, wp, re4 - rb4, nin, nout)
            }
        }
    }
}

//! `matmul` over the layer's half rows: a row's dot converts as it reads, with no float copy of the plane
def private linear_vec_halves(l : TtsLinear; x : array<float>; var y : array<float>) {
    let nin = l.nin
    unsafe {
        var yp = addr(y[0])
        let xp = addr<float const?>(x[0])
        let wp = addr<uint16 const?>(l.wh[0])
        maybe_parallel_for(0, int(l.nout), matmul_chunks_gemv(int(l.nout), 1, nin * l.nout)) $(rb, re) {
            unsafe {
                for (o in range64(int64(rb), int64(re))) {
                    yp[o] = dot_f16(xp, wp + o * nin, nin)
                }
            }
        }
    }
}

//! y [nout] = w . x + b
def linear_vec(l : TtsLinear; x : array<float>; @scratch @exact_size var y : array<float>) {
    if (l.q8 || l.kq_fmt != 0) {   // a vector layer the file stores quantized takes the decode entry's GEMV
        linear_rows_decode(l, x, y)
        return
    }
    unsafe(scratch_resize(y, l.nout))
    if (linear_host_halves(l)) {
        linear_vec_halves(l, x, y)
    } else {
        matmul(y, l.w, x, l.nin, l.nout)
    }
    return if (empty(l.b))
    for (o in range64(l.nout)) {
        y[o] += l.b[o]
    }
}

// ===== attention =====

var @scratch g_att_heads : array<float>

//! Multi-head self-attention on token-major q, k, v [t][hidden] (each row the heads' slices in
//! order) into ctx [t][hidden]: one head per lane, Q.K^T and P.V on the tiles over a 16-padded
//! key axis (pad keys score -1e30 and carry zero values), the scaled softmax per row between.
def attention_rows(q, k, v : array<float>; t, hidden, heads : int64; @scratch @exact_size var ctx : array<float>) {
    let dh = hidden / heads
    let tp = round_up(t, 16l)
    let per_head = t * dh + dh * tp + tp * dh + t * tp + t * dh   // qh, kT, vh, s, oh
    unsafe(scratch_resize(ctx, t * hidden))
    var head_scratch & = g_att_heads
    unsafe(scratch_resize(head_scratch, heads * per_head))
    let scale = 1.0 / sqrt(float(dh))
    let qp = unsafe(addr<float const?>(q[0]))
    let kp = unsafe(addr<float const?>(k[0]))
    let vp = unsafe(addr<float const?>(v[0]))
    var cp = unsafe(addr(ctx[0]))
    var sp = unsafe(addr(head_scratch[0]))
    maybe_parallel_for(0, int(heads), int(heads)) $(hb, he) {
        unsafe {
            for (hd in range64(int64(hb), int64(he))) {
                let off = hd * dh
                var qh = sp + hd * per_head
                var kT = qh + t * dh
                var vh = kT + dh * tp
                var s = vh + tp * dh
                var oh = s + t * tp
                for (i in range64(t)) {
                    for (e in range64(dh)) {
                        qh[i * dh + e] = qp[i * hidden + off + e]
                        vh[i * dh + e] = vp[i * hidden + off + e]
                        kT[e * tp + i] = kp[i * hidden + off + e]
                    }
                }
                for (i in range64(t * dh, tp * dh)) {
                    vh[i] = 0.0
                }
                for (e in range64(dh)) {
                    for (i in range64(t, tp)) {
                        kT[e * tp + i] = 0.0
                    }
                }
                for (i in range64(t * tp)) {
                    s[i] = 0.0
                }
                gemm_f32_jo(s, qh, kT, t, dh, tp)
                for (i in range64(t)) {
                    var row = s + i * tp
                    for (j in range64(t)) {
                        row[j] *= scale
                    }
                    for (j in range64(t, tp)) {
                        row[j] = -1e30
                    }
                    softmax(row, tp)
                }
                for (i in range64(t * dh)) {
                    oh[i] = 0.0
                }
                gemm_f32_jo(oh, s, vh, t, tp, dh)
                for (i in range64(t)) {
                    for (e in range64(dh)) {
                        cp[i * hidden + off + e] = oh[i * dh + e]
                    }
                }
            }
        }
    }
}

// ===== causal attention with a key-value cache =====

//! One layer's key-value memory for a causal cached attention: keys transposed per head
//! [heads][dh][cap] (the Q.K^T GEMM's B operand), values [heads][cap][dh]; `n` of `cap` filled.
struct TtsKvCache {
    @scratch @exact_size k : array<float>
    @scratch @exact_size v : array<float>
    heads : int64
    dh : int64
    cap : int64
    n : int64
}

//! Size a cache for `heads` heads of `dh` and `cap` positions, empty.
def kv_cache_init(var kc : TtsKvCache; heads, dh, cap : int64) {
    kc.heads = heads
    kc.dh = dh
    kc.cap = cap
    kc.n = 0l
    unsafe {
        scratch_resize(kc.k, heads * dh * cap)
        scratch_resize(kc.v, heads * cap * dh)
    }
}

//! Append the `t` token-major rows of k and v [t][hidden] at positions kc.n .. kc.n + t - 1.
def kv_cache_append(var kc : TtsKvCache; k, v : array<float>; t, hidden : int64) {
    unsafe {
        kv_cache_append_rows(kc, addr<float const?>(k[0]), addr<float const?>(v[0]), t, hidden)
    }
}

//! `kv_cache_append` over the rows at `ks` and `vs` - a device readback's staging
def kv_cache_append_rows(var kc : TtsKvCache; ks, vs : float const?; t, hidden : int64) {
    let hh = kc.heads
    let dh = kc.dh
    let cap = kc.cap
    if (kc.n + t > cap) {
        panic("dasLLAMA tts: kv cache of {cap} positions cannot take {kc.n} + {t}")
    }
    let p0 = kc.n
    unsafe {
        var kp = addr(kc.k[0])
        var vp = addr(kc.v[0])
        for (r in range64(t)) {
            for (h in range64(hh)) {
                for (j in range64(dh)) {
                    kp[kv_key_at(dh, cap, h, j, p0 + r)] = ks[r * hidden + h * dh + j]
                    vp[kv_value_at(dh, cap, h, j, p0 + r)] = vs[r * hidden + h * dh + j]
                }
            }
        }
    }
    kc.n += t
}

//! Where a cache of head size `dh` and `cap` positions holds head `h`'s key element `e` at `pos`: keys transposed per head, [heads][dh][cap].
def kv_key_at(dh, cap, h, e, pos : int64) : int64 => (h * dh + e) * cap + pos

//! Where the same cache holds head `h`'s value element `e` at `pos`: values per head, [heads][cap][dh].
def kv_value_at(dh, cap, h, e, pos : int64) : int64 => (h * cap + pos) * dh + e

//! positions [r0, r1) as token-major key and value rows [pos][heads * dh] at kp / vp from row `at` - `kv_cache_append`'s inverse
def kv_cache_read_rows(kc : TtsKvCache; r0, r1, at : int64; var kp, vp : float?) {
    let dh = kc.dh
    let cap = kc.cap
    let d = kc.heads * dh
    unsafe {
        for (pos in range64(r0, r1)) {
            for (h in range64(kc.heads)) {
                for (e in range64(dh)) {
                    kp[(at + pos - r0) * d + h * dh + e] = kc.k[kv_key_at(dh, cap, h, e, pos)]
                    vp[(at + pos - r0) * d + h * dh + e] = kc.v[kv_value_at(dh, cap, h, e, pos)]
                }
            }
        }
    }
}

//! Grow a cache to `cap2` positions, the `n` filled ones kept; a cache already that wide is left.
def kv_cache_grow(var kc : TtsKvCache; cap2 : int64) {
    return if (cap2 <= kc.cap)
    let dh = kc.dh
    let cap = kc.cap
    var inscope @exact_size k2 : array<float>
    var inscope @exact_size v2 : array<float>
    k2 |> reserve_resize(kc.heads * dh * cap2)
    v2 |> reserve_resize(kc.heads * cap2 * dh)
    for (h in range64(kc.heads)) {
        for (pos in range64(kc.n)) {
            for (e in range64(dh)) {
                k2[kv_key_at(dh, cap2, h, e, pos)] = kc.k[kv_key_at(dh, cap, h, e, pos)]
                v2[kv_value_at(dh, cap2, h, e, pos)] = kc.v[kv_value_at(dh, cap, h, e, pos)]
            }
        }
    }
    kc.k <- k2
    kc.v <- v2
    kc.cap = cap2
}

var @scratch g_catt_heads : array<float>

let private CATT_QUERY_BLOCK = 256l   // queries scored together: the scratch is this many rows by the widest window they see

//! the key-value head query head `hd` of `hq` reads over a cache of `kv_heads`: the cache's heads
//! each serve `hq / kv_heads` query heads in order (grouped-query attention); one head each when the counts match
def kv_head_of(hd, hq, kv_heads : int64) : int64 => hd / (hq / kv_heads)

//! the query heads of a q row `hidden` wide over a cache of `kc.dh`-wide heads; a width the heads
//! do not tile, or a count the cache's heads do not divide, is refused
def query_heads_of(hidden : int64; kc : TtsKvCache) : int64 {
    let hq = hidden / kc.dh
    if (hq * kc.dh != hidden || hq < kc.heads || hq % kc.heads != 0l) {
        panic("dasLLAMA tts: {hidden}-wide queries over a cache of {kc.heads} heads of {kc.dh}: the query heads must be a multiple of the cache's")
    }
    return hq
}

//! Causal multi-head attention of the `t` newest queries q [t][hidden] (positions kc.n - t .. kc.n - 1, keys and values
//! already appended) over the cache into ctx [t][hidden]: a query sees the keys up to its own position, or the last `context`
//! of them - in query blocks, each scored over the keys its rows can see; `hidden / kc.dh` query heads share the cache's heads in groups (`kv_head_of`).
def attention_causal_rows(q : array<float>; t, hidden : int64; context : int64; kc : TtsKvCache; @scratch @exact_size var ctx : array<float>) {
    let hq = query_heads_of(hidden, kc)
    let hh = kc.heads
    let dh = kc.dh
    let cap = kc.cap
    let n = kc.n
    if (t > n) {
        panic("dasLLAMA tts: {t} queries against a cache of {n} positions")
    }
    let p0 = n - t
    let bq = min(t, CATT_QUERY_BLOCK)
    let wmax = context > 0l ? min(n, bq + context - 1l) : n   // the widest key range one block sees
    let per_head = bq * dh + bq * wmax + bq * dh + dh * wmax   // qh, s, oh, the key slice
    unsafe(scratch_resize(ctx, t * hidden))
    var head_scratch & = g_catt_heads
    unsafe(scratch_resize(head_scratch, hq * per_head))
    let scale = 1.0 / sqrt(float(dh))
    let qp = unsafe(addr<float const?>(q[0]))
    let kp = unsafe(addr<float const?>(kc.k[0]))
    let vp = unsafe(addr<float const?>(kc.v[0]))
    var cp = unsafe(addr(ctx[0]))
    var sp = unsafe(addr(head_scratch[0]))
    maybe_parallel_for(0, int(hq), int(hq)) $(hb, he) {
        unsafe {
            for (hd in range64(int64(hb), int64(he))) {
                let off = hd * dh
                let hk = kv_head_of(hd, hq, hh)
                var qh = sp + hd * per_head
                var s = qh + bq * dh
                var oh = s + bq * wmax
                var ks = oh + bq * dh
                var i0 = 0l
                while (i0 < t) {
                    let i1 = min(t, i0 + bq)
                    let rows = i1 - i0
                    let lo = context > 0l ? max(0l, p0 + i0 - context + 1l) : 0l
                    let hi = p0 + i1
                    let w = hi - lo
                    for (i in range64(rows)) {
                        for (e in range64(dh)) {
                            qh[i * dh + e] = qp[(i0 + i) * hidden + off + e]
                        }
                    }
                    for (e in range64(dh)) {
                        let krow = kp + kv_key_at(dh, cap, hk, e, lo)
                        for (j in range64(w)) {
                            ks[e * w + j] = krow[j]
                        }
                    }
                    for (i in range64(rows * w)) {
                        s[i] = 0.0
                    }
                    gemm_f32_jo(s, qh, ks, rows, dh, w)
                    for (i in range64(rows)) {
                        var row = s + i * w
                        let last = p0 + i0 + i
                        let first = context > 0l ? max(0l, last - context + 1l) : 0l
                        for (j in range64(w)) {
                            let key = lo + j
                            row[j] = key >= first && key <= last ? row[j] * scale : -1e30
                        }
                        softmax(row, w)
                    }
                    for (i in range64(rows * dh)) {
                        oh[i] = 0.0
                    }
                    gemm_f32_jo(oh, s, vp + kv_value_at(dh, cap, hk, 0l, lo), rows, w, dh)
                    for (i in range64(rows)) {
                        for (e in range64(dh)) {
                            cp[(i0 + i) * hidden + off + e] = oh[i * dh + e]
                        }
                    }
                    i0 = i1
                }
            }
        }
    }
}

//! The scalar reference of `attention_causal_rows` over the same cache: every dot product in
//! double, no tiles, no lanes - what the rows form is held to.
def attention_causal_ref(q : array<float>; t, hidden : int64; context : int64; kc : TtsKvCache; @scratch @exact_size var ctx : array<float>) {
    let hq = query_heads_of(hidden, kc)
    let dh = kc.dh
    let cap = kc.cap
    let p0 = kc.n - t
    ctx |> reserve_resize(t * hidden)
    var inscope s : array<double>
    s |> resize(kc.n)
    let scale = 1.0lf / sqrt(double(dh))
    for (hd in range64(hq)) {
        let hk = kv_head_of(hd, hq, kc.heads)
        for (i in range64(t)) {
            let last = p0 + i
            let first = context > 0l ? max(0l, last - context + 1l) : 0l
            var mx = -1e300lf
            for (j in range64(first, last + 1l)) {
                var acc = 0.0lf
                for (e in range64(dh)) {
                    acc += double(q[i * hidden + hd * dh + e]) * double(kc.k[kv_key_at(dh, cap, hk, e, j)])
                }
                s[j] = acc * scale
                mx = max(mx, s[j])
            }
            var sum = 0.0lf
            for (j in range64(first, last + 1l)) {
                s[j] = exp(s[j] - mx)
                sum += s[j]
            }
            for (e in range64(dh)) {
                var acc = 0.0lf
                for (j in range64(first, last + 1l)) {
                    acc += s[j] * double(kc.v[kv_value_at(dh, cap, hk, e, j)])
                }
                ctx[i * hidden + hd * dh + e] = float(acc / sum)
            }
        }
    }
}

//! Rotary position embedding on token-major rows [t][hidden] of `heads` heads: row r takes
//! position `pos0 + r`, every adjacent pair (2j, 2j+1) of a head rotated by pos / period^(2j/dh)
//! - the `rope` convention of dasllama_math, at the family's period.
def rope_rows(var x : array<float>; t, hidden, dh : int64; pos0 : int64; period : float) {
    rope_rows(x, t, hidden, dh, pos0, period, g_rope_cos, g_rope_sin)
}

//! `rope_rows` over the caller's scratch tables, [t][dh / 2] each
[arch(at = "../ARCHITECTURE_ENGINE_FORMATS.md#rope-one-fill")]
def rope_rows(var x : array<float>; t, hidden, dh : int64; pos0 : int64; period : float;
              @scratch var cos_tab : array<float>; @scratch var sin_tab : array<float>) {
    return if (t == 0l)
    let no_freqs : array<float>
    build_rope_tabs(cos_tab, sin_tab, period, 1.0, 1.0, no_freqs, false, pos0, t, dh)
    let half = dh / 2l
    unsafe {
        var xp = addr(x[0])
        let cosp = addr<float const?>(cos_tab[0])
        let sinp = addr<float const?>(sin_tab[0])
        for (r in range64(t)) {
            rope_scaled_tab(xp + r * hidden, dh, hidden, cosp + r * half, sinp + r * half)
        }
    }
}

// ===== normalization =====

//! LayerNorm over the last dim of token-major rows, in place.
def layernorm_rows(var x : array<float>; t, c : int64; n : TtsNorm; eps : float) {
    unsafe {
        layernorm_batch_at(x, x, addr<float const?>(n.w[0]), addr<float const?>(n.b[0]), c, t, eps)
    }
}

//! `layernorm_rows` of src [t][c] written into dst, sized here.
def layernorm_rows_into(src : array<float>; @scratch @exact_size var dst : array<float>; t, c : int64; n : TtsNorm; eps : float) {
    unsafe(scratch_resize(dst, t * c))
    unsafe {
        layernorm_batch_at(dst, src, addr<float const?>(n.w[0]), addr<float const?>(n.b[0]), c, t, eps)
    }
}

// ===== the BERT encoder's embeddings and layer =====

//! The BERT embeddings of `ids` over token-major rows, e [t][emb_dim]: each id's word row plus its
//! position's row plus token type 0's row, then the LayerNorm.
def bert_embed_rows(ids : array<int>; word, pos, typ : array<float>; ln : TtsNorm; eps : float; emb_dim : int64;
                    @scratch @exact_size var e : array<float>) {
    let t = long_length(ids)
    unsafe(scratch_resize(e, t * emb_dim))
    for (i in range64(t)) {
        let id = int64(ids[i])
        for (d in range64(emb_dim)) {
            e[i * emb_dim + d] = word[id * emb_dim + d] + pos[i * emb_dim + d] + typ[d]
        }
    }
    layernorm_rows(e, t, emb_dim, ln, eps)
}

//! The GELU a BERT layer's feed-forward applies: the tanh approximation (ALBERT's gelu_new) or the erf form (BERT's gelu).
enum TtsGelu {
    tanh
    erf
}

//! `gelu_form` over x [t][c] in place, row blocks across the lanes; elementwise, so any split lands the same bits
def gelu_rows(var x : array<float>; t, c : int64; gelu_form : TtsGelu) {
    return if (t * c <= 0l)
    if (gelu_form == TtsGelu.erf) {
        gelu_erf_batch(x, c, t)
        return
    }
    var xp = unsafe(addr(x[0]))
    maybe_parallel_for(0, int(t), lanes_for_work(t * c, 0)) $(rb, re) {
        gelu(unsafe(xp + int64(rb) * c), int64(re - rb) * c)
    }
}

//! One BERT layer's activations, reused layer to layer and call to call.
struct TtsBertScratch {
    @scratch @exact_size q : array<float>
    @scratch @exact_size k : array<float>
    @scratch @exact_size v : array<float>
    @scratch @exact_size ctx : array<float>
    @scratch @exact_size attn : array<float>
    @scratch @exact_size f : array<float>
    @scratch @exact_size f2 : array<float>
}

//! One post-LN BERT layer over token-major h [t][hidden], in place: self-attention, the residual and its LayerNorm, the feed-forward under `gelu_form`, the residual and the output LayerNorm.
//! `lw` carries the layer's weights as `q`, `k`, `v`, `dense`, `attn_ln`, `ffn`, `ffn_out`, `full_ln`.
//! `stage` runs after each stage with its name - `qkv`, `attention`, `attn_out`, `attn_norm`, `ffn_up`, `gelu`, `ffn_down`, `out_norm` - a profiler's clock.
def bert_layer_rows(lw : auto(LW); heads : int64; eps : float; gelu_form : TtsGelu; var h : array<float>; t : int64; var sc : TtsBertScratch;
                    stage : block<(name : string) : void>) {
    let hidden = lw.dense.nout
    let n = t * hidden
    var attn & = unsafe(sc.attn)
    var f & = unsafe(sc.f)
    var f2 & = unsafe(sc.f2)
    linear_rows(lw.q, h, t, sc.q)
    linear_rows(lw.k, h, t, sc.k)
    linear_rows(lw.v, h, t, sc.v)
    invoke(stage, "qkv")
    attention_rows(sc.q, sc.k, sc.v, t, hidden, heads, sc.ctx)
    invoke(stage, "attention")
    linear_rows(lw.dense, sc.ctx, t, attn)
    invoke(stage, "attn_out")
    for (i in range64(n)) {
        attn[i] += h[i]
    }
    layernorm_rows(attn, t, hidden, lw.attn_ln, eps)
    invoke(stage, "attn_norm")
    linear_rows(lw.ffn, attn, t, f)
    invoke(stage, "ffn_up")
    gelu_rows(f, t, lw.ffn.nout, gelu_form)
    invoke(stage, "gelu")
    linear_rows(lw.ffn_out, f, t, f2)
    invoke(stage, "ffn_down")
    for (i in range64(n)) {
        h[i] = f2[i] + attn[i]
    }
    layernorm_rows(h, t, hidden, lw.full_ln, eps)
    invoke(stage, "out_norm")
}

//! `bert_layer_rows` with no stage clock.
def bert_layer_rows(lw : auto(LW); heads : int64; eps : float; gelu_form : TtsGelu; var h : array<float>; t : int64; var sc : TtsBertScratch) {
    bert_layer_rows(lw, heads, eps, gelu_form, h, t, sc) $(_stage) {}
}

//! LayerNorm over channels at every position of a [C][T] buffer, in place; identity affine
//! when `n` is empty.
def layernorm_channels(var x : array<float>; c, t : int64; n : TtsNorm; eps : float) {
    for (ti in range64(t)) {
        var mean = 0.0lf
        for (ci in range64(c)) {
            mean += double(x[ci * t + ti])
        }
        mean /= double(c)
        var variance = 0.0lf
        for (ci in range64(c)) {
            let dv = double(x[ci * t + ti]) - mean
            variance += dv * dv
        }
        variance /= double(c)
        let scale = 1.0 / sqrt(float(variance) + eps)
        let fmean = float(mean)
        for (ci in range64(c)) {
            let v = (x[ci * t + ti] - fmean) * scale
            x[ci * t + ti] = empty(n.w) ? v : v * n.w[ci] + n.b[ci]
        }
    }
}

//! InstanceNorm: per channel over time, in place; identity affine when `n` is empty.
def instance_norm_channels(var x : array<float>; c, t : int64; n : TtsNorm; eps : float) {
    for (ci in range64(c)) {
        let row = ci * t
        var mean = 0.0lf
        for (ti in range64(t)) {
            mean += double(x[row + ti])
        }
        mean /= double(t)
        var variance = 0.0lf
        for (ti in range64(t)) {
            let dv = double(x[row + ti]) - mean
            variance += dv * dv
        }
        variance /= double(t)
        let scale = 1.0 / sqrt(float(variance) + eps)
        let fmean = float(mean)
        let g = empty(n.w) ? 1.0 : n.w[ci]
        let bb = empty(n.b) ? 0.0 : n.b[ci]
        for (ti in range64(t)) {
            x[row + ti] = (x[row + ti] - fmean) * scale * g + bb
        }
    }
}

//! AdaIN1d in place on x [C][T]: (1 + gamma[c]) * instance_norm(x) + beta[c], gamma and beta
//! the halves of fc(style).
def adain(a : TtsAdaIn; var x : array<float>; c, t : int64; style : array<float>; eps : float) {
    var h & = g_adain_h
    linear_vec(a.fc, style, h)
    instance_norm_channels(x, c, t, a.norm, eps)
    for (ci in range64(c)) {
        let g = 1.0 + h[ci]
        let bb = h[c + ci]
        let row = ci * t
        for (ti in range64(t)) {
            x[row + ti] = x[row + ti] * g + bb
        }
    }
}

// Per-channel mean and sum of squared deviations over the rows of x [t][c] in ONE pass: each
// fixed-size row block sums (x - its own first row) and that square (the shift keeps the
// one-pass variance from cancelling), and the blocks merge in double, lane-split invariant.
let private STAT_BLOCK = 256l

[arch(at = "../ARCHITECTURE_TTS.md#tts-two-layouts")]
def private column_stats(x : array<float>; t, c : int64; @scratch var mean : array<float>;
                         @scratch var ssq : array<float>) {
    let sb = STAT_BLOCK
    let nblk = (t + sb - 1l) / sb
    var part & = g_colsum_part
    unsafe(scratch_resize(part, 2l * nblk * c))
    for (i in range64(2l * nblk * c)) {
        part[i] = 0.0
    }
    let xp = unsafe(addr<float const?>(x[0]))
    var pp = unsafe(addr(part[0]))
    let chunks = min(lanes_for_work(t * c, 0), int(nblk))
    maybe_parallel_for(0, int(nblk), chunks) $(bb, be) {
        unsafe {
            let c4 = c / 4l
            for (blk in range64(int64(bb), int64(be))) {
                let r0 = blk * sb
                let r1 = min(t, r0 + sb)
                let base = xp + r0 * c
                var s1 = pp + blk * 2l * c
                var s2 = s1 + c
                if (c4 * 4l != c) {   // a width off the lane: the same block sums, one channel at a time
                    for (r in range64(r0 + 1l, r1)) {
                        let row = xp + r * c
                        for (j in range64(c)) {
                            let dv = row[j] - base[j]
                            s1[j] += dv
                            s2[j] += dv * dv
                        }
                    }
                } else {
                    let b4 = reinterpret<float4 const?>(base)
                    var a1 = reinterpret<float4?>(s1)
                    var a2 = reinterpret<float4?>(s2)
                    for (r in range64(r0 + 1l, r1)) {
                        let row4 = reinterpret<float4 const?>(xp + r * c)
                        for (j in range64(c4)) {
                            let dv = row4[j] - b4[j]
                            a1[j] += dv
                            a2[j] += dv * dv
                        }
                    }
                }
            }
        }
    }
    unsafe(scratch_resize(mean, c))
    unsafe(scratch_resize(ssq, c))
    for (ci in range64(c)) {
        var n = 0.0lf
        var m = 0.0lf
        var m2 = 0.0lf
        for (blk in range64(nblk)) {
            let r0 = blk * sb
            let nb = double(min(t, r0 + sb) - r0)
            let sb1 = double(part[blk * 2l * c + ci])
            let sb2 = double(part[blk * 2l * c + c + ci])
            let mb = double(x[r0 * c + ci]) + sb1 / nb
            let delta = mb - m
            let nn = n + nb
            m += delta * nb / nn
            m2 += sb2 - sb1 * sb1 / nb + delta * delta * n * nb / nn
            n = nn
        }
        mean[ci] = float(m)
        ssq[ci] = float(m2)
    }
}

// The per-channel affine AdaIN folds to: the instance-norm statistics of `x` over the rows,
// the norm's own scale and shift, then (1 + gamma) and beta.
def private adain_affine(a : TtsAdaIn; x : array<float>; t, c : int64; style : array<float>; eps : float;
                         @scratch var scale : array<float>; @scratch var shift : array<float>) {
    var h & = g_adain_h
    var mean & = g_adain_mean
    var ssq & = g_adain_ssq
    linear_vec(a.fc, style, h)
    column_stats(x, t, c, mean, ssq)
    let inv_t = 1.0 / float(t)
    unsafe(scratch_resize(scale, c))
    unsafe(scratch_resize(shift, c))
    for (ci in range64(c)) {
        let rs = 1.0 / sqrt(ssq[ci] * inv_t + eps)
        let g = empty(a.norm.w) ? 1.0 : a.norm.w[ci]
        let bb = empty(a.norm.b) ? 0.0 : a.norm.b[ci]
        let gamma1 = 1.0 + h[ci]
        scale[ci] = rs * g * gamma1
        shift[ci] = (bb - mean[ci] * rs * g) * gamma1 + h[c + ci]
    }
}

//! AdaIN1d in place on token-major x [T][C].
def adain_rows(a : TtsAdaIn; var x : array<float>; t, c : int64; style : array<float>; eps : float) {
    adain_affine(a, x, t, c, style, eps, g_adain_scale, g_adain_shift)
    adain_rows_at(unsafe(addr<float const?>(x[0])), unsafe(addr(x[0])), t, c)
}

//! AdaIN1d of token-major src [T][C] written into dst - the copy a residual branch would make
//! of its input, folded into the normalize pass.
def adain_rows_into(a : TtsAdaIn; src : array<float>; @scratch @exact_size var dst : array<float>; t, c : int64; style : array<float>; eps : float) {
    adain_affine(a, src, t, c, style, eps, g_adain_scale, g_adain_shift)
    unsafe(scratch_resize(dst, t * c))
    adain_rows_at(unsafe(addr<float const?>(src[0])), unsafe(addr(dst[0])), t, c)
}

//! the affine `adain_affine` left in g_adain_scale / g_adain_shift, over t rows from xp into dp - dp may be xp
def private adain_rows_at(xp : float const?; var dp : float?; t, c : int64) {
    let sp = unsafe(addr<float const?>(g_adain_scale[0]))
    let bp = unsafe(addr<float const?>(g_adain_shift[0]))
    let s4 = unsafe(addr<float4 const?>(g_adain_scale[0]))
    let b4 = unsafe(addr<float4 const?>(g_adain_shift[0]))
    let chunks = lanes_for_work(t * c, 0)
    maybe_parallel_for(0, int(t), chunks) $(rb, re) {
        unsafe {
            let c4 = c / 4l
            for (r in range64(int64(rb), int64(re))) {
                if (c4 * 4l != c) {   // a width off the lane
                    let row = xp + r * c
                    var out = dp + r * c
                    for (j in range64(c)) {
                        out[j] = mad(row[j], sp[j], bp[j])
                    }
                    continue
                }
                let row4 = reinterpret<float4 const?>(xp + r * c)
                var out4 = reinterpret<float4?>(dp + r * c)
                for (j in range64(c4)) {
                    out4[j] = mad(row4[j], s4[j], b4[j])
                }
            }
        }
    }
}

// ===== elementwise row passes (float4 lanes, row blocks across lanes) =====

//! y = a + b over n floats (n % 4 == 0); `y` sized here.
def sum_rows_into(@scratch @exact_size var y : array<float>; a, b : array<float>; n : int64) {
    rows_width_check(n, "sum_rows_into")
    unsafe(scratch_resize(y, n))
    var yp = unsafe(addr(y[0]))
    let ap = unsafe(addr<float const?>(a[0]))
    let bp = unsafe(addr<float const?>(b[0]))
    let n4 = int(n / 4l)
    maybe_parallel_for(0, n4, lanes_for_work(n, 0)) $(rb, re) {
        unsafe {
            var y4 = reinterpret<float4?>(yp)
            let a4 = reinterpret<float4 const?>(ap)
            let b4 = reinterpret<float4 const?>(bp)
            for (i in range64(int64(rb), int64(re))) {
                y4[i] = a4[i] + b4[i]
            }
        }
    }
}

//! y *= s over n floats (n % 4 == 0).
def scale_rows(var y : array<float>; s : float; n : int64) {
    rows_width_check(n, "scale_rows")
    var yp = unsafe(addr(y[0]))
    let n4 = int(n / 4l)
    let s4 = float4(s)
    maybe_parallel_for(0, n4, lanes_for_work(n, 0)) $(rb, re) {
        unsafe {
            var y4 = reinterpret<float4?>(yp)
            for (i in range64(int64(rb), int64(re))) {
                y4[i] *= s4
            }
        }
    }
}

//! A conv's (cin, cout) from its weight dims: [k][cin][cout] forward, [k][cout][cin] transposed, the grouped dimension times groups.
def conv1d_dims_of(dims : array<int64>; transposed : bool; groups : int64) : tuple<cin : int64; cout : int64> =>
    transposed ? (cin = dims[2], cout = dims[1] * groups) : (cin = dims[1] * groups, cout = dims[2])

//! dst [rows x width] = the table's rows ids[r] - an embedding lookup.
def gather_rows(var dst : array<float>; emb : array<float>; ids : array<auto(TT)>; width : int64) {
    for (r in range64(long_length(ids))) {
        copy_floats(emb, int64(ids[r]) * width, dst, r * width, width)
    }
}

//! dst = src over n floats (n % 4 == 0); `dst` sized here.
def copy_rows(@scratch @exact_size var dst : array<float>; src : array<float>; n : int64) {
    rows_width_check(n, "copy_rows")
    unsafe(scratch_resize(dst, n))
    var dp = unsafe(addr(dst[0]))
    let sp = unsafe(addr<float const?>(src[0]))
    let n4 = int(n / 4l)
    maybe_parallel_for(0, n4, lanes_for_work(n, 0)) $(rb, re) {
        unsafe {
            var d4 = reinterpret<float4?>(dp)
            let s4 = reinterpret<float4 const?>(sp)
            for (i in range64(int64(rb), int64(re))) {
                d4[i] = s4[i]
            }
        }
    }
}

//! AdaLayerNorm in place on token-major x [T][C]: (1 + gamma) * layernorm(row) + beta.
def ada_layernorm_rows(a : TtsAdaLayerNorm; var x : array<float>; t, c : int64; style : array<float>; eps : float) {
    var h & = g_adain_h
    linear_vec(a.fc, style, h)
    layernorm_channels_rows(x, t, c, eps)
    for (r in range64(t)) {
        let row = r * c
        for (ci in range64(c)) {
            x[row + ci] = x[row + ci] * (1.0 + h[ci]) + h[c + ci]
        }
    }
}

def private layernorm_channels_rows(var x : array<float>; t, c : int64; eps : float) {
    for (r in range64(t)) {
        let row = r * c
        var mean = 0.0lf
        for (ci in range64(c)) {
            mean += double(x[row + ci])
        }
        mean /= double(c)
        var variance = 0.0lf
        for (ci in range64(c)) {
            let dv = double(x[row + ci]) - mean
            variance += dv * dv
        }
        variance /= double(c)
        let scale = 1.0 / sqrt(float(variance) + eps)
        let fmean = float(mean)
        for (ci in range64(c)) {
            x[row + ci] = (x[row + ci] - fmean) * scale
        }
    }
}

// ===== recurrent =====

//! One direction over token-major x [T][nin]; writes h_t into y[t*ystride + yoff ..].
def private lstm_direction(l : TtsLstm; x : array<float>; t : int64; reverse : bool;
                           var y : array<float>; ystride, yoff : int64) {
    let hd = l.hidden
    var h & = g_lstm_h
    var cst & = g_lstm_c
    var xin & = g_lstm_xin
    var gates & = g_lstm_gates
    var gates2 & = g_lstm_gates2
    unsafe(scratch_resize(h, hd))
    unsafe(scratch_resize(cst, hd))
    unsafe(scratch_resize(xin, l.nin))
    unsafe(scratch_resize(gates, 4l * hd))
    unsafe(scratch_resize(gates2, 4l * hd))
    var xq & = g_lstm_xq
    var xqs & = g_lstm_xqs
    var hq & = g_lstm_hq
    var hqs & = g_lstm_hqs
    if (l.q8) {
        xq |> overwrite_resize(l.nin)
        xqs |> overwrite_resize(l.nin / 32l)
        hq |> overwrite_resize(hd)
        hqs |> overwrite_resize(hd / 32l)
    }
    for (j in range64(hd)) {
        h[j] = 0.0
        cst[j] = 0.0
    }
    for (step in range64(t)) {
        let ti = reverse ? t - 1l - step : step
        for (i in range64(l.nin)) {
            xin[i] = x[ti * l.nin + i]
        }
        if (l.q8) {
            quantize_q8_0_into(xin, l.nin, xq, xqs, 0l, 0l)
            matmul_q8q8(gates, l.wq_ih, l.wqs_ih, xq, xqs, l.nin, 4l * hd)
            quantize_q8_0_into(h, hd, hq, hqs, 0l, 0l)
            matmul_q8q8(gates2, l.wq_hh, l.wqs_hh, hq, hqs, hd, 4l * hd)
        } else {
            matmul(gates, l.w_ih, xin, l.nin, 4l * hd)
            matmul(gates2, l.w_hh, h, hd, 4l * hd)
        }
        for (j in range64(hd)) {
            let gi = sigmoid_f32(gates[j] + gates2[j] + l.b[j])
            let gf = sigmoid_f32(gates[hd + j] + gates2[hd + j] + l.b[hd + j])
            let gg = tanh(gates[2l * hd + j] + gates2[2l * hd + j] + l.b[2l * hd + j])
            let go = sigmoid_f32(gates[3l * hd + j] + gates2[3l * hd + j] + l.b[3l * hd + j])
            let cn = gf * cst[j] + gi * gg
            cst[j] = cn
            h[j] = go * tanh(cn)
            y[ti * ystride + yoff + j] = h[j]
        }
    }
}

//! Bidirectional LSTM over token-major x [T][nin] -> y [T][2H], forward half first.
def bilstm(l : TtsBiLstm; x : array<float>; t : int64; @scratch @exact_size var y : array<float>) {
    let hd = l.fwd.hidden
    unsafe(scratch_resize(y, t * 2l * hd))
    lstm_direction(l.fwd, x, t, false, y, 2l * hd, 0l)
    lstm_direction(l.bwd, x, t, true, y, 2l * hd, hd)
}

// ===== activations =====

def leaky_relu(var x : array<float>; n : int64; slope : float) {
    for (i in range64(n)) {
        let v = x[i]
        x[i] = v > 0.0 ? v : v * slope
    }
}

//! Snake on x [C][T]: x + sin(alpha x)^2 / alpha, one alpha per channel.
def snake(var x : array<float>; c, t : int64; alpha : array<float>) {
    for (ci in range64(c)) {
        let a = alpha[ci]
        let inv = 1.0 / a
        let row = ci * t
        for (ti in range64(t)) {
            let s = sin(a * x[row + ti])
            x[row + ti] += inv * (s * s)
        }
    }
}

//! Snake on token-major x [T][C]: four channels per lane, row blocks across lanes.
def snake_rows(var x : array<float>; t, c : int64; alpha : array<float>) {
    rows_width_check(c, "snake_rows")
    var inv & = g_snake_inv
    unsafe(scratch_resize(inv, c))
    for (ci in range64(c)) {
        inv[ci] = 1.0 / alpha[ci]
    }
    var xp = unsafe(addr(x[0]))
    let a4 = unsafe(addr<float4 const?>(alpha[0]))
    let i4 = unsafe(addr<float4 const?>(inv[0]))
    let chunks = lanes_for_work(t * c * 8l, 0)
    maybe_parallel_for(0, int(t), chunks) $(rb, re) {
        unsafe {
            let c4 = c / 4l
            for (r in range64(int64(rb), int64(re))) {
                var row4 = reinterpret<float4?>(xp + r * c)
                for (j in range64(c4)) {
                    let s = sin(a4[j] * row4[j])
                    row4[j] = mad(i4[j], s * s, row4[j])
                }
            }
        }
    }
}

//! ELU (alpha 1) over n floats in place: x where positive, exp(x) - 1 below; four a lane.
def elu_rows(var x : array<float>; n : int64) {
    rows_width_check(n, "elu_rows")
    var xp = unsafe(addr(x[0]))
    let n4 = int(n / 4l)
    maybe_parallel_for(0, n4, lanes_for_work(n, 0)) $(rb, re) {
        unsafe {
            var x4 = reinterpret<float4?>(xp)
            let one = float4(1.0)
            let zero = float4(0.0)
            for (i in range64(int64(rb), int64(re))) {
                let v = x4[i]
                x4[i] = max(v, zero) + min(exp(v) - one, zero)   // the two halves are disjoint: one of them is zero
            }
        }
    }
}

//! Rows [t][from] packed in place to [t][to] (`to` <= `from`): the served width's padding columns
//! dropped, so a consumer reads the rows at their channel count. Nothing moves when the strides agree.
def compact_rows(var y : array<float>; t, from, to : int64) {
    return if (from == to)
    if (to > from) {
        panic("dasLLAMA tts: compact_rows from {from} to {to} columns - the target is wider")
    }
    if (t * from > long_length(y)) {
        panic("dasLLAMA tts: compact_rows of {t} rows by {from} columns over {long_length(y)} floats")
    }
    unsafe {
        var rows = addr(y[0])
        for (r in range64(1l, t)) {
            memmove(rows + r * to, rows + r * from, to * 4l)   //! a row's target overlaps its source
        }
    }
}

//! The first `n` samples of `wave` ramped from 0 to 1 in place, sample i by i / (n - 1) - a chunk's
//! onset faded in; `n` past the wave's length keeps the 1 / (n - 1) step and touches every sample, 0 or 1 leaves it as it is.
def fade_in(var wave : array<float>; n : int64) {
    let m = min(n, long_length(wave))
    return if (m < 2l)
    let step = 1.0 / float(n - 1l)
    for (i in range64(m)) {
        wave[i] *= float(i) * step
    }
}

//! A voice clip trimmed to end on exactly `pause_sec` of silence (the reference's `end_on_pause`): the trailing 20 ms
//! frames more than `floor_db` below the loudest one are cut, the last `fade_sec` of what remains fades out linearly to
//! 0, and `pause_sec` of zeros follows; the frames count from the clip's start, and a clip under one frame is left as it is.
def end_on_pause(pcm : array<float>; rate : int; @scratch @exact_size var out : array<float>; pause_sec : float = 0.08; fade_sec : float = 0.02; floor_db : float = 35.0) {
    let frame = max(1l, int64(0.02 * float(rate)))
    let n = long_length(pcm) / frame
    if (n == 0l) {
        out |> reserve_resize(long_length(pcm))
        copy_floats(pcm, 0l, out, 0l, long_length(pcm))
        return
    }
    var inscope db : array<float>
    db |> resize(n)
    var loudest = -1e30
    for (f in range64(n)) {
        var acc = 0.0lf
        for (i in range64(frame)) {
            let v = double(pcm[f * frame + i])
            acc += v * v
        }
        db[f] = 20.0 * log10(float(sqrt(acc / double(frame))) + 1e-12)
        loudest = max(loudest, db[f])
    }
    var last = n - 1l
    while (last > 0l && !(db[last] > loudest - floor_db)) {
        last--
    }
    let end = (last + 1l) * frame
    let fade = min(int64(fade_sec * float(rate)), end)
    let pause = int64(pause_sec * float(rate))
    out |> reserve_resize(end + pause)
    copy_floats(pcm, 0l, out, 0l, end)
    if (fade > 1l) {
        let step = 1.0 / float(fade - 1l)
        for (i in range64(fade)) {
            out[end - fade + i] *= 1.0 - float(i) * step
        }
    } elif (fade == 1l) {
        out[end - 1l] = 0.0
    }
    for (i in range64(pause)) {
        out[end + i] = 0.0
    }
}

//! x[j] *= alpha[j] / sqrt(var + eps) over one row of n, `var` the variance around the row's mean
//! with N - 1 (the mean itself is not subtracted): the continuous-audio head's timestep norm.
def var_scale_norm(var x : array<float>; alpha : array<float>; n : int64; eps : float) {
    var mean = 0.0lf
    for (j in range64(n)) {
        mean += double(x[j])
    }
    mean /= double(n)
    var variance = 0.0lf
    for (j in range64(n)) {
        let dv = double(x[j]) - mean
        variance += dv * dv
    }
    variance /= double(max(n - 1l, 1l))
    let inv = 1.0 / sqrt(float(variance) + eps)
    for (j in range64(n)) {
        x[j] = x[j] * alpha[j] * inv
    }
}

//! x[r][j] *= scale[j] over token-major rows [t][c] - a transformer layer's per-channel layer scale.
def layer_scale_rows(var x : array<float>; t, c : int64; scale : array<float>) {
    rows_width_check(c, "layer_scale_rows")
    var xp = unsafe(addr(x[0]))
    let s4 = unsafe(addr<float4 const?>(scale[0]))
    maybe_parallel_for(0, int(t), lanes_for_work(t * c, 0)) $(rb, re) {
        unsafe {
            let c4 = c / 4l
            for (r in range64(int64(rb), int64(re))) {
                var row4 = reinterpret<float4?>(xp + r * c)
                for (j in range64(c4)) {
                    row4[j] *= s4[j]
                }
            }
        }
    }
}

def tanh_inplace(var x : array<float>; n : int64) {
    for (i in range64(n)) {
        x[i] = tanh(x[i])
    }
}

// ===== resampling =====

//! Nearest-neighbour upsample of x [C][T] by an integer factor (ONNX asymmetric / floor).
def resize_nearest(x : array<float>; c, t, factor : int64; @scratch @exact_size var y : array<float>) {
    let t_out = t * factor
    y |> reserve_resize(c * t_out)
    for (ci in range64(c)) {
        let xrow = ci * t
        let yrow = ci * t_out
        for (to in range64(t_out)) {
            y[yrow + to] = x[xrow + to / factor]
        }
    }
}

//! Nearest upsampling of x [t][c] along t in the rows form: each output row is a copy of its
//! source row.
def resize_nearest_rows(x : array<float>; t, c, factor : int64; @scratch @exact_size var y : array<float>) {
    let t_out = t * factor
    unsafe(scratch_resize(y, t_out * c))
    var yp = unsafe(addr(y[0]))
    let xp = unsafe(addr<float const?>(x[0]))
    unsafe {
        for (to in range64(t_out)) {
            memcpy(yp + to * c, xp + (to / factor) * c, c * 4l)
        }
    }
}

//! Fused multiply-add through double: a * b is exact there and the sum rounds once to double,
//! then to float - the reference kernel's fma to within a double-rounding tie.
def private fmaf(a, b, c : float) : float => float(double(a) * double(b) + double(c))

//! The columns a linear resample of T source columns by `scale` writes.
def resize_len(t : int64; scale : float) : int64 => int64(floor(float(t) * scale))

//! The two source columns ONNX's half-pixel linear resample taps for output column `to`, with
//! their weights; the last column averages itself.
def private resize_taps_onnx(t : int64; scale : float; to : int64) : tuple<i1 : int64; i2 : int64; dx1 : float; dx2 : float> {
    let in_x = clamp((float(to) + 0.5) / scale - 0.5, 0.0, float(t - 1l))
    let i1 = min(int64(in_x), t - 1l)
    let i2 = min(i1 + 1l, t - 1l)
    if (i1 == i2) {
        return (i1 = i1, i2 = i2, dx1 = 0.5, dx2 = 0.5)
    }
    return (i1 = i1, i2 = i2, dx1 = abs(in_x - float(i1)), dx2 = abs(in_x - float(i2)))
}

//! The two source columns PyTorch's upsample_linear1d taps for output column `to` (the source
//! coordinate in double from the float reciprocal scale `inv`), with their weights.
def private resize_taps_torch(t : int64; inv : double; to : int64) : tuple<i0 : int64; i1 : int64; l0 : float; l1 : float> {
    let src = max(0.0, float(inv * (double(to) + 0.5lf) - 0.5lf))
    let i0 = min(int64(src), t - 1l)
    let l1 = src - float(i0)
    return (i0 = i0, i1 = min(i0 + 1l, t - 1l), l0 = 1.0 - l1, l1 = l1)
}

//! The source columns [lo, hi) a linear resample of T columns by `scale` reads to write the output
//! columns [to0, to1), on either kernel's taps.
def resize_span(torch_math : bool; t : int64; scale : float; to0, to1 : int64) : tuple<lo : int64; hi : int64> {
    if (torch_math) {
        let inv = double(1.0 / scale)
        return (lo = resize_taps_torch(t, inv, to0).i0, hi = resize_taps_torch(t, inv, to1 - 1l).i1 + 1l)
    }
    return (lo = resize_taps_onnx(t, scale, to0).i1, hi = resize_taps_onnx(t, scale, to1 - 1l).i2 + 1l)
}

//! Linear resample of a [C][T] source by `scale`, bit for bit onnxruntime's trilinear kernel on a [1][C][T]
//! tensor (half_pixel; a depth of one halves both depth weights; the unscaled channel axis weights its own row
//! one, the last averaging itself): `x` from column `x_lo` at stride `x_stride`, the columns [to0, to1) out at `y_stride`.
def resize_linear(x : array<float>; x_lo, x_stride, c, t : int64; scale : float; to0, to1 : int64; var y : array<float>; y_stride : int64) {
    let half = 0.5
    for (to in range64(to0, to1)) {
        let tp = resize_taps_onnx(t, scale, to)
        let i1 = tp.i1 - x_lo
        let i2 = tp.i2 - x_lo
        let dx1 = tp.dx1
        let dx2 = tp.dx2
        for (ci in range64(c)) {
            let c2 = min(ci + 1l, c - 1l)
            let dy1 = c2 == ci ? 0.5 : 0.0
            let dy2 = c2 == ci ? 0.5 : 1.0
            let x11 = x[ci * x_stride + i1]
            let x21 = x[ci * x_stride + i2]
            let x12 = x[c2 * x_stride + i1]
            let x22 = x[c2 * x_stride + i2]
            var acc = fmaf((dx2 * dy2) * half, x11, ((dx1 * dy2) * half) * x21)
            acc = fmaf((dx2 * dy1) * half, x12, acc)
            acc = fmaf((dx1 * dy1) * half, x22, acc)
            acc = fmaf((dx2 * dy2) * half, x11, acc)
            acc = fmaf((dx1 * dy2) * half, x21, acc)
            acc = fmaf((dx2 * dy1) * half, x12, acc)
            acc = fmaf((dx1 * dy1) * half, x22, acc)
            y[ci * y_stride + (to - to0)] = acc
        }
    }
}

//! Linear resample of a [C][T] source by `scale`, bit for bit PyTorch's CPU upsample_linear1d (align_corners
//! false, scale_factor given): the source coordinate in double from the float reciprocal scale, the two taps as
//! fma(l0, x0, l1 * x1); the window form of `resize_linear` - `x` from `x_lo` at `x_stride`, the columns [to0, to1) out.
def resize_linear_torch(x : array<float>; x_lo, x_stride, c, t : int64; scale : float; to0, to1 : int64; var y : array<float>; y_stride : int64) {
    let inv = double(1.0 / scale)
    for (to in range64(to0, to1)) {
        let tp = resize_taps_torch(t, inv, to)
        let i0 = tp.i0 - x_lo
        let i1 = tp.i1 - x_lo
        for (ci in range64(c)) {
            y[ci * y_stride + (to - to0)] = fmaf(tp.l0, x[ci * x_stride + i0], tp.l1 * x[ci * x_stride + i1])
        }
    }
}

//! Linear resample of x [C][T] by `scale` into y [C][T'], the whole row on either kernel's arithmetic
//! (`torch_math`: PyTorch's, else onnxruntime's) - the window forms over every column.
def resize_linear(torch_math : bool; x : array<float>; c, t : int64; scale : float; @scratch @exact_size var y : array<float>) : int64 {
    let t_out = resize_len(t, scale)
    y |> reserve_resize(c * t_out)
    resize_linear_window(torch_math, x, 0l, t, c, t, scale, 0l, t_out, y, t_out)
    return t_out
}

//! the window form on either law's arithmetic: `torch_math` PyTorch's, else onnxruntime's
[arch(at = "../ARCHITECTURE_TTS.md#tts-phase-law")]
def private resize_linear_window(torch_math : bool; x : array<float>; x_lo, x_stride, c, t : int64; scale : float; to0, to1 : int64; var y : array<float>; y_stride : int64) {
    if (torch_math) {
        resize_linear_torch(x, x_lo, x_stride, c, t, scale, to0, to1, y, y_stride)
    } else {
        resize_linear(x, x_lo, x_stride, c, t, scale, to0, to1, y, y_stride)
    }
}

//! A stream knob: the frames one step of a windowed stage covers, 0 for the whole run in one step.
struct TtsStreamWindow {
    frames : int64
}

//! Set a stream window and say so - a window changes footprint, never output; under zero is refused.
def stream_window_set(var w : TtsStreamWindow; frames : int64; knob : string) {
    if (frames < 0l) {
        panic("dasLLAMA tts: {knob}({frames}) - zero is the whole run, a window is positive")
    }
    w.frames = frames
    let how = frames == 0l ? "the whole run in one window" : "{frames} frames a window"
    to_log(LOG_INFO, "dasLLAMA tts: {knob}: {how}\n")
}

//! The frames one step covers on a run of `total`: the knob clamped to the run, or the whole run at 0.
def stream_window_for(w : TtsStreamWindow; total : int64) : int64 => w.frames <= 0l ? total : min(w.frames, total)

// ===== alignment =====

//! y [C][F] repeats token t's column dur[t] times: x is token-major [T][C].
def align_expand_rows(x : array<float>; t, c : int64; dur : array<int>; @scratch @exact_size var y : array<float>) : int64 {
    var frames = 0l
    for (d in dur) {
        frames += int64(d)
    }
    unsafe(scratch_resize(y, c * frames))
    var f = 0l
    for (ti in range64(t)) {
        for (_r in range(dur[ti])) {
            for (ci in range64(c)) {
                y[ci * frames + f] = x[ti * c + ci]
            }
            f++
        }
    }
    return frames
}

//! y [C][F] repeats token t's column dur[t] times: x is channel-major [C][T].
def align_expand_channels(x : array<float>; c, t : int64; dur : array<int>; @scratch @exact_size var y : array<float>) : int64 {
    var frames = 0l
    for (d in dur) {
        frames += int64(d)
    }
    unsafe(scratch_resize(y, c * frames))
    for (ci in range64(c)) {
        var f = 0l
        for (ti in range64(t)) {
            let v = x[ci * t + ti]
            for (_r in range(dur[ti])) {
                y[ci * frames + f] = v
                f++
            }
        }
    }
    return frames
}

//! Half-to-even rounding (torch.round / ONNX Round), which `round` is not.
def round_half_even(x : float) : float {
    let fl = floor(x)
    let diff = x - fl
    if (diff < 0.5) {
        return fl
    }
    if (diff > 0.5) {
        return fl + 1.0
    }
    return (int64(fl) % 2l == 0l) ? fl : fl + 1.0
}

// ===== source noise =====

//! PCG32: a small, platform-stable generator for the sine source's noise.
struct TtsRng {
    state : uint64
    inc : uint64
    spare : float
    has_spare : bool
}

def rng_seed(var r : TtsRng; seed : uint64) {
    r.state = 0ul
    r.inc = (seed << 1ul) | 1ul
    rng_u32(r)
    r.state += seed
    rng_u32(r)
    r.has_spare = false
}

def rng_u32(var r : TtsRng) : uint {
    let old = r.state
    r.state = old * 6364136223846793005ul + r.inc
    let xorshifted = uint(((old >> 18ul) ^ old) >> 27ul)
    let rot = uint(old >> 59ul)
    return (xorshifted >> rot) | (xorshifted << ((0u - rot) & 31u))
}

//! Uniform in [0, 1).
def rng_uniform(var r : TtsRng) : float => float(rng_u32(r) >> 8u) * (1.0 / 16777216.0)

//! Standard normal (Marsaglia polar). A generator nobody seeded is a stuck stream (an even
//! increment of zero), and the rejection loop would spin on it forever, so it panics instead.
def rng_normal(var r : TtsRng) : float {
    if (r.inc == 0ul) {
        panic("dasLLAMA tts: the noise generator was never seeded - call rng_seed first")
    }
    if (r.has_spare) {
        r.has_spare = false
        return r.spare
    }
    var u = 0.0
    var v = 0.0
    var s = 0.0
    while (s >= 1.0 || s == 0.0) {
        u = rng_uniform(r) * 2.0 - 1.0
        v = rng_uniform(r) * 2.0 - 1.0
        s = u * u + v * v
    }
    let m = sqrt(-2.0 * log(s) / s)
    r.spare = v * m
    r.has_spare = true
    return u * m
}

// ===== harmonic source =====

//! The harmonic-plus-noise source: the fundamental and its harmonics as sines with a random
//! initial phase, voiced where f0 exceeds `voiced_thr`, noise everywhere. `f0` is one value per
//! frame; out is sample-major [N][n_harm], N = frames * upsample; noise_u [n_harm], noise_n [N][n_harm].
struct SineSourceCfg {
    upsample : int64 = 300l
    sample_rate : float = 24000.0
    n_harm : int64 = 9l
    sine_amp : float = 0.1
    noise_std : float = 0.003
    voiced_thr : float = 10.0
    torch_math : bool   // the reference's arithmetic: PyTorch's (double-accumulated cumsum, its resampler), else onnxruntime's
}

//! What the sine source carries from one frame window to the next: the cumulative phase per
//! harmonic, and the phase frames [base, next) the next window's upsample taps still read.
struct SineSourceCarry {
    @scratch @exact_size acc : array<float>       //! per harmonic, the running sum on onnxruntime's arithmetic
    @scratch @exact_size acc64 : array<double>    //! per harmonic, PyTorch's double accumulator
    @scratch @exact_size lowc : array<float>   //! the phase frames, channel-major at stride `stride`
    base : int64
    next : int64
    stride : int64
}

//! Start a run: the sums at zero, no frame computed, room for `window` frames plus the two the
//! taps reach back and forward to.
def sine_carry_reset(var cr : SineSourceCarry; nh, window : int64) {
    unsafe(scratch_resize(cr.acc, nh))
    unsafe(scratch_resize(cr.acc64, nh))
    for (h in range64(nh)) {
        cr.acc[h] = 0.0
        cr.acc64[h] = 0.0lf
    }
    cr.stride = window + 2l
    unsafe(scratch_resize(cr.lowc, nh * cr.stride))
    cr.base = 0l
    cr.next = 0l
}

//! The phase frames [cr.next, want) appended to the carry and the frames before `keep` dropped: the
//! cycles at the samples the downsample taps, the resample, the cumulative sum on from the carried state.
def private sine_phase_frames(cfg : SineSourceCfg; f0 : array<float>; n : int64; noise_u : array<float>;
                              keep, want : int64; var cr : SineSourceCarry) {
    let nh = cfg.n_harm
    let up = cfg.upsample
    let down = 1.0 / float(up)
    let span = resize_span(cfg.torch_math, n, down, cr.next, want)
    let width = span.hi - span.lo
    var rad & = g_sine_rad
    unsafe(scratch_resize(rad, nh * width))
    for (h in range64(nh)) {
        let mult = float(h + 1l)
        for (i in range64(span.lo, span.hi)) {
            let cyc = f0[i / up] * mult / cfg.sample_rate
            rad[h * width + (i - span.lo)] = cyc - floor(cyc)
        }
        if (h > 0l && span.lo == 0l) {
            rad[h * width] += noise_u[h]
        }
    }
    let count = want - cr.next
    var low & = g_sine_low
    unsafe(scratch_resize(low, nh * count))
    resize_linear_window(cfg.torch_math, rad, span.lo, width, nh, n, down, cr.next, want, low, count)
    let held = cr.next - keep
    if (held + count > cr.stride) {
        panic("dasLLAMA tts: sine source window of {count} frames past the {cr.stride - 2l} the carry was reset for")
    }
    for (h in range64(nh)) {
        let row = h * cr.stride
        for (k in range64(held)) {
            cr.lowc[row + k] = cr.lowc[row + (keep - cr.base) + k]
        }
        var acc = cr.acc[h]
        var acc64 = cr.acc64[h]
        for (k in range64(count)) {
            if (cfg.torch_math) {
                acc64 += double(low[h * count + k])   // PyTorch's CPU cumsum: a double accumulator, each output rounded
                acc = float(acc64)
            } else {
                acc += low[h * count + k]
            }
            cr.lowc[row + held + k] = ((acc * 2.0) * PI) * float(up)
        }
        cr.acc[h] = acc
        cr.acc64[h] = acc64
    }
    cr.base = keep
    cr.next = want
}

//! The harmonic source's geometry for `frames` F0 frames: its samples, the phase frames the downsample
//! writes (`resize_len` of the samples), and whether the upsample of those lands back on the samples.
struct SineSourceGeometry {
    samples : int64
    nlow : int64
    round_trips : bool
}

def sine_source_geometry(cfg : SineSourceCfg; frames : int64) : SineSourceGeometry {
    let samples = frames * cfg.upsample
    let nlow = resize_len(samples, 1.0 / float(cfg.upsample))
    return SineSourceGeometry(samples = samples, nlow = nlow, round_trips = resize_len(nlow, float(cfg.upsample)) == samples)
}

//! The harmonic source for the phase frames [fa, fb) of a run of `frames` (the downsample's frames, `resize_len`
//! of the samples): out [rows][n_harm] for their samples, `rows` back, the last window running to the sample
//! count. Windows come in order from a reset carry; `noise_n` holds the window's rows from `noise_base` on.
[arch(at = "../ARCHITECTURE_TTS.md#tts-phase-law")]
def sine_source(cfg : SineSourceCfg; f0 : array<float>; frames : int64; noise_u : array<float>; fa, fb : int64;
                var cr : SineSourceCarry; noise_n : array<float>; noise_base : int64;
                @scratch @exact_size var out : array<float>) : int64 {
    let up = cfg.upsample
    let nh = cfg.n_harm
    let geo = sine_source_geometry(cfg, frames)
    let n = geo.samples
    let nlow = geo.nlow
    if (!geo.round_trips) {
        panic("dasLLAMA tts: sine source resample {nlow} -> {resize_len(nlow, float(up))} samples, want {n}")
    }
    let sa = fa * up
    let sb = fb == nlow ? n : fb * up
    let rows = sb - sa
    let want = min(fb + 1l, nlow)
    if (cr.next < want) {
        sine_phase_frames(cfg, f0, n, noise_u, max(fa - 1l, 0l), want, cr)
    }
    var phase & = g_sine_phase
    unsafe(scratch_resize(phase, nh * rows))
    resize_linear_window(cfg.torch_math, cr.lowc, cr.base, cr.stride, nh, nlow, float(up), sa, sb, phase, rows)
    unsafe(scratch_resize(out, rows * nh))
    for (r in range64(rows)) {
        let i = sa + r
        let uv = f0[i / up] > cfg.voiced_thr ? 1.0 : 0.0
        let noise_amp = uv * cfg.noise_std + (1.0 - uv) * cfg.sine_amp / 3.0
        for (h in range64(nh)) {
            let s = sin(phase[h * rows + r]) * cfg.sine_amp
            out[r * nh + h] = s * uv + noise_amp * noise_n[noise_base + r * nh + h]
        }
    }
    return rows
}

// ===== STFT as convolution =====

//! Magnitude and phase from the two conv halves re/im [bins][frames] -> out [2*bins][frames]
//! (magnitude rows first). A zero imaginary part reads as +0, so a negative real axis is +pi:
//! torch.angle's branch, which a conv's -0 sum would otherwise flip to -pi.
def magnitude_phase(re, im : array<float>; bins, frames : int64; eps : float; @scratch @exact_size var out : array<float>) {
    unsafe(scratch_resize(out, 2l * bins * frames))
    for (i in range64(bins * frames)) {
        out[i] = tts_stft_mag(re[i], im[i], eps)
        out[bins * frames + i] = tts_stft_phase(re[i], im[i])
    }
}

//! exp(log-magnitude) and sin(phase) into the rectangular pair the inverse conv consumes:
//! re = mag * cos(phase), im = mag * sin(phase) from x [2*bins][frames].
def polar_to_rect(x : array<float>; bins, frames : int64; @scratch @exact_size var re : array<float>; @scratch @exact_size var im : array<float>) {
    re |> reserve_resize(bins * frames)
    im |> reserve_resize(bins * frames)
    for (i in range64(bins * frames)) {
        let mag = exp(x[i])
        let ph = sin(x[bins * frames + i])
        re[i] = mag * cos(ph)
        im[i] = mag * sin(ph)
    }
}

//! `polar_to_rect` from token-major rows x [frames][stride] (magnitude columns then phase
//! columns, `stride` >= 2*bins) into the channel-major pair the inverse conv consumes.
def polar_to_rect_rows(x : array<float>; stride, bins, frames : int64; @scratch @exact_size var re : array<float>; @scratch @exact_size var im : array<float>) {
    unsafe(scratch_resize(re, bins * frames))
    unsafe(scratch_resize(im, bins * frames))
    for (f in range64(frames)) {
        let row = f * stride
        for (b in range64(bins)) {
            let mag = exp(x[row + b])
            let ph = sin(x[row + bins + b])
            re[b * frames + f] = mag * cos(ph)
            im[b * frames + f] = mag * sin(ph)
        }
    }
}

//! Edge-pad a mono signal by `pad` samples on both sides.
def pad_edge(x : array<float>; n, pad : int64; @scratch @exact_size var y : array<float>) {
    unsafe(scratch_resize(y, n + 2l * pad))
    for (i in range64(n + 2l * pad)) {
        y[i] = x[clamp(i - pad, 0l, n - 1l)]
    }
}

//! Reflection-pad a mono signal by `pad` samples on both sides (torch.stft's center pad).
def pad_reflect(x : array<float>; n, pad : int64; @scratch @exact_size var y : array<float>) {
    unsafe(scratch_resize(y, n + 2l * pad))
    for (i in range64(n + 2l * pad)) {
        y[i] = x[tts_pad_reflect(int(i - pad), int(n))]
    }
}

//! torch.istft's window normalization: divide the overlap-added signal by the summed squared
//! window envelope wherever it is not negligible. `wave` is the trimmed signal (`pad` samples
//! dropped on each side), `k`/`hop` the frame length and stride.
def istft_envelope_divide(var wave : array<float>; n : int64; window : array<float>; k, hop, pad : int64) {
    for (i in range64(n)) {
        let m = i + pad
        var env = 0.0
        var f = (m - k + hop) / hop
        if (f < 0l) {
            f = 0l
        }
        while (f * hop <= m) {
            let j = m - f * hop
            if (j < k) {
                env += window[j] * window[j]
            }
            f++
        }
        if (env > 1e-11) {
            wave[i] /= env
        }
    }
}

//! Reflection-pad x [C][T] by `left` on the left only (the generator's (1, 0) pad).
def pad_reflect_left(x : array<float>; c, t, left : int64; @scratch @exact_size var y : array<float>) {
    let t_out = t + left
    y |> reserve_resize(c * t_out)
    for (ci in range64(c)) {
        for (to in range64(t_out)) {
            let src = to - left
            y[ci * t_out + to] = x[ci * t + abs(src)]
        }
    }
}

//! Reflection-pad token-major x [t][c] by `left` rows on the left, in place: x grows to
//! [t + left][c], its rows shifted down by `left` and the new leading rows reflecting the ones that follow.
def pad_reflect_left_rows_inplace(@scratch @exact_size var x : array<float>; t, c, left : int64) {
    let t_out = t + left
    unsafe(scratch_resize(x, t_out * c))
    var to = t_out - 1l
    while (to >= left) {
        let src = (to - left) * c
        let dst = to * c
        for (ci in range64(c)) {
            x[dst + ci] = x[src + ci]
        }
        to--
    }
    for (p in range64(left)) {
        let src = (2l * left - p) * c
        let dst = p * c
        for (ci in range64(c)) {
            x[dst + ci] = x[src + ci]
        }
    }
}

//! y [left + t][c] = x [t][c] with its first row repeated `left` times in front (replicate padding); at t = 0, that row alone.
def pad_edge_left_rows(x : array<float>; t, c, left : int64; @scratch @exact_size var y : array<float>) {
    y |> reserve_resize((left + t) * c)
    for (r in range64(left)) {
        copy_floats(x, 0l, y, r * c, c)
    }
    copy_floats(x, 0l, y, left * c, t * c)
}
