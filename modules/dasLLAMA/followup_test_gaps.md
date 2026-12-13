# Test gaps - follow-up work

Coverage the tests lack - model loads, served parity, media cells, long contexts - and checks owed a run.

Rules: `REVIEW_FOLLOWUP.md`.

# CUDA home and new-model paths

## No model test counts the CUDA int8 expert leaves

**Code:** `MmqT` and its expert stamps such as `CuIq4xsMmqMoe` (`dasllama/dasllama_cuda_classes.das`),
`tests/test_gpu_resident_moe_formats.das`.
**Problem:** The expert leaves for IQ4_XS, IQ4_NL, iq3s4, IQ3_XXS, IQ2_S and Q2_0 are held by kernel cells alone; no
model cell loads such a file on the CUDA home and counts the leaf's launches.
**Done when:** A stocked cell a format loads such a file on the CUDA home and reads the home's launch counter for the
leaf.

## The CUDA hyper-connection and cache-ring paths lack parity

**Code:** the hyper-connection chain and the cache ring (`cud_ring_pool_form`) of `dasllama/dasllama_cuda_decode.das`,
`tests/test_parity.das`.
**Problem:** Served benches and model-free cells alone hold these paths; no run compares them to the CPU chain over a
model file, and no dispatch count names the Vulkan gate-up and cross-block GEMV stamps.
**Done when:** The CUDA and Vulkan homes run against the CPU on a Q8_0 file, a K-quant file and one more format, with
the dispatch counts naming those stamps.

## No test reaches the CUDA nvfp4 product branches

**Code:** `crd_nv4_product`, `crd_window_nv4_gathers`, `crd_mmq_split`, `crd_attn_nsplit`
(`dasllama/dasllama_cuda_decode.das`).
**Problem:** The product stamps run only on a trained nvfp4 model no test loads (the Llama-3.2-1B cell stays green with
them forced), and the split sizing and wave arm run under knobs no test serves a window with.
**Done when:** A stocked model pins the query form and counts the stamp it dispatches, a window is served under each
knob, and the Qwen4 file has cells in its category.

## No model test arms the CUDA indexer seat

**Code:** `tests/test_gpu_resident_hc_micro.das`, the `micro-qwen4exp-realqsa` trunk.
**Problem:** The indexer's device seat on the CUDA home runs its token step and window in no test; only the server
reaches it.
**Done when:** A cell serves the micro model under the seat on the CUDA home and holds it to the CPU chain.

## No cell reads the Qwen4 NVFP4 checkpoint

**Code:** `hf_fp4_expert_stacks`, `hf_f8_ngram_table` (`dasllama/dasllama_safetensors.das`), `performance/model_specs.das`.
**Problem:** No row of the model table pins the transformers checkpoint of Qwen4-35B-A3B (eleven safetensors shards, its
config and its tokenizer folder), so no run can fetch it and the synthetic checkpoint's cells alone hold its mapping.
**Done when:** A row pins the checkpoint's files, and a cell holds its meta against the stocked GGUF of the model: the KVs,
the trunk gains bit for bit, the routed stacks' nv4 planes over a window.

## No cell holds the hyper-connection row gather against the host's rows

**Code:** `resident_emb_gather_want` (`dasllama/dasllama_gpu_resident.das`), `tests/test_gpu_resident_hc_micro.das`.
**Problem:** The micro model's untied F16 token table mints as q8 rows, so its cells take the gathered step under the
default home, but none holds the gathered rows against the host-embedded step's, and none reaches the `card` decline of a
table with no plane.
**Done when:** A batched cell holds the micro's gathered rows against the host-embedded step's with the gather counted,
and a cell reaches the `card` decline.

## No model cell drives the CUDA n-gram gather

**Code:** `cud_rdec_ngram_table` (`dasllama/dasllama_cuda_decode.das`), `NgramGatherCuT`
(`dasllama/dasllama_cuda_classes.das`), `test_cud_ngram_gather` (`tests/test_cuda_kernels.das`).
**Problem:** No cell loads Qwen3.8-Flash-Next or Qwen4-35B-A3B on the CUDA home, so the gather's three stamps over a
model's table are held by the kernel cell alone, and a defect at a model's shape passes every run.
**Done when:** A cell of one of the two models on this home serves a turn with the table on the card and in
page-locked host memory, against the host's gather.

## Three Vulkan resident files lack a CUDA-ask run

**Code:** `tests/test_gpu_resident_gptoss.das`, `tests/test_gpu_resident_gemma4_e2b.das`,
`tests/test_gpu_resident_format_census.das`.
**Problem:** These files hold cells that read the Vulkan driver's witnesses or a bar measured on the Vulkan home, and no
run under `DASLLAMA_GPU=1 DASLLAMA_CUDA=1` shows that they skip by name or read the armed home there.
**Done when:** Each cell skips by name under the CUDA ask or reads the armed home's witness and bar, and a run of the
three under that ask is green.

## The hyper-connection files reload outside the load-once form

**Code:** `load_micro`, `load_micro_form` (`tests/test_gpu_resident_hc_micro.das`), `hc_cpu_cells`
(`tests/test_gpu_resident_hc.das`), `tests/REVIEW_LOAD_ONCE.md`.
**Problem:** The micro file loads its trunk once a cell through `own_load`, and the Flash-Next file compares its CPU
rows to the device half inside the block's body and picks its asserts by the form the plan chose.
**Done when:** The micro file runs on one block whose forms pin the host layers and the regions, and both files compare
after the block call, each asserted form pinned by the block's form.

## Flash-Next branches no test fails without

**Code:** `dflash_round_cut` (`dasllama/dasllama_dflash.das`), `qsa_one_ratio` (`dasllama/dasllama_load.das`),
`rdec_read_row_kv`, `vk_rdec_qsa_rows`, `dasllama/dasllama_qsa.das`.
**Problem:** The confidence cut inside a round, the CPU indexer's functions and panics, the indexer seat's declines and
fallbacks, the paged indexer rows' carry and the bench's flags have no cell.
**Done when:** Each branch has a cell with its control.

## No cell loads a K-quant hyper-connection mixer

**Code:** `install_moe_gpu_resident_hc_fmts` (`dasllama/dasllama_gpu_tier.das`), `harness/micro_qwen4exp_hcmixer.py`.
**Problem:** Every home reads a draft head's mixer planes in K-quant formats, as every published Qwen4-35B-A3B quant
stores them, but the micro carrier's low rank is no whole superblock, so no model cell loads one.
**Done when:** A micro carrier with a superblock-wide low rank stores K-quant mixers, and each home's cell drafts over
it.

# Vulkan and Metal served cells

## No parity pair holds the streamed-layer split

**Code:** `DASLLAMA_GPU_MOE_SPLIT`, `moe_prefill_meet` (`dasllama/dasllama_blocks.das`), `tests/test_parity.das`.
**Problem:** The meet's asserts run under the default knob alone; no cell holds the split's tokens to the whole-layer
rail's over one model end to end.
**Done when:** An A/B arm over the knob on one model shows the split and the whole-layer rail emitting the same tokens.

## No Vulkan cell compares paranoid barriers to derived hazards

**Code:** `vhz_paranoid` (`dasllama/dasllama_vulkan_common.das`), `DASLLAMA_VK_HAZARD_PARANOID`.
**Problem:** The span and the tail carry hand-declared fences the derived masks cannot see, and no Vulkan cell runs a
chain under both modes, so a missing fence goes unseen; the Metal home has such a cell.
**Done when:** A Vulkan cell runs the span under each mode and holds the rows equal.

## No cell hydrates after a mixed batched step

**Code:** `rdec_has_device_only_rows`, the session's `rdec_host_current` (`dasllama/dasllama_gpu_resident.das`),
`tests/_resident_regions.das`.
**Problem:** How the batched rails set the host-current flag for a stream that stepped one row at a time has no cell;
the regions rig's batched cells hydrate nothing between or after steps.
**Done when:** A cell runs a one-row step on a host-cached session, then that session in a batched step, then a hydrate,
and holds the host cache's rows to the device's.

## No Metal batch test decodes past a sliding window

**Code:** `tests/_metal_batched_cells.das`, `metal_batch_decode_stats` (`dasllama/dasllama_metal_common.das`).
**Problem:** The batched decode's masked attention kernels share code with the single-row ones, but no batch cell drives
a row's context past the window.
**Done when:** A batch cell with deep per-row contexts under a shrunk window holds each row to the single-row step.

## Routed 26B perplexity cells measure rounding, not the driver

**Code:** `ppl_within`, `GEMMA_MOE_PPL_RATIO` (`tests/_gemma_resident.das`), `test_gemma_drafter_26b_trunk`
(`tests/test_mtp_gemma_drafter.das`).
**Problem:** The cells hold the resident perplexity to a loose ratio of the CPU chain's, and a kernel recompile alone
moves the reading across that band, so the bar holds the device compiler's rounding rather than the driver.
**Done when:** A stocked fixture of the reference exe's saved per-position logits sits beside the model, and the cell
holds the resident's mean per-position gap to a bar the CPU chain's gap sets.

# Fixtures and loader seams

## The tq4 probe helpers have no tests

**Code:** `rotate_row`, `unrotate_row`, `row_dot` (`harness/tq4_probe.das`).
**Problem:** No cell feeds these helpers a known row, so a change to their loops is caught by nothing.
**Done when:** A model-free cell checks each helper's output on known rows of equal length; mismatched lengths are not
pinned.

## Tower gates skip the GGUF mint on stocked boxes

**Code:** `tests/test_qwen3v.das`, `tests/test_qwen25v.das`, `g_env_engine` (`dasllama/dasllama_env.das`).
**Problem:** The CPU lanes' tier-1 cells read the image rail's forms, so on a box that holds a prepared `.dlim` they map
it and never run the GGUF load path; a loader mutation stays green there.
**Done when:** The gates mint from the GGUF on every box - a `DASLLAMA_IMAGE=0` leg or a cold-mint arm - so a loader
mutation fails on any box.

## A parity fixture carries no top-2 margin floor

**Code:** `performance/model_specs.das`, `tests/test_model_specs.das`, `harness/parity.das`.
**Problem:** Nothing checks a stocked continuation's top-2 logit margin before it is accepted, so a fixture can flip on
a rounding order rather than a kernel defect.
**Done when:** A `tests/test_model_specs.das` cell runs the CPU chain over each stocked fixture and refuses one whose
top-2 margin at any step sits under a floor.

## An ASR cell reads an untraceable clip

**Code:** `test_gemma4a_audio_oracle` (`tests/_audio_asr_cells.das`), `performance/setup_asr_rig.das`,
`tests/REVIEW_MEDIA_CELLS.md`.
**Problem:** The cell reads `gemma4a_test2.wav`, a corpus clip with no traceable provenance that the rig does not fetch.
**Done when:** The clip is one the rig fetches, the repository tracks or the test builds, and the cell's expected ids
are pinned on it.

## The Phi-3.5-mini K-quant one-window feed has no cell

**Code:** `test_gpu_resident_phi35_mini` (`tests/test_gpu_resident_llama.das`), `dense_feeds`
(`tests/_cpu_gpu_model.das`).
**Problem:** No cell holds the Q4_K_M file's one-window forced feed on the discrete homes, and the comment above the
test quotes readings that newer runs replaced.
**Done when:** The one-window arm runs in both homes' cells at the llama bar, and the comment states the current
readings.

## No seam empties a loaded model's hot pool

**Code:** `gpu_resident_hot_stats`, `gpu_resident_hot_slots` (`dasllama/dasllama_gpu_resident.das`),
`tests/test_gpu_resident_moe_formats.das`.
**Problem:** The pool empties and its counters reset only when a model arms, so each cold-pool cell opens a load of its
own instead of riding the file's block.
**Done when:** A resident-driver seam empties the pool and zeroes its counters without touching the device image or the
mirror, and the cold-pool cells run on the block's form.

## Pool cells skip on the planner's own answer

**Code:** `resident_hot_slot_bytes_host_layers` (`dasllama/dasllama_gpu_resident.das`), `moe_gpu_weight_budget`
(`dasllama/dasllama_core.das`), `tests/test_gpu_resident_qwen_moe.das`.
**Problem:** The pool cells skip when `gpu_resident_hot_slots()` is zero, which is the plan's output and not a box fact,
so a planner that seats no pool turns them all into skips.
**Done when:** A public accessor gives the bytes a pool of N slots needs, and the cells assert the pool is seated
wherever the device budget holds that need.

## No cell covers long contexts or slabbed mirrors

**Code:** `tests/_resident_regions.das`, `vk_rdec_prepare` (`dasllama/dasllama_vulkan_decode.das`).
**Problem:** No test reaches the discrete homes' K/V mirror bound in several slabs, or a prompt chained over many
prefill windows; the regions rig runs at a short context.
**Done when:** A bench or a cell on the smallest model whose mirror slabs asserts the slab count, a long prompt against
the CPU chain, a continued prefill against the one-call form, and long device-home streams batched against each alone.

# Checks owed a run

## The QAT Q4_0 gemma-4-26B pregate verdict is unknown

**Code:** `tests/test_parity_pregate.das`, the `gemma-4-26B_q4_0-it.gguf` row of `performance/model_specs.das`.
**Problem:** Whether the CPU parity pregate still refuses this file on a near-tie router pick is unknown, and while it
refuses, the file's Metal rows go unmeasured.
**Done when:** A pregate run on the file is on record, and the file's Metal rows are measured where it passes.

## The Flash-Next first-step split has no named cause

**Code:** `qsa_codec_metal` (`tests/_metal_matrix_cells.das`), `set_metal_qsa`, `set_metal_qsa_mask`
(`dasllama/dasllama_metal_common.das`).
**Problem:** On Flash-Next behind a long window, the first decode step's row lands in one of two places by the session's
attention path, with no cause named, and no run shows whether the split still stands.
**Done when:** A run of the cell says whether the split stands, and where it does, the cause is named: a near-tie routed
pick or the picks of a window's first step.
