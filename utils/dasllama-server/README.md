# dasllama-server - an OpenAI-compatible HTTP server

A drop-in OpenAI-compatible server for [dasLLAMA](../../modules/dasLLAMA) inference (CPU, or
hybrid with the Metal/Vulkan GPU tiers via `gpu = metal|vulkan`), written
entirely in daslang over the public dasLLAMA facade + the `dasHV` HTTP layer. Point any OpenAI
client (opencode, Open WebUI, the `llm` CLI, the `openai` Python SDK, ...) at `http://127.0.0.1:<port>/v1`.

It reaches **only** public facade verbs (`load_model` / `create_chat_renderer` / `add_user` /
`render_assistant` / `render_turn` / `eval_batch` via `dasllama_scheduler` / `transcribe` / `embed`) -
that is the point: the server is the acceptance test for the API rework. If it builds with no
reach into engine internals, the facade is complete.

## Get it

The server ships as the `dasllama` package, cut on its own release tags (`dasllama-vX.Y.Z`,
`dasllama-vX.Y.Z-RCn` for a candidate), independent of the daslang SDK's:

| Platform | Install |
|---|---|
| macOS, Apple silicon | `brew install --cask borisbat/daslang/dasllama` (the tray app), or `brew install borisbat/daslang/dasllama` (the commands) |
| Windows x64 | `scoop bucket add daslang https://github.com/borisbat/scoop-daslang`, then `scoop install dasllama` |
| Debian, Ubuntu | `sudo apt install ./dasllama_<version>_<arch>.deb`, from the release page |
| Fedora | `sudo dnf install ./dasllama-<version>-1.<arch>.rpm`, from the release page |
| Linux (Homebrew) | `brew install borisbat/daslang/dasllama` |
| any, with Python | `pip install dasllama` |

Or unpack an archive from the rolling `dasllama-server` release:
<https://github.com/GaijinEntertainment/daScript/releases/tag/dasllama-server>

| Platform | Asset |
|---|---|
| macOS, Apple silicon | `dasllama-darwin-arm64.zip` |
| Windows x64 | `dasllama-windows-x64.zip` |
| Linux x86_64 | `dasllama-linux-x86_64.tar.gz` |
| Linux arm64 | `dasllama-linux-arm64.tar.gz` |

Every form carries the same three programs, on PATH as `dasllama-server`, `dasllama-cli` and
`dasllama-watchdog` wherever a package manager installed them. Inside an archive they are
`dasllama-server.exe`, `dasllama-cli.exe` and `watchdog` (`watchdog.exe` on Windows) on Linux
and Windows alike; the macOS `.app` carries them without the suffix in `Contents/MacOS`.

The Linux builds need glibc 2.35 or newer (Debian 12, Ubuntu 22.04 and later), the system
OpenSSL 3 (`libssl3` on Debian and Ubuntu, `openssl-libs` on Fedora) and `curl` for the catalog
downloads - the `.deb` and `.rpm` pull them in; the macOS and Windows builds carry their own
OpenSSL.

Start the supervisor - `dasllama-watchdog` (`watchdog` in an archive), or on macOS the
`dasllama-server.app` itself, whose launcher is the watchdog; `brew services start dasllama`
starts it at login. The watchdog keeps the server up, puts the dasllama mark in the notification
area, and a click on it opens the control page, <http://127.0.0.1:8080/>. With no model
configured the server starts in **setup mode** (below): pick a model from the catalog, it
downloads into `~/.dasllama/models`, and *serve this model* restarts into it.

Everything the programs write lives under `~/.dasllama` (`%USERPROFILE%\.dasllama` on Windows),
never beside them, so an installed copy stays read-only and an upgrade keeps it all:

| Path | What |
|---|---|
| `models/` | the catalog downloads, and the `.dlim` images baked beside them |
| `dasllama-server.toml` | the config the control page saves |
| `tune/<program>.tune.json` | the box's runtime section - the Metal kernel crowns raced at the first start, the knobs |
| `logs/` | `dasllama-server.log`, `dasllama-cli.log`, the watchdog's log and crash bundles, libhv's daily log |

A config is looked for in the working directory first, then in `~/.dasllama`, then beside the
program; `--config` names one outright. A config or sidecar an earlier download kept beside the
exe still reads - the sidecar is copied to `tune/` at the first start.

The exe is a fat build (`daspkg release --fat`): plain code for the platform's baseline CPU
class - `x86-avx2` on x86, `arm-neon` on arm64 - with one clone of every `[tune]` kernel per
class the engine ships a profile for (`x86-vnni512`, `x86-amx`, `arm-i8mm`), picked from cpuid
at start. On a Mac the Metal crowns are raced once and kept in `~/.dasllama/tune`: at the first start, and for a
`dasLLAMA_LLM` family a few more, in seconds, at the first load of each weight format.
That is the good default, and it is as far as a solid executable goes: **a fat build cannot
tune**. Its kernels are baked, there is no tuner in it, and `--tune`, the sidecar exchange
and a re-tune have nothing to act on (the control page's exchange levers refuse). To tune
every kernel for this box, install daslang with dasLLAMA - the SDK - and run the server
through the JIT, `bin/daslang -jit utils/dasllama-server/main.das` below, or `daspkg release`
this package on that box: either mints the box's own sidecar, every kernel raced on your own
hardware instead of picked from a class profile.

## Measure your box

`dasllama-cli bench` runs the llama-bench rows on a model from a shell - pp512 and tg128, five
timed reps each after an untimed warmup, and tg128@N with `--npl N`:

```sh
dasllama-cli bench -m ~/.dasllama/models/<model>.gguf -o md
```

Those rows time the engine alone: no server runs, and the context is only as long as a row
needs. What a served model does - its prefill and decode rates up a ladder of prompt lengths,
with several streams at once, with speculative decoding on - is measured through the server's
own ports by the benches
in `utils/serverbench/` (`README.md` there), which the SDK and a source tree carry:

```sh
bin/daslang utils/serverbench/model_bench.das -- --url http://127.0.0.1:8080
```

The download carries the same model bench as a `dasllama-cli` command, so it runs on a box with
no daslang. Start the server, then:

```sh
dasllama-cli server-bench --url http://127.0.0.1:8080
```

`--quick` times every row once. `--only eyeball` times nothing: it prints the model's replies
to a few fixed questions, for a reader to check. `--out <file>` writes the results as JSON.

They are clients of any OpenAI-compatible server, so the same run measures another server on
the same model. `GET /v1/stats` names what served the turns: the `hardware` line, how the
program runs (`exec`) and how its kernels were chosen (`tune`).

The bundles are not code-signed. macOS quarantines a downloaded app, and an app started from
the download folder runs from a read-only copy where nothing it writes beside itself survives -
so first drag `dasllama-server.app` out of Downloads with the Finder (Applications, or any folder
of yours), then either allow it under System Settings > Privacy & Security after the first
refused start, or clear the flag once - `xattr -dr com.apple.quarantine dasllama-server.app`.
Windows SmartScreen shows an unknown publisher: *More info*, *Run anyway*.

## The command line: dasllama-cli

`dasllama-cli` sits beside the server in every bundle (`dasllama-cli.exe` on Linux and Windows,
`dasllama-server.app/Contents/MacOS/dasllama-cli` on a Mac) and from the source tree runs as
`bin/daslang -jit utils/dasllama-server/cli.das -- <command> ...`. It is the same engine, the
same facade and the same backend pick as the server, without the HTTP layer: one model, one
conversation, one process, so a shell script or a cron job can ask a model, hear a clip or speak
a line without a server up.

| Command | What it does | Its flags |
|---|---|---|
| `complete` | complete a prompt, streamed; `--image <file>` with `--image-mmproj` asks about a picture | `--prompt` / `-p` (or `--file` / `-f`, or the first bare argument), `--image`, `--image-mmproj`, `--quiet` (the completion alone, no counters) |
| `chat` | a conversation from the terminal (/help lists the slash commands: /image, /audio, /read, /save, /load, /regen, /clear, /system, /stats, /speak on), or from `--script <file>` one message per line; `--tts` speaks every reply to `reply_<n>.wav` | `--system`, `--script`, `--image-mmproj` (arms /image), `--audio-mmproj` (arms /audio; the E-series mmproj serves both, pass it twice), `--tts`, `--voice` / `-v`, `--speed`, `--out-dir` (where `reply_<n>.wav` land, default the cwd), `--hide-thinking` (a thinking model's reasoning streams before the answer by default), `--no-think` (answer directly on a hybrid model), `--quiet` |
| `transcribe` | an audio file to text through an ASR model (`--asr`, `--mmproj` for a GGUF pair) | `--asr` / `-a`, `--mmproj`, `--file` / `-f` (or the first bare argument), `--out` / `-o` (the transcript to a file instead of stdout), `--lang` / `-l` (a hint where the model takes one; a self-detecting model refuses it) |
| `speak` | text to a 16-bit WAV through a TTS model (`--tts`, `--voice`, `--speed`) | `--tts`, `--text` (or `--file` / `-f`, or the first bare argument), `--out` / `-o` (default `out.wav`), `--voice` / `-v` (an unknown voice is refused with the model's voices), `--speed` (refused on a model that takes none), `--tts-lane q8 \| f32`, `--prof` (the generator's per-op profile) |
| `talk` | the chain: `--in <audio>` heard by `--asr`, answered by `--model`, spoken by `--tts` into `--out`; `--prompt <text>` skips the hearing | `--asr` / `-a`, `--mmproj`, `--in` / `-i` (or the first bare argument), `--prompt` / `-p`, `--system`, `--lang` / `-l`, `--tts`, `--voice` / `-v`, `--speed`, `--out` / `-o` (default `reply.wav`), `--no-think`, `--quiet` (no transcript, stage times or counters) |
| `translate` | type (or say) a sentence, read its translation: a Firefox Translations model (`model.<pair>.intgemm.alphas.bin`, its `vocab.<pair>.spm` beside it; one direction) or a translation LLM GGUF (MiLMMT-46; any direction among its 46 languages) from the terminal, the microphone or a `--script`, one sentence a line; /langs picks an LLM's direction, with `--tts` every translation is spoken into `translation_<n>.wav` under `--out-dir` from the start, /speak off and /speak on toggle it, /exit quits | `--nmt` (or the first bare argument), `--from` / `--to` (an LLM's direction, `--to` default `en`), `--script`, `--exact` (the f32 lane, the CPU home's: the run serves on the CPU unless `--gpu` names a GPU home, which refuses it by name), `--tts`, `--voice` / `-v`, `--speed`, `--out-dir`, `--quiet` (no timing), and the microphone flags |
| `embed` | a text's embedding vector, one float per line or `--json` | `--text` (or `--file` / `-f`, or the first bare argument), `--json` |
| `tokenize` | a text's token ids and pieces | `--text` (or `--file` / `-f`, or the first bare argument), `--ids` (the ids alone, space-separated), `--no-special` (no BOS / leading specials) |
| `server-bench` | the model bench against a running chat server, read through its ports; loads no model and reads no `dasllama-server.toml` | `--url` (the server), then the model bench's own flags - `dasllama-cli server-bench --help` lists them |
| `bench` | the llama-bench rows on a model - `pp512`, `tg128`, and `tg128@N` with `--npl N` - `-o md` for the table | `--plen` / `-p` (default 512), `--ngen` / `-n` (default 128), `--reps` / `-r` (default 5), `--npl` (streams of the batched row), `--output` / `-o` `txt \| md` |

Every example below runs as written on a box whose models directory carries the named files
(`utils/dasllama-server/test_cli.das` runs each one):

```sh
dasllama-cli complete -m SmolLM2-135M-Instruct-Q8_0.gguf --quiet "The capital of France is"
dasllama-cli speak --tts kitten-nano.gguf -o hello.wav "Hello from the command line."
dasllama-cli transcribe --asr Qwen3-ASR-0.6B-Q8_0.gguf --mmproj mmproj-Qwen3-ASR-0.6B-bf16.gguf question.wav
dasllama-cli talk --asr Qwen3-ASR-0.6B-Q8_0.gguf --mmproj mmproj-Qwen3-ASR-0.6B-bf16.gguf --model Qwen3.5-0.8B-Q8_0.gguf --tts kokoro-82m.gguf --in question.wav --out answer.wav
dasllama-cli translate ru-en/model.ruen.intgemm.alphas.bin --tts kitten-nano.gguf --script sentences.txt
dasllama-cli chat -m gemma-4-E2B-it-Q4_K_M.gguf --image-mmproj mmproj-gemma-4-E2B-it-bf16.gguf --audio-mmproj mmproj-gemma-4-E2B-it-bf16.gguf
dasllama-cli bench -m SmolLM2-135M-Instruct-Q8_0.gguf --npl 2 -o md
```

Every command but `server-bench` takes the shared flags the server takes for the same knobs, with the server's
meanings and defaults (the table under *Run from the source tree*): `--config` / `-c`, `--model` /
`-m`, `--quant` / `-q`, `--kv-dtype`, `--gpu auto | off | metal | metal-required | vulkan` (the
same auto pick: Metal on a Mac, Vulkan on a card, CPU otherwise; `--gpu vulkan` serves a model
that fits the card whole from the device, the conversation's cache with it), `--metal`, the Vulkan
detail knobs `--gpu-layers`, `--gpu-stream`, `--gpu-dn`, `--gpu-attn`, `--gpu-dense`,
`--gpu-vram-mb`, `--ctx`, the RoPE scaling override `--rope-scaling yarn | linear | none` with
`--rope-scale` and `--yarn-orig-ctx` (the model file's own keys by default; Qwen: `--rope-scaling
yarn --rope-scale 4`), `--threads` / `-t`, `--models-dir`, `--tune`, `--drafter` (here a path or a file name under
`--models-dir`; a drafter the model refuses fails the command where the server serves plain, and the model loads its NextN head beside the drafter where a server slot loads none), and two of its own:
`--verbose` echoes the engine's log records to stderr as they land, and `--help` (`-?` or
`--show-help` from the source tree: the daslang host takes `--help` for itself) lists a command's
flags with the groups it takes. `complete`, `chat` and `talk` take the sampler - `--temp`,
`--top-k`, `--top-p`, `--min-p`, `--repeat-penalty`, `--presence-penalty`, `--frequency-penalty`,
`--seed` / `-s`, `--max-tokens` / `-n` - and a knob left unset takes the command's default: greedy
for `complete`, temperature 0.7 / top-k 20 / top-p 0.95 for `chat` and `talk` (under greedy
decoding a thinking model loops on its own draft). `chat`, `speak`, `talk` and `translate` take the speaker
flags: `--play` also plays each spoken reply through the speaker once its WAV has landed (the
run blocks until the clip ends; a box with no device says so and keeps writing the files), and
`--null-audio` drives the null backend for a test box. `chat` and `translate` take the microphone
flags: `--mic vad` listens hands-free (each utterance ends at a pause and becomes the next line),
`--mic ptt` records from an Enter on an empty line to the next Enter (typing still works); `--asr`
(default: the config's) hears it, `--asr-mmproj` is that GGUF ASR's mmproj (default: the config's mmproj when the ASR is the config's), and `--lang` / `-l` is its
language hint - `translate` defaults it to the translator's source language. Each heard line is
echoed as `you: ...`, and the capture is dropped while a reply is spoken. A bare model name resolves under
`--models-dir` (`~/.dasllama/models`, where the catalog downloads land). The `dasllama-server.toml`
in the current directory, else in `~/.dasllama`, else beside the program - the server's own lookup - fills whatever
the flags leave empty - the
model (a `[[models]]` roster's default entry included), its `image_mmproj` and `audio_mmproj`, the `asr` and `tts`
models (an `[[asr]]` / `[[tts]]` roster's first table), the backend, the lane cap - so on a box the setup page configured, `dasllama-cli chat`
with no flags talks to the served model on the served backend; explicit flags win, `--config`
names another file. The answer goes to stdout alone, so it pipes; the CLI's progress lines and
the token counters go to stderr (`--quiet` drops the counters); the engine's own notices - a
missing Metal profile, a GPU decline - land in `dasllama-cli.log` (`~/.dasllama/logs` from an
installed build, the das root's `logs/` from the source tree), the way the server's do, and `--verbose` echoes them to stderr as they land (from the source tree the
tune policy guard still prints its one status line first). A fat bundle's first `dasllama-cli` run on a Mac races the Metal crowns once into
`~/.dasllama/tune/dasllama-cli.tune.json`, like the server's does; from the source
tree it keeps its own tune sidecar beside `cli.das`.

## Run from the source tree

```sh
bin/daslang -jit utils/dasllama-server/main.das -- --model <model.gguf> [--port 8080] [--quant q8] \
                                                    [--asr <asr.bin>] [--asr-workers 2] [--mmproj <mmproj.gguf>] \
                                                    [--image-mmproj <mmproj.gguf>] [--audio-mmproj <mmproj.gguf>] [--ctx 4096] \
                                                    [--streams 4] [--chunk N] [--chunk-idle 2048] [--page-rows 64] [--prefix N] \
                                                    [--prefix-states N] [--prefix-state-mb 0]
```

Run under `-jit` - the interpreter is refused, it is far too slow for inference.
An unknown value of `--quant`, `--kv-dtype`, `--metal`, `--gpu` or `--tts-lane` - as the flag, as its config key, as a
`[[models]]` entry's `quant` / `kv_dtype` / `backend` or as a `[[tts]]` entry's `lane` - fails the boot (exit 2) before any
model opens, naming the flag, the value and the known spellings; no default stands in for it. An argument no flag
claims - a flag and its value passed as one argument (`"--gpu metal"`), or a flag the server does not have - fails the
start (exit 1) naming it; `dasllama-cli` refuses one the same way.

Flags:

| Flag | Short | Default | Meaning |
|---|---|---|---|
| `--config` | `-c` | *auto* | TOML config file; keys mirror the long flag names, explicit CLI flags override. Without the flag, a `dasllama-server.toml` in the cwd, in `~/.dasllama` or next to the program loads automatically |
| `--model` | `-m` | *(required)* | GGUF model to serve (here or in `--config`); an embedding GGUF (one naming its pooling) serves `/v1/embeddings` from its own worker and is never the default |
| `--port` | `-p` | `8080` | Listen port |
| `--host` | - | `127.0.0.1` | Interface to listen on: this machine only by default; `0.0.0.0` opens the server to every device on the network - the operator's choice, never the default |
| `--quant` | `-q` | `q8` | Weight quantization: `fp32` \| `q8` - plus the loader's file-format spellings `q8_0` \| `q4_0` \| `q4_k` \| `q5_k` \| `q6_k` \| `mxfp4` \| `f16` \| `bf16` (all serve on the `q8` kquant-native tier). `fp32` is the exactness instrument: the CPU home, every weight widened to f32 at each load, no prepared image |
| `--gpu` | - | `auto` | GPU backend: auto (default: metal, else the home `DASLLAMA_CUDA` spells, else vulkan when a Vulkan device answers, else cuda when the CUDA home answers, else CPU) \| off \| metal \| metal-required \| vulkan \| cuda. off is the CPU home for every model the server loads, the speech, translation and embedding models with the slots. vulkan and cuda name the discrete home: the whole-model driver serves a model that fits the card whole from the GPU, every stream's cache with it; the control page's model card says what a slot got (a set --metal flag keeps the legacy env-driven path). Details: *The gpu key* below |
| `--metal` | - | `off` | Metal serving mode when `--gpu` is unset: `off` \| `required` (the Metal home serves: a model it cannot take fails the load, a call it cannot serve is a hard failure). A set flag keeps the legacy env-driven path |
| `--gpu-stream` | - | *auto* | vulkan: streamed prefill MoE layers below the resident set (config key `gpu_stream`) |
| `--gpu-vram-mb` | - | *device* | vulkan: resident-weight VRAM cap override in MB (default: query the device) |
| `--kv-dtype` | - | `auto` | KV-cache codec: `auto` \| `f32` \| `f16` \| `q8_0` \| `tq4` (rotated 4-bit; needs pow2 head_size) \| `nvfp4` (FP4 under a scale a 16 elements; needs a head_size of whole 64-element groups; the Vulkan and Metal homes and the CUDA home on a Blackwell card serve it, any other steps down to `q8_0`); `auto` is `f16`, or `q8_0` on a CPU with no hardware half-float convert, or `nvfp4` for a Qwen4 model where it is served. Under `--gpu vulkan` the whole-model driver holds its cache in the same codec for `f16`, `q8_0`, `tq4` and `nvfp4`: `q8_0` is about half the `f16` cache's VRAM and `tq4` and `nvfp4` about a quarter, which a longer `--ctx` or more resident layers take. A `qwen35` `--family` model keeps its streams and its extra cache in `f16`, `q8_0`, `tq4` or `nvfp4`, whatever it runs on; a `llama` one in `f16`. Any other codec fails the start with the reason, as does `nvfp4` on a CUDA card below compute capability 12.0. On the CPU `nvfp4` is slow: no fast kernel reads it |
| `--asr` | `-a` | - | ASR model (whisper/parakeet/gigaam/qwen3-asr) - enables the `/v1/audio/*` routes. Repeatable: each model serves under its file's stem, the first is the default (`--mmproj` and `--asr-workers` are the first one's); the config's `[[asr]]` tables give each model its own `id`, `mmproj` and `workers` |
| `--asr-workers` | - | `1` | Long-lived ASR request threads; each owns a model and reusable session. Set `2` for two parallel transcriptions. With several ASR models, the first one's |
| `--mmproj` | - | - | mmproj GGUF for the Qwen3-ASR route (paired with `--asr`; with several ASR models, the first one's) |
| `--tts` | - | - | TTS model GGUF (`kitten-nano`, `kitten-mini`, `kokoro-82m`, `kokoro-ru`, with the front-end packs beside them - `tts_g2p.bin` + `tts_postag.bin` for the English voices, `tts_g2p_ru.bin` for the Russian ones; or a `pocket-tts-<lang>-q8` file, which reads text, needs no pack and clones a voice) - enables `/v1/audio/speech`. A directory serves the front end alone, with no voice: the packs it holds, and `tts_ctx_ru.gguf` (the Russian stress-context model) where it sits there, answer `/v1/audio/phonemes`, and `/v1/audio/speech` refuses. Repeatable: each model serves under its file's stem, the first is the default (`--tts-lane` and `--tts-voices-dir` are the first one's); the config's `[[tts]]` tables give each model its own `id`, `lane` and `voices_dir` |
| `--tts-lane` | - | `default` | Weight lane of the speech worker's load: `default` pins nothing, so the model serves the formats its file stores (a Pocket file's own quants; an f32 KittenTTS or Kokoro file as Q8_0); `q8` pins every quantized layer to Q8_0 and `f32` pins the reference lane. An unknown spelling fails the boot naming the lanes. With several TTS models, the first one's |
| `--tts-voices-dir` | - | - | Directory of voice clips (wav / flac / mp3 / ogg, a few seconds of one speaker each, 60 s at most) a cloning speech model adds to its voices at boot (with several TTS models, the first one's), each under its file's stem (`mine.wav` -> voice `mine`; a stem the model already carries replaces that voice, with a log line). A clip that does not decode or runs past 60 s is logged and skipped; the key on a model that cannot clone is logged and ignored |
| `--translate` | - | - | Translation models, comma-separated: a Firefox Translations `model.<pair>.intgemm.alphas.bin` (its `vocab.<pair>.spm` beside it; one direction, its pair from the file name; listed under its directory's name) or a translation-LLM GGUF (MiLMMT-46: any two of its 46 languages; listed under its file's stem) - enables `/translate` and `/languages` (the LibreTranslate routes) and the `target` field of `/v1/audio/translations`. Each model loads on a worker thread of its own (the TTS worker's dispatch); a pair goes to the first model that serves it. A missing file is logged and left out, a model whose worker cannot load it serves no pair and the `translate` block of `/v1/stats` carries the reason; either way the boot serves on. Config key `translate`: the same comma-separated string, or an array of paths |
| `--image-mmproj` | - | - | Vision mmproj (gemma4uv, gemma4v, gemma3v or qwen3vl_merger, sniffed) for the default model - enables `image_url` parts on `/v1/chat/completions`. A `--family` model reads the file itself: for `qwen35`, a qwen3vl_merger made for the model's width. Per-model in a `[[models]]` roster: `image_mmproj = "..."`. When the file also carries an audio encoder (the gemma-4 E-series and the Qwen Omni mmprojs carry both towers), the same flag arms **native audio**: `input_audio` parts serve through the same slot - one decoder, one mmproj, no dedicated ASR model copy |
| `--image-tokens` | - | *auto* | The most tokens a `--family` model spends on one picture, 1024 pixels each (config key `image_tokens`, per model in `[[models]]`; default: the family's pick, 4096 for `qwen35`, a picture of 2048x2048). A larger picture is scaled down to it, or to half the context where that is less. The room the pictures are worked on in is set aside at the load by it: lower it on a tight GPU. `qwen35` takes no more than its 4096. Refused where no family's model has an `--image-mmproj` |
| `--audio-mmproj` | - | - | Audio mmproj for the default model - enables `input_audio` parts on `/v1/chat/completions`: a whisper-class tower with its projector (Qwen2-Audio, Qwen2.5-Omni, Ultravox, Voxtral) or the gemma-4 Conformer. Per-model in a `[[models]]` roster: `audio_mmproj = "..."`. Not needed when `--image-mmproj` names a file that carries the audio tower too. A `--family` model takes no audio, and refuses one |
| `--ctx` | - | *model* | Context length in tokens, served whole: the whole-model GPU driver holds it for every stream or the load fails, and the load log names the room. Default: the model's trained `context_length`, shortened to what the card holds (the log says by how much and why). A Metal model served from its image alone (no host weights) is cut to the rows of K/V the device's largest buffer holds, with a warning - a boot load and a live `/v1/models/load` alike. |
| `--max-tokens` | - | `16384` | Default reply token budget when a request omits `max_tokens` (clamped to `--ctx` per request) |
| `--stream-interval` | - | `4` | The most decode steps a streamed reply's tokens wait to leave as one SSE event while every stream slot is busy (config key `stream_interval`); 1 sends each token alone. A turn's first token and its end never wait, and a server with a free stream slot sends every token as it is made |
| `--streams` | `-s` | `4` | Max concurrent generation streams |
| `--threads` | `-t` | `16` | Worker-lane cap for the matmul dispatch (`-1` = all cores) - decode is bandwidth-bound, so an uncapped dispatch just fights the rest of the box |
| `--team-dispatch` | - | `hybrid` | `hybrid`: LLM uses the worker team; the ASR workers use it too when every LLM slot decodes on a GPU (Metal, or the whole model resident on a Vulkan device - the team is idle there, and a transcription runs at twice its inline rate) and run inline otherwise; the TTS worker runs inline; `team`: all callers use serialized team publishes; `inline`: every caller runs independently |
| `--affinity` | - | `-1` | Worker CPU affinity: `-1` = the platform default (QoS on darwin, off elsewhere), `0` = off, `1` = an ideal-CPU hint, `2` = a hard mask (`DAS_JOBQUE_AFFINITY` overrides) |
| `--chunk` | - | *backend* | Prefill quantum in tokens while a stream decodes between two prefill calls (`--prefill-decode-steps` above 0) - decode stalls at most this per call; under the default order a prompt prefills in `--chunk-idle` slices. Default: a whole 4096-row window on Metal (a window's cost is mostly fixed, so a 512-row one costs half as much again a row; sixteen prompts together prefill at 5700 tok/s with it and 3400 at 512, a decoding stream pausing 0.7 s a window against 0.2), the same 4096 on a discrete GPU (a window that streams a routed model's expert stacks through the card pays that sweep whole), 64 on the CPU (a chunk costs its token count, so a short one keeps the stall short at 13 - 29% of the prompt's rate) |
| `--chunk-idle` | - | *backend* | Prefill quantum in tokens while no stream is decoding (never under `--chunk`): nothing waits on the tick, so the window can be wide. Default: 4096 on Metal, on a discrete GPU the wider of 2048 and the driver's prompt window, 512 on the CPU |
| `--prefill-decode-steps` | - | 0 | Decode steps the scheduler runs between two prefill calls while a stream is on its prompt. 0 is prefill first: no stream decodes, and none starts, until every admitted prompt is in - a loaded server's order, the prompts back to back and the replies in one batch. 1 alternates a decode step and a prefill call, so a stream already replying keeps a token a call; N runs N decode steps a call. Process-wide |
| `--page-rows` | - | `64` | KV page size in positions for paged serving |
| `--prefix` | - | *auto* | Prefix-cache retention cap in pages (auto: one full context per stream; `-1` = unbounded) |
| `--prefix-states` | - | *auto* | Recurrent models (the Qwen3.5/3.6/3.8 hybrids) cache whole checkpoints instead of pages: the most a slot keeps (`0` = none; `-1`, or unset, = the byte budget's count; config key `prefix_states`). Unset, the count is the byte budget over the model's recurrent state, 256 at least and 1024 at most: the budget binds under the cap, the cap once the budget would hold more (a flat count under the budget evicts a conversation's message-end stops while bytes sit free). Every request leaves one at its opening's shared head (the system text or the tool block, whichever its template writes first), one at its opening with the tools, one where its last message starts, one where it ends (ahead of the generation prompt), one at its finished turn; a conversation's own stops are dropped before shared openings |
| `--prefix-state-mb` | - | *auto* | The checkpoints' byte budget in MB, snapshots and held pages (auto: a quarter of the box's RAM - in a container, of its memory limit where that is lower; config key `prefix_state_mb`). A 35B hybrid's checkpoint is about 160 MB. The server log's checkpoint line carries the standing count and MB |
| `--extra-cache` | - | `0` | Tokens of room a `--family` model sets aside at its load, on the GPU, or in main memory with `--extra-host` or where the model is served from the CPU, for conversations that lost their stream's place to another prompt (config key `extra_cache`): one goes there when its place is taken, and comes back with its next turn. Conversations that open alike share that room. A size that does not fit beside the model and its streams fails the start with the numbers |
| `--extra-checkpoints` | - | *auto* | The saved states the extra cache of a recurrent `--family` model has places for (auto: one per 16384 tokens of it; config key `extra_checkpoints`): its rows are of use up to a state alone, so many short conversations want more |
| `--extra-host` | - | - | Keep the extra cache in main memory and not on the card (config key `extra_host`): the card's memory goes to the streams, and a conversation that comes back is copied over the bus. It needs `--extra-cache`. `qwen35` serves it on CUDA and Vulkan; on Metal and on the CPU the start fails with the reason |
| `--checkpoints` | - | *auto* | The states each stream of a recurrent `--family` model may leave on its way through a prompt (auto: 4, fewer where the context would come out short; config key `checkpoints`). A model that can start from any token refuses this and `--extra-checkpoints` |
| `--flat` | - | - | Flat preallocated KV sessions - disables paged serving and the prefix cache |
| `--prewarm` | - | *on* | A Metal-served model runs one full prefill window, a short window and one step on a scratch session at its load, so the first request pays no first-use cost; `--prewarm=false` loads without it (config key `prewarm`) |
| `--turn-close` | - | *slot* | A slot closes a finished turn - evals its closing tokens in line after the last token, ahead of the next request. Default by the slot's kind: on for a paged slot (the CPU, Metal), where the close files the turn's end in the prefix cache so the conversation's next turn attaches there, and `--turn-close=false` files nothing at a turn's end; off for a slot whose streams live on a GPU device home (Vulkan, CUDA), which parks its rows as the reply left them - there the close costs a run ahead of every back-to-back request and the next turn attaches no further for it (config key `turn_close`) |
| `--kv-fixed` | - | *on* | A Metal-served slot sizes every stream's device K/V once, at the context it serves, when the slot starts; `--kv-fixed=false` lets it grow with the conversation, rebuilt each time it is outgrown (config key `kv_fixed`) |
| `--drafter` | - | - | DFlash / DFlash2 block drafter for the default model - its GGUF, or its checkpoint folder, `config.json` beside `model.safetensors` (`drafter = "<path>"` on a `[[models]]` entry names that model's). Unset, a model loaded from a checkpoint folder takes the `dflash2` folder inside it; `none` turns that off. The model speculates through it - the drafter proposes a block of tokens, the model's own verify accepts a run of them, so the reply is the model's own - at any stream count on the Metal home; a tick of more streams than a joint round pays for decodes as one plain batched step. One block drafter serves a process: the first slot that names one keeps it. A file that is not there is dropped at boot and a drafter the model refuses leaves the slot decoding plain, each logged; a model loaded at run time (`/v1/models/load`) takes none. The drafter is its own ask: it attaches whatever `mtp` on the slot or `--mtp` says, and a slot that names one loads with no NextN head. A `qwen35` `--family` model on Metal, CUDA or Vulkan takes an MTP head's GGUF here, in place of the one beside its file, or a DFlash2 drafter's, for up to four chats at once (on CUDA eight, or where a weight format has no kernel for many rows, as Q3_K and Q2_K, four with a head and two with a DFlash2 drafter; on an M1 to M4 Mac, with some weight formats, for one chat alone unless `--mtp-depth` is set): one it cannot run fails the start unless `--mtp=false`, which leaves it unused; each such model has a drafter of its own. |
| `--family` | - | - | The `modules/dasLLAMA_LLM` family that serves the default model (`family = "<name>"` on a `[[models]]` entry names that entry's; config key `family`): `llama` - on Metal, on a Mac whose GPU has a matrix unit (M5), from a quantized file of any format (all but Q8_0 is baked into `<name>.llama-metal.dlim` beside it on the first start); `qwen35` - dense Qwen3.5, on Metal, CUDA, Vulkan and the CPU (pictures through `--image-mmproj`), baked into a `.dlim` beside it on the first start (on Metal, all but Q8_0), and Qwen3.5 with routed experts (`qwen35moe`, as Qwen3.6-35B-A3B) on Metal (any format but NVFP4, MXFP4 and MLX's 6 bits; always baked, Q8_0 too) and the CPU, where it is named; on Metal, CUDA and Vulkan a file with an MTP head, its own or `mtp-<name>.gguf` beside it, drafts for up to four chats at once (eight on CUDA where every weight format has a kernel for many rows, as Q3_K and Q2_K do not), unless `--mtp` turns it off. On an M1 to M4 Mac a file in some weight formats drafts only while one chat decodes alone, unless `--mtp-depth` is set; the start's log says so. Unset, a dense Qwen3.5 that is all the start serves (no other model, no speech, no translation) runs on `qwen35`. It runs on the engine of `modules/dasLLAMA` instead, with the reason as a warning, where the family refuses the file or a setting (`--prefix-states` is one), and where a setting that only the engine of `modules/dasLLAMA` goes by is given: `--gpu-vram-mb`, `--draft-confidence`, `--kv-fixed=false`, `--token-table host`, a `--mtp-accept` other than `exact`, a `--recurrent-state` other than `auto`, `--slot-save-path` on the CPU, `--drafter` with `--mtp=false`, or a `dflash2` folder in the model's own with no `--drafter`. Every other model runs on the engine of `modules/dasLLAMA`, and `none` keeps any model there. The start fails with the reason where a family named here refuses, and where the unnamed one does while a key that only a family reads is set: `--extra-cache`, `--extra-checkpoints`, `--extra-host`, `--checkpoints`, `--image-tokens`. A name this build has no family for fails the start before any model opens. A family's model makes no embeddings |
| `--mtp` | - | *off* | MTP/NextN self-speculative decode; a `--family` model goes by `--family` above where this is unset, and `true` fails its start where the family has nothing to draft with. Unset, a slot leaves it off, except one that runs one stream (`streams = 1`) on a GPU the model's catalog row lists under `serve_mtp` (`modules/dasLLAMA/performance/model_specs.das`: the platforms, `metal` or `vulkan`, where that model's self-speculation measured a win - gemma-4-26B-A4B and Qwen3.8-27B on Metal and on a Vulkan device, Qwen3.6-35B-A3B and Qwen3.8-Flash-Next on a Vulkan device) - Metal, or the whole model resident on a Vulkan device. A model with no catalog row, a model whose row lists another platform, several streams and the CPU decode plain: on the CPU the round's second verify row costs a second decode step, at several streams the plain batched step is faster. A MoE whose routed experts the resident driver sums on the host arms too. A NextN round on a Vulkan or CUDA home drafts three. A drafting Vulkan slot keeps its streams' caches on the card (device-home) where the whole-model driver runs the draft head, its verify and a rejected round's rollback on the device; where any of them stays on the host (the load log names which), the load is refused naming it. `true` / `false` set it outright. `false` (`mtp = false` on a `[[models]]` entry) also loads the model with no NextN head: no head plane is read or kept, and a head the home cannot serve (one whose layer mixes activation-quant forms at a site) never fails a slot that does not speculate. It needs a model with an in-file NextN head (the `-MTP-` GGUFs), or an assistant drafter GGUF beside the model file (gemma-4: `mtp-<stem>-Q8_0.gguf`, `<stem>` the file name before its quant token, an unsloth `-UD` tag dropped; the catalog's gemma-4 26B card fetches it with `"tower": "drafter"`), which the load attaches on Metal or on the Vulkan resident driver and which drafts at the box's `runtime.mtp_depth_assistant` depth on Metal and three a round on a Vulkan or CUDA home; on any other model the server logs one line and serves plain. Greedy requests are output-invariant; a sampled request (`temperature` > 0, penalties included) draws each verify row with its own sampler and keeps the plain sampled distribution, at a lower acceptance rate. `/v1/stats` reports `mtp_drafted`/`mtp_accepted`; a constrained reply (`response_format`, a forced `tool_choice`) decodes plain |
| `--mtp-calls-only` | - | *off* | A speculating slot (`--mtp`, or the single-stream default) runs a stream's rounds only while its reply is inside a tool call - from the family's call-open token to its call-close token; every other step of the reply is plain (config key `mtp_calls_only`, process-wide). It acts on families whose template writes a call between two markers of one token each (Qwen's `<tool_call>` pair, gemma-4's); a reply of any other family, and a raw completion, drafts nothing under it. |
| `--mtp-accept` | - | *engine* | The sampled speculative round's acceptance, process-wide (config key `mtp_accept`): `rejection` (the engine's default - each draft accepted with the probability the verify row gives it over the drafter's recorded q, a rejected draft replaced by one draw over the residual), `typical` (a draft accepted wherever the sampler's own cuts admit it on its row, the first cut draft replaced by one draw over the survivors) or `exact` (sample-and-match: a draft accepted only where the row's seeded draw lands on it). A greedy stream is unchanged. Unset keeps the engine's default. A `--family` model is always `exact`: with `--mtp` on the other two fail its start, else a log line says they are not for it |
| `--draft-confidence` | - | *0* | The block drafter's confidence cut, process-wide (`--drafter`, DFlash2; config key `draft_confidence`): a greedy round keeps its drafts while the running product of their selector probabilities stays at or above this, and its verify runs one row a kept draft; 0 takes `DASLLAMA_DFLASH_CONFIDENCE`, else the trunk's own default (0.25 over any routed trunk where the drafter's seat applies the cut on the device, the Metal home's; else 0.5 over routed experts - a hyper-connection trunk on any home, any routed trunk on a Vulkan or CUDA home - and none elsewhere); a negative value keeps every draft; a `--family` model settles for itself how many drafts a round scores, and says so in the log where this is set |
| `--mtp-depth` | - | *0* | Drafts per speculative round, process-wide (config key `mtp_depth`; the verify runs depth+1 rows); 0 = the box profile's depth for the round kind (`runtime.mtp_depth_nextn` / `mtp_depth_assistant`, 1 when unminted), or 3 on a Vulkan or CUDA home. It is the most a `--family` model's round drafts, 7 at the most; at 0 it is 3 off an MTP head and a DFlash2 drafter's whole block. On an M1 to M4 Mac, with some weight formats, 0 means 3 at most, and only while one chat decodes alone; a depth set here lifts both limits |
| `--slot-save-path` | - | - | Directory the slot routes save a context into and restore one from (`POST /slots/{id}?action=save\|restore`); unset, they answer 501 |
| `--rope-scaling` | - | *file* | RoPE scaling override for the load: `yarn` \| `linear` \| `none`; unset keeps the model file's own `rope.scaling.*` keys, `none` drops them (a file's per-pair factor tensors, Llama-3.1's `rope_freqs`, stay, as llama.cpp keeps them). `yarn` folds the NTK-by-parts frequency ramp and the `1 + 0.1 ln(s)` magnitude into the rope tables the way llama.cpp's `--rope-scaling yarn` does. The Qwen families publish the recipe (Qwen2.5-Instruct 7B and up, Qwen3, Qwen3-Next / 3.5 / 3.8: factor 4 over the trained context) and ship no scaling keys because static YaRN costs a little on short texts - arm it when a conversation needs the length; no other vendor validates it, and a non-Qwen file logs a warning. The override is baked into the prepared image under its own lane (`model.gguf.metal-yarn4.dlim`), so the first load with it mints once. Per-model in a `[[models]]` roster: `rope_scaling = "yarn"` |
| `--ngram-table` | - | `auto` | Where a hyper-connection model's n-gram table sits for a GPU home's gather (the CUDA and Vulkan homes read every value; the Metal home gathers off the mapped image at every value but `host`). Unset, it is `auto` unless the engine's `DASLLAMA_GPU_NGRAM` names another home, and `/config` shows the key's own value: `host` (the host gathers each row and sends it, on every home) \| `card` (the table's bytes on the card, which hashes and gathers) \| `pinned` (on the CUDA home page-locked host memory the card reads; the Vulkan home takes it as `card`) \| `auto` (the card where the table fits with room to spare, else `pinned` on the CUDA home and the host's gather on the Vulkan home) (config key `ngram_table`) |
| `--token-table` | - | `auto` | Where a model's token table sits for a discrete GPU home's token rows (config key `token_table`): `host` - the host embeds each row and sends it; `card` - the table's plane on the card, which gathers a row off its token id, and a load the card gathers no row for fails by name; `auto` - the card where the plane fits beside the weights and the K/V, else the host. Unset, it is `auto` unless the engine's `DASLLAMA_VK_GPU_EMBED=0` keeps the host, and `/config` shows the key's own value. |
| `--qsa-indexer` | - | `off` | Whether the CUDA home serves a model's QSA indexer (config key `qsa_indexer`; the one home with a choice): `off` (its attention layers attend to every key) \| `on` (an indexer layer's keys ride the card and its rows attend over the blocks the indexer picks). Unset, it is `off` unless the engine's `DASLLAMA_CUDA_QSA` names the seat, and `/config` shows the key's own value. |
| `--recurrent-state` | - | `auto` | The precision a GPU home keeps a hybrid model's recurrent state in, process-wide (config key `recurrent_state`): `auto` \| `f32` \| `f16`. `f16` halves the bytes a decode step reads and writes a stream. The Vulkan, CUDA and Metal homes serve `f16`, on a model none of whose recurrent heads decays past 1 (a state inside a half float's range). `auto` keeps the state as `f16` wherever a load is served it and as `f32` everywhere else - another home, a model with such a head - and fails no load; under `f16` a hybrid model's load on any other home, or of a model with such a head, fails by name. A model with no recurrent layer loads alike under all three. |
| `--rope-scale` | - | *file* | The scaling factor `s` (the context multiplier) for the override; unset reads the file's `rope.scaling.factor`, and `yarn` needs one (config key `rope_scale`) |
| `--yarn-orig-ctx` | - | *file* | YaRN: the original training context the factor extends; unset reads the file's `original_context_length`, else its `context_length` (config key `yarn_orig_ctx`; llama.cpp's `--yarn-orig-ctx`) |
| `--models-dir` | - | `~/.dasllama/models` | Where the model catalog downloads land (`DASLLAMA_MODELS_DIR` overrides both this and the config key) |
| `--tune` | - | - | Re-tune this box's dasLLAMA kernels, then relaunch (the JIT run; a fat build carries no tuner and ignores it) |
| `--help` | `-?` | - | Show help and exit |

A config file replaces long command lines; keys are the long flag names with underscores.
A `dasllama-server.toml` in the cwd, in `~/.dasllama` (where the control page saves it) or next
to the program loads automatically, first found wins; `--config other.toml` picks a different
one.

```toml
model = "D:/models/SmolLM2-135M-Instruct-Q8_0.gguf"
port = 8080
host = "127.0.0.1"   # the interface: this machine only; "0.0.0.0" opens it to the network
quant = "q8"
kv_dtype = "tq4"   # rotated 4-bit KV - half the q8_0 cache bytes
ctx = 4096
max_tokens = 4096  # default reply budget for clients that omit max_tokens (e.g. `llm chat`)
streams = 4
threads = 16       # matmul dispatch lane cap; -1 = all cores
team_dispatch = "hybrid" # LLM team dispatch; ASR workers on the team beside a GPU-decoding LLM, inline beside a CPU one; TTS inline
asr_workers = 2    # two independent transcription requests; each worker owns an ASR model
rope_scaling = "yarn"    # Qwen past its trained context: YaRN, factor 4 over that context
rope_scale = 4
```

Several speech models serve side by side, each on worker threads of its own, so a request to one
never waits behind another. `asr` and `tts` are then rosters instead of paths - a table a model,
the first the default (the model a request with no `model` field gets):

```toml
[[asr]]
path = "models/parakeet-tdt-0.6b-v3.bin"

[[asr]]
id = "qwen-asr"                              # the id requests name; default: the file's stem
path = "models/Qwen3-ASR-1.7B-Q8_0.gguf"
mmproj = "models/mmproj-Qwen3-ASR-1.7B-bf16.gguf"
workers = 2

[[tts]]
path = "models/kokoro-82m.gguf"

[[tts]]
path = "models/pocket-tts-en-q8.gguf"
voices_dir = "voices"
lane = "q8"
```

With a roster, the flat `mmproj` / `asr_workers` / `tts_lane` / `tts_voices_dir` config keys are not
read - each table carries its own - while the same flag on the command line overrides the first
table's value, as a flag overrides any key of a config that is not authoritative. Two models may not share an id: the second is logged and left out.

Translation models ride the same speech thread, a worker each; `translate` lists them, and a boot with
only translation models serves the translation routes with no LLM:

```toml
translate = ["models/bergamot/ru-en-base-memory/model.ruen.intgemm.alphas.bin",
             "models/milmmt/MiLMMT-46-1B-v0.1.Q4_K_M.gguf"]
```

## Setup mode and the model catalog

A start with **no LLM model at all** (no `--model`, no config, or every configured path
missing) **and no servable `--tts` or `--asr`** does not exit - it boots into **setup mode**: the port
opens, the control page serves, every inference route answers with a clean error, and the
page leads with the **model catalog** - a curated, sha-pinned list of current models
(`model_catalog.das`; commit-pinned
HF URLs, canonical sha256, one download at a time, `curl -C -` resume). A finished download
is verified against its pinned sha before it is renamed into `models_dir` (default
`~/.dasllama/models`; the `models_dir` config key or `DASLLAMA_MODELS_DIR` move it) with the
house `.sha` sidecar beside it. In setup mode a downloaded entry offers **serve this
model** - the page writes the config and restarts (exit 4, the watchdog contract) straight
into serving it. The same catalog stays available on a serving server for pulling more
models.

**`--tts` or `--asr` alone is a serving start, not a setup start.** A speech-only server has no
LLM slot, so `/v1/stats` answers the slotless shape - but its `setup` reads `false`, its ASR and
TTS counters are live, and the page keeps its serving surface instead of leading with the catalog.

**An ASR model whose decoder is an LLM decodes where the server's LLMs do.** A two-file model
(`--asr` with `--mmproj`: Qwen3-ASR, Canary, the gemma audio route) takes the boot's Metal mode in
its worker; a one-file model (whisper, parakeet, gigaam) serves on its own GPU seat when the build
has one and the seat serves the model (`metal` on a Metal build, `vulkan` on a Vulkan one), and
on the CPU otherwise. `/v1/stats` says which under `asr.models[]` - `id`, `workers`, `ready`, and
`decoder` (`metal`, `vulkan` or `cpu`).

**A `--tts` the server cannot serve degrades, it does not die.** A missing file (the GGUF, or a
front-end pack its voices read beside it - `tts_g2p.bin` / `tts_postag.bin` for English, `tts_g2p_ru.bin`
for Russian) is logged as an error before the worker starts, and
so is a load that fails with the whole set present - a front-end pack from before this build, a
truncated GGUF, a model whose every voice speaks a language the front end does not phonemize.
Either way the speech route is dropped and the boot serves whatever is left - the LLM slots if
any loaded, else setup mode by the rule above. Nothing panics: a crash-looping boot under the
watchdog never gets a page to fix the config from. A failed LOAD also leaves the `tts` block on
`/v1/stats` with `ready: false` and an `error`, so the page can say why instead of waiting.

**A Pocket TTS file (`pocket-tts-<lang>-q8.gguf`) reads text and clones voices.** It needs no
front-end pack, so the file is its whole set; `/v1/audio/phonemes` answers its chunks with an
empty phoneme string; `speed` other than `1.0` is refused with a `400` (the model has no speed
control); the `tts` block reads `cloning: true` and names the one language the file speaks. Its
voices are the file's bundled clips plus every clip under `--tts-voices-dir` (`tts_voices_dir`
in the TOML), each under its file's stem.

Catalog entries carry their **towers**: a vision-capable row offers its pinned mmproj
(download -> **enable vision** -> restart wires `image_mmproj`), and a **dictation** strip
under the table offers the ASR tower (parakeet v3; wires the `asr` key the same way) -
`POST /catalog/download` takes `{"name", "tower": "vision"}`, `{"name", "tower": "drafter"}` (the gemma-4 assistant drafter sidecar, the accepted reply's id `drafter:<name>` with the sidecar's size) or `{"tower": "asr"}` on the
same one-at-a-time rail. A **speech** strip sits beside it for the text-to-speech set the
`/catalog` document's `tts` list carries: a model on disk that can speak goes straight to
**enable speech**, which wires the `tts` key (a Pocket file stands alone; a phoneme family
needs the packs its row names in `packs` beside it - the English pair for an English voice, the
Russian pack for a Russian one); otherwise the ladder's next model - the smallest on disk, else
the smallest whose row names packs - is offered its absent packs first, then one model -
`{"tower": "tts", "file": <file>}` pulls one file of that set on the same rail.
Setup-mode
**serve this model** wires any tower already on disk automatically. Each row also wears a
**fit badge** (fits gpu / fits / tight / too big) from
the box facts the `/catalog` document carries (`box.ram_gb`, and the armed tier's weight
budget as `box.vram_mb`); the advertised working set is a hint, not a load gate.

Several models serve LIVE from one process via a `[[models]]` roster instead of the flat `model`
key - requests route on their `"model"` field (absent -> the default entry). Execution is
serialized (one scheduler steps at a time), switches are fast, and every cache level survives a
switch: host weights stay mmap'd, each slot keeps its own KV pool + prefix cache, and ONE model's
GPU state lives in VRAM at a time (the tier drops + re-arms on switch; `backend = "cpu"` slots
never evict the GPU owner, so gpu<->cpu alternation is free). Blank keys inherit the flat defaults;
`backend` is `auto | cpu | gpu` (auto = the engine's decline ladder; `cpu` is the CPU home on every box,
a Metal box's included, for the slot and its vision and audio arms and block drafter, and for an embedding
entry; `gpu` on a start that serves on the CPU home - `gpu = off`, or a box with no GPU - fails the start (exit 2)
naming the entry), and per-entry `ctx`, `quant`,
`kv_dtype`, `streams`, `chunk`, `chunk_idle`, `page_rows`, `prefix`, `extra_cache`,
`extra_checkpoints`, `extra_host`, `checkpoints`, `image_tokens`, `mtp`, `rope_scaling`, `rope_scale`,
`yarn_orig_ctx` override per model:

```toml
[[models]]
name = "qwen"      # route id (default: the file's basename)
path = "D:/models/Qwen3.6-35B-A3B-Q8_0.gguf"
default = true

[[models]]
name = "smol"
path = "D:/models/SmolLM2-135M-Instruct-Q8_0.gguf"
backend = "cpu"    # never touches the device - alternating with the GPU slot costs nothing
```

An entry whose GGUF names its pooling (the `<arch>.pooling_type` key - Qwen3-Embedding carries it,
a chat model does not) is an **embedding model**: it loads once, on a worker thread of its own
(its `quant` and `ctx` apply; an unset `ctx` keeps the file's trained context capped at 8192
tokens, and an explicit one sets it), never as an engine slot - it serves `/v1/embeddings` alone (see
Embeddings) and is never the default, whether `--model` or `default = true` names it: the boot
logs a warning and the first chat entry is the default; with no chat entry the server serves
`/v1/embeddings` alone.

Chat and completion requests **batch continuously** (`modules/dasLLAMA_LLM/dasllama_llm/dasllama_scheduler.das`): up to `--streams`
generations run concurrently through one `eval_batch` decode step per tick. A prompt prefills
ahead of decode, in `--chunk-idle`-token slices: while a request is on its prompt the running
streams wait, and its reply then decodes in one batch with theirs. `--prefill-decode-steps N` gives
the running streams N decode steps between two slices instead, a slice then `--chunk` tokens while a
stream is running. Requests beyond a slot's streams wait in its queue: 32 requests, or twice the slot's streams (`--streams`, or its `[[models]]` entry's `streams`) when that is more; past it a request is a 503. KV is **paged** by default -
cache memory tracks each stream's actual context, and finished streams donate their pages to a
**prefix cache**, so a repeated prompt prefix (a shared system prompt, the next turn of the same
conversation) attaches instead of re-prefilling - time-to-first-token collapses on warm prompts.
The match is the longest common prefix at any length: a request that repeats an earlier one's
opening and changes a word reuses every token before the word (`usage.prompt_tokens_details.cached_tokens`
says how many). A request sent with `cache_prompt: false` takes no part in the cache - it attaches nothing and
leaves nothing - which is what a benchmark of the model's own prefill sends. A recurrent model (the Qwen3.5/3.6/3.8 hybrids) has a state at one position only, so its
cache holds whole checkpoints instead of pages: every request leaves one at its opening's shared head (the system
text ahead of a Hermes tool block, the tool block ahead of a Qwen3.5/3.6 system text), one at the opening every
request on its system prompt and tool set shares, one where its last message starts (the history the requests of
a conversation share), one at its last message's close, ahead of the generation prompt (so the same prompt asked
again and the conversation's follow-up attach everything up to it, whatever the replayed assistant turn renders -
a thinking-off turn's generation prompt opens a think block the replay does not), and one at its finished turn,
within `--prefix-state-mb` (a quarter of RAM unless set - in a container, of its memory limit
where that is lower - per served slot) and at most `--prefix-states` of them, a
conversation's own stops (its last message's start, its last message's close, its finished turn) dropped before
shared openings, and a prompt attaches the deepest one that is its exact prefix - the shared system block for a new
conversation, the whole earlier exchange for the next turn. A slot whose streams keep their caches on the card
(device-home, the Vulkan whole-model driver) keeps the same cache in host RAM behind them, under the same two flags:
the card holds one finished stream and a few checkpoints a stream slot, so every checkpoint and finished turn is also
copied down, and a request whose opening the card no longer holds takes it back up into its region - milliseconds over
the bus where the prefill would take seconds. `DASLLAMA_DEVICE_POOL=0` keeps the card's copies alone.
Clients whose connection drops mid-generation are evicted within a tick. Audio uploads queue to
long-lived `new_thread` ASR workers and do not block chat generation; `--asr-workers 2` permits two
transcriptions at once. Each worker owns its model/context and reuses language-specific session
scratch, so memory settles at the workers' high-water mark. OpenAI is stateless - the client
resends the full transcript each turn.

**Three kinds of thread serve a request.** The HTTP front owns the sockets and every response
writer and runs no handler: a request crosses to its owner as a message, and the owner's replies
come back as writes addressed by a wire id. The engine - the context that loaded the models -
owns the slots and schedulers and runs every chat, model and config handler. The speech thread,
started when an ASR or TTS model is configured, owns the transcription and synthesis routes and
their model workers; it answers through the front. A handler that holds the engine (a
model load, a long embeddings forward on a chat model) therefore holds no speech request, and the status routes
(`/v1/models`, `/v1/stats`, `/v1/streams`) wait 50 ms on the engine, then the front serves the
engine's last answer for the path under an `X-Dasllama-Stale-Ms` header. The engine
reads the speech state off snapshots the speech thread publishes, and asks for a current one
before each status answer.

The main server context configures the shared job queue. ASR, TTS and media worker contexts
enable their own fork-context pools before loading or evaluating a model: that setting is
context-local, not inherited from the main context. Worker setup preserves the shared queue's
team/FIFO policy and applies only the worker's selected team-dispatch participation, decided once
at start: under `hybrid` the ASR workers join the team when every loaded LLM slot decodes on a GPU.

### The catalog head pin {#catalog-head-pin}

A trunk whose catalog row names a split NextN head under `serve_drafter` loads with that head
pinned. The adjacency rule - a head beside the trunk, named after it - cannot find a head kept
elsewhere; Flash-Next keeps its head in the `MTP/` folder beside its quant folders. The head path
is the models root the trunk path carries (the trunk path less the row's own `file`) joined with
the row's `serve_drafter` name. No pin is set when a pin already stands, when `DASLLAMA_MTP_HEAD`
is set, when the head file is missing, or when the file is an assistant drafter, which attaches
beside the trunk after the load instead. `pin_catalog_head` returns true when it set the pin, and
the caller clears it with `unpin_catalog_head` once that slot's model has loaded.

## Supervised deployment

The server runs under the shared watchdog in `utils/watchdog/`, in the release bundle and in a
JIT deployment alike. The watchdog needs no arguments: in the bundle it finds the baked exe
beside it (`discover_program` picks the server, not the CLI beside it), in a
JIT deployment `main.das` beside `bin/Release/daslang.exe`, and `watchdog.json` pins the name,
puts its log, pid file and crash bundles under `~/.dasllama/logs` (`state_dir`), turns the tray
on and names `tray.ico` as its mark. A JIT deployment on Windows:

```powershell
Set-Location E:/dasllama-server

# Run once from an elevated PowerShell. Installs an app-specific WER normal-minidump policy;
# it does not dump the model weights/private heap.
.\watchdog.exe --install-local-dumps

# Day-to-day launch, no elevation. dasllama-server.toml is auto-loaded from this directory.
$env:DAS_JOBQUE_THREADS = "16"
.\watchdog.exe --require-dumps
```

From the source tree the watchdog does not sit beside the script, so pass `--cwd`:

```powershell
bin/Release/watchdog.exe --cwd utils/dasllama-server --jit-stack
```

The first JIT start on an untuned box writes the tune sidecar and exits with code 3; the watchdog
recognizes that bootstrap exit and relaunches. That cold path - DLL cache miss, codegen, tuning every kernel family, model load - takes minutes, so the watchdog logs ranked startup stages
(`jit_codegen` -> `jit_linked` -> `tuning` -> `model_load` -> `ready`) with the elapsed time of
each, and reports health only on transition plus a heartbeat.

It writes rotating JSON-line logs and polls `/v1/models`
(use `--health-url`/`--shutdown-url` for a non-default port). `--jit-stack` records every generated
daslang call in the logical stack; Windows JIT links also retain a compact `.map` beside the
`.dll/.o`. After a crash it waits for the WER minidump, copies it with the matching JIT artifacts,
tune manifest, metadata and log into `logs/crashes/`, shows a Windows notification, and restarts
with bounded exponential backoff. The ten newest bundles are retained.

Full watchdog reference - config keys, discovery rules, the log: `utils/watchdog/README.md`.

## Deploying (daspkg release)

`daspkg release --root utils/dasllama-server --out <dir>` bakes the server into a standalone
bundle: the exe, the shared modules and runtime libraries it needs, `watchdog` beside it,
`dasllama-cli` (the `release_program` companion, baked under the same class and sharing the
bundle's libraries), `watchdog.json`, `control.html`, `tray.ico`, the Silero VAD weights
(`modules/dasLLAMA/models/silero_vad.bin`, which a long GigaAM clip splits at), and `licenses/` -
the daslang license and every third-party notice the SDK installs for the runtime, the shipped
modules and the engine's ported works, under the SDK's names. Plain `release` tunes the kernels on the build
box and ships that box's sidecar - the bundle for a machine you own. `release --fat x86-avx2`
(`arm-neon` on arm64) is what the public download is built from: no mint, no sidecar, one
clone of every kernel per shipped class profile, the runtime section minted at the first start
on whatever box runs it (the Metal twin kernels race where a Metal device exists; elsewhere it
records the knob defaults). The `.das_package` names the launcher: on macOS the `.app` opens the
watchdog, so a double click supervises. The exchange levers on the control page - apply a
sidecar, share, re-tune - refuse on a fat release, which has no tune of its own.

The bundle also carries what `dasllama-cli server-bench` reads by default - the model bench's
config (`utils/serverbench/model_bench.json`) and its corpus
(`modules/dasLLAMA/benchmarks/data/python_context.txt`) - at those paths under the executable's
folder.

A JIT deployment instead stages the toolchain - `bin/Release/daslang.exe` plus the runtime DLLs
and shared modules, the server sources at their repo path (`utils/dasllama-server/`, with
`utils/common/` beside it, so the relative requires resolve), the benches of `utils/serverbench/`,
and `watchdog.exe` at the root with
a `watchdog.json` whose `cwd` points at the server - into the target directory (`deploy-jit.ps1`
does it on Windows); keep the server's `main.tune.json`, the box's tuned kernels, across upgrades. Either way, stop a running server first - Windows locks the
DLLs; the config and the bundle's tune state live in `~/.dasllama` and survive the upgrade.

## Endpoints {#endpoints}

| Method | Path | Notes |
|---|---|---|
| `GET`  | `/` | Control page: live stats + charts, models panel (per-slot cards with state/GPU badges, prefix hit rate, switch telemetry, activate buttons; VRAM bar + switch strip), stream swimlane + live text cards, prefix-cache table, a chat panel (all sampling knobs, `<think>` inline, mic input - dictation under `--asr`, else the clip attaches to the next message when the slot serves native audio; under `--tts` every answer wears a speaker button that reads its content half back on the studio's voice, split at sentence boundaries into pieces the speech route accepts), a speech studio (type a line, hear it, and read the front end's normalized text and per-chunk phonemes under the waveform), config editor with the `[[models]]` roster table + save/restart, GC + drain buttons. Serves `control.html` from beside the server sources - polls `/v1/stats` + `/v1/streams` at 1 Hz |
| `GET`  | `/v1/models` | Lists every served slot, every TTS model under its id, every translation model and every embedding model whose worker loaded it under its id, and the ASR models: the default one as `<default slot>-asr` beside an LLM, and each under its own id when several serve or no LLM does - requests route on these ids via their `"model"` field |
| `POST` | `/v1/models/activate` | `{"model": name}` loopback-only admin warm-switch: make `name` the DEFAULT + stepped slot (model-less page requests follow) and move the GPU tier to it now (instead of waiting for the owner to drain). `409` while any work is live, `404` on an unknown name; `200` reports `switch_ms` + `backend_effective` |
| `POST` | `/v1/models/load` | `{"path", "id"?, "backend"?: "auto"\|"cpu", "quant"?, "ctx"?, "image_mmproj"?, "audio_mmproj"?, "activate"?: true}` loopback-only live load: a downloaded GGUF joins as a NEW serving slot with no restart and no JIT recompile (the load blocks the tick for its duration; a prepared `.dlim` image loads in well under a second). `"auto"` follows the boot GPU policy - same want + `--ctx` clamp every boot load got, the current owner's VRAM state drops first (boot-order semantics) and re-arms if the load fails or is refused; a GPU slot whose streams cannot all live on the card - a projector armed on it, self-speculation off the card, fewer regions than streams - is refused with `400` naming the reason (`slot_device_kv_why`), the slot unwound; `"ctx"` in the body replaces the boot `--ctx`, and is asked whole the same way. An `image_mmproj` arms vision (and audio, when the file carries an audio tower too), an `audio_mmproj` arms audio alone, each with a media-worker bounce - a bad mmproj degrades to text-only with the reason in `tower_note`, and a load panic (corrupt GGUF, refused KV geometry) answers `400` with the slot unwound. `409` on a live stream set, a taken id, or a GGUF another slot already serves (one slot per file) |
| `POST` | `/v1/models/unload` | `{"model": name}` loopback-only: free the slot's weights, KV pool, and (for the GPU owner) VRAM. The DEFAULT slot refuses (`400`) - activate another model first - which also keeps the last model serving. `409` while any work is live |
| `POST` | `/v1/chat/completions` | Chat; `stream: true` -> SSE, else buffered; the request's `stop` (a string or up to 8) ends the reply where a stop begins, `finish_reason: "stop"`; a silent stream gets an empty delta every 10 s; OpenAI function calling (`tools`; a stream sends its text as it comes and the parsed calls at the finish - Tool calling below); `response_format` / a forced `tool_choice` sample the reply through a grammar (Structured output below: a malformed field, an undeclared forced tool, a forced `tool_choice` on a call shape the grammar builder does not write, a schema past the engine's caps or one `strict` cannot serve is a `400`; a `reasoning_effort` other than none, minimal, low, medium, high is a `400` too; `thinking_budget` (a non-negative integer, 0 = none) is the reasoning tokens a thinking reply may spend before the server closes its span for it and the answer begins - the family's own close marker, so `reasoning_content` ends where the budget fell and `content` carries the answer; a negative or non-integer value is a `400`; `finish_reason: "constraint"` ends a reply the grammar cannot continue); `stop` (a string or a list of up to 8) ends the reply where its text begins, `finish_reason: "stop"`, the stop text never emitted - an entry that is one token (a special such as `</think>`) is a stop token, every other a text the scheduler scans the reply for, holding back what could still begin one; a streaming reply silent for 10 s gets an empty `delta` (its framing's) so a client's no-bytes timeout survives a long prefill; `image_url` content parts under `--image-mmproj`; `input_audio` content parts under `--audio-mmproj`, or when the image mmproj carries the audio tower (any user message may carry images and clips, up to 16 parts a request - each splices into the serving slot's prefill where the part sits among its message's text parts, so continuous batching covers audio too; a part is encoded and prefilled once: a continued chat, or the same request again, attaches its span off the prefix cache and never reaches the tower). A known part goes to the scheduler with no rows only where the prefix cache holds its span when the request is submitted; a span the cache drops before the stream's admission makes the server encode every part of the request and submit it again, once, and where that retry cannot be made the reply finishes with `finish_reason` `"media_lost"`. A stream sent with `stream_options: {"include_usage": true}` ends, before `[DONE]`, on one chunk with an empty `choices` list: `usage` (`prompt_tokens`, `completion_tokens`, `total_tokens`, and `prompt_tokens_details.cached_tokens` - the prompt tokens the prefix cache attached) and `timings` (`ttft_ms`, the scheduler's admit-to-first-token wall; `gen_ms`, first token to finish; `encode_ms`, what the turn's pictures and clips took their encoder, on a turn that encoded any; `draft_n`, the tokens the turn's speculative rounds drafted, on a turn that drafted any; `draft_n_accepted`, the drafted tokens the verify accepted, where it accepted any - llama.cpp-server's two names); a stream that does not ask carries no such chunk. `cache_prompt: false` (llama.cpp-server's field; default `true`) keeps the request out of the prefix cache: its turn attaches no cached prefix (`cached_tokens` is 0), its prefill stops at no checkpoint, and it leaves no pages or checkpoint behind; a `503` once the slot's queue is full: 32 waiting requests, or twice the slot's streams when that is more; a `503` naming why (an error event on a stream) when the slot's GPU cannot serve the request - its switch-in armed no whole-model driver, it waited for the card past five minutes, or the driver names a reason for the request's next engine call (A slot's GPU marks below) |
| `POST` | `/v1/completions` | Raw completion; `stream: true` -> SSE, else buffered; the request's `stop` (a string or up to 8) cuts the text where a stop begins and ends it `finish_reason: "stop"`; a silent stream gets an empty chunk every 10 s; the same `stream_options.include_usage` closing chunk and the same `cache_prompt` as the chat route; a `503` once the slot's queue is full: 32 waiting requests, or twice the slot's streams when that is more; a `503` naming why (an error event on a stream) when the slot's GPU cannot serve the request - its switch-in armed no whole-model driver, it waited for the card past five minutes, or the driver names a reason for the request's next engine call (A slot's GPU marks below) |
| `POST` | `/v1/embeddings` | L2-normalized sentence embeddings, pooled the way the model's `pooling_type` asks (last token for Qwen3-Embedding, mean for a chat model); `pooling` overrides, `dimensions` cuts and renormalizes. An embedding model (its GGUF names its pooling) answers from its own worker thread, off the engine loop - a chat stream decodes on meanwhile - with up to 32 requests queued (then `503`); a chat model named here answers on the engine, in-handler, and one a family serves (`--family`, a dense Qwen3.5 served alone included) is a `400`. `503` while draining for shutdown; `400` for a bad `input`, `pooling` or `dimensions` and for an input past the model's context; `404` for a model nothing loaded. A request naming no `model` goes to the default chat model, or to the first embedding model on a server with no chat model. `503` also on a chat model whose trimmed image has no CPU planes while every device region holds a live stream (the forward needs a free region); `500` when the embedding worker panics on the request |
| `POST` | `/tokenize` | The tokens of `content`, with no chat template around it: `{tokens: [ids]}`; `add_special: true` puts the BOS the vocabulary asks for ahead |
| `POST` | `/detokenize` | The text of `tokens`, control tokens spelled out: `{content}`; `400` on an id the vocabulary does not hold |
| `POST` | `/apply-template` | The prompt a chat request renders to, and nothing run: takes the body of `/v1/chat/completions`, replies `{prompt, tokens}`. Text parts only |
| `POST` | `/v1/audio/transcriptions` | Speech->text (multipart upload; needs `--asr`). One ASR model takes every request, whatever `model` says; with several, `model` names one by its id (none, or the `<default slot>-asr` id `/v1/models` lists: the first; any other name: `404`); `language` defaults to English, to detection on a model that only detects, and to its own language on a one-language model; a GigaAM v4 model takes `ru`, `en` or `auto`, its default, conditions on none and reports the code named; a GigaAM-Multilingual-v2 model encodes under the code `language` names, one of those its caps list, or `auto`, its default, which conditions on no language - any other code fails the request naming them. `response_format=verbose_json` adds timed segments |
| `POST` | `/v1/audio/translations` | Speech->English text (needs `--asr`); `model` and `language` are read as the transcription route reads them, the `404` included; a model whose caps declare no translation is a `400`. An optional `target` form field (needs `--translate`) transcribes instead and routes the transcript through the translation model for (`language`, `target`) - `language` is the source, or, absent, the language the ASR model heard - answering in the same `response_format` shapes: `json` and `text` carry the translation, `verbose_json` keeps the segments' timing with each segment's text translated and the whole translation in `text` (`task`: `translate`). Errors with `target`: before the audio is heard, a `400` naming the pair when `language` is given and no loaded translation model serves it, or naming the target when `language` is absent and no loaded model writes it; after the transcript, a `400` when `language` is absent and the ASR model reported none, or the language it heard has no served pair into `target`; a `503` while the translation queue (32) is full; a `500` when the ASR model's verbose transcript does not parse or the translation worker panics (the panic's text as the message). The caps check above does not apply |
| `POST` | `/translate` | LibreTranslate's route (needs `--translate`): a JSON or form body `{q, source, target, format?, api_key?}` - `q` a string or an array of strings -> `{"translatedText": "..."}`, or an array of translations for an array. Each input is split into sentences (a `.`, `!` or `?` followed by a space ends one, so does a newline) and translated a sentence at a time, the separators kept. The pair goes to the first loaded model that serves it. Errors are LibreTranslate's `{"error": "..."}`: `400` for a missing `q` (an array `q` holding a non-string reads as missing), `source` or `target`, a `format` other than `text`, `source: "auto"` (no language detection here), an unserved pair, or input past 20000 characters; `400` for a body that is neither a JSON object nor a form; `503` while no translation model is loaded, the queue (32) is full, or the server drains; `500` when the translation worker panics (the panic's text as the error). A urlencoded form's repeated `q` (`q=a&q=b`) is an array; a multipart form carries one value a field. `api_key` is ignored |
| `GET`  | `/languages` | LibreTranslate's language list over every loaded translation model: `[{"code", "name", "targets": [...]}]`, codes sorted; a Bergamot student lists its source with its one target, a translation LLM every language with every other. `name` is the language's English name where the translation facade knows it (a translation LLM's 46), else the code. `[]` with none loaded |
| `POST` | `/v1/audio/speech` | Text->speech (needs `--tts`): `{"model"?, "input", "voice"?, "speed"?, "response_format"?: "wav" \| "pcm"}` - the OpenAI shape; `model` names the TTS model (none: the first; an id no model serves: `404` naming the served ids); `wav` (default) is 16-bit PCM at the model's rate, `pcm` the raw samples; the compressed formats answer `400` (no encoder here), and so does a model served from a directory - a front end with no voice. One synthesis at a time on each TTS model's worker (its kernels run inline under `hybrid`), 16 queued across the models |
| `POST` | `/v1/audio/phonemes` | The front end alone (needs `--tts`): `{"model"?, "input", "voice"?, "language"?}` -> `{"normalized", "lang", "chunks": [{"text", "marked", "phonemes"}]}` - the normalizer's spoken form of the text, the dialect the voice speaks (`lang`), then one row per chunk a synthesis of it would take, each carrying that chunk beside its phoneme string in that dialect. `marked` is the chunk with `+` before every stressed vowel (`В з+амке тр+и б+ашни.`) - a Russian voice's stress as its phonemizer reads it, the stress-context model's reading where its file sits beside the voice; empty for a language whose front end marks no text. `language` names the dialect outright, over the voice's (a code the front end does not read is a `400`). With `--tts <directory>` the server loads the front end alone, with no voice - the packs the directory holds, and `tts_ctx_ru.gguf` where it sits there: this route answers as it does beside a voice (told no `language`, a front end of several languages reads Russian where the text holds a Cyrillic letter, else the first language it lists), `/v1/audio/speech` answers `400`, and the marked text can feed another server's synthesis. A model whose front end phonemizes ONE language reads every voice name in it - an alias, or a name it does not carry, since there is no other answer to give; a model that phonemizes several requires a voice from its `caps` and refuses an unservable one with the speech route's own 400. `model` is read the way the speech route reads it: it names the TTS model that answers, none takes the first, and an id no model serves is a `404`. Answered by the TTS worker on the same queue as a synthesis (the same 4096-CHARACTER cap - codepoints, not bytes - and the same 503 when no speech model is served), so the speech studio can show what the model will actually say |
| `POST` | `/vad` | Silero speech spans over an uploaded clip (the control page's waveform overlay; in-handler, <=120 s, reads `silero_vad.bin`, which the source tree, the SDK and the release bundle carry; 501 naming the path where that file is missing from `modules/dasLLAMA/models/` under the daslang root - in a release bundle, under the executable's folder) |
| `GET`  | `/catalog` | The curated model list with local presence (a gemma-4 entry with an assistant drafter sidecar carries `drafter_file`/`drafter_bytes`/`drafter_present`), the `asr` tower row, the `tts` list (the front-end packs the speech route loads, then every served speech GGUF, each `file`/`bytes`/`pack`/`present`/`path`/`needs_packs`/`packs` - on a model, `packs` names the front-end packs the file on disk reads, as the engine decides them from its metadata (`tts_g2p.bin` + `tts_postag.bin` for an English voice, `tts_g2p_ru.bin` for a Russian one, none for Pocket), and `needs_packs` says whether it names any; until the file is here `packs` is the `serve_packs` the model's row in `model_specs.das` states (a test holds it equal to the engine's answer for every file on the box) and `needs_packs` is true; on a pack, empty and false), the `box` memory facts + the download state machine (`idle | downloading | verifying | done | failed`, byte progress) |
| `POST` | `/catalog/download` | `{"name": <entry>}` - start one catalog download; `{"name", "tower": "vision"}` / `{"name", "tower": "drafter"}` (the assistant drafter sidecar; the accepted reply's id is `drafter:<name>`) / `{"tower": "asr"}` pull a tower, `{"tower": "tts", "file": <file>}` one file of the speech set (409 while one runs or the file exists; sha-verified, never waived) |
| `POST` | `/bake` | `{"model"?: name}` loopback-only: bake the slot's prepared `.dlim` image by spawning `dasllama-convert` (empty body bakes the default slot; 409 while a bake runs or streams are active; the dlim GC of never-loadable images runs on completion) |
| `GET`  | `/bake` | Bake state (`idle | running | done | failed`), the slot it runs for, log lines, the result JSON |
| `GET`  | `/v1/images` | Per-slot prepared-image inventory: source GGUF path, the flavor THIS process mapped (planar/vulkan/metal, or raw gguf), the trimmed flag, and each on-disk `.dlim`'s info - plus the slot name a bake is currently running for |
| `GET`  | `/v1/stats` | Scheduler counters (`gen_tokens`, `prefill_tokens`, TTFT last/avg, ...) plus `model`/`active_model`/`ctx`/`uptime_s`/`draining` identity fields, memory footprint (`weights_bytes`, `kv_bytes`, das heaps, `gpu_vram_bytes`/`gpu_budget_bytes`), `gpu_cpu_passes` (the calls the armed GPU path did not serve since the model armed, each failed by name, `{reason, words, count}` per reason that fired - `words` is the reason as the control page prints it; empty means the device served every call), a `hardware` line (CPU * lanes * GPU), `tune` (the kernels' tune state: `fat` | `tuned` | `untuned (N of M on fallback)` | `none`) and `exec` (`exe-native` | `jit` | `interpreted`) - both absent while no chat model is loaded -, `asr_workers`, `asr_ready`, `asr_active`, `asr_pending`, an `asr` block present while an ASR model is configured (`models[]`: each model's `id`, `workers`, `ready` and `decoder` - `metal` or `vulkan` where its workers serve on that device, `cpu` elsewhere, empty until a worker answered), speech counters (`tts_done_jobs` - syntheses served since boot, `tts_audio_s` - the speech seconds they carried), a `tts` block present ONLY while a speech model is configured - and still there when its worker could not load it; it describes the default TTS model (the first that loaded, else the first that failed), and carries `models` - the ids of every loaded TTS model - only when several serve (`id`, `ready`, `pending`, `done_jobs`, `audio_s`, `voices[]` and `sample_rate` as the loaded model declares them, `cloning` (the model takes a voice from a clip), `speed` (a `speed` other than 1.0 is honoured; false for a Pocket model, which refuses one) and `lang` (the first language it declares), the `lane` its worker pinned or, before there is an answer, the one the boot asked for, and `error` - the loader's reason, present only when the configured model failed to load, which the control page's offer card reads instead of claiming the model is still on its way) - the control page's speech studio gates on `ready`, a `translate` block present ONLY while a translation model is configured (`pending`, `done_jobs` - translations answered since boot, and `models[]`: each model's `id`, `ready`, `kind` - `marian` or `llm`, `source` and `target` - a Bergamot student's pair, empty for an LLM, `languages` - how many it knows, and `error` - the loader's reason, present only when its worker failed to load it), an `embed` block present ONLY while an embedding model is configured (`pending`, `done_jobs` - embeddings requests its workers answered `200` since boot, and `models[]`: each model's `id`, `ready`, `dim` - its hidden width, `ctx` - its context, `backend` - `gpu:resident` where the worker's own device tier serves the model whole, `cpu` otherwise (empty until the worker loaded it), `device_prefills` - the prompt windows the worker's device has prefilled since it loaded, `cpu_passes` - the calls its device did not serve since then, every reason summed, and `error` - the loader's reason, present only when its worker failed to load it; an embedding model is never in `models[]` below), media counters (`media_pending`, `media_rows`, `mrope_streams` - streams whose media rode the qwen mrope grid walk), and `models[]` - one entry per slot: `file` (source GGUF base name - the page's serve-live gate), `is_active`, `holds_gpu`, requested `backend` vs `backend_effective` (`gpu:resident` where a discrete home serves the whole model, else `cpu` - a Metal slot's too, whose `served` names Metal), `served` (how the slot is served, in plain words: where the weights sit and where the streams' caches do - the control page prints it on the model card), `served_note` (why it is not served better: the whole-model driver's decline with its remedy, or the reason the load refuses its streams - a tower, self-speculation off the card, fewer K/V regions than streams; empty when nothing holds the slot back), `device_kv` (every stream's K/V cache lives on the GPU, a region each), `vision` and `audio` (the towers that slot actually loaded - the catalog row's chip reads them, and `audio` is what tells the chat mic to attach a clip instead of transcribing it), per-slot cache counters, `last_used_s`, switch count/avg ms |
| `GET`  | `/v1/streams` | Per-stream poll surface: `model` (the slot it runs on), state (`queued`/`prefilling`/`decoding`/`finished`), token counts, TTFT, and capped text tails (prompt head + generated tail); finished streams linger ~10 s flagged `finished`. Plus `cache`: the prefix-cache donation chains (tokens, live pages, hits, age, preview) and `asr`: recent ASR jobs (`model` - the id of the ASR model that took the job, empty once its client has gone - state, audio s, wall ms, RTF) |
| `GET`  | `/config` | Effective config with per-key source (`default`/`cli`/`toml`) - one entry per row of the flags table above (`prefix_states` answers `-1` when unset: the per-slot count from the byte budget, 256 to 1024), `tts` (the speech model path), `tts_lane` (`q8` | `f32`) and `tts_voices_dir` (the clip directory a cloning model reads) and `translate` (the translation models, comma-separated) included - plus the `[[models]]` roster (an entry answers `mtp`, `extra_host` and the rope keys only where it sets them), the speech rosters `asr_models` (`id`, `path`, `mmproj`, `workers` an entry) and `tts_models` (`id`, `path`, `lane`, `voices_dir`) - one entry for a one-path `asr` / `tts` key, one a repeated `--asr` / `--tts` flag, one a `[[asr]]` / `[[tts]]` table - model files beside the served one, active rail (gguf vs prepared `.dlim`), GPU tier status (`supported` + `reason` when the loaded model can't ride it). `chunk_idle` answers raw: 0 when unset, meaning the serving backend's default (2048 on Metal, 512 elsewhere) |
| `POST` | `/config` | Validate a `{key: value}` JSON body (`asr` and `tts` each a path, or an array of entries with the `[[asr]]` / `[[tts]]` table keys) and write it as an **authoritative** TOML (`authoritative = true`) to the config path (or `~/.dasllama/dasllama-server.toml` on a config-less start). Applies on the next restart |
| `POST` | `/restart` | Drain like `/shutdown`, then exit with code **4** - the watchdog relaunches, picking up the saved config (3 stays the tune-restart code) |
| `GET`  | `/exchange` | The sidecar-exchange surface: policy (url/accept/submit/configured), the consent state (`consent`: accepted/declined/empty, `consent_notice`: the first-contact text), + the current tune sidecar's identity and share state (sha, origin, box/applied_box, version gate, shared-yet) |
| `GET`  | `/exchange/matches` | Live lookup of this box against the exchange (a network call - seconds; the control page requests it explicitly) |
| `POST` | `/exchange/apply` | `{"sha": ...}`: download + validate (content sha, schema, `DASLLAMA_RELEASE`) + adopt that sidecar, then drain and exit **4** so the relaunch stamps its winners |
| `POST` | `/exchange/submit` | Privacy-strip and submit this box's own tune to the exchange (refuses exchange-sourced or foreign-box sidecars) |
| `POST` | `/exchange/retune` | Arm a local re-tune: removes the sidecar, skips the exchange once, restarts - the next boot races this box (~12 min, quiet machine) |
| `POST` | `/exchange/consent` | `{"accept": true\|false}`: record the first-contact choice; replies `{ok, accepted, restarting?}`. Accept on an untuned/stale box drains and exits **4** so the relaunch runs the lookup |
| `POST` | `/gc` | Schedule a validated collection at the next lifecycle safe point; concurrent requests coalesce |
| `POST` | `/cache/drop` | Loopback-only: every slot's prompt cache - the donated pages, a recurrent model's checkpoints and the finished turns parked in GPU regions - is let go, so the next request prefills cold while the model stays loaded; replies `{ok, pages_dropped, checkpoints_dropped, parked_dropped}`; 409 while streams are live. A bench that replays the same requests on one server starts each phase here |
| `POST` | `/slots/{id}?action=save\|restore\|erase` | Loopback-only: a slot is a served model by its index in `GET /v1/models`. `save` with `{"filename": "<name>"}` writes the context the slot's last finished request left (prompt, reply, the turn's close: token ids, K/V rows in the server's codec, a recurrent model's state) under `--slot-save-path`, replies `{id_slot, filename, n_saved, n_written, timings.save_ms}` - the tokens the file holds, its bytes, the milliseconds the write took; `restore` reads one back into the slot's prompt cache, so the next request opening with those tokens prefills only what follows, replies `{id_slot, filename, n_restored, n_read, timings.restore_ms}` - the tokens taken, the bytes read, the milliseconds; `erase` drops the slot's prompt cache, replies `{id_slot, n_erased}` - the tokens of the context the slot held. 501 with no `--slot-save-path`; 409 while a stream, an upload or an embedding request is in flight; 400, the reason in the body, for an action or a slot the route does not take, a body that is not JSON, a file name with a folder part, and a context that does not save or restore (a file of another model - its geometry or its weights' mark - or another K/V codec, a longer context than the server's, a cut file, no finished request). A file that refuses leaves the slot's cache as it stood. A restored context carries the recording build's rounding: it is for timing what follows a long context |
| `POST` | `/shutdown` | Stop admitting new LLM/ASR work, drain accepted work, then exit |

Config precedence: `defaults < config TOML < explicit CLI flags` - unless the TOML carries
`authoritative = true` (what the control page saves), which flips the top: `defaults < CLI <
authoritative TOML`.

### The sidecar exchange {#exchange-policy}

Closed by default: the three config-only keys `exchange_accept` (`verified | any | off`, default
`off`), `exchange_submit` (`ask | always | never`, default `never`) and `exchange_url` are the
only way in, and every `/exchange*` route resolves them from `g_config_save_path`, the path a
`POST /config` writes, whether or not that file exists yet. The client is built only with dasLLVM:
a build without it registers none of it and every `/exchange*` route answers 404, and a fat
release refuses the levers (its kernels are the shipped class clones).

### The gpu key {#gpu-key}

The `gpu` key (`auto | off | metal | metal-required | vulkan | cuda`) is the first-class
backend selector, and **defaults-first: unset (with no legacy `--metal` flag) behaves as
`auto`** - the boot probes the box and serves on the best detected backend (the Metal rails
where the box has them; else the home `DASLLAMA_CUDA=1` spells where its device answers; else
the Vulkan home when a Vulkan device answers - the fully served home, preferred while the CUDA home
is still growing into every form; else the CUDA home; else the CPU), logging
one `gpu backend auto-detected:` line; `gpu = off` is the explicit opt-out: with it, or on a box with no
GPU, everything the server loads - every slot with its vision and audio arms and its block drafter, and the
ASR, TTS, translation and embedding models on their worker threads - loads and serves on the CPU home, and
no carrier runs on a GPU the box has. A legacy `metal` key with no `gpu` key leaves the environment to decide, as
it always did. An explicit
`DASLLAMA_GPU=0` in the environment keeps its meaning - auto-detection never out-votes it
(the env master only overrides the `auto_tier` field of an explicit want, so the pick
resolves to `off` before any want is constructed). `vulkan` and `cuda` name the discrete HOME the
whole-model driver runs on, and this key is the one switch that picks it: the boot moves the engine's
tier onto that home (`set_gpu_home`) before any load, and `DASLLAMA_CUDA=1` is only the environment's
spelling of the same choice (what `auto` honors). A home this build does not carry, or one the
environment's `DASLLAMA_GPU` already armed the tier away from, fails the boot by name, as does a
home whose tier does not arm - a GPU ask never serves another home or the CPU. Every rule below - the region a stream, the context asked whole, the
want, the control page's rail toggles - applies to both homes alike. A model the
armed home cannot serve fails its load, naming the reason. `gpu = vulkan` asks for the **whole-model resident driver** first - a
model that fits the card serves entirely from VRAM, and so do its streams: the driver holds a
K/V region per stream (`streams`), a request's cache lives only there, the prompt prefills on
the device a window at a time, the streams decode in one batched step, and a conversation's
next turn picks up its earlier turns' rows from the region they were left in. A stream's
context is a region's. An explicit context - `ctx`, `--ctx`, or a load body's `ctx` - is asked
whole: the driver holds it for every stream or the load fails naming the room, never
shortening it - except a Metal model served from its image alone, whose context is cut to the rows
of K/V the device's largest buffer holds, since it has no CPU rail to fall to. With none, the region holds the model's own context or what the card's room divided
by the stream count allows, and the load log says why. A request that fills the region ends with a
`length` stop. `/v1/stats` counts every call the device did
not serve (`gpu_cpu_passes`); a slot served this way keeps it empty. The control page's
model card says which of these a slot got (`served`), why it got less when it did
(`served_note`), and the passes by reason once any fired. A recurrent (deltanet) model is served the
same way, its recurrent state kept in the stream's region beside its rows; a recurrent model with
hyper-connections (Qwen3.8-Flash-Next) differs in two ways: a prompt prefills in one piece, and a next
turn re-prefills its whole transcript. A GPU slot whose streams cannot all live on the card - a vision or audio tower armed on it, a
self-speculative slot where any seat of the round (the draft head, its verify, a rejected
round's rollback) is off the card, fewer regions than streams - is refused, naming the reason:
the start fails, a runtime load answers `400`. The want that asks for the driver
rides `auto_tier` (`vulkan_serving_want`). A MoE whose expert stacks do not all fit the card holds
its first routed layers' experts on the host and the card the rest; a model whose plan fits in no
form fails its load naming the room. `gpu_stream` is `0` = auto by default; a positive value pins
it exactly, and `gpu_vram_mb` overrides the device's VRAM budget. The `DASLLAMA_GPU_*` env vars still override everything (they remain the A/B levers), and
`DASLLAMA_GPU=1` requests the same auto shape without a config file.

### Chat

```sh
curl http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{
  "messages": [{"role": "user", "content": "Say hello in one word."}],
  "max_tokens": 16, "stream": false, "truncation": "auto"
}'
```

### A slot's GPU marks {#slot-gpu-marks}

One GPU device tier serves every slot's model, and its per-model state - a slot's marks - holds
one model's at a time; `install_slot_marks` swaps a slot's marks in before that slot steps. Code
that reads the installed state reads it under its own model's marks, so the server installs a
slot's marks before it makes that slot's scheduler: the scheduler's block-drafter attach asks the
installed model's resident driver whether the drafter's pass runs on the device, and the answer
is the slot's own only while the slot's marks are the installed ones.

Every GPU slot loads on the discrete home, the card's holder leaving it for the load
(`gpu_slot_load_begin`). A slot that does not hold the card holds its home's image mapped from
disk and nothing on the card - no CPU-layout weight plane; a gguf loaded with image saving off
holds no weight at all and streams onto the card again at its switch-in. The start gives every
GPU slot the card once and then leaves it to the default slot, so a slot whose switch-in cannot
serve fails the start naming it.

A GPU slot steps only while it holds the card. Its work waits while another slot's streams run;
the card moves to it once that slot drains, and its streams resume there from their saved rows.
A re-arm that lands no whole-model driver, or a wait past five minutes, finishes the waiting
streams and requests with an error naming why (`slot_waits_for_card`) - none steps on the host.
A slot with no weight plane on the host whose re-arm landed no driver answers every later
request with the same error and re-arms at its next switch-in, once another slot has held the
card.
A stream the armed driver cannot serve a call for - the scheduler asks ahead of each
(`eval_unserved_why`) - ends the same way, alone: its request gets the error naming why, and
the slot's other streams step on.

### Valid UTF-8 replies {#utf8-replies}

A token piece can end in the middle of a character: a multi-byte character can span tokens, and a
byte-fallback piece carries one raw byte. Every text the model produced, or that the server parsed out
of what it produced, goes out as valid UTF-8, because strict clients abort on an invalid byte. A
streamed reply holds back an incomplete trailing sequence (`utf8_hold_bytes`) and joins it to the next
piece, so a character split across tokens goes out whole in one delta; each delta then passes
`utf8_sanitize` (`daslib/utf8_utils`), which turns a byte no later piece can complete into U+FFFD, and
a stream that ends inside a character sends the held bytes as one last delta through the same
sanitizer and the same reasoning / tool-call splitter, so they go out as U+FFFD on the channel the
stream was in. A buffered reply - chat `content` and `reasoning_content`, completion `text`, a tool
call's `name` and `arguments`, a transcription's `text` and each `verbose_json` segment's - passes
`utf8_sanitize` over its text before it is written as JSON.

### Images

A slot started with `--image-mmproj` accepts the OpenAI content-parts image form. The URL must be
a `data:` URI - the server never fetches a remote URL on its request thread:

```sh
curl http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{
  "messages": [{"role": "user", "content": [
    {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,'"$(base64 < cats.jpg | tr -d '\n')"'"}},
    {"type": "text", "text": "What animals are in this picture?"}
  ]}], "max_tokens": 64
}'
```

The image is decoded on a dedicated vision worker thread - a large upload never stalls the other
streams' decode - and its soft-token rows then prefill between the text around it. The worker makes
those rows too, except for a `--family` model, which makes them on the GPU as it reads the prompt:
the other streams wait that long. Wrapped base64 (GNU `base64`'s 76-column default) decodes fine;
the payload caps at 32 MB of file and 67 MP decoded, each a named 400.

- Any user message may carry images, up to 16 images and clips a request.
- An image's rows stay in the prefix cache as text does: the next turn of a chat goes on behind
  them, and the image, sent again with the chat, is not encoded again.
- A slot with no vision arm answers 400 rather than silently ignoring the picture.
- `usage.prompt_tokens` counts the soft-token rows as positions.

On the control page the chat panel grows an `[#] image` button (shown when `/v1/stats` reports a
vision arm); paste and drag-and-drop work too. The panel defaults to `temperature 0` - it is a
test harness as much as a demo, so a turn someone reports should reproduce - and its `thinking`
box seeds from `/v1/stats`'s `thinking_default`, sending `enable_thinking` only once you touch it
so each family's own default stands otherwise.

### Demo load

`demo_load.das` (a sibling of the server, dogfooding the dashv client) drives varied chat
completions from worker threads - start it, then watch the control page's swimlane fill and the
tok/s stair-step:

```sh
bin/daslang utils/dasllama-server/demo_load.das -- --url http://127.0.0.1:8080   # staged ramp 1 -> 2 -> 4 -> 8
bin/daslang utils/dasllama-server/demo_load.das -- -n 4 -r 10                    # constant 4 workers
```

### Sampling parameters

Both completion routes accept the OpenAI sampling fields plus the llama.cpp-style extensions -
absent fields keep the greedy default (`temperature: 0`):

| Field | Default | Meaning |
|---|---|---|
| `temperature` | 0 | `<= 0` = greedy argmax |
| `top_k` | 0 (off) | keep only the k highest logits |
| `top_p` | 1 (off) | nucleus: keep the smallest probability mass `>= top_p` |
| `min_p` | 0 (off) | drop tokens with probability `< min_p * max_prob` |
| `repeat_penalty` | 1 (off) | multiplicative repetition penalty over the recent window, applied once per unique token (llama.cpp semantics) |
| `presence_penalty` | 0 | flat logit subtraction for every distinct token in the recent window |
| `frequency_penalty` | 0 | per-occurrence logit subtraction (OpenAI semantics) |
| `seed` | 0 (a fresh seed) | non-zero is the stream's RNG seed, and the same request with the same seed reproduces; absent or 0, every request draws a seed of its own, so a sampled reply differs from request to request |

The cutoffs (`top_k` / `top_p` / `min_p`) shape the sampled distribution, so they only take
effect with `temperature > 0` - greedy short-circuits to argmax; the penalties apply in greedy
mode too. E.g. Qwen3.6's instruct-mode card settings: `"temperature": 0.7, "top_p": 0.8,
"presence_penalty": 1.5`.

### Thinking control and `reasoning_content`

A constrained request - a `response_format` that compiles to a grammar, or a forced `tool_choice` -
runs with thinking off whatever `enable_thinking` says: the grammar starts at the reply's first token.
Otherwise `enable_thinking` is tri-state: ABSENT leaves the model template's own default in force
(thinking-capable Qwen3/3.5/3.6, GLM, gemma-4, and gpt-oss templates default on; a bare Qwen
Instruct generation branch such as Qwen3 Instruct-2507 defaults off), and a present bool -
top-level or the llama.cpp spelling
`"chat_template_kwargs": {"enable_thinking": ...}` - overrides it. `false` on a
`<think>`-family appends the template's empty think block so the model answers directly;
`false` on gemma-4 prefills the closed empty thought channel (the instruct opt-out); a gemma-4
that opens its reply with a thought block anyway (the E-series does on a media turn) still
answers, the block coming back as `reasoning_content`, and a channel marker after the answer
ends the turn. A no-op for models whose vocab has no think tokens. gpt-oss cannot skip its analysis
channel: there `enable_thinking: false` writes `Reasoning: low` in the harmony system turn (the shortest
analysis the model writes) where a thinking turn writes `medium`, and the OpenAI `reasoning_effort` field
(`low`, `medium`, `high`) sets the line outright; other families render nothing for it.

`thinking_budget` (a non-negative integer, default 0 = no budget; `null` is no budget, a negative or
fractional value is a 400) caps the reasoning span: once the reply has spent that many tokens inside it,
the server writes the family's own close for the model - Qwen3/3.5/3.6 and GLM get the recipe's
"Considering the limited time..." sentence and `</think>`, gemma-4 its `<channel|>`, gpt-oss the
`<|end|>` and the final channel's header - and the answer follows; `reasoning_content` ends at the
forced close. The span's own close, written by the model before the budget, ends the count. A budget
reached within the close's length of `max_tokens` is forced early, so the close always lands inside
the cap; a cap already shorter than the forced close keeps the model's own close marker alone. A
span the model re-opens after the forced close ends the turn, as a channel marker after content does
in instruct mode. A family whose template carries no think markers ignores the field.

A thinking reply's reasoning span comes back as **`reasoning_content`** (the
DeepSeek/llama.cpp framing) with `content` clean of the family's markers: on the
`chat.completion` message for buffered requests, and as `delta.reasoning_content` chunks -
streamed before the `delta.content` chunks - for `stream: true`. Tool-calling replies split
reasoning first, so a thinking model that calls tools returns `reasoning_content` AND
`tool_calls` in one response. The field is absent (never empty) when the model did not think.

A replayed assistant turn renders without its think block unless the request sets
`"chat_template_kwargs": {"preserve_thinking": true}`: then every assistant message in `messages`
renders `<think>`, its `reasoning_content` (empty for a turn that did not think, the block the
thinking-off generation prompt carried), `</think>` and the content - the tokens the model generated
on that turn, so the prefix cache matches the whole earlier exchange instead of stopping at the first
assistant header. The same no-op as `enable_thinking` on a model whose vocab has no think tokens.

A replayed think block renders less its repetition, so a block that looped does not seed the reply
after it: a one-line paragraph of at most 30 words the block already holds is dropped; at the second
such repeat the block ends where the paragraph that repeated first stood, less the short lines ahead
of it; and a line of at most 8 words an earlier think block of the request replayed is dropped.
Matching ignores ASCII case. A block with nothing to drop renders as the client sent it, and a block
that lost text stops matching the prefix cache where its first dropped paragraph stood. The log
counts the trimmed blocks of a request and the bytes dropped. `"chat_template_kwargs":
{"trim_repeated_thinking": false}` replays every block whole.

The reply's own think block is closed for it where its reasoning loops when the request sets
`"chat_template_kwargs": {"stop_repeated_thinking": true}`: at the blank line that ends the block's
second repeat of a one-line paragraph of at most 30 words, the scheduler forces the close a spent
`thinking_budget` forces, and the log names the stream and the reasoning tokens it spent. Off unless
asked. While it is on, a speculating slot drafts one token a step inside the block, as under a budget.

### Context truncation

By default, an over-context rendered prompt returns HTTP 400. Set `truncation: "auto"` to preserve
system messages and tools while dropping the oldest complete user-led turns until the prompt plus
the requested `max_tokens` output budget fits. If the system/tools/latest turn cannot fit, the
request still returns 400. `finish_reason: "length"` means generation consumed its output budget.

### Tool / function calling

`/v1/chat/completions` speaks the OpenAI function-calling protocol: pass `tools` (and optionally
`tool_choice`; `"none"` disables, `"required"` and the forced-function object form sample the call
through a grammar - see Structured output below), get back
`finish_reason: "tool_calls"` with `message.tool_calls`, send the results as `role: "tool"`
messages, repeat. Assistant `tool_calls` turns and `role: "tool"` results replay exactly through
the chat template on each stateless resend, so agent loops (opencode, pi, ...) work end-to-end.

The wire format is per model family (`ToolMode`, `dasllama_tools.das`): **hermes** (Qwen2.5 /
Qwen3 - `<tools>` system block, `<tool_call>` JSON), **xml_function** (Qwen3.5 and Qwen3.6, sniffed off their
templates - the `<tools>` block opens the system turn ahead of the system text, a call is a
`<tool_call>` holding one `<function=NAME>` block of `<parameter=K>` values, results ride user turns as
with hermes), **harmony** (gpt-oss - developer-turn
TypeScript namespace defs, commentary-channel recipient calls; reasoning and calls come from one
channel walk), **gemma4** (gemma-4 - declaration/call/response DSL with the `<|"|>` quote token),
**mistral** (v0.3 and the tekken templates - Mistral-Small 3.x, Magistral, Devstral: `[AVAILABLE_TOOLS]` defs, `[TOOL_CALLS]` array, bare-array replies
tolerated since the SPM stream suppresses control-token pieces), and **llama_json** (llama-3.x -
the whole reply is one `{"name","parameters"}` object, results on the `ipython` role). A model
whose chat template declares no tool format (GLM until its zen2 leg) gets an honest 400.
Streaming with tools puts the reply's text on the wire as it comes - reasoning and content deltas as on a plain
stream - and holds back only the family's call marker: a content tail that could still begin it waits, and from
the marker on nothing goes out until the finish, when the parsed calls arrive as one `delta.tool_calls` chunk; hermes,
xml_function and gemma4 hold at their call marker, llama_json at the call object's opening brace, mistral at the call
array's bracket (its `[TOOL_CALLS]` control token never reaches the decoded text). A family whose calls ride channels
rather than a marker (harmony) is framed whole at the finish.

Requests the server does NOT fully understand are visible in the log: unknown endpoints 404
through a catch-all that logs method + path + body head, and known routes warn per ignored field
(`logprobs`, a `chat_template_kwargs` key other than `enable_thinking`, `preserve_thinking`,
`trim_repeated_thinking` and `stop_repeated_thinking`, ...).

### Structured output

`response_format` constrains the reply through a byte grammar the sampler consults token by token
(`modules/dasLR1`: an LALR(1) acceptor over the model's token pieces, `constraints.das` here):
`{"type":"json_object"}` admits any JSON object; `{"type":"json_schema","json_schema":{"schema":{...},
"strict":true}}` admits exactly the documents the schema describes - object keys in order, `enum`/`const`,
integer `minimum`/`maximum`, `minLength`/`maxItems`-style bounds, local `$ref`, `anyOf`/`allOf`, string
`pattern`, the `date`/`time`/`uuid` formats. A schema the compiler cannot serve is a 400 under `strict`
and a logged warning with an unconstrained reply without it; a repetition bound (`maxItems`, `maxLength`, a
pattern count) past 1024 is refused either way, since each copy is a rule of the grammar. `tool_choice: "required"` or
`{"type":"function","function":{"name":...}}` samples the tool call through the same machinery: the
declared tools' schemas (one, or any of them) inside the family's call markers, so the name is one of the
declared names and the arguments fit the parameters - on the Qwen3.6 format the grammar is the block shape
instead, a `<function=NAME>` of that tool's declared `<parameter=K>` names with any text short of a `<` as a
value; a family whose call shape the grammar builder does not write - gemma-4's DSL, harmony's channels, mistral's
array, llama's bare object - answers 400. A
constrained reply runs with thinking off, drafts nothing under `--mtp` (it decodes plain beside the drafting
streams), and lands its logits on the CPU; the stop token is admitted only where the grammar's sentence is
complete, and a reply the grammar cannot continue ends with `finish_reason: "constraint"`. The first
constrained request a slot serves decodes its vocabulary once (the token piece table, freed with the slot);
compiled grammars are cached by their text, 64 at a time.

### Embeddings

`input` is a string or an array of strings. Each vector is L2-normalized and `model.config.dim`
floats long, or `dimensions` floats when the request cuts it (the leading components,
renormalized). The pooling is the file's `pooling_type` - last token for Qwen3-Embedding, the
mean over every position for a chat model that names none - unless `pooling` (`"mean"`, `"cls"`,
`"last"`) overrides it; any other value is a 400. An instruction prefix (Qwen3-Embedding's
`Instruct: ... Query: `) is the client's to add.

An embedding model - a `[[models]]` entry whose GGUF names its pooling - runs on a worker thread
of its own, with its own context and model: the request queues to it, the worker computes every
input's vector in batched forwards - the texts packed into one window up to its token budget
(8192 tokens, or the entry's `ctx` where that is wider), and into further windows past it -
and the engine hands the answer to the client, so a chat stream on the same server keeps
decoding meanwhile. The worker loads the model once at boot, with
the speech workers' dispatch and the engine's Metal mode; one that cannot load is logged, serves
nothing, and the `embed` block of `/v1/stats` carries the reason. A chat model named in the
request computes its vectors on the engine, in the same batched windows, and holds the engine
until they are done; one a family serves makes none, and `--family none` keeps it on the engine.

```sh
curl http://127.0.0.1:8080/v1/embeddings -H 'Content-Type: application/json' -d '{
  "input": ["the quick brown fox", "a lazy dog"]
}'
# -> {"object":"list","data":[{"object":"embedding","embedding":[...],"index":0}, ...],
#     "model":"...","usage":{"prompt_tokens":N,"total_tokens":N}}
```

A decoder-only LLM used as an embedder gives **RAG-grade** vectors (good for retrieval /
similarity), not a substitute for a dedicated embedding model.

### Transcription (with `--asr`)

```sh
curl http://127.0.0.1:8080/v1/audio/transcriptions \
  -F file=@audio.wav -F response_format=verbose_json
```

ASR work is asynchronous with respect to the HTTP tick and LLM scheduler. Requests beyond the
worker count wait in a bounded queue (32 uploads; further requests receive 503). Use one importer
request thread per ASR worker to keep the workers occupied without duplicating database work.

## Testing

All tests in this directory are model-gated and JIT-only (they skip cleanly when the GGUF is
absent; set `DASLLAMA_MODELS_DIR`):

- `test_openai_server.das` - endpoint conformance (`/v1/models`, `/v1/embeddings`, buffered chat,
  the tools-unsupported 400, the unknown-endpoint 404) over the real dashv HTTP client, plus
  model-free `parse_tool_calls` unit tests; needs `tinyllama-1.1b-chat-v1.0.Q8_0.gguf`.
- `test_openai_server_embed.das` - an embedding model beside a chat slot: the roster's sniff
  (`<arch>.pooling_type`), the model on `/v1/models` and the `embed` block of `/v1/stats` and
  never among the engine slots, its vectors equal to the facade `embed`, a chat stream asked
  beside an embeddings request both finishing, the refusals' texts (the context check under a
  64-token context), a chat model named in the route still answering on the engine, and a worker
  that cannot load degrading its model; on a Vulkan box, a trimmed chat model named in the route
  answering 503 while every device region holds a live stream and 200 once they finish. Needs `Qwen3-Embedding-0.6B-Q8_0.gguf` and
  `Qwen3-0.6B-Q8_0.gguf`.
- `modules/dasLLAMA/tests/_scheduler_cells.das` - the continuous-batching scheduler against `generate()` references
  (bit-exact single stream, chunk invariance, staggered admits, eviction); needs
  `SmolLM2-135M-Instruct-Q8_0.gguf`.
- `test_openai_server.das`, the collection cell - `main.das` spawned on four streams, four chats
  asked at once and then a `POST /gc`, three times over: the server answers after each validated
  collection, so no prefill left a pointer to a finished stream's session; needs
  `tinyllama-1.1b-chat-v1.0.Q8_0.gguf`.
- `test_openai_server.das`, the stress cell - the same boot under `DASLLAMA_GC_STRESS` with no
  `POST /gc`: the server answers through a collection at every lifecycle safe point; needs
  `tinyllama-1.1b-chat-v1.0.Q8_0.gguf`.
- `test_openai_server.das`, the stream cells - SSE chunk framing, the over-long-prompt 400, two concurrent
  clients batching on one server (`peak_active >= 2` via `/v1/stats`), mid-generation disconnect
  eviction, and a request served off the prefix cache repeating itself token for token; needs
  `SmolLM2-135M-Instruct-Q8_0.gguf`.
- `test_openai_server_vision.das` - the image route end to end: a data-URI photo on
  `/v1/chat/completions` reaches the embedder, splices as soft tokens between the two rendered
  token spans, and comes back as a caption about the picture; plus the decode-failure and
  remote-URL 400s. Needs `gemma-4-12B-it-Q4_K_M.gguf`, `mmproj-gemma-4-12B-it-BF16.gguf` and the
  coco cats jpeg.
- `test_openai_server_vision.das`, the two-model cells - two vision models of different families on one server
  (gemma-4-E2B and Qwen3-VL-4B, each slot with its own mmproj): an image request routes by its
  `model` field, each model captions the photo alone and both when asked at once, an id no slot
  carries is a 404. Needs both decoders, both mmprojs and the cats photo.
- `test_openai_server_speech.das` - the speech route end to end on a TTS-only boot: a WAV answer
  with a RIFF header of speech length, the raw `pcm` form, the declined `mp3`, the missing
  `input`, the unknown voice, the TTS id on `/v1/models`, the `tts` block on `/v1/stats`, the
  `/v1/audio/phonemes` document against the facade's own normalizer and chunker, and a
  second boot on the `f32` lane proving the pin reaches the worker; and, on a boot with an LLM
  beside it, syntheses answered while an embeddings forward holds the engine (the forward's length
  the control). Needs `kitten-nano.gguf` and the front-end packs beside it.
- `test_openai_server_speech_multi.das` - several speech models on one server with no LLM slot:
  two ASR models and two TTS models, every id on `/v1/models`, each answering under its own id
  (the job's model read off `/v1/streams`) and the first of a kind answering a request that names
  none, the `404` for an id nothing serves with its upload removed, a model added twice served
  once, the four answering four requests sent at once, one ASR model taking any name, an ASR
  model serving alone - its decoder on the CPU with the Metal mode off and on the device with it
  on, read off `/v1/stats`'s `asr.models[].decoder`, the stats counting its worker and its clip -
  and the one-file GigaAM model serving alone: the
  Russian clip transcribed, the lane its tower serves on reported (`metal` on a Metal build), and
  `/v1/audio/translations` refusing it with a 400. Needs both Qwen3-ASR GGUFs with
  their mmprojs, `kitten-nano.gguf` with the front-end packs, `pocket-tts-en-q8.gguf`, and
  `gigaam-v3-e2e-rnnt-f16.gguf` for its cell.
- `test_openai_server_translate.das` - translation: `/translate` as JSON and as a form, a string `q`,
  an array and a repeated form `q`, `/languages`, and the 400s for an unserved pair, `html`, `auto`
  and a missing `q` on two Bergamot students (`bergamot/ru-en-base-memory`,
  `bergamot/en-ru-base-memory`) and on `milmmt/MiLMMT-46-1B-v0.1.Q4_K_M.gguf` (a language into
  itself refused); the students on `/v1/models` and the `translate` block on `/v1/stats`;
  `/v1/audio/translations` with `target` chaining GigaAM's Russian transcript of `ru_short.wav`
  through the ru-en student (`json`, `text` and `verbose_json`, the source given and the one the
  ASR model heard) and the 400s naming an unserved pair or a target nothing writes. Model-free, run
  in CI: the sentence splitter, the `--translate` path list, a model named twice left out, and a
  boot whose one translation model cannot load - the 400s for a missing `source` or `target`, a
  non-string `q` element and input past 20000 characters (a repeated form `q` counted whole), then
  the 503 while no model is ready, `/languages` empty and the load failure on `/v1/stats`.
- `test_cli_args.das` - dasllama-cli's model-free half, run everywhere: the plan a command line
  parses to, the bare-token walk, the help surfaces, the config file's keys and roster, the
  model-path resolution, and the chat loop's line logic (commands, the `"""` block, the saved
  transcript).
- `test_cli.das` - dasllama-cli end to end, one child process per cell as a user runs it, off the
  exe a bundle ships - built once a run with `-exe` and split codegen, so a start costs no parse
  or JIT analysis: every
  command on the fastest small models (`SmolLM2-135M-Instruct-Q8_0.gguf`, `kitten-nano.gguf`,
  `Qwen3-ASR-0.6B-Q8_0.gguf` with its mmproj), the `talk` chain on those and on
  `Qwen3.5-0.8B-Q8_0.gguf` + `kokoro-82m.gguf`, the speaker cells (`speak`, `talk` and a
  two-reply `chat` under `--play --null-audio`), the `--verbose` echo with the streams split, and
  the tower cells on `gemma-4-E2B-it-Q4_K_M.gguf` with `mmproj-gemma-4-E2B-it-bf16.gguf` (the
  picture through the vision tower, the JFK clip through the audio tower, spoken back by
  `pocket-tts-en-q8.gguf`, and a `--no-think --hide-thinking` image turn whose leading thought
  block stays off the screen), and `translate`'s loop (its help, langs, speak-with-no-TTS and exit
  commands, `--quiet`, `--exact`, the `--to` and missing-model refusals) on the ru-en Bergamot student
  and its direction flags on `milmmt/MiLMMT-46-1B-v0.1.Q4_K_M.gguf`. Runs on the stocked box at
  release time.
- `test_openai_server_mtp.das` - the self-speculation default: a NextN-headed slot whose file has no
  catalog `serve_mtp` row decodes plain at one stream on Metal, at four and on the CPU, an explicit `mtp` wins either way, and
  a head-less model with no drafter beside it serves plain under the default; a `--family` slot drafts unasked on Metal, CUDA or a Vulkan device; read off `/v1/stats`'s `mtp_drafted`. A
  drafting turn's `timings` carry its own drafted and accepted counts, the rise of the slot's two counters. The
  Metal cells skip on a box with no Metal backend. Under `DASLLAMA_GPU=1` (`DASLLAMA_CUDA=1` beside it for the CUDA
  home) a spawned slot with the E2B's DFlash2 block drafter boots, serves a prompt past 2800 tokens and drafts, the
  same slot with no drafter drafting nothing. Needs `Qwen3.5-0.8B-MTP-Q8_0.gguf`,
  `Qwen3.5-0.8B-Q8_0.gguf` and `tinyllama-1.1b-chat-v1.0.Q8_0.gguf`; the drafter cell `gemma-4-E2B-it-Q8_0.gguf` and its DFlash2 drafter.
- `test_exchange_client.das` - the exception: model-free and runs everywhere. The sidecar
  exchange client against a fake exchange on 127.0.0.1:18131 (lookup/pick, the fetch-and-apply
  gate, applied_box staleness, the privacy strip, both submit rails, policy parsing).
- `test_model_catalog.das` - model-free: catalog-table invariants (pinned URLs, unique ids,
  one default), the models-dir precedence, presence detection, download-start refusals, the
  `/catalog` document's drafter fields (a planted drafter present with its file and canonical bytes,
  every other row's absent), and the ACCEPTED body's echo (the download id and the bytes of the
  model, its vision tower or its drafter).
- `test_catalog_download.das` - model-free and offline: a drafter pinned to a local `file://` source
  starts its download under the id `drafter:<name>` the document's machine names, and the worker's
  verify fails bytes off the pinned sha. Its own file: the download machine is process state that
  `test_model_catalog.das`'s document cells read idle.
- `uncategorized_persistent_heap_stack_524288.das` (setup mode) - model-free, runs end to end even interpreted (setup mode never
  infers): a slotless boot serves setup stats and the catalog while every inference route
  fails closed, and its model picker lists a planted GGUF but neither a `.dlim` nor a GGUF that
  serves no chat (an mmproj of arch `clip`, a one-file `gigaam` ASR model). An ASR model that cannot
  load, on two workers, fails the start with the reason.
- `test_cache_probe.das` - model-free: the cache probe's cycle (the sixteen bodies, their kinds and
  conversations, the replayed first replies, the byte-identical repeat) and its summary off a
  fixed table of answers (shares by kind, the cold start, the openings attached, the medians, a
  refused request counted as failed).
- `test_server_flags.das` - the flag-presence test behind the config surface's provenance - a
  flag the process was given reads present, bare or as `flag=value`, and an absent one or a
  prefix of a given one reads absent; the acceptance a process starts with (`get_mtp_accept`, rejection sampling - the file
  never sets it); the self-speculation default's rule as the slot reads it
  (`mtp_auto_arms`, the Vulkan arm and the catalog `serve_mtp` gate included) and as the config
  surface resolves it; the tool-call marks a request carries under `--mtp-calls-only` (`tool_call_marks`: a template's
  two markers as tokens, none unless each is one piece of the vocabulary) and the slot policy that carries the flag, with the Metal mode a `--gpu` pick and a `--metal` spelling resolve to;
  the catalog's `serve_mtp` read off a file's base name, and carried by the slot options both
  the boot load and a runtime POST load build; a slot's chunk defaults off its own arm outcome (`slot_chunk_defaults`: the
  CPU's short chunk and one-window idle chunk, a GPU's one-window chunk, the Metal flavor's 4096-row idle chunk, the resident driver's idle
  chunk at its prompt window or wider); the checkpoint byte budget off the box's RAM (the RAM
  read itself is `modules/dasLLAMA/tests/test_box_ident.das`'s); the `translate` flag and config key (the string and array
  forms, the flag-versus-config precedence, the row and its source on the config surface) and a
  boot whose translation model file is present serving rather than entering setup mode - all
  model-free. One cell is not: a Vulkan slot over
  `Qwen3.5-0.8B-MTP-Q8_0.gguf` and `Qwen3.6-35B-A3B-MTP-IQ4_XS-pure.gguf`, modeling a catalog
  row that lists vulkan (the 0.8B file has no row of its own), speculates with its stream
  device-home, and the device's draft and verify counters count each drafted step; it
  needs `DASLLAMA_GPU=1` and
  skips without it.
- `tests/` - the control page itself, under real Playwright (Node + chromium): badge states,
  models panel, streams/history, chat wire + SSE rendering, the speech studio, config editor,
  exchange section, the confirm-gated controls. Model-free - the page runs against JSON/SSE fixtures captured
  from a real server (`tests/fixtures/README.md` is the regeneration rail). Run with
  `npm ci && npx playwright test` in `tests/`; CI: `.github/workflows/dasllama-server-e2e.yml`.

```sh
bin/daslang -jit dastest/dastest.das -- --test utils/dasllama-server/test_openai_server.das
```

`scheduler_bench.das` (same directory) measures the serving latencies directly through the scheduler
seam: tok/s + TTFT + inter-token percentiles vs batch size, decode stall per prefill chunk size,
and warm-vs-cold TTFT for the prefix cache.

`cache_probe.das` (same directory) reads the prefix cache on any model in a minute or two: sixteen
chat requests of about a thousand tokens in a fixed cycle over the HTTP route, sent twice. The
cycle: eight conversations opening on one system prompt and tool set, each with a house note of
its own in the user turn, six of them continued with their first reply and a follow-up, one on
another system prompt with the same tools, and the first request repeated. The second sweep sends
the same sixteen bodies byte for byte, so everything is warm: every request should attach at least
its prompt minus one page (a dense model's cache ends at a page boundary; a hybrid's end checkpoint
sits at the last message's close). One line per request with its `cached_tokens` of `prompt_tokens` and its
wall time, then the first sweep's shares by kind, the cold first rounds, the later rounds that
attached their own earlier exchange, what the other-system and repeated requests attached, and the
second sweep's warm share with the count of requests short of it. Against a running server,
`-- --url http://127.0.0.1:8911`; with `-- -m <model.gguf>` it boots a CPU server of its own on
`--port` (18199) with the server's default knobs. `--preserve-thinking` sends the kwarg a client
that keeps `reasoning_content` sends, so the replayed assistant turns render the think block the
generation prompt carried; a hybrid's follow-up attaches its earlier exchange either way, since the
checkpoint sits at the last message's close, ahead of the generation prompt. `test_cache_probe.das`
holds the model-free half: the bodies the cycle builds and the figures off a table of answers.

## Not yet implemented

A raw grammar field beside `response_format`; a regular-expression `response_format`. On the media
path: remote `image_url` fetches.
