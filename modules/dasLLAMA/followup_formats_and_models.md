# Formats and models - follow-up work

Weight formats, model families and served forms that dasLLAMA does not load or serve on a home yet.

Rules: `REVIEW_FOLLOWUP.md`.

# Loader and formats

## The loader takes no further MoE architectures

**Code:** `dasllama/dasllama_load.das`.
**Problem:** Many MoE families with files that fit a 16 GB card do not load: deepseek2 (MLA attention, two shared
experts), cohere2moe, bailingmoe2, ernie4_5-moe, lfm2moe, olmoe, granitemoe and more.
**Done when:** Each architecture loads and serves with its board rows, deepseek2 first.

## A GGUF with a Q4_1 tensor does not load

**Code:** `gguf_decline_unread_types` (`dasllama/dasllama_gguf.das`), `test_gguf_load_declines_unread_types`
(`tests/test_gguf_quant.das`), `HOW_TO_ADD_A_FORMAT.md`.
**Problem:** The GGUF reader has no Q4_1 arm, so a published file that keeps a few tensors at Q4_1 needs a requant
first.
**Done when:** Q4_1 is a `KqFmt` member served as stored on the CPU and every GPU home on `KqFmt.q51`'s templates, and
the decline test is a load test.

## bf16 and f16 weight files never serve as stored

**Code:** `dasllama/dasllama_load.das`, `GkRouterGemv`, `metal_bf16_mulmm`.
**Problem:** The image mint requantizes a 16-bit plane to q8 (the fp32 mode widens it on the CPU), and the GPU homes
refuse a non-q8 load; only the gemma-4 E-series per-layer projection serves in bf16.
**Done when:** The loader keeps bf16 and f16 planes under a 16-bit quant mode, the dense prefill takes the existing bf16
stamps, and Metal and Vulkan have a 16-bit decode GEMV, gated by the Metal sweep's bf16 row.

## The loader refuses a non-zero YaRN log multiplier

**Code:** the `yarn_log_multiplier` check in `dasllama/dasllama_load.das`.
**Problem:** A file whose YaRN log multiplier is not zero (the DeepSeek-2 lineage) is refused; the arm and the
reference's cancel-and-reapply around the stored attention factor are not written.
**Done when:** The arm serves such a file, held on a DeepSeek-class carrier that ships the key.

## Phi-4-mini's partial rotary under long-rope factors is refused

**Code:** `partial_rope` and the per-pair rope factor refusal in `dasllama/dasllama_load.das`.
**Problem:** The phi3 arch has no `partial_rope` opt-in and the partial-rope leaves refuse per-pair factors, so
`microsoft_Phi-4-mini-instruct-Q8_0.gguf` loads on no home.
**Done when:** The phi3 arch takes `partial_rope` with its factors over the rotated span, the CUDA token command ropes
the layer's rotated width, and the file serves on the CPU and both discrete homes within the phi bar.

## A per-tensor scale at five sites refuses the load

**Code:** `refuse_site_scale` (`dasllama/dasllama_load.das`).
**Problem:** A `.scale` beside a fused gate-up stack, the token table, the classifier, the NextN projection or the PLE
table fails the load, so NVIDIA's NVFP4 Qwen3.8-27B and its GGUF conversions, whose NVFP4 classifier carries one, load
nowhere.
**Done when:** Each site applies its factor wherever it runs - the CPU and GPU classifiers and top-k forms, the N-row
verify, the NextN head, the device pick and sampled draw - and the refusal is gone.

## NVFP4 rows off the superblock lattice fall to q8

**Code:** `kq_fmt_row_ok` (`dasllama/dasllama_common.das`).
**Problem:** A plane whose rows are not whole superblocks - Qwen1.5-MoE's expert stacks among them - serves as a q8 copy
on every home instead of in its own bytes.
**Done when:** A per-64 nv4 member in the per-32 rail's shape serves such rows as stored on every home.

## A split GGUF NextN head skips snapshot trunks

**Code:** `set_mtp_head_path`, `DASLLAMA_MTP_HEAD` (`dasllama/dasllama_gguf.das`), `dasllama/dasllama_safetensors.das`.
**Problem:** The head override rides the GGUF load path alone; a safetensors snapshot reads a head shipped in its own
folder but never a split GGUF head, so a headless snapshot trunk cannot draft.
**Done when:** A snapshot load attaches the pinned GGUF head once its meta exists, the head's image lane minted beside
the snapshot's.

## FP8 weights have no kernels

**Code:** `ggml_float_type` (`dasllama/dasllama_gguf.das`), `plane` (`dasllama/dasllama_weight_file.das`).
**Problem:** No home multiplies F8_E4M3 weights, so a ModelOpt folder's FP8 linears are minted as Q8_0: more bytes than
the file has, and rounded once more.
**Done when:** FP8 is a `KqFmt` member with kernels on each home, and a folder's FP8 linears are minted as stored.

# Discrete homes

## A hyper-connection model's rows come from the host outside one command

**Code:** `install_rdec_hc_emb_gather` (`dasllama/dasllama_gpu_tier.das`), `crd_hc_chain`
(`dasllama/dasllama_cuda_decode.das`), `register_embed_batch_gate` (`dasllama/dasllama_metal_decode.das`).
**Problem:** Only the CUDA home's N-row token command gathers such a model's rows on the card: its window, one-row step
and verify, the Vulkan home's every command and the Metal batch gate take rows the host embeds.
**Done when:** each of those paths opens its streams off rows gathered at their ids on the three homes, and the greedy
chain is admitted on the one-row step.

## The discrete homes have no portable servability gate

**Code:** `resident_decline_reason`, `resident_would_serve` (`dasllama/dasllama_gpu_resident.das`),
`dasllama/dasllama_metal_shapes.das`.
**Problem:** The whole-model gate is a chain of decline strings with no decline enum, no needs bitfield and no predicate
that answers without the tier's installed seats, so a box without the driver cannot decide.
**Done when:** The gate carries a decline enum and a needs bitfield, and a portable predicate on Metal's pattern answers
on a box with no device.

## NextN heads mixing activation forms are not served

**Code:** `resident_head_decline`, `resident_shexp_decline`, `resident_expert_stack_decline`
(`dasllama/dasllama_gpu_resident.das`), `rdec_can_mix_site_forms` (`dasllama/dasllama_gpu_tier.das`).
**Problem:** A head with a K-quant q beside Q8_0 k and v (Qwen3.8-27B UD-Q3_K_XL, UD-IQ4_XS) is refused on both homes:
Vulkan feeds one form a site, and the head, shared-expert and stack checks ignore CUDA's per-site feeds.
**Done when:** The checks read the home's capability, the head serves on both homes with speculation on, and a cell on
the file's 8-layer cut drafts on the device within the routed bar of the CPU head.

## GLM-4.5-Air does not serve on the discrete homes

**Code:** `resident_decline_reason` (`dasllama/dasllama_gpu_resident.das`).
**Problem:** The whole-model driver has no form for a sigmoid router, an expert selection bias, or partial rotary
without qk-norm, so a load asked for Vulkan or CUDA fails naming them.
**Done when:** Decode and prefill on both homes serve the three forms, the hybrid split's host half takes the router,
and the model has a `performance/model_specs.das` row and driver cells.

## MLX weight formats have no discrete-home kernels

**Code:** the `KqFmt` members `mlx4`, `mlx8`, `mlx4b`, `mlx8b`, `mlx6b`; `test_cuda_mint_mlx_snapshot`
(`tests/test_cuda_mint.das`); `cpu_serves` (`dasllama/dasllama_cpu_mul.das`).
**Problem:** The CPU and Metal serve MLX snapshot planes as stored, but Vulkan and CUDA stamp no kernel for any member,
so a snapshot load with either home asked fails naming the format. The CPU home of a `modules/dasLLAMA_LLM` family
refuses them too: its multiply does not call the CPU kernels there are.
**Done when:** Each member has the device stamps, the mint's device layout and the row-major host forms on both homes,
`dasllama_cpu_mul` multiplies them, and the refusal tests are load tests.

## The KHR flash tile has no head-96 stamp

**Code:** `FaT`, `FaH96T` (`dasllama/dasllama_gpu_kernels_discrete.das`), `fa_khr_serves`, `FA_STAMPS`
(`dasllama/dasllama_vulkan_classes.das`).
**Problem:** The KHR branch walks a head in 64-wide pieces, so a device without cooperative matrix 2 sends phi-3's heads
of 96 to the chunked attention pair.
**Done when:** The KHR branch walks a head of 96 in 32-wide quarters on both discrete homes, `test_vkd_fa_khr` holds it
at 96, and the stamp joins `FA_STAMPS`.

# Metal home

## Metal refuses an NVFP4 plane under a per-tensor scale

**Code:** `kq_load_gpu_unserved`, `scale_unserved_at` (`dasllama/dasllama_metal_shapes.das`), `refuse_planes`
(`dasllama/dasllama_metal_memory.das`).
**Problem:** Metal serves nv4 off a compact row with no word for the per-tensor factor, so it declines such a plane by
site and member - the layout the ModelOpt NVFP4 files carry.
**Done when:** Metal's nv4 stamps apply the factor and the ModelOpt files serve on Metal.

## Drafters with per-tensor scales are not served

**Code:** `df_refusal` (`dasllama/dasllama_metal_dflash.das`), `dflash_scaled`, `dflash_book_walk_why`
(`dasllama/dasllama_dflash.das`), `GkDflashWalkArgs` (`dasllama/dasllama_gpu_kernels_common.das`).
**Problem:** Metal refuses a block drafter whose planes carry a per-tensor scale, and on every home the device selector
walk refuses a codebook with one, as `GkDflashWalkArgs` carries no scale.
**Done when:** Metal's drafter sites and the shared walk apply each plane's factor, a cell holds a scaled drafter's
device pass to the CPU arm with the scale dropped as the control, and the refusals are gone.

## Metal refuses the small indexer test model

**Code:** `dn_metal_ok`, `moe_metal_ok` (`dasllama/dasllama_metal_shapes.das`), the `micro-qwen4exp-realqsa` trunk.
**Problem:** `dn_metal_ok` takes a recurrent state of 128 alone and `moe_metal_ok` refuses the micro model's routed
block, so Metal's indexer cells need the large Flash-Next files.
**Done when:** Metal stamps the recurrent step at the micro model's state width, serves its routed block, and the micro
model's Metal cells run on its file's block.
