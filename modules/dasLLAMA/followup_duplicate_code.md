# Duplicate code - follow-up work

Planned folds of code that dasLLAMA, its tests or its tools write twice, or write by hand where one shared form exists.

Rules: `REVIEW_FOLLOWUP.md`.

# Settings, the CPU tier and tooling

## The QSA indexer's third seat is a raw number

**Code:** `qsa_indexer_seat`, `QSA_INDEXER_WORDS` (`dasllama/dasllama_gpu_tier.das`), `cuda_qsa`, `crd_dn_state_type`
(`dasllama/dasllama_cuda_decode.das`).
**Problem:** The environment's `cuda_qsa` answers a third seat (on, a prompt window's projections on the plain kernel)
that no constant or word names, and the CUDA decode compares the seat with a bare number; `crd_dn_state_type` takes a
bool named `half` beside fields named `state_f16`.
**Done when:** every seat is a named constant with a word, no seat is compared as a number, and the flag is named
`state_f16`.

## The mel front end keeps its own FFT

**Code:** `build_fft_plan`, `fft_pow2_run`, `build_dft_twiddles` (`dasllama/dasllama_audio.das`), `modules/dasMinfft`.
**Problem:** The mel front end carries a power-of-two FFT beside the dasMinfft binding, no architecture document says
why, and its comment cites a plan file that is not in the tree.
**Done when:** either the mel runs on dasMinfft with the seam gates green, or `ARCHITECTURE_MEDIA_ASR.md` states why the
mel keeps its own transform and the comment cites that section.

## Format pickers fall through to a default

**Code:** `pack_kq_disk_block` (`harness/_rm_fixture.das`), `synth_block` (`tests/_kq_fixtures.das`), `kq_gemv_stamp`,
`kq_mvb2_stamp` (`tests/test_metal_gemv_kernels.das`), `kq_form_ladder`.
**Problem:** These helpers pick a format's block or Metal kernel through hand-written per-format chains whose last arm
silently means k6 or k5, so a format missing from a chain tests another format's kernel under its own tag.
**Done when:** each pick is a record indexed by `KqFmt` that reds on a format with no row, as `kq_form_ladder` does.

## The toolchain roll copies the wasm build

**Code:** `utils/internal/dasweb-buildd/roll_toolchain.sh`, `modules/dasImgui/.das_package` (`release_wasm_build`,
`release_wasm_archive`).
**Problem:** The roll script repeats dasImgui's declared wasm build command and archive list, and a pairing rule in the
folder's `REVIEW.md` is all that keeps the two copies equal.
**Done when:** a daspkg entry point bakes a package's declared wasm build, the roll runs it, and the copy and its
pairing rule go.

## The unicode range search hand-writes upper_bound

**Code:** `range_flags` (`dasllama/dasllama_unicode.das`), `upper_bound` (`daslib/algorithm.das`).
**Problem:** The binary search is `upper_bound` written by hand, because the comparator overload pays a block invoke
per compare on the pretokenizer's per-codepoint path.
**Done when:** a comparator-inlining stdlib form (a key-extractor generic, or the JIT inlining the block) runs at
parity under the tokenizer bench, and `range_flags` calls it.

## The Vulkan GEMM probe fills planes by hand

**Code:** `fill_fixture`, `run_k4_shape`, `run_k6_shape` (`harness/vk_gemm_probe.das`), `tests/_vk_kq_fixtures.das`.
**Problem:** The probe builds its k4 and k6 planes by hand where the kernel cells' per-format tile table builds the
same rows, and moving it changes the bytes behind its recorded race readings.
**Done when:** the probe builds its planes from the tile table, and its races are read again on the new bytes in the
same change.

# GPU kernel classes

## Two Metal GEMV classes stay flat

**Code:** `MetalKqGemvK5C`, `MetalMoeGemvMx4` (`dasllama/dasllama_metal_kernels.das`), `MetalKqGemvK4T`,
`MetalMoeMulMmBase`.
**Problem:** These two classes repeat the shared `x`/`y`/`ndim`/`ddim` binding block instead of deriving from their
family's base, so a binding or epilogue fix must land in each.
**Done when:** both derive from their family's base and differ from their siblings only in weight-plane views and
decode.

# Host code

## The tower's K panel is paired by hand

**Code:** `bytes_rowk`, `pool_acquire_pinned`, `pool_release`, `TwGpuCtx`, `tw_ctx_make`, `tw_ctx_release`
(`dasllama/dasllama_metal_tower.das`).
**Problem:** Each self-attention site acquires and releases the K panel by hand at `bytes_rowk`, so each site must keep
the two byte counts equal.
**Done when:** `TwGpuCtx` carries the K panel and `tw_ctx_make` / `tw_ctx_release` write the pair once.

## The pool-off control is a separate form

**Code:** `resident_hot_ask`, `gpu_want_heat` (`dasllama/dasllama_gpu_resident.das`), `pool_unpooled_rows`
(`tests/test_gpu_resident_qwen_moe.das`).
**Problem:** The pool-off control loads a form with no host layer instead of asking for no pool on the pooled form's
load, and `resident_hot_ask` lets the environment's slot count win over an in-process ask.
**Done when:** the control is a leg on the pooled form's load, and the order of the in-process ask and the environment
is decided and stated.

## A session holds two parked-token latches

**Code:** `mtp_pre_drawn`, `mtp_pre_tok`, `pick_ready`, `pick_tok` (`dasllama/dasllama_common.das`), `mtp_walk_sampled`,
`rdec_land_pick`, `mtp_round_begin`, `tests/test_mtp_sampled_walk.das`.
**Problem:** The speculative round's parked draw and the device-landed pick are the same fields and the same early
return in `sample_`, written twice.
**Done when:** one pre-drawn pair serves both setters, a line states the two are never set on one session together, and
the tests read the one name.

## Prefill set tables shadow the set cache

**Code:** `af_gate_sets`, `ArenaFmt`, `cls_batch_sets`, `VkStack`, `batch_cls_sets`, `pf_cls_gemm`, `vkd_cached_set`,
`vkd_set_cache_clear`, `desc_pool_at` (`dasllama/dasllama_vulkan_common.das`).
**Problem:** The prefill keeps per-int descriptor-set tables beside `vkd_cached_set`, which every generated set call
uses; they only survive `vkd_set_cache_clear`, and nothing measures whether the pools grow without them.
**Done when:** `desc_pool_at` is read at model drop with the tables removed on a model that destroys a buffer
mid-life; the tables go if the pools hold, else they keep a one-line reason beside `vkd_cached_set`.

## Trimmed base plane names are written twice

**Code:** `trim_plane_dropped`, `trim_drop_planes`, `kq_plane_pair_names` (`dasllama/dasllama_gpu_resident.das`).
**Problem:** The four base plane names a trimmed lane drops are a string list in `trim_plane_dropped` and field deletes
in `trim_drop_planes`, while the kq pairs already walk one table.
**Done when:** one table of base plane names feeds both functions.
