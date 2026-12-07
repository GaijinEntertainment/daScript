options gen2
options fast_math = true   // ggml-parity FP laxity (non-bit-exact, ~+10%); tests stay bit-exact
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)

require dasllama/dasllama         // the facade: load_asr_model / caps / create_session / transcribe
require daslib/jobque_boost
require strings
require daslib/strings_boost   // join: the carrier's language codes
require math

// Speech-to-text over the uniform ASR surface: any audio format miniaudio decodes goes in,
// segments come out. load_asr_model sniffs the file format — stock ggerganov/whisper.cpp
// ggml-*.bin files (timestamped segments; --lang auto detects the
// language), a one-file GigaAM GGUF (v3 in Russian, v4 in Russian and English; Multilingual-v2 in 21
// languages, --lang naming one or auto, the carrier's default), or a Qwen3-ASR GGUF
// decoder + its mmproj (one segment, the model reports the language;
// --context biases).
//
//   bin/daslang -jit examples/dasLLAMA/transcribe.das --
//       <ggml-model.bin | gigaam-v4-*.gguf | gigaam-multilingual-v2-*.gguf> <audio-file>
//       [--lang <code>] [--translate] [--no-timestamps]

def pad2(v : int64) => v < 10l ? "0{v}" : "{v}"

// centiseconds -> hh:mm:ss.cc (whisper-cli's timestamp shape)
def fmt_ts(cs : int64) : string =>
    "{pad2(cs / 360000l)}:{pad2(cs / 6000l % 60l)}:{pad2(cs / 100l % 60l)}.{pad2(cs % 100l)}"

// the model's caps, and the codes --lang takes where the model lists several beside a default
def print_caps(c : AsrCaps) {
    print("model: {length(c.languages)} language(s), translate {c.translate ? "yes" : "no"}, {c.timestamps} timestamps\n")
    if (length(c.languages) > 1 && !empty(c.default_lang)) {
        print("languages (--lang <code> or auto, default {c.default_lang}): {join(c.languages, " ")}\n")
    }
}

[export]
def main {
    let cmd <- get_command_line_arguments()
    var model_path = ""
    var mmproj_path = ""
    var audio_path = ""
    var lang = ""
    var context = ""
    var translate = false
    var no_timestamps = false
    var i = 1
    while (i < length(cmd)) {
        if (cmd[i] == "--lang" && i + 1 < length(cmd)) {
            lang = cmd[i + 1]
            i++
        } elif (cmd[i] == "--context" && i + 1 < length(cmd)) {
            context = cmd[i + 1]
            i++
        } elif (cmd[i] == "--translate") {
            translate = true
        } elif (cmd[i] == "--no-timestamps") {
            no_timestamps = true
        } elif (ends_with(cmd[i], ".bin")) {
            model_path = cmd[i]
        } elif (ends_with(cmd[i], ".gguf")) {
            if (empty(model_path)) {
                model_path = cmd[i]
            } else {
                mmproj_path = cmd[i]
            }
        } elif (empty(model_path)) {
            // skip interpreter/script args before the model path
        } elif (empty(audio_path)) {
            audio_path = cmd[i]
        }
        i++
    }
    let paired = !empty(model_path) && asr_needs_mmproj(model_path)
    if (empty(model_path) || empty(audio_path) || (paired && empty(mmproj_path))) {
        let models = "<ggml-model.bin | gigaam-*.gguf | decoder.gguf mmproj.gguf>"
        let flags = "[--lang <code>] [--context <text>] [--translate] [--no-timestamps]"
        let script = "examples/dasLLAMA/transcribe.das"
        print("usage: daslang -jit {script} -- {models} <audio-file> {flags}\n")
        return
    }
    print("loading {model_path}\n")
    var w <- (empty(mmproj_path) ? load_asr_model(model_path) : load_asr_model(model_path, mmproj_path))
    allow_cpu_prefill()   // CPU inference, said explicitly — on a Mac, set_metal_mode(MetalMode.required) picks the GPU rails instead
    let c <- caps(w)
    print_caps(c)
    let samples <- load_audio_16k_mono(audio_path)
    if (empty(samples)) {
        print("could not decode audio: {audio_path}\n")
        return
    }
    print("audio: {length(samples)} samples ({float(length(samples)) / float(int(AUDIO_SAMPLE_RATE))} s)\n")

    with_job_que() {
        setup_dasllama_jobque()
        var s <- create_session(w, lang)
        s.translate = translate
        s.no_timestamps = no_timestamps
        s.context = context
        let t0 = ref_time_ticks()
        var n_seg = 0
        transcribe(w, s, samples) $(seg) {
            n_seg++
            if (no_timestamps) {
                print("{seg.text}\n")
            } else {
                print("[{fmt_ts(seg.t0)} --> {fmt_ts(seg.t1)}]  {seg.text}\n")
            }
        }
        let dt = float(get_time_usec(t0)) / 1e6
        if (!empty(s.detected_lang)) {
            print("language: {s.detected_lang}\n")
        }
        print("\n{n_seg} segment(s) in {dt} s ({float(length(samples)) / float(int(AUDIO_SAMPLE_RATE)) / dt}x realtime)\n")
    }
}
