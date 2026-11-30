options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require dastest/testing_boost public
require _compares   // nan_wide_diff: a difference a NaN on either side reads as infinite
require dasllama/dasllama_spm
require dasllama/dasllama_gguf
require dasllama/dasllama_pocket
require dasllama/dasllama_styletts2   // bake_styletts2_image: another speech family's image, which a Pocket load refuses
require dasllama/dasllama_tts
require dasllama/dasllama_audio_io
require dasllama/dasllama_tts_types
require dasllama/dasllama_tts_blocks
require dasllama/dasllama_tts_slab   // the prompt's cache admission and residency record, model-free
require dasllama/dasllama_gpu_tier   // with_cpu_home_: a CPU image the cells bake, asked on the CPU home
require dasllama/dasllama_tower_tts   // set_tts_codec_window_, tts_codec_windows_: the codec seat's window and its count; tts_home_said_
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama   // moe_gpu_drop_model: the LLM tier's model drop between two syntheses
require daslib/jobque_boost
require daslib/defer   // defer() { reset_pocket_q8() } - a lane pin never outlives its cell
require daslib/fio
require dasllama/dasllama_image   // image_backing_borrowers, image_memory_lane: a borrowed image's count and its lane read
require _image_memory   // read_page_aligned: a host's own copy of an image
require _gguf_writer   // gguf_retyped_copy: a carrier whose header the staging refuses
require daslib/json_boost
require daslib/strings_boost   // join: the ids in a log line
require strings
require math
require _tts_oracle
require _tts_parity
require _model_once
require ?das_metal dasllama/dasllama_metal_tower
require ?das_metal dasllama/dasllama_metal_common   // metal_kernel_coverage: the per-kernel launch census
require dasllama/dasllama_tower   // TowerDev: the flavor a model was staged for
require _tts_corpus   // the corpus sentences the oracle prepared: the prepare-parity cell's inputs
require _model_tier
require _kernel_coverage_cells   // coverage_tower_pocket*: the kernel census's codec and frames

// The Pocket TTS family. Model-gated (`pocket-tts-en.gguf` under models_dir(), minted by
// harness/convert_pocket.py; the oracle dumps under `tts_oracle/pocket_english_2026-04/` by
// harness/pocket_oracle.py): the unigram tokenizer id-for-id against the reference package on
// the 200-sentence corpus and on the byte-fallback probes (`_tts_fixtures/pocket_tokens.json`,
// written by the oracle script's --tokens-fixture), the decode round trip, then the parity rail.
// Prepared-prompt transfer needs pocket-tts-en-kq.gguf and pocket-tts-en-stuart-kq.gguf;
// it uses the checked-in jfk_ask_not.wav reference and skips if either model is absent; its last
// leg registers the prompt in pocket-tts-en-18m-q8.gguf and skips without it. The small-model
// cells skip per file without its f32 reference, its `tts_oracle/pocket_english_*_2026-10/` dumps
// or its published file (the refl cells without the `-refl-` files); the no-encoder cells skip
// without pocket-tts-en-18m-stuart-kq.gguf and pocket-tts-en-18m-kq.gguf. The
// quiet-floor cell needs pocket-tts-en-kq.gguf alone. The voice-state cap cell and the from-memory
// cell need pocket-tts-en-18m-q8.gguf, and the cap cell skips on a roster of fewer than three
// voices. The GPU cells skip on a build without a GPU
// module (das_metal, vulkan or cuda) and need a device that serves the tower (they red where a present
// device declines); the language cells run each language's `pocket-tts-<code>-q8.gguf` and its small form
// `pocket-tts-<code>-kq.gguf`, a form skipping without its file or its `tts_oracle/pocket_<config>/` dumps;
// the served-lane cells run a published file at a time - pocket-tts-en-q8.gguf's block, pocket-tts-en-kq.gguf's -
// and a block skips without its own file, its served frames cell also unless the oracle carries two voices' stage cases; the
// stored-plane Metal cells skip off an Apple build, where no device serves the TTS seats, and - the control cell - where
// the CPU backend carries no K-quant layout; the CPU-home refusal cell and the served synthesis's tower leg run on a `@dev` form,
// a skipped cell where no device serves the seats, and the served synthesis's CPU leg, read only beside that tower leg,
// is a skipped cell there too; the head-halves verdict skips where the oracle carries no stage case of alba's; the
// unbuilt-seats and frame-leaf-layout cells skip where no device serves; the
// said-again cell skips where the build has no GPU tower; the cells that hold the CPU chain run on a `@cpu` form, the CPU
// image, or pin the tower off for their run; a seat's compare runs its CPU legs on the `@cpu` form's turn and keeps them
// for the device form's turn (`PocketCpuKept`). Each file loads once a form, through its one `with_model_once` block
// (`pocket_form`: the image; no lane pinned, the f32 pin, the q8 pin, each as a load serves it - `@dev` names the same -
// or as its CPU image `@cpu`); the F16 table's, the quiet floor's, the head
// halves' and the served synthesis's forms are forms of their file's block, compared after it; the cells that hold
// several lanes or files at once, the from-memory cell, and the unbuilt-seats and row-form cells, which assert on a load
// under a seat or a pin, hold their own loads.

let GPU_CODEC_BAR = 1e-5   //! the codec seat against the CPU chain on the f32 lane: reads 9e-7 on the exact stamps (M5 Max, -jit)
let GPU_FRAME_BAR = 2e-5   //! the frames seat against the CPU chain on the f32 lane, teacher-forced: reads 2e-6 on the latents (M5 Max, -jit)
let GPU_CODEC_SERVED_BAR = 2e-1   //! the codec seat on the served planes: reads 1.3e-2 / 7.7e-3 (q8 / kq) on the M5 Max and 9.2e-2 / 1.5e-1 on the pod's x64 CPU chain, all of it the CPU's Q8_0 activation blocks of the first layer's rows (the tower reads the same quants dequantized and feeds f32: it sits at 3e-6 of the CPU f32 chain on either box)
let GPU_PROMPT_BAR = 1e-5   //! the prompt seat's K/V rows against the CPU chain on the f32 lane (`test_pocket_prompt_gpu`, `-jit`, no overrides): reads 5e-7 / 1.6e-6 (keys / values) on the M5 Max under its tune sidecar, 5e-7 / 1.5e-6 on the RTX PRO 4500
let GPU_PROMPT_SERVED_BAR = 5e-2   //! the prompt seat's K/V rows on the served planes against the file's own CPU chain (the same cell): reads 3e-3 / 1.2e-2 on the q8 file, 7e-3 / 2.8e-2 on the kq file (M5 Max); 3e-3 / 1.2e-2 and 6e-3 / 2.3e-2 on the RTX PRO 4500
let GPU_FRAME_SERVED_BAR = 1e-1   //! the frames seat on the served planes, teacher-forced: reads 1.9e-2 / 3.7e-2 on the q8 file, 3.8e-2 / 7.1e-2 on the kq file (alba / caro_davy) on the M5 Max
let GPU_FRAME_FREE_BAR = 5e-3   //! the frames seat free-running on the f32 lane, its own noise from the same seed, every frame fed its own output: reads 1.5e-4 and 1.1e-4 on the two stage cases on the M5 Max, 7e-5 and 1.8e-3 on the pod (lj028's 150 frames compound the f16 GEMM feed's rounding)

def private gguf_path() : string => path_join(models_dir(), "pocket-tts-en.gguf")

def private tokens_fixture_path() : string =>
    "{get_das_root()}/modules/dasLLAMA/tests/_tts_fixtures/pocket_tokens.json"

struct private TokRow {
    id : string
    prepared : string
    frames_after_eos : int
    ids : array<int64>
}

struct private TokProbe {
    text : string
    ids : array<int64>
}

struct private ChunkCase {
    text : string
    chunks : array<string>
}

struct private PreparedCase {
    text : string
    prepared : string
    frames_after_eos : int
}

struct private TokFixture {
    language : string
    revision : string
    rows : array<TokRow>
    chunks : array<ChunkCase>
    probes : array<TokProbe>
    prepared : array<PreparedCase>   //! the terminal-punctuation and replacement rules on short texts
}

def private load_tokens_fixture(path : string = tokens_fixture_path()) : TokFixture {
    var fx = TokFixture()
    if (!load_json_file(path, fx)) {
        panic("pocket tokens fixture missing: {path}")
    }
    return <- fx
}

def private ids_text(a : array<int64>) : string => join(a, " ")

[test(description = "The Pocket unigram tokenizer encodes all 200 prepared corpus sentences and the byte-fallback probes id for id with the reference package and decodes them back, never encodes typed control text to EOS, and panics on an out-of-vocab unk id")]
def test_pocket_tokenizer(t : T?) {
    let path = gguf_path()
    if (!model_available(t, path)) {
        return
    }
    var inscope tk <- load_tokenizer_gguf(path)
    var unk_id = 0l
    var eos_id = 2l
    var byte_fallback = true
    var inscope reserved : array<int64>
    let f = fopen(path, "rb")
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        t |> equal(gguf_str(m, bytes, "tokenizer.ggml.model"), "t5", "the GGUF names a unigram SentencePiece model")
        unk_id = gguf_int(m, bytes, "tokenizer.ggml.unknown_token_id")
        eos_id = gguf_int(m, bytes, "tokenizer.ggml.eos_token_id")
        byte_fallback = gguf_int(m, bytes, "tokenizer.ggml.byte_fallback") != 0l
        reserved |> push(unk_id)
        reserved |> push(gguf_int(m, bytes, "tokenizer.ggml.bos_token_id"))
        reserved |> push(eos_id)
        reserved |> push(gguf_int(m, bytes, "tokenizer.ggml.padding_token_id"))
    }
    fclose(f)
    t |> equal(length(tk.vocab), 4000, "the 4000-piece vocabulary")
    t |> success(tk.add_space_prefix, "the dummy-space prefix is on")
    t |> equal(tk.max_token_length, 7, "the longest piece in bytes, its three-byte space marker read as one space")
    var inscope fx <- load_tokens_fixture()
    t |> equal(length(fx.rows), 200, "the 200-sentence corpus, one row each")
    // every corpus sentence, prepared as the package prepares it, tokenizes id for id
    var bad = 0
    for (r in fx.rows) {
        var inscope ours <- unigram_encode(tk, r.prepared, unk_id, byte_fallback, reserved)
        if (!ids_equal(ours, r.ids)) {
            bad++
            if (bad <= 3) {
                to_log(LOG_ERROR, "pocket tokens {r.id}: ours [{ids_text(ours)}] reference [{ids_text(r.ids)}]\n")
            }
        }
    }
    t |> equal(bad, 0, "sentences whose ids differ from the reference, of {length(fx.rows)}")
    // the probes: byte fallback on an emoji and a Cyrillic capital, whitespace runs, tabs and newlines
    for (p in fx.probes) {
        var inscope ours <- unigram_encode(tk, p.text, unk_id, byte_fallback, reserved)
        t |> success(ids_equal(ours, p.ids), "'{p.text}': ours [{ids_text(ours)}] reference [{ids_text(p.ids)}]")
    }
    // decode returns the text the ids came from
    var bad_decode = 0
    for (r in fx.rows) {
        if (spm_decode_ids(tk, r.ids) != r.prepared) {
            bad_decode++
        }
    }
    t |> equal(bad_decode, 0, "sentences whose ids do not decode back to the prepared text")
    for (p in fx.probes) {
        t |> equal(spm_decode_ids(tk, p.ids), p.text, "'{p.text}' decodes back")
    }
    var inscope none <- unigram_encode(tk, "", unk_id, byte_fallback, reserved)
    t |> equal(length(none), 0, "an empty text has no tokens")
    // a control piece typed into the text is its bytes, never the control id (the reference keeps
    // control pieces out of its trie); the unreserved encode is the control that shows the id would win
    var inscope typed <- unigram_encode(tk, "</s>", unk_id, byte_fallback, reserved)
    t |> success(find_index(typed, eos_id) < 0, "'</s>' in text never encodes to the EOS id: [{ids_text(typed)}]")
    t |> equal(spm_decode_ids(tk, typed), "</s>", "and decodes back to the text")
    var inscope no_reserve : array<int64>
    var inscope unguarded <- unigram_encode(tk, "</s>", unk_id, byte_fallback, no_reserve)
    t |> success(find_index(unguarded, eos_id) >= 0, "without the reserved set the score-0 control piece wins: [{ids_text(unguarded)}]")
    // an encode with no unknown piece is refused, not fed -1
    var tripped = false
    try {
        var inscope bad_ids <- unigram_encode(tk, "hello", -1l, byte_fallback, reserved)
    } recover {
        tripped = true
    }
    t |> success(tripped, "unigram_encode panics on an unknown id outside the vocabulary")
}

// the reference's own text preparation, row by row: the oracle prepared every corpus sentence
// (`prepared`, `frames_after_eos`) and ours must land the same string and the same tail
def private test_prepare_pocket_text(t : T?; m : PocketModel) {
    var inscope fx <- load_tokens_fixture()
    var inscope corpus <- load_tts_corpus()
    var inscope by_id <- {for (row in corpus); row.id => row.text}
    var bad = 0
    var checked = 0
    for (r in fx.rows) {
        let text = by_id?[r.id] ?? ""
        continue if (empty(text))
        checked++
        let p = prepare_pocket_text(m, text)
        if (p.prepared != r.prepared || p.frames_after_eos + 2 != r.frames_after_eos) {
            bad++
            if (bad <= 3) {
                to_log(LOG_ERROR, "pocket prepare {r.id}: ours '{p.prepared}' +{p.frames_after_eos + 2} reference '{r.prepared}' +{r.frames_after_eos}\n")
            }
        }
    }
    t |> equal(checked, 200, "every fixture row found its corpus sentence")
    t |> equal(bad, 0, "sentences whose preparation differs from the reference's")
    prepared_probes(t, m, fx, "english_2026-04")
    t |> equal(prepare_pocket_text(m, "spero che ti piacerò").prepared, "Spero che ti piacerò.", "an accented final letter takes the period")   // nolint:STYLE039 - the accent is the case
    t |> equal(prepare_pocket_text(m, "Hello there,").prepared, "Hello there.", "a trailing weak mark becomes the period")
    t |> equal(prepare_pocket_text(m, "Hello there?").prepared, "Hello there?", "a trailing sentence mark is left as it is")
    // the word count folds whitespace runs and tabs, as the reference's split() does
    t |> equal(prepare_pocket_text(m, "One two three   four.").frames_after_eos, 3, "four words: the short-text tail")
    t |> equal(prepare_pocket_text(m, "One\ttwo three four five.").frames_after_eos, 1, "five words across a tab: the long-text tail")
    // an empty text is refused, as the reference refuses it; the chunker answers no chunks
    var tripped = false
    try {
        let p = prepare_pocket_text(m, "   ")
    } recover {
        tripped = true
    }
    t |> success(tripped, "prepare_pocket_text panics on a blank text")
    var inscope none <- pocket_chunks(m, "  \n ")
    t |> equal(length(none), 0, "a blank text has no chunks")
}

//! the fixture's short texts through the preparation rules: a terminal mark after a closer, a trailing dash, a sentence end before a comma, the file's replacements
def private prepared_probes(t : T?; m : PocketModel; fx : TokFixture; tag : string) {
    t |> success(!empty(fx.prepared), "{tag}: the fixture carries prepared probes")
    for (p in fx.prepared) {
        let ours = prepare_pocket_text(m, p.text)
        t |> equal(ours.prepared, p.prepared, "{tag}: '{p.text}' prepares as the reference does")
        t |> equal(ours.frames_after_eos + 2, p.frames_after_eos, "{tag}: '{p.text}' keeps the reference's frames after EOS")
    }
}

//! the chunker over the fixture's multi-sentence texts, through the facade
def private chunk_probes(t : T?; m : TtsModel; fx : TokFixture; tag : string) {
    for (cc in fx.chunks) {
        var inscope ours <- tts_chunks(m, cc.text)
        var same = length(ours) == length(cc.chunks)
        if (same) {
            for (a, b in ours, cc.chunks) {
                same = same && a == b
            }
        }
        if (!same) {
            to_log(LOG_ERROR, "pocket {tag} chunks differ for '{slice(cc.text, 0, 60)}...': ours {ours} reference {cc.chunks}\n")
        }
        t |> success(same, "{tag}: chunks of a {length(cc.chunks)}-chunk text match the reference")
    }
}

// ===== the parity rail against harness/pocket_oracle.py =====

def private oracle_dir() : string => path_join(models_dir(), "tts_oracle/pocket_english_2026-04")

struct private PocketCase {
    file : string
    id : string
    text : string
    prepared : string
    voice : string
    seed : int
    n_tokens : int
    n_frames : int
    eos_frame : int
    n_samples : int
    voice_frames : int
    stages : bool
}

struct private PocketManifest {
    size : string
    revision : string
    seed_base : int
    temp : float
    cases : array<PocketCase>
}

//! The oracle manifest under `dir_path`; `cases` empty when the directory is not stocked.
def private load_manifest(dir_path : string = oracle_dir()) : PocketManifest {
    var m = PocketManifest()
    load_json_manifest(dir_path, m)
    return <- m
}

//! The English oracle's manifest; where its dumps are not stocked, a loud skip and no cases.
def private stocked_manifest(t : T?; odir : string = oracle_dir(); tag : string = "") : PocketManifest {
    var inscope man <- load_manifest(odir)
    if (empty(man.cases)) {
        t |> skip(empty(tag) ? "no oracle dumps under {odir}" : "{tag}: no oracle dumps under {odir}")
    }
    return <- man
}

//! The Pocket serving lane a cell pins.
enum private PocketLane {
    f32
    q8
}

//! `body` on a set-up job queue with the GPU knobs put back after and the Pocket lane pinned to `lane`, the pin reset after.
def private pocket_lane_cell(lane : PocketLane; body : block<() : void>) {
    with_gpu_cell() {
        defer() {
            reset_pocket_q8()
        }
        set_pocket_q8(lane == PocketLane.q8)
        invoke(body)
    }
}

let CODEC_BAR = 2.0e-3    // the codec chain: eleven convs and a transformer of f32 GEMMs in a different order
let ENCODER_BAR = 2.0e-3
let FRAME_BAR = 5.0e-3    // one frame teacher-forced: six transformer layers and the head
let TRIM_BAR = 1.0e-6   //! the prompt trim against the oracle's trimmed clip: the same fade, in float

//! one voice clip of a dump against the oracle's records of it: the prompt trim, the codec encoder over the trimmed clip, the voice state's K/V rows
def private voice_prompt_cells(t : T?; m : PocketModel; var dump : table<string; TtsDumpTensor>; voice_frames : int; var sc : PocketScratch; tag : string) {
    var inscope clip : array<float>
    pocket_prompt_pcm(m, dump["voice_pcm"].f, clip)
    t |> equal(long_length(clip), long_length(dump["voice_pcm_trimmed"].f), "{tag}: the trimmed clip's length")
    bar_diff(t, "{tag} prompt trim", clip, dump["voice_pcm_trimmed"].f, TRIM_BAR, BarMetric.absolute)
    // the input-side control: a clip with one kept sample moved trims to a clip outside the bar
    var inscope moved := dump["voice_pcm"].f
    moved[long_length(clip) / 2l] += 0.25
    var inscope moved_clip : array<float>
    pocket_prompt_pcm(m, moved, moved_clip)
    var off = 0
    for (a, b in moved_clip, dump["voice_pcm_trimmed"].f) {
        off += abs(a - b) > TRIM_BAR ? 1 : 0
    }
    t |> success(off > 0, "{tag} control: the trim of a clip with one sample moved is outside the bar ({off} samples)")
    var inscope lat : array<float>
    let frames = int(pocket_encode_latents(m, clip, sc, lat))
    t |> equal(frames, voice_frames, "{tag}: the trimmed clip's latent frame count")
    bar_diff(t, "{tag} codec encode", lat, dump["voice_latents"].f, ENCODER_BAR, BarMetric.of_peak)
    var inscope vs <- pocket_voice_state(m, dump["voice_pcm"].f, sc)
    t |> equal(int(vs.len), voice_frames + 1, "{tag}: the prompt is the BOS row plus the frames")
    for (l in range(length(vs.caches))) {
        let name = "kv_voice_L{l}"
        continue if (!key_exists(dump, name))
        var inscope ours <- cache_rows(vs.caches[l], vs.len)
        bar_diff(t, "{tag} voice kv layer {l}", ours, dump[name].f, FRAME_BAR, BarMetric.of_peak)
    }
}

def test_pocket_parity(t : T?; m : PocketModel) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    pocket_lane_cell(PocketLane.f32) {
        with_cpu_home_() {
            var inscope sc = PocketScratch()
            t |> success(!m.q8, "the reference lane serves f32")
            t |> equal(m.lang, "en", "the English model reports en")
            t |> equal(m.default_voice, "alba")
            t |> equal(m.frame_samples, 1920l, "samples per latent frame")
            var voiced = 0
            for (c in man.cases) {
                continue if (!c.stages)
                var inscope dump <- load_tts_dump(path_join(oracle_dir(), c.file))
                let tag = "{c.id} {c.voice}"
                // the codec decoder over the oracle's own latents, one shot
                var inscope wave : array<float>
                pocket_decode_latents(m, dump["latent"].f, int64(c.n_frames), sc, wave)
                bar_diff(t, "{tag} codec decode", wave, dump["waveform_oneshot"].f, CODEC_BAR, BarMetric.of_peak)
                if (voiced < 2) {
                    voice_prompt_cells(t, m, dump, c.voice_frames, sc, tag)
                    voiced++
                }
            }
        }
    }
}

// every frame's x1 from the head alone, over the oracle's conditioning rows and noise draws
def private head_over_frames(m : PocketModel; var sc : PocketScratch; conds, x0 : array<float>; frames : int64) : array<float> {
    let d = m.cond_dim
    let ld = m.latent_dim
    var inscope out : array<float>
    out |> resize(frames * ld)
    var inscope x1 : array<float>
    for (f in range64(frames)) {
        var inscope crow <- copy_span(conds, f * d, d)
        var inscope nrow <- copy_span(x0, f * ld, ld)
        pocket_head(m, crow, nrow, sc, x1)
        for (j in range64(ld)) {
            out[f * ld + j] = x1[j]
        }
    }
    return <- out
}

// the rows of the codec chain's ping-pong scratch, the window's working set
def private codec_scratch_bytes(sc : PocketScratch) : int64 =>
    (long_capacity(sc.ca) + long_capacity(sc.cb) + long_capacity(sc.cc) + long_capacity(sc.cpad) + long_capacity(sc.cs) + long_capacity(sc.ct)) * 4l

let STREAM_BAR = 1.0e-5   // absolute, on a waveform or a latent frame: float noise of the same sums in another batching

//! the codec stream (ARCHITECTURE_POCKET.md#pocket-codec-stream): a chunk decoded and a clip encoded a
//! window of frames per step give the whole run's output on the f32 lane, one frame per step
//! included, with the activations scaling with the window
def private test_pocket_codec_stream(t : T?; m : PocketModel) {
    var inscope man <- load_manifest()
    var picked = -1
    for (i, c in iter_range(man.cases), man.cases) {
        if (c.stages && picked < 0) {
            picked = i
        }
    }
    if (picked < 0) {
        t |> skip("no oracle dump with stages under {oracle_dir()}")
        return
    }
    let c & = unsafe(man.cases[picked])
    pocket_lane_cell(PocketLane.f32) {
        let window_found = pocket_codec_window()
        defer() {
            set_pocket_codec_window(window_found)
        }
        with_cpu_home_() {
            var inscope dump <- load_tts_dump(path_join(oracle_dir(), c.file))
            let frames = int64(c.n_frames)
            set_pocket_codec_window(0l)
            var inscope whole = PocketScratch()
            var inscope ref_wave : array<float>
            pocket_decode_latents(m, dump["latent"].f, frames, whole, ref_wave)
            var inscope ref_lat : array<float>
            let ref_frames = pocket_encode_latents(m, dump["voice_pcm"].f, whole, ref_lat)
            let whole_bytes = codec_scratch_bytes(whole)
            t |> equal(long_length(ref_wave), frames * m.frame_samples, "the whole run decodes frames * frame_samples samples")
            for (w in [1l, POCKET_CODEC_WINDOW_DEFAULT]) {
                set_pocket_codec_window(w)
                var inscope sc = PocketScratch()
                var inscope wave : array<float>
                pocket_decode_latents(m, dump["latent"].f, frames, sc, wave)
                bar_diff(t, "{c.id} decode, window {w}", wave, ref_wave, STREAM_BAR, BarMetric.absolute)
                var inscope lat : array<float>
                let lframes = pocket_encode_latents(m, dump["voice_pcm"].f, sc, lat)
                t |> equal(lframes, ref_frames, "window {w}: the clip's frame count")
                bar_diff(t, "{c.id} encode, window {w}", lat, ref_lat, STREAM_BAR, BarMetric.absolute)
                let bytes = codec_scratch_bytes(sc)
                to_log(LOG_INFO, "pocket codec scratch: window {w} {bytes} bytes, whole run {whole_bytes}\n")
                if (frames > 4l * w) {
                    t |> success(bytes * 2l < whole_bytes, "window {w}: the codec scratch is under half the whole run's ({bytes} against {whole_bytes})")
                }
                // the release: every carried buffer gone, and the next run grows them back to the same output
                pocket_release_scratch(sc)
                t |> equal(codec_scratch_bytes(sc), 0l, "window {w}: the released carrier holds no codec rows")
                t |> equal(long_capacity(sc.qkv) + long_capacity(sc.h), 0l, "window {w}: the released carrier holds no transformer rows")
                var inscope again : array<float>
                pocket_decode_latents(m, dump["latent"].f, frames, sc, again)
                bar_diff(t, "{c.id} decode after the release, window {w}", again, ref_wave, STREAM_BAR, BarMetric.absolute)
            }
            // a voice's caches reserve the rows a chunk of the budget can take, not a flat slack
            var inscope vs <- pocket_voice_state(m, dump["voice_pcm"].f, whole)
            let budget = int64(POCKET_MAX_TOKENS) + pocket_max_frames(int64(POCKET_MAX_TOKENS)) + 1l
            t |> equal(vs.caches[0].cap, vs.len + budget, "the voice's caches hold the clip plus one chunk of the budget ({vs.len} + {budget} rows)")
        }
    }
}

[cold_path]
def private test_pocket_frames(t : T?; m : PocketModel) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    pocket_lane_cell(PocketLane.f32) {
        with_cpu_home_() {
            var inscope sc = PocketScratch()
            var done = 0
            for (c in man.cases) {
                continue if (!c.stages || c.voice != "alba")
                let tag = "{c.id} {c.voice}"
                var inscope k <- forced_case(m, c, man, sc)
                t |> equal(length(k.ids), c.n_tokens, "{tag}: token count")
                // teacher-forced: the oracle's noise and the oracle's frames fed back, so every frame
                // is one backbone step and one head step away from the reference
                let frames = forced_frames(m, k, k.x0, k.x1, sc)
                t |> equal(int(frames), c.n_frames, "{tag}: frame count under teacher forcing")
                var inscope rows <- frame_rows(m, sc, frames)
                // the head alone, fed the oracle's own conditioning and noise: the seam between the two
                var inscope head_x1 <- head_over_frames(m, sc, k.dump["cond"].f, k.x0, frames)
                bar_diff(t, "{tag} flow head on the oracle's conditioning", head_x1, k.x1, FRAME_BAR, BarMetric.of_peak)
                bar_diff(t, "{tag} backbone conditioning (teacher-forced)", rows.conds, k.dump["cond"].f, FRAME_BAR, BarMetric.of_peak)
                bar_diff(t, "{tag} eos logits (teacher-forced)", rows.eos, k.dump["eos_logit"].f, FRAME_BAR, BarMetric.of_peak)
                bar_diff(t, "{tag} latents (teacher-forced)", rows.lat, k.dump["latent"].f, FRAME_BAR, BarMetric.of_peak)
                bar_diff(t, "{tag} waveform (teacher-forced)", sc.wave, k.dump["waveform"].f, CODEC_BAR * 4.0, BarMetric.of_peak)
                to_log(LOG_INFO, "pocket {tag}: {timings_line(k.tm, m.sample_rate)}\n")
                // free-running on the oracle's noise: the frames drift as the errors feed back; logged
                var inscope none : array<float>
                let free = pocket_synthesize(m, k.ids, k.vs, man.temp, k.fae, k.x0, none, k.tm, sc)
                to_log(LOG_INFO, "pocket {tag}: free run {free} frames against the oracle's {c.n_frames}, {timings_line(k.tm, m.sample_rate)}\n")
                done++
                break if (done >= 2)
            }
            t |> success(done > 0, "at least one stage case ran")
        }
    }
}


//! The codec seat on the Metal tower against the CPU chain over the oracle's latents, on the f32
//! lane: the CPU turn's leg on the CPU image kept, then the served leg within GPU_CODEC_BAR with
//! the bar's control and the compare's control, one tower encode a call.
def test_pocket_codec_metal(t : T?; m : PocketModel; var kept : PocketCpuKept) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
        pocket_lane_cell(PocketLane.f32) {
            var inscope sc = PocketScratch()
            var done = 0
            for (c in man.cases) {
                continue if (!c.stages)
                var inscope dump <- load_tts_dump(path_join(oracle_dir(), c.file))
                let frames = int64(c.n_frames)
                let tag = "{c.id} {c.voice}"
                return if (!codec_served_leg(t, m, tag, dump["latent"].f, frames, GPU_CODEC_BAR, sc, kept))
                done++
                break if (done >= 2)
            }
            t |> success(done > 0, "at least one stage case ran")
        }
    } else {
        t |> skip("no GPU module in this build")
    }
}

//! The codec seat on the served planes of the q8 and kq files against each file's own CPU chain
//! over the oracle's latents, within GPU_CODEC_SERVED_BAR with the bar's one-sample control, one
//! hook call served and one encode a call.
def test_pocket_codec_metal_served(t : T?; m : PocketModel; file : string; var kept : PocketCpuKept) {
    pocket_served_leg(t) $(man : PocketManifest; var sc : PocketScratch) {
        for (c in man.cases) {
            continue if (!c.stages)
            var inscope dump <- load_tts_dump(path_join(oracle_dir(), c.file))
            codec_served_leg(t, m, "{c.id} {file} served", dump["latent"].f, int64(c.n_frames), GPU_CODEC_SERVED_BAR, sc, kept)
            return
        }
    }
}

//! a served cell's leg: `leg` on the English oracle's manifest and a scratch of its own, on a set-up job queue with the GPU
//! knobs put back after and no lane pinned; a skip where the dumps are not stocked or the build carries no GPU home
def private pocket_served_leg(t : T?; leg : block<(man : PocketManifest; var sc : PocketScratch) : void>) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
        with_gpu_cell() {
            reset_pocket_q8()
            var inscope sc = PocketScratch()
            invoke(leg, man, sc)
        }
    } else {
        t |> skip("no GPU module in this build")
    }
}

//! the prompt seat's K/V rows on the served planes of a published file against the file's own CPU chain
def private test_pocket_prompt_served(t : T?; m : PocketModel; file : string; var kept : PocketCpuKept) {
    pocket_served_leg(t) $(man : PocketManifest; var sc : PocketScratch) {
        for (c in man.cases) {
            continue if (!c.stages || c.voice != "alba")
            let tag = "{c.id} {c.voice} {file} prompt served"
            var inscope k <- turn_case(t, m, c, man, sc, kept, tag)
            prompt_seat_leg(t, m, k, tag, GPU_PROMPT_SERVED_BAR, sc, kept)
            return
        }
    }
}

//! the served cells of `m`, a form of the published file `file` (the q8 file, the kq file): the codec seat and its windows,
//! the encoder and voice seats, the frames seat, the prompt seat and the stored members on its served planes - on the CPU
//! turn (`kept`, the CPU image) the CPU legs of the cells that compare against them, kept for the device turn
[cold_path]
def private pocket_served_cells(t : T?; m : PocketModel; file : string; var kept : PocketCpuKept) {
    let turn = kept.device ? "" : ", the CPU turn"
    unsafe {
        t |> run("test_pocket_codec_metal_served: {file}{turn}") @capture(& m, & kept)(t : T ?) {
            test_pocket_codec_metal_served(t, m, file, kept)
        }
        t |> run("test_pocket_codec_windows: {file}{turn}") @capture(& m, & kept)(t : T ?) {
            test_pocket_codec_windows(t, m, file, kept)
        }
        t |> run("test_pocket_voice_seats: {file}{turn}") @capture(& m, & kept)(t : T ?) {
            test_pocket_voice_seats(t, m, file, kept)
        }
        if (kept.device) {
            t |> run("test_pocket_stored_members: {file}") @capture(& m)(t : T ?) {
                test_pocket_stored_members(t, m, file)
            }
        }
        t |> run("test_pocket_frames_metal_served: {file}{turn}") @capture(& m, & kept)(t : T ?) {
            test_pocket_frames_metal_served(t, m, file, kept)
        }
        t |> run("test_pocket_prompt_gpu: {file}, the served planes{turn}") @capture(& m, & kept)(t : T ?) {
            test_pocket_prompt_served(t, m, file, kept)
        }
    }
}

//! The codec seat over `latents` through `seat_leg`, the x3-scaled latents the compare's control: the CPU turn keeps its
//! CPU leg's samples in `kept`, the device turn compares against them
def private codec_served_leg(t : T?; m : PocketModel; tag : string; latents : array<float>; frames : int64; bar : float; var sc : PocketScratch;
                             var kept : PocketCpuKept) : bool {
    let key = "{tag} codec"
    var inscope cpu <- kept_rows(t, kept, key)
    return false if (kept.device && empty(cpu))
    let held = seat_leg(t, TtsFamily.pocket, tag, "codec", bar, cpu, !kept.device) $(leg : TowerLeg; var out : array<float>) {
        if (leg == TowerLeg.poisoned) {
            var inscope lat_x <- scaled_copy(latents, 3.0)
            pocket_decode_latents(m, lat_x, frames, sc, out)
        } else {
            pocket_decode_latents(m, latents, frames, sc, out)
        }
    }
    if (!kept.device) {
        kept.rows[key] <- cpu
    }
    return held
}

//! `frames` latent frames tiled from an oracle case's own
def private tiled_latents(src : array<float>; frames, ld : int64) : array<float> {
    let have = long_length(src) / ld
    return <- [for (i in range64(frames * ld)); src[((i / ld) % have) * ld + i % ld]]
}

//! The codec seat's windows on the served planes of `file`, `m` its native form: a 40-frame call
//! in one, ten and five windows bit for bit (another call the control), a no-frame window held
//! at one, and a 600-frame call within GPU_CODEC_SERVED_BAR of the file's own CPU chain.
def private test_pocket_codec_windows(t : T?; m : PocketModel; file : string; var kept : PocketCpuKept) {
    pocket_served_leg(t) $(man : PocketManifest; var sc : PocketScratch) {
        for (c in man.cases) {
            continue if (!c.stages)
            var inscope dump <- load_tts_dump(path_join(oracle_dir(), c.file))
            var inscope lat <- tiled_latents(dump["latent"].f, 600l, m.latent_dim)
            let tag = "{c.id} {file}"
            if (!kept.device) {
                codec_served_leg(t, m, "{tag} 600 frames", lat, 600l, GPU_CODEC_SERVED_BAR, sc, kept)
                return
            }
            let c0 = pocket_gpu_stats("codec")
            let was = set_tts_codec_window_(64l)
            let w0 = tts_codec_windows_()
            var inscope whole : array<float>
            pocket_decode_latents(m, lat, 40l, sc, whole)
            let one = tts_codec_windows_() - w0
            var inscope other : array<float>
            pocket_decode_latents(m, lat, 41l, sc, other)
            var inscope windows : array<int64>
            var inscope off : array<int>
            for (w in [4l, 9l]) {
                set_tts_codec_window_(w)
                let w1 = tts_codec_windows_()
                var inscope got : array<float>
                pocket_decode_latents(m, lat, 40l, sc, got)
                windows |> push(tts_codec_windows_() - w1)
                off |> push(mismatch_exact(got, whole))
            }
            set_tts_codec_window_(0l)
            let floor = set_tts_codec_window_(was)
            let c1 = pocket_gpu_stats("codec")
            return if (c1.served - c0.served != 4 && !tower_served(t, tag, "{gpu_declines()}"))
            t |> equal(floor, 1l, "{tag}: a window of no frames is held at one")
            t |> success(all_finite(whole) && all_finite(other), "{tag}: the one-window call and the 41-frame call are finite")
            t |> equal(one, 1l, "{tag}: a 40-frame call under a 64-frame window decodes in one window")
            t |> equal(windows[0], 10l, "{tag}: a 40-frame call at a 4-frame window decodes in ten windows")
            t |> equal(windows[1], 5l, "{tag}: a 40-frame call at a 9-frame window decodes in five windows")
            to_log(LOG_INFO, "{tag}: samples off the one-window call's - {off[0]} at a 4-frame window, {off[1]} at a 9-frame window, {mismatch_exact(other, whole)} for a 41-frame call\n")
            t |> equal(off[0], 0, "{tag}: a 40-frame call in windows of 4 frames is the one-window call's samples bit for bit")
            t |> equal(off[1], 0, "{tag}: a 40-frame call in windows of 9 frames is the one-window call's samples bit for bit")
            t |> success(mismatch_exact(other, whole) != 0, "{tag}: a 41-frame call's samples are another call's (the equality's control)")
            codec_served_leg(t, m, "{tag} 600 frames", lat, 600l, GPU_CODEC_SERVED_BAR, sc, kept)
            return
        }
    }
}

typedef PromptRows = tuple<k : array<float>; v : array<float>>

//! every layer's K and V rows [r0, r1) of a voice state, each layer's rows after the one before: [0, vs.len) the voice's
//! own, [vs.len, vs.len + n) the rows a prompt of n tokens left
def private kv_rows(vs : PocketVoiceState; r0, r1 : int64) : PromptRows {
    var r : PromptRows
    let per = (r1 - r0) * vs.caches[0].heads * vs.caches[0].dh
    r.k |> resize(per * long_length(vs.caches))
    r.v |> resize(per * long_length(vs.caches))
    unsafe {
        for (li, kc in iter_range(vs.caches), vs.caches) {
            kv_cache_read_rows(kc, r0, r1, 0l, addr(r.k[int64(li) * per]), addr(r.v[int64(li) * per]))
        }
    }
    return <- r
}

let private GPU_ENCODE_SERVED_BAR = 3e-2   //! the encoder seat's latents against the file's own CPU encoder on the served planes, the CPU's Q8_0 activations the whole of the gap
let private GPU_VOICE_SERVED_BAR = 8e-2    //! the voice seat's keys and values against the CPU backbone pass on the served planes, the same cause

//! the latent frames one pass of the encoder seat takes: the driver's private window, pinned here by value
let private POCKET_ENC_WINDOW = 8l

//! The home's dense dispatches over widened rows across the legs of `tag`, a clip of `frames` latent frames: none with
//! the tower off (the count's control); on the encoder seat one a window for its first conv, a single input channel
//! wide and so off the 8 lattice of the half member's gather, and none for any other leaf; none on the voice seat.
def private voice_seats_widened(t : T?; tag : string; m : PocketModel;
                                frames, widened_off, widened_enc, widened_voice : int64) {
    let windows = (frames + POCKET_ENC_WINDOW - 1l) / POCKET_ENC_WINDOW
    let first = conv_off_lattice(m.mimi.enc_in) ? 1l : 0l
    t |> equal(widened_off, 0l, "{tag}: the tower off, no dispatch over widened rows is counted "
        + "(the count's control)")
    t |> equal(widened_enc, windows * first, "{tag}: the encoder seat's dispatches over widened rows are "
        + "its first conv's alone ({m.mimi.enc_in.cin} input channel(s)), one a window of "
        + "{POCKET_ENC_WINDOW} frames over {frames} frames - no transformer matrix or lattice "
        + "conv the file stores was widened")
    t |> equal(widened_voice, 0l, "{tag}: the voice seat dispatches over no widened rows")
}

//! The encoder and voice seats on the served planes of `file` vs the file's CPU encoder and backbone
//! pass over an oracle clip: the CPU turn (`kept`, the CPU image) asks both seats on the CPU home,
//! neither serving, and keeps its latents and voice rows; the device turn serves each once, the
//! reversed clip outside both bars; a file that carries no encoder skips.
def private test_pocket_voice_seats(t : T?; m : PocketModel; file : string; var kept : PocketCpuKept) {
    pocket_served_leg(t) $(man : PocketManifest; var sc : PocketScratch) {
        if (!m.cloning) {
            t |> skip("{file} carries no encoder")
            return
        }
        for (c in man.cases) {
            continue if (!c.stages)
            var inscope dump <- load_tts_dump(path_join(oracle_dir(), c.file))
            let tag = "{c.id} {file}"
            if (!kept.device) {
                voice_seats_cpu_leg(t, m, tag, dump["voice_pcm"].f, sc, kept)
                return
            }
            var inscope lat_c <- kept_rows(t, kept, "{tag} encoded")
            var inscope kc_k <- kept_rows(t, kept, "{tag} voice keys")
            var inscope kc_v <- kept_rows(t, kept, "{tag} voice values")
            let fc = kept.counts?["{tag} encoded"] ?? -1l
            let widened_off = kept.counts?["{tag} widened"] ?? -1l
            return if (empty(lat_c) || empty(kc_k) || fc < 0l)
            var inscope lat_g, lat_x : array<float>
            let e1 = pocket_encode_gpu_stats()
            let v1 = pocket_voice_gpu_stats()
            let w1 = gpu_widened()
            let fg = pocket_encode_latents(m, dump["voice_pcm"].f, sc, lat_g)
            let w2 = gpu_widened()
            var inscope vs_g <- voice_state_from_latents(m, lat_c, fc, sc)
            let w3 = gpu_widened()
            let e2 = pocket_encode_gpu_stats()
            let v2 = pocket_voice_gpu_stats()
            return if ((e2.served - e1.served != 1 || v2.served - v1.served != 1) && !tower_served(t, tag, "{gpu_declines()}"))
            t |> equal(fg, fc, "{tag}: the encoder seat's frame count")
            voice_seats_widened(t, tag, m, fg, widened_off, w2 - w1, w3 - w2)
            let de = rel_l2(lat_g, lat_c)
            var inscope kg <- kv_rows(vs_g, 0l, vs_g.len)
            let dk = rel_l2(kg.k, kc_k)
            let dv = rel_l2(kg.v, kc_v)
            to_log(LOG_INFO, "pocket {tag}: encoder latents rel-l2 {de} over {fc} frames (bar {GPU_ENCODE_SERVED_BAR}); voice keys {dk} values {dv} over {vs_g.len} rows x {length(vs_g.caches)} layers (bar {GPU_VOICE_SERVED_BAR})\n")
            t |> success(de <= GPU_ENCODE_SERVED_BAR, "{tag}: the encoder seat's latents within {GPU_ENCODE_SERVED_BAR} (rel-l2 {de})")
            t |> success(dk <= GPU_VOICE_SERVED_BAR && dv <= GPU_VOICE_SERVED_BAR, "{tag}: the voice seat's keys and values within {GPU_VOICE_SERVED_BAR} (rel-l2 {dk} / {dv})")
            let pn = long_length(dump["voice_pcm"].f)
            var inscope pcm_x <- [for (i in range64(pn)); dump["voice_pcm"].f[pn - 1l - i]]
            pocket_encode_latents(m, pcm_x, sc, lat_x)
            let xe = rel_l2(lat_x, lat_c)
            t |> success(xe > GPU_ENCODE_SERVED_BAR, "{tag}: the clip reversed reds the encoder's bar (rel-l2 {xe}, the compare's control)")
            var inscope vs_x <- voice_state_from_latents(m, lat_x, fc, sc)
            var inscope kx <- kv_rows(vs_x, 0l, vs_x.len)
            let xk = rel_l2(kx.k, kc_k)
            let xv = rel_l2(kx.v, kc_v)
            t |> success(xk > GPU_VOICE_SERVED_BAR && xv > GPU_VOICE_SERVED_BAR, "{tag}: the reversed clip's voice reds the voice bar (rel-l2 {xk} / {xv}, the compare's control)")
            return
        }
    }
}

//! the voice seats' CPU turn on `m`, the CPU image: the clip's encode and the voice pass on the CPU home, each seat asked and
//! neither serving, the latents, the voice rows, the frame count and the widened count kept under `tag`
def private voice_seats_cpu_leg(t : T?; m : PocketModel; tag : string; pcm : array<float>; var sc : PocketScratch; var kept : PocketCpuKept) {
    var inscope lat_c : array<float>
    let e0 = pocket_encode_gpu_stats()
    let v0 = pocket_voice_gpu_stats()
    let w0 = gpu_widened()
    let fc = cpu_flavor_value() $ {
        return pocket_encode_latents(m, pcm, sc, lat_c)
    }
    var inscope vs_c <- cpu_flavor_value() $ {
        return <- voice_state_from_latents(m, lat_c, fc, sc)
    }
    let e1 = pocket_encode_gpu_stats()
    let v1 = pocket_voice_gpu_stats()
    t |> success(e1.calls > e0.calls && v1.calls > v0.calls, "{tag}: every home registers the encoder and voice seats, each asked on the CPU home")
    t |> success(e1.served == e0.served && v1.served == v0.served, "{tag}: on the CPU home, neither seat serves")
    var inscope kc <- kv_rows(vs_c, 0l, vs_c.len)
    kept.counts["{tag} encoded"] = fc
    kept.counts["{tag} widened"] = gpu_widened() - w0
    kept.rows["{tag} encoded"] <- lat_c
    kept.rows["{tag} voice keys"] <- kc.k
    kept.rows["{tag} voice values"] <- kc.v
}

//! One oracle case set up for teacher forcing: its dump, token ids and voice state, the oracle's noise (`x0`) and
//! frames (`x1`), and what the frame loop reads beside them.
struct private ForcedCase {
    dump : table<string; TtsDumpTensor>
    ids : array<int64>
    vs : PocketVoiceState
    x0 : array<float>
    x1 : array<float>
    temp : float
    fae : int
    seed : uint64
    tm : TtsTimings
}

def private forced_case(m : PocketModel; c : PocketCase; man : PocketManifest; var sc : PocketScratch; odir : string = oracle_dir()) : ForcedCase {
    var inscope k = ForcedCase(temp = man.temp, fae = c.n_frames - c.eos_frame, seed = uint64(c.seed))
    k.dump <- load_tts_dump(path_join(odir, c.file))
    k.ids <- pocket_text_ids(m, c.prepared)
    k.vs <- pocket_voice_state(m, k.dump["voice_pcm"].f, sc)
    k.x0 := k.dump["x0"].f
    k.x1 := k.dump["x1"].f
    return <- k
}

//! What a cell's CPU turn keeps for its device turn, by the leg's tag: each case's inputs built on the CPU image and the CPU
//! chain's rows, counts and generator ends over them. `device` names the turn: a cell runs its CPU legs on the CPU image's
//! turn and its seats on the device image's, against what the CPU turn kept
struct private PocketCpuKept {
    device : bool
    cases : table<string; ForcedCase>
    rows : table<string; array<float>>
    counts : table<string; int64>
    rngs : table<string; TtsRng>
}

//! the rows the CPU turn kept under `key`, moved out on the device turn; empty on the CPU turn, and a red where it kept none
def private kept_rows(t : T?; var kept : PocketCpuKept; key : string) : array<float> {
    var r : array<float>
    return <- r if (!kept.device)
    if (!key_exists(kept.rows, key)) {
        t |> failure("{key}: the CPU turn kept no rows - it runs before the device turn")
        return <- r
    }
    r <- kept.rows[key]
    kept.rows |> erase(key)
    return <- r
}

//! case `c`'s inputs for the turn `kept` names: the CPU turn builds them on the CPU home and keeps a copy under `key`; the
//! device turn takes that copy, so its seats read the CPU chain's own inputs
def private turn_case(t : T?; m : PocketModel; c : PocketCase; man : PocketManifest; var sc : PocketScratch; var kept : PocketCpuKept;
                      key : string; odir : string = oracle_dir()) : ForcedCase {
    if (!kept.device) {
        var kc <- cpu_flavor_value() $ {
            return <- forced_case(m, c, man, sc, odir)
        }
        kept.cases[key] := kc
        return <- kc
    }
    if (!key_exists(kept.cases, key)) {
        t |> failure("{key}: the CPU turn kept no case - it runs before the device turn")
        return <- forced_case(m, c, man, sc, odir)
    }
    var k <- kept.cases[key]
    kept.cases |> erase(key)
    return <- k
}

//! The frame loop over `k` from its seed plus `reseed`, fed `captured` noise and `forced` frames; the frame count.
def private forced_frames(m : PocketModel; var k : ForcedCase; captured, forced : array<float>; var sc : PocketScratch; reseed : uint64 = 0ul) : int64 {
    rng_seed(sc.rng, k.seed + reseed)
    return pocket_synthesize(m, k.ids, k.vs, k.temp, k.fae, captured, forced, k.tm, sc)
}

//! The frames one teacher-forced loop left in the scratch: the latents, the conditioning rows and the EOS logits.
def private frame_rows(m : PocketModel; sc : PocketScratch; frames : int64) : FrameRows {
    var r : FrameRows
    r.lat <- copy_span(sc.latents, 0l, frames * m.latent_dim)
    r.conds <- copy_span(sc.conds, 0l, frames * m.cond_dim)
    r.eos <- copy_span(sc.eos_logits, 0l, frames)
    return <- r
}

def private same_rng(a, b : TtsRng) : bool =>
    a.state == b.state && a.inc == b.inc && a.has_spare == b.has_spare && (!a.has_spare || a.spare == b.spare)

typedef FrameRows = tuple<lat : array<float>; conds : array<float>; eos : array<float>>

typedef FreeRun = tuple<fc : int64; rows : FrameRows; rng : TtsRng>

//! the free run the CPU turn kept under `tag`: its frame count (-1 none kept), its latents and where its generator ended
def private kept_free_run(t : T?; var kept : PocketCpuKept; tag : string) : FreeRun {
    var r : FreeRun
    r.fc = kept.counts?["{tag} free"] ?? -1l
    r.rng = kept.rngs?["{tag} free"] ?? TtsRng()
    r.rows.lat <- kept_rows(t, kept, "{tag} free latents")
    return <- r
}

//! `test_pocket_frames_metal`'s CPU turn on `m`, the f32 lane's CPU image: the teacher-forced leg and the free run of `k` on
//! the CPU home kept under `tag`; then on the CPU home an empty driver record reaches no hook while the CPU chain makes the
//! frame count, and the registration given back reaches the hook again
def private frames_metal_cpu_turn(t : T?; m : PocketModel; var k : ForcedCase; tag : string; var sc : PocketScratch; var kept : PocketCpuKept) {
    var inscope leg <- frames_seat_leg(t, m, k, tag, GPU_FRAME_BAR, true, sc, kept)
    return if (leg.fc < 0l)
    with_cpu_home_() {
        var inscope none : array<float>
        let free = forced_frames(m, k, none, none, sc)
        var inscope rows <- frame_rows(m, sc, free)
        kept.counts["{tag} free"] = free
        kept.rngs["{tag} free"] = sc.rng
        kept.rows["{tag} free latents"] <- rows.lat
        register_pocket_gpu(PocketGpuDriver())   // the seats taken by an empty record: the tower's registration is displaced
        let ht0 = pocket_gpu_stats("frames")
        let ft = forced_frames(m, k, k.x0, k.x1, sc)
        let ht1 = pocket_gpu_stats("frames")
        unregister_pocket_gpu()   // given back: the displaced registration is asked again
        t |> equal(ht1.calls - ht0.calls, 0, "{tag}: an empty record reaches no hook")
        t |> equal(ft, leg.fc, "{tag}: and the CPU chain speaks")
        let hr0 = pocket_gpu_stats("frames")
        let fr = forced_frames(m, k, k.x0, k.x1, sc)
        let hr1 = pocket_gpu_stats("frames")
        t |> equal(hr1.calls - hr0.calls, 1, "{tag}: the registration given back reaches the hook again (the empty record's control)")
        t |> equal(fr, leg.fc, "{tag}: at the frame count")
    }
}

//! The frames seat teacher-forced on `k`, `all_rows` adding conds and EOS: the CPU turn (`kept`) runs the CPU-home leg and
//! keeps it, the device turn compares the seat against it; the CPU leg's frame count (-1 unserved) and rows.
[unused_argument(t, m, k, tag, bar, all_rows, sc, kept)]   // off-Apple the gated body is empty
def private frames_seat_leg(t : T?; m : PocketModel; var k : ForcedCase; tag : string; bar : float; all_rows : bool;
                            var sc : PocketScratch; var kept : PocketCpuKept) : tuple<fc : int64; cpu : FrameRows> {
    var r : tuple<fc : int64; cpu : FrameRows>
    r.fc = -1l
    static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
        if (!kept.device) {
            with_cpu_home_() {
                r.fc = forced_frames(m, k, k.x0, k.x1, sc)
                r.cpu <- frame_rows(m, sc, r.fc)
                kept.rngs[tag] = sc.rng
            }
            kept.counts[tag] = r.fc
            kept.rows["{tag} latents"] := r.cpu.lat
            kept.rows["{tag} conds"] := r.cpu.conds
            kept.rows["{tag} eos"] := r.cpu.eos
            return <- r
        }
        let fc = kept.counts?[tag] ?? -1l
        let rng_cpu = kept.rngs?[tag] ?? TtsRng()
        r.cpu.lat <- kept_rows(t, kept, "{tag} latents")
        r.cpu.conds <- kept_rows(t, kept, "{tag} conds")
        r.cpu.eos <- kept_rows(t, kept, "{tag} eos")
        return <- r if (fc < 0l)
        let h0 = pocket_gpu_stats("frames")
        let p0 = pocket_gpu_stats("prompt")
        let c0 = pocket_gpu_stats("codec")
        let e0 = gpu_encodes()
        let fg = forced_frames(m, k, k.x0, k.x1, sc)
        let h1 = pocket_gpu_stats("frames")
        let p1 = pocket_gpu_stats("prompt")
        let c1 = pocket_gpu_stats("codec")
        let e1 = gpu_encodes()
        return <- r if (h1.served - h0.served != 1 && !tower_served(t, tag, "{gpu_declines()}"))
        t |> equal(h1.calls - h0.calls, 1, "{tag}: one hook call")
        t |> equal(fg, fc, "{tag}: the frame count")
        return <- r if (fg != fc)
        t |> success(same_rng(sc.rng, rng_cpu), "{tag}: the generator ends where the CPU loop's does")
        let batch = pocket_frame_batch()
        t |> equal(p1.served - p0.served, 1, "{tag}: the prompt seat served the forced case")
        t |> equal(c1.served - c0.served, 1, "{tag}: the codec seat served the forced case")
        t |> equal(e1 - e0, (fc + batch) / batch + 2l, "{tag}: one tower encode a batch of {batch}, plus the prompt's and the codec's")
        var inscope gpu <- frame_rows(m, sc, fg)
        let dl = rel_l2(gpu.lat, r.cpu.lat)
        let dc = rel_l2(gpu.conds, r.cpu.conds)
        let de = rel_l2(gpu.eos, r.cpu.eos)
        let o_gpu = rel_l2_common(gpu.lat, k.dump["latent"].f)
        let o_cpu = rel_l2_common(r.cpu.lat, k.dump["latent"].f)
        to_log(LOG_INFO, "pocket {tag}: rel-l2 latents {dl} conds {dc} eos {de} against the CPU chain over {fc} frames (bar {bar}); against the f32 oracle the tower {o_gpu}, the CPU chain {o_cpu}\n")
        t |> success(dl <= bar, "{tag}: the latents within {bar}")
        if (all_rows) {
            t |> success(dc <= bar && de <= bar, "{tag}: the conditioning and EOS logits within {bar}")
        }
        var inscope w <- one_wrong(gpu.lat, r.cpu.lat, bar)
        t |> success(rel_l2(w, r.cpu.lat) > bar, "{tag}: one latent moved by twice the bar reds it (the bar's control)")
        var inscope x0x <- scaled_copy(k.x0, 3.0)
        let fx = forced_frames(m, k, x0x, k.x1, sc)
        var inscope gx <- frame_rows(m, sc, min(fx, fc))
        t |> success(rel_l2_common(gx.lat, r.cpu.lat) > bar, "{tag}: the x3-scaled noise reds the bar (the compare's control)")
        if (all_rows) {
            var inscope x1x <- scaled_copy(k.x1, 3.0)
            let fx1 = forced_frames(m, k, k.x0, x1x, sc)
            var inscope gx1 <- frame_rows(m, sc, min(fx1, fc))
            t |> success(rel_l2_common(gx1.conds, r.cpu.conds) > bar && rel_l2_common(gx1.eos, r.cpu.eos) > bar, "{tag}: the x3-scaled forced frames red the conditioning and EOS bars (their control)")
        }
        r.fc = fc
    }
    return <- r
}

//! The prompt seat's two model-free rules on a bare voice state: the cache admission's four refusals, and the
//! residency record - spent by one take, and held to the voice, the slot build, the fill, the row count and the
//! embedding rows it was set under.
[test(description = "`tts_pk_prompt_admit` refuses an empty prompt, a cache count off the layers, rows past capacity and a capacity past the keys, and the prompt residency record is spent by one take and missed on any changed build, rows, embedding or fill")]
def test_pocket_prompt_rules(t : T?) {
    t |> run("the prompt admission refuses an empty prompt, a cache count off the layers, rows past the capacity and a capacity past the keys") @(t : T?) {
        var inscope m = PocketModel()
        m.backbone.layers |> resize(2)
        m.backbone.d = 8l
        m.backbone.heads = 2l
        var inscope vs = PocketVoiceState(len = 5l)
        vs.caches |> resize(2)
        for (kc in vs.caches) {
            kv_cache_init(kc, 2l, 4l, 20l)
        }
        t |> success(tts_pk_prompt_admit(m, vs, 3l, 64l), "a three-row prompt over a 20-row cache of two layers is admitted")
        t |> success(!tts_pk_prompt_admit(m, vs, 0l, 64l), "an empty prompt is refused")
        t |> success(!tts_pk_prompt_admit(m, vs, 16l, 64l), "voice + text past the capacity is refused")
        t |> success(tts_pk_prompt_admit(m, vs, 15l, 20l), "a capacity at the keys' cap is admitted")
        t |> success(!tts_pk_prompt_admit(m, vs, 3l, 16l), "a capacity past the keys' cap is refused")
        vs.caches |> resize(1)
        t |> success(!tts_pk_prompt_admit(m, vs, 3l, 64l), "a cache count off the layers is refused")
    }
    t |> run("the residency record is spent by one take and held to what it was set under") @(t : T?) {
        var inscope vs = PocketVoiceState(len = 5l)
        vs.caches |> resize(1)
        kv_cache_init(vs.caches[0], 2l, 4l, 20l)
        var inscope rows <- [for (i in range(3 * 8)); float(i) * 0.25]
        var rec : TtsPkPromptDev
        t |> equal(tts_pk_prompt_dev_take(rec, vs, 7ul, rows, 3l, 8l), 0l, "an empty record holds no rows")
        tts_pk_prompt_dev_set(rec, vs, 7ul, rows, 3l, 8l)
        t |> equal(tts_pk_prompt_dev_take(rec, vs, 7ul, rows, 3l, 8l), 3l, "the record set under this voice, build, prompt and rows hands them back")
        t |> equal(tts_pk_prompt_dev_take(rec, vs, 7ul, rows, 3l, 8l), 0l, "one take spends it")
        tts_pk_prompt_dev_set(rec, vs, 7ul, rows, 3l, 8l)
        t |> equal(tts_pk_prompt_dev_take(rec, vs, 8ul, rows, 3l, 8l), 0l, "another slot build misses it")
        tts_pk_prompt_dev_set(rec, vs, 7ul, rows, 3l, 8l)
        t |> equal(tts_pk_prompt_dev_take(rec, vs, 7ul, rows, 2l, 8l), 0l, "another row count misses it")
        tts_pk_prompt_dev_set(rec, vs, 7ul, rows, 3l, 8l)
        var inscope other := rows
        other[1]++
        t |> equal(tts_pk_prompt_dev_take(rec, vs, 7ul, other, 3l, 8l), 0l, "other embedding rows of the same length miss it")
        tts_pk_prompt_dev_set(rec, vs, 7ul, rows, 3l, 8l)
        vs.len = 6l
        t |> equal(tts_pk_prompt_dev_take(rec, vs, 7ul, rows, 3l, 8l), 0l, "another fill misses it")
        t |> equal(tts_pk_prompt_dev_take(rec, vs, 7ul, rows, 3l, 8l), 0l, "a miss spends it too")
    }
}

[test(description = "`pocket_gpu_stats` panics naming an unknown seat key, and `pocket_gpu_seats` lists codec, frames, prompt in dispatch order, each reading counters with served never above calls")]
def test_pocket_seat_stats(t : T?) {
    t |> run("a seat name no stage carries panics, so a misspelt key cannot read as zero counters") @(t : T?) {
        let why = panic_text() {
            pocket_gpu_stats("heads")
        }
        t |> success(find(why, "no GPU seat named 'heads'") >= 0, "the refusal names the key: {why}")
    }
    t |> run("the record names its seats in dispatch order, and each name reads its counters") @(t : T?) {
        var inscope seats <- pocket_gpu_seats()
        t |> equal(length(seats), 3, "three seats")
        t |> equal(seats[0], "codec", "the codec first")
        t |> equal(seats[1], "frames", "the frame loop second")
        t |> equal(seats[2], "prompt", "the prompt third")
        for (s in seats) {
            let st = pocket_gpu_stats(s)
            t |> success(st.served <= st.calls, "{s}: served never past called")
        }
    }
}

//! The prompt seat against the CPU chain over one case's text: every layer's K and V rows within `bar` with the bar's
//! one-element control and the text rotated by one token as the compare's control, one hook call served, one encode -
//! the CPU turn (`kept`) runs the CPU-home leg and keeps its rows; false where no device serves (the skip registered).
[unused_argument(t, m, k, tag, bar, sc, kept)]   // off-Apple the gated body is empty
def private prompt_seat_leg(t : T?; m : PocketModel; var k : ForcedCase; tag : string; bar : float; var sc : PocketScratch;
                            var kept : PocketCpuKept) : bool {
    static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
        let n = long_length(k.ids)
        if (!kept.device) {
            with_cpu_home_() {
                pocket_prompt_rows(m, k.ids, k.vs, sc)
            }
            var inscope rows <- kv_rows(k.vs, k.vs.len, k.vs.len + n)
            kept.rows["{tag} keys"] <- rows.k
            kept.rows["{tag} values"] <- rows.v
            return true
        }
        var inscope cpu : PromptRows
        cpu.k <- kept_rows(t, kept, "{tag} keys")
        cpu.v <- kept_rows(t, kept, "{tag} values")
        return false if (empty(cpu.k))
        let h0 = pocket_gpu_stats("prompt")
        let e0 = gpu_encodes()
        pocket_prompt_rows(m, k.ids, k.vs, sc)
        let h1 = pocket_gpu_stats("prompt")
        let e1 = gpu_encodes()
        return false if (h1.served - h0.served != 1 && !tower_served(t, tag, "{gpu_declines()}"))
        t |> equal(h1.calls - h0.calls, 1, "{tag}: one hook call")
        t |> equal(e1 - e0, 1l, "{tag}: one tower encode")
        var inscope gpu <- kv_rows(k.vs, k.vs.len, k.vs.len + n)
        let dk = rel_l2(gpu.k, cpu.k)
        let dv = rel_l2(gpu.v, cpu.v)
        to_log(LOG_INFO, "pocket {tag}: rel-l2 keys {dk} values {dv} against the CPU chain over {n} rows x {length(k.vs.caches)} layers (bar {bar})\n")
        t |> success(dk <= bar && dv <= bar, "{tag}: the keys and values within {bar}")
        var inscope w <- one_wrong(gpu.v, cpu.v, bar)
        t |> success(rel_l2(w, cpu.v) > bar, "{tag}: one value moved by twice the bar reds it (the bar's control)")
        var inscope ids_rot <- [for (i in range64(n)); k.ids[(i + 1l) % n]]
        pocket_prompt_rows(m, ids_rot, k.vs, sc)
        var inscope gx <- kv_rows(k.vs, k.vs.len, k.vs.len + n)
        t |> success(rel_l2(gx.k, cpu.k) > bar && rel_l2(gx.v, cpu.v) > bar, "{tag}: the text rotated by one token reds the keys' and the values' bars (the compare's control)")
        return true
    } else {
        return false
    }
}

//! The prompt seat on the f32 lane and on the served planes of the q8 and kq files, as `prompt_seat_leg` holds it.
def private test_pocket_prompt_gpu(t : T?; m : PocketModel; var kept : PocketCpuKept) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
        pocket_lane_cell(PocketLane.f32) {
            var inscope sc = PocketScratch()
            for (c in man.cases) {
                continue if (!c.stages || c.voice != "alba")
                let tag = "{c.id} {c.voice} prompt"
                var inscope k <- turn_case(t, m, c, man, sc, kept, tag)
                return if (!prompt_seat_leg(t, m, k, tag, GPU_PROMPT_BAR, sc, kept))
                break
            }
        }
    } else {
        t |> skip("no GPU module in this build")
    }
}

//! A stored Pocket leg launched no f32 row GEMV and counted no dense dispatch over widened rows (`widened`), `leaves`
//! what it read - the f32 lane's frames cell launches that GEMV (`f32_lane_held`), the control.
def private no_widened_leaf(t : T?; tag : string; launched : table<string; int64>; widened : int64; leaves : string) {
    t |> equal(census_launches(launched, [F32_ROW_GEMV]), 0l, "{tag}: no f32 row GEMV launched - "
        + "no frame matrix the file stores was widened into the slab")
    t |> equal(widened, 0l, "{tag}: no dense dispatch read widened rows - every {leaves} the file "
        + "stores sits on its member's lattice")
}

//! The frames seat on the Metal tower against the CPU chain on the f32 lane, teacher-forced on the
//! oracle's noise and frames: the latents, the conditioning rows and the EOS logits within
//! GPU_FRAME_BAR with the bar's one-element control and the x3-scaled noise as the compare's
//! control, the generator left where the CPU loop leaves it, one hook call served, one encode a
//! batch; then the free run served. The CPU turn (`kept`, the CPU image) keeps the teacher-forced
//! and free CPU legs, and on the CPU home an empty driver record reaches no hook while the CPU
//! chain speaks, the registration given back reaching it again.
[cold_path]
def test_pocket_frames_metal(t : T?; m : PocketModel; var kept : PocketCpuKept) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
        pocket_lane_cell(PocketLane.f32) {
            var inscope sc = PocketScratch()
            var done = 0
            for (c in man.cases) {
                continue if (!c.stages || c.voice != "alba")
                let tag = "{c.id} {c.voice} frames"
                var inscope k <- turn_case(t, m, c, man, sc, kept, tag)
                if (!kept.device) {
                    frames_metal_cpu_turn(t, m, k, tag, sc, kept)
                    done++
                    break if (done >= 2)
                    continue
                }
                var inscope before <- gpu_census()
                var inscope leg <- frames_seat_leg(t, m, k, tag, GPU_FRAME_BAR, true, sc, kept)
                return if (leg.fc < 0l)
                var inscope after <- gpu_census()
                var inscope launched <- census_gain(before, after)
                f32_lane_held(t, tag, launched, census_launches(launched, [F32_ROW_GEMV]),
                    "the frame loop's f32 row GEMV")
                let fc = leg.fc
                var inscope none : array<float>
                var inscope cf <- kept_free_run(t, kept, tag)
                let hf0 = pocket_gpu_stats("frames")
                let free = forced_frames(m, k, none, none, sc)
                let hf1 = pocket_gpu_stats("frames")
                t |> equal(hf1.served - hf0.served, 1, "{tag}: the free run serves on the tower")
                t |> success(speech_level(sc.wave).rms > 0.01, "{tag}: the free run carries speech")
                t |> equal(free, cf.fc, "{tag}: the free run makes the CPU chain's frame count")
                t |> success(same_rng(sc.rng, cf.rng), "{tag}: the free run's generator ends where the CPU loop's does")
                var inscope gpu_free <- frame_rows(m, sc, min(free, cf.fc))
                let df = rel_l2_common(gpu_free.lat, cf.rows.lat)
                to_log(LOG_INFO, "pocket {tag}: free run {free} frames against the oracle's {c.n_frames}, rel-l2 latents {df} against the CPU chain's free run on the same seed (bar {GPU_FRAME_FREE_BAR}), {timings_line(k.tm, m.sample_rate)}\n")
                t |> success(df <= GPU_FRAME_FREE_BAR, "{tag}: the free run's latents within {GPU_FRAME_FREE_BAR} of the CPU chain's on the same noise")
                var inscope wf <- one_wrong(gpu_free.lat, cf.rows.lat, GPU_FRAME_FREE_BAR)
                t |> success(rel_l2_common(wf, cf.rows.lat) > GPU_FRAME_FREE_BAR, "{tag}: one latent moved by twice the bar reds it (the bar's control)")
                let free_other = forced_frames(m, k, none, none, sc, 1ul)
                var inscope gpu_other <- frame_rows(m, sc, min(free_other, cf.fc))
                t |> success(rel_l2_common(gpu_other.lat, cf.rows.lat) > GPU_FRAME_FREE_BAR, "{tag}: the next seed's free run reds the bar (the compare's control)")
                let batch_found = pocket_frame_batch()
                set_pocket_frame_batch(3l)
                let eb0 = gpu_encodes()
                let f3 = forced_frames(m, k, k.x0, k.x1, sc)
                let eb1 = gpu_encodes()
                var inscope b3 <- frame_rows(m, sc, f3)
                t |> equal(f3, fc, "{tag}: batches of three make the frame count")
                let batches3 = (fc + 2l) / 3l + 2l   // the frames in threes, the prompt's and the codec's encodes; the batch the EOS frame lands in may split the tail into one more
                let extra = eb1 - eb0 - batches3
                t |> success(extra >= 0l && extra <= 1l, "{tag}: one tower encode a batch of three, the prompt's and the codec's ({eb1 - eb0} encodes over {fc} frames, {batches3} or one more)")
                t |> success(f3 == fc && rel_l2(b3.lat, leg.cpu.lat) <= GPU_FRAME_BAR, "{tag}: batches of three land within {GPU_FRAME_BAR}")
                set_pocket_frame_batch(0l)
                t |> equal(pocket_frame_batch(), 1l, "{tag}: a batch below one clamps to one")
                set_pocket_frame_batch(batch_found)
                done++
                break if (done >= 2)
            }
            t |> success(done > 0, "at least one stage case ran")
        }
    } else {
        t |> skip("no GPU module in this build")
    }
}

//! The frames seat on the served planes of the q8 and kq files against each file's own CPU chain,
//! teacher-forced on the oracle's noise and frames: the latents within GPU_FRAME_SERVED_BAR with
//! the bar's one-element control, the frame count equal, one hook call served, one encode a batch;
//! the distance to the f32 oracle logged beside the CPU chain's.
def test_pocket_frames_metal_served(t : T?; m : PocketModel; file : string; var kept : PocketCpuKept) {
    pocket_served_leg(t) $(man : PocketManifest; var sc : PocketScratch) {
        var voices_seen : table<string; bool>
        for (c in man.cases) {
            continue if (!c.stages || key_exists(voices_seen, c.voice))   // one case a voice: the second voice's slot displaces the first's within the process
            voices_seen[c.voice] = true
            let tag = "{c.id} {c.voice} {file} frames served"
            var inscope k <- turn_case(t, m, c, man, sc, kept, tag)
            var inscope leg <- frames_seat_leg(t, m, k, tag, GPU_FRAME_SERVED_BAR, false, sc, kept)
            return if (leg.fc < 0l)
        }
        if (length(voices_seen) < 2) {
            t |> skip("{file}: the oracle carries one voice's stage cases, so no second voice took the seat")
        }
    }
}

//! a Metal-flavor cell's leg: `leg` on the English oracle's manifest and a scratch of its own, on a set-up job queue with the
//! GPU knobs put back after, no lane pinned; a skip where the dumps are not stocked, off an Apple build and
//! where no Metal device serves the TTS seats
def private pocket_metal_leg(t : T?; leg : block<(man : PocketManifest; var sc : PocketScratch) : void>) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_gpu_cell() {
            reset_pocket_q8()
            if (!serving_tower_device_up(TowerFamily.tts)) {
                t |> skip("no Metal device serves the TTS seats on this box: the stored-plane seats are the flavor's")
                return
            }
            var inscope sc = PocketScratch()
            invoke(leg, man, sc)
        }
    } else {
        t |> skip("no Metal module in this build")
    }
}

//! the launches of a K4 GEMM over the prompt's rows on the Metal home: the stored GEMM tile over a leaf in the home's layout
//! and the exact tile over one in the shared layout
def private pocket_k4_mm_launches() : int64 => metal_stored_launches("st2_k4_", "kq_f32_gemm_k4_cls")

//! The Metal flavor's stored planes on `m`, the native form of the K-quant file: its backbone linears stay Q4_K planes in
//! disk order, and a forced case launches the K4 row GEMV for its frames and the K4 mul_mm for its prompt. Skips off an
//! Apple build and where no Metal device serves the TTS seats.
def private test_pocket_kq_metal_stored(t : T?; m : PocketModel) {
    pocket_metal_leg(t) $(man : PocketManifest; var sc : PocketScratch) {
        t |> success(pocket_serves_native(), "unpinned, the lane is the file's own formats")
        t |> equal(m.dev_backend, TowerDev.metal, "with the device up and the tower on, the mint takes the Metal flavor")
        return if (m.dev_backend != TowerDev.metal)
        let l0 & = unsafe(m.backbone.layers[0])
        t |> success(l0.in_proj.kq_fmt == 4 && l0.ffn2.kq_fmt == 4 && !l0.in_proj.kq_repacked && !l0.ffn2.kq_repacked,
            "the flavor's backbone linears are the file's Q4_K planes in disk order")
        let enc_in_proj & = unsafe(m.mimi.enc_tf.layers[0].in_proj)
        t |> success(enc_in_proj.kq_fmt == 4 && !enc_in_proj.kq_repacked, "the codec encoder's linears are the "
            + "file's Q4_K planes in disk order too: its seat reads them as stored")
        for (c in man.cases) {
            continue if (!c.stages)
            var inscope k <- forced_case(m, c, man, sc)
            let gemv0 = gpu_launches(["tts_pk", "_k4_"])
            let mm0 = pocket_k4_mm_launches()
            let h0 = pocket_gpu_stats("frames")
            let p0 = pocket_gpu_stats("prompt")
            forced_frames(m, k, k.x0, k.x1, sc)
            let served = pocket_gpu_stats("frames").served - h0.served == 1 && pocket_gpu_stats("prompt").served - p0.served == 1
            return if (!served && !tower_served(t, "{c.id}: the flavor's frames and prompt seats", "{gpu_declines()}"))
            let gemv = gpu_launches(["tts_pk", "_k4_"]) - gemv0
            let mm = pocket_k4_mm_launches() - mm0
            to_log(LOG_INFO, "pocket {c.id} on the Metal flavor: {gemv} K4 row GEMV launches, {mm} K4 mul_mm launches\n")
            t |> success(gemv > 0l, "{c.id}: the frames' backbone linears launched the K4 row GEMV ({gemv})")
            t |> success(mm > 0l, "{c.id}: the prompt's backbone linears launched the K4 mul_mm ({mm})")
            return
        }
        t |> skip("the oracle manifest carries no stages case")
    }
}

//! The control of `test_pocket_kq_metal_stored` on `mc`, the K-quant file's `native@cpu` form:
//! no seat stages the backend's interleave, so the frames seat declines, no K4 kernel launched.
//! Skips off an Apple build, with no Metal device up, and with no CPU K-quant layout.
def private test_pocket_kq_cpu_staged(t : T?; mc : PocketModel) {
    pocket_metal_leg(t) $(man : PocketManifest; var sc : PocketScratch) {
        if (!kernel_backend_has_kq()) {
            t |> skip("this box's CPU backend carries no K-quant layout: a CPU staging is disk order too, and the seats serve it")
            return
        }
        for (c in man.cases) {
            continue if (!c.stages)
            t |> success(mc.backbone.layers[0].in_proj.kq_repacked, "{c.id}: the CPU staging holds the backend's K-quant layout")
            var inscope kc <- forced_case(mc, c, man, sc)
            var inscope d0 <- gpu_declines()
            let hc0 = pocket_gpu_stats("frames")
            let gemv1 = gpu_launches(["tts_pk", "_k4_"])
            let mm1 = pocket_k4_mm_launches()
            forced_frames(mc, kc, kc.x0, kc.x1, sc)
            var inscope d1 <- gpu_declines()
            t |> equal(pocket_gpu_stats("frames").served - hc0.served, 0, "{c.id}: a CPU staging's frames seat serves nothing")
            t |> success((d1?["shape"] ?? 0l) + (d1?["flavor"] ?? 0l) > (d0?["shape"] ?? 0l) + (d0?["flavor"] ?? 0l), "{c.id}: ... and declines it - by flavor, or by shape where the seat stages a CPU image's planes")
            t |> equal(gpu_launches(["tts_pk", "_k4_"]) - gemv1, 0l, "{c.id}: ... with no K4 row GEMV launched")
            t |> equal(pocket_k4_mm_launches() - mm1, 0l, "{c.id}: ... and no K4 mul_mm (the prompt count's control)")
            return
        }
        t |> skip("the oracle manifest carries no stages case")
    }
}

//! The stored members on the served planes of the published file `file`, `m` its native form: over one forced case the
//! frames and prompt seats serve, the backbone's tag (Q4_K planes or Q8_0 blocks) and the head's (Q8_0 blocks or half-float
//! rows) each see their format's stamps launch on the serving home, Q5_K and Q6_K, which neither file holds, launch none,
//! and so does the f32 row GEMV, which a frame matrix widened into the slab would launch (the f32 lane's frames cell
//! launches it - the control).
def private test_pocket_stored_members(t : T?; m : PocketModel; file : string) {
    pocket_served_leg(t) $(man : PocketManifest; var sc : PocketScratch) {
        let tag = file
        let bb & = unsafe(m.backbone.layers[0].in_proj)
        let hd & = unsafe(m.head.input_proj)
        let head_halves = hd.wh_span.n > 0l   // the halves the device block holds in the host's place
        t |> success(bb.kq_fmt == 4 || bb.q8, "{tag}: the loader tags the backbone's linears Q4_K planes or Q8_0 blocks (kq id {bb.kq_fmt}, q8 {bb.q8})")
        t |> success(hd.q8 || head_halves, "{tag}: the loader tags the head's linears Q8_0 blocks or half-float rows (q8 {hd.q8}, halves {head_halves})")
        for (c in man.cases) {
            continue if (!c.stages)
            var inscope k <- forced_case(m, c, man, sc)
            let marks = stored_marks()
            let h0 = pocket_gpu_stats("frames")
            let p0 = pocket_gpu_stats("prompt")
            let w0 = gpu_widened()
            var inscope before <- gpu_census()
            forced_frames(m, k, k.x0, k.x1, sc)
            var inscope after <- gpu_census()
            let widened = gpu_widened() - w0
            let served = pocket_gpu_stats("frames").served - h0.served == 1 && pocket_gpu_stats("prompt").served - p0.served == 1
            return if (!served && !tower_served(t, "{tag} {c.id}: the frames and prompt seats", "{gpu_declines()}"))
            stored_members_launched(t, "{tag} {c.id}", marks, fixed_array(bb.q8 || hd.q8 ? STORED_HELD : STORED_ABSENT, bb.kq_fmt == 4 ? STORED_HELD : STORED_ABSENT,
                STORED_ABSENT, STORED_ABSENT, head_halves ? STORED_HELD : STORED_UNTAGGED))
            var inscope launched <- census_gain(before, after)
            to_log(LOG_INFO, "{tag} {c.id}: the forced case launched {census_text(launched)}\n")
            no_widened_leaf(t, "{tag} {c.id}", launched, widened, "frame and prompt matrix")
            return
        }
        t |> skip("the oracle manifest carries no stages case")
    }
}

//! The frames seat after the LLM tier's model drop in the same process (a slot switch, a reload): the seat serves again on
//! the same voice and reads the same frames, the slabs, the scratch and the voice slot rebuilt behind the drop.
[cold_path]
def test_pocket_frames_after_model_drop(t : T?; m : PocketModel; var kept : PocketCpuKept) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
        with_gpu_cell() {
            reset_pocket_q8()
            var inscope sc = PocketScratch()
            for (c in man.cases) {
                continue if (!c.stages)
                var inscope k <- turn_case(t, m, c, man, sc, kept, "{c.id} {c.voice} model drop")
                var inscope before <- frames_seat_leg(t, m, k, "{c.id} {c.voice} frames before the model drop", GPU_FRAME_SERVED_BAR, false, sc, kept)
                return if (before.fc < 0l)
                if (kept.device) {
                    moe_gpu_drop_model()
                }
                var inscope after <- frames_seat_leg(t, m, k, "{c.id} {c.voice} frames after the model drop", GPU_FRAME_SERVED_BAR, false, sc, kept)
                return if (after.fc < 0l)
                t |> equal(after.fc, before.fc, "{c.id}: the frame count after the drop")
                return
            }
            t |> skip("the oracle carries no stage case")
        }
    } else {
        t |> skip("no GPU module in this build")
    }
}

//! A decline the serving home said is said once while the model stays and again after a weights
//! reload, on `m`, the K-quant file's `native@cpu` form with the tower off. Skips where the
//! build has no GPU tower.
[cold_path]
def private test_pocket_decline_said_again_after_reload(t : T?; m : PocketModel) {
    with_gpu_cell() {
        let dev = serving_tower_dev(TowerFamily.tts)
        if (dev == TowerDev.none) {
            t |> skip("the build has no GPU tower")
            return
        }
        var inscope sc = PocketScratch()
        var inscope lat <- [for (_ in range64(2l * m.latent_dim)); 0.0]
        var inscope wave : array<float>
        with_cpu_home_() {
            bump_weights_epoch()   // whatever an earlier cell's declines left said
            t |> equal(tts_home_said_(dev), 0, "a weights reload leaves no reason said")
            pocket_decode_latents(m, lat, 2l, sc, wave)
            let said = tts_home_said_(dev)
            t |> success(said > 0, "the tower off, the codec seat's decline is said ({said})")
            pocket_decode_latents(m, lat, 2l, sc, wave)
            t |> equal(tts_home_said_(dev), said, "the same decline again says nothing more")
            bump_weights_epoch()
            t |> equal(tts_home_said_(dev), 0, "the reload forgets what was said")
            pocket_decode_latents(m, lat, 2l, sc, wave)
            t |> equal(tts_home_said_(dev), said, "the next model's decline is said anew")
        }
    }
}

[test(description = "With the GPU seats' classes read as not built the flavor pick and the Pocket file's load each fail naming the synthesis seats, never mapping the CPU image; with them built the pick names the home and the load after the refusal mints the home's image")]
def test_pocket_unbuilt_seats_fail_the_load(t : T?) {
    own_load("the cell asserts on the load itself: its refusal with the GPU seats' classes read as not built")
    let path = path_join(models_dir(), "pocket-tts-en-kq.gguf")   // a published file: the cell runs wherever a box stocks from the hub
    return if (!model_available(t, path))
    tts_unbuilt_seats_fail_the_load(t, path, true)
}

//! the K-quant file's `native@dev` form, a GPU home's image as a load serves it, run on the CPU home
[cold_path]
def private test_pocket_cpu_home_refuses(t : T?; var m : TtsModel) {
    tts_cpu_home_refuses(t, m, "pocket-tts-en-kq.gguf", "The tower was on when this model loaded.", "alba")
}

//! One leg of the served synthesis across the CPU home and the device on the served lane, kept in `k`, on `m`, a form of the English
//! file with no lane pinned: its CPU image (`native@cpu`) the tower-off leg; the image a load serves, its weights the
//! device block's alone (`native@dev`), the tower-on leg - each held to its own verdict (`synth_leg_held`)
[cold_path]
def private pocket_synthesis_leg(t : T?; var m : TtsModel; form : string; var k : SynthLane) {
    with_gpu_cell() {
        let text = "The tower serves the codec, and the words still land. Then it slept."
        let name = "pocket served lane, the {form} form"
        if (tts_form_of(form).home == "cpu") {
            served_lane_cpu_leg(k, m, text, "alba")
            synth_leg_held(t, name, k.a, k.cpu_encodes, k.cpu_launches, on_tower = false, declines = "")
        } elif (!k.cpu_ran) {
            t |> failure("the {form} form ran with no tower-off leg of the served lane kept")
        } else {
            served_lane_dev_leg(k, m, text, "alba")
            synth_leg_held(t, name, k.b, k.encodes, census_total(k.launched), on_tower = true,
                declines = k.declines)
        }
    }
}

let POCKET_DEV_FORMATS_CELL = ("test_pocket_synthesis_metal: the image a load serves launches its "
    + "stored leaves' stamps and no f32 row GEMV")

//! The formats the English file's image holds as a load serves it, over the served synthesis's tower leg `k`: the stamps
//! that read stored leaves launched, and the f32 row GEMV none - a frame matrix widened into the slab would launch it (the
//! f32 lane's frames cell launches it - the control). A red where the form kept no tower leg.
def private pocket_dev_formats_held(t : T?; k : SynthLane) {
    let name = "pocket served lane, the native@dev form"
    t |> success(k.dev_ran, "{name}: the form kept a tower leg")
    return if (!k.dev_ran || (k.encodes == 0l && !tower_served(t, name, k.declines)))
    to_log(LOG_INFO, "{name}: the tower leg launched {census_text(k.launched)}\n")
    var stored = 0l
    for (n in k.stored) {
        stored += n
    }
    t |> success(stored > 0l, "{name}: the stamps that read stored leaves launched "
        + "({k.stored[0]} Q8_0, {k.stored[1]} Q4_K, {k.stored[2]} Q5_K, {k.stored[3]} Q6_K, "
        + "{k.stored[4]} half-float)")
    no_widened_leaf(t, name, k.launched, k.widened, "codec, frame and prompt leaf")
}

//! The served synthesis across the CPU home and the device on the served lane: every chunk's codec and frame
//! loop on the tower, one codec encode a chunk, the CPU-home leg declining every seat per chunk,
//! both legs speaking.
[cold_path]
def test_pocket_synthesis_metal(t : T?; k : SynthLane) {
    served_lane_held(t, k, "pocket served lane") $(a, b : TtsAudio; chunks : int; encodes : int64) {
        t |> success(encodes > int64(chunks), "the tower encoded the frame batches and one codec pass a chunk ({encodes} encodes over {chunks} chunk(s))")
        t |> success(speech_level(a.pcm).finite && speech_level(b.pcm).finite, "both legs finite")
        t |> success(length(a.pcm) > 24000 && length(b.pcm) > 24000, "both legs speak ({length(a.pcm)} and {length(b.pcm)} samples)")
        to_log(LOG_INFO, "pocket served lane: CPU {timings_line(a.timings, a.sample_rate)}; tower {timings_line(b.timings, b.sample_rate)}\n")
    }
}

// the q8 lane against the f32 oracle: a frame's latent is a flow sample, and a quantized
// conditioning row moves a few of its 32 elements by whole tenths, so the per-element figures are
// logged and the lane's quality gate is the rig (harness/tts_rig.py --q8 against --f32)
let Q8_RMS_BAR = 0.5   //! a quantized conditioning row moves a flow sample by tenths on a few elements; the control shifts the expectation by its own rms

[cold_path]
def private test_pocket_q8_lane(t : T?; m : PocketModel) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    pocket_lane_cell(PocketLane.q8) {   // the lane this cell measures, pinned - the sibling cells pin the other
        t |> success(m.q8, "the pinned q8 lane serves")
        t |> success(pocket_serves_q8(), "the pin is what the policy answers")
        t |> success(m.backbone.layers[0].in_proj.q8 && !m.mimi.dec_in.q8 && !m.mimi.enc_in.q8 && !m.mimi.dec_out.q8,
            "the backbone GEMMs serve q8; every codec conv serves f32")
        var inscope sc = PocketScratch()
        var done = 0
        for (c in man.cases) {
            continue if (!c.stages || c.voice != "alba")
            let tag = "{c.id} {c.voice} q8"
            var inscope k <- forced_case(m, c, man, sc)
            let frames = forced_frames(m, k, k.x0, k.x1, sc)
            t |> equal(int(frames), c.n_frames, "{tag}: frame count under teacher forcing")
            var inscope rows <- frame_rows(m, sc, frames)
            let shift = rms(k.dump["latent"].f)
            bar_diff(t, "pocket {tag} latents (teacher-forced)", rows.lat, k.dump["latent"].f, Q8_RMS_BAR, BarMetric.rel_l2, shift)
            var inscope none : array<float>
            let free = pocket_synthesize(m, k.ids, k.vs, man.temp, k.fae, k.x0, none, k.tm, sc)
            t |> success(abs(int(free) - c.n_frames) <= 4, "{tag}: the free run's {free} frames sit by the oracle's {c.n_frames}")
            t |> success(speech_level(sc.wave).rms > 0.01, "{tag}: the free run carries speech")
            to_log(LOG_INFO, "pocket {tag}: free run {free} frames against the oracle's {c.n_frames}, {timings_line(k.tm, m.sample_rate)}\n")
            done++
            break if (done >= 2)
        }
        t |> success(done > 0, "at least one stage case ran")
    }
}


// the frames of one teacher-forced case on a model, for a lane-to-lane compare
def private forced_latents(m : PocketModel; c : PocketCase; man : PocketManifest; var sc : PocketScratch; odir : string = oracle_dir();
                           noise_scale : float = 1.0) : array<float> {
    var inscope k <- forced_case(m, c, man, sc, odir)
    var inscope x0 <- scaled_copy(k.x0, noise_scale)
    let frames = forced_frames(m, k, x0, k.x1, sc)
    var inscope rows <- frame_rows(m, sc, frames)
    return <- rows.lat
}

[test(description = "The published Q8_0 Pocket file loads every backbone GEMM as q8 with codec convs f32, and its teacher-forced latents hold rel-l2 5e-2 of the f16 file's on both the q8 lane and the dequantized f32 lane")]
def test_pocket_q8_file(t : T?) {
    own_load("the cell holds several models loaded at once: the published Q8_0 file's lanes beside the f16 file's same lanes, latents against latents")
    //! The published form: a file whose served GEMM weights are Q8_0 blocks in the kernels'
    //! layout, read straight into the int8 planes, against the f16 file quantized at load.
    let path = path_join(models_dir(), "pocket-tts-en.gguf")
    let q8path = path_join(models_dir(), "pocket-tts-en-q8.gguf")
    if (!model_available(t, path) || !model_available(t, q8path)) {
        return
    }
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    with_cpu_home_() {   //! the CPU images the cell mints, asked on the CPU home they serve
        pocket_lane_cell(PocketLane.q8) {
            var inscope sc = PocketScratch()
            var inscope mq <- pocket_minted(q8path)
            var inscope mf <- pocket_minted(path)
            t |> success(mq.q8 && mf.q8, "both loads serve the q8 lane")
            var from_file = 0
            for (l in mq.backbone.layers) {
                from_file += (l.in_proj.q8 && l.out_proj.q8 && l.ffn1.q8 && l.ffn2.q8) ? 1 : 0
            }
            t |> equal(from_file, length(mq.backbone.layers), "every backbone layer's four GEMMs came in as Q8_0")
            t |> success(!mq.mimi.dec_in.q8 && !mq.mimi.enc_out.q8 && !mq.mimi.dec_res[0].conv1.q8 && !mf.mimi.dec_in.q8,
                "the codec's convs serve f32 on the q8 lane, whichever form the file stores them in")
            for (c in man.cases) {
                continue if (!c.stages || c.voice != "alba")
                var inscope a <- forced_latents(mq, c, man, sc)
                var inscope b <- forced_latents(mf, c, man, sc)
                // a file whose quants were minted from another rounding of the weights than the halves the f16
                // file stores moves a frame through the flow head; the published file's own rig row is its quality gate
                bar_diff(t, "pocket {c.id} q8 file vs the load-time quants of the q8 lane", a, b, Q8_FILE_BAR, BarMetric.rel_l2, 2.0)
                break
            }
            // the same file on the f32 lane: every Q8_0 tensor dequantized and re-laid, against the f16
            // file's f32 lane - the published file's other lane, the one a --tts-lane f32 boot serves
            set_pocket_q8(false)
            var inscope mq32 <- pocket_minted(q8path)
            var inscope mf32 <- pocket_minted(path)
            t |> success(!mq32.q8 && !mf32.q8, "both loads serve the f32 lane")
            t |> success(!mq32.backbone.layers[0].in_proj.q8 && !mq32.mimi.dec_in.q8, "the published file's Q8_0 tensors dequantized into f32 planes")
            for (c in man.cases) {
                continue if (!c.stages || c.voice != "alba")
                var inscope a <- forced_latents(mq32, c, man, sc)
                var inscope b <- forced_latents(mf32, c, man, sc)
                t |> equal(length(a), length(b), "{c.id}: the two files' teacher-forced latents")
                if (length(a) == length(b)) {
                    let rel = rel_l2(a, b)
                    to_log(LOG_INFO, "pocket {c.id} q8 file on the f32 lane vs the f16 file: rel-l2 {rel}\n")
                    t |> success(rel < Q8_FILE_BAR, "{c.id}: the dequantized file serves the f16 file's frames (rel-l2 {rel})")
                }
                break
            }
        }
    }
}

let HEAD_HALVES_BAR = 1.0e-4   //! the head's rows as halves against the same values as floats: the half dot's summation order alone

//! a head layer a file stores F16: its halves alone where the row form is halves (`halves`), its floats alone where it is floats
def private head_linear_form(t : T?; l : TtsLinear; name : string; halves : bool) {
    t |> success(linear_host_halves(l) == halves && empty(l.w) == halves, "the head's {name} is {halves ? "the file's halves with no f32 copy" : "floats with no halves"}")
}

//! what the head-halves cell keeps of the published q8 file's forms: one teacher-forced case's latents on the unpinned CPU
//! image, and on the pinned q8 one as rendered and with the noise scaled by three
struct HeadHalvesKept {
    case_id : string
    halves : array<float>
    floats : array<float>
    floats_x3 : array<float>
}

//! A leg of `test_pocket_head_halves` on `m`, a CPU image of the published q8 file: unpinned, the
//! F16 flow head as halves where the target converts them in hardware, else floats; pinned q8,
//! floats, the control. One case's latents kept on each, the pinned one's also with noise x3.
[cold_path]
def private head_halves_leg(t : T?; m : PocketModel; form : string; var kept : HeadHalvesKept) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    with_gpu_cell() {
        with_cpu_home_() {
            var inscope sc = PocketScratch()
            let unpinned = form == "native@cpu"
            if (unpinned) {
                let halves = !active_rows_f32()
                head_linear_form(t, m.head.input_proj, "input_proj", halves)
                head_linear_form(t, m.head.cond_embed, "cond_embed", halves)
                head_linear_form(t, m.head.blocks[0].mlp1, "blocks[0].mlp1", halves)
                head_linear_form(t, m.head.final_linear, "final_linear", halves)
            } else {
                t |> success(!linear_host_halves(m.head.input_proj) && !empty(m.head.input_proj.w), "pinned q8, the head's rows are floats: the halves are the unpinned lane's (the control)")
            }
            for (c in man.cases) {
                continue if (!c.stages || c.voice != "alba")
                kept.case_id = c.id
                if (unpinned) {
                    kept.halves <- forced_latents(m, c, man, sc)
                } else {
                    kept.floats <- forced_latents(m, c, man, sc)
                    kept.floats_x3 <- forced_latents(m, c, man, sc, oracle_dir(), 3.0)
                }
                break
            }
        }
    }
}

//! the two loads' teacher-forced latents agree to HEAD_HALVES_BAR on the CPU chain, after the q8 file's block; the float
//! rows fed the noise scaled by three land outside it. Skips where the oracle is not stocked or carries no stage case of
//! alba's; where it carries one, a load that kept no latents of it is a red.
def private test_pocket_head_halves(t : T?; kept : HeadHalvesKept) {
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    var staged = false
    for (c in man.cases) {
        staged ||= c.stages && c.voice == "alba"
    }
    if (!staged) {
        t |> skip("the oracle manifest carries no stage case of alba's")
        return
    }
    t |> success(!empty(kept.halves) && !empty(kept.floats), "each load kept the latents of alba's "
        + "stage case ({length(kept.halves)} unpinned, {length(kept.floats)} pinned q8)")
    return if (empty(kept.halves) || empty(kept.floats))
    bar_diff(t, "pocket {kept.case_id} the head's halves vs the same rows as floats", kept.halves, kept.floats, HEAD_HALVES_BAR, BarMetric.rel_l2, 2.0)
    let moved = rel_l2(kept.halves, kept.floats_x3)
    t |> success(all_finite(kept.halves) && all_finite(kept.floats_x3) && moved >= HEAD_HALVES_BAR, "pocket {kept.case_id} control: the float rows fed the noise x3 land outside the bar (rel-l2 {moved})")
}

[test(description = "Pinned to float rows, a Pocket load holds the F16 flow head and an F16 codec conv as floats with no halves; pinned to halves it holds them as the file's halves with no float copy")]
def test_pocket_row_form_follows_the_pin(t : T?) {
    own_load("the cell asserts on the load itself: the planes it lands on under the half rows' form pin, a published file a pin")
    let q8path = path_join(models_dir(), "pocket-tts-en-q8.gguf")
    let kqpath = path_join(models_dir(), "pocket-tts-en-kq.gguf")
    return if (!model_available(t, q8path) || !model_available(t, kqpath))
    with_gpu_cell() {
        defer() {
            reset_pocket_q8()
        }
        reset_pocket_q8()
        for (floats in fixed_array(true, false)) {
            with_rows_f32(floats) {
                var inscope mh <- pocket_minted(q8path, PkMint.cpu)
                var inscope mk <- pocket_minted(kqpath, PkMint.cpu)
                head_linear_form(t, mh.head.input_proj, "input_proj", !floats)
                codec_conv_form(t, mk.mimi.dec_in, "dec_in", !floats)
            }
        }
    }
}

let Q8_FILE_BAR = 5.0e-2
let KQ_EXACT_BAR = 5.0e-2   //! the kq lane against the exact lane of the same file (measured 3.4e-2): the head's Q8_0 route and the activation quants
let KQ_HEAD_BAR = 2.0e-2    //! the flow head on its Q8_0 route against the f32 oracle's frames (measured 9.8e-3), the oracle's own conditioning and noise in


//! a codec conv a file stores F16: its halves alone where the row form is halves (`halves`; unpinned, where the target converts
//! them in hardware), its floats alone where it is floats
def private codec_conv_form(t : T?; c : TtsConv1d; name : string; halves : bool = target_half_converts()) {
    let floats = !empty(c.transposed ? c.wtr : c.wk)
    t |> success(conv1d_host_halves(c) == halves && floats != halves, "the codec's {name} is {halves ? "the file's halves with no f32 copy" : "floats with no halves"}")
}

//! the unpinned K-quant file's F16 codec convs: halves where the target converts them in hardware, floats elsewhere - never both
def private kq_codec_convs_form(t : T?; mimi : PocketMimi) {
    codec_conv_form(t, mimi.dec_in, "dec_in")
    codec_conv_form(t, mimi.dec_out, "dec_out")
    codec_conv_form(t, mimi.dec_up[0], "dec_up[0]")
}

[test(description = "The K-quant Pocket file serves Q4_K planes unpinned, Q8_0 pinned q8 and f32 pinned f32; its kq lane holds rel-l2 5e-2 of the q8 and exact lanes, the Q8_0 head 2e-2 of the oracle, and a roster-name clone keeps 19 voices and speaks")]
def test_pocket_kq_file(t : T?) {
    own_load("the cell holds several models loaded at once: the K-quant file on its own planes, its q8 pin and its f32 pin beside the f16 file's exact lane, a case through all four")
    //! The small form (`convert_pocket.py --kq`): the backbone's and the codec transformers'
    //! matrices and the text embedding as Q4_K, the flow head as Q8_0. Unpinned, the K-quant
    //! tensors serve as their own planes (the kq lane); pinned q8 or f32 they dequantize into
    //! that lane. The three lanes of one file against each other and against the f16 reference.
    let path = path_join(models_dir(), "pocket-tts-en.gguf")
    let kqpath = path_join(models_dir(), "pocket-tts-en-kq.gguf")
    if (!model_available(t, path) || !model_available(t, kqpath)) {
        return
    }
    var inscope man <- stocked_manifest(t)
    return if (empty(man.cases))
    with_cpu_home_() {   //! the CPU images the cell mints, asked on the CPU home they serve
        with_dasllama_jobque_() {
            var inscope sc = PocketScratch()
            defer() {
                reset_pocket_q8()
            }
            reset_pocket_q8()
            t |> success(pocket_serves_native(), "unpinned, a K-quant tensor serves as its own planes")
            var inscope mk <- pocket_minted(kqpath)
            var kq_layers = 0
            for (l in mk.backbone.layers) {
                kq_layers += (l.in_proj.kq_fmt == 4 && l.out_proj.kq_fmt == 4 && l.ffn1.kq_fmt == 4 && l.ffn2.kq_fmt == 4) ? 1 : 0
            }
            t |> equal(kq_layers, length(mk.backbone.layers), "every backbone layer's four GEMMs came in as Q4_K planes")
            t |> success(mk.mimi.dec_tf.layers[0].ffn1.kq_fmt == 4 && mk.mimi.enc_tf.layers[0].in_proj.kq_fmt == 4, "the codec transformers' matrices too")
            t |> success(mk.head.blocks[0].mlp1.q8 && mk.head.final_linear.q8 && mk.head.cond_embed.q8 && mk.head.input_proj.q8, "the flow head's matrices came in as Q8_0 blocks, its 32-wide input projection included")
            t |> success(!mk.speaker_proj.q8 && mk.speaker_proj.kq_fmt == 0, "the speaker projection stays f32")
            t |> success(mk.text_kq.kq_fmt == 4 && mk.text_kq.nout == 4001l && empty(mk.text_emb.a), "the Q4_K embedding table serves as its own planes, with no f32 copy")
            kq_codec_convs_form(t, mk.mimi)
            // the same file on the q8 lane: every Q4_K tensor dequantized and requantized to Q8_0 (a
            // re-encode of the same values), so the two lanes differ by that re-encode and their
            // activation quants; the head is the same Q8_0 blocks on both
            set_pocket_q8(true)
            var inscope mq <- pocket_minted(kqpath)
            t |> success(mq.backbone.layers[0].in_proj.q8 && mq.backbone.layers[0].in_proj.kq_fmt == 0, "pinned q8, the K-quant tensor is Q8_0 blocks")
            t |> success(!conv1d_host_halves(mq.mimi.dec_in) && !empty(mq.mimi.dec_in.wk), "pinned q8, a codec conv is floats: the halves are the unpinned lane's (the control)")
            // the exact lane over the K-quant file: dequantized f32 planes, the head dequantized too -
            // the one load whose head is not the Q8_0 route, so it is what pins that route
            set_pocket_q8(false)
            var inscope m32 <- pocket_minted(kqpath)
            t |> success(!m32.q8 && m32.backbone.layers[0].in_proj.kq_fmt == 0 && !m32.backbone.layers[0].in_proj.q8, "pinned f32, the K-quant tensor is an f32 plane")
            t |> success(!m32.head.blocks[0].mlp1.q8, "pinned f32, the head is f32 too")
            t |> success(m32.text_kq.kq_fmt == 0 && long_length(m32.text_emb.a) == 4001l * m32.backbone.d, "pinned f32, the table is the file's planes dequantized")
            {   // a prompt's rows off the planes are the dequantized table's rows, bit for bit
                let ids <- [0l, 1l, 17l, 2048l, 4000l]
                var inscope sk = PocketScratch()
                var inscope sf = PocketScratch()
                pocket_prompt_embed(mk, ids, sk)
                pocket_prompt_embed(m32, ids, sf)
                let next <- [1l, 2l, 18l, 2049l, 3999l]
                var inscope sn = PocketScratch()
                pocket_prompt_embed(m32, next, sn)
                let differing = mismatch_exact(sk.rows, sf.rows)
                let control = mismatch_exact(sk.rows, sn.rows)
                let peak = logits_maxabs(sf.rows)
                to_log(LOG_INFO, "pocket kq table, token ids {ids}: {differing} of {length(sk.rows)} elements differ from the dequantized table's rows, peak {peak}; against ids {next}, {control} differ\n")
                t |> equal(length(sk.rows), length(ids) * int(mk.backbone.d))
                t |> success(differing == 0 && peak > 0.0, "the planes' rows of five tokens equal the dequantized table's: {differing} elements differ, peak {peak}")
                t |> success(all_finite(sk.rows) && all_finite(sn.rows) && control > 0, "and the next tokens' rows are other rows ({control} elements differ)")
                t |> equal(pocket_text_rows(mk), 4001l, "the plane table answers its rows")
            }
            // the f16 file on its f32 lane: the reference the whole small form is measured against
            var inscope mf <- pocket_minted(path)
            t |> success(!mf.q8 && !mf.backbone.layers[0].in_proj.q8, "the f16 reference serves its f32 lane")
            reset_pocket_q8()
            var compared = 0
            for (c in man.cases) {
                continue if (!c.stages || c.voice != "alba")
                compared++
                kq_lanes_case(t, c, man, mk, mq, m32, mf, sc)
                break
            }
            t |> success(compared > 0, "the oracle manifest carries a stages case in alba - the lanes were compared")
            kq_clone_over_roster(t, kqpath)
        }
    }
}

// the three lanes of the small file on one oracle case: kq against q8 at the q8 bar (with the
// poisoned control), kq against the exact lane (the head's Q8_0 route), the f16 reference logged;
// then the stored roster against the reference encoder (the f16 file on its f32 lane)
[cold_path]
def private kq_lanes_case(t : T?; c : PocketCase; man : PocketManifest; var mk, mq, m32, mf : PocketModel; var sc : PocketScratch) {
    var inscope a <- forced_latents(mk, c, man, sc)
    var inscope b <- forced_latents(mq, c, man, sc)
    bar_diff(t, "pocket {c.id} kq lane vs the q8 lane of the same file", a, b, Q8_FILE_BAR, BarMetric.rel_l2, 2.0)
    var inscope e <- forced_latents(m32, c, man, sc)
    t |> equal(length(a), length(e), "{c.id}: the kq and the exact lanes' teacher-forced latents")
    if (length(a) == length(e)) {
        let rel32 = rel_l2(a, e)
        to_log(LOG_INFO, "pocket {c.id} kq lane vs the exact lane of the same file: rel-l2 {rel32} (the head's Q8_0 route and the activation quants)\n")
        t |> success(rel32 < KQ_EXACT_BAR, "{c.id}: the kq lane and the exact lane of one file agree (rel-l2 {rel32})")
    }
    var inscope f <- forced_latents(mf, c, man, sc)
    to_log(LOG_INFO, "pocket {c.id} kq lane vs the f16 reference: rel-l2 {rel_l2_common(a, f)} (the format's loss; the rig is its gate)\n")
    var inscope dump <- load_tts_dump(path_join(oracle_dir(), c.file))
    // the head alone on its Q8_0 route - Q8_0 blocks and a Q8_0-quantized activation vector per
    // GEMV - fed the oracle's own conditioning and noise, against the oracle's frames
    var inscope x0 := dump["x0"].f
    var inscope hk <- head_over_frames(mk, sc, dump["cond"].f, x0, int64(c.n_frames))
    bar_diff(t, "pocket {c.id} the flow head on Q8_0 blocks vs the oracle's frames", hk, dump["x1"].f, KQ_HEAD_BAR, BarMetric.rel_l2, 2.0)
    var inscope lat, clip : array<float>
    pocket_prompt_pcm(mf, dump["voice_pcm"].f, clip)
    let frames = pocket_encode_latents(mf, clip, sc, lat)   // the f16 file's encoder, f32 weights: the parity rail's own; the kq file's carries Q4_K and Q8_0
    var inscope stored : array<float>
    mk.voice_latents |> get("alba") $(s) {
        stored := s
    }
    t |> equal(long_length(stored), frames * mk.latent_dim, "alba's stored frames are the clip's frame count")
    bar_diff(t, "{c.id} stored roster vs the reference encoder", stored, lat, ENCODER_BAR, BarMetric.of_peak)
}

// a clone over a roster name: alba re-registered from a clip keeps the roster at 19 and speaks
[cold_path]
def private kq_clone_over_roster(t : T?; kqpath : string) {
    var inscope mkf <- pocket_tts_minted(kqpath)
    var inscope clip : array<float>
    clip |> resize(24000 * 3)
    var r = TtsRng()
    rng_seed(r, 7ul)
    for (i in range(length(clip))) {
        clip[i] = 0.3 * sin(float(i) * 0.05) * (0.5 + 0.5 * rng_normal(r))
    }
    tts_register_voice(mkf, "alba", clip, 24000)
    var inscope ck <- caps(mkf)
    t |> equal(length(ck.voices), 19, "a clone under a roster name replaces the voice, the roster count stays")
    var inscope spoken <- synthesize(mkf, "The quick brown fox jumps over the lazy dog.", "alba")
    let st = speech_level(spoken.pcm)
    t |> success(st.finite && st.rms > 0.01, "the replaced roster voice speaks (rms {st.rms})")
}

// ===== the other five languages: one Q8_0 file each, its own tokenizer, one default voice =====

struct private PocketLang {
    code : string        // what caps reports
    config : string      // the package's config name: the oracle dir and the tokens fixture carry it
    voice : string
}

let private LANGS <- [PocketLang(code = "de", config = "german", voice = "juergen"), PocketLang(code = "es", config = "spanish", voice = "lola"),
                      PocketLang(code = "it", config = "italian", voice = "giovanni"), PocketLang(code = "pt", config = "portuguese", voice = "rafael"),
                      PocketLang(code = "fr", config = "french_24l", voice = "estelle")]

// one language's cells on `tm`, its published file of `form` (q8, or kq - the small form) with no lane pinned: the code
// the file carries is `L`'s, the tokenizer on its own sentences and the probes, the teacher-forced frames of every stage
// case, one sentence through the facade
[cold_path]
def private language_cells(t : T?; var tm : TtsModel; L : PocketLang; form : string) {
    let odir = path_join(models_dir(), "tts_oracle/pocket_{L.config}")
    var inscope man <- stocked_manifest(t, odir, "{L.config} {form}")
    return if (empty(man.cases))
    var inscope fx <- load_tokens_fixture("{get_das_root()}/modules/dasLLAMA/tests/_tts_fixtures/pocket_tokens_{L.config}.json")
    t |> equal(tm.pocket.lang, L.code, "{L.config} {form}: the language code")
    t |> equal(tm.pocket.default_voice, L.voice, "{L.config} {form}: the default voice")
    t |> equal(length(tm.pocket.voice_names), 1, "{L.config} {form}: one bundled voice")
    var bad = 0
    for (r in fx.rows) {
        var inscope ours <- pocket_text_ids(tm.pocket, r.prepared)
        if (!ids_equal(ours, r.ids)) {
            bad++
            to_log(LOG_ERROR, "pocket {L.config} {form} tokens {r.id} '{r.prepared}': ours [{ids_text(ours)}] '{spm_decode_ids(tm.pocket.tok, ours)}' reference [{ids_text(r.ids)}]\n")
        }
    }
    for (p in fx.probes) {
        var inscope ours <- pocket_text_ids(tm.pocket, p.text)
        if (!ids_equal(ours, p.ids)) {
            bad++
            to_log(LOG_ERROR, "pocket {L.config} {form} probe '{p.text}': ours [{ids_text(ours)}] '{spm_decode_ids(tm.pocket.tok, ours)}' reference [{ids_text(p.ids)}]\n")
        }
    }
    t |> equal(bad, 0, "{L.config} {form}: sentences and probes whose ids differ from the reference")
    var inscope sc = PocketScratch()
    var cases = 0
    for (c in man.cases) {
        continue if (!c.stages)
        var inscope lat <- forced_latents(tm.pocket, c, man, sc, odir)
        var inscope dump <- load_tts_dump(path_join(odir, c.file))
        // on the q8 lane an EOS logit near the threshold moves the frame count by one, and
        // teacher forcing keeps the frames comparable up to the shorter of the two runs
        let ours = long_length(lat) / tm.pocket.latent_dim
        let theirs = long_length(dump["latent"].f) / tm.pocket.latent_dim
        t |> success(abs(ours - theirs) <= 2l, "{L.config} {form} {c.id}: {ours} frames against the oracle's {theirs}")
        let n = min(long_length(lat), long_length(dump["latent"].f))
        var inscope a <- copy_span(lat, 0l, n)
        var inscope b <- copy_span(dump["latent"].f, 0l, n)
        bar_diff(t, "pocket {L.config} {form} {c.id} latents (teacher-forced)", a, b, Q8_RMS_BAR, BarMetric.rel_l2, rms(b))
        t |> success(speech_level(sc.wave).rms > 0.01, "{L.config} {form} {c.id}: the decoded frames carry speech")
        cases++
    }
    t |> success(cases > 0, "{L.config} {form}: {cases} oracle cases ran")
    var inscope c2 <- caps(tm)
    t |> equal(c2.langs[0], L.code, "{L.config} {form}: the facade reports the language")
    var inscope a <- synthesize(tm, fx.rows[0].prepared, L.voice)
    let st = speech_level(a.pcm)
    t |> success(st.finite && st.rms > 0.01, "{L.config} {form}: '{fx.rows[0].prepared}' speaks ({length(a.pcm)} samples, rms {st.rms})")
    to_log(LOG_INFO, "pocket {L.config} {form}: {timings_line(a.timings, a.sample_rate)}\n")
}

//! a prompt's rows as one form of the f16 file embeds them
struct private PromptRowsKept {
    rows : array<float>
}

//! what the f16 file's unpinned and f32 forms keep for `test_pocket_f16_table`
struct private F16TableKept {
    d : int64
    sh : PromptRowsKept   //! the halfword table's rows of five token ids
    sf : PromptRowsKept   //! the f32 table's rows of the same ids
    sn : PromptRowsKept   //! the f32 table's rows of the next ids: the control
}

def private f16_table_ids() : array<int64> => <- [0l, 1l, 17l, 2048l, 4000l]

def private f16_table_next_ids() : array<int64> => <- [1l, 2l, 18l, 2049l, 3999l]

// `test_pocket_f16_table` on the form with no lane pinned: the table is the file's halfwords, five tokens' rows kept
def private f16_table_halfwords(t : T?; mh : PocketModel; var kept : F16TableKept) {
    let d = mh.backbone.d
    t |> success(long_length(mh.text_h) == 2l * 4001l * d && empty(mh.text_emb.a), "unpinned, the F16 table is the file's halfwords ({long_length(mh.text_h)} bytes), with no f32 copy")
    let ids <- f16_table_ids()
    var inscope sh = PocketScratch()
    pocket_prompt_embed(mh, ids, sh)
    kept.d = d
    kept.sh.rows := sh.rows
    t |> equal(pocket_text_rows(mh), 4001l, "the halfword table answers its rows")
}

// `test_pocket_f16_table` on the f32 form: the table is floats, the same tokens' rows and the next tokens' kept
def private f16_table_floats(t : T?; mf : PocketModel; var kept : F16TableKept) {
    let d = mf.backbone.d
    t |> success(empty(mf.text_h) && long_length(mf.text_emb.a) == 4001l * d, "pinned f32, the table is floats")
    let ids <- f16_table_ids()
    let next <- f16_table_next_ids()
    var inscope sf = PocketScratch()
    var inscope sn = PocketScratch()
    pocket_prompt_embed(mf, ids, sf)
    pocket_prompt_embed(mf, next, sn)
    kept.sf.rows := sf.rows
    kept.sn.rows := sn.rows
    t |> equal(pocket_text_rows(mf), 4001l, "and so does the f32 one")
}

// the two forms' rows, compared once the block has dropped both
def private test_pocket_f16_table(t : T?; d : int64; sh, sf, sn : PromptRowsKept) {
    let ids <- f16_table_ids()
    let next <- f16_table_next_ids()
    let differing = mismatch_exact(sh.rows, sf.rows)
    let control = mismatch_exact(sh.rows, sn.rows)
    let peak = logits_maxabs(sf.rows)
    to_log(LOG_INFO, "pocket f16 table, token ids {ids}: {differing} of {length(sh.rows)} elements differ from the f32 table's rows, peak {peak}; against ids {next}, {control} differ\n")
    t |> equal(long_length(sh.rows), long_length(ids) * d)
    t |> success(differing == 0 && peak > 0.0, "the halfwords' rows of five tokens equal the f32 table's: {differing} elements differ, peak {peak}")
    t |> success(all_finite(sh.rows) && all_finite(sn.rows) && control > 0, "and the next tokens' rows are other rows ({control} elements differ)")
}

[test(description = "Each of the five other-language Pocket files, the Q8_0 one and its K-quant small form, reports its code and one default voice, tokenizes its corpus and probes id for id with the reference, holds teacher-forced latents at rel-l2 0.5 within 2 frames, and speaks through the facade")]
def test_pocket_languages(t : T?) {
    with_dasllama_jobque_() {
        with_model_once(t, "tts", "pocket-tts-de-q8.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            language_cells(t, m, LANGS[0], "q8")
        }
        with_model_once(t, "tts", "pocket-tts-de-kq.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            language_cells(t, m, LANGS[0], "kq")
        }
        with_model_once(t, "tts", "pocket-tts-es-q8.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            language_cells(t, m, LANGS[1], "q8")
        }
        with_model_once(t, "tts", "pocket-tts-es-kq.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            language_cells(t, m, LANGS[1], "kq")
        }
        with_model_once(t, "tts", "pocket-tts-it-q8.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            language_cells(t, m, LANGS[2], "q8")
        }
        with_model_once(t, "tts", "pocket-tts-it-kq.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            language_cells(t, m, LANGS[2], "kq")
        }
        with_model_once(t, "tts", "pocket-tts-pt-q8.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            language_cells(t, m, LANGS[3], "q8")
        }
        with_model_once(t, "tts", "pocket-tts-pt-kq.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            language_cells(t, m, LANGS[3], "kq")
        }
        with_model_once(t, "tts", "pocket-tts-fr-q8.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            language_cells(t, m, LANGS[4], "q8")
        }
        with_model_once(t, "tts", "pocket-tts-fr-kq.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            language_cells(t, m, LANGS[4], "kq")
        }
    }
}

struct private PocketSmall {
    config : string      //! the package's config name: the oracle dir carries it
    file : string        // the published file's stem
    ref : string         //! the f32 reference's stem (`--keep-f32`; the oracle's exact lane)
    kv_heads : int64
    attn_dim : int64
    flow : PocketFlow
    q8_file : bool
    codec_seat : bool    //! the codec seat serves the decoder (32-wide heads; a stage off the 8-run lattice through the im2col route)
    frames_seat : bool   //! the frames seat serves the backbone and head (grouped keys, the bottleneck row, the time-free tail)
    prompt_seat : bool   //! the prompt seat serves the backbone's rows form (a residual off the 32 lattice through the expanded rows)
}

let private SMALL <- [PocketSmall(config = "english_18m_2026-10", file = "pocket-tts-en-18m-q8", ref = "pocket-tts-en-18m", kv_heads = 8l, attn_dim = 512l, flow = PocketFlow.drifting, q8_file = true, codec_seat = true, frames_seat = true, prompt_seat = true),
                      PocketSmall(config = "english_7m_2026-10", file = "pocket-tts-en-7m-q8", ref = "pocket-tts-en-7m", kv_heads = 2l, attn_dim = 512l, flow = PocketFlow.drifting, q8_file = true, codec_seat = true, frames_seat = true, prompt_seat = true),
                      PocketSmall(config = "english_2m_2026-10", file = "pocket-tts-en-2m", ref = "pocket-tts-en-2m-f32", kv_heads = 1l, attn_dim = 192l, flow = PocketFlow.pointwise, q8_file = false, codec_seat = true, frames_seat = true, prompt_seat = true)]

def private small_fixture_path() : string => "{get_das_root()}/modules/dasLLAMA/tests/_tts_fixtures/pocket_tokens_english_2026-10.json"


//! the small model's shape as the file declares it, and the 4.0.1 driver rules the converter wrote
def private small_shape_cells(t : T?; m : PocketModel; S : PocketSmall) {
    let tag = S.config
    t |> equal(m.language, S.config, "{tag}: the config name")
    t |> equal(m.lang, "en", "{tag}: English")
    t |> equal(m.backbone.kv_heads, S.kv_heads, "{tag}: key-value heads")
    t |> equal(m.backbone.attn_dim, S.attn_dim, "{tag}: the queries' width")
    t |> equal(m.backbone.dh, 64l, "{tag}: 64-wide heads")
    t |> equal(int(m.head.flow), int(S.flow), "{tag}: the head's sampling rule")
    t |> equal(long_length(m.head.time_const.a), 0l, "{tag}: a time-free head bakes no timestep constant")
    t |> equal(m.z_proj.nout, 64l, "{tag}: the 64-wide bottleneck before the head and the EOS logit")
    t |> equal(m.cond_dim, 64l, "{tag}: the conditioning row is the bottleneck's")
    t |> equal(m.head.cond_embed.nin, 64l, "{tag}: the head conditions on it")
    t |> equal(m.out_eos.nin, 64l, "{tag}: so does the EOS logit")
    let rank = m.text_proj.nin
    if (rank == 0l) {   // a file that stores the table whole: floats on a pinned lane, else the file's halfwords or K-quant planes
        let whole = long_length(m.text_emb.a) + long_length(m.text_h) / 2l + (m.text_kq.kq_fmt != 0 ? m.text_kq.nout * m.text_kq.nin : 0l)
        t |> equal(whole, 4001l * m.backbone.d, "{tag}: the text table is the file's, the backbone's width, in one form")
    } else {   // a low-rank table stays low-rank, and a prompt's rows are the multiplied-out table's rows
        t |> success(empty(m.text_emb.a) && long_length(m.text_low.a) == 4001l * rank && m.text_proj.nout == m.backbone.d,
            "{tag}: the text table stays low-rank - 4001 rows of {rank} and a projection to the backbone's {m.backbone.d}")
        let d = m.backbone.d
        var inscope full : array<float>
        linear_rows(m.text_proj, m.text_low.a, 4001l, full)
        let ids <- [0l, 3l, 250l, 4000l]
        var inscope sp = PocketScratch()
        pocket_prompt_embed(m, ids, sp)
        let asked = long_length(ids) * d
        var inscope want <- [for (i in range64(asked)); full[ids[i / d] * d + i % d]]
        var inscope next <- [for (i in range64(asked)); full[(ids[i / d] + 1l) % 4001l * d + i % d]]
        let off = span_maxdiff(sp.rows, want, 0, 0, length(want)).diff
        let peak = logits_maxabs(want)
        let shifted = span_maxdiff(sp.rows, next, 0, 0, length(next)).diff
        to_log(LOG_INFO, "{tag}: low-rank table, token ids {ids}: off {off} against the multiplied-out table, peak {peak}; against the next rows {shifted}\n")
        t |> success(peak > 0.0 && off <= 1.0e-5 * peak, "{tag}: four tokens' rows through the projection are the whole table's: off {off}, peak {peak}")
        t |> success(all_finite(sp.rows) && shifted > 1.0e-5 * peak, "{tag}: the next tokens' rows land outside that bound (the compare's control): {shifted}")
        t |> equal(pocket_text_rows(m), 4001l, "{tag}: the low-rank table answers its rows")
    }
    t |> equal(m.mimi.dec_tf.d, 128l, "{tag}: the narrow codec decoder transformer")
    let dec_in & = unsafe(m.mimi.dec_tf.layers[0].in_proj)
    t |> equal(dec_in.q8 || dec_in.kq_fmt != 0, m.q8, "{tag}: the codec decoder transformer's matrices, on the 32 lattice, take the lane's quants whatever the file stores them as")
    t |> equal(m.mimi.upsample.cin, 128l, "{tag}: the upsampler is depthwise over the decoder's width")
    t |> equal(m.mimi.enc_tf.d, 512l, "{tag}: the encoder is the 100M model's")
    t |> equal(m.eos_threshold, -1.0, "{tag}: the config's EOS threshold")
    t |> equal(m.min_frames_before_eos, 6l, "{tag}: EOS ignored on the first six frames")
    t |> equal(m.fade_in_samples, 120l, "{tag}: a 5 ms fade-in")
    t |> success(m.prompt_end_on_pause, "{tag}: the voice clip ends on a pause")
    t |> equal(length(m.replace_chars), 4, "{tag}: the dashes and the curly apostrophes are replaced")
    t |> equal(length(m.voice_names), 19, "{tag}: the English roster")
    t |> success(m.cloning, "{tag}: the encoder is inside")
}

//! the f32-lane rail on the f32 reference: external-reference compares against the oracle's dumps (the prompt trim, the encoder, the voice state, the codec over the oracle's latents (one-shot, no fade), the teacher-forced frames and faded waveform, the head alone), then the GPU seats' GPU-vs-CPU compares
def private small_parity_cells(t : T?; m : PocketModel; S : PocketSmall; man : PocketManifest; odir : string; var sc : PocketScratch;
                               var kept : PocketCpuKept) {
    var done = 0
    for (c in man.cases) {
        continue if (!c.stages || c.voice != "alba")
        let tag = "{S.config} {c.id} {c.voice}"
        var inscope dump <- load_tts_dump(path_join(odir, c.file))
        if (!kept.device) {
            with_cpu_home_() {
                if (done == 0) {
                    voice_prompt_cells(t, m, dump, c.voice_frames, sc, tag)
                }
                var inscope wave : array<float>
                pocket_decode_latents(m, dump["latent"].f, int64(c.n_frames), sc, wave)
                to_log(LOG_INFO, "pocket {tag}: codec decode rel-l2 {rel_l2_common(wave, dump["waveform_oneshot"].f)} against the oracle's one-shot decode\n")
                bar_diff(t, "{tag} codec decode", wave, dump["waveform_oneshot"].f, CODEC_BAR, BarMetric.of_peak)
                bar_off_row(t, "{tag} codec decode", wave, dump["waveform_oneshot"].f, CODEC_BAR, int64(m.sample_rate) / 100l)
            }
        }
        if (S.codec_seat) {
            static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
                codec_served_leg(t, m, "{tag} codec seat", dump["latent"].f, int64(c.n_frames), GPU_CODEC_BAR, sc, kept)
            }
        }
        var inscope k <- turn_case(t, m, c, man, sc, kept, tag, odir)
        if (!kept.device) {
            small_forced_cells(t, m, c, k, tag, sc)
        }
        static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
            if (S.frames_seat) {
                var inscope leg <- frames_seat_leg(t, m, k, "{tag} frames seat", GPU_FRAME_BAR, true, sc, kept)
                t |> success(leg.fc != 0l, "{tag}: the frames seat served the teacher-forced case, or declined with its skip")
            }
            if (S.prompt_seat) {
                prompt_seat_leg(t, m, k, "{tag} prompt seat", GPU_PROMPT_BAR, sc, kept)
            }
        }
        done++
        break if (done >= 2)
    }
    t |> success(done > 0, "{S.config}: at least one stage case ran")
}

//! a small model's teacher-forced case `k` on the CPU home against the oracle: the token and frame counts, the flow head on
//! the oracle's conditioning, the conditioning, EOS logits, latents and waveform within their bars, each with its one-row control
def private small_forced_cells(t : T?; m : PocketModel; c : PocketCase; var k : ForcedCase; tag : string; var sc : PocketScratch) {
    with_cpu_home_() {
        t |> equal(length(k.ids), c.n_tokens, "{tag}: token count")
        let frames = forced_frames(m, k, k.x0, k.x1, sc)
        t |> equal(int(frames), c.n_frames, "{tag}: frame count under teacher forcing")
        var inscope rows <- frame_rows(m, sc, frames)
        var inscope head_x1 <- head_over_frames(m, sc, k.dump["cond"].f, k.x0, frames)
        bar_diff(t, "{tag} flow head on the oracle's conditioning", head_x1, k.x1, FRAME_BAR, BarMetric.of_peak)
        bar_diff(t, "{tag} backbone conditioning (teacher-forced)", rows.conds, k.dump["cond"].f, FRAME_BAR, BarMetric.of_peak)
        bar_diff(t, "{tag} eos logits (teacher-forced)", rows.eos, k.dump["eos_logit"].f, FRAME_BAR, BarMetric.of_peak)
        bar_diff(t, "{tag} latents (teacher-forced)", rows.lat, k.dump["latent"].f, FRAME_BAR, BarMetric.of_peak)
        bar_off_row(t, "{tag} latents (teacher-forced)", rows.lat, k.dump["latent"].f, FRAME_BAR, m.latent_dim)
        to_log(LOG_INFO, "pocket {tag}: teacher-forced waveform rel-l2 {rel_l2_common(sc.wave, k.dump["waveform"].f)} against the oracle's\n")
        bar_diff(t, "{tag} waveform (teacher-forced, faded in)", sc.wave, k.dump["waveform"].f, CODEC_BAR * 4.0, BarMetric.of_peak)
        bar_off_row(t, "{tag} waveform (teacher-forced, faded in)", sc.wave, k.dump["waveform"].f, CODEC_BAR * 4.0, int64(m.sample_rate) / 100l)
        t |> equal(sc.wave[0], 0.0, "{tag}: the chunk's first sample is faded to zero")
        to_log(LOG_INFO, "pocket {tag}: {timings_line(k.tm, m.sample_rate)}\n")
    }
}

//! a bar's control over the inputs: the reference one row off (its rows rotated by `row` elements) lands outside the of-peak bar
def private bar_off_row(t : T?; tag : string; ours, ref : array<float>; bar : float; row : int64) {
    let n = long_length(ref)
    return if (n < 2l * row || long_length(ours) != n)
    var inscope off <- [for (i in range64(n)); ref[(i + row) % n]]
    check_exceeds(t, "{tag}: the reference one row off", ours, off, Bar(kind = BarKind.rel_of_max, rel = bar))
}

//! a cache's filled rows as the oracle lays them out: [2][positions][heads][dh]
def private cache_rows(kc : TtsKvCache; tt : int64) : array<float> {
    var inscope ours : array<float>
    let per = tt * kc.heads * kc.dh
    ours |> resize(2l * per)
    unsafe {
        kv_cache_read_rows(kc, 0l, tt, 0l, addr(ours[0]), addr(ours[per]))
    }
    return <- ours
}

// the published file's CPU image: its served lane's teacher-forced latents against the oracle at the q8 bar and the
// tokenizer on the 2026-10 fixture, on the CPU home
[cold_path]
def private small_published_cpu_cells(t : T?; var tm : TtsModel; S : PocketSmall) {
    let odir = path_join(models_dir(), "tts_oracle/pocket_{S.config}")
    var inscope man <- stocked_manifest(t, odir, S.config)
    return if (empty(man.cases))
    var inscope fx <- load_tokens_fixture(small_fixture_path())
    var inscope sc = PocketScratch()
    with_gpu_cell() {
        defer() {
            reset_pocket_q8()
        }
        reset_pocket_q8()
        let q8_lane = pocket_serves_q8()   //! the unpinned default lane, read before the load
        with_cpu_home_() {
            t |> equal(tm.pocket.backbone.layers[0].in_proj.q8, q8_lane && S.q8_file, "{S.config}: the published file's backbone GEMMs serve {S.q8_file ? "Q8_0 blocks on the q8 lane" : "f32 planes (its widths are off the 32 lattice)"}")
            var bad = 0
            for (r in fx.rows) {
                var inscope ours <- pocket_text_ids(tm.pocket, r.prepared)
                bad += ids_equal(ours, r.ids) ? 0 : 1
            }
            for (p in fx.probes) {
                var inscope ours <- pocket_text_ids(tm.pocket, p.text)
                bad += ids_equal(ours, p.ids) ? 0 : 1
            }
            t |> equal(bad, 0, "{S.config}: sentences and probes whose ids differ from the reference")
            prepared_probes(t, tm.pocket, fx, S.config)
            for (c in man.cases) {
                continue if (!c.stages || c.voice != "alba")
                var inscope lat <- forced_latents(tm.pocket, c, man, sc, odir)
                var inscope dump <- load_tts_dump(path_join(odir, c.file))
                let n = min(long_length(lat), long_length(dump["latent"].f))
                var inscope a <- copy_span(lat, 0l, n)
                var inscope b <- copy_span(dump["latent"].f, 0l, n)
                bar_diff(t, "pocket {S.config} {c.id} published file latents (teacher-forced)", a, b, Q8_RMS_BAR, BarMetric.rel_l2, rms(b))
                break
            }
        }
    }
}

// the published file as a load serves it: the chunker on the 2026-10 fixture and one sentence through the facade with the
// GPU seats armed, every seat serving
[cold_path]
def private small_published_cells(t : T?; var tm : TtsModel; S : PocketSmall) {
    let odir = path_join(models_dir(), "tts_oracle/pocket_{S.config}")
    var inscope man <- stocked_manifest(t, odir, S.config)
    return if (empty(man.cases))
    var inscope fx <- load_tokens_fixture(small_fixture_path())
    with_dasllama_jobque_() {
        var inscope c2 <- caps(tm)
        t |> success(c2.cloning && length(c2.voices) == 19 && c2.langs[0] == "en", "{S.config}: the facade reports a cloning English model with the roster")
        chunk_probes(t, tm, fx, S.config)
        static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
            {
                let d0 <- gpu_declines()
                let c0 = pocket_gpu_stats("codec")
                let f0 = pocket_gpu_stats("frames")
                let p0 = pocket_gpu_stats("prompt")
                var inscope a <- synthesize(tm, fx.rows[0].prepared, "alba")
                let st = speech_level(a.pcm)
                t |> success(st.finite && st.rms > 0.01, "{S.config}: '{fx.rows[0].prepared}' speaks with the seats armed ({length(a.pcm)} samples, rms {st.rms})")
                let d1 <- gpu_declines()
                if ((d1?["device"] ?? 0l) > (d0?["device"] ?? 0l)) {
                    t |> skip("{S.config}: no GPU device serves the seats (declines {d1})")
                } else {
                    let c1 = pocket_gpu_stats("codec")
                    let seats_declined = (S.codec_seat ? 0l : 1l) + (S.frames_seat ? 0l : 1l) + (S.prompt_seat ? 0l : 1l)
                    t |> success((d1?["shape"] ?? 0l) - (d0?["shape"] ?? 0l) >= seats_declined, "{S.config}: {seats_declined} seat(s) decline the small shapes by shape")
                    if (S.codec_seat) {
                        t |> equal(c1.served - c0.served, 1, "{S.config}: the codec seat served the chunk (declines {d1})")
                    }
                    if (S.frames_seat) {
                        t |> equal(pocket_gpu_stats("frames").served - f0.served, 1, "{S.config}: the frames seat served the chunk (declines {d1})")
                    }
                    if (S.prompt_seat) {
                        t |> equal(pocket_gpu_stats("prompt").served - p0.served, 1, "{S.config}: the prompt seat served the chunk (declines {d1})")
                    }
                }
                to_log(LOG_INFO, "pocket {S.config} published: {timings_line(a.timings, a.sample_rate)}\n")
            }
        } else {
            var inscope a <- synthesize(tm, fx.rows[0].prepared, "alba")
            let st = speech_level(a.pcm)
            t |> success(st.finite && st.rms > 0.01, "{S.config}: '{fx.rows[0].prepared}' speaks ({length(a.pcm)} samples, rms {st.rms})")
        }
    }
}

[cold_path]
//! the frames admission's clauses the small backbones added, each refused alone on the loaded model and the model put back: the
//! bottleneck's widths, the conditioning row's lattice, a time-free head carrying a time constant; and the slab key moving with the row
def private small_admission_cells(t : T?; var m : PocketModel; S : PocketSmall) {
    let admits = tts_pk_frames_ok(m, 64l, 4096l) $(l : TtsLinear) : bool {
        return tts_lin_ok(l)
    }
    t |> success(admits, "{S.config}: the loaded model is admitted")
    m.cond_dim += 2l
    t |> success(!tts_pk_frames_ok(m, 64l, 4096l) $(l : TtsLinear) : bool {
        return tts_lin_ok(l)
    }, "{S.config}: a conditioning row off the 4 lattice is refused")
    m.cond_dim -= 2l
    m.z_proj.nin += 4l
    t |> success(!tts_pk_frames_ok(m, 64l, 4096l) $(l : TtsLinear) : bool {
        return tts_lin_ok(l)
    }, "{S.config}: a bottleneck not reading the residual's width is refused")
    m.z_proj.nin -= 4l
    m.head.time_const.a |> push(0.0)
    t |> success(!tts_pk_frames_ok(m, 64l, 4096l) $(l : TtsLinear) : bool {
        return tts_lin_ok(l)
    }, "{S.config}: a time-free head carrying a time constant is refused")
    m.head.time_const.a |> pop()
}

//! A Pocket text of 400 words with no mark in it is cut at its spaces into chunks of at most POCKET_HARD_TOKENS tokens with
//! every word kept in order, and a 60-word run under that cap stays one chunk: on `m`, the published q8 file's CPU image
[cold_path]
def private test_pocket_hard_split(t : T?; m : PocketModel) {
    var inscope run <- pocket_chunks(m, join([for (_i in range(400)); "alpha"], " "))
    var words = 0
    var longest = 0
    for (c in run) {
        var inscope ids <- pocket_text_ids(m, c)
        longest = max(longest, length(ids))
        var inscope ws <- split(c, " ")
        for (w in ws) {
            words += starts_with(w, "alpha") || starts_with(w, "Alpha") ? 1 : 0
        }
    }
    t |> success(length(run) >= 2, "a 400-word run with no mark is cut ({length(run)} chunks)")
    t |> success(longest <= POCKET_HARD_TOKENS * 11 / 10, "no chunk is past the cap ({longest} tokens against {POCKET_HARD_TOKENS}, a word's tokens counted on its own)")
    t |> equal(words, 400, "every word is in a chunk")
    var inscope whole <- pocket_chunks(m, join([for (_i in range(60)); "alpha"], " "))
    t |> equal(length(whole), 1, "a 60-word run under the cap stays one chunk (the cut's control)")
}

//! the chunker's decimal rule over the two tokens about a mark: a decimal point inside a number never ends a chunk, a point
//! followed by a space does
def private small_decimal_cells(t : T?; m : PocketModel; S : PocketSmall) {
    var inscope chunks <- pocket_chunks(m, "The ratio reads 3.14 in the book. The ratio reads 3.14 in the book. The ratio reads 3.14 in the book.", 12)
    var split = 0
    var whole = 0
    for (c in chunks) {
        split += ends_with(c, "3.") ? 1 : 0
        whole += find(c, "3.14") >= 0 ? 1 : 0
    }
    t |> success(length(chunks) >= 3 && split == 0 && whole >= 3, "{S.config}: no chunk ends inside a decimal ({length(chunks)} chunks, {whole} carry 3.14 whole)")
    var inscope spaced <- pocket_chunks(m, "The ratio reads 3. 14 in the book. The ratio reads 3. 14 in the book. The ratio reads 3. 14 in the book.", 12)
    var ends = 0
    for (c in spaced) {
        ends += ends_with(c, "3.") ? 1 : 0
    }
    t |> success(ends >= 1, "{S.config}: a point before a space is a sentence end (the control: {length(spaced)} chunks, {ends} end at 3.)")
}

// a small model's cells on `m`, the f32 form of its f32 reference file
[cold_path]
//! a small model's reference lane on one turn (`kept`): on the CPU image its shape, admission and decimal cells and the CPU
//! legs of its parity cells, kept; on the device image the seats against them
def private small_reference_cells(t : T?; var m : PocketModel; S : PocketSmall; var kept : PocketCpuKept) {
    let odir = path_join(models_dir(), "tts_oracle/pocket_{S.config}")
    var inscope man <- stocked_manifest(t, odir, S.config)
    return if (empty(man.cases))
    pocket_lane_cell(PocketLane.f32) {
        t |> success(!m.q8, "{S.config}: the reference lane serves f32")
        if (!kept.device) {
            with_cpu_home_() {
                small_shape_cells(t, m, S)
                small_admission_cells(t, m, S)
                small_decimal_cells(t, m, S)
            }
        }
        var inscope sc = PocketScratch()
        small_parity_cells(t, m, S, man, odir, sc, kept)
    }
}

[test(description = "Each small Pocket model (18M, 7M, 2M) loads its declared shape and driver rules, refuses each broken frames-admission clause, keeps decimals in one chunk, holds the oracle's stage bars and GPU seat bars, and its published file tokenizes exactly and speaks; the 18M published file keeps the two voice states used last: a third voice frees the least recently used and never the one a repeat just touched, and a freed voice rebuilt from its stored frames speaks the same samples, another voice's differing as the control")]
def test_pocket_small_models(t : T?) {
    with_dasllama_jobque_() {
        let lacks = tts_dev_why()
        {
            var inscope kept = PocketCpuKept()
            var inscope forms <- ["f32@cpu"]
            add_served_forms(t, forms, "pocket-tts-en-18m.gguf", ["f32"], lacks)
            with_model_once(t, "tts", "pocket-tts-en-18m.gguf", forms, @@pocket_form) $(var m; form) {
                small_reference_turn(t, m, form, SMALL[0], kept)
            }
        }
        with_model_once(t, "tts", "pocket-tts-en-18m-q8.gguf", ["native@cpu", "native"], @@pocket_form) $(var m; form) {
            small_published_turn(t, m, form, SMALL[0])
            if (form == "native") {
                pocket_cell(t, "test_pocket_voice_state_cap", m, @@test_pocket_voice_state_cap)
            }
        }
        {
            var inscope kept = PocketCpuKept()
            var inscope forms <- ["f32@cpu"]
            add_served_forms(t, forms, "pocket-tts-en-7m.gguf", ["f32"], lacks)
            with_model_once(t, "tts", "pocket-tts-en-7m.gguf", forms, @@pocket_form) $(var m; form) {
                small_reference_turn(t, m, form, SMALL[1], kept)
            }
        }
        with_model_once(t, "tts", "pocket-tts-en-7m-q8.gguf", ["native@cpu", "native"], @@pocket_form) $(var m; form) {
            small_published_turn(t, m, form, SMALL[1])
        }
        {
            var inscope kept = PocketCpuKept()
            var inscope forms <- ["f32@cpu"]
            add_served_forms(t, forms, "pocket-tts-en-2m-f32.gguf", ["f32"], lacks)
            with_model_once(t, "tts", "pocket-tts-en-2m-f32.gguf", forms, @@pocket_form) $(var m; form) {
                small_reference_turn(t, m, form, SMALL[2], kept)
            }
        }
        with_model_once(t, "tts", "pocket-tts-en-2m.gguf", ["native@cpu", "native"], @@pocket_form) $(var m; form) {
            small_published_turn(t, m, form, SMALL[2])
        }
    }
}

//! a small model's reference form on its turn: `f32@cpu` the CPU image's cells and CPU legs kept in `kept`, `f32` the seats
def private small_reference_turn(t : T?; var m : TtsModel; form : string; S : PocketSmall; var kept : PocketCpuKept) {
    pocket_form_is(t, m, form)
    kept.device = form == "f32"
    small_reference_cells(t, m.pocket, S, kept)
}

//! a small model's published form on its turn: `native@cpu` the CPU image's cells, `native` the image a load serves
def private small_published_turn(t : T?; var m : TtsModel; form : string; S : PocketSmall) {
    pocket_form_is(t, m, form)
    if (form == "native@cpu") {
        small_published_cpu_cells(t, m, S)
    } else {
        small_published_cells(t, m, S)
    }
}

//! the reward-tuned twins: the same shapes and rules, one sentence each through the facade
[test(description = "Each stocked reward-tuned small Pocket twin reports a _refl_2026-10 config with the six-frame EOS guard and speaks a sentence as finite audio with rms above 0.01")]
def test_pocket_small_refl(t : T?) {
    with_dasllama_jobque_() {
        with_model_once(t, "tts", "pocket-tts-en-18m-refl-q8.gguf", ["native"], @@pocket_form) $(var tm; form) {
            pocket_form_is(t, tm, form)
            reward_tuned_cells(t, tm, "pocket-tts-en-18m-refl-q8")
        }
        with_model_once(t, "tts", "pocket-tts-en-7m-refl-q8.gguf", ["native"], @@pocket_form) $(var tm; form) {
            pocket_form_is(t, tm, form)
            reward_tuned_cells(t, tm, "pocket-tts-en-7m-refl-q8")
        }
        with_model_once(t, "tts", "pocket-tts-en-2m-refl.gguf", ["native"], @@pocket_form) $(var tm; form) {
            pocket_form_is(t, tm, form)
            reward_tuned_cells(t, tm, "pocket-tts-en-2m-refl")
        }
    }
}

// a reward-tuned twin's cells on `tm`, its file `stem` with no lane pinned
[cold_path]
def private reward_tuned_cells(t : T?; var tm : TtsModel; stem : string) {
    t |> success(tm.pocket.language |> ends_with("_refl_2026-10"), "{stem}: a reward-tuned 2026-10 config")
    t |> equal(tm.pocket.min_frames_before_eos, 6l, "{stem}: the 4.0.1 driver rules")
    var inscope a <- synthesize(tm, "The quick brown fox jumps over the lazy dog.", "alba")
    let st = speech_level(a.pcm)
    t |> success(st.finite && st.rms > 0.01, "{stem}: speaks ({length(a.pcm)} samples, rms {st.rms})")
}

[cold_path]
def private test_pocket_facade(t : T?; var tm : TtsModel) {
    facade_smoke_cell(t, tm, gguf_path(), false, 19) $(var m : TtsModel; c : TtsCaps) {
        t |> success(c.cloning, "a Pocket model clones")
        t |> success(!c.speed, "a Pocket model has no speed to honour")
        t |> equal(length(c.langs), 1)
        t |> equal(c.langs[0], "en")
        t |> equal(c.voice_langs[0], "en")
        t |> equal(tts_voice_lang(m, "alba"), "en")
        // the chunker: the reference's own chunk lists over multi-sentence texts
        var inscope fx <- load_tokens_fixture()
        chunk_probes(t, m, fx, "english_2026-04")
        // one sentence spoken
        var inscope a <- synthesize(m, "The quick brown fox jumps over the lazy dog.", "alba")
        let st = speech_level(a.pcm)
        t |> success(st.finite, "the PCM is finite")
        t |> success(st.rms > 0.01, "the PCM carries speech (rms {st.rms})")
        t |> success(length(a.pcm) >= 24000 && length(a.pcm) <= 24000 * 8, "speech length {length(a.pcm)} samples")
        t |> equal(a.timings.samples, long_length(a.pcm))
        t |> success(a.timings.backbone_us > 0l && a.timings.codec_us > 0l && a.timings.bert_us == 0l, "the family's own stages carry the time")
        to_log(LOG_INFO, "pocket facade: {timings_line(a.timings, a.sample_rate)}\n")
        // a cloned voice: the checked-in reference clip under a new name speaks and is listed
        var inscope clip <- load_audio_mono("{get_das_root()}/modules/dasLLAMA/models/jfk_ask_not.wav", 24000)
        t |> success(!empty(clip), "the checked-in reference clip is the clone's source")
        tts_register_voice(m, "cloned", clip, 24000)
        var inscope c2 <- caps(m)
        t |> equal(length(c2.voices), 20, "the cloned voice joined the roster")
        t |> success(key_exists(m.pocket.voice_latents, "cloned") && !key_exists(m.pocket.voices, "cloned"), "and keeps its clip's latent frames, not the clip")
        var inscope b <- synthesize(m, "Hello from a cloned voice.", "cloned")
        t |> success(speech_level(b.pcm).rms > 0.01, "the cloned voice speaks")
        pocket_refusals(t, m, clip)
    }
}

// an unknown voice, a speed, a phoneme request and a clip at the wrong rate are each refused by name
def private pocket_refusals(t : T?; var m : TtsModel; clip : array<float>) {
    var why = panic_text() {
        var inscope none <- synthesize(m, "x", "nobody")
    }
    t |> success(why |> find("unknown voice") >= 0, "an unknown voice is refused: {why}")
    why = panic_text() {
        var inscope none <- synthesize(m, "x", "alba", 1.5)
    }
    t |> success(why |> find("speed") >= 0, "a speed is refused: {why}")
    why = panic_text() {
        let ps = tts_phonemize(m, "x")
    }
    t |> success(why |> find("phonemes") >= 0, "phonemizing is refused: {why}")
    why = panic_text() {
        tts_register_voice(m, "wrong", clip, 16000)
    }
    t |> success(why |> find("16000") >= 0, "a clip at another rate is refused: {why}")
    var inscope long_clip : array<float>
    long_clip |> resize((POCKET_MAX_VOICE_SECONDS + 1l) * 24000l)
    why = panic_text() {
        tts_register_voice(m, "endless", long_clip, 24000)
    }
    t |> success(why |> find("{POCKET_MAX_VOICE_SECONDS} s") >= 0, "a clip past the cap is refused by the cap: {why}")
    var inscope c3 <- caps(m)
    t |> equal(find_index(c3.voices, "endless"), -1, "and left no half voice in the roster")
}

// the file shape a demo ships: one voice stored as its latent frames, the codec encoder left out
// (`convert_pocket.py --voices stuart_bell --no-cloning --kq`) - it speaks its roster from the
// stored frames, says it cannot clone, and refuses a clip by name; the 18m twin speaks the same
// samples as the full 18m-kq file, whose stuart_bell tensors it carries unchanged
[test(description = "A one-voice Pocket file without the codec encoder needs no packs, does not clone, speaks stuart_bell from stored frames and refuses a clip naming the missing encoder, and the 18M one-voice twin speaks bit-identical samples to the full 18M-kq file; on the one-voice file's image form a result says whether EOS ended generation: complete with the EOS threshold forced low, incomplete with its partial PCM kept once the threshold is forced high, in the one-shot and the streamed result alike, and a run that spent its frame budget leaves the next result complete and bit-identical")]
def test_pocket_no_encoder(t : T?) {
    var inscope a, b : array<float>
    var one_voice = false
    var full = false
    with_dasllama_jobque_() {
        with_model_once(t, "tts", "pocket-tts-en-stuart-kq.gguf", ["native", "image"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            if (form == "native") {
                no_encoder_cells(t, m, "pocket-tts-en-stuart-kq.gguf")
            } else {
                pocket_cell(t, "test_pocket_reports_generation_complete", m, @@test_pocket_reports_generation_complete)
            }
        }
        one_voice = with_model_once(t, "tts", "pocket-tts-en-18m-stuart-kq.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            no_encoder_cells(t, m, "pocket-tts-en-18m-stuart-kq.gguf")
            delete a
            a <- speak_line(m, "stuart_bell")
        }
        full = with_model_once(t, "tts", "pocket-tts-en-18m-kq.gguf", ["native"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            delete b
            b <- speak_line(m, "stuart_bell")
        }
    }
    return if (!one_voice || !full)
    t |> equal(length(a), length(b), "the one-voice file speaks as many samples as the full one")
    var md = 0.0
    for (x, y in a, b) { md = max(md, nan_wide_diff(x, y)) }
    t |> equal(md, 0.0, "and the same samples")
}

// the cells of `m`, the one-voice file `file` with no lane pinned
[cold_path]
def private no_encoder_cells(t : T?; var m : TtsModel; file : string) {
    let path = path_join(models_dir(), file)
    with_dasllama_jobque_() {
        t |> success(!tts_needs_packs(path), "a Pocket file needs no packs")
        var inscope c <- caps(m)
        t |> success(!c.cloning, "a file without the encoder does not clone")
        t |> success(!c.speed, "and has no speed to honour")
        t |> equal(length(c.voices), 1, "one voice in the roster")
        t |> equal(c.voices[0], "stuart_bell")
        t |> equal(length(c.langs), 1)
        t |> equal(c.langs[0], "en")
        var inscope a <- synthesize(m, "Whose woods these are I think I know.", "stuart_bell")
        let st = speech_level(a.pcm)
        t |> success(st.finite && st.rms > 0.01, "the stored voice speaks (rms {st.rms})")
        t |> success(length(a.pcm) >= 24000 && length(a.pcm) <= 24000 * 8, "speech length {length(a.pcm)} samples")
        var inscope clip : array<float>
        clip |> resize(24000)
        let why = panic_text() {
            tts_register_voice(m, "x", clip, 24000)
        }
        t |> success(why |> find("no codec encoder") >= 0, "a clip is refused by the missing encoder: {why}")
        var inscope c2 <- caps(m)
        t |> equal(length(c2.voices), 1, "and the roster is unchanged")
    }
}

//! The first difference drops the low end the leading silence and the breath sit in, so the lowest twentieth of the 100 ms window RMS reads the hiss in the pauses, not the speech above it.
def private quiet_floor_db(pcm : array<float>; rate : int) : float {
    let win = rate / 10
    let n = (length(pcm) - 1) / win
    var rms : array<float>
    rms |> reserve(n)
    for (i in range(n)) {
        var ssq = 0.0lf
        for (j in range(win)) {
            let v = pcm[i * win + j + 1] - pcm[i * win + j]
            ssq += double(v * v)
        }
        rms |> push(float(sqrt(ssq / double(win))))
    }
    rms |> sort()
    let k = max(1, n / 20)
    var acc = 0.0
    for (i in range(k)) {
        acc += rms[i]
    }
    return 20.0 * log10(max(acc / float(k), 1e-9))
}

//! one sentence as each pinned lane of the kq file renders it: what `test_pocket_quiet_floor` compares
struct private QuietFloorKept {
    a : TtsAudio = TtsAudio()   //! the q8 lane's render
    b : TtsAudio = TtsAudio()   //! the f32 lane's render
}

let private QUIET_FLOOR_TEXT = "The quick brown fox jumps over the lazy dog. Then it slept, and all was still."

// `test_pocket_quiet_floor` on a pinned form of the kq file - the q8 lane the cell measures, the f32 lane it is held
// against: the form serves that lane, and its render of the cell's sentence is kept in `into`
[cold_path]
def private quiet_floor_render(t : T?; var m : TtsModel; q8 : bool; var into : TtsAudio) {
    t |> success(m.pocket.q8 == q8, "the pinned {q8 ? "q8" : "f32"} lane serves")
    delete into
    into <- synthesize(m, QUIET_FLOOR_TEXT, "alba")
}

//! A per-frame parity bar reads the loud part of a frame, so the quiet floor is the only lane compare that catches a hiss in the silences.
def test_pocket_quiet_floor(t : T?; a, b : TtsAudio) {
    t |> success(length(a.pcm) >= 2 * a.sample_rate && length(b.pcm) >= 2 * b.sample_rate,
        "both renders carry seconds of audio ({length(a.pcm)} and {length(b.pcm)} samples) - the floor reads their quietest twentieth")
    let fa = quiet_floor_db(a.pcm, a.sample_rate)
    let fb = quiet_floor_db(b.pcm, b.sample_rate)
    to_log(LOG_INFO, "pocket quiet floor: served {fa} dBFS, f32 lane {fb} dBFS\n")
    t |> success(fa <= fb + 6.0, "the served lane's quiet floor ({fa} dBFS) sits within 6 dB of the f32 lane's ({fb} dBFS)")
    // the control that lands outside the bar: the reference with a hiss 60 dB down mixed in
    var hissed := b.pcm
    var seed = 0x9e3779b9u
    for (sample in hissed) {
        seed = seed * 1664525u + 1013904223u
        sample += (float(seed >> 8u) / 16777216.0 - 0.5) * 0.002
    }
    let fh = quiet_floor_db(hissed, b.sample_rate)
    t |> success(fh > fb + 6.0, "a reference with a -60 dBFS hiss reads {fh} dBFS - past the bar the served lane must stay under")
}

// a text the chunker cannot split - no sentence mark, no comma - is one chunk past the token
// budget: the voice's caches grow to hold its text and every frame the cap allows, and the
// synthesis runs to EOS instead of panicking on the cache
[cold_path]
def private test_pocket_long_chunk(t : T?; var m : TtsModel) {
    with_dasllama_jobque_() {
        let text = build_string() $(w) {
            for (i in range(190)) {   // past the chunk budget, under `POCKET_HARD_TOKENS`: the longest piece the chunker keeps whole
                w |> write(i == 0 ? "word" : " word")
            }
        }
        var inscope chunks <- tts_chunks(m, text)
        t |> equal(length(chunks), 1, "an unsplittable text is one chunk")
        var inscope ids <- pocket_text_ids(m.pocket, chunks[0])
        t |> success(length(ids) > POCKET_MAX_TOKENS, "{length(ids)} tokens: past the budget the caches were sized for")
        static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
            {
                let d0 <- gpu_declines()
                let c0 = pocket_gpu_stats("codec")
                var inscope a <- synthesize(m, text, "alba")
                t |> success(speech_level(a.pcm).finite && length(a.pcm) > 24000, "the long chunk speaks ({length(a.pcm)} samples)")
                let d1 <- gpu_declines()
                let shaped = (d1?["shape"] ?? 0l) - (d0?["shape"] ?? 0l)
                let served = pocket_gpu_stats("codec").served - c0.served
                t |> success(shaped >= 1l || served >= 1, "the long chunk's codec ran on the device in windows ({served} served), or past a seat's frame cap declined by shape for the CPU codec ({shaped})")
            }
        } else {
            var inscope a <- synthesize(m, text, "alba")
            t |> success(speech_level(a.pcm).finite && length(a.pcm) > 24000, "the long chunk speaks ({length(a.pcm)} samples)")
        }
        var grown = 0l
        var first = 0l
        var need = 0l
        m.pocket.voice_states |> get("alba") $(vs) {
            grown = vs.caches[0].cap
            first = vs.len + int64(POCKET_MAX_TOKENS) + pocket_max_frames(int64(POCKET_MAX_TOKENS)) + 1l
            need = vs.len + long_length(ids) + pocket_max_frames(long_length(ids)) + 1l
        }
        t |> success(grown > first && grown >= need, "the voice's caches grew past the budget's rows to the chunk's ({grown} positions, sized {first}, the chunk needs {need})")
        // the next short sentence on the same voice still starts from the voice alone
        var inscope b <- synthesize(m, "And a short one after it.", "alba")
        t |> success(speech_level(b.pcm).rms > 0.01, "a short sentence after the long one speaks")
    }
}

[cold_path]
def private speak_line(var m : TtsModel; voice : string = "") : array<float> {
    var inscope a <- synthesize(m, "Whose woods these are I think I know.", empty(voice) ? m.pocket.default_voice : voice)
    return <- clone(a.pcm)
}

[cold_path]
def private speak_line_of(path : string) : array<float> {
    var samples : array<float>
    with_cpu_home_() {   // the CPU image the cell baked, asked on the home it serves
        var inscope m <- load_tts_model(path)
        delete samples
        samples <- speak_line(m)
    }
    return <- samples
}

//! the text of the panic a Pocket load of the CPU image `dlim` raises on the CPU home, the home that image is for
[cold_path]
def private pocket_cpu_load_refusal(dlim : string) : string {
    return panic_text() {
        with_cpu_home_() {
            var inscope wrong <- load_pocket(dlim)
        }
    }
}

[test(description = "A Pocket image its host holds in memory loads on the lane it was baked on with the file gone and speaks the image file's samples, its one borrow dropped at release; the ASR loader, another family's lane read and a base off the page refuse it by name; with its planes zeroed it speaks otherwise")]
def test_pocket_from_memory(t : T?) {
    own_load("the cell reloads the model: it bakes the file's image, holds the bytes in memory and loads from them, the image's file loaded as its control and a stage of the file refused")
    let path = path_join(models_dir(), "pocket-tts-en-18m-q8.gguf")
    return if (!model_available(t, path))
    with_cpu_home_() {   //! a CPU image the cell bakes and loads: the CPU home serves it, in its own turn
        with_dasllama_jobque_() {
            let dlim = path_join(test_temp_dir(), "pocket_memory.dlim")
            t |> success(bake_pocket_image(path, dlim, true, true), "the native lane's image bakes")
            t |> equal(image_family_tag(dlim), POCKET_IMAGE_TAG, "under the native lane's tag")
            let refused = panic_text() {
                var inscope st <- stage_pocket(path, false, true)
            }
            t |> success(find(refused, "the native lane serves a file's Q8_0 tensors as quants") >= 0, "the native lane without q8 is no lane, refused by name: '{refused}'")
            var inscope want <- speak_line_of(dlim)
            t |> success(length(want) >= 24000, "the image's file speaks ({length(want)} samples)")
            var raw : array<uint8>
            var size = 0ul
            let base = read_page_aligned(dlim, raw, size)
            var raw_skew : array<uint8>
            var size_skew = 0ul
            let off_page_copy = read_page_aligned(dlim, raw_skew, size_skew, 8l)
            remove(dlim)
            t |> success(base != null, "the image reads into memory")
            if (base != null) {
                {
                    t |> success(tts_loads_from_memory(base, size), "the facade says the bytes load")
                    t |> equal(image_memory_lane(base, size, POCKET_IMAGE_PREFIX, "pocket"), POCKET_IMAGE_TAG, "the bytes carry the native lane")
                    var inscope m <- load_tts_model(base, size)
                    t |> success(m.kind == TtsKind.pocket && m.pocket.q8, "the bytes load as a Pocket model on that lane")
                    t |> equal(image_backing_borrowers(base), 1, "the model borrows the bytes")
                    var inscope got <- speak_line(m)
                    let md = logits_maxdiff(got, want)
                    to_log(LOG_INFO, "pocket 18m-q8 from memory, 'Whose woods these are I think I know.' in {m.pocket.default_voice}: {length(got)} samples, max difference {md} from the image file's {length(want)}\n")
                    t |> equal(length(got), length(want), "the bytes speak the file's length")
                    t |> equal(md, 0.0, "and the file's samples")
                }
                t |> success(!tts_loads_from_memory(unsafe(reinterpret<void?>(intptr(base) + 8ul)), size - 8ul), "bytes off the image page do not load, asked first")
                t |> success(off_page_copy != null && !tts_loads_from_memory(off_page_copy, size_skew), "nor does the whole image at an address off the page")
                t |> success(!tts_loads_from_memory(base, 64ul), "nor do bytes too short to be an image")
                t |> success(!tts_loads_from_memory(null, 0ul), "nor no bytes at all")
                t |> equal(image_backing_borrowers(base), 0, "the release forgets the bytes")
                let foreign = panic_text() {
                    image_memory_lane(base, size, "whisper-", "whisper")
                }
                t |> success(find(foreign, "not a whisper image") >= 0, "another family's lane read refuses the image by name: '{foreign}'")
                let not_speech = panic_text() {
                    var inscope asr <- load_asr_model(base, size)
                }
                t |> success(find(not_speech, "loads from memory") >= 0, "the ASR loader refuses a synthesis image by name: '{not_speech}'")
                let off_page = panic_text() {
                    var inscope skewed <- load_tts_model(unsafe(reinterpret<void?>(intptr(base) + 8ul)), size - 8ul)
                }
                t |> success(find(off_page, "boundary") >= 0, "a base off the image page is refused by name: '{off_page}'")
                zero_planes(base, size)
                {
                    var inscope poisoned <- load_tts_model(base, size)
                    var inscope other <- speak_line(poisoned)
                    let differs = mismatch_exact(other, want)
                    to_log(LOG_INFO, "pocket 18m-q8 from memory, planes zeroed: {length(other)} samples, {differs} differ from the image file's\n")
                    t |> success(all_finite(want) && differs > 0, "its planes zeroed, the load speaks otherwise (the control)")
                }
            }
            delete raw
            delete raw_skew
            let kitten = path_join(models_dir(), "kitten-nano.gguf")
            if (model_available(t, kitten)) {
                let other_dlim = path_join(test_temp_dir(), "kitten_memory.dlim")
                t |> success(bake_styletts2_image(kitten, other_dlim, true), "a KittenTTS image bakes")
                var raw_other : array<uint8>
                var size_other = 0ul
                let other_base = read_page_aligned(other_dlim, raw_other, size_other)
                t |> success(other_base != null && !tts_loads_from_memory(other_base, size_other), "a phoneme family's image in memory does not load, asked first")
                let not_pocket = pocket_cpu_load_refusal(other_dlim)
                t |> success(find(not_pocket, "not a prepared pocket image") >= 0, "and a Pocket load of its file refuses it by name: '{not_pocket}'")
                remove(other_dlim)
                delete raw_other
            }
        }
    }
}

[test(description = "A Pocket file's staging refuses by name a text table stored in a format the native lane has no form for - a copy of the 18m K-quant file with the table retyped Q8_0, the same copy staging under the q8 pin as the control - and a roster naming a voice twice, a copy with one name's bytes written over another's")]
def test_pocket_stage_refusals(t : T?) {
    own_load("asserts on the load itself - its refusal: retyped copies of the carrier in scratch")
    let path = path_join(models_dir(), "pocket-tts-en-18m-kq.gguf")
    return if (!model_available(t, path))
    with_dasllama_jobque_() {
        var inscope retype <- { "flow_lm.conditioner.embed.weight" => GGML_TYPE_Q8_0 }
        let stored = gguf_retyped_refusal(path, "pocket_table_q8", retype) $(p) {
            var inscope st <- stage_pocket(p, true, true)
        }
        t |> success(find(stored, "the text table is stored as") >= 0, "unpinned, a Q8_0 text table is refused by name: '{stored}'")
        let pinned = gguf_retyped_refusal(path, "pocket_table_q8_pinned", retype) $(p) {
            var inscope st <- stage_pocket(p, true, false)
        }
        t |> equal(pinned, "", "the same copy stages under the q8 pin, its table dequantized (the control)")
        var inscope names : array<string>
        let f = fopen(path, "rb")
        fmap(f) $(var bytes : array<uint8>#) {
            var inscope g <- parse_gguf_meta(bytes)
            delete names
            names <- gguf_str_array(g, bytes, "pocket.voices")
        }
        fclose(f)
        var first = -1
        var second = -1
        for (j in range(length(names))) {
            for (i in range(j)) {
                if (second < 0 && length(names[i]) == length(names[j])) {
                    first = i
                    second = j
                }
            }
        }
        t |> success(second > 0, "the roster holds two names of one length ({length(names)} voices)")
        if (second > 0) {
            var at = 8   // each element is its length, eight bytes, then its bytes
            for (k in range(second)) {
                at += 8 + length(names[k])
            }
            var inscope over : array<tuple<key : string; at : int; v : int>>
            over |> reserve(length(names[first]))
            peek_data(names[first]) $(text) {
                for (c in range(length(text))) {
                    over |> push((key = "pocket.voices", at = at + c, v = int(text[c])))
                }
            }
            let dst = path_join(test_temp_dir(), "pocket_voice_twice.gguf")
            var inscope nothing : table<string; int>
            gguf_retyped_copy(path, dst, nothing, over)
            let twice = panic_text() {
                var inscope st <- stage_pocket(dst, true, true)
            }
            remove(dst)
            t |> success(find(twice, "names voice '{names[first]}' twice in pocket.voices") >= 0, "a roster naming '{names[first]}' twice is refused by name: '{twice}'")
        }
    }
}

[cold_path]
def private test_pocket_voice_state_cap(t : T?; var m : TtsModel) {
    let path = path_join(models_dir(), "pocket-tts-en-18m-q8.gguf")
    with_dasllama_jobque_() {
        var inscope c <- caps(m)
        if (length(c.voices) < 3) {
            t |> skip("{path}: a roster of {length(c.voices)} voices cannot fill the cap")
            return
        }
        t |> equal(POCKET_VOICE_STATES, 2)
        let va = c.voices[0]
        let vb = c.voices[1]
        let vc = c.voices[2]
        let text = "A short line to say."
        var inscope a1 <- synthesize(m, text, va)
        var inscope b1 <- synthesize(m, text, vb)
        t |> equal(length(m.pocket.voice_states), 2, "two voices, two states")
        var inscope a2 <- synthesize(m, text, va)
        var inscope c1 <- synthesize(m, text, vc)
        t |> success(key_exists(m.pocket.voice_states, va) && key_exists(m.pocket.voice_states, vc) && !key_exists(m.pocket.voice_states, vb),
            "a third voice frees {vb}, the least recently used, and keeps {va}, spoken again after it")
        t |> success(key_exists(m.pocket.voice_latents, vb), "the freed voice keeps its stored frames")
        var inscope b2 <- synthesize(m, text, vb)
        t |> success(key_exists(m.pocket.voice_states, vb) && key_exists(m.pocket.voice_states, vc) && !key_exists(m.pocket.voice_states, va),
            "and its return frees {va}")
        let md = logits_maxdiff(b2.pcm, b1.pcm)
        let other = mismatch_exact(a1.pcm, b1.pcm)
        to_log(LOG_INFO, "pocket 18m-q8 voice cap, '{text}': {vb} rebuilt speaks {length(b2.pcm)} samples, max difference {md} from its first {length(b1.pcm)}; {va} differs from {vb} in {other}\n")
        t |> equal(length(b2.pcm), length(b1.pcm), "the rebuilt voice speaks the same length")
        t |> equal(md, 0.0, "and the same samples")
        t |> success(all_finite(a1.pcm) && all_finite(b1.pcm) && other > 0, "{va} and {vb} speak different samples (the compare's control)")
        t |> success(speech_level(c1.pcm).rms > 0.01 && speech_level(a2.pcm).rms > 0.01, "every voice speaks")
    }
}

[test(description = "A voice prompt prepared on a cloning Pocket file survives JSON and registers lazily on an encoder-less file, a flipped latent-space id refuses it, it conditions an 18M model that speaks, and the small model trims a padded clip to end on a pause")]
def test_pocket_prepared_prompt_transfer(t : T?) {
    own_load("the cell holds several models loaded at once: the file a voice prompt is prepared on beside the files it registers on")
    let sender_path = path_join(models_dir(), "pocket-tts-en-kq.gguf")
    let receiver_path = path_join(models_dir(), "pocket-tts-en-stuart-kq.gguf")
    if (!model_available(t, sender_path) || !model_available(t, receiver_path)) { return }
    with_cpu_home_() {   //! the CPU images the cell mints, asked on the CPU home they serve
        with_dasllama_jobque_() {
            var serialized = ""
            {
                var inscope sender <- pocket_tts_minted(sender_path)
                var inscope clip <- load_audio_mono("{get_das_root()}/modules/dasLLAMA/models/jfk_ask_not.wav", 24000)
                t |> success(length(clip) >= 24000, "reference decoded")
                resize(clip, 24000)
                var inscope prompt <- tts_prepare_voice_prompt(sender, clip, 24000)
                t |> success(tts_voice_prompt_valid(sender, prompt))
                t |> success(!empty(prompt.latents), "encoder produced frames")
                serialized = sprint_json(prompt, false)
            }
            var inscope receiver <- pocket_tts_minted(receiver_path)
            t |> success(!receiver.pocket.cloning, "receiving file has no encoder")
            var inscope restored = TtsVoicePrompt()
            t |> success(sscan_json(serialized, restored))
            restored.latent_space ^= 1ul
            t |> success(!tts_register_voice_prompt(receiver, "prepared", restored), "another latent space is refused")
            restored.latent_space ^= 1ul
            t |> success(tts_register_voice_prompt(receiver, "prepared", restored))
            t |> success(!key_exists(receiver.pocket.voice_states, "prepared"), "conditioning is lazy")
            var inscope audio <- synthesize(receiver, "Hello from a prepared voice.", "prepared")
            let stats = speech_level(audio.pcm)
            t |> success(stats.finite && stats.rms > .001, "restored voice produces finite audible speech")
            t |> success(length(audio.pcm) >= 2400, "nonempty speech")
            t |> success(key_exists(receiver.pocket.voice_states, "prepared"), "synthesis built conditioning")
            let small_path = path_join(models_dir(), "pocket-tts-en-18m-q8.gguf")
            if (!model_available(t, small_path)) { return }
            var inscope small <- pocket_tts_minted(small_path)
            t |> success(small.pocket.language != restored.language, "the small model carries another config name")
            t |> success(tts_register_voice_prompt(small, "prepared", restored), "a 2026-04 prompt conditions a 2026-10 model")
            var inscope small_audio <- synthesize(small, "Hello from a prepared voice.", "prepared")
            let small_stats = speech_level(small_audio.pcm)
            t |> success(small_stats.finite && small_stats.rms > .001, "the small model speaks the transferred voice")
            var inscope clip2 <- load_audio_mono("{get_das_root()}/modules/dasLLAMA/models/jfk_ask_not.wav", 24000)
            resize(clip2, 24000)
            var inscope padded := clip2
            padded |> resize(36000)   //! the clip then half a second of near-silence: the 4.0.1 trim cuts it back to the last loud frame plus 80 ms
            for (i in range(24000, 36000)) {
                padded[i] = 1.0e-4 * sin(float(i) * 0.3)
            }
            var inscope p1 <- tts_prepare_voice_prompt(small, clip2, 24000)
            var inscope p2 <- tts_prepare_voice_prompt(small, padded, 24000)
            let f1 = long_length(p1.latents) / small.pocket.latent_dim
            let f2 = long_length(p2.latents) / small.pocket.latent_dim
            t |> success(f2 <= f1 + 2l, "the small model trims the clip to end on a pause before the encoder: {f2} frames against {f1} for the clip alone (an untrimmed clip adds six)")
        }
    }
}

//! the EOS rule's guard: a logit over the threshold on a chunk's first `min_frames_before_eos` frames pins nothing
[test(description = "`pocket_eos_stops` ignores an over-threshold EOS logit before min_frames_before_eos, pins EOS at the first allowed frame and stops two frames later, pins immediately with no guard, and ignores under-threshold logits")]
def test_pocket_eos_guard(t : T?) {
    var inscope m = PocketModel(eos_threshold = -1.0, min_frames_before_eos = 6l)
    var eos_at = -1l
    t |> success(!pocket_eos_stops(m, 0.0, 3l, 2, eos_at) && eos_at < 0l, "frame 3 over the threshold is ignored under the guard")
    t |> success(!pocket_eos_stops(m, 0.0, 6l, 2, eos_at) && eos_at == 6l, "frame 6 pins EOS")
    t |> success(pocket_eos_stops(m, 0.0, 8l, 2, eos_at), "two frames past it the loop stops")
    m.min_frames_before_eos = 0l
    var eos_at0 = -1l
    t |> success(!pocket_eos_stops(m, 0.0, 3l, 2, eos_at0) && eos_at0 == 3l, "with no guard frame 3 pins EOS (the control)")
    t |> success(!pocket_eos_stops(m, -2.0, 3l, 2, eos_at) && eos_at == 6l, "a logit under the threshold moves nothing")
}

[test(description = "`pocket_with_voice_state` hands its block the held state and puts it back; a panic inside it - a home's refusal - is re-raised, drops the state and leaves `voice_states` taking an insert and the model deleting; a `get` block over the same table that a panic leaves refuses the insert as locked (the control)")]
def test_pocket_voice_state_after_a_refusal(t : T?) {
    var inscope m = PocketModel()
    m.voice_states["alba"] <- PocketVoiceState(len = 2l, used = 3l)
    var seen = 0l
    pocket_with_voice_state(m, "alba") $(var vs) {
        seen = vs.used
    }
    t |> equal(seen, 3l, "the block reads the held state")
    t |> success(key_exists(m.voice_states, "alba"), "a block that returns puts the state back")
    let why = panic_text() $ {
        pocket_with_voice_state(m, "alba") $(var vs) {
            vs.len = 0l
            panic("refused on this home")
        }
    }
    t |> success(find(why, "refused on this home") >= 0, "the block's panic is re-raised: '{why}'")
    t |> success(!key_exists(m.voice_states, "alba"), "the panic drops the state: the next use rebuilds it")
    let after = panic_text() $ {
        m.voice_states["bella"] <- PocketVoiceState(len = 1l)
    }
    t |> equal(after, "", "after the refusal the table takes an insert")
    let gone = panic_text() $ {
        delete m
    }
    t |> equal(gone, "", "after the refusal the model deletes")
    var inscope held : table<string; PocketVoiceState>
    held["alba"] <- PocketVoiceState(len = 2l)
    let inner = panic_text() $ {
        held |> get("alba") $(var vs) {
            vs.len = 0l
            panic("refused on this home")
        }
    }
    t |> success(find(inner, "refused on this home") >= 0, "the control's block panics")
    let locked = panic_text() $ {
        held["bella"] <- PocketVoiceState(len = 1l)
    }
    t |> success(find(locked, "locked") >= 0, "a `get` block a panic left keeps the table locked: '{locked}' (the control)")
    __builtin_table_unlock(held)   // the control's lock released, so its delete runs
}

def private fingerprint_of(rate : int; ld, fs : int64; mean0, std0 : float) : uint64 {
    var inscope m = PocketModel(sample_rate = rate, latent_dim = ld, frame_samples = fs)
    m.emb_mean.a |> push(mean0)
    m.emb_std.a |> push(std0)
    return pocket_latent_space_id(m)
}

//! the latent-space fingerprint reads every one of its inputs: the rate, the latent width, the frame length and both statistics
[test(description = "`pocket_latent_space_id` is stable for the same space and changes when any one input - sample rate, latent width, frame length, latent mean or deviation - changes")]
def test_pocket_latent_space_fingerprint(t : T?) {
    let id = fingerprint_of(24000, 32l, 1920l, 0.1, 1.5)
    t |> equal(id, fingerprint_of(24000, 32l, 1920l, 0.1, 1.5), "the same space reads the same id")
    t |> success(id != fingerprint_of(16000, 32l, 1920l, 0.1, 1.5), "the sample rate moves it")
    t |> success(id != fingerprint_of(24000, 64l, 1920l, 0.1, 1.5), "the latent width moves it")
    t |> success(id != fingerprint_of(24000, 32l, 1600l, 0.1, 1.5), "the frame length moves it")
    t |> success(id != fingerprint_of(24000, 32l, 1920l, 0.2, 1.5), "the latent mean moves it")
    t |> success(id != fingerprint_of(24000, 32l, 1920l, 0.1, 1.6), "the latent deviation moves it")
}

def private tf_shell(d, heads, kv, dh, attn, ffn : int64) : PocketTransformer => PocketTransformer(d = d, heads = heads, kv_heads = kv, dh = dh, attn_dim = attn, ffn = ffn)

//! the shared transformer admission's rejections, each clause alone off a shape it admits
[test(description = "`tts_pk_tf_ok` admits a 64-wide head and grouped 32-wide heads at the 32 floor, and refuses each clause alone: off-lattice widths, no KV head, non-multiple query heads, mismatched attention width, heads under the floor, not dividing or past hs")]
def test_pocket_shape_admission(t : T?) {
    t |> success(tts_pk_tf_ok(tf_shell(64l, 1l, 1l, 64l, 64l, 64l), 64l), "one 64-wide head is admitted at hs 64 with no floor")
    t |> success(!tts_pk_tf_ok(tf_shell(64l, 2l, 1l, 32l, 64l, 64l), 64l), "a 32-wide head is refused at hs 64 with no floor (the head is the stamp's)")
    t |> success(tts_pk_tf_ok(tf_shell(64l, 2l, 1l, 32l, 64l, 64l), 64l, 32l), "two 32-wide query heads over one key-value head are admitted at the 32 floor")
    t |> success(!tts_pk_tf_ok(tf_shell(66l, 2l, 1l, 32l, 64l, 64l), 64l, 32l), "a width off the 4 lattice is refused")
    t |> success(!tts_pk_tf_ok(tf_shell(64l, 2l, 0l, 32l, 64l, 64l), 64l, 32l), "no key-value head is refused")
    t |> success(!tts_pk_tf_ok(tf_shell(64l, 3l, 2l, 32l, 96l, 64l), 64l, 32l), "query heads not a multiple of the key-value heads are refused")
    t |> success(!tts_pk_tf_ok(tf_shell(64l, 2l, 1l, 32l, 96l, 64l), 64l, 32l), "an attention width that is not heads x dh is refused")
    t |> success(!tts_pk_tf_ok(tf_shell(64l, 2l, 1l, 16l, 32l, 64l), 64l, 32l), "a head under the floor is refused")
    t |> success(!tts_pk_tf_ok(tf_shell(96l, 2l, 1l, 48l, 96l, 64l), 64l, 32l), "a head that does not divide hs is refused")
    t |> success(!tts_pk_tf_ok(tf_shell(256l, 2l, 1l, 128l, 256l, 64l), 64l, 32l), "a head past hs is refused")
    t |> success(!tts_pk_tf_ok(tf_shell(64l, 2l, 1l, 32l, 64l, 66l), 64l, 32l), "an ffn width off the 4 lattice is refused")
}

[cold_path]
def private test_pocket_reports_generation_complete(t : T?; var model : TtsModel) {
    with_dasllama_jobque_() {
        let eos0 = model.pocket.eos_threshold
        defer() {
            model.pocket.eos_threshold = eos0   // the form's model is put back as the cell found it
        }
        let eosAtOnce = -1.0e30
        let eosNever = 1.0e30
        model.pocket.eos_threshold = eosAtOnce
        var inscope good <- synthesize(model, "Hello there.", "stuart_bell")
        t |> success(good.generation_complete)
        t |> success(!empty(good.pcm))
        let original = hash(good.pcm)
        let text = build_string() $(var w) {
            for (_ in range(8)) {
                w |> write("This is a simple sentence for a completion test. ")
            }
        }
        var chunks = 0
        synthesize_stream(model, text, "stuart_bell", 1.0) $(chunk) {
            chunks++
            t |> equal(chunk.generation_complete, chunks == 1)
            t |> success(!empty(chunk.pcm), "partial audio remains inspectable")
            model.pocket.eos_threshold = eosNever
        }
        t |> success(chunks >= 2, "exercise a successful prefix and failed later chunk")
        var inscope failed <- synthesize(model, text, "stuart_bell")
        t |> success(!failed.generation_complete)
        t |> success(!empty(failed.pcm))
        model.pocket.eos_threshold = eosAtOnce
        var inscope again <- synthesize(model, "Hello there.", "stuart_bell")
        t |> success(again.generation_complete, "a prior failure must not taint the next result")
        t |> equal(hash(again.pcm), original, "completion metadata does not change the waveform")
    }
}

//! a cell of a Pocket block: `cell` on `m` - the facade's model or the family's own - as the subtest `name`
def private pocket_cell(t : T?; name : string; var m : auto(MODEL); cell : auto(CELL)) {
    unsafe {   // nolint:STYLE025 - the capture by reference needs it: the lint reads the generic before its types are known
        t |> run(name) @capture(& m)(t : T ?) {
            invoke(cell, t, m)
        }
    }
}

//! `cell` on `m` as the subtest `name`, on the turn `kept` names (a device turn's legs compare against the CPU turn's)
def private pocket_turn_cell(t : T?; name : string; var m : PocketModel; var kept : PocketCpuKept;
                             cell : function<(t : T?; m : PocketModel; var kept : PocketCpuKept) : void>) {
    unsafe {
        t |> run(kept.device ? name : "{name}: the CPU turn") @capture(& m, & kept)(t : T ?) {
            invoke(cell, t, m, kept)
        }
    }
}

// The English file, one block: the facade's cells on the image form, the cells that pin no lane, the f32 lane's and the
// q8 lane's, each a subtest under the name of the test it was - the f32 lane's CPU chain on its CPU image (`f32@cpu`); the
// F16 table's rows are kept on the unpinned and the f32 form, the served synthesis's legs on the unpinned lane's CPU image
// and on its image as a load serves it, each compared once the block has dropped both.
[test(description = "pocket-tts-en.gguf loads once a form. On the image form: Pocket through the facade reports a cloning English model with 19 voices and no speed, matches the reference chunker, speaks 1 to 8 seconds, clones a voice from the checked-in clip, and refuses unknown voice, speed, phonemes, wrong rate and over-long clips by name. With no lane pinned: `prepare_pocket_text` matches the reference's prepared string and frames-after-EOS on all 200 corpus rows and the fixture probes, applies the terminal-mark and word-count rules, and panics on blank text while the chunker yields none; An unsplittable chunk past POCKET_MAX_TOKENS speaks instead of panicking, the GPU codec seat declining it by shape, the voice's caches grow to the chunk's need, and a following short sentence on the same voice still speaks. On the f32 lane, its CPU image holding the CPU chain: On the f32 CPU lane the Pocket codec decoder and encoder hold 2e-3 of the oracle's peak, the prompt trim 1e-6, and the trimmed prompt's frame count and per-layer KV rows hold 5e-3, against the oracle dumps; The windowed Pocket codec decode and encode match the whole-run output within 1e-5 absolute at window 1 and the default, using under half the scratch, and after `pocket_release_scratch` frees every buffer the next decode matches again; Teacher-forced on the oracle's noise and frames, Pocket reproduces the token and frame counts, and the flow head, conditioning, EOS logits and latents hold 5e-3 of the oracle's peak, the waveform 8e-3; The Pocket codec seat on the GPU tower, f32 lane, holds rel-l2 1e-5 of the CPU chain its CPU image ran on the CPU home over the oracle's latents with one encode a call; The Pocket prompt seat's per-layer K/V rows hold rel-l2 1e-5 of that CPU chain on the f32 lane, one call and encode, with one-element and rotated-text controls; The Pocket frames seat on the tower, f32 lane, teacher-forced on the CPU image's inputs holds latents, conditioning and EOS at rel-l2 2e-5 of the CPU chain with the RNG ending equal, launching the f32 row GEMV and no quant format's stamp, the free run 5e-3, batches of 3 too, and on the CPU image an empty driver record reaches no hook while the CPU chain speaks, the registration given back reaching it again. On the q8 lane: On the pinned q8 lane the Pocket backbone GEMMs serve q8 and codec convs f32, teacher-forced latents hold rel-l2 0.5 of the f32 oracle with an rms-shift control, and the free run lands within 4 frames of the oracle with speech. Across the unpinned and the f32 form: the file's F16 text table serves unpinned as the file's halfwords with no f32 copy, a prompt's rows the pinned f32 lane's bit for bit, and the rows of the next token ids differing as the control. Across the unpinned lane's CPU image and its image as a load serves it: Pocket served-lane synthesis serves every seat once a chunk on its home and declines each on the CPU home, encoding more than once a chunk, both legs finite and over a second of speech, the image a load serves launching the stamps that read its stored leaves and no f32 row GEMV, the home counting no dense dispatch over widened rows; on the image a load serves the idle release gives the home's activation rows back and keeps its weights while the next synthesis speaks the same samples, and once every form is deleted the home holds no device byte for the TTS driver")]
def test_pocket_en(t : T?) {
    var inscope f16 = F16TableKept()
    var inscope served = SynthLane(lane = "native")
    var dev_held = TtsDevHeld()
    var inscope kept = PocketCpuKept()
    var ran = false
    with_dasllama_jobque_() {
        var inscope forms <- ["image", "native", "f32@cpu", "f32", "q8"]
        let lacks = tts_dev_why()
        let cpu_leg_why = tts_cpu_leg_why(lacks)
        add_served_forms(t, forms, "pocket-tts-en.gguf", ["native@cpu"], cpu_leg_why)
        add_served_forms(t, forms, "pocket-tts-en.gguf", ["native@dev"], lacks)
        ran = with_model_once(t, "tts", "pocket-tts-en.gguf", forms, @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            if (form == "image") {
                pocket_cell(t, "test_pocket_facade", m, @@test_pocket_facade)
            } elif (form == "native@cpu" || form == "native@dev") {
                unsafe {
                    t |> run("test_pocket_synthesis_metal: the {form == "native@cpu" ? "tower-off leg on the CPU image" : "tower-on leg on the image a load serves"}") @capture(& m, & served)(t : T ?) {
                        pocket_synthesis_leg(t, m, form, served)
                    }
                    if (form == "native@dev") {
                        t |> run(POCKET_DEV_FORMATS_CELL) @capture(& served)(t : T ?) {
                            pocket_dev_formats_held(t, served)
                        }
                        tts_device_release_cell(t, m, path_join(models_dir(), "pocket-tts-en.gguf"),
                            "The home gives its rows back when idle.", "alba", false, dev_held)
                    }
                }
                if (form == "native@dev") {
                    coverage_tower_pocket(t,
                        "pocket-tts-en.gguf: the census's codec and line, home image",
                        cov_home_of(TowerFamily.tts), m.pocket)
                }
            } elif (form == "f32@cpu") {
                pocket_cell(t, "test_pocket_parity", m.pocket, @@test_pocket_parity)
                pocket_cell(t, "test_pocket_codec_stream", m.pocket, @@test_pocket_codec_stream)
                pocket_cell(t, "test_pocket_frames", m.pocket, @@test_pocket_frames)
                kept.device = false
                pocket_turn_cell(t, "test_pocket_codec_metal", m.pocket, kept, @@test_pocket_codec_metal)
                pocket_turn_cell(t, "test_pocket_prompt_gpu", m.pocket, kept, @@test_pocket_prompt_gpu)
                pocket_turn_cell(t, "test_pocket_frames_metal", m.pocket, kept, @@test_pocket_frames_metal)
            } elif (form == "native") {
                pocket_cell(t, "test_prepare_pocket_text", m.pocket, @@test_prepare_pocket_text)
                pocket_cell(t, "test_pocket_long_chunk", m, @@test_pocket_long_chunk)
                unsafe {
                    t |> run("test_pocket_f16_table: the table with no lane pinned") @capture(& m, & f16)(t : T ?) {
                        f16_table_halfwords(t, m.pocket, f16)
                    }
                }
            } elif (form == "f32") {
                unsafe {
                    t |> run("test_pocket_f16_table: the f32 table") @capture(& m, & f16)(t : T ?) {
                        f16_table_floats(t, m.pocket, f16)
                    }
                }
                kept.device = true
                pocket_turn_cell(t, "test_pocket_codec_metal", m.pocket, kept, @@test_pocket_codec_metal)
                pocket_turn_cell(t, "test_pocket_prompt_gpu", m.pocket, kept, @@test_pocket_prompt_gpu)
                pocket_turn_cell(t, "test_pocket_frames_metal", m.pocket, kept, @@test_pocket_frames_metal)
            } else {
                pocket_cell(t, "test_pocket_q8_lane", m.pocket, @@test_pocket_q8_lane)
            }
        }
    }
    return if (!ran)
    tts_device_dropped_held(t, "pocket-tts-en.gguf", dev_held)
    unsafe {
        t |> run("test_pocket_f16_table") @capture(& f16)(t : T ?) {
            test_pocket_f16_table(t, f16.d, f16.sh, f16.sf, f16.sn)
        }
        if (served.dev_ran) {
            t |> run("test_pocket_synthesis_metal") @capture(& served)(t : T ?) {
                test_pocket_synthesis_metal(t, served)
            }
        }
    }
}

// The published Q8_0 file, one block: the seats on its served planes, then the frames seat across the LLM tier's drop; on
// its CPU image the hard split, and the flow head's halves on the unpinned and the pinned q8 CPU image, their latents
// compared once the block has dropped both.
[test(description = "pocket-tts-en-q8.gguf loads once a form. With no lane pinned, on its served planes the Pocket codec seat holds rel-l2 2e-1 of the file's own CPU chain over the oracle's latents, served once a call, with one-sample and x3-scaled controls; the frames seat, teacher-forced for one case a voice, makes the CPU chain's frame count with latents within rel-l2 1e-1 of the file's own CPU chain, served once with one encode a batch; the prompt seat's K/V rows hold rel-l2 5e-2 of the file's own CPU chain; the codec seat decodes a call in windows: a 40-frame call decodes in one window under a 64-frame window, ten at a 4-frame one and five at a 9-frame one, its samples at either the one-window call's bit for bit (another call's samples the control), a window asked at no frames is held at one, and a 600-frame call, past the old one-pass cap, is served within rel-l2 2e-1 of the file's own CPU chain with one-sample and x3-scaled controls; where the file carries its encoder, the encoder seat's latent frames of an oracle clip and the voice seat's keys and values over them sit within rel-l2 3e-2 and 8e-2 of the file's own CPU encoder and CPU backbone pass, each served once with a tower-off leg that serves none, the clip reversed outside both bars, the home's dense dispatches over widened rows the encoder seat's first conv alone, one a window of 8 latent frames, none on the voice seat and none with the tower off; the file's leaves launch the stamps of the formats the loader tagged them: over one forced case the frames and prompt seats serve, the backbone's tag (Q4_K planes or Q8_0 blocks) and the head's (Q8_0 blocks or half-float rows) each see their format's stamps launch on the serving home, and Q5_K and Q6_K, which the file does not hold, and the f32 row GEMV, which a frame matrix widened into the slab would launch, launch none, the home counting no dense dispatch over widened rows; and after the LLM tier's `moe_gpu_drop_model` in the same process the frames seat serves again and holds the same bar against the CPU chain at the same frame count as before the drop. On its CPU image a text of 400 words with no mark in it is cut at its spaces into chunks of at most POCKET_HARD_TOKENS tokens with every word kept in order, and a 60-word run under that cap stays one chunk. Across its unpinned and its pinned q8 CPU image: unpinned, the F16 flow head holds its rows as halves with no float copy where the target converts halves in hardware (floats elsewhere), the pinned q8 lane holds floats, and the two loads' teacher-forced latents agree to rel-l2 1e-4 on the CPU chain")]
def test_pocket_en_q8(t : T?) {
    var inscope halves = HeadHalvesKept()
    var inscope kept = PocketCpuKept()
    var ran = false
    with_dasllama_jobque_() {
        ran = with_model_once(t, "tts", "pocket-tts-en-q8.gguf", ["native@cpu", "native", "q8@cpu"], @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            if (form == "native@cpu" || form == "native") {
                kept.device = form == "native"
                pocket_served_cells(t, m.pocket, "pocket-tts-en-q8.gguf", kept)
                pocket_turn_cell(t, "test_pocket_frames_after_model_drop", m.pocket, kept, @@test_pocket_frames_after_model_drop)
                return if (kept.device)
                pocket_cell(t, "test_pocket_hard_split", m.pocket, @@test_pocket_hard_split)
            }
            unsafe {
                t |> run("test_pocket_head_halves: the {form == "native@cpu" ? "unpinned" : "pinned q8"} load") @capture(& m, & halves)(t : T ?) {
                    head_halves_leg(t, m.pocket, form, halves)
                }
            }
        }
    }
    return if (!ran)
    unsafe {
        t |> run("test_pocket_head_halves") @capture(& halves)(t : T ?) {
            test_pocket_head_halves(t, halves)
        }
    }
}

// The published K-quant file, one block: the seats on its served planes with no lane pinned, the Metal flavor's stored
// planes and a frame leaf's layouts beside them; on its CPU image the stored planes' control and a decline said again
// after a reload; on its image as a load serves it the CPU-home refusal; then one sentence rendered on the q8 form and on the
// f32 form, their quiet floors compared once the block has dropped both.
[test(description = "pocket-tts-en-kq.gguf loads once a form. With no lane pinned, on its served planes the Pocket codec seat holds rel-l2 2e-1 of the file's own CPU chain over the oracle's latents, served once a call, with one-sample and x3-scaled controls; the frames seat, teacher-forced for one case a voice, makes the CPU chain's frame count with latents within rel-l2 1e-1 of the file's own CPU chain, served once with one encode a batch; and the prompt seat's K/V rows hold rel-l2 5e-2 of the file's own CPU chain; the codec seat decodes a call in windows: a 40-frame call decodes in one window under a 64-frame window, ten at a 4-frame one and five at a 9-frame one, its samples at either the one-window call's bit for bit (another call's samples the control), a window asked at no frames is held at one, and a 600-frame call, past the old one-pass cap, is served within rel-l2 2e-1 of the file's own CPU chain with one-sample and x3-scaled controls; where the file carries its encoder, the encoder seat's latent frames of an oracle clip and the voice seat's keys and values over them sit within rel-l2 3e-2 and 8e-2 of the file's own CPU encoder and CPU backbone pass, each served once with a tower-off leg that serves none, the clip reversed outside both bars, the home's dense dispatches over widened rows the encoder seat's first conv alone, one a window of 8 latent frames, none on the voice seat and none with the tower off; the file's leaves launch the stamps of the formats the loader tagged them: over one forced case the frames and prompt seats serve, the backbone's tag (Q4_K planes or Q8_0 blocks) and the head's (Q8_0 blocks or half-float rows) each see their format's stamps launch on the serving home, and Q5_K and Q6_K, which the file does not hold, and the f32 row GEMV, which a frame matrix widened into the slab would launch, launch none, the home counting no dense dispatch over widened rows; under the Metal flavor the backbone linears stay Q4_K planes in disk order, and a forced case launches the K4 row GEMV for its frames and the K4 mul_mm for its prompt; a frame leaf re-minted Q5_K or Q6_K lands in the shared layout's member plane of that format on the Metal home as on the discrete homes - the plane empty before the re-mint - while the Metal home holds its Q4_K leaves outside the shared Q4_K plane the discrete homes fill. On its CPU image the same file holds the backend's interleave, and its frames seat declines by flavor or by shape with neither K4 kernel launched; a decline reason the serving home said is said once while the model stays and again after a weights reload: with the tower off the codec seat's decline is recorded said, a second call records no more, `bump_weights_epoch` empties the said set, and the next call records it again. Its image as a load serves it speaks on its home, on the CPU home its synthesis refuses by name and points at the source model, the codec, the codec encoder, the voice state's pass and the prompt's pass refuse by their own names, on the device with the frames seat withdrawn the frame loop refuses by its own, and back on its home the image speaks again. Across its q8 and f32 forms the q8 lane's quiet floor (the quietest twentieth of differenced 100 ms windows) sits within 6 dB of the f32 lane's, while the f32 render with a -60 dBFS hiss mixed in lands past that bar")]
def test_pocket_en_kq(t : T?) {
    var inscope floor = QuietFloorKept()
    var inscope kept = PocketCpuKept()
    var ran = false
    with_dasllama_jobque_() {
        var inscope forms <- ["native@cpu", "native", "q8", "f32"]
        add_served_forms(t, forms, "pocket-tts-en-kq.gguf", ["native@dev"], tts_dev_why())
        ran = with_model_once(t, "tts", "pocket-tts-en-kq.gguf", forms, @@pocket_form) $(var m; form) {
            pocket_form_is(t, m, form)
            if (form == "native") {
                kept.device = true
                pocket_served_cells(t, m.pocket, "pocket-tts-en-kq.gguf", kept)
                pocket_cell(t, "test_pocket_kq_metal_stored", m.pocket, @@test_pocket_kq_metal_stored)
                return
            }
            if (form == "native@cpu") {
                kept.device = false
                pocket_served_cells(t, m.pocket, "pocket-tts-en-kq.gguf", kept)
                pocket_cell(t, "test_pocket_kq_metal_stored: the same file staged for the CPU", m.pocket, @@test_pocket_kq_cpu_staged)
                pocket_cell(t, "test_pocket_decline_said_again_after_reload", m.pocket, @@test_pocket_decline_said_again_after_reload)
                return
            }
            if (form == "native@dev") {
                coverage_tower_pocket_kq(t,
                    "pocket-tts-en-kq.gguf: the census's line on the home image",
                    cov_home_of(TowerFamily.tts), m.pocket)
                pocket_cell(t, "test_pocket_cpu_home_refuses", m, @@test_pocket_cpu_home_refuses)
                return
            }
            unsafe {
                if (form == "q8") {
                    t |> run("test_pocket_quiet_floor: the q8 lane's render") @capture(& m, & floor)(t : T ?) {
                        quiet_floor_render(t, m, true, floor.a)
                    }
                } else {
                    t |> run("test_pocket_quiet_floor: the f32 lane's render") @capture(& m, & floor)(t : T ?) {
                        quiet_floor_render(t, m, false, floor.b)
                    }
                }
            }
        }
    }
    return if (!ran)
    unsafe {
        t |> run("test_pocket_quiet_floor") @capture(& floor)(t : T ?) {
            test_pocket_quiet_floor(t, floor.a, floor.b)
        }
    }
}
