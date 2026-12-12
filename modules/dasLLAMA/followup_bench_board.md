# Bench tools and board - follow-up work

Planned work on the benchmark rig, its reference tools, its probes and the board rows under `performance/records/`.

Rules: `REVIEW_FOLLOWUP.md`.

# Board rows owed at the release re-mint

## Kitten reference rows speak another voice

**Code:** `performance/records/annotations.json`; the `kittentts` rows of `performance/records/epyc9r14.json`,
`performance/records/gnr.json` and `performance/records/graviton4.json`.
**Problem:** These reference rows speak the pack's Kiki voice where the das rows speak Bella, so their walls time other
work, and `held` entries keep them off the board.
**Done when:** the release re-mint takes the three boxes' kitten pairs in the pack's own voice with
`performance/gen_bench_records.das` `--workload tts`, and the `held` entries go in the same change.

## GigaAM cell and its references have no row

**Code:** the `GigaAM v3 e2e-RNNT` entry of `asr_catalog` (`performance/profile_common.das`).
**Problem:** No board record carries the das cell, the `crispasr` references or the `onnx` reference of this model.
**Done when:** the release re-mint runs the ASR workload over GigaAM on every board box that can mint it, and each
record holds the das row and every reference that box's rig builds.

## The CUDA leg has no board row

**Code:** `performance/gen_bench_records.das` (`--legs cuda`, `--ref-cuda`), `benchmarks/setup_lcpp_ref.das`.
**Problem:** No file under `performance/records/` carries a `cuda` row, and the reference-build tool has no CUDA flavor,
so every CUDA-home figure comes from a debug run of `benchmarks/lcpp_bench.das`.
**Done when:** `benchmarks/setup_lcpp_ref.das` builds a CUDA flavor at the reference pin, and the CUDA board boxes'
records carry the leg's rows beside their Vulkan rows.

## zen4's integrated GPU has no Vulkan row

**Code:** `performance/records/zen4.json`, `performance/gen_bench_records.das` (`--legs vulkan`).
**Problem:** The box's record holds CPU rows alone, though its Radeon 760M serves the stocked files on the Vulkan home.
**Done when:** the release re-mint lands the box's Vulkan rows, with a `llama-batched-bench` built beside the Vulkan
reference (`benchmarks/setup_lcpp_ref.das`) so the reference's batched row lands too.

## Metal ASR rows time a retired lane

**Code:** `performance/records/annotations.json`, the `metal` ASR and audio-chat rows of `performance/records/m5.json`
and `performance/records/m1.json`; `set_asr_tower_fp32`.
**Problem:** These rows timed the towers' f32 planes, while the Metal exact lane now serves f16 halfwords, so `held`
entries keep them off the board.
**Done when:** the rows are re-minted at a release boundary and their `held` entries are dropped.

## Pocket English rows read replaced files

**Code:** the `pocket-tts-en-q8.gguf` and `pocket-tts-en-kq.gguf` rows of `performance/records/epyc9r14.json`,
`performance/records/gnr.json`, `performance/records/graviton4.json` and `performance/records/m5.json`.
**Problem:** Both files were re-minted with new driver keys and a new sha256, so the board rows time the files they
replace.
**Done when:** the release re-mint runs the TTS workload over the two files on each of the four boxes.

## The discrete homes have no TTS rows

**Code:** the TTS pass of `performance/gen_bench_records.das` (`--legs vulkan`, `--legs cuda`, `tts_catalog`).
**Problem:** The rig runs a das TTS cell on both discrete legs beside the family's torch package, but no board record
holds a `vulkan` or `cuda` TTS row.
**Done when:** a discrete board box's record carries each catalog model's `vulkan` and `cuda` TTS rows.

## Discrete routed rows predate the f16 router

**Code:** `performance/records/rtx5060ti.json`, `performance/records/rtxpro4500.json`;
`ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token`.
**Problem:** The routed models' Vulkan and CUDA rows were minted while the router read f32 rows; the router now reads
f16 rows under an input rounded to a half.
**Done when:** the release re-mint takes every routed model's rows on both legs.

## The M4 board lacks its Metal media rows

**Code:** `performance/records/m4.json`.
**Problem:** The Metal ASR rows (whisper tiny and large-v3-turbo, Canary-Qwen, Qwen3-ASR, Qwen3-Omni, gemma-4 E2B) and
the gemma-4 E2B and E4B image rows were withdrawn for a fresh-sidecar mint, and the record has no das `metal` row
for them.
**Done when:** an M4 box mints those rows on a fresh sidecar and `performance/records/m4.json` carries them.

# New board cells

## No cell reaches two CUDA default routes

**Code:** `performance/gen_bench_records.das`, the Qwen4-35B-A3B spec in `performance/model_specs.das`,
`default_kv_dtype_for`, `FP4_RUNG_SM`, `crd_mmq_split`.
**Problem:** No spawned cell serves a Qwen4 model under `auto` on a Blackwell card, where its sessions and mirror run
in nvfp4, and none runs a window whose Q8_0 MMQ site splits.
**Done when:** a spawned cell reaches each route on a CUDA board box, its rows owed by the release re-mint.

## The plain decode row has no sampler

**Code:** `benchmarks/lcpp_bench.das` (`--mtp-temp` and its top-k and top-p twins).
**Problem:** The sampler knobs serve only the speculative A/B, so no board row records a sampled decode rate.
**Done when:** the plain tg row takes a temperature, a top-k and a top-p, and a sampled tg cell sits beside the
greedy one.

## No cell serves a low-bit format

**Code:** `performance/gen_bench_records.das`; the Bonsai, Ternary-Bonsai and TriLM specs in
`performance/model_specs.das`.
**Problem:** All four homes serve `q20`, `q10`, `iq1s`, `iq1m`, `tq2` and `tq1`, but no spawned cell runs a file that
stores any of them.
**Done when:** a spawned cell runs one catalogued low-bit file and its rows are minted on every board box.

## No image turn on a hyper-connection model

**Code:** `performance/gen_bench_records.das`, the Qwen4-35B-A3B spec in `performance/model_specs.das`,
`embd_pre_stack`.
**Problem:** The rig runs an image-chat cell only on a spec with an mmproj companion, and no hyper-connection spec has
one, so no cell's input reaches the embedding prefill's pre-stack step.
**Done when:** the Qwen4-35B-A3B spec names its mmproj companion and an image-chat cell runs on it.

## No rig cell runs a Metal DFlash2 round

**Code:** `performance/gen_bench_records.das`, `PROFILE.md`, `dflash_float_fmt`;
`ARCHITECTURE_GPU_MTP_ROUND.md#pass-ahead`, `#mtp-dn-fold`, `#walk-split`.
**Problem:** No spawned cell runs a block drafter, so the Metal round's pass ahead, recurrent fold, split walk and
Q4_K drafter planes have no rig row.
**Done when:** a spawned cell runs a DFlash2 round on a Metal box and its rows are minted.

## Parakeet has no GPU reference pair

**Code:** `asr_gpu_pair_tool` (`performance/profile_common.das`), `run_asr_cli`, `performance/gen_bench_records.das`.
**Problem:** `parakeet-cli` runs only its CPU arm (`-ng`) on the board, though its Metal arm is faster, so the das
Metal parakeet rows have no GPU reference beside them.
**Done when:** `asr_gpu_pair_tool` admits `parakeet-cli` and the Apple boards carry its Metal rows.

## CUDA audio towers have no board cell

**Code:** the ASR pass of `performance/gen_bench_records.das`, `asr_catalog`, `harness/asr_stage_probe.das`.
**Problem:** The ASR cells spawn on the CPU, Accelerate and Metal legs alone and the catalog carries gemma-4 E2B
alone, so no board row prices the CUDA audio towers or the gemma-4 E4B audio tail.
**Done when:** a CUDA-leg ASR cell and an E4B audio cell exist, with rows minted on a CUDA board box.

# Host memory readings

## The load probe reads memory on Linux only

**Code:** `harness/load_probe.das`.
**Problem:** The probe reads resident and peak memory from `/proc/self/status`, so on Windows and macOS it cannot
report what a load holds on the host.
**Done when:** the probe prints the resident set and the peak footprint on Windows, macOS and Linux.

## Two host-memory changes have no reading

**Code:** `default_kv_dtype_for`, `make_encoder_state`, `dasllama/dasllama_gpu_resident.das`;
`ARCHITECTURE_ENGINE_MEMORY.md`.
**Problem:** No reading gives the host footprint of a Qwen4 session in nvfp4 against f16, nor what dropping a GPU
tower's CPU scratch and the token table's hot-pool room saves on the host.
**Done when:** the peak footprint and resident memory after load are read for both on every home and stated in
`ARCHITECTURE_ENGINE_MEMORY.md`.

# Records rig fixes

## Remote desktop is stamped from the daemon

**Code:** `platform_remote_desktop`, `process_listed` (`performance/profile_common.das`), `performance/REVIEW.das`.
**Problem:** The probe stamps `parsec` when the daemon runs at all, though only a live session taints a measurement,
and `performance/REVIEW.das` refuses every stored row not stamped `off`.
**Done when:** the probe stamps `off` unless a client is connected, and names the product only then.

## The oracle cools for a fixed time

**Code:** `oracle_settle` and `settle` in `performance/gen_bench_records.das`.
**Problem:** The oracle idles a fixed number of seconds before each timed cell, too long on a cool box and maybe too
short on a hot one, and the Vulkan boards' cold first read is not instrumented.
**Done when:** a timed cell waits, with a cap, until `NSProcessInfo` reports a nominal thermal state, and the Vulkan
legs read an equivalent signal.

## A shallow llama.cpp clone fails late

**Code:** `benchmarks/setup_lcpp_ref.das`, `benchmarks/asr/patches/mtmd-timing.patch`, `BRINGUP.md`.
**Problem:** The patch applies by three-way merge, so a shallow `--src` fails on a missing blob after the worktree
is made, and `BRINGUP.md` carries the trap as prose.
**Done when:** the tool refuses a shallow `--src` by name before it makes the worktree, printing the unshallow fetch
line, and the `BRINGUP.md` paragraph goes.

## ASR and TTS cells keep the best rep only

**Code:** the `--asr` and `--tts` cells of `benchmarks/lcpp_bench.das`, `BenchTest`,
`tests/test_bench_records_schema.das`.
**Problem:** The cells keep the minimum over their reps and the record row carries that one wall, so no reading
built from them can give a per-rep spread.
**Done when:** the cells print every rep's wall, `BenchTest` carries the reps, and the recorder and the schema test
read them back.

## Server reference rows pool their prompts

**Code:** `ARCHITECTURE_MEASUREMENT_REFERENCE_ROWS.md#cuda-reference-rows`, `harness/dflash_probe.das`.
**Problem:** The `llama-server` reference rows pool the prompts' second turns into one rate, so they carry no spread
where `harness/dflash_probe.das` prints each prompt's.
**Done when:** the recipe keeps each prompt's `predicted_per_second` beside the pooled rate.
