.. _utils_dasllama_server:

.. index::
   single: Utils; dasllama-server
   single: Utils; OpenAI-compatible server
   single: Utils; LLM inference server

======================================================================
 dasllama-server --- an OpenAI-compatible server over dasLLAMA
======================================================================

``dasllama-server`` (directory: ``utils/dasllama-server/``) is a drop-in
OpenAI-compatible HTTP server for :ref:`dasLLAMA <tutorial_dasLLAMA_hello_generate>`
inference - on the CPU, or with the Metal and Vulkan GPU tiers - written
entirely in daslang over the public ``dasllama`` facade plus the
:ref:`dasHV <tutorial_dasHV_http_server>` HTTP layer. Point any OpenAI client
(opencode, Open WebUI, the ``llm`` CLI, the ``openai`` Python SDK, ...) at
``http://127.0.0.1:<port>/v1``.

It reaches **only** public facade verbs --- ``load_model``,
``create_chat_renderer`` / ``add_user`` / ``render_assistant`` / ``render_turn``,
``eval_batch`` through ``dasllama_scheduler``, ``transcribe``, ``embed`` ---
and that is the point: the server is the acceptance test for the dasLLAMA API.
If a full OpenAI surface builds with no reach into engine internals, the
facade is complete.

.. contents::
   :local:
   :depth: 2


Get it
======

The server ships as the ``dasllama`` package, refreshed with every daslang
release:

.. list-table::
   :header-rows: 1
   :widths: 22 78

   * - Platform
     - Install
   * - macOS, Apple silicon
     - ``brew install --cask borisbat/daslang/dasllama`` (the tray app), or
       ``brew install borisbat/daslang/dasllama`` (the commands)
   * - Windows x64
     - ``scoop bucket add daslang https://github.com/borisbat/scoop-daslang``,
       then ``scoop install dasllama``
   * - Debian, Ubuntu
     - ``sudo apt install ./dasllama_<version>_<arch>.deb``, from the release page
   * - Fedora
     - ``sudo dnf install ./dasllama-<version>-1.<arch>.rpm``, from the release page
   * - Linux (Homebrew)
     - ``brew install borisbat/daslang/dasllama``
   * - any, with Python
     - ``pip install dasllama``

Or unpack an archive from the rolling ``dasllama-server`` release,
https://github.com/GaijinEntertainment/daScript/releases/tag/dasllama-server:
``dasllama-darwin-arm64.zip`` (macOS, Apple silicon),
``dasllama-windows-x64.zip``, ``dasllama-linux-x86_64.tar.gz`` and
``dasllama-linux-arm64.tar.gz``.

Every form carries the same three programs. A package manager puts them on PATH
as ``dasllama-server``, ``dasllama-cli`` and ``dasllama-watchdog``. Inside an
archive they are ``dasllama-server.exe``, ``dasllama-cli.exe`` and ``watchdog``
(``watchdog.exe`` on Windows) on Linux and Windows alike; the macOS ``.app``
carries them without the suffix in ``Contents/MacOS``.

The Linux builds need glibc 2.35 or newer (Debian 12, Ubuntu 22.04 and later),
the system OpenSSL 3 (``libssl3`` on Debian and Ubuntu, ``openssl-libs`` on
Fedora) and ``curl`` for the catalog downloads - the ``.deb`` and ``.rpm`` pull
them in. The macOS and Windows builds carry their own OpenSSL.

Start the supervisor - ``dasllama-watchdog`` (``watchdog`` in an archive), or
on macOS the ``dasllama-server.app`` itself, whose launcher is the watchdog.
``brew services start dasllama`` starts it at login. The watchdog keeps the
server up, puts the dasllama mark in the notification area, and a click on it
opens the control page at ``http://127.0.0.1:8080/``. With no model configured
the server starts in setup mode: pick a model from the catalog, it downloads
into ``~/.dasllama/models``, and *serve this model* restarts into it.

Everything the programs write lives under ``~/.dasllama``
(``%USERPROFILE%\.dasllama`` on Windows), never beside them. So an installed
copy stays read-only, and an upgrade keeps it all:

.. list-table::
   :header-rows: 1
   :widths: 28 72

   * - Path
     - What
   * - ``models/``
     - the catalog downloads, and the ``.dlim`` images baked beside them
   * - ``dasllama-server.toml``
     - the config the control page saves
   * - ``tune/<program>.tune.json``
     - the box's runtime section: the Metal kernel choices raced at the first
       start, the knobs
   * - ``logs/``
     - ``dasllama-server.log``, ``dasllama-cli.log``, the watchdog's log and
       crash bundles, libhv's daily log

``--config`` names a config outright. Without it, the programs look for
``dasllama-server.toml`` in the working directory, then in ``~/.dasllama``,
then beside the program. A config or sidecar an earlier download kept beside
the exe still reads - the sidecar is copied to ``tune/`` at the first start. A
JIT run from the SDK keeps its logs in the SDK's ``logs/``.

The exe is a fat build (``daspkg release --fat``): plain code for the
platform's baseline CPU class - ``x86-avx2`` on x86, ``arm-neon`` on arm64 -
with one clone of every ``[tune]`` kernel per class the engine ships a profile
for (``x86-vnni512``, ``x86-amx``, ``arm-i8mm``), picked from cpuid at start.
On a Mac the Metal kernel choices are raced once and kept in
``~/.dasllama/tune/``: at the first start, and for a ``dasLLAMA_LLM`` family a
few more, in seconds, at the first load of each weight format. That is the good default, and it is as far as a solid
executable goes: a fat build cannot tune - its kernels are baked, it carries no
tuner, and ``--tune``, the sidecar exchange and a re-tune have nothing to act
on (the control page's exchange levers refuse). To tune every kernel for this
box, install daslang with dasLLAMA (the SDK) and run the server through the
JIT - the command under *Run from the source tree* - or ``daspkg release`` the
package on that box: either mints the box's own sidecar, every kernel raced on
your own hardware instead of picked from a class profile.

The builds are not code-signed. macOS asks once under System Settings >
Privacy & Security before the cask's first start. An app unpacked from a
downloaded archive is quarantined, and started from the download folder it runs
from a read-only copy - so first drag ``dasllama-server.app`` out of Downloads
with the Finder, then either allow it under System Settings > Privacy &
Security after the first refused start, or clear the flag once with
``xattr -dr com.apple.quarantine dasllama-server.app``. Windows SmartScreen
shows an unknown publisher: *More info*, *Run anyway*.


Measure your box
================

``dasllama-cli bench`` runs the llama-bench rows on a model from a shell - pp512
and tg128, five timed reps each after an untimed warmup, and tg128@N with
``--npl N``::

   dasllama-cli bench -m ~/.dasllama/models/<model>.gguf -o md

Those rows time the engine alone: no server runs, and the context is only as
long as a row needs.  What a served model does - its prefill and decode rates
up a ladder of prompt lengths, with several streams at once, with speculative
decoding on - is measured
through the server's own ports by the benches in ``utils/serverbench/``, which
the SDK and a source tree carry::

   bin/daslang utils/serverbench/model_bench.das -- --url http://127.0.0.1:8080

The download carries the same model bench (:ref:`utils_serverbench`) as a
``dasllama-cli`` command, so it runs on a box with no daslang.  Start the
server, then::

   dasllama-cli server-bench --url http://127.0.0.1:8080

``--quick`` times every row once.  ``--only eyeball`` times nothing: it prints
the model's replies to a few fixed questions, for a reader to check.
``--out <file>`` writes the results as JSON.

They are clients of any OpenAI-compatible server, so the same run measures
another server on the same model. ``GET /v1/stats`` names what served the
turns: the ``hardware`` line, how the program runs (``exec``) and how its
kernels were chosen (``tune``).


Run from the source tree
========================

Run under ``-jit`` --- the interpreter is refused, it is far too slow for inference::

   bin/daslang -jit utils/dasllama-server/main.das -- --model <model.gguf> [--port 8080] [--quant q8] \
       [--asr <asr.bin>] [--asr-workers 2] [--mmproj <mmproj.gguf>] [--image-mmproj <mmproj.gguf>] \
       [--audio-mmproj <mmproj.gguf>] \
       [--ctx 4096] [--streams 4] [--chunk N] [--chunk-idle 2048] [--page-rows 64] [--prefix N] \
       [--prefix-states N] [--prefix-state-mb 0] [--tune]

An unknown value of ``--quant``, ``--kv-dtype``, ``--metal``, ``--gpu`` or ``--tts-lane`` - as the flag, as
its config key, as a ``[[models]]`` entry's ``quant`` / ``kv_dtype`` / ``backend`` or as a ``[[tts]]`` entry's
``lane`` - fails the boot (exit 2) before any model opens, naming the flag, the value and the known spellings;
no default stands in for it. An argument no flag claims - a flag and its value passed as one argument
(``"--gpu metal"``), or a flag the server does not have - fails the start (exit 1) naming it.

.. list-table::
   :header-rows: 1
   :widths: 14 6 10 70

   * - Flag
     - Short
     - Default
     - Meaning
   * - ``--config``
     - ``-c``
     - *auto*
     - TOML config file; keys mirror the long flag names, explicit CLI flags override. Without the flag, a ``dasllama-server.toml`` in the cwd, in ``~/.dasllama`` or next to the program loads automatically, the first found
   * - ``--model``
     - ``-m``
     - *(required)*
     - GGUF model to serve (here or in ``--config``); an embedding GGUF (one naming its pooling) serves ``/v1/embeddings`` from its own worker and is never the default
   * - ``--port``
     - ``-p``
     - ``8080``
     - Listen port
   * - ``--host``
     -
     - ``127.0.0.1``
     - Interface to listen on. The default serves this machine only; ``0.0.0.0`` opens the
       server to every device on the network, which is the operator's choice, never the default
   * - ``--quant``
     - ``-q``
     - ``q8``
     - Weight serving mode: ``fp32`` | ``q8``; the file-format spellings ``q8_0`` | ``q4_0`` | ``q4_k`` | ``q5_k`` | ``q6_k`` | ``mxfp4`` | ``f16`` | ``bf16`` select ``q8``, where those planes serve natively. ``fp32`` is the exactness instrument: the CPU home, every weight widened to f32 at each load, no prepared image
   * - ``--kv-dtype``
     -
     - ``auto``
     - KV-cache codec: ``auto`` | ``f32`` | ``f16`` | ``q8_0`` | ``tq4`` (rotated 4-bit; needs a power-of-two head size) | ``nvfp4`` (FP4 under a scale a 16 elements; needs a head size of whole 64-element groups; the Vulkan and Metal homes and the CUDA home on a Blackwell card serve it, any other steps down to ``q8_0``); ``auto`` is ``f16``, or ``q8_0`` on a CPU with no hardware half-float convert, or ``nvfp4`` for a Qwen4 model where it is served. Under ``--gpu vulkan`` the whole-model driver holds its cache in the same codec for ``f16``, ``q8_0``, ``tq4`` and ``nvfp4``: ``q8_0`` is about half the ``f16`` cache's VRAM and ``tq4`` and ``nvfp4`` about a quarter, which a longer ``--ctx`` or more resident layers take. A ``qwen35`` ``--family`` model keeps its streams and its extra cache in ``f16``, ``q8_0``, ``tq4`` or ``nvfp4``, whatever it runs on; a ``llama`` one in ``f16``. Any other codec fails the start with the reason, as does ``nvfp4`` on a CUDA card below compute capability 12.0. On the CPU ``nvfp4`` is slow: no fast kernel reads it
   * - ``--gpu``
     -
     - ``auto``
     - GPU backend: ``auto`` (metal, else the home ``DASLLAMA_CUDA`` spells, else vulkan when a Vulkan device answers, else cuda when the CUDA home answers, else CPU) | ``off`` | ``metal`` | ``metal-required`` | ``vulkan`` | ``cuda``. ``off`` is the CPU home for every model the server loads, the speech, translation and embedding models with the slots. ``vulkan`` and ``cuda`` name the discrete home: the whole-model driver serves a model that fits the card whole from the GPU, every stream's cache with it; the control page's model card says what a slot got. Details under *The gpu key*
   * - ``--metal``
     -
     - ``off``
     - Metal serving mode when ``--gpu`` is unset: ``off`` | ``required`` (the Metal home serves: a model it cannot take fails the load, a call it cannot serve is a hard failure). A set flag keeps the legacy env-driven path
   * - ``--gpu-stream``
     -
     - *auto*
     - vulkan: streamed prefill MoE layers below the resident set (config key ``gpu_stream``)
   * - ``--gpu-vram-mb``
     -
     - *device*
     - vulkan: resident-weight VRAM cap override in MB (default: query the device)
   * - ``--asr``
     - ``-a``
     - ---
     - ASR model (whisper / parakeet / gigaam / qwen3-asr) --- enables the ``/v1/audio/*`` routes. Repeatable: each model serves under its file's stem, the first is the default (``--mmproj`` and ``--asr-workers`` are the first one's); the config's ``[[asr]]`` tables give each model its own ``id``, ``mmproj`` and ``workers``
   * - ``--asr-workers``
     -
     - ``1``
     - Long-lived ASR request threads; each owns a model and a reusable session. ``2`` permits two parallel transcriptions. With several ASR models, the first one's
   * - ``--mmproj``
     -
     - ---
     - mmproj GGUF for the Qwen3-ASR route (paired with ``--asr``; with several ASR models, the first one's)
   * - ``--tts``
     -
     - ---
     - TTS model GGUF (kitten-nano, kitten-mini, kokoro-82m, kokoro-ru with the front-end packs beside them --- ``tts_g2p.bin`` + ``tts_postag.bin`` for the English voices, ``tts_g2p_ru.bin`` for the Russian ones; or a ``pocket-tts-<lang>-q8`` file, which reads text, needs no pack and clones a voice) --- enables ``/v1/audio/speech``. A directory serves the front end alone, with no voice: the packs it holds, and ``tts_ctx_ru.gguf`` (the Russian stress-context model) where it sits there, answer ``/v1/audio/phonemes`` and ``/v1/audio/speech`` refuses. Repeatable: each model serves under its file's stem, the first is the default (``--tts-lane`` and ``--tts-voices-dir`` are the first one's); the config's ``[[tts]]`` tables give each model its own ``id``, ``lane`` and ``voices_dir``
   * - ``--tts-lane``
     -
     - ``default``
     - Weight lane of the speech worker's load: ``default`` pins nothing, so the model serves the formats its file stores (a Pocket file's own quants; an f32 KittenTTS or Kokoro file as Q8_0); ``q8`` pins every quantized layer to Q8_0 and ``f32`` pins the reference lane. An unknown spelling fails the boot naming the lanes. With several TTS models, the first one's
   * - ``--tts-voices-dir``
     -
     - ---
     - Directory of voice clips (wav / flac / mp3 / ogg, a few seconds of one speaker each, 60 s at most) a cloning speech model adds to its voices at boot (with several TTS models, the first one's), each under its file's stem; a clip that does not decode or runs past 60 s is logged and skipped, the key on a model that cannot clone is logged and ignored
   * - ``--translate``
     -
     - ---
     - Translation models, comma-separated: a Firefox Translations ``model.<pair>.intgemm.alphas.bin`` (its ``vocab.<pair>.spm`` beside it; one direction, its pair from the file name; listed under its directory's name) or a translation-LLM GGUF (MiLMMT-46: any two of its 46 languages; listed under its file's stem) --- enables ``/translate`` and ``/languages`` (the LibreTranslate routes) and the ``target`` field of ``/v1/audio/translations``. Each model loads on a worker thread of its own (the TTS worker's dispatch); a pair goes to the first model that serves it. A missing file is logged and left out, a model whose worker cannot load it serves no pair and the ``translate`` block of ``/v1/stats`` carries the reason; either way the boot serves on. Config key ``translate``: the same comma-separated string, or an array of paths
   * - ``--image-mmproj``
     -
     - ---
     - Vision mmproj (gemma4uv, gemma4v, gemma3v or qwen3vl_merger, sniffed) for the default model --- the chat route then accepts ``image_url`` content parts. A ``--family`` model reads the file itself: for ``qwen35``, a qwen3vl_merger made for the model's width. When the file also carries an audio encoder (the gemma-4 E-series and the Qwen Omni mmprojs carry both towers) the same flag arms native audio: ``input_audio`` parts serve through the same slot
   * - ``--image-tokens``
     -
     - *auto*
     - The most tokens a ``--family`` model spends on one picture, 1024 pixels each (config key ``image_tokens``, per model in ``[[models]]``; default: the family's pick, 4096 for ``qwen35``, a picture of 2048x2048). A larger picture is scaled down to it, or to half the context where that is less. The room the pictures are worked on in is set aside at the load by it: lower it on a tight GPU. ``qwen35`` takes no more than its 4096. Refused where no family's model has an ``--image-mmproj``
   * - ``--audio-mmproj``
     -
     - ---
     - Audio mmproj for the default model --- the chat route then accepts ``input_audio`` content parts: a whisper-class tower with its projector (Qwen2-Audio, Qwen2.5-Omni, Ultravox, Voxtral) or the gemma-4 Conformer. Not needed when ``--image-mmproj`` names a file that carries the audio tower too. A ``--family`` model takes no audio, and refuses one
   * - ``--ctx``
     -
     - *model*
     - Context length in tokens, served whole: the whole-model GPU driver holds it for every stream or the load fails, and the load log names the room. Default: the model's trained ``context_length``, shortened to what the card holds (the log says by how much and why). A Metal model served from its image alone (no host weights) is cut to the rows of K/V the device's largest buffer holds, with a warning --- a boot load and a live ``/v1/models/load`` alike.
   * - ``--max-tokens``
     -
     - ``16384``
     - Default reply token budget when a request omits ``max_tokens`` (clamped to ``--ctx`` per request)
   * - ``--stream-interval``
     -
     - ``4``
     - The most decode steps a streamed reply's tokens wait to leave as one SSE event while every stream slot is busy (config key ``stream_interval``); 1 sends each token alone. A turn's first token and its end never wait, and a server with a free stream slot sends every token as it is made.
   * - ``--streams``
     - ``-s``
     - ``4``
     - Max concurrent generation streams
   * - ``--threads``
     - ``-t``
     - ``16``
     - Worker-lane cap for the matmul dispatch (``-1`` = all cores). Decode is bandwidth-bound, so an uncapped dispatch only fights the rest of the box
   * - ``--team-dispatch``
     -
     - ``hybrid``
     - ``hybrid``: the LLM uses the worker team; the ASR workers use it too when every LLM slot decodes on a GPU (Metal, or the whole model resident on a Vulkan device) and run inline otherwise; the TTS worker runs inline; ``team``: every caller uses serialized team publishes; ``inline``: every caller runs independently
   * - ``--affinity``
     -
     - ``-1``
     - Worker CPU affinity: ``-1`` = the platform default (QoS on darwin, off elsewhere), ``0`` = off, ``1`` = an ideal-CPU hint, ``2`` = a hard mask (``DAS_JOBQUE_AFFINITY`` overrides)
   * - ``--chunk``
     -
     - *backend*
     - Prefill quantum in tokens while a stream decodes between two prefill calls (``--prefill-decode-steps`` above 0): decode stalls at most this many per call; under the default order a prompt prefills in ``--chunk-idle`` slices. Default: a whole 4096-row window on Metal (a window's cost is mostly fixed, so a 512-row one costs half as much again a row; sixteen prompts together prefill at 5700 tok/s with it and 3400 at 512, a decoding stream pausing 0.7 s a window against 0.2), the same 4096 on a discrete GPU (a window that streams a routed model's expert stacks through the card pays that sweep whole), 64 on the CPU (a chunk costs its token count, so a short one keeps the stall short at 13 - 29% of the prompt's rate)
   * - ``--chunk-idle``
     -
     - *backend*
     - Prefill quantum in tokens while no stream is decoding (never under ``--chunk``): nothing waits on the tick, so the window can be wide. Default: 4096 on Metal, on a discrete GPU the wider of 2048 and the driver's prompt window, 512 on the CPU
   * - ``--prefill-decode-steps``
     -
     - ``0``
     - Decode steps the scheduler runs between two prefill calls while a stream is on its prompt. 0 is prefill first: no stream decodes, and none starts, until every admitted prompt is in --- a loaded server's order, the prompts back to back and the replies in one batch. 1 alternates a decode step and a prefill call, so a stream already replying keeps a token a call; N runs N decode steps a call. Process-wide
   * - ``--page-rows``
     -
     - ``64``
     - KV page size in positions for paged serving
   * - ``--prefix``
     -
     - *auto*
     - Prefix-cache retention cap in pages (auto: one full context per stream; ``-1`` = unbounded)
   * - ``--prefix-states``
     -
     - *auto*
     - Recurrent models (the Qwen3.5/3.6/3.8 hybrids) cache whole checkpoints instead of pages: the most a slot keeps (``0`` = none; ``-1``, or unset, = the byte budget's count; config key ``prefix_states``). Unset, the count is the byte budget over the model's recurrent state, 256 at least and 1024 at most: the budget binds under the cap, the cap once the budget would hold more. Every request leaves one at its opening's shared head (the system text or the tool block, whichever its template writes first), one at its opening with the tools, one where its last message starts, one where it ends (ahead of the generation prompt), one at its finished turn; a conversation's own stops are dropped before shared openings
   * - ``--prefix-state-mb``
     -
     - *auto*
     - The checkpoints' byte budget in MB, snapshots and held pages (auto: a quarter of
       the box's RAM - in a container, of its memory limit where that is lower; config
       key ``prefix_state_mb``)
   * - ``--extra-cache``
     -
     - ``0``
     - Tokens of room a ``--family`` model sets aside at its load, on the GPU, or in main memory with ``--extra-host`` or where the model is served from the CPU, for conversations that lost their stream's place to another prompt (config key ``extra_cache``): one goes there when its place is taken, and comes back with its next turn. Conversations that open alike share that room. A size that does not fit beside the model and its streams fails the start with the numbers
   * - ``--extra-checkpoints``
     -
     - *auto*
     - The saved states the extra cache of a recurrent ``--family`` model has places for (auto: one per 16384 tokens of it; config key ``extra_checkpoints``): its rows are of use up to a state alone, so many short conversations want more
   * - ``--extra-host``
     -
     - ---
     - Keep the extra cache in main memory and not on the card (config key ``extra_host``): the card's memory goes to the streams, and a conversation that comes back is copied over the bus. It needs ``--extra-cache``. ``qwen35`` serves it on CUDA and Vulkan; on Metal and on the CPU the start fails with the reason
   * - ``--checkpoints``
     -
     - *auto*
     - The states each stream of a recurrent ``--family`` model may leave on its way through a prompt (auto: 4, fewer where the context would come out short; config key ``checkpoints``). A model that can start from any token refuses this and ``--extra-checkpoints``
   * - ``--flat``
     -
     - ---
     - Flat preallocated KV sessions --- disables paged serving and the prefix cache
   * - ``--prewarm``
     -
     - *on*
     - A Metal-served model runs one full prefill window, a short window and one step on
       a scratch session at its load, so the first request pays no first-use cost;
       ``--prewarm=false`` loads without it (config key ``prewarm``)
   * - ``--turn-close``
     -
     - *slot*
     - A slot closes a finished turn --- evals its closing tokens in line after the last
       token, ahead of the next request. Default by the slot's kind: on for a paged slot
       (the CPU, Metal), where the close files the turn's end in the prefix cache so the
       conversation's next turn attaches there, and ``--turn-close=false`` files nothing
       at a turn's end; off for a slot whose streams live on a GPU device home (Vulkan,
       CUDA), which parks its rows as the reply left them --- there the close costs a run
       ahead of every back-to-back request and the next turn attaches no further for it
       (config key ``turn_close``)
   * - ``--kv-fixed``
     -
     - *on*
     - A Metal-served slot sizes every stream's device K/V once, at the context it serves,
       when the slot starts; ``--kv-fixed=false`` lets it grow with the conversation,
       rebuilt each time it is outgrown (config key ``kv_fixed``)
   * - ``--drafter``
     -
     - ---
     - DFlash / DFlash2 block drafter for the default model --- its GGUF, or its checkpoint folder, ``config.json`` beside ``model.safetensors`` (``drafter = "<path>"`` on a ``[[models]]`` entry names that model's). Unset, a model loaded from a checkpoint folder takes the ``dflash2`` folder inside it; ``none`` turns that off. The model speculates through it --- the drafter proposes a block of tokens, the model's own verify accepts a run of them, so the reply is the model's own --- at any stream count on the Metal home; a tick of more streams than a joint round pays for decodes as one plain batched step. One block drafter serves a process: the first slot that names one keeps it. A file that is not there is dropped at boot and a drafter the model refuses leaves the slot decoding plain, each logged; a model loaded at run time (``/v1/models/load``) takes none. The drafter is its own ask: it attaches whatever ``mtp`` on the slot or ``--mtp`` says, and a slot that names one loads with no NextN head. A ``qwen35`` ``--family`` model on Metal, CUDA or Vulkan takes an MTP head's GGUF here, in place of the one beside its file, or a DFlash2 drafter's, for up to four chats at once (on CUDA eight, or where a weight format has no kernel for many rows, as Q3_K and Q2_K, four with a head and two with a DFlash2 drafter; on an M1 to M4 Mac, with some weight formats, for one chat alone unless ``--mtp-depth`` is set): one it cannot run fails the start unless ``--mtp=false``, which leaves it unused; each such model has a drafter of its own
   * - ``--family``
     -
     - ---
     - The ``dasLLAMA_LLM`` family that serves the default model (``family = "<name>"`` on a ``[[models]]`` entry names that entry's; config key ``family``): ``llama``, on Metal, on a Mac whose GPU has a matrix unit (M5), or ``qwen35`` (the dense Qwen3.5), on Metal, CUDA, Vulkan and the CPU, pictures through ``--image-mmproj`` - from a quantized file of any format, baked into a ``.dlim`` beside it on the first start (on Metal, all but Q8_0). Named, ``qwen35`` serves Qwen3.5 with routed experts too (``qwen35moe``, as Qwen3.6-35B-A3B), on Metal (any format but NVFP4, MXFP4 and MLX's 6 bits; always baked, Q8_0 too) and the CPU. On Metal, CUDA and Vulkan a ``qwen35`` file with an MTP head, its own or ``mtp-<name>.gguf`` beside it, drafts for up to four chats at once (eight on CUDA where every weight format has a kernel for many rows, as Q3_K and Q2_K do not), unless ``--mtp=false``. On an M1 to M4 Mac a file in some weight formats drafts only while one chat decodes alone, unless ``--mtp-depth`` is set; the start's log says so. Unset, a dense Qwen3.5 that is all the start serves (no other model, no speech, no translation) runs on ``qwen35``. It runs on the dasLLAMA engine instead, with the reason as a warning, where the family refuses the file or a setting (``--prefix-states`` is one), and where a setting that only the dasLLAMA engine goes by is given: ``--gpu-vram-mb``, ``--draft-confidence``, ``--kv-fixed=false``, ``--token-table host``, a ``--mtp-accept`` other than ``exact``, a ``--recurrent-state`` other than ``auto``, ``--slot-save-path`` on the CPU, ``--drafter`` with ``--mtp=false``, or a ``dflash2`` folder in the model's own with no ``--drafter``. Every other model runs on the dasLLAMA engine, and ``none`` keeps any model there. The start fails with the reason where a family named here refuses, and where the unnamed one does while a key that only a family reads is set: ``--extra-cache``, ``--extra-checkpoints``, ``--extra-host``, ``--checkpoints``, ``--image-tokens``. A family's model makes no embeddings.
   * - ``--mtp``
     -
     - *off*
     - MTP/NextN self-speculative decode. Unset, a slot leaves it off, except one that runs one stream (``streams = 1``) on a GPU the model's catalog row lists under ``serve_mtp`` (``modules/dasLLAMA/performance/model_specs.das``: the platforms, ``metal`` or ``vulkan``, where that model's self-speculation measured a win) --- Metal, or the whole model resident on a Vulkan device. A model with no catalog row, a model whose row lists another platform, several streams and the CPU decode plain: on the CPU the round's second verify row costs a second decode step, at several streams the plain batched step is faster. A MoE whose routed experts the resident driver sums on the host arms too. A NextN round on a Vulkan or CUDA home drafts three. A drafting Vulkan slot (``--gpu vulkan``) keeps its streams' caches on the card (device-home) where the whole-model driver runs the draft head, its verify and a rejected round's rollback on the device; where any of them stays on the host (the load log names which), the load is refused naming it. ``true`` / ``false`` set it outright. ``false`` (``mtp = false`` on a ``[[models]]`` entry) also loads the model with no NextN head: no head plane is read or kept, and a head the home cannot serve (one whose layer mixes activation-quant forms at a site) never fails a slot that does not speculate. It needs a model with an in-file NextN head (the ``-MTP-`` GGUFs), or an assistant drafter GGUF beside the model file (gemma-4: ``mtp-<stem>-Q8_0.gguf``, ``<stem>`` the file name before its quant token, an unsloth ``-UD`` tag dropped; the catalog's gemma-4 26B card fetches it with ``"tower": "drafter"``), which the load attaches on Metal or on the Vulkan resident driver and which drafts at the box's ``runtime.mtp_depth_assistant`` depth on Metal and three a round on a Vulkan or CUDA home; on any other model the server logs one line and serves plain. Greedy requests are output-invariant; a sampled request draws each verify row with its own sampler and keeps the plain sampled distribution, at a lower acceptance rate. ``/v1/stats`` reports ``mtp_drafted`` / ``mtp_accepted``. A constrained reply (``response_format``, a forced ``tool_choice``) decodes plain. A ``--family`` model goes by its family where this is unset; ``true`` fails its start where the family has nothing to draft with.
   * - ``--mtp-calls-only``
     -
     - *off*
     - A speculating slot (``--mtp``, or the single-stream default) runs a stream's rounds only while its reply is inside a tool call --- from the family's call-open token to its call-close token; every other step of the reply is plain (config key ``mtp_calls_only``, process-wide). It acts on families whose template writes a call between two markers of one token each (Qwen's ``<tool_call>`` pair, gemma-4's); a reply of any other family, and a raw completion, drafts nothing under it.
   * - ``--mtp-accept``
     -
     - *engine*
     - The sampled speculative round's acceptance, process-wide (config key ``mtp_accept``): ``rejection`` (the engine's default --- each draft accepted with the probability the verify row gives it over the drafter's recorded q, a rejected draft replaced by one draw over the residual), ``typical`` (a draft accepted wherever the sampler's own cuts admit it on its row, the first cut draft replaced by one draw over the survivors) or ``exact`` (sample-and-match: a draft accepted only where the row's seeded draw lands on it). A greedy stream is unchanged. Unset keeps the engine's default. A ``--family`` model is always ``exact``: with ``--mtp`` on the other two fail its start, else a log line says they are not for it.
   * - ``--draft-confidence``
     -
     - *0*
     - The block drafter's confidence cut, process-wide (``--drafter``, DFlash2; config key ``draft_confidence``): a greedy round keeps its drafts while the running product of their selector probabilities stays at or above this, and its verify runs one row a kept draft; 0 takes ``DASLLAMA_DFLASH_CONFIDENCE``, else the trunk's own default (0.25 over any routed trunk where the drafter's seat applies the cut on the device, the Metal home's; else 0.5 over routed experts --- a hyper-connection trunk on any home, any routed trunk on a Vulkan or CUDA home --- and none elsewhere); a negative value keeps every draft. A ``--family`` model settles for itself how many drafts a round scores, and says so in the log where this is set.
   * - ``--ngram-table``
     -
     - ``auto``
     - Where a hyper-connection model's n-gram table sits for a GPU home's gather (config key ``ngram_table``; the CUDA and Vulkan homes read every value, the Metal home gathers off the mapped image at every value but ``host``). Unset, it is ``auto`` unless the engine's ``DASLLAMA_GPU_NGRAM`` names another home, and ``/config`` shows the key's own value: ``host`` (the host gathers each row and sends it, on every home), ``card`` (the table's bytes on the card, which hashes and gathers), ``pinned`` (on the CUDA home page-locked host memory the card reads; the Vulkan home takes it as ``card``) or ``auto`` (the card where the table fits with room to spare, else ``pinned`` on the CUDA home and the host's gather on the Vulkan home).
   * - ``--token-table``
     -
     - ``auto``
     - Where a model's token table sits for a discrete GPU home's token rows (config key ``token_table``): ``host`` - the host embeds each row and sends it; ``card`` - the table's plane on the card, which gathers a row off its token id, and a load the card gathers no row for fails by name; ``auto`` - the card where the plane fits beside the weights and the K/V, else the host. Unset, it is ``auto`` unless the engine's ``DASLLAMA_VK_GPU_EMBED=0`` keeps the host, and ``/config`` shows the key's own value.
   * - ``--qsa-indexer``
     -
     - ``off``
     - Whether the CUDA home serves a model's QSA indexer (config key ``qsa_indexer``; the one home with a choice): ``off`` (its attention layers attend to every key) | ``on`` (an indexer layer's keys ride the card and its rows attend over the blocks the indexer picks). Unset, it is ``off`` unless the engine's ``DASLLAMA_CUDA_QSA`` names the seat, and ``/config`` shows the key's own value.
   * - ``--recurrent-state``
     -
     - ``auto``
     - The precision a GPU home keeps a hybrid model's recurrent state in, process-wide (config key ``recurrent_state``): ``auto`` | ``f32`` | ``f16``. ``f16`` halves the bytes a decode step reads and writes a stream. The Vulkan, CUDA and Metal homes serve ``f16``, on a model none of whose recurrent heads decays past 1 (a state inside a half float's range). ``auto`` keeps the state as ``f16`` wherever a load is served it and as ``f32`` everywhere else --- another home, a model with such a head --- and fails no load; under ``f16`` a hybrid model's load on any other home, or of a model with such a head, fails by name. A model with no recurrent layer loads alike under all three.
   * - ``--mtp-depth``
     -
     - *0*
     - Drafts per speculative round, process-wide (config key ``mtp_depth``; the verify runs depth+1 rows); 0 = the box profile's depth for the round kind (``runtime.mtp_depth_nextn`` / ``mtp_depth_assistant``, 1 when unminted), or 3 on a Vulkan or CUDA home. It is the most a ``--family`` model's round drafts, 7 at the most; at 0 it is 3 off an MTP head and a DFlash2 drafter's whole block. On an M1 to M4 Mac, with some weight formats, 0 means 3 at most, and only while one chat decodes alone; a depth set here lifts both limits.
   * - ``--slot-save-path``
     -
     - ---
     - Directory the slot routes save a context into and restore one from (``POST /slots/{id}?action=save|restore``); unset, they answer 501.
   * - ``--rope-scaling``
     -
     - *file*
     - RoPE scaling override for the load: ``yarn`` | ``linear`` | ``none``; unset keeps the model file's own ``rope.scaling`` keys, ``none`` drops them (a file's per-pair factor tensors stay, as llama.cpp keeps them). ``yarn`` folds the NTK-by-parts frequency ramp and the ``1 + 0.1 ln(s)`` magnitude into the rope tables the way llama.cpp's ``--rope-scaling yarn`` does. The Qwen families publish the recipe (Qwen2.5-Instruct 7B and up, Qwen3, Qwen3-Next / 3.5 / 3.8: factor 4 over the trained context) and ship no scaling keys because static YaRN costs a little on short texts - arm it when a conversation needs the length; no other vendor validates it, and a non-Qwen file logs a warning. The override is baked into the prepared image under its own lane (``model.gguf.metal-yarn4.dlim``), so the first load with it mints once. Per-model in a ``[[models]]`` roster: ``rope_scaling`` (config key ``rope_scaling``)
   * - ``--rope-scale``
     -
     - *file*
     - The scaling factor ``s`` (the context multiplier) for the override; unset reads the file's ``rope.scaling.factor``, and ``yarn`` needs one (config key ``rope_scale``)
   * - ``--yarn-orig-ctx``
     -
     - *file*
     - YaRN: the original training context the factor extends; unset reads the file's ``original_context_length``, else its ``context_length`` (config key ``yarn_orig_ctx``; llama.cpp's ``--yarn-orig-ctx``)
   * - ``--models-dir``
     -
     - ``~/.dasllama/models``
     - Where the model catalog downloads land (``DASLLAMA_MODELS_DIR`` overrides both this and the config key)
   * - ``--tune``
     -
     - ---
     - Re-tune this box's dasLLAMA kernels, then relaunch (see *Per-box tuning*; a fat build carries no tuner and ignores it)
   * - ``--help``
     - ``-?``
     - ---
     - Show help and exit

A config file replaces long command lines; keys are the long flag names with
underscores. A ``dasllama-server.toml`` in the cwd, in ``~/.dasllama``, or next
to the program loads automatically, the first one found; ``--config other.toml``
picks a different one:

.. code-block:: toml

   model = "D:/models/SmolLM2-135M-Instruct-Q8_0.gguf"
   port = 8080
   host = "127.0.0.1"   # the interface: this machine only; "0.0.0.0" opens it to the network
   quant = "q8"
   kv_dtype = "tq4"   # rotated 4-bit KV - half the q8_0 cache bytes
   ctx = 4096
   max_tokens = 4096  # default reply budget for clients that omit max_tokens
   streams = 4
   threads = 16       # matmul dispatch lane cap; -1 = all cores
   team_dispatch = "hybrid"
   asr_workers = 2    # two independent transcription requests; each worker owns an ASR model

Several speech models serve side by side, each on worker threads of its own, so
a request to one never waits behind another. ``asr`` and ``tts`` are then
rosters instead of paths --- a table a model, the first the default (the model a
request with no ``model`` field gets):

.. code-block:: toml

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

With a roster, the flat ``mmproj`` / ``asr_workers`` / ``tts_lane`` /
``tts_voices_dir`` config keys are not read --- each table carries its own ---
while the same flag on the command line overrides the first table's value. Two models
may not share an id: the second is logged and left out.

Translation models ride the same speech thread, a worker each; ``translate``
lists them, and a boot with only translation models serves the translation
routes with no LLM:

.. code-block:: toml

   translate = ["models/bergamot/ru-en-base-memory/model.ruen.intgemm.alphas.bin",
                "models/milmmt/MiLMMT-46-1B-v0.1.Q4_K_M.gguf"]

Config precedence is ``defaults < config TOML < explicit CLI flags`` - unless
the TOML carries ``authoritative = true`` (what the control page saves), which
flips the top: ``defaults < CLI < authoritative TOML``.

Several models serve live from one process through a ``[[models]]`` roster
instead of the flat ``model`` key. Requests route on their ``"model"`` field
(absent means the default entry). Execution is serialized - one scheduler steps
at a time - switches are fast, and every cache level survives a switch: host
weights stay mmap'd, each slot keeps its own KV pool and prefix cache, and one
model's GPU state lives in VRAM at a time (the tier drops and re-arms on
switch; ``backend = "cpu"`` slots never evict the GPU owner). Blank keys
inherit the flat defaults; ``backend`` is ``auto`` | ``cpu`` | ``gpu`` (``cpu`` is the
CPU home on every box, a Metal box's included, for the slot and its vision and audio
arms and block drafter, and for an embedding entry; ``gpu`` on a start that serves on the
CPU home - ``gpu = off``, or a box with no GPU - fails the start (exit 2) naming the entry), and
per-entry ``ctx``, ``quant``, ``kv_dtype``, ``streams``, ``chunk``, ``chunk_idle``,
``page_rows``, ``prefix``, ``extra_cache``, ``extra_checkpoints``, ``extra_host``, ``checkpoints``, ``image_tokens``, ``mtp``, ``rope_scaling``, ``rope_scale``, ``yarn_orig_ctx``, ``image_mmproj``, ``audio_mmproj`` and ``drafter`` override per model:

.. code-block:: toml

   [[models]]
   name = "qwen"      # route id (default: the file's basename)
   path = "D:/models/Qwen3.6-35B-A3B-Q8_0.gguf"
   default = true

   [[models]]
   name = "smol"
   path = "D:/models/SmolLM2-135M-Instruct-Q8_0.gguf"
   backend = "cpu"    # never touches the device - alternating with the GPU slot costs nothing

An explicit ``--model`` wins over the roster: the entry with that path becomes
the default, and a path the roster does not list joins it as the default. A
missing file, or a route name another entry already takes, is logged, and the
roster boots unchanged. An embedding GGUF (one naming its pooling, see
Embeddings) never becomes the default, whether ``--model`` or ``default = true``
names it: the boot logs a warning and the first chat entry is the default; with
no chat entry the server serves ``/v1/embeddings`` alone.

Chat and completion requests batch continuously (``modules/dasLLAMA_LLM/dasllama_llm/dasllama_scheduler.das``):
up to ``--streams`` generations run concurrently through one ``eval_batch``
decode step per tick. A prompt prefills ahead of decode, in
``--chunk-idle``-token slices: while a request is on its prompt the running
streams wait, and its reply then decodes in one batch with theirs.
``--prefill-decode-steps N`` gives the running streams N decode steps between
two slices instead, a slice then ``--chunk`` tokens while a stream is running.
Requests beyond a slot's streams wait in its queue: 32 requests, or twice the
slot's streams (``--streams``, or its ``[[models]]`` entry's ``streams``) when
that is more; past it a request is a 503. KV is paged by
default - cache memory tracks each stream's actual context, and finished
streams donate their pages to a prefix cache, so a repeated prompt prefix (a
shared system prompt, the next turn of the same conversation) attaches instead
of re-prefilling. Clients whose connection drops mid-generation are evicted
within a tick. Audio uploads queue to long-lived ASR workers and do not block
chat generation. OpenAI is stateless --- the client resends the full transcript
each turn.


Setup mode and the model catalog
================================

A start with no LLM model at all - no ``--model``, no config, or every
configured path missing - and no servable ``--tts`` or ``--asr`` boots into setup mode: the
port opens, the control page serves, every inference route answers with a
clean error, and the page leads with the model catalog - a curated, sha-pinned
list of current models (``model_catalog.das``, a view over the module's one
model set; commit-pinned HF URLs, canonical sha256, one download at a time,
``curl -C -`` resume). A finished download is verified against its pinned sha
before it is renamed into ``models_dir`` with the ``.sha`` sidecar beside it. In
setup mode a downloaded entry offers *serve this model* - the page writes the
config and restarts (exit 4, the watchdog contract) into serving it. The same
catalog stays available on a serving server for pulling more models.

Catalog entries carry their towers: a vision-capable row offers its pinned
mmproj (download, *enable vision*, restart), a dictation strip under the table
offers the ASR tower (parakeet v3), and a speech strip offers the text-to-speech
set - the two front-end packs, then one model, or a Pocket file that stands
alone. Setup-mode *serve this model* wires any tower already on disk. Each row
wears a fit badge (fits gpu / fits / tight / too big) from the box facts the
``/catalog`` document carries; the advertised working set is a hint, not a load
gate.

``--tts`` or ``--asr`` alone is a serving start, not a setup start: a speech-only
server has no LLM slot, so ``/v1/stats`` answers the slotless shape with ``setup``
false and its speech counters live. An ASR model whose decoder is an LLM - a
two-file model, ``--asr`` with ``--mmproj`` - decodes where the server's LLMs do:
its worker takes the boot's Metal mode. A one-file model (whisper, parakeet,
gigaam) serves on its own GPU seat when the build has one and the seat serves the
model, and on the CPU otherwise. ``/v1/stats`` names the outcome under
``asr.models[]`` as ``decoder`` (``metal``, ``vulkan`` or ``cpu``).
A ``--tts`` the server cannot serve degrades, it does not die: a missing file
or a failed load is logged, the speech route is dropped, and the boot serves
whatever is left - the LLM slots if any loaded, else setup mode.


Per-box tuning
==============

This section is the JIT run's - the SDK path. The standalone download is a fat
build: one baked clone of every kernel per CPU class, picked at start, no
tuner, no sidecar of its own (only the runtime section its first start writes
into ``~/.dasllama/tune/``); nothing below applies to it, and ``--tune`` is
ignored there.

The server declares ``[tune_policy(missing = "restart")]``. The first start on
an untuned box adopts the shipped profile for its CPU class, and what the
profile does not answer runs the dasLLAMA kernel tuner. A tune writes the
sidecar and exits with code 3, before the port opens; the watchdog relaunches
the server with the winners (without a watchdog, start it again). Thereafter it
serves directly and logs the tune status at startup. A start with no model
configured skips the tune, so the setup page opens at once. ``--tune`` forces a
re-tune. ``DAS_TUNE_POLICY=error`` skips per-start tuning while developing (it
prints the tuner command instead of running it).

The winners live in a sidecar beside the script the JIT runs:
``utils/dasllama-server/main.tune.json`` for the server
(``DAS_TUNE_MANIFEST`` names another path). :ref:`dasllama-cli <utils_dasllama_cli>`
declares ``[tune_policy(missing = "auto")]`` - it tunes, then relaunches
itself - and keeps its own sidecar beside ``cli.das``. See
:ref:`Kernel tuning <tune>` for the framework.

The sidecar exchange - dasllama.io's tune-sidecar service - is closed by
default: the three config-only keys ``exchange_accept`` (``verified`` | ``any``
| ``off``, default ``off``), ``exchange_submit`` (``ask`` | ``always`` |
``never``, default ``never``) and ``exchange_url`` are the only way in. A build
without dasLLVM answers 404 on every ``/exchange*`` route, and a fat release
refuses the levers.


The gpu key
===========

``gpu`` (``auto`` | ``off`` | ``metal`` | ``metal-required`` | ``vulkan`` | ``cuda``) is
the backend selector, and unset behaves as ``auto``: the boot probes the box and
serves on the best detected backend - the Metal rails where the box has them;
else the home ``DASLLAMA_CUDA=1`` spells where its device answers; else the
Vulkan home when a Vulkan device answers (the fully served home, preferred while
the CUDA home is still growing into every form); else the CUDA home; else the
CPU - logging one ``gpu backend auto-detected:`` line. ``vulkan`` and ``cuda``
name the discrete home the whole-model driver runs on, and this key is the one
switch that picks it: the boot moves the engine's tier onto that home before any
load, and ``DASLLAMA_CUDA=1`` is only the environment's spelling of the same
choice. A home the build does not carry, or one the environment's
``DASLLAMA_GPU`` already armed the tier away from, fails the boot by name, as does
a home whose tier does not arm - a GPU ask never serves another home or the CPU. ``gpu = off`` is the explicit opt-out:
with it, or on a box with no GPU, everything the server loads - every slot with its vision and audio arms and its
block drafter, and the ASR, TTS, translation and embedding models on their worker threads - loads and serves on the
CPU home, and no carrier runs on a GPU the box has. A legacy ``metal`` key with no ``gpu`` key leaves the
environment to decide, as it always did. ``DASLLAMA_GPU=0`` in the environment keeps its meaning. A model the armed home
cannot serve fails its load, naming the reason. Every
rule below applies to both homes alike.

``gpu = vulkan`` asks for the whole-model resident driver first: a model that
fits the card serves entirely from VRAM, and so do its streams - the driver
holds a K/V region per stream, the prompt prefills on the device a window at a time, the streams decode in one batched step, and a conversation's next turn
picks up its earlier rows from the region they were left in. ``/v1/stats``
counts every call the device did not serve (``gpu_cpu_passes``); a
slot served this way keeps it empty. The control page's model card says which
of these a slot got (``served``) and why it got less when it did
(``served_note``). A recurrent (deltanet) model serves the same way, its
recurrent state kept in the stream's region beside its rows; a recurrent model
with hyper-connections (Qwen3.8-Flash-Next) differs in two ways: a prompt
prefills in one piece, and a next turn re-prefills its whole transcript. A slot with a vision or audio tower keeps host-cached
sessions, and so does a self-speculative slot where any seat of the round (the
draft head, its verify, a rejected round's rollback) stays on the host. A MoE whose expert
stacks do not all fit the card holds its first routed layers' experts on the
host and the card the rest; a model whose plan fits in no form fails its load
naming the room. The config key ``gpu_stream`` is ``0`` = auto, ``gpu_vram_mb``
overrides the device's VRAM budget, and the ``DASLLAMA_GPU_*`` environment
variables override everything.


Endpoints
=========

.. list-table::
   :header-rows: 1
   :widths: 10 26 64

   * - Method
     - Path
     - Notes
   * - ``GET``
     - ``/``
     - The control page (``control.html`` beside the server): live stats and charts, the models panel (per-slot cards with state and GPU badges, prefix hit rate, activate buttons), the stream swimlane, a chat panel (every sampling knob, thinking inline, mic input, a speaker button under ``--tts``), a speech studio, the config editor with the ``[[models]]`` roster and save/restart, GC and drain buttons. Polls ``/v1/stats`` and ``/v1/streams`` at 1 Hz
   * - ``GET``
     - ``/v1/models``
     - Lists every served slot, every TTS model under its id, every translation model whose worker loaded it under its id, and the ASR models: the default one as ``<default slot>-asr`` beside an LLM, and each under its own id when several serve or no LLM does; requests route on these ids through their ``"model"`` field
   * - ``POST``
     - ``/v1/models/activate``
     - ``{"model": name}`` --- make ``name`` the default + stepped slot and move the GPU tier to it now (loopback-only; 409 while work is live)
   * - ``POST``
     - ``/v1/models/load``
     - ``{"path", "id"?, "backend"?, "quant"?, "ctx"?, "image_mmproj"?, "audio_mmproj"?, "activate"?}`` --- load a GGUF into a new serving slot with no restart (loopback-only; 409 on a live stream set, a taken id, or a GGUF another slot already serves)
   * - ``POST``
     - ``/v1/models/unload``
     - ``{"model": name}`` --- free the slot's weights, KV and VRAM; the default slot refuses (loopback-only)
   * - ``POST``
     - ``/v1/chat/completions``
     - Chat; ``stream: true`` gives SSE, else a buffered reply. OpenAI function calling (``tools``); ``image_url`` parts under ``--image-mmproj``; ``input_audio`` parts under ``--audio-mmproj``, or when the image mmproj carries the audio tower (any user message may carry images and clips, up to 16 parts a request, each spliced where the part sits among its message's text parts; a part is encoded and prefilled once --- a continued chat, or the same request again, attaches its span off the prefix cache and never reaches the tower). A stream sent with ``stream_options: {"include_usage": true}`` ends, before ``[DONE]``, on one chunk with an empty ``choices`` list: ``usage`` (``prompt_tokens``, ``completion_tokens``, ``total_tokens``, and ``prompt_tokens_details.cached_tokens`` --- the prompt tokens the prefix cache attached) and ``timings`` (``ttft_ms``, the scheduler's admit-to-first-token wall, ``gen_ms``, first token to finish, on a turn that encoded pictures or clips ``encode_ms``, the time their encoder took, and on a turn that drafted, ``draft_n`` and ``draft_n_accepted``, the tokens its speculative rounds drafted and the ones the verify accepted); a stream that does not ask carries no such chunk. ``cache_prompt: false`` (default ``true``) keeps the request out of the prefix cache: its turn attaches no cached prefix, and it leaves no pages or checkpoint behind
   * - ``POST``
     - ``/v1/completions``
     - Raw completion; ``stream: true`` gives SSE, else buffered; the same ``stream_options.include_usage`` closing chunk as the chat route
   * - ``POST``
     - ``/tokenize``
     - The tokens of ``content``, with no chat template around it: ``{tokens: [ids]}``; ``add_special: true`` puts the BOS the vocabulary asks for ahead
   * - ``POST``
     - ``/detokenize``
     - The text of ``tokens``, control tokens spelled out: ``{content}``; ``400`` on an id the vocabulary does not hold
   * - ``POST``
     - ``/apply-template``
     - The prompt a chat request renders to, and nothing run: takes the body of ``/v1/chat/completions``, replies ``{prompt, tokens}``. Text parts only
   * - ``POST``
     - ``/v1/embeddings``
     - L2-normalized sentence embeddings, pooled the way the model's file asks (``pooling_type``:
       last token for Qwen3-Embedding, mean for a chat model); ``pooling`` (``mean`` | ``cls`` |
       ``last``) overrides, ``dimensions`` keeps the leading components and renormalizes. An
       embedding model (its GGUF names its pooling) answers from its own worker thread, off the
       engine loop; a chat model answers on the engine, and one a family serves (``--family``, a
       dense Qwen3.5 served alone included) is a ``400``. A request naming no ``model`` goes to
       the default chat model, or to the first embedding model on a server with no chat model.
       ``503`` while the embeddings queue (32) is full, and on a chat model whose trimmed image
       has no CPU planes while every device region holds a live stream; ``500`` when the
       embedding worker panics
   * - ``POST``
     - ``/v1/audio/transcriptions``
     - Speech to text (multipart upload; needs ``--asr``). One ASR model takes every request, whatever ``model`` says; with several, ``model`` names one by its id (none, or the ``<default slot>-asr`` id: the first; any other name: 404); ``language`` defaults to English, to detection on a model that only detects, and to its own language on a one-language model; a GigaAM v4 model takes ``ru``, ``en`` or ``auto``, its default, conditions on none and reports the code named; a GigaAM-Multilingual-v2 model encodes under the code ``language`` names, one of those its caps list, or ``auto``, its default, which conditions on no language - any other code fails the request naming them. ``response_format=verbose_json`` adds timed segments
   * - ``POST``
     - ``/v1/audio/translations``
     - Speech to English text (needs ``--asr``); ``model`` and ``language`` are read as the transcription route reads them, the 404 included; a model whose caps declare no translation is a 400. An optional ``target`` form field (needs ``--translate``) transcribes instead and routes the transcript through the translation model for (``language``, ``target``) --- ``language`` is the source, or, absent, the language the ASR model heard --- answering in the same ``response_format`` shapes (``verbose_json`` keeps the segments' timing, each segment's text translated). Errors with ``target``: before the audio is heard, a 400 naming the pair when ``language`` is given and no loaded translation model serves it, or naming the target when ``language`` is absent and no loaded model writes it; after the transcript, a 400 when ``language`` is absent and the ASR model reported none, or the language it heard has no served pair into ``target``; a 503 while the translation queue (32) is full; a 500 when the ASR model's verbose transcript does not parse or the translation worker panics. The caps check does not apply
   * - ``POST``
     - ``/translate``
     - LibreTranslate's route (needs ``--translate``): a JSON or form body ``{q, source, target, format?, api_key?}``, ``q`` a string or an array of strings, answered ``{"translatedText": ...}`` (an array for an array). Each input is split into sentences (``.``, ``!`` or ``?`` before a space, or a newline) and translated a sentence at a time, the separators kept. Errors are ``{"error": "..."}``: 400 for a missing field, a body that is neither a JSON object nor a form, a ``format`` other than ``text``, ``source: "auto"`` (no language detection), an unserved pair or input past 20000 characters; 503 while no translation model is loaded, the queue (32) is full or the server drains; 500 when the translation worker panics. A urlencoded form's repeated ``q`` (``q=a&q=b``) is an array; a multipart form carries one value a field. ``api_key`` is ignored
   * - ``GET``
     - ``/languages``
     - LibreTranslate's language list over every loaded translation model: ``[{"code", "name", "targets"}]``, codes sorted (``name`` is the language's English name where the translation facade knows it, else the code)
   * - ``POST``
     - ``/v1/audio/speech``
     - Text to speech (needs ``--tts``): ``{"model"?, "input", "voice"?, "speed"?, "response_format"?}``; ``model`` names the TTS model (none: the first; an id no model serves: 404), ``wav`` (default) is 16-bit PCM at the model's rate, ``pcm`` the raw samples, the compressed formats answer 400. One synthesis at a time a model, 16 queued
   * - ``POST``
     - ``/v1/audio/phonemes``
     - ``{"model"?, "input", "voice"?, "language"?}`` (``model`` as the speech route reads it; ``language`` names the dialect outright, over the voice's) gives the normalized text, the dialect the voice speaks (``lang``) and, per chunk a synthesis would take, its phoneme string --- empty for a text-reading model such as Pocket --- and ``marked``, the chunk with ``+`` before every stressed vowel for a Russian voice, empty otherwise (needs ``--tts``)
   * - ``GET``
     - ``/v1/stats``
     - Scheduler counters (``gen_tokens``, ``prefill_tokens``, TTFT, ``mtp_drafted`` / ``mtp_accepted``, the media counters), memory footprint, the hardware line, the ASR and speech worker state, the ``tts`` block while a speech model is configured, the ``translate`` block (queue counters and each translation model's state, kind, pair and load error) while a translation model is configured, ``gpu_cpu_passes``, and ``models[]`` --- one entry per slot with ``served``, ``served_note``, the towers it loaded and its cache counters
   * - ``GET``
     - ``/v1/streams``
     - Per-stream states and text tails, the prefix-cache chains, recent ASR jobs
   * - ``GET``
     - ``/v1/images``
     - Per-slot prepared-image (``.dlim``) inventory: source path, mapped flavor, each image's info
   * - ``POST``
     - ``/vad``
     - Silero speech spans over an uploaded clip --- the control page's waveform overlay (120 s at most)
   * - ``GET``
     - ``/catalog``
     - The curated model list with local presence, the ``asr`` tower row, the ``tts`` list, the box memory facts and the download state machine
   * - ``POST``
     - ``/catalog/download``
     - ``{"name": <entry>}`` --- start one catalog download (sha-verified; ``{"name", "tower": "vision"}`` / ``{"tower": "asr"}`` pull a tower, ``{"tower": "tts", "file": <file>}`` one file of the speech set)
   * - ``GET`` / ``POST``
     - ``/bake``
     - Read the bake state and log / bake the slot's prepared ``.dlim`` image through ``dasllama-convert`` (``POST`` is loopback-only)
   * - ``GET`` / ``POST``
     - ``/config``
     - The effective config with per-key source (``default`` / ``cli`` / ``toml``), the ``[[models]]`` roster and the GPU tier status / validate and save an authoritative TOML to the loaded config, or to ``~/.dasllama/dasllama-server.toml`` on a config-less start, applied on the next restart (``POST`` is loopback-only)
   * - ``GET``
     - ``/exchange``
     - The tune-sidecar exchange surface: policy, the consent state, the current sidecar's identity and share state
   * - ``GET``
     - ``/exchange/matches``
     - Live lookup of this box against the exchange (a network call --- seconds)
   * - ``POST``
     - ``/exchange/apply``
     - ``{"sha": ...}`` --- download, validate and adopt that sidecar, then drain and restart
   * - ``POST``
     - ``/exchange/submit``
     - Privacy-strip and submit this box's own tune to the exchange
   * - ``POST``
     - ``/exchange/retune``
     - Arm a local re-tune and restart --- the next boot races this box
   * - ``POST``
     - ``/exchange/consent``
     - ``{"accept": true|false}`` --- record the first-contact choice about contacting the exchange; replies ``{ok, accepted, restarting?}``, and an accept on an untuned or stale box drains and restarts the server so the boot resolver runs the lookup
   * - ``POST``
     - ``/gc``
     - Schedule a validated collection at the next lifecycle safe point; concurrent requests coalesce
   * - ``POST``
     - ``/cache/drop``
     - Loopback-only: drop every slot's prompt cache (donated pages and checkpoints) while the model stays loaded, so the next request prefills cold; 409 while streams are live
   * - ``POST``
     - ``/slots/{id}?action=save|restore|erase``
     - Loopback-only; a slot is a served model by its index in ``GET /v1/models``. ``save`` with ``{"filename": "<name>"}`` writes the context the slot's last finished request left under ``--slot-save-path``; ``restore`` reads one back into the slot's prompt cache, so the next request opening with those tokens prefills only what follows; ``erase`` drops the slot's prompt cache. 501 with no ``--slot-save-path``, 409 while a stream, an upload or an embedding request is in flight, 400 with the reason for anything the route does not take
   * - ``POST``
     - ``/restart``
     - Drain, then exit 4 --- the watchdog relaunches with the saved config
   * - ``POST``
     - ``/shutdown``
     - Stop admitting new work, drain, then exit

Unknown endpoints answer 404 through a catch-all that logs the method, the
path and the body head; known routes warn per ignored field.


Chat
----

.. code-block:: sh

   curl http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{
     "messages": [{"role": "user", "content": "Say hello in one word."}],
     "max_tokens": 16, "stream": false, "truncation": "auto"
   }'


Sampling parameters
-------------------

Both completion routes accept the OpenAI sampling fields plus the llama.cpp
extensions; an absent field keeps the greedy default.

.. list-table::
   :header-rows: 1
   :widths: 20 14 66

   * - Field
     - Default
     - Meaning
   * - ``temperature``
     - ``0``
     - ``<= 0`` is greedy argmax
   * - ``top_k``
     - ``0`` (off)
     - keep only the k highest logits
   * - ``top_p``
     - ``1`` (off)
     - nucleus: keep the smallest probability mass ``>= top_p``
   * - ``min_p``
     - ``0`` (off)
     - drop tokens with probability ``< min_p * max_prob``
   * - ``repeat_penalty``
     - ``1`` (off)
     - multiplicative repetition penalty over the recent window, once per unique token
   * - ``presence_penalty``
     - ``0``
     - flat logit subtraction for every distinct token in the recent window
   * - ``frequency_penalty``
     - ``0``
     - per-occurrence logit subtraction
   * - ``seed``
     - ``0``
     - non-zero is the stream's RNG seed, and the same request with the same seed reproduces; absent or ``0``, every request draws a seed of its own

The cutoffs shape the sampled distribution, so they act only with
``temperature > 0``; the penalties apply in greedy mode too.


Thinking and ``reasoning_content``
----------------------------------

``enable_thinking`` is tri-state. Absent, the model template's own default is
in force (Qwen3/3.5/3.6, GLM, gemma-4 and gpt-oss templates default on; a bare
Qwen Instruct branch defaults off); a present bool - top-level or the
llama.cpp spelling ``"chat_template_kwargs": {"enable_thinking": ...}`` -
overrides it. ``false`` on a ``<think>`` family appends the template's empty
think block so the model answers directly; ``false`` on gemma-4 prefills the
closed empty thought channel. A thinking reply's reasoning span comes back as
``reasoning_content`` with ``content`` clean of the family's markers: on the
message for buffered requests, and as ``delta.reasoning_content`` chunks,
streamed before the ``delta.content`` chunks, for ``stream: true``. The field is
absent when the model did not think.


Context truncation
------------------

An over-context rendered prompt returns 400. ``truncation: "auto"`` keeps the
system messages and the tools and drops the oldest complete user-led turns
until the prompt plus the requested ``max_tokens`` budget fits; when the
system, tools and latest turn cannot fit, the request still returns 400.
``finish_reason: "length"`` means generation consumed its output budget.


Tool / function calling
-----------------------

``/v1/chat/completions`` speaks the OpenAI function-calling protocol: pass
``tools`` (and ``tool_choice``: ``"none"`` disables, ``"required"`` acts as
``"auto"``, the forced-function object form is not honored), get back ``finish_reason: "tool_calls"`` with
``message.tool_calls``, send the results as ``role: "tool"`` messages, repeat.
Assistant ``tool_calls`` turns and ``role: "tool"`` results replay through the
chat template on each stateless resend, so agent loops (opencode, pi, ...) work
end to end. A thinking model that calls tools returns ``reasoning_content`` and
``tool_calls`` in one response.

The wire format follows the model family: **hermes** (Qwen2.5 / Qwen3 family -
a ``<tools>`` system block, ``<tool_call>`` JSON), **harmony** (gpt-oss -
developer-turn TypeScript namespace defs, commentary-channel recipient calls),
**gemma4** (gemma-4 - the declaration / call / response DSL), **mistral**
(v0.3 and the tekken templates - Mistral-Small 3.x, Magistral, Devstral:
``[AVAILABLE_TOOLS]`` defs, a ``[TOOL_CALLS]`` array) and
**llama_json** (llama-3.x - the whole reply is one ``{"name","parameters"}``
object, results on the ``ipython`` role). A model whose chat template declares
no tool format gets a 400. Streaming with tools puts the reply's text on the wire
as it comes and holds back only the family's call marker; the parsed calls arrive
as one ``delta.tool_calls`` chunk at finish; hermes, xml_function and gemma4 hold
at their call marker, llama_json at the call object's opening brace, mistral at the
call array's bracket. A family whose calls ride channels rather than a marker
(harmony) is framed whole at the finish.


Images
------

A slot started with ``--image-mmproj`` accepts the OpenAI content-parts image
form. The URL must be a ``data:`` URI - the server never fetches a remote URL:

.. code-block:: sh

   curl http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{
     "messages": [{"role": "user", "content": [
       {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,'"$(base64 < cats.jpg | tr -d '\n')"'"}},
       {"type": "text", "text": "What animals are in this picture?"}
     ]}], "max_tokens": 64
   }'

The image is decoded on a dedicated vision worker thread, and its soft-token rows
prefill between the text around it. The worker makes those rows too, except for a
``--family`` model, which makes them on the GPU as it reads the prompt, while the other
streams wait. Any user message may carry images, up to 16 images and clips a request. An
image's rows stay in the prefix cache as text does, so the next turn of a chat does not
encode it again. A slot with no vision arm answers 400, and ``usage.prompt_tokens`` counts
the soft-token rows as positions. The payload caps at 32 MB of file and 67 MP decoded.


Embeddings
----------

``input`` is a string or an array of strings. Each vector is ``model.config.dim``
floats from the decoder's last-layer hidden rows (post-final-norm), L2-normalized,
pooled the way the model's file asks: its ``pooling_type`` key names last-token
pooling for an embedding model such as Qwen3-Embedding (the row at the appended end
token, the way it was trained to be read) and is absent on a chat model, which is
read by the mean over positions. ``pooling`` (``"mean"`` | ``"cls"`` | ``"last"``)
overrides the file; ``dimensions`` keeps the leading components and renormalizes,
the Matryoshka read the Qwen3-Embedding family supports. An instruction prefix on
the query side ("Instruct: ...\nQuery: ...") is the client's text, as the API has no
field for it. A chat model used as an embedder gives **RAG-grade** vectors (good for
retrieval / similarity), not a substitute for a dedicated embedding model. See
:ref:`tutorial_dasLLAMA_embeddings` for the facade side.

A ``[[models]]`` entry whose GGUF names its pooling (the ``<arch>.pooling_type`` key)
is an embedding model: it loads once on a worker thread of its own - never as an
engine slot - and its requests queue to that worker, which computes the inputs'
vectors in batched forwards, the texts packed into one window up to its token budget
and into further windows past it, while a chat stream on the same server decodes on. Its
context is the entry's ``ctx``; unset, the file's trained context capped at 8192 tokens. It
is listed on ``/v1/models`` under its roster name and reported in the ``embed`` block
of ``/v1/stats``; a worker that cannot load it is logged and the model serves nothing.
A chat model named in the request computes its vectors on the engine, in-handler; one a family
serves makes none, and ``--family none`` keeps it on the engine.

.. code-block:: sh

   curl http://127.0.0.1:8080/v1/embeddings -H 'Content-Type: application/json' -d '{
     "input": ["the quick brown fox", "a lazy dog"]
   }'
   # -> {"object":"list","data":[{"object":"embedding","embedding":[...],"index":0}, ...],
   #     "model":"...","usage":{"prompt_tokens":N,"total_tokens":N}}


Transcription (with ``--asr``)
------------------------------

.. code-block:: sh

   curl http://127.0.0.1:8080/v1/audio/transcriptions \
     -F file=@audio.wav -F response_format=verbose_json

ASR work runs on its own worker threads beside the HTTP tick and the LLM
scheduler. Requests beyond the worker count wait in a bounded queue (32
uploads; then 503).


Supervised deployment
=====================

The server runs under the shared watchdog in ``utils/watchdog/``, in the
release bundle and in a JIT deployment alike. The watchdog needs no arguments:
in the bundle it finds the baked exe beside it (``watchdog.json`` names
``dasllama-server`` among the bundle's programs), in a JIT deployment
``main.das`` beside ``bin/Release/daslang.exe``. ``watchdog.json`` also pins the
name, turns the tray on, names ``tray.ico`` as its mark, and points the state
directory at ``~/.dasllama``, so the watchdog's log lands in
``~/.dasllama/logs/dasllama-watchdog.log``. From the source tree the watchdog
does not sit beside the script, so pass ``--cwd``::

   bin/Release/watchdog.exe --cwd utils/dasllama-server --jit-stack

The first JIT start on an untuned box writes the tune sidecar and exits with
code 3; the watchdog recognizes that bootstrap exit and relaunches. It writes
rotating JSON-line logs, polls ``/v1/models``, and after a crash copies the
minidump with the matching JIT artifacts, tune manifest and log into
``~/.dasllama/logs/crashes/``, then restarts with bounded exponential backoff.

``daspkg release --root utils/dasllama-server --out <dir>`` bakes the server
into a standalone bundle: the exe, the shared modules and runtime libraries it
needs, ``watchdog`` beside it, ``dasllama-cli``, ``watchdog.json``,
``control.html`` and ``tray.ico``. Plain ``release`` tunes
the kernels on the build box and ships that box's sidecar; ``release --fat
x86-avx2`` (``arm-neon`` on arm64) is what the public download is built from.
The config and the tune sidecar live under ``~/.dasllama``, so an upgrade
unpacked over the old bundle keeps them; stop a running server first - Windows
locks the DLLs.


Testing
=======

The tests in the tool directory are model-gated and JIT-only: they skip
cleanly when the GGUF is absent (set ``DASLLAMA_MODELS_DIR``, one of the knobs
in :ref:`the dasLLAMA knob reference <dasllama_env>`)::

   bin/daslang -jit dastest/dastest.das -- --test utils/dasllama-server/test_openai_server.das

- ``test_openai_server.das`` --- endpoint conformance (``/v1/models``,
  ``/v1/embeddings``, buffered chat, the tools-unsupported 400, the
  unknown-endpoint 404) over the real dashv HTTP client, plus model-free
  ``parse_tool_calls`` unit tests; needs ``tinyllama-1.1b-chat-v1.0.Q8_0.gguf``.
- ``test_openai_server_stream.das`` --- SSE chunk framing, the over-long-prompt
  400, two concurrent clients batching on one server, mid-generation
  disconnect eviction, the prefix cache returning an identical completion for a
  repeated request; needs ``SmolLM2-135M-Instruct-Q8_0.gguf``.
- ``test_openai_server_vision.das`` --- the image route end to end on
  gemma-4-12B with its mmproj and the coco cats jpeg.
- ``test_openai_server_speech.das`` --- the speech route end to end on a
  TTS-only boot; needs ``kitten-nano.gguf`` and the front-end packs beside it.
- ``test_openai_server_audio.das`` and ``test_openai_server_think.das`` --- the
  native-audio content parts and the thinking control.
- ``test_openai_server_mtp.das`` --- the self-speculation default: a
  NextN-headed slot whose file has no catalog ``serve_mtp`` row decodes plain at one
  stream on Metal, at four and on the CPU, an explicit ``mtp`` wins either way, a head-less model with no
  drafter beside it serves plain; a ``--family`` slot drafts unasked on Metal, CUDA or a Vulkan
  device; the Metal cells skip on a box with no Metal backend; needs ``Qwen3.5-0.8B-MTP-Q8_0.gguf``, ``Qwen3.5-0.8B-Q8_0.gguf`` and the TinyLlama file.
- ``test_exchange_client.das``, ``test_model_catalog.das``,
  ``test_setup_mode.das`` --- model-free: the sidecar exchange client against a
  fake exchange, the catalog-table invariants, a slotless setup-mode boot.
- ``test_slot_served.das``, ``test_model_override.das``,
  ``test_worker_dispatch.das``, ``test_server_flags.das`` --- model-free: every
  ``served`` / ``served_note`` arm, the ``--model``-over-roster override, the
  media worker's dispatch under the job queue, the flag-presence test behind
  the config surface's provenance and the self-speculation default's rule.
- ``tests/`` --- the control page itself under Playwright (Node + chromium),
  against JSON/SSE fixtures captured from a real server; ``npm ci && npx
  playwright test`` in that directory.

``scheduler_bench.das`` (same directory) measures the serving latencies through
the scheduler seam: tok/s, TTFT and inter-token percentiles against batch size,
the decode stall per prefill chunk size, and warm against cold TTFT for the
prefix cache.


Not yet implemented
===================

On the media path: remote ``image_url`` fetches.
