options gen2
options persistent_heap
options stack = 524288
options _dasllama_internal = true

require dasllama/dasllama
require dasllama/dasllama_math
require dasllama/dasllama_styletts2   // set_styletts2_recipe: the --recipe pin
require daslib/jobque_boost
require daslib/json_boost
require daslib/clargs
require daslib/defer          // defer() { reset_tts_q8() } — the weight-lane pin never outlives the run
require daslib/fio
require math
require tts_corpus   // tts_corpus_path / tts_corpus_head - the rig's sentences
require dasllama/dasllama_gpu_tier   // with_cpu_home_: the --cpu run

// The rig's synthesis half: every sentence of the 200-sentence fixture through one TTS model
// and voice, one WAV per sentence, one JSON of timings beside them. harness/tts_rig.py drives
// it once per model and scores the folder.
//   daslang -jit harness/tts_synth.das -- --model <gguf> --voice <name> --out <dir> [--speed 1.0] [--limit N] [--fixture <json>] [--clip <audio>]

[CommandLineArgs]
struct SynthArgs {
    @clarg_doc = "the TTS model GGUF"
    @clarg_required
    model : string = ""
    @clarg_doc = "voice name or alias"
    @clarg_required
    voice : string = ""
    @clarg_doc = "output directory for <id>.wav and timings.json"
    @clarg_required
    out : string = ""
    @clarg_doc = "speech speed multiplier"
    speed : float = 1.0
    @clarg_doc = "synthesize only the first N sentences (0 = all)"
    limit : int = 0
    @clarg_doc = "the sentence fixture (default: tests/_tts_fixtures/g2p_corpus.json)"
    fixture : string = ""
    @clarg_doc = "pin the rows GEMMs to Q8_0 quants (the serving default; the q8 lane's own prepared image)"
    q8 : bool = false
    @clarg_doc = "pin the rows GEMMs to the file's f32 planes (the reference lane)"
    f32 : bool = false
    @clarg_doc = "serve a phoneme family's recipe lane - the small form: Q4_K and Q6_K weight groups beside the Q8_0 ones"
    small : bool = false
    @clarg_doc = "pin weight groups' formats on a phoneme family's recipe lane, group=format pairs comma-separated (dasllama_styletts2's set_styletts2_recipe); mints in memory"
    recipe : string = ""
    @clarg_doc = "print the CPU generator's per-op profile over the whole run (PROF rows); a GPU seat's per-role report is DASLLAMA_GPU_PROF=1's"
    prof : bool = false
    @clarg_doc = "clone the voice from this audio clip and speak with it under --voice's name (a Pocket file that carries its codec encoder)"
    clip : string = ""
    @clarg_doc = "run on the CPU home (with_cpu_home): the CPU image, every GPU seat declined - the CPU chain's reference run on any box"
    cpu : bool = false
}

struct private SentenceTiming {
    id : string
    audio_s : float
    gen_ms : float
    rtf : float
}

[export, cold_path]
//! why `args` ask for a run the tool does not make, "" where they ask for one it makes
def private args_refused(args : SynthArgs) : string {
    return "--q8 and --f32 pin the rows GEMMs to opposite lanes - pass one, not both" if (args.q8 && args.f32)
    let recipe_lane = args.small || !empty(args.recipe)
    return "--small / --recipe ask the recipe lane and --q8 / --f32 pin another - pass one lane" if (recipe_lane && (args.q8 || args.f32))
    if (recipe_lane && (args.model |> ends_with(".dlim") || !tts_needs_packs(args.model))) {
        return "--small / --recipe mint a phoneme family's GGUF on the recipe lane - a prepared image serves the lane it was baked on, and a Pocket file the formats it stores"
    }
    return ""
}

def main() : int {
    var args = SynthArgs()
    let rc = parse_args_with_help(args, "modules/dasLLAMA/harness/tts_synth.das")
    return rc if (rc >= 0)
    let why = args_refused(args)
    if (!empty(why)) {
        to_log(LOG_ERROR, "tts synth: {why}\n")
        return 2
    }
    let recipe_lane = args.small || !empty(args.recipe)
    let fixture = empty(args.fixture) ? tts_corpus_path() : args.fixture
    var inscope rows <- tts_corpus_head(fread(fixture), args.limit > 0 ? args.limit : INT_MAX)
    if (empty(rows)) {
        to_log(LOG_ERROR, "tts synth: {fixture} does not parse, or holds no sentence\n")
        return 2
    }
    mkdir(args.out)
    var inscope timings : array<SentenceTiming>
    var audio_total = 0.0lf
    var gen_total = 0.0lf
    var failed = ""
    defer() {   // the pin must not outlive this run, on any path out
        reset_tts_q8()
        reset_styletts2_recipe()
    }
    if (recipe_lane) {
        set_styletts2_recipe(args.recipe)
    }
    if (args.q8 || args.f32) {
        set_tts_q8(args.q8)
    }
    with_dasllama_jobque_() {
        let run = $ {
            set_asr_prof(args.prof)
            var inscope m <- load_tts_model(args.model)
            if (!empty(args.clip)) {
                var inscope c <- caps(m)
                let clip_pcm <- load_audio_mono(args.clip, c.sample_rate)
                if (!c.cloning) {
                    failed = "--clip: {args.model} cannot clone a voice"
                } elif (empty(clip_pcm)) {
                    failed = "--clip: {args.clip} did not decode"
                } else {
                    tts_register_voice(m, args.voice, clip_pcm, c.sample_rate)
                }
            }
            var n = 0
            for (r in rows) {
                break if (!empty(failed))
                var inscope a <- synthesize(m, r.text, args.voice, args.speed)
                let wav = path_join(args.out, "{r.id}.wav")
                if (!write_wav_pcm16(wav, a.pcm, a.sample_rate)) {
                    failed = "cannot write {wav}"
                    continue
                }
                let audio_s = float(length(a.pcm)) / float(a.sample_rate)
                let gen_ms = float(a.timings.total_us) / 1000.0
                timings |> push(SentenceTiming(id = r.id, audio_s = audio_s, gen_ms = gen_ms, rtf = gen_ms / 1000.0 / audio_s))
                audio_total += double(audio_s)
                gen_total += double(gen_ms) / 1000.0lf
                n++
            }
            to_log(LOG_INFO, "tts synth: {n} sentences, {audio_total} s of audio in {gen_total} s (rtf {gen_total / max(audio_total, 1e-9lf)}) -> {args.out}\n")
            if (args.prof) {
                asr_prof_report()
            }
        }
        if (args.cpu) {
            with_cpu_home_(run)
        } else {
            invoke(run)
        }
    }
    if (!empty(failed)) {
        to_log(LOG_ERROR, "tts synth: {failed}\n")
        return 1
    }
    fwrite(path_join(args.out, "timings.json"), sprint_json(timings, true))
    return 0
}
