options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_transformer shared public

// dasLLAMA public front door. Re-exports the engine (dasllama_common) and pulls in every architecture
// so its [init] registration fires. Consumers `require dasllama/dasllama_transformer` get the full API
// plus all registered arches; adding an architecture = a new dasllama_arch_*.das + one require here.
require dasllama/dasllama_lint public
require dasllama/dasllama_common public
require dasllama/dasllama_layout   // [init]-only: registers the disk->compute layout hooks (repacks + GPU gathers) into dasllama_common; unset hooks panic at load
require dasllama/dasllama_moe public   // the MoE router/expert dispatch the block kernels reach through
require dasllama/dasllama_blocks public   // the transformer block kernels + the default block sets
require dasllama/dasllama_batch public   // eval_batch_ + BatchWorkspace — the B-session decode step
require dasllama/dasllama_attn_prefill public   // prefill_attention — the head-threaded prefill attention
require dasllama/dasllama_sampling public   // generate_/sample_/set_seed_/stats_ — re-exported so the umbrella keeps the generation API
require dasllama/dasllama_ple  // [init]-only: registers the gemma-4 PLE pre-step hooks into dasllama_common; it requires the engine back, so the umbrella breaks the cycle
require dasllama/dasllama_gpu_resident  // [init]-only: registers the whole-model GPU residency rail (overrides "vulkan" + the upload hook). Like the metal drivers below it requires the engine back, so the umbrella breaks the cycle; no device module, so it compiles everywhere
require dasllama/dasllama_load public   // the GGUF load walk: load_model_/load_gguf* — re-exported so every consumer of this umbrella keeps the load API
require dasllama/dasllama_image   // [init]-only: registers the CPU home's in-memory mint, which a q8 load_gguf / load_model_ serves; unset, the load panics
require dasllama/dasllama_arch_llama   // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_qwen2   // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_qwen3   // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_phi3    // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_gemma2  // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_gemma3  // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_gemma4  // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_qwen2moe  // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_qwen3moe  // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_qwen35  // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_qwen4exp  // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_gptoss  // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_mistral3  // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_arch_glm4moe  // side-effect require: fires the arch's [init] registration
require dasllama/dasllama_metal_shapes  // [init]-only: registers the PORTABLE metal servable predicate (pure model shape) — every build, so a non-Apple converter can bake the metal flavor
require ?das_metal dasllama/dasllama_metal_prefill  // [init]-only: registers prefill override "metal" (the dasMetal GPU-resident path). STRICT guard: Apple builds only; it lives here (not dasllama_common) because it requires the engine back — the umbrella breaks the cycle
require ?das_metal dasllama/dasllama_metal_decode  // [init]-only: registers decode override "metal" (same contract as the prefill line above)
require ?das_metal dasllama/dasllama_metal_tower  // [init]-only: registers the gemma4uv GPU tower encode (same contract as the prefill line above)
require ?das_metal dasllama/dasllama_metal_asr_dec  // [init]-only: registers the whisper cross-KV GPU driver (same contract as the prefill line above)
require dasllama/dasllama_mtp_gemma  // [init]-only: registers the gemma assistant drafter's sidecar resolver - backend-free, so every build finds the sidecar
require ?das_metal dasllama/dasllama_metal_mtp_gemma  // [init]-only: registers the gemma assistant drafter's "metal" seams (same contract as the prefill line above)
require ?das_metal dasllama/dasllama_metal_dflash  // [init]-only: registers the DFlash block drafter's "metal" device pass and joint rounds (same contract as the prefill line above)
require dasllama/dasllama_fat_start   // nolint:STYLE030,LINT019 — [init]-only: registers a fat exe's first-start race of the runtime section with the box-profile apply; it lives here, not in the facade, because the shipped bench and the rigs require this umbrella and never the facade
require ?vulkan dasllama/dasllama_math_vulkan  // [init]-only: registers "vulkan" (the GPU tier). STRICT guard: the C++ vulkan module is linked only where dasVulkan is installed. LAST on purpose: the vulkan drivers are the hot-edit modules, and require order is the jit obj-cache layout — a late position keeps the fat module prefix cached across driver edits
require ?vulkan dasllama/dasllama_vulkan_asr_dec  // [init]-only: registers the whisper cross-KV and decode-step hooks (the ?das_metal dasllama_metal_asr_dec line's twin on a build without das_metal)
require ?das_metal dasllama/dasllama_metal_nmt  // [init]-only: registers the Bergamot translation driver (`register_nmt_gpu`)
require ?das_metal dasllama/dasllama_metal_tts  // [init]-only: the StyleTTS2 and Pocket seats on the shared TTS driver over the Metal rail, after the Metal tower's own registration
require ?vulkan dasllama/dasllama_vulkan_nmt  // [init]-only: the same seat on a build without das_metal
require ?vulkan dasllama/dasllama_vulkan_tts  // [init]-only: registers the StyleTTS2 and Pocket seats on the Vulkan tower (the ?das_metal dasllama_metal_tower line's TTS half on a build without das_metal)
require ?vulkan dasllama/dasllama_vulkan_tower  // [init]-only: registers the vision and audio tower encodes (the ?das_metal dasllama_metal_tower line's twin on a build without das_metal); after the tier for the same cache-layout reason
require ?cuda dasllama/dasllama_math_cuda  // [init]-only: registers "cuda" under DASLLAMA_CUDA - the CUDA home's dense-slice driver in the Vulkan home's seats; the driver API loads at run time, and the guard is the `cuda` witness module dasCUDA compiles in exactly when the build is configured with it
require ?vulkan dasllama/dasllama_vulkan_mtp_gemma  // [init]-only: registers the gemma assistant drafter's "vulkan" seams on the resident driver (the ?das_metal dasllama_metal_mtp_gemma line's twin); after the tier for the same cache-layout reason
require ?vulkan dasllama/dasllama_vulkan_dflash  // [init]-only: the block drafter's device arm on the Vulkan resident driver; before the CUDA home's, which takes the seat under its ask
require ?cuda dasllama/dasllama_cuda_mtp_gemma  // [init]-only: the same seams under "cuda" on the CUDA home's resident driver, armed under DASLLAMA_CUDA alone
require ?cuda dasllama/dasllama_cuda_dflash  // [init]-only: the block drafter's device arm on the CUDA home's resident driver
require ?cuda dasllama/dasllama_cuda_tower  // [init]-only: the CUDA home's vision tower seats
require ?cuda dasllama/dasllama_cuda_tower_audio  // [init]-only: the CUDA home's audio seats, each family from the home its row names
require ?cuda dasllama/dasllama_cuda_tts  // [init]-only: the CUDA home's StyleTTS2 and Pocket seats
require ?cuda dasllama/dasllama_cuda_nmt  // [init]-only: the CUDA home's Bergamot translation seat (`register_nmt_gpu`)
