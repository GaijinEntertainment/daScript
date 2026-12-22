# Server - follow-up work

The server's API, its config keys and its bundle, and the engine entry points they call.

Rules: `REVIEW_FOLLOWUP.md`.

# Config and API

## The GET /config fixtures are stale

**Code:** `CONFIG_KEYS` (`utils/dasllama-server/main.das`), the captured `config.json` and `config_tts.json`.
**Problem:** Both captured fixtures miss keys the route answers (`kv_fixed`, `turn_close`, `mtp_accept`,
`draft_confidence`, `mtp_depth`, `mtp_calls_only`) and keep four it no longer has, and nothing fails when a key lands
without a re-capture.
**Done when:** Both fixtures are re-captured with the boots their README names, and a `utils/dasllama-server/REVIEW.das`
check holds every `CONFIG_KEYS` entry to `config.json`'s sources.

## One turn-close switch means two things

**Code:** `turn_close` (`dasllama/dasllama_env.das`, `modules/dasLLAMA_LLM/dasllama_llm/dasllama_scheduler.das`), `DASLLAMA_TURN_CLOSE`.
**Problem:** The switch both runs the closing tokens in line and decides whether a finished turn is kept, so off on a
paged slot drops the turn (slot save and the next turn's attach fail), while a device-home slot ignores it.
**Done when:** The knob is gone: a finished turn is kept on every slot kind, and the closing tokens run in line only
where a measurement shows it pays, else they ride the next turn's prompt window.

## The tokenizer ignores the parse_special flag

**Code:** `encode` (`dasllama/dasllama_core.das`), `encode_` (`dasllama/dasllama_common.das`),
`dasllama/dasllama_tokenizer.das`.
**Problem:** `encode` takes a `parse_special` flag and ignores it, so control-token spellings in text never become
special tokens, and every caller assembles specials by id.
**Done when:** The tokenizer honors the flag, and the callers that assemble specials by id use it instead.

# Bundle

## The server bundle ships a static watchdog exe

**Code:** `release_include_tool("watchdog")` in `utils/dasllama-server/.das_package`.
**Problem:** The watchdog ships as a statically linked exe beside a server baked against the shared runtime libraries,
and the Vulkan module ships in the macOS bundle, where it only backs the tier probe.
**Done when:** The watchdog is baked against the shared runtime as the server is, and the macOS bundle leaves the Vulkan
module out.
