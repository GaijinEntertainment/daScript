# Tooling - follow-up work

Planned work on the test runner, the pod fleet, debug tooling, out-of-date documents and the features dasLLAMA asks of
the daslang core.

Rules: `REVIEW_FOLLOWUP.md`.

# Test runner

## A raw dastest run fails deep

**Code:** `tests/run.das`, `tests/_model_tier.das`, `tests/CLAUDE.md`.
**Problem:** Running the suites with plain `dastest` drops the runner's environment and gives failures that read like
regressions, and nothing detects the missing runner; only `tests/CLAUDE.md` forbids it.
**Done when:** a suite started without `tests/run.das` stops at once with a line naming the runner, while a
standalone file such as `tests/test_whisper.das` still runs under plain `dastest`.

## The runner's dastest child omits dasroot

**Code:** the child command line in `tests/run.das`; `tests/_child_run.das`.
**Problem:** The runner starts `dastest/dastest.das` children with no `-dasroot`, so a worktree run on another tree's
binary resolves modules against that other tree; the children `tests/_child_run.das` starts already pass it.
**Done when:** every child the runner starts passes the parent's dasroot.

## An empty gate scan passes

**Code:** the directory walks of `dastest/review_gate.das` (`walk_web_files`, `gate_descriptor_census`),
`tracked_files`.
**Problem:** A `REVIEW.das` gate run from outside the repo root walks no file and reports a pass, while `tracked_files`
already refuses an empty tree.
**Done when:** every walk resolves against the repo root or refuses a scan that yields no file.

## One edited file re-runs its whole child

**Code:** `tests/run.das` (`--batch`), the `--skip-fully-cached` pass records of `dastest/dastest.das`.
**Problem:** An edit to one test file re-compiles the whole program of its child, so every file in that child runs
again, and an edit to a shared helper runs everything.
**Done when:** files are grouped (by model family, say) so a limited change re-runs only the files it reaches.

## Block test cells have no wall

**Code:** `form_cells_timed`, `log_form_seconds` (`tests/_model_form.das`), `--test-wall` in `tests/run.das`,
`test_gemma3v_tower`.
**Problem:** The wall is armed only in the model-free suite, and a load-once block test holds every cell of a model, so
no wall binds a cell; the gemma-3-4b tower parity cell runs past it.
**Done when:** the block helper enforces the wall a cell on a default run, and the tower parity cell fits it.

## StyleTTS2 reference cells run the whole vocoder

**Code:** `test_kokoro_82m` (`tests/test_tts_kokoro.das`), `test_kitten_mini` (`tests/test_tts_kitten.das`).
**Problem:** The reference cases that assert only token ids and sample count still run the vocoder, which takes most
of a synthesis.
**Done when:** those cases stop after the durations stage and keep both asserts.

## Every GPU LLM program compiles the TTS seats

**Code:** the `require` lines of `dasllama/dasllama_transformer.das` for `dasllama/dasllama_vulkan_tts`,
`dasllama/dasllama_cuda_tts` and `dasllama/dasllama_metal_tts`; `dasllama/dasllama_tts.das`.
**Problem:** The transformer module requires each GPU home's TTS seats, so a program that never speaks pays their
compile.
**Done when:** the TTS facade pulls the seats in through a registration seam, and only a program that requires
`dasllama_tts` carries a TTS driver.

## Large-tier parity fixtures have no CI run

**Code:** `DASLLAMA_PARITY_FULL`, `TEST_CATEGORIES.md`.
**Problem:** The non-official large-tier parity fixtures run only under `DASLLAMA_PARITY_FULL` on dev boxes; no CI job
runs them.
**Done when:** a nightly job on a model-stocked runner runs them, or `TEST_CATEGORIES.md` states that they stay
dev-box only.

# Pod fleet

## No verb puts a tree on the volume

**Code:** `harness/pod_fleet.das` (`sync`, `run` and its `--changed --base origin/master` default), `child_exe_key`.
**Problem:** A branch reaches the volume only by a hand copy, nothing rebuilds C++ there, and a pod's copy has no
`origin/master`, so the default `run` cannot plan; an archive copy also moves every file's time and rebuilds the child.
**Done when:** a `push` verb copies HEAD's tracked files by content, rebuilds where C++ or CMake changed, writes the
merge base beside the tree, and `run` reads that base.

## The fleet's two homes run unevenly

**Code:** `harness/pod_fleet.das`, `CUDA_PASS_ONLY`, `VULKAN_FREE_ONLY` (`tests/_model_categories.das`).
**Problem:** Files that reach neither GPU home's device run serially on the Vulkan pod while the CUDA pod idles after
its pass, and a pod runs one child at a time though most files never arm the device.
**Done when:** home-agnostic files ride the CUDA pod, and a second lane on a pod runs the files that never arm a device.

## A warm volume still pays first-child costs

**Code:** `harness/pod_fleet.das`, `MODULE_CACHE` in `tests/run.das`.
**Problem:** With the cache carried on the volume, the first child's compile is still paid every session while later
children reuse theirs, and the model-free suite waits on the model copy it never reads.
**Done when:** a second session on an unchanged tree reuses the first child's compile, and the model-free suite starts
without waiting for model files.

## Slow files on the Vulkan home are unexplained

**Code:** `tests/test_gpu_resident_gemma4_e2b.das`, `tests/test_gpu_resident_qwen_moe.das`,
`test_regions_hybrid_27b_q3kxl`, `test_parity_specs`.
**Problem:** These files run far longer on the Vulkan pod than on the CUDA pod or a Mac, and no per-form reading says
where the time goes.
**Done when:** each file's per-form seconds are read on both homes, and each gap is fixed or its cause stated.

## Repeating cells hold no keep ruling

**Code:** the DFlash2 cells of `tests/_dflash_cells.das`, the forms of `tests/test_gpu_resident_gemma4_e2b.das`,
`test_parity_specs`.
**Problem:** Cells that repeat another cell's coverage (the 27B DFlash2 twins of the E2B cells, several E2B forms, CUDA
gemma-4 walks, parity rows with no block) run on every fleet run with no ruling on whether they stay.
**Done when:** a keep-or-delete list with each cell's seconds is ruled, and the deleted cells are gone.

# Diagnostics

## Vulkan validation names shaders by number

**Code:** `vkd_class_pipe` (`dasllama/dasllama_vulkan_common.das`), `DASLLAMA_VK_SPV_DUMP`.
**Problem:** Pipelines and shader modules get no `VK_EXT_debug_utils` object name, so a validation message names a
module by internal ID, mapped back only through the dump's write order.
**Done when:** `vkd_class_pipe` names every class pipeline and shader module with its kernel name, and a validation
message names the kernel.

## The access classifier looks helpers up by name

**Code:** `callee_param_dir` (`dasllama/dasllama_kernel_access.das`).
**Problem:** The classifier runs at structure-macro time, before the call resolves, so it finds a helper by base name:
two same-named public helpers that disagree on constness refuse a valid kernel, and so does a helper declared below
the class.
**Done when:** the classifier reads the resolved call after inference, or scans only the modules the kernel's module
can see.

# Documents out of date

## GPU checklists hold how-to and definitions

**Code:** `REVIEW_GPU.md` (the rule on the authoritative sites of a tile, grid, threadgroup or uniform constant),
`REVIEW_GPU_RACE.md`, `ARCHITECTURE_GPU.md`, `ARCHITECTURE_MEASUREMENT_KERNEL_RACE.md`.
**Problem:** The constant-site rule carries where-to-read text for each constant kind, and `REVIEW_GPU_RACE.md` opens
with a block of term definitions ahead of its rules.
**Done when:** the where-to-read text lives in `ARCHITECTURE_GPU.md`, the terms live in
`ARCHITECTURE_MEASUREMENT_KERNEL_RACE.md`, and each checklist defines a term in a few words at first use.

## A Vulkan-only paragraph sits in a shared document

**Code:** `ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs`, `ARCHITECTURE_GPU_VULKAN_MTP.md`.
**Problem:** The block codecs' section of the shared attention document holds a NextN paragraph that only the Vulkan
home's draft command bears out.
**Done when:** the paragraph sits under its own anchor in `ARCHITECTURE_GPU_VULKAN_MTP.md`, cited from the Vulkan
driver, and the `vk-` anchor names stay.

# Asks of the daslang core

## Windows on ARM reports an unknown architecture

**Code:** `das_get_architecture_name` (`src/builtin/module_builtin_runtime.cpp`).
**Problem:** The function tests `__aarch64__` alone, so an MSVC ARM64 build reports `unknown`, which keeps the JIT's
aarch64 lowering, the NEON kernels and the tune box identity off there.
**Done when:** it also tests `_M_ARM64`, landing with a CI lane that builds Windows on ARM.

## generate_spirv takes precise before reflection

**Code:** `generate_spirv` (`modules/dasSpirv/spirv/spirv_emit.das`), `skills/internal/abi_break_sweep.md`.
**Problem:** `precise` is a positional parameter ahead of `var reflection`, so an external module that compiles
kernels against dasSpirv stops compiling until it passes the flag.
**Done when:** `precise` is a defaulted parameter after `kernel_self`, or the sweep has run over the external module
repos.
