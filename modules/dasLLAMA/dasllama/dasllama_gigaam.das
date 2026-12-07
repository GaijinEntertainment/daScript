options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gigaam shared public
options _function_length = 0   // the loader and serialize walks mirror the model schema

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require math
require daslib/fio
require strings
require daslib/strings_boost
require daslib/apply
require daslib/archive
require daslib/cmp   // cmp_by: a plane's jobs in offset order
require daslib/rtti   // this_context().last_exception: the lane peek re-raises the encoder reader's refusal by its own words
require dasllama/dasllama_env
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gguf
require dasllama/dasllama_plane public
require dasllama/dasllama_asr_types public
require dasllama/dasllama_audio
require dasllama/dasllama_tower
require dasllama/dasllama_tower_image   // tower_kq_seat_src: a GPU flavor's GEMMs in their source form
require dasllama/dasllama_tower_flavor   // [tower_flavor]: the family's GPU flavor seat
require dasllama/dasllama_load   // kq_tag: the one mapping a plane's disk type takes to the format it serves in
require dasllama/dasllama_convert
require dasllama/dasllama_repack   // repack_conv_out_tap_in: the f16 taps permuted tap-major
require dasllama/dasllama_par
require dasllama/dasllama_common
require dasllama/dasllama_image
require dasllama/dasllama_rope
require dasllama/dasllama_vad public
require dasllama/dasllama_rnnt public   // public: GigaamToken is RnntToken
require dasllama/dasllama_gigaam_zap   // GigaamZap, ZapState: the Zapformer encoder's record and state

//! The CTC head's row lattice in ``wblob``: its weight rows padded with zero rows to the device GEMMs' 64-row column tile, so a
//! device GEMM reads the plane in place.
let GIGAAM_CTC_ROW_TILE = 64l

//! The longest clip one encode takes: 25 s; a longer clip is split at silences.
let GIGAAM_MAX_CLIP_S = 25l

//! The encode-total ``asr_prof`` bucket; the stage buckets are ``ga.mel``, ``ga.front``, ``ga.blocks``, ``ga.decode_total``.
let GIGAAM_ENCODE_BUCKET = "ga.encode_total"

//! The log-mel's clamp before the log (`#gigaam-log-mel`): its floor and its ceiling.
let GIGAAM_MEL_FLOOR = 1e-9
let GIGAAM_MEL_CEIL = 1e9

let private GG_MAX_SYMBOLS = 10
//! The GGUF architecture a GigaAM carrier declares (`general.architecture`) - the facade's sniff and the loader's check.
let GIGAAM_ARCH = "gigaam"
let private GG_WHO = "dasLLAMA {GIGAAM_ARCH}"

//! The decode head a carrier ships.
enum GigaamHead {
    ctc
    rnnt
}

//! One decoded token: the shared transducer's record (a CTC head fills its id, frame and log-probability).
typedef GigaamToken = RnntToken

//! The tables derived from the hparams at load: the 320-point DFT twiddles.
struct GigaamMelTabs {
    twiddles : array<float>
}

//! A loaded GigaAM v3 model: hparams, the file's filterbank and window, the vocab, and the weight planes. The block GEMMs
//! serve off ``wblob`` as the carrier's f16 on the exact lane, off ``qblob``/``qscales`` on the q8 lane, and on the kq lane
//! each as the file's own format at its ``gemm_seats`` seat (K-quant off ``kq``/``ks``, Q8_0 off ``qblob``/``qscales``); the rest is f32 in ``blob``.
struct GigaamModel {
    n_vocab : int64
    n_classes : int64
    blank_id : int
    d_model : int64
    n_layer : int64
    n_head : int64
    head_dim : int64
    n_ff : int64
    n_mel : int64
    n_fft : int64
    hop : int64
    n_sub_ch : int64
    subs_kernel : int64
    conv_kernel : int64
    rope_base : float
    frame_cs : int64
    pred_dim : int64
    pred_layers : int64
    joint_dim : int64
    eps : float = 1e-5
    head : GigaamHead
    spm : bool
    vocab : array<string>
    lang_codes : array<string>      //!< a GigaAM-Multilingual carrier's languages, code i at slot i + 1 (`#gigaam-zap-language`); none on v3 and v4
    filters : PlaneF = PlaneF()     //!< [n_mel][n_fft/2 + 1]
    window : PlaneF = PlaneF()
    blob : PlaneF = PlaneF()
    wblob : PlaneU16 = PlaneU16()   //!< the carrier's own f16 halfwords: the block GEMMs where ``gemm_f16``, the depthwise taps where ``dw_f16``, an f16 CTC head
    c0_w : int64                    //!< [n_sub_ch][k * n_mel], tap-major columns
    c0_b : int64
    c2_w : int64                    //!< [d][k * n_sub_ch], tap-major columns
    c2_b : int64
    aux_off : int64
    aux_stride : int64
    gemm_off : int64                //!< the block GEMMs' base: 0 in ``wblob`` (``gemm_f16``) or ``qblob`` (``q8``), else in ``blob``
    gemm_stride : int64
    gemm_f16 : bool                 //!< the exact lane over a carrier whose block GEMMs are f16: they serve off ``wblob``
    ctc_w : int64                   //!< [n_classes][d]: in ``wblob`` where ``ctc_f16``, padded to ``GIGAAM_CTC_ROW_TILE`` rows with zero rows; else in ``blob``
    ctc_b : int64
    ctc_f16 : bool                  //!< the CTC head's weight rows serve off ``wblob`` as the carrier's own f16 halfwords, on both lanes
    dw_f16 : bool                   //!< the depthwise taps serve off ``wblob`` as the carrier's own f16 halfwords, on both lanes
    dw_off : int64                  //!< the depthwise taps' base in ``wblob`` where ``dw_f16``: layer l's [k][d] at ``dw_off + l * k * d``
    dec_slab : int64                //!< the transducer decoder's f32 slab in ``blob``: the token table, the joint biases, the summed gate biases (`rnnt_dev_layout`)
    rnnt_wh : PlaneU16 = PlaneU16()   //!< the predictor's and joint.pred's weights as the halves the decode step runs on (`rnnt_bake`)
    rnnt_jw : PlaneU16 = PlaneU16()   //!< the joint net's weight as half columns in logit blocks
    jenc_w : int64
    jenc_b : int64
    q8 : bool
    qblob : PlaneI8 = PlaneI8()
    qscales : PlaneF = PlaneF()
    kq_lane : bool                  //!< the kq lane: the block GEMMs serve as the file's own quantized planes, each at its ``gemm_seats`` seat
    kq_repacked : bool              //!< the K-quant planes are in the load's backend layout (`matmul_kq_active`), else disk order (`matmul_kq`)
    kq_fmt : int                    //!< the kq lane's one served member (a `KqFmt` slot) where every seat shares it, TOWER_KQ_MIXED where the seats mix
    kq : PlaneU8 = PlaneU8()        //!< the kq lane's K-quant quant planes, a GEMM's superblocks at its seat's byte offset
    ks : PlaneU8 = PlaneU8()        //!< ... and their scale planes
    gemm_seats : PlaneI64 = PlaneI64()   //!< the kq lane's seats: `TOWER_SEAT_WORDS` words a block GEMM in layout order (`tower_gemm_seat`)
    dev_backend : TowerDev               //!< the driver whose device block the image carries (`#tower-dev-block`); `none` on a CPU image
    dev : PlaneU8 = PlaneU8()            //!< ... the device block's bytes
    devplan : PlaneI64 = PlaneI64()      //!< ... and its plan, `TOWER_DEV_PIECE_WORDS` words a piece
    zap : GigaamZap = GigaamZap()        //!< the Zapformer encoder of a v4 carrier (`#gigaam-zapformer`); ``n_stack`` 0 on a v3 carrier
    tabs : GigaamMelTabs = GigaamMelTabs()
    image_map : void?
    image_bytes : uint64
}

def finalize(var t : GigaamModel) {
    delete t.vocab
    delete t.lang_codes
    delete t.tabs
    if (t.image_map != null) {
        image_backing_release(t.image_map, t.image_bytes)
        t.image_map = null
        t.image_bytes = 0ul
    }
}

//! serialize_image_meta(GigaamModel) covers 47 fields; tabs (rebuilt at load), image_map and image_bytes are skipped
let private GIGAAM_META_FIELDS = 47 + 3
let private GIGAAM_ZAP_FIELDS = 16
let private GIGAAM_ZAP_STACK_FIELDS = 12
let private GIGAAM_ZAP_LANG_FIELDS = 9

def private serialize_zap_lang(var arch : Archive; var lg : ZapLang) {
    verify(count_meta_fields(lg) == GIGAAM_ZAP_LANG_FIELDS)
    arch |> serialize_raw(lg.n_slot)
    arch |> serialize_raw(lg.dim)
    arch |> serialize_raw(lg.default_slot)
    arch |> serialize_raw(lg.emb)
    arch |> serialize_raw(lg.n_film)
    for (i in range(ZAP_MAX_FILMS)) {
        arch |> serialize_raw(lg.film_layer[i])
        arch |> serialize_raw(lg.film[i])
    }
    arch |> serialize_raw(lg.hidden)
    arch |> serialize_raw(lg.fuse)
}

def private serialize_zap(var arch : Archive; var z : GigaamZap) {
    verify(count_meta_fields(z) == GIGAAM_ZAP_FIELDS)
    verify(count_meta_fields(z.stacks[0]) == GIGAAM_ZAP_STACK_FIELDS)
    arch |> serialize_raw(z.n_stack)
    for (i in range(ZAP_MAX_STACKS)) {
        arch |> serialize_raw(z.stacks[i].dim)
        arch |> serialize_raw(z.stacks[i].n_layer)
        arch |> serialize_raw(z.stacks[i].n_head)
        arch |> serialize_raw(z.stacks[i].qd)
        arch |> serialize_raw(z.stacks[i].vd)
        arch |> serialize_raw(z.stacks[i].ds)
        arch |> serialize_raw(z.stacks[i].ff)
        arch |> serialize_raw(z.stacks[i].conv_k)
        arch |> serialize_raw(z.stacks[i].proj_scale)
        arch |> serialize_raw(z.stacks[i].aux0)
        arch |> serialize_raw(z.stacks[i].gemm0)
        arch |> serialize_raw(z.stacks[i].seat0)
    }
    arch |> serialize_raw(z.d_model)
    arch |> serialize_raw(z.n_mel)
    arch |> serialize_raw(z.ch1)
    arch |> serialize_raw(z.ch2)
    arch |> serialize_raw(z.ch3)
    arch |> serialize_raw(z.act)
    arch |> serialize_raw(z.norm_eps)
    arch |> serialize_raw(z.rope_base)
    arch |> serialize_raw(z.max_symbols)
    arch |> serialize_raw(z.front)
    arch |> serialize_raw(z.front_on_rows)
    arch |> serialize_raw(z.out_norm)
    arch |> serialize_raw(z.gemm_base)
    serialize_zap_lang(arch, z.lang)
}

def private serialize_image_meta(var arch : Archive; var t : GigaamModel) {
    verify(count_meta_fields(t) == GIGAAM_META_FIELDS)
    arch |> serialize_raw(t.n_vocab)
    arch |> serialize_raw(t.n_classes)
    arch |> serialize_raw(t.blank_id)
    arch |> serialize_raw(t.d_model)
    arch |> serialize_raw(t.n_layer)
    arch |> serialize_raw(t.n_head)
    arch |> serialize_raw(t.head_dim)
    arch |> serialize_raw(t.n_ff)
    arch |> serialize_raw(t.n_mel)
    arch |> serialize_raw(t.n_fft)
    arch |> serialize_raw(t.hop)
    arch |> serialize_raw(t.n_sub_ch)
    arch |> serialize_raw(t.subs_kernel)
    arch |> serialize_raw(t.conv_kernel)
    arch |> serialize_raw(t.rope_base)
    arch |> serialize_raw(t.frame_cs)
    arch |> serialize_raw(t.pred_dim)
    arch |> serialize_raw(t.pred_layers)
    arch |> serialize_raw(t.joint_dim)
    arch |> serialize_raw(t.eps)
    arch |> serialize_raw(t.head)
    arch |> serialize_raw(t.spm)
    serialize_strings(arch, t.vocab)
    serialize_strings(arch, t.lang_codes)
    arch |> serialize_raw(t.c0_w)
    arch |> serialize_raw(t.c0_b)
    arch |> serialize_raw(t.c2_w)
    arch |> serialize_raw(t.c2_b)
    arch |> serialize_raw(t.aux_off)
    arch |> serialize_raw(t.aux_stride)
    arch |> serialize_raw(t.gemm_off)
    arch |> serialize_raw(t.gemm_stride)
    arch |> serialize_raw(t.gemm_f16)
    arch |> serialize_raw(t.ctc_w)
    arch |> serialize_raw(t.ctc_b)
    arch |> serialize_raw(t.ctc_f16)
    arch |> serialize_raw(t.dw_f16)
    arch |> serialize_raw(t.dw_off)
    arch |> serialize_raw(t.dec_slab)
    arch |> serialize_raw(t.jenc_w)
    arch |> serialize_raw(t.jenc_b)
    arch |> serialize_raw(t.q8)
    arch |> serialize_raw(t.kq_lane)
    arch |> serialize_raw(t.kq_repacked)
    arch |> serialize_raw(t.kq_fmt)
    arch |> serialize_raw(t.dev_backend)
    serialize_zap(arch, t.zap)
}

def private image_post_load(var t : GigaamModel) {
    t.tabs.twiddles <- build_dft_twiddles(t.n_fft)
}

let GIGAAM_KQ_TAG = "gigaam-kq"   //! the kq lane's image tag: its planes are repacked for the load's backend, so the box keys it like the q8 lane's

//! The lane tags of a Zapformer carrier's images start with it: a Zapformer image is never a v3 one (`#gigaam-zapformer`)
let GIGAAM_ZAP_PREFIX = "gigaam-zap-"
let private GIGAAM_ZAP_Q8_TAG = "{GIGAAM_ZAP_PREFIX}q8"     //! a Zapformer image's lane tags: the q8 lane's,
let private GIGAAM_ZAP_F16_TAG = "{GIGAAM_ZAP_PREFIX}f16"   //! ... the exact lane's
let private GIGAAM_ZAP_KQ_TAG = "{GIGAAM_ZAP_PREFIX}kq"     //! ... and the kq lane's

[init]
def private register_gigaam_image_tags {
    register_image_family_tag("gigaam-q8")
    register_image_family_tag("gigaam-f16", config_free = true)
    register_image_family_tag(GIGAAM_KQ_TAG)
    for (lane in ["gigaam-q8", "gigaam-f16", GIGAAM_KQ_TAG]) {
        register_tower_dev_tags(lane)
    }
    register_image_family_tag(GIGAAM_ZAP_Q8_TAG)
    register_image_family_tag(GIGAAM_ZAP_F16_TAG, config_free = true)
    register_image_family_tag(GIGAAM_ZAP_KQ_TAG)
    for (lane in [GIGAAM_ZAP_Q8_TAG, GIGAAM_ZAP_F16_TAG, GIGAAM_ZAP_KQ_TAG]) {
        register_tower_dev_tags(lane)
    }
}

//! Every lane tag a GigaAM image carries on the CPU home - the facade's route
def gigaam_image_tags() : array<string>
    => <- ["gigaam-f16", "gigaam-q8", GIGAAM_KQ_TAG, GIGAAM_ZAP_F16_TAG, GIGAAM_ZAP_Q8_TAG, GIGAAM_ZAP_KQ_TAG]

//! A lane tag of the q8 lane, v3's or the Zapformer's
def private gg_tag_q8(tag : string) : bool => tag == "gigaam-q8" || tag == GIGAAM_ZAP_Q8_TAG

//! A lane tag of the kq lane, v3's or the Zapformer's
def private gg_tag_kq(tag : string) : bool => tag == GIGAAM_KQ_TAG || tag == GIGAAM_ZAP_KQ_TAG

//! The model's encoder is the Zapformer (a v4 carrier)
def gigaam_is_zap(m : GigaamModel) : bool => m.zap.n_stack > 0l

//! The plane a GigaAM fill job lands in.
enum GigaamPlane {
    blob    //!< f32: the front convs, the norms and biases, the heads, and the block GEMMs and depthwise taps of a carrier that holds them in no f16
    wblob   //!< the carrier's f16 halfwords: the block GEMMs, the depthwise taps (permuted tap-major), an f16 CTC head
    q8      //!< the block GEMMs quantized to Q8_0 into ``qblob``, their scales at ``off / 32`` in ``qscales``; on the kq lane a Q8_0 GEMM's own blocks, moved exactly
    kq      //!< the kq lane's K-quant GEMMs: a tensor's superblocks transcoded into ``kq`` at the byte offset ``off``, its scales into ``ks`` at ``soff``
    rows    //!< a GPU staging's front convs into ``devrows`` - a discrete staging's v3 convs tap-major (`tower_rows_discrete`), a GPU staging's Zapformer convs as stored with their biases (`tower_front_rows_piece`): the slabs' source, never in an image
}

//! One tensor's place in a GigaAM plane - the plan the held staging and the streamed mint both replay.
struct GigaamFillJob {
    name : string
    plane : GigaamPlane
    off : int64           //!< the element offset in its plane; a ``kq`` job's byte offset in ``kq``
    n : int64
    conv_out : int64      //!< a conv weight's [out][in][k], permuted tap-major on the way in; 0 for none
    conv_in : int64
    conv_k : int64
    width : int64         //!< a GEMM's input width: the repack's row length
    fmt : int = -1        //!< a kq-lane GEMM's format (a `KqFmt` slot): a ``kq`` job's member, or `q8` for a Q8_0 GEMM moved exactly; -1 on the other lanes
    soff : int64          //!< a ``kq`` job's byte offset in ``ks``
    dec : bool            //!< the transducer decoder's slab (the plan's ``dec_wf``), no tensor of the file
}

//! One carrier's fill plan on one lane: every tensor's job and each plane's size - elements, or bytes for the kq planes - and
//! on the kq lane the block GEMMs' seats (`TOWER_SEAT_WORDS` words each, in layout order).
struct GigaamPlan {
    jobs : array<GigaamFillJob>
    blob_n : int64
    wblob_n : int64
    rows_n : int64
    q8_n : int64
    kq_n : int64
    ks_n : int64
    seats : array<int64>
    @exact_size dec_wf : array<float>   //!< the transducer decoder's slab, baked once at staging (`gg_bake_decoder`)
}

//! The mint-side carrier: ``e`` holds the scalars the meta blob carries, the arrays beside it the plane bytes. The mel planes
//! are always held; a weight plane is held only where `stage_gigaam_model` was asked to hold them, and the mint streams each
//! weight plane its array leaves empty off ``src``, one tensor at a time, per ``plan``.
struct GigaamStaging {
    e : GigaamModel = GigaamModel()
    @exact_size filters : array<float>
    @exact_size window : array<float>
    @exact_size blob : array<float>
    @exact_size wblob : array<uint16>
    @exact_size qblob : array<int8>
    @exact_size qscales : array<float>
    @exact_size kq : array<uint8>
    @exact_size ks : array<uint8>
    @exact_size gemm_seats : array<int64>   //!< the kq lane's seats, held through the mint: the plan writes them, the image carries them
    @exact_size rnnt_wh : array<uint16>     //!< the transducer decoder's halves, always held: baked at staging (`gg_bake_decoder`)
    @exact_size rnnt_jw : array<uint16>
    @exact_size dev : array<uint8>          //!< a GPU-flavored mint's device block (`TowerDevBuild`)
    @exact_size devplan : array<int64>      //!< ... and its plan
    @exact_size devrows : array<float>      //!< a GPU staging's front convs (`GigaamPlane.rows`): a discrete staging's v3 c0 then c2, the Zapformer's three with their biases (`zap_front_rows`); never in an image
    src : string
    plan : GigaamPlan = GigaamPlan()
}

def private serialize_image_meta(var arch : Archive; var st : GigaamStaging) {
    serialize_image_meta(arch, st.e)
}

def finalize(var st : GigaamStaging) {
    delete_staging(st)
}

[unused_argument(st)]
def private image_post_load(var st : GigaamStaging) {}

//! A block's ten GEMMs in their layout order, each as (input width, output rows).
def private gg_gemm_shapes(d, ff : int64) : array<int2> {
    return <- [int2(int(d), int(ff)), int2(int(ff), int(d)), int2(int(d), int(d)), int2(int(d), int(d)),
               int2(int(d), int(d)), int2(int(d), int(d)), int2(int(d), int(2l * d)), int2(int(d), int(d)),
               int2(int(d), int(ff)), int2(int(ff), int(d))]
}

//! a block's GEMM elements - the chains' stride a layer over the block GEMMs' record (`gigaam_layer_offsets`)
def gigaam_gemm_stride(d, ff : int64) : int64 => 4l * ff * d + 7l * d * d

//! a block's f32 rows: the norms and biases, and the depthwise taps where they are no f16 (`dw_in_aux`)
def private gg_aux_stride(d, ff, nk : int64; dw_in_aux : bool) : int64 => 22l * d + 2l * ff + (dw_in_aux ? nk * d : 0l)

//! Block `l`'s offsets on the FastConformer chains' record: the ten GEMMs index ``qblob`` on a q8 load, ``wblob`` where ``gemm_f16``,
//! ``blob`` otherwise, and on the kq lane a virtual layout `fc_gemm_seat_index` maps to the seats; the depthwise taps ``wblob``
//! where ``dw_f16`` and ``blob`` otherwise, everything else ``blob``; the conv LayerNorm rows sit in the BatchNorm slots, GigaAM's absent slots at -1.
def gigaam_layer_offsets(m : GigaamModel; l : int64) : CanaryLayerOffs {
    let d = m.d_model
    let ff = m.n_ff
    var a = m.aux_off + l * m.aux_stride
    var g = m.gemm_off + l * m.gemm_stride
    var r = CanaryLayerOffs(pos_w = -1l, bias_u = -1l, bias_v = -1l, bn_mean = -1l, bn_var = -1l)
    r.nf1_w = a; a += d
    r.nf1_b = a; a += d
    r.nat_w = a; a += d
    r.nat_b = a; a += d
    r.ncv_w = a; a += d
    r.ncv_b = a; a += d
    r.nf2_w = a; a += d
    r.nf2_b = a; a += d
    r.nout_w = a; a += d
    r.nout_b = a; a += d
    r.ff1a_b = a; a += ff
    r.ff1b_b = a; a += d
    r.q_b = a; a += d
    r.k_b = a; a += d
    r.v_b = a; a += d
    r.o_b = a; a += d
    r.pw1_b = a; a += 2l * d
    if (m.dw_f16) {
        r.dw_w = m.dw_off + l * m.conv_kernel * d
    } else {
        r.dw_w = a
        a += m.conv_kernel * d
    }
    r.dw_b = a; a += d
    r.bn_w = a; a += d
    r.bn_b = a; a += d
    r.pw2_b = a; a += d
    r.ff2a_b = a; a += ff
    r.ff2b_b = a
    r.ff1a_w = g; g += ff * d
    r.ff1b_w = g; g += d * ff
    r.q_w = g; g += d * d
    r.k_w = g; g += d * d
    r.v_w = g; g += d * d
    r.o_w = g; g += d * d
    r.pw1_w = g; g += 2l * d * d
    r.pw2_w = g; g += d * d
    r.ff2a_w = g; g += ff * d
    r.ff2b_w = g
    return r
}

//! a tensor's job in `plane` at `off`, its element count checked against the file
def private gg_job(var p : GigaamPlan; m : GGUFMeta; name : string; plane : GigaamPlane; off, n : int64) {
    gguf_expect_elems(m, name, n, GG_WHO)
    p.jobs |> push(GigaamFillJob(name = name, plane = plane, off = off, n = n))
}

//! a conv weight's job: [nout][cin][k] in the file, tap-major [nout][k][cin] in `plane` - ``blob`` widened, or ``wblob`` as the
//! carrier's halfwords
def private gg_conv_job(var p : GigaamPlan; m : GGUFMeta; name : string; plane : GigaamPlane; off, nout, cin, k : int64) {
    gguf_expect_elems(m, name, nout * cin * k, GG_WHO)
    p.jobs |> push(GigaamFillJob(name = name, plane = plane, off = off, n = nout * cin * k, conv_out = nout, conv_in = cin, conv_k = k))
}

//! Whether every block's depthwise taps are f16 - they then serve off ``wblob`` as the carrier's halfwords, else widened in
//! ``blob``. Refuses a carrier whose taps mix f16 with another element type, naming both tensors.
[arch(at="../ARCHITECTURE_MEDIA_ASR.md#gigaam-planes")]
def private gg_dw_f16(m : GGUFMeta; n_layer : int64) : bool {
    let first = "encoder.layers.0.conv.dw.weight"
    let f16 = gguf_tensor_type(m, first) == GGML_TYPE_F16
    for (l in range64(1l, n_layer)) {
        let name = "encoder.layers.{l}.conv.dw.weight"
        if ((gguf_tensor_type(m, name) == GGML_TYPE_F16) != f16) {
            panic("{GG_WHO}: the depthwise taps mix element types - '{name}' is {ggml_type_name(gguf_tensor_type(m, name))}, '{first}' is {ggml_type_name(gguf_tensor_type(m, first))}; one plane serves them")
        }
    }
    return f16
}

//! a v3 carrier's block GEMM tensor names, layer by layer in layout order
def private gg_v3_gemm_names(n_layer : int64) : array<string>
    => <- [for (i in range64(n_layer * FC_BLOCK_GEMMS)); "encoder.layers.{i / FC_BLOCK_GEMMS}.{GG_GEMM_NAMES[i % FC_BLOCK_GEMMS]}.weight"]

//! the carrier's encoder GEMM tensor names in layout order, the Zapformer's or v3's, read off its keys and tensor table
def private gg_gemm_names(m : GGUFMeta; b : array<uint8> | #) : array<string> {
    return <- zap_gemm_names(m, b) if (zap_carrier(m, b))
    return <- gg_v3_gemm_names(gg_count_layers(m))
}

//! every encoder GEMM's tensor name in `names` and its ggml type
def private gg_each_gemm(m : GGUFMeta; names : array<string>; blk : block<(name : string; gt : int) : void>) {
    for (name in names) {
        invoke(blk, name, gguf_tensor_type(m, name))
    }
}

//! the block GEMMs' kinds: a quantized one's name ("" where every GEMM is float), and the refusal a carrier mixing quantized
//! and float GEMMs earns ("" where it does not)
[arch(at="../ARCHITECTURE_MEDIA_ASR.md#gigaam-planes")]
def private gg_gemm_kinds(m : GGUFMeta; names : array<string>) : tuple<quant : string; why : string> {
    var quant = ""
    var flt = ""
    gg_each_gemm(m, names) $(name, gt) {
        if (gt == GGML_TYPE_F32 || gt == GGML_TYPE_F16 || gt == GGML_TYPE_BF16) {
            flt = name
        } else {
            quant = name
        }
    }
    let mixed = !empty(quant) && !empty(flt)
    let why = mixed ? "{GG_WHO}: the block GEMMs mix quantized and float tensors - '{quant}' is {ggml_type_name(gguf_tensor_type(m, quant))}, '{flt}' is {ggml_type_name(gguf_tensor_type(m, flt))}; one lane serves them - requantize the file" : ""
    return (quant = quant, why = why)
}

//! the carrier's block GEMMs are quantized - the kq lane's carrier; a mix of quantized and float GEMMs panics
def private gg_is_kq_carrier(m : GGUFMeta; names : array<string>) : bool {
    let kinds = gg_gemm_kinds(m, names)
    if (!empty(kinds.why)) {
        panic(kinds.why)
    }
    return !empty(kinds.quant)
}

//! the block layers the carrier holds, counted by their first GEMM - the lane peek's layer count, read with no hparams
def private gg_count_layers(m : GGUFMeta) : int64 {
    var n = 0l
    while (gguf_find_tensor(m, "encoder.layers.{n}.{GG_GEMM_NAMES[0]}.weight") >= 0) {
        n++
    }
    return n
}

[arch(at="../ARCHITECTURE_MEDIA_ASR.md#gigaam-planes")]
def private gg_gemm_plane(m : GGUFMeta; names : array<string>; q8, kq : bool) : GigaamPlane {
    return GigaamPlane.kq if (kq)
    return GigaamPlane.q8 if (q8)
    var first = ""
    var first_f16 = false
    gg_each_gemm(m, names) $(name, gt) {
        let f16 = gt == GGML_TYPE_F16
        if (empty(first)) {
            first = name
            first_f16 = f16
        } elif (f16 != first_f16) {
            panic("{GG_WHO}: the block GEMMs mix element types - '{name}' is {ggml_type_name(gt)}, '{first}' is {ggml_type_name(gguf_tensor_type(m, first))}; one plane serves them")
        }
    }
    return first_f16 ? GigaamPlane.wblob : GigaamPlane.blob
}

//! A block's ten GEMM tensors in their layout order (`gg_gemm_shapes`), by name under ``encoder.layers.<l>.``.
let private GG_GEMM_NAMES = fixed_array("ff1.linear1", "ff1.linear2", "attn.q", "attn.k", "attn.v", "attn.out", "conv.pw1", "conv.pw2",
                                        "ff2.linear1", "ff2.linear2")

//! The header fields the loader refuses a carrier on, as the GGUF spells them; `n_tokens` is the token table's length.
struct GigaamHparams {
    sample_rate : int64
    mel_center : bool
    attention : string
    conv_norm : string
    n_fft : int64
    win_length : int64
    d_model : int64
    n_head : int64
    head_dim : int64
    n_ff : int64
    subsampling : int64
    n_sub_ch : int64
    subs_kernel : int64
    conv_kernel : int64
    n_classes : int64
    n_vocab : int64
    blank_id : int64
    head : string
    tokenizer : string
    n_tokens : int64
    pred_layers : int64
}

//! Refuses a GGUF whose architecture is not gigaam.
def gigaam_check_arch(arch, path : string) {
    gigaam_expect(GG_WHO, arch == GIGAAM_ARCH, "'{path}' is a '{arch}' GGUF, not {GIGAAM_ARCH}")
}

//! Refuses a header the mel and the decoders do not take - the fields v3 and the Zapformer share; `pred_layers` is read on an
//! rnnt head alone.
def private gg_check_shared(h : GigaamHparams) {
    gigaam_expect(GG_WHO, h.sample_rate == AUDIO_SAMPLE_RATE, "the sample rate is not 16 kHz")
    gigaam_expect(GG_WHO, !h.mel_center, "a centered STFT is not the GigaAM front")
    gigaam_expect(GG_WHO, h.win_length == h.n_fft, "the window length differs from n_fft")
    gigaam_expect(GG_WHO, h.n_classes == h.n_vocab + 1l && h.blank_id == h.n_vocab, "the blank is not the class past the vocab")
    gigaam_expect(GG_WHO, h.head == "ctc" || h.head == "rnnt", "head type '{h.head}' is neither ctc nor rnnt")
    gigaam_expect(GG_WHO, h.tokenizer == "spm" || h.tokenizer == "charwise", "tokenizer type '{h.tokenizer}' is neither spm nor charwise")
    gigaam_expect(GG_WHO, h.n_tokens == h.n_vocab, "the token table has {h.n_tokens} entries, the vocab {h.n_vocab}")
    gigaam_expect(GG_WHO, h.head != "rnnt" || h.pred_layers == 1l, "the predictor has {h.pred_layers} layers - the GigaAM carriers ship one")
}

//! Refuses a header the served encoder and decoders do not take; `pred_layers` is read on an rnnt head alone.
def gigaam_check_hparams(h : GigaamHparams) {
    gg_check_shared(h)
    gigaam_expect(GG_WHO, h.attention == "rotary", "only rotary attention is served")
    gigaam_expect(GG_WHO, h.conv_norm == "layer_norm", "only the layer_norm conv module is served")
    gigaam_expect(GG_WHO, h.n_head * h.head_dim == h.d_model, "n_heads x head_dim is not d_model")
    gigaam_expect(GG_WHO, h.d_model % 32l == 0l, "d_model {h.d_model} is not a multiple of 32 - the Q8_0 blocks tile it")
    gigaam_expect(GG_WHO, h.head_dim % 2l == 0l, "head_dim {h.head_dim} is odd - the rotary pairs need an even head")
    gigaam_expect(GG_WHO, h.n_ff % 32l == 0l, "ff_dim {h.n_ff} is not a multiple of 32 - the Q8_0 blocks tile it")
    gigaam_expect(GG_WHO, h.subsampling == 4l, "the front is two stride-2 convs: subsampling 4 only")
    gigaam_expect(GG_WHO, h.n_sub_ch == h.d_model, "the front has no projection: its channels must be d_model")
    gigaam_expect(GG_WHO, h.subs_kernel % 2l == 1l && h.conv_kernel % 2l == 1l, "even conv kernels have no centered pad")
}

//! the header fields v3 and the Zapformer share, the vocab read into ``e``
def private gg_shared_hparams(m : GGUFMeta; b : array<uint8> | #; var e : GigaamModel) : GigaamHparams {
    e.vocab <- gguf_str_array(m, b, "tokenizer.ggml.tokens")
    let head = gguf_str(m, b, "gigaam.head_type")
    return GigaamHparams(
        sample_rate = gguf_int(m, b, "gigaam.sample_rate"), mel_center = gguf_bool_or(m, b, "gigaam.mel_center", false),
        n_fft = gguf_int(m, b, "gigaam.n_fft"), win_length = gguf_int(m, b, "gigaam.win_length"), d_model = gguf_int(m, b, "gigaam.d_model"),
        n_classes = gguf_int(m, b, "gigaam.num_classes"), n_vocab = gguf_int(m, b, "gigaam.vocab_size"), blank_id = gguf_int(m, b, "gigaam.blank_id"),
        head = head, tokenizer = gguf_str(m, b, "gigaam.tokenizer_type"), n_tokens = long_length(e.vocab),
        pred_layers = head == "rnnt" ? gguf_int(m, b, "gigaam.pred_layers") : 1l)
}

//! the shared fields of a checked header into the served model
def private gg_set_shared(m : GGUFMeta; b : array<uint8> | #; h : GigaamHparams; var e : GigaamModel) {
    e.n_mel = gguf_int(m, b, "gigaam.n_mels")
    e.n_fft = h.n_fft
    e.hop = gguf_int(m, b, "gigaam.hop_length")
    e.d_model = h.d_model
    e.rope_base = gguf_f32(m, b, "gigaam.rope_base")
    e.frame_cs = gguf_int(m, b, "gigaam.frame_dur_cs")
    e.n_classes = h.n_classes
    e.n_vocab = h.n_vocab
    e.blank_id = int(h.blank_id)
    e.head = h.head == "ctc" ? GigaamHead.ctc : GigaamHead.rnnt
    e.spm = h.tokenizer == "spm"
    if (e.head == GigaamHead.rnnt) {
        e.pred_dim = gguf_int(m, b, "gigaam.pred_hidden")
        e.pred_layers = h.pred_layers
        e.joint_dim = gguf_int(m, b, "gigaam.joint_hidden")
    }
}

def private gg_read_hparams(m : GGUFMeta; b : array<uint8> | #; var e : GigaamModel) {
    var h = gg_shared_hparams(m, b, e)
    h.attention = gguf_str(m, b, "gigaam.self_attention_model")
    h.conv_norm = gguf_str(m, b, "gigaam.conv_norm_type")
    h.n_head = gguf_int(m, b, "gigaam.n_heads")
    h.head_dim = gguf_int(m, b, "gigaam.head_dim")
    h.n_ff = gguf_int(m, b, "gigaam.ff_dim")
    h.subsampling = gguf_int(m, b, "gigaam.subsampling_factor")
    h.n_sub_ch = gguf_int(m, b, "gigaam.subsampling_channels")
    h.subs_kernel = gguf_int(m, b, "gigaam.subs_kernel")
    h.conv_kernel = gguf_int(m, b, "gigaam.conv_kernel")
    gigaam_check_hparams(h)
    gg_set_shared(m, b, h, e)
    e.n_layer = gguf_int(m, b, "gigaam.n_layers")
    e.n_head = h.n_head
    e.head_dim = h.head_dim
    e.n_ff = h.n_ff
    e.n_sub_ch = h.n_sub_ch
    e.subs_kernel = h.subs_kernel
    e.conv_kernel = h.conv_kernel
}

//! a Zapformer carrier's header: the shared fields checked, the encoder's record off its `gigaam.zap.*` keys
def private gg_read_zap_hparams(m : GGUFMeta; b : array<uint8> | #; var e : GigaamModel) {
    let h = gg_shared_hparams(m, b, e)
    gg_check_shared(h)
    gg_set_shared(m, b, h, e)
    e.zap = zap_read(m, b, e.d_model, e.n_mel, e.rope_base)
    e.n_layer = zap_layers(e.zap)
    e.lang_codes <- zap_lang_codes(m, b)
}

//! Every weight tensor's job on the lane, its offset set in ``e``: the f32 plane the front convs (a discrete staging's in ``devrows``),
//! the blocks' aux rows, the block GEMMs where no other plane takes them, the head; the halfword plane the f16 block GEMMs, the
//! f16 depthwise taps, an f16 CTC head's padded rows.
[arch(at="../ARCHITECTURE_MEDIA_ASR.md#gigaam-planes")]
def private gg_plan(m : GGUFMeta; var e : GigaamModel; q8, kq : bool) : GigaamPlan {
    var p = GigaamPlan()
    let d = e.d_model
    let ff = e.n_ff
    let nk = e.conv_kernel
    let ks = e.subs_kernel
    let nch = e.n_sub_ch
    let gplane = gg_gemm_plane(m, gg_v3_gemm_names(e.n_layer), q8, kq)
    e.gemm_f16 = gplane == GigaamPlane.wblob
    e.dw_f16 = gg_dw_f16(m, e.n_layer)
    var ao = 0l
    var ro = 0l
    let fr = tower_rows_discrete() ? GigaamPlane.rows : GigaamPlane.blob
    let c0_at = fr == GigaamPlane.rows ? gigaam_take(ro, nch * ks * e.n_mel) : gigaam_take(ao, nch * ks * e.n_mel)
    e.c0_w = fr == GigaamPlane.rows ? -1l : c0_at
    e.c0_b = gigaam_take(ao, nch)
    let c2_at = fr == GigaamPlane.rows ? gigaam_take(ro, d * ks * nch) : gigaam_take(ao, d * ks * nch)
    e.c2_w = fr == GigaamPlane.rows ? -1l : c2_at
    e.c2_b = gigaam_take(ao, d)
    e.aux_stride = gg_aux_stride(d, ff, nk, !e.dw_f16)
    e.aux_off = gigaam_take(ao, e.n_layer * e.aux_stride)
    e.gemm_stride = gigaam_gemm_stride(d, ff)
    let gemm_n = e.n_layer * e.gemm_stride
    e.gemm_off = gplane == GigaamPlane.blob ? gigaam_take(ao, gemm_n) : 0l
    var hw = gplane == GigaamPlane.wblob ? gemm_n : 0l
    e.dw_off = e.dw_f16 ? gigaam_take(hw, e.n_layer * nk * d) : 0l
    gg_head_offsets(m, e, ao, hw)
    p.blob_n = ao
    p.wblob_n = hw
    p.rows_n = ro
    p.q8_n = gplane == GigaamPlane.q8 ? gemm_n : 0l
    let fb = GigaamPlane.blob
    gg_conv_job(p, m, "encoder.pre.conv.0.weight", fr, c0_at, nch, e.n_mel, ks)
    gg_job(p, m, "encoder.pre.conv.0.bias", fb, e.c0_b, nch)
    gg_conv_job(p, m, "encoder.pre.conv.2.weight", fr, c2_at, d, nch, ks)
    gg_job(p, m, "encoder.pre.conv.2.bias", fb, e.c2_b, d)
    let shapes <- gg_gemm_shapes(d, ff)
    var cur = TowerKqCursor()
    for (l in range64(e.n_layer)) {
        let lo = gigaam_layer_offsets(e, l)
        let lp = "encoder.layers.{l}."
        gg_job(p, m, "{lp}norm_ff1.weight", fb, lo.nf1_w, d)
        gg_job(p, m, "{lp}norm_ff1.bias", fb, lo.nf1_b, d)
        gg_job(p, m, "{lp}norm_attn.weight", fb, lo.nat_w, d)
        gg_job(p, m, "{lp}norm_attn.bias", fb, lo.nat_b, d)
        gg_job(p, m, "{lp}norm_conv.weight", fb, lo.ncv_w, d)
        gg_job(p, m, "{lp}norm_conv.bias", fb, lo.ncv_b, d)
        gg_job(p, m, "{lp}norm_ff2.weight", fb, lo.nf2_w, d)
        gg_job(p, m, "{lp}norm_ff2.bias", fb, lo.nf2_b, d)
        gg_job(p, m, "{lp}norm_out.weight", fb, lo.nout_w, d)
        gg_job(p, m, "{lp}norm_out.bias", fb, lo.nout_b, d)
        gg_job(p, m, "{lp}ff1.linear1.bias", fb, lo.ff1a_b, ff)
        gg_job(p, m, "{lp}ff1.linear2.bias", fb, lo.ff1b_b, d)
        gg_job(p, m, "{lp}attn.q.bias", fb, lo.q_b, d)
        gg_job(p, m, "{lp}attn.k.bias", fb, lo.k_b, d)
        gg_job(p, m, "{lp}attn.v.bias", fb, lo.v_b, d)
        gg_job(p, m, "{lp}attn.out.bias", fb, lo.o_b, d)
        gg_job(p, m, "{lp}conv.pw1.bias", fb, lo.pw1_b, 2l * d)
        gg_conv_job(p, m, "{lp}conv.dw.weight", e.dw_f16 ? GigaamPlane.wblob : fb, lo.dw_w, 1l, d, nk)
        gg_job(p, m, "{lp}conv.dw.bias", fb, lo.dw_b, d)
        gg_job(p, m, "{lp}conv.ln.weight", fb, lo.bn_w, d)
        gg_job(p, m, "{lp}conv.ln.bias", fb, lo.bn_b, d)
        gg_job(p, m, "{lp}conv.pw2.bias", fb, lo.pw2_b, d)
        gg_job(p, m, "{lp}ff2.linear1.bias", fb, lo.ff2a_b, ff)
        gg_job(p, m, "{lp}ff2.linear2.bias", fb, lo.ff2b_b, d)
        let woffs = fixed_array(lo.ff1a_w, lo.ff1b_w, lo.q_w, lo.k_w, lo.v_w, lo.o_w, lo.pw1_w, lo.pw2_w, lo.ff2a_w, lo.ff2b_w)
        if (gplane == GigaamPlane.kq) {
            gg_kq_gemm_jobs(p, m, lp, shapes, cur)
            continue
        }
        for (g, s, wo in GG_GEMM_NAMES, shapes, woffs) {
            gg_job(p, m, "{lp}{g}.weight", gplane, wo, int64(s.x) * int64(s.y))
            p.jobs[length(p.jobs) - 1].width = int64(s.x)
        }
    }
    if (gplane == GigaamPlane.kq) {
        p.q8_n = cur.q8
        p.kq_n = cur.kq
        p.ks_n = cur.ks
        e.kq_fmt = tower_kq_lane_fmt(p.seats)
    }
    gg_head_jobs(p, m, e)
    return <- p
}

//! the head's offsets at the cursors: an f16 CTC head's padded rows in ``wblob`` at `hw`, an f32 one's and its bias in ``blob``
//! at `ao`; a transducer's decoder slab and joint encoder half in ``blob``
def private gg_head_offsets(m : GGUFMeta; var e : GigaamModel; var ao, hw : int64&) {
    let d = e.d_model
    let nc = e.n_classes
    if (e.head == GigaamHead.ctc) {
        e.ctc_f16 = gguf_tensor_type(m, "head.ctc.weight") == GGML_TYPE_F16
        e.ctc_w = e.ctc_f16 ? gigaam_take(hw, round_up(nc, GIGAAM_CTC_ROW_TILE) * d) : gigaam_take(ao, nc * d)
        e.ctc_b = gigaam_take(ao, nc)
    } else {
        let dec = rnnt_dev_layout(e.pred_layers, e.pred_dim, e.joint_dim, nc, nc)
        e.dec_slab = gigaam_take(ao, dec.wf_floats)
        e.jenc_w = gigaam_take(ao, e.joint_dim * d)
        e.jenc_b = e.dec_slab + dec.jeb
    }
}

//! the head's jobs at the offsets `gg_head_offsets` laid
def private gg_head_jobs(var p : GigaamPlan; m : GGUFMeta; e : GigaamModel) {
    let d = e.d_model
    let nc = e.n_classes
    let fb = GigaamPlane.blob
    if (e.head == GigaamHead.ctc) {
        gg_job(p, m, "head.ctc.weight", e.ctc_f16 ? GigaamPlane.wblob : fb, e.ctc_w, nc * d)
        gg_job(p, m, "head.ctc.bias", fb, e.ctc_b, nc)
    } else {
        p.jobs |> push(GigaamFillJob(plane = fb, off = e.dec_slab, n = rnnt_dev_layout(e.pred_layers, e.pred_dim, e.joint_dim, nc, nc).wf_floats, dec = true))
        gg_job(p, m, "joint.enc.weight", fb, e.jenc_w, e.joint_dim * d)
    }
}

//! A Zapformer carrier's jobs on the lane, its offsets set in ``e``: the encoder's f32 rows and tap-major depthwise taps in
//! ``blob``, its GEMMs in the lane's plane in seat order (`zap_tensors`), the head as v3's; the carrier's RoPE tables are
//! not read (`#gigaam-zap-rope`).
[arch(at="../ARCHITECTURE_MEDIA_ZAPFORMER.md#gigaam-zapformer")]
def private gg_zap_plan(m : GGUFMeta; var e : GigaamModel; q8, kq : bool) : GigaamPlan {
    var p = GigaamPlan()
    var ao = 0l
    e.zap.front_on_rows = tower_front_rows_piece()
    let gemm_n = zap_layout(e.zap, ao)
    var ts <- zap_tensors(e.zap)
    let names <- [for (t in ts); t.name; where t.kind == ZapTensorKind.gemm]
    let gplane = gg_gemm_plane(m, names, q8, kq)
    e.gemm_f16 = gplane == GigaamPlane.wblob
    e.zap.gemm_base = gplane == GigaamPlane.blob ? gigaam_take(ao, gemm_n) : 0l
    var hw = gplane == GigaamPlane.wblob ? gemm_n : 0l
    gg_head_offsets(m, e, ao, hw)
    p.blob_n = ao
    p.wblob_n = hw
    p.rows_n = e.zap.front_on_rows ? zap_front_rows_n(e.zap) : 0l
    p.q8_n = gplane == GigaamPlane.q8 ? gemm_n : 0l
    var cur = TowerKqCursor()
    for (t in ts) {
        if (t.kind == ZapTensorKind.rows) {
            gg_job(p, m, t.name, GigaamPlane.blob, t.off, t.n)
        } elif (t.kind == ZapTensorKind.front_rows) {
            gg_job(p, m, t.name, GigaamPlane.rows, t.off, t.n)
        } elif (t.kind == ZapTensorKind.taps) {
            gg_conv_job(p, m, t.name, GigaamPlane.blob, t.off, 1l, t.width, t.taps)
        } elif (gplane == GigaamPlane.kq) {
            gigaam_expect(GG_WHO, long_length(p.seats) == t.seat * TOWER_SEAT_WORDS, "'{t.name}' takes seat {t.seat} out of the seats' order")
            gg_kq_job(p, m, t.name, t.width, t.n, cur)
        } else {
            gg_job(p, m, t.name, gplane, e.zap.gemm_base + t.off, t.n)
            p.jobs[length(p.jobs) - 1].width = t.width
        }
    }
    if (gplane == GigaamPlane.kq) {
        p.q8_n = cur.q8
        p.kq_n = cur.kq
        p.ks_n = cur.ks
        e.kq_fmt = tower_kq_lane_fmt(p.seats)
    }
    gg_head_jobs(p, m, e)
    delete ts
    return <- p
}

//! a block's ten kq-lane GEMM jobs and their seat words, each GEMM at the cursor its format takes (Q8_0 elements, or K-quant quant and scale bytes), advancing it
[arch(at="../ARCHITECTURE_MEDIA_ASR.md#gigaam-planes")]
def private gg_kq_gemm_jobs(var p : GigaamPlan; m : GGUFMeta; lp : string; shapes : array<int2>; var cur : TowerKqCursor) {
    var qkv_q8 = fixed_array(false, false, false)
    for (g, s, i in GG_GEMM_NAMES, shapes, count()) {
        let width = int64(s.x)
        let f = gg_kq_job(p, m, "{lp}{g}.weight", width, width * int64(s.y), cur)
        if (i >= 2 && i <= 4) {
            qkv_q8[i - 2] = f == KqFmt.q8
        }
    }
    if (qkv_q8[0] != qkv_q8[1] || qkv_q8[0] != qkv_q8[2]) {
        panic("{GG_WHO}: '{lp}attn.q', '{lp}attn.k' and '{lp}attn.v' mix Q8_0 with a K-quant format - q and k read one activation image (v too, off the rotary form), so the lane holds the three to one class; pin a lane (set_gigaam_q8) to dequantize them")
    }
}

//! a kq-lane GEMM's job and its seat words, at the cursor its format takes (Q8_0 elements, or K-quant quant and scale bytes),
//! advancing it; answers the format
def private gg_kq_job(var p : GigaamPlan; m : GGUFMeta; name : string; width, n : int64; var cur : TowerKqCursor) : KqFmt {
    gguf_expect_elems(m, name, n, GG_WHO)
    let f = tower_kq_seat_fmt(m, name, width, false, GG_WHO, "set_gigaam_q8")
    let seat = tower_kq_seat_take(cur, f, n)
    p.jobs |> push(GigaamFillJob(name = name, plane = f == KqFmt.q8 ? GigaamPlane.q8 : GigaamPlane.kq, off = seat.qoff, n = n, width = width, fmt = int(f), soff = seat.soff))
    p.seats |> push_from([int64(int(f)), seat.qoff, seat.soff])
    return f
}

//! one job's tensor into its plane's array at `at` (a K-quant job's scales at `scale_at`), every quantized region repacked where `rep`
[mint_only(root = true, description = "this mints one GigaAM fill job's tensor into its plane")]
def private gg_fill(m : GGUFMeta; b : array<uint8> | #; j : GigaamFillJob; at, scale_at : int64; rep : GgRepack; var blob : array<float>;
                    var wblob : array<uint16>; var qblob : array<int8>; var qscales : array<float>; var kq, ks : array<uint8>;
                    var rows : array<float>; @scratch var wscratch : array<float>) {
    if (j.plane == GigaamPlane.wblob && j.conv_out != 0l) {
        gg_conv_f16_tap_major(m, b, j, wblob, at)
    } elif (j.plane == GigaamPlane.wblob) {
        gg_stream_f16(m, b, j.name) $(p, nbytes) {
            unsafe {
                memcpy(addr(wblob[at]), p, int64(nbytes))
            }
        }
    } elif (j.plane == GigaamPlane.kq || (j.plane == GigaamPlane.q8 && j.fmt >= 0)) {
        let seat = TowerGemmSeat(fmt = kq_fmt_of_slot(j.fmt), qoff = at, soff = j.plane == GigaamPlane.kq ? scale_at : at / KQ_B32_ELEMS)
        tower_kq_seat_fill(m, b, j.name, seat, j.width, j.n, rep.q8, rep.kq, qblob, qscales, kq, ks, wscratch, GG_WHO)
    } elif (j.plane == GigaamPlane.q8) {
        tower_read_gemm_q8_laid(m, b, j.name, qblob, qscales, wscratch, at, j.width, j.n, rep.q8, GG_WHO)
    } elif (j.plane == GigaamPlane.rows && j.conv_out != 0l) {
        tower_read_conv_tap_major(m, b, j.name, rows, at, j.conv_out, j.conv_in, j.conv_k, GIGAAM_ARCH)
    } elif (j.plane == GigaamPlane.rows) {
        gguf_read_tensor_f32(m, b, j.name, rows, at, j.n)
    } elif (j.conv_out != 0l) {
        tower_read_conv_tap_major(m, b, j.name, blob, at, j.conv_out, j.conv_in, j.conv_k, GIGAAM_ARCH)
    } else {
        gguf_read_tensor_f32(m, b, j.name, blob, at, j.n)
    }
}

//! an f16 conv weight's halfwords off the mapping into `dst` at `at`, permuted tap-major ([nout][k][cin] from the file's
//! [nout][cin][k]): the bits moved, none converted
def private gg_conv_f16_tap_major(m : GGUFMeta; b : array<uint8> | #; j : GigaamFillJob; var dst : array<uint16>; at : int64) {
    var inscope raw : array<uint16>
    gg_stream_f16(m, b, j.name) $(p, nbytes) {
        raw |> resize(int64(nbytes / 2ul))
        unsafe {
            memcpy(addr(raw[0]), p, int64(nbytes))
        }
    }
    gigaam_expect(GG_WHO, long_length(raw) == j.n, "'{j.name}' holds {length(raw)} halfwords, the plan {j.n}")
    repack_conv_out_tap_in(raw, dst, at, j.conv_out, j.conv_in, j.conv_k)
}

//! an f16 tensor's bytes handed to `sink` straight off the mapping
def private gg_stream_f16(m : GGUFMeta; b : array<uint8> | #; name : string; sink : block<(p : void?; nbytes : uint64) : void>) {
    let ti = gguf_find_tensor(m, name)
    gigaam_expect(GG_WHO, ti >= 0 && m.tensors[ti].ggml_type == GGML_TYPE_F16, "'{name}' is not an f16 tensor of the carrier")
    gguf_stream_tensor_raw(m, b, ti, sink)
}

//! a job's span in its plane's image section: the byte offset and byte count of its quants, or with `scales` of its scales
def private gg_job_span(j : GigaamFillJob; scales : bool) : tuple<off : int64; bytes : int64> {
    return (off = j.off * 4l, bytes = j.n * 4l) if (j.plane == GigaamPlane.blob)
    return (off = j.off * 2l, bytes = j.n * 2l) if (j.plane == GigaamPlane.wblob)
    if (j.plane == GigaamPlane.kq) {
        let f = kq_fmt_of_slot(j.fmt)
        let nsb = j.n / kq_elems(f)
        return scales ? (off = j.soff, bytes = nsb * kq_ssb(f)) : (off = j.off, bytes = nsb * kq_qsb(f))
    }
    return scales ? (off = (j.off / KQ_B32_ELEMS) * 4l, bytes = (j.n / KQ_B32_ELEMS) * 4l) : (off = j.off, bytes = j.n)
}

//! a plane's image section's byte count - the quants', or with `scales` the scales'
def private gg_plane_total(plan : GigaamPlan; plane : GigaamPlane; scales : bool) : int64 {
    return plan.blob_n * 4l if (plane == GigaamPlane.blob)
    return plan.wblob_n * 2l if (plane == GigaamPlane.wblob)
    return (scales ? plan.ks_n : plan.kq_n) if (plane == GigaamPlane.kq)
    return scales ? (plan.q8_n / KQ_B32_ELEMS) * 4l : plan.q8_n
}

//! One weight plane of the streamed mint as section `name`: its jobs' tensors in offset order, each read off the mapping into
//! scratch and appended, a span no job fills - a gap or the plane's tail - written as zeros; `scales` writes a quantized
//! plane's scales in place of its quants.
[arch(at="../ARCHITECTURE_MEDIA_ASR.md#gigaam-planes")]
def private gg_stream_plane(m : GGUFMeta; b : array<uint8> | #; plan : GigaamPlan; plane : GigaamPlane; scales : bool; rep : GgRepack;
                            var w : ImgWriter; var sections : array<ImgSection>; name : string) : bool {
    let at = w_page(w)
    var mine <- [for (j in plan.jobs); j; where j.plane == plane]
    mine |> sort() <| cmp_by(_.off)   // the scale offsets grow with the quant offsets, so one order serves both sections
    var @scratch @exact_size f32s : array<float>
    var @scratch @exact_size halves : array<uint16>
    var @scratch @exact_size q8s : array<int8>
    var @scratch @exact_size qss : array<float>
    var @scratch @exact_size kqs : array<uint8>
    var @scratch @exact_size kss : array<uint8>
    var @scratch @exact_size wscratch : array<float>
    var cur = 0l
    for (j in mine) {
        let span = gg_job_span(j, scales)
        if (span.off > cur) {
            w_zeros(w, uint64(span.off - cur))
        }
        cur = span.off + span.bytes
        if (j.dec) {
            unsafe {
                w_append(w, addr<void?>(plan.dec_wf[0]), uint64(span.bytes))
            }
            continue
        }
        if (plane == GigaamPlane.wblob && j.conv_out == 0l) {
            gg_stream_f16(m, b, j.name) $(p, nbytes) {
                w_append(w, p, nbytes)
            }
            continue
        }
        if (plane == GigaamPlane.wblob) {
            ensure_length(halves, j.n)
        } elif (plane == GigaamPlane.blob) {
            ensure_length(f32s, j.n)
        } elif (plane == GigaamPlane.kq) {
            ensure_length(kqs, gg_job_span(j, false).bytes)
            ensure_length(kss, gg_job_span(j, true).bytes)
        } else {
            ensure_length(q8s, j.n)
            ensure_length(qss, j.n / KQ_B32_ELEMS)
        }
        gg_fill(m, b, j, 0l, 0l, rep, f32s, halves, q8s, qss, kqs, kss, f32s, wscratch)
        unsafe {
            if (plane == GigaamPlane.wblob) {
                w_append(w, addr<void?>(halves[0]), uint64(span.bytes))
            } elif (plane == GigaamPlane.blob) {
                w_append(w, addr<void?>(f32s[0]), uint64(span.bytes))
            } elif (plane == GigaamPlane.kq && scales) {
                w_append(w, addr<void?>(kss[0]), uint64(span.bytes))
            } elif (plane == GigaamPlane.kq) {
                w_append(w, addr<void?>(kqs[0]), uint64(span.bytes))
            } elif (scales) {
                w_append(w, addr<void?>(qss[0]), uint64(span.bytes))
            } else {
                w_append(w, addr<void?>(q8s[0]), uint64(span.bytes))
            }
        }
    }
    let total = gg_plane_total(plan, plane, scales)
    if (total > cur) {
        w_zeros(w, uint64(total - cur))
    }
    delete mine
    delete f32s
    delete halves
    delete q8s
    delete qss
    delete kqs
    delete kss
    delete wscratch
    sections |> push(ImgSection(name = name, off = at, bytes = w.cur - at))
    return w.ok
}

//! The GGUF reader of a v3 carrier, a Zapformer one refused by name: scalars, mel planes and fill plan; a quantized carrier takes the kq
//! lane unless a lane is `pinned`, where `q8` names it. `hold` reads every weight plane into the staging too (a control that edits a
//! plane before the mint; the carrier widened in RAM), else the mint streams them one tensor at a time.
[mint_only(root = true, description = "this mints the GigaAM model staging off its gguf")]
def stage_gigaam_model(path : string; q8 : bool = false; hold : bool = false; pinned : bool = false) : GigaamStaging
    => <- gg_stage(path, q8, hold, pinned, false)

//! `stage_gigaam_model` of a Zapformer carrier (GigaAM-v4, `#gigaam-zapformer`); a v3 carrier is refused by name.
[mint_only(root = true, description = "this mints the GigaAM Zapformer model staging off its gguf")]
def stage_gigaam_zap_model(path : string; q8 : bool = false; hold : bool = false; pinned : bool = false) : GigaamStaging
    => <- gg_stage(path, q8, hold, pinned, true)

//! refuses a carrier whose encoder is not the one the staging reads: `zap` the Zapformer's, else v3's Conformer
def private gg_expect_encoder(m : GGUFMeta; b : array<uint8> | #; path : string; zap : bool) {
    let is_zap = zap_carrier(m, b)
    gigaam_expect(GG_WHO, is_zap == zap, is_zap
        ? "'{path}' is a Zapformer carrier (gigaam.encoder_type = {ZAP_ENCODER}, GigaAM-v4) - the Conformer staging does not read it; stage_gigaam_zap_model does, and load_gigaam_model picks the encoder itself"
        : "'{path}' is a Conformer carrier (no gigaam.encoder_type = {ZAP_ENCODER}, GigaAM v3) - the Zapformer staging does not read it; stage_gigaam_model does, and load_gigaam_model picks the encoder itself")
}

[arch(at="../ARCHITECTURE_MEDIA_ASR.md#gigaam-planes"), mint_only(root = true, description = "this mints the GigaAM model staging off its gguf")]
def private gg_stage(path : string; q8, hold, pinned, zap : bool) : GigaamStaging {
    var st = GigaamStaging(src = path)
    let f = fopen(path, "rb")
    if (f == null) {
        panic("{GG_WHO}: cannot open model '{path}'")
    }
    if (hold) {
        refuse_staged_source_past_cap(path, GG_WHO, "stage it without `hold` - the mint streams its planes")
    }
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        gigaam_check_arch(gguf_str_or(m, bytes, "general.architecture", ""), path)
        gg_expect_encoder(m, bytes, path, zap)
        if (zap) {
            gg_read_zap_hparams(m, bytes, st.e)
        } else {
            gg_read_hparams(m, bytes, st.e)
        }
        st.e.kq_lane = !pinned && gg_is_kq_carrier(m, gg_gemm_names(m, bytes))
        st.e.q8 = q8 && !st.e.kq_lane
        let n_bins = st.e.n_fft / 2l + 1l
        st.filters |> reserve(st.e.n_mel * n_bins)
        st.filters |> resize(st.e.n_mel * n_bins)
        gguf_expect_elems(m, "preprocessor.fb", st.e.n_mel * n_bins, GG_WHO)
        gguf_read_tensor_f32(m, bytes, "preprocessor.fb", st.filters, 0l, st.e.n_mel * n_bins)
        st.window |> reserve(st.e.n_fft)
        st.window |> resize(st.e.n_fft)
        gguf_expect_elems(m, "preprocessor.window", st.e.n_fft, GG_WHO)
        gguf_read_tensor_f32(m, bytes, "preprocessor.window", st.window, 0l, st.e.n_fft)
        st.plan <- zap ? gg_zap_plan(m, st.e, st.e.q8, st.e.kq_lane) : gg_plan(m, st.e, st.e.q8, st.e.kq_lane)
        st.gemm_seats := st.plan.seats
        if (st.e.head != GigaamHead.ctc) {
            gg_bake_decoder(m, bytes, st)
        }
        if (hold) {
            gg_hold_planes(m, bytes, st)
        }
    }
    fclose(f)
    st.e.tabs.twiddles <- build_dft_twiddles(st.e.n_fft)
    return <- st
}

//! The transducer decoder in the image's form (`rnnt_bake`): the carrier's f32 tensors read into scratch under a net of their own
//! offsets - torch gate order, two bias rows - then the halves into the staging and the slab into the plan
[cold_path, arch(at = "../ARCHITECTURE_MEDIA_ASR.md#rnnt-decode-step"), mint_only(description = "this converts GigaAM's transducer decoder into the image's form")]
def private gg_bake_decoder(m : GGUFMeta; b : array<uint8> | #; var st : GigaamStaging) {
    let pd = st.e.pred_dim
    let jd = st.e.joint_dim
    let nc = st.e.n_classes
    var net = RnntNet(n_layers = st.e.pred_layers, pred_dim = pd, joint_dim = jd, n_tokens = nc, torch_gates = true, two_biases = true)
    gigaam_expect(GG_WHO, net.n_layers == 1l, "the carrier names one predictor layer (decoder.lstm.0), the header {net.n_layers}")
    var at = 0l
    net.embed = gigaam_take(at, nc * pd)
    net.lstm_ih[0] = gigaam_take(at, 4l * pd * pd)
    net.lstm_hh[0] = gigaam_take(at, 4l * pd * pd)
    net.lstm_b[0] = gigaam_take(at, 4l * pd)
    net.lstm_b2[0] = gigaam_take(at, 4l * pd)
    net.joint_pred_w = gigaam_take(at, jd * pd)
    net.joint_pred_b = gigaam_take(at, jd)
    net.joint_net_w = gigaam_take(at, nc * jd)
    net.joint_net_b = gigaam_take(at, nc)
    let enc_b = gigaam_take(at, jd)
    var inscope raw : array<float>
    raw |> reserve_resize(at)
    for (name, off, n in fixed_array("decoder.embed.weight", "decoder.lstm.0.w_ih", "decoder.lstm.0.w_hh", "decoder.lstm.0.b_ih", "decoder.lstm.0.b_hh",
            "joint.pred.weight", "joint.pred.bias", "joint.out.weight", "joint.out.bias", "joint.enc.bias"),
            fixed_array(net.embed, net.lstm_ih[0], net.lstm_hh[0], net.lstm_b[0], net.lstm_b2[0], net.joint_pred_w, net.joint_pred_b, net.joint_net_w, net.joint_net_b, enc_b),
            fixed_array(nc * pd, 4l * pd * pd, 4l * pd * pd, 4l * pd, 4l * pd, jd * pd, jd, nc * jd, nc, jd)) {
        gguf_expect_elems(m, name, n, GG_WHO)
        gguf_read_tensor_f32(m, b, name, raw, off, n)
    }
    unsafe {
        plane_bind(net.blob, addr<uint8 const?>(raw[0]), 0l, at * 4l)
    }
    var inscope baked <- rnnt_bake(net, enc_b)
    plane_release(net.blob)
    st.plan.dec_wf <- baked.wf
    st.rnnt_wh <- baked.wh
    st.rnnt_jw <- baked.jw
}

//! every weight plane of the plan read whole into the staging's arrays
def private gg_hold_planes(m : GGUFMeta; b : array<uint8> | #; var st : GigaamStaging) {
    let rep = gg_select_repack(st.e)
    st.blob |> reserve(st.plan.blob_n)
    st.blob |> resize(st.plan.blob_n)
    st.wblob |> reserve(st.plan.wblob_n)
    st.wblob |> resize(st.plan.wblob_n)
    st.qblob |> reserve(st.plan.q8_n)
    st.qblob |> resize(st.plan.q8_n)
    st.qscales |> reserve(st.plan.q8_n / KQ_B32_ELEMS)
    st.qscales |> resize(st.plan.q8_n / KQ_B32_ELEMS)
    st.kq |> reserve(st.plan.kq_n)
    st.kq |> resize(st.plan.kq_n)
    st.ks |> reserve(st.plan.ks_n)
    st.ks |> resize(st.plan.ks_n)
    st.devrows |> reserve_resize(st.plan.rows_n)
    var @scratch @exact_size wscratch : array<float>
    for (j in st.plan.jobs) {
        if (j.dec) {
            for (v, i in st.plan.dec_wf, count()) {
                st.blob[j.off + int64(i)] = v
            }
            continue
        }
        gg_fill(m, b, j, j.off, j.soff, rep, st.blob, st.wblob, st.qblob, st.qscales, st.kq, st.ks, st.devrows, wscratch)
    }
    delete wscratch
}

//! the fills' repack decisions: `q8` the Q8_0 regions for the load's backend, `kq` the K-quant members (`GgRepack`)
typedef GgRepack = tuple<q8 : bool; kq : bool>

//! whether the quantizing lanes repack for the load's backend - selected once here, with `e.kq_repacked` set beside, for every fill
def private gg_select_repack(var e : GigaamModel) : GgRepack {
    let rep = (e.q8 || e.kq_lane) && tower_repack_backend()
    e.kq_repacked = e.kq_lane && rep && kernel_backend_has_kq()
    return (q8 = rep, kq = e.kq_repacked)
}

//! The ``.dlim`` family tag of a weight lane: ``gigaam-kq`` for the kq lane, ``gigaam-q8``, or ``gigaam-f16`` for the exact lane;
//! with `zap` the Zapformer's, ``gigaam-zap-`` before the lane.
def gigaam_image_tag(q8 : bool; kq : bool = false; zap : bool = false) : string {
    let lane = kq ? "kq" : (q8 ? "q8" : "f16")
    return zap ? "{GIGAAM_ZAP_PREFIX}{lane}" : "gigaam-{lane}"
}

//! The tag the load of `path` serves: a prepared image's own; a carrier whose block GEMMs are quantized planes the kq lane's
//! unless a lane is `pinned`; else the lane `q8` names. A pinned lane refuses an image of another lane.
def gigaam_lane_tag(path : string; q8, pinned : bool) : string {
    if (path |> ends_with(".dlim")) {
        let tag = image_family_tag(path)
        let want = gigaam_image_tag(q8, false, tag |> starts_with(GIGAAM_ZAP_PREFIX))
        if (pinned && tag != want && !(tag |> starts_with("{want}-"))) {
            panic("{GG_WHO}: '{path}' is an image of the {tag} lane, and the load pins the {want} lane - load the source model, or that lane's image")
        }
        return image_tag_lane(tag)
    }
    var kq = false
    let zap = gigaam_path_is_zap(path)
    if (!pinned) {
        // the header read recovers a panic inside its block: the facts and the encoder reader's refusal come out, the refusals run after it
        var arch = ""
        var kinds = (quant = "", why = "")
        var refused = ""
        let read = gguf_header_read(path) $(m; bytes) {
            arch = gguf_str_or(m, bytes, "general.architecture", "")
            try {
                kinds = gg_gemm_kinds(m, gg_gemm_names(m, bytes))
            } recover {
                refused = this_context().last_exception
            }
        }
        if (!read) {
            panic("{GG_WHO}: cannot read model '{path}'")
        }
        gigaam_check_arch(arch, path)
        if (!empty(refused)) {
            panic(refused)
        }
        if (!empty(kinds.why)) {
            panic(kinds.why)
        }
        kq = !empty(kinds.quant)
    }
    return gigaam_image_tag(q8, kq, zap)
}

//! The carrier or image at `path` holds a Zapformer encoder: a `.dlim` by its lane tag, a GGUF by its `gigaam.encoder_type`.
def gigaam_path_is_zap(path : string) : bool {
    return image_family_tag(path) |> starts_with(GIGAAM_ZAP_PREFIX) if (path |> ends_with(".dlim"))
    var zap = false
    gguf_header_read(path) $(m; bytes) {
        zap = zap_carrier(m, bytes)
    }
    return zap
}

//! The kq lane's seat for every GEMM record of the device chains (`fc_gemm_records`) into the driver's reused `seats`, sized by
//! the driver to FC_GEMM_RECORDS a block on the kq lane (the empty rel record an empty q8 seat); answers the K-quant members'
//! format slots.
def gigaam_fc_record_seats(m : GigaamModel; var seats : array<TowerGemmSeat>) : uint {
    var kq_fmts = 0u
    assert(long_length(seats) == (m.kq_lane ? m.n_layer * FC_GEMM_RECORDS : 0l), "the driver sizes the record seats to the chain")
    for (l in range64(m.kq_lane ? m.n_layer : 0l)) {
        let recs = fc_gemm_records(gigaam_layer_offsets(m, l), m.d_model, m.n_ff)
        for (r, g in recs, count()) {
            let seat = r.rows > 0l ? tower_gemm_seat(m, r.woff) : TowerGemmSeat(fmt = KqFmt.q8, qoff = -1l, soff = -1l)
            if (seat.fmt != KqFmt.q8) {
                kq_fmts |= 1u << uint(int(seat.fmt))
            }
            seats[l * FC_GEMM_RECORDS + int64(g)] = seat
        }
    }
    return kq_fmts
}

//! The kq lane's members off a CPU image's seats, as `tower_kq_members_of` names them - the lane announce's words.
def gigaam_kq_members(m : GigaamModel) : string {
    var kq_fmts = 0u
    var has_q8 = false
    for (s in range64(length(m.gemm_seats) / TOWER_SEAT_WORDS)) {
        let fmt = int(m.gemm_seats[s * TOWER_SEAT_WORDS])
        if (fmt == int(KqFmt.q8)) {
            has_q8 = true
        } else {
            kq_fmts |= 1u << uint(fmt)
        }
    }
    return tower_kq_members_of(kq_fmts, has_q8)
}

//! The mint of a staging into `out` through `img` ("" builds the image in memory): a weight plane the staging holds is written
//! as held, one it leaves empty streams off ``st.src`` one tensor at a time. True only when the file was written.
[arch(at="../ARCHITECTURE_MEDIA_ASR.md#gigaam-planes")]
def private gg_mint(var st : GigaamStaging; var out : GigaamModel; img : string) : bool {
    let tag = tower_dev_tag(gigaam_image_tag(st.e.q8, st.e.kq_lane, gigaam_is_zap(st.e)), st.e.dev_backend)
    let rep = gg_select_repack(st.e)
    var plan : GigaamPlan
    plan := st.plan
    let cpu = st.e.dev_backend == TowerDev.none   // a GPU flavor's block GEMMs live in its device block alone
    let s_blob = empty(st.blob) && plan.blob_n > 0l
    let s_wblob = empty(st.wblob) && plan.wblob_n > 0l
    let s_q8 = cpu && empty(st.qblob) && plan.q8_n > 0l
    let s_kq = cpu && empty(st.kq) && plan.kq_n > 0l
    var extra = 0ul
    extra += s_blob ? section_bytes(gg_plane_total(plan, GigaamPlane.blob, false)) : 0ul
    extra += s_wblob ? section_bytes(gg_plane_total(plan, GigaamPlane.wblob, false)) : 0ul
    extra += s_q8 ? section_bytes(gg_plane_total(plan, GigaamPlane.q8, false)) + section_bytes(gg_plane_total(plan, GigaamPlane.q8, true)) : 0ul
    extra += s_kq ? section_bytes(plan.kq_n) + section_bytes(plan.ks_n) : 0ul
    let f = fopen(st.src, "rb")
    if (f == null) {
        panic("{GG_WHO}: cannot open model '{st.src}'")
    }
    var wrote = false
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        wrote = cache_via_image_staged_hooked(st, out, img, extra, tag, "q8") $(name : string; var w : ImgWriter; var sections : array<ImgSection>) {
            return gg_stream_plane(m, bytes, plan, GigaamPlane.blob, false, rep, w, sections, name) if (s_blob && name == "blob")
            return gg_stream_plane(m, bytes, plan, GigaamPlane.wblob, false, rep, w, sections, name) if (s_wblob && name == "wblob")
            return gg_stream_plane(m, bytes, plan, GigaamPlane.q8, false, rep, w, sections, name) if (s_q8 && name == "qblob")
            return gg_stream_plane(m, bytes, plan, GigaamPlane.q8, true, rep, w, sections, name) if (s_q8 && name == "qscales")
            return gg_stream_plane(m, bytes, plan, GigaamPlane.kq, false, rep, w, sections, name) if (s_kq && name == "kq")
            return gg_stream_plane(m, bytes, plan, GigaamPlane.kq, true, rep, w, sections, name) if (s_kq && name == "ks")
            return false
        }
    }
    fclose(f)
    delete plan
    return wrote
}

//! A GPU driver's GigaAM flavor (`#tower-dev-block`): the backend whose image it mints, whether its chain serves a carrier of
//! these hparams and lane (the staging's meta), and the bake that converts a CPU-form model into the driver's device block
[tower_flavor(family = "gigaam", model = "GigaamModel", lane = "model")]
struct GigaamFlavor {}

//! The device flavor a load of a carrier with meta `e` takes (`tower_dev_flavor`): the asked home's, or `none` - the CPU image -
//! where no GPU home is asked; a home its flavor picks whose encoder seat or device decode says no fails the load by name
def gigaam_dev_flavor(e : GigaamModel) : TowerDev {
    let dev = tower_dev_flavor(g_gigaam_flavor, e)
    return dev if (dev == TowerDev.none || (gigaam_gpu_serves() && rnnt_gpu_projects(RnntEnc())))
    tower_flavor_fails(dev, "gigaam", gigaam_gpu_serves() ? "its device decode does not take the RNNT head" : "its encoder seat does not serve")
    return TowerDev.none
}

//! the lane flags a lane's tag names, the head's form and the encoder - a source carrier's Zapformer record (`zap`, its stacks'
//! shape and language conditioning), else a Zapformer lane's one stack and no widths (a `.dlim`'s lane, whose image its home's
//! pick minted off the carrier) - the meta a flavor's `serves` reads before the staging exists
def private gg_lane_meta(lane : string; gemm_f16, ctc_f16 : bool; zap : GigaamZap = GigaamZap()) : GigaamModel {
    var e = GigaamModel(q8 = gg_tag_q8(lane), kq_lane = gg_tag_kq(lane), gemm_f16 = gemm_f16, ctc_f16 = ctc_f16, zap = zap)
    if (lane |> starts_with(GIGAAM_ZAP_PREFIX) && e.zap.n_stack == 0l) {
        e.zap.n_stack = 1l
    }
    return <- e
}

//! the Zapformer record of the carrier at `path` off its header (`zap_read`: the stacks' shape and the language conditioning);
//! no stack on a v3 carrier
def private gg_carrier_zap(path : string) : GigaamZap {
    var z = GigaamZap()
    gguf_header_read(path) $(m; bytes) {
        if (zap_carrier(m, bytes)) {
            z = zap_read(m, bytes, gguf_int(m, bytes, "gigaam.d_model"), gguf_int(m, bytes, "gigaam.n_mels"), gguf_f32(m, bytes, "gigaam.rope_base"))
        }
    }
    return z
}

//! The home a load of `path` on `lane` asks: a source file's flavor pick (`gigaam_dev_flavor`) on its encoder's record; a
//! `.dlim`'s registered driver (`tower_dlim_dev`) - for a Zapformer image only where that home's pick serves the Zapformer,
//! else the CPU's, whose image a source load of the carrier mints (`#gigaam-zapformer`)
def private gg_load_dev(path, lane : string; exact : bool) : TowerDev {
    if (!(path |> ends_with(".dlim"))) {
        return gigaam_dev_flavor(gg_lane_meta(lane, exact && gg_carrier_gemm_f16(path), gg_carrier_ctc_f16(path), gg_carrier_zap(path)))
    }
    return TowerDev.none if (lane |> starts_with(GIGAAM_ZAP_PREFIX) && tower_dev_flavor(g_gigaam_flavor, gg_lane_meta(lane, exact, false)) == TowerDev.none)
    return tower_dlim_dev(g_gigaam_flavor)
}

//! the carrier at `path` stores its CTC head F16 - rows every lane serves as the carrier's halfwords (`ctc_f16`)
def private gg_carrier_ctc_f16(path : string) : bool {
    var f16 = false
    gguf_header_read(path) $(m; _bytes) {
        f16 = gguf_find_tensor(m, "head.ctc.weight") >= 0 && gguf_tensor_type(m, "head.ctc.weight") == GGML_TYPE_F16
    }
    return f16
}

//! a loaded image's F16 CTC head on a GPU home: the home's halfword gate asked at the load, ahead of the first clip
def private gg_ctc_half_open(m : GigaamModel) {
    if (m.ctc_f16) {
        tower_dlim_half_open(m.dev_backend, "gigaam")
    }
}

//! every block GEMM of the carrier at `path` is F16 - the exact lane's halfword planes a GPU chain reads; a widened K-quant
//! carrier's exact lane is f32
def private gg_carrier_gemm_f16(path : string) : bool {
    var f16 = true
    let read = gguf_header_read(path) $(m; bytes) {
        gg_each_gemm(m, gg_gemm_names(m, bytes)) $(_name, gt) {
            f16 = f16 && gt == GGML_TYPE_F16
        }
    }
    return read && f16
}

//! the lane's block GEMMs sit in planes a GPU chain reads: the q8 image, the kq lane's own planes, or the exact lane's halfwords
def gigaam_gpu_lane_planes(e : GigaamModel) : bool => e.q8 || e.kq_lane || e.gemm_f16

//! A GPU-flavored model reached a CPU path at `stage`: the device seat declined what the load handed it, and the CPU never runs
//! that image (`#tower-dev-block`)
def private gg_cpu_refuse(m : GigaamModel; stage : string) => tower_cpu_refuse(m, GG_WHO, stage)

//! A GPU flavor's mint (`#tower-dev-block`): the planes the image serves as stored held off the source, the block GEMMs read once
//! into their source form (`TowerSrc`), the driver's bake writing its device block from both, then the image of the planes and
//! the block - no CPU-form model is built. True only where the FILE was written.
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block")]
def private gg_mint_gpu(var st : GigaamStaging; var out : GigaamModel; img : string; dev : TowerDev) : bool {
    var @exact_size q : array<int8>
    var @exact_size s16 : array<uint16>
    var @exact_size kq : array<uint8>
    var @exact_size ks : array<uint8>
    var @exact_size rows : array<float>
    with_tower_dev_staging(dev) {
        if (empty(st.blob)) {
            gg_hold_source(st, q, s16, kq, ks)
        } else {
            gg_take_held(st, q, s16, kq, ks)
        }
        gg_ctc_rows(st, rows)
        if (st.plan.rows_n > 0l) {   //! the front convs lead the rows their slabs are baked from, a Metal staging's f32 CTC head behind them
            st.devrows |> push_from(rows)
            delete rows
            rows <- st.devrows
        }
    }
    var inscope view <- gg_served_view(st)
    var inscope b : TowerDevBuild
    var src = TowerSrc()
    plane_view(src.q, q)
    plane_view(src.s16, s16)
    plane_view(src.kq, kq)
    plane_view(src.ks, ks)
    plane_view(src.rows, rows)
    if (!invoke(g_gigaam_flavor.bake, view, src, b)) {
        panic("{GG_WHO}: the {dev} driver could not bake the model - its chain declined a model the load handed it")
    }
    delete q
    delete s16
    delete kq
    delete ks
    delete rows
    st.e.dev_backend = dev
    st.dev <- b.blob
    st.devplan <- b.plan
    delete st.gemm_seats
    var wrote = false
    with_tower_dev_staging(dev) {
        wrote = gg_mint(st, out, img)
    }
    return wrote
}

//! A Metal staging's f32 CTC head (`tower_rows_piece_only`): its weights then bias, the blob's tail, moved into `rows` - the
//! head piece's source - and cut off the blob, `ctc_w` / `ctc_b` -1; every other staging keeps the head in the blob
def private gg_ctc_rows(var st : GigaamStaging; var rows : array<float>) {
    return if (!tower_rows_piece_only() || st.e.head != GigaamHead.ctc || st.e.ctc_f16)
    let nc = st.e.n_classes
    if (st.e.ctc_b != st.e.ctc_w + nc * st.e.d_model) {
        panic("{GG_WHO}: the f32 CTC head's bias does not follow its weights - the Metal staging cannot cut them into its piece")
    }
    tower_tail_rows_cut(st.blob, st.e.ctc_w, nc * st.e.d_model + nc, rows, "{GG_WHO} f32 CTC head")
    st.plan.blob_n = st.e.ctc_w
    st.e.ctc_w = -1l
    st.e.ctc_b = -1l
}

//! A GPU flavor's planes off the source: the planes the image serves as stored into the staging's arrays, the block GEMMs into
//! their source form - `q` / `s16` the Q8_0 rows (the file's blocks, or quantized once), `kq` / `ks` the K-quant superblocks in disk order
def private gg_hold_source(var st : GigaamStaging; var q : array<int8>; var s16 : array<uint16>; var kq, ks : array<uint8>) {
    let f = fopen(st.src, "rb")
    if (f == null) {
        panic("{GG_WHO}: cannot open model '{st.src}'")
    }
    let rep = gg_select_repack(st.e)
    assert(!rep.q8 && !rep.kq, "a GPU flavor's staging lays no plane for the CPU backend")
    st.blob |> reserve_resize(st.plan.blob_n)
    st.wblob |> reserve_resize(st.plan.wblob_n)
    q |> reserve_resize(st.plan.q8_n)
    s16 |> reserve_resize(st.plan.q8_n / KQ_B32_ELEMS)
    kq |> reserve_resize(st.plan.kq_n)
    ks |> reserve_resize(st.plan.ks_n)
    st.devrows |> reserve_resize(st.plan.rows_n)
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        var @scratch @exact_size wscratch : array<float>
        var @scratch @exact_size sscratch : array<float>
        var @scratch @exact_size no_qs : array<float>
        for (j in st.plan.jobs) {
            if (j.dec) {
                for (v, i in st.plan.dec_wf, count()) {
                    st.blob[j.off + int64(i)] = v
                }
            } elif (j.plane == GigaamPlane.kq || (j.plane == GigaamPlane.q8 && j.fmt >= 0)) {
                let seat = TowerGemmSeat(fmt = kq_fmt_of_slot(j.fmt), qoff = j.off, soff = j.plane == GigaamPlane.kq ? j.soff : j.off / KQ_B32_ELEMS)
                tower_kq_seat_src(m, bytes, j.name, seat, j.n, q, s16, kq, ks, wscratch, sscratch, GG_WHO)
            } elif (j.plane == GigaamPlane.q8) {
                tower_read_gemm_q8(m, bytes, j.name, q, s16, wscratch, sscratch, j.off, j.n, GG_WHO)
            } else {
                gg_fill(m, bytes, j, j.off, j.soff, rep, st.blob, st.wblob, st.qblob, no_qs, st.kq, st.ks, st.devrows, wscratch)
            }
        }
        delete wscratch
        delete sscratch
        delete no_qs
    }
    fclose(f)
}

//! A held staging's GEMMs as their source form (`stage_gigaam_model` with `hold`, read under the flavor's staging): the planes a
//! control edited are the ones the bake reads - the Q8_0 rows moved out, their scales narrowed once, the K-quant superblocks moved out
def private gg_take_held(var st : GigaamStaging; var q : array<int8>; var s16 : array<uint16>; var kq, ks : array<uint8>) {
    assert(!st.e.kq_repacked && long_length(st.qblob) == st.plan.q8_n, "a GPU flavor's held staging was read under the flavor's staging")
    delete q
    delete kq
    delete ks
    q <- st.qblob
    tower_stage_scales_src(st.qscales, s16)
    kq <- st.kq
    ks <- st.ks
}

//! the GPU image's meta and its as-stored planes borrowed off the staging - the model a driver's bake reads beside the GEMMs' source form
def private gg_served_view(st : GigaamStaging) : GigaamModel {
    var v = GigaamModel()
    v := st.e
    plane_view(v.blob, st.blob)
    plane_view(v.wblob, st.wblob)
    plane_view(v.filters, st.filters)
    plane_view(v.window, st.window)
    plane_view(v.gemm_seats, st.gemm_seats)
    plane_view(v.rnnt_wh, st.rnnt_wh)
    plane_view(v.rnnt_jw, st.rnnt_jw)
    return <- v
}

//! Mint a served model from a staged read WITHOUT touching disk - the in-memory image rail, the suites' load.
//! `dev` names the GPU flavor (`#tower-dev-block`), `none` the CPU image; a `dev` no driver registered for GigaAM panics.
def mint_gigaam_model(var st : GigaamStaging; var out : GigaamModel; q8 : bool = false; dev : TowerDev = TowerDev.none) {
    if (!st.e.kq_lane && q8 != st.e.q8) {
        panic("{GG_WHO}: the staging was read on the {gigaam_image_tag(st.e.q8)} lane, the mint asks {gigaam_image_tag(q8)}")
    }
    if (dev == TowerDev.none) {
        if (st.plan.rows_n > 0l) {
            panic("{GG_WHO}: the staging was read for a GPU home - its front convs ride the device slab alone, and the CPU image cannot be minted from it")
        }
        gg_mint(st, out, "")
        return
    }
    tower_flavor_registered(g_gigaam_flavor, dev, GG_WHO)
    gg_mint_gpu(st, out, "", dev)
}

//! Load a GigaAM GGUF - v3's or a Zapformer carrier (`#gigaam-zapformer`) - or its ``.dlim``. A quantized carrier serves its block
//! GEMMs as its own planes (the kq lane) unless a lane is `pinned`; then ``q8`` transcodes them to Q8_0, and the exact lane, f16 taps
//! and an f16 CTC head serve the carrier's f16 (`#gigaam-planes`). A missing image is minted streaming the carrier a tensor at a time.
def load_gigaam_model(path : string; q8 : bool = false; facade_fp32_pin : bool = false) : GigaamModel {
    let zap = gigaam_path_is_zap(path)
    let pinned = facade_fp32_pin || gigaam_lane_pinned()
    let lane = gigaam_lane_tag(path, q8, pinned)
    let dev = gg_load_dev(path, lane, !gg_tag_q8(lane) && !gg_tag_kq(lane))
    let tag = tower_dev_tag(lane, dev)
    var m <- load_through_image(path, tag, GIGAAM_ARCH, "source model", type<GigaamModel>, $(img : string; var out : GigaamModel) {
        var inscope st <- tower_dev_staged(dev) $ {   //! a GPU home's plan lays the front convs in the rows its slab is baked from
            return <- zap ? stage_gigaam_zap_model(path, q8, false, pinned) : stage_gigaam_model(path, q8, false, pinned)
        }
        return dev == TowerDev.none ? gg_mint(st, out, img) : gg_mint_gpu(st, out, img, dev)
    }, $ [unused_argument(t)] (t : GigaamModel) => true, $ [unused_argument(t, src)] (t : GigaamModel; src : string) {})
    gg_ctc_half_open(m)
    gg_announce_lane(m, pinned, gigaam_gpu_exact_serves())
    return <- m
}

//! Load the GigaAM image at `path` whose baked lane tag is `tag`: the facade's route of a prepared image
def load_gigaam_image(path, tag : string) : GigaamModel => <- load_gigaam_model(path, gg_tag_q8(tag))

//! the LOG_INFO line naming the loaded lane and its reason
def private gg_announce_lane(m : GigaamModel; pinned, gpu_exact : bool) {
    if (m.kq_lane) {
        let unheard = audio_lane_unheard("a quantized carrier's own planes (set_gigaam_q8 dequantizes them)")
        if (m.dev_backend != TowerDev.none) {   // the seats live in the device block: the image names no member on the host
            to_log(LOG_INFO, "dasLLAMA {GIGAAM_ARCH}: GEMM lane kq - the block GEMMs as the carrier's own planes, on the {m.dev_backend} image's device block{unheard}\n")
        } else {
            let layout = m.kq_repacked ? "repacked for {active_kernel_backend()}" : "in disk order (the portable batch GEMM)"
            to_log(LOG_INFO, "dasLLAMA {GIGAAM_ARCH}: GEMM lane kq ({gigaam_kq_members(m)}) - the block GEMMs as the carrier's own planes, {layout}{unheard}\n")
        }
    } else {
        announce_lane(GIGAAM_ARCH, m.q8, m.gemm_f16, "set_gigaam_q8", pinned, gpu_exact)
    }
}

//! `load_gigaam_model` for a prepared image its host holds in memory (`ARCHITECTURE_IMAGE.md#image-borrowed-memory`): the lane
//! the image was baked on serves, and the bytes stay the host's for as long as the model lives.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-borrowed-memory")]
def load_gigaam_model(base : void?; bytes : uint64) : GigaamModel {
    var m <- load_through_memory(base, bytes, "gigaam-", GIGAAM_ARCH, type<GigaamModel>,
                                 $(m : GigaamModel) => gigaam_exec_fmt(m))
    gg_ctc_half_open(m)
    return <- m
}

//! The loaded lane's name: the facade's exec-format arm - the kq lane's one K-quant member (`k4`), `kq` where its seats mix.
def gigaam_exec_fmt(m : GigaamModel) : string {
    if (m.kq_lane) {
        return tower_kq_lane_name(m.kq_fmt)
    }
    return m.q8 ? "q8" : (m.gemm_f16 ? "f16" : "f32")
}

//! A lane is pinned for the next loads (`set_gigaam_q8`); un-pinned, a quantized carrier takes the kq lane.
def private gigaam_lane_pinned() : bool => g_ga_pin != GemmLane.unset

//! Every buffer an encode and a decode reuse, so a transcribe allocates nothing past its first call.
struct GigaamState {
    @scratch @exact_size mel : array<float>      //!< frame-major [n_len][n_mel]
    n_len : int64
    @scratch @exact_size xw : array<float>
    @scratch @exact_size reim : array<float>
    @scratch @exact_size col : array<float>
    @scratch @exact_size y1 : array<float>
    @scratch @exact_size x : array<float>        //!< the residual stream; the encoder rows after the last block
    @scratch @exact_size xb : array<float>
    @scratch @exact_size xr : array<float>
    @scratch @exact_size h : array<float>
    @scratch @exact_size qq : array<float>
    @scratch @exact_size kk : array<float>
    @scratch @exact_size vv : array<float>
    @scratch @exact_size ao : array<float>
    @scratch @exact_size hp : array<float>
    @scratch @exact_size att : array<float>
    @scratch @exact_size rope_cos : array<float>
    @scratch @exact_size rope_sin : array<float>
    rope_tt : int64                  //!< the frame count the rope tables hold (0 = none)
    @scratch @exact_size xqi : array<int8>
    @scratch @exact_size xsi : array<float>
    @scratch @exact_size xbsi : array<int>   //!< the kq lane's Q8_K image: its per-16 sums beside `xsi`'s per-superblock scales
    @scratch @exact_size logits : array<float>
    @scratch @exact_size picks : array<int>   //!< the CTC head's per-frame argmax
    @scratch @exact_size plogs : array<float>  //!< ... and its plog, where the device head served
    @scratch @exact_size toks : array<GigaamToken>
    @scratch @exact_size encp : array<float>      //!< the joint's encoder projection [n_frames][joint_dim]
    @scratch @exact_size dw_wide : array<float>   //!< a layer's f16 depthwise taps widened for the CPU conv (`fc_dw_bias_rows_f16`)
    rnnt : RnntState = RnntState()
    enc_gen : uint64                 //!< the device rows' generation the last encode left (`tower_rows_gen`), 0 for none
    vad : VadModel = VadModel()
    vad_ready : bool
    zap : ZapState = ZapState()   //!< the Zapformer encode's scratch
}

[hot_path, arch(at="../ARCHITECTURE_MEDIA_ASR.md#gigaam-log-mel")]
def private gg_log_mel_span(samples : array<float> | #; s0, s1 : int64; m : GigaamModel; var st : GigaamState) {
    let n_in = s1 - s0
    let n_fft = m.n_fft
    let hop = m.hop
    let n_bins = n_fft / 2l + 1l
    let n_mel = m.n_mel
    st.n_len = gigaam_mel_frames(m, n_in)
    let n_len = st.n_len
    return if (n_len == 0l)
    ensure_length(st.xw, n_len * n_fft)
    unsafe {
        let sp = addr<float const?>(samples[s0])
        let wp = plane_at(m.window, 0l)
        var xwp = addr(st.xw[0])
        maybe_parallel_for(0, int(n_len), lanes_for_work(n_len * n_fft, 0)) $(rb, re) {
            unsafe {
                for (i in range64(int64(rb), int64(re))) {
                    for (j in range64(n_fft)) {
                        xwp[i * n_fft + j] = wp[j] * sp[i * hop + j]
                    }
                }
            }
        }
    }
    mel_spectrum_rows(st.xw, unsafe(addr<float const?>(m.tabs.twiddles[0])), plane_at(m.filters, 0l), n_len, n_fft, n_bins, n_mel,
                      MelForm(sum = MelSum.float_dot, log = MelLog.ln_clamp_f, floor = double(GIGAAM_MEL_FLOOR), ceil = double(GIGAAM_MEL_CEIL)),
                      st.reim, st.mel)
}

//! The log-mel of the whole clip into ``st.mel`` (``st.n_len`` frames).
def gigaam_log_mel(samples : array<float> | #; m : GigaamModel; var st : GigaamState) {
    gg_log_mel_span(samples, 0l, long_length(samples), m, st)
}

//! The output length of a stride-2 conv of odd kernel `k` with centered pad over `l` frames; no frames from none.
def gigaam_conv_out(l, k : int64) : int64 => l <= 0l ? 0l : (l + 2l * ((k - 1l) / 2l) - k) / 2l + 1l

//! The CPU front off ``st.mel``: the two stride-2 convs with their ReLUs into ``st.x``; returns the encoder frames (0 off an
//! empty mel).
def gigaam_encode_front(m : GigaamModel; var st : GigaamState) : int64 {
    return 0l if (st.n_len <= 0l)
    let k = m.subs_kernel
    let nch = m.n_sub_ch
    let d = m.d_model
    let t1 = gigaam_conv_out(st.n_len, k)
    let t2 = gigaam_conv_out(t1, k)
    ensure_length(st.col, max(t1 * k * m.n_mel, t2 * k * nch))
    ensure_length(st.y1, t1 * nch)
    ensure_length(st.x, t2 * d)
    unsafe {
        im2col_conv1d_rows(addr(st.col[0]), addr<float const?>(st.mel[0]), st.n_len, m.n_mel, t1, k, 2l)
    }
    mm_blob_b(st.y1, m.blob, m.c0_w, st.col, k * m.n_mel, nch, t1)
    bias_relu_rows(st.y1, m.blob, m.c0_b, nch, t1)
    unsafe {
        im2col_conv1d_rows(addr(st.col[0]), addr<float const?>(st.y1[0]), t1, nch, t2, k, 2l)
    }
    mm_blob_b(st.x, m.blob, m.c2_w, st.col, k * nch, d, t2)
    bias_relu_rows(st.x, m.blob, m.c2_b, d, t2)
    return t2
}

//! The rotary tables of `tt` frames into ``st.rope_cos``/``st.rope_sin`` ([tt][head_dim / 2], positions from 0); a
//! session keeps the tables of the frame count it last built.
def gigaam_rope_tables(m : GigaamModel; var st : GigaamState; tt : int64) {
    return if (st.rope_tt == tt)
    let none : array<float>
    build_rope_tabs(st.rope_cos, st.rope_sin, m.rope_base, 1.0, 1.0, none, false, 0l, tt, m.head_dim)
    st.rope_tt = tt
}

//! gigaam's CPU block form: biased GEMMs, tap-major taps - the carrier's halfwords where ``dw_f16`` - the biased depthwise conv
//! then a LayerNorm
def private gg_cpu_form(m : GigaamModel) : FcCpuForm => FcCpuForm(d = m.d_model, ff = m.n_ff, n_head = m.n_head, nk = m.conv_kernel, conv_ln = true,
    dw_taps = m.dw_f16 ? m.wblob : PlaneU16(),
    prof = FcCpuProf(ffn1 = FcFfnProf(ln = "ga.ffn.ln", a = "ga.ffn.a", silu = "ga.ffn.silu", b = "ga.ffn.b", res = "ga.ffn.res"),
        ffn = "ga.ffn", proj_ln = "ga.attn_proj.ln", proj_rq = "ga.attn_proj.rq", proj_q = "ga.attn_proj.q",
        proj_k = "ga.attn_proj.k", proj_v = "ga.attn_proj.v", proj_pos = "ga.attn_proj.rope", proj = "ga.attn_proj",
        heads = "ga.attn_heads", attn_out = "ga.attn_out", conv = "ga.conv_module"))

//! Conformer block `l` over the `tt` rows of ``st.x``, in place: macaron FFN halves around rotary attention and the
//! conv module, then the block's output LayerNorm. The rope tables must hold `tt` frames (``gigaam_rope_tables``).
def gigaam_encode_block(m : GigaamModel; var st : GigaamState; l, tt : int64) {
    fc_block_cpu(m, st, gg_cpu_form(m), FcRotary(), gigaam_layer_offsets(m, l), l, tt)
}

//! the GPU block hook: after the CPU front and the rope tables, the conformer blocks on ``st.x``
typedef GigaamServesFn = function<() : bool>
//! the GPU encode hook: the whole encode into ``st.x`` - off the `n_in` raw samples at `samples`, the mel on the device, or off
//! ``st.mel`` where `samples` is null; ``st.n_len`` holds the frame count either way. Answers the encoder frames, or -1 to decline
typedef GigaamGpuEncodeFn = function<(m : GigaamModel; var st : GigaamState; samples : float const?; n_in : int64) : int64>
var private g_ga_seat = GpuLaneSeat()
var private g_ga_gpu_encode : GigaamGpuEncodeFn
var private g_ga_gpu_encode_set = false
var private g_ga_zap_gpu_encode : GigaamGpuEncodeFn
var private g_ga_zap_gpu_encode_set = false

//! the driver's lane answers - whether it serves; the whole encode is its one seat. `exact_lane`: the driver's halfword GEMMs are
//! its faster lane, so the policy prefers the exact planes over the q8 image
[arch(at="../ARCHITECTURE_MEDIA.md#tower-gpu-hook")]
def register_gigaam_gpu(serves : GigaamServesFn; exact_lane : bool = true) {
    g_ga_seat.set = true
    g_ga_seat.f32_lane = exact_lane
    g_ga_seat.serves = serves
}

//! the driver's answer on whether its exact lane serves on this device - a driver whose exact lane needs a capability its
//! q8 lane does not registers it, and the lane policy then defaults to q8 where it answers false
[arch(at="../ARCHITECTURE_MEDIA.md#tower-gpu-hook")]
def register_gigaam_gpu_exact(fn : GigaamServesFn) {
    g_ga_seat.exact = fn
    g_ga_seat.exact_asks = true
}

[arch(at="../ARCHITECTURE_MEDIA.md#tower-gpu-hook")]
def register_gigaam_gpu_encode(fn : GigaamGpuEncodeFn) {
    g_ga_gpu_encode = fn
    g_ga_gpu_encode_set = true
}

//! the Zapformer's GPU encode hook: a driver's seat for a v4 or Multilingual model's whole encode
[arch(at="../ARCHITECTURE_MEDIA.md#tower-gpu-hook")]
def register_gigaam_zap_gpu_encode(fn : GigaamGpuEncodeFn) {
    g_ga_zap_gpu_encode = fn
    g_ga_zap_gpu_encode_set = true
}

//! Would a GPU driver serve the block loop; false with no driver or the knob off.
def gigaam_gpu_serves() : bool => g_ga_seat.set && invoke(g_ga_seat.serves)

//! Would a GPU driver serve the block loop with the exact planes its faster lane - the lane policy's question.
def gigaam_gpu_exact_serves() : bool => gpu_exact_serves(g_ga_seat)

//! Would a GPU driver serve the loaded model's encode: a GPU-flavored image, its lane picked at load as one the driver's chain
//! serves (`#tower-dev-block`), with the driver's knob on - the facade's device-lane arm.
def gigaam_device_gpu(m : GigaamModel) : bool => m.dev_backend != TowerDev.none && gigaam_gpu_serves()

var private g_ga_pin = GemmLane.unset

//! Pin the weight lane for subsequent loads: q8 or the exact f16 planes - a quantized carrier then dequantizes into them.
def set_gigaam_q8(on : bool) {
    g_ga_pin = lane_pin(on)
}

def reset_gigaam_q8() {
    g_ga_pin = GemmLane.unset
}

[arch(at="../ARCHITECTURE_MEDIA.md#tower-weight-lane")]
def gigaam_serves_q8() : bool => audio_lane_serves_q8(g_ga_pin) $ => !gigaam_gpu_exact_serves()

//! The encode over ``st.mel``: the GPU encode hook first, else the CPU front, the rope tables, then the block hook or
//! the CPU blocks. Leaves the encoder rows in ``st.x``; returns their count, 0 off an empty mel.
def gigaam_encode(m : GigaamModel; var st : GigaamState) : int64 {
    st.enc_gen = 0ul
    return 0l if (st.n_len <= 0l)
    if (gigaam_is_zap(m)) {
        let served = gg_zap_dev_encode(m, st, null, 0l)
        return served >= 0l ? served : gg_zap_encode(m, st)
    }
    dispatch_phase_encode(gigaam_conv_out(gigaam_conv_out(st.n_len, m.subs_kernel), m.subs_kernel))
    var tt = g_ga_gpu_encode_set ? invoke(g_ga_gpu_encode, m, st, null, 0l) : -1l
    if (tt < 0l) {
        gg_cpu_refuse(m, "encode")
        tt = gg_encode_cpu_front(m, st)
    }
    st.enc_gen = tower_rows_gen()
    return tt
}

//! The frames a span of `n_in` samples cuts (`#gigaam-log-mel`): none under one window.
def gigaam_mel_frames(m : GigaamModel; n_in : int64) : int64 => n_in >= m.n_fft ? (n_in - m.n_fft) / m.hop + 1l : 0l

//! The log-mel and the encode of the samples [s0, s1): the GPU encode hook off the raw samples first - the mel on the device,
//! ``st.mel`` left as it was - else the CPU mel into ``st.mel`` and the CPU front with the block hook behind it. Sets
//! ``st.n_len``; leaves the encoder rows in ``st.x`` and returns their count, 0 off a span under one window.
[hot_path]
def gigaam_encode_span(samples : array<float> | #; s0, s1 : int64; m : GigaamModel; var st : GigaamState) : int64 {
    st.enc_gen = 0ul
    st.n_len = gigaam_mel_frames(m, s1 - s0)
    return 0l if (st.n_len <= 0l)
    if (gigaam_is_zap(m)) {
        let served = gg_zap_dev_encode(m, st, unsafe(addr<float const?>(samples[s0])), s1 - s0)
        return served if (served >= 0l)
        let tp = ref_time_ticks()
        gg_log_mel_span(samples, s0, s1, m, st)
        asr_prof_add("ga.mel", tp)
        return gg_zap_encode(m, st)
    }
    dispatch_phase_encode(gigaam_conv_out(gigaam_conv_out(st.n_len, m.subs_kernel), m.subs_kernel))
    if (g_ga_gpu_encode_set) {
        let tp = ref_time_ticks()
        let served = invoke(g_ga_gpu_encode, m, st, unsafe(addr<float const?>(samples[s0])), s1 - s0)
        if (served >= 0l) {
            asr_prof_add(GIGAAM_ENCODE_BUCKET, tp)
            st.enc_gen = tower_rows_gen()
            return served
        }
    }
    gg_cpu_refuse(m, "encode")
    var tp = ref_time_ticks()
    gg_log_mel_span(samples, s0, s1, m, st)
    asr_prof_add("ga.mel", tp)
    tp = ref_time_ticks()
    let tt = gg_encode_cpu_front(m, st)
    asr_prof_add(GIGAAM_ENCODE_BUCKET, tp)
    st.enc_gen = tower_rows_gen()
    return tt
}

//! The planes a Zapformer GEMM reads off the served model (`ZapMm`): the kq lane names its GEMMs by seat.
def gigaam_zap_mm(m : GigaamModel) : ZapMm {
    return ZapMm(q8 = m.q8, gemm_f16 = m.gemm_f16, kq_lane = m.kq_lane, kq_repacked = m.kq_repacked, blob = m.blob, wblob = m.wblob,
        qblob = m.qblob, qscales = m.qscales, kq = m.kq, ks = m.ks, gemm_seats = m.gemm_seats)
}

//! a Zapformer's encode on the registered hook - off the `n_in` raw samples at `samples` (the mel on the device), or off ``st.mel``
//! where `samples` is null - its rows' device generation recorded for the decoders. The hook is handed every image: -1 where it
//! declines a CPU image, a GPU image's decline the CPU's refusal (`#gigaam-zapformer`)
def private gg_zap_dev_encode(m : GigaamModel; var st : GigaamState; samples : float const?; n_in : int64) : int64 {
    if (g_ga_zap_gpu_encode_set) {
        let tp = ref_time_ticks()
        let served = invoke(g_ga_zap_gpu_encode, m, st, samples, n_in)
        if (served >= 0l) {
            asr_prof_add(GIGAAM_ENCODE_BUCKET, tp)
            st.enc_gen = tower_rows_gen()
            return served
        }
    } elif (m.dev_backend != TowerDev.none) {
        gg_zap_no_hook(m.dev_backend)
    }
    gg_cpu_refuse(m, "encode")
    return -1l
}

//! a GPU image's Zapformer encode with no hook registered: the home's tower module is not in the program
[cold_path]
def private gg_zap_no_hook(dev : TowerDev) {
    let mod = dev == TowerDev.vulkan ? "dasllama_vulkan_tower" : (dev == TowerDev.cuda ? "dasllama_cuda_tower_zap" : "dasllama_metal_tower")
    panic("{GG_WHO}: a {dev}-flavored Zapformer image reached its encode with no encode hook registered - the program must require dasllama/{mod}")
}

//! a CPU image's Zapformer encode off ``st.mel`` into ``st.x`` (`#gigaam-zapformer`)
def private gg_zap_encode(m : GigaamModel; var st : GigaamState) : int64 {
    dispatch_phase_encode(zap_frames(st.n_len))
    let tp = ref_time_ticks()
    let tt = zap_encode(m.zap, gigaam_zap_mm(m), st.zap, st.mel, st.n_len, st.x)
    asr_prof_add(GIGAAM_ENCODE_BUCKET, tp)
    return tt
}

//! the CPU image's encode past a declined encode hook: the CPU front off ``st.mel``, the rope tables, then the CPU blocks
[hot_path]
def private gg_encode_cpu_front(m : GigaamModel; var st : GigaamState) : int64 {
    var tp = ref_time_ticks()
    let tt = gigaam_encode_front(m, st)
    gigaam_rope_tables(m, st, tt)
    asr_prof_add("ga.front", tp)
    tp = ref_time_ticks()
    for (l in range64(m.n_layer)) {
        gigaam_encode_block(m, st, l, tt)
    }
    asr_prof_add("ga.blocks", tp)
    return tt
}

//! the GPU CTC-head hook: over the `n_frames` encoder rows in ``st.x``, each frame's biased argmax - the lowest class of a
//! tie - into ``st.picks`` and its -log of sum exp(logit - max), the emitted token's plog, into ``st.plogs``; false to decline
typedef GigaamGpuCtcFn = function<(m : GigaamModel; var st : GigaamState; n_frames : int64) : bool>
var private g_ga_gpu_ctc : GigaamGpuCtcFn
var private g_ga_gpu_ctc_set = false

[arch(at="../ARCHITECTURE_MEDIA.md#tower-gpu-hook")]
def register_gigaam_gpu_ctc(fn : GigaamGpuCtcFn) {
    g_ga_gpu_ctc = fn
    g_ga_gpu_ctc_set = true
}

//! the CTC head on the CPU: the logits GEMM, its bias, and each frame's argmax (the lowest class of a tie) into ``st.picks``
def private gg_ctc_logits_cpu(m : GigaamModel; var st : GigaamState; n_frames : int64) {
    let nc = m.n_classes
    if (m.ctc_f16) {
        mm_f16_b(st.logits, m.wblob, m.ctc_w, st.x, m.d_model, nc, n_frames)
    } else {
        mm_blob_b(st.logits, m.blob, m.ctc_w, st.x, m.d_model, nc, n_frames)
    }
    add_bias_rows(st.logits, m.blob, m.ctc_b, nc, n_frames)
    for (t in range64(n_frames)) {
        let row = t * nc
        var best = 0
        var mx = st.logits[row]
        for (i in range64(1l, nc)) {
            let v = st.logits[row + i]
            if (v > mx) {
                mx = v
                best = int(i)
            }
        }
        st.picks[t] = best
    }
}

//! -log of the sum of exp(logit - max) over the `nc` logits at `row`, the max at class `best`: the emitted token's plog
def private gg_ctc_plog(logits : array<float>; row, nc : int64; best : int) : float {
    let mx = logits[row + int64(best)]
    var lse = 0.0lf
    for (i in range64(nc)) {
        lse += double(exp(logits[row + i] - mx))
    }
    return -float(log(lse))
}

//! a Zapformer's CPU image: its heads decode on the CPU, the device seats passed by
def private gg_zap_cpu_image(m : GigaamModel) : bool => gigaam_is_zap(m) && m.dev_backend == TowerDev.none

def private gg_decode_ctc(m : GigaamModel; var st : GigaamState; n_frames : int64) {
    let nc = m.n_classes
    ensure_length(st.picks, n_frames)
    ensure_length(st.plogs, n_frames)
    let dev = !gg_zap_cpu_image(m) && g_ga_gpu_ctc_set && invoke(g_ga_gpu_ctc, m, st, n_frames)
    if (!dev) {
        gg_cpu_refuse(m, "CTC head")
        ensure_length(st.logits, n_frames * nc)
        gg_ctc_logits_cpu(m, st, n_frames)
    }
    var prev = -1
    for (t in range64(n_frames)) {
        let best = st.picks[t]
        if (best != m.blank_id && best != prev) {
            let plog = dev ? st.plogs[t] : gg_ctc_plog(st.logits, t * nc, nc, best)
            st.toks |> push(GigaamToken(id = best, frame = t, plog = plog))
        }
        prev = best
    }
}

def private gg_rnnt_net(m : GigaamModel) : RnntNet {
    var net = RnntNet(blob = m.blob, n_layers = m.pred_layers, pred_dim = m.pred_dim, joint_dim = m.joint_dim,
        n_tokens = m.n_classes, blank_id = m.blank_id, max_symbols = gigaam_is_zap(m) ? m.zap.max_symbols : GG_MAX_SYMBOLS, zero_start = true,
        prof_step = "ga.dec.step", prof_pick = "ga.dec.pick", prof_joint = "ga.dec.joint", dev_only = m.dev_backend != TowerDev.none,
        host_only = gg_zap_cpu_image(m))
    rnnt_net_baked(net, m.dec_slab, m.rnnt_wh, m.rnnt_jw)
    return net
}

def private gg_decode_rnnt(m : GigaamModel; var st : GigaamState; n_frames : int64) {
    let jd = m.joint_dim
    rnnt_decode(gg_rnnt_net(m), st.rnnt, RnntEnc(d = m.d_model, w = m.jenc_w, b = m.jenc_b, gen = st.enc_gen), st.x, st.encp, n_frames, st.toks) $(@scratch var encp) {
        ensure_length(encp, n_frames * jd)
        mm_blob_b(encp, m.blob, m.jenc_w, st.x, m.d_model, jd, n_frames)
        add_bias_rows(encp, m.blob, m.jenc_b, jd, n_frames)
    }
}

//! Greedy decode of the encoder rows in ``st.x`` into ``st.toks``: the CTC or the RNNT head, as the carrier ships.
[hot_path]
def gigaam_decode(m : GigaamModel; var st : GigaamState; n_frames : int64) {
    st.toks |> clear()
    if (m.head == GigaamHead.ctc) {
        gg_decode_ctc(m, st, n_frames)
    } else {
        gg_decode_rnnt(m, st, n_frames)
    }
}

//! The transcript of `toks`: the shared SentencePiece rule on an spm vocab, the pieces as they are on a charwise one.
def gigaam_detokenize(m : GigaamModel; toks : array<GigaamToken> | #) : string {
    return asr_spm_detokenize(m.vocab, toks) if (m.spm)
    return build_string() $(var w) {
        for (t in toks) {
            w |> write(m.vocab[t.id])
        }
    }
}

//! The model conditions its encode on a language: a GigaAM-Multilingual carrier's (`#gigaam-zap-language`).
def gigaam_is_multilingual(m : GigaamModel) : bool => m.zap.lang.n_slot > 0l

//! GigaAM-v4: a Zapformer with no language conditioning - it transcribes Russian and English and takes no language input.
def private gigaam_is_v4(m : GigaamModel) : bool => gigaam_is_zap(m) && !gigaam_is_multilingual(m)

//! The capability sheet: segment timestamps, whole-clip; Russian on v3, Russian and English on v4 with the default `auto`, the
//! carrier's codes on a Multilingual model, whose default is the carrier's own (`auto` - its slot 0 - where it names none of its
//! codes).
def gigaam_asr_caps(m : GigaamModel) : AsrCaps {
    var c = AsrCaps(translate = false, timestamps = AsrTimestamps.segment, streaming = false, prompt = false, default_lang = "ru")
    if (gigaam_is_multilingual(m)) {
        c.languages := m.lang_codes
        let d = m.zap.lang.default_slot
        c.default_lang = d > 0l ? m.lang_codes[d - 1l] : ZAP_AUTO
    } elif (gigaam_is_v4(m)) {
        c.languages <- ["ru", "en"]
        c.default_lang = ZAP_AUTO
    } else {
        c.languages <- ["ru"]
    }
    return <- c
}

//! Session-create validation: v3 transcribes Russian and takes "ru", "" and "auto"; v4 takes "ru", "en", "" and "auto"; a
//! Multilingual model takes "", "auto" and its codes; an unknown code refused naming the model's codes.
def gigaam_check_lang(m : GigaamModel; lang : string) {
    if (gigaam_is_multilingual(m)) {
        if (lang != "" && zap_lang_slot(m.lang_codes, lang) < 0l) {
            panic("dasLLAMA asr: '{lang}' is not one of this GigaAM-Multilingual model's languages - {join(m.lang_codes, ", ")}, or auto")
        }
    } elif (gigaam_is_v4(m)) {
        if (lang != "ru" && lang != "en" && lang != "" && lang != ZAP_AUTO) {
            panic("dasLLAMA asr: '{lang}' is not one of this GigaAM model's languages - ru, en, or auto")
        }
    } elif (lang != "ru" && lang != "" && lang != ZAP_AUTO) {
        panic("dasLLAMA asr: '{lang}' is not this GigaAM model's language - it transcribes Russian (ru)")
    }
}

//! A session's language into its state (`gigaam_check_lang` first): on a Multilingual model the slot its encode conditions on,
//! "" the carrier's default; v3 and v4 condition on none, v4 keeping the code named for its report.
def gigaam_session_lang(m : GigaamModel; var st : GigaamState; lang : string) {
    gigaam_check_lang(m, lang)
    st.zap.lang_ask = gigaam_is_multilingual(m) && lang != "" ? zap_lang_slot(m.lang_codes, lang) : -1l
    st.zap.lang_named = lang == ZAP_AUTO ? "" : lang
}

//! The language a transcribe reports: Russian on v3; on v4 the code the session named, "" under "" or auto; on a Multilingual
//! model the code its encode conditioned on, "" under auto. No language is detected.
def private gigaam_reported_lang(m : GigaamModel; st : GigaamState) : string {
    return st.zap.lang_named if (gigaam_is_v4(m))
    return "ru" if (!gigaam_is_multilingual(m))
    let slot = zap_session_slot(m.zap, st.zap)
    return slot > 0l ? m.lang_codes[slot - 1l] : ""
}

//! The clip spans one encode each: the whole clip up to ``GIGAAM_MAX_CLIP_S``; past it, the silero VAD's speech regions
//! merged greedily into spans no longer than the cap, a region longer than the cap cut at the cap.
def gigaam_chunks(var st : GigaamState; samples : array<float> | #) : array<SpeechSegment> {
    let n = long_length(samples)
    let cap = GIGAAM_MAX_CLIP_S * AUDIO_SAMPLE_RATE
    var out : array<SpeechSegment>
    if (n <= cap) {
        out |> push(SpeechSegment(start = 0l, end = n))
        return <- out
    }
    if (!st.vad_ready) {
        let vad_path = vad_model_path()
        if (!stat(vad_path).is_valid) {
            panic("{GG_WHO}: a clip past {GIGAAM_MAX_CLIP_S} s splits at silences, and the silero VAD weights are not at '{vad_path}'")
        }
        st.vad <- load_vad_model(vad_path)
        st.vad_ready = true
    }
    let segs <- find_speech_timestamps(st.vad, samples, default_vad_opts())
    if (empty(segs)) {
        to_log(LOG_WARNING, "{GG_WHO}: the VAD found no speech in the {n / AUDIO_SAMPLE_RATE} s clip - no segment transcribed\n")
    }
    return <- gigaam_spans(segs, cap)
}

//! Speech regions (ascending sample ranges) merged greedily into spans no longer than `cap` samples, a region longer
//! than the cap cut at the cap; no regions, no spans.
def gigaam_spans(segs : array<SpeechSegment>; cap : int64) : array<SpeechSegment> {
    var out : array<SpeechSegment>
    out |> reserve(length(segs))
    var cur = SpeechSegment(start = -1l, end = -1l)
    for (s in segs) {
        var s0 = s.start
        while (s.end - s0 > cap) {
            if (cur.start >= 0l) {
                out |> push(cur)
            }
            out |> push(SpeechSegment(start = s0, end = s0 + cap))
            cur = SpeechSegment(start = -1l, end = -1l)
            s0 += cap
        }
        if (cur.start >= 0l && s.end - cur.start <= cap) {
            cur.end = s.end
        } else {
            if (cur.start >= 0l) {
                out |> push(cur)
            }
            cur = SpeechSegment(start = s0, end = s.end)
        }
    }
    if (cur.start >= 0l) {
        out |> push(cur)
    }
    return <- out
}

//! A span's text after a span that carried words: a span starts at a silence, so at a word boundary, which the text writes
//! as a space.
def private gg_span_text(text : string; after_words : bool) : string =>
    after_words && !empty(text) && !starts_with(text, " ") ? " {text}" : text

//! The facade's transcribe arm: each span of [[gigaam_chunks]] encoded and decoded alone, one segment a span with
//! its bounds in centiseconds from the clip start. Answers the segment count.
def gigaam_transcribe(m : GigaamModel; var st : GigaamState; samples : array<float> | #;
                      blk : block<(seg : TranscribeSegment)>; var detected_lang : string&) : int {
    detected_lang = gigaam_reported_lang(m, st)
    let spans <- gigaam_chunks(st, samples)
    var n_seg = 0
    var after_words = false
    for (sp in spans) {
        let tt = gigaam_encode_span(samples, sp.start, sp.end, m, st)
        continue if (st.n_len == 0l)
        let tp = ref_time_ticks()
        gigaam_decode(m, st, tt)
        asr_prof_add("ga.decode_total", tp)
        let text = gigaam_detokenize(m, st.toks)
        let seg <- asr_segment(sp.start * 100l / AUDIO_SAMPLE_RATE, sp.end * 100l / AUDIO_SAMPLE_RATE,
            gg_span_text(text, after_words), st.toks)
        after_words = after_words || !empty(text)
        blk |> invoke(seg)
        n_seg++
    }
    return n_seg
}
