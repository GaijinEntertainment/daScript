options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gigaam_zap shared public

require dasllama/dasllama_lint public
require math
require strings
require daslib/f16_cvt
require dasllama/dasllama_math
require dasllama/dasllama_gguf
require dasllama/dasllama_gemm_schema   // Q8_BLOCK_ELEMS: the Q8_0 block the GEMM rows tile
require dasllama/dasllama_plane public
require dasllama/dasllama_tower

//! The `gigaam.encoder_type` a Zapformer carrier declares; a carrier without the key is a Conformer (v3).
let ZAP_ENCODER = "zapformer"

//! The most stacks a carrier's `gigaam.zap.*` arrays may name.
let ZAP_MAX_STACKS = 4

//! The tokens a frame emits before the transducer moves on, where the carrier names no `gigaam.max_symbols`.
let ZAP_MAX_SYMBOLS = 10

//! The most FiLM layers a language-conditioned carrier may name.
let ZAP_MAX_FILMS = 32

//! The language a session asks when it names none of the carrier's codes: the embedding's slot 0.
let ZAP_AUTO = "auto"

let private ZAP_WHO = "dasLLAMA gigaam zapformer"

//! The front's first conv and the ConvNeXt's depthwise conv: causal, two zero rows on top of the time axis.
let ZAP_K1 = K3Conv(stride = 1l, top = 2l, bottom = 0l, left = 1l, right = 1l)
//! The front's stride-2 convs: time padded one row each side, the mel axis unpadded.
let ZAP_K2 = K3Conv(stride = 2l, top = 1l, bottom = 1l, left = 0l, right = 0l)

//! The activation family a carrier's `gigaam.zap.activation` names: SiLU everywhere, or the shifted Swish pair (SwishR in
//! the stacks and the front convs, SwishL inside the ConvNeXt).
enum ZapAct {
    silu
    swish
}

//! One stack's geometry and where its tensors sit: ``aux0`` in the f32 plane (input_scale, residual_scales, then each
//! layer's f32 rows), ``gemm0`` past the encoder's GEMM base (proj, proj_t, then each layer's GEMMs), ``seat0`` the kq
//! lane's first seat of the stack (proj, proj_t, then each layer's GEMMs).
struct ZapStack {
    dim : int64
    n_layer : int64
    n_head : int64
    qd : int64
    vd : int64
    ds : int64
    ff : int64
    conv_k : int64     //!< the conv module's depthwise taps; 0 = the stack's layers have no conv module and no second FFN
    proj_scale : float
    aux0 : int64
    gemm0 : int64
    seat0 : int64
}

//! A GigaAM-Multilingual carrier's language conditioning (`#gigaam-zap-language`), every offset in ``blob``: the embedding's
//! rows a slot each, each FiLM's layer and rows, the late fusion's GEMMs. ``n_slot`` 0 on a carrier with none.
struct ZapLang {
    n_slot : int64
    dim : int64                         //!< the embedding's width
    default_slot : int64                //!< the slot a session asking no language takes: 0 = auto
    emb : int64                         //!< [n_slot][dim]
    n_film : int64
    film_layer : int64[ZAP_MAX_FILMS]   //!< the layer over every stack each FiLM follows, ascending
    film : int64[ZAP_MAX_FILMS]         //!< its weight [2 x the stack's dim][dim], then its bias
    hidden : int64                      //!< the late fusion's hidden width
    fuse : int64                        //!< in.weight [hidden][d_model + dim], in.bias, out.weight [d_model][hidden], out.bias
}

//! The Zapformer encoder of a GigaAM carrier: the front's geometry, the stacks, and the f32 plane's front and out-norm rows
//! (`#gigaam-zapformer`).
struct GigaamZap {
    n_stack : int64        //!< 0 on a v3 (Conformer) carrier
    stacks : ZapStack[ZAP_MAX_STACKS]
    d_model : int64
    n_mel : int64
    ch1 : int64
    ch2 : int64
    ch3 : int64
    act : ZapAct
    norm_eps : float
    rope_base : float
    max_symbols : int
    front : int64          //!< the front's f32 rows in ``blob``, in `zap_front_offs` order
    front_on_rows : bool   //!< a GPU staging's: the three front convs ride its rows plane (`zap_front_rows`), ``blob`` holds none of them
    out_norm : int64       //!< ``out_norm.scale`` then ``out_norm.eps`` in ``blob``
    gemm_base : int64      //!< the GEMMs' base: 0 in ``wblob`` / ``qblob``, their offset in ``blob`` where the lane widens them
    lang : ZapLang = ZapLang()
}

//! A GEMM's place: its element offset in the lane's GEMM plane, and its kq-lane seat.
struct ZapGemm {
    off : int64
    seat : int64
}

//! The planes a Zapformer GEMM reads, as `tower_mm` takes a model: with no ``gemm_stride`` field a kq-lane GEMM is named by
//! its seat number (`tower_gemm_seat`).
struct ZapMm {
    q8 : bool
    gemm_f16 : bool
    kq_lane : bool
    kq_repacked : bool
    blob : PlaneF = PlaneF()
    wblob : PlaneU16 = PlaneU16()
    qblob : PlaneI8 = PlaneI8()
    qscales : PlaneF = PlaneF()
    kq : PlaneU8 = PlaneU8()
    ks : PlaneU8 = PlaneU8()
    gemm_seats : PlaneI64 = PlaneI64()
}

//! A stage-scan hook: `rows` rows of `cols` columns of `x` at `span`, after the stage `tag` (a stack's stages `stack_*`).
typedef ZapScanFn = function<(tag : string; x : array<float>; span : RowSpan; cols, rows : int64) : void>

//! A GEMM's activation image, quantized once a GEMM (`tower_mm_rq`).
struct ZapRq {
    @scratch @exact_size xq : array<int8>
    @scratch @exact_size xs : array<float>
    @scratch @exact_size xbs : array<int>
}

//! Every buffer a Zapformer encode reuses, so an encode allocates nothing past its first call.
struct ZapState {
    @scratch @exact_size col : array<float>
    @scratch @exact_size f1 : array<float>
    @scratch @exact_size f2 : array<float>
    @scratch @exact_size f3 : array<float>
    @scratch @exact_size nx : array<float>
    @scratch @exact_size nh : array<float>
    @scratch @exact_size stream : array<float>   //!< a stack's rows [ts][dim], each layer in place
    @scratch @exact_size bypass : array<float>   //!< ... and the stack's layer outputs gathered beside them
    @scratch @exact_size x0 : array<float>
    @scratch @exact_size t : array<float>
    @scratch @exact_size h : array<float>
    @scratch @exact_size qk : array<float>
    @scratch @exact_size vg : array<float>
    @scratch @exact_size core : array<float>
    @scratch @exact_size u : array<float>
    @scratch @exact_size mean : array<float>
    @scratch @exact_size hp : array<float>
    @scratch @exact_size att : array<float>
    @pool @exact_size rope_cos : array<float>   //!< the rotary tables of ``rope_n`` positions at head width ``rope_qd``, kept across encodes
    @pool @exact_size rope_sin : array<float>
    rope_qd : int64
    rope_n : int64
    lang_ask : int64 = -1l   //!< the language slot the session asks; -1 = the carrier's default
    lang_named : string      //!< the code the session named, "" for none or auto: what a model with no language conditioning reports
    lang_at : int64 = -1l    //!< the slot ``lang_emb`` and ``lang_film`` hold; -1 = none
    @pool @exact_size lang_emb : array<float>    //!< slot ``lang_at``'s embedding row, kept across encodes
    @pool @exact_size lang_film : array<float>   //!< ... and each FiLM's 1 + gamma then beta, `zap_film_stride` apart
    rq : ZapRq = ZapRq()
    scan_on : bool
    scan : ZapScanFn
}

//! a GigaAM reader's refusal: panics "`who`: `what`" unless `ok`
def gigaam_expect(who : string; ok : bool; what : string) {
    if (!ok) {
        panic("{who}: {what}")
    }
}

//! The carrier is a Zapformer: its `gigaam.encoder_type` names one.
def zap_carrier(m : GGUFMeta; b : array<uint8> | #) : bool => gguf_str_or(m, b, "gigaam.encoder_type", "") == ZAP_ENCODER

//! The carrier is a GigaAM-Multilingual one: it names a language conditioning (`gigaam.lang.*` keys, `lang.*` tensors).
def zap_multilingual(m : GGUFMeta) : bool
    => gguf_has(m, "gigaam.lang.codes") || gguf_has(m, "gigaam.lang.default") || gguf_find_tensor(m, "lang.embedding.weight") >= 0

//! The language codes the carrier names (`gigaam.lang.codes`), code i at slot i + 1; none on a carrier with no language conditioning.
def zap_lang_codes(m : GGUFMeta; b : array<uint8> | #) : array<string> {
    var codes : array<string>
    if (gguf_has(m, "gigaam.lang.codes")) {
        codes <- gguf_str_array(m, b, "gigaam.lang.codes")
    }
    return <- codes
}

//! The slot of `lang` among `codes`: `auto` 0, code i i + 1; -1 for a language the codes do not name.
def zap_lang_slot(codes : array<string>; lang : string) : int64 {
    return 0l if (lang == ZAP_AUTO)
    let i = find_index(codes, lang)
    return i < 0 ? -1l : int64(i) + 1l
}

//! The refusal a language conditioning of `lg` earns over `n_codes` codes and `n_named` FiLM weights in the file; "" where the
//! encoder serves it.
def zap_lang_why(lg : ZapLang; n_codes, n_named : int64) : string {
    return "{n_codes} language codes for {lg.n_slot} embedding slots - slot 0 is auto, code i slot i + 1" if (n_codes == 0l || n_codes >= lg.n_slot)
    return "the default language is neither auto nor one of the carrier's codes" if (lg.default_slot < 0l)
    return "the carrier names {n_named} FiLM weights and the encoder reads {lg.n_film} - one after a layer of its own, at most {ZAP_MAX_FILMS}" if (n_named != lg.n_film)
    return ""
}

//! a language tensor read as the carrier's f32 rows, refused at another type or shape (`ne1` 0 for a vector)
def private zap_lang_tensor(m : GGUFMeta; name : string; ne0, ne1 : int64) {
    let ti = gguf_find_tensor(m, name)
    gigaam_expect(ZAP_WHO, ti >= 0, "the carrier names no '{name}'")
    let nd = length(m.tensors[ti].dims)
    let want = ne1 > 0l ? "[{ne0}, {ne1}]" : "[{ne0}]"
    let got = nd == 2 ? "[{m.tensors[ti].dims[0]}, {m.tensors[ti].dims[1]}]" : (nd == 1 ? "[{m.tensors[ti].dims[0]}]" : "{nd} axes")
    let f32 = m.tensors[ti].ggml_type == GGML_TYPE_F32
    gigaam_expect(ZAP_WHO, f32 && got == want, "'{name}' is {ggml_type_name(m.tensors[ti].ggml_type)} {got} - the language path serves its tensors as the carrier's f32 rows, {want}")
}

//! The stack layer `gl` (counted over every stack) sits in; -1 past the last.
def zap_layer_stack(z : GigaamZap; gl : int64) : int64 {
    var first = 0l
    for (s in range64(z.n_stack)) {
        first += z.stacks[s].n_layer
        return s if (gl < first)
    }
    return -1l
}

//! the carrier's language conditioning into ``z.lang``: the embedding's slots and width off its table, each layer's FiLM, the
//! late fusion's width; refused by name where the encoder does not serve it (`zap_lang_why`)
def private zap_read_lang(m : GGUFMeta; b : array<uint8> | #; var z : GigaamZap) {
    return if (!zap_multilingual(m))
    let ti = gguf_find_tensor(m, "lang.embedding.weight")
    gigaam_expect(ZAP_WHO, ti >= 0 && length(m.tensors[ti].dims) == 2, "a language-conditioned carrier (gigaam.lang.*) names no two-axis 'lang.embedding.weight'")
    var lg = ZapLang(dim = m.tensors[ti].dims[0], n_slot = m.tensors[ti].dims[1])
    zap_lang_tensor(m, "lang.embedding.weight", lg.dim, lg.n_slot)
    var inscope codes <- zap_lang_codes(m, b)
    lg.default_slot = zap_lang_slot(codes, gguf_str_or(m, b, "gigaam.lang.default", ZAP_AUTO))
    var named = 0l
    for (gl in range64(zap_layers(z))) {
        let w = 2l * z.stacks[zap_layer_stack(z, gl)].dim
        continue if (gguf_find_tensor(m, "lang.film.{gl}.weight") < 0 || lg.n_film >= int64(ZAP_MAX_FILMS))
        zap_lang_tensor(m, "lang.film.{gl}.weight", lg.dim, w)
        zap_lang_tensor(m, "lang.film.{gl}.bias", w, 0l)
        lg.film_layer[lg.n_film] = gl
        lg.n_film++
    }
    for (t in m.tensors) {
        named += starts_with(t.name, "lang.film.") && ends_with(t.name, ".weight") ? 1l : 0l
    }
    let why = zap_lang_why(lg, long_length(codes), named)
    gigaam_expect(ZAP_WHO, empty(why), why)
    lg.hidden = zap_read_fusion(m, z.d_model, lg.dim)
    z.lang = lg
}

//! the late fusion's hidden width off its tensors, each checked
def private zap_read_fusion(m : GGUFMeta; d_model, dim : int64) : int64 {
    let fi = gguf_find_tensor(m, "lang.fusion.in.weight")
    gigaam_expect(ZAP_WHO, fi >= 0 && length(m.tensors[fi].dims) == 2, "the carrier names no two-axis 'lang.fusion.in.weight' - the encoder serves a language conditioning with its late fusion")
    let hidden = m.tensors[fi].dims[1]
    zap_lang_tensor(m, "lang.fusion.in.weight", d_model + dim, hidden)
    zap_lang_tensor(m, "lang.fusion.in.bias", hidden, 0l)
    zap_lang_tensor(m, "lang.fusion.out.weight", hidden, d_model)
    zap_lang_tensor(m, "lang.fusion.out.bias", d_model, 0l)
    return hidden
}

def private zap_ints(m : GGUFMeta; b : array<uint8> | #; key : string; n : int64) : array<int64> {
    gigaam_expect(ZAP_WHO, gguf_has(m, key), "the carrier names no '{key}'")
    var a <- gguf_i32_array(m, b, key)
    gigaam_expect(ZAP_WHO, n < 0l || long_length(a) == n, "'{key}' names {length(a)} values, the stacks {n}")
    return <- a
}

//! The Zapformer's hparams off the carrier's `gigaam.zap.*` keys and its language conditioning off its `gigaam.lang.*` keys and
//! `lang.*` tensors, every size from the file; refuses what the encoder does not serve by name.
def zap_read(m : GGUFMeta; b : array<uint8> | #; d_model, n_mel : int64; rope_base : float) : GigaamZap {
    var z = GigaamZap(d_model = d_model, n_mel = n_mel, rope_base = rope_base)
    let ds <- zap_ints(m, b, "gigaam.zap.downsampling", -1l)
    let n = long_length(ds)
    gigaam_expect(ZAP_WHO, n >= 1l && n <= int64(ZAP_MAX_STACKS), "{n} stacks - 1 to {ZAP_MAX_STACKS} are served")
    let dims <- zap_ints(m, b, "gigaam.zap.dim", n)
    let layers <- zap_ints(m, b, "gigaam.zap.n_layers", n)
    let heads <- zap_ints(m, b, "gigaam.zap.n_heads", n)
    let qds <- zap_ints(m, b, "gigaam.zap.query_head_dim", n)
    let vds <- zap_ints(m, b, "gigaam.zap.value_head_dim", n)
    let mults <- zap_ints(m, b, "gigaam.zap.ff_multiple", n)
    let kernels <- zap_ints(m, b, "gigaam.zap.conv_kernel", n)
    let chans <- zap_ints(m, b, "gigaam.zap.frontend_channels", 3l)
    gigaam_expect(ZAP_WHO, gguf_has(m, "gigaam.zap.proj_scale"), "the carrier names no 'gigaam.zap.proj_scale'")
    let scales <- gguf_f32_array(m, b, "gigaam.zap.proj_scale")
    gigaam_expect(ZAP_WHO, long_length(scales) == n, "'gigaam.zap.proj_scale' names {length(scales)} values, the stacks {n}")
    z.n_stack = n
    for (s in range64(n)) {
        z.stacks[s] = ZapStack(dim = dims[s], n_layer = layers[s], n_head = heads[s], qd = qds[s], vd = vds[s], ds = ds[s],
            ff = dims[s] * mults[s], conv_k = kernels[s], proj_scale = scales[s])
    }
    z.ch1 = chans[0]
    z.ch2 = chans[1]
    z.ch3 = chans[2]
    let act = gguf_str_or(m, b, "gigaam.zap.activation", "silu")
    gigaam_expect(ZAP_WHO, act == "silu" || act == "swish", "activation '{act}' is neither silu nor swish")
    z.act = act == "silu" ? ZapAct.silu : ZapAct.swish
    gigaam_expect(ZAP_WHO, gguf_has(m, "gigaam.zap.norm_eps"), "the carrier names no 'gigaam.zap.norm_eps'")
    z.norm_eps = gguf_f32(m, b, "gigaam.zap.norm_eps")
    z.max_symbols = gguf_has(m, "gigaam.max_symbols") ? int(gguf_int(m, b, "gigaam.max_symbols")) : ZAP_MAX_SYMBOLS
    zap_check(z)
    zap_read_lang(m, b, z)
    return z
}

//! Refuses a geometry the encoder does not serve: the fold takes downsampling 1 or 2, one head width serves q and v, the
//! Q8_0 blocks tile every GEMM row.
def zap_check(z : GigaamZap) {
    gigaam_expect(ZAP_WHO, z.d_model % Q8_BLOCK_ELEMS == 0l, "d_model {z.d_model} is not a multiple of {Q8_BLOCK_ELEMS} - the Q8_0 blocks tile it")
    for (s in range64(z.n_stack)) {
        let st = z.stacks[s]
        let at = "stack {s}"
        gigaam_expect(ZAP_WHO, st.ds == 1l || st.ds == 2l, "{at}: downsampling {st.ds} - the fold serves 1 and 2 (no folded row is all padding)")
        gigaam_expect(ZAP_WHO, st.qd == st.vd, "{at}: query head {st.qd} and value head {st.vd} differ - the attention takes one head width")
        gigaam_expect(ZAP_WHO, st.qd % 2l == 0l && st.qd > 0l, "{at}: query head {st.qd} is not even - the rotary pairs need an even head")
        gigaam_expect(ZAP_WHO, st.dim % Q8_BLOCK_ELEMS == 0l && st.ff % Q8_BLOCK_ELEMS == 0l && (st.n_head * st.vd) % Q8_BLOCK_ELEMS == 0l,
            "{at}: dim {st.dim}, ff {st.ff} or heads x value head {st.n_head * st.vd} is not a multiple of {Q8_BLOCK_ELEMS} - the Q8_0 blocks tile them")
        gigaam_expect(ZAP_WHO, st.n_layer > 0l && st.n_head > 0l, "{at}: {st.n_layer} layers of {st.n_head} heads")
        gigaam_expect(ZAP_WHO, st.conv_k == 0l || st.conv_k % 2l == 1l, "{at}: conv kernel {st.conv_k} is even - no centered pad")
    }
}

//! The encoder layers over every stack.
def zap_layers(z : GigaamZap) : int64 {
    var n = 0l
    for (s in range64(z.n_stack)) {
        n += z.stacks[s].n_layer
    }
    return n
}

//! the GEMMs a layer of the stack holds: nine with its conv module, five without
def zap_layer_seats(st : ZapStack) : int64 => st.conv_k > 0l ? 9l : 5l

def private zap_aux_stride(st : ZapStack) : int64 {
    let base = st.ff + 4l * st.dim + 2l * st.n_head * st.qd + 3l * st.n_head * st.vd
    return base + (st.conv_k > 0l ? (st.conv_k + 6l) * st.dim + st.ff : 0l)
}

def private zap_gemm_stride(st : ZapStack) : int64 {
    let hv = st.n_head * st.vd
    let base = 2l * st.ff * st.dim + 2l * st.n_head * st.qd * st.dim + 4l * hv * st.dim
    return base + (st.conv_k > 0l ? 3l * st.dim * st.dim + 2l * st.ff * st.dim : 0l)
}

//! A stack's input width: its downsampling's frames folded into one row.
def zap_stack_width(z : GigaamZap; s : int64) : int64 => z.stacks[s].ds * z.d_model

//! The rows `tt` frames fold into at a stack's downsampling `ds`, a short last group a row of its own.
def zap_stack_rows(tt, ds : int64) : int64 => (tt + ds - 1l) / ds

//! The slot a session conditions on: the one it asked, else the carrier's default.
def zap_session_slot(z : GigaamZap; zs : ZapState) : int64 => zs.lang_ask < 0l ? z.lang.default_slot : zs.lang_ask

//! a layout cursor's next `n` elements: where they start, the cursor moved past them
def gigaam_take(var cursor : int64&; n : int64) : int64 {
    let at = cursor
    cursor += n
    return at
}

def private zap_take_gemm(var g, k : int64&; n : int64) : ZapGemm {
    let r = ZapGemm(off = g, seat = k)
    g += n
    k++
    return r
}

//! One layer's f32 rows (in ``blob``) and GEMMs; a stack with no conv module leaves its conv and ff2 slots -1.
struct ZapLayerOffs {
    ff1_in_b : int64
    ff1_out_b : int64
    attn_norm : int64
    qk_b : int64
    vg_b : int64
    out_b : int64
    conv_in_b : int64 = -1l
    dw_w : int64 = -1l      //!< tap-major [k][dim]
    dw_b : int64 = -1l
    conv_mean : int64 = -1l
    conv_out_b : int64 = -1l
    ff2_in_b : int64 = -1l
    ff2_out_b : int64 = -1l
    norm : int64
    ff1_in : ZapGemm
    ff1_out : ZapGemm
    qk : ZapGemm
    vg : ZapGemm
    out : ZapGemm
    conv_in : ZapGemm
    conv_out : ZapGemm
    ff2_in : ZapGemm
    ff2_out : ZapGemm
}

//! Layer `l` of stack `s`: its rows' offsets in ``blob``, its GEMMs' offsets past the GEMM base and its seats.
def zap_layer_offs(z : GigaamZap; s, l : int64) : ZapLayerOffs {
    let st = z.stacks[s]
    let d = st.dim
    let hq = st.n_head * st.qd
    let hv = st.n_head * st.vd
    var a = st.aux0 + st.n_layer + 2l + l * zap_aux_stride(st)
    var g = z.gemm_base + st.gemm0 + 2l * d * zap_stack_width(z, s) + l * zap_gemm_stride(st)
    var k = st.seat0 + 2l + l * zap_layer_seats(st)
    var r = ZapLayerOffs()   // nolint:STYLE013 - each offset is the cursor after the take before it: a constructor's argument order is undefined
    r.ff1_in_b = gigaam_take(a, st.ff)
    r.ff1_out_b = gigaam_take(a, d)
    r.attn_norm = gigaam_take(a, d)
    r.qk_b = gigaam_take(a, 2l * hq)
    r.vg_b = gigaam_take(a, 3l * hv)
    r.out_b = gigaam_take(a, d)
    r.ff1_in = zap_take_gemm(g, k, st.ff * d)
    r.ff1_out = zap_take_gemm(g, k, d * st.ff)
    r.qk = zap_take_gemm(g, k, 2l * hq * d)
    r.vg = zap_take_gemm(g, k, 3l * hv * d)
    r.out = zap_take_gemm(g, k, d * hv)
    if (st.conv_k > 0l) {
        r.conv_in_b = gigaam_take(a, 2l * d)
        r.dw_w = gigaam_take(a, st.conv_k * d)
        r.dw_b = gigaam_take(a, d)
        r.conv_mean = gigaam_take(a, d)
        r.conv_out_b = gigaam_take(a, d)
        r.ff2_in_b = gigaam_take(a, st.ff)
        r.ff2_out_b = gigaam_take(a, d)
        r.conv_in = zap_take_gemm(g, k, 2l * d * d)
        r.conv_out = zap_take_gemm(g, k, d * d)
        r.ff2_in = zap_take_gemm(g, k, st.ff * d)
        r.ff2_out = zap_take_gemm(g, k, d * st.ff)
    }
    r.norm = gigaam_take(a, d)
    return r
}

//! Stack `s`'s proj GEMM into the stack: the carrier's own tensor, unscaled.
[arch(at="../ARCHITECTURE_IMAGE_LEDGER.md#zap-two-projections")]
def zap_proj_in(z : GigaamZap; s : int64) : ZapGemm {
    let st = z.stacks[s]
    return ZapGemm(off = z.gemm_base + st.gemm0, seat = st.seat0)
}

//! Stack `s`'s proj_t GEMM out of the stack: the transpose the carrier stores behind proj, unscaled.
[arch(at="../ARCHITECTURE_IMAGE_LEDGER.md#zap-two-projections")]
def zap_proj_out(z : GigaamZap; s : int64) : ZapGemm {
    let st = z.stacks[s]
    return ZapGemm(off = z.gemm_base + st.gemm0 + st.dim * zap_stack_width(z, s), seat = st.seat0 + 1l)
}

//! The front's three convs, each its weight [cout][cin * 9] then its bias.
struct ZapConvOffs {
    c1_w : int64 = -1l
    c1_b : int64 = -1l
    c2_w : int64 = -1l
    c2_b : int64 = -1l
    c3_w : int64 = -1l
    c3_b : int64 = -1l
}

//! The front's f32 rows in ``blob``: the three convs (-1 where they ride the rows plane), the ConvNeXt's depthwise conv and
//! two pointwise GEMMs, the output GEMM.
struct ZapFrontOffs {
    conv : ZapConvOffs = ZapConvOffs()
    dw_w : int64
    dw_b : int64
    pw1_w : int64
    pw1_b : int64
    pw2_w : int64
    pw2_b : int64
    out_w : int64
    out_b : int64
}

//! The front's mel columns after its two stride-2 convs.
def zap_front_width(z : GigaamZap) : int64 => conv_k3_out_w(ZAP_K2, conv_k3_out_w(ZAP_K2, conv_k3_out_w(ZAP_K1, z.n_mel)))

//! the three convs laid from the cursor `a`
def private zap_conv_take(z : GigaamZap; var a : int64&) : ZapConvOffs {
    let (c1, c2, c3) = (z.ch1, z.ch2, z.ch3)
    var r = ZapConvOffs()   // nolint:STYLE013 - each offset is the cursor after the take before it: a constructor's argument order is undefined
    r.c1_w = gigaam_take(a, c1 * 9l)
    r.c1_b = gigaam_take(a, c1)
    r.c2_w = gigaam_take(a, c2 * c1 * 9l)
    r.c2_b = gigaam_take(a, c2)
    r.c3_w = gigaam_take(a, c3 * c2 * 9l)
    r.c3_b = gigaam_take(a, c3)
    return r
}

//! The three convs in a GPU staging's rows plane (``front_on_rows``), from its start in conv order.
def zap_front_rows(z : GigaamZap) : ZapConvOffs {
    var a = 0l
    return zap_conv_take(z, a)
}

//! The floats the three convs take: the rows plane's length where they ride it.
def zap_front_rows_n(z : GigaamZap) : int64 => zap_front_rows(z).c3_b + z.ch3

def zap_front_offs(z : GigaamZap) : ZapFrontOffs {
    var a = z.front
    let c3 = z.ch3
    var r = ZapFrontOffs()
    if (!z.front_on_rows) {
        r.conv = zap_conv_take(z, a)
    }
    r.dw_w = gigaam_take(a, c3 * 9l)
    r.dw_b = gigaam_take(a, c3)
    r.pw1_w = gigaam_take(a, 3l * c3 * c3)
    r.pw1_b = gigaam_take(a, 3l * c3)
    r.pw2_w = gigaam_take(a, 3l * c3 * c3)
    r.pw2_b = gigaam_take(a, c3)
    r.out_w = gigaam_take(a, z.d_model * c3 * zap_front_width(z))
    r.out_b = gigaam_take(a, z.d_model)
    return r
}

//! Lays the encoder's f32 rows at the cursor `ao` (the front, the out norm, each stack's scalars and layer rows) and its GEMMs
//! and seats in layout order; answers the GEMMs' elements. ``gemm_base`` is the caller's to set.
def zap_layout(var z : GigaamZap; var ao : int64&) : int64 {
    z.front = ao
    let fo = zap_front_offs(z)
    ao = fo.out_b + z.d_model
    z.out_norm = gigaam_take(ao, 2l)
    var g = 0l
    var k = 0l
    for (s in range64(z.n_stack)) {
        var st = z.stacks[s]
        st.aux0 = gigaam_take(ao, st.n_layer + 2l + st.n_layer * zap_aux_stride(st))
        st.gemm0 = gigaam_take(g, 2l * st.dim * zap_stack_width(z, s) + st.n_layer * zap_gemm_stride(st))
        st.seat0 = gigaam_take(k, 2l + st.n_layer * zap_layer_seats(st))
        z.stacks[s] = st
    }
    zap_lang_layout(z, ao)
    return g
}

//! The GEMMs' elements past the GEMM base: every stack's projections and layer GEMMs (`zap_layout`'s count).
def zap_gemm_n(z : GigaamZap) : int64 {
    var n = 0l
    for (s in range64(z.n_stack)) {
        let st = z.stacks[s]
        n = max(n, st.gemm0 + 2l * st.dim * zap_stack_width(z, s) + st.n_layer * zap_gemm_stride(st))
    }
    return n
}

//! the language rows at the cursor `ao`: the embedding, each FiLM's weight and bias, the late fusion's two GEMMs and biases
def private zap_lang_layout(var z : GigaamZap; var ao : int64&) {
    return if (z.lang.n_slot == 0l)
    var lg = z.lang
    lg.emb = gigaam_take(ao, lg.n_slot * lg.dim)
    for (j in range64(lg.n_film)) {
        let w = zap_film_width(z, j)
        lg.film[j] = gigaam_take(ao, w * lg.dim + w)
    }
    lg.fuse = gigaam_take(ao, lg.hidden * (z.d_model + lg.dim) + lg.hidden + z.d_model * lg.hidden + z.d_model)
    z.lang = lg
}

//! FiLM `j`'s [gamma | beta] width: twice its stack's dim.
def zap_film_width(z : GigaamZap; j : int64) : int64 => 2l * z.stacks[zap_layer_stack(z, z.lang.film_layer[j])].dim

//! The late fusion's rows in ``blob``.
struct ZapFuseOffs {
    in_w : int64
    in_b : int64
    out_w : int64
    out_b : int64
}

def zap_fuse_offs(z : GigaamZap) : ZapFuseOffs {
    let lg = z.lang
    let in_b = lg.fuse + lg.hidden * (z.d_model + lg.dim)
    let out_w = in_b + lg.hidden
    return ZapFuseOffs(in_w = lg.fuse, in_b = in_b, out_w = out_w, out_b = out_w + z.d_model * lg.hidden)
}

//! What plane a tensor of the encoder lands in: f32 rows as stored, depthwise taps permuted tap-major, a GEMM in the lane's
//! plane, a front conv's f32 rows as stored in a GPU staging's rows plane (``front_on_rows``).
enum ZapTensorKind {
    rows
    taps
    gemm
    front_rows
}

//! One encoder tensor's place: ``off`` in ``blob`` (rows, taps) or past the GEMM base (gemm); a GEMM's input ``width`` and
//! seat, the taps' channels in ``width`` and their count in ``taps``.
struct ZapTensor {
    name : string
    kind : ZapTensorKind
    off : int64
    n : int64
    width : int64
    seat : int64
    taps : int64
}

def private zap_rows(var ts : array<ZapTensor>; name : string; off, n : int64) {
    ts |> push(ZapTensor(name = name, kind = ZapTensorKind.rows, off = off, n = n))
}

def private zap_gemm(var ts : array<ZapTensor>; z : GigaamZap; name : string; g : ZapGemm; width, rows : int64) {
    ts |> push(ZapTensor(name = name, kind = ZapTensorKind.gemm, off = g.off - z.gemm_base, n = width * rows, width = width, seat = g.seat))
}

//! Every encoder tensor the image serves, its GEMMs in seat order; the carrier's RoPE tables are not among them (`zap_rope_fill`).
def zap_tensors(z : GigaamZap) : array<ZapTensor> {
    var ts : array<ZapTensor>
    let fo = zap_front_offs(z)
    let (c1, c2, c3) = (z.ch1, z.ch2, z.ch3)
    let co = z.front_on_rows ? zap_front_rows(z) : fo.conv
    let convs <- [("conv1.weight", co.c1_w, c1 * 9l), ("conv1.bias", co.c1_b, c1), ("conv2.weight", co.c2_w, c2 * c1 * 9l),
        ("conv2.bias", co.c2_b, c2), ("conv3.weight", co.c3_w, c3 * c2 * 9l), ("conv3.bias", co.c3_b, c3)]
    let ck = z.front_on_rows ? ZapTensorKind.front_rows : ZapTensorKind.rows
    ts |> push_from([for (f in convs); ZapTensor(name = "encoder.pre.{f._0}", kind = ck, off = f._1, n = f._2)])
    let fronts <- [("convnext.dw.weight", fo.dw_w, c3 * 9l), ("convnext.dw.bias", fo.dw_b, c3), ("convnext.pw1.weight", fo.pw1_w, 3l * c3 * c3),
        ("convnext.pw1.bias", fo.pw1_b, 3l * c3), ("convnext.pw2.weight", fo.pw2_w, 3l * c3 * c3), ("convnext.pw2.bias", fo.pw2_b, c3),
        ("out.weight", fo.out_w, z.d_model * c3 * zap_front_width(z)), ("out.bias", fo.out_b, z.d_model)]
    for (f in fronts) {
        zap_rows(ts, "encoder.pre.{f._0}", f._1, f._2)
    }
    zap_rows(ts, "encoder.out_norm.scale", z.out_norm, 1l)
    zap_rows(ts, "encoder.out_norm.eps", z.out_norm + 1l, 1l)
    for (s in range64(z.n_stack)) {
        zap_stack_tensors(ts, z, s)
    }
    zap_lang_tensors(ts, z)
    return <- ts
}

//! the language conditioning's tensors, each the carrier's f32 rows (`#gigaam-zap-language`)
def private zap_lang_tensors(var ts : array<ZapTensor>; z : GigaamZap) {
    let lg = z.lang
    return if (lg.n_slot == 0l)
    zap_rows(ts, "lang.embedding.weight", lg.emb, lg.n_slot * lg.dim)
    for (j in range64(lg.n_film)) {
        let w = zap_film_width(z, j)
        zap_rows(ts, "lang.film.{lg.film_layer[j]}.weight", lg.film[j], w * lg.dim)
        zap_rows(ts, "lang.film.{lg.film_layer[j]}.bias", lg.film[j] + w * lg.dim, w)
    }
    let fo = zap_fuse_offs(z)
    zap_rows(ts, "lang.fusion.in.weight", fo.in_w, lg.hidden * (z.d_model + lg.dim))
    zap_rows(ts, "lang.fusion.in.bias", fo.in_b, lg.hidden)
    zap_rows(ts, "lang.fusion.out.weight", fo.out_w, z.d_model * lg.hidden)
    zap_rows(ts, "lang.fusion.out.bias", fo.out_b, z.d_model)
}

def private zap_stack_tensors(var ts : array<ZapTensor>; z : GigaamZap; s : int64) {
    let st = z.stacks[s]
    let sp = "encoder.stacks.{s}."
    let w = zap_stack_width(z, s)
    let d = st.dim
    let hq = st.n_head * st.qd
    let hv = st.n_head * st.vd
    zap_rows(ts, "{sp}input_scale", st.aux0, 1l)
    zap_rows(ts, "{sp}residual_scales", st.aux0 + 1l, st.n_layer + 1l)
    zap_gemm(ts, z, "{sp}proj.weight", zap_proj_in(z, s), w, d)
    zap_gemm(ts, z, "{sp}proj_t.weight", zap_proj_out(z, s), d, w)
    for (l in range64(st.n_layer)) {
        let lo = zap_layer_offs(z, s, l)
        let lp = "{sp}layers.{l}."
        zap_rows(ts, "{lp}ff1.in.bias", lo.ff1_in_b, st.ff)
        zap_rows(ts, "{lp}ff1.out.bias", lo.ff1_out_b, d)
        zap_rows(ts, "{lp}attn.norm.weight", lo.attn_norm, d)
        zap_rows(ts, "{lp}attn.qk.bias", lo.qk_b, 2l * hq)
        zap_rows(ts, "{lp}attn.vg.bias", lo.vg_b, 3l * hv)
        zap_rows(ts, "{lp}attn.out.bias", lo.out_b, d)
        zap_rows(ts, "{lp}norm.weight", lo.norm, d)
        zap_gemm(ts, z, "{lp}ff1.in.weight", lo.ff1_in, d, st.ff)
        zap_gemm(ts, z, "{lp}ff1.out.weight", lo.ff1_out, st.ff, d)
        zap_gemm(ts, z, "{lp}attn.qk.weight", lo.qk, d, 2l * hq)
        zap_gemm(ts, z, "{lp}attn.vg.weight", lo.vg, d, 3l * hv)
        zap_gemm(ts, z, "{lp}attn.out.weight", lo.out, hv, d)
        continue if (st.conv_k == 0l)
        zap_rows(ts, "{lp}conv.in.bias", lo.conv_in_b, 2l * d)
        ts |> push(ZapTensor(name = "{lp}conv.dw.weight", kind = ZapTensorKind.taps, off = lo.dw_w, n = st.conv_k * d, width = d, taps = st.conv_k))
        zap_rows(ts, "{lp}conv.dw.bias", lo.dw_b, d)
        zap_rows(ts, "{lp}conv.mean.weight", lo.conv_mean, d)
        zap_rows(ts, "{lp}conv.out.bias", lo.conv_out_b, d)
        zap_rows(ts, "{lp}ff2.in.bias", lo.ff2_in_b, st.ff)
        zap_rows(ts, "{lp}ff2.out.bias", lo.ff2_out_b, d)
        zap_gemm(ts, z, "{lp}conv.in.weight", lo.conv_in, d, 2l * d)
        zap_gemm(ts, z, "{lp}conv.out.weight", lo.conv_out, d, d)
        zap_gemm(ts, z, "{lp}ff2.in.weight", lo.ff2_in, d, st.ff)
        zap_gemm(ts, z, "{lp}ff2.out.weight", lo.ff2_out, st.ff, d)
    }
}

//! Every encoder GEMM tensor's name off the carrier's keys alone, in seat order - the lane peek, which reads no tensor.
def zap_gemm_names(m : GGUFMeta; b : array<uint8> | #) : array<string> {
    var z = zap_read(m, b, gguf_int(m, b, "gigaam.d_model"), gguf_int(m, b, "gigaam.n_mels"), 10000.0)
    var ao = 0l
    zap_layout(z, ao)
    var ts <- zap_tensors(z)
    var names <- [for (t in ts); t.name; where t.kind == ZapTensorKind.gemm]
    delete ts
    return <- names
}

//! The encoder frames `n_len` mel frames give: the causal conv keeps them, each stride-2 conv halves them rounding up.
def zap_frames(n_len : int64) : int64 => n_len <= 0l ? 0l : conv_k3_out_h(ZAP_K2, conv_k3_out_h(ZAP_K2, conv_k3_out_h(ZAP_K1, n_len)))

def private zap_scan(zs : ZapState; tag : string; x : array<float>; span : RowSpan; cols, rows : int64) {
    if (zs.scan_on) {
        zap_scan_tap(zs, tag, x, span, cols, rows)
    }
}

//! a test's stage scan handed the rows of `tag`
[cold_path]
def private zap_scan_tap(zs : ZapState; tag : string; x : array<float>; span : RowSpan; cols, rows : int64) {
    invoke(zs.scan, tag, x, span, cols, rows)
}

//! the carrier's activation over `npos` rows of `x`: SiLU, or the shifted Swish `swish` where the carrier takes the Swish pair
def private zap_act_rows(var x : array<float>; d, npos : int64; act : ZapAct; swish : ShiftedSwish) {
    if (act == ZapAct.silu) {
        silu4_batch(x, d, npos)
    } else {
        shifted_swish4_batch(x, d, npos, swish)
    }
}

//! The GEMM `g` over `npos` rows of `x` into `y`: the seat on the kq lane, the element offset on the others.
def private zap_mm(mm : ZapMm; var rq : ZapRq; @scratch var y : array<float>; g : ZapGemm; x : array<float>; n, d, npos : int64) {
    ensure_length(y, npos * d)
    tower_mm_rq(mm, y, mm.kq_lane ? g.seat : g.off, x, rq.xq, rq.xs, rq.xbs, n, d, npos)
}

def private zap_conv3(mm : ZapMm; @scratch var col : array<float>; @scratch var y : array<float>; src : array<float>; iw, ih, cin, cout : int64;
                      k : K3Conv; w_off, b_off : int64; act : ZapAct) {
    let npos = conv_k3_out_h(k, ih) * conv_k3_out_w(k, iw)
    ensure_length(col, npos * cin * 9l)
    unsafe {
        im2col_k3(addr(col[0]), addr<float const?>(src[0]), iw, ih, cin, k)
    }
    ensure_length(y, npos * cout)
    mm_blob_b(y, mm.blob, w_off, col, cin * 9l, cout, npos)
    add_bias_rows(y, mm.blob, b_off, cout, npos)
    zap_act_rows(y, cout, npos, act, SWISH_R)
}

//! The front off `n_len` mel rows [t][n_mel]: the three convs (rows [t][f][c], channels innermost), the ConvNeXt, each frame's
//! [f][c] taken channel-major and the output GEMM into `x` [frames][d_model]; answers the frames.
def zap_front(z : GigaamZap; mm : ZapMm; var zs : ZapState; mel : array<float>; n_len : int64; @scratch var x : array<float>) : int64 {
    return 0l if (n_len <= 0l)
    let fo = zap_front_offs(z)
    let t1 = conv_k3_out_h(ZAP_K1, n_len)
    let w1 = conv_k3_out_w(ZAP_K1, z.n_mel)
    zap_conv3(mm, zs.col, zs.f1, mel, z.n_mel, n_len, 1l, z.ch1, ZAP_K1, fo.conv.c1_w, fo.conv.c1_b, z.act)
    zap_scan(zs, "front_conv1", zs.f1, RowSpan(col = 0l, stride = w1 * z.ch1), w1 * z.ch1, t1)
    let t2 = conv_k3_out_h(ZAP_K2, t1)
    let w2 = conv_k3_out_w(ZAP_K2, w1)
    zap_conv3(mm, zs.col, zs.f2, zs.f1, w1, t1, z.ch1, z.ch2, ZAP_K2, fo.conv.c2_w, fo.conv.c2_b, z.act)
    zap_scan(zs, "front_conv2", zs.f2, RowSpan(col = 0l, stride = w2 * z.ch2), w2 * z.ch2, t2)
    let t3 = conv_k3_out_h(ZAP_K2, t2)
    let w3 = conv_k3_out_w(ZAP_K2, w2)
    zap_conv3(mm, zs.col, zs.f3, zs.f2, w2, t2, z.ch2, z.ch3, ZAP_K2, fo.conv.c3_w, fo.conv.c3_b, z.act)
    zap_scan(zs, "front_conv3", zs.f3, RowSpan(col = 0l, stride = w3 * z.ch3), w3 * z.ch3, t3)
    zap_convnext(z, mm, zs, fo, w3, t3)
    let fw = z.ch3 * w3
    zap_scan(zs, "front_convnext", zs.nx, RowSpan(col = 0l, stride = fw), fw, t3)
    ensure_length(zs.col, t3 * fw)
    channel_major_rows(zs.col, zs.nx, t3, w3, z.ch3)
    ensure_length(x, t3 * z.d_model)
    mm_blob_b(x, mm.blob, fo.out_w, zs.col, fw, z.d_model, t3)
    add_bias_rows(x, mm.blob, fo.out_b, z.d_model, t3)
    zap_scan(zs, "front", x, RowSpan(col = 0l, stride = z.d_model), z.d_model, t3)
    return t3
}

//! The ConvNeXt over the third conv's rows ``zs.f3`` into ``zs.nx``: the causal depthwise 3x3, the two pointwise GEMMs around
//! the inner activation, the residual.
def private zap_convnext(z : GigaamZap; mm : ZapMm; var zs : ZapState; fo : ZapFrontOffs; w3, t3 : int64) {
    let c3 = z.ch3
    let npos = t3 * w3
    dw_conv3_rows(zs.nx, zs.f3, mm.blob, fo.dw_w, fo.dw_b, w3, t3, c3, ZAP_K1)
    ensure_length(zs.nh, npos * 3l * c3)
    mm_blob_b(zs.nh, mm.blob, fo.pw1_w, zs.nx, c3, 3l * c3, npos)
    add_bias_rows(zs.nh, mm.blob, fo.pw1_b, 3l * c3, npos)
    zap_act_rows(zs.nh, 3l * c3, npos, z.act, SWISH_L)
    mm_blob_b(zs.nx, mm.blob, fo.pw2_w, zs.nh, 3l * c3, c3, npos)
    add_bias_rows(zs.nx, mm.blob, fo.pw2_b, c3, npos)
    add_inplace_rows(zs.nx, zs.f3, npos * c3)
}

//! The rotary tables of `n` positions at head width `qd` into ``zs.rope_cos``/``zs.rope_sin`` ([n][qd / 2]).
[never_fast_math, arch(at="../ARCHITECTURE_MEDIA_ZAPFORMER.md#gigaam-zap-rope")]
def zap_rope_fill(var zs : ZapState; qd, n : int64; base : float) {
    return if (zs.rope_qd == qd && zs.rope_n >= n)
    let half = qd / 2l
    ensure_length(zs.rope_cos, n * half)
    ensure_length(zs.rope_sin, n * half)
    for (i in range64(half)) {
        let inv = 1.0 / float(pow(double(base), double(float(2l * i) / float(qd))))
        for (p in range64(n)) {
            let a = double(float(p) * inv)
            zs.rope_cos[p * half + i] = f16_to_f32(f32_to_f16(float(cos(a))))
            zs.rope_sin[p * half + i] = f16_to_f32(f32_to_f16(float(sin(a))))
        }
    }
    zs.rope_qd = qd
    zs.rope_n = n
}

//! Stack `s`'s entry over the `tt` rows of `x` [tt][d_model]: the frames folded (a zero half where `tt` does not divide, the
//! rows are the same bytes), the projection into ``zs.stream`` and ``zs.bypass``, the rotary tables;
//! answers the stack's rows (`#gigaam-zap-fold`).
[arch(at="../ARCHITECTURE_MEDIA_ZAPFORMER.md#gigaam-zap-fold")]
def zap_stack_open(z : GigaamZap; mm : ZapMm; var zs : ZapState; s : int64; @scratch var x : array<float>; tt : int64) : int64 {
    let st = z.stacks[s]
    let w = zap_stack_width(z, s)
    let ts = zap_stack_rows(tt, st.ds)
    ensure_length(x, ts * w)
    for (i in range64(tt * z.d_model, ts * w)) {
        x[i] = 0.0
    }
    zap_scan(zs, "stack_in", x, RowSpan(col = 0l, stride = w), w, ts)
    let n = ts * st.dim
    zap_mm(mm, zs.rq, zs.stream, zap_proj_in(z, s), x, w, st.dim, ts)
    ensure_length(zs.bypass, n)
    unsafe {
        scale_inplace(addr(zs.stream[0]), st.proj_scale, n)
        zap_scan(zs, "stack_proj", zs.stream, RowSpan(col = 0l, stride = st.dim), st.dim, ts)
        copy_floats(addr(zs.bypass[0]), addr<float const?>(zs.stream[0]), n)
        scale_inplace(addr(zs.bypass[0]), mm.blob[st.aux0 + 1l], n)
        scale_inplace(addr(zs.stream[0]), mm.blob[st.aux0], n)
    }
    zap_rope_fill(zs, st.qd, ts, z.rope_base)
    return ts
}

//! Layer `l`'s output in the stream added onto stack `s`'s bypass at its residual scale - the hook point after a layer.
def zap_stack_bypass(z : GigaamZap; mm : ZapMm; var zs : ZapState; s, l, ts : int64) {
    let st = z.stacks[s]
    unsafe {
        axpy(addr(zs.bypass[0]), addr<float const?>(zs.stream[0]), mm.blob[st.aux0 + 2l + l], ts * st.dim)
    }
}

//! Stack `s`'s exit: the bypass's transposed projection added onto `x`'s `ts` folded rows, which unfold in place.
def zap_stack_close(z : GigaamZap; mm : ZapMm; var zs : ZapState; s : int64; var x : array<float>; ts : int64) {
    let st = z.stacks[s]
    let w = zap_stack_width(z, s)
    zap_scan(zs, "stack_bypass", zs.bypass, RowSpan(col = 0l, stride = st.dim), st.dim, ts)
    zap_mm(mm, zs.rq, zs.t, zap_proj_out(z, s), zs.bypass, st.dim, w, ts)
    scale_inplace(unsafe(addr(zs.t[0])), st.proj_scale, ts * w)
    zap_scan(zs, "stack_proj_t", zs.t, RowSpan(col = 0l, stride = w), w, ts)
    add_inplace_rows(x, zs.t, ts * w)
    zap_scan(zs, "stack_out", x, RowSpan(col = 0l, stride = w), w, ts)
}

def private zap_ffn(mm : ZapMm; var rq : ZapRq; @scratch var h, out : array<float>; x : array<float>; gin, gout : ZapGemm; bin, bout : int64;
                    d, ff, ts : int64; act : ZapAct) {
    zap_mm(mm, rq, h, gin, x, d, ff, ts)
    add_bias_rows(h, mm.blob, bin, ff, ts)
    zap_act_rows(h, ff, ts, act, SWISH_R)
    zap_mm(mm, rq, out, gout, h, ff, d, ts)
    add_bias_rows(out, mm.blob, bout, d, ts)
}

//! Layer `l` of stack `s` over the `ts` rows of the stream ``zs.stream``, in place (`#gigaam-zapformer`): the first FFN, the gated
//! rotary attention, the conv module and the second FFN where the stack has them, then the quarter blend and its RMSNorm.
[arch(at="../ARCHITECTURE_MEDIA_ZAPFORMER.md#gigaam-zapformer")]
def zap_layer(z : GigaamZap; mm : ZapMm; var zs : ZapState; s, l, ts : int64) {
    let st = z.stacks[s]
    let d = st.dim
    let n = ts * d
    let lo = zap_layer_offs(z, s, l)
    let rows = RowSpan(col = 0l, stride = d)
    ensure_length(zs.x0, n)
    unsafe {
        copy_floats(addr(zs.x0[0]), addr<float const?>(zs.stream[0]), n)
    }
    zap_ffn(mm, zs.rq, zs.h, zs.t, zs.x0, lo.ff1_in, lo.ff1_out, lo.ff1_in_b, lo.ff1_out_b, d, st.ff, ts, z.act)
    zap_scan(zs, "ff1", zs.t, rows, d, ts)
    add_inplace_rows(zs.stream, zs.t, n)
    zap_attention(z, mm, zs, st, lo, ts)
    if (st.conv_k > 0l) {
        zap_conv_module(z, mm, zs, st, lo, ts)
        zap_ffn(mm, zs.rq, zs.h, zs.t, zs.stream, lo.ff2_in, lo.ff2_out, lo.ff2_in_b, lo.ff2_out_b, d, st.ff, ts, z.act)
        zap_scan(zs, "ff2", zs.t, rows, d, ts)
        add_inplace_rows(zs.stream, zs.t, n)
    }
    unsafe {
        axpy(addr(zs.stream[0]), addr<float const?>(zs.x0[0]), -1.0, n)
        scale_inplace(addr(zs.stream[0]), 0.25, n)
    }
    add_inplace_rows(zs.stream, zs.x0, n)
    zap_scan(zs, "mix", zs.stream, rows, d, ts)
    rms_rows(zs.stream, zs.stream, mm.blob, lo.norm, d, ts, z.norm_eps)
}

//! q and k off the normed layer input, rotated; v and its two gates off the stream; the attention, its output gate and
//! projection onto the stream.
def private zap_attention(z : GigaamZap; mm : ZapMm; var zs : ZapState; st : ZapStack; lo : ZapLayerOffs; ts : int64) {
    let d = st.dim
    let hq = st.n_head * st.qd
    let hv = st.n_head * st.vd
    ensure_length(zs.t, ts * d)
    rms_rows(zs.t, zs.x0, mm.blob, lo.attn_norm, d, ts, z.norm_eps)
    zap_scan(zs, "qk_norm", zs.t, RowSpan(col = 0l, stride = d), d, ts)
    zap_mm(mm, zs.rq, zs.qk, lo.qk, zs.t, d, 2l * hq, ts)
    add_bias_rows(zs.qk, mm.blob, lo.qk_b, 2l * hq, ts)
    zap_scan(zs, "q", zs.qk, RowSpan(col = 0l, stride = 2l * hq), hq, ts)
    zap_scan(zs, "k", zs.qk, RowSpan(col = hq, stride = 2l * hq), hq, ts)
    rope_norm_tab_rows(zs.qk, ts, 2l * st.n_head, st.qd, zs.rope_cos, zs.rope_sin)
    zap_scan(zs, "q_rope", zs.qk, RowSpan(col = 0l, stride = 2l * hq), hq, ts)
    zap_scan(zs, "k_rope", zs.qk, RowSpan(col = hq, stride = 2l * hq), hq, ts)
    zap_mm(mm, zs.rq, zs.vg, lo.vg, zs.stream, d, 3l * hv, ts)
    add_bias_rows(zs.vg, mm.blob, lo.vg_b, 3l * hv, ts)
    let vrow = RowSpan(col = 0l, stride = 3l * hv)
    zap_scan(zs, "vg", zs.vg, vrow, 3l * hv, ts)
    sigmoid_gate_rows(zs.vg, vrow, zs.vg, vrow, zs.vg, RowSpan(col = hv, stride = 3l * hv), hv, ts)
    zap_scan(zs, "v_gated", zs.vg, vrow, hv, ts)
    ensure_length(zs.core, ts * hv)
    let crow = RowSpan(col = 0l, stride = hv)
    attention_bidir_rows(zs.core, crow, zs.qk, RowSpan(col = 0l, stride = 2l * hq), zs.qk, RowSpan(col = hq, stride = 2l * hq),
        zs.vg, vrow, zs.hp, zs.att, ts, st.n_head, st.qd, 1.0 / sqrt(float(st.qd)))
    zap_scan(zs, "attn_core", zs.core, crow, hv, ts)
    sigmoid_gate_rows(zs.core, crow, zs.core, crow, zs.vg, RowSpan(col = 2l * hv, stride = 3l * hv), hv, ts)
    zap_mm(mm, zs.rq, zs.t, lo.out, zs.core, hv, d, ts)
    add_bias_rows(zs.t, mm.blob, lo.out_b, d, ts)
    zap_scan(zs, "attn_out", zs.t, RowSpan(col = 0l, stride = d), d, ts)
    add_inplace_rows(zs.stream, zs.t, ts * d)
}

//! The conv module onto the stream: u and its gate off the stream, the weighted mean of u over the rows, the biased depthwise
//! conv of u plus the mean under the gate's sigmoid, the activation and the output GEMM (`#gigaam-zapformer`).
def private zap_conv_module(z : GigaamZap; mm : ZapMm; var zs : ZapState; st : ZapStack; lo : ZapLayerOffs; ts : int64) {
    let d = st.dim
    let rows = RowSpan(col = 0l, stride = d)
    zap_mm(mm, zs.rq, zs.h, lo.conv_in, zs.stream, d, 2l * d, ts)
    add_bias_rows(zs.h, mm.blob, lo.conv_in_b, 2l * d, ts)
    zap_scan(zs, "conv_u", zs.h, RowSpan(col = 0l, stride = 2l * d), d, ts)
    zap_scan(zs, "conv_gate", zs.h, RowSpan(col = d, stride = 2l * d), d, ts)
    ensure_length(zs.u, ts * d)
    unsafe {
        for (r in range64(ts)) {
            copy_floats(addr(zs.u[r * d]), addr<float const?>(zs.h[r * 2l * d]), d)
        }
    }
    col_mean_rows(zs.mean, zs.u, rows, d, ts, mm.blob, lo.conv_mean)
    zap_scan(zs, "conv_mean", zs.mean, rows, d, 1l)
    ensure_length(zs.t, ts * d)
    fc_dw_bias_rows(zs.t, zs.u, mm.blob, lo.dw_w, lo.dw_b, d, ts, st.conv_k)
    zap_scan(zs, "conv_dw", zs.t, rows, d, ts)
    add_bias_rows_at(zs.t, unsafe(addr<float const?>(zs.mean[0])), d, ts)
    sigmoid_gate_rows(zs.t, rows, zs.t, rows, zs.h, RowSpan(col = d, stride = 2l * d), d, ts)
    zap_scan(zs, "conv_gated", zs.t, rows, d, ts)
    zap_act_rows(zs.t, d, ts, z.act, SWISH_R)
    zap_scan(zs, "conv_act", zs.t, rows, d, ts)
    zap_mm(mm, zs.rq, zs.u, lo.conv_out, zs.t, d, d, ts)
    add_bias_rows(zs.u, mm.blob, lo.conv_out_b, d, ts)
    zap_scan(zs, "conv_out", zs.u, rows, d, ts)
    add_inplace_rows(zs.stream, zs.u, ts * d)
}

//! The output norm over the `tt` rows of `x`, in place: x * scale / sqrt(mean(x^2) + eps^2), scale and eps the carrier's rows.
def zap_out_norm(z : GigaamZap; mm : ZapMm; var x : array<float>; tt : int64) {
    let eps = mm.blob[z.out_norm + 1l]
    rms_rows_weightless(x, z.d_model, tt, eps * eps)
    scale_inplace(unsafe(addr(x[0])), mm.blob[z.out_norm], tt * z.d_model)
}

//! The rows `zap_film` reads apart: twice the widest stack's dim.
def zap_film_stride(z : GigaamZap) : int64 {
    var w = 0l
    for (s in range64(z.n_stack)) {
        w = max(w, 2l * z.stacks[s].dim)
    }
    return w
}

//! The language rows of the session's slot (``zs.lang_ask``, the carrier's default where it asks none) - its embedding and
//! each FiLM's 1 + gamma and beta - filled where they hold another slot, so a language change fills them once
//! (`#gigaam-zap-language`).
[arch(at="../ARCHITECTURE_MEDIA_ZAPFORMER.md#gigaam-zap-language")]
def zap_lang_ready(z : GigaamZap; mm : ZapMm; var zs : ZapState) {
    return if (z.lang.n_slot == 0l)
    let slot = zap_session_slot(z, zs)
    return if (zs.lang_at == slot)
    zap_lang_fill(z, mm, zs, slot)
}

[cold_path]
def private zap_lang_fill(z : GigaamZap; mm : ZapMm; var zs : ZapState; slot : int64) {
    let lg = z.lang
    let stride = zap_film_stride(z)
    ensure_length(zs.lang_emb, lg.dim)
    ensure_length(zs.lang_film, lg.n_film * stride)
    ensure_length(zs.t, stride)
    copy_floats(unsafe(addr(zs.lang_emb[0])), plane_at(mm.blob, lg.emb + slot * lg.dim), lg.dim)
    for (j in range64(lg.n_film)) {
        let w = zap_film_width(z, j)
        let d = w / 2l
        mm_blob_b(zs.t, mm.blob, lg.film[j], zs.lang_emb, lg.dim, w, 1l)
        add_bias_rows(zs.t, mm.blob, lg.film[j] + w * lg.dim, w, 1l)
        for (i in range64(d)) {
            zs.lang_film[j * stride + i] = 1.0 + zs.t[i]
            zs.lang_film[j * stride + d + i] = zs.t[d + i]
        }
    }
    zs.lang_at = slot
}

//! The FiLM that follows layer `gl` (counted over every stack), -1 where the carrier names none after it.
def zap_film_of(z : GigaamZap; gl : int64) : int64 {
    var j = -1l
    for (f in range64(z.lang.n_film)) {
        j = z.lang.film_layer[f] == gl ? f : j
    }
    return j
}

//! The FiLM after layer `gl` (counted over every stack) on stack `s`'s `ts` stream rows, in place, where the carrier names one:
//! x * (1 + gamma) + beta, the language's rows (`zap_lang_ready`).
def zap_film(z : GigaamZap; var zs : ZapState; s, gl, ts : int64) {
    let j = zap_film_of(z, gl)
    return if (j < 0l)
    let d = z.stacks[s].dim
    let at = j * zap_film_stride(z)
    unsafe {
        let sp = addr<float const?>(zs.lang_film[at])
        let bp = addr<float const?>(zs.lang_film[at + d])
        for (r in range64(ts)) {
            mul_inplace(addr(zs.stream[r * d]), sp, d)
            add_inplace(addr(zs.stream[r * d]), bp, d)
        }
    }
}

//! The late fusion onto the `tt` output rows of `x`, in place, on a language-conditioned carrier: each row beside the
//! language's embedding through fusion.in, its ReLU and fusion.out, the delta added onto the row.
def zap_lang_fuse(z : GigaamZap; mm : ZapMm; var zs : ZapState; var x : array<float>; tt : int64) {
    let lg = z.lang
    return if (lg.n_slot == 0l)
    let d = z.d_model
    let w = d + lg.dim
    let fo = zap_fuse_offs(z)
    ensure_length(zs.col, tt * w)
    unsafe {
        for (r in range64(tt)) {
            copy_floats(addr(zs.col[r * w]), addr<float const?>(x[r * d]), d)
            copy_floats(addr(zs.col[r * w + d]), addr<float const?>(zs.lang_emb[0]), lg.dim)
        }
    }
    zap_scan(zs, "fusion_in", zs.col, RowSpan(col = 0l, stride = w), w, tt)
    ensure_length(zs.h, tt * lg.hidden)
    mm_blob_b(zs.h, mm.blob, fo.in_w, zs.col, w, lg.hidden, tt)
    bias_relu_rows(zs.h, mm.blob, fo.in_b, lg.hidden, tt)
    zap_scan(zs, "fusion_hidden", zs.h, RowSpan(col = 0l, stride = lg.hidden), lg.hidden, tt)
    ensure_length(zs.t, tt * d)
    mm_blob_b(zs.t, mm.blob, fo.out_w, zs.h, lg.hidden, d, tt)
    add_bias_rows(zs.t, mm.blob, fo.out_b, d, tt)
    zap_scan(zs, "fusion_delta", zs.t, RowSpan(col = 0l, stride = d), d, tt)
    add_inplace_rows(x, zs.t, tt * d)
}

//! The encode off `n_len` mel rows into `x` [frames][d_model]: the front, each stack's layers between its entry and exit, each
//! layer's FiLM before the bypass reads it, the output norm and the late fusion; answers the frames.
def zap_encode(z : GigaamZap; mm : ZapMm; var zs : ZapState; mel : array<float>; n_len : int64; @scratch var x : array<float>) : int64 {
    let tt = zap_front(z, mm, zs, mel, n_len, x)
    return 0l if (tt <= 0l)
    zap_lang_ready(z, mm, zs)
    var gl = 0l
    for (s in range64(z.n_stack)) {
        let ts = zap_stack_open(z, mm, zs, s, x, tt)
        for (l in range64(z.stacks[s].n_layer)) {
            zap_layer(z, mm, zs, s, l, ts)
            zap_film(z, zs, s, gl, ts)
            zap_stack_bypass(z, mm, zs, s, l, ts)
            gl++
        }
        zap_stack_close(z, mm, zs, s, x, ts)
    }
    zap_out_norm(z, mm, x, tt)
    zap_lang_fuse(z, mm, zs, x, tt)
    return tt
}
