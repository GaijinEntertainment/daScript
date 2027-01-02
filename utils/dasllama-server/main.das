options gen2
options gc               // standalone JIT loop collects between update calls
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)

// dasllama-server — an OpenAI-compatible HTTP server over the dasLLAMA facade.
//
//   bin/daslang -jit utils/dasllama-server/main.das -- --model <model.gguf> [--port 8080] [--quant q8]
//                                                       [--kv-dtype f16] [--asr <asr.bin>] [--mmproj <mmproj.gguf>] [--tts <tts.gguf>]
//                                                       [--image-mmproj <mmproj.gguf>] [--config server.toml] [--tune]
//                                                       [--slot-save-path <dir>]
//
// --config points at a TOML file whose keys mirror the long flag names (model = "...", port = 8080,
// kv_dtype = "tq4", ...); explicit CLI flags override it. A config carrying `authoritative = true`
// (what the control page's POST /config writes) flips the top of that precedence instead:
// defaults < CLI < authoritative TOML.
//
// Then point any OpenAI client at http://127.0.0.1:<port>/v1 (opencode, Open WebUI, the `llm` CLI, …).
//
// Per-box tuning: the first start on an untuned box stamps the shipped class profile; what the
// profile cannot answer runs the dasLLAMA kernel tuner (the sidecar exchange is closed - only an
// explicit exchange_accept key in the config consults it); a tune exits so the watchdog can restart
// with the winners (missing = "restart"); `--tune` forces a local re-tune. Set DAS_TUNE_POLICY=error
// while developing to skip per-start tuning (it prints the tuner command instead). The winners live
// in main.tune.json beside this script (DAS_TUNE_MANIFEST moves them). A fat build (the
// download) carries no tuner: its kernels are the class clones, and `--tune` is ignored.

require openai_server           // the server + route handlers (this directory)
require model_catalog           // catalog_models_dir — the models-dir resolution
require user_state              // discover_config + config_save_path + open_logs — what the server writes lives under ~/.dasllama
require dasllama/dasllama       // load_model / QuantMode / load_asr_model
require dasllama/dasllama_llm_adapter
require dasllama_llm/dasllama_mem_plan   // AUTO
require ?das_metal llama/llama_metal   // nolint:STYLE030,LINT019 - the family registers at init
require qwen35/qwen35   // nolint:STYLE030,LINT019 - the family registers at init
require daslib/enum_trait   // to_enum: --mtp-accept by the MtpAccept member's name
require daslib/tune             // [tune_policy] + log_tune_status (the injected guard resolves here)
require ?llvm dasllama/dasllama_exchange   // nolint:STYLE030,LINT019 — OPTIONAL: the sidecar exchange (boot resolver + submit check), built only with dasLLVM
require jobque                  // set_jobque_threads_cap / set_jobque_affinity
require daslib/clargs
require daslib/toml
require daslib/json_boost
require daslib/module_path
require daslib/logger
require daslib/fio
require live_host               // init/update/shutdown lifecycle + standalone exit_requested
require math
require strings                 // to_lower / starts_with (pick_quant's file-quant spellings)
require daslib/strings_boost    // join
require ../common/text_lines.das   // split_trimmed: the comma-separated translate key

let STREAM_INTERVAL_DEFAULT = 4   //! the `stream_interval` key's value when neither the config nor the command line names it

[CommandLineArgs]
struct ServerArgs {
    @clarg_short = "c"
    @clarg_doc = "TOML config file; keys mirror the long flag names (explicit CLI flags override). Without the flag, a dasllama-server.toml in the cwd, in ~/.dasllama or next to the program loads automatically, the first found"
    config : string

    @clarg_short = "m"
    @clarg_doc = "Path to the GGUF model to serve (or model = in --config); an embedding GGUF (one naming its pooling) serves /v1/embeddings from its own worker and is never the default"
    model : string

    @clarg_short = "p"
    @clarg_doc = "Port to listen on (default 8080)"
    port : int

    @clarg_doc = "Interface to listen on (default 127.0.0.1 - this machine only; 0.0.0.0 opens the server to the network)"
    host : string

    @clarg_short = "q"
    @clarg_doc = "Weight serving mode: fp32 | q8 (default); file-format spellings q8_0 | q4_0 | q4_k | q5_k | q6_k | mxfp4 | f16 | bf16 select q8, where those planes serve natively; fp32 = the exactness instrument: CPU home, weights widened at each load, no image"
    quant : string

    @clarg_doc = "KV cache codec: auto | f32 | f16 | q8_0 | tq4 (rotated 4-bit; needs pow2 head_size) | nvfp4 (FP4 under a scale a 16 elements; needs a head_size of whole 64-element groups; the Vulkan and Metal homes and the CUDA home on a Blackwell card serve it, any other steps down to q8_0) (default auto: f16, or q8_0 on a CPU with no hardware half-float convert, or nvfp4 for a Qwen4 model where it is served); under --gpu vulkan the whole-model driver holds its cache in the same codec for f16, q8_0, tq4 and nvfp4; a --family model takes f16, and a qwen35 one q8_0, tq4 and nvfp4 too: any other codec, or nvfp4 on a CUDA card below compute capability 12.0, fails the start with the reason"
    kv_dtype : string

    @clarg_doc = "Metal (GPU) serving mode: off | required (default off). required = the Metal home serves: a model it cannot take fails the load, a call it cannot serve is a hard failure"
    metal : string

    @clarg_doc = "GPU backend: auto (default: metal, else the home DASLLAMA_CUDA spells, else vulkan when a Vulkan device answers, else cuda when the CUDA home answers, else CPU) | off | metal | metal-required | vulkan | cuda. off is the CPU home for every model the server loads, the speech, translation and embedding models with the slots. vulkan and cuda name the discrete home: the whole-model driver serves a model that fits the card whole from the GPU, every stream's cache with it; the control page's model card says what a slot got (a set --metal flag keeps the legacy env-driven path)"
    gpu : string

    @clarg_doc = "vulkan: streamed prefill MoE layers below the resident set (default auto under --gpu vulkan)"
    gpu_stream : int

    @clarg_doc = "vulkan: resident-weight VRAM cap override in MB (default: query the device)"
    gpu_vram_mb : int

    @clarg_short = "a"
    @clarg_doc = "Path to an ASR model (whisper/parakeet/gigaam/qwen3-asr) — enables the /v1/audio/* routes. Repeatable: each model serves under its file's stem, the first is the default; the config's [[asr]] tables give each model its own id, mmproj and workers"
    asr : string

    @clarg_doc = "mmproj for the GGUF Qwen3-ASR route (paired with --asr; with several ASR models, the first one's)"
    mmproj : string

    @clarg_doc = "Path to a TTS model GGUF (kitten-nano, kitten-mini, kokoro-82m, kokoro-ru, with the front-end packs beside them - tts_g2p.bin + tts_postag.bin for the English voices, tts_g2p_ru.bin for the Russian ones; or a pocket-tts-<lang>-q8 file, which needs no pack) — enables /v1/audio/speech. A DIRECTORY serves the front end alone, with no voice: the packs it holds (and tts_ctx_ru.gguf, the Russian stress-context model, where it sits there) answer /v1/audio/phonemes — the normalized text, its stress marks and its phonemes — and /v1/audio/speech refuses. Repeatable: each model serves under its file's stem, the first is the default; the config's [[tts]] tables give each model its own id, lane and voices_dir"
    tts : string

    @clarg_name = "tts-lane"
    @clarg_doc = "TTS weight lane: default (no pin: the formats the model's file stores, an f32 KittenTTS or Kokoro file as Q8_0) | q8 | f32 — the format the speech worker pins around its load (with several TTS models, the first one's)"
    tts_lane : string

    @clarg_name = "tts-voices-dir"
    @clarg_doc = "Directory of voice clips (wav / flac / mp3 / ogg, a few seconds each) a cloning TTS model adds to its voices at boot, each under its file's stem (with several TTS models, the first one's)"
    tts_voices_dir : string

    @clarg_doc = "Translation models, comma-separated: a Firefox Translations model.<pair>.intgemm.alphas.bin (its vocab.<pair>.spm beside it; one direction, its pair from the file name) or a translation-LLM GGUF (MiLMMT-46: any two of its 46 languages) — enables /translate and /languages (the LibreTranslate routes) and the target field of /v1/audio/translations. Each model loads on a worker thread of its own; a pair goes to the first model that serves it"
    translate : string

    @clarg_name = "image-mmproj"
    @clarg_doc = "Vision mmproj (gemma4uv, gemma4v, gemma3v, or qwen3vl_merger, sniffed) for the default model — enables image_url parts on /v1/chat/completions; a --family model reads the file itself (qwen35); a file that carries an audio tower too (the gemma-4 E-series) arms input_audio parts with it"
    image_mmproj : string

    @clarg_name = "image-tokens"
    @clarg_doc = "The most tokens a --family model spends on one picture, 1024 pixels each (config key image_tokens; default 0 = the family's pick, 4096 for qwen35: 2048x2048). A larger picture is scaled down to it, or to half the context where that is less, and the room its tower works in goes by it: lower it on a tight GPU. qwen35 takes no more than its 4096. Refused where no family's model has an image mmproj; a [[models]] entry has an image_tokens of its own"
    image_tokens : int

    @clarg_name = "audio-mmproj"
    @clarg_doc = "Audio mmproj (a whisper-class tower: Qwen2-Audio, Qwen2.5-Omni, Ultravox, Voxtral; or gemma4a) for the default model — enables input_audio parts on /v1/chat/completions. An --image-mmproj that carries an audio tower arms it with no second flag. A --family model takes no audio, and refuses one"
    audio_mmproj : string

    @clarg_doc = "DFlash / DFlash2 block drafter for the default model - its GGUF, or its checkpoint folder (config.json beside model.safetensors): the model speculates through it (the drafter proposes a block of tokens, the model's own verify accepts a run of them) at any stream count, on the Metal home. The drafter is its own ask: it attaches whatever --mtp says, and a model that names one loads with no NextN head, since nothing drafts through the head beside a drafter. Unset, a model loaded from a checkpoint folder takes the `dflash2` folder inside it; `none` turns that off. A [[models]] entry names its own with `drafter`. One block drafter serves a process. A qwen35 --family model on Metal, CUDA or Vulkan takes an MTP head's GGUF here, in place of the one beside its file, or a DFlash2 drafter's, for up to four chats at once (on CUDA eight, or where a weight format has no kernel for many rows, as Q3_K and Q2_K, four with a head and two with a DFlash2 drafter; on an M1 to M4 Mac, with some weight formats, for one chat alone unless --mtp-depth is set); one it cannot run fails the start unless --mtp=false, which leaves it unused; each such model has a drafter of its own."
    drafter : string

    @clarg_doc = "The dasLLAMA_LLM family that serves the default model (config key family; family = on a [[models]] entry names that entry's): llama, on Metal, on a Mac whose GPU has a matrix unit (M5), or qwen35 (dense Qwen3.5), on Metal, CUDA, Vulkan and the CPU, pictures through --image-mmproj, from a quantized file of any format, baked into an image beside it on the first start (on Metal, all but Q8_0). Named, qwen35 serves Qwen3.5 with routed experts too (qwen35moe, as Qwen3.6-35B-A3B), on Metal (any format but NVFP4, MXFP4 and MLX's 6 bits; always baked, Q8_0 too) and the CPU. On Metal, CUDA and Vulkan a qwen35 file with an MTP head, its own or mtp-<name>.gguf beside it, drafts for up to four chats at once (eight on CUDA where every weight format has a kernel for many rows, as Q3_K and Q2_K do not), unless --mtp=false. On an M1 to M4 Mac a file in some weight formats drafts only while one chat decodes alone, unless --mtp-depth is set; the start's log says so. Unset: qwen35 for a dense Qwen3.5 that is all the start serves, or, where the family refuses it or a setting only the engine of dasLLAMA goes by is given, that engine with a warning; that engine for every other model. none: that engine. A model or a setting the family refuses fails the start where the family is named or a key only a family reads is set. A family's model makes no embeddings"
    family : string

    @clarg_doc = "Long-lived asynchronous ASR worker threads (default 1; 2 permits two parallel transcriptions; with several ASR models, the first one's)"
    asr_workers : int

    @clarg_doc = "Context length in tokens, served whole: the whole-model GPU driver holds it for every stream or the load fails (the load log names the room). Default: the model's trained context_length, shortened to what the card holds. A Metal model served from its image alone (no host weights) is cut to the rows of K/V the device's largest buffer holds, with a warning."
    ctx : int

    @clarg_doc = "Default reply token budget when a request omits max_tokens (default 16384; clamped to ctx per request)"
    max_tokens : int

    @clarg_name = "stream-interval"
    @clarg_doc = "The most decode steps a streamed reply's tokens wait to leave as one SSE event while every stream slot is busy (default 4; 1 sends each token alone). A turn's first token and its end never wait, and a server with a free stream slot sends every token as it is made"
    stream_interval : int = STREAM_INTERVAL_DEFAULT

    @clarg_short = "s"
    @clarg_doc = "Max concurrent generation streams (default 4)"
    streams : int

    @clarg_short = "t"
    @clarg_doc = "Worker-lane cap for the matmul dispatch (default 16; -1 = all cores)"
    threads : int

    @clarg_doc = "Jobque compute dispatch: hybrid (default; LLM team, ASR on the team when every LLM slot decodes on a GPU - Metal, or the whole model resident on a Vulkan device - else inline; TTS inline) | team (every caller uses serialized team publishes) | inline (every caller runs independently)"
    team_dispatch : string

    @clarg_doc = "Worker CPU affinity: -1 = platform default (QoS on darwin, off elsewhere), 0 = off, 1 = ideal-CPU hint, 2 = hard mask (DAS_JOBQUE_AFFINITY env overrides)"
    affinity : int = -1

    @clarg_doc = "Prefill chunk in tokens while a stream decodes between two prefill calls (--prefill-decode-steps above 0): decode stalls at most this many per call (default: the serving backend's - 64 on the CPU, a whole 4096-row window on a GPU)"
    chunk : int

    @clarg_doc = "Prefill chunk in tokens while no stream is decoding, never under --chunk (default: the serving backend's - on a GPU the wider of 2048 and the driver's prompt window, 512 on the CPU)"
    chunk_idle : int

    @clarg_doc = "Decode steps the scheduler runs between two prefill calls while a stream is on its prompt. 0 (default) is prefill first: no stream decodes, and none starts, until every admitted prompt is in - a loaded server's order. 1 alternates a decode step and a prefill call, so a stream already replying keeps a token a call; N runs N decode steps a call. Process-wide"
    prefill_decode_steps : int

    @clarg_doc = "KV page size in positions for paged serving (default 64)"
    page_rows : int

    @clarg_doc = "Prefix-cache retention cap in pages (default: one full context per stream; -1 = unbounded)"
    prefix : int

    @clarg_doc = "Recurrent models (Qwen3.5/3.6/3.8 hybrids) cache whole checkpoints instead of pages: the most a slot keeps (0 = none; -1, or unset, = the byte budget's count, 256 to 1024). Every request leaves one at its opening's shared head (the system text or the tool block, whichever its template writes first), one at its opening with the tools, one where its last message starts, one where it ends (ahead of the generation prompt), one at its finished turn; a conversation's own stops are dropped before shared openings"
    prefix_states : int

    @clarg_doc = "The checkpoints' byte budget in MB, snapshots and held pages (default 0 = a quarter of the box's RAM - in a container, of its memory limit where that is lower)"
    prefix_state_mb : int

    @clarg_name = "extra-cache"
    @clarg_doc = "Tokens of room a --family model sets aside at its load for conversations that lost their stream's place to another prompt (config key extra_cache; default 0 = none): one goes there when its place is taken, and comes back with its next turn. On the GPU, or in main memory with --extra-host or where the model is served from the CPU. A size that does not fit beside the model and its streams fails the start with the numbers"
    extra_cache : int

    @clarg_name = "extra-checkpoints"
    @clarg_doc = "The saved states the extra cache of a recurrent --family model has places for (config key extra_checkpoints; default -1 = one per 16384 tokens of it): its rows are of use up to a state alone"
    extra_checkpoints : int = -1

    @clarg_name = "extra-host"
    @clarg_doc = "Keep the extra cache in main memory and not on the card (config key extra_host; default: on the card): more conversations keep their place, and one that comes back is copied over the bus. Needs --extra-cache. Refused on Metal and on the CPU, where there is one memory, and by a family that cannot"
    extra_host : bool

    @clarg_doc = "The states each stream of a recurrent --family model may leave on its way through a prompt, set aside at the load (default -1 = 4, fewer where the context would come out short). A model that can start from any token refuses it, as it does --extra-checkpoints"
    checkpoints : int = -1

    @clarg_doc = "Flat preallocated KV sessions — disables paged serving and the prefix cache"
    flat : bool

    @clarg_doc = "A Metal-served model runs one full prefill window, a short window and one step on a scratch session at its load, so the first request pays no first-use cost (default on; --prewarm=false loads without it)"
    prewarm : bool

    @clarg_name = "turn-close"
    @clarg_doc = "A slot closes a finished turn - evals its closing tokens in line after the last token, ahead of the next request. Default by the slot's kind: on for a paged slot (the CPU, Metal), where the close files the turn's end in the prefix cache so the conversation's next turn attaches there, and --turn-close=false files nothing at a turn's end; off for a slot whose streams live on a GPU device home (Vulkan, CUDA), which parks its rows as the reply left them - there the close costs a run ahead of every back-to-back request and the next turn attaches no further for it"
    turn_close : bool

    @clarg_name = "kv-fixed"
    @clarg_doc = "A Metal-served slot sizes every stream's device K/V once, at the context it serves, when the slot starts (default on). --kv-fixed=false lets a stream's device K/V grow with its conversation, rebuilt each time it is outgrown"
    kv_fixed : bool

    @clarg_doc = "MTP/NextN self-speculative decode. Unset: off, except a slot that runs one stream (--streams 1) on a GPU the model's catalog row lists under serve_mtp (performance/model_specs.das: the platforms, metal or vulkan, where its self-speculation measured a win) - Metal, or the whole model resident on a Vulkan device; off at several streams, on the CPU, on a model the device serves in part, or on a model with no catalog row; a MoE whose routed experts the resident driver sums on the host arms too, and a NextN round on a Vulkan or CUDA home drafts three; a drafting Vulkan slot keeps its streams' caches on the card where the driver runs the draft head, its verify and a rejected round's rollback on the device, and is refused at the load naming it where any of them stays on the host; true/false sets it outright; false (mtp = false on a [[models]] entry) also loads the model with no NextN head, so a head the home cannot serve never fails a slot that does not speculate; it says nothing of a block drafter (--drafter), which attaches under either value, a --family model's aside. Needs a model with an in-file NextN head (the -MTP- GGUFs), a split NextN head beside the model file or named by its catalog row's serve_drafter (mtp-<file>, else mtp-<stem>-Q8_0.gguf, <stem> the file name before its quant token, an unsloth -UD tag dropped; loaded as the trunk's last shard), or an assistant drafter GGUF beside it (gemma-4: the same mtp-<stem>-Q8_0.gguf names), which the load attaches on Metal or on the Vulkan resident driver and which drafts at the box's runtime.mtp_depth_assistant depth on Metal and three a round on a Vulkan or CUDA home - any other model serves plain with a log line. A sampled or penalized request draws each verify row with its own sampler, keeping its distribution at a lower acceptance rate. A constrained reply (response_format, a forced tool_choice) decodes plain. A --family model goes by its family where this is unset; true fails its start where the family has nothing to draft with."
    mtp : bool

    @clarg_name = "mtp-calls-only"
    @clarg_doc = "A speculating slot (--mtp, or the single-stream default) runs a stream's rounds only while its reply is inside a tool call - from the family's call-open token to its call-close token; every other step of the reply is plain. Process-wide. Acts on families whose template writes a call between two markers of one token each (Qwen's <tool_call> pair, gemma-4's); a reply of any other family, and a raw completion, drafts nothing under it. Default off"
    mtp_calls_only : bool

    @clarg_name = "mtp-accept"
    @clarg_doc = "The sampled speculative round's acceptance, process-wide: rejection (the engine's default: the head samples its draft and records q, the round accepts with min(1, p/q)), typical (the sampler's cuts judge the draft on its own row), exact (a draft accepted where the row's draw equals it); a greedy stream is unchanged. Unset keeps the engine's default. A --family model is always exact: with --mtp on the other two fail its start, else a log line says they are not for it."
    mtp_accept : string = ""

    @clarg_name = "draft-confidence"
    @clarg_doc = "The block drafter's confidence cut, process-wide (--drafter, DFlash2): a greedy round keeps its drafts while the running product of their selector probabilities stays at or above this, and its verify runs one row a kept draft; 0 (default) takes DASLLAMA_DFLASH_CONFIDENCE, else the trunk's own default (0.25 over any routed trunk where the drafter's seat applies the cut on the device, the Metal home's; else 0.5 over routed experts - a hyper-connection trunk on any home, any routed trunk on a Vulkan or CUDA home - and none elsewhere); a negative value keeps every draft. A --family model settles for itself how many drafts a round scores, and says so in the log where this is set."
    draft_confidence : float = 0.0

    @clarg_name = "mtp-depth"
    @clarg_doc = "Drafts per speculative round, process-wide (the verify runs depth+1 rows); 0 = the round kind's depth: the box profile's runtime.mtp_depth_nextn / mtp_depth_assistant (1 when unminted), or 3 on a Vulkan or CUDA home. The most a --family model's round drafts, 7 at the most; at 0 it is 3 off an MTP head and a DFlash2 drafter's whole block. On an M1 to M4 Mac, with some weight formats, 0 means 3 at most, and only while one chat decodes alone; a depth set here lifts both limits"
    mtp_depth : int = 0

    @clarg_doc = "RoPE scaling override for the load: yarn | linear | none (default: the model file's own rope.scaling keys; none drops them, a file's per-pair factor tensors stay). The Qwen families publish the YaRN recipe and enable it as a setting, for long conversations only: --rope-scaling yarn --rope-scale 4; no other vendor validates it, and a non-Qwen file logs a warning. The override is baked into the prepared image under its own lane (model.gguf.metal-yarn4.dlim). Per-model in a [[models]] roster: rope_scaling"
    rope_scaling : string

    @clarg_name = "ngram-table"
    @clarg_doc = "Where a hyper-connection model's n-gram table sits for a GPU home's gather (the CUDA and Vulkan homes read every value; the Metal home gathers off the mapped image at every value but host): host (the host gathers each row and sends it, on every home) | card (the table's bytes on the card, which hashes and gathers) | pinned (on the CUDA home page-locked host memory the card reads; the Vulkan home takes it as card) | auto (the card where the table fits with room to spare, else pinned on the CUDA home and the host's gather on the Vulkan home). Unset: auto, unless the engine's DASLLAMA_GPU_NGRAM names another"
    ngram_table : string
    @clarg_name = "token-table"
    @clarg_doc = "Where a model's token table sits for a discrete GPU home's token rows (config key token_table): host (the host embeds each row and sends it) | card (the table's plane on the card, which gathers a row off its token id, and a load the card gathers no row for fails by name) | auto (the card where the plane fits beside the weights and the K/V, else the host). Unset: auto, unless the engine's DASLLAMA_VK_GPU_EMBED=0 keeps the host"
    token_table : string
    @clarg_name = "qsa-indexer"
    @clarg_doc = "Whether the CUDA home serves a model's QSA indexer (the one home with a choice; config key qsa_indexer): off (its attention layers attend to every key) or on (an indexer layer's keys ride the card and its rows attend over the blocks the indexer picks). Unset, it is off unless the engine's DASLLAMA_CUDA_QSA names the seat."
    qsa_indexer : string

    @clarg_name = "recurrent-state"
    @clarg_doc = "The precision a GPU home keeps a hybrid model's recurrent state in, process-wide (config key recurrent_state): auto (the default), f32, or f16 - half the bytes a decode step reads and writes a stream. The Vulkan, CUDA and Metal homes serve f16, on a model none of whose recurrent heads decays past 1. auto keeps the state as f16 wherever a load is served it and as f32 everywhere else, and fails no load; under f16 a hybrid model's load on any other home, or of a model with such a head, fails by name."
    recurrent_state : string

    @clarg_doc = "RoPE scaling factor for the override (default: the file's; yarn needs one)"
    rope_scale : float

    @clarg_doc = "YaRN: the original training context the factor extends (default: the file's)"
    yarn_orig_ctx : int

    @clarg_doc = "Directory the model catalog downloads into (default ~/.dasllama/models; DASLLAMA_MODELS_DIR overrides)"
    models_dir : string

    @clarg_name = "slot-save-path"
    @clarg_doc = "Directory the slot routes save a context into and restore one from (POST /slots/<id>?action=save|restore); unset, they answer 501"
    slot_save_path : string

    @clarg_doc = "Re-tune this box's dasLLAMA kernels, then relaunch (handled before arg parsing; a fat build carries no tuner and ignores it)"
    tune : bool

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

// One [[models]] config entry: a served model + its per-slot overrides. `backend` is the one
// per-model serving knob (auto = the engine's decline ladder decides; cpu = never the device;
// gpu = want the tier). The -1/-2/""/0 sentinels mean "inherit the global flat key".
struct ModelEntry {
    name : string           // route id (default: base_name(path))
    path : string
    backend : string = "auto"
    ctx : int = 0
    quant : string = ""
    kv_dtype : string = ""
    streams : int = -1
    chunk : int = -1
    chunk_idle : int = -1
    page_rows : int = -1    // 0 = flat is meaningful, -1 = inherit
    prefix : int = -2       // -1 = unbounded is meaningful, -2 = inherit
    extra_cache : int = -1        // tokens; -1 = inherit
    extra_checkpoints : int = -1  // -1 = inherit
    extra_host : int = -1         // -1 inherit | 0 the card | 1 main memory
    checkpoints : int = -1        // -1 = inherit
    mtp : int = -1          // -1 inherit | 0 off | 1 on
    rope_scaling : string = ""   // "" inherits the flat key; yarn | linear | none
    rope_scale : float = 0.0     // 0 inherits
    yarn_orig_ctx : int = 0      // 0 inherits
    image_mmproj : string   // vision mmproj (gemma4uv); empty = this model takes text only
    image_tokens : int = -1 // -1 = inherit
    audio_mmproj : string   // audio mmproj; empty = the image mmproj's audio tower, where it carries one
    drafter : string        // DFlash block drafter GGUF or folder; empty = the model folder's own, `none` = none
    family : string         // the dasLLAMA_LLM family that serves it; empty = the engine of dasLLAMA
    is_default : bool = false
}

// registered from [init] so it lands before the tune-policy guard at the top of main: an
// untuned boot consults the exchange only when the config opts in (the exchange is closed; off by default)
[init]
def register_exchange_resolver {
    static_if (typeinfo module_exists(dasllama_exchange)) {
        exchange_register_resolver("dasllama-server.toml")
    }
}

// A clearly model-free boot (no --model/-m, no --config/-c, no discoverable toml) heads for
// setup mode, where no kernel runs - suppress the tune bootstrap so the page opens NOW
// instead of after a multi-minute mint; the serve-restart's configured boot tunes normally.
[init]
def suppress_tune_for_setup {
    var args <- get_user_args()
    var configured = false
    for (a in args) {
        if (a == "--model" || a == "-m" || a == "--config" || a == "-c"
                || a |> starts_with("--model=") || a |> starts_with("--config=")) {
            configured = true
        }
    }
    delete args
    if (!configured && empty(discover_config(get_this_module_dir()))) {
        tune_suppress_mint("no model configured - setup mode boots on fallback kernels")
    }
}

// Lifecycle state is global: JIT heap collection cannot see ordinary stack locals as GC roots.
// main therefore keeps no collectable value alive across maybe_collect_gc().
var private g_setup_mode = false   // no loadable model: serve the catalog/recovery page instead of exiting
var private g_models : array<ModelEntry>
var private g_cfg = ServerArgs()

//! One speech model this boot serves: a --asr / --tts flag (repeatable), or a table of an [[asr]] / [[tts]] roster.
//! The first of a kind is the default - the model a request with no `model` field gets - and the flat `asr` /
//! `mmproj` / `asr_workers` / `tts` / `tts_lane` / `tts_voices_dir` keys read as that entry.
struct SpeechEntry {
    id : string           // the id requests route on; empty = the file's stem
    path : string
    mmproj : string       // ASR: the mmproj a GGUF Qwen3-ASR pairs with
    workers : int         // ASR: worker threads; 0 = one
    lane : string         // TTS: the weight lane; empty = q8
    voices_dir : string   // TTS: voice clips a cloning model adds at boot
}

var private g_asr_models : array<SpeechEntry>
var private g_tts_models : array<SpeechEntry>
var private g_args_parsed = false
var private g_args_ready = false
var private g_server_ready = false
var private g_exit_code = 0
var private g_last_memory_log_at = 0l
var private g_last_gc_at = 0l
var private g_last_heap_stats_read_at = 0l   //! in clock seconds
let GC_MIN_INTERVAL_SECONDS = 60l

//! The refusal of a roster entry that asks `backend = "gpu"` on a start that serves on the CPU home - `cpu_home_why` says
//! why it does, "" for a start with a GPU home - naming the first such entry; "" when none asks. A home that is asked
//! serves or the start fails. Non-private: test_server_flags.das gates it.
def roster_gpu_refusal(entries : array<ModelEntry>; cpu_home_why : string) : string {
    return "" if (empty(cpu_home_why))
    for (ent in entries) {
        if (ent.backend == "gpu") {
            let name = empty(ent.name) ? base_name(ent.path) : ent.name
            return "[[models]] entry '{name}' asks backend = \"gpu\", but no GPU home serves this start ({cpu_home_why}) - drop the entry's backend, or start with a GPU home"
        }
    }
    return ""
}

//! The refusal of an argument no server flag claims - a flag and its value in one argument, a flag the server does not
//! have - naming it; "" when every argument is claimed. Non-private: test_server_flags.das gates it.
def server_unknown_argument(args : array<string>) : string
    => unclaimed_flag_refusal(args, get_command_info(type<ServerArgs>), "`dasllama-server --show-help`")

//! Whether this process was given `flag`, bare or as `flag=value`. Non-private: test_server_flags.das gates it.
def cli_has_flag(flag : string) : bool {
    var args <- get_user_args()
    let has = flag_present(args, flag)
    delete args
    return has
}

// per-key config provenance for the GET /config surface: "cli" | "toml"; absent = default.
// Filled by mark_cli_sources after arg parsing, then by apply_config as TOML keys land.
var private g_cfg_sources : table<string; string>
var private g_cfg_authoritative = false

let CONFIG_KEYS = fixed_array("model", "port", "host", "quant", "kv_dtype", "metal", "gpu",
    "gpu_stream", "gpu_vram_mb", "asr", "mmproj", "image_mmproj", "image_tokens", "audio_mmproj", "drafter", "family", "asr_workers", "tts", "tts_lane", "tts_voices_dir",
    "translate", "ctx", "max_tokens", "stream_interval", "streams", "threads", "team_dispatch", "affinity", "chunk", "chunk_idle", "prefill_decode_steps", "page_rows",
    "prefix", "prefix_states", "prefix_state_mb", "extra_cache", "extra_checkpoints", "extra_host", "checkpoints", "flat", "prewarm", "turn_close", "kv_fixed", "mtp", "mtp_calls_only", "mtp_accept", "draft_confidence", "mtp_depth", "rope_scaling", "rope_scale", "yarn_orig_ctx", "ngram_table", "token_table", "qsa_indexer", "recurrent_state", "models_dir", "models")

//! what a family's model alone reads: the prompt cache it sets aside at its load, and the tokens it spends on a picture
let FAMILY_KEYS = ["extra_cache", "extra_checkpoints", "extra_host", "checkpoints", "image_tokens"]

//! a policy that is on unless the command line or the config file set it: `value` where either named `key`, else on
def private default_on(key : string; value : bool) : bool => cfg_sourced(key) ? value : true

def private from_cli(key : string) : bool
    => (g_cfg_sources?[key] ?? "") == "cli"

//! the interface the front binds: the configured one, else loopback - a server that reaches the network is the operator's choice, never the default

def private toml_has(root : JsonValue?; key : string) : bool {
    if (root == null || !(root.value is _object)) {
        return false
    }
    return key_exists(root.value as _object, key)
}

def private toml_is_array(root : JsonValue?; key : string) : bool {
    let v = root?[key]
    return v != null && (v.value is _array)
}

// An [[asr]] / [[tts]] roster: a table per speech model, in serving order - `path` plus an optional `id`, and the
// kind's own keys (`mmproj`, `workers` / `lane`, `voices_dir`). An entry with no path is skipped with a warning.
def private apply_speech_roster(root : JsonValue?; key : string; var models : array<SpeechEntry>) {
    delete models
    let mv = root?[key]
    for (e in mv.value as _array) {
        let ent = SpeechEntry(id = e?["id"] ?? "", path = e?["path"] ?? "", mmproj = e?["mmproj"] ?? "",
            workers = int(e?["workers"] ?? 0l), lane = e?["lane"] ?? "", voices_dir = e?["voices_dir"] ?? "")
        if (empty(ent.path)) {
            to_log(LOG_WARNING, "dasllama-server: [[{key}]] entry with no path — skipped\n")
            continue
        }
        models |> push(ent)
    }
    g_cfg_sources[key] = "toml"
}

// A roster's first entry and the flat key that reads as it, made one value: the flag the command line gave wins over a
// config that is not authoritative, as it does for every other key; else the entry's value is the key's.
def private flat_or_first(auth : bool; key : string; var flat : string&; var entry : string&) {
    if (!auth && from_cli(key)) {
        entry = flat
    } else {
        flat = entry
    }
}

def private flat_or_first(auth : bool; key : string; var flat : int&; var entry : int&) {
    if (!auth && from_cli(key)) {
        entry = flat
    } else {
        flat = entry
    }
}

//! The roster a kind's flags make when the config carries no table for it: `first` (the flat key's model, with the
//! flat keys that go with it), then every other path the flag named. clargs reads a repeated string flag as its LAST
//! value, so with several the first one named is put back as the default. Non-private: test_server_flags.das gates it.
def roster_from_flags(first : SpeechEntry; paths : array<string>; from_flags : bool) : array<SpeechEntry> {
    var lead = first
    if (from_flags && length(paths) > 1) {
        lead.path = paths[0]
    }
    var roster : array<SpeechEntry>
    roster |> reserve(length(paths) + 1)
    if (!empty(lead.path)) {
        roster |> push(lead)
    }
    if (from_flags) {
        roster |> push_from([for (p in paths); SpeechEntry(path = p); where p != lead.path])
    }
    return <- roster
}

// The speech rosters a boot with no [[asr]] / [[tts]] table serves, off the flags; the flat key reads as the first entry.
def private speech_roster_from_flags(var cfg : ServerArgs) {
    var args <- get_user_args()
    var asr_paths <- find_array_flag_raw_values(args, "--asr")
    asr_paths |> push_from(find_array_flag_raw_values(args, "-a"))
    var tts_paths <- find_array_flag_raw_values(args, "--tts")
    delete args
    if (empty(g_asr_models)) {
        delete g_asr_models
        g_asr_models <- roster_from_flags(SpeechEntry(path = cfg.asr, mmproj = cfg.mmproj, workers = cfg.asr_workers), asr_paths, from_cli("asr"))
        cfg.asr = empty(g_asr_models) ? "" : g_asr_models[0].path
    }
    if (empty(g_tts_models)) {
        delete g_tts_models
        g_tts_models <- roster_from_flags(SpeechEntry(path = cfg.tts, lane = cfg.tts_lane, voices_dir = cfg.tts_voices_dir), tts_paths, from_cli("tts"))
        cfg.tts = empty(g_tts_models) ? "" : g_tts_models[0].path
    }
    delete asr_paths
    delete tts_paths
}

//! Mark `key` as given on the command line, or not. Non-private: test_server_flags.das sets what a process's own
//! arguments would, to read the precedence a config file takes against a flag.
def set_cli_source(key : string; given : bool) {
    if (given) {
        g_cfg_sources[key] = "cli"
    } else {
        g_cfg_sources |> erase(key)
    }
}

//! The ids of this boot's speech roster, in serving order - the path stands in for an entry that names none.
//! Non-private: test_server_flags.das gates the [[asr]] / [[tts]] read.
def speech_roster_ids(tts : bool) : array<string> =>
    <- [for (m in tts ? g_tts_models : g_asr_models); empty(m.id) ? m.path : m.id]

//! whether any configured speech model has its whole file set, or a `cfg.translate` model its file: such a boot serves
//! its speech or translation route with no LLM. Non-private: test_server_flags.das gates the translation arm.
def any_speech_present(cfg : ServerArgs) : bool {
    for (m in g_tts_models) {
        return true if (tts_files_present(m.path))
    }
    for (a in g_asr_models) {
        return true if (stat(a.path).is_valid && (empty(a.mmproj) || stat(a.mmproj).is_valid))
    }
    for (p in translate_paths(cfg.translate)) {
        return true if (stat(p).is_valid)
    }
    return false
}

// a speech roster as the /config surface carries it: each entry under the keys its [[asr]] / [[tts]] table takes
def private speech_roster_json(models : array<SpeechEntry>; tts : bool) : JsonValue? {
    var entries : array<JsonValue?>
    entries |> reserve(length(models))
    for (ent in models) {
        if (tts) {
            entries |> push(JV((id = ent.id, path = ent.path, lane = pick_tts_lane(ent.lane), voices_dir = ent.voices_dir)))
        } else {
            entries |> push(JV((id = ent.id, path = ent.path, mmproj = ent.mmproj, workers = max(ent.workers, 1))))
        }
    }
    return JV(entries)
}

def private cfg_from_toml(root : JsonValue?; key : string; var field : string&; auth : bool) {
    if (toml_has(root, key) && (auth || !from_cli(key))) {
        field = root?[key] ?? ""
        g_cfg_sources[key] = "toml"
    }
}

def private cfg_from_toml(root : JsonValue?; key : string; var field : int&; auth : bool) {
    if (toml_has(root, key) && (auth || !from_cli(key))) {
        field = int(root?[key] ?? 0l)
        g_cfg_sources[key] = "toml"
    }
}

def private cfg_from_toml(root : JsonValue?; key : string; var field : bool&; auth : bool) {
    if (toml_has(root, key) && (auth || !from_cli(key))) {
        field = root?[key] ?? false
        g_cfg_sources[key] = "toml"
    }
}

def private cfg_from_toml(root : JsonValue?; key : string; var field : float&; auth : bool) {
    if (toml_has(root, key) && (auth || !from_cli(key))) {
        field = float(root?[key] ?? 0.0lf)
        g_cfg_sources[key] = "toml"
    }
}

//! The keys of a family's knobs marked as the command line's where `args` name the flag of that name. Non-private: test_server_flags.das gates it
def mark_family_sources(args : array<string>) {
    for (key in FAMILY_KEYS) {
        if (flag_present(args, "--{replace(key, "_", "-")}")) {
            g_cfg_sources[key] = "cli"
        }
    }
}

// which keys the command line set explicitly — the fill-if-unset sentinels, plus flag-presence
// probes for the keys where 0 is a meaningful explicit value (--threads / --affinity / --prefix
// and the vulkan detail knobs)
//! Each knob `cfg` carries a value for marked as the command line's. Non-private: test_server_flags.das reads a flag's
//! source on the config surface.
def mark_cli_sources(cfg : ServerArgs) {   // nolint:STYLE037,STYLE038 — one flat presence test per CLI knob; a table would hide which knobs are checked how
    if (!empty(cfg.model)) {
        g_cfg_sources["model"] = "cli"
    }
    if (cfg.port > 0) {
        g_cfg_sources["port"] = "cli"
    }
    if (!empty(cfg.host)) {
        g_cfg_sources["host"] = "cli"
    }
    if (!empty(cfg.quant)) {
        g_cfg_sources["quant"] = "cli"
    }
    if (!empty(cfg.kv_dtype)) {
        g_cfg_sources["kv_dtype"] = "cli"
    }
    if (!empty(cfg.metal)) {
        g_cfg_sources["metal"] = "cli"
    }
    if (!empty(cfg.gpu)) {
        g_cfg_sources["gpu"] = "cli"
    }
    if (cfg.gpu_stream != 0 || cli_has_flag("--gpu-stream")) {
        g_cfg_sources["gpu_stream"] = "cli"
    }
    if (cfg.gpu_vram_mb > 0) {
        g_cfg_sources["gpu_vram_mb"] = "cli"
    }
    if (!empty(cfg.asr)) {
        g_cfg_sources["asr"] = "cli"
    }
    if (!empty(cfg.mmproj)) {
        g_cfg_sources["mmproj"] = "cli"
    }
    if (!empty(cfg.tts)) {
        g_cfg_sources["tts"] = "cli"
    }
    if (!empty(cfg.tts_lane)) {
        g_cfg_sources["tts_lane"] = "cli"
    }
    if (!empty(cfg.tts_voices_dir)) {
        g_cfg_sources["tts_voices_dir"] = "cli"
    }
    if (!empty(cfg.translate)) {
        g_cfg_sources["translate"] = "cli"
    }
    if (!empty(cfg.image_mmproj)) {
        g_cfg_sources["image_mmproj"] = "cli"
    }
    if (!empty(cfg.audio_mmproj)) {
        g_cfg_sources["audio_mmproj"] = "cli"
    }
    if (!empty(cfg.drafter)) {
        g_cfg_sources["drafter"] = "cli"
    }
    if (!empty(cfg.family)) {
        g_cfg_sources["family"] = "cli"
    }
    if (cfg.asr_workers > 0) {
        g_cfg_sources["asr_workers"] = "cli"
    }
    if (cfg.ctx > 0) {
        g_cfg_sources["ctx"] = "cli"
    }
    if (cfg.max_tokens > 0) {
        g_cfg_sources["max_tokens"] = "cli"
    }
    if (cfg.stream_interval != STREAM_INTERVAL_DEFAULT || cli_has_flag("--stream-interval")) {
        g_cfg_sources["stream_interval"] = "cli"
    }
    if (cfg.streams > 0) {
        g_cfg_sources["streams"] = "cli"
    }
    if (cfg.threads != 0 || cli_has_flag("--threads") || cli_has_flag("-t")) {
        g_cfg_sources["threads"] = "cli"
    }
    if (!empty(cfg.team_dispatch)) {
        g_cfg_sources["team_dispatch"] = "cli"
    }
    if (cfg.affinity != 0 || cli_has_flag("--affinity")) {
        g_cfg_sources["affinity"] = "cli"
    }
    if (cfg.chunk > 0) {
        g_cfg_sources["chunk"] = "cli"
    }
    if (cfg.chunk_idle > 0) {
        g_cfg_sources["chunk_idle"] = "cli"
    }
    if (cfg.prefill_decode_steps > 0 || cli_has_flag("--prefill-decode-steps")) {
        g_cfg_sources["prefill_decode_steps"] = "cli"
    }
    if (cfg.page_rows > 0) {
        g_cfg_sources["page_rows"] = "cli"
    }
    if (cfg.prefix != 0 || cli_has_flag("--prefix")) {
        g_cfg_sources["prefix"] = "cli"
    }
    if (cli_has_flag("--prefix-states")) {
        g_cfg_sources["prefix_states"] = "cli"
    }
    if (cfg.prefix_state_mb > 0) {
        g_cfg_sources["prefix_state_mb"] = "cli"
    }
    mark_family_sources(get_user_args())
    if (cli_has_flag("--flat")) {
        g_cfg_sources["flat"] = "cli"
    }
    if (cli_has_flag("--prewarm")) {
        g_cfg_sources["prewarm"] = "cli"
    }
    if (cli_has_flag("--turn-close")) {
        g_cfg_sources["turn_close"] = "cli"
    }
    if (cli_has_flag("--kv-fixed")) {
        g_cfg_sources["kv_fixed"] = "cli"
    }
    if (cli_has_flag("--mtp")) {
        g_cfg_sources["mtp"] = "cli"
    }
    if (cfg.mtp_calls_only || cli_has_flag("--mtp-calls-only")) {
        g_cfg_sources["mtp_calls_only"] = "cli"
    }
    if (!empty(cfg.mtp_accept) || cli_has_flag("--mtp-accept")) {
        g_cfg_sources["mtp_accept"] = "cli"
    }
    if (cfg.draft_confidence != 0.0 || cli_has_flag("--draft-confidence")) {
        g_cfg_sources["draft_confidence"] = "cli"
    }
    if (cfg.mtp_depth != 0 || cli_has_flag("--mtp-depth")) {
        g_cfg_sources["mtp_depth"] = "cli"
    }
    if (!empty(cfg.rope_scaling)) {
        g_cfg_sources["rope_scaling"] = "cli"
    }
    if (!empty(cfg.ngram_table)) {
        g_cfg_sources["ngram_table"] = "cli"
    }
    if (!empty(cfg.token_table)) {
        g_cfg_sources["token_table"] = "cli"
    }
    if (!empty(cfg.qsa_indexer)) {
        g_cfg_sources["qsa_indexer"] = "cli"
    }
    if (!empty(cfg.recurrent_state)) {
        g_cfg_sources["recurrent_state"] = "cli"
    }
    if (cfg.rope_scale > 0.0) {
        g_cfg_sources["rope_scale"] = "cli"
    }
    if (cfg.yarn_orig_ctx > 0) {
        g_cfg_sources["yarn_orig_ctx"] = "cli"
    }
    if (!empty(cfg.models_dir)) {
        g_cfg_sources["models_dir"] = "cli"
    }
}

//! The `translate` key: the comma-separated paths the flag takes, or an array of paths, read as that string.
def private translate_from_toml(root : JsonValue?; var cfg : ServerArgs; auth : bool) {
    let v = root?["translate"]
    if (v == null || !(v.value is _array)) {
        cfg_from_toml(root, "translate", cfg.translate, auth)
        return
    }
    if (auth || !from_cli("translate")) {
        cfg.translate = join([for (e in v.value as _array); e ?? ""], ",")
        g_cfg_sources["translate"] = "toml"
    }
}

//! The translation models a `--translate` / `translate` value names, in order. Non-private: the translate suite reads it.
def translate_paths(spec : string) : array<string> => <- split_trimmed(spec, ",")

//! the flat keys that size a model's sessions and scheduler
def private apply_session_keys(root : JsonValue?; var cfg : ServerArgs; auth : bool) {
    cfg_from_toml(root, "ctx", cfg.ctx, auth)
    cfg_from_toml(root, "max_tokens", cfg.max_tokens, auth)
    cfg_from_toml(root, "stream_interval", cfg.stream_interval, auth)
    cfg_from_toml(root, "streams", cfg.streams, auth)
    cfg_from_toml(root, "threads", cfg.threads, auth)
    cfg_from_toml(root, "team_dispatch", cfg.team_dispatch, auth)
    cfg_from_toml(root, "affinity", cfg.affinity, auth)
    cfg_from_toml(root, "chunk", cfg.chunk, auth)
    cfg_from_toml(root, "chunk_idle", cfg.chunk_idle, auth)
    cfg_from_toml(root, "prefill_decode_steps", cfg.prefill_decode_steps, auth)
    cfg_from_toml(root, "page_rows", cfg.page_rows, auth)
    cfg_from_toml(root, "prefix", cfg.prefix, auth)
    cfg_from_toml(root, "prefix_states", cfg.prefix_states, auth)
    cfg_from_toml(root, "prefix_state_mb", cfg.prefix_state_mb, auth)
    cfg_from_toml(root, "extra_cache", cfg.extra_cache, auth)
    cfg_from_toml(root, "extra_checkpoints", cfg.extra_checkpoints, auth)
    cfg_from_toml(root, "extra_host", cfg.extra_host, auth)
    cfg_from_toml(root, "checkpoints", cfg.checkpoints, auth)
    cfg_from_toml(root, "flat", cfg.flat, auth)
    cfg_from_toml(root, "prewarm", cfg.prewarm, auth)
    cfg_from_toml(root, "turn_close", cfg.turn_close, auth)
    cfg_from_toml(root, "kv_fixed", cfg.kv_fixed, auth)
    cfg_from_toml(root, "mtp", cfg.mtp, auth)
    cfg_from_toml(root, "mtp_calls_only", cfg.mtp_calls_only, auth)
    cfg_from_toml(root, "mtp_accept", cfg.mtp_accept, auth)
    cfg_from_toml(root, "draft_confidence", cfg.draft_confidence, auth)
    cfg_from_toml(root, "mtp_depth", cfg.mtp_depth, auth)
    cfg_from_toml(root, "rope_scaling", cfg.rope_scaling, auth)
    cfg_from_toml(root, "ngram_table", cfg.ngram_table, auth)
    cfg_from_toml(root, "token_table", cfg.token_table, auth)
    cfg_from_toml(root, "qsa_indexer", cfg.qsa_indexer, auth)
    cfg_from_toml(root, "recurrent_state", cfg.recurrent_state, auth)
    cfg_from_toml(root, "rope_scale", cfg.rope_scale, auth)
    cfg_from_toml(root, "yarn_orig_ctx", cfg.yarn_orig_ctx, auth)
}

// fill fields from the TOML config. Default precedence: defaults < config file < explicit CLI
// flags. A config carrying `authoritative = true` (what the control page writes) flips the top:
// its keys override CLI flags too (defaults < CLI < authoritative TOML).
def apply_config(var cfg : ServerArgs) : bool {
    let body = fread(cfg.config)
    if (empty(body)) {
        to_log(LOG_ERROR, "dasllama-server: cannot read config '{cfg.config}'\n")
        return false
    }
    var terr = ""
    var root = read_toml(body, terr)
    if (root == null) {
        to_log(LOG_ERROR, "dasllama-server: bad TOML in '{cfg.config}': {terr}\n")
        return false
    }
    let auth = root?["authoritative"] ?? false
    g_cfg_authoritative = auth
    cfg_from_toml(root, "model", cfg.model, auth)
    cfg_from_toml(root, "port", cfg.port, auth)
    cfg_from_toml(root, "host", cfg.host, auth)
    cfg_from_toml(root, "quant", cfg.quant, auth)
    cfg_from_toml(root, "kv_dtype", cfg.kv_dtype, auth)
    cfg_from_toml(root, "metal", cfg.metal, auth)
    cfg_from_toml(root, "gpu", cfg.gpu, auth)
    cfg_from_toml(root, "gpu_stream", cfg.gpu_stream, auth)
    cfg_from_toml(root, "gpu_vram_mb", cfg.gpu_vram_mb, auth)
    let asr_roster = toml_is_array(root, "asr")
    let tts_roster = toml_is_array(root, "tts")
    if (!asr_roster) {
        cfg_from_toml(root, "asr", cfg.asr, auth)
    }
    cfg_from_toml(root, "mmproj", cfg.mmproj, auth)
    if (!tts_roster) {
        cfg_from_toml(root, "tts", cfg.tts, auth)
    }
    cfg_from_toml(root, "tts_lane", cfg.tts_lane, auth)
    cfg_from_toml(root, "tts_voices_dir", cfg.tts_voices_dir, auth)
    translate_from_toml(root, cfg, auth)
    cfg_from_toml(root, "image_mmproj", cfg.image_mmproj, auth)
    cfg_from_toml(root, "image_tokens", cfg.image_tokens, auth)
    cfg_from_toml(root, "audio_mmproj", cfg.audio_mmproj, auth)
    cfg_from_toml(root, "drafter", cfg.drafter, auth)
    cfg_from_toml(root, "family", cfg.family, auth)
    cfg_from_toml(root, "asr_workers", cfg.asr_workers, auth)
    apply_session_keys(root, cfg, auth)
    cfg_from_toml(root, "models_dir", cfg.models_dir, auth)
    if (toml_has(root, "models")) {
        apply_models_roster(root)
    }
    if (asr_roster && (auth || !from_cli("asr"))) {
        apply_speech_roster(root, "asr", g_asr_models)
        if (!empty(g_asr_models)) {   // the flat keys read as the default entry
            cfg.asr = g_asr_models[0].path
            flat_or_first(auth, "mmproj", cfg.mmproj, g_asr_models[0].mmproj)
            flat_or_first(auth, "asr_workers", cfg.asr_workers, g_asr_models[0].workers)
        }
    }
    if (tts_roster && (auth || !from_cli("tts"))) {
        apply_speech_roster(root, "tts", g_tts_models)
        if (!empty(g_tts_models)) {
            cfg.tts = g_tts_models[0].path
            flat_or_first(auth, "tts_lane", cfg.tts_lane, g_tts_models[0].lane)
            flat_or_first(auth, "tts_voices_dir", cfg.tts_voices_dir, g_tts_models[0].voices_dir)
        }
    }
    unsafe {
        delete root
    }
    return true
}

// An EXPLICIT --model wins over the config's roster (the CLI-overrides-config contract): the
// matching roster entry becomes the default, an unlisted path joins the roster AS the default -
// unless it is an embedding GGUF, which its worker serves and which never becomes the default
// (``boot_default_index``).
// Warn-and-degrade: a bad path or a route-name collision leaves the roster UNTOUCHED — clearing
// the roster's default first would silently boot the wrong model on the very typo being made.
def apply_model_override(var models : array<ModelEntry>; cli_model : string) {
    if (!stat(cli_model).is_valid) {
        to_log(LOG_ERROR, "dasllama-server: ignoring --model - file not found: {cli_model} (the config roster boots unchanged)\n")
        return
    }
    var midx = -1
    for (i in range(length(models))) {
        if (same_model_path(models[i].path, cli_model)) {
            midx = i
            break
        }
    }
    let route = base_name(cli_model)
    if (midx < 0) {
        for (ent in models) {
            if ((empty(ent.name) ? base_name(ent.path) : ent.name) == route) {
                to_log(LOG_ERROR, "dasllama-server: ignoring --model - a different [[models]] entry already routes as '{route}' (rename that entry, or list this path in the roster)\n")
                return
            }
        }
    }
    for (i in range(length(models))) {
        models[i].is_default = i == midx
    }
    if (midx < 0) {
        models |> push(ModelEntry(path = cli_model, is_default = true))
    }
    to_log(LOG_INFO, "dasllama-server: --model {route} overrides the config roster's default\n")
}

//! The roster entry the boot makes the default slot: the entry marked default when it is a chat model, else the first
//! chat entry; -1 when every entry is an embedding model (`embedder[i]`), which its worker serves and which is never the
//! default - the server then serves embeddings alone, and a request naming no `model` goes to the first embedding model.
//! A default mark on an embedding model is logged, never dropped silently.
def boot_default_index(models : array<ModelEntry>; embedder : array<bool>) : int {
    var marked = -1
    for (i in range(length(models))) {
        if (models[i].is_default) {
            marked = i
            break
        }
    }
    return marked if (marked >= 0 && !embedder[marked])
    var first_chat = -1
    for (i in range(length(models))) {
        if (!embedder[i]) {
            first_chat = i
            break
        }
    }
    if (marked >= 0) {
        let route = empty(models[marked].name) ? base_name(models[marked].path) : models[marked].name
        if (first_chat >= 0) {
            let chat = empty(models[first_chat].name) ? base_name(models[first_chat].path) : models[first_chat].name
            to_log(LOG_WARNING, "dasllama-server: the default '{route}' is an embedding model - its worker serves /v1/embeddings and it is never the default; '{chat}' is the default chat model\n")
        } else {
            to_log(LOG_WARNING, "dasllama-server: the default '{route}' is an embedding model - no chat model loads, so the server serves /v1/embeddings alone and a request naming no model goes to the first embedding model\n")
        }
    }
    return first_chat
}

//! an entry's own on or off: 1, 0, or -1 where it does not name `key`
def private roster_switch(e : JsonValue?; key : string) : int {
    return -1 if (e == null || !(e.value is _object) || !key_exists(e.value as _object, key))
    return (e?[key] ?? false) ? 1 : 0
}

// [[models]] roster — per-model path + overrides; absent keys keep the ModelEntry sentinels
// (inherit the flat keys). Hand-written TOML gets the same backend/default checks POST
// /config enforces, in the warn-and-degrade shape config mistakes take everywhere else here.
def private apply_models_roster(root : JsonValue?) {
    delete g_models
    let mv = root?["models"]
    if (mv == null || !(mv.value is _array)) {
        to_log(LOG_WARNING, "dasllama-server: 'models' in the config is not a [[models]] array-of-tables — roster ignored\n")
        return
    }
    var have_default = false
    var seen_routes : table<string>
    for (e in mv.value as _array) {
        var ent = ModelEntry(
            name = e?["name"] ?? "", path = e?["path"] ?? "",
            backend = to_lower(e?["backend"] ?? "auto"),
            ctx = int(e?["ctx"] ?? 0l), quant = e?["quant"] ?? "",
            kv_dtype = e?["kv_dtype"] ?? "",
            streams = int(e?["streams"] ?? -1l), chunk = int(e?["chunk"] ?? -1l),
            chunk_idle = int(e?["chunk_idle"] ?? -1l),
            page_rows = int(e?["page_rows"] ?? -1l), prefix = int(e?["prefix"] ?? -2l),
            extra_cache = int(e?["extra_cache"] ?? -1l), extra_checkpoints = int(e?["extra_checkpoints"] ?? -1l), checkpoints = int(e?["checkpoints"] ?? -1l),
            extra_host = roster_switch(e, "extra_host"), mtp = roster_switch(e, "mtp"),
            rope_scaling = e?["rope_scaling"] ?? "", rope_scale = float(e?["rope_scale"] ?? 0.0lf),
            yarn_orig_ctx = int(e?["yarn_orig_ctx"] ?? 0l),
            image_mmproj = e?["image_mmproj"] ?? "",
            image_tokens = int(e?["image_tokens"] ?? -1l),
            audio_mmproj = e?["audio_mmproj"] ?? "",
            drafter = e?["drafter"] ?? "",
            family = e?["family"] ?? "",
            is_default = e?["default"] ?? false)
        if (ent.is_default && have_default) {
            to_log(LOG_WARNING, "dasllama-server: more than one [[models]] entry marked default = true — keeping the first\n")
            ent.is_default = false
        }
        have_default ||= ent.is_default
        if (empty(ent.path)) {
            to_log(LOG_WARNING, "dasllama-server: [[models]] entry with no path — skipped\n")
            continue
        }
        let route = empty(ent.name) ? base_name(ent.path) : ent.name
        if (key_exists(seen_routes, route)) {
            to_log(LOG_WARNING, "dasllama-server: duplicate [[models]] name '{route}' — entry skipped (requests route on the first)\n")
            continue
        }
        seen_routes |> insert(route)
        g_models |> push(ent)
    }
    g_cfg_sources["models"] = "toml"
}

let private NO_FAMILY = "none"      //! the name that keeps a model on the engine of dasLLAMA

//! "" for no family or one this build has. Non-private: test_server_flags.das gates it.
def family_refusal(name : string) : string =>
    empty(name) || name == NO_FAMILY || find_llm_family(name) != null ? "" : "unknown family '{name}' (this build has: {join(llm_family_names(), " | ")} | {NO_FAMILY})"

def family_home(gpu : string; mode : MetalMode) : string {
    return "cpu" if (!gpu_home_picked(gpu, mode))
    return gpu_is_discrete(gpu) ? gpu : "metal"
}

//! The setting `ent` is served under that no family takes, "" with none: the entry's own over the flat key, as the engine of
//! dasLLAMA reads them; `env_rope` is what the environment sets. Non-private: test_server_flags.das gates it.
def family_setting_refusal(ent : ModelEntry; cfg : ServerArgs; env_rope : RopeScalingOverride) : string {
    let quant = !empty(ent.quant) ? ent.quant : cfg.quant
    let own = "a family picks its own; leave it out, or name it on the [[models]] entries it is for"
    return "quant = {quant}: {own}" if (pick_quant(quant) == QuantMode.fp32)
    return "mtp_accept = {cfg.mtp_accept}: a family's draws are the ones it makes with no drafts" if (entry_mtp(ent, cfg) == 1 && !empty(cfg.mtp_accept) && cfg.mtp_accept != "exact")
    let cached = "a family's prompt cache is extra_cache, extra_checkpoints, extra_host and checkpoints"
    return "page_rows is set: {cached}" if (ent.page_rows >= 0 || cfg_sourced("page_rows"))
    return "prefix is set: {cached}" if (ent.prefix != -2 || cfg_sourced("prefix"))
    return "prefix_states is set: {cached}" if (cfg_sourced("prefix_states"))
    return "prefix_state_mb is set: {cached}" if (cfg_sourced("prefix_state_mb"))
    return "flat is on: {cached}" if (cfg.flat)
    let roped = (!empty(ent.rope_scaling) || !empty(cfg.rope_scaling) || !empty(env_rope.kind) || ent.rope_scale > 0.0 || cfg.rope_scale > 0.0
        || env_rope.scale > 0.0 || ent.yarn_orig_ctx > 0 || cfg.yarn_orig_ctx > 0 || env_rope.orig_ctx > 0l)
    return roped ? "rope_scaling, rope_scale or yarn_orig_ctx is set: a family runs the rope its file names" : ""
}

//! What was asked of a model that names no family and the engine of dasLLAMA alone goes by on `home`, "" with nothing: the model is that
//! engine's. Non-private: test_server_flags.das gates it.
def engine_setting(ent : ModelEntry; is_default : bool; home : string; cfg : ServerArgs) : string {
    let its_own = "the engine of dasLLAMA alone goes by it"
    return "" if (names_family(ent, is_default, cfg))
    return "its folder ships a block drafter: {its_own}" if (empty(named_drafter(ent, is_default, cfg.drafter)) && !empty(pack_block_drafter(ent.path)))
    return "drafter is set with mtp off: {its_own}" if (entry_mtp(ent, cfg) == 0 && !empty(family_drafter(ent, is_default, cfg.drafter)))
    return "draft_confidence = {cfg.draft_confidence}: {its_own}" if (cfg.draft_confidence != 0.0)
    return "slot_save_path is set: on the CPU {its_own}" if (home == "cpu" && !empty(cfg.slot_save_path))
    return "gpu_vram_mb = {cfg.gpu_vram_mb}: {its_own}" if (cfg.gpu_vram_mb > 0)
    return "kv_fixed is off: {its_own}" if (cfg_sourced("kv_fixed") && !cfg.kv_fixed)
    for (key, said, same in ["mtp_accept", "recurrent_state", "token_table"], [cfg.mtp_accept, cfg.recurrent_state, cfg.token_table], ["exact", "auto", "card"]) {
        let word = to_lower(said)
        return "{key} = {said}: {its_own}" if (!empty(word) && word != "auto" && word != same)
    }
    return ""
}

//! an entry's `mtp` over the flat one: 0 off, 1 on, -1 = nobody said
def private entry_mtp(ent : ModelEntry; cfg : ServerArgs) : int => ent.mtp >= 0 ? ent.mtp : mtp_setting(cfg_sourced("mtp"), cfg.mtp)

//! the most tokens a family drafts a step: none with mtp off, `mtp_depth` where that is set, else its own pick
def private family_drafts(ent : ModelEntry; cfg : ServerArgs) : int64 {
    return 0l if (entry_mtp(ent, cfg) == 0)
    return cfg.mtp_depth > 0 ? int64(cfg.mtp_depth) : -1l
}

//! What `ent` asks of its family: its own keys over the flat ones, `ctx` 0 = the family's choice. Non-private: test_server_flags.das gates it.
def family_settings(ent : ModelEntry; cfg : ServerArgs; home : string; ctx, streams : int64; drafter : string; tower : string = "") : LlmSettings =>
    LlmSettings(home = home, ctx = ctx > 0l ? ctx : AUTO, streams = ent.streams > 0 ? int64(ent.streams) : streams, drafter = drafter,
        kv = pick_kv_dtype(!empty(ent.kv_dtype) ? ent.kv_dtype : cfg.kv_dtype),
        drafts = family_drafts(ent, cfg), must_draft = entry_mtp(ent, cfg) == 1,
        extra_tokens = int64(ent.extra_cache >= 0 ? ent.extra_cache : max(cfg.extra_cache, 0)),
        extra_checkpoints = int64(ent.extra_checkpoints >= 0 ? ent.extra_checkpoints : cfg.extra_checkpoints),
        extra_host = ent.extra_host >= 0 ? ent.extra_host != 0 : cfg.extra_host,
        checkpoints = int64(ent.checkpoints >= 0 ? ent.checkpoints : cfg.checkpoints),
        tower = tower, picture_cap = int64(ent.image_tokens >= 0 ? ent.image_tokens : max(cfg.image_tokens, 0)))

//! Loads `ent` through its family and adds the slot it serves on; "" = it is served, else why not
def private add_family_model(var family : LlmFamily?; ent : ModelEntry; how : LlmSettings; unserved : string) : string {
    print("loading {ent.path} on the {family->name()} family ...\n")
    var why = !empty(unserved) ? unserved : family->refuses(ent.path, how)
    var served : LlmModel?
    apply_box_profile_runtime()     // it sizes the job threads
    with_dasllama_jobque() {        // the server's own come up after its models
        if (empty(why) && !family->image_ready(ent.path, how)) {
            print("baking {family->image_name(ent.path, how)} ...\n")
            why = family->bake(ent.path, how)
        }
        if (empty(why)) {
            served = family->load(ent.path, how, why)
        }
    }
    return why if (served == null)
    let info = served->info()
    if (info.speculates && !empty(g_cfg.mtp_accept) && g_cfg.mtp_accept != "exact") {
        to_log(LOG_WARNING, "dasllama-server: {ent.name}: mtp_accept = {g_cfg.mtp_accept} is not for the {info.family} family, whose drafts stand where they are its own draws\n")
    }
    if (info.speculates && g_cfg.draft_confidence != 0.0) {
        to_log(LOG_WARNING, "dasllama-server: {ent.name}: draft_confidence = {g_cfg.draft_confidence} is not for the {info.family} family, which settles for itself how many drafts a round scores\n")
    }
    var shell = Model()   // no words in it: the server renders with the served model's own
    shell.config.seq_len = info.ctx
    to_log(LOG_INFO, "dasllama-server: {ent.name} on the {info.family} family, {info.home}: {info.max_streams} streams of {info.ctx} tokens\n")
    var opts = boot_slot_opts(ent)
    opts.drafter = how.drafter
    add_model(shell, ent.name, opts, ent.path, served)
    return ""
}

//! The boot's refusal of a spelling it does not know, before any model opens: the five serving flags (or their config
//! keys), the recurrent state's precision and the QSA indexer's seat, then each [[models]] entry's quant, kv_dtype and backend, then each TTS entry's lane; "" when all are known.
def boot_spellings_refusal(cfg : ServerArgs) : string {
    let flat = serving_spellings_refusal(cfg.quant, cfg.kv_dtype, cfg.metal, cfg.gpu, cfg.tts_lane)
    return flat if (!empty(flat))
    let state = recurrent_state_refusal(cfg.recurrent_state)
    return state if (!empty(state))
    let seat = qsa_indexer_refusal(cfg.qsa_indexer)
    return seat if (!empty(seat))
    let family = family_refusal(cfg.family)
    return family if (!empty(family))
    for (ent in g_models) {
        let entry = serving_spellings_refusal(ent.quant, ent.kv_dtype, "", "", "")
        return "[[models]] '{base_name(ent.path)}': {entry}" if (!empty(entry))
        if (ent.backend != "auto" && ent.backend != "cpu" && ent.backend != "gpu") {
            return "[[models]] '{base_name(ent.path)}': unknown backend '{ent.backend}' (valid: auto | cpu | gpu)"
        }
        let named = family_refusal(ent.family)
        return "[[models]] '{base_name(ent.path)}': {named}" if (!empty(named))
    }
    for (m in g_tts_models) {
        let lane = tts_lane_refusal(m.lane)
        return "[[tts]] '{base_name(m.path)}': {lane}" if (!empty(lane))
    }
    return ""
}

//! The backend knobs as this boot read them: the flag spellings plus, per Vulkan detail knob,
//! whether the CLI or the config set it (the shared pick treats an unset one as the blessed shape)
def private gpu_knobs(cfg : ServerArgs) : GpuKnobs
    => GpuKnobs(gpu = cfg.gpu, metal = cfg.metal,
                stream = cfg.gpu_stream, stream_set = cfg_sourced("gpu_stream"),
                vram_mb = cfg.gpu_vram_mb)

def private gpu_pick_is_auto(cfg : ServerArgs) : bool
    => gpu_pick_is_auto(gpu_knobs(cfg))

def private effective_gpu(cfg : ServerArgs) : string
    => effective_gpu(gpu_knobs(cfg))

def private cfg_sourced(key : string) : bool
    => key_exists(g_cfg_sources, key)

//! The scheduler's tri-state `mtp` off the config surface: a key the TOML or `--mtp` set pins
//! 0 / 1; unset is -1 and each slot decides (self-speculation on when it runs one stream
//! on a GPU). Non-private: test_openai_server_mtp.das gates it.
def mtp_setting(sourced : bool; on : bool) : int
    => sourced ? (on ? 1 : 0) : -1

//! What the unset default resolves to on the GET /config surface, before any model loads: the slot's own rule
//! (`mtp_auto_arms`) over the configured backend, a Vulkan pick read as the whole-model driver serving - whether
//! it serves the model whole or sums a MoE's routed experts on the host is known only at the load, and the round arms either way.
//! Non-private: test_openai_server_mtp.das gates it.
def mtp_default_resolved(streams : int; gpu, metal : string; platforms : string = "") : bool
    => mtp_auto_arms(int64(streams), resolved_metal_mode(metal_mode_of(metal).mode, gpu) != MetalMode.off,
                     gpu_is_discrete(gpu) ? "gpu:resident" : "cpu", platforms)

//! The GET /config surface's `mtp`: the key where the TOML or `--mtp`
//! set it, else the unset default on `gpu` for the configured model's
//! catalog row. Non-private: test_server_flags.das gates it.
def config_mtp_resolved(cfg : ServerArgs; gpu : string) : bool {
    return cfg.mtp if (cfg_sourced("mtp"))
    let streams = cfg.streams > 0 ? cfg.streams : 4
    return mtp_default_resolved(streams, gpu, cfg.metal, catalog_mtp_platforms(cfg.model))
}

//! what a roster entry names itself, else the command line's, which is the default model's alone
def private own_or_flag(own, flag : string; is_default : bool) : string => !empty(own) || !is_default ? own : flag

//! The family a roster entry's slot is served by at boot, "" for the engine of dasLLAMA: the one named for it, else, where the start serves
//! the model `alone`, the one its file picks. Beside other models no file picks one: a family's plan leaves them no memory.
//! Non-private: test_server_flags.das gates it.
def boot_slot_family(ent : ModelEntry; is_default, alone : bool; flag_family : string) : string {
    let named = own_or_flag(ent.family, flag_family, is_default)
    return named == NO_FAMILY ? "" : named if (!empty(named))
    return alone ? default_llm_family(ent.path) : ""
}

//! one model, and no speech or translation beside it
def private serves_alone(models : array<ModelEntry>; cfg : ServerArgs) : bool => length(models) == 1 && !any_speech_present(cfg)

def private names_family(ent : ModelEntry; is_default : bool; cfg : ServerArgs) : bool => !empty(own_or_flag(ent.family, cfg.family, is_default))

def private sets_family_key(ent : ModelEntry) : bool => max(max(ent.extra_cache, ent.extra_checkpoints), max(ent.extra_host, max(ent.checkpoints, ent.image_tokens))) >= 0

//! Somebody named the family, or set a key only a family reads: its refusal fails the start, and the engine of dasLLAMA does not step in.
//! Non-private: test_server_flags.das gates it.
def family_must_serve(ent : ModelEntry; is_default : bool; cfg : ServerArgs) : bool =>
    names_family(ent, is_default, cfg) || sets_family_key(ent) || !empty([for (key in FAMILY_KEYS); key; where cfg_sourced(key)])

//! A family's setting nothing would read, "" with none: an entry's own where no family serves that entry or, of a picture's, where no
//! tower comes with it; a flat key's where none does for any. Non-private: test_server_flags.das gates it.
def family_key_refusal(models : array<ModelEntry>; embedder : array<bool>; def_idx : int; cfg : ServerArgs) : string {
    let own = "extra_cache, extra_checkpoints, extra_host, checkpoints and image_tokens are a --family model's; the engine's cache is set by prefix and prefix_states"
    let blind = "image_tokens is of the pictures a model sees through its image_mmproj, and there is none"
    let alone = serves_alone(models, cfg)
    var families = 0
    var towers = 0
    for (ent, embeds, i in models, embedder, count()) {
        if (!embeds && !empty(boot_slot_family(ent, i == def_idx, alone, cfg.family))) {
            families++
            if (!empty(own_or_flag(ent.image_mmproj, cfg.image_mmproj, i == def_idx))) {
                towers++
            } elif (ent.image_tokens >= 0) {
                return "[[models]] '{base_name(ent.path)}': {blind}"
            }
        } elif (sets_family_key(ent)) {
            return "[[models]] '{base_name(ent.path)}': {own}"
        }
    }
    return "" if (empty(models))
    for (key in FAMILY_KEYS) {
        return "{key} is set: {own}" if (families == 0 && cfg_sourced(key))
    }
    return towers == 0 && cfg_sourced("image_tokens") ? blind : ""
}

//! The block drafter a roster entry's slot speculates through at boot: its own, else `flag_drafter` (`--drafter`) where the
//! entry is the default model; with none named, the one its model's folder ships (`pack_block_drafter`); `none` names no
//! drafter. Non-private: test_server_flags.das gates it.
def boot_slot_drafter(ent : ModelEntry; is_default : bool; flag_drafter : string) : string {
    let named = named_drafter(ent, is_default, flag_drafter)
    return "" if (named == BLOCK_DRAFTER_NONE)
    return !empty(named) ? named : pack_block_drafter(ent.path)
}

def private named_drafter(ent : ModelEntry; is_default : bool; flag_drafter : string) : string => own_or_flag(ent.drafter, flag_drafter, is_default)

//! The drafter file a family is asked to take: a named one alone, since a folder's own block drafter is the engine's.
//! Non-private: test_server_flags.das gates it.
def family_drafter(ent : ModelEntry; is_default : bool; flag_drafter : string) : string {
    let named = named_drafter(ent, is_default, flag_drafter)
    return named == BLOCK_DRAFTER_NONE ? "" : named
}

//! A [[models]] entry's slot options at boot: its overrides over the
//! sentinels, and its catalog row's MTP platforms. Non-private:
//! test_server_flags.das gates it.
def boot_slot_opts(ent : ModelEntry) : SlotOpts {
    var opts = SlotOpts(backend = empty(ent.backend) ? "auto" : ent.backend)
    if (ent.streams > 0) {
        opts.streams = int64(ent.streams)
    }
    if (ent.chunk > 0) {
        opts.chunk = int64(ent.chunk)
    }
    if (ent.chunk_idle > 0) {
        opts.chunk_idle = int64(ent.chunk_idle)
    }
    if (ent.page_rows >= 0) {
        opts.page_rows = int64(ent.page_rows)
    }
    if (ent.prefix != -2) {
        opts.prefix = int64(ent.prefix)
    }
    if (!empty(ent.kv_dtype)) {
        opts.kv_dtype = pick_kv_dtype(ent.kv_dtype)
        opts.kv_dtype_set = true
    }
    opts.mtp = ent.mtp
    opts.drafter = ent.drafter
    opts.mtp_platforms = catalog_mtp_platforms(ent.path)
    return opts
}

//! What an unset `chunk` resolves to on the GET /config surface, before any model loads: the scheduler's own
//! default (`chunk_default`) over the configured backend. Non-private: test_server_flags.das gates it.
def chunk_default_resolved(gpu, metal : string) : int {
    let mode = resolved_metal_mode(metal_mode_of(metal).mode, gpu)
    return int(chunk_default(gpu_home_picked(gpu, mode), mode != MetalMode.off))
}

//! One roster entry as the control page's editor reads and writes it; `mtp` rides as the bool the
//! editor validates, an inherited (-1) knob as absence.
def private roster_entry_json(ent : ModelEntry) : JsonValue? {
    var etab <- {
        "name" => JV(ent.name), "path" => JV(ent.path), "backend" => JV(ent.backend),
        "ctx" => JV(int64(ent.ctx)), "quant" => JV(ent.quant), "kv_dtype" => JV(ent.kv_dtype),
        "streams" => JV(int64(ent.streams)), "chunk" => JV(int64(ent.chunk)),
        "chunk_idle" => JV(int64(ent.chunk_idle)),
        "page_rows" => JV(int64(ent.page_rows)), "prefix" => JV(int64(ent.prefix)),
        "extra_cache" => JV(int64(ent.extra_cache)), "extra_checkpoints" => JV(int64(ent.extra_checkpoints)), "checkpoints" => JV(int64(ent.checkpoints)),
        "image_mmproj" => JV(ent.image_mmproj), "image_tokens" => JV(int64(ent.image_tokens)),
        "audio_mmproj" => JV(ent.audio_mmproj),
        "drafter" => JV(ent.drafter), "family" => JV(ent.family),
        "default" => JV(ent.is_default)
    }
    if (ent.mtp >= 0) {
        etab["mtp"] = JV(ent.mtp != 0)
    }
    if (ent.extra_host >= 0) {
        etab["extra_host"] = JV(ent.extra_host != 0)
    }
    if (!empty(ent.rope_scaling)) {
        etab["rope_scaling"] = JV(ent.rope_scaling)
    }
    if (ent.rope_scale > 0.0) {
        etab["rope_scale"] = JV(double(ent.rope_scale))
    }
    if (ent.yarn_orig_ctx > 0) {
        etab["yarn_orig_ctx"] = JV(int64(ent.yarn_orig_ctx))
    }
    return JV(etab)
}

def private gpu_detail_stream(cfg : ServerArgs) : int64
    => gpu_detail_stream(gpu_knobs(cfg))

def vulkan_serving_want(cfg : ServerArgs) : GpuTierWant
    => vulkan_serving_want(gpu_knobs(cfg))

// The GET /config surface: RESOLVED effective values (what init actually uses) + per-key
// provenance. Sentinel-is-meaning keys stay raw: ctx 0 = model default, prefix 0 = auto /
// -1 = unbounded, threads -1 = all cores, gpu "" = legacy metal/env path. Non-private: test_server_flags.das reads
// the translate row.
[arch(at = "README.md#endpoints")]
def build_config_surface(cfg : ServerArgs; save_path : string) : string {   // nolint:STYLE037,STYLE038 - one flat default resolution per config key
    let gpu = effective_gpu(cfg)
    var config = JV((
        model = cfg.model,
        port = cfg.port > 0 ? cfg.port : 8080,
        host = bind_host(cfg.host),
        quant = empty(cfg.quant) ? "q8" : cfg.quant,
        kv_dtype = empty(cfg.kv_dtype) ? "auto" : cfg.kv_dtype,
        metal = empty(cfg.metal) ? "off" : cfg.metal,
        gpu = cfg.gpu,
        gpu_stream = gpu_is_discrete(gpu) ? int(gpu_detail_stream(cfg)) : cfg.gpu_stream,
        gpu_vram_mb = cfg.gpu_vram_mb,
        asr = cfg.asr,
        mmproj = cfg.mmproj,
        tts = cfg.tts,
        tts_lane = pick_tts_lane(cfg.tts_lane),   // the lane configure_tts kept, not the spelling asked for
        tts_voices_dir = cfg.tts_voices_dir,
        translate = cfg.translate,
        image_mmproj = cfg.image_mmproj,
        image_tokens = max(cfg.image_tokens, 0),
        audio_mmproj = cfg.audio_mmproj,
        drafter = cfg.drafter,
        family = cfg.family,
        asr_workers = cfg.asr_workers > 0 ? cfg.asr_workers : 1,
        ctx = cfg.ctx,
        max_tokens = cfg.max_tokens > 0 ? cfg.max_tokens : 16384,
        stream_interval = max(cfg.stream_interval, 1),
        streams = cfg.streams > 0 ? cfg.streams : 4,
        threads = cfg.threads == 0 ? 16 : cfg.threads,
        team_dispatch = empty(cfg.team_dispatch) ? "hybrid" : cfg.team_dispatch,
        affinity = cfg.affinity,
        chunk = cfg.chunk > 0 ? cfg.chunk : chunk_default_resolved(gpu, cfg.metal),
        chunk_idle = max(cfg.chunk_idle, 0),
        prefill_decode_steps = max(cfg.prefill_decode_steps, 0),
        page_rows = cfg.page_rows > 0 ? cfg.page_rows : 64,
        prefix = cfg.prefix,
        prefix_states = cfg_sourced("prefix_states") && cfg.prefix_states >= 0 ? cfg.prefix_states : int(PREFIX_STATES_AUTO),
        prefix_state_mb = cfg.prefix_state_mb,   // 0 = a quarter of the box's RAM, resolved at init
        extra_cache = max(cfg.extra_cache, 0),
        extra_checkpoints = max(cfg.extra_checkpoints, -1),
        extra_host = cfg.extra_host,
        checkpoints = max(cfg.checkpoints, -1),
        flat = cfg.flat,
        prewarm = default_on("prewarm", cfg.prewarm),
        turn_close = cfg_sourced("turn_close") ? cfg.turn_close : !gpu_is_discrete(gpu),   // unnamed: the slot kind's own, on for a paged slot
        kv_fixed = default_on("kv_fixed", cfg.kv_fixed),
        mtp = default_family_drafts(config_mtp_resolved(cfg, gpu)),
        mtp_calls_only = cfg.mtp_calls_only,
        mtp_accept = cfg.mtp_accept,
        draft_confidence = double(cfg.draft_confidence),
        mtp_depth = cfg.mtp_depth,
        rope_scaling = cfg.rope_scaling,
        ngram_table = empty(cfg.ngram_table) ? "auto" : cfg.ngram_table,
        token_table = empty(cfg.token_table) ? "auto" : cfg.token_table,
        qsa_indexer = empty(cfg.qsa_indexer) ? "off" : cfg.qsa_indexer,
        recurrent_state = empty(cfg.recurrent_state) ? "auto" : cfg.recurrent_state,
        rope_scale = double(cfg.rope_scale),
        yarn_orig_ctx = cfg.yarn_orig_ctx,
        models_dir = cfg.models_dir))
    var sources <- { for (k in CONFIG_KEYS); k => JV(g_cfg_sources?[k] ?? "default") }
    // the [[models]] roster — the page's roster editor reads/writes this shape (a config-less
    // single-model start serializes as a synthesized one-entry roster)
    var mentries <- [for (ent in g_models); roster_entry_json(ent)]
    var top <- {
        "config" => config,
        "models" => JV(mentries),
        "asr_models" => speech_roster_json(g_asr_models, false),
        "tts_models" => speech_roster_json(g_tts_models, true),
        "sources" => JV(sources),
        "authoritative" => JV(g_cfg_authoritative),
        "config_path" => JV(cfg.config),
        "save_path" => JV(save_path),
        "gpu_effective" => JV(gpu),
        "gpu_detected" => JV(detected_gpu())
    }
    var doc = JV(top)
    let text = write_json_compact(doc)
    unsafe {
        delete doc
    }
    return text
}

// Parse into global lifecycle state. The no-argument overload intentionally wraps clargs'
// parse_args(type<T>) so standalone main has no collectable config local across the GC point.
def parse_args() {
    g_args_parsed = true
    g_args_ready = false
    g_exit_code = 0
    // compiled code only: the kernels are [llvm_code] - JIT-tuned on this box under -jit, or the
    // baked per-class clones of a daspkg release exe. The interpreter would run them far too
    // slowly to serve, so it is refused rather than run.
    if (!jit_enabled() && !is_standalone_exe()) {
        to_log(LOG_ERROR, "dasllama-server needs compiled kernels — run: daslang -jit main.das -- ... or the released dasllama-server executable\n")
        g_exit_code = 1
        request_exit()
        return
    }
    var r <- parse_args(type<ServerArgs>)
    if (r |> is_err) {
        print("error: {r |> unwrap_err}\n\n")
        print_help(get_command_info(type<ServerArgs>), "dasllama-server")
        g_exit_code = 1
        request_exit()
        return
    }
    g_cfg <- r |> move_unwrap
    if (g_cfg.help) {
        print_help(get_command_info(type<ServerArgs>), "dasllama-server")
        request_exit()
        return
    }
    var inscope given <- get_user_args()
    let stray = server_unknown_argument(given)
    if (!empty(stray)) {
        print("error: {stray}\n\n")
        print_help(get_command_info(type<ServerArgs>), "dasllama-server")
        g_exit_code = 1
        request_exit()
        return
    }
    mark_cli_sources(g_cfg)
    if (empty(g_cfg.config)) {
        // dictation-bot convention: a same-name config next to the program (or in cwd) loads
        // automatically, so a release bundle configures itself with no flags at all
        g_cfg.config = discover_config(get_this_module_dir())
        if (!empty(g_cfg.config)) {
            print("using config {g_cfg.config}\n")
        }
    }
    if (!empty(g_cfg.config) && !apply_config(g_cfg)) {
        g_exit_code = 1
        request_exit()
        return
    }
    // a [[models]] roster needs no flat model key; a --tts, --asr or --translate start with its file set complete
    // is a SERVING server (the speech and translation routes), so it never enters setup mode
    speech_roster_from_flags(g_cfg)
    let refusal = boot_spellings_refusal(g_cfg)
    if (!empty(refusal)) {
        print("error: dasllama-server: {refusal}\n")
        g_exit_code = 2
        request_exit()
        return
    }
    if (empty(g_cfg.model) && empty(g_models) && !any_speech_present(g_cfg)) {
        g_setup_mode = true
        print("no model configured - starting in setup mode (open the control page to download one from the catalog)\n")
    }
    g_args_ready = true
}

// Log das-managed memory separately from the watchdog's process RSS/private-byte report. This
// function never collects; its formatted-string temporary is dead before maybe_collect_gc runs.
def private log_memory_if_due() {
    let now = int64(get_clock())
    if (g_last_memory_log_at != 0l && now - g_last_memory_log_at < 60l) {
        return
    }
    g_last_memory_log_at = now
    let heap_used = heap_bytes_allocated()
    let heap_total = heap_total_allocated()
    let string_used = string_heap_bytes_allocated()
    let string_total = string_heap_total_allocated()
    to_log(
        LOG_INFO,
        "dasllama-server: memory das_heap={heap_used}/{heap_total} string_heap={string_used}/{string_total} allocations={heap_allocation_count()} string_allocations={string_heap_allocation_count()}\n")
}

// Standalone-loop GC. Every collectable request-local value lived inside update() and is dead by
// the time main calls this function. daslang-live already collects between update calls.
def maybe_collect_gc() {
    let requested = take_gc_request()
    let forced = requested || env_gc_stress()
    return if (is_live_mode() && !forced)
    let now = int64(get_clock())
    let rested = g_last_gc_at == 0l || now - g_last_gc_at >= GC_MIN_INTERVAL_SECONDS
    // past the interval, one heap check a second is enough
    return if (!forced && (!rested || now == g_last_heap_stats_read_at))
    g_last_heap_stats_read_at = now
    if (forced) {
        g_last_gc_at = now
        let gc_started = ref_time_ticks()
        to_log(
            LOG_INFO,
            "dasllama-server: GC begin reason={requested ? "forced_endpoint" : "DASLLAMA_GC_STRESS"} validate=true das_heap={heap_bytes_allocated()}/{heap_total_allocated()} string_heap={string_heap_bytes_allocated()}/{string_heap_total_allocated()}\n")
        unsafe(heap_collect(true, true))
        to_log(
            LOG_INFO,
            "dasllama-server: GC end reason={requested ? "forced_endpoint" : "DASLLAMA_GC_STRESS"} elapsed_ms={get_time_nsec(gc_started) / 1000000l} das_heap={heap_bytes_allocated()}/{heap_total_allocated()} string_heap={string_heap_bytes_allocated()}/{string_heap_total_allocated()}\n")
        return
    }
    let string_used = string_heap_bytes_allocated()
    let string_total = string_heap_total_allocated()
    if (string_total > 0ul && string_used * 3ul < string_total * 2ul) {
        g_last_gc_at = now
        let gc_started = ref_time_ticks()
        to_log(
            LOG_INFO,
            "dasllama-server: GC begin reason=string_fragmentation validate=true das_heap={heap_bytes_allocated()}/{heap_total_allocated()} string_heap={string_used}/{string_total}\n")
        unsafe(heap_collect(true, true))
        to_log(
            LOG_INFO,
            "dasllama-server: GC end reason=string_fragmentation elapsed_ms={get_time_nsec(gc_started) / 1000000l} das_heap={heap_bytes_allocated()}/{heap_total_allocated()} string_heap={string_heap_bytes_allocated()}/{string_heap_total_allocated()}\n")
        return
    }
    let heap_used = heap_bytes_allocated()
    let heap_total = heap_total_allocated()
    if (heap_total > 0ul && heap_used * 3ul < heap_total) {
        g_last_gc_at = now
        let gc_started = ref_time_ticks()
        to_log(
            LOG_INFO,
            "dasllama-server: GC begin reason=heap_fragmentation validate=true das_heap={heap_used}/{heap_total} string_heap={string_heap_bytes_allocated()}/{string_heap_total_allocated()}\n")
        unsafe(heap_collect(true, true))
        to_log(
            LOG_INFO,
            "dasllama-server: GC end reason=heap_fragmentation elapsed_ms={get_time_nsec(gc_started) / 1000000l} das_heap={heap_bytes_allocated()}/{heap_total_allocated()} string_heap={string_heap_bytes_allocated()}/{string_heap_total_allocated()}\n")
    }
}

//! `path` where it is empty, the drafter's `none`, or its file is there, else "" with the drop logged as `what` ("--drafter - file", ...)
def private present_or_dropped(path, what : string) : string {
    return path if (empty(path) || path == BLOCK_DRAFTER_NONE || stat(path).is_valid)
    to_log(LOG_ERROR, "dasllama-server: dropping {what} not found: {path}\n")
    return ""
}

[export]
def init() {   // nolint:STYLE037,STYLE038 — boot sequence: the knobs are order-coupled (dispatch/affinity before the jobque, backend before the load), so the phases cannot move behind a function boundary
    if (!g_args_parsed) {
        parse_args()   // daslang-live calls init directly; standalone main parsed already
    }
    if (!g_args_ready) {
        return
    }
    let port = g_cfg.port > 0 ? g_cfg.port : 8080     // non-positive (incl. a stray negative) -> default
    let host = bind_host(g_cfg.host)
    let ctx = g_cfg.ctx > 0 ? int64(g_cfg.ctx) : 0l   // 0 = keep the model's trained context_length
    let streams = g_cfg.streams > 0 ? int64(g_cfg.streams) : 4l
    let chunk = g_cfg.chunk > 0 ? int64(g_cfg.chunk) : 0l
    let chunk_idle = g_cfg.chunk_idle > 0 ? int64(g_cfg.chunk_idle) : -1l
    let page_rows = g_cfg.flat ? 0l : (g_cfg.page_rows > 0 ? int64(g_cfg.page_rows) : 64l)
    let prefix = int64(g_cfg.prefix)   // 0 = auto (init_server sizes it), < 0 = unbounded
    let prefix_states = cfg_sourced("prefix_states") && g_cfg.prefix_states >= 0 ? int64(g_cfg.prefix_states) : PREFIX_STATES_AUTO   //! 0 set by hand = no checkpoints; -1, a saved /config answer, = the budget's count
    let prefix_state_mb = int64(max(g_cfg.prefix_state_mb, 0))
    let dispatch_mode = to_lower(g_cfg.team_dispatch)
    if (!empty(dispatch_mode) && dispatch_mode != "hybrid"
        && dispatch_mode != "team" && dispatch_mode != "inline") {
        print("error: --team-dispatch must be 'hybrid', 'team', or 'inline'\n")
        g_exit_code = 2
        request_exit()
        return
    }
    let team_dispatch = dispatch_mode != "inline"
    let asr_team = dispatch_mode == "team" ? 1 : (dispatch_mode == "inline" ? 0 : -1)
    // matmul dispatch lane cap: LLM decode saturates memory bandwidth long before big core
    // counts, and an uncapped dispatch fights every other process on the box. A negative config
    // value maps to 0 here, which set_dispatch_worker_limit reads as "no limit" = all cores.
    let threads = g_cfg.threads > 0 ? g_cfg.threads : (g_cfg.threads < 0 ? 0 : 16)
    set_dispatch_worker_limit(threads)
    // Cap the jobque WORKER count at construction from the config (total lanes = workers + the
    // computing main, so `threads` lanes -> threads-1 workers, floored at 1 worker). Without this
    // the queue spawns cores-1 workers on a big box and parks the surplus — which is why
    // DAS_JOBQUE_THREADS used to be mandatory. Must land before the jobque exists, same as affinity
    // below; the env still overrides. threads<=0 means "all cores" -> cap 0 (off, the stock default).
    set_jobque_threads_cap(threads > 0 ? max(1, threads - 1) : 0)
    // worker CPU affinity — must land before the jobque exists (applied at worker spawn);
    // -1 keeps the engine's platform default (darwin QoS via dasllama_math [init])
    if (g_cfg.affinity < -1 || g_cfg.affinity > 2) {
        print("error: --affinity must be -1 (platform default), 0 (off), 1 (hint), or 2 (mask; QoS on darwin)\n")
        g_exit_code = 2
        request_exit()
        return
    }
    if (g_cfg.affinity >= 0) {
        set_jobque_affinity(g_cfg.affinity)
    }
    let lanes_desc = threads > 0 ? "{threads}" : "all"
    let aff_desc = g_cfg.affinity >= 0 ? "{g_cfg.affinity}" : "platform default"
    print("dispatch: {lanes_desc} worker lanes, affinity {aff_desc}\n")
    // tee every to_log/print to dasllama-server.log (timestamped ndjson) AND the console
    let log_path = open_logs("dasllama-server", true)
    to_log(LOG_INFO, "dasllama-server: logging to {log_path}\n")

    log_tune_status("dasllama-server")
    // a fresh local tune that has not been shared: submit now (always) or surface the offer
    // (ask — the watchdog balloon + the control page's exchange card); quiet otherwise
    // a fat release has no tune of its own to offer - its kernels are the shipped class clones
    if (!tune_fat_built()) {
        static_if (typeinfo module_exists(dasllama_exchange)) {
            exchange_boot_submit_check(exchange_policy_from_config(g_cfg.config))
        }
    }
    // GPU backend lands BEFORE the load: the metal mode pins the row-major backend the GPU
    // kernels read, and the vulkan tier want must be armed before the load walk uploads stacks
    let gpu = effective_gpu(g_cfg)
    if (gpu_pick_is_auto(g_cfg)) {
        to_log(LOG_INFO, "dasllama-server: gpu backend auto-detected: {gpu} (set gpu = off | metal | vulkan | cuda to pin)\n")
    }
    if (!empty(gpu) && !from_cli("gpu") && from_cli("metal")) {
        // gpu is the master backend switch, but an explicit CLI --metal losing to a config-file
        // key silently would invert the documented precedence — say so
        to_log(LOG_WARNING, "dasllama-server: config key gpu = '{gpu}' overrides the explicit --metal flag (drop one of them)\n")
    }
    apply_gpu_backend(gpu_knobs(g_cfg), gpu)
    //! `gpu = off`, named or the automatic pick's: every load from here on, the workers' and each slot's step, is the CPU home's
    set_server_cpu_home(takes_cpu_home(gpu))
    let gpu_asked = roster_gpu_refusal(g_models, takes_cpu_home(gpu) ? (gpu_pick_is_auto(g_cfg) ? "the automatic pick found no GPU on this box" : "gpu = off") : "")
    if (!empty(gpu_asked)) {
        print("error: {gpu_asked}\n")
        g_exit_code = 2
        request_exit()
        return
    }
    // resolve the model roster: [[models]] entries, else the single legacy model key
    if (empty(g_models) && !empty(g_cfg.model)) {
        g_models |> push(ModelEntry(path = g_cfg.model, is_default = true))
    } elif (!empty(g_models) && !empty(g_cfg.model) && (g_cfg_sources?["model"] ?? "") == "cli") {
        apply_model_override(g_models, g_cfg.model)
    }
    // A path typo in an AUTHORITATIVE config must not brick the boot into a crash loop: every
    // roster path is checked up front and degrades — skip the slot, drop the arm — instead of
    // dying in a loader panic before the port (and the config page, the recovery UI) opens.
    var roster : array<ModelEntry>
    for (ent in g_models) {
        var e = ent
        if (!stat(e.path).is_valid) {
            to_log(LOG_ERROR, "dasllama-server: skipping model '{empty(e.name) ? base_name(e.path) : e.name}' - file not found: {e.path} (fix the config, then POST /restart)\n")
            continue
        }
        let owner = empty(e.name) ? base_name(e.path) : e.name
        e.image_mmproj = present_or_dropped(e.image_mmproj, "the vision arm of '{owner}' - mmproj")
        e.audio_mmproj = present_or_dropped(e.audio_mmproj, "the audio arm of '{owner}' - mmproj")
        e.drafter = present_or_dropped(e.drafter, "the block drafter of '{owner}' - file")
        roster |> push(e)
    }
    delete g_models
    g_models <- roster
    if (empty(g_models) && !g_setup_mode && !any_speech_present(g_cfg)) {
        // not an exit: a crash-looping boot under the watchdog never gets a page to fix the config from
        g_setup_mode = true
        to_log(LOG_ERROR, "dasllama-server: no loadable model - no configured path survived its file check (roster entries, the --tts and --asr file sets, the --translate models); starting in setup mode\n")
    } elif (empty(g_models) && !g_setup_mode) {
        to_log(LOG_WARNING, "dasllama-server: no loadable LLM model - serving the speech and translation routes only (the TTS, ASR and translation models still load)\n")
    }
    g_cfg.image_mmproj = present_or_dropped(g_cfg.image_mmproj, "--image-mmproj - file")
    g_cfg.audio_mmproj = present_or_dropped(g_cfg.audio_mmproj, "--audio-mmproj - file")
    g_cfg.drafter = present_or_dropped(g_cfg.drafter, "--drafter - file")
    if (!g_setup_mode) {
        //! an entry whose GGUF names its pooling is an embedding model: its own worker serves it, never an engine slot
        let embedder <- [for (ent in g_models); embedding_gguf(ent.path)]
        let def_idx = boot_default_index(g_models, embedder)
        let ignored = family_key_refusal(g_models, embedder, def_idx, g_cfg)
        if (!empty(ignored)) {
            panic("dasllama-server: {ignored}")
        }
        //! every non-cpu slot loads on the discrete home, the card's holder dropping its device state first; the start
        //! leaves the card to one slot (init_server)
        var slot_want = GpuTierWant()
        // a --tts boot with no LLM has an EMPTY roster: nothing loads, so nothing arms the tier
        if (gpu_is_discrete(gpu) && !empty(g_models)) {
            slot_want = vulkan_serving_want(g_cfg)
        }
        set_runtime_load_policy(slot_want, ctx)
        let env_rope = rope_scaling_override()   //! the env-seeded override every slot starts from; the flat keys, then the entry's, replace fields on top
        if (!empty(g_cfg.mtp_accept)) {
            set_mtp_accept(to_enum(type<MtpAccept>, g_cfg.mtp_accept))   // an unknown name panics naming the enum's members
        }
        if (g_cfg.mtp_depth > 0) {
            set_mtp_depth(int64(g_cfg.mtp_depth))
        }
        if (g_cfg.draft_confidence != 0.0) {
            set_block_drafter_confidence(g_cfg.draft_confidence)
        }
        if (!empty(g_cfg.ngram_table) && !set_ngram_table(g_cfg.ngram_table)) {
            panic("dasllama-server: ngram_table = \"{g_cfg.ngram_table}\" names no home of the n-gram table - host, card, pinned or auto")
        }
        if (!empty(g_cfg.token_table) && !set_token_table(g_cfg.token_table)) {
            panic("dasllama-server: token_table = \"{g_cfg.token_table}\" names no home of the token table - host, card or auto")
        }
        if (!empty(g_cfg.qsa_indexer) && !set_qsa_indexer(to_lower(g_cfg.qsa_indexer))) {
            panic("dasllama-server: qsa_indexer = \"{g_cfg.qsa_indexer}\" names no seat of the QSA indexer - off or on")
        }
        if (!empty(g_cfg.recurrent_state) && !set_recurrent_state(to_lower(g_cfg.recurrent_state))) {
            panic("dasllama-server: recurrent_state = \"{g_cfg.recurrent_state}\" names no precision of the recurrent state - auto, f32 or f16")
        }
        let alone = serves_alone(g_models, g_cfg)
        var on_family <- [for (_ in g_models); false]
        for (i in range(length(g_models))) {
            var ent & = unsafe(g_models[i])
            if (empty(ent.name)) {
                ent.name = base_name(ent.path)
            }
            let ectx = ent.ctx > 0 ? int64(ent.ctx) : ctx
            if (embedder[i]) {
                //! the embedder's worker arms a device tier of its own beside the GPU slot's: the card holds both models
                add_embedding_model(ent.path, ent.name, pick_quant(!empty(ent.quant) ? ent.quant : g_cfg.quant), ectx,
                    gpu_is_discrete(gpu) && ent.backend != "cpu" ? slot_want : GpuTierWant(), ent.backend)
                continue
            }
            let slot_drafter = boot_slot_drafter(ent, i == def_idx, g_cfg.drafter)
            let family = boot_slot_family(ent, i == def_idx, alone, g_cfg.family)
            if (!empty(family)) {
                let home = ent.backend == "cpu" ? "cpu" : family_home(gpu, resolved_metal_mode(metal_mode_of(g_cfg.metal).mode, gpu))
                let tower = own_or_flag(ent.image_mmproj, g_cfg.image_mmproj, i == def_idx)
                let audio = own_or_flag(ent.audio_mmproj, g_cfg.audio_mmproj, i == def_idx)
                let must = family_must_serve(ent, i == def_idx, g_cfg)
                let unserved = engine_setting(ent, i == def_idx, home, g_cfg)
                let why = add_family_model(find_llm_family(family), ent, family_settings(ent, g_cfg, home, ectx, streams, family_drafter(ent, i == def_idx, g_cfg.drafter), tower),
                    !empty(audio) ? "audio_mmproj = {audio}: no family takes audio" : !empty(unserved) ? unserved : family_setting_refusal(ent, g_cfg, env_rope))
                if (empty(why)) {
                    on_family[i] = true
                    continue
                }
                if (must) {
                    panic("dasllama-server: {ent.path}: the {family} family does not take it: {why}")
                }
                to_log(LOG_WARNING, "dasllama-server: {ent.name}: served on the engine of dasLLAMA, since the {family} family does not take it: {why}\n")
            }
            let slot_mtp = entry_mtp(ent, g_cfg)
            if (gpu_is_discrete(gpu)) {
                if (ent.backend != "cpu") {
                    gpu_slot_load_begin()
                }
                set_gpu_tier_want(ent.backend != "cpu" ? slot_want : GpuTierWant())   // zero want: loads CPU-only
                gpu_residency_ask(ent.streams > 0 ? int64(ent.streams) : streams, ectx, pick_kv_dtype(empty(ent.kv_dtype) ? g_cfg.kv_dtype : ent.kv_dtype),
                                  slot_takes_head(slot_mtp, slot_drafter), slot_drafter)
            }
            print("loading {ent.path} ...\n")
            set_rope_scaling_override(env_rope)
            apply_rope_scaling(g_cfg.rope_scaling, g_cfg.rope_scale, int64(g_cfg.yarn_orig_ctx))
            apply_rope_scaling(ent.rope_scaling, ent.rope_scale, int64(ent.yarn_orig_ctx))
            let head_pinned = pin_catalog_head(ent.path)
            var m <- slot_load_model(ent.path, pick_quant(!empty(ent.quant) ? ent.quant : g_cfg.quant), ent.backend, slot_takes_head(slot_mtp, slot_drafter))
            if (head_pinned) {
                unpin_catalog_head()   // the pin named this slot's head; the next slot resolves its own
            }
            if (ectx > 0l) {
                m.config.seq_len = min(m.config.seq_len, ectx)
            }
            clamp_ctx_to_device_room(m, ent.name, pick_kv_dtype(!empty(ent.kv_dtype) ? ent.kv_dtype : g_cfg.kv_dtype))
            let ctx_note = ectx > 0l ? "" : " (model default)"
            to_log(LOG_INFO, "dasllama-server: {empty(ent.name) ? base_name(ent.path) : ent.name} ctx {m.config.seq_len}{ctx_note}\n")
            var opts = boot_slot_opts(ent)
            opts.drafter = slot_drafter
            add_model(m, ent.name, opts, ent.path)   // captures this load's arm outcome + marks onto the slot
            if (gpu_is_discrete(gpu) && ent.backend != "cpu") {
                set_slot_gpu_want(ent.name, slot_want)   // the want switch-in re-arms with
            }
        }
        if (def_idx >= 0) {
            set_default_model(g_models[def_idx].name)
        }
        // 16384, not a chat-sized 256: thinking-default families spend the budget's head on the
        // thought channel, and a request that omits max_tokens must still get its whole answer
        set_default_max_tokens(g_cfg.max_tokens > 0 ? int64(g_cfg.max_tokens) : 16384l)
        set_stream_interval(int64(g_cfg.stream_interval))
        for (i in range(length(g_models))) {
            continue if (embedder[i] || on_family[i])   // a family's tower came with its load
            let path = own_or_flag(g_models[i].image_mmproj, g_cfg.image_mmproj, i == def_idx)
            let audio = own_or_flag(g_models[i].audio_mmproj, g_cfg.audio_mmproj, i == def_idx)
            if (!empty(path)) {
                set_model_vision(g_models[i].name, path)
            }
            // an mmproj that carries both towers (the E-series, the Omni files) arms audio with the one flag
            if (!empty(audio)) {
                set_model_audio(g_models[i].name, audio)
            } elif (!empty(path) && audio_probe_proj_dim(path) > 0l) {
                set_model_audio(g_models[i].name, path)
            }
        }

        // the dlim GC rides server start (and every bake): only never-loadable images go
        for (ent in g_models) {
            let gc = dlim_clean(ent.path, true)
            if (gc.removed > 0) {
                to_log(LOG_INFO, "dasllama-server: dlim GC reclaimed {gc.freed >> 20l} MB from {gc.removed} stale image(s) beside {base_name(ent.path)}\n")
            }
        }

        configure_asr_workers("", "")   // a restart in one process serves this boot's roster, not the last one's
        for (a in g_asr_models) {
            add_asr_model(a.path, a.mmproj, max(a.workers, 1), a.id)
        }
    }
    // a --tts start with no loadable LLM is a speech-only SERVER, and its route arms on that boot too
    configure_tts("")
    for (m in g_tts_models) {
        add_tts_model(m.path, m.lane, m.voices_dir, m.id)
    }
    configure_translators(translate_paths(g_cfg.translate))   // a translation-only boot is a serving start too

    // the /config surface: a config-less start saves to the per-user directory, where the
    // auto-discovery in parse_args looks next
    let save_path = !empty(g_cfg.config) ? g_cfg.config : config_save_path()
    // the served-model anchor for the page's model_files picker: the flat key, else the roster default
    var picker_model = g_cfg.model
    if (empty(picker_model)) {
        for (ent in g_models) {
            if (ent.is_default) {
                picker_model = ent.path
                break
            }
        }
    }
    if (empty(picker_model) && !empty(g_models)) {
        picker_model = g_models[0].path   // roster with no surviving default: first entry anchors the picker
    }
    set_config_surface(build_config_surface(g_cfg, save_path), save_path, picker_model)
    let catalog_dir = catalog_models_dir(g_cfg.models_dir)
    set_catalog_dir(catalog_dir)
    set_slot_save_path(g_cfg.slot_save_path)
    if (!empty(catalog_env_override())) {
        // override-announce rule: the env wins the catalog resolution over the config key
        to_log(LOG_INFO, "dasllama-server: models dir {catalog_dir} (DASLLAMA_MODELS_DIR overrides the models_dir config key)\n")
    }
    set_setup_mode(g_setup_mode)
    // the bake spawns a child daslang process (the converter) — a standalone-exe deployment has
    // no script runner, so /bake refuses there
    var daslang_bin = ""
    if (!is_standalone_exe()) {
        for (a in get_command_line_arguments()) {   // argv[0] = the running daslang binary (locked temp — no delete)
            daslang_bin = a
            break
        }
    }
    set_daslang_bin(daslang_bin)

    set_slot_policies(SlotPolicies(prewarm = default_on("prewarm", g_cfg.prewarm),
        turn_close = mtp_setting(cfg_sourced("turn_close"), g_cfg.turn_close), kv_fixed = default_on("kv_fixed", g_cfg.kv_fixed),
        mtp_calls_only = g_cfg.mtp_calls_only, prefill_decode_steps = max(g_cfg.prefill_decode_steps, 0)))
    g_server_ready = init_server(
        port, streams,
        [chunk_tokens = chunk, page_rows = page_rows, prefix_groups = prefix,
         kv_dtype = pick_kv_dtype(g_cfg.kv_dtype), team_dispatch = team_dispatch,
         asr_team = asr_team,
         mtp = mtp_setting(cfg_sourced("mtp"), g_cfg.mtp), idle_chunk_tokens = chunk_idle, host = host,
         prefix_states = prefix_states, prefix_state_mb = prefix_state_mb])
    if (!g_server_ready) {
        g_exit_code = 2
        request_exit()
    }
}

[export]
def update() {
    if (!g_server_ready || !update_server()) {
        request_exit()
    }
    log_memory_if_due()
}

[export]
def shutdown() {
    shutdown_server()
    g_server_ready = false
    logger_flush()
}

// missing = "restart": under -jit an untuned first start writes the tune sidecar and returns 3
// before parse_args/init can create the JobQue, load the model, or bind the port; the watchdog
// relaunches. A standalone exe carries no policy rail - a fat release serves its baked clones.
[export, tune_policy(missing = "restart")]
def main : int {
    parse_args()
    init()
    while (!exit_requested()) {
        update()
        maybe_collect_gc()
    }
    shutdown()
    if (g_exit_code == 0 && server_restart_requested()) {
        g_exit_code = 4   // watchdog contract: config-restart relaunch (3 stays tune-restart)
    }
    return g_exit_code
}
