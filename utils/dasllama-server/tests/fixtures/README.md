# Captured fixtures for the control-page suite

Every file here - JSON, SSE, and the one captured WAV - came off a REAL
dasllama-server run, except any row marked hand-composed, so the page is
tested against the wire shapes the server actually emits. If an endpoint's
schema changes, re-capture rather than edit.

## Regenerating

Start a roster server on a free port (any two small GGUFs; `smol` must be the
default entry, `tiny` a `backend = "cpu"` second slot - models-panel specs
key on slot names). Put the two GGUFs (or symlinks to them) in a scratch
directory and point the config at that: `/config`'s `status.model_files`
lists the served model's whole directory, and a personal model library does
not belong in a fixture.

```sh
bin/daslang -jit utils/dasllama-server/main.das -- --config capture-server.toml --affinity -1
```

(`--affinity -1` on the command line is what makes the `affinity` key read `cli` in every
`/config` capture - keep it, or the config fixtures move for no reason.)

Run the capture under an empty `HOME` (`HOME=<empty dir> bin/daslang ...`, with
`DAS_TUNE_MANIFEST` given as an absolute path): `status.model_files` also lists the per-user
models directory, and whatever sits in yours does not belong in a fixture.

with `capture-server.toml`:

```toml
model = "<models>/SmolLM2-135M-Instruct-Q8_0.gguf"
port = 18132
streams = 4
max_tokens = 64

[[models]]
name = "smol"
path = "<models>/SmolLM2-135M-Instruct-Q8_0.gguf"
default = true

[[models]]
name = "tiny"
path = "<models>/tinyllama-1.1b-chat-v1.0.Q8_0.gguf"
backend = "cpu"
```

Then capture (`B=http://127.0.0.1:18132`):

| File | Command |
|---|---|
| `stats_multi.json` | `curl $B/v1/stats` (idle) |
| `stats_cpu_pass.json` | on a box whose GPU serves `smol` whole (the Vulkan whole-model driver): `curl -X POST $B/v1/embeddings -d '{"input":"hi"}'`, then `curl $B/v1/stats` - the embeddings session is host-cached, so its one call runs on the CPU and `gpu_cpu_passes` carries a real `{reason, words, count}` entry |
| `stats.json` | `stats_multi.json` with `models` cut to the active slot (a single-model server serves the same shape with one entry) |
| `streams_idle.json` | `curl $B/v1/streams` (idle) |
| `streams_active.json` | fire 2 concurrent chats (`max_tokens: 128`), then `curl $B/v1/streams` mid-flight; re-poll until one stream is `decoding`. Re-send one finished prompt first so `cache` carries a chain |
| `config.json` | `curl $B/config` |
| `exchange.json` | `curl $B/exchange` (a box with a fresh local tune -> the local-unshared state) |
| `bench_idle.json` / `bench_done.json` | `curl $B/bench` before / after a run of the in-process mode - the roster server above (an in-tree `-jit` server, so the result reads `"exec":"jit"`; on an M1 Max the default slot serves on Metal, and the result says so) started with no `lcpp_bin`, `curl -X POST $B/bench`, then the GET once `state` reads `done` (a second or two on `smol`). The model path inside `ref_cmd` is the one edit, normalized like every other fixture's |
| `bench_done_batched.json` | the same in-process run as `bench_done.json`, on the roster server above: `curl -X POST $B/bench`, then the GET once `state` reads `done`. A slot serving two streams or more adds the batched row's three keys (`ours_tgb`, `tgb_sd`, `npl`), its `tg128@4` log lines, and the `llama-batched-bench` line after the `;` in `ref_cmd` - the roster's `streams = 4` slot does. The model path inside `ref_cmd` is the one edit, normalized like every other fixture's |
| `bench_failed.json` | the A/B mode: the same roster server started with `lcpp_bin` set to a path that holds no llama-bench - a top-level key, above the `[[models]]` tables, or TOML files it under the last table (a source-tree daslang is what makes the mode `ab`), `curl -X POST $B/bench`, then the GET once it fails. The child run fails at the tune gate on a box where the bench script has no tune, and on the missing reference rows otherwise; either is the state `bench_failed` pins |
| `exchange_matches.json` (hits) | run the test_exchange_client-style fake exchange on 18131, launch the server with `DASLLAMA_EXCHANGE_URL=http://127.0.0.1:18131`, then `curl $B/exchange/matches` - the hits pass through the server's real transform. `exchange_matches_unreachable.json` = same call with nothing on 18131 |
| `images.json` | `curl $B/v1/images` |
| `activate_response.json` | `curl -X POST $B/v1/models/activate -d '{"model":"tiny"}'` (idle server) |
| `sse_chat.txt` | `curl -N $B/v1/chat/completions -d '{"messages":[{"role":"user","content":"hi"}],"stream":true,"max_tokens":24}'` - raw bytes, keep the exact framing |
| `sse_think.txt` | same against a thinking model, or a capture that carries `delta.reasoning_content` chunks |

Speech fixtures (the same server, restarted with
`--tts <models>/kitten-nano.gguf` beside its `tts_g2p.bin` + `tts_postag.bin`;
`S=$B/v1/audio/speech`):

| File | Command |
|---|---|
| `stats_tts.json` | `curl $B/v1/stats` after a synthesis or two - the `tts` block (voices, sample rate, lane, the `cloning` / `speed` / `lang` facts of the served family) rides the full stats shape |
| `stats_tts_failed.json` | `curl $B/v1/stats` on a boot whose whole `--tts` file set is THERE but whose worker cannot load it - copy `kitten-nano.gguf` + `tts_postag.bin` into a scratch dir and write a `tts_g2p.bin` of ten bytes, `TG2P` then a version byte of 1 (an ordinary upgrade leaves exactly that), then boot `--tts <scratch>/kitten-nano.gguf --config <a one-key toml>` with no `--model`. The `tts` block with `ready: false`, empty `voices`, the requested `lane`, and the loader's own `error`, which the speech card prints instead of the studio. A file that is simply ABSENT is a different path - `configure_tts` drops the route before the worker starts, and the block never appears |
| `config_tts.json` | `curl $B/config` on that same boot - the `tts` path and `tts_lane` as the speech studio's offer card reads them |
| `speech.wav` | `curl -X POST $S -d '{"input":"Hi.","voice":"expr-voice-2-f","response_format":"wav"}' -o speech.wav` - raw bytes, keep the exact RIFF header. Say ONE short word: the answer is uncompressed 16-bit PCM, so every second costs ~48 KB |
| `speech_error.json` | `curl -X POST $S -d '{"input":"Hi.","response_format":"mp3"}'` (the declined-format 400 body) |
| `phonemes.json` | `curl -X POST $B/v1/audio/phonemes -d '{"input":"Dr. Chen paid $12. The quick brown fox jumps over the lazy dog."}'` - the front-end document the studio draws under the waveform. Say something the normalizer REWRITES and that chunks in two, so the panel's specs see both halves |

`sse_expected.json` pairs the SSE captures with the text the page must render:
`{content, think, think_content}` = the concatenated `delta.content` of
`sse_chat.txt`, and the concatenated `delta.reasoning_content` /
`delta.content` of `sse_think.txt`. Update it whenever the SSE captures move.

Catalog/setup fixtures (same server, booted with NO model for the setup ones):

| File | Command |
|---|---|
| `stats_setup.json` | `curl $B/v1/stats` on a no-model (setup mode) boot |
| `catalog_idle.json` | `bin/daslang -jit utils/dasllama-server/tests/fixtures/capture_catalog.das -- --presence <dir> catalog_idle.json` (repo root) over a scratch dir holding SYMLINKS to exactly what the fixture must read present: the entries and companions the committed fixture shows present, plus `kitten-nano.gguf` and the two English packs `tts_g2p.bin` + `tts_postag.bin`, and NOT the Russian pack `tts_g2p_ru.bin`, so the speech card's enable state is captured rather than derived: the card offers the enable once the packs the model's row names (`packs`) are present, and the fixture holds a listed pack the model does not read. Symlink, never copy - a personal model library does not belong in a fixture, and neither does a second copy of one |
| `catalog_empty.json` | the same rail with `--presence <dir> catalog_empty.json` over an EMPTY scratch dir: every entry, the ASR tower and the whole speech set absent - the document the download offers are read from |
| `catalog_downloading.json` + `catalog_done.json` | `bin/daslang -jit utils/dasllama-server/tests/fixtures/capture_catalog.das` (repo root) - boots a setup server on a scratch dir, downloads the smallest card FOR REAL, snapshots `/catalog` mid-flight and after it lands, normalizes paths, deletes the scratch download |
| `catalog_refusal.json` | `POST $B/catalog/download` for a second entry while one runs (the 409 body) |

After capture, mechanically normalize machine-local paths (model dirs ->
`D:/models`, the capture TOML path -> `D:/models/dasllama-server.toml`, the capture user's
home -> `C:/Users/user`; a `/catalog` capture's scratch models dir maps to
`C:\Users\user\.dasllama\models`, the home-relative default those fixtures record, exactly as
`capture_catalog.das` does it) -
paths are the ONE permitted edit; every other byte stays as served. The
hardware/box identity lines stay as captured.
