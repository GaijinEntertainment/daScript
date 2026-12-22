# Speculation - follow-up work

The speculative round and its drafters: tests the round lacks, and rounds that lose to plain decode.

Rules: `REVIEW_FOLLOWUP.md`.

# Tests of the round

## No test forces depth-2 rejects on Flash-Next

**Code:** `mtp_flashnext_invariance_cell`, `forced_invariance_ok` (`tests/_mtp_cpu_cells.das`), `ple_apply_row`
(`dasllama/dasllama_arch_qwen4exp.das`), `mtp_state_restore` (`dasllama/dasllama_common.das`).
**Problem:** The CPU verify writes every row's n-gram ring slot, and at depth 2 and past a rejected row's slot is one
the next real token's conv still reads; the forced-reject leg runs at depth 1, which cannot see it.
**Done when:** Every reject path of the CPU round at depth 2 and past restores the ring, held by a depth-2 forced-reject
leg on the Flash-Next counting fixture.

## The assistant drafter's served arms skip with host experts

**Code:** the `gpu_resident_host_layers` skip in `tests/test_mtp_gemma_drafter.das`, `vk_rdec_token_n`
(`dasllama/dasllama_vulkan_decode.das`), `cud_rdec_token_n` (`dasllama/dasllama_cuda_decode.das`).
**Problem:** The N-row token command cuts a routed layer with host experts into segments, yet the drafter's served arms
skip on any card that holds the trunk with its experts on the host.
**Done when:** The skip is gone and the served arms run on a card that holds the gemma-4-26B trunk only with host
experts.

## No Metal test walks a float-source block drafter

**Code:** `dflash_float_fmt`, `plan_w`, `append_kq`, `dflash_book_w` (`dasllama/dasllama_dflash.das`),
`tests/test_dflash_drafter.das`.
**Problem:** A drafter whose source stores floats is minted as a quantized copy, and no test walks one on Metal; a wrong
mint only lowers acceptance, which every lossless gate passes.
**Done when:** A Metal cell walks one float-source drafter over its trunk losslessly, its accepted count at or above a
floor taken from the same drafter's quantized file on the same prompts.

# Rounds that lose to plain decode

## Per-box speculation depth cannot be off

**Code:** `set_mtp_depth_nextn`, `set_mtp_depth_assistant`, `get_mtp_depth` (`dasllama/dasllama_common.das`).
**Problem:** The box knobs `mtp_depth_nextn` and `mtp_depth_assistant` clamp to at least one, so a box where the round
loses cannot record "no speculation" as its default.
**Done when:** Zero is admitted as off on both knobs and in `get_mtp_depth` (the round takes the plain step), and the
tuner's confirm race covers the NextN carrier at zero against one.

## The gemma drafter's hidden reading is an open A/B

**Code:** `set_metal_mtp_carry_hidden` (`dasllama/dasllama_metal_decode.das`), `set_gemma_carry_pre_norm`
(`dasllama/dasllama_metal_mtp_gemma.das`).
**Problem:** The assistant drafter reads the post-norm hidden by default or the pre-norm residual on a knob, and nothing
shows which one accepts more, so both knobs stay.
**Done when:** An acceptance A/B on the SpecBench chat corpus with a gemma-4 vehicle makes the winner the default, and
the loser's knob is deleted.

## A sampled stream keeps speculating when the round loses

**Code:** the tick of `modules/dasLLAMA_LLM/dasllama_llm/dasllama_scheduler.das`.
**Problem:** A hot sampler drops acceptance below what pays for the round, and the tick keeps speculating, so a
high-temperature stream decodes slower than plain.
**Done when:** The tick keeps a running acceptance a stream, decodes plain while it sits under the round's break-even
and re-arms now and then; a hot corpus does not lose with speculation on, and a moderate one never trips the guard.

## The CUDA residual round is slower than greedy

**Code:** `harness/dflash_probe.das` (its `--mode` flag), `dasllama/dasllama_cuda_decode.das`.
**Problem:** The residual (rejection-sampling) round accepts the most drafts of the three modes, yet its round is the
longest, the growth in the verify, the landing and the host's accept rather than the drafter's pass.
**Done when:** The added time is attributed by stage, the round lands two scalars a row and one row's draw, and the
residual round runs at the greedy round's wall, or a measurement says why it cannot.

## The CPU batch tile has no two-token form

**Code:** `kq_batch_cell_gen` (`dasllama/dasllama_math_gen_kq_walk.das`), `sbg_tile_template` (`dasllama/dasllama_gemm_tile_sb.das`).
**Problem:** The tile takes four tokens and runs the tail a GEMV a row, so the two-row speculative verify dequantizes
every weight twice; padding the two rows to four tokens costs more.
**Done when:** The template takes the token count as a perm with a two-token tile, the tail walk uses it for two and
three leftover rows, and it is bit-exact against the per-token GEMVs.

## A rejected CPU verify re-runs the recurrent step

**Code:** `mtp_spec_eval`, `mtp_round_reject` (`dasllama/dasllama_common.das`), `mtp_reject_rollback_cell`
(`tests/_mtp_cpu_cells.das`).
**Problem:** With no rollback seat, a reject on a recurrent hybrid restores the snapshot and runs a plain forward again
to advance the state past row 0.
**Done when:** The verify's recurrent layers save each layer's state after row 0, and a reject restores it and takes row
0's logits and hidden from the verify, held by `mtp_reject_rollback_cell`.
