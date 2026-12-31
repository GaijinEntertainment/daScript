# Tuning dasLLAMA for this box

How to produce a per-box performance profile - which kernel backend, which loop-hint
permutation per kernel, which token-block / L2 budget, how many threads - and how to measure
without fooling yourself. The second part is the important one: **the make-or-break of any
tuner is measurement, not codegen.** Every "breakthrough" we later retracted was a
measurement artifact; every real win survived the discipline below.

Finish bring-up before tuning - tuning an incorrect kernel is worse than pointless. For the
tune *framework* itself (the `[tune]`/`[tune_scope]`/`[tune_policy]` annotations, the manifest format, the mode
contract) see `doc/source/reference/tune.rst`; this doc is the dasLLAMA-specific application of
it plus the measurement discipline.

---

## Zero-config: `dasllama-server` tunes itself

The everyday path needs no manual step. `dasllama/dasllama_tune_scope.das` declares the
`[tune_scope(name = "dasllama", tuner = "../harness/dasllama_tuner.das", defaults =
"../performance/defaults")]` every engine module requires, so each `[tune]` and `[tuned]`
kernel resolves its winner at compile time from the app's sidecar (`<app>.tune.json` beside
the root script; `DAS_TUNE_MANIFEST` overrides), else from the shipped profile for this box's
CPU class. A box its class profile covers is done at its first compile: no tuner, no sidecar,
no relaunch. A box the profile covers only partly, or not at all, runs `dasllama_tuner` at
first start under the default `auto` policy - it races only the families the profile could
not answer, writes the sidecar, and relaunches with the winners; thereafter the app starts
directly and logs the tune status. `--tune` forces a full re-mint, `--tune-only <family>`
re-mints one family (`gpu_knees`: the raced GPU knobs alone, a minute or two); `DAS_TUNE_POLICY=error` skips per-start tuning while developing (it
prints the tuner command instead).

`dasllama-cli` (`utils/dasllama-server/cli.das`) needs no per-app scope declaration either,
since requiring dasLLAMA pulls in its `[tune_scope]`: every subcommand gets the same `auto`
policy by default. The sidecar is per app, so each app mints what the shipped profile leaves
unanswered on its own first start.

The profiling suite drivers (`performance/gen_profile.das`, `performance/gen_asr_profile.das`)
carry the same policy - an untuned box tunes itself before the first measurement, and the
profile's platform block records the stamp provenance (`"tune"`: `fname=suffix (manifest|
fallback|reference)`), so fallback-tier numbers can never masquerade as tuned ones. (This
happened: a deleted manifest silently cost ~5% prefill across a whole published M1 sweep.)
Set `DASLLAMA_CONFIRM_MODEL=<q8 gguf>` so a divergent crown must prove itself in real prefill.
The tuner benches declined perms ONCE (they share the reference body) - a foreign-ISA grid
(arm64 skipping the x64 legs) tunes in ~1 minute, and the winner-picker no longer gets N
noise-lottery tickets for one body.

`dasllama_tuner` runs both halves of the mint - `gen_tune_probe` for the `[tune]` generator
grid, then `tune_kernels` for the `[tuned]` loop hints and the runtime knob snapshot - and
stamps each half's wall into the sidecar's provenance (`mint_gen_ms`, `mint_kernels_ms`,
`mint_total_ms`). What the zero-config path does not do is measure: the backend, thread and
token-block choices a box profile records, and the discipline that makes such a measurement
mean anything, are the hands-on story - read on.

---

## The tunable axes

| Axis | Knob | Bound when | Consumer |
|---|---|---|---|
| Kernel backend (ISA) | auto by priority; `pin_kernel_backend(name)` for A/B; loader picks repack backends; profile `runtime.backend` pins | runtime | `matmul_q8q8*` wrappers |
| Batch backend (hybrid) | `select_batch_backend(name)` / profile `runtime.batch_backend` / env `DASLLAMA_PIN_BATCH_BACKEND` (benches) - overrides ONLY the batch-shaped slots (prefill GEMM + mx4 batch) from a layout-compatible donor, GEMV slots stay with `runtime.backend`. For boxes where decode and prefill prefer different backends (e.g. portable GEMV + a row-major donor's batch). Survives load-time re-select | runtime | the batch matmul wrappers |
| Loop hints per kernel (`vectorize_width` x `unroll_count`) | the sidecar's `"kernels"` keys, read at **compile time** by `[tuned]` | compile (JIT re-keys automatically) | all 24 swept `[tuned]` kernels: dot, axpy, add/mul/scale_inplace, copy_floats, softmax(+_sink - mirrored, not swept separately), rmsnorm, dot_q8q8, dot_mx4q8, quantize_q8_0_into_ptr, quantize_q8_0_bs_into_ptr, rope_scaled_neox_tab, gemm_f32_uk_4x16, dot_q8q8_laneq4x4, the f16 codec set (dot_f16, axpy_f16, cvt_f32_to_f16, cvt_f16_to_f32), and the q8 KV-codec set (dot_q8kv, dot_q8q8kv, axpy_q8kv, cvt_q8kv_to_f32, quantize_q8kv_row) |
| Gen GEMM tile family (manifest) | `gen_tune_probe` (the first half of the scope's tuner `harness/dasllama_tuner.das` - run by the default `auto` policy / `--tune`, or by hand with `DAS_TUNE_MODE=tune`) benches the `[tune_perm]` grid and writes the winner to `<das_root>/dasllama.tune.json` - **guarded by the e2e confirm pass**: a winner that diverges from the per-ISA fallback must beat it in a real-model prefill A/B (`DASLLAMA_CONFIRM_MODEL=<q8 gguf>`, interleaved, challenger needs >x1.02, else the fallback stays pinned). The guard exists because the 1-core fixture regime CAN crown an e2e loser (SPR: amx won the tile bench, lost prefill ~2x; M1: a +3.3%-iso shape made only +2.0% e2e - rejected) | compile (stamp at `[tune]`) | `q8q8_tile_gen` + companions (the gen batch/gemv kernels) |
| K-quant tile families (manifest, per format) | the same `gen_tune_probe` tune run benches each kq family's own grid (mr x nrsplit per ISA tier) and writes `k4q8_tile_gen` / `k5q8_tile_gen` / `k6q8_tile_gen` entries - tile-best wins (the kq gemv is nrsplit-independent; same-mr rows share its plane), no child confirm pass (a vector stamp only moves that format's plane interleave; an `amx_bf16` stamp also moves prefill onto the bf16 envelope, held by the race's envelope gate alone; decode stays DRAM-bound - e2e-validated when the split landed: M1 mr4 = pp +10/+26/+22% on Q4_K_M/Q5_K_M/Q6_K, tg flat, MoE pp -3%; kq v2 lifted k4 pp512 to 0.88-0.95x upstream on a CLEAN box (das 151-163 vs upstream 172 - the earlier 158-vs-158 'parity' was two load-depressed reads coinciding) and MoE to 1.34x; the k5/k6 v2 port took Q5/Q6 pp to 0.84x/0.80x; kq v3 (panel-scratch byte-expanded tiles, 2026-07-12 PM) then took Q5 pp to 150-168 (1.14-1.28x upstream) and Q6 to 140-143 (1.01-1.03x), tg at v2 parity - the tile reads a byte panel unpacked per (group, token-block) while the DRAM planes stay packed (decode is model-level DRAM-bound: pure byte planes cost tg -30%). Iso (M1): tile k4 95 / k5 89 / k6 76 GMAC/s at the probe's x16 amortization, gemv 64 / 27.5 / 34.5 unchanged) | compile (stamp at `[tune]`) | `k{4,5,6}q8_tile_gen` + their gemv/layout companions (each format's planes take their OWN mr) |
| Token block `TB` | `set_q8_token_block(n)` (default 128) / profile `runtime.q8_token_block` | runtime | the repack-tier batch kernel only; a bf16 tile walk reads it floored at 512 and rounded down to whole 32-token tiles (`ARCHITECTURE_CPU_KERNELS_TILES.md#amx-bf16-tile`); `set_bf16_token_block_floor(n)` moves the floor for an instrument that races blocks under it (`harness/token_block_race.das`) |
| L2 budget (TB cliff guard) | `set_q8_l2_budget(bytes)` (default 4 MB - provisional, one M1 Max) / profile `runtime.q8_l2_budget` | runtime | `effective_token_block(tb, n) = clamp(tb, 1, budget/n)` (dasllama_math.das); a bf16 tile walk reads no budget |
| Work-proportional dispatch | `set_target_chunk_work` (MACs per dispatch chunk, default 1 = dispatch everything the grain floors admit; lanes = clamp(work/target, 1, lanes); the pre-2026-07 default was 1M, which left every per-layer attn matmul of a <=4B model single-lane) + `set_gemv_chunks_per_lane` (default 8 - fine-grain self-serve chunks per lane; 1 = the old equal split) + `set_gemv_lane_cap` / `set_batch_lane_cap` (per-regime lane ceilings, 0 = uncapped - the GEMV cap is the box's DRAM knee, measured by `harness/team_probe.das`) / profile `runtime.target_chunk_work` / `runtime.gemv_chunks_per_lane` / `runtime.gemv_lane_cap` / `runtime.batch_lane_cap` | runtime | every matmul dispatch (the `matmul_chunks*` shapers), the fused-chain gates, decode attention |
| Worker-pool limit | `set_dispatch_worker_limit(n)` (0 = no limit) / profile `runtime.dispatch_worker_limit` - workers above the limit sleep DORMANT (out of the spin loop AND the publish wake gate; `get_dispatch_lanes()` sizes shapers to the live pool). The tiny-model dial: an inline-dominated decode token runs faster with fewer awake workers, and no chunk shaping recovers that (zen2 135M: T=8 176 t/s vs T=48 149) | runtime (applied by `setup_dasllama_jobque_`) | the whole jobque worker pool |
| Pool width (total lanes) | `set_jobque_threads(n)` / profile `runtime.jobque_pool` - TOTAL compute lanes (n-1 pool workers + the computing main), the request the hybrid `[init]` policy raises on a box whose second tier is compute-grade. A profile declares the shape of the NEXT queue and is inert for one that already exists when the profile loads, so it belongs in the box profile, not in a running session. `DAS_JOBQUE_THREADS` and an app's own cap both outrank it | queue creation (`with_job_que`) | the whole jobque worker pool |
| Decode-phase worker limit | `set_phase_decode_workers(n)` (-1 = per-phase parking off) / profile `runtime.phase_decode_workers` - how many workers stay awake for a DECODE step; `dispatch_phase_batch` wakes the full pool again for a batch of 32 positions or more. The hybrid dial: chunk-starved slow-tier workers spinning beside the fast decode lanes cost ~15% of tg on an M5 Max, and the rank gate does not recover it - only parking does. **A value < 1 is refused** (0 would park every worker) - the setter warns and leaves parking disabled. Declared in the same profile block as `jobque_pool`, which shapes the NEXT queue, so the pair is a box-profile decision rather than a mid-session one. Inert while `dispatch_worker_limit` is set, that static limit winning | runtime (per dispatch phase) | the jobque worker limit around every decode step |
| Per-op team rank gate | `set_team_rank_gate(v)` tri-state (-1 = unset/que default, 0 = off, 1 = on) / profile `runtime.team_rank_gate` - each team op admits only as many workers as its widest stage published chunks; gated ranks keep spinning, re-admitted by the next big op. Composes with full lanes (unlike the static limit): 135M T=48 emit +10% zen2 / +48% SPR, >=1B neutral. ON for server-core boxes; heterogeneous P/E boxes (M1) keep it off - rank-static admission wobbles when low ranks land on slow cores. `DAS_JOBQUE_TEAM_RANK_GATE` env always wins over the profile (the A/B rail) | runtime (applied by `setup_dasllama_jobque_`) | every team dispatch |
| 2-D batch chunk grid | `set_batch_grid_2d(v)` (0 = off/1-D, 1 = fine grid - 16-token cells, 2 = wave-aligned - token chunks rounded so rc*ntc is whole L-waves) / profile `runtime.batch_grid_2d` / env `DASLLAMA_BATCH_GRID_2D` (benches + parity, the A/B rail). The knob ARMS a per-dispatch auto-gate: 2-D engages only when the 1-D grain-capped chunk count starves the admitted lanes (rows/16 < L), so big GEMMs keep the weight-stationary 1-D walk. Bit-exact both ways. High-lane boxes only: zen2 T=48 135M pp512 +8-15% (aligned > fine every rep), 1B +3-4%, unstarved shapes untouched; M1-class (<=11 lanes) can never engage - keep 0 | runtime | the repack-tier batch GEMM (gen ts=4 walk) |
| Threading thresholds (non-matmul) | the six prefill-pass setters (`set_attn/requant/norm/rope/kv_store/act_par_threshold`) / profile `runtime.*_par_threshold` | runtime | the norm/rope/kv/act/requant `maybe_parallel_for` gates - the crossovers encode the box's job-dispatch cost |
| Metal prefill raced constants | `set_metal_tall_floor` (default 64, the tall M-tile occupancy floor in 128x64 threadgroups; the MoE tall arms carry their own rows-per-expert >= 128 gate, a different quantity this knob does not reach) / `set_metal_devw_small_panel_mb` (default 32, the dev-W dequant-panel engage knee; the 48MB allocation cap stays compiled) / `set_metal_cvt_min_rows` (default 256, the half-X convert row floor - raising it changes which sites run f16 X, a numerics form) / `set_metal_split_k_tgs` and `set_metal_split_k_tgs_kq` (defaults 256 and 2048, the q8/bf16 and K-quant split-K knees: a short window's tile grid at or under half this many threadgroups splits its K; 0 keeps every tile whole) / `set_metal_q8_n32_rows` (default 64, the padded rows the one-way 32-column q8 stamp takes past the split knee) / `set_metal_split_k_tgs_base` and `set_metal_split_k_tgs_kq_base` (defaults 256 and 2048, the same knees on the simdgroup base tiles a site serves where its family's tensor stamp is not crowned) / `set_metal_split_k_tgs_hmm` (default 64, the dev-W half tile's knee) / `set_metal_devw_min_tgs` (default 64, the dev-W column tile's grid floor in threadgroups; under it a site keeps its quantized tiles) / `set_vk_split_k_tgs` (default 128, the Vulkan s-column knee a window under 32 rows splits its K by; 0 runs it whole) / profile `runtime.metal_tall_floor`, `runtime.metal_devw_small_panel_mb`, `runtime.metal_cvt_min_rows`, `runtime.metal_split_k_tgs`, `runtime.metal_split_k_tgs_kq`, `runtime.metal_q8_n32_rows`, `runtime.metal_split_k_tgs_base`, `runtime.metal_split_k_tgs_kq_base`, `runtime.metal_split_k_tgs_hmm`, `runtime.metal_devw_min_tgs`, `runtime.vk_split_k_tgs` - the last eight raced by the mint (`metal_split_knee_race`). Setters refuse values < 1 with a warning (the split-K knobs: < 0). CACHED at `metal_prefill_init` like the tensor crowns - a change after the first prefill needs a shutdown/re-init | runtime (cached at Metal prefill bring-up) | the Metal prefill form picks (tall/dev-W/half-X) |
| Metal routed-block route knee | `set_metal_moe_gemv_max` (default -1 = 16, the window every swept MoE carrier won at on both boxes; the widest window whose routed experts ride the decode's gathered GEMVs instead of the bucketed tiles; 0 keeps every window on the tiles) / profile `runtime.metal_moe_gemv_max`. Read per window, not cached. The crossing is per model and per box - 128 for the Qwen3.6 hybrid on the M1 Max, under 32 for Qwen3-30B and gpt-oss on either box; a one-model deployment sets its own | runtime | the Metal prefill's routed block (`ARCHITECTURE_GPU_PREFILL_MOE.md#prefill-moe-gemv-route`) |
| Chunks per hw job | `set_q8_chunks_per_job` (default 2) / profile `runtime.q8_chunks_per_job` | runtime | the quantized matmuls' row split |
| Batch oversplit | `set_q8_batch_chunks_per_job` (default 4) / profile `runtime.q8_batch_chunks_per_job` - chunks = hw_jobs x this, so awake workers steal a straggler's remaining chunks (measured 3990X @32w: +9-14% on the fat shapes; the grp4 kernel floors at 4 groups/chunk - see the kernel note) | runtime | the x64 batch (prefill GEMM) kernels |
| Jobque spin | `set_jobque_spin_us` (default 30000 on desktop and browser; a box profile or application can override it; worker spin-before-park) / `set_jobque_spin_gpu_us` (default 500 - the window while the whole-model GPU driver serves the loaded model, where the pool carries only the sampler between steps and a spinning worker starves the driver's submit; the driver's arm and drop push it to a live queue) / `set_jobque_join_poll` (default 50, poll denomination: levelx1024x128 relax-rounds at join before parking) / profile `runtime.jobque_spin_us`, `runtime.jobque_spin_gpu_us`, `runtime.jobque_join_poll` - all applied by `setup_dasllama_jobque` inside the queue | runtime | every fork/join dispatch |
| Threads | `DAS_JOBQUE_THREADS` env (overrides all); build-time `-DDAS_MAX_HW_JOBS=N`; profile `runtime.threads` is ADVISORY (logs a recommendation - worker count is fixed at jobque creation) | process | every `maybe_parallel_for` |
| Speculative depth per round kind | `set_mtp_depth_nextn(k)` / `set_mtp_depth_assistant(k)` (default 1 each) / profile `runtime.mtp_depth_nextn` / `runtime.mtp_depth_assistant`; `set_mtp_depth(k)` (the `--mtp-depth` flag) is the explicit override and `clear_mtp_depth()` hands the knobs back. The assistant knob is MINTED: the tuner races depth 1 vs 2 as serving tg on the SpecBench chat corpus with a gemma-4 vehicle and its `mtp-` head beside it (`DASLLAMA_CONFIRM_MTP_GEMMA` pins one); depth 2 must beat by 2% - its downside is asymmetric and a tie is not worth the longer round | runtime | `get_mtp_depth()` at every speculative round; `MtpRoundKind` is set by the assistant drafter's attach and detach. On a Vulkan or CUDA home the assistant round drafts 3 whatever this knob says (no tuner arm races it there) |
| Metal twin crowns | profile `runtime.metal_tensor` - the comma list of families whose twin won this box's race, and behind a minus those whose twin lost (`metal_tensor_race` for the prefill mul_mm twins, `metal_tensor_race_decode` for the batch GEMM twins, the iquant f4 GEMV twins and `kq_rows_<fmt>`: the K-quant small-batch form where B single-row passes beat the two-row twin, an M4 Pro k4 verdict; `kq_mvb2_k4_r2`: the k4 twin is its two-row register tile, again the M4 Pro's; `kq_tile<rows>_<fmt>` and `kq_window<rows>_<fmt>`: a step's rows in one tile, which a load of a dasLLAMA_LLM model races for its own formats and adds). Runtime knobs never travel with the class defaults; a box without a mint serves no crown | runtime | `metal_tensor_crowned(family)` at PSO compile / dispatch (`enc_kq_site_b` reads `kq_rows_*` once in `metal_decode_init`) |

Axes are ~independent (unroll _|_ width _|_ TB _|_ threads) - sweep them separately
(coordinate descent), never as a full cross-product.

**One file carries all of it - the PER-APP tune sidecar.** `box_profile_path()` now resolves
to `<app>.tune.json` beside the app (the root script the process runs, else the binary;
`DAS_TUNE_MANIFEST` env overrides) - shared with the `[tune]` generator winners. The
`"kernels"` section = the compile-time kernel perms (`[tuned]` reads them, precedence
`perm=` pin > sidecar > the kernel's `fallback=` chain (per-ISA) > `vec8_u2`; the `[tune]` families' perms
live in the same map); the `"runtime"` object = the runtime knobs above, applied by
`load_model` (logged per entry) or explicitly via `apply_box_profile_runtime(path)`. Direct
`load_gguf` users opt in by calling the latter. A sidecar OLDER than the running binary is
stale - every reader treats it as absent, and the next tuner write resets it.

---

## Measurement discipline (read before recording a single number)

1. **Interleaved A/B in ONE process.** Rotate candidates round-robin, best-of-N per candidate,
   never sequential blocks. Sequential runs confound the comparison with thermal drift and
   background load. (History: an 886->695 GMAC/s "regression" was a remote-desktop agent
   stealing CPU, not code. Interleaving is robust to both; absolute numbers are not.)
2. **Correctness-gate EVERY candidate before timing it** - against an f64 scalar reference
   (kernels) or bit-identity (pure reschedules). Fast-but-wrong is the worst outcome, and a
   miscompiled variant is often *fast*.
3. **Best-of-N + confirm the winner** with a re-measure. A single measurement picks the
   noise-luckiest candidate, not the best one.
4. **Report deltas vs the shipped baseline, and treat <=2-3% as the noise floor.** On M1 a
   real 2% (vec16 register pressure) and noise 2% are indistinguishable without repetition
   across independent runs. Don't bake in a win you can't reproduce three times.
5. **Isolated-kernel parity != in-pipeline parity.** The M1 GEMM benched at parity isolated
   (ntok=512, cache-resident) while trailing 18% in-pipeline (ntok=2048, DRAM-bound). Always
   confirm kernel wins end-to-end (`benchmarks/lcpp_bench.das`), and profile per-op before
   believing a bottleneck story (see the ggml patch below).
6. **Quiet machine for absolute numbers** - no remote-desktop/streaming session, cool box.
   CPU wall-clock is immune to GPU theft but not to CPU theft or thermal throttling.
7. **Never benchmark interpreted - always `-jit`.** If a number looks ~100x off, check the flag
   first. The benches self-skip off-JIT and say so; heed the message rather than reading the
   fallback body's throughput as a result.
8. **ISA-pinned harnesses skip off their arch** (`tune_tb.das` pattern) - a clean skip, not a
   zero. Gate any new arch-specific bench the same way so the other box skips instead of
   silently measuring the portable fallback.

---

## Tool 1 - `harness/tune_kernels.das` (the loop-hint tuner -> the app sidecar)

```
bin/daslang -jit modules/dasLLAMA/harness/tune_kernels.das

# full generator + kernel scope (what `daspkg release` and the auto policy run)
bin/daslang -jit modules/dasLLAMA/harness/dasllama_tuner.das
```

Sweeps every `[tuned]` kernel (25 - `TUNED_KERNEL_COUNT`, one `[dasllama_grid]` each: the float
elementwise set, softmax, rmsnorm, the quantized dots, the two activation requants, the NEOX
rope-table leaf, the fp32 GEMM tile, the f16 codec set, the q8 KV-codec set, and - arm64+JIT
only, clean skip elsewhere - the laneq4x4 tile) across the 20-permutation grid
(`{plain, u2, u4, u8}  union  {vec4,vec8,vec16,vec32} x {-, u2, u4, u8}`). One protocol, margin-decided:

- **Windows of ~20 ms.** One unscored warm pass times each row at the base 2000 reps and scales
  its reps (up to 32x) so a timed window lands near 20 ms; every recorded sample is normalized
  back to the base unit, so race tables stay comparable across rows and mints. A window the
  size of an OS timer tick reads scheduler jitter as a verdict; tens of ms read the kernel.
- **Screen, then finalists.** 5 rounds over the whole valid grid, rows rotating slot each round;
  then 15 rounds over the finalists only - every row whose screen median beats the shipped
  fallback by the **3% win margin** AND sits within that band of the best such row (the best
  and its twins, the whole tie set, capped at 8), plus the fallback. No candidate after the
  screen = the fallback holds and the kernel is done in ~2 s.
- **The seat.** Decided on the finalists' medians (best-of prints alongside as the noise
  witness); the winner must beat the fallback by the margin or the fallback holds. Among tied
  finalists the seat is sticky: the previous sidecar's winner (the incumbent) keeps it, else the
  fallback, else the first in grid order - a re-mint moves a kernel only when the box changed.
- **Validation, per kernel.** Every changed kernel re-races its winner against the fallback
  alone, 10 rounds; a winner that lost its margin is **demoted** to the fallback, stamped
  `demoted` in its race row. Nothing refuses the mint. Level drift between race and re-race is
  stamped (`validation_max_drift_pct`), never judged - a row's absolute level moves with the
  interleave it ran in, while same-window margins hold.
- **The noise probe is a witness.** Start/mid/end probes time a fixed dot in the same 20 ms
  windows and stamp what they saw (`noise: ok` / `noisy`, the probe cvs); only a busy box
  (cv past the 10% hard ceiling) refuses, and `DAS_TUNE_NOISE_OVERRIDE=1` mints through that.

The measurement thread is hard-pinned by its child-process JobQue (QoS-pinned on macOS, which
has no core masks) and is automatically unpinned when that tuner child exits. Windows race at
N=4096. The correctness gate per variant (f64 reference; EXACT quant/scale equality for the
requant), reports each variant as %Delta vs that kernel's SHIPPED fallback perm (`vec8_u2` for
most; dot_q8q8 ships `vec16`, the tile k-loops `u2`, rmsnorm/requant
`plain`), and UPSERTS the winners into the app sidecar's `"kernels"` section plus a
`"runtime"` section snapshotting the current runtime knobs (hand-editable afterwards;
everything else in the sidecar - the `[tune]` generator winners - survives; `softmax_sink`
mirrors `softmax`'s winner - same loop shape). A whole kernels half is ~70-90 s on a quiet
zen2/zen4; `--tune-paranoid` is still accepted and runs the same protocol.

```json
{"kernels":{"dot":"vec8_u2", "...":"...", "dot_q8q8":"vec16"},
 "runtime":{"q8_token_block":128,"q8_l2_budget":4194304,"target_chunk_work":1000000,
            "attn_par_threshold":100000, "...":0, "q8_chunks_per_job":2,"threads":8}}
```

**How the sidecar is consumed:** the `"kernels"` entries are read at **compile time** by
`[tuned]` (`dasllama_tune.das`), keyed by function name; precedence = explicit `perm=` pin >
sidecar > the kernel's `fallback=` > `vec8_u2`. The `"runtime"` section is applied at
**run time** by `load_model` (or `apply_box_profile_runtime(path)` for direct `load_gguf`
users). Both sides resolve the same path - the app sidecar (`tune_manifest_path()`:
`DAS_TUNE_MANIFEST` env, else `<app>.tune.json` beside the app) - and the tuner WRITES
through that resolution too, failing loudly with env advice when the app dir is read-only.
NOTE the per-app consequence: the tuner writes the sidecar of the app it RUNS AS
(`tune_kernels.tune.json` beside the harness) - to tune another app, point
`DAS_TUNE_MANIFEST` at that app's sidecar. Missing/stale file or key = silent default, so an
untuned box ships the hand-tuned M1 hints. The file is **gitignored** (per-app, per-box
artifact) and any change **re-keys the JIT DLL cache automatically** (loop hints are folded
into `jit_dll_basename` - no manual `.cache/daslang` clearing). A consumer compile logs
`dasllama_tune: dot <- vec16 (<resolved path>)` per applied entry, and `load_model` logs
`dasLLAMA: box profile runtime: <key> = <v>` per applied runtime entry - that's your proof it
took.

**Interpreting the sweep** (M1 Max reference, so you know a healthy result when you see it):

- width-8 was confirmed optimal *everywhere* on NEON (128-bit regs) - the sweep merely
  rediscovered the hand default. On AVX-512 (512-bit regs) expect `vec16`/`vec32` to enter
  the frame - that's why they're in the grid.
- FMA-bound kernels (dot/axpy/add/mul) showed a *repeatable, monotonic* preference for more
  unroll (u4-u8 > u2 - accumulators hiding FMA latency) but at <=2% = noise floor -> **not**
  baked in. That's the honest outcome shape: physically coherent, too small to matter.
- Bandwidth-bound kernels (`copy_floats`) are width/unroll **don't-cares** - the winner jumps
  randomly between runs. Don't chase it.

**Adding a kernel to the rig:** make it a `def template <name>_template` with the hot loop
marked `for [tune = 1] (...)` (several loops may share the tag - they get the same perm) and
an EXPLICIT return type (the variants registry is typed from `function_to_type(template)`; an
inferred return lands as `:auto` and won't match the clones), add a `[tuned]` reconstitution
stub `<name>` (empty body) - with `fallback="<perm>"` when the shipped hand hints aren't
`vec8_u2`, so bit-identity of the shipped default holds (that's the invariant). `fallback=` is
a `;`-chain of `suffix` or `suffix:requires` entries, first passing entry wins, so ONE
annotation can ship a different default per ISA (`fallback="vec8_u8:dotprod;plain"`); a bare
name is just a one-entry chain. Then a
`[dasllama_grid(src="<name>_template")]` + bench block in `tune_kernels.das`, passing the
fallback as `report(...)`'s baseline. `modules/dasLLAMA/tests/test_tune/test_tuned/test_grid.das` are
the patterns.

## Tool 2 - `harness/tune_tb.das` (token-block sweep)

```
bin/daslang -jit modules/dasLLAMA/harness/tune_tb.das
```

Pins the repack backend, repacks, sweeps `TB  in  {128..2048}` x output-width `n`, interleaved,
with a **bit-identity gate** (TB only reschedules the token loop - any diff is a scheduling
bug, so the gate is exact equality, not tolerance). It calls `set_q8_l2_budget(1 << 40)` to
disable the production clamp and measure the *raw* curve. Report-only - it does not write the
profile.

**The physics (measured, and it surprised us):** TB matters only when the full activation
(`ntok x n` floats) spills the cache that serves re-streaming; the optimum is **not** a peak
at L2/n but a **cliff** - TB* sits at the small end (128) for every realistic `n`, and large
TB falls off hard once `TB x n` spills (+13% -> +46%); the knee moves down as `n` grows.
`d` doesn't move TB*, only the margin. Hence the shipped design: default TB=128 + the
`effective_token_block` guard as pure insurance (inert at defaults), **not** a per-shape TB
map (there was ~0% to capture).

**On x64:** the harness pins the gen repack tier (`arm64-gen` / `x64-gen`) and skips
cleanly where it isn't registered. Re-derive the budget
from the *measured* cliff, not the spec sheet: x64 cache hierarchy differs in kind (small
private L2 per core + large shared L3, vs M1's big shared L2), so which level bounds the
re-streamed slice is an empirical question. Expect the cliff shape, find its knee, set
`set_q8_l2_budget` under it, done.

## Tool 3 - `benchmarks/matmul/bench_gemm_iso.das` (isolated GEMM ledger)

```
bin/daslang -jit dastest/dastest.das -- --bench --test modules/dasLLAMA/benchmarks/matmul/bench_gemm_iso.das
```

Production `matmul_q8q8_batch` on the real Llama shapes (qo 2048x2048, w13 2048x5632,
w2 5632x2048, cls 2048x32000) at ntok=512, threaded, GMAC/s aggregate + per-core, both
backend tiers. Sweep threads via `DAS_JOBQUE_THREADS=1,2,4,...`. Retarget the shape table for
other models. This is the kernel scoreboard; `benchmarks/lcpp_bench.das` is the end-to-end truth.

## Tool 4 - per-op profiling (ours and the reference's)

- **Ours:** `forward_profile_report()` buckets (embed / rope_build / rope / kv_store / attn /
  mm_qkv / mm_wo / mm_ffn / mm_moe / act / gate / final...) - decode and prefill feed the same
  accumulator, so reset the window around whichever phase you're measuring
  (`benchmarks/lcpp_bench.das` drives both: its pp reps exercise the prefill paths and its tg
  reps the decode path).
  Caveat: `mm_gemm`/`mm_requant`
  are inner-leaf timers of the batched matmuls and double-count against the `mm_*` site
  buckets - compare within a tier, don't sum across tiers.
- **Reference side (the recipe that found the M1 gap, now shipped):** `harness/ggml_op_profile.patch` -
  apply to the reference checkout with `git apply --ignore-whitespace` and rebuild. It times
  thread-0 wall per graph node in the compute thread into buckets NAMED LIKE OURS
  (MUL_MATs split by tensor name: Qcur/Kcur/Vcur -> mm_qkv, kqv_out -> mm_wo, ffn_* -> mm_ffn,
  result_output -> mm_cls, kq/kqv + FLASH_ATTN_EXT/SOFT_MAX -> attn; SET_ROWS -> kv_store;
  norm-weight MULs fold into rmsnorm), gated on `GGML_OP_PROFILE=1`, dumped to stderr at exit.
  Run `llama-bench -p 0 -n 64` for a decode table, `-p 512 -n 0` for prefill (separate
  processes - the dump is whole-process). Divide by the mm_cls node count (= tokens) for
  per-token numbers. This recipe is how "we're behind" became "we're 31% *ahead* on attention;
  the whole gap is the projection GEMM" on M1 - and on the 3990X it split the decode gap into
  ~1.17x on the repack-less quantized GEMVs + 1.66x on the small `mm_wo` - profile before optimizing.
- Fairness: end-to-end comparisons run ours with `options _jit_fast_math = true` (ggml
  hand-codes equivalent FP laxity; strict-IEEE-us vs fast-ggml understates us ~8-10%).
  Tests and oracle gates stay bit-exact - never put fast-math on a test.
- **Steady-state, not best-of (M1/Apple Silicon; trace-diagnosed 2026-07-12):** a
  first-run-after-idle prefill rides a ~3 s P-cluster boost window (+11% - one DVFS step,
  uniform per-chunk, all lanes; NOT E-core placement, NOT jobque - lane traces show 98-99%
  utilization in both modes). Back-to-back reps sit at the sustained clock at llama-bench
  stability (+/-0.6%), and llama-bench numbers ARE steady-state. Report the MEDIAN of >=3
  back-to-back reps and discard the first-after-idle rep - best-of-N systematically picks
  the boost outlier.

---

## Suggested order for a fresh box

1. Thread sweep first (`DAS_JOBQUE_THREADS` can't be swept in-process - the worker count is
   fixed at jobque creation, so it's one process per value: `DAS_JOBQUE_THREADS=N` x
   `bench_gemm_iso`) - establishes the parallel ceiling everything else is measured under.
   Record the winner in the profile's `runtime.threads` (advisory - `load_model` logs a
   recommendation when the live count differs).
2. `tune_kernels.das` -> the complete `<app>.tune.json` sidecar (kernel perms + runtime snapshot) ->
   recompile a consumer and confirm the `dasllama_tune:` log lines -> re-run an end-to-end
   bench to see if it moved anything. **A "neutral" verdict here is only valid per-backend:
   `[tuned]` perms bite ONLY on the portable-tier kernels, so an intrinsic auto-backend
   (e.g. `x64-gen`) masks the profile entirely. Run the backend ladder
   (`DASLLAMA_PIN_BACKEND` per rung, profile ON, bracketed controls) before concluding -
   on the EPYC 9654 the profile was "neutral" under auto but +34% on portable
   (77->104 t/s), flipping portable from worst backend to best and beating auto by ~15%.
   Record the in-model winner in the profile's `runtime.backend` pin.
3. If a token-blocked (repack) kernel exists: `tune_tb.das` raw curve -> hand-edit
   `runtime.q8_l2_budget` under the cliff; leave `q8_token_block` at 128 unless the curve
   says otherwise (a bf16 tile walk reads it floored at 512, so a value below that moves nothing
   there).
4. `benchmarks/lcpp_bench.das --ref <llama-bench>` head-to-head (same shapes, one run); if a
   gap remains, per-op profile both sides (Tool 4) before touching any kernel.

**When to stop:** GEMM at isolated parity with upstream is the floor, not a lever; <=2-3%
candidates are noise; on M1 the campaign ended at ~100-108% of upstream prefill with the
remaining serial inches (pack loops) judged diminishing returns. The goal of this doc is that
the x64 box reaches its *own* floor with defaults that are data (the `<app>.tune.json` sidecar,
TB, budget, threads) - not another fork of the kernels.
