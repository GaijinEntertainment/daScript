options gen2
options indenting = 4
options _dasllama_internal = true

//! GigaAM's Zapformer encoder on the GPU homes' tower rails - its descriptor every home's seat reads, its GEMM records in seat
//! order, the device block the discrete homes' flavors mint off a Zapformer carrier's staging, and the chain body generic over
//! the rail: the front, the stacks and the output norm, each stage a test's stop.
module dasllama_tower_chains_zap shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require math
require daslib/f16_cvt   // f32_to_f16, f16_to_f32: the front slab's lossless check
require daslib/math_boost   // round_up: the front convs' 64 lattice
require dasllama/dasllama_kqformat
require dasllama/dasllama_math   // reserve_resize, grow_resize
require dasllama/dasllama_plane
require dasllama/dasllama_convert   // cvt_f32_to_f16_sat_array: the front slab
require dasllama/dasllama_tower
require dasllama/dasllama_gpu_rail   // tower_front16_piece, tower_family_piece
require dasllama/dasllama_gigaam
require dasllama/dasllama_gigaam_zap
require dasllama/dasllama_gpu_tier   // TILE_READ_SLACK: the f16 GEMM's read slack behind its column rows
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_gpu_math   // tower_fc_hsp: the flash tile's head width
require dasllama/dasllama_tower_rail
require dasllama/dasllama_tower_chains   // tower_attn_padded
require dasllama/dasllama_tower_chains_fc   // tower_fc_records_bake, tower_ga_dev_bake, tower_ga_twin_bake, tower_ga_mel, tower_fc_bind_seat
require dasllama/dasllama_asr_types   // CanaryLayerOffs: the v3 chain's layer offsets a home's bake hands on

//! The Zapformer as the device chain reads it off a GPU image: the lane, the planes, the encoder's record and the mel's geometry
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-chain")]
struct TowerZap {
    family : string
    q8 : bool
    f16w : bool          //! the exact lane: every GEMM on the f16 GEMM over the carrier's halfwords, `w_n` of them from the start of `wblob`
    kq_lane : bool       //! the kq lane: a GEMM record a seat of the image's device block
    kq_fmts : uint       //! the kq lane's K-quant members, a bit a format slot
    blob : PlaneF = PlaneF()
    wblob : PlaneU16 = PlaneU16()
    w_off : int64        //! 0: the GEMMs open the halfword plane
    w_n : int64
    n_layer : int64      //! the layers over every stack
    dev_backend : TowerDev
    dev : PlaneU8 = PlaneU8()
    devplan : PlaneI64 = PlaneI64()
    z : GigaamZap = GigaamZap()
    n_mel : int64
    n_fft : int64
    hop : int64
}

//! the Zapformer's descriptor on a home's GPU image, `kq_fmts_piece` its `tower_fc_kq_fmts_piece(home)`
def tower_zap_of(m : GigaamModel; kq_fmts_piece : string) : TowerZap {
    let f16w = !m.q8 && m.gemm_f16
    return TowerZap(family = "gigaam", q8 = m.q8, f16w = f16w, kq_lane = m.kq_lane,
        kq_fmts = m.kq_lane ? uint(tower_dev_word(m.dev, m.devplan, kq_fmts_piece, 0l)) : 0u, blob = m.blob,
        wblob = f16w ? m.wblob : PlaneU16(), w_n = f16w ? zap_gemm_n(m.zap) : 0l, n_layer = zap_layers(m.zap), dev_backend = m.dev_backend, dev = m.dev,
        devplan = m.devplan, z = m.zap, n_mel = m.n_mel, n_fft = m.n_fft, hop = m.hop)
}

//! The Zapformer's GEMM records in seat order (`zap_tensors`): a GEMM's element offset in the lane's GEMM plane, its input width,
//! its output rows
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-chain")]
def tower_zap_recs(z : GigaamZap) : array<Q8Region> {
    var inscope ts <- zap_tensors(z)
    return <- [for (t in ts); Q8Region(woff = z.gemm_base + t.off, n = t.width, rows = t.n / t.width); where t.kind == ZapTensorKind.gemm]
}

let TOWER_ZAP_ROW_LATTICE = 128l   //! a front conv's weight rows in the slab: the widest f16 tile's weight-row tile (the cm2 tile's 128)

//! One front conv as the discrete homes' f16 GEMM reads it: its input channels and outputs, K = cin x 9 on the 64 lattice
//! (`kdp`), its weight rows on `TOWER_ZAP_ROW_LATTICE` (`rowsp`), its weight rows' halfword offset in the front16 slab and its
//! bias row's offset in the fnorm slab, each conv after the one before
struct TowerZapConv {
    cin : int64
    cout : int64
    kdp : int64
    rowsp : int64
    woff : int64
    boff : int64
}

//! the Zapformer front's three convs on the slab's lattices, in order
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-front-slab")]
def tower_zap_convs(z : GigaamZap) : TowerZapConv[3] {
    var r : TowerZapConv[3]
    let ch = fixed_array(1l, z.ch1, z.ch2, z.ch3)
    var wo = 0l
    var bo = 0l
    for (i in range(3)) {
        let kdp = round_up(ch[i] * 9l, 64l)
        let rowsp = round_up(ch[i + 1], TOWER_ZAP_ROW_LATTICE)
        r[i] = TowerZapConv(cin = ch[i], cout = ch[i + 1], kdp = kdp, rowsp = rowsp, woff = wo, boff = bo)
        wo += rowsp * kdp
        bo += ch[i + 1]
    }
    return r
}

//! the front convs' f32 bias slab piece of home `home`, the output norm's ones row behind the biases; the halfword slab is
//! `tower_front16_piece(home, "zap")`
def tower_zap_fnorm_piece(home : string) : string => "{tower_family_piece(home, "zap")}.fnorm"

//! GPU home `dev`'s prefix of the Zapformer's front pieces: a discrete home's piece prefix, `mt` on Metal
def tower_zap_home(dev : TowerDev) : string => dev == TowerDev.metal ? "mt" : tower_dev_piece_prefix(dev)

//! the output norm's ones row's element in the fnorm slab: behind the three convs' biases
def tower_zap_ones_off(z : GigaamZap) : int64 {
    let convs = tower_zap_convs(z)
    return convs[2].boff + convs[2].cout
}

//! the `n` floats of `rows` from `off` are each an f16 value, else the mint panics naming `name` and the element
def private tower_zap_f16_exact(rows : PlaneF; off, n : int64; name : string) {
    for (i in range64(n)) {
        let v = rows[off + i]
        if (f16_to_f32(f32_to_f16(v)) != v) {
            panic("dasLLAMA gigaam zapformer: '{name}' holds {v} at element {i}, which no f16 holds - the discrete homes' front slab is the carrier's convs as halves, and the mint converts none of them with a loss")
        }
    }
}

//! The Zapformer front's slabs for GPU home `home`'s device block off the staging's rows (``devrows``, `zap_front_rows`): the
//! three convs' weights as one f16 slab on its lattices (`tower_zap_convs`, zero pads), their biases and the output norm's ones
//! row as one f32 slab
[cold_path, arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-front-slab"), mint_only(description = "this converts the Zapformer's front convs into a GPU home's padded f16 and f32 slabs")]
def tower_zap_slabs_bake(m : GigaamModel; rows : PlaneF; var b : TowerDevBuild; home : string) {
    let z = m.zap
    if (!z.front_on_rows) {
        panic("dasLLAMA gigaam zapformer: the staging was read for the CPU image - its front convs sit in the f32 plane, and a GPU home's image is minted off a staging read under that home's flavor (`tower_dev_staged`)")
    } elif (rows.n != zap_front_rows_n(z)) {
        panic("dasLLAMA gigaam zapformer: the front convs ride a GPU staging's rows, and they hold {rows.n} floats, not the convs' {zap_front_rows_n(z)}")
    }
    let convs = tower_zap_convs(z)
    let ro = zap_front_rows(z)
    let woffs = fixed_array(ro.c1_w, ro.c2_w, ro.c3_w)
    let boffs = fixed_array(ro.c1_b, ro.c2_b, ro.c3_b)
    let ones = tower_zap_ones_off(z)
    var @exact_size slab, bias : array<float>
    slab |> reserve_resize(convs[2].woff + convs[2].rowsp * convs[2].kdp)
    bias |> reserve_resize(ones + z.d_model)
    for (c, wo, bo, i in convs, woffs, boffs, count()) {
        tower_zap_f16_exact(rows, wo, c.cout * c.cin * 9l, "encoder.pre.conv{i + 1}.weight")
        tower_stage_f32_pad_row_stride(slab, rows, wo, c.woff, c.cout, c.cin * 9l, c.kdp)
        for (j in range64(c.cout)) {
            bias[c.boff + j] = rows[bo + j]
        }
    }
    for (j in range64(z.d_model)) {
        bias[ones + j] = 1.0
    }
    var inscope slab16 <- cvt_f32_to_f16_sat_array(slab)
    delete slab
    tower_dev_put(b, tower_front16_piece(home, "zap"), slab16)
    tower_dev_put(b, tower_zap_fnorm_piece(home), bias)
    delete bias
}

//! The Zapformer front's pieces for discrete home `home`'s device block: its slabs (`tower_zap_slabs_bake`), then the mel's
//! twiddles and window
[cold_path, arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-front-slab"), mint_only(description = "this converts the Zapformer's front convs and mel tables into a discrete home's pieces")]
def tower_zap_front_bake(m : GigaamModel; rows : PlaneF; var b : TowerDevBuild; home : string) : bool {
    tower_zap_slabs_bake(m, rows, b, home)
    return tower_ga_twin_bake(m, b, home)
}

//! the kq lane's seat of each of the `nrec` records off the staging's seats into `gseats`, none on another lane; answers the
//! K-quant members' format slots
def tower_zap_stage_seats(m : GigaamModel; nrec : int64; @scratch @exact_size var gseats : array<TowerGemmSeat>) : uint {
    gseats |> grow_resize(m.kq_lane ? nrec : 0l)
    var kq_fmts = 0u
    let mm = gigaam_zap_mm(m)
    for (i in range64(long_length(gseats))) {
        gseats[i] = tower_gemm_seat(mm, i)
        kq_fmts |= gseats[i].fmt == KqFmt.q8 ? 0u : 1u << uint(int(gseats[i].fmt))
    }
    return kq_fmts
}

//! The Zapformer's device block for discrete home `home` (`#tower-dev-block`): its GEMM records in seat order off the GEMMs' source
//! form `src` (`tower_fc_records_bake`), then the front's slabs; `gseats` the home's scratch
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block"), mint_only(root = true, description = "this mints the Zapformer's discrete-home device block")]
def tower_zap_dev_bake(m : GigaamModel; src : TowerSrc; var b : TowerDevBuild; home : string; @scratch @exact_size var gseats : array<TowerGemmSeat>) : bool {
    var inscope recs <- tower_zap_recs(m.zap)
    let kq_fmts = tower_zap_stage_seats(m, long_length(recs), gseats)
    tower_fc_records_bake(recs, gseats, m.kq_lane, m.q8, kq_fmts, src, b, home)
    return tower_zap_front_bake(m, src.rows, b, home)
}

//! The stage a device encode stops after, a test's alone (`set_gigaam_zap_dev_stop`): `none` runs the whole encode
enum TowerZapStop {
    none
    front           //! the front's rows: the mel, the three convs, the ConvNeXt, the output GEMM
    stack0          //! a stack's output rows, unfolded: [ts x ds][d_model], a folded stack's pad half row among them
    stack1
    stack2
    out_norm        //! the output norm's rows
    film            //! the stream's rows after a FiLM (the seat's `film`, counted over the carrier's FiLMs): [ts][the stack's dim]
    fusion_in       //! the late fusion's input rows: each output row beside the language's embedding
    fusion_hidden   //! the late fusion's hidden rows after their ReLU
}

//! the stack whose output `stop` names, -1 for any other stage
def tower_zap_stop_stack(stop : TowerZapStop) : int64
    => stop == TowerZapStop.stack0 ? 0l : (stop == TowerZapStop.stack1 ? 1l : (stop == TowerZapStop.stack2 ? 2l : -1l))

//! where a stage stop's rows sit when the chain ends there: the plane, the rows and their width
struct TowerZapStopLand {
    plane : TowerBuf
    rows : int64
    width : int64
}

//! The rows an encode of `tt` frames leaves at stop `stop` (FiLM `film` under `TowerZapStop.film`): a FiLM's in the stream at
//! its stack's rows and dim, the fusion's input and hidden rows in their planes, else d_model-wide rows in `rows_out` - a
//! stack's folded rows unfolded (its pad half row among them), else the frames
def tower_zap_stop_land(z : GigaamZap; stop : TowerZapStop; film, tt : int64) : TowerZapStopLand {
    if (stop == TowerZapStop.film) {
        let st = z.stacks[zap_layer_stack(z, z.lang.film_layer[film])]
        return TowerZapStopLand(plane = TowerBuf.x, rows = zap_stack_rows(tt, st.ds), width = st.dim)
    } elif (stop == TowerZapStop.fusion_in) {
        return TowerZapStopLand(plane = TowerBuf.feat, rows = tt, width = z.d_model + z.lang.dim)
    } elif (stop == TowerZapStop.fusion_hidden) {
        return TowerZapStopLand(plane = TowerBuf.hg, rows = tt, width = z.lang.hidden)
    }
    let s = tower_zap_stop_stack(stop)
    let ds = s >= 0l && s < z.n_stack ? z.stacks[s].ds : 1l
    return TowerZapStopLand(plane = TowerBuf.rows_out, rows = zap_stack_rows(tt, ds) * ds, width = z.d_model)
}

var private g_zap_dev_stop = TowerZapStop.none
var private g_zap_dev_film = 0l

//! Test seat: the discrete homes' Zapformer encode stops after `stop` - after FiLM `film` (counted over the carrier's FiLMs) under
//! `TowerZapStop.film` - and lands that stage's rows as the encoder rows (`tower_zap_stop_land`); answers the stop it replaced
def set_gigaam_zap_dev_stop(stop : TowerZapStop; film : int64 = 0l) : TowerZapStop {
    let was = g_zap_dev_stop
    g_zap_dev_stop = stop
    g_zap_dev_film = film
    return was
}

//! the stage the discrete homes' Zapformer encode stops after (`set_gigaam_zap_dev_stop`)
def tower_zap_dev_stop : TowerZapStop => g_zap_dev_stop

//! the FiLM a `TowerZapStop.film` stop names (`set_gigaam_zap_dev_stop`)
def tower_zap_dev_film : int64 => g_zap_dev_film

var private g_zap_lang_uploads = 0l

//! the language rows a GPU home's `lang` plane took since the process started (`#zap-lang-plane`): one upload a session
//! slot moved on the plane
def tower_zap_lang_uploads : int64 => g_zap_lang_uploads

//! one upload of the session language's rows onto a GPU home's `lang` plane, counted (`tower_zap_lang_uploads`)
def tower_zap_lang_count_upload {
    g_zap_lang_uploads++
}

//! the floats of a language-conditioned carrier's `lang` plane (`#zap-lang-plane`): the session slot's embedding at 0, then each
//! FiLM's 1 + gamma and beta at `zap_film_stride` apart, as the state holds them (`zap_lang_ready`)
def tower_zap_lang_floats(z : GigaamZap) : int64 => z.lang.dim + z.lang.n_film * zap_film_stride(z)

//! the front's geometry over `n_len` mel frames: each conv's output frames (`t`) and mel width (`w`)
struct TowerZapGeom {
    t1 : int64
    w1 : int64
    t2 : int64
    w2 : int64
    t3 : int64
    w3 : int64
}

def tower_zap_front_geom(n_len, n_mel : int64) : TowerZapGeom {
    let t1 = conv_k3_out_h(ZAP_K1, n_len)
    let w1 = conv_k3_out_w(ZAP_K1, n_mel)
    let t2 = conv_k3_out_h(ZAP_K2, t1)
    let w2 = conv_k3_out_w(ZAP_K2, w1)
    return TowerZapGeom(t1 = t1, w1 = w1, t2 = t2, w2 = w2, t3 = conv_k3_out_h(ZAP_K2, t2), w3 = conv_k3_out_w(ZAP_K2, w2))
}

//! The front's plane bytes at `cap` mel frames, a plane a role: the samples the frames reach, the windowed frames, the power and
//! mel rows, one f16 column panel the three convs share (the widest conv's rows on the f16 tile's column lattice with its read
//! slack, at the widest K), each conv's rows, the ConvNeXt's depthwise and hidden rows, the shuffled feature rows (the late
//! fusion's input rows too), the output rows (a pad row behind them, the fold's), the twiddle plane and the filters
struct TowerZapFrontBytes {
    samples : int64
    frames : int64
    pow : int64
    mel : int64
    col : int64
    stage1 : int64
    stage2 : int64
    stage3 : int64
    stage4 : int64
    stage5 : int64
    feat : int64
    rows_out : int64
    tw : int64
    fil : int64
}

def tower_zap_front_bytes(zc : TowerZap; cap : int64) : TowerZapFrontBytes {
    let z = zc.z
    let g = tower_zap_front_geom(cap, z.n_mel)
    let convs = tower_zap_convs(z)
    let rows3 = g.t3 * g.w3
    let rows = max(g.t1 * g.w1, max(g.t2 * g.w2, rows3))
    let kdp = max(convs[0].kdp, max(convs[1].kdp, convs[2].kdp))
    let n_bins = zc.n_fft / 2l + 1l
    return TowerZapFrontBytes(samples = ((cap - 1l) * zc.hop + zc.n_fft) * 4l, frames = cap * zc.n_fft * 4l, pow = cap * n_bins * 4l,
        mel = cap * z.n_mel * 4l, col = (round_up(rows, TOWER_GA_COL_LATTICE) + TILE_READ_SLACK) * kdp * 2l,
        stage1 = g.t1 * g.w1 * z.ch1 * 4l, stage2 = g.t2 * g.w2 * z.ch2 * 4l, stage3 = rows3 * z.ch3 * 4l, stage4 = rows3 * z.ch3 * 4l,
        stage5 = rows3 * 3l * z.ch3 * 4l, feat = max(rows3 * z.ch3, g.t3 * (z.d_model + z.lang.dim)) * 4l, rows_out = (g.t3 + 1l) * z.d_model * 4l,
        tw = (tower_ga_mel_woff(zc.n_fft) + zc.n_fft) * 4l, fil = z.n_mel * n_bins * 4l)
}

//! the front's channels and mel columns sit on the stamps' lattices whatever the clip: every f32 tile's input width on 32, the
//! convs' channels on 4
def tower_zap_front_lattices(z : GigaamZap) : bool {
    let w3 = tower_zap_front_geom(1l, z.n_mel).w3
    return w3 >= 1l && z.ch3 % 32l == 0l && (z.ch3 * w3) % 32l == 0l && z.ch1 % 4l == 0l && z.ch2 % 4l == 0l && z.d_model % 4l == 0l
}

//! GigaAM's device block on home `home` (`#tower-dev-block`): the Zapformer's (`tower_zap_dev_bake`) or v3's
//! (`tower_ga_dev_bake`, its kq-formats piece `kq_fmts_piece` and layer offsets `offs`)
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block")]
def tower_gigaam_dev_bake(m : GigaamModel; src : TowerSrc; var b : TowerDevBuild; home, kq_fmts_piece : string;
                          @scratch @exact_size var offs : array<CanaryLayerOffs>; @scratch @exact_size var gseats : array<TowerGemmSeat>) : bool
    => (gigaam_is_zap(m) ? tower_zap_dev_bake(m, src, b, home, gseats)
        : tower_ga_dev_bake(m, src, b, home, kq_fmts_piece, offs, gseats))

//! the front serves `n_len` mel frames on the stamps: a frame out of the convs, on a carrier whose front the stamps serve
def tower_zap_front_ok(zc : TowerZap; n_len : int64) : bool
    => n_len >= 1l && tower_zap_front_geom(n_len, zc.z.n_mel).t3 >= 1l && tower_zap_front_lattices(zc.z)

let TOWER_ZAP_ROWS_UNCAPPED = LONG_MAX   //! `tower_zap_clip_ok`'s row cap on a home whose encode has none

//! the clip in `st` fits the chain: the front's stamps (`tower_zap_front_ok`), past a front stop (`blocks`) the stacks' within
//! `max_rows` frames (`tower_zap_shape_ok`), and - off a device mel (`dev_mel`) - the host's mel rows in ``st.mel``
def tower_zap_clip_ok(zc : TowerZap; m : GigaamModel; st : GigaamState; blocks, dev_mel : bool; max_rows : int64) : bool {
    let n_len = st.n_len
    let tt = tower_zap_front_geom(n_len, m.n_mel).t3
    return (tower_zap_front_ok(zc, n_len) && (!blocks || (tower_zap_shape_ok(zc, tt) && tt <= max_rows))
        && (dev_mel || long_length(st.mel) >= n_len * m.n_mel))
}

//! the samples a device mel of `n_len` frames reaches lie within the `n_in` given
def tower_zap_samples_ok(m : GigaamModel; n_len, n_in : int64) : bool => m.hop >= 1l && (n_len - 1l) * m.hop + m.n_fft <= n_in

//! a home's write of `bytes` of the host floats at `src` into one of its planes, `off` bytes in
typedef TowerZapPut = block<(off : int64; src : float?; bytes : int64) : void>

//! A language-conditioned carrier's session language filled on the host where it moved (`zap_lang_ready`): answers the bytes
//! its `lang` plane holds, 0 on a carrier that takes no language
def tower_zap_lang_fill(m : GigaamModel; var st : GigaamState) : int64 {
    return 0l if (!gigaam_is_multilingual(m))
    zap_lang_ready(m.zap, gigaam_zap_mm(m), st.zap)
    return tower_zap_lang_floats(m.zap) * 4l
}

//! the state's language rows through `put` where the plane holds another slot's or another image's - `held` is not `key`: the
//! embedding at 0, the FiLM rows behind it, the upload counted (`tower_zap_lang_count_upload`) and `held` set
def tower_zap_lang_put(z : GigaamZap; var zs : ZapState; var held : uint64&; key : uint64; put : TowerZapPut) {
    return if (held == key)
    let nemb = z.lang.dim * 4l
    invoke(put, 0l, unsafe(addr(zs.lang_emb[0])), nemb)
    invoke(put, nemb, unsafe(addr(zs.lang_film[0])), tower_zap_lang_floats(z) * 4l - nemb)
    held = key
    tower_zap_lang_count_upload()
}

//! the stream's rope tables for `tt` frames (`zap_rope_fill`) through `put`: the cosine rows at 0, the sine rows behind them
def tower_zap_rope_put(z : GigaamZap; var zs : ZapState; tt : int64; put : TowerZapPut) {
    let half = tower_zap_widths(z).qd / 2l
    zap_rope_fill(zs, 2l * half, tt, z.rope_base)
    let bytes = tt * half * 4l
    invoke(put, 0l, unsafe(addr(zs.rope_cos[0])), bytes)
    invoke(put, bytes, unsafe(addr(zs.rope_sin[0])), bytes)
}

//! one front conv over the `ih` x `iw` pixels of `src` (`sstride` floats a pixel, its `c.cin` live channels first) into `dst`: the
//! im2col of its geometry `k` (`ZAP_K1`, the first conv's, or `ZAP_K2`) as halves into `col`, the f16 GEMM over its weight rows
//! in the slab, its bias row in the fnorm slab and the activation `act` (SwishR, or SiLU)
def private tower_zap_conv(var rl : auto(R); src, dst : TowerBuf; c : TowerZapConv; iw, ih, sstride : int64; k : K3Conv; act : ZapAct) {
    let rows = conv_k3_out_h(k, ih) * conv_k3_out_w(k, iw)
    var pc_im = GkIm2col2dArgs(iw = uint(iw), ih = uint(ih), cin = uint(c.cin), sstride = uint(sstride), kdp = uint(c.kdp), rows = uint(rows), soff = 0u)
    let wg_im = (rows * c.kdp + 255l) / 256l
    if (k.stride == 1l) {
        _::enc_tower_im2col_zk1_cls(rl, fixed_array(src, TowerBuf.col), pc_im, wg_im)
    } else {
        _::enc_tower_im2col_zk2_cls(rl, fixed_array(src, TowerBuf.col), pc_im, wg_im)
    }
    _::rail_pt(rl, RailProfRole.im2col)
    _::rail_mm16(rl, TowerBuf.fw16, TowerBuf.col, dst, c.kdp, c.cout, rows, c.woff)
    _::rail_pt(rl, RailProfRole.gemm_pw)
    tower_zap_act(rl, act, dst, c.cout, rows * c.cout, TowerBuf.fnorm, c.boff, 0l)
}

//! the ConvNeXt over the third conv's rows in `stage3`, in place: the causal depthwise 3x3 into `stage4`, the pointwise GEMM to
//! 3 c3 into `stage5` with its bias and the inner activation (SwishL, or SiLU), the pointwise GEMM back to c3 into `stage4`, then
//! the residual with its bias into `stage3`
def private tower_zap_convnext(var rl : auto(R); zc : TowerZap; fo : ZapFrontOffs; w3, t3 : int64) {
    let nb = rl.norms_base
    let c3 = zc.z.ch3
    let npos = t3 * w3
    var pc_dw = GkDwConv2dArgs(iw = uint(w3), ih = uint(t3), ih_valid = uint(t3), ch = uint(c3), woff = uint(fo.dw_w - nb), boff = uint(fo.dw_b - nb))
    _::enc_tower_dw_conv_zk1_cls(rl, fixed_array(TowerBuf.stage3, TowerBuf.stage4, TowerBuf.norms), pc_dw, (npos * c3 + 255l) / 256l)
    _::rail_pt(rl, RailProfRole.dwconv)
    rail_mm32(rl, TowerBuf.norms, false, TowerBuf.stage4, TowerBuf.stage5, c3, 3l * c3, npos, fo.pw1_w, TOWER_NO_BIAS, 0l)
    _::rail_pt(rl, RailProfRole.gemm_pw)
    let nh = npos * 3l * c3
    var pc_b = GkBiasActArgs(d = uint(3l * c3), nelem = uint(nh), boff = uint(fo.pw1_b - nb), act = BIAS_ACT_SILU)
    if (zc.z.act == ZapAct.swish) {
        _::enc_tower_bias_act_swl_cls(rl, fixed_array(TowerBuf.stage5, TowerBuf.norms), pc_b, rq_wgs(false, nh))
    } else {
        _::enc_tower_bias_act_cls(rl, fixed_array(TowerBuf.stage5, TowerBuf.norms), pc_b, rq_wgs(false, nh))
    }
    _::rail_pt(rl, RailProfRole.bias)
    rail_mm32(rl, TowerBuf.norms, false, TowerBuf.stage5, TowerBuf.stage4, 3l * c3, c3, npos, fo.pw2_w, TOWER_NO_BIAS, 0l)
    _::rail_pt(rl, RailProfRole.gemm_pw)
    var pc_res = gk_add_ln_args(uint(c3), uint(npos), 0.0, uint(fo.pw2_b - nb), false, 0u, 0u)
    _::enc_tower_post_add_ln_cls(rl, fixed_array(TowerBuf.stage3, TowerBuf.stage4, TowerBuf.stage3, TowerBuf.norms), pc_res, npos)
    _::rail_pt(rl, RailProfRole.post_add)
}

//! The Zapformer front over `n_len` mel frames (the device mel first under `dev_mel`, else the CPU rows in `mel`): the three convs,
//! the ConvNeXt, each frame's rows taken channel-major and the output GEMM with its bias into `rows_out` [t3][d_model]; answers t3
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-front-chain")]
def tower_zap_front(var rl : auto(R); zc : TowerZap; n_len : int64; dev_mel : bool) : int64 {
    let z = zc.z
    let g = tower_zap_front_geom(n_len, z.n_mel)
    let convs = tower_zap_convs(z)
    let fo = zap_front_offs(z)
    if (dev_mel) {
        tower_ga_mel(rl, zc, n_len)
    }
    tower_zap_conv(rl, TowerBuf.mel, TowerBuf.stage1, convs[0], z.n_mel, n_len, 1l, ZAP_K1, z.act)
    tower_zap_conv(rl, TowerBuf.stage1, TowerBuf.stage2, convs[1], g.w1, g.t1, z.ch1, ZAP_K2, z.act)
    tower_zap_conv(rl, TowerBuf.stage2, TowerBuf.stage3, convs[2], g.w2, g.t2, z.ch2, ZAP_K2, z.act)
    tower_zap_convnext(rl, zc, fo, g.w3, g.t3)
    let fw = z.ch3 * g.w3
    var pc_sh = GkFeatShuffleArgs(w = uint(g.w3), ch = uint(z.ch3), t = uint(g.t3), rows_pad = uint(g.t3))
    _::enc_tower_feat_shuffle_cls(rl, fixed_array(TowerBuf.stage3, TowerBuf.feat), pc_sh, (g.t3 * fw + 255l) / 256l)
    _::rail_pt(rl, RailProfRole.shuffle)
    rail_mm32(rl, TowerBuf.norms, false, TowerBuf.feat, TowerBuf.rows_out, fw, z.d_model, g.t3, fo.out_w, fo.out_b, 0l)
    _::rail_pt(rl, RailProfRole.gemm_pw)
    return g.t3
}

//! The widths the Zapformer's stacks need of the rail's planes, the widest stack's each: the stream's `dim` (the late fusion's
//! output rows d_model wide among them), a hidden row's (`ff`, the [q | k] rows, the conv module's [u | gate] rows, the closing
//! projection's `w`, the late fusion's hidden rows), the [v | g_in | g_out] rows, the padded attention panel's (`n_head` heads of
//! the flash tile's width) and the head width every stack shares
struct TowerZapWidths {
    dim : int64
    hidden : int64
    vg : int64
    dp : int64
    qd : int64
}

def tower_zap_widths(z : GigaamZap) : TowerZapWidths {
    var r = TowerZapWidths(qd = z.stacks[0].qd, dim = z.d_model, hidden = z.lang.hidden)
    for (s in range64(z.n_stack)) {
        let st = z.stacks[s]
        let conv = st.conv_k > 0l ? 2l * st.dim : 0l
        r.dim = max(r.dim, st.dim)
        r.hidden = max(r.hidden, max(max(st.ff, 2l * st.n_head * st.qd), max(conv, zap_stack_width(z, s))))
        r.vg = max(r.vg, 3l * st.n_head * st.vd)
        r.dp = max(r.dp, st.n_head * tower_fc_hsp(st.qd))
    }
    return r
}

//! what in a Zapformer's shape the chain's stamps do not serve
enum private ZapUnserved {
    none
    stacks         //! the carrier names no stack
    width          //! the output width off the 64 lattice
    front          //! a front conv's channels or its mel columns off the tiles' lattices
    fusion         //! the late fusion's rows off the 32 lattice
    heads          //! head widths that differ, an odd one, or one past 128
    fold           //! a downsampling other than 1 or 2
    taps           //! an even depthwise tap count: no centered conv
    stack_widths   //! a stack's width, FF or attention off the 64 lattice, or the attention wider than the stack
}

//! the first thing in `z`'s shape the stamps do not serve and the stack it sits in; `ZapUnserved.none` where they serve the carrier
def private tower_zap_unserved(z : GigaamZap) : tuple<what : ZapUnserved; stack : int64> {
    let lg = z.lang
    return (what = ZapUnserved.stacks, stack = 0l) if (z.n_stack < 1l)
    return (what = ZapUnserved.width, stack = 0l) if (z.d_model % 64l != 0l)
    return (what = ZapUnserved.front, stack = 0l) if (!tower_zap_front_lattices(z))
    if (lg.n_slot != 0l && (lg.dim < 1l || (z.d_model + lg.dim) % 32l != 0l || lg.hidden < 1l || lg.hidden % 32l != 0l)) {
        return (what = ZapUnserved.fusion, stack = 0l)
    }
    let qd = z.stacks[0].qd
    for (s in range64(z.n_stack)) {
        let st = z.stacks[s]
        let hq = st.n_head * st.qd
        return (what = ZapUnserved.heads, stack = s) if (st.qd != qd || st.vd != qd || qd % 2l != 0l || qd > 128l)
        return (what = ZapUnserved.fold, stack = s) if (st.ds != 1l && st.ds != 2l)
        return (what = ZapUnserved.taps, stack = s) if (st.conv_k != 0l && st.conv_k % 2l == 0l)
        return (what = ZapUnserved.stack_widths, stack = s) if (st.dim % 64l != 0l || st.ff % 64l != 0l || hq % 64l != 0l || hq > st.dim)
    }
    return (what = ZapUnserved.none, stack = 0l)
}

//! The Zapformer's stacks and language path serve on the stamps whatever the clip: the carrier's shape alone decides, so a flavor pick asks it before a load
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-stack-chain")]
def tower_zap_serves(z : GigaamZap) : bool => tower_zap_unserved(z).what == ZapUnserved.none

//! a Zapformer meta carries its carrier's encoder record: a source load's does, a `.dlim`'s lane meta carries none
def tower_zap_shape_known(z : GigaamZap) : bool => z.d_model > 0l

//! the words a failed load names an unserved shape `u` of `z` by
[cold_path]
def private tower_zap_unserved_text(z : GigaamZap; u : tuple<what : ZapUnserved; stack : int64>) : string {
    return "it names no stack" if (u.what == ZapUnserved.stacks)
    return "its output width {z.d_model} is no multiple of 64" if (u.what == ZapUnserved.width)
    if (u.what == ZapUnserved.front) {
        return "its front convs' channels ({z.ch1}, {z.ch2}, {z.ch3}) over {z.n_mel} mel bins are off the chain's tiles: the first two take multiples of 4, the third and its mel columns multiples of 32"
    }
    if (u.what == ZapUnserved.fusion) {
        return "its late fusion reads rows {z.d_model + z.lang.dim} wide into {z.lang.hidden} hidden ones, and the chain serves multiples of 32"
    }
    let st = z.stacks[u.stack]
    if (u.what == ZapUnserved.heads) {
        return "stack {u.stack}'s heads are {st.qd} wide for q and k and {st.vd} for v against the first stack's {z.stacks[0].qd}, and the chain serves one even head width up to 128"
    }
    return "stack {u.stack} downsamples by {st.ds}, and the chain folds by 1 or 2" if (u.what == ZapUnserved.fold)
    return "stack {u.stack}'s depthwise conv takes {st.conv_k} taps, and the chain serves a centered conv - an odd count" if (u.what == ZapUnserved.taps)
    return "stack {u.stack} is {st.dim} wide with an FF of {st.ff} and an attention of {st.n_head * st.qd}, and the chain serves multiples of 64 with the attention no wider than the stack"
}

//! A Zapformer meta's pick on the GPU home `dev`: the chain serves its carrier's shape, else the load fails naming what it does
//! not serve (`tower_flavor_fails`); a meta carrying no encoder record asks nothing - its image's mint asked
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-chain")]
def tower_zap_flavor_shape(dev : TowerDev; z : GigaamZap) : bool {
    return true if (!tower_zap_shape_known(z))
    let u = tower_zap_unserved(z)
    return u.what == ZapUnserved.none || tower_flavor_fails(dev, "gigaam", "the Zapformer chain does not serve the carrier's shape: {tower_zap_unserved_text(z, u)}")
}

//! the stacks serve `tt` frames on the stamps (`tower_zap_serves`)
def tower_zap_shape_ok(zc : TowerZap; tt : int64) : bool => tt >= 1l && tower_zap_serves(zc.z)

//! a layer's GEMMs' sites in seat order: ff1 in and out, [q | k], [v | g_in | g_out], out, conv in and out, ff2 in and out
let private ZAP_LAYER_SITES = fixed_array(RailSite.ff, RailSite.d, RailSite.qk, RailSite.qkv, RailSite.d, RailSite.d2, RailSite.d, RailSite.ff, RailSite.d)

//! a stack's GEMM records: its two projections, then its layers' GEMMs
def private tower_zap_stack_recs(st : ZapStack) : int64 => 2l + st.n_layer * zap_layer_seats(st)

//! the Zapformer's GEMM records over every stack (`tower_zap_recs`' count)
def tower_zap_nrec(z : GigaamZap) : int64 {
    var n = 0l
    for (s in range64(z.n_stack)) {
        n += tower_zap_stack_recs(z.stacks[s])
    }
    return n
}

//! the sites a stack's GEMMs ride, `tower_zap_site_widths`' order
def tower_zap_site_list() : RailSite[6] => fixed_array(RailSite.d, RailSite.ff, RailSite.d2, RailSite.qk, RailSite.qkv, RailSite.unfold)

//! stack `s`'s output width at each of `tower_zap_site_list`'s sites, 0 at the conv module's where the stack has none
def tower_zap_site_widths(z : GigaamZap; s : int64) : int64[6] {
    let st = z.stacks[s]
    return fixed_array(st.dim, st.ff, st.conv_k > 0l ? 2l * st.dim : 0l, 2l * st.n_head * st.qd, 3l * st.n_head * st.vd, zap_stack_width(z, s))
}

//! A GEMM record's place on the rail (`tower_zap_recs`' order): its stack, the site its output width picks a tile at, that width,
//! and its element offset in the lane's GEMM plane
struct TowerZapRecSite {
    stack : int64
    site : RailSite
    width : int64
    woff : int64
}

def tower_zap_rec_site(z : GigaamZap; rid : int64) : TowerZapRecSite {
    for (s in range64(z.n_stack)) {
        let st = z.stacks[s]
        let local = rid - st.seat0
        continue if (local < 0l || local >= tower_zap_stack_recs(st))
        return TowerZapRecSite(stack = s, site = RailSite.d, width = st.dim, woff = zap_proj_in(z, s).off) if (local == 0l)
        return TowerZapRecSite(stack = s, site = RailSite.unfold, width = zap_stack_width(z, s), woff = zap_proj_out(z, s).off) if (local == 1l)
        let per = zap_layer_seats(st)
        let g = int((local - 2l) % per)
        let lo = zap_layer_offs(z, s, (local - 2l) / per)
        let gemms = fixed_array(lo.ff1_in, lo.ff1_out, lo.qk, lo.vg, lo.out, lo.conv_in, lo.conv_out, lo.ff2_in, lo.ff2_out)
        let widths = fixed_array(st.ff, st.dim, 2l * st.n_head * st.qd, 3l * st.n_head * st.vd, st.dim, 2l * st.dim, st.dim, st.ff, st.dim)
        return TowerZapRecSite(stack = s, site = ZAP_LAYER_SITES[g], width = widths[g], woff = gemms[g].off)
    }
    panic("dasLLAMA gigaam zapformer: GEMM record {rid} sits in no stack")
}

//! stack `s`'s site picks on the rail: `stack_sites` holds `RAIL_SITES` picks a stack, each at that stack's widths and rows
def tower_zap_stack_sites(var rl : auto(R); stack_sites : array<auto(P)>; s : int64) {
    for (i in range(RAIL_SITES)) {
        rl.sites[i] = stack_sites[s * int64(RAIL_SITES) + int64(i)]
    }
}

//! GEMM record `rid`'s schedule row over the encode's `tt` frames: its stack's site picks on the rail first, then its first
//! weight block (the kq seat's, or the q8 plane's at the GEMM's offset), the rows its stack runs and its workgroups
def tower_zap_rec(var rl : auto(R); zc : TowerZap; seats : array<TowerFcSeat>; stack_sites : array<auto(P)>; tt, rid : int64) : TowerSchedRec {
    let rs = tower_zap_rec_site(zc.z, rid)
    tower_zap_stack_sites(rl, stack_sites, rs.stack)
    let ds = zc.z.stacks[rs.stack].ds
    let ts = zap_stack_rows(tt, ds)
    let wblk0 = zc.kq_lane ? seats[rid].wblk0 : rs.woff / kq_elems(KqFmt.q8)
    return TowerSchedRec(wblk0 = wblk0, rows = _::rail_site_rows(rl, rs.site, ts), groups = _::rail_site_groups(rl, rs.site, rs.width, ts))
}

//! one GEMM of the stacks: `x`'s rows fed to the site's feed, the site bound to the kq lane's seat of the GEMM's record, then
//! x [rows x n] -> y [rows x dout] on the chain's lane (the f16 lane at the GEMM's offset in the halfword plane)
def private tower_zap_mm(var rl : auto(R); zc : TowerZap; seats : array<TowerFcSeat>; site : RailSite; g : ZapGemm; x, y : TowerBuf; n, dout, rows : int64) {
    rail_site_feed(rl, site, x, rows * n, -NO_CLAMP, NO_CLAMP)
    if (zc.kq_lane) {
        tower_fc_bind_seat(rl, site, seats[g.seat])
    }
    rail_lane_mm(rl, site, g.seat, x, y, n, dout, rows, g.off - zc.w_off)
}

//! `x`'s rows of `width` times `scale` in place
def private tower_zap_scale(var rl : auto(R); x : TowerBuf; width, nelem : int64; scale : float) {
    var pc = GkAffineRowsArgs(width = uint(width), total = uint(nelem), scale = scale, boff = 0u, moff = 0u, std = 0u)
    _::enc_tower_affine_rows_cls(rl, fixed_array(x, TowerBuf.norms, TowerBuf.norms), pc, (nelem + 255l) / 256l)
}

//! o = (zero ? 0 : o) + scale y over `nelem`
def private tower_zap_axpy(var rl : auto(R); o, y : TowerBuf; nelem : int64; scale : float; zero : bool) {
    var pc = GkAxpyArgs(nelem = uint(nelem), scale = scale, zero = zero ? 1u : 0u)
    _::enc_tts_axpy_cls(rl, fixed_array(o, y), pc, nelem)
}

//! the stream's seam x += y + the bias row at `boff`, no norm behind it
def private tower_zap_seam(var rl : auto(R); y : TowerBuf; d, rows, boff : int64) {
    var pc = gk_add_ln_args(uint(d), uint(rows), 0.0, uint(boff - rl.norms_base), false, 0u, 0u)
    _::enc_tower_post_add_ln_cls(rl, fixed_array(TowerBuf.x, y, TowerBuf.xb, TowerBuf.norms), pc, rows)
    _::rail_pt(rl, RailProfRole.post_add)
}

//! the activation `act` (SwishR, or SiLU) over [rows x d] of `x` in place, the bias row at `boff` of plane `bias` - counted
//! from `bbase` - added first where it names one
def private tower_zap_act(var rl : auto(R); act : ZapAct; x : TowerBuf; d, nelem : int64; bias : TowerBuf; boff, bbase : int64) {
    let biased = boff >= 0l
    var pc = GkBiasActArgs(d = uint(d), nelem = uint(nelem), boff = uint(biased ? boff - bbase : 0l), act = BIAS_ACT_SILU)
    if (act == ZapAct.swish) {
        if (biased) {
            _::enc_tower_bias_act_swr_cls(rl, fixed_array(x, bias), pc, rq_wgs(false, nelem))
        } else {
            _::enc_tower_act_swr_cls(rl, fixed_array(x), pc, rq_wgs(false, nelem))
        }
    } elif (biased) {
        _::enc_tower_bias_act_cls(rl, fixed_array(x, bias), pc, rq_wgs(false, nelem))
    } else {
        _::enc_tower_act_cls(rl, fixed_array(x), pc, rq_wgs(false, nelem))
    }
    _::rail_pt(rl, RailProfRole.bias)
}

//! value rows `h` (`astride` apart, from column 0) times the sigmoid of gate rows of `g` (`bstride` apart from column `boff`) into
//! y [rows][d]; the column-mean row of `col_stats` added to each value row first under `mean_row`
def private tower_zap_gate(var rl : auto(R); h, g, y : TowerBuf; d, rows, astride, bstride, boff : int64; mean_row : bool) {
    let nelem = rows * d
    var pc = GkGatedSpanArgs(d = uint(d), nelem = uint(nelem), astride = uint(astride), bstride = uint(bstride), boff = uint(boff))
    if (mean_row) {
        _::enc_tower_gate_span_row_cls(rl, fixed_array(h, y, g, TowerBuf.col_stats), pc, (nelem + 255l) / 256l)
    } else {
        _::enc_tower_gate_span_cls(rl, fixed_array(h, y, g), pc, (nelem + 255l) / 256l)
    }
    _::rail_pt(rl, RailProfRole.glu)
}

//! a feed-forward branch onto the stream in `x`: the in GEMM to `ff` with its bias and the activation, the out GEMM back, the seam
def private tower_zap_ffn(var rl : auto(R); zc : TowerZap; seats : array<TowerFcSeat>; st : ZapStack; gin, gout : ZapGemm; bin, bout, ts : int64) {
    tower_zap_mm(rl, zc, seats, RailSite.ff, gin, TowerBuf.x, TowerBuf.hg, st.dim, st.ff, ts)
    _::rail_pt(rl, RailProfRole.gemm_fc1)
    let nb = rl.norms_base
    tower_zap_act(rl, zc.z.act, TowerBuf.hg, st.ff, ts * st.ff, TowerBuf.norms, bin, nb)
    tower_zap_mm(rl, zc, seats, RailSite.d, gout, TowerBuf.hg, TowerBuf.yd, st.ff, st.dim, ts)
    _::rail_pt(rl, RailProfRole.gemm_fc2)
    tower_zap_seam(rl, TowerBuf.yd, st.dim, ts, bout)
}

//! The gated rotary attention onto the stream, its rope tables read off `tabs`: cos [tt][qd / 2] at 0, sin behind
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-stack-chain")]
def private tower_zap_attn(var rl : auto(R); zc : TowerZap; seats : array<TowerFcSeat>; st : ZapStack; lo : ZapLayerOffs; ts, tt : int64) {
    let d = st.dim
    let hq = st.n_head * st.qd
    let hv = st.n_head * st.vd
    var pc_rms = gk_rms_args(uint(d), uint(ts), zc.z.norm_eps, uint(lo.attn_norm - rl.norms_base))
    _::enc_tower_rms_cls(rl, fixed_array(TowerBuf.layer_in, TowerBuf.xb, TowerBuf.norms), pc_rms, ts)
    _::rail_pt(rl, RailProfRole.rms)
    tower_zap_mm(rl, zc, seats, RailSite.qk, lo.qk, TowerBuf.xb, TowerBuf.hg, d, 2l * hq, ts)
    _::rail_pt(rl, RailProfRole.gemm_q)
    rail_bias_pass(rl, TowerBuf.hg, 2l * hq, ts, lo.qk_b)
    var pc_rope = GkRopeTabArgs(rows = uint(ts), qs = uint(2l * hq), col = 0u, d = uint(2l * hq), dh = uint(st.qd), coff = 0u, soff = uint(tt * (st.qd / 2l)))
    _::enc_tts_pk_rope_cls(rl, fixed_array(TowerBuf.hg, TowerBuf.tabs, TowerBuf.tabs), pc_rope, ts * hq)
    _::rail_pt(rl, RailProfRole.rq)
    tower_zap_mm(rl, zc, seats, RailSite.qkv, lo.vg, TowerBuf.x, TowerBuf.qkv, d, 3l * hv, ts)
    _::rail_pt(rl, RailProfRole.gemm_v)
    rail_bias_pass(rl, TowerBuf.qkv, 3l * hv, ts, lo.vg_b)
    tower_zap_gate(rl, TowerBuf.qkv, TowerBuf.qkv, TowerBuf.v, hv, ts, 3l * hv, 3l * hv, hv, false)
    tower_attn_padded(rl, TowerBuf.hg, TowerBuf.hg, TowerBuf.v, 2l * hq, ts, st.n_head, st.qd, tower_fc_hsp(st.qd), TOWER_NO_BIAS, TOWER_NO_BIAS,
        TOWER_NO_BIAS, 0l, hq, 0l, hv, false)
    tower_zap_gate(rl, TowerBuf.att, TowerBuf.qkv, TowerBuf.yd, hv, ts, hv, 3l * hv, 2l * hv, false)
    tower_zap_mm(rl, zc, seats, RailSite.d, lo.out, TowerBuf.yd, TowerBuf.yo, hv, d, ts)
    _::rail_pt(rl, RailProfRole.gemm_o)
    tower_zap_seam(rl, TowerBuf.yo, d, ts, lo.out_b)
}

//! The conv module onto the stream: the [u | gate] GEMM into `hg` with its bias, u compact into `hu`; its column mean over the
//! rows into `col_stats` times the mean weight; the biased depthwise conv of u into `yd`, the mean row added under the gate's
//! sigmoid into `hu`, the activation, the out GEMM and the seam
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-stack-chain")]
def private tower_zap_conv_module(var rl : auto(R); zc : TowerZap; seats : array<TowerFcSeat>; st : ZapStack; lo : ZapLayerOffs; ts : int64) {
    let nb = rl.norms_base
    let d = st.dim
    let nd = ts * d
    tower_zap_mm(rl, zc, seats, RailSite.d2, lo.conv_in, TowerBuf.x, TowerBuf.hg, d, 2l * d, ts)
    _::rail_pt(rl, RailProfRole.gemm_pw)
    rail_bias_pass(rl, TowerBuf.hg, 2l * d, ts, lo.conv_in_b)
    var pc_u = GkRestrideArgs(rows = uint(ts), rows_pad = uint(ts), nheads = 1u, hs = uint(d), hsp = uint(d), sstride = uint(2l * d), soff = 0u)
    _::enc_tower_hpad_cls(rl, fixed_array(TowerBuf.hg, TowerBuf.hu), pc_u, (nd + 255l) / 256l)
    _::rail_pt(rl, RailProfRole.hpad)
    let nblk = tts_stats_blocks(ts)
    var pc_st = TtsStatsArgs(t = uint(ts), c = uint(d), nblk = uint(nblk), poff = uint(2l * d))
    _::enc_tts_colpart_sum_cls(rl, fixed_array(TowerBuf.hu, TowerBuf.col_stats), pc_st, nblk)
    _::enc_tts_colreduce_mean_cls(rl, fixed_array(TowerBuf.col_stats, TowerBuf.col_stats), pc_st, d)
    var pc_ms = GkBiasActArgs(d = uint(d), nelem = uint(d), boff = uint(lo.conv_mean - nb), act = BIAS_ACT_NONE)
    _::enc_tts_pk_row_scale_cls(rl, fixed_array(TowerBuf.col_stats, TowerBuf.norms), pc_ms, d)
    var pc_dw = GkDwConvRowsArgs(c = uint(d), k = uint(st.conv_k), t_in = uint(ts), woff = uint(lo.dw_w - nb), boff = uint(lo.dw_b - nb))
    _::enc_tower_ga_dw_cls(rl, fixed_array(TowerBuf.hu, TowerBuf.yd, TowerBuf.norms), pc_dw, (nd + 255l) / 256l)
    _::rail_pt(rl, RailProfRole.dwconv)
    tower_zap_gate(rl, TowerBuf.yd, TowerBuf.hg, TowerBuf.hu, d, ts, d, 2l * d, d, true)
    tower_zap_act(rl, zc.z.act, TowerBuf.hu, d, nd, TowerBuf.norms, TOWER_NO_BIAS, 0l)
    tower_zap_mm(rl, zc, seats, RailSite.d, lo.conv_out, TowerBuf.hu, TowerBuf.yo, d, d, ts)
    _::rail_pt(rl, RailProfRole.gemm_pw)
    tower_zap_seam(rl, TowerBuf.yo, d, ts, lo.conv_out_b)
}

//! Layer `l` of stack `s` over the `ts` stream rows in `x`, in place: the input kept in `layer_in`, the first FFN, the attention,
//! the conv module and the second FFN where the stack has them, then the quarter blend x0 + (x - x0) / 4 and its RMSNorm back into `x`
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-stack-chain")]
def tower_zap_layer(var rl : auto(R); zc : TowerZap; seats : array<TowerFcSeat>; s, l, ts, tt : int64) {
    let st = zc.z.stacks[s]
    let d = st.dim
    let nd = ts * d
    let lo = zap_layer_offs(zc.z, s, l)
    _::rail_copy(rl, TowerBuf.x, 0l, TowerBuf.layer_in, 0l, nd * 4l)
    tower_zap_ffn(rl, zc, seats, st, lo.ff1_in, lo.ff1_out, lo.ff1_in_b, lo.ff1_out_b, ts)
    tower_zap_attn(rl, zc, seats, st, lo, ts, tt)
    if (st.conv_k > 0l) {
        tower_zap_conv_module(rl, zc, seats, st, lo, ts)
        tower_zap_ffn(rl, zc, seats, st, lo.ff2_in, lo.ff2_out, lo.ff2_in_b, lo.ff2_out_b, ts)
    }
    tower_zap_axpy(rl, TowerBuf.x, TowerBuf.layer_in, nd, -1.0, false)
    var pc_mix = GkPostAddLnArgs(d = uint(d), rows = uint(ts), woff = 0u, boff = 0u, eps = zc.z.norm_eps, ln_on = 1u, lnoff = uint(lo.norm - rl.norms_base),
        lnboff = 0u, ascale = 0.25, xboff = 0u)
    _::enc_tower_post_add_plain_cls(rl, fixed_array(TowerBuf.layer_in, TowerBuf.x, TowerBuf.x, TowerBuf.norms), pc_mix, ts)
    _::rail_pt(rl, RailProfRole.post_add)
}

//! The FiLM after layer `gl` (counted over every stack) on stack `s`'s `ts` stream rows in `x`, in place, where the carrier
//! names one: the rows times the FiLM's 1 + gamma row, then its beta row added, both off the `lang` plane; answers the FiLM,
//! -1 where none follows the layer
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-lang-chain")]
def tower_zap_film(var rl : auto(R); zc : TowerZap; s, gl, ts : int64) : int64 {
    let z = zc.z
    let j = zap_film_of(z, gl)
    return -1l if (j < 0l)
    let d = z.stacks[s].dim
    let at = z.lang.dim + j * zap_film_stride(z)
    let nelem = ts * d
    var pc_g = GkBiasActArgs(d = uint(d), nelem = uint(nelem), boff = uint(at), act = BIAS_ACT_NONE)
    _::enc_tts_pk_row_scale_cls(rl, fixed_array(TowerBuf.x, TowerBuf.lang), pc_g, nelem)
    var pc_b = GkBiasActArgs(d = uint(d), nelem = uint(nelem), boff = uint(at + d), act = BIAS_ACT_NONE)
    _::enc_tower_bias_act_cls(rl, fixed_array(TowerBuf.x, TowerBuf.lang), pc_b, rq_wgs(false, nelem))
    _::rail_pt(rl, RailProfRole.bias)
    return j
}

//! Stack `s`'s entry over the `tt` front rows in `rows_out`: the frames folded `ds` a row (a zero half row behind an odd count, the
//! rows the same bytes), the projection into `yo` at its scale, the bypass (`bypass`) and the stream (`x`) each at its scalar;
//! answers the stack's rows
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-fold")]
def tower_zap_open(var rl : auto(R); zc : TowerZap; seats : array<TowerFcSeat>; s, tt : int64) : int64 {
    let z = zc.z
    let st = z.stacks[s]
    let w = zap_stack_width(z, s)
    let ts = zap_stack_rows(tt, st.ds)
    let pad = ts * w - tt * z.d_model
    if (pad > 0l) {
        _::rail_zero(rl, TowerBuf.rows_out, tt * z.d_model * 4l, pad * 4l)
    }
    tower_zap_mm(rl, zc, seats, RailSite.d, zap_proj_in(z, s), TowerBuf.rows_out, TowerBuf.yo, w, st.dim, ts)
    _::rail_pt(rl, RailProfRole.gemm_pw)
    let n = ts * st.dim
    tower_zap_scale(rl, TowerBuf.yo, st.dim, n, st.proj_scale)
    tower_zap_axpy(rl, TowerBuf.bypass, TowerBuf.yo, n, zc.blob[st.aux0 + 1l], true)
    tower_zap_axpy(rl, TowerBuf.x, TowerBuf.yo, n, zc.blob[st.aux0], true)
    _::rail_pt(rl, RailProfRole.post_add)
    return ts
}

//! Stack `s`'s exit: the bypass's transposed projection at its scale added onto the `ts` folded rows of `rows_out`, which unfold
//! in place
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-fold")]
def tower_zap_close(var rl : auto(R); zc : TowerZap; seats : array<TowerFcSeat>; s, ts : int64) {
    let z = zc.z
    let st = z.stacks[s]
    let w = zap_stack_width(z, s)
    tower_zap_mm(rl, zc, seats, RailSite.unfold, zap_proj_out(z, s), TowerBuf.bypass, TowerBuf.hg, st.dim, w, ts)
    _::rail_pt(rl, RailProfRole.gemm_pw)
    tower_zap_scale(rl, TowerBuf.hg, w, ts * w, st.proj_scale)
    tower_zap_axpy(rl, TowerBuf.rows_out, TowerBuf.hg, ts * w, 1.0, false)
    _::rail_pt(rl, RailProfRole.post_add)
}

//! The late fusion onto the `tt` output rows in `rows_out`, in place: each row beside the language's embedding off the `lang`
//! plane into `feat`, fusion.in's GEMM on the f32 tile into `hg` with its bias and the ReLU, fusion.out's GEMM into `yo` and its
//! bias added at the seam; stops after the stage `stop` names
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-lang-chain")]
def tower_zap_fuse(var rl : auto(R); zc : TowerZap; tt : int64; stop : TowerZapStop) {
    let z = zc.z
    let lg = z.lang
    let d = z.d_model
    let w = d + lg.dim
    let fo = zap_fuse_offs(z)
    var pc_cat = GkConcatArgs(c = uint(d), rc = uint(lg.dim), rs = 0u, with_res = 1u, width = uint(w), rows = uint(tt))
    _::enc_tts_concat_cls(rl, fixed_array(TowerBuf.rows_out, TowerBuf.lang, TowerBuf.lang, TowerBuf.lang, TowerBuf.feat), pc_cat, tt * w)
    _::rail_pt(rl, RailProfRole.shuffle)
    return if (stop == TowerZapStop.fusion_in)
    rail_mm32(rl, TowerBuf.norms, false, TowerBuf.feat, TowerBuf.hg, w, lg.hidden, tt, fo.in_w, TOWER_NO_BIAS, 0l)
    _::rail_pt(rl, RailProfRole.gemm_fc1)
    let nh = tt * lg.hidden
    var pc_h = GkBiasActArgs(d = uint(lg.hidden), nelem = uint(nh), boff = uint(fo.in_b - rl.norms_base), act = BIAS_ACT_RELU)
    _::enc_tower_bias_act_cls(rl, fixed_array(TowerBuf.hg, TowerBuf.norms), pc_h, rq_wgs(false, nh))
    _::rail_pt(rl, RailProfRole.bias)
    return if (stop == TowerZapStop.fusion_hidden)
    rail_mm32(rl, TowerBuf.norms, false, TowerBuf.hg, TowerBuf.yo, lg.hidden, d, tt, fo.out_w, TOWER_NO_BIAS, 0l)
    _::rail_pt(rl, RailProfRole.gemm_fc2)
    var pc_out = gk_add_ln_args(uint(d), uint(tt), 0.0, uint(fo.out_b - rl.norms_base), false, 0u, 0u)
    _::enc_tower_post_add_ln_cls(rl, fixed_array(TowerBuf.rows_out, TowerBuf.yo, TowerBuf.rows_out, TowerBuf.norms), pc_out, tt)
    _::rail_pt(rl, RailProfRole.post_add)
}

//! The Zapformer encode on the rail, stopping after the stage `stop` names (FiLM `film` under `TowerZapStop.film`); the caller's `tabs` holds the rope tables for the encode's frames and `lang` the session language's rows
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-stack-chain")]
def tower_zap_encode(var rl : auto(R); zc : TowerZap; seats : array<TowerFcSeat>; stack_sites : array<auto(P)>; n_len : int64; dev_mel : bool;
                     stop : TowerZapStop; film : int64) {
    let z = zc.z
    let tt = tower_zap_front(rl, zc, n_len, dev_mel)
    return if (stop == TowerZapStop.front)
    var gl = 0l
    for (s in range64(z.n_stack)) {
        tower_zap_stack_sites(rl, stack_sites, s)
        let st = z.stacks[s]
        let ts = tower_zap_open(rl, zc, seats, s, tt)
        for (l in range64(st.n_layer)) {
            _::rail_block_cut(rl)
            tower_zap_layer(rl, zc, seats, s, l, ts, tt)
            let j = tower_zap_film(rl, zc, s, gl, ts)
            return if (stop == TowerZapStop.film && j == film)
            tower_zap_axpy(rl, TowerBuf.bypass, TowerBuf.x, ts * st.dim, zc.blob[st.aux0 + 2l + l], false)
            gl++
        }
        tower_zap_close(rl, zc, seats, s, ts)
        return if (tower_zap_stop_stack(stop) == s)
    }
    var pc_on = gk_rms_args(uint(z.d_model), uint(tt), zc.blob[z.out_norm + 1l] * zc.blob[z.out_norm + 1l], uint(tower_zap_ones_off(z)))
    _::enc_tower_rms_cls(rl, fixed_array(TowerBuf.rows_out, TowerBuf.rows_out, TowerBuf.fnorm), pc_on, tt)
    _::rail_pt(rl, RailProfRole.rms)
    tower_zap_scale(rl, TowerBuf.rows_out, z.d_model, tt * z.d_model, zc.blob[z.out_norm])
    return if (stop == TowerZapStop.out_norm || z.lang.n_slot == 0l)
    tower_zap_fuse(rl, zc, tt, stop)
}
