options gen2

module cli_args shared

//! dasllama-cli's command line as a plan: the subcommand, the flags every subcommand shares, the
//! sampler, and each subcommand's own flags - parsed from the argv slice after the subcommand
//! and checked before anything loads. The config file (`--config`, else `dasllama-server.toml` in
//! the cwd, in `~/.dasllama` or beside the exe) fills what the flags left empty, so a box the server's setup
//! page configured answers `dasllama-cli chat` with no flags at all.

require daslib/clargs
require daslib/enum_trait   // to_enum: the subcommand word
require daslib/toml
require daslib/json_boost
require daslib/fio
require daslib/strings_boost   // join
require strings

enum CliCommand {
    none
    complete
    chat
    transcribe
    speak
    talk
    translate
    embed
    tokenize
    bench
    server_bench
}

let SERVER_BENCH = "server-bench"   //! the one command word that is no enum name

let CLI_COMMANDS : array<string> <- ["complete", "chat", "transcribe", "speak", "talk", "translate", "embed", "tokenize", "bench", SERVER_BENCH]

let CLI_USAGE_LINES : array<string> <- [
    "usage: dasllama-cli <command> [flags]",
    "",
    "  complete     complete a prompt (optionally about an image)",
    "  chat         talk to a model, turn by turn, from the terminal or a script",
    "  transcribe   audio file to text with an ASR model",
    "  speak        text to a WAV file with a TTS model",
    "  talk         audio or text in, the model's reply spoken to a WAV file",
    "  translate    type a sentence, read its translation (a Firefox Translations model), optionally spoken",
    "  embed        a text's embedding vector",
    "  tokenize     a text's token ids and pieces",
    "  bench        the llama-bench rows (pp512 / tg128, tg128@N) on a model",
    "  server-bench a running chat server's rows, read through its ports (--url): the model bench",
    "",
    "dasllama-cli <command> --help lists that command's flags.",
    "A dasllama-server.toml in the current directory, in ~/.dasllama or beside the program supplies the model,",
    "the towers, the speech models and the backend when the flags do not."
]

def cli_usage() : string => "{join(CLI_USAGE_LINES, "\n")}\n"

def command_of(name : string) : CliCommand {
    return CliCommand.server_bench if (name == SERVER_BENCH)
    let cmd = to_enum(type<CliCommand>, name, CliCommand.none)
    return cmd == CliCommand.server_bench ? CliCommand.none : cmd
}

//! The flags every subcommand but `server-bench` takes; the config keys of the same names fill the empty ones.
[CommandLineArgs]
struct CommonArgs {
    @clarg_short = "c"
    @clarg_doc = "TOML config file (default: dasllama-server.toml in the cwd, else in ~/.dasllama, else beside the program); keys mirror the long flag names, explicit flags win"
    config : string

    @clarg_short = "m"
    @clarg_doc = "The LLM GGUF: a path, or a file name under --models-dir"
    model : string

    @clarg_short = "q"
    @clarg_doc = "Weight serving mode: fp32 | q8 (default; file-format spellings serve natively under q8); fp32 = the exactness instrument: CPU home, weights widened at each load, no image"
    quant : string

    @clarg_doc = "DFlash / DFlash2 block drafter - its GGUF or its checkpoint folder: a path, or a name under --models-dir. The model speculates through it on the Metal home - the drafter proposes a block of tokens, the model's own verify accepts a run of them. Unset, a model loaded from a checkpoint folder takes the `dflash2` folder inside it; `none` turns that off"
    drafter : string

    @clarg_doc = "KV cache codec: auto | f32 | f16 | q8_0 | tq4 (rotated 4-bit; needs pow2 head_size) | nvfp4 (FP4 under a scale a 16 elements; needs a head_size of whole 64-element groups; the Vulkan and Metal homes and the CUDA home on a Blackwell card serve it, any other steps down to q8_0) (default auto: f16, or q8_0 on a CPU with no hardware half-float convert, or nvfp4 for a Qwen4 model where it is served); under --gpu vulkan the whole-model driver holds its cache in the same codec for f16, q8_0, tq4 and nvfp4"
    kv_dtype : string

    @clarg_doc = "GPU backend: auto (default: metal, else the home DASLLAMA_CUDA spells, else vulkan when a Vulkan device answers, else cuda when the CUDA home answers, else CPU) | off | metal | metal-required | vulkan | cuda"
    gpu : string

    @clarg_doc = "Metal serving mode when --gpu is unset: off | required"
    metal : string

    @clarg_doc = "vulkan: streamed prefill MoE layers below the resident set (default auto under --gpu vulkan)"
    gpu_stream : int

    @clarg_doc = "vulkan: resident-weight VRAM cap override in MB (default: query the device)"
    gpu_vram_mb : int

    @clarg_doc = "Context length in tokens, served whole: the whole-model GPU driver holds it for every stream or the load fails (the load log names the room). Default: the model's trained context_length, shortened to what the card holds"
    ctx : int

    @clarg_doc = "RoPE scaling override: yarn | linear | none (default: the model file's own rope.scaling keys; none drops them, a file's per-pair factor tensors stay). The Qwen families publish the YaRN recipe and enable it as a setting, for long conversations only: --rope-scaling yarn --rope-scale 4; no other vendor validates it, and a non-Qwen file logs a warning"
    rope_scaling : string

    @clarg_doc = "RoPE scaling factor for the override (default: the file's; yarn needs one)"
    rope_scale : float

    @clarg_doc = "YaRN: the original training context the factor extends (default: the file's)"
    yarn_orig_ctx : int

    @clarg_short = "t"
    @clarg_doc = "Worker-lane cap for the matmul dispatch (default 16; -1 = all cores)"
    threads : int

    @clarg_doc = "Where a bare model name resolves (default ~/.dasllama/models; DASLLAMA_MODELS_DIR overrides)"
    models_dir : string

    @clarg_doc = "Echo the engine's log records (dasllama-cli.log - ~/.dasllama/logs from an installed build, the das root's logs/ from the source tree: a missing Metal profile, a GPU decline, model load) to stderr as they land; stdout stays the answer"
    verbose : bool

    @clarg_doc = "Re-tune this box's dasLLAMA kernels, then relaunch (a fat build carries no tuner and ignores it)"
    tune : bool

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

//! The sampler; a knob left unset (-1) takes the command's default - greedy for `complete`,
//! the chat preset (temp 0.7, top-k 20, top-p 0.95) for `chat` and `talk`, where greedy decoding
//! lets a thinking model loop on its own draft.
[CommandLineArgs]
struct SamplerArgs {
    @clarg_doc = "Sampling temperature, 0 = greedy (default: 0 for complete, 0.7 for chat and talk)"
    temp : float = -1.0

    @clarg_doc = "Top-k cutoff, 0 = off (default: off for complete, 20 for chat and talk)"
    top_k : int = -1

    @clarg_doc = "Top-p (nucleus) cutoff, keeps the smallest prob mass >= p, 1 = off (default: off for complete, 0.95 for chat and talk)"
    top_p : float = -1.0

    @clarg_doc = "Min-p cutoff relative to the max probability (default 0 = off)"
    min_p : float

    @clarg_doc = "Multiplicative repetition penalty over recent tokens (default 1 = off)"
    repeat_penalty : float = 1.0

    @clarg_doc = "Presence penalty: flat logit subtraction for recent tokens (default 0)"
    presence_penalty : float

    @clarg_doc = "Frequency penalty: per-occurrence logit subtraction (default 0)"
    frequency_penalty : float

    @clarg_short = "s"
    @clarg_doc = "Sampling seed, 0 = the session's fixed default (default 0)"
    seed : int

    @clarg_short = "n"
    @clarg_doc = "Max tokens per reply (default: 256 for complete; 16384 for chat and talk, the server's default - a thinking model spends the budget's head on its reasoning; the context caps it)"
    max_tokens : int
}

//! The sampler knobs resolved for a command: a knob left unset (-1) takes the command's default -
//! greedy for a completion, the chat preset for a conversation.
struct SamplerPick {
    temp : float
    top_k : int
    top_p : float
}

def resolve_sampler(s : SamplerArgs; chatty : bool) : SamplerPick
    => SamplerPick(temp = s.temp >= 0.0 ? s.temp : (chatty ? 0.7 : 0.0),
                   top_k = s.top_k >= 0 ? s.top_k : (chatty ? 20 : 0),
                   top_p = s.top_p >= 0.0 ? s.top_p : (chatty ? 0.95 : 1.0))

[CommandLineArgs]
struct CompleteArgs {
    @clarg_short = "p"
    @clarg_doc = "The prompt (or --file, or the first bare argument)"
    prompt : string

    @clarg_short = "f"
    @clarg_doc = "Read the prompt from this file"
    file : string

    @clarg_path
    @clarg_doc = "Complete about an image: the prompt becomes a chat turn carrying it (needs --image-mmproj)"
    image : string

    @clarg_doc = "The vision mmproj GGUF; required with --image"
    image_mmproj : string

    @clarg_doc = "Print the reply only - no token counts or rates after it"
    quiet : bool
}

[CommandLineArgs]
struct ChatArgs {
    @clarg_doc = "The system prompt"
    system : string

    @clarg_doc = "Read the turns from this file instead of the terminal, one message per line (slash commands work); the reply follows each"
    script : string

    @clarg_doc = "The vision mmproj GGUF: arms /image"
    image_mmproj : string

    @clarg_doc = "The audio mmproj GGUF: arms /audio (the E-series mmproj serves both, pass the same file twice)"
    audio_mmproj : string

    @clarg_doc = "A TTS model GGUF: /speak on writes every reply to a WAV file"
    tts : string

    @clarg_short = "v"
    @clarg_doc = "Voice name for --tts (default: the model's first voice)"
    voice : string

    @clarg_doc = "Speech speed multiplier for --tts (default 1.0)"
    speed : float

    @clarg_doc = "Where the spoken replies land, reply_<n>.wav each (default: the cwd)"
    out_dir : string

    @clarg_doc = "Hide a thinking model's reasoning (default: it streams before the answer, a blank line between)"
    hide_thinking : bool

    @clarg_doc = "Answer directly on a hybrid thinking model (default: the model's own default)"
    no_think : bool

    @clarg_doc = "Print the reply only - no token counts or rates after it"
    quiet : bool
}

[CommandLineArgs]
struct TranslateArgs {
    @clarg_doc = "The translation model: a Firefox Translations `model.<pair>.intgemm.alphas.bin` with its `vocab.<pair>.spm` beside it (or its .dlim), or an LLM GGUF (MiLMMT-46, or any instruct model - it answers through its chat template, thinking off); the first bare argument works too; a path, or a file name under --models-dir"
    nmt : string

    @clarg_doc = "The source language code for a translation LLM (ru, en, de, ...); a Firefox Translations model reads its own"
    from : string

    @clarg_doc = "The target language code for a translation LLM (default en); a Firefox Translations model writes its own"
    to : string

    @clarg_doc = "Read the sentences from this file instead of the terminal, one a line (slash commands work); the translation follows each"
    script : string

    @clarg_doc = "Serve the weights widened to f32 - the CPU home's lane: the run serves on the CPU unless --gpu names a GPU home, which refuses the lane by name (default: the Q8_0 lane, the faster one)"
    exact : bool

    @clarg_doc = "A TTS model GGUF: speaks every translation from the start, translation_<n>.wav under --out-dir (/speak off stops, /speak on resumes); pick one that speaks the target language"
    tts : string

    @clarg_short = "v"
    @clarg_doc = "Voice name for --tts (default: the model's first voice)"
    voice : string

    @clarg_doc = "Speech speed multiplier for --tts (default 1.0)"
    speed : float

    @clarg_doc = "Where the spoken translations land, translation_<n>.wav each (default: the cwd)"
    out_dir : string

    @clarg_doc = "Print the translation only - no timing after it"
    quiet : bool
}

[CommandLineArgs]
struct TranscribeArgs {
    @clarg_short = "a"
    @clarg_doc = "The ASR model (GGUF or .bin): a path, or a file name under --models-dir"
    asr : string

    @clarg_doc = "mmproj for a GGUF ASR model (paired with --asr)"
    mmproj : string

    @clarg_short = "f"
    @clarg_doc = "The audio file to transcribe (wav / mp3 / flac / ogg; or the first bare argument)"
    file : string

    @clarg_short = "o"
    @clarg_doc = "Write the transcript here instead of stdout"
    out : string

    @clarg_short = "l"
    @clarg_doc = "Language hint (default: auto for a model that detects it, its one language for a one-language model, else en)"
    lang : string
}

[CommandLineArgs]
struct SpeakArgs {
    @clarg_doc = "The TTS model GGUF: a path, or a file name under --models-dir"
    tts : string

    @clarg_doc = "The text to speak (or --file, or the first bare argument)"
    text : string

    @clarg_short = "f"
    @clarg_doc = "Read the text from this file"
    file : string

    @clarg_short = "o"
    @clarg_doc = "The WAV file to write (16-bit PCM, the model's rate; default out.wav)"
    out : string

    @clarg_short = "v"
    @clarg_doc = "Voice name or alias (default: the model's first voice)"
    voice : string

    @clarg_doc = "Speech speed multiplier (default 1.0)"
    speed : float

    @clarg_doc = "TTS weight lane: default (no pin: the formats the model's file stores, an f32 KittenTTS or Kokoro file as Q8_0) | q8 (every quantized layer as Q8_0) | f32 (the reference lane)"
    tts_lane : string

    @clarg_doc = "Print the generator's per-op profile"
    prof : bool
}

[CommandLineArgs]
struct TalkArgs {
    @clarg_short = "a"
    @clarg_doc = "The ASR model (GGUF or .bin) that hears --in"
    asr : string

    @clarg_doc = "mmproj for a GGUF ASR model (paired with --asr)"
    mmproj : string

    @clarg_short = "i"
    @clarg_name = "in"
    @clarg_doc = "The audio file to answer (wav / mp3 / flac / ogg; or the first bare argument)"
    in_file : string

    @clarg_short = "p"
    @clarg_doc = "A text prompt to answer instead of --in"
    prompt : string

    @clarg_doc = "The system prompt"
    system : string

    @clarg_short = "l"
    @clarg_doc = "Language hint for the ASR model (default: auto for a model that detects it, its one language for a one-language model, else en)"
    lang : string

    @clarg_doc = "The TTS model GGUF that speaks the reply"
    tts : string

    @clarg_short = "v"
    @clarg_doc = "Voice name or alias (default: the model's first voice)"
    voice : string

    @clarg_doc = "Speech speed multiplier (default 1.0)"
    speed : float

    @clarg_short = "o"
    @clarg_doc = "The WAV file the reply is spoken to (default reply.wav)"
    out : string

    @clarg_doc = "Answer directly on a hybrid thinking model (default: the model's own default)"
    no_think : bool

    @clarg_doc = "Print the reply only - no transcript, counts or rates"
    quiet : bool
}

//! The speaker flags of the commands that speak (chat, speak, talk): the WAV is always the
//! artifact, playback is asked for.
[CommandLineArgs]
struct PlayArgs {
    @clarg_doc = "Also play each spoken reply through the speaker once its WAV has landed (blocks until the clip ends; a box with no audio device says so and keeps writing the files)"
    play : bool

    @clarg_doc = "With --play: drive the null audio backend instead of a device (a test box, a CI runner)"
    null_audio : bool
}

//! The microphone flags of the commands that listen (chat, translate): an utterance heard by the ASR model becomes the
//! next line, as if typed.
[CommandLineArgs]
struct MicArgs {
    @clarg_doc = "Listen to the microphone: vad (each utterance ends at a pause, hands-free) | ptt (Enter on an empty line starts recording, Enter again stops; typing still works)"
    mic : string

    @clarg_doc = "The ASR model that hears the microphone (GGUF or .bin): a path, or a file name under --models-dir (default: the config's asr)"
    asr : string

    @clarg_doc = "mmproj for the microphone's GGUF ASR model, the --asr one or the config's (default: the config's mmproj when the ASR is the config's)"
    asr_mmproj : string

    @clarg_short = "l"
    @clarg_doc = "Language hint for the ASR model (default: a translator's source language; else auto for a model that detects it, its one language for a one-language model, else en)"
    lang : string
}

[CommandLineArgs]
struct EmbedArgs {
    @clarg_doc = "The text to embed (or --file, or the first bare argument)"
    text : string

    @clarg_short = "f"
    @clarg_doc = "Read the text from this file"
    file : string

    @clarg_doc = "Print the vector as a JSON array (default: one float per line)"
    json : bool
}

[CommandLineArgs]
struct TokenizeArgs {
    @clarg_doc = "The text to tokenize (or --file, or the first bare argument)"
    text : string

    @clarg_short = "f"
    @clarg_doc = "Read the text from this file"
    file : string

    @clarg_doc = "Print the ids only, space-separated (default: one `id<TAB>piece` per line)"
    ids : bool

    @clarg_doc = "Do not add the model's BOS / leading specials"
    no_special : bool
}

[CommandLineArgs]
struct BenchArgs {
    @clarg_short = "p"
    @clarg_doc = "Prompt tokens per pp rep (default 512, llama-bench -p; 0 skips the row)"
    plen : int = 512

    @clarg_short = "n"
    @clarg_doc = "Generated tokens per tg rep (default 128, llama-bench -n; 0 skips the row)"
    ngen : int = 128

    @clarg_short = "r"
    @clarg_doc = "Timed repetitions per row after an untimed warmup (default 5, llama-bench -r)"
    reps : int = 5

    @clarg_doc = "Streams of the batched tg row, tg<n>@<npl>: that many streams through the scheduler, the summed rate (default 0 = no batched row)"
    npl : int

    @clarg_short = "o"
    @clarg_doc = "Output: txt (default) | md (a llama-bench-style table)"
    output : string
}

//! The parsed command line: which subcommand, the shared flags, the sampler, the subcommand's
//! own flags, the bare arguments after the flags, and the refusal when it did not parse.
struct CliPlan {
    cmd : CliCommand
    common : CommonArgs
    sampler : SamplerArgs = SamplerArgs()
    complete : CompleteArgs
    chat : ChatArgs
    transcribe : TranscribeArgs
    speak : SpeakArgs
    talk : TalkArgs
    translate : TranslateArgs
    playback : PlayArgs      // chat, speak, talk, translate
    mic : MicArgs            // chat, translate
    embed : EmbedArgs
    tokenize : TokenizeArgs
    bench : BenchArgs = BenchArgs()
    rest : array<string>     // the subcommand's argv slice, verbatim
    bare : array<string>     // the non-flag tokens of that slice, in order
    help : bool
    error : string
}

//! One struct parsed from the subcommand's slice; false with the parser's reason.
def private parse_into(var target : auto(TT); args : array<string>; var err : string&) : bool {
    var r <- parse_args(type<TT -const -&>, args)
    if (r |> is_err) {
        err = r |> unwrap_err
        return false
    }
    target <- r |> move_unwrap
    return true
}

//! Every flag `cmd` takes - the shared ones, the sampler, speaker and microphone flags where it has them, its own - as one
//! info: what clargs' walks read a command's arguments against
def private command_flags(cmd : CliCommand) : CommandInfo {
    var merged = CommandInfo()
    var inscope infos <- command_infos(cmd)
    for (info in infos) {
        merged.args |> push_clone_from(info.args)   // the info holds arrays: a clone per entry
    }
    return <- merged
}

def private command_infos(cmd : CliCommand) : array<CommandInfo> {
    var infos : array<CommandInfo>
    infos |> emplace(get_command_info(type<CommonArgs>))
    if (cmd == CliCommand.complete || cmd == CliCommand.chat || cmd == CliCommand.talk) {
        infos |> emplace(get_command_info(type<SamplerArgs>))
    }
    if (speaks(cmd)) {
        infos |> emplace(get_command_info(type<PlayArgs>))
    }
    if (listens(cmd)) {
        infos |> emplace(get_command_info(type<MicArgs>))
    }
    if (cmd == CliCommand.complete) {
        infos |> emplace(get_command_info(type<CompleteArgs>))
    } elif (cmd == CliCommand.chat) {
        infos |> emplace(get_command_info(type<ChatArgs>))
    } elif (cmd == CliCommand.transcribe) {
        infos |> emplace(get_command_info(type<TranscribeArgs>))
    } elif (cmd == CliCommand.speak) {
        infos |> emplace(get_command_info(type<SpeakArgs>))
    } elif (cmd == CliCommand.talk) {
        infos |> emplace(get_command_info(type<TalkArgs>))
    } elif (cmd == CliCommand.translate) {
        infos |> emplace(get_command_info(type<TranslateArgs>))
    } elif (cmd == CliCommand.embed) {
        infos |> emplace(get_command_info(type<EmbedArgs>))
    } elif (cmd == CliCommand.tokenize) {
        infos |> emplace(get_command_info(type<TokenizeArgs>))
    } elif (cmd == CliCommand.bench) {
        infos |> emplace(get_command_info(type<BenchArgs>))
    }
    return <- infos
}

//! The commands that can hear their input from the microphone, and so take the microphone flags.
def listens(cmd : CliCommand) : bool => cmd == CliCommand.chat || cmd == CliCommand.translate

//! The commands that can speak a reply, and so take the speaker flags.
def speaks(cmd : CliCommand) : bool => cmd == CliCommand.chat || cmd == CliCommand.speak || cmd == CliCommand.talk || cmd == CliCommand.translate

//! The help for one subcommand: its own flags, the sampler where it samples, the speaker flags
//! where it speaks, then the shared flags.
def command_help(cmd : CliCommand) : string {
    let name = "dasllama-cli {cmd}"
    var text = ""
    if (cmd == CliCommand.complete) {
        text = format_help(get_command_info(type<CompleteArgs>), name)
    } elif (cmd == CliCommand.chat) {
        text = format_help(get_command_info(type<ChatArgs>), name)
    } elif (cmd == CliCommand.transcribe) {
        text = format_help(get_command_info(type<TranscribeArgs>), name)
    } elif (cmd == CliCommand.speak) {
        text = format_help(get_command_info(type<SpeakArgs>), name)
    } elif (cmd == CliCommand.talk) {
        text = format_help(get_command_info(type<TalkArgs>), name)
    } elif (cmd == CliCommand.translate) {
        text = format_help(get_command_info(type<TranslateArgs>), name)
    } elif (cmd == CliCommand.embed) {
        text = format_help(get_command_info(type<EmbedArgs>), name)
    } elif (cmd == CliCommand.tokenize) {
        text = format_help(get_command_info(type<TokenizeArgs>), name)
    } elif (cmd == CliCommand.bench) {
        text = format_help(get_command_info(type<BenchArgs>), name)
    }
    if (cmd == CliCommand.complete || cmd == CliCommand.chat || cmd == CliCommand.talk) {
        text = "{text}\nsampling:\n{format_help(get_command_info(type<SamplerArgs>), name)}"
    }
    if (speaks(cmd)) {
        text = "{text}\nspeaker:\n{format_help(get_command_info(type<PlayArgs>), name)}"
    }
    if (listens(cmd)) {
        text = "{text}\nmicrophone:\n{format_help(get_command_info(type<MicArgs>), name)}"
    }
    return "{text}\nshared flags:\n{format_help(get_command_info(type<CommonArgs>), name)}"
}

//! `argv` is the program's own arguments (after the daslang `--` under the JIT): the subcommand
//! first, its flags after. Nothing loads here; a plan whose `error` is non-empty is refused
//! with that text, `help` asks for the usage or the subcommand's help. `server-bench` keeps
//! `rest` whole: its flags are the model bench's.
def parse_cli(argv : array<string>) : CliPlan {
    var plan = CliPlan()
    if (empty(argv)) {
        plan.help = true
        return <- plan
    }
    let first = argv[0]
    if (first == "--help" || first == "-?" || first == "help" || first == "--show-help") {
        plan.help = true
        return <- plan
    }
    plan.cmd = command_of(first)
    if (plan.cmd == CliCommand.none) {
        plan.error = "unknown command '{first}' (one of {join(CLI_COMMANDS, " | ")})"
        return <- plan
    }
    plan.rest <- [for (i in range(1, length(argv))); argv[i]]
    for (a in plan.rest) {   // `<command> --help` in every spelling: the shipped exe owns argv, and clargs would drop an unknown --help
        if (a == "--help" || a == "-h" || a == "-?" || a == "--show-help") {
            plan.help = true
            return <- plan
        }
    }
    return <- plan if (plan.cmd == CliCommand.server_bench)
    var err = ""
    if (!parse_into(plan.common, plan.rest, err)) {
        plan.error = err
        return <- plan
    }
    if (plan.common.help) {
        plan.help = true
        return <- plan
    }
    var ok = true
    if (plan.cmd == CliCommand.complete || plan.cmd == CliCommand.chat || plan.cmd == CliCommand.talk) {
        ok = parse_into(plan.sampler, plan.rest, err)
    }
    if (ok && speaks(plan.cmd)) {
        ok = parse_into(plan.playback, plan.rest, err)
    }
    if (ok && listens(plan.cmd)) {
        ok = parse_into(plan.mic, plan.rest, err)
    }
    if (ok) {
        ok = parse_command_args(plan, err)
    }
    if (!ok) {
        plan.error = err
        return <- plan
    }
    plan.error = take_bare(plan, first)
    return <- plan
}

//! The tokens of `plan.rest` that are neither flags nor a value-flag's value, in order, into `plan.bare`: the prompt, the
//! file, the text a command accepts bare. "" when every flag-shaped argument is the command's, else the refusal naming
//! the first that is not
def private take_bare(var plan : CliPlan; word : string) : string {
    var inscope flags <- command_flags(plan.cmd)
    let refusal = unclaimed_flag_refusal(plan.rest, flags, "`dasllama-cli {word} --help`")
    return refusal if (!empty(refusal))
    plan.bare <- collect_positional_args(plan.rest, flags)
    return ""
}

//! The subcommand's own struct off `plan.rest`; false with the parser's reason.
def private parse_command_args(var plan : CliPlan; var err : string&) : bool {
    if (plan.cmd == CliCommand.complete) {
        return parse_into(plan.complete, plan.rest, err)
    } elif (plan.cmd == CliCommand.chat) {
        return parse_into(plan.chat, plan.rest, err)
    } elif (plan.cmd == CliCommand.transcribe) {
        return parse_into(plan.transcribe, plan.rest, err)
    } elif (plan.cmd == CliCommand.speak) {
        return parse_into(plan.speak, plan.rest, err)
    } elif (plan.cmd == CliCommand.talk) {
        return parse_into(plan.talk, plan.rest, err)
    } elif (plan.cmd == CliCommand.translate) {
        return parse_into(plan.translate, plan.rest, err)
    } elif (plan.cmd == CliCommand.embed) {
        return parse_into(plan.embed, plan.rest, err)
    } elif (plan.cmd == CliCommand.tokenize) {
        return parse_into(plan.tokenize, plan.rest, err)
    } elif (plan.cmd == CliCommand.bench) {
        return parse_into(plan.bench, plan.rest, err)
    }
    return true
}

// ===== The config file =====

//! What `dasllama-server.toml` supplies when a flag is empty: the same keys the server reads,
//! plus the default `[[models]]` roster entry where the file carries a roster.
struct CliConfig {
    path : string            // "" when no file was found
    model : string
    image_mmproj : string
    audio_mmproj : string
    asr : string
    mmproj : string
    tts : string
    tts_lane : string
    tts_voices_dir : string
    quant : string
    kv_dtype : string
    gpu : string
    metal : string
    gpu_stream : int
    gpu_stream_set : bool
    gpu_vram_mb : int
    ctx : int
    rope_scaling : string
    rope_scale : float
    yarn_orig_ctx : int
    threads : int
    threads_set : bool
    models_dir : string
    error : string           // the read or parse failure of an explicit --config
}

//! The roster's default entry (`default = true`, else the first): its path and per-model
//! overrides land on the config where the flat keys left them empty.
def private apply_roster(root : JsonValue?; var cfg : CliConfig) {
    let mv = root?["models"]
    if (mv == null || !(mv.value is _array)) {
        return
    }
    var pick_at = -1
    var idx = 0
    for (e in mv.value as _array) {
        if (pick_at < 0 || (e?["default"] ?? false)) {
            pick_at = idx
        }
        break if (e?["default"] ?? false)
        idx++
    }
    if (pick_at < 0) {
        return
    }
    let pick = (mv.value as _array)[pick_at]
    if (empty(cfg.model)) {
        cfg.model = pick?["path"] ?? ""
    }
    if (empty(cfg.image_mmproj)) {
        cfg.image_mmproj = pick?["image_mmproj"] ?? ""
    }
    if (empty(cfg.audio_mmproj)) {
        cfg.audio_mmproj = pick?["audio_mmproj"] ?? ""
    }
    if (empty(cfg.quant)) {
        cfg.quant = pick?["quant"] ?? ""
    }
    if (empty(cfg.kv_dtype)) {
        cfg.kv_dtype = pick?["kv_dtype"] ?? ""
    }
    if (cfg.ctx <= 0) {
        cfg.ctx = int(pick?["ctx"] ?? 0l)
    }
    if (empty(cfg.rope_scaling)) {
        cfg.rope_scaling = pick?["rope_scaling"] ?? ""
    }
    if (cfg.rope_scale <= 0.0) {
        cfg.rope_scale = float(pick?["rope_scale"] ?? 0.0lf)
    }
    if (cfg.yarn_orig_ctx <= 0) {
        cfg.yarn_orig_ctx = int(pick?["yarn_orig_ctx"] ?? 0l)
    }
}
// the first table of an array-of-tables key, null when the key holds anything else
def private first_table(root : JsonValue?; key : string) : JsonValue const? {
    let v = root?[key]
    return null if (v == null || !(v.value is _array) || empty(v.value as _array))
    return (v.value as _array)[0]
}

//! Parse a config file's text into the keys the CLI understands; unknown keys are ignored.
def parse_cli_config(body : string; var cfg : CliConfig) : bool {
    var terr = ""
    var root = read_toml(body, terr)
    if (root == null) {
        cfg.error = "bad TOML: {terr}"
        return false
    }
    cfg.model = root?["model"] ?? ""
    cfg.image_mmproj = root?["image_mmproj"] ?? ""
    cfg.audio_mmproj = root?["audio_mmproj"] ?? ""
    // a speech key is one path, or an [[asr]] / [[tts]] roster whose first table is the default model
    let asr0 = first_table(root, "asr")
    cfg.asr = asr0 != null ? (asr0?["path"] ?? "") : (root?["asr"] ?? "")
    cfg.mmproj = asr0 != null ? (asr0?["mmproj"] ?? "") : (root?["mmproj"] ?? "")
    let tts0 = first_table(root, "tts")
    cfg.tts = tts0 != null ? (tts0?["path"] ?? "") : (root?["tts"] ?? "")
    cfg.tts_lane = tts0 != null ? (tts0?["lane"] ?? "") : (root?["tts_lane"] ?? "")
    cfg.tts_voices_dir = tts0 != null ? (tts0?["voices_dir"] ?? "") : (root?["tts_voices_dir"] ?? "")
    cfg.quant = root?["quant"] ?? ""
    cfg.kv_dtype = root?["kv_dtype"] ?? ""
    cfg.gpu = root?["gpu"] ?? ""
    cfg.metal = root?["metal"] ?? ""
    cfg.gpu_stream_set = key_exists(root, "gpu_stream")
    cfg.gpu_stream = int(root?["gpu_stream"] ?? 0l)
    cfg.rope_scaling = root?["rope_scaling"] ?? ""
    cfg.rope_scale = float(root?["rope_scale"] ?? 0.0lf)
    cfg.yarn_orig_ctx = int(root?["yarn_orig_ctx"] ?? 0l)
    cfg.gpu_vram_mb = int(root?["gpu_vram_mb"] ?? 0l)
    cfg.ctx = int(root?["ctx"] ?? 0l)
    cfg.threads_set = key_exists(root, "threads")
    cfg.threads = int(root?["threads"] ?? 0l)
    cfg.models_dir = root?["models_dir"] ?? ""
    apply_roster(root, cfg)
    unsafe {
        delete root
    }
    return true
}

//! Read the config the plan names, or the `discovered` one (`user_state`'s `discover_config`, ""
//! for none); a missing explicit `--config` is the error, a missing discovered file is no config.
def load_cli_config(named, discovered : string) : CliConfig {
    var cfg : CliConfig
    cfg.path = !empty(named) ? named : discovered
    if (empty(cfg.path)) {
        return cfg
    }
    let body = fread(cfg.path)
    if (empty(body)) {
        cfg.error = "cannot read config '{cfg.path}'"
        return cfg
    }
    parse_cli_config(body, cfg)
    return cfg
}

//! The config's values land on every shared flag the command line left empty.
def fill_common(var c : CommonArgs; cfg : CliConfig) {
    if (empty(c.model)) {
        c.model = cfg.model
    }
    if (empty(c.quant)) {
        c.quant = cfg.quant
    }
    if (empty(c.kv_dtype)) {
        c.kv_dtype = cfg.kv_dtype
    }
    if (empty(c.gpu)) {
        c.gpu = cfg.gpu
    }
    if (empty(c.metal)) {
        c.metal = cfg.metal
    }
    if (c.ctx <= 0) {
        c.ctx = cfg.ctx
    }
    if (empty(c.rope_scaling)) {
        c.rope_scaling = cfg.rope_scaling
    }
    if (c.rope_scale <= 0.0) {
        c.rope_scale = cfg.rope_scale
    }
    if (c.yarn_orig_ctx <= 0) {
        c.yarn_orig_ctx = cfg.yarn_orig_ctx
    }
    if (c.threads == 0 && cfg.threads_set) {
        c.threads = cfg.threads
    }
    if (empty(c.models_dir)) {
        c.models_dir = cfg.models_dir
    }
}

//! A model spelling to the file it names: a path as given when it exists, else a bare name
//! under `models_dir`; "" when neither exists.
def resolve_model_path(spec : string; models_dir : string) : string {
    if (empty(spec)) {
        return ""
    }
    if (stat(spec).is_valid) {
        return spec
    }
    if (find(spec, "/") < 0 && find(spec, "\\") < 0 && !empty(models_dir)) {
        let under = path_join(models_dir, spec)
        if (stat(under).is_valid) {
            return under
        }
    }
    return ""
}

//! What a subcommand refuses before any model loads - a missing input, a knob pair that cannot
//! both hold, a spelling that is not one of the choices - as the refusal text, "" when the plan
//! holds. The config has already filled the flags it fills. File existence and model loading
//! stay with the run: they need the rig.
def validate_plan(plan : CliPlan; cfg : CliConfig) : string {   // nolint:STYLE037 - one flat ladder, an arm per command
    var err = ""
    if (listens(plan.cmd) && !empty(plan.mic.mic)) {
        return "--mic is vad | ptt, not '{plan.mic.mic}'" if (plan.mic.mic != "vad" && plan.mic.mic != "ptt")
        return "--mic needs an ASR model - pass --asr <gguf|bin> or configure one" if (empty(plan.mic.asr) && empty(cfg.asr))
        return "--mic with --script: the script is the input - drop one" if (!empty(plan.chat.script) || !empty(plan.translate.script))
    }
    if (plan.cmd == CliCommand.complete) {
        let prompt = text_input(plan.complete.prompt, plan.complete.file, plan.bare, err)
        return err if (!empty(err))
        return "nothing to complete - pass --prompt, --file, or the prompt as the first argument" if (empty(prompt))
        let image_spec = !empty(plan.complete.image_mmproj) ? plan.complete.image_mmproj : cfg.image_mmproj
        return "--image needs --image-mmproj <vision mmproj gguf>" if (!empty(plan.complete.image) && empty(image_spec))
    } elif (plan.cmd == CliCommand.chat) {
        if (!empty(plan.chat.script) && empty(fread(plan.chat.script))) {
            return "could not read --script {plan.chat.script}"
        }
        return "--play needs a speech model - pass --tts <gguf> or configure one" if (plan.playback.play && empty(plan.chat.tts) && empty(cfg.tts))
    } elif (plan.cmd == CliCommand.translate) {
        return "no translation model - pass --nmt <model.bin> or the model as the first argument" if (empty(plan.translate.nmt) && empty(plan.bare))
        if (!empty(plan.translate.script) && empty(fread(plan.translate.script))) {
            return "could not read --script {plan.translate.script}"
        }
        return "--play needs a speech model - pass --tts <gguf>" if (plan.playback.play && empty(plan.translate.tts))
    } elif (plan.cmd == CliCommand.transcribe) {
        let file = !empty(plan.transcribe.file) ? plan.transcribe.file : (empty(plan.bare) ? "" : plan.bare[0])
        return "nothing to transcribe - pass --file <audio> or the file as the first argument" if (empty(file))
        return "no ASR model - pass --asr <gguf|bin> or configure one" if (empty(plan.transcribe.asr) && empty(cfg.asr))
    } elif (plan.cmd == CliCommand.speak) {
        let text = text_input(plan.speak.text, plan.speak.file, plan.bare, err)
        return err if (!empty(err))
        return "nothing to say - pass --text, --file, or the text as the first argument" if (empty(text))
        return "no TTS model - pass --tts <gguf> or configure one" if (empty(plan.speak.tts) && empty(cfg.tts))
    } elif (plan.cmd == CliCommand.talk) {
        let in_file = !empty(plan.talk.in_file) ? plan.talk.in_file : (empty(plan.bare) ? "" : plan.bare[0])
        return "nothing to answer - pass --in <audio> or --prompt <text>" if (empty(in_file) && empty(plan.talk.prompt))
        return "no ASR model to hear --in - pass --asr <gguf|bin> or configure one" if (!empty(in_file) && empty(plan.talk.asr) && empty(cfg.asr))
        return "no TTS model to speak the reply - pass --tts <gguf> or configure one" if (empty(plan.talk.tts) && empty(cfg.tts))
    } elif (plan.cmd == CliCommand.embed) {
        let text = text_input(plan.embed.text, plan.embed.file, plan.bare, err)
        return err if (!empty(err))
        return "nothing to embed - pass --text, --file, or the text as the first argument" if (empty(text))
    } elif (plan.cmd == CliCommand.tokenize) {
        let text = text_input(plan.tokenize.text, plan.tokenize.file, plan.bare, err)
        return err if (!empty(err))
        return "nothing to tokenize - pass --text, --file, or the text as the first argument" if (empty(text))
    } elif (plan.cmd == CliCommand.bench) {
        let fmt = to_lower(plan.bench.output)
        return "--output is txt | md" if (!empty(fmt) && fmt != "txt" && fmt != "md")
        return "nothing to measure - -p and -n are both 0" if (plan.bench.plen <= 0 && plan.bench.ngen <= 0)
    }
    return ""
}

//! The text a subcommand reads: the flag, else the file, else the first bare token; "" when none.
def text_input(flag, file : string; bare : array<string>; var err : string&) : string {
    if (!empty(flag)) {
        return flag
    }
    if (!empty(file)) {
        let body = fread(file)
        if (empty(body)) {
            err = "could not read {file}"
        }
        return body
    }
    return empty(bare) ? "" : bare[0]
}

//! The language hint a session takes from `--lang` over the model's `languages` (its caps): the flag, else "" - the
//! facade's `create_session` picks the model's default. A hint the model cannot take is refused with what it does
//! take, in `why`.
def asr_lang_hint(languages : array<string>; flag : string; var why : string&) : string {
    return flag if (empty(flag) || flag == "auto")
    if (empty(languages)) {
        why = "this ASR model detects the language itself - drop --lang (or pass --lang auto)"
        return ""
    }
    if (find_index(languages, flag) < 0) {
        why = "'{flag}' is not a language this ASR model takes - it takes: {join(languages, ", ")}"
        return ""
    }
    return flag
}
