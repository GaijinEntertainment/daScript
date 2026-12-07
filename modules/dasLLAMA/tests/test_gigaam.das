options gen2
options persistent_heap
options stack = 524288
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_gigaam
require dasllama/dasllama_gigaam_zap   // GigaamZap, zap_encode and the stage scan: the Zapformer's CPU encoder
require dasllama/dasllama_asr   // the facade's gigaam arms: caps, asr_exec_fmt, create_session, transcribe
require dasllama/dasllama_audio_io
require dasllama/dasllama_vad   // set_vad_model_path_probe_: the missing-weights refusal's seam
require daslib/env_registry   // env_value_of: the corpus harness child's image-rail knob, read the sanctioned way
require dasllama/dasllama_tower
require dasllama/dasllama_rnnt   // with_rnnt_device_refusing: the seat a GPU flavor's named refusal is reached through
require dasllama/dasllama_audio
require dasllama/dasllama_math
require daslib/jobque_boost
require daslib/fio
require strings
require daslib/strings_boost
require math
require daslib/linq   // sequence_equal
require _model_tier
require _json_file
require _npy   // read_npy: the oracle's per-stage dumps
require _daslang_argv   // daslang_argv: the corpus tool leaves out the modules this run leaves out
require _compares   // nan_wide_diff: a NaN probability reads as outside the bar
require _rnnt_oracle   // rnnt_seat_*: the build's device transducer seat, its pin and counters
require dasllama/dasllama_tower_image   // with_cpu_home_: the widened lane asked on the CPU home
require _gpu_knobs   // the device decode's home routing
require dasllama/dasllama_load   // load_gguf: the foreign family's image the loader refuses
require dasllama/dasllama_gguf   // parse_gguf_meta: the Q8_0 seats' disk blocks; gguf_put_*: the retyped carriers' bytes
require daslib/f16_cvt           // f16_to_f32: a disk block's scale
require _gguf_writer             // gguf_retyped_copy: the retyped carriers the planner refuses
require dasllama/dasllama_image   // save_model_image
require dasllama/dasllama_common   // QuantMode
require ?das_metal dasllama/dasllama_metal_tower   // metal_tower_shutdown: the Metal cells' teardown
require _ctc_oracle   // ctc_seat_heads: the build's device CTC seat's count
require _example_rail   // example_daslang: the corpus harness's child runs on this binary
require _image_memory   // read_page_aligned: a host's own copy of an image
require _model_once   // with_model_once: a carrier's one block in the area; own_load
require _audio_twin   // poison_fc_blocks / poison_kq_seats: a poisoned form's staging
require _audio_gigaam_cells   // the device twins' legs and compares, run under this file's blocks
require _kernel_coverage_cells   // coverage_tower_gigaam_metal: the kernel census's GigaAM encode
require dasllama/dasllama_lever   // with_put_back: the half-gate cell puts the seam back however its pick leaves
require dasllama/dasllama_tower_chains_zap   // tower_zap_convs, tower_zap_fnorm_piece, tower_zap_ones_off: the Zapformer's Vulkan image's slabs
require dasllama/dasllama_gpu_rail   // tower_front16_piece
require dasllama/dasllama_tower_chains_fc   // tower_fc_wq_piece, tower_fc_piece: the device block's GEMM pieces
require dasllama/dasllama_kqformat   // KqFmt, KQ_FMT_COUNT: a K-quant carrier's member pieces
require dasllama/dasllama_gemm_schema   // nolint:STYLE029 - Q8_BLOCK_ELEMS, Q8_BLOCK_BYTES, Q8_SPB: the Metal q8 slab's blocks, read inside the Metal arms alone
require daslib/math_boost   // round_up: a Metal image's mel panel and CTC head lattices

// GigaAM v3 against the upstream package's per-stage dumps (benchmarks/asr/gigaam_oracle.py into the model root's
// `asr_oracle/gigaam/<clip>_<variant>/`, minted by the `mint_gigaam.sh` stocked beside them over the corpus clips the
// cells read through `asr_clip`; encoder weights
// rounded through f16 - the carrier's precision) - the external-reference compare: the f16 lane stage by stage, the q8
// lane by its transcript's words, and the long-form spans. Every cell skips without its carrier, its dumps or its clip;
// the facade and `.dlim` cells also skip when interpreted (`jit_model_available`), the carrier's own `.dlim` cell with the
// image rail off (DASLLAMA_IMAGE=0), the device decode twin where the build
// or the box has no device transducer seat (`rnnt_seat_skip`), the kq lane's device leg where no GPU device stands up for
// the serving tower (`serving_tower_device_up`), the CTC-head cell on a build without das_metal and when
// interpreted, the decoder-needs-its-mmproj arm and the foreign-`.dlim`
// refusal without SmolLM2-135M-Instruct-Q8_0.gguf, and the side-file arm without the Qwen3-ASR-0.6B mmproj and decoder.
// A carrier loads once a form, in its one `with_model_once` block (`gigaam_form`, every form minted in memory): the CPU
// forms carry the external-reference cells, the device forms the Metal and the discrete twins' legs and the device seats'
// (`_audio_gigaam_cells`). A form's cells run on one home, so a compare of the CPU chain with a device chain is two forms,
// made after the block on what they kept. The quantized e2e carriers' cells read the f16 carrier's exact lane as their
// reference: their blocks follow its block in one `[test]`.

let private E2E_RNNT = "gigaam-v3-e2e-rnnt-f16.gguf"
let private KQ = "gigaam-v3-e2e-rnnt-q4_k.gguf"
let private KQ_MIX = "gigaam-v3-e2e-rnnt-q4_k-mix-local.gguf"
let private KQ_Q8_0 = "gigaam-v3-e2e-rnnt-q8_0.gguf"
let private E2E_CTC = "gigaam-v3-e2e-ctc-f16.gguf"
let private CTC = "gigaam-v3-ctc-f16.gguf"
let private RNNT = "gigaam-v3-rnnt-f16.gguf"

//! One stage's relative error bar: max |got - want| over max |want|.
let private MEL_BAR = 1e-4
let private FRONT_BAR = 1e-4
let private LAYER_BAR = 1e-4
let private Q8_WORD_AGREE = 0.9
let private LONG_WORD_AGREE = 0.95
let private PLOG_BAR = 1e-4

struct private FleursClip {
    text : string
}

struct private FleursRefs {
    @rename = "long" long_clips : array<FleursClip>
}

struct private OracleTokens {
    text : string
    ids : array<int>
    frames : array<int>
    n_enc_frames : int
    language : string   //!< a Multilingual model's conditioning (a code or `auto`); "" on a model with none
}

def private dump_dir(clip, kind : string) : string => path_join(asr_oracle_dir("gigaam"), "{clip}_{kind}")

//! `rel` of the expectation's largest magnitude, the poisoned expected element that magnitude off
def private stage_bar(rel : float) : Bar => Bar(kind = BarKind.rel_of_max, rel = rel, poison = 1.0, poison_of_max = true)

//! One stage's rows against its dump: the shape, then every element within `bar` of the dump's largest magnitude, the
//! measured max difference logged by `check_rows`.
def private stage_ok(t : T?; tag : string; got : array<float>; want : Npy; rows, cols : int64; bar : float) {
    t |> equal(want.rows, rows, "{tag}: the row count")
    t |> equal(want.cols, cols, "{tag}: the column count")
    return if (want.rows != rows || want.cols != cols)
    check_rows(t, "test_gigaam: {tag}", copy_span(got, 0l, rows * cols), want.data, stage_bar(bar), int(cols))
}


//! the published Q4_K carrier of the e2e transducer: its attention and FF GEMMs Q4_K, its conv pointwise GEMMs Q8_0 - the kq lane's carrier
def private kq_carrier() : string => path_join(models_dir(), "gigaam-v3-e2e-rnnt-q4_k.gguf")

def private dumps_present(t : T?; clip, kind : string) : bool {
    let dir = dump_dir(clip, kind)
    if (!stat("{dir}/tokens.json").is_valid || !stat(asr_clip("{clip}.wav")).is_valid) {
        t |> skip("{clip}_{kind}: oracle dumps or clip not present")
        return false
    }
    return true
}

//! a form of the carrier at `path` minted in memory (`gigaam_form`), under the knobs the caller set
def private gigaam_minted(path : string; f : TowerForm) : GigaamModel {
    let q8 = f.lane == "q8" || f.edit == "q8flag"
    let nohead = f.edit == "nohead" || f.edit == "nohead_served"
    let held = f.zero_block >= 0l || f.edit == "held" || nohead
    var dev = tower_form_dev_of(f, TowerFamily.gigaam)
    if (f.edit == "served" || f.edit == "nohead_served") {
        var inscope probe <- stage_gigaam_model(path, q8, false)
        dev = gigaam_dev_flavor(probe.e)
    }
    let zap = gigaam_path_is_zap(path)
    var inscope stg <- tower_dev_staged(dev) $ {
        return <- zap ? stage_gigaam_zap_model(path, q8, held, f.edit == "pinned") : stage_gigaam_model(path, q8, held, f.edit == "pinned")
    }
    if (f.zero_block >= 0l) {
        if (stg.e.kq_lane) {
            poison_kq_seats(stg.gemm_seats, f.zero_block * FC_BLOCK_GEMMS, long_length(stg.gemm_seats) / TOWER_SEAT_WORDS, stg.kq, stg.qblob)
        } elif (q8) {
            poison_fc_blocks(stg.qblob, stg.e.n_layer, f.zero_block, stg.e.d_model, stg.e.n_ff) $(b) => gigaam_layer_offsets(stg.e, b)
        } else {
            poison_fc_blocks(stg.wblob, stg.e.n_layer, f.zero_block, stg.e.d_model, stg.e.n_ff) $(b) => gigaam_layer_offsets(stg.e, b)
        }
    }
    if (nohead) {
        for (i in range64(stg.e.ctc_w, stg.e.ctc_w + stg.e.n_classes * stg.e.d_model)) {
            stg.wblob[i] = uint16(0)
        }
    }
    var m = GigaamModel()
    mint_gigaam_model(stg, m, q8, dev)
    return <- m
}

//! One form of a GigaAM carrier as the ASR facade holds it, its block's form loader (`gigaam_form_of`), minted in memory from
//! the file's staging - never the family's load, which bakes a `.dlim`. The lane names the staging's q8 flag (`q8`) or its
//! absence (`f16`, a quantized carrier's `kq` and `f32`); `_z<block>` zeroes the GEMM planes of the poison's blocks from that
//! block on (a kq lane's seats); `@dev` is the image flavor of the family's serving home. The edits: `served` the flavor the
//! lane serves on this box (`gigaam_dev_flavor`), `pinned` the lane pinned on a quantized carrier, `q8flag` the q8 flag on a
//! kq carrier (its planes decide), `held` the held staging, `nohead` the CTC head's halfwords zeroed (`nohead_served` in the
//! served flavor), `portable` the mint under the portable kernel backend, put back after it.
def private gigaam_form(path, form : string) : AsrModel {
    let f = gigaam_form_of(form)
    var inscope am = AsrModel(kind = AsrKind.gigaam)
    if (f.edit == "portable") {
        let pinned = with_kernel_backend("portable") {
            am.ga <- gigaam_minted(path, f)
        }
        if (!pinned) {
            panic("test_gigaam: the portable kernel backend did not pin for the {form} form")
        }
        return <- am
    }
    am.ga <- gigaam_minted(path, f)
    return <- am
}

//! The form is the lane, poison and image flavor it names: on `m`, a carrier loaded as the form `form` of `file`, the lane
//! flags, the poison's block the tower's middle one, and the image flavor - a `served` form's flavor is the box's pick and
//! is not read.
def private gigaam_form_is(t : T?; file, form : string; m : GigaamModel) {
    let f = gigaam_form_of(form)
    t |> success(m.kq_lane == (f.lane == "kq") && m.q8 == (f.lane == "q8"), "{file}: the {form} form serves the lane it names")
    if (f.edit != "served" && f.edit != "nohead_served") {
        form_zero_and_flavor_is(t, file, form, f, TowerFamily.gigaam, m.n_layer, m.dev_backend)
    } elif (f.zero_block >= 0l) {
        t |> equal(f.zero_block, m.n_layer / 2l, "{file}: the {form} form zeroes from the middle block on")
    }
}

//! what the box lacks for the device transducer seat's cells, "" where the build has the seat and the box its device
def private ga_seat_why() : string => rnnt_seat_name() != "" && rnnt_seat_ready() ? "" : "no device transducer seat on this build or box"

//! what the box lacks for the CTC head's Metal seat, "" on a das_metal build under the JIT
def private ga_ctc_metal_why() : string {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return jit_enabled() ? "" : "interpreted (dasLLAMA model tests are JIT-only)"
    } else {
        return "not a Metal build - the CTC head's device seat is Metal's"
    }
}

//! what the box lacks for the CTC head oracle's device leg, "" where the build's device seat serves on the box
def private ga_ctc_seat_why() : string => jit_enabled() && rnnt_seat_ready() ? "" : "no device seat serves the CTC head on this build or box, or interpreted"

//! the kq lane's rows bar over the pinned q8 lane's distance from the same carrier widened to f32: both read the carrier's weights,
//! and the kq lane's Q8_K activations carry one scale per 256 elements where the q8 lane's Q8_0 ones carry one per 32
let private KQ_ROWS_SLACK = 1.5lf

//! the encoder's rows over the whole clip through `m`, one span
def private encoder_rows(m : GigaamModel; samples : array<float>) : array<float> {
    var st = GigaamState()
    let n = gigaam_encode_span(samples, 0l, long_length(samples), m, st)
    var r <- copy_span(st.x, 0l, n * m.d_model)
    delete st
    return <- r
}

//! the whole clip's transcript through `m` under the session language `lang` ("" the model's default), one span
def private transcript_in(m : GigaamModel; samples : array<float>; lang : string) : string {
    var st = GigaamState()
    gigaam_session_lang(m, st, lang)
    var text = ""
    var reported = ""
    gigaam_transcribe(m, st, samples, $(seg) {
        text += seg.text
    }, reported)
    delete st
    return text
}

//! the whole clip's transcript through `m` under the model's default language, one span
[cold_path]
def private transcript_of(m : GigaamModel; samples : array<float>) : string => transcript_in(m, samples, "")

//! The f16 lane on one clip against the external reference: stage by stage against its dumps, then the decoded ids against
//! the oracle's; each stage bar's control the same stages over the clip at 1.1x, outside it.
def private reference_clip(t : T?; m : GigaamModel; clip, kind : string) {
    let dir = dump_dir(clip, kind)
    let samples <- load_audio_16k_mono(asr_clip("{clip}.wav"))
    var st = GigaamState()
    let tag = "{clip}_{kind}"
    gigaam_log_mel(samples, m, st)
    let mel <- read_npy("{dir}/mel.npy")
    stage_ok(t, "{tag} mel", st.mel, mel, st.n_len, m.n_mel, MEL_BAR)
    let mel_rows = mel.rows
    if (mel_rows == st.n_len) {
        unsafe {
            memcpy(addr(st.mel[0]), addr(mel.data[0]), mel_rows * m.n_mel * 4l)
        }
    }
    let tt = gigaam_encode_front(m, st)
    let front <- read_npy("{dir}/front.npy")
    stage_ok(t, "{tag} front", st.x, front, tt, m.d_model, FRONT_BAR)
    gigaam_rope_tables(m, st, tt)
    for (l in range64(m.n_layer)) {
        let ln = l < 10l ? "0{l}" : "{l}"
        let want <- read_npy("{dir}/layer_{ln}.npy")
        gigaam_encode_block(m, st, l, tt)
        if (l == 0l) {
            let next <- read_npy("{dir}/layer_01.npy")
            check_exceeds(t, "{tag}: block 0 rows against block 1's dump - the compare tells layers apart",
                copy_span(st.x, 0l, tt * m.d_model), next.data, stage_bar(LAYER_BAR))
        }
        stage_ok(t, "{tag} layer {ln}", st.x, want, tt, m.d_model, LAYER_BAR)
    }
    let enc <- read_npy("{dir}/encoded.npy")
    stage_ok(t, "{tag} encoded", st.x, enc, tt, m.d_model, LAYER_BAR)
    let lp <- oracle_decode_ctc_dump(t, m, st, dir, tag, tt)
    stage_controls(t, m, samples, tag, mel, front, enc, lp)
}

//! The decode of the `tt` encoder rows in ``st.x`` against the oracle's `tokens.json` in `dir`: the ids, frames and text, then
//! a CTC head's token probabilities within `PLOG_BAR` of the oracle's softmax, or a transducer's plogs the same over two
//! decodes; answers the CTC head's log-probability dump, empty on a transducer.
def private oracle_decode_ctc_dump(t : T?; m : GigaamModel; var st : GigaamState; dir, tag : string; tt : int64) : Npy {
    var tk = OracleTokens()
    t |> success(load_json_file("{dir}/tokens.json", tk), "{tag}: tokens.json read")
    t |> equal(int64(tk.n_enc_frames), tt, "{tag}: the encoder frame count")
    with_cpu_home_() {
        gigaam_decode(m, st, tt)
    }
    let ids <- [for (x in st.toks); x.id]
    let frames <- [for (x in st.toks); int(x.frame)]
    let text = gigaam_detokenize(m, st.toks)
    to_log(LOG_INFO, "test_gigaam: {tag} das  : {text}\n")
    to_log(LOG_INFO, "test_gigaam: {tag} torch: {tk.text}\n")
    t |> success(sequence_equal(ids, tk.ids), "{tag}: the token ids match the oracle's")
    t |> success(sequence_equal(frames, tk.frames), "{tag}: the token frames match the oracle's")
    t |> equal(text, tk.text, "{tag}: the transcript")
    var lp <- m.head == GigaamHead.ctc ? read_npy("{dir}/ctc_logprobs.npy") : Npy()
    if (m.head == GigaamHead.ctc) {
        let worst = ctc_plog_worst(st.toks, lp)
        to_log(LOG_INFO, "test_gigaam: {tag} token probabilities off the oracle's softmax by {worst}\n")
        t |> success(!empty(st.toks) && worst <= PLOG_BAR, "{tag}: token probabilities within {PLOG_BAR} of the oracle's softmax ({worst})")
    } else {
        let first <- [for (x in st.toks); x.plog]
        gigaam_decode(m, st, tt)
        var unstable = 0
        for (a, x in first, st.toks) {
            unstable += a == x.plog ? 0 : 1
        }
        t |> equal(length(st.toks), length(first), "{tag}: a second decode's token count")
        t |> equal(unstable, 0, "{tag}: tokens whose plog moved between two decodes of the same rows")
    }
    return <- lp
}

//! The stage bars' input-side controls: the clip at 1.1x through the same CPU stages - its mel, front rows and encoded rows each
//! outside the stage's bar of the dump, and on a CTC head its token probabilities past `PLOG_BAR` of the oracle's softmax.
def private stage_controls(t : T?; m : GigaamModel; samples : array<float>; tag : string; mel, front, enc, lp : Npy) {
    var inscope loud <- [for (v in samples); v * 1.1]
    var cs = GigaamState()
    gigaam_log_mel(loud, m, cs)
    check_exceeds(t, "test_gigaam: {tag} the control - the clip at 1.1x off the mel dump", copy_span(cs.mel, 0l, mel.rows * mel.cols), mel.data,
        stage_bar(MEL_BAR))
    let tt = gigaam_encode_front(m, cs)
    check_exceeds(t, "test_gigaam: {tag} the control - the clip at 1.1x off the front dump", copy_span(cs.x, 0l, min(tt, front.rows) * m.d_model),
        front.data, stage_bar(FRONT_BAR))
    gigaam_rope_tables(m, cs, tt)
    for (l in range64(m.n_layer)) {
        gigaam_encode_block(m, cs, l, tt)
    }
    check_exceeds(t, "test_gigaam: {tag} the control - the clip at 1.1x off the encoded dump", copy_span(cs.x, 0l, min(tt, enc.rows) * m.d_model),
        enc.data, stage_bar(LAYER_BAR))
    if (m.head == GigaamHead.ctc) {
        gigaam_decode(m, cs, tt)
        let worst = ctc_plog_worst(cs.toks, lp)
        t |> success(!empty(cs.toks) && is_finite(worst) && worst > PLOG_BAR, "{tag}: the control - the clip at 1.1x lands its token probabilities {worst} off the oracle's softmax, past {PLOG_BAR}")
    }
    delete cs
}

//! The largest difference of a CTC token's probability, exp(plog), from the oracle's softmax at the token's frame and id (a
//! frame past the dump reads as infinite).
def private ctc_plog_worst(toks : array<GigaamToken>; lp : Npy) : float {
    var worst = 0.0
    for (x in toks) {
        let at = x.frame * lp.cols + int64(x.id)
        worst = max(worst, at < long_length(lp.data) ? nan_wide_diff(exp(x.plog), exp(lp.data[at])) : INFINITE_DIFF)
    }
    return worst
}

//! a transcript's lower-cased words with the letter yo read as ye - the spelling Russian references leave free
def private ru_words(text : string) : array<string> {
    var w <- transcript_words(text)
    for (x in w) {
        x = replace(x, "ё", "е")   // nolint:STYLE039 (Cyrillic letters - transcript data, not prose)
    }
    return <- w
}

//! `_model_tier`'s word agreement over the two texts' Russian words (`ru_words`)
def private word_agreement(got, want : string) : float => word_agreement(ru_words(got), ru_words(want))

//! a quantized lane's transcript of `clip` at the bar against the words of `want` (named `want_label`), the clip with its second
//! half silenced the control under it - both transcripts logged
[cold_path]
def private lane_clip(t : T?; m : GigaamModel; clip, kind, lane : string; want, want_label : string) {
    let samples <- load_audio_16k_mono(asr_clip("{clip}.wav"))
    var st = GigaamState()
    var text = ""
    var lang = ""
    let nseg = gigaam_transcribe(m, st, samples, $(seg) {
        text += seg.text
    }, lang)
    delete st
    t |> equal(nseg, 1, "{clip}_{kind} {lane}: one segment under the clip cap")
    t |> equal(lang, "ru", "{clip}_{kind} {lane}: the detected language")
    let agree = word_agreement(text, want)
    to_log(LOG_INFO, "test_gigaam: {clip}_{kind} {lane} words {agree}: {text}\n")
    to_log(LOG_INFO, "test_gigaam: {clip}_{kind} {want_label} : {want}\n")
    t |> success(agree >= Q8_WORD_AGREE, "{clip}_{kind} {lane}: {agree} of the {want_label}'s words")
    var inscope half <- [for (v, i in samples, count()); i < length(samples) / 2 ? v : 0.0]
    let half_text = transcript_of(m, half)
    let half_agree = word_agreement(half_text, want)
    to_log(LOG_INFO, "test_gigaam: {clip}_{kind} {lane} control (second half silenced) words {half_agree}: {half_text}\n")
    t |> success(half_agree < Q8_WORD_AGREE, "{clip}_{kind} {lane}: the control - the clip with its second half silenced reads {half_agree} of the {want_label}'s words, under the bar")
}

//! the q8 lane's transcript of `clip` against the oracle's words
def private q8_clip(t : T?; m : GigaamModel; clip, kind : string) {
    var tk = OracleTokens()
    t |> success(load_json_file("{dump_dir(clip, kind)}/tokens.json", tk), "{clip}_{kind}: tokens.json read")
    lane_clip(t, m, clip, kind, "q8", tk.text, "oracle")
}

// A carrier's lane against the external reference, on its `f16` form stage by stage and on its `q8` form by the
// transcript's words; `clips` the comma list of its clips.
[cold_path]
def private variant_cell(t : T?; m : GigaamModel; form, kind, clips : string) {
    t |> equal(gigaam_exec_fmt(m), form, "{kind}: the {form == "f16" ? "exact" : "q8"} lane's name")
    for (clip in split(clips, ",")) {
        continue if (!dumps_present(t, clip, kind))
        if (form == "f16") {
            reference_clip(t, m, clip, kind)
        } else {
            q8_clip(t, m, clip, kind)
        }
    }
}

[cold_path]
def private test_gigaam_ctc(t : T?; m : GigaamModel; k : GaKept) {
    variant_cell(t, m, k.form, "ctc", "ru_short,ru_mid")
}

//! the kq lane's Q8_0 seats of the carrier at `path` against the file's own blocks: staged held under a GPU flavor's staging (no
//! CPU backend lays the planes), every Q8_0 GEMM's quants and scales the disk block's bit for bit
[cold_path]
def private q8_seats_exact(t : T?; file : string) {
    own_load("asserts on the load itself: the held staging's Q8_0 seats against the file's own blocks, a staging no minted form keeps")
    let path = path_join(models_dir(), file)
    var inscope st <- tower_dev_staged(TowerDev.vulkan) $ { return <- stage_gigaam_model(path, false, true) }
    t |> success(st.e.kq_lane, "the carrier stages on the kq lane")
    let f = fopen(path, "rb")
    var seats = 0
    var off_block = 0l
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        for (j in st.plan.jobs) {
            continue if (j.plane != GigaamPlane.q8 || j.fmt < 0)
            seats++
            let ti = find_index_if(m.tensors) $(x) => x.name == j.name
            let base = m.data_offset + m.tensors[ti].offset
            for (blk in range64(j.n / 32l)) {
                let bo = base + blk * 34l
                off_block += st.qscales[j.off / 32l + blk] != f16_to_f32(uint(bytes[bo]) | (uint(bytes[bo + 1l]) << 8u)) ? 1l : 0l
                for (i in range64(32l)) {
                    off_block += st.qblob[j.off + blk * 32l + i] != int8(bytes[bo + 2l + i]) ? 1l : 0l
                }
            }
        }
    }
    fclose(f)
    t |> success(seats > 0, "the carrier holds Q8_0 seats ({seats})")
    t |> equal(off_block, 0l, "every Q8_0 seat's quants and scales are the file's blocks")
}

//! the f16 e2e carrier's exact lane as the quantized carriers' cells read it: the clips' transcripts, and ru_short's
//! encoder rows
struct private ExactRefs {
    texts : table<string; string>
    rows : array<float>
}

//! What the forms of the e2e transducer's carriers keep for the cells and compares of the quantized ones: `form` the form
//! whose cells run, the f16 carrier's references, the Q4_K carrier's lane name, transcript and rows under the q8 flag and
//! the pins, and the mixed carrier's streamed and held mints' transcripts.
struct private E2eKept {
    form : string
    refs : ExactRefs
    fmt : string
    text : string
    fmt8 : string
    text8 : string
    xw : array<float>
    xk : array<float>
    xq : array<float>
    mix_text : string
    mix_held_text : string
}

// The quantized carriers' reference, on the f16 e2e carrier's `f16` form: the exact lane's transcript of each clip present
// (the lane the oracle holds stage by stage, so their cells run with no oracle dumps) and ru_short's encoder rows.
[cold_path]
def private exact_reference_kept(t : T?; m : GigaamModel; var k : E2eKept) {
    for (clip in ["ru_short", "ru_mid"]) {
        let wav = asr_clip("{clip}.wav")
        if (!stat(wav).is_valid) {
            t |> skip("{clip}.wav not present - the f16 lane's reference transcript")
            continue
        }
        var inscope samples <- load_audio_16k_mono(wav)
        k.refs.texts[clip] = transcript_of(m, samples)
        if (clip == "ru_short") {
            delete k.refs.rows
            k.refs.rows <- encoder_rows(m, samples)
        }
    }
}

//! the kq-lane cells' reference: the f16 carrier's exact-lane transcript of `clip`, as its block kept it
def private exact_reference(t : T?; refs : ExactRefs; clip : string; var want : string&) : bool {
    if (!key_exists(refs.texts, clip)) {
        t |> skip("{clip}: no reference transcript - {E2E_RNNT} or {clip}.wav not present")
        return false
    }
    want = refs.texts?[clip] ?? ""
    return true
}

// The kq lane over the published Q4_K carrier - the hosted file whose attention and FF GEMMs are Q4_K and conv pointwise
// GEMMs Q8_0: on its `kq` form the carrier's own planes serve, named by their one K-quant member; on its `kq@dev` form the
// serving tower's flavor serves it with no decline. Every lane's transcript holds the q8 bar against the f16 carrier's
// exact lane.
[cold_path]
def private test_gigaam_kq_lane(t : T?; m : GigaamModel; k : E2eKept) {
    if (k.form == "kq") {
        t |> success(m.kq_lane, "the un-pinned load takes the kq lane")
        t |> equal(gigaam_exec_fmt(m), "k4", "the lane's name: the one K-quant member")
        t |> equal(gigaam_kq_members(m), "k4+q8", "the carrier's members: Q4_K attention and FF, Q8_0 conv pointwise")
        t |> success(!gigaam_device_gpu(m), "the device-lane report: the CPU image's encode is the CPU's")
        for (clip in split("ru_short,ru_mid", ",")) {
            var want = ""
            if (exact_reference(t, k.refs, clip, want)) {
                lane_clip(t, m, clip, "e2e_rnnt", "kq", want, "f16 lane")
            }
        }
        return
    }
    {
        let dev = gigaam_dev_flavor(GigaamModel(kq_lane = true))
        t |> equal(dev, serving_tower_dev(TowerFamily.gigaam), "the serving tower's flavor serves the kq lane where its device stands up")
        return if (dev == TowerDev.none)
        t |> success(m.kq_lane && m.dev_backend == dev && gigaam_device_gpu(m), "the {dev}-flavored image of the kq lane: the device-lane report names the device")
        let declines = gpu_tower_declines_of("kq_lane", TowerFamily.gigaam)
        var want = ""
        if (exact_reference(t, k.refs, "ru_short", want)) {
            let e0 = gpu_tower_encodes(TowerFamily.gigaam)
            lane_clip(t, m, "ru_short", "e2e_rnnt", "kq {dev}", want, "f16 lane")
            t |> success(gpu_tower_encodes(TowerFamily.gigaam) > e0, "the device served the kq lane's encodes ({gpu_tower_encodes(TowerFamily.gigaam) - e0})")
            t |> equal(gpu_tower_declines_of("kq_lane", TowerFamily.gigaam), declines, "no kq_lane decline: every member of the carrier has a tile on the device")
        }
    }
}

// The Q4_K carrier under the lane flag, a leg a form: on `kq` the un-pinned mint's lane name, transcript and encoder rows
// of ru_short; on `kq+q8flag` the same off the mint that took the q8 flag.
[cold_path]
def private kq_flag_leg(t : T?; m : GigaamModel; var k : E2eKept) {
    let clip = asr_clip("ru_short.wav")
    var inscope samples <- load_audio_16k_mono(clip)
    if (k.form == "kq") {
        k.fmt = gigaam_exec_fmt(m)
        if (!empty(samples)) {
            k.text = transcript_of(m, samples)
            delete k.xk
            k.xk <- encoder_rows(m, samples)
        }
    } else {
        t |> success(m.kq_lane && !m.q8, "asked for q8, the kq carrier still takes the kq lane")
        k.fmt8 = gigaam_exec_fmt(m)
        if (!empty(samples)) {
            k.text8 = transcript_of(m, samples)
        }
    }
}

// The q8 flag a kq carrier's staging and mint take changes nothing, after the block: the lane's name and the transcript
// the q8=false mint's.
[cold_path]
def private kq_flag_held(t : T?; k : E2eKept) {
    t |> success(!empty(k.fmt) && !empty(k.fmt8), "both mints of the Q4_K carrier kept their lane's name")
    t |> equal(k.fmt8, k.fmt, "the lane's name the q8=false mint's")
    if (!asr_clip_present("ru_short.wav")) {
        t |> skip("ru_short.wav not present - the transcript compare")
        return
    }
    t |> equal(k.text8, k.text, "the transcript the q8=false mint's")
}

//! a pinned lane's legs on the Q4_K carrier: off the kq lane, the lane named `lane` (`what` the assert's words), ru_short
//! transcribed against the exact reference; its encoder rows of ru_short answered, empty where the corpus lacks the clip
def private kq_pinned_rows(t : T?; m : GigaamModel; k : E2eKept; lane, what : string) : array<float> {
    t |> success(!m.kq_lane, "the pin keeps the carrier off the kq lane")
    t |> equal(gigaam_exec_fmt(m), lane, what)
    var want = ""
    if (exact_reference(t, k.refs, "ru_short", want)) {
        lane_clip(t, m, "ru_short", "e2e_rnnt", lane, want, "f16 lane")
    }
    var inscope samples <- load_audio_16k_mono(asr_clip("ru_short.wav"))
    return <- array<float>() if (empty(samples))
    return <- encoder_rows(m, samples)
}

// A pinned q8 lane dequantizes the Q4_K carrier into Q8_0 planes, on the `q8+pinned` form; its encoder rows of ru_short
// are kept for the rows compare.
[cold_path]
def private kq_pinned_q8_cell(t : T?; m : GigaamModel; var k : E2eKept) {
    var inscope rows <- kq_pinned_rows(t, m, k, "q8", "the pinned lane's name")
    if (!empty(rows)) {
        delete k.xq
        k.xq <- rows
    }
}

// A pinned exact lane widens the Q4_K carrier to f32, on the `f32+pinned` form; its encoder rows of ru_short are kept for
// the rows compare.
[cold_path]
def private kq_pinned_exact_cell(t : T?; m : GigaamModel; var k : E2eKept) {
    var inscope rows <- kq_pinned_rows(t, m, k, "f32", "the pinned lane's name: no f16 block GEMMs to serve")
    if (!empty(rows)) {
        delete k.xw
        k.xw <- rows
    }
}

// The kq lane's encoder rows sit no further from the carrier widened to f32 than the pinned q8 lane's requant of it, after
// the block, on the rows three forms kept; the control a chain on the f16 carrier's weights, outside the bar.
[cold_path]
def private kq_rows_held(t : T?; k : E2eKept) {
    if (!asr_clip_present("ru_short.wav")) {
        t |> skip("ru_short.wav not present - the rows compare")
        return
    }
    var sk, sq = TowerParityStats()
    return if (!tower_parity_stats(t, "kq lane vs widened", k.xw, k.xk, sk) || !tower_parity_stats(t, "q8 lane vs widened", k.xw, k.xq, sq))
    to_log(LOG_INFO, "test_gigaam: q4_k rows rel_l2 from the widened carrier - kq lane {sk.rel_l2}, pinned q8 lane {sq.rel_l2}\n")
    t |> success(is_finite(sk.rel_l2) && sk.rel_l2 > 0.0lf, "the kq lane's activation quants move its rows off the widened chain's - two chains compared ({sk.rel_l2})")
    let bar = KQ_ROWS_SLACK * sq.rel_l2
    t |> success(sk.rel_l2 <= bar, "the kq lane's rows within {KQ_ROWS_SLACK}x the q8 lane's distance from the widened carrier ({sk.rel_l2} vs {bar})")
    if (empty(k.refs.rows)) {
        t |> skip("{E2E_RNNT}'s block kept no rows - the control")
        return
    }
    var sf = TowerParityStats()
    return if (!tower_parity_stats(t, "f16 carrier vs widened q4_k", k.xw, k.refs.rows, sf))
    to_log(LOG_INFO, "test_gigaam: the f16 carrier's exact rows rel_l2 from the widened q4_k carrier {sf.rel_l2}\n")
    t |> success(is_finite(sf.rel_l2) && sf.rel_l2 > bar, "the control - a chain on the f16 carrier's weights lands outside the bar ({sf.rel_l2} vs {bar})")
}

//! The Q4_K carrier under the family's pin: the pin reaches the facade load, and un-pinned the facade load takes the kq lane.
[test(description = "On the Q4_K GigaAM carrier the family's q8 pin reaches the facade load, which serves the q8 lane, and un-pinned the facade load takes the kq lane")]
def test_gigaam_kq_lane_pins(tst : T?) {
    return if (!family_on(tst, "gigaam"))
    with_dasllama_jobque_() {
        let path = path_join(models_dir(), "gigaam-v3-e2e-rnnt-q4_k.gguf")
        return if (!model_available(tst, path))
        tst |> run("e2e_rnnt q4_k: the family's pin reaches the facade load - set_gigaam_q8 serves the q8 lane") @(t : T?) {
            own_load("reloads the model: the facade's load under the family's pin and again un-pinned, each cold mint landing in scratch")
            set_asr_fp32(false)
            set_asr_tower_fp32(false)
            set_gigaam_q8(true)
            with_image_destination(path_join(test_temp_dir(), "ga_pin_q8.dlim")) {   // each cold mint lands in scratch, not beside the carrier
                var inscope am <- load_asr_model(path)
                t |> equal(asr_exec_fmt(am), "q8", "the pinned facade load's lane")
            }
            reset_gigaam_q8()
            with_image_destination(path_join(test_temp_dir(), "ga_pin_kq.dlim")) {
                var inscope au <- load_asr_model(path)
                t |> equal(asr_exec_fmt(au), "k4", "un-pinned, the facade load takes the kq lane (the control)")
            }
            remove(path_join(test_temp_dir(), "ga_pin_q8.dlim"))
            remove(path_join(test_temp_dir(), "ga_pin_kq.dlim"))
        }
    }
}

//! The facade's fp32 pin over the Q4_K carrier: the exact lane widens the carrier to f32, which no GPU chain reads, so the CPU
//! home serves it and a GPU home asked fails the load by name.
[test(description = "The facade fp32 pin on the Q4_K GigaAM carrier loads the widened f32 lane on the CPU home and transcribes the clip; on a box whose GPU tower serves gigaam the same load asked on that home fails naming the f32 GEMMs")]
def test_gigaam_fp32_pin_load(tst : T?) {
    with_dasllama_jobque_() {
        let path = path_join(models_dir(), "gigaam-v3-e2e-rnnt-q4_k.gguf")
        return if (!model_available(tst, path))
        tst |> run("e2e_rnnt q4_k: the facade's fp32 pin loads the widened carrier on the CPU home - no GPU chain reads f32 block GEMMs") @(t : T?) {
            own_load("asserts on the load itself: the lane and the image flavor the facade's fp32 pin loads, minted into scratch")
            let clip = asr_clip("ru_short.wav")
            if (!stat(clip).is_valid) {
                t |> skip("ru_short.wav not present - the transcript leg")
                return
            }
            let dlim = path_join(test_temp_dir(), "ga_fp32_pin.dlim")
            with_cpu_home_() {
                with_image_destination(dlim) {   // the cold mint lands in scratch, not beside the carrier
                    var inscope m <- load_gigaam_model(path, false, true)
                    t |> equal(gigaam_exec_fmt(m), "f32", "the pin widens the carrier's planes")
                    t |> equal(m.dev_backend, TowerDev.none, "and the CPU home maps its CPU image")
                    t |> success(!empty(transcript_of(m, load_audio_16k_mono(clip))), "the widened lane transcribes")
                }
            }
            remove(dlim)
            gigaam_fp32_pin_gpu_refusal(t, path, dlim)
        }
    }
}

//! the widened lane asked on the serving GPU home: the load fails naming the f32 GEMMs no GPU chain reads
def private gigaam_fp32_pin_gpu_refusal(t : T?; path, dlim : string) {
    let dev = serving_tower_dev(TowerFamily.gigaam)
    if (dev == TowerDev.none || !serving_tower_device_up(TowerFamily.gigaam)) {
        t |> skip("no GPU tower serves gigaam on this box - the GPU refusal leg")
        return
    }
    let home = tower_dev_home_name(dev)
    {
        let why = panic_text() {
            with_image_destination(dlim) {
                var inscope g <- load_gigaam_model(path, false, true)
            }
        }
        t |> success(find(why, "f32") >= 0 && find(why, "{home} home asked") >= 0, "the {home} home refuses the widened lane by name: '{why}'")
    }
    remove(dlim)
}

//! the GPU flavor a load of `path` under the serving tower mints, read into memory: its bytes are refused by name
def private gpu_flavor_refused(t : T?) {
    own_load("asserts on the load itself - its refusal: a GPU flavor's bytes in memory are refused by name")
    let path = path_join(models_dir(), "gigaam-v3-e2e-rnnt-q4_k.gguf")
    if (!serving_tower_device_up(TowerFamily.gigaam)) {
        t |> skip("no GPU device stands up for the serving tower - no GPU flavor to mint")
        return
    }
    {
        let dlim = path_join(test_temp_dir(), "ga_memory_dev.dlim")
        var flavored = false
        with_image_destination(dlim) {
            var inscope m <- load_gigaam_model(path)
            flavored = m.dev_backend != TowerDev.none
        }
        t |> success(flavored, "the load under the serving tower mints the GPU flavor")
        var raw : array<uint8>
        var size = 0ul
        let base = read_page_aligned(dlim, raw, size)
        remove(dlim)
        t |> success(base != null, "the flavor's image reads into memory")
        if (flavored && base != null) {
            let refused = panic_text() {
                var inscope bad <- load_gigaam_model(base, size)
            }
            t |> success(find(refused, "serves on the CPU alone") >= 0, "the flavor is refused by name: '{refused}'")
        }
        delete raw
    }
}

[test(description = "A GigaAM CPU image its host holds in memory loads from the bytes on the lane it was baked on and transcribes the clip as the image's file does, `load_asr_model` routes the bytes to gigaam, a base off the 16 KiB boundary is refused by name and so is a GPU flavor's bytes, and with its planes zeroed the load transcribes otherwise")]
def test_gigaam_from_memory(tst : T?) {
    with_dasllama_jobque_() {
        let path = path_join(models_dir(), "gigaam-v3-e2e-rnnt-q4_k.gguf")
        return if (!jit_model_available(tst, path))
        tst |> run("e2e_rnnt q4_k: the CPU image's bytes, borrowed in place, serve the transcript its file serves") @(t : T?) {
            own_load("reloads the model: the cold mint lands in scratch, then loads from the bytes in memory, off the page, routed and poisoned")
            let clip = asr_clip("ru_short.wav")
            if (!stat(clip).is_valid) {
                t |> skip("ru_short.wav not present - the transcript leg")
                return
            }
            with_cpu_home_() {
                let dlim = path_join(test_temp_dir(), "ga_memory.dlim")
                var from_file = ""
                var lane = ""
                with_image_destination(dlim) {   // the cold mint lands in scratch, not beside the carrier
                    var inscope m <- load_gigaam_model(path)
                    from_file = transcript_of(m, load_audio_16k_mono(clip))
                    lane = gigaam_exec_fmt(m)
                }
                t |> success(!empty(from_file), "the image's file transcribes the clip")
                var raw : array<uint8>
                var size = 0ul
                let base = read_page_aligned(dlim, raw, size)
                remove(dlim)
                t |> success(base != null, "the image reads into memory")
                if (base != null) {
                    {
                        var inscope m <- load_gigaam_model(base, size)
                        t |> equal(gigaam_exec_fmt(m), lane, "the bytes load on the lane the image was baked on")
                        let from_memory = transcript_of(m, load_audio_16k_mono(clip))
                        to_log(LOG_INFO, "gigaam from memory file: {from_file}\n")
                        to_log(LOG_INFO, "gigaam from memory bytes: {from_memory}\n")
                        t |> equal(from_memory, from_file, "and transcribe as the file does, with the file gone")
                    }
                    let off_page = unsafe(reinterpret<void?>(intptr(base) + 64ul))
                    let refused = panic_text() {
                        var inscope bad <- load_gigaam_model(off_page, size)
                    }
                    t |> success(find(refused, "starts on a {IMAGE_PAGE}-byte boundary") >= 0, "a base off the page is refused by name: '{refused}'")
                    {
                        var inscope routed <- load_asr_model(base, size)
                        t |> success(routed.kind == AsrKind.gigaam, "the ASR loader routes the bytes to gigaam")
                    }
                    zero_planes(base, size)
                    var inscope poisoned <- load_gigaam_model(base, size)
                    let other = transcript_of(poisoned, load_audio_16k_mono(clip))
                    to_log(LOG_INFO, "gigaam from memory zeroed: {other}\n")
                    t |> success(other != from_file, "its planes zeroed, the load transcribes otherwise (the control)")
                }
                delete raw
            }
        }
        tst |> run("e2e_rnnt q4_k: a GPU flavor's bytes are refused by name") @(t : T?) {
            gpu_flavor_refused(t)
        }
    }
}

// The kq lane over the local mint mixing two K-quant members (Q4_K attention, Q6_K FF): on its `kq` form the carrier's
// own planes serve named `kq`, the transcript within the word bar; on its `kq+held` form the held staging's mint
// transcribes ru_short.
[cold_path]
def private test_gigaam_kq_other_carriers(t : T?; m : GigaamModel; var k : E2eKept) {
    var inscope samples <- load_audio_16k_mono(asr_clip("ru_short.wav"))
    if (k.form == "kq+held") {
        // the held staging writes every member at the plan's own offsets, each on its format's strides
        if (!empty(samples)) {
            k.mix_held_text = transcript_of(m, samples)
        }
        return
    }
    t |> success(m.kq_lane, "the un-pinned load takes the kq lane")
    t |> equal(gigaam_exec_fmt(m), "kq", "the lane's name where the K-quant members mix")
    t |> equal(gigaam_kq_members(m), "k4+k6+q8", "the members: Q4_K attention, Q6_K FF, Q8_0 conv pointwise")
    var want = ""
    if (exact_reference(t, k.refs, "ru_short", want)) {
        lane_clip(t, m, "ru_short", "e2e_rnnt", "kq mix", want, "f16 lane")
    }
    if (!empty(samples)) {
        k.mix_text = transcript_of(m, samples)
    }
}

// The mixed carrier's held staging mints the streamed mint's model, after the block: the same transcript.
[cold_path]
def private kq_mix_held(t : T?; k : E2eKept) {
    if (!asr_clip_present("ru_short.wav")) {
        t |> skip("ru_short.wav not present - the transcript compare")
        return
    }
    t |> success(!empty(k.mix_text) && !empty(k.mix_held_text), "the streamed and the held mint kept their transcripts")
    t |> equal(k.mix_held_text, k.mix_text, "the held staging mints the streamed mint's model: the same transcript")
}

// The Q8_0 carrier, whose every block GEMM is Q8_0, on its `kq` form: the kq lane serves them, named `q8`.
[cold_path]
def private kq_q8_0_cell(t : T?; m : GigaamModel; k : E2eKept) {
    t |> success(m.kq_lane, "the un-pinned load takes the kq lane")
    t |> equal(gigaam_exec_fmt(m), "q8", "the lane's name where every seat is Q8_0")
    t |> equal(gigaam_kq_members(m), "q8", "the carrier's one member")
    var want = ""
    if (exact_reference(t, k.refs, "ru_short", want)) {
        lane_clip(t, m, "ru_short", "e2e_rnnt", "kq q8", want, "f16 lane")
    }
}

// The Q4_K carrier's load on the box's GPU flavor (`#gigaam-planes`): the kq lane on the device where its chain serves
// that lane, else the kq lane on the CPU image - a Vulkan device off the f16 GEMM feed (`DASLLAMA_COOPMAT=sdot4`) among
// them; the transcript holds the word bar against the f16 carrier's exact lane.
[cold_path]
def private test_gigaam_kq_load_flavor(t : T?; refs : ExactRefs) {
    own_load("asserts on the load itself: the flavor the family's load lands on under the serving tower, minted into scratch")
    let path = path_join(models_dir(), "gigaam-v3-e2e-rnnt-q4_k.gguf")
    reset_gigaam_q8()
    {
        let kq_dev = serving_tower_device_up(TowerFamily.gigaam) ? serving_tower_dev(TowerFamily.gigaam) : TowerDev.none   // the box fact: the device the chain rides stands up
        let dlim = path_join(test_temp_dir(), "ga_load_flavor.dlim")
        with_image_destination(dlim) {   // the cold mint lands in scratch, not beside the carrier
            var inscope m <- load_gigaam_model(path)
            to_log(LOG_INFO, "test_gigaam: the box's device {kq_dev}: loaded {gigaam_exec_fmt(m)} on {m.dev_backend}\n")
            if (kq_dev != TowerDev.none) {
                t |> success(m.kq_lane && m.dev_backend == kq_dev, "the chain serves the kq lane: the carrier's own planes on the device")
            } else {
                t |> success(m.kq_lane && m.dev_backend == TowerDev.none, "no device the chain rides: the kq lane on the CPU image")
            }
            var want = ""
            if (exact_reference(t, refs, "ru_short", want)) {
                lane_clip(t, m, "ru_short", "e2e_rnnt", gigaam_exec_fmt(m), want, "f16 lane")
            }
        }
        remove(dlim)
    }
}

//! The kq lane planner's refusals, each over a copy of the Q4_K carrier with tensors retyped (`gguf_retyped_copy`): a float
//! GEMM among the quantized ones, a member the lane has no seat for (a per-32 Q5_1, NVFP4), q, k and v across two classes, and a
//! file that does not read; the lane peek's float disjuncts - BF16 and F32 GEMMs are the exact lane's, not the kq lane's.
[test(description = "Over retyped copies of the Q4_K carrier the kq planner refuses a float GEMM among quantized ones, a Q5_1 or NVFP4 seat, and q in Q8_0 beside K-quant k and v, each by name, stages an unchanged copy, and the lane peek tags BF16 and F32 GEMMs as the exact lane")]
def test_gigaam_kq_refusals(tst : T?) {
    own_load("asserts on the load itself - its refusal: the kq planner over copies of the carrier with tensors retyped")
    let path = path_join(models_dir(), "gigaam-v3-e2e-rnnt-q4_k.gguf")
    return if (!model_available(tst, path))
    let l0 = "encoder.layers.0."
    tst |> run("the kq carrier's planner refuses what its lane cannot seat") @(t : T?) {
        let mixed = gguf_retyped_refusal(kq_carrier(), "ga_mixed", { "{l0}ff1.linear1.weight" => GGML_TYPE_F16 }) $(p) {
            gigaam_lane_tag(p, false, false)
        }
        t |> success(find(mixed, "mix quantized and float tensors") >= 0, "a float GEMM among quantized ones refused at the lane peek: '{mixed}'")
        for (gt in [GGML_TYPE_Q5_1, GGML_TYPE_NVFP4]) {
            let why = gguf_retyped_refusal(kq_carrier(), "ga_seat_{gt}", { "{l0}ff1.linear1.weight" => gt }) $(p) {
                var inscope st <- stage_gigaam_model(p)
            }
            t |> success(find(why, "has no seat for") >= 0 && find(why, "{l0}ff1.linear1.weight") >= 0, "a {ggml_type_name(gt)} GEMM refused at its seat naming the tensor: '{why}'")
        }
        let qkv = gguf_retyped_refusal(kq_carrier(), "ga_qkv", { "{l0}attn.q.weight" => GGML_TYPE_Q8_0 }) $(p) {
            var inscope st <- stage_gigaam_model(p)
        }
        t |> success(find(qkv, "mix Q8_0 with a K-quant format") >= 0, "q in Q8_0 beside a Q4_K k and v refused: '{qkv}'")
        let nothing : table<string; int>
        let none = gguf_retyped_refusal(kq_carrier(), "ga_clean", nothing) $(p) {
            var inscope st <- stage_gigaam_model(p)
        }
        t |> equal(none, "", "the copy with nothing retyped stages (the control)")
        let unread = panic_text() $ {
            gigaam_lane_tag(path_join(test_temp_dir(), "ga_absent.gguf"), false, false)
        }
        t |> success(find(unread, "cannot read model") >= 0, "a file that does not read refused at the lane peek: '{unread}'")
    }
    tst |> run("the lane peek reads BF16 and F32 block GEMMs as the exact lane's") @(t : T?) {
        let gemms <- ["ff1.linear1", "ff1.linear2", "attn.q", "attn.k", "attn.v", "attn.out", "conv.pw1", "conv.pw2", "ff2.linear1", "ff2.linear2"]
        var retype <- {for (i in range(16 * length(gemms))); "encoder.layers.{i / length(gemms)}.{gemms[i % length(gemms)]}.weight" => GGML_TYPE_BF16}
        retype["{l0}attn.q.weight"] = GGML_TYPE_F32
        let dst = path_join(test_temp_dir(), "ga_float.gguf")
        gguf_retyped_copy(path, dst, retype)
        t |> equal(gigaam_lane_tag(dst, false, false), "gigaam-f16", "BF16 and F32 GEMMs: the exact lane's tag")
        t |> equal(gigaam_lane_tag(path, false, false), "gigaam-kq", "the Q4_K carrier: the kq lane's tag (the control)")
        remove(dst)
        delete retype
    }
}

//! `tower_mm`'s form without the Q8_K sums refuses a kq-lane model - its K-quant seats read them - model-free.
[test(description = "The `tower_mm` form without Q8_K sums panics on a kq-lane model, naming the form with the sums it must take")]
def test_gigaam_tower_mm_needs_the_sums(t : T?) {
    t |> run("the tower_mm form with no Q8_K sums refuses a kq-lane model") @(t : T?) {
        let m = GigaamModel(kq_lane = true)
        var y, x : array<float>
        var xq : array<int8>
        var xs : array<float>
        let why = panic_text() $ {
            tower_mm(m, y, 0l, x, xq, xs, 256l, 1l, 1l)
        }
        t |> success(find(why, "takes the tower_mm form with the Q8_K sums") >= 0, "refused naming the form: '{why}'")
    }
}

//! The kq lane's seat index over the chain's virtual offsets: every block GEMM of `gigaam_layer_offsets`'s record maps to its
//! place in layout order, layer by layer - model-free, over the v3 geometry.
[test(description = "Over the v3 geometry `fc_gemm_seat_index` maps each of every layer's ten block GEMM virtual offsets, and the last GEMM's last element, to its seat in layout order")]
def test_gigaam_seat_index(t : T?) {
    t |> run("the ten block GEMMs' virtual offsets map to their seats in layout order") @(t : T?) {
        var m = GigaamModel(d_model = 768l, n_ff = 3072l, n_layer = 16l, conv_kernel = 5l)
        m.gemm_stride = gigaam_gemm_stride(m.d_model, m.n_ff)
        m.aux_stride = 1l
        for (l in range64(m.n_layer)) {
            let lo = gigaam_layer_offsets(m, l)
            let woffs = fixed_array(lo.ff1a_w, lo.ff1b_w, lo.q_w, lo.k_w, lo.v_w, lo.o_w, lo.pw1_w, lo.pw2_w, lo.ff2a_w, lo.ff2b_w)
            for (wo, i in woffs, count()) {
                t |> equal(fc_gemm_seat_index(m.d_model, m.n_ff, m.gemm_off, m.gemm_stride, wo), l * FC_BLOCK_GEMMS + int64(i), "layer {l} GEMM {i}")
            }
            t |> equal(fc_gemm_seat_index(m.d_model, m.n_ff, m.gemm_off, m.gemm_stride, lo.ff2b_w + m.d_model * m.n_ff - 1l), l * FC_BLOCK_GEMMS + FC_BLOCK_GEMMS - 1l, "layer {l}: the last GEMM's last element")
        }
        delete m
    }
}

[cold_path]
def private test_gigaam_e2e_rnnt(t : T?; m : GigaamModel; k : GaKept) {
    variant_cell(t, m, k.form, "e2e_rnnt", "ru_short,ru_mid")
}

[cold_path]
def private test_gigaam_e2e_ctc(t : T?; m : GigaamModel; k : GaKept) {
    variant_cell(t, m, k.form, "e2e_ctc", "ru_short")
}

[cold_path]
def private test_gigaam_charwise_rnnt(t : T?; m : GigaamModel; k : GaKept) {
    variant_cell(t, m, k.form, "rnnt", "ru_short")
}

// A long clip past the cap splits at silences, on the f16 e2e carrier's `f16` form; a Multilingual model conditioned on Russian.
[cold_path]
def private test_gigaam_long_form(t : T?; m : GigaamModel) {
    let wav = asr_clip("ru_long.wav")
    let refs_path = asr_clip("ru_fleurs.json")
    if (!stat(wav).is_valid || !stat(refs_path).is_valid) {
        t |> skip("ru_long.wav or ru_fleurs.json not present")
        return
    }
    var refs = FleursRefs()
    t |> success(load_json_file(refs_path, refs), "ru_fleurs.json read")
    let reference = join([for (c in refs.long_clips); c.text], " ")
    let samples <- load_audio_16k_mono(wav)
    var st = GigaamState()
    gigaam_session_lang(m, st, gigaam_is_multilingual(m) ? "ru" : "")
    let spans <- gigaam_chunks(st, samples)
    t |> success(length(spans) > 1, "ru_long: {length(spans)} spans")
    var last_end = 0l
    for (sp in spans) {
        t |> success(sp.end - sp.start <= GIGAAM_MAX_CLIP_S * AUDIO_SAMPLE_RATE, "ru_long: span [{sp.start}, {sp.end}) within the cap")
        t |> success(sp.start >= last_end, "ru_long: spans ascend without overlap")
        last_end = sp.end
    }
    var segs : array<TranscribeSegment>
    var lang = ""
    let n = gigaam_transcribe(m, st, samples, $(seg) {
        segs |> push_clone(seg)
    }, lang)
    t |> equal(n, length(spans), "ru_long: one segment a span")
    for (s, sp in segs, spans) {
        t |> equal(s.t0, sp.start * 100l / AUDIO_SAMPLE_RATE, "ru_long: a segment starts at its span")
        to_log(LOG_INFO, "test_gigaam: ru_long [{s.t0}, {s.t1}] cs: {s.text}\n")
        t |> success(!empty(s.text), "ru_long: segment [{s.t0}, {s.t1}] carries text")
    }
    span_seams_ok(t, [for (s in segs); s.text])
    let text = join([for (s in segs); s.text], " ")
    let agree = word_agreement(text, reference)
    to_log(LOG_INFO, "test_gigaam: ru_long words {agree} of {length(ru_words(reference))} reference words\n")
    t |> success(agree >= LONG_WORD_AGREE, "ru_long: {agree} of the references' words, in order")
    let shuffled = join([for (i in range(length(refs.long_clips))); refs.long_clips[length(refs.long_clips) - 1 - i].text], " ")
    let control = word_agreement(text, shuffled)
    to_log(LOG_INFO, "test_gigaam: ru_long control (references in reverse order) {control}\n")
    t |> success(control < LONG_WORD_AGREE, "ru_long: the references in reverse order miss the bar ({control})")
}

//! ru_long's segment texts in span order, as `gigaam_transcribe` hands them out: every segment after one that carried words
//! leads with a space, and the texts written back to back, as the one-call transcribe writes them, hold each segment's words,
//! none glued across a seam
def private span_seams_ok(t : T?; texts : array<string>) {
    var seams = 0
    var glued = 0
    var after_words = false
    var inscope seg_words : array<string>
    for (s in texts) {
        if (after_words && !empty(s)) {
            seams++
            glued += starts_with(s, " ") ? 0 : 1
        }
        after_words = after_words || !empty(s)
        seg_words |> push_from(ru_words(s))
    }
    let one_call = join(texts, "")
    to_log(LOG_INFO, "test_gigaam: ru_long one-call text: {one_call}\n")
    t |> success(seams > 0, "ru_long: {seams} seams between segments that carry words")
    t |> equal(glued, 0, "ru_long: segments after one that carried words that lead with no space")
    t |> equal(join(ru_words(one_call), " "), join(seg_words, " "), "ru_long: the one-call text holds each segment's words, none glued across a seam")
}

// ru_long on a raw head, whose block runs no long-form cell: the one-call text's span seams (`span_seams_ok`).
[cold_path]
def private test_gigaam_span_seams(t : T?; m : GigaamModel) {
    let wav = asr_clip("ru_long.wav")
    if (!stat(wav).is_valid) {
        t |> skip("ru_long.wav not present")
        return
    }
    let samples <- load_audio_16k_mono(wav)
    var st = GigaamState()
    gigaam_session_lang(m, st, gigaam_is_multilingual(m) ? "ru" : "")
    var inscope texts : array<string>
    var lang = ""
    let n = gigaam_transcribe(m, st, samples, $(seg) {
        texts |> push(seg.text)
    }, lang)
    delete st
    t |> success(n > 1, "ru_long: {n} segments")
    span_seams_ok(t, texts)
}

[test(description = "Through the ASR facade a decoder GGUF needs its mmproj")]
def test_gigaam_facade(tst : T?) {
    tst |> run("a decoder GGUF needs its mmproj, where the gigaam GGUF loads alone") @(t : T?) {
        let decoder = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
        return if (!model_available(t, decoder))
        t |> success(asr_needs_mmproj(decoder), "a decoder GGUF needs its mmproj")
    }
}

// The facade's gigaam arms, on the f16 e2e carrier's `f16` form: the one-file carrier, its caps, the session's language
// and the family's own transcript.
[cold_path]
def private gigaam_facade_arms(t : T?; m : AsrModel) {
    gigaam_facade_arms_of(t, m, E2E_RNNT, "f16", false)
}

//! `gigaam_facade_arms` over the carrier `file`, whose lane the facade names `exec`; `ru_en` a GigaAM-v4 carrier's, which
//! transcribes Russian and English with the default auto, takes no language input and reports the code a session named
def private gigaam_facade_arms_of(t : T?; m : AsrModel; file, exec : string; ru_en : bool) {
    return if (!jit_only(t))
    let wav = asr_clip("ru_short.wav")
    if (!stat(wav).is_valid) {
        t |> skip("ru_short.wav not present")
        return
    }
    t |> success(!asr_needs_mmproj(path_join(models_dir(), file)), "the gigaam GGUF loads alone")
    var inscope c <- caps(m)
    t |> equal(join(c.languages, ","), ru_en ? "ru,en" : "ru", "the caps' languages")
    t |> equal(c.default_lang, ru_en ? "auto" : "ru", "the caps' default language")
    t |> success(c.timestamps == AsrTimestamps.segment && !c.translate && !c.streaming, "segment timestamps, no translate, whole-clip")
    t |> equal(asr_exec_fmt(m), exec, "the facade's exec format is the family's")
    let refused = panic_text() ${
        var inscope other <- create_session(m, ru_en ? "de" : "en")
    }
    t |> success(find(refused, ru_en ? "ru, en, or auto" : "transcribes Russian (ru)") >= 0, "a language the model does not transcribe is refused: {refused}")
    let samples <- load_audio_16k_mono(wav)
    var inscope s <- create_session(m, "")
    var segs : array<TranscribeSegment>
    let n = transcribe(m, s, samples) $(seg) {
        segs |> push_clone(seg)
    }
    var st = GigaamState()
    var lang = ""
    var direct = ""
    gigaam_transcribe(m.ga, st, samples, $(seg) {
        direct += seg.text
    }, lang)
    t |> equal(n, 1, "one segment under the clip cap")
    t |> equal(s.detected_lang, ru_en ? "" : "ru", "the detected language")
    t |> success(n == 1 && segs[0].text == direct && !empty(direct), "the facade's transcript is the family's: '{direct}'")
    if (ru_en) {
        for (code in ["ru", "en"]) {
            var inscope named <- create_session(m, code)
            let text = transcribe(m, named, samples)
            t |> equal(named.detected_lang, code, "a {code} session reports {code}")
            t |> equal(text, direct, "a {code} session's transcript is the session's with no language: the model takes none")
        }
    }
    for (seg in segs) {
        t |> success(is_finite(seg.avg_logprob) && seg.avg_logprob <= 0.0,
            "a finite mean log-probability at or under 0 ({seg.avg_logprob})")
    }
}

//! The v3 CTC carrier's header, every field one the loader takes.
def private good_hparams() : GigaamHparams {
    return GigaamHparams(sample_rate = AUDIO_SAMPLE_RATE, mel_center = false, attention = "rotary", conv_norm = "layer_norm",
        n_fft = 320l, win_length = 320l, d_model = 768l, n_head = 16l, head_dim = 48l, n_ff = 3072l, subsampling = 4l,
        n_sub_ch = 768l, subs_kernel = 5l, conv_kernel = 5l, n_classes = 34l, n_vocab = 33l, blank_id = 33l,
        head = "ctc", tokenizer = "charwise", n_tokens = 33l, pred_layers = 1l)
}

def private hparams_refusal(h : GigaamHparams) : string {
    return panic_text() ${
        gigaam_check_hparams(h)
    }
}

def private refused_with(t : T?; h : GigaamHparams; fragment, what : string) {
    let why = hparams_refusal(h)
    t |> success(find(why, fragment) >= 0, "{what}: refused naming '{fragment}', got '{why}'")
}

//! the v3 header with `edit` applied must be refused naming `fragment`
def private refused_field(t : T?; fragment : string; edit : block<(var h : GigaamHparams) : void>) {
    var h = good_hparams()
    invoke(edit, h)
    refused_with(t, h, fragment, fragment)
}

[test(description = "`gigaam_check_hparams` accepts the v3 CTC and one-layer RNNT headers and refuses, naming the field, a head neither ctc nor rnnt, a two-layer predictor, d_model or ff_dim off the 32 lattice, and an odd head_dim")]
def test_gigaam_hparam_refusals(t : T?) {
    t |> run("the v3 headers are taken: ctc, and rnnt with its one predictor layer") @(t : T?) {
        t |> equal(hparams_refusal(good_hparams()), "", "the ctc header")
        var rnnt = good_hparams()
        rnnt.head = "rnnt"
        t |> equal(hparams_refusal(rnnt), "", "the rnnt header")
        var ctc_layers = good_hparams()
        ctc_layers.pred_layers = 2l
        t |> equal(hparams_refusal(ctc_layers), "", "a ctc head reads no predictor layer count")
    }
    t |> run("a head neither ctc nor rnnt is refused") @(t : T?) {
        var h = good_hparams()
        h.head = "tdt"
        refused_with(t, h, "neither ctc nor rnnt", "head tdt")
    }
    t |> run("an rnnt predictor of two layers is refused") @(t : T?) {
        var h = good_hparams()
        h.head = "rnnt"
        h.pred_layers = 2l
        refused_with(t, h, "the predictor has 2 layers", "pred_layers 2")
    }
    t |> run("a d_model off the 32 lattice is refused") @(t : T?) {
        var h = good_hparams()
        h.d_model = 784l
        h.n_head = 8l
        h.head_dim = 98l
        h.n_sub_ch = 784l
        refused_with(t, h, "d_model 784 is not a multiple of 32", "d_model 784")
    }
    t |> run("an ff_dim off the 32 lattice is refused") @(t : T?) {
        var h = good_hparams()
        h.n_ff = 3080l
        refused_with(t, h, "ff_dim 3080 is not a multiple of 32", "ff_dim 3080")
    }
    t |> run("an odd head_dim is refused") @(t : T?) {
        var h = good_hparams()
        h.n_head = 256l
        h.head_dim = 3l
        refused_with(t, h, "head_dim 3 is odd", "head_dim 3")
    }
}

[test(description = "Every other unsupported GigaAM header field (sample rate, centered STFT, attention, conv norm, window, heads, subsampling, kernels, blank, tokenizer, token count) is refused by its own clause, and `gigaam_check_arch` refuses a llama GGUF")]
def test_gigaam_hparam_clauses(t : T?) {
    t |> run("every other header field the served encoder and decoders do not take is refused by its own clause") @(t : T?) {
        refused_field(t, "the sample rate is not 16 kHz") $(var h) {
            h.sample_rate = 8000
        }
        refused_field(t, "a centered STFT") $(var h) {
            h.mel_center = true
        }
        refused_field(t, "only rotary attention") $(var h) {
            h.attention = "rel_pos"
        }
        refused_field(t, "only the layer_norm conv module") $(var h) {
            h.conv_norm = "batch_norm"
        }
        refused_field(t, "the window length differs from n_fft") $(var h) {
            h.win_length = 400l
        }
        refused_field(t, "n_heads x head_dim is not d_model") $(var h) {
            h.head_dim = 32l
        }
        refused_field(t, "subsampling 4 only") $(var h) {
            h.subsampling = 8l
        }
        refused_field(t, "its channels must be d_model") $(var h) {
            h.n_sub_ch = 512l
        }
        refused_field(t, "even conv kernels") $(var h) {
            h.subs_kernel = 4l
        }
        refused_field(t, "even conv kernels") $(var h) {
            h.conv_kernel = 6l
        }
        refused_field(t, "the blank is not the class past the vocab") $(var h) {
            h.blank_id = 0l
        }
        refused_field(t, "the blank is not the class past the vocab") $(var h) {
            h.n_classes = 33l
        }
        refused_field(t, "tokenizer type 'bpe' is neither spm nor charwise") $(var h) {
            h.tokenizer = "bpe"
        }
        refused_field(t, "the token table has 32 entries, the vocab 33") $(var h) {
            h.n_tokens = 32l
        }
    }
    t |> run("a GGUF of another architecture is refused") @(t : T?) {
        let why = panic_text() ${
            gigaam_check_arch("llama", "no-such-x.gguf")
        }
        t |> success(find(why, "'no-such-x.gguf' is a 'llama' GGUF, not gigaam") >= 0, "llama refused: {why}")
        let taken = panic_text() ${
            gigaam_check_arch("gigaam", "no-such-x.gguf")
        }
        t |> equal(taken, "", "gigaam taken")
    }
}

def private span_list(spans : array<SpeechSegment>) : string => join([for (s in spans); "[{s.start},{s.end})"], " ")

[test(description = "`kq_members_of` names a kq carrier's K-quant members by their tiles' names with Q8_0 aside or absent, and names none for an empty members string, so a carrier whose CPU cell wrote no members reaches no tile census")]
def test_kq_members_of(t : T?) {
    t |> run("the members' names split on '+', Q8_0 and empty names dropped") @(t : T?) {
        t |> equal(join(kq_members_of("k4+k6+q8"), "+"), "k4+k6", "the mixed carrier's K-quant members, Q8_0 aside")
        t |> equal(length(kq_members_of("")), 0, "an unwritten members string names no member")
        t |> equal(join(kq_members_of("k4+k6"), "+"), "k4+k6", "a carrier of K-quant members alone, no Q8_0 seat among them")
        t |> equal(length(kq_members_of("q8")), 0, "control: a carrier whose every seat is Q8_0 names no K-quant member")
    }
}

[test(description = "`gigaam_spans` merges short speech regions under the cap, closes a span when the next region would pass it, cuts a region longer than the cap into ascending cap-sized spans, and yields none for no regions")]
def test_gigaam_spans(t : T?) {
    t |> run("two short regions merge into one span under the cap") @(t : T?) {
        let spans <- gigaam_spans([SpeechSegment(start = 0l, end = 30l), SpeechSegment(start = 40l, end = 90l)], 100l)
        t |> equal(span_list(spans), "[0,90)")
    }
    t |> run("regions past the cap together close the span and open the next") @(t : T?) {
        let spans <- gigaam_spans([SpeechSegment(start = 0l, end = 60l), SpeechSegment(start = 70l, end = 130l)], 100l)
        t |> equal(span_list(spans), "[0,60) [70,130)")
    }
    t |> run("a region longer than the cap is cut at the cap into ascending spans") @(t : T?) {
        let spans <- gigaam_spans([SpeechSegment(start = 0l, end = 30l), SpeechSegment(start = 50l, end = 280l)], 100l)
        t |> equal(span_list(spans), "[0,30) [50,150) [150,250) [250,280)")
        var last_end = 0l
        for (s in spans) {
            t |> success(s.end - s.start <= 100l && s.start >= last_end, "[{s.start},{s.end}) within the cap, after the last")
            last_end = s.end
        }
    }
    t |> run("no regions, no spans") @(t : T?) {
        let none : array<SpeechSegment>
        let spans <- gigaam_spans(none, 100l)
        t |> equal(length(spans), 0)
    }
}

[test(description = "`gigaam_chunks` on a silent clip past the cap panics naming a missing silero VAD weights path, and with the shipped weights returns no span and no refusal")]
def test_gigaam_long_clip_needs_the_vad(t : T?) {
    t |> run("a clip past the cap splits at the VAD's silences, and refuses where the VAD weights are missing") @(t : T?) {
        var samples : array<float>
        samples |> resize(int(GIGAAM_MAX_CLIP_S * AUDIO_SAMPLE_RATE) + 1)
        with_dasllama_jobque_() {
            let was = set_vad_model_path_probe_("/nonexistent/silero_vad.bin")
            var st = GigaamState()
            let why = panic_text() ${
                var inscope spans <- gigaam_chunks(st, samples)
            }
            set_vad_model_path_probe_(was)
            delete st
            t |> success(find(why, "the silero VAD weights are not at '/nonexistent/silero_vad.bin'") >= 0, "refused naming the path: '{why}'")
            var st2 = GigaamState()
            let taken = panic_text() ${
                var inscope spans <- gigaam_chunks(st2, samples)
                t |> equal(length(spans), 0, "a silent clip past the cap: no speech, no span")
            }
            delete st2
            t |> equal(taken, "", "the shipped weights: no refusal")
        }
    }
}

[test(description = "With the device decode seat answering no (`with_rnnt_device_refusing`), GigaAM's GPU flavor pick fails naming the family, the home and the reason - its device decode does not take the RNNT head; the control: with the seat serving, the same lane picks that home")]
def test_gigaam_gpu_flavor_refused(t : T?) {
    let meta = GigaamModel(q8 = true)
    let home = gigaam_dev_flavor(meta)
    if (home == TowerDev.none || !gigaam_gpu_serves()) {
        t |> skip("no GPU home's encoder seat serves gigaam on this box: nothing to refuse")
        return
    }
    let why = panic_text() {
        with_rnnt_device_refusing() {
            let picked = gigaam_dev_flavor(meta)
            t |> equal(picked, TowerDev.none, "unreached: the pick fails first")
        }
    }
    t |> success(find(why, "gigaam cannot load on the") >= 0 && find(why, "its device decode does not take the RNNT head") >= 0,
        "the pick fails naming gigaam and the reason: '{why}'")
    t |> equal(gigaam_dev_flavor(meta), home, "the control: the seat put back, the pick is the {home} home again")
}

[test(description = "A Metal staging's f32 CTC head moves whole off the f32 plane's tail into the head piece's source rows (`tower_tail_rows_cut`): the plane keeps the floats ahead of it, and the piece the Metal bake pads from the rows holds the weights' rows zero-padded to 64 then the bias; a range short of the tail is refused, and a model that kept its head in the plane bakes no piece (the controls)")]
def test_gigaam_ctc_rows_piece(t : T?) {
    t |> run("the f32 CTC head's one copy on a Metal image") @(t : T?) {
        let pre = 5l
        let nc = 3l
        let d = 4l
        let n = nc * d + nc
        var inscope blob <- [for (i in range64(pre + n)); i < pre ? float(i) : 100.0 + float(i - pre)]
        var inscope rows : array<float>
        let short = panic_text() $ {
            tower_tail_rows_cut(blob, pre, n - 1l, rows, "test")
        }
        t |> success(find(short, "is not the f32 plane's tail") >= 0 && long_length(blob) == pre + n, "a range short of the tail is refused, the plane whole: '{short}'")
        tower_tail_rows_cut(blob, pre, n, rows, "test")
        t |> equal(long_length(blob), pre, "the plane keeps the floats ahead of the head alone")
        t |> equal(long_length(rows), n, "the rows are the head's weights and bias")
        return if (long_length(rows) != n)
        t |> success(rows[0] == 100.0 && rows[n - 1l] == 100.0 + float(n - 1l), "in the file's order")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            var b : TowerDevBuild
            var pr = PlaneF()
            plane_view(pr, rows)
            t |> success(metal_gigaam_ctc_bake(GigaamModel(d_model = d, n_classes = nc, ctc_w = -1l), pr, b), "the Metal bake pads the piece off the rows")
            let off = b.plan[1]
            t |> equal(b.plan[2], (64l * d + nc) * 4l, "the piece is the weights at 64 rows, then the bias")
            unsafe {
                let p = addr<float const?>(b.blob[off])
                t |> success(p[0] == 100.0 && p[nc * d - 1l] == 100.0 + float(nc * d - 1l) && p[nc * d] == 0.0 && p[64l * d - 1l] == 0.0,
                    "the weights' rows, then zero rows to the tile")
                t |> success(p[64l * d] == 100.0 + float(nc * d) && p[64l * d + nc - 1l] == 100.0 + float(n - 1l), "the bias behind them")
            }
            var nb : TowerDevBuild
            t |> success(!metal_gigaam_ctc_bake(GigaamModel(d_model = d, n_classes = nc, ctc_w = 5l), pr, nb), "a model that kept its head in the plane bakes no piece")
            delete b
            delete nb
        }
    }
}

[test(description = "On the Metal home with the half tensor GEMM read as not compiled (`set_metal_tower_hmm_off_`), a q8 GigaAM carrier whose CTC head is F16 fails its flavor pick naming the F16 head - at the load, never at the first clip; the controls: the same lane with an f32 head picks the Metal home, and the F16 head picks it with the half GEMM compiled")]
def test_gigaam_f16_head_half_gate(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let meta = GigaamModel(q8 = true, ctc_f16 = true)
        let home = gigaam_dev_flavor(meta)
        if (home != TowerDev.metal) {
            t |> skip("the q8 lane picks the {home} home on this box: no Metal flavor to gate")
            return
        }
        let was = set_metal_tower_hmm_off_(true)
        var why = ""
        var f32_head = TowerDev.none
        with_put_back($ {
            set_metal_tower_hmm_off_(was)
        }) {
            f32_head = gigaam_dev_flavor(GigaamModel(q8 = true))
            why = panic_text() {
                let picked = gigaam_dev_flavor(meta)
                t |> equal(picked, TowerDev.none, "unreached: the pick fails first")
            }
        }
        t |> success(find(why, "gigaam cannot load on the Metal home asked") >= 0 && find(why, "F16 CTC head") >= 0,
            "the pick fails naming the F16 head: '{why}'")
        t |> equal(f32_head, TowerDev.metal, "the control: an f32 head needs no half GEMM and picks the Metal home")
    } else {
        t |> skip("no das_metal on this build")
    }
}

[test(description = "The GigaAM facade refuses a translate session at transcribe, `gguf_is_side_file` marks the ASR carrier and an mmproj but not a decoder, and the loader refuses another family's .dlim while mapping the carrier's own image")]
def test_gigaam_facade_refusals(tst : T?) {
    tst |> run("a translate session on a model whose caps declare no translation is refused at transcribe") @(t : T?) {
        with_dasllama_jobque_() {
            var inscope m = AsrModel(kind = AsrKind.gigaam)
            m.ga.n_fft = 320l
            m.ga.hop = 160l
            m.ga.n_mel = 64l
            var samples : array<float>
            samples |> resize(100)
            var inscope s = AsrSession()
            let plain = panic_text() ${
                transcribe(m, s, samples)
            }
            t |> equal(plain, "", "a transcribe session runs")
            s.translate = true
            let why = panic_text() ${
                transcribe(m, s, samples)
            }
            t |> success(find(why, "this model does not translate") >= 0, "refused: '{why}'")
        }
    }
    tst |> run("the side files: a one-file ASR carrier and a projector (arch clip) serve no chat, a decoder does") @(t : T?) {
        let ga = path_join(models_dir(), E2E_RNNT)
        let mmproj = path_join(models_dir(), "mmproj-Qwen3-ASR-0.6B-bf16.gguf")
        let decoder = path_join(models_dir(), "Qwen3-ASR-0.6B-Q8_0.gguf")
        return if (!model_available(t, ga) || !model_available(t, mmproj) || !model_available(t, decoder))
        t |> success(gguf_is_side_file(ga), "the GigaAM carrier is a side file")
        t |> success(gguf_is_side_file(mmproj), "the mmproj is a side file")
        t |> success(!gguf_is_side_file(decoder), "the decoder is no side file")
    }
    tst |> run("a .dlim another family prepared is refused by the GigaAM loader") @(t : T?) {
        own_load("asserts on the load itself - its refusal: another family's image, minted into scratch, is refused")
        let ga = path_join(models_dir(), "gigaam-v3-e2e-rnnt-f16.gguf")
        let smol = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
        return if (!jit_model_available(t, ga) || !model_available(t, smol))
        with_dasllama_jobque_() {
            let other = path_join(test_temp_dir(), "smollm2.dlim")
            var inscope lm <- load_gguf(smol, QuantMode.q8)
            t |> success(save_model_image(lm, other), "SmolLM2's image saves under the test's temp directory")
            let why = panic_text() ${
                var inscope m <- load_gigaam_model(other)
            }
            t |> success(find(why, "is not a prepared gigaam image") >= 0, "refused: '{why}'")
        }
    }
    tst |> run("the GigaAM carrier's own .dlim, baked by its cold load, maps through the loader") @(t : T?) {
        own_load("reloads the model: the cold load bakes the carrier's image, which the cell loads back by path")
        let ga = path_join(models_dir(), "gigaam-v3-e2e-rnnt-f16.gguf")
        let smol = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
        return if (!jit_model_available(t, ga) || !model_available(t, smol) || !image_rail_on(t))
        with_dasllama_jobque_() {
            let taken = panic_text() ${
                var inscope cold <- load_gigaam_model(ga)
                //! the image the cold load prepared on this box: the exact lane on the device the tower serves, not the CPU lane's name
                var inscope warm <- load_gigaam_model(image_path_for(ga, tower_dev_tag(gigaam_image_tag(false), cold.dev_backend)))
                t |> equal(warm.n_layer, cold.n_layer, "the carrier's own image maps")
            }
            t |> equal(taken, "", "the carrier's own image: no refusal")
        }
    }
}

[test(description = "A clip shorter than n_fft makes `gigaam_transcribe` return zero segments, hand out none, report Russian, and not panic")]
def test_gigaam_short_span(t : T?) {
    t |> run("a clip shorter than n_fft transcribes no segment and does not panic") @(t : T?) {
        var inscope m = GigaamModel(n_fft = 320l, hop = 160l, n_mel = 64l)
        var st = GigaamState()
        var samples : array<float>
        samples |> resize(100)
        var lang = ""
        var segs = 0
        let n = gigaam_transcribe(m, st, samples, $(seg) {
            segs++
        }, lang)
        t |> equal(n, 0, "the segment count")
        t |> equal(segs, 0, "segments handed out")
        t |> equal(lang, "ru")
    }
}

let private DEVICE_PLOG_BAR = 1e-5   //!< the device decode's plog off the CPU decoder's: float log-sums against double, ~1e-6 measured

//! a transducer carrier's device-decode twins: `form` the form whose legs run, `kind` the carrier's kind
struct private DecodeKept {
    form : string
    kind : string
    twins : array<RnntDecodeTwin>
}

// The device legs of the decode twin, on a lane's `+served` form - the flavor the lane serves on this box: each clip's
// encode with the serving tower pinned on, then the transducer decode on the build's device seat, counted once there -
// projected on the device, off the encode's own device rows where the tower encoded (the encode recorded a device
// generation), off uploaded rows where the CPU encoded. The encode's rows are kept for the CPU form's legs.
[cold_path]
def private decode_dev_legs(t : T?; m : GigaamModel; var k : DecodeKept) {
    for (clip in ["ru_short", "ru_mid"]) {
        let tag = "{k.kind} {m.q8 ? "q8" : "f16"} {clip}"
        continue if (rnnt_seat_skip(t, tag))
        if (m.dev_backend == TowerDev.none) {
            t |> skip("{tag}: the box serves the lane on its CPU image (a Vulkan device off the f16 GEMM feed) - the device seat decodes GPU images alone")
            continue
        }
        let path = asr_clip("{clip}.wav")
        if (!stat(path).is_valid) {
            t |> skip("{tag}: {clip}.wav not present")
            continue
        }
        var d = RnntDecodeTwin(tag = tag, q8 = m.q8, cpu_q8 = m.q8)
        {
            var inscope samples <- load_audio_16k_mono(path)
            var st = GigaamState()
            d.tt = gigaam_encode_span(samples, 0l, min(long_length(samples), GIGAAM_MAX_CLIP_S * AUDIO_SAMPLE_RATE), m, st)
            let device_encoded = st.enc_gen != 0ul
            d.rows := st.x
            rnnt_decode_dev_leg(t, "test_gigaam: {tag}", 1l, device_encoded ? 1l : 0l) {
                gigaam_decode(m, st, d.tt)
            }
            d.dev := st.toks
            d.dev_text = gigaam_detokenize(m, d.dev)
            delete st
        }
        d.legs = 1
        k.twins |> emplace(d)
    }
}

// The CPU legs of the decode twin, on the lane's CPU form: the device form's kept rows decoded on the CPU loop with the seat
// pinned off (the decode counter must not move, so a knob that pins nothing reds), then at 1.05x - the control.
[cold_path]
def private decode_cpu_legs(t : T?; mc : GigaamModel; var k : DecodeKept) {
    for (d in k.twins) {
        continue if (d.cpu_q8 != mc.q8 || d.legs != 1)
        {
            var stc = GigaamState()
            rnnt_decode_cpu_legs(t, "test_gigaam: {d.tag}", d) $(rows; tt; var toks) {
                stc.x := rows
                gigaam_decode(mc, stc, tt)
                toks := stc.toks
            }
            d.cpu_text = gigaam_detokenize(mc, d.cpu)
            delete stc
        }
    }
}

// A form's legs of a transducer carrier's device-decode twin.
[cold_path]
def private decode_legs(t : T?; m : GigaamModel; var k : DecodeKept) {
    with_dasllama_jobque_() {
        if (gigaam_form_of(k.form).edit == "served") {
            decode_dev_legs(t, m, k)
        } else {
            decode_cpu_legs(t, m, k)
        }
    }
}

// The transducer decode on the build's device seat against the CPU decoder's, after the carrier's block, the twins of the
// lane `k.form` names (`f16`, `q8`): the same ids and frames, the plog within `DEVICE_PLOG_BAR`, the 1.05x control's plogs
// outside it; both decodes' transcripts logged.
[cold_path]
def private test_gigaam_device_decode_twin(t : T?; k : DecodeKept) {
    for (d in k.twins) {
        continue if (d.q8 != (k.form == "q8"))
        rnnt_decode_twin_held(t, "test_gigaam: {d.tag}", d, DEVICE_PLOG_BAR)
    }
}

// The CTC head's device legs on the Metal seat, on a CTC carrier's `f16@dev` and `q8@dev` forms (`ga_ctc_dev_leg`).
[cold_path]
def private ctc_head_metal_dev(t : T?; m : GigaamModel; var k : GaKept) {
    return if (!jit_only(t))
    ga_ctc_dev_leg(t, m, k, "test_gigaam", "{k.strs?["kind"] ?? ""} {m.q8 ? "q8" : "f16"} ru_short", false)
}

// The CTC head's device legs on the family's discrete seat, on a CTC carrier's `+served` forms (`ga_ctc_dev_leg`).
[cold_path]
def private ctc_head_discrete_dev(t : T?; m : GigaamModel; var k : GaKept) {
    ga_ctc_dev_leg(t, m, k, "test_audio", "gigaam {replace(k.strs?["kind"] ?? "", "_", "-")} {m.q8 ? "q8" : "f16"} ru_short", true)
}

// The CTC head on the Metal seat against the CPU head, after a CTC carrier's block, the lane `k.form` names (`ga_ctc_held`).
[cold_path]
def private test_gigaam_ctc_head_metal(t : T?; k : GaKept) {
    ga_ctc_held(t, k, "test_gigaam")
}

//! the frames whose pick is not the oracle's argmax where the oracle's top two log-probabilities sit apart by `CTC_TIE_MARGIN` or
//! more: a near-tie frame may pick either
def private oracle_hard_flips(picks : array<int>; lp : Npy) : int {
    var hard = 0
    for (f in range64(min(long_length(picks), lp.rows))) {
        var a = -3.4e38
        var b = -3.4e38
        var best = 0
        for (c in range64(lp.cols)) {
            let v = lp.data[f * lp.cols + c]
            if (v > a) {
                b = a
                a = v
                best = int(c)
            } elif (v > b) {
                b = v
            }
        }
        if (picks[f] != best && a - b >= CTC_TIE_MARGIN) {
            to_log(LOG_WARNING, "test_gigaam: frame {f} picks {picks[f]}, the oracle {best}, margin {a - b}\n")
            hard++
        }
    }
    return hard
}

//! One CTC head decode over the oracle's encoder rows: the picks, the ids, the emitted tokens' worst probability off the oracle's
//! softmax, the transcript, and the build's device seat's served count it moved (0 with no seat)
struct private CtcOracleLeg {
    picks : array<int>
    ids : array<int>
    worst : float
    text : string
    served : int64
}

//! the oracle's encoder rows `enc` through the CTC head of `m`, the build's GPU tower on (`device`) or off
def private ctc_oracle_leg(m : GigaamModel; enc, lp : Npy; device : bool) : CtcOracleLeg {
    var r : CtcOracleLeg
    var st = GigaamState()
    st.x := enc.data
    with_tower_home(!device) {
        let c0 = ctc_seat_heads()
        gigaam_decode(m, st, enc.rows)
        r.served = ctc_seat_heads() - c0
    }
    r.picks <- copy_span(st.picks, 0l, enc.rows)
    r.ids <- [for (x in st.toks); x.id]
    r.worst = ctc_plog_worst(st.toks, lp)
    r.text = gigaam_detokenize(m, st.toks)
    delete st
    return <- r
}

// The CTC head alone against the oracle, a leg a form: the oracle's encoder rows (`encoded.npy`) through the head on the
// lane's CPU form (the tower off) and, where the build's device seat serves on the box (Metal's, else Vulkan's), on its
// `+served` form (counted once, off the uploaded rows) - each frame's pick the oracle's argmax but at a near-tie frame,
// the emitted tokens' probabilities within `PLOG_BAR` of the oracle's softmax, the ids the oracle's. The head reads the
// carrier's halfwords in ``wblob``, so the control is the carrier staged with the head's halfwords zeroed there, the
// `+nohead` forms: its ids leave the oracle's on every leg.
[cold_path]
def private test_gigaam_ctc_head_oracle(t : T?; m : GigaamModel; k : GaKept) {
    return if (!jit_only(t))
    let kind = k.strs?["kind"] ?? ""
    let clip = "ru_short"
    return if (!dumps_present(t, clip, kind))
    let f = gigaam_form_of(k.form)
    let device = f.edit == "served" || f.edit == "nohead_served"
    let dir = dump_dir(clip, kind)
    let tag = "{clip}_{kind} {f.lane == "q8" ? "q8" : "f16"} ctc head"
    let enc <- read_npy("{dir}/encoded.npy")
    let lp <- read_npy("{dir}/ctc_logprobs.npy")
    var tk = OracleTokens()
    t |> success(load_json_file("{dir}/tokens.json", tk), "{tag}: tokens.json read")
    if (f.edit == "nohead" || f.edit == "nohead_served") {
        var inscope z <- ctc_oracle_leg(m, enc, lp, device)
        t |> success(!sequence_equal(z.ids, tk.ids), "{tag} {device ? rnnt_seat_name() : "cpu"}: the control - the head's halfwords zeroed in wblob leave the oracle's ids ({length(z.ids)} tokens)")
        return
    }
    if (!device) {
        t |> success(m.ctc_f16, "{tag}: the head serves off the carrier's halfwords")
        t |> equal(enc.cols, m.d_model, "{tag}: the oracle's encoder rows are d_model wide")
        t |> equal(lp.cols, m.n_classes, "{tag}: the oracle's log-probabilities are n_classes wide")
    }
    let leg = device ? "{tag} {rnnt_seat_name()}" : "{tag} cpu"
    var inscope r <- ctc_oracle_leg(m, enc, lp, device)
    to_log(LOG_INFO, "test_gigaam: {leg}: token probabilities off the oracle's softmax by {r.worst}: {r.text}\n")
    t |> equal(r.served, device ? 1l : 0l, "{leg}: the head served {device ? "on the device seat" : "on the CPU"}")
    t |> equal(oracle_hard_flips(r.picks, lp), 0, "{leg}: the picks are the oracle's argmax but at a near-tie frame")
    t |> success(!empty(r.ids) && r.worst <= PLOG_BAR, "{leg}: token probabilities within {PLOG_BAR} of the oracle's softmax ({r.worst})")
    t |> success(sequence_equal(r.ids, tk.ids), "{leg}: the token ids are the oracle's")
}

//! the corpus harness spawned on this binary over `args` under DASLLAMA_IMAGE=0 (no sidecar beside the stocked carrier), its
//! output into `out`; 300 s covers a cold JIT of the facade's ASR and translation modules
def private run_corpus_eval(args : array<string>; var out : string&) : int {
    let prev_image = env_value_of("DASLLAMA_IMAGE")
    set_env_variable("DASLLAMA_IMAGE", "0")
    let root = get_das_root()
    var argv <- daslang_argv(example_daslang(), ["-jit", "-dasroot", root,
        "{root}/modules/dasLLAMA/harness/asr_corpus_eval.das", "--"])
    argv |> push_from(args)
    let rc = run_and_capture(argv, out, 300.0)
    set_env_variable("DASLLAMA_IMAGE", prev_image)
    return rc
}

[test(description = "The asr_corpus_eval harness on the Q4_K carrier transcribes a FLEURS-layout split up to --limit into one hypothesis row carrying the clip's words, translating with a Bergamot student where present, and refuses an unknown --lane by name")]
def test_gigaam_corpus_eval(tst : T?) {
    tst |> run("the corpus harness transcribes a FLEURS-layout split up to --limit, translating where --nmt names a student, and refuses a lane it has no name for") @(t : T?) {
        return if (!model_available(t, kq_carrier()))
        let clip = asr_clip("ru_short.wav")
        if (!stat(clip).is_valid) {
            t |> skip("ru_short.wav not present under the ASR corpus")
            return
        }
        let corpus = path_join(test_temp_dir(), "ga_corpus")
        mkdir_rec(path_join(corpus, "test"))
        var why = ""
        t |> success(copy_file(clip, path_join(corpus, "test/a.wav"), true, why), "the clip staged: {why}")
        fopen(path_join(corpus, "test.tsv"), "wb") $(f) {
            fwrite(f, "1\ta.wav\tв среду\n2\ta.wav\tв среду\n")   // nolint:STYLE039 - the corpus's Russian reference
        }
        let nmt = path_join(models_dir(), "bergamot/ru-en-base-memory/model.ruen.intgemm.alphas.bin")
        let has_nmt = stat(nmt).is_valid
        if (!has_nmt) {
            to_log(LOG_WARNING, "test_gigaam: no Bergamot ru-en student under the models - the corpus run's --nmt columns go unchecked\n")
        }
        let hyp = path_join(corpus, "hyp/kq.tsv")
        var argv <- ["--model", kq_carrier(), "--corpus", corpus, "--out", hyp, "--limit", "1", "--threads", "8"]
        if (has_nmt) {
            argv |> push_from(["--nmt", nmt])
        }
        var out = ""
        let rc = run_corpus_eval(argv, out)
        t |> equal(0, rc, "the run exits clean: {slice(out, max(0, length(out) - 600))}")
        t |> success(find(out, "LOAD\tgigaam-v3-e2e-rnnt-q4_k.gguf") >= 0 && find(out, "DONE\t1 clips") >= 0, "LOAD names the carrier and DONE counts the one clip --limit kept:\n{out}")
        var inscope rows : array<string>
        fopen(hyp, "rb") $(f) {
            return if (f == null)
            while (!feof(f)) {
                let line = strip_right(fgets(f))
                rows |> push(line) if (!empty(line))
            }
        }
        t |> equal(1, length(rows), "one row, --limit's count, out of the split's two")
        return if (length(rows) != 1)
        var inscope cols <- split(rows[0], "\t")
        t |> equal(has_nmt ? 7 : 5, length(cols), "id, wav, seconds, ms, hypothesis{has_nmt ? ", both translations" : ""}: {rows[0]}")
        return if (length(cols) < 5)
        t |> equal("1", cols[0], "the split's first id")
        t |> success(find(cols[4], "телевизионные") >= 0, "the hypothesis carries the clip's words ({cols[4]})")   // nolint:STYLE039 - the clip's Russian word
        if (has_nmt && length(cols) == 7) {
            t |> success(find(cols[6], "Wednesday") >= 0, "the reference translated ({cols[6]})")
        }
        var bad = ""
        let brc = run_corpus_eval(["--model", kq_carrier(), "--corpus", corpus, "--out", hyp, "--lane", "f16"], bad)
        t |> equal(1, brc, "a lane that is neither q8 nor exact is a refusal")
        t |> success(find(bad, "--lane is q8 or exact") >= 0, "and says so by name: {slice(bad, max(0, length(bad) - 600))}")
    }
}

//! the hypotheses of a corpus run's TSV at `path`, a row's fifth column each, in the split's order
def private corpus_hyps(path : string) : array<string> {
    var hyps : array<string>
    fopen(path, "rb") $(f) {
        return if (f == null)
        while (!feof(f)) {
            var inscope cols <- split(strip_right(fgets(f)), "\t")
            hyps |> push(cols[4]) if (length(cols) >= 5)
        }
    }
    return <- hyps
}

//! the corpus harness over the split of `clips` clips at `corpus` on `model` and `lane`, its exit and clip count checked; its hypotheses
def private corpus_lane_hyps(t : T?; model, corpus, lane : string; clips : int) : array<string> {
    let hyp = path_join(corpus, "hyp/{lane}.tsv")
    var out = ""
    let rc = run_corpus_eval(["--model", model, "--corpus", corpus, "--out", hyp, "--lane", lane], out)
    t |> equal(0, rc, "{base_name(model)} {lane}: the run exits clean: {slice(out, max(0, length(out) - 600))}")
    t |> success(find(out, "DONE\t{clips} clips") >= 0, "{base_name(model)} {lane}: DONE counts the {clips} clips:\n{out}")
    return <- corpus_hyps(hyp)
}

[test(description = "The corpus harness over the three Russian corpus clips - ru_short, ru_mid and ru_long past the 25 s cap - on the GigaAM-v4 e2e CTC carrier writes the q8 lane's hypotheses equal to the exact lane's clip for clip - a driver-against-itself compare on the home the load picks, whose serve the device cells prove; the control: each q8 hypothesis is off the next clip's exact one")]
def test_gigaam_v4_corpus_lanes(tst : T?) {
    tst |> run("the q8 lane's corpus words are the exact lane's on the v4 e2e CTC head") @(t : T?) {
        let clips = fixed_array("ru_short.wav", "ru_mid.wav", "ru_long.wav")
        for (c in clips) {
            if (!stat(asr_clip(c)).is_valid) {
                t |> skip("{c} not present under the ASR corpus")
                return
            }
        }
        let corpus = path_join(test_temp_dir(), "ga_v4_corpus")
        mkdir_rec(path_join(corpus, "test"))
        var why = ""
        for (c in clips) {
            t |> success(copy_file(asr_clip(c), path_join(corpus, "test/{c}"), true, why), "{c} staged: {why}")
        }
        fopen(path_join(corpus, "test.tsv"), "wb") $(f) {
            fwrite(f, "1\tru_short.wav\t-\n2\tru_mid.wav\t-\n3\tru_long.wav\t-\n")
        }
        let model = path_join(models_dir(), V4_E2E_CTC)
        return if (!model_available(t, model))
        let n = length(clips)
        var inscope exact <- corpus_lane_hyps(t, model, corpus, "exact", n)
        var inscope q8 <- corpus_lane_hyps(t, model, corpus, "q8", n)
        t |> equal(length(q8), n, "{V4_E2E_CTC}: a hypothesis a clip on the q8 lane")
        t |> equal(length(exact), n, "{V4_E2E_CTC}: a hypothesis a clip on the exact lane")
        return if (length(q8) != n || length(exact) != n)
        for (i in range(n)) {
            t |> equal(q8[i], exact[i], "{V4_E2E_CTC} {clips[i]}: the q8 lane's words are the exact lane's")
            t |> success(q8[i] != exact[(i + 1) % n], "{V4_E2E_CTC} {clips[i]}: the control - the next clip's exact words differ")
        }
    }
}


//! a kq carrier's forms: its own lane's CPU form, then the Metal twin's (minted and run under the portable backend) and
//! the discrete twin's
def private kq_twin_forms(t : T?; var forms : array<string>; file : string) {
    add_served_forms(t, forms, file, ["kq+portable", "kq@dev+portable", "kq_z8@dev+portable"], metal_build_why())
    add_served_forms(t, forms, file, ["kq+served", "kq_z8@dev"], audio_discrete_form_why(TowerFamily.gigaam))
}

//! a kq carrier's twin cells of the form `form`: the Metal twin's under the portable backend - the CPU kq leg in disk
//! order on the portable batch GEMM, as the Metal image holds its planes - and the discrete twin's where `discrete`
def private kq_twin_cells(t : T?; var m : GigaamModel; form : string; discrete : bool; var kept : GaKept) {
    let f = gigaam_form_of(form)
    if (f.edit == "portable") {
        let pinned = with_kernel_backend("portable") {
            tower_cell(t, "{kept.carrier}: the kq lane's Metal twin, the {form} form's legs", m, kept, @@ga_metal_kq_legs)
        }
        t |> success(pinned, "{kept.carrier}: the portable backend pinned for the kq lane's {form} form")
    } elif (discrete && (form == "kq" || form == "kq+served" || form == "kq_z8@dev")) {
        tower_cell(t, "{kept.carrier}: the kq lane's discrete twin, the {form} form's legs", m, kept, @@ga_discrete_kq_legs)
    }
}

//! a kq carrier's twin compares after its block
def private kq_twin_held(t : T?; file : string; var kept : GaKept) {
    if (empty(metal_build_why())) {
        kept_cell(t, "{file}: the kq lane on the Metal chain vs the CPU kq chain", kept, @@ga_metal_kq_twin)
    }
    if (empty(audio_discrete_form_why(TowerFamily.gigaam))) {
        kept_cell(t, "{file}: the kq lane on the discrete home's chain vs the CPU kq chain", kept, @@ga_discrete_kq_twin)
    }
}

// The e2e transducer's f16 carrier's block: the external reference, the quantized carriers' reference, the long form, the
// facade's arms, and the device twins' legs with their compares after it.
[cold_path]
def private e2e_rnnt_f16_block(t : T?; var kept : GaKept; var e2e : E2eKept) {
    var inscope dec = DecodeKept(kind = "e2e_rnnt")
    let metal_on = empty(metal_build_why())
    let discrete_on = empty(audio_discrete_form_why(TowerFamily.gigaam))
    let seat_on = empty(ga_seat_why())
    var inscope forms : array<string>
    add_served_forms(t, forms, E2E_RNNT, ["f16+served"], either_why(ga_seat_why(), audio_discrete_form_why(TowerFamily.gigaam)))
    add_served_forms(t, forms, E2E_RNNT, ["q8+served"], ga_seat_why())
    forms |> push("f16")
    forms |> push("q8")
    add_served_forms(t, forms, E2E_RNNT, ["q8@dev", "q8_z8@dev"], either_why(metal_build_why(), audio_discrete_form_why(TowerFamily.gigaam)))
    add_served_forms(t, forms, E2E_RNNT, ["f16@dev"], metal_build_why())
    add_served_forms(t, forms, E2E_RNNT, ["f16_z8@dev"], audio_discrete_form_why(TowerFamily.gigaam))
    let ran = with_model_once(t, "audio", "gigaam-v3-e2e-rnnt-f16.gguf", forms, @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, E2E_RNNT, form, m.ga)
            kept.form = form
            e2e.form = form
            dec.form = form
            let served = form == "f16+served" || form == "q8+served"
            if (form == "f16") {
                tower_cell(t, "e2e_rnnt: the f16 lane matches the external reference stage by stage", m.ga, kept, @@test_gigaam_e2e_rnnt)
                tower_cell(t, "e2e_rnnt: the exact lane's transcripts and rows, the quantized carriers' reference", m.ga, e2e, @@exact_reference_kept)
                tower_cell(t, "ru_long: past the cap the clip splits at silences into spans of at most 25 s, the words the references'", m.ga, @@test_gigaam_long_form)
                tower_cell(t, "the facade's gigaam arms: caps, exec format, the one-file carrier, session language, transcribe", m, @@gigaam_facade_arms)
            } elif (form == "q8") {
                tower_cell(t, "e2e_rnnt: the q8 lane's transcript agrees with the oracle's words", m.ga, kept, @@test_gigaam_e2e_rnnt)
            }
            if (seat_on && (served || form == "f16" || form == "q8")) {
                tower_cell(t, "e2e_rnnt: the transducer decode twin, the {form} form's legs", m.ga, dec, @@decode_legs)
            }
            if (metal_on && form == "f16@dev") {
                coverage_tower_gigaam_metal(t,
                    "GigaAM v3 e2e-rnnt: the kernel census's jfk on the Metal f16 image",
                    m.ga)
            }
            if (metal_on && !served) {
                tower_cell(t, "GigaAM v3 e2e-rnnt: the Metal twin, the {form} form's legs", m.ga, kept, @@ga_metal_legs)
            }
            if (discrete_on && form != "q8+served") {
                tower_cell(t, "GigaAM v3 e2e-rnnt: the discrete twin, the {form} form's legs", m.ga, kept, @@ga_discrete_legs)
            }
        }
    }
    if (ran && seat_on) {
        dec.form = "f16"
        kept_cell(t, "e2e_rnnt f16: the transducer decode on the device seat is the CPU decoder's", dec, @@test_gigaam_device_decode_twin)
        dec.form = "q8"
        kept_cell(t, "e2e_rnnt q8: the transducer decode on the device seat is the CPU decoder's", dec, @@test_gigaam_device_decode_twin)
    }
    if (ran && metal_on) {
        kept_cell(t, "GigaAM v3 e2e-rnnt: the Metal rotary FastConformer chain vs the CPU exact chain on the FLEURS ru clips, the q8 lane and the Q4_K carrier's kq lane beside it", kept, @@test_gigaam_metal_twin)
    }
    if (ran && discrete_on) {
        kept_cell(t, "GigaAM v3 e2e-rnnt: the discrete home's rotary FastConformer front and blocks on every lane - the q8 lane vs the CPU q8 chain, the exact lane off the halfwords vs the CPU exact chain, the Q4_K carrier's kq lane vs the CPU kq chain - on the FLEURS ru clips", kept, @@test_gigaam_discrete_twin)
    }
}

// The published Q4_K carrier's block, after the f16 carrier's: the kq lane, the lane flag and the pins, the kq lane's
// device twins, then the cells that own their load - the Q8_0 seats against the file and the family's load on the box's
// flavor.
[cold_path]
def private e2e_rnnt_q4_k_block(t : T?; var kept : GaKept; var e2e : E2eKept) {
    var inscope kq_forms <- ["kq"]
    add_served_forms(t, kq_forms, KQ, ["kq@dev"], device_up_why(TowerFamily.gigaam))
    kq_forms |> push_from(["kq+q8flag", "q8+pinned", "f32+pinned"])
    kq_twin_forms(t, kq_forms, KQ)
    let kq_discrete = empty(audio_discrete_form_why(TowerFamily.gigaam))   //! asked outside the forms: the kq form runs on the CPU home
    kept.carrier = "k4"
    kept.fmt = "k4"
    let kq_ran = with_model_once(t, "audio", "gigaam-v3-e2e-rnnt-q4_k.gguf", kq_forms, @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, KQ, form, m.ga)
            kept.form = form
            e2e.form = form
            if (form == "kq") {
                tower_cell(t, "e2e_rnnt q4_k: the kq lane serves the carrier's own planes", m.ga, e2e, @@test_gigaam_kq_lane)
                tower_cell(t, "e2e_rnnt q4_k: the un-pinned mint's lane name, transcript and rows", m.ga, e2e, @@kq_flag_leg)
            } elif (form == "kq@dev") {
                tower_cell(t, "e2e_rnnt q4_k: the kq lane serves the carrier's own planes, on the GPU flavor too", m.ga, e2e, @@test_gigaam_kq_lane)
            } elif (form == "kq+q8flag") {
                tower_cell(t, "e2e_rnnt q4_k: the mint that took the q8 flag, its lane name and transcript", m.ga, e2e, @@kq_flag_leg)
            } elif (form == "q8+pinned") {
                tower_cell(t, "e2e_rnnt q4_k: a pinned q8 lane dequantizes the carrier into Q8_0 planes", m.ga, e2e, @@kq_pinned_q8_cell)
            } elif (form == "f32+pinned") {
                tower_cell(t, "e2e_rnnt q4_k: a pinned exact lane widens the carrier to f32", m.ga, e2e, @@kq_pinned_exact_cell)
            }
            kq_twin_cells(t, m.ga, form, kq_discrete, kept)
        }
    }
    if (kq_ran) {
        kept_cell(t, "e2e_rnnt q4_k: the q8 flag a kq carrier's staging and mint take changes nothing - the carrier's planes decide", e2e, @@kq_flag_held)
        kept_cell(t, "e2e_rnnt q4_k: the kq lane's encoder rows sit no further from the carrier widened to f32 than the pinned q8 lane's requant of it", e2e, @@kq_rows_held)
        kq_twin_held(t, KQ, kept)
        t |> run("e2e_rnnt q4_k: the kq lane's Q8_0 seats are the carrier's blocks, moved exactly") @(t : T?) {
            q8_seats_exact(t, "gigaam-v3-e2e-rnnt-q4_k.gguf")
        }
        unsafe {
            t |> run("e2e_rnnt q4_k: the load serves the carrier's own planes - on the device where its chain serves the lane, else on the CPU image") @capture(& e2e)(t : T ?) {
                test_gigaam_kq_load_flavor(t, e2e.refs)
            }
        }
    }
}

// The other quantized carriers' blocks, after the f16 carrier's: the local mint mixing two K-quant members, and the
// carrier whose every seat is Q8_0.
[cold_path]
def private e2e_rnnt_other_blocks(t : T?; var kept : GaKept; var e2e : E2eKept) {
    var inscope mix_forms <- ["kq", "kq+held"]
    kq_twin_forms(t, mix_forms, KQ_MIX)
    let mix_discrete = empty(audio_discrete_form_why(TowerFamily.gigaam))   //! asked outside the forms: the kq form runs on the CPU home
    kept.carrier = "mix"
    kept.fmt = "kq"
    let mix_ran = with_model_once(t, "audio", "gigaam-v3-e2e-rnnt-q4_k-mix-local.gguf", mix_forms, @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, KQ_MIX, form, m.ga)
            kept.form = form
            e2e.form = form
            if (form == "kq" || form == "kq+held") {
                tower_cell(t, "e2e_rnnt q4_k + q6_k: the kq lane serves a carrier mixing two K-quant members, the {form} form", m.ga, e2e, @@test_gigaam_kq_other_carriers)
            }
            kq_twin_cells(t, m.ga, form, mix_discrete, kept)
        }
    }
    if (mix_ran) {
        kept_cell(t, "e2e_rnnt q4_k + q6_k: the held staging mints the streamed mint's model", e2e, @@kq_mix_held)
        kq_twin_held(t, KQ_MIX, kept)
    }
    let q8_0_ran = with_model_once(t, "audio", "gigaam-v3-e2e-rnnt-q8_0.gguf", ["kq"], @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, KQ_Q8_0, form, m.ga)
            tower_cell(t, "e2e_rnnt q8_0: a carrier whose every block GEMM is Q8_0 serves them on the kq lane", m.ga, e2e, @@kq_q8_0_cell)
        }
    }
    if (q8_0_ran) {
        t |> run("e2e_rnnt q8_0: a carrier whose every block GEMM is Q8_0 serves them exactly on the kq lane") @(t : T?) {
            q8_seats_exact(t, "gigaam-v3-e2e-rnnt-q8_0.gguf")
        }
    }
}

// The e2e transducer's f16 carrier's block, then the quantized carriers' - each reads the f16 block's exact lane.
[cold_path]
def private e2e_rnnt_blocks(t : T?) {
    var inscope kept <- ga_kept()
    var inscope e2e = E2eKept()
    e2e_rnnt_f16_block(t, kept, e2e)
    e2e_rnnt_q4_k_block(t, kept, e2e)
    e2e_rnnt_other_blocks(t, kept, e2e)
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_tower_shutdown()
    }
    if (empty(audio_discrete_form_why(TowerFamily.gigaam))) {
        gpu_tower_shutdown(TowerFamily.gigaam)
    }
}

[test(description = "The GigaAM v3 e2e RNNT carriers load once a form. The f16 carrier matches the upstream dumps stage by stage within 1e-4 through the decode on two clips, its q8 lane's transcript holds 90 percent of the oracle's words with a half-silenced control under the bar; a long clip past the cap splits at silences into ascending non-overlapping spans of at most 25 s whose joined transcript holds 95 percent of the FLEURS references' words in order while the reversed references miss, and each segment after one that carried words leads with a space, the one-call text gluing no words across a seam; through the ASR facade the carrier loads alone, its caps are Russian segment-timestamped whole-clip, an English session is refused, and transcribe yields the family's own one-segment transcript; the transducer decode on the build's device seat emits the CPU decoder's ids and frames with plog within 1e-5, counted once on the device; on Metal the conv front and every block run on the device within 1e-2 of the CPU exact rows with the CPU transcript, a scaled mel outside the bar, the q8 lane holding its three-way bar; on the discrete home the q8 lane and the exact f16 lane hold their bars with the CPU chain ids and poisons outside. The Q4_K carrier loads on the kq lane named k4 with members k4+q8, its transcripts hold the q8 word bar against the f16 lane on the CPU and on the serving GPU tower with no decline, the q8 flag leaves its lane and transcript unchanged, its rows sit within 1.5x the pinned q8 lane's distance from the widened carrier, pinned q8 and f32 lanes transcribe, its Q8_0 seats equal the file's blocks bit for bit, its load lands on the GPU flavor where the device stands up, and its kq lane holds the three-way bar on either GPU home with every member tile counted. The mixed Q4_K and Q6_K carrier serves as kq with members k4+k6+q8, its held staging minting the same transcript, and the all-Q8_0 carrier as q8 with seats equal to the file's blocks")]
def test_gigaam_carriers_e2e_rnnt(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        e2e_rnnt_blocks(t)
    }
}

//! the forms of a CTC carrier: the head's device forms ahead of the CPU forms that read their rows
def private ctc_carrier_forms(t : T?; file : string) : array<string> {
    var forms : array<string>
    add_served_forms(t, forms, file, ["f16@dev", "q8@dev"], ga_ctc_metal_why())
    add_served_forms(t, forms, file, ["f16+served", "q8+served"], either_why(ga_ctc_seat_why(), audio_discrete_form_why(TowerFamily.gigaam)))
    forms |> push_from(["f16", "q8", "f16+nohead", "q8+nohead"])
    add_served_forms(t, forms, file, ["f16+nohead_served", "q8+nohead_served"], ga_ctc_seat_why())
    return <- forms
}

//! a CTC carrier's cells of the form `form`: the external reference, the CTC head's oracle legs, and the head's device
//! twin on the Metal seat or on the discrete seat
def private ctc_carrier_cells(t : T?; var m : GigaamModel; form : string; var kept : GaKept; lane_cell : function<(t : T?; m : GigaamModel; k : GaKept) : void>) {
    let kind = kept.strs?["kind"] ?? ""
    let f = gigaam_form_of(form)
    kept.form = form
    if (form == "f16") {
        tower_cell(t, "{kind}: the f16 lane matches the external reference stage by stage", m, kept, lane_cell)
    } elif (form == "q8") {
        tower_cell(t, "{kind}: the q8 lane's transcript agrees with the oracle's words", m, kept, lane_cell)
    }
    if (f.dev) {
        tower_cell(t, "{kind}: the CTC head on the Metal device seat, the {form} form's legs", m, kept, @@ctc_head_metal_dev)
        return
    }
    if (f.edit == "served" && empty(audio_discrete_form_why(TowerFamily.gigaam))) {
        tower_cell(t, "GigaAM v3 {replace(kind, "_", "-")}: the CTC head on the discrete device seat, the {form} form's legs", m, kept, @@ctc_head_discrete_dev)
    }
    if (empty(f.edit)) {
        tower_cell(t, "{kind}: the CTC head's CPU leg over the device form's rows, the {form} form", m, kept, @@ga_ctc_cpu_leg)
    }
    if (empty(f.edit) || empty(ga_ctc_seat_why())) {
        tower_cell(t, "{kind} {f.lane}: the CTC head over the oracle's encoder rows reads its halfwords and lands the oracle's picks, the {form} form", m, kept, @@test_gigaam_ctc_head_oracle)
    }
}

//! a CTC carrier's compares after its block: the head's device twin of each lane
def private ctc_carrier_held(t : T?; var kept : GaKept) {
    let kind = kept.strs?["kind"] ?? ""
    for (lane in ["f16", "q8"]) {
        kept.form = lane
        if (empty(ga_ctc_metal_why())) {
            kept_cell(t, "{kind} {lane}: the CTC head on the Metal device seat is the CPU head's", kept, @@test_gigaam_ctc_head_metal)
        }
        if (empty(audio_discrete_form_why(TowerFamily.gigaam))) {
            kept_cell(t, "GigaAM v3 {replace(kind, "_", "-")} {lane}: the CTC head on the discrete device seat is the CPU head's, off the encode's held rows and off uploaded rows", kept, @@test_gigaam_ctc_discrete_twin)
        }
    }
    if (empty(audio_discrete_form_why(TowerFamily.gigaam))) {
        gpu_tower_shutdown(TowerFamily.gigaam)
    }
}

[cold_path]
def private e2e_ctc_block(t : T?) {
    var inscope kept <- ga_kept()
    kept.strs["kind"] = "e2e_ctc"
    var inscope forms <- ctc_carrier_forms(t, E2E_CTC)
    let ran = with_model_once(t, "audio", "gigaam-v3-e2e-ctc-f16.gguf", forms, @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, E2E_CTC, form, m.ga)
            ctc_carrier_cells(t, m.ga, form, kept, @@test_gigaam_e2e_ctc)
        }
    }
    if (ran) {
        ctc_carrier_held(t, kept)
    }
}

[test(description = "The GigaAM v3 e2e CTC carrier loads once a form: its f16 lane matches the upstream dumps stage by stage within 1e-4 through the decode, and its q8 lane's transcript holds 90 percent of the oracle's words with a half-silenced control under the bar; over the oracle's encoder rows its CTC head, on the CPU and the build's device seat, picks the oracle's argmax but at near-ties, emits tokens within 1e-4 of the oracle's softmax and its exact ids, while zeroing the head's halfwords leaves the oracle's ids; on the Metal seat and on the discrete seat the head, f16 and q8, picks the CPU head's classes but at near-ties with log-sums within the bar and the same ids and transcript, from device and uploaded rows, while a 1.05x louder clip exceeds the bar")]
def test_gigaam_carrier_e2e_ctc(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        e2e_ctc_block(t)
    }
}

[cold_path]
def private ctc_block(t : T?) {
    var inscope kept <- ga_kept()
    kept.strs["kind"] = "ctc"
    var inscope forms <- ctc_carrier_forms(t, CTC)
    let ran = with_model_once(t, "audio", "gigaam-v3-ctc-f16.gguf", forms, @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, CTC, form, m.ga)
            ctc_carrier_cells(t, m.ga, form, kept, @@test_gigaam_ctc)
        }
    }
    if (ran) {
        ctc_carrier_held(t, kept)
    }
}

[test(description = "The GigaAM v3 CTC carrier loads once a form: its f16 lane matches the upstream package's dumps stage by stage (mel, front, every layer, encoded within 1e-4, then the decode), and the q8 lane's transcript holds 90 percent of the oracle's words while a half-silenced clip does not; over the oracle's encoder rows its CTC head, on the CPU and the build's device seat, picks the oracle's argmax but at near-ties, emits tokens within 1e-4 of the oracle's softmax and its exact ids, while zeroing the head's halfwords leaves the oracle's ids; on the Metal seat and on the discrete seat the head, f16 and q8, picks the CPU head's classes but at near-ties with log-sums within the bar and the same ids and transcript, from device and uploaded rows, while a 1.05x louder clip exceeds the bar")]
def test_gigaam_carrier_ctc(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        ctc_block(t)
    }
}

[cold_path]
def private charwise_rnnt_block(t : T?) {
    var inscope kept <- ga_kept()
    var inscope dec = DecodeKept(kind = "rnnt")
    let seat_on = empty(ga_seat_why())
    var inscope forms : array<string>
    add_served_forms(t, forms, RNNT, ["f16+served", "q8+served"], ga_seat_why())
    forms |> push_from(["f16", "q8"])
    let ran = with_model_once(t, "audio", "gigaam-v3-rnnt-f16.gguf", forms, @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, RNNT, form, m.ga)
            kept.form = form
            dec.form = form
            if (form == "f16") {
                tower_cell(t, "rnnt: the f16 lane matches the external reference stage by stage", m.ga, kept, @@test_gigaam_charwise_rnnt)
                tower_cell(t, "rnnt ru_long: a segment after one that carried words leads with a space, none glued across a seam", m.ga, @@test_gigaam_span_seams)
            } elif (form == "q8") {
                tower_cell(t, "rnnt: the q8 lane's transcript agrees with the oracle's words", m.ga, kept, @@test_gigaam_charwise_rnnt)
            }
            if (seat_on) {
                tower_cell(t, "rnnt: the transducer decode twin, the {form} form's legs", m.ga, dec, @@decode_legs)
            }
        }
    }
    if (ran && seat_on) {
        dec.form = "f16"
        kept_cell(t, "rnnt f16: the transducer decode on the device seat is the CPU decoder's", dec, @@test_gigaam_device_decode_twin)
        dec.form = "q8"
        kept_cell(t, "rnnt q8: the transducer decode on the device seat is the CPU decoder's", dec, @@test_gigaam_device_decode_twin)
    }
}

[test(description = "The GigaAM v3 char-wise RNNT carrier loads once a form: its f16 lane matches the upstream dumps stage by stage within 1e-4 through the decode, its q8 lane's transcript holds 90 percent of the oracle's words with a half-silenced control under the bar, on ru_long each segment after one that carried words leads with a space, the one-call text gluing no words across a seam, and on f16 and q8 lanes the transducer decode on the build's device seat emits the CPU decoder's ids and frames with plog within 1e-5, counted once on the device")]
def test_gigaam_carrier_rnnt(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        charwise_rnnt_block(t)
    }
}

// GigaAM-v4: the Zapformer carriers against the upstream package's dumps (`gigaam_oracle.py --variant v4_<head>_<kind>`), the
// default dumps reading the carrier's stored RoPE table. Each carrier loads once a form in its own block: an f16 carrier's
// `f16` form (the exact lane) runs the stage cells and the transcripts, its `q8` form the transcripts; a K-quant carrier's `kq`
// form (the file's own planes) and its `q8+pinned` and `f32+pinned` forms the transcripts at the word bar.

let private V4_E2E_RNNT = "gigaam-v4-e2e-rnnt-f16.gguf"
let private V4_E2E_CTC = "gigaam-v4-e2e-ctc-f16.gguf"
let private ML_E2E = "gigaam-multilingual-v2-e2e-rnnt-f16.gguf"
//! the K-quant Zapformer carriers, each fetched at its pin or derived on the box from its f16 carrier (`../performance/profile_common.das`'s entries)
let private V4_E2E_RNNT_KQ = "gigaam-v4-e2e-rnnt-q4_k-local.gguf"
let private V4_E2E_CTC_KQ = "gigaam-v4-e2e-ctc-q4_k-local.gguf"
let private ML_E2E_KQ = "gigaam-multilingual-v2-e2e-rnnt-q4_k-mix-local.gguf"
let private ZAP_CLIPS = "jfk,ru_short,ru_mid"
//! the encoders' layer counts over their three stacks: the layer dumps a carrier's stage cells read
let private V4_LAYERS = 19l
let private ML_LAYERS = 25l
//! the clips the Multilingual e2e carrier's `auto` dumps cover
let private ML_AUTO_CLIPS = "jfk,ru_short"

//! A Zapformer stage's bar on the exact lane: fp32 rounding over the carrier's own halfwords.
let private ZAP_STAGE_BAR = 1e-4
//! The mel's bar: jfk's quiet frames sit at the log's floor, where a float sum's last bits move the log (reads 3.9e-4).
let private ZAP_MEL_BAR = 1e-3
//! The device front's bar over the rows' largest magnitude and each frame's: the mel and every conv's input go to the f16 GEMM
//! as halves (2^-11 each), reading 2.6e-4 to 6e-4 on v4 and Multilingual-v2 over jfk, ru_short and ru_mid; the clip at 1.1x
//! (the log-mel moved by ln 1.1) reads near 1e-2, outside it.
let private ZAP_DEV_FRONT_BAR = 2e-3
//! The device encode's bars against the oracle past the front, over the rows' largest magnitude and each frame's. The f16 lane
//! stages every GEMM input and the flash tile's k, v and P as halves (the device's 1e-3 floor, v3's twin class); the q8 lane
//! adds the Q8_0 weights. Through the first two stacks every carrier reads under 1.1e-3 (f16) and 1.1e-2 (Q8_0); past
//! them the transducer encoder reads 2.2e-3 (f16) and 2.7e-2 (Q8_0), the CTC encoder 3.8e-2 on the f16 lane and up to 1.06 of
//! a frame on the q8 lane - where the CPU's own q8 lane reads 0.91, the Q8_0 weights' move on that encoder, so those
//! stages are held by the transcript alone
let private ZAP_DEV_F16_BAR = 5e-3
let private ZAP_DEV_Q8_BAR = 2e-2
let private ZAP_DEV_Q8_LATE_BAR = 5e-2
let private ZAP_DEV_CTC_F16_LATE_BAR = 8e-2
//! The Multilingual-v2 encoder's device bars, its language path's stages among them, over jfk, ru_short, ru_mid and the `auto`
//! sets. The f16 lane reads under 1.9e-3 through the first two stacks (their FiLMs included) and under 3.8e-3 past them, but
//! the late fusion's stages read up to 1.48e-2 of a frame (its hidden rows past the ReLU, whose small frames the bar divides
//! by) and 8.7e-3 at the encoded rows. The q8 lane reads
//! 1.59e-2 through the first two stacks and up to 0.22 of a frame past them (the encoded rows 0.148), where the CPU's own q8
//! lane reads 0.103 of a frame at jfk's encoded rows: the Q8_0 weights' move on this encoder
let private ZAP_DEV_ML_F16_FUSE_BAR = 3e-2
let private ZAP_DEV_ML_Q8_BAR = 3e-2
let private ZAP_DEV_ML_Q8_LATE_BAR = 0.3
//! A K-quant carrier's kq lane against the oracle: the Q4_K and Q6_K weights move the rows further than Q8_0's - through the
//! first two stacks (their FiLMs included) every carrier reads under 0.23 of a frame; past them up to 1.67 of a frame (the v4
//! CTC encoder's encoded rows on ru_mid), where the device rows sit within 0.05 rel_l2 of the CPU chain over the same weights
//! widened to f32 - the weights' move, held by the transcript and the CPU kq twin
let private ZAP_DEV_KQ_BAR = 0.3
//! the bar a device stage of `m` on `lane` is held at - a FiLM's by its stack `film_stack`, a K-quant carrier's kq lane's by
//! its own - 0 where the transcript alone holds it (`ZAP_DEV_F16_BAR`, `ZAP_DEV_ML_F16_FUSE_BAR`, `ZAP_DEV_KQ_BAR`)
def private zap_dev_bar(m : GigaamModel; lane : string; stop : TowerZapStop; film_stack : int64) : float {
    return ZAP_DEV_FRONT_BAR if (stop == TowerZapStop.front)
    let early = stop == TowerZapStop.stack0 || stop == TowerZapStop.stack1 || (stop == TowerZapStop.film && film_stack < 2l)
    return (early ? ZAP_DEV_KQ_BAR : 0.0) if (zap_kquant_lane(m))
    let f16 = lane == "f16"
    let ml = gigaam_is_multilingual(m)
    if (early) {
        return f16 ? ZAP_DEV_F16_BAR : (ml ? ZAP_DEV_ML_Q8_BAR : ZAP_DEV_Q8_BAR)
    } elif (m.head == GigaamHead.ctc) {
        return f16 ? ZAP_DEV_CTC_F16_LATE_BAR : 0.0
    } elif (ml) {
        let fused = stop == TowerZapStop.none || stop == TowerZapStop.fusion_hidden
        return f16 ? (fused ? ZAP_DEV_ML_F16_FUSE_BAR : ZAP_DEV_F16_BAR) : ZAP_DEV_ML_Q8_LATE_BAR
    }
    return f16 ? ZAP_DEV_F16_BAR : ZAP_DEV_Q8_LATE_BAR
}

//! the stages a device encode is held at, by its stage stop, and each stage's oracle dump
let private ZAP_DEV_STOPS = fixed_array(TowerZapStop.front, TowerZapStop.stack0, TowerZapStop.stack1, TowerZapStop.stack2, TowerZapStop.out_norm, TowerZapStop.none)
let private ZAP_DEV_DUMPS = fixed_array("front", "stack0_out", "stack1_out", "stack2_out", "out_norm", "encoded")

//! the stage scan's rows of the encode under test, by tag (`zap_tap`)
var private g_zap_taps : table<string; array<float>>

[cold_path]
def private zap_tap(tag : string; x : array<float>; span : RowSpan; cols, rows : int64) {
    var r <- [for (i in range64(rows * cols)); x[span.col + (i / cols) * span.stride + i % cols]]
    g_zap_taps[tag] <- r
}

//! the rows the scan kept under `tag`; empty where the encode ran no such stage
def private zap_tapped(tag : string) : array<float> {
    var r : array<float>
    get(g_zap_taps, tag) $(v) {
        r := v
    }
    return <- r
}

//! rows [rows][w][c], channels innermost, laid [rows][c][w] - the oracle's order for a front conv's output
def private zap_channel_major_rows(x : array<float>; rows, w, c : int64) : array<float>
    => <- [for (i in range64(rows * w * c)); x[(i / (w * c)) * w * c + (i % w) * c + (i / w) % c]]

//! One Zapformer stage against its dump: the dump's shape (`dump_rows` rows - a padded frame past `rows` on a stack the fold
//! pads), then the first `rows` rows each element within `bar` of the dump's largest magnitude.
def private zap_stage_ok(t : T?; tag : string; got : array<float>; dir, dump : string; rows, cols, dump_rows : int64; bar : float) {
    let path = "{dir}/{dump}.npy"
    t |> success(stat(path).is_valid, "{tag}: the oracle dumped {dump}")
    return if (!stat(path).is_valid)
    let want <- read_npy(path)
    t |> equal(want.rows, dump_rows, "{tag}: the dump's row count")
    t |> equal(want.cols, cols, "{tag}: the column count")
    t |> success(long_length(got) >= rows * cols, "{tag}: {long_length(got)} elements for {rows} rows of {cols}")
    return if (want.rows < rows || want.cols != cols || long_length(got) < rows * cols)
    check_rows(t, "test_gigaam: {tag}", copy_span(got, 0l, rows * cols), copy_span(want.data, 0l, rows * cols), stage_bar(bar), int(cols))
}

//! the front's three convs and the ConvNeXt against their dumps, each conv's rows taken channel-major as the oracle lays them
def private zap_front_stages(t : T?; z : GigaamZap; dir, tag : string; n_len : int64) {
    var w = z.n_mel
    var rows = n_len
    for (i, c in range(1, 4), fixed_array(z.ch1, z.ch2, z.ch3)) {
        var inscope got <- zap_tapped("front_conv{i}")
        var inscope lay <- zap_channel_major_rows(got, rows, w, c)
        zap_stage_ok(t, "{tag} front_conv{i}", lay, dir, "front_conv{i}", rows, w * c, rows, ZAP_STAGE_BAR)
        w = i < 3 ? (w - 3l) / 2l + 1l : w
        rows = i < 3 ? (rows - 1l) / 2l + 1l : rows
    }
    let nx <- zap_tapped("front_convnext")
    let lay <- zap_channel_major_rows(nx, rows, w, z.ch3)
    zap_stage_ok(t, "{tag} front_convnext", lay, dir, "front_convnext", rows, w * z.ch3, rows, ZAP_STAGE_BAR)
}

let private ZAP_LAYER0_TAGS = fixed_array("ff1", "qk_norm", "q", "k", "q_rope", "k_rope", "vg", "v_gated", "attn_core", "attn_out",
                                          "conv_u", "conv_gate", "conv_mean", "conv_dw", "conv_gated", "conv_act", "conv_out", "ff2", "mix")

//! the first layer of stack `s` piece by piece against the oracle's `s<S>l0_*` dumps; a stack with no conv module has none of
//! its pieces, in the scan or the dumps
def private zap_layer0_stages(t : T?; dir, tag : string; s, ts, dump_rows : int64) {
    for (name in ZAP_LAYER0_TAGS) {
        var inscope got <- zap_tapped(name)
        let dump = "s{s}l0_{name}"
        if (empty(got)) {
            t |> success(!stat("{dir}/{dump}.npy").is_valid, "{tag} {dump}: the oracle dumped a piece the encode did not run")
            continue
        }
        let rows = name == "conv_mean" ? 1l : ts
        zap_stage_ok(t, "{tag} {dump}", got, dir, dump, rows, long_length(got) / rows, dump_rows, ZAP_STAGE_BAR)
    }
}

//! a layer's dump name by its index over every stack: two digits
def private zap_layer_name(gl : int) : string => gl < 10 ? "0{gl}" : "{gl}"

//! Stack `s` over the `tt` front rows in ``st.x``, stage by stage: its input, projection, every layer (the first piece by
//! piece, block 0 against block 1's dump the control), the bypass, the transposed projection and its output.
def private zap_stack_stages(t : T?; m : GigaamModel; var st : GigaamState; dir, tag : string; s, tt, padded : int64; var gl : int&) {
    let z = m.zap
    let mm = gigaam_zap_mm(m)
    let sk = z.stacks[s]
    let w = zap_stack_width(z, s)
    let dump_rows = padded / sk.ds
    g_zap_taps |> clear()
    st.zap.scan_on = true
    let ts = zap_stack_open(z, mm, st.zap, s, st.x, tt)
    zap_stage_ok(t, "{tag} stack{s}_in", zap_tapped("stack_in"), dir, "stack{s}_in", ts, w, dump_rows, ZAP_STAGE_BAR)
    zap_stage_ok(t, "{tag} stack{s}_proj", zap_tapped("stack_proj"), dir, "stack{s}_proj", ts, sk.dim, dump_rows, ZAP_STAGE_BAR)
    for (l in range64(sk.n_layer)) {
        let ln = zap_layer_name(gl)
        zap_layer(z, mm, st.zap, s, l, ts)
        if (l == 0l) {
            zap_layer0_stages(t, dir, tag, s, ts, dump_rows)
            st.zap.scan_on = false
            let next <- read_npy("{dir}/layer_{zap_layer_name(gl + 1)}.npy")
            check_exceeds(t, "{tag}: layer {ln}'s rows against the next layer's dump - the compare tells layers apart",
                copy_span(st.zap.stream, 0l, ts * sk.dim), copy_span(next.data, 0l, ts * sk.dim), stage_bar(ZAP_STAGE_BAR))
        }
        zap_stage_ok(t, "{tag} layer_{ln}", st.zap.stream, dir, "layer_{ln}", ts, sk.dim, dump_rows, ZAP_STAGE_BAR)
        zap_film_stage(t, z, st, dir, tag, s, int64(gl), ts, dump_rows)
        zap_stack_bypass(z, mm, st.zap, s, l, ts)
        gl++
    }
    g_zap_taps |> clear()
    st.zap.scan_on = true
    zap_stack_close(z, mm, st.zap, s, st.x, ts)
    st.zap.scan_on = false
    zap_stage_ok(t, "{tag} stack{s}_bypass", zap_tapped("stack_bypass"), dir, "stack{s}_bypass", ts, sk.dim, dump_rows, ZAP_STAGE_BAR)
    zap_stage_ok(t, "{tag} stack{s}_proj_t", zap_tapped("stack_proj_t"), dir, "stack{s}_proj_t", ts, w, dump_rows, ZAP_STAGE_BAR)
    zap_stage_ok(t, "{tag} stack{s}_out", zap_tapped("stack_out"), dir, "stack{s}_out", ts, w, dump_rows, ZAP_STAGE_BAR)
}

//! Layer `gl`'s FiLM on stack `s`'s stream against its `film_NN` dump where the carrier names one, the layer's own rows
//! outside the dump's bar the control; a layer the carrier names none after has no dump.
def private zap_film_stage(t : T?; z : GigaamZap; var st : GigaamState; dir, tag : string; s, gl, ts, dump_rows : int64) {
    let ln = zap_layer_name(int(gl))
    if (zap_film_of(z, gl) < 0l) {
        t |> success(!stat("{dir}/film_{ln}.npy").is_valid, "{tag} film_{ln}: the oracle dumped a FiLM the carrier does not name")
        return
    }
    let n = ts * z.stacks[s].dim
    let want <- read_npy("{dir}/film_{ln}.npy")
    check_exceeds(t, "{tag}: layer {ln}'s rows against its FiLM's dump - the FiLM moves them", copy_span(st.zap.stream, 0l, n),
        copy_span(want.data, 0l, min(n, long_length(want.data))), stage_bar(ZAP_STAGE_BAR))
    zap_film(z, st.zap, s, gl, ts)
    zap_stage_ok(t, "{tag} film_{ln}", st.zap.stream, dir, "film_{ln}", ts, z.stacks[s].dim, dump_rows, ZAP_STAGE_BAR)
}

//! The language rows the session's slot fills against the dumps: the slot the one-hot `lang_vector`'s, the embedding
//! `lang_embedding`'s; the next slot's row outside the bar the control.
def private zap_lang_stages(t : T?; m : GigaamModel; var st : GigaamState; dir, tag : string) {
    let lg = m.zap.lang
    zap_lang_ready(m.zap, gigaam_zap_mm(m), st.zap)
    let slot = st.zap.lang_at
    let vec <- read_npy("{dir}/lang_vector.npy")
    let hot <- [for (v, i in vec.data, count()); i; where v != 0.0]
    t |> success(length(hot) == 1 && int64(hot[0]) == slot && vec.data[slot] == 1.0, "{tag}: the language vector is one-hot at the session's slot {slot}")
    let emb <- read_npy("{dir}/lang_embedding.npy")
    check_rows(t, "test_gigaam: {tag} lang_embedding", copy_span(st.zap.lang_emb, 0l, lg.dim), emb.data, stage_bar(ZAP_STAGE_BAR), int(lg.dim))
    let other = (slot + 1l) % lg.n_slot
    let next <- [for (i in range64(lg.dim)); m.blob[lg.emb + other * lg.dim + i]]
    check_exceeds(t, "test_gigaam: {tag} the control - slot {other}'s embedding off the dump", next, emb.data, stage_bar(ZAP_STAGE_BAR))
}

//! The late fusion over the output norm's `tt` rows in ``st.x`` against `fusion_in`, `fusion_hidden` and `fusion_delta`; the
//! output norm's rows outside the encoded dump's bar the control.
def private zap_fusion_stages(t : T?; m : GigaamModel; var st : GigaamState; dir, tag : string; tt : int64) {
    let z = m.zap
    let d = z.d_model
    let enc <- read_npy("{dir}/encoded.npy")
    check_exceeds(t, "test_gigaam: {tag} the output norm's rows against the encoded dump - the late fusion moves them", copy_span(st.x, 0l, tt * d),
        copy_span(enc.data, 0l, min(tt * d, long_length(enc.data))), stage_bar(ZAP_STAGE_BAR))
    g_zap_taps |> clear()
    st.zap.scan_on = true
    zap_lang_fuse(z, gigaam_zap_mm(m), st.zap, st.x, tt)
    st.zap.scan_on = false
    zap_stage_ok(t, "{tag} fusion_in", zap_tapped("fusion_in"), dir, "fusion_in", tt, d + z.lang.dim, tt, ZAP_STAGE_BAR)
    zap_stage_ok(t, "{tag} fusion_hidden", zap_tapped("fusion_hidden"), dir, "fusion_hidden", tt, z.lang.hidden, tt, ZAP_STAGE_BAR)
    zap_stage_ok(t, "{tag} fusion_delta", zap_tapped("fusion_delta"), dir, "fusion_delta", tt, d, tt, ZAP_STAGE_BAR)
}

//! The Zapformer encode of ``st.mel`` stage by stage against the dumps in `dir`, answering the frames; an odd frame count reads one dump row fewer on the unfolded stacks (`#gigaam-zap-fold`).
def private zap_encode_stages(t : T?; m : GigaamModel; var st : GigaamState; dir, tag : string) : int64 {
    let z = m.zap
    let mm = gigaam_zap_mm(m)
    g_zap_taps |> clear()
    st.zap.scan = @@zap_tap
    st.zap.scan_on = true
    let tt = zap_front(z, mm, st.zap, st.mel, st.n_len, st.x)
    st.zap.scan_on = false
    zap_front_stages(t, z, dir, tag, st.n_len)
    zap_stage_ok(t, "{tag} front", st.x, dir, "front", tt, z.d_model, tt, ZAP_STAGE_BAR)
    if (gigaam_is_multilingual(m)) {
        zap_lang_stages(t, m, st, dir, tag)
    }
    var maxds = 1l
    for (s in range64(z.n_stack)) {
        maxds = max(maxds, z.stacks[s].ds)
    }
    let padded = (tt + maxds - 1l) / maxds * maxds
    var gl = 0
    for (s in range64(z.n_stack)) {
        zap_stack_stages(t, m, st, dir, tag, s, tt, padded, gl)
    }
    zap_out_norm(z, mm, st.x, tt)
    zap_stage_ok(t, "{tag} out_norm", st.x, dir, "out_norm", tt, z.d_model, tt, ZAP_STAGE_BAR)
    if (gigaam_is_multilingual(m)) {
        zap_fusion_stages(t, m, st, dir, tag, tt)
    }
    zap_stage_ok(t, "{tag} encoded", st.x, dir, "encoded", tt, z.d_model, tt, ZAP_STAGE_BAR)
    return tt
}

//! The exact lane of a Zapformer carrier on one clip against the external reference, under the dump's language: the mel,
//! every encoder stage, the decode's ids, frames, text and probabilities; the controls the clip at 1.1x off the mel, front
//! and encoded dumps, and on a Multilingual model the clip under another language off the encoded dump.
def private zap_reference_clip(t : T?; m : GigaamModel; clip, kind : string) {
    let dir = dump_dir(clip, kind)
    let tag = "{clip}_{kind}"
    let samples <- load_audio_16k_mono(asr_clip("{clip}.wav"))
    var tk = OracleTokens()
    t |> success(load_json_file("{dir}/tokens.json", tk), "{tag}: tokens.json read")
    var st = GigaamState()
    gigaam_session_lang(m, st, tk.language)
    gigaam_log_mel(samples, m, st)
    let mel <- read_npy("{dir}/mel.npy")
    stage_ok(t, "{tag} mel", st.mel, mel, st.n_len, m.n_mel, ZAP_MEL_BAR)
    if (mel.rows == st.n_len) {
        unsafe {
            memcpy(addr(st.mel[0]), addr(mel.data[0]), mel.rows * m.n_mel * 4l)
        }
    }
    let tt = zap_encode_stages(t, m, st, dir, tag)
    let lp <- oracle_decode_ctc_dump(t, m, st, dir, tag, tt)
    zap_stage_controls(t, m, samples, dir, tag, tk.language, lp)
    delete st
}

//! The stage bars' input-side controls on a Zapformer: the clip at 1.1x through the served encode under the dump's language -
//! its mel, front rows and encoded rows each outside the stage's bar of the dump, a CTC head's token probabilities past
//! `PLOG_BAR` of the oracle's; on a Multilingual model the clip itself under another language, its encoded rows outside.
def private zap_stage_controls(t : T?; m : GigaamModel; samples : array<float>; dir, tag, lang : string; lp : Npy) {
    if (gigaam_is_multilingual(m)) {
        let other = lang == "en" ? "ru" : "en"
        var os = GigaamState()
        gigaam_session_lang(m, os, other)
        let n = gigaam_encode_span(samples, 0l, long_length(samples), m, os)
        let enc <- read_npy("{dir}/encoded.npy")
        check_exceeds(t, "test_gigaam: {tag} the control - the clip under {other} off the encoded dump", copy_span(os.x, 0l, min(n, enc.rows) * m.d_model),
            copy_span(enc.data, 0l, min(n, enc.rows) * m.d_model), stage_bar(ZAP_STAGE_BAR))
        delete os
    }
    var inscope loud <- [for (v in samples); v * 1.1]
    var cs = GigaamState()
    gigaam_session_lang(m, cs, lang)
    gigaam_log_mel(loud, m, cs)
    let mel <- read_npy("{dir}/mel.npy")
    check_exceeds(t, "test_gigaam: {tag} the control - the clip at 1.1x off the mel dump", copy_span(cs.mel, 0l, mel.rows * mel.cols), mel.data,
        stage_bar(ZAP_MEL_BAR))
    let tt = zap_front(m.zap, gigaam_zap_mm(m), cs.zap, cs.mel, cs.n_len, cs.x)
    let front <- read_npy("{dir}/front.npy")
    check_exceeds(t, "test_gigaam: {tag} the control - the clip at 1.1x off the front dump", copy_span(cs.x, 0l, min(tt, front.rows) * m.d_model),
        copy_span(front.data, 0l, min(tt, front.rows) * m.d_model), stage_bar(ZAP_STAGE_BAR))
    let n = gigaam_encode(m, cs)
    let enc <- read_npy("{dir}/encoded.npy")
    check_exceeds(t, "test_gigaam: {tag} the control - the clip at 1.1x off the encoded dump", copy_span(cs.x, 0l, min(n, enc.rows) * m.d_model),
        copy_span(enc.data, 0l, min(n, enc.rows) * m.d_model), stage_bar(ZAP_STAGE_BAR))
    if (m.head == GigaamHead.ctc) {
        gigaam_decode(m, cs, n)
        let worst = ctc_plog_worst(cs.toks, lp)
        t |> success(!empty(cs.toks) && is_finite(worst) && worst > PLOG_BAR, "{tag}: the control - the clip at 1.1x lands its token probabilities {worst} off the oracle's softmax, past {PLOG_BAR}")
    }
    delete cs
}

//! how a Zapformer transcript is held against the oracle's: letter for letter (the exact lane), word for word (the q8 lane),
//! or at the word bar `Q8_WORD_AGREE` (every lane of a K-quant carrier, whose Q4_K weights flip a word the f16 weights do not)
enum private ZapTextHold {
    letters
    words
    agreement
}

//! the hold of a Zapformer lane's transcripts: `kquant` for a lane of a K-quant carrier
def private zap_text_hold(m : GigaamModel; kquant : bool) : ZapTextHold
    => m.gemm_f16 ? ZapTextHold.letters : (kquant ? ZapTextHold.agreement : ZapTextHold.words)

//! a kq lane's model whose seats hold a K-quant member - a K-quant carrier's own planes
def private zap_kquant_lane(m : GigaamModel) : bool => m.kq_lane && gigaam_exec_fmt(m) != "q8"

//! one Zapformer transcript `text` of `what` against the oracle's `want` as `hold` says, the letter yo read as ye in the words
def private zap_transcript_is(t : T?; hold : ZapTextHold; what, text, want : string) {
    to_log(LOG_INFO, "test_gigaam: {what}: {text}\n")
    if (hold == ZapTextHold.letters) {
        t |> equal(text, want, "{what}: the transcript is the oracle's")
    } elif (hold == ZapTextHold.words) {
        t |> success(sequence_equal(ru_words(text), ru_words(want)), "{what}: the transcript's words are the oracle's: '{text}' against '{want}'")
    } else {
        let agree = word_agreement(text, want)
        t |> success(agree >= Q8_WORD_AGREE, "{what}: {agree} of the oracle's words: '{text}' against '{want}'")
    }
}

//! A Zapformer lane's transcript of each clip through the served path, under the dump's language, against the oracle's text as
//! `hold` says; a Multilingual model's under `auto` too, whose text upstream's is on every clip. The control: the clip with its
//! second half silenced reads other words (under the word bar on a K-quant carrier).
def private zap_transcripts(t : T?; m : GigaamModel; kind : string; hold : ZapTextHold) {
    let lane = gigaam_exec_fmt(m)
    for (clip in split(ZAP_CLIPS, ",")) {
        continue if (!dumps_present(t, clip, kind))
        var tk = OracleTokens()
        t |> success(load_json_file("{dump_dir(clip, kind)}/tokens.json", tk), "{clip}_{kind}: tokens.json read")
        var inscope samples <- load_audio_16k_mono(asr_clip("{clip}.wav"))
        zap_transcript_is(t, hold, "{clip}_{kind} {lane} {tk.language}", transcript_in(m, samples, tk.language), tk.text)
        if (gigaam_is_multilingual(m)) {
            zap_transcript_is(t, hold, "{clip}_{kind} {lane} auto", transcript_in(m, samples, "auto"), tk.text)
        }
        var inscope half <- [for (v, i in samples, count()); i < length(samples) / 2 ? v : 0.0]
        let half_text = transcript_in(m, half, tk.language)
        if (hold == ZapTextHold.agreement) {
            let half_agree = word_agreement(half_text, tk.text)
            t |> success(half_agree < Q8_WORD_AGREE, "{clip}_{kind} {lane}: the control - the clip with its second half silenced reads {half_agree} of the oracle's words, under the bar: '{half_text}'")
        } else {
            t |> success(!sequence_equal(ru_words(half_text), ru_words(tk.text)), "{clip}_{kind} {lane}: the control - the clip with its second half silenced reads other words: '{half_text}'")
        }
    }
}

//! The exact lane of a Zapformer carrier against the external reference on every clip, stage by stage; a Multilingual
//! carrier's also on its `auto` dumps (`<kind>_auto`, the clips its kept `auto` names).
[cold_path]
def private zap_reference_cell(t : T?; m : GigaamModel; k : GaKept) {
    let kind = k.strs?["kind"] ?? ""
    let layers = k.nums?["layers"] ?? 0l
    t |> equal(gigaam_exec_fmt(m), "f16", "{kind}: the exact lane serves the carrier's halfwords")
    t |> success(gigaam_is_zap(m) && m.zap.n_stack == 3l && m.n_layer == layers, "{kind}: the Zapformer's three stacks of {layers} layers")
    for (clip in split(ZAP_CLIPS, ",")) {
        continue if (!dumps_present(t, clip, kind))
        zap_reference_clip(t, m, clip, kind)
    }
    let auto_clips = k.strs?["auto"] ?? ""
    for (clip in split(auto_clips, ",")) {
        continue if (empty(clip) || !dumps_present(t, clip, "{kind}_auto"))
        zap_reference_clip(t, m, clip, "{kind}_auto")
    }
}

[cold_path]
def private zap_transcripts_cell(t : T?; m : GigaamModel; k : GaKept) {
    zap_transcripts(t, m, k.strs?["kind"] ?? "", zap_text_hold(m, (k.nums?["kquant"] ?? 0l) != 0l))
}

//! a lane's meta carrying the Zapformer record `z`: the meta a source load's flavor pick reads
def private zap_lane_meta(m : GigaamModel; z : GigaamZap) : GigaamModel
    => GigaamModel(q8 = m.q8, kq_lane = m.kq_lane, gemm_f16 = m.gemm_f16, ctc_f16 = m.ctc_f16, head = m.head, zap = z)

//! The Zapformer's flavor pick and the CPU image's serve: under the CPU home's ask the pick is the CPU image, which encodes and
//! decodes on the CPU; under a GPU home's ask the pick is that home's image, a shape the chain does not serve fails the load
//! by name, a discrete home that is on refuses the CPU image's encode naming both homes, and the Metal home, whose seat declines it, leaves its encode and its decode to the CPU.
[cold_path]
def private zap_cpu_home_cell(t : T?; m : GigaamModel; k : GaKept) {
    let kind = k.strs?["kind"] ?? ""
    with_cpu_home_() {
        t |> equal(gigaam_dev_flavor(m), TowerDev.none, "{kind}: under the CPU home's ask the Zapformer's flavor pick is the CPU image")
    }
    t |> success(!gigaam_device_gpu(m), "{kind}: no GPU tower serves the CPU image's encode")
    let clip = asr_clip("ru_short.wav")
    if (!stat(clip).is_valid) {
        t |> skip("{kind}: ru_short.wav not present - the CPU image's serve")
        return
    }
    let samples <- load_audio_16k_mono(clip)
    with_cpu_home_() {
        let before = rnnt_seat_stats().decodes
        let text = transcript_of(m, samples)
        t |> success(!empty(text), "{kind}: under the CPU home's ask the CPU image transcribes: '{text}'")
        t |> equal(rnnt_seat_stats().decodes, before, "{kind}: the device transducer seat decoded none of the CPU image's transcript")
    }
    if (!gigaam_gpu_serves()) {
        t |> skip("{kind}: no GPU tower serves gigaam on this box - the GPU home's picks and refusals")
        return
    }
    let served = zap_image_home()
    t |> equal(gigaam_dev_flavor(zap_lane_meta(m, m.zap)), served, "{kind}: the model's flavor pick is the box's {served} home's image")
    t |> equal(gigaam_dev_flavor(GigaamModel(q8 = true, zap = m.zap)), served, "{kind}: the q8 lane's Zapformer meta picks the same")
    t |> equal(gigaam_dev_flavor(GigaamModel(q8 = true)), served, "{kind}: the q8 lane's v3 meta picks the {served} home too")
    var even = m.zap
    even.stacks[0].conv_k = 4l
    var picked = served
    let unserved = panic_text() ${
        picked = gigaam_dev_flavor(zap_lane_meta(m, even))
    }
    t |> success(find(unserved, "does not serve the carrier's shape") >= 0 && find(unserved, "takes 4 taps") >= 0,
        "{kind}: a meta whose first stack's depthwise conv takes 4 taps - no centered conv - fails the {served} home's load by name, no {picked} image in its place: {unserved}")
    if (!serving_tower_device_up(TowerFamily.gigaam)) {
        t |> skip("{kind}: no GPU device stands up for the gigaam tower - the CPU image's serve under its home's ask")
        return
    }
    if (served == TowerDev.metal) {
        let encodes = gpu_tower_counters(TowerFamily.gigaam).encodes
        let decodes = rnnt_seat_stats().decodes
        let heads = gpu_ctc_stats().heads
        let on_cpu = transcript_of(m, samples)
        t |> success(!empty(on_cpu), "{kind}: under the Metal home's ask the CPU image transcribes on the CPU: '{on_cpu}'")
        t |> equal(gpu_tower_counters(TowerFamily.gigaam).encodes, encodes, "{kind}: the Metal tower encoded none of the CPU image")
        t |> equal(rnnt_seat_stats().decodes, decodes, "{kind}: the device transducer seat decoded none of the CPU image")
        t |> equal(gpu_ctc_stats().heads, heads, "{kind}: the device CTC head served none of the CPU image")
        return
    }
    var text = ""
    let crossed = panic_text() ${
        text = transcript_of(m, samples)
    }
    t |> success(find(crossed, "an image is served by its own home alone") >= 0,
        "{kind}: the {served} home, asked, refuses the CPU image's encode naming both homes, transcribing nothing ('{text}'): {crossed}")
}

[cold_path]
def private zap_facade_arms(t : T?; m : AsrModel) {
    gigaam_facade_arms_of(t, m, V4_E2E_RNNT, "f16", true)
}

//! The facade over a Multilingual model: its caps' codes and default, an unknown code refused, a session's slot and report, and a language change encoding as a fresh state.
[cold_path]
def private ml_facade_arms(t : T?; m : AsrModel) {
    return if (!jit_only(t))
    let wav = asr_clip("jfk.wav")
    if (!stat(wav).is_valid) {
        t |> skip("jfk.wav not present")
        return
    }
    var inscope c <- caps(m)
    t |> equal(join(c.languages, ","), join(m.ga.lang_codes, ","), "the caps' languages are the carrier's codes in its order")
    t |> success(length(c.languages) == 21 && has_value(c.languages, "en") && has_value(c.languages, "ru"), "21 languages, English and Russian among them")
    t |> equal(c.default_lang, "auto", "the carrier's default language")
    let refused = panic_text() ${
        var inscope xx <- create_session(m, "xx")
    }
    t |> success(find(refused, "'xx' is not one of") >= 0 && find(refused, join(m.ga.lang_codes, ", ")) >= 0, "an unknown code is refused naming the carrier's codes: {refused}")
    var inscope en <- create_session(m, "en")
    var inscope dflt <- create_session(m, "")
    t |> equal(en.gast.zap.lang_ask, zap_lang_slot(m.ga.lang_codes, "en"), "an English session asks English's slot")
    t |> equal(dflt.gast.zap.lang_ask, 0l, "a session asking no language takes the default, auto's slot 0")
    let samples <- load_audio_16k_mono(wav)
    let text = transcribe(m, en, samples)
    let auto_text = transcribe(m, dflt, samples)
    t |> equal(en.detected_lang, "en", "an English session reports English")
    t |> equal(dflt.detected_lang, "", "an auto session reports no language - none is detected")
    t |> success(!empty(text) && text == transcript_in(m.ga, samples, "en"), "the facade's English transcript is the family's: '{text}'")
    to_log(LOG_INFO, "test_gigaam: the facade's auto transcript: {auto_text}\n")
    var st = GigaamState()
    var inscope en_rows <- lang_rows(m.ga, st, samples, "en")
    var inscope ru_rows <- lang_rows(m.ga, st, samples, "ru")
    var fresh = GigaamState()
    var inscope ru_fresh <- lang_rows(m.ga, fresh, samples, "ru")
    let turned = logits_maxdiff(ru_rows, ru_fresh)
    let other = logits_maxdiff(ru_rows, en_rows)
    to_log(LOG_INFO, "test_gigaam: jfk rows of a state turned from en to ru off a fresh ru state's by {turned}, off its en rows by {other}\n")
    t |> success(turned == 0.0, "a state whose session turns from English to Russian encodes as a fresh Russian one ({turned})")
    t |> success(other > 0.0, "the control - the English rows are others ({other})")
    delete st
    delete fresh
}

//! the encoder rows of the whole clip through `st` under the session language `lang`
def private lang_rows(m : GigaamModel; var st : GigaamState; samples : array<float>; lang : string) : array<float> {
    gigaam_session_lang(m, st, lang)
    let n = gigaam_encode_span(samples, 0l, long_length(samples), m, st)
    return <- copy_span(st.x, 0l, n * m.d_model)
}

//! a Zapformer carrier's block: the `f16` form's stage cells, every form's transcripts; on an e2e transducer's f16 carrier the
//! long clip and the facade's arms
[cold_path]
def private zap_form_cells(t : T?; var am : AsrModel; form : string; var kept : GaKept) {
    let kind = kept.strs?["kind"] ?? ""
    let file = kept.strs?["file"] ?? ""
    kept.form = form
    if (form == "f16") {
        tower_cell(t, "{kind}: the Zapformer exact lane matches the external reference stage by stage", am.ga, kept, @@zap_reference_cell)
    }
    tower_cell(t, "{kind} {form}: the transcripts are the oracle's", am.ga, kept, @@zap_transcripts_cell)
    return if (form != "f16" || (file != V4_E2E_RNNT && file != ML_E2E))
    tower_cell(t, "{kind} ru_long: past the cap the clip splits at silences, the words the references'", am.ga, @@test_gigaam_long_form)
    if (file == ML_E2E) {
        tower_cell(t, "{kind}: the facade's gigaam arms over the Multilingual model", am, @@ml_facade_arms)
    } else {
        tower_cell(t, "{kind}: the facade's gigaam arms over the Zapformer", am, @@zap_facade_arms)
    }
}

//! the gigaam tower's GPU home on this build - Vulkan, CUDA or Metal, each minting a Zapformer image of its own - else `none`
def private zap_image_home() : TowerDev => serving_tower_dev(TowerFamily.gigaam)

//! the GPU home's mint of a Zapformer carrier at `path`: it refuses a CPU staging and a held staging of its own whose front conv
//! holds a value no f16 holds, each by name; the clean held staging mints, and the CPU refuses that image's encode; the CPU mint
//! refuses the GPU staging
def private zap_device_mint_refusals(t : T?; path : string) {
    let home = zap_image_home()
    if (home == TowerDev.none) {
        t |> skip("the GPU mint's refusals: the gigaam tower has no GPU home on this build")
        return
    }
    var inscope cpu_st <- stage_gigaam_zap_model(path)
    var inscope m = GigaamModel()
    let cpu_staged = panic_text() ${
        mint_gigaam_model(cpu_st, m, false, home)
    }
    t |> success(find(cpu_staged, "staging was read for the CPU image") >= 0, "the {home} mint refuses a CPU staging by name: {cpu_staged}")
    var inscope st <- tower_dev_staged(home) $ { return <- stage_gigaam_zap_model(path, false, true) }
    let on_cpu = panic_text() ${
        var inscope c = GigaamModel()
        mint_gigaam_model(st, c, false)
    }
    t |> success(find(on_cpu, "the staging was read for a GPU home") >= 0, "the CPU mint refuses the {home} staging by name: {on_cpu}")
    st.devrows[zap_front_rows(st.e.zap).c2_w + 5l] = 1.0 + 1.0 / 4096.0
    let lossy = panic_text() ${
        var inscope c = GigaamModel()
        mint_gigaam_model(st, c, false, home)
    }
    t |> success(find(lossy, "'encoder.pre.conv2.weight' holds") >= 0 && find(lossy, "element 5") >= 0, "the {home} mint refuses a conv2 weight no f16 holds, naming it: {lossy}")
    var inscope held <- tower_dev_staged(home) $ { return <- stage_gigaam_zap_model(path, false, true) }   // a GPU mint takes its held staging's rows
    var inscope g = GigaamModel()
    let clean = panic_text() ${
        mint_gigaam_model(held, g, false, home)
    }
    t |> equal(clean, "", "the control - the same staging with the carrier's own value mints the {home} image")
    t |> equal(g.dev_backend, home, "the mint is the {home}-flavored model")
    var enc = GigaamState()
    enc.n_len = 1l
    let encode = panic_text() ${
        gigaam_encode(g, enc)
    }
    t |> success(find(encode, "never runs on the CPU") >= 0, "the CPU refuses the {home} image's encode by name: {encode}")
    delete enc
}

//! the halfword at element `i` of the device-block piece at byte `off` of `m`
def private dev_half(m : GigaamModel; off, i : int64) : uint {
    unsafe {
        return uint(reinterpret<uint16 const?>(plane_at(m.dev, off))[i])
    }
}

//! the float at element `i` of the device-block piece at byte `off` of `m`
def private dev_float(m : GigaamModel; off, i : int64) : float {
    unsafe {
        return reinterpret<float const?>(plane_at(m.dev, off))[i]
    }
}

//! the elements of the GPU image `gpu`'s front slabs that are not the CPU image `cpu`'s front convs - each weight as its half
//! on the slab's lattices, each bias as stored, every pad zero (`tower_zap_convs`) - and the output norm's ones row behind the
//! biases; -1 where a slab is missing or the fnorm slab is shorter than the biases and the ones row
def private zap_slab_mismatch(gpu, cpu : GigaamModel) : int64 {
    let home = tower_zap_home(gpu.dev_backend)
    let f16 = tower_dev_find(gpu.devplan, tower_front16_piece(home, "zap"))
    let fb = tower_dev_find(gpu.devplan, tower_zap_fnorm_piece(home))
    let ones = tower_zap_ones_off(cpu.zap)
    return -1l if (f16.off < 0l || fb.off < 0l || fb.bytes < (ones + cpu.zap.d_model) * 4l)
    let co = zap_front_offs(cpu.zap).conv
    var bad = 0l
    for (c, w, b in tower_zap_convs(cpu.zap), fixed_array(co.c1_w, co.c2_w, co.c3_w), fixed_array(co.c1_b, co.c2_b, co.c3_b)) {
        let kd = c.cin * 9l
        for (r in range64(c.rowsp)) {
            for (k in range64(c.kdp)) {
                let want = r < c.cout && k < kd ? f32_to_f16(cpu.blob[w + r * kd + k]) : 0u
                bad += dev_half(gpu, f16.off, c.woff + r * c.kdp + k) != want ? 1l : 0l
            }
        }
        for (r in range64(c.cout)) {
            bad += dev_float(gpu, fb.off, c.boff + r) != cpu.blob[b + r] ? 1l : 0l
        }
    }
    for (j in range64(cpu.zap.d_model)) {
        bad += dev_float(gpu, fb.off, ones + j) != 1.0 ? 1l : 0l
    }
    return bad
}

//! the f32 CTC head's floats a Metal image `gpu` carries in its piece in place of its f32 plane's tail (`ga.ctc`), 0 elsewhere
def private zap_head_cut(gpu, cpu : GigaamModel) : int64
    => gpu.dev_backend == TowerDev.metal && cpu.head == GigaamHead.ctc && !cpu.ctc_f16 ? cpu.n_classes * cpu.d_model + cpu.n_classes : 0l

//! the elements of the GPU image `gpu`'s f32 plane that are not the CPU image `cpu`'s with its front convs cut out (and a Metal
//! image's f32 CTC head off its tail, `zap_head_cut`)
def private zap_blob_cut_mismatch(gpu, cpu : GigaamModel) : int64 {
    let cut = zap_front_rows_n(cpu.zap)
    let at = cpu.zap.front
    return -1l if (gpu.blob.n != cpu.blob.n - cut - zap_head_cut(gpu, cpu))
    var bad = 0l
    for (i in range64(gpu.blob.n)) {
        bad += gpu.blob[i] != cpu.blob[i < at ? i : i + cut] ? 1l : 0l
    }
    return bad
}

//! a discrete home's (Vulkan or CUDA) image `fresh`'s own pieces against the CPU image `cpu`: the lane's GEMM pieces (the q8 pieces'
//! bytes, the kq lane's seat a record; the f16 lane's halfwords the CPU image's and no GEMM piece) and the device mel's twin piece
def private zap_discrete_image_pieces(t : T?; fresh, cpu : GigaamModel; tag : string) {
    let home = tower_dev_piece_prefix(fresh.dev_backend)
    let wq = tower_dev_find(fresh.devplan, tower_fc_wq_piece(home))
    let ws = tower_dev_find(fresh.devplan, tower_fc_ws_piece(home))
    let seats = tower_dev_find(fresh.devplan, tower_fc_piece(home, "kq.seats"))
    let nrec = long_length(tower_zap_recs(cpu.zap))
    let f16 = tower_dev_find(fresh.devplan, tower_front16_piece(home, "zap"))
    let fnorm = tower_dev_find(fresh.devplan, tower_zap_fnorm_piece(home))
    let twin = tower_dev_find(fresh.devplan, tower_ga_twin_piece(home))
    to_log(LOG_INFO, "test_gigaam: {tag}-{fresh.dev_backend}: device block {fresh.dev.n} bytes - wq {wq.bytes}, ws {ws.bytes}, kq.seats {seats.bytes}, front16 {f16.bytes}, fnorm {fnorm.bytes}, ga.twin {twin.bytes}; f32 plane {fresh.blob.n * 4l} bytes (the CPU image's {cpu.blob.n * 4l}), halfword plane {fresh.wblob.n * 2l} bytes\n")
    t |> success(twin.off >= 0l, "the block carries the device mel's twin piece")
    if (cpu.gemm_f16) {
        t |> success(wq.off < 0l && seats.off < 0l, "the f16 lane's block carries no GEMM piece")
        t |> success(planes_equal(fresh.wblob, cpu.wblob), "the f16 lane's GEMMs are the carrier's halfwords as the CPU image holds them")
    } else {
        t |> success(wq.bytes == cpu.qblob.n && ws.bytes == cpu.qscales.n * 2l, "the {tag} lane's q8 pieces hold every Q8_0 GEMM: {wq.bytes} quant bytes, {ws.bytes} scale bytes")
        t |> equal(seats.off >= 0l ? seats.bytes : 0l, cpu.kq_lane ? nrec * 16l : 0l, "the kq lane alone carries a seat a record, every record of the {nrec}")
        if (zap_kquant_lane(cpu)) {
            zap_kq_member_pieces(t, fresh, cpu, tag)
        }
    }
}

//! the Q8_0 records' blocks in the Metal image `gpu`'s q8 slab that differ from the staging's rows `q` / `s`; -1 where a record names no slab byte or no q8 slab holds it
def private zap_mt_q8_mismatch(gpu, cpu : GigaamModel; q : array<int8>; s : array<float>) : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let slab = tower_dev_find(gpu.devplan, TW_FC_Q8_PIECE)
        var inscope boffs : table<int64; int64>
        let kq = cpu.kq_lane
        var inscope w <- tw_dev_words(gpu.dev, gpu.devplan, kq ? TW_FC_KQ_BINDS_PIECE : TW_FC_Q8_OFFS_PIECE)
        let stride = kq ? TW_KQ_BIND_WORDS : 2l
        for (i in range64(long_length(w) / stride)) {
            boffs[w[i * stride]] = w[i * stride + (kq ? 2l : 1l)]
        }
        var inscope recs <- tower_zap_recs(cpu.zap)
        let mm = gigaam_zap_mm(cpu)
        var bad = 0l
        for (r, rid in recs, range64(long_length(recs))) {
            continue if (kq && tower_gemm_seat(mm, rid).fmt != KqFmt.q8)
            let bo = boffs?[r.woff] ?? -1l
            return -1l if (bo < 0l || slab.off < 0l)
            let src = kq ? tower_gemm_seat(mm, rid).qoff : r.woff
            unsafe {
                let sp = plane_at(gpu.dev, slab.off + bo)
                for (b in range64(r.rows * r.n / Q8_BLOCK_ELEMS)) {
                    let blk = sp + b * Q8_BLOCK_BYTES
                    let quants = reinterpret<int8 const?>(blk + Q8_SPB)
                    var same = uint(*reinterpret<uint16 const?>(blk)) == f32_to_f16(s[src / Q8_BLOCK_ELEMS + b])
                    for (k in range64(Q8_BLOCK_ELEMS)) {
                        same = same && quants[k] == q[src + b * Q8_BLOCK_ELEMS + k]
                    }
                    bad += same ? 0l : 1l
                }
            }
        }
        return bad
    } else {
        return -1l
    }
}

//! the Metal kq lane's binds (`fc.kq.binds`) against the CPU image `cpu`'s seats: a bind a GEMM record, each naming its record's
//! seat format, a K-quant bind's quant, scale and d offsets inside the kq slab (`fc.kq`); the records whose bind is off, -1 where
//! the slab is missing or the binds are not one a record
def private zap_mt_kq_bind_mismatch(gpu, cpu : GigaamModel) : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let slab = tower_dev_find(gpu.devplan, TW_FC_KQ_PIECE)
        var inscope w <- tw_dev_words(gpu.dev, gpu.devplan, TW_FC_KQ_BINDS_PIECE)
        var inscope recs <- tower_zap_recs(cpu.zap)
        return -1l if (slab.off < 0l || long_length(w) != long_length(recs) * TW_KQ_BIND_WORDS)
        var inscope at : table<int64; int64>
        for (i in range64(long_length(recs))) {
            at[w[i * TW_KQ_BIND_WORDS]] = i * TW_KQ_BIND_WORDS
        }
        let mm = gigaam_zap_mm(cpu)
        var bad = 0l
        for (r, rid in recs, range64(long_length(recs))) {
            let b = at?[r.woff] ?? -1l
            let fmt = tower_gemm_seat(mm, rid).fmt
            if (b < 0l || kq_fmt_of_slot(int(w[b + 1l])) != fmt) {
                bad++
                continue
            }
            continue if (fmt == KqFmt.q8)
            for (j in range64(2l, TW_KQ_BIND_WORDS)) {
                bad += w[b + j] >= 0l && w[b + j] < slab.bytes ? 0l : 1l
            }
        }
        return bad
    } else {
        return -1l
    }
}

//! the Metal image `fresh`'s own pieces against the CPU image `cpu` and the staging's Q8_0 rows `q` / `s`: the lane's GEMM pieces, the mel panel, an f32 CTC head's padded piece, and no device mel twin
def private zap_metal_image_pieces(t : T?; fresh, cpu : GigaamModel; q : array<int8>; s : array<float>; tag : string) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let q8 = tower_dev_find(fresh.devplan, TW_FC_Q8_PIECE)
        let offs = tower_dev_find(fresh.devplan, TW_FC_Q8_OFFS_PIECE)
        let kqs = tower_dev_find(fresh.devplan, TW_FC_KQ_PIECE)
        let binds = tower_dev_find(fresh.devplan, TW_FC_KQ_BINDS_PIECE)
        let mel = tower_dev_find(fresh.devplan, TW_GA_MEL_PIECE)
        let ctc = tower_dev_find(fresh.devplan, TW_GA_CTC_PIECE)
        let home = tower_zap_home(TowerDev.metal)
        let f16 = tower_dev_find(fresh.devplan, tower_front16_piece(home, "zap"))
        let fnorm = tower_dev_find(fresh.devplan, tower_zap_fnorm_piece(home))
        let nrec = long_length(tower_zap_recs(cpu.zap))
        to_log(LOG_INFO, "test_gigaam: {tag}-metal: device block {fresh.dev.n} bytes - fc.q8 {q8.bytes}, fc.q8.offs {offs.bytes}, fc.kq {kqs.bytes}, fc.kq.binds {binds.bytes}, mt.zap.front16 {f16.bytes}, mt.zap.fnorm {fnorm.bytes}, ga.mel {mel.bytes}, ga.ctc {ctc.bytes}; f32 plane {fresh.blob.n * 4l} bytes (the CPU image's {cpu.blob.n * 4l}), halfword plane {fresh.wblob.n * 2l} bytes\n")
        t |> success(tower_dev_find(fresh.devplan, tower_ga_twin_piece(home)).off < 0l, "the block carries no device mel twin: the Metal mel reads its own panel")
        if (cpu.gemm_f16) {
            t |> success(q8.off < 0l && kqs.off < 0l && binds.off < 0l, "the f16 lane's block carries no GEMM piece")
            t |> success(planes_equal(fresh.wblob, cpu.wblob), "the f16 lane's GEMMs are the carrier's halfwords as the CPU image holds them")
        } else {
            t |> equal(zap_mt_q8_mismatch(fresh, cpu, q, s), 0l, "the {tag} lane's q8 slab holds every Q8_0 record's rows as 34-byte blocks, its half scale then its quants")
            if (cpu.kq_lane) {
                t |> success(kqs.off >= 0l && binds.bytes == nrec * TW_KQ_BIND_WORDS * 8l && offs.off < 0l, "the kq lane carries its kq slab and a bind a record, every record of the {nrec}")
                t |> equal(zap_mt_kq_bind_mismatch(fresh, cpu), 0l, "each bind names its record's seat format ({gigaam_kq_members(cpu)}), a K-quant bind's planes inside the kq slab")
            } else {
                t |> success(offs.bytes == nrec * 16l && kqs.off < 0l && binds.off < 0l, "the q8 lane carries a region a record, every record of the {nrec}, and no kq piece")
            }
        }
        let n_bins = cpu.n_fft / 2l + 1l
        let woff = round_up(2l * n_bins, 64l) * cpu.n_fft
        let foff = woff + cpu.n_fft
        var mel_bad = mel.bytes == (foff + cpu.n_mel * n_bins) * 4l ? 0l : -1l
        if (mel_bad == 0l) {
            for (i in range64(cpu.n_fft)) {
                mel_bad += dev_float(fresh, mel.off, woff + i) != cpu.window[i] ? 1l : 0l
            }
            for (i in range64(cpu.n_mel * n_bins)) {
                mel_bad += dev_float(fresh, mel.off, foff + i) != cpu.filters[i] ? 1l : 0l
            }
        }
        t |> equal(mel_bad, 0l, "the mel panel holds the twiddles' panel, the window and the filterbank at their offsets")
        let head = zap_head_cut(fresh, cpu)
        if (head == 0l) {
            t |> success(ctc.off < 0l, "the block carries no CTC head piece: the head serves off the planes")
        } else {
            let d = cpu.d_model
            let nc = cpu.n_classes
            let ncp = round_up(nc, 64l)
            var ctc_bad = ctc.bytes == (ncp * d + nc) * 4l ? 0l : -1l
            if (ctc_bad == 0l) {
                for (i in range64(ncp * d)) {
                    let want = i < nc * d ? cpu.blob[cpu.ctc_w + i] : 0.0
                    ctc_bad += dev_float(fresh, ctc.off, i) != want ? 1l : 0l
                }
                for (j in range64(nc)) {
                    ctc_bad += dev_float(fresh, ctc.off, ncp * d + j) != cpu.blob[cpu.ctc_b + j] ? 1l : 0l
                }
            }
            t |> equal(ctc_bad, 0l, "the CTC head's piece is the CPU image's head, its rows padded to 64 with zero rows and its bias behind them")
        }
    } else {
        t |> failure("{tag}: the Metal image's pieces on a build without das_metal")
    }
}

//! A Zapformer carrier's GPU-home image (`zap_image_home`) on lane `lane` (`q8`, `f16` or `kq`), minted in memory and then on disk: its planes and pieces against the CPU image's, its encode refused on the CPU
[cold_path]
def private zap_device_image_cell(t : T?; file, lane : string) {
    let tag = "gigaam-zap-{lane}"
    let q8 = lane == "q8"
    let pinned = lane == "f16"
    own_load("writes a `.dlim` image to the test's temp folder; holds several models loaded at once: the GPU home's and the CPU in-memory mints (on Metal the held staging's Q8_0 rows), the image's two loads beside them")
    let path = path_join(models_dir(), file)
    return if (!zap_file_on(t, path) || !jit_only(t))
    let home = zap_image_home()
    if (home == TowerDev.none) {
        t |> skip("{tag}: the gigaam tower has no GPU home on this build")
        return
    }
    let metal = home == TowerDev.metal
    var inscope st <- tower_dev_staged(home) $ { return <- stage_gigaam_zap_model(path, q8, metal, pinned) }
    var inscope ref_q : array<int8>
    var inscope ref_s : array<float>
    if (metal) {
        ref_q := st.qblob
        ref_s := st.qscales
    }
    var inscope fresh = GigaamModel()
    mint_gigaam_model(st, fresh, q8, home)
    var inscope cpu_st <- stage_gigaam_zap_model(path, q8, false, pinned)
    var inscope cpu = GigaamModel()
    mint_gigaam_model(cpu_st, cpu, q8)
    t |> equal(fresh.dev_backend, home, "the mint is the {home}-flavored model")
    t |> success(fresh.zap.front_on_rows && !cpu.zap.front_on_rows, "the {home} image's front convs ride the rows, the CPU image's the f32 plane")
    t |> equal(zap_blob_cut_mismatch(fresh, cpu), 0l, "the f32 plane is the CPU image's with the front convs cut out{metal && zap_head_cut(fresh, cpu) > 0l ? ", and the f32 CTC head off its tail" : ""}")
    t |> equal(zap_slab_mismatch(fresh, cpu), 0l, "the front slabs hold the CPU image's front convs as halves, their biases and the output norm's ones row")
    let fnorm = tower_dev_find(fresh.devplan, tower_zap_fnorm_piece(tower_zap_home(home)))
    t |> equal(fnorm.bytes, (tower_zap_ones_off(cpu.zap) + cpu.zap.d_model) * 4l, "the fnorm slab is the three convs' biases and the output norm's ones row of d_model {cpu.zap.d_model}, as f32")
    if (metal) {
        zap_metal_image_pieces(t, fresh, cpu, ref_q, ref_s, tag)
    } else {
        zap_discrete_image_pieces(t, fresh, cpu, tag)
    }
    var enc = GigaamState()
    enc.n_len = 1l
    let encode = panic_text() ${
        gigaam_encode(fresh, enc)
    }
    t |> success(find(encode, "never runs on the CPU") >= 0, "the CPU refuses the {home} image's encode by name")
    delete enc
    zap_device_image_file(t, path, lane, fresh)
}

//! the K-quant members of a discrete home's image `gpu` against the CPU image `cpu`'s seats: each K-quant format the seats hold
//! carries its quant and scale pieces in the block, and no other format a piece
def private zap_kq_member_pieces(t : T?; gpu, cpu : GigaamModel; tag : string) {
    let home = tower_dev_piece_prefix(gpu.dev_backend)
    var held = 0u
    for (s in range64(length(cpu.gemm_seats) / TOWER_SEAT_WORDS)) {
        let fmt = int(cpu.gemm_seats[s * TOWER_SEAT_WORDS])
        held |= (fmt == int(KqFmt.q8) ? 0u : 1u << uint(fmt))
    }
    var wrong = 0
    for (fmt in range(KQ_FMT_COUNT)) {
        let q = tower_dev_find(gpu.devplan, tower_fc_kq_piece(home, fmt, false))
        let s = tower_dev_find(gpu.devplan, tower_fc_kq_piece(home, fmt, true))
        let member = (held & (1u << uint(fmt))) != 0u
        wrong += (member ? q.bytes > 0l && s.bytes > 0l : q.off < 0l && s.off < 0l) ? 0 : 1
    }
    let members = gigaam_kq_members(cpu)
    t |> success(held != 0u, "{tag}: the CPU image's seats hold a K-quant member ({members})")
    t |> equal(wrong, 0, "{tag}: the block carries each K-quant member's quant and scale pieces ({members}) and no other format's")
}

//! the image on disk under the home's pick (the pick asks the device): the cold load mints it to the test's temp folder and the
//! warm load maps it back by path, both carrying the in-memory mint `fresh`'s device block and planes; a quantized carrier's
//! un-pinned load takes the kq lane; the image removed after
[cold_path]
def private zap_device_image_file(t : T?; path, lane : string; fresh : GigaamModel) {
    let tag = "gigaam-zap-{lane}"
    let home = fresh.dev_backend
    if (!serving_tower_device_up(TowerFamily.gigaam)) {
        t |> skip("{tag}: no {home} device stands up for the gigaam tower - the pick that mints the image on disk asks it")
        return
    }
    let img = path_join(test_temp_dir(), "{tag}-{home}.dlim")
    remove(img)
    var inscope cold = GigaamModel()
    var inscope warm = GigaamModel()
    with_image_destination(img) {
        delete cold
        cold <- load_gigaam_model(path, lane == "q8", lane == "f16")
    }
    delete warm
    warm <- load_gigaam_model(img)
    t |> equal(image_family_tag(img), "{tag}-{home}", "the cold load wrote the {home} image of the {tag} lane at the destination")
    t |> success(cold.dev_backend == home && warm.dev_backend == home, "the cold and the warm load are the {home}-flavored model")
    if (lane == "kq") {
        t |> success(cold.kq_lane && warm.kq_lane && gigaam_exec_fmt(cold) == gigaam_exec_fmt(fresh), "the un-pinned load takes the kq lane, named {gigaam_exec_fmt(cold)} as the mint's")
    }
    t |> success(planes_equal(cold.dev, fresh.dev) && planes_equal(cold.devplan, fresh.devplan), "the cold image's device block is the in-memory mint's byte for byte")
    t |> success(planes_equal(warm.dev, fresh.dev) && planes_equal(warm.devplan, fresh.devplan), "the warm image's device block is the in-memory mint's byte for byte")
    t |> success(planes_equal(warm.blob, fresh.blob) && planes_equal(warm.wblob, fresh.wblob), "the warm image's f32 and halfword planes are the in-memory mint's")
    t |> success(zap_same(warm.zap, fresh.zap) && warm.zap.front_on_rows, "the warm image's Zapformer record is the mint's, its front convs on the rows")
    to_log(LOG_INFO, "test_gigaam: {tag}-{home}: the image on disk is {stat(img).size} bytes\n")
    let clip = asr_clip("ru_short.wav")
    if (stat(clip).is_valid) {
        let samples <- load_audio_16k_mono(clip)
        let want = transcript_of(fresh, samples)
        let served = gpu_tower_counters(TowerFamily.gigaam).encodes
        let got = transcript_of(warm, samples)
        t |> success(gpu_tower_counters(TowerFamily.gigaam).encodes > served, "the warm image's encode served on the {home} device")
        t |> equal(got, want, "the warm image transcribes ru_short as the in-memory mint: '{want}'")
    } else {
        t |> skip("{tag}: ru_short.wav not present - the warm image's serve")
    }
    delete cold
    delete warm
    remove(img)
}

//! the device rows `got` off the oracle's `want` (frames `d` wide): the largest difference over the rows' largest magnitude, and
//! the worst frame's over its own
def private zap_dev_err(got, want : array<float>; d : int64) : float2 {
    var whole = 0.0
    var peak = 0.0
    var frame = 0.0
    for (f in range64(long_length(want) / d)) {
        var fd = 0.0
        var fp = 0.0
        for (i in range64(f * d, (f + 1l) * d)) {
            fd = max(fd, nan_wide_diff(got[i], want[i]))
            fp = max(fp, abs(want[i]))
        }
        whole = max(whole, fd)
        peak = max(peak, fp)
        frame = max(frame, fd / max(fp, 1e-30))
    }
    return float2(whole / max(peak, 1e-30), frame)
}

//! A Zapformer carrier's device front on its GPU-home image off each clip's device mel against the oracle's front dump of `kind`; the control the clip at 1.1x
[cold_path]
def private zap_device_front_cell(t : T?; file, kind : string) {
    own_load("holds the carrier's image of the GPU home minted in memory: the device front's own form")
    let path = path_join(models_dir(), file)
    return if (!zap_file_on(t, path) || !jit_only(t))
    let home = zap_image_home()
    if (home == TowerDev.none || !serving_tower_device_up(TowerFamily.gigaam)) {
        t |> skip("{kind}: no GPU device stands up for the gigaam tower")
        return
    }
    var inscope st <- tower_dev_staged(home) $ { return <- stage_gigaam_zap_model(path, true) }
    var inscope m = GigaamModel()
    mint_gigaam_model(st, m, true, home)
    let was = set_gigaam_zap_dev_stop(TowerZapStop.front)
    with_put_back($ { set_gigaam_zap_dev_stop(was) }) {
        zap_device_front_clips(t, m, kind)
    }
}

//! `zap_device_front_cell`'s clips, the stop set to the front
def private zap_device_front_clips(t : T?; m : GigaamModel; kind : string) {
    let d = m.d_model
    for (clip in split(ZAP_CLIPS, ",")) {
        let dir = dump_dir(clip, kind)
        let tag = "{clip}_{kind} device front"
        t |> success(stat("{dir}/front.npy").is_valid, "{tag}: the oracle dumped the front")
        continue if (!stat("{dir}/front.npy").is_valid)
        let want <- read_npy("{dir}/front.npy")
        var inscope samples <- load_audio_16k_mono(asr_clip("{clip}.wav"))
        var es = GigaamState()
        let tt = gigaam_encode_span(samples, 0l, long_length(samples), m, es)
        t |> equal(tt, want.rows, "{tag}: the front's frames are the dump's")
        if (tt == want.rows && want.cols == d) {
            var inscope got <- copy_span(es.x, 0l, tt * d)
            var inscope ref <- copy_span(want.data, 0l, tt * d)
            let err = zap_dev_err(got, ref, d)
            to_log(LOG_INFO, "test_gigaam: {tag}: max |device - oracle| = {err.x} of the rows' largest magnitude, {err.y} of the worst frame's own\n")
            ga_check_rows(t, "test_gigaam: {tag}", got, ref, d, ZAP_DEV_FRONT_BAR)
            var inscope loud <- [for (v in samples); v * 1.1]
            var ls = GigaamState()
            let lt = gigaam_encode_span(loud, 0l, long_length(loud), m, ls)
            check_exceeds(t, "test_gigaam: {tag} the control - the clip at 1.1x off the front dump", copy_span(ls.x, 0l, min(lt, tt) * d),
                copy_span(ref, 0l, min(lt, tt) * d), ga_bar(ZAP_DEV_FRONT_BAR))
            delete ls
        }
        delete es
    }
}

[test(description = "A GigaAM-v4 carrier's and a GigaAM-Multilingual-v2 carrier's front on their image of the gigaam tower's GPU home (Vulkan, CUDA or Metal) - the encode stopped after the front off the device mel, in the same command buffer on Metal - match the oracle's front dump (an external-reference compare) on jfk, ru_short and ru_mid within the device bar of the f16 activations, 2e-3 of the rows' largest magnitude and of each frame's own, SiLU on v4 and the shifted Swish pair on Multilingual-v2; the clip at 1.1x lands off the dump past the bar")]
def test_gigaam_zap_device_front(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        zap_device_front_cell(t, V4_E2E_RNNT, "v4_e2e_rnnt")
        zap_device_front_cell(t, ML_E2E, "multilingual_v2_e2e_rnnt")
    }
}

//! one stage a device encode is held at: its stop (the FiLM `film` under `TowerZapStop.film`) and its oracle dump
struct private ZapDevStage {
    stop : TowerZapStop
    film : int64
    dump : string
}

//! the stages a device encode of `z` is held at: `ZAP_DEV_STOPS`, then on a language-conditioned carrier each FiLM and the late
//! fusion's input and hidden rows
def private zap_dev_stages(z : GigaamZap) : array<ZapDevStage> {
    var r <- [for (stop, dump in ZAP_DEV_STOPS, ZAP_DEV_DUMPS); ZapDevStage(stop = stop, dump = dump)]
    r |> reserve(length(r) + int(z.lang.n_film) + 2)
    for (j in range64(z.lang.n_film)) {
        r |> push(ZapDevStage(stop = TowerZapStop.film, film = j, dump = "film_{zap_layer_name(int(z.lang.film_layer[j]))}"))
    }
    if (z.lang.n_slot > 0l) {
        r |> push(ZapDevStage(stop = TowerZapStop.fusion_in, dump = "fusion_in"))
        r |> push(ZapDevStage(stop = TowerZapStop.fusion_hidden, dump = "fusion_hidden"))
    }
    return <- r
}

//! A language-conditioned carrier's session language on the device (`ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-lang-plane`): jfk
//! encoded under Russian, then under English, takes one upload of the language rows; a second English encode on a fresh state
//! none, its rows the first English encode's bit for bit; a switch back to Russian one upload, its rows off the English ones
def private zap_device_lang_uploads(t : T?; m : GigaamModel; kind, lane : string) {
    return if (!gigaam_is_multilingual(m) || !stat(asr_clip("jfk.wav")).is_valid)
    var inscope samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
    var ru0 = GigaamState()
    var inscope ru_rows0 <- lang_rows(m, ru0, samples, "ru")
    let u0 = tower_zap_lang_uploads()
    var en = GigaamState()
    var inscope en_rows <- lang_rows(m, en, samples, "en")
    let u1 = tower_zap_lang_uploads()
    var en2 = GigaamState()
    var inscope en_rows2 <- lang_rows(m, en2, samples, "en")
    let u2 = tower_zap_lang_uploads()
    var inscope ru_rows <- lang_rows(m, en2, samples, "ru")
    let u3 = tower_zap_lang_uploads()
    let tag = "{kind} {lane} device language rows"
    t |> equal(u1 - u0, 1l, "{tag}: a switch from Russian to English uploads them once")
    t |> equal(u2 - u1, 0l, "{tag}: a second English encode, on a fresh state, uploads nothing")
    t |> equal(u3 - u2, 1l, "{tag}: a switch back to Russian uploads them once")
    t |> success(logits_maxdiff(en_rows, en_rows2) == 0.0, "{tag}: the second English encode's rows are the first's")
    t |> success(logits_maxdiff(ru_rows, ru_rows0) == 0.0 && logits_maxdiff(ru_rows, en_rows) > 0.0, "{tag}: the Russian rows are the first Russian encode's, off the English ones")
    delete ru0
    delete en
    delete en2
}

//! A Zapformer carrier's encode on its GPU-home image of lane `lane` (`q8`, `f16` or `kq`) against the oracle's dumps and words; the control the rows a frame late, since the output norm takes a louder clip's scale away
[cold_path]
def private zap_device_encode_cell(t : T?; file, kind, lane : string; auto_clips : string = "") {
    own_load("holds the carrier's image of the GPU home on one lane minted in memory: the device encode's own form")
    let path = path_join(models_dir(), file)
    return if (!zap_file_on(t, path) || !jit_only(t))
    let home = zap_image_home()
    if (home == TowerDev.none || !serving_tower_device_up(TowerFamily.gigaam)) {
        t |> skip("{kind} {lane}: no GPU device stands up for the gigaam tower")
        return
    }
    let q8 = lane == "q8"
    var inscope st <- tower_dev_staged(home) $ { return <- stage_gigaam_zap_model(path, q8, false, lane == "f16") }
    var inscope m = GigaamModel()
    mint_gigaam_model(st, m, q8, home)
    t |> success(m.dev_backend == home && m.q8 == q8 && m.kq_lane == (lane == "kq") && (lane != "f16" || m.gemm_f16),
        "{kind} {lane}: the {home} image of the lane")
    let declines = gpu_tower_counters(TowerFamily.gigaam).declines
    let rnnt_declines = rnnt_seat_stats().declines
    let ctc_declines = gpu_ctc_stats().declines
    for (clip in split(ZAP_CLIPS, ",")) {
        continue if (!dumps_present(t, clip, kind))
        zap_device_clip(t, m, clip, kind, lane)
    }
    for (clip in split(auto_clips, ",")) {
        continue if (empty(clip) || !dumps_present(t, clip, "{kind}_auto"))
        zap_device_clip(t, m, clip, "{kind}_auto", lane)
    }
    zap_device_lang_uploads(t, m, kind, lane)
    t |> equal(gpu_tower_counters(TowerFamily.gigaam).declines - declines, 0l, "{kind} {lane}: the gigaam tower declined none of the encodes")
    if (zap_kquant_lane(m)) {
        t |> equal(rnnt_seat_stats().declines - rnnt_declines, 0l, "{kind} {lane}: the device transducer seat declined none of the decodes")
        t |> equal(gpu_ctc_stats().declines - ctc_declines, 0l, "{kind} {lane}: the device CTC head declined none of the heads")
    }
    if (home == TowerDev.vulkan && kind == "multilingual_v2_e2e_rnnt" && lane == "q8") {
        coverage_tower_gigaam_zap_vulkan(t, "GigaAM-Multilingual-v2 e2e-rnnt: the kernel census's jfk on the Vulkan q8 image", m)
    }
    if (home == TowerDev.vulkan && kind == "v4_e2e_rnnt" && lane == "q8" && stat(asr_clip("ru_short.wav")).is_valid) {
        var inscope samples <- load_audio_16k_mono(asr_clip("ru_short.wav"))
        blocks_refused_leg(t, "{kind} {lane}", TowerFamily.gigaam, 64l << 20l) $ {
            var es = GigaamState()
            gigaam_encode_span(samples, 0l, long_length(samples), m, es)
        }
    }
}

//! one clip of `zap_device_encode_cell` under its dump's language: every stage stop against its dump, then the whole encode, the
//! control and the transcript
def private zap_device_clip(t : T?; m : GigaamModel; clip, kind, lane : string) {
    let dir = dump_dir(clip, kind)
    var tk = OracleTokens()
    t |> success(load_json_file("{dir}/tokens.json", tk), "{clip}_{kind}: tokens.json read")
    var inscope samples <- load_audio_16k_mono(asr_clip("{clip}.wav"))
    for (sg in zap_dev_stages(m.zap)) {
        let tag = "{clip}_{kind} {lane} device {sg.dump}"
        let want <- read_npy("{dir}/{sg.dump}.npy")
        let before = gpu_tower_counters(TowerFamily.gigaam).encodes
        var es = GigaamState()
        gigaam_session_lang(m, es, tk.language)
        let was = set_gigaam_zap_dev_stop(sg.stop, sg.film)
        var rows = 0l
        with_put_back($ { set_gigaam_zap_dev_stop(was) }) {
            rows = gigaam_encode_span(samples, 0l, long_length(samples), m, es)
        }
        let w = tower_zap_stop_land(m.zap, sg.stop, sg.film, 1l).width
        let n = min(rows * w, want.rows * want.cols)
        t |> success(rows > 0l && n == min(rows, want.rows * want.cols / w) * w, "{tag}: {rows} rows of the stage, the dump {want.rows} x {want.cols}")
        if (sg.stop == TowerZapStop.none) {
            t |> equal(gpu_tower_counters(TowerFamily.gigaam).encodes - before, 1l, "{tag}: the whole encode served on the device")
            t |> success(es.enc_gen != 0ul, "{tag}: the encode recorded its rows' device generation")
        }
        if (n > 0l) {
            var inscope got <- copy_span(es.x, 0l, n)
            var inscope ref <- copy_span(want.data, 0l, n)
            let err = zap_dev_err(got, ref, w)
            to_log(LOG_INFO, "test_gigaam: {tag}: max |device - oracle| = {err.x} of the rows' largest magnitude, {err.y} of the worst frame's own\n")
            let film_stack = sg.stop == TowerZapStop.film ? zap_layer_stack(m.zap, m.zap.lang.film_layer[sg.film]) : -1l
            let bar = zap_dev_bar(m, lane, sg.stop, film_stack)
            if (bar <= 0.0) {
                t |> success(all_finite(got), "{tag}: every row finite - the quantized weights' move on this encoder past its first two stacks is held by the transcript")
            } else {
                ga_check_rows(t, "test_gigaam: {tag}", got, ref, w, bar)
                if (sg.stop == TowerZapStop.none) {
                    check_exceeds(t, "test_gigaam: {tag} the control - the rows a frame late off the dump", copy_span(got, w, n - w), copy_span(ref, 0l, n - w),
                        ga_bar(bar))
                } else {
                    var inscope flipped <- [for (i in range64(n)); got[(n / w - 1l - i / w) * w + i % w]]
                    check_exceeds(t, "test_gigaam: {tag} the control - the rows in reverse frame order off the dump", flipped, ref, ga_bar(bar))
                }
            }
        }
        delete es
    }
    zap_device_transcript(t, m, samples, clip, kind, lane, tk)
}

//! the device encode's transcript of a clip under the oracle's language against the oracle's words `tk`, its head decoding on the
//! device off the encode's rows: the transducer's decode or the CTC head counted once, handed the rows device to device
def private zap_device_transcript(t : T?; m : GigaamModel; samples : array<float>; clip, kind, lane : string; tk : OracleTokens) {
    let tag = "{clip}_{kind} {lane} device"
    let r0 = rnnt_seat_stats()
    let c0 = gpu_ctc_stats()
    let text = transcript_in(m, samples, tk.language)
    let r1 = rnnt_seat_stats()
    let c1 = gpu_ctc_stats()
    zap_transcript_is(t, zap_kquant_lane(m) ? ZapTextHold.agreement : ZapTextHold.words, tag, text, tk.text)
    if (m.head == GigaamHead.rnnt) {
        t |> success(r1.decodes - r0.decodes >= 1l && r1.handoffs - r0.handoffs == r1.decodes - r0.decodes,
            "{tag}: every transducer decode on the device off the encode's device rows ({r1.decodes - r0.decodes} decodes, {r1.handoffs - r0.handoffs} handoffs)")
    } else {
        t |> success(c1.heads - c0.heads >= 1l && c1.handoffs - c0.handoffs == c1.heads - c0.heads,
            "{tag}: every CTC head on the device off the encode's device rows ({c1.heads - c0.heads} heads, {c1.handoffs - c0.handoffs} handoffs)")
    }
}

[test(description = "The GigaAM-v4 e2e transducer and CTC carriers on their image of the gigaam tower's GPU home (Vulkan, CUDA or Metal) - each f16 carrier on the q8 lane and the f16 pin, each Q4_K carrier on its own planes (kq) - encode jfk (an odd frame count), ru_short and ru_mid on the device, in one command buffer on Metal: the front, each stack's output, the output norm and the encoded rows match the oracle's dumps (an external-reference compare) within the lane's bar over the rows' largest magnitude and each frame's own (2e-3 at the front; 5e-3 on the f16 lane and 2e-2 on the q8 lane through the first two stacks; past them 5e-3 and 5e-2 on the transducer encoder, 8e-2 on the CTC encoder's f16 lane, its q8 lane held by the transcript, as the CPU's q8 lane moves those rows as far; 0.3 on a Q4_K carrier's kq lane through the first two stacks, held by the transcript past them); the transcripts are the oracle's words (a Q4_K carrier's 90 percent of them), the head decoding on the device off the encode's device rows; the tower declines none of it, nor the decoder seats a Q4_K carrier's; wherever a bar holds a stage, its rows in reverse frame order - the encoded rows a frame late - land off the dump past it; and under a storage range its planes do not fit the Vulkan image's encode dispatches nothing and refuses the CPU")]
def test_gigaam_zap_device_encode(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        for (file, kind in fixed_array(V4_E2E_RNNT, V4_E2E_CTC), fixed_array("v4_e2e_rnnt", "v4_e2e_ctc")) {
            zap_device_encode_cell(t, file, kind, "q8")
            zap_device_encode_cell(t, file, kind, "f16")
        }
        zap_device_encode_cell(t, V4_E2E_RNNT_KQ, "v4_e2e_rnnt", "kq")
        zap_device_encode_cell(t, V4_E2E_CTC_KQ, "v4_e2e_ctc", "kq")
    }
}

[test(description = "The GigaAM-Multilingual-v2 e2e transducer's carriers on their image of the gigaam tower's GPU home (Vulkan, CUDA or Metal) - the f16 carrier on the q8 lane and the f16 pin, the mixed Q4_K and Q6_K carrier on its own planes (kq) - encode jfk under English, ru_short and ru_mid under Russian and the auto sets under auto on the device, in one command buffer on Metal, the session language's FiLMs and late fusion on the rail: the front, each stack's output, each FiLM, the output norm, the late fusion's input and hidden rows and the encoded rows match the oracle's dumps (an external-reference compare) within the lane's bar over the rows' largest magnitude and each frame's own (5e-3 on the f16 lane, 3e-2 at its fusion's hidden and encoded rows; 3e-2 on the q8 lane through the first two stacks and 0.3 past them, the CPU's own q8 lane moving the encoded rows a tenth of a frame; 0.3 on the K-quant carrier through the first two stacks, held by the transcript past them); the transcripts are the oracle's words (the K-quant carrier's 90 percent of them), decoded on the device off the encode's rows; the language rows upload once a slot change - none for a second encode on the same language, the rows equal bit for bit; the tower declines none of it; wherever a bar holds a stage, its rows in reverse frame order - the encoded rows a frame late - land off the dump past it; and on the e2e carrier's q8 lane the Vulkan kernel census's row encodes and decodes jfk")]
def test_gigaam_ml2_device_encode(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        for (file, lane in fixed_array(ML_E2E, ML_E2E, ML_E2E_KQ), fixed_array("q8", "f16", "kq")) {
            zap_device_encode_cell(t, file, "multilingual_v2_e2e_rnnt", lane, ML_AUTO_CLIPS)
        }
    }
}

[test(description = "A GigaAM-v4 carrier's image of the gigaam tower's GPU home (Vulkan, CUDA or Metal), minted in memory: the e2e transducer's f16 carrier on the q8 and the f16 lane, the e2e CTC f16 carrier on the q8 lane, the e2e transducer's Q4_K carrier on the kq lane. The front slabs hold the CPU image's front convs as halves on the slab's lattices with their biases and the output norm's ones row, the f32 plane is the CPU image's less the front convs, and the CPU refuses the image's encode. On Vulkan the block holds every Q8_0 GEMM in its q8 pieces (the f16 lane's none, its halfwords the carrier's) and the mel's twin piece, the Q4_K carrier's block its K-quant member's quant and scale pieces and no other format's. On Metal the q8 slab holds every record's Q8_0 rows as 34-byte blocks with a region a record (the f16 lane's no GEMM piece, its halfwords the carrier's), the mel panel holds the window and the filterbank, the CTC carrier's f32 head rides its own piece padded to 64 rows - off the f32 plane's tail - and no twin piece rides beside them. Where the home's device stands up its pick mints the image to the destination, tagged gigaam-zap-q8, gigaam-zap-f16 and gigaam-zap-kq with the home's name, and maps it back, both loads carrying the mint's device block and planes byte for byte, the mapped image transcribing ru_short on the device as the mint does, the Q4_K carrier's un-pinned load taking the kq lane named k4")]
def test_gigaam_v4_device_image(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        zap_device_image_cell(t, V4_E2E_RNNT, "q8")
        zap_device_image_cell(t, V4_E2E_RNNT, "f16")
        zap_device_image_cell(t, V4_E2E_CTC, "q8")
        zap_device_image_cell(t, V4_E2E_RNNT_KQ, "kq")
    }
}

[test(description = "The GigaAM-Multilingual-v2 mixed Q4_K and Q6_K carrier's image of the gigaam tower's GPU home (Vulkan, CUDA or Metal) on the kq lane, minted in memory: the front slabs hold the CPU image's front convs as halves with their biases and the output norm's ones row, the f32 plane is the CPU image's less the front convs, and the CPU refuses the image's encode. On Vulkan the block holds a seat for every record, no q8 piece, and each K-quant member's quant and scale pieces and no other format's. On Metal the block holds the kq slab and a bind a record, each naming its record's seat format with its planes inside the slab. Where the home's device stands up its pick mints the image to the destination, tagged gigaam-zap-kq with the home's name, and maps it back, both loads carrying the mint's device block and planes byte for byte, the mapped image transcribing ru_short on the device as the mint does, the un-pinned load taking the kq lane named kq")]
def test_gigaam_ml2_device_image(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        zap_device_image_cell(t, ML_E2E_KQ, "kq")
    }
}

//! a Zapformer carrier's kept record: its kind, file and layer count, and the clips of its `auto` dumps ("" for none)
def private zap_kept(file, kind : string; layers : int64 = V4_LAYERS; auto_clips : string = "") : GaKept {
    var k <- ga_kept()
    k.strs["kind"] = kind
    k.strs["file"] = file
    k.strs["auto"] = auto_clips
    k.nums["layers"] = layers
    return <- k
}

//! a K-quant Zapformer carrier's kept record: `zap_kept`'s, its lane's name `fmt` and its members
def private zap_kq_kept(file, kind, fmt, members : string; layers : int64 = V4_LAYERS) : GaKept {
    var k <- zap_kept(file, kind, layers)
    k.fmt = fmt
    k.strs["members"] = members
    k.nums["kquant"] = 1l
    return <- k
}

//! the CPU kq lane's rows bar over the pinned q8 lane's distance from the same K-quant carrier widened to f32, on ru_short: the
//! CPU kq lane's Q8_K activations (a scale per 256 elements) read 1.62x that distance on the v4 transducer's carrier, 0.95x on
//! the v4 CTC carrier's and 1.47x on Multilingual-v2's
let private ZAP_KQ_ROWS_SLACK = 2.0lf

//! what keeps a Zapformer carrier's form on its GPU home's image off this box, "" where the gigaam tower's GPU device stands up
def private zap_device_why() : string {
    return "" if (zap_image_home() != TowerDev.none && serving_tower_device_up(TowerFamily.gigaam))
    return "no GPU device stands up for the gigaam tower"
}

//! An f16 carrier's `f16` form keeps the exact lane's ru_short leg for its K-quant carrier's compares (`ru_short/exact`).
[cold_path]
def private zap_exact_kept(t : T?; m : GigaamModel; var k : GaKept) {
    if (!asr_clip_present("ru_short.wav")) {
        t |> skip("ru_short.wav not present - the K-quant carrier's reference rows")
        return
    }
    var inscope samples <- load_audio_16k_mono(asr_clip("ru_short.wav"))
    var leg <- ga_leg(m, samples)
    ga_keep(k, "ru_short/exact", leg)
}

//! One form of a K-quant Zapformer carrier, its ru_short leg kept under `ru_short/<form>`: on `kq` the un-pinned mint's lane, its
//! name and members and the CPU image's report; on `kq@dev` the image of the gigaam tower's GPU home (`zap_image_home`), its
//! encode served with no tower, kq-lane or decoder decline and every K-quant member's tiles counted
[cold_path]
def private zap_kq_form_cell(t : T?; m : GigaamModel; var k : GaKept) {
    let file = k.strs?["file"] ?? ""
    let members = k.strs?["members"] ?? ""
    if (k.form == "kq") {
        t |> success(m.kq_lane, "{file}: the un-pinned mint takes the kq lane")
        t |> equal(gigaam_exec_fmt(m), k.fmt, "{file}: the lane's name - its one K-quant member, or kq where the members mix")
        t |> equal(gigaam_kq_members(m), members, "{file}: the carrier's members")
        t |> success(!gigaam_device_gpu(m), "{file}: the device-lane report - the CPU image's encode is the CPU's")
    } elif (k.form == "kq@dev") {
        let home = zap_image_home()
        t |> success(m.kq_lane && m.dev_backend == home && gigaam_device_gpu(m), "{file}: the {home} image of the kq lane, its encode the device's")
        t |> equal(gigaam_exec_fmt(m), k.fmt, "{file}: the {home} image's lane name is the CPU image's")
    }
    if (!asr_clip_present("ru_short.wav")) {
        t |> skip("ru_short.wav not present - the {k.form} form's rows")
        return
    }
    var inscope samples <- load_audio_16k_mono(asr_clip("ru_short.wav"))
    if (k.form != "kq@dev") {
        var leg <- ga_leg(m, samples)
        ga_keep(k, "ru_short/{k.form}", leg)
        return
    }
    var inscope names <- kq_members_of(members)
    var inscope tiles0 <- [for (n in names); kq_tile_count(n)]
    let q8_tiles0 = q8_tile_count()
    let c0 = gpu_tower_counters(TowerFamily.gigaam)
    let kq0 = gpu_tower_declines_of("kq_lane", TowerFamily.gigaam)
    let dec0 = rnnt_seat_stats().declines + gpu_ctc_stats().declines
    var leg <- ga_leg(m, samples)
    let c1 = gpu_tower_counters(TowerFamily.gigaam)
    t |> equal(c1.encodes - c0.encodes, 1l, "{file}: the device served the kq lane's encode")
    t |> equal(c1.declines - c0.declines, 0l, "{file}: the gigaam tower declined nothing")
    t |> equal(gpu_tower_declines_of("kq_lane", TowerFamily.gigaam) - kq0, 0l, "{file}: no kq_lane decline - every member has a tile on the device")
    t |> equal(rnnt_seat_stats().declines + gpu_ctc_stats().declines - dec0, 0l, "{file}: no decoder seat declined the head")
    for (n, c in names, tiles0) {
        t |> success(kq_tile_count(n) > c, "{file}: the {n} tiles served the {n} seats (the census counter rose)")
    }
    if (find(members, "q8") >= 0) {
        t |> success(q8_tile_count() > q8_tiles0, "{file}: the q8 tiles served the Q8_0 seats as stored (the census counter rose)")
    } else {
        t |> equal(q8_tile_count(), q8_tiles0, "{file}: the control - a carrier with no Q8_0 seat dispatches no q8 tile")
    }
    ga_keep(k, "ru_short/kq@dev", leg)
}

//! The CPU kq lane's ru_short rows sit within ZAP_KQ_ROWS_SLACK of the pinned q8 lane's distance from the carrier widened to f32,
//! on the rows the forms kept; the control the f16 carrier's exact rows, outside that bar.
[cold_path]
def private zap_kq_rows_held(t : T?; k : GaKept) {
    let file = k.strs?["file"] ?? ""
    return if (!ga_all_kept(t, k, ["ru_short/exact", "ru_short/kq", "ru_short/q8+pinned", "ru_short/f32+pinned"]))
    let ex = ga_kept_at(k, "ru_short/exact")
    let kq = ga_kept_at(k, "ru_short/kq")
    let q8 = ga_kept_at(k, "ru_short/q8+pinned")
    let wide = ga_kept_at(k, "ru_short/f32+pinned")
    var sk, sq, sf = TowerParityStats()
    return if (!tower_parity_stats(t, "{file} kq vs widened", k.legs[wide].leg.x, k.legs[kq].leg.x, sk)
        || !tower_parity_stats(t, "{file} q8 vs widened", k.legs[wide].leg.x, k.legs[q8].leg.x, sq)
        || !tower_parity_stats(t, "{file} f16 carrier vs widened", k.legs[wide].leg.x, k.legs[ex].leg.x, sf))
    to_log(LOG_INFO, "test_gigaam: {file} rows rel_l2 from the widened carrier - kq lane {sk.rel_l2}, pinned q8 lane {sq.rel_l2}, the f16 carrier's exact lane {sf.rel_l2}\n")
    t |> success(is_finite(sk.rel_l2) && sk.rel_l2 > 0.0lf, "{file}: the kq lane's activation quants move its rows off the widened chain's - two chains compared ({sk.rel_l2})")
    let bar = ZAP_KQ_ROWS_SLACK * sq.rel_l2
    t |> success(sk.rel_l2 <= bar, "{file}: the kq lane's rows within {ZAP_KQ_ROWS_SLACK}x the pinned q8 lane's distance from the widened carrier ({sk.rel_l2} vs {bar})")
    t |> success(is_finite(sf.rel_l2) && sf.rel_l2 > bar, "{file}: the control - a chain on the f16 carrier's weights lands outside the bar ({sf.rel_l2} vs {bar})")
}

//! The device kq lane against the CPU kq lane on ru_short: its words the CPU's and its rows no further from the f32-widened carrier - the device reads f16 activations where the CPU reads Q8_K ones; the control the f16 carrier's exact rows.
[cold_path]
def private zap_kq_twin_held(t : T?; k : GaKept) {
    let file = k.strs?["file"] ?? ""
    return if (!ga_all_kept(t, k, ["ru_short/exact", "ru_short/kq", "ru_short/kq@dev", "ru_short/f32+pinned"]))
    let home = zap_image_home()
    let ex = ga_kept_at(k, "ru_short/exact")
    let cpu = ga_kept_at(k, "ru_short/kq")
    let dev = ga_kept_at(k, "ru_short/kq@dev")
    let wide = ga_kept_at(k, "ru_short/f32+pinned")
    t |> equal(k.legs[dev].leg.n, k.legs[cpu].leg.n, "{file}: the frame count")
    to_log(LOG_INFO, "test_gigaam: {file} ru_short cpu kq : {k.legs[cpu].leg.text}\n")
    to_log(LOG_INFO, "test_gigaam: {file} ru_short {home} : {k.legs[dev].leg.text}\n")
    var inscope dev_words <- transcript_words(k.legs[dev].leg.text)
    var inscope cpu_words <- transcript_words(k.legs[cpu].leg.text)
    t |> success(sequence_equal(dev_words, cpu_words), "{file}: the {home} kq lane's words are the CPU kq lane's")
    var sd, sk, sf, direct = TowerParityStats()
    return if (!tower_parity_stats(t, "{file} {home} vs widened", k.legs[wide].leg.x, k.legs[dev].leg.x, sd)
        || !tower_parity_stats(t, "{file} cpu kq vs widened", k.legs[wide].leg.x, k.legs[cpu].leg.x, sk)
        || !tower_parity_stats(t, "{file} f16 carrier vs widened", k.legs[wide].leg.x, k.legs[ex].leg.x, sf)
        || !tower_parity_stats(t, "{file} {home} vs cpu kq", k.legs[cpu].leg.x, k.legs[dev].leg.x, direct))
    to_log(LOG_INFO, "test_gigaam: {file} rows rel_l2 from the widened carrier - {home} kq {sd.rel_l2}, cpu kq {sk.rel_l2}, the f16 carrier {sf.rel_l2}; {home} off the cpu kq rows {direct.rel_l2}\n")
    t |> success(is_finite(sd.rel_l2) && sd.rel_l2 <= sk.rel_l2, "{file}: the {home} kq rows no further from the widened carrier than the CPU kq rows ({sd.rel_l2} vs {sk.rel_l2})")
    t |> success(is_finite(sf.rel_l2) && sf.rel_l2 > sk.rel_l2, "{file}: the control - a chain on the f16 carrier's weights lands outside that bar ({sf.rel_l2} vs {sk.rel_l2})")
}

//! a K-quant Zapformer carrier's forms: the CPU kq lane, the pinned q8 and f32 lanes, and the kq lane on its GPU home's image where
//! that home serves it (`zap_device_why`)
def private zap_kq_forms(t : T?; k : GaKept) : array<string> {
    var forms <- ["kq", "q8+pinned", "f32+pinned"]
    add_served_forms(t, forms, k.strs?["file"] ?? "", ["kq@dev"], zap_device_why())
    return <- forms
}

//! one form's cells of a K-quant Zapformer carrier: the transcripts at the word bar, then the lane and its ru_short leg
[cold_path]
def private zap_kq_cells(t : T?; var am : AsrModel; form : string; var k : GaKept) {
    zap_form_cells(t, am, form, k)
    tower_cell(t, "{k.strs?["file"] ?? ""} {form}: the lane and its ru_short rows", am.ga, k, @@zap_kq_form_cell)
}

//! a K-quant Zapformer carrier's compares after its block, on what its forms and its f16 carrier's `f16` form kept
[cold_path]
def private zap_kq_held(t : T?; var k : GaKept) {
    let file = k.strs?["file"] ?? ""
    kept_cell(t, "{file}: the CPU kq lane's rows within {ZAP_KQ_ROWS_SLACK}x the pinned q8 lane's distance from the widened carrier", k, @@zap_kq_rows_held)
    if (empty(zap_device_why())) {
        kept_cell(t, "{file}: the {zap_image_home()} kq lane against the CPU kq lane", k, @@zap_kq_twin_held)
    }
}

[cold_path]
def private v4_e2e_rnnt_blocks(t : T?) {
    var inscope kf <- zap_kept(V4_E2E_RNNT, "v4_e2e_rnnt")
    var inscope kk <- zap_kq_kept(V4_E2E_RNNT_KQ, "v4_e2e_rnnt", "k4", "k4+q8")
    with_model_once(t, "audio", "gigaam-v4-e2e-rnnt-f16.gguf", ["f16", "q8"], @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, V4_E2E_RNNT, form, m.ga)
            zap_form_cells(t, m, form, kf)
            if (form == "f16") {
                tower_cell(t, "v4_e2e_rnnt: the exact lane's ru_short leg, the Q4_K carrier's reference", m.ga, kk, @@zap_exact_kept)
            }
        }
        if (form == "f16") {
            tower_cell(t, "v4_e2e_rnnt: the Zapformer's flavor pick and its CPU image's serve, by home", m.ga, kf, @@zap_cpu_home_cell)
        }
    }
    let kq_ran = with_model_once(t, "audio", "gigaam-v4-e2e-rnnt-q4_k-local.gguf", zap_kq_forms(t, kk), @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, V4_E2E_RNNT_KQ, form, m.ga)
            zap_kq_cells(t, m, form, kk)
        }
    }
    if (kq_ran) {
        zap_kq_held(t, kk)
    }
}

[test(description = "The GigaAM-v4 e2e transducer's Zapformer carriers load once a form. The f16 carrier's exact lane matches the upstream dumps stage by stage within 1e-4 - every front conv, every stack's input, projection, bypass and output, every layer and the first layer of each stack piece by piece, the output norm - on jfk (an odd frame count), ru_short and ru_mid, its decode the oracle's ids, frames and text, the clip at 1.1x outside each bar; the transcripts are the oracle's - the exact lane's letter for letter, the q8 lane's word for word - and a half-silenced clip reads other words; the long clip splits at silences with 95 percent of the references' words and each segment after one that carried words leads with a space, the one-call text gluing no words across a seam; the facade's caps list ru and en with the default auto, an unknown code is refused naming them, a ru or en session transcribes as the session with no language and reports its code, one with none reports none, and the transcribe is the family's; and the carrier's flavor pick under the CPU home's ask is the CPU image, which transcribes there with the device transducer seat decoding none of it; on a box whose GPU tower serves gigaam the pick is that home's image (Vulkan, CUDA or Metal), a meta of a shape the chain does not serve fails the load naming the shape, a discrete home that is on refuses the CPU image's encode naming both homes, and the Metal home, whose seat declines it, leaves its encode and its decode to the CPU. The Q4_K carrier (stacks 0 and 2's attention outputs Q8_0) serves on the kq lane named k4 with members k4+q8 on the CPU image and, where the gigaam tower's GPU device stands up, on that home's image - its encode on the device with no tower, kq-lane or decoder decline, every K-quant member's tiles counted and the q8 tiles counted for its Q8_0 seats; every lane's transcripts, the pinned q8 and f32 lanes among them, hold 90 percent of the oracle's words with a half-silenced control under the bar; the CPU kq lane's ru_short rows sit within 2x the pinned q8 lane's distance from the carrier widened to f32, the device kq lane's no further from it than the CPU kq lane's with the CPU lane's words, and the f16 carrier's rows land outside both bars")]
def test_gigaam_v4_e2e_rnnt(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        v4_e2e_rnnt_blocks(t)
    }
}

[cold_path]
def private v4_e2e_ctc_blocks(t : T?) {
    var inscope kf <- zap_kept(V4_E2E_CTC, "v4_e2e_ctc")
    var inscope kk <- zap_kq_kept(V4_E2E_CTC_KQ, "v4_e2e_ctc", "k4", "k4+q8")
    with_model_once(t, "audio", "gigaam-v4-e2e-ctc-f16.gguf", ["f16", "q8"], @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, V4_E2E_CTC, form, m.ga)
            zap_form_cells(t, m, form, kf)
            if (form == "f16") {
                tower_cell(t, "v4_e2e_ctc: the exact lane's ru_short leg, the Q4_K carrier's reference", m.ga, kk, @@zap_exact_kept)
            }
        }
        if (form == "f16") {
            tower_cell(t, "v4_e2e_ctc: the Zapformer's flavor pick and its CPU image's serve, by home", m.ga, kf, @@zap_cpu_home_cell)
        }
    }
    let kq_ran = with_model_once(t, "audio", "gigaam-v4-e2e-ctc-q4_k-local.gguf", zap_kq_forms(t, kk), @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, V4_E2E_CTC_KQ, form, m.ga)
            zap_kq_cells(t, m, form, kk)
        }
    }
    if (kq_ran) {
        zap_kq_held(t, kk)
    }
}

[test(description = "The GigaAM-v4 e2e CTC carriers load once a form: the f16 carrier's exact lane matches the upstream dumps stage by stage within 1e-4 on jfk, ru_short and ru_mid, its decode the oracle's ids, frames and text with token probabilities within 1e-4 of the oracle's softmax, the clip at 1.1x outside each bar; the exact lane's transcripts are the oracle's letter for letter, the q8 lane's word for word, and a half-silenced clip reads other words; the carrier's flavor pick and its CPU image's serve hold by home as the transducer carrier's do, the device CTC head serving none of a CPU image on Metal. The Q4_K carrier (stacks 0 and 2's attention outputs Q8_0) serves on the kq lane named k4 with members k4+q8 on the CPU image and, where the gigaam tower's GPU device stands up, on that home's image - its encode on the device with no tower, kq-lane or decoder decline, every K-quant member's tiles counted and the q8 tiles counted for its Q8_0 seats; every lane's transcripts, the pinned q8 and f32 lanes among them, hold 90 percent of the oracle's words with a half-silenced control under the bar; the CPU kq lane's ru_short rows sit within 2x the pinned q8 lane's distance from the carrier widened to f32, the device kq lane's no further from it than the CPU kq lane's with the CPU lane's words, and the f16 carrier's rows land outside both bars")]
def test_gigaam_v4_e2e_ctc(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        v4_e2e_ctc_blocks(t)
    }
}

[cold_path]
def private ml2_e2e_blocks(t : T?) {
    var inscope kf <- zap_kept(ML_E2E, "multilingual_v2_e2e_rnnt", ML_LAYERS, ML_AUTO_CLIPS)
    var inscope kk <- zap_kq_kept(ML_E2E_KQ, "multilingual_v2_e2e_rnnt", "kq", "k4+k6", ML_LAYERS)
    with_model_once(t, "audio", "gigaam-multilingual-v2-e2e-rnnt-f16.gguf", ["f16", "q8"], @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, ML_E2E, form, m.ga)
            zap_form_cells(t, m, form, kf)
            if (form == "f16") {
                tower_cell(t, "multilingual_v2_e2e_rnnt: the exact lane's ru_short leg, the Q4_K and Q6_K carrier's reference", m.ga, kk, @@zap_exact_kept)
            }
        }
        if (form == "f16") {
            tower_cell(t, "multilingual_v2_e2e_rnnt: the Zapformer's flavor pick and its CPU image's serve, by home", m.ga, kf, @@zap_cpu_home_cell)
        }
    }
    let kq_ran = with_model_once(t, "audio", "gigaam-multilingual-v2-e2e-rnnt-q4_k-mix-local.gguf", zap_kq_forms(t, kk), @@gigaam_form) $(var m; form) {
        with_image_home(m.ga.dev_backend) {
            gigaam_form_is(t, ML_E2E_KQ, form, m.ga)
            zap_kq_cells(t, m, form, kk)
        }
    }
    if (kq_ran) {
        zap_kq_held(t, kk)
    }
}

[test(description = "The GigaAM-Multilingual-v2 e2e transducer's carriers load once a form. The f16 carrier's exact lane matches the upstream dumps stage by stage within 1e-4 under the dump's language - English on jfk (an odd frame count), Russian on ru_short and ru_mid, auto on jfk and ru_short: the front, the language vector's slot and its embedding, every stack, every layer, each FiLM after its layer (the layer's rows outside the FiLM's dump), the output norm, the late fusion's input, hidden rows and delta (the output norm outside the encoded dump) and the encoded rows, the decode the oracle's ids, frames and text, the clip at 1.1x and the clip under another language outside the bars; the transcripts under the dump's language and under auto are the oracle's - the exact lane's letter for letter, the q8 lane's word for word - and a half-silenced clip reads other words; the long clip under Russian splits at silences with 95 percent of the references' words and each segment after one that carried words leads with a space, the one-call text gluing no words across a seam; through the facade the caps list the carrier's 21 codes with its default auto, an unknown code is refused naming them, an English session transcribes as the family's arm, reporting English, and a state turned from English to Russian encodes as a fresh Russian one; and the carrier's flavor pick under the CPU home's ask is the CPU image, which transcribes there with the device transducer seat decoding none of it; on a box whose GPU tower serves gigaam the pick is that home's image (Vulkan, CUDA or Metal), a meta of a shape the chain does not serve fails the load naming the shape, a discrete home that is on refuses the CPU image's encode naming both homes, and the Metal home, whose seat declines it, leaves its encode and its decode to the CPU. The mixed carrier (Q4_K attention, projection and conv GEMMs, Q6_K FF) serves on the kq lane named kq with members k4+k6 on the CPU image and, where the gigaam tower's GPU device stands up, on that home's image - its encode on the device with no tower, kq-lane or decoder decline, every K-quant member's tiles counted and no q8 tile dispatched; every lane's transcripts under the dump's language and under auto, the pinned q8 and f32 lanes among them, hold 90 percent of the oracle's words with a half-silenced control under the bar; the CPU kq lane's ru_short rows sit within 2x the pinned q8 lane's distance from the carrier widened to f32, the device kq lane's no further from it than the CPU kq lane's with the CPU lane's words, and the f16 carrier's rows land outside both bars")]
def test_gigaam_ml2_e2e_rnnt(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        ml2_e2e_blocks(t)
    }
}

//! a model file an own-load cell opens: the run's filters take it and the box holds it, else a skip naming why
def private zap_file_on(t : T?; path : string) : bool {
    return false if (!model_available(t, path))
    return true if (stat(path).is_valid)
    t |> skip("{base_name(path)} not present")
    return false
}

[cold_path]
def private zap_refusal_cells(t : T?) {
    own_load("asserts on the load itself: its refusal: each staging refuses the other encoder's carrier; the GPU home's mint a CPU staging and a front conv no f16 holds, the CPU mint a GPU staging, the CPU the GPU image's encode")
    let v4 = path_join(models_dir(), V4_E2E_RNNT)
    let v3 = path_join(models_dir(), E2E_RNNT)
    if (zap_file_on(t, v4)) {
        let why = panic_text() ${
            var inscope v3_stage <- stage_gigaam_model(v4)
        }
        t |> success(find(why, "is a Zapformer carrier") >= 0, "the v3 staging refuses the v4 carrier by name: {why}")
        let taken = panic_text() ${
            var inscope zap_stage <- stage_gigaam_zap_model(v4)
        }
        t |> equal(taken, "", "the control - the Zapformer staging takes it")
        zap_device_mint_refusals(t, v4)
    }
    if (zap_file_on(t, v3)) {
        let why = panic_text() ${
            var inscope zap_stage <- stage_gigaam_zap_model(v3)
        }
        t |> success(find(why, "is a Conformer carrier") >= 0, "the Zapformer staging refuses the v3 carrier by name: {why}")
    }
}

[test(description = "The v3 staging refuses a GigaAM-v4 Zapformer carrier and the Zapformer staging a v3 carrier, each naming the encoder; the Zapformer's mint on the gigaam tower's GPU home (Vulkan, CUDA or Metal) refuses a CPU staging and a front conv weight no f16 holds, naming the tensor and the element, the CPU mint refuses that home's staging, and the CPU refuses that home's image's encode, each by name; the controls: the Zapformer staging takes the v4 carrier, and the held staging with the carrier's own value mints the home's image")]
def test_gigaam_v4_refusals(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        zap_refusal_cells(t)
    }
}

[cold_path]
def private ml_refusal_cells(t : T?) {
    own_load("asserts on the load itself: its refusal: the Zapformer staging and the facade over copies of the Multilingual carrier with a language tensor retyped, renamed or reshaped, or its default language renamed")
    let ml = path_join(models_dir(), ML_E2E_KQ)
    return if (!zap_file_on(t, ml))
    for (name in ["lang.fusion.in.weight", "lang.film.7.bias", "lang.embedding.weight"]) {
        let why = gguf_retyped_refusal(ml, "ga_ml_f16", { name => GGML_TYPE_F16 }) $(p) {
            var inscope st <- stage_gigaam_zap_model(p)
        }
        t |> success(find(why, "'{name}' is F16") >= 0 && find(why, "f32 rows") >= 0, "an F16 '{name}' is refused by name: {why}")
    }
    let nothing : table<string; int>
    let none = gguf_retyped_refusal(ml, "ga_ml_clean", nothing) $(p) {
        var inscope st <- stage_gigaam_zap_model(p)
    }
    t |> equal(none, "", "the copy with nothing retyped stages (the control)")
    let dst = path_join(test_temp_dir(), "ga_ml_default.gguf")
    gguf_retyped_copy(ml, dst, nothing, [(key = "gigaam.lang.default", at = 11, v = 'x')])   // 'auto' read as 'autx', past the string's length word
    let renamed = panic_text() ${
        var inscope st <- stage_gigaam_zap_model(dst)
    }
    remove(dst)
    t |> success(find(renamed, "the default language is neither auto nor one of the carrier's codes") >= 0, "an unknown default language is refused: {renamed}")
    for (cut in ML_CUTS) {
        let p = ml_cut_copy(ml, cut.tensor, cut.cut, cut.renamed)
        let staged = panic_text() ${
            var inscope st <- stage_gigaam_zap_model(p)
        }
        t |> success(find(staged, cut.want) >= 0, "{cut.what} is refused by name: {staged}")
        var loaded = ""
        with_image_destination(path_join(test_temp_dir(), "ga_ml_cut.dlim")) {
            loaded = panic_text() ${
                var inscope am <- load_asr_model(p)
            }
        }
        t |> success(find(loaded, cut.want) >= 0, "the facade's unpinned load of {cut.what} names the cause: {loaded}")
        remove(p)
    }
}

//! how a cut edits the tensor it names
enum private MlCut {
    rename    //!< to a name of the same length
    flatten   //!< its dims to one axis
    widen     //!< its first axis 32 wider
}

//! the Multilingual carrier's cuts the reader refuses and the words each refusal names
let private ML_CUTS = fixed_array(
    (what = "a missing late fusion weight", tensor = "lang.fusion.in.weight", cut = MlCut.rename, renamed = "lang.fusion.xx.weight",
        want = "names no two-axis 'lang.fusion.in.weight'"),
    (what = "a one-axis embedding table", tensor = "lang.embedding.weight", cut = MlCut.flatten, renamed = "",
        want = "names no two-axis 'lang.embedding.weight'"),
    (what = "a late fusion weight of the wrong shape", tensor = "lang.fusion.in.weight", cut = MlCut.widen, renamed = "",
        want = "'lang.fusion.in.weight' is F32 ["))

//! a copy of the carrier at `ml` in the test's temp folder with `tensor` edited as `cut` says (`gguf_edited_copy`), a rename to `renamed`
[cold_path]
def private ml_cut_copy(ml, tensor : string; cut : MlCut; renamed : string) : string {
    let dst = path_join(test_temp_dir(), "ga_ml_cut.gguf")
    var inscope no_bytes : array<tuple<key : string; at : int; v : int>>
    var inscope renames : table<string; string>
    if (cut == MlCut.rename) {
        renames |> insert(tensor, renamed)
    }
    gguf_edited_copy(ml, dst, no_bytes, renames) $ [unused_argument(gtype)] (ti : GGUFTensorInfo; var gtype : int&; var dims : array<uint64>) {
        return if (cut == MlCut.rename || ti.name != tensor)
        if (cut == MlCut.flatten) {
            let n = dims[0] * dims[1]
            dims |> clear()
            dims |> push(n)
        } else {
            dims[0] += 32ul
        }
    }
    return dst
}

[test(description = "Over copies of the GigaAM-Multilingual-v2 mixed Q4_K and Q6_K carrier the Zapformer staging refuses an F16 late fusion weight, FiLM bias or embedding table naming the tensor and the f32 rows it serves, a default language that is neither auto nor a carrier code, a missing late fusion weight, a one-axis embedding table and a late fusion weight of the wrong shape, each by name, and the facade's unpinned load of each of the last three names the same cause; the control: the copy with nothing retyped stages")]
def test_gigaam_ml2_refusals(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        ml_refusal_cells(t)
    }
}

//! A Zapformer carrier's cold load into a scratch image on the lane `pinned` names (the exact lane pinned, else the file's
//! own), loaded back through the facade: its tag `tag`, its record, language codes and planes the in-memory mint's, the
//! image, the cold load and the mint transcribing `clip` under `lang` alike.
[cold_path]
def private zap_image_roundtrip(t : T?; file, tag : string; pinned : bool; clip, lang : string) {
    own_load("writes a `.dlim` image beside the file: the image goes to the test's temp folder; holds several models loaded at once: the image's load beside an in-memory mint")
    let path = path_join(models_dir(), file)
    return if (!zap_file_on(t, path) || !jit_only(t))
    if (!stat(asr_clip("{clip}.wav")).is_valid) {
        t |> skip("{clip}.wav not present")
        return
    }
    let img = path_join(test_temp_dir(), "{tag}.dlim")
    var inscope cold = GigaamModel()
    with_cpu_home_() {
        with_image_destination(img) {
            delete cold
            cold <- load_gigaam_model(path, false, pinned)
        }
    }
    t |> success(stat(img).is_valid, "the cold load wrote the image at the destination")
    t |> equal(image_family_tag(img), tag, "the image's tag is the Zapformer's lane, never v3's")
    var inscope am = AsrModel()
    with_cpu_home_() {   //! the CPU image's own home: a v4 carrier's pick on a Vulkan box is the Vulkan image
        delete am
        am <- load_asr_model(img)
    }
    t |> success(am.kind == AsrKind.gigaam && gigaam_is_zap(am.ga), "the facade routes the image to gigaam's Zapformer")
    var inscope st <- stage_gigaam_zap_model(path, false, false, pinned)
    var inscope mem = GigaamModel()
    mint_gigaam_model(st, mem, false)
    t |> equal(asr_exec_fmt(am), gigaam_exec_fmt(mem), "the image serves the in-memory mint's lane")
    t |> success(zap_same(mem.zap, am.ga.zap) && zap_same(st.e.zap, am.ga.zap), "the image's Zapformer record is the in-memory mint's and the staging's")
    t |> equal(join(am.ga.lang_codes, ","), join(mem.lang_codes, ","), "the image's language codes are the carrier's")
    t |> success(planes_equal(am.ga.blob, mem.blob) && planes_equal(am.ga.wblob, mem.wblob), "the image's f32 and halfword planes are the in-memory mint's element for element")
    t |> success(planes_equal(am.ga.qblob, mem.qblob) && planes_equal(am.ga.qscales, mem.qscales), "the image's Q8_0 planes are the in-memory mint's element for element")
    t |> success(planes_equal(am.ga.kq, mem.kq) && planes_equal(am.ga.ks, mem.ks) && planes_equal(am.ga.gemm_seats, mem.gemm_seats),
        "the image's K-quant planes and seats are the in-memory mint's element for element")
    let samples <- load_audio_16k_mono(asr_clip("{clip}.wav"))
    with_cpu_home_() {
        let want = transcript_in(mem, samples, lang)
        t |> equal(transcript_in(am.ga, samples, lang), want, "the image transcribes as the in-memory mint: '{want}'")
        t |> equal(transcript_in(cold, samples, lang), want, "the cold load transcribes as the in-memory mint")
        if (pinned) {
            var inscope again <- load_gigaam_model(img, false, true)
            t |> success(gigaam_is_zap(again) && again.gemm_f16, "a load pinned on the exact lane takes the Zapformer's exact image")
            let other = panic_text() ${
                var inscope q8_load <- load_gigaam_model(img, true, true)
            }
            t |> success(find(other, "the load pins the gigaam-zap-q8 lane") >= 0, "a load pinned on the q8 lane refuses the exact lane's image by name: {other}")
        }
    }
}

//! two Zapformer records name the same geometry and offsets, the language conditioning's among them
def private zap_same(a, b : GigaamZap) : bool {
    return false if (a.n_stack != b.n_stack || a.d_model != b.d_model || a.front != b.front || a.out_norm != b.out_norm || a.gemm_base != b.gemm_base)
    for (s in range64(a.n_stack)) {
        let x = a.stacks[s]
        let y = b.stacks[s]
        return false if (x.dim != y.dim || x.n_layer != y.n_layer || x.conv_k != y.conv_k || x.aux0 != y.aux0 || x.gemm0 != y.gemm0 || x.seat0 != y.seat0 || x.proj_scale != y.proj_scale)
    }
    let (p, q) = (a.lang, b.lang)
    return false if (p.n_slot != q.n_slot || p.dim != q.dim || p.default_slot != q.default_slot || p.emb != q.emb || p.n_film != q.n_film || p.hidden != q.hidden || p.fuse != q.fuse)
    for (j in range(ZAP_MAX_FILMS)) {
        return false if (p.film_layer[j] != q.film_layer[j] || p.film[j] != q.film[j])
    }
    return a.max_symbols == b.max_symbols && a.norm_eps == b.norm_eps && a.act == b.act
}

def private planes_equal(a, b : auto(PT)) : bool {
    return false if (a.n != b.n)
    for (i in range64(a.n)) {
        return false if (a[i] != b[i])
    }
    return true
}

[test(description = "A GigaAM-v4 Zapformer carrier's cold load mints its exact lane's image, tagged gigaam-zap-f16, to the destination; the facade loads the image back as gigaam's Zapformer on the exact lane, its record and its f32 and halfword planes the in-memory mint's element for element, the image, the cold load and the in-memory mint transcribe ru_short alike, a load pinned on the exact lane takes the image and one pinned on the q8 lane refuses it by name")]
def test_gigaam_v4_image(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        zap_image_roundtrip(t, V4_E2E_RNNT, "gigaam-zap-f16", true, "ru_short", "")
    }
}

[test(description = "The GigaAM-Multilingual-v2 mixed Q4_K and Q6_K carrier's cold load mints its kq lane's image, tagged gigaam-zap-kq, to the destination; the facade loads the image back as gigaam's Zapformer on the in-memory mint's lane, its record with the language conditioning's offsets, its language codes and its f32, halfword and K-quant planes and seats the in-memory mint's element for element, and the image, the cold load and the in-memory mint transcribe jfk under English alike")]
def test_gigaam_ml2_image(t : T?) {
    return if (!family_on(t, "gigaam"))
    with_dasllama_jobque_() {
        zap_image_roundtrip(t, ML_E2E_KQ, "gigaam-zap-kq", false, "jfk", "en")
    }
}
