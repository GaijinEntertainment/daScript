options gen2
options _comment_hygiene = true
options _dasllama_internal = true

//! dasLLAMA's environment knobs, declared as `[EnvConfig]` structs (daslib/clargs) — one struct
//! per area, one field per variable, the field initializer as the default and the doc line on the
//! declaration. `env_config(type<T>)` loads each struct ONCE at context init into the `g_env_*`
//! globals below; read sites touch plain struct fields, never the environment. `ENVIRONMENT.md`
//! is GENERATED from the declarations (`harness/gen_env_doc.das`) and `tests/test_env_registry.das`
//! fails when a variable is read anywhere in the tree without a declaration here.
//!
//! Semantics (shared with clargs and daslib/build_const): flags read ""/0/false/off/no any-case as
//! false and anything else as true; set-but-empty counts as unset; garbage numeric text logs a
//! warning and keeps the default. `Option<T>` fields are tri-state — they stay `none` when the
//! variable is unset, for knobs whose effective default is computed at runtime.
//!
//! The globals load once, at context init. `set_env_variable` after startup is INVISIBLE to them —
//! arm a child process's environment instead of mutating your own.

module dasllama_env shared public

require dasllama/dasllama_lint public
require daslib/clargs
require daslib/env_registry public
require daslib/option public
require daslib/rtti
require daslib/fio
require strings

// ===== Engine =====

[EnvConfig(env_prefix = "DASLLAMA")]
struct public EngineEnv {
    @clarg_doc = "Use the prepared-image file beside a source model for millisecond reloads. 0 skips the file: LLM ggufs take the full parse - on an armed Vulkan or CUDA home a q8 load streams the gguf onto the card and keeps no weight plane on the host; audio carriers mint the image in memory and serve that (they are always image-backed)."
    image : bool = true

    @clarg_doc = "Persist the prepared image beside the source; 0 leaves no .dlim behind: the image is built in memory and served, and where an armed Vulkan or CUDA home would take the lane the gguf streams onto the card with no lane built and no weight plane kept on the host."
    image_save : bool = true

    @clarg_doc = "Allow the CPU prefill path even when a GPU prefill override is registered."
    cpu_prefill : bool = false

    @clarg_doc = "How a session's K/V cache starts where no caller pinned it in process (set_kv_init): unset or `unfilled` sizes the slabs and writes no byte - a row is written before it is read, and a page no row landed on is never resident; `zero` fills them with zeros; `poison` with 0xFF bytes, a NaN in every codec, so a read of an unwritten row shows in the logits; a paged session's pages start the same way as they grow. Any other spelling reads as unfilled, and the load says so."
    kv_init : string = ""

    @clarg_doc = "Pin prefill to one registered override by name (e.g. metal, vulkan); anything else declines before upload."
    pin_prefill : string = ""

    @clarg_doc = "The block drafter's confidence cut (DFlash2): a greedy round keeps its drafts while the running product of their selector probabilities - a pick's share of its position's top-k scores' softmax - stays at or above this; the verify runs one row a kept draft, so a draft the drafter itself doubts costs no row. 0 (default) leaves a trunk its own default - 0.25 over a trunk of routed experts on a home that applies the cut on the device (Metal: the verify keeps its rows and the experts skip the ones past the kept depth), 0.5 over routed experts elsewhere - a hyper-connection trunk on any home, any routed trunk on a Vulkan or CUDA home - none on any other trunk - and a negative value keeps every draft. The server's --draft-confidence and set_dflash_confidence set the same."
    dflash_confidence : float = 0.0

    @clarg_doc = "The draft head's chain cut (MTP / NextN): a round of several drafts stops drafting at the first draft the head holds under this probability - that draft still takes its verify row, the ones after it are never drafted. 0 (default) leaves a trunk its own default - 0.5 on a greedy round over a hyper-connection trunk of routed experts, none elsewhere - and a negative value drafts the round's whole depth on every trunk; set_mtp_chain_min_p overrides it."
    mtp_chain_min_p : float = 0.0

    @clarg_path
    @clarg_doc = "Split NextN/MTP head GGUF to attach to the trunk being loaded (the split mtp-<model>.gguf form: its blk.<n_layers>.* tensors become the draft block; its copies of the trunk's tables are ignored). Default: the mtp-<trunk basename> sibling beside the trunk when present. The head rides the split-shard walk, so one prepared image carries trunk and head."
    mtp_head : string = ""

    @clarg_doc = "Whether a load takes a NextN/MTP draft head - the file's own or a split head beside it. 0 loads the trunk alone on every home: no head plane is read, mapped, uploaded or kept, so a head a home cannot serve never fails the load, the model serves plain decode, its image is its own lane (`-nohead`), and asking speculation of it fails by name. set_nextn_head pins it in process; the server's mtp = 0 asks it for that slot's load."
    nextn : bool = true

    @clarg_doc = "RoPE scaling override for the load: yarn | linear | none; unset keeps the file's rope.scaling keys, none drops them (a file's per-pair factor tensors and attn_factor stay, as llama.cpp keeps them). yarn folds the NTK-by-parts frequency ramp and the 1 + 0.1 ln(s) magnitude into the rope tables (llama.cpp --rope-scaling yarn). The Qwen families publish the recipe (Qwen2.5-Instruct 7B and up, Qwen3, Qwen3-Next / 3.5 / 3.8: factor 4 over the trained context) and ship no scaling keys because static YaRN costs a little on short texts - arm it when a conversation needs the length; no other vendor validates it, and a non-Qwen file logs a warning. The override is baked into the prepared image, under its own lane."
    rope_scaling : string = ""

    @clarg_doc = "The RoPE scaling factor s (the context multiplier) for the override; 0 = the file's rope.scaling.factor, and yarn needs one."
    rope_scale : float = 0.0

    @clarg_doc = "YaRN: the original training context the factor extends; 0 = the file's original_context_length, else its context_length (llama.cpp --yarn-orig-ctx)."
    yarn_orig_ctx : int64 = 0l

    @clarg_doc = "YaRN: the low correction dim beta_fast; 0 = the file's, else 32."
    yarn_beta_fast : float = 0.0

    @clarg_doc = "YaRN: the high correction dim beta_slow; 0 = the file's, else 1."
    yarn_beta_slow : float = 0.0

    @clarg_doc = "Pin the matmul backend by name, bypassing the measured auto-selection."
    pin_backend : string = ""

    @clarg_doc = "The one-pass rare rail runs an expert's rows through the batched expert cores (the plane read once a tile); 0 = the rows core a row (the A/B arm)."
    rare_batched : bool = true

    @clarg_doc = "The one-pass rare rail hands the job queue a job a four-row tile of one expert: an expert's rows stay together, so they reach the tile, and a much-picked expert still spreads over the lanes; 0 = the (expert, row) pair list cut by rows, which splits an expert's rows over jobs under a tile."
    rare_expert_jobs : bool = false

    @clarg_doc = "The rows an expert's leftover - its rows past the last whole four-row tile - needs to ride one more four-row tile padded with spare rows, on the batched rare rail: 2 or 3. 0 = a leftover row runs the rows core, each row its own read of the plane."
    rare_pad : int64 = 0l

    @clarg_doc = "The meet hands the host this many of a streamed layer's rarest experts before the device claims any (0 = none: the two sides claim at their own pace) - a measurement lever, so a carrier the device would take whole still runs the host rail."
    moe_host_first : int64 = 0l

    @clarg_doc = "The jobs a worker lane one pass of the host's routed sum hands the job queue (the gate, up and down passes over the experts the device does not hold): 1 = a job a lane, so a pass ends with its slowest lane; more cuts the rows finer and lets the lanes claim them as they free."
    moe_rail_jobs : int64 = 4l

    @clarg_doc = "The host's routed sum over the experts the device does not hold runs its gate, up, activation with requant, and down as one staged dispatch a layer - the lanes' copies of the work are made once, where three dispatches make them three times; 0 = a dispatch a pass, the same-build A/B."
    moe_rail_staged : int64 = 1l

    @clarg_doc = "The host's routed sum of a decode step runs a job a pick: the pick's whole chain - gate, up, activation with requant, down - on one lane, so a step with p picks on the host keeps p lanes busy and its wall is one pick's chain. 0 = the passes cut by rows over every lane (DASLLAMA_MOE_RAIL_STAGED)."
    moe_rail_expert_jobs : bool = false

    @clarg_doc = "How an IQ3_S weight is served: grid = the disk form (the 3.44-bit grid planes, decoded by a gather), lut = the iq3s4 form (a 4-bit codebook index a superblock, decoded by the LUT kernels - exact, 17% more bytes, the CPU decode several times faster), auto = lut on the CPU rails and the Vulkan tier, grid under the Metal tier (every home serves both forms at every site)."
    iq3s_serve : string = "auto"

    @clarg_doc = "Pin the batched (prefill) matmul backend independently of the decode one."
    pin_batch_backend : string = ""

    @clarg_doc = "Arm the MoE expert-reuse counter (probes and servers; benches use set_expert_reuse instead)."
    expert_reuse : bool = false

    @clarg_doc = "Print engine diagnostics (tier selection, upload plan, arm/decline reasons)."
    noisy : bool = false

    @clarg_doc = "A paged scheduler serving device-home streams keeps their openings in its prefix cache too - a recurrent model's checkpoints and the finished turns' rows copied down to host RAM under the cache's budget, taken back up into a region when a request opens with one the device no longer holds; 0 keeps the regions' parked claims and checkpoint rows alone - the A/B rail."
    device_pool : bool = true

    @clarg_doc = "A paged scheduler closes a finished turn - evals its closing tokens and files the turn's end in the prefix cache, so the conversation's next turn attaches there. 0 files nothing at a turn's end: the next turn attaches at the prompt's own checkpoint and prefills the reply again. A measuring knob: the close runs in line after the last token, ahead of the next request. With it off a stream on a GPU device home parks its rows as they stand, no closing token evaled. A device-home stream closes no turn unless its slot asks (`turn_close`)."
    turn_close : bool = true

    @clarg_default_doc = "2 (the top notch)"
    @clarg_doc = "A/B rail for the dispatch caller's thread priority, -2..2; unset claims the top notch."
    caller_prio : int = 2

    @clarg_doc = "Let the engine dispatch on a job queue nobody configured with setup_dasllama_jobque: a loud warning instead of the panic. A bare queue decodes ~200x slower, so only a run measuring that regime wants it."
    allow_bare_jobque : bool = false

    @clarg_doc = "Run every kernel on the calling thread: no dispatch to the job queue at all, whatever queue exists (set_single_thread is the runtime spelling). The browser build's baseline and the figure that says what the worker pool buys."
    single_thread : bool = false

    @clarg_doc = "Regenerate the stored parity truth files instead of comparing against them."
    truth_refresh : bool = false

    @clarg_doc = "Bucket gguf -> image conversion time by kind over the weight walk; one clock pair per tensor."
    conv_prof : bool = false

    @clarg_doc = "Permit a big gguf load without -jit; the transforms run interpreted, so expect minutes per GB."
    allow_interp_load : bool = false

    @clarg_doc = "Advisory source-mapping readahead at gguf load (cold-conversion fix); =0 restores on-demand faulting."
    prefetch : bool = true

    @clarg_doc = "A gguf's mapped pages leave the process's resident memory tensor by tensor, each as the next tensor's read begins, so a load, a mint or a convert holds the tensor in flight and not the file; =0 keeps every page read until the mapping closes (the A/B arm)."
    source_release : bool = true

    @clarg_doc = "Readahead of the prepared image at its map (madvise WILLNEED, synchronous on macOS): a purged page cache then reads the whole image at the SSD's rate before the first token - 103 GB in 15 s on the M5 - instead of paying 2.5x on the routed expert stacks over the first 128 tokens, and a WARM map pays ~2.5 s for the page walk in place of 65 ms. A serving process that runs for hours wants it; a bench, a test or a short session does not. An n-gram model's hash table is read ahead either way: its rows are random pages of the whole table, so an unread table hard-faults every token."
    prefetch_image : bool = false

    @clarg_doc = "The most jobs the page touch of a mapped PLE n-gram table rides, each reading its chunk of the table ahead and then touching it; 1 touches on the load's thread."
    ngram_touch_jobs : int = 8

    @clarg_doc = "The streaming silero VAD (`vad_iter_feed`, the live-mic callers) runs each feed's whole chunks through the GPU driver's VAD seat (Metal, or Vulkan where it serves) instead of the CPU chunk step; off, the measured-faster form for one 32 ms chunk. The batch VAD (`vad_probs`, `find_speech_timestamps`) takes the seat whatever this says; `set_vad_stream_gpu` is the in-process twin."
    vad_stream_gpu : bool = false

    @clarg_default_doc = "unset (each family's own lane)"
    @clarg_doc = "The weight lane an audio tower load asks for where the program pins none, on every home: whisper's encoder, qwen3a, the chat towers (load_audio_tower: qwen2audio, voxtral, ultravox, omni), canary, parakeet, gemma4a and GigaAM - not the vision towers, TTS or the LLM. 8 = the q8 lane; 16 = the exact lane - the f16 image on a GPU home, the family's exact f32 planes on a CPU-only run; unset = each family's policy (q8 on every GPU home, GigaAM's exact lane on Metal, the chat towers' f32 load on a CPU-only run). Any other number logs a warning and keeps the policy. A family's API pin beats it (set_<family>_q8, set_asr_tower_q8, set_audio_tower_q8, the facade's set_asr_fp32 / set_asr_tower_fp32) and reset_<family>_q8 returns to it; set, it beats DASLLAMA_VK_GIGAAM_EXACT, which moves only GigaAM's default on the discrete homes. It asks a lane and changes nothing about what serves it: a lane the asked home cannot serve fails the load naming the home and the reason, as the pin does, and a quantized GigaAM carrier keeps its own planes (a pin alone dequantizes it). Where it decides a lane it says so once a process (`dasLLAMA: DASLLAMA_AUDIO_LANE=<v> ...`), and each load's lane line names it."
    audio_lane : Option<int>
}

// Tri-state on purpose: the tier's effective defaults are computed from set_gpu_tier_want state
// at query time, so these keep the "was it set" bit (gpu_want_* in dasllama_gpu_tier.das).
[EnvConfig(env_prefix = "DASLLAMA")]
struct public GpuTierEnv {
    @clarg_default_doc = "off"
    @clarg_doc = "Ask for the GPU home: the whole-model driver serves the model - a MoE the card does not hold whole runs hybrid - or the load fails naming why. On a Vulkan build it is also the want the tower driver reads before any device init: the vision and audio towers' block loops serve on the device only while it is on, and decline `device` otherwise."
    gpu : Option<bool>

    @clarg_doc = "The environment's spelling of the GPU home (the program's is `set_gpu_home`, dasllama-server's its `--gpu vulkan | cuda` key): on, the CUDA home takes the GPU tier's seats in place of the Vulkan home (with DASLLAMA_GPU on) - the whole-model driver for a dense q8 model on an NVIDIA card through the driver API and NVRTC, no Vulkan call made, and the tower seats on the CUDA tower driver - the vision towers (gemma3v, gemma4v, gemma4uv, qwen3v, qwen25v), every audio tower (the whisper-class towers, qwen3a, gemma4a, canary, parakeet, GigaAM), the whisper decoder, the transducer and CTC heads and the silero VAD. Off, the Vulkan home holds the seats until a program moves them. A build without dasCUDA (`DAS_CUDA_DISABLED`, or a 32-bit host) has no CUDA home: the knob is ignored with one warning and the Vulkan home keeps the tier."
    cuda : bool = false

    @clarg_default_doc = "-1 (auto)"
    @clarg_doc = "How many MoE layers to stream rather than hold resident; -1 is auto."
    gpu_moe_stream : Option<int64>

    @clarg_default_doc = "probed"
    @clarg_doc = "Override the detected VRAM budget in MiB that sizes the resident expert stacks; a pinned cap takes no headroom and reads no OS room."
    gpu_vram_mb : Option<int64>

    @clarg_default_doc = "built-in floor"
    @clarg_doc = "Lower the context floor for arming the resident decode driver, for a short-context session on a small card."
    gpu_min_ctx : int64 = 0l

    @clarg_default_doc = "the model's context"
    @clarg_doc = "Cap the resident driver's KV mirror at this many positions (the card's room and the 4 GiB binding cap on the widest layer's rows still bound it); a cap under the arming floor lowers the floor to the cap (never under 256), since the cap is the shape the caller serves; 0 follows the model's context; a server keeps the model's."
    gpu_ctx_max : int64 = 0l

    @clarg_doc = "The context pin (DASLLAMA_GPU_CTX_MAX, set_gpu_ctx_max) is the context asked, not a cap: a K/V mirror the card cannot hold at it fails the load instead of shortening the context; the load log names the room."
    gpu_ctx_strict : bool = false

    @clarg_default_doc = "0"
    @clarg_doc = "The whole-model driver's prompt window in rows: the prefill panels' size, and the rows a hyper-connection model's host expert step and the hot pool's window chain take at once; a longer prompt runs as sequential windows, each paying every routed layer's expert pass again. 0 (the default) lets the driver pick: on the CUDA home 8192 where the plan at that window still holds every routed layer's experts on the device and as many pool slots and checkpoint rows as the 4096-row plan, else 4096 where its plan fits with the wider window's scratch, else 2048. Rounded down to a multiple of 128, never under 128; the plan charges the panels at this count, so a wider window shortens the K/V mirror or the pool. A window past 8192 rows, and on any home but CUDA one past 4096, is the knob's alone, never the driver's pick: a wider window reads each routed expert fewer times a prompt and costs scratch by the row (Qwen3.8-Flash-Next on the Radeon 8060S: about 0.75 MB a row, and about 2 percent of a 32k prompt's prefill at 16384 rows). A recurrent model takes one on the Vulkan home where its scans run the 32-row form and on the CUDA home where they run the chunked form, and keeps to 4096 elsewhere; on the Vulkan home an indexer model's first window keeps to 4096 rows."
    gpu_pf_rows : int64 = 0l

    @clarg_default_doc = "0"
    @clarg_doc = "The rows from which a streamed routed layer's prompt window on the CUDA home runs every picked expert on the device: the layer's stack is copied whole onto a stream slot while the layer before it computes, the window's rows are read where they stand, the routed sums stay on the device, and the router's logits alone cross to the host. 0 (the default) is 1536 rows, a shorter window splitting its experts with the host (the meet); a count names the rows; -1 keeps the meet at every size, on the chain's ring of experts in place of the two whole-layer slots."
    gpu_pf_device_rows : int64 = 0l

    @clarg_doc = "A prefill call longer than the whole-model driver's prompt window runs its odd part as the first window and whole windows after it; unset, the whole windows run first and the odd part last. The short window costs the most a row, and first it runs where the fewest keys lie behind it. An odd part under 128 rows stays last."
    gpu_pf_odd_first : bool = false

    @clarg_doc = "A prefill call longer than the whole-model driver's prompt window walks its windows layer by layer on the CUDA home: every window runs a streamed layer before the next layer starts, its residual rows parked on the device between layers, so the layer's expert stack is copied to the card once a call and not once a window. The windows are cut evenly. Taken by a one-segment call with no head warm, on the plain window chain or the hyper-connection chain (whose windows keep their wide rows in a device plane each); any other call walks window by window. 1 = a call of any length the context holds; a count past 1 = a call of that many rows at the most - the plan sets aside the windows' planes for that many rows. 0 = window by window."
    gpu_pf_layers : int64 = 0l

    @clarg_doc = "A prefill call's short last window rides the layers the window before it brought up, on the CUDA home: the scheduler hands a device-home stream its prompt window and a remainder under the rows a streamed layer keeps on the device as ONE call, and the driver walks that window and the remainder as a pair, layer by layer - the remainder wholly on the device, on the stack the full window's pass copied up. A remainder under 128 rows takes rows off the full window's end. 0 = the remainder is a call of its own, its experts shared with the host."
    gpu_pf_ride : int64 = 0l

    @clarg_doc = "The segmented prefill window - several streams' prompt chunks as one window - also serves a model whose routed experts are shared with the host: the window's rows route as one, the card and the host meeting over all of them. Unset, such a model's streams prefill one call a stream. A hyper-connection model stays one stream a window."
    gpu_pf_segs_host : bool = false

    @clarg_doc = "A token step of several rows - the N-row token command's, a verify's - asks the cache ring on a layer whose decode experts live there: a pick whose expert the ring holds runs on the device's hit chain, the rest stay the host's, and the hottest missed experts are offered to the ring, as the one-row step does. Unset, such a step sums every pick of a ring layer on the host."
    gpu_dec_rows_ring : bool = false

    @clarg_doc = "The CUDA home steps several streams' rows in one token command on the hyper-connection chain with host-served experts: 1 = the N-row command runs the chain's segments over the rows, the n-gram side input taking each row as a token of its own region; 0 = such a model's batched step runs a row at a time."
    gpu_dec_rows_hc : int64 = 0l

    @clarg_doc = "A token step of several rows sums the picks the host keeps a row at a time on the one-row step's rail - every lane on a row's experts - where the step keeps this many picks or fewer; past it, and at 0, the rows' picks run an expert a lane. The rail wins while the kept picks are fewer than the lanes."
    gpu_dec_rows_rail : int64 = 0l

    @clarg_default_doc = "32"
    @clarg_doc = "An integrated GPU's cap on a prompt window, in billions of rows x keys x key-row width: a window that attends a deep context comes down in 256-row steps until it is under the cap, since a layer's attention over a window is one job and the driver resets the device under a job that runs too long. 32 (the default) holds that job short on the Radeon 8060S with the slowest attention kernel; a larger value keeps a wide window whole where the model's attention is fast, 0 lifts the cap."
    gpu_pf_key_gelems : int64 = 32l

    @clarg_default_doc = "0"
    @clarg_doc = "The recurrent-state checkpoint rows a mirror region keeps on the device, 1 to 4: the positions of a parked context a later request can take up without a prefill (a shared opening, a retried or edited last message). Each row is a whole recurrent state a stream. 0 = the plan's pick: 4, or the most it holds whole down to 1."
    gpu_dn_snaps : int64 = 0l

    @clarg_doc = "Stream each routed layer's expert stack to the device for the prompt, where the routed experts serve on the host (a hyper-connection model, or a plain MoE's host layers) - on the Vulkan tier over its transfer queue, on the CUDA home over its copy stream: a device slot (a layer's stack, or under DASLLAMA_GPU_MOE_SPLIT the per-expert chain's ring of experts), the copies landing while the chain computes, the host summing what the meet hands it. 0 keeps the host's sums and the hot pool's window chain for the prompt; either way the host layers' expert stacks are held once, in device layout, in pinned host memory, the host reading them through the row-major kernels."
    gpu_pf_stream : bool = true

    @clarg_doc = "The window chain's cut at a shared-K/V tail: where a model's last layers read a donor layer's K/V rows and keep no row state of their own (gemma-4's E series: 20 of E2B's 35 layers), a prompt row whose output nobody reads stops at the last layer that stores K/V rows, and only each segment's last row walks the tail. 0 walks every row through every layer. An embedding's call, the NextN head's prompt warm and a captured layer inside the tail keep every row whatever the value."
    gpu_pf_tail_cut : bool = true

    @clarg_default_doc = "0 (the plan's own count)"
    @clarg_doc = "Serve at least this many routed layers' experts on the host - the first in layer order - on the whole-model driver of any MoE that routes no more picks a row than the split command serves, the gemma-4 MoE with its parallel dense expert included, whatever the card holds (set_gpu_host_layers in process): the host-layers form, with its split token command and cut window chain, reached on any card. A hyper-connection model serves every routed layer on the host regardless."
    gpu_host_layers : int64 = 0l

    @clarg_doc = "The K/V codec the whole-model driver's mirror is asked to arm at, where no caller set one in process (set_gpu_kv_dtype): auto (the default: f16, or q8_0 on a CPU with no hardware half-float convert, or nvfp4 for a Qwen4 model on a home that serves it), f16, q8_0 (half the f16 mirror's bytes), tq4 (a quarter) or nvfp4 (a quarter; the CUDA home on a Blackwell card, q8_0 on any other). Sessions of the armed codec are served; any other spelling reads as f16."
    gpu_kv : string = ""

    @clarg_doc = "A sliding-window layer's K/V mirror rows on a GPU home hold its window plus the rows one command writes, a position's row at its slot of that ring; 0 keeps every position's row (the flat slab, the A/B lever). A ringed history serves a continuation that starts no more than that slack under the rows it holds; one further back prefills again."
    gpu_kv_ring : bool = true

    @clarg_doc = "Split each STREAMED expert layer's prefill between the GPU (the experts it can stream in the CPU's time) and the CPU (the rest, concurrently); 0 streams whole layers."
    gpu_moe_split : bool = true

    @clarg_doc = "A decode token's picks on a streamed layer take the prefill's route: the meet claims them as the GPU's per-expert DMAs from the busy end and the CPU's rail from the rare end, in place of the one-row host step. The experiment knob; the window floors lift under it."
    gpu_dec_meet : bool = false

    @clarg_doc = "The widest prompt window, in rows, a cache-ring layer splits by residency: the experts the ring already holds run on the device where they stand, every other expert is the host's, and the window lands none - where the meet lands the device's share over the link. A ring that holds under half the window's picks leaves the window to the meet, which fills it. 0 = every window takes the meet."
    gpu_pf_ring_rows : int64 = 0l

    @clarg_doc = "DASLLAMA_GPU_PF_RING_ROWS: the share of a window's picks, in percent, the ring has to hold for the window to split by residency; under it the window takes the meet."
    gpu_pf_ring_share : int64 = 50l

    @clarg_doc = "DASLLAMA_GPU_PF_RING_ROWS: 1 = a split window balances the two sides - the experts the ring holds are the device's, then a share of the rest, the most picked first, and the host takes the others; the share moves a layer at a time by which side finished last. 2 = the share is computed a window from its own rows: the experts beyond the ring's are landed, the most picked first, while the device's time for them - a landing an expert, its kernels a row - stays under a margin of the host's time for what is left, at the host's measured time a row; a take-back lowers the margin, a run of windows with none raises it. 0 = the split by DASLLAMA_GPU_PF_RING_SHARE."
    gpu_pf_balance : int64 = 0l

    @clarg_doc = "DASLLAMA_GPU_PF_BALANCE: the share of a window's experts the ring does not hold that the device takes at the start, in percent."
    gpu_pf_balance_start : int64 = 30l

    @clarg_doc = "1 = a prompt window's meet on the CUDA home lets the host take back bundles the device has queued and not begun: when the host has summed its own end of the list it claims the device's bundles from the last one back, and a claimed bundle's kernels on the device run nothing. 0 = the host waits for the device's queue at the join."
    gpu_pf_steal : int64 = 0l

    @clarg_doc = "The bundles of a prompt window's expert chain the CUDA home keeps queued and unfinished before a push is declined, on a cache-ring layer (at most the chain's 16 entries). 0 = 4. A deeper queue hands the device more of a layer before the host's first batch; with DASLLAMA_GPU_PF_STEAL=1 the host takes back what the device does not reach."
    gpu_xf_ahead : int64 = 0l

    @clarg_doc = "1 = in a prompt window's meet on the CUDA home, under a device share (DASLLAMA_GPU_PF_BALANCE or the residency split), the host's whole end - every expert past the share - runs as one batch started on the job queue's lanes alone, and the calling thread chains the device's whole group meanwhile: its bundles of ring residents, then the ones that land experts, each waiting its own landings. The thread joins the batch after, and the host then takes back, several bundles a batch, what the device has not begun (DASLLAMA_GPU_PF_STEAL=1). 0 = the host's batches and the device's bundles alternate on the calling thread."
    gpu_pf_onego : int64 = 0l

    @clarg_doc = "The experts of the NEXT routed layer a prompt window's meet lands ahead on the CUDA home, once its own layer is chained (DASLLAMA_GPU_PF_ONEGO=1): the session's most picked experts of that layer the cache ring does not hold, queued behind the copies already in flight, so the link carries them while it would stand idle and the next layer finds them in the ring. 0 = a layer's experts land when its picks are known."
    gpu_pf_ahead : int64 = 0l

    @clarg_doc = "The rows a window is expected to give an expert - by the expert's share of its layer's picks so far - from which the expert lands ahead (DASLLAMA_GPU_PF_AHEAD): under it the expert is left to the host."
    gpu_pf_ahead_rows : int64 = 6l

    @clarg_doc = "The meet's two frontiers on the CUDA home (with DASLLAMA_GPU_PF_ONEGO and DASLLAMA_RARE_EXPERT_JOBS): the host's lanes write the region they have reached where the device reads it, and a bundle the device comes to within this many experts of it is left to the host; after its own end the host walks the device's bundles from the last back as one batch of expert jobs, each skipping where the device already took its bundle. 0 = the device takes every bundle no ask stands on, and the host takes bundles back four at a time."
    gpu_pf_front : int64 = 0l

    @clarg_doc = "The meet queues the read of the device's sums right behind its last bundle (with DASLLAMA_GPU_PF_ONEGO), ahead of the batch it lands for the next layer: the card carries its copies to and from the host in the order they were queued, so a read queued at the join waits behind that batch. 0 = the read is queued at the join."
    gpu_pf_out_early : int64 = 0l

    @clarg_doc = "Where a batch landed ahead (DASLLAMA_GPU_PF_AHEAD) is judged through or late: 0 = at its window's join, 1 = at the next window's opening."
    gpu_pf_ahead_judge : int64 = 0l

    @clarg_doc = "A second batch lands ahead (DASLLAMA_GPU_PF_AHEAD) for a layer once its window's rows and logits are queued for the host, while the device still computes them: the experts the first batch did not reach, as many as are through when the window opens (the batch sizes itself as the first one does). 0 = one batch a layer, during the layer before."
    gpu_pf_ahead_more : int64 = 0l

    @clarg_doc = "1 = a bundle of a prompt window's expert chain on the CUDA home combines in one kernel launch, a workgroup a window position over that position's rows of the bundle, where it made one launch an expert. The sum's order is the same. 0 = a launch an expert."
    gpu_xf_combine : int64 = 0l

    @clarg_doc = "1 = on the CUDA home, where a prompt's window planes ride the expert cache ring, they are laid for each prompt call's rows - the least of 128, 256, 512 ... rows that holds the call, up to the full window (DASLLAMA_GPU_PF_ROWS) - and the ring gives up only the bytes that layout takes, by every ring's own share; a short prompt then leaves the ring's experts where they are. 0 = the planes are laid once for the full window and a prompt takes the ring's window ends whole."
    gpu_pf_fit : int64 = 0l

    @clarg_doc = "1 = in a prompt window's meet on the CUDA home, the experts past the device's share (the host's, under DASLLAMA_GPU_PF_BALANCE or the residency split) are a tail both sides work: the host from the far end, the device from the near end once it has room, in bundles whose kernels read the experts off the host's pinned cache in place. Nothing is uploaded for a tail bundle, so the host takes one back for free (DASLLAMA_GPU_PF_STEAL=1, which the tail needs). The value is the bundles the device may have in flight and still be handed a tail bundle: 1 = only with nothing queued. 0 = the device runs nothing past its share."
    gpu_pf_tail : int64 = 0l

    @clarg_doc = "The hot expert pool fills by DMA: a token's miss is copied off its pinned stack into the pool's coldest unpicked slot on the home's copy queue (the Vulkan tier's transfer queue, the CUDA home's copy stream), every miss a step and no host time, so the next token finds it; and a prompt's streamed window serves the pool's hits off their slots first and lands its busiest misses in the pool's free and coldest slots, so the decode behind the prompt starts warm. 0 keeps the host's gather-and-upload fill under its step budget and the window off the pool. The A/B knob."
    gpu_hot_dma : bool = true

    @clarg_default_doc = "0"
    @clarg_doc = "The share of a decode step's pool misses the DMA fill admits past the heat gate - the warmest first, each into the coldest unpicked slot, landing for the next step while this step's host sums them - so the pool's working set follows the stream instead of the gate's hot few. 0 keeps the heat gate alone; 1 admits every miss the tier can copy. Needs DASLLAMA_GPU_HOT_DMA."
    gpu_hot_share : float = 0.0

    @clarg_default_doc = "0"
    @clarg_doc = "Hot expert slots a layer: on the whole-model driver with the routed experts on the host (a hyper-connection MoE, or a plain MoE's host layers), the slots of the hot expert pool - unset = every slot that fits beside the weights, the token table and the mirror, else up to 32 out of the mirror's context; a count asks that many; 0 keeps every routed expert on the host."
    gpu_heat : Option<int64>

    @clarg_doc = "Report lifetime GPU queue submissions (real commands plus staging round-trips), and trace every routed row the host sums - the split token command's host segment and the CPU forward alike - as one moe_k line (the layer, the session, the first pick, the L1 of the feed row and of the routed sum). The tower chains' and the TTS seats' device time by profile role, a report a chain (`<home> tower <chain> gpu:`): the Vulkan tower's chains and every home's TTS seats - Vulkan, CUDA and Metal. Also the host spans of a millisecond or more: a Metal window's host marks, a Metal residency commit, a K/V mirror slice's regrow, a scheduler stream's reap."
    gpu_prof : bool = false

    @clarg_doc = "Report the decode thread's time across the whole-model driver's token command on the CUDA home, split by what the thread was doing - the segments' launch calls, the waits for their ends, the routed layers' picks, the cache's split and offers, the hit chains' launch calls, the host's sum of the misses - as one `decode clock` line every 64 tokens (LOG_INFO): a token's parts in microseconds, which sum to its wall, and its segment, hit and miss counts. It traces nothing else, so the token's speed stands."
    gpu_dec_clock : bool = false

    @clarg_doc = "The job queue's per-lane trace of a few token commands of the whole-model driver, saved to this file (it opens in utils/jobque-timeline): a marker a token and a routed layer, the host's routed sum colored a pass - feed, gate, up, activation and requant, down, reduce. The trace starts at token command DASLLAMA_GPU_DEC_TRACE_AT since the load and runs DASLLAMA_GPU_DEC_TRACE_TOKENS of them. The marks compile in under JOBQUE_PROFILING=1 alone; without it the file holds the lanes' jobs with no color."
    gpu_dec_trace : string = ""

    @clarg_doc = "DASLLAMA_GPU_DEC_TRACE: the token command, counted since the load, the trace starts at."
    gpu_dec_trace_at : int64 = 300l

    @clarg_doc = "DASLLAMA_GPU_DEC_TRACE: the token commands the trace runs."
    gpu_dec_trace_tokens : int64 = 4l

    @clarg_doc = "The job queue's per-lane trace of one prompt of the whole-model driver, saved to this file (it opens in utils/jobque-timeline): a marker a routed layer's window, a host batch of the meet and the join. The trace covers prefill call DASLLAMA_GPU_PF_TRACE_AT, counted since the load over the calls of DASLLAMA_GPU_PF_TRACE_ROWS rows or more. The marks compile in under JOBQUE_PROFILING=1 alone."
    gpu_pf_trace : string = ""

    @clarg_doc = "DASLLAMA_GPU_PF_TRACE: the prefill call, counted since the load, the trace covers."
    gpu_pf_trace_at : int64 = 3l

    @clarg_doc = "DASLLAMA_GPU_PF_TRACE: a prefill call of fewer rows is not counted."
    gpu_pf_trace_rows : int64 = 32l

    @clarg_doc = "A ranked expert profile the CUDA home's cache ring is filled from, at the load and after every prompt: a file of (layer, expert) pairs, the most picked first ('STRP', version 1 - the layer count, the expert count, the pair count twice, then two 16-bit numbers a pair). The experts already in the ring that the profile ranks inside the ring's room stay, the rest leave, and the missing ones land in rank order. Unset: the ring fills from decode's misses alone."
    gpu_ring_seed : string = ""

    @clarg_doc = "With DASLLAMA_GPU_RING_SEED: every fill of the ring from the profile also sets each expert's pick heat from its rank, so the ring keeps a profiled expert against a miss until the picks of the running text outweigh the profile."
    gpu_ring_seed_heat : bool = false

    @clarg_doc = "The half-life, in decode tokens, of an expert's pick heat on a layer whose experts live in the CUDA home's cache ring: an expert its layer's token step did not pick cools every token, so the ring keeps what the running text picks. 0: the heat is a pick count that halves every 256 routed rows."
    gpu_ring_cool : float = 8.0

    @clarg_doc = "The misses a layer's token step offers the CUDA home's cache ring, the hottest first (1 to 8)."
    gpu_ring_offers : int64 = 4l

    @clarg_doc = "Record the routed picks of every layer's host expert step under the whole-model driver - a layer, its rows, k expert ids and weights a row, in serving order - and write them to this file when the model drops: the hot expert pool's policy experiments replay the trace offline (harness/hot_pool_sim.das). Unset: no trace."
    moe_trace : string = ""
}

// ===== Vision =====

[EnvConfig(env_prefix = "DASLLAMA")]
struct public VisionEnv {
    @clarg_default_doc = "40 (the gemma-4 model default)"
    @clarg_doc = "Minimum soft tokens per image; dynamic-resolution geometry upscales to reach it."
    vision_min_tokens : int = 40

    @clarg_default_doc = "280 (the gemma-4 model default)"
    @clarg_doc = "Maximum soft tokens per image; dynamic-resolution geometry downscales to fit."
    vision_max_tokens : int = 280

    @clarg_doc = "Path prefix: dump every letterboxed image fed to a vision embedder as <prefix><tag>.ppm - the human smoke test; empty = off."
    vision_dump : string = ""

    @clarg_doc = "Serve the image turn as ONE fused prefill (per-query span mask); 0 pins the three-eval splice (head / media rows / tail) - the parity A/B rail."
    span_fuse : bool = true
}

// ===== Metal backend =====

[EnvConfig(env_prefix = "DASLLAMA_METAL")]
struct public MetalEnv {
    @clarg_path
    @clarg_doc = "Directory to write each kernel's generated source as <entry>.metal when its pipeline is built - the SPIR-V dump's twin, for diffing a kernel across a change."
    msl_dump : string = ""

    @clarg_doc = "Tiled QK/AV prefill attention (~10x the trio GEMMs); 0 pins the trio."
    attn : bool = true


    @clarg_doc = "Serve head-72 tower attention at %64 canvases on the lifted flash kernel (no score slab, no rowstat pass, no head restrides - the gemma3v-geometry ViTs); 0 pins the three-pass slab - the A/B rail."
    tower_flash : bool = true

    @clarg_default_doc = "the home's own"
    @clarg_doc = "The classifier rows a speculative draft scores on the Metal home: the NextN head's draft and the block drafter's selected pass score the lowest token ids alone, in whole groups of 256, so a token past the cut is never drafted and the verify's own pick stands at its position - the verify scores the whole vocabulary. 0 = the whole vocabulary; -1 = the home's own: 98304 rows."
    draft_rows : int64 = -1l

    @clarg_doc = "Fused single-pass decode attention (a head of 64, 96, 128, 256 or 512 on every KV codec; sliding windows, attention sinks, the logit soft cap and a second head class included), on the single row, the speculative verify's rows and the batch; 0 is the A/B rail to the chunked pair."
    attn_d : bool = true

    @clarg_doc = "Row count below which attention uses the single-chunk kernel; clamped to 128."
    attn_single : int = 64

    @clarg_doc = "The mul_mm prefill GEMM; 0 falls back to the legacy per-op path."
    mulmm : bool = true

    @clarg_doc = "GEMV-tail prefill dispatch: npos % 32 in [1,8] peels the last M tile's real rows onto the fixed-B GEMV family instead of billing a full 32-row tile; 0 pins the padded-tile path (the A/B rail)."
    mm_tail : bool = true

    @clarg_doc = "The K-quant rows sites (two to eight rows: the verify, the batch step, the prefill's short window) read x as the f16 twin the row producer stores beside it, for every format whose half-x route the box crowned (kq_rows_half_<fmt>); 0 keeps the f32 forms under every crown (the A/B rail)."
    kq_half : bool = true

    @clarg_doc = "The per-32 planes' one-row GEMV (q5_1, iq4nl32, q4032, q5032 and the affine members) takes its wide form - a whole block a lane, x prescaled so an affine code decodes in place, one scale fold a block - on every plane of 512 rows or more; 0 pins the two-row and K-split forms (the A/B rail)."
    b32_wide : bool = true

    @clarg_doc = "The single row's dense FFN on a per-32 member (gate and up planes of one member in one buffer, 512 rows or more, the wide form on) reads both planes in one dispatch that stores act(gate) * up - no activation pass, no gate and up rows written; off by default - the 27B step measures it slower than the two GEMVs and the activation pass it replaces; 1 is the experiment rail."
    b32_glu : bool = false

    @clarg_doc = "The per-32 routed stacks' expert-indexed GEMV (q5_1, q5032 and the affine members; the codebook-table members iq4nl32 and q4032 keep the two-row form) takes the wide form - a whole block a lane, one expert row a simdgroup - on every expert of 512 rows or more; 0 pins the two-row form (the A/B rail)."
    b32_moe_wide : bool = true

    @clarg_doc = "The rows sites of three to eight rows (the verify, the batch step's rows tier) take the eight-row tensor stamps - a K-quant plane's where the box crowned its tensor tile (kq_mulmm_<fmt>), a q8 plane's under mulmm_q8: W streamed and decoded once for the panel on the tensor op, where the row forms stream it twice or decode it once a column; 0 keeps the row forms (the A/B rail)."
    rows_mm8 : bool = true

    @clarg_doc = "The rows sites of three to eight rows take the matrix-unit form where the box's layout probe passed: a 16 x 8 product a weight group with the codes filled from registers as exact halves and the scale applied once in fp32, K split over a threadgroup's eight simdgroups and met in threadgroup memory, no reduce dispatch; a k4, k6, iq4xs or q8 plane's and an affine member's (DASLLAMA_METAL_PREFILL_SKIP=rows8nomlx keeps the members on the small-batch forms, rows8noiq4xs the iq4xs planes on the eight-row stamps). 0 keeps the eight-row stamps (the A/B rail)."
    rows_mt : bool = true

    @clarg_doc = "The fewest rows a rows site carries on the eight-row forms (the matrix-unit form, the eight-row tensor stamps), its panel padded to eight; fewer rows take the row forms."
    rows8_min : int = 3

    @clarg_doc = "A step of two to sixteen rows reads each distinct routed expert once over the rows that picked it (the rows' expert union) instead of once a (row, slot), over iq4xs stacks: the fused pair's per-row arithmetic over each expert's rows, its values the pair's bit for bit. 1 is the oracle rail, never a serving default - it measures slower on the 35B's verify, whose repeated expert reads already hit in the cache; 0 keeps the fused pair."
    moe_union : bool = false

    @clarg_doc = "The hyper-connection mixer of a three-to-eight-row step over four streams runs as four dispatches on the matrix unit: the grouped norm into the rows8 x table with the inverse norms and the inject rows' stream partials, the q8 down split by stream, the partials' finish through silu(lo / hc) into the up's table with the scatter logits, and the q8 up with the gated stream mean in its landing; 0 keeps the eight-dispatch chain (the A/B rail)."
    hc_mix8 : bool = true

    @clarg_doc = "The one-row hyper-connection mixer over an affine member's planes (mlx4b, mlx6b, mlx8b) runs as the fused pair - the down under the grouped norm with the inject rows, the up over silu(lo / hc) with the gated stream mean - on the member's fill; 0 keeps those sites on the staged chain (the norm, the down GEMV, silu, the up GEMV, the mean), a q8 pair keeps the fused pair either way (the A/B rail)."
    hc_fused_aff : bool = true

    @clarg_doc = "The n-gram side input's table rows are gathered on the device: a decode step - the single row, the verify's rows, the batch's - pokes each row's context ids and one dispatch hashes them to the heads' rows and decodes those off the table in place, where the table is a plane of the mapped image in a form the kernel reads (IQ4_NL blocks, the sharded affine table) and the image stays inside three quarters of the device's working set (`metal_ngram_dev_fits`) - past that the host gathers whatever this says; 0 keeps the host's gather and its copied rows (the A/B rail)."
    ngram_dev : bool = true

    @clarg_doc = "The most rows of a step whose deltanet layers run their input projections - qkv, z and beta, three planes of one affine member (mlx4, mlx8, mlx4b, mlx8b) - as one row-grid dispatch outside the fused chain, where each plane was a dispatch of its own: the two-row verify and a two-stream batch. The dispatch costs what the three cost; the step has two launches fewer a layer. A step of more rows keeps a dispatch a plane; 0 keeps it at every row count (the A/B rail)."
    rowgrid_rows : int = 2

    @clarg_doc = "A verify's deltanet layers run each group's rows through one dispatch a value head - the conv, the delta rule on the state the lanes carry from row to row, the gated out-norm - where the rows chain ran the conv, the scan and the gate as a dispatch each, on a head of 128 states or fewer; its values are the chain's bit for bit. 0 keeps the three dispatches (the A/B rail)."
    dn_rows_fused : bool = true

    @clarg_doc = "A single stream's speculative round over a recurrent trunk stores no shadow state and replays nothing: the verify's fused rows step tapes each row's input row, key row, delta row and decay, and the next verify folds the rows the walk kept into the state and the history at its head - one state store a round - with a fold of its own only where something else reads the state first. It takes the fused rows step (`DASLLAMA_METAL_DN_ROWS_FUSED`) and a trunk with no n-gram side input; 0 keeps the shadow region and the replay (the A/B rail)."
    dn_fold : bool = true

    @clarg_doc = "The most rows a hyper-connection mixer site carries on the fused down - the down projection under the grouped norm with the inject rows, one dispatch over a grid of the rows; a site of more rows takes the eight-row form or the staged chain. 1 keeps the fused forms to the single row (the A/B rail)."
    hc_fused_rows : int = 2

    @clarg_doc = "The most rows the fused pair's up serves; a site of more rows the fused down serves runs its up as the staged tail - silu, the up over the rows' own form, the gated mean. 2 runs a two-row site's up fused (the A/B rail)."
    hc_fused_up_rows : int = 1

    @clarg_doc = "A hyper-connection window of the cvt knee's rows or more (metal_cvt_min_rows, 256) reaches the matrix tiles at its router sites: both sites' mixers store the block input's f16 twin beside its rows - at the ffn site the expert router runs the half tile and the shared expert's gate and up read the twin, at the attention site the input projections read it in place of their convert pass (the same halves); 0 keeps the half router GEMV and both sites' convert passes (the A/B rail; numerics move with the router's form)."
    hc_router_tile : bool = true

    @clarg_doc = "The QSA indexer's scores run on the matrix unit where the box's probe passed (`MetalQsaScoreMt`: a run of 16 pooled keys against 8 rows' four query heads staged as halves); 0 keeps the simdgroup stamp (`MetalQsaScore`) on every box (the A/B rail; numerics move with the form)."
    qsa_score_mt : bool = true

    @clarg_doc = "A hyper-connection window of 64 rows or more projects its QSA indexer rows (the key and the query heads) as one half tile over every window row, off the attention site's f16 twin of the block input (converted for the projection under the cvt knee); 0 keeps the per-segment GEMV (`MetalQsaProj`) over the f32 rows, as decode steps and verify rounds always do (the A/B rail; numerics move with the form: the rows enter as halves)."
    qsa_proj_tile : bool = true

    @clarg_doc = "A window's rows of a QSA indexer layer past the dense line whose keys are at most the knee (14336) attend through the one-pass flash attention under a bit mask a row - the select writes each row's kept blocks as bits, the rows under the dense line keep every key, one flash dispatch a segment - where the one-pass form serves; deeper rows keep the gather over their pick lists; 0 keeps the gather for every picked row (the A/B rail; numerics move with the form). Decode steps and verify rounds take the gather either way."
    qsa_mask : bool = true

    @clarg_doc = "The routed block's fused pair (gate + up + act, down + shared down + combine) takes mlx4b and mlx8b expert stacks on the per-32 family's stamps, the wide gathered GEMV's lane map; 0 keeps those stacks on the per-stack route (the A/B rail)."
    moe_aff_pair : bool = true

    @clarg_doc = "The routed tall pair's remainder - an expert's rows past its whole 128-row tiles - runs as one threadgroup an expert, the weights decoded once for one tensor op at the remainder's height padded to 8, 16, 32, 64, 96 or 128 rows, on every split-format expert twin (the q8 and mx4 twins keep the remainder stamp); 0 keeps the remainder stamp's 32-row tiles, each decoding the expert's weights again (the A/B rail; the logits are the same bit for bit)."
    moe_rem_wide : bool = true

    @clarg_doc = "A step of two rows or more takes the routed down of mlx4b expert stacks as row tiles: a tile one expert and the one or two (row, pick) pairs that chose it, a thread a weight row walking the experts' whole width in registers for both, then the shared down and the combine as passes of their own. 0 keeps the fused pair's down (the A/B rail; numerics move with the form)."
    moe_row_tiles : bool = true

    @clarg_doc = "The DFlash2 drafter's selector on the device: its pass's command buffer ends in the top-k over the draft rows' logits and the selector's walk, and the verify embeds its rows off the walk's picks, committed after the pass with no host wait between; 0 lands the logits and walks them on the host after a waited pass (the A/B rail)."
    dflash_select : bool = true

    @clarg_doc = "The DFlash2 drafter's device selector also draws a rejection-sampling round's drafts: each position's pick one draw of the stream's rng from the softmax of its top-k selector scores at the drafter's temperature, the candidates, their q and the stepped rng landed beside the picks instead of every draft row's logits; 0 lands the logits and draws on the host (the A/B rail)."
    dflash_soft_pick : bool = true

    @clarg_doc = "A rejected speculative round's recurrent replay is committed with no host wait: the next pass and verify queue behind it on the device while the host goes on, and the replay is waited when the parked verify it reads is released - by the next verify, a plain step, a quiesce; 0 waits it in the rollback seat (the A/B rail). An n-gram model's rollback waits regardless."
    replay_unwaited : bool = true

    @clarg_doc = "A rejected speculative round's recurrent replay binds the verify's tape slot as its stage inputs - the conv rows, the projections, beta and alpha at their offsets in the slot - so a recurrent layer replays as the history advance and the scan alone; 0 copies the slot back into the stage planes first, four copies a layer (the A/B rail)."
    replay_tape : bool = true

    @clarg_doc = "The DFlash2 drafter's greedy accept on the device: the verify a held pass feeds ends in the accept over its rows' picks and the drafted ids, landing the count, every row's pick and the committed row's logits for the host instead of every row's logits; 0 lands every row's logits and takes the committed row on the host (the A/B rail)."
    dflash_accept : bool = true

    @clarg_doc = "The DFlash2 round's verify encoded while its pass runs. 2 (default): a round whose verify reads no drafted id on the host before its join holds its pass unwaited under every acceptance, not only the greedy one - a sampled round's verify (the selection landing asking no penalty window over the drafts) is encoded and committed behind the pass, embedding its rows off the selector's picks, and the picks, with a drawing pass's candidates, q and stepped rng, land after the verify - and a hyper-connection or n-gram side-input model's round has its verify encoded while the pass runs, then the pass waited, the picks landed, the side rows gathered and poked, and the verify committed; 1 leaves the side-input model's verify encoded after its pass; 0 holds the greedy round of a model with neither alone (the A/B rails)."
    verify_ahead : int = 2

    @clarg_doc = "The DFlash2 greedy round's next pass committed behind its verify: before the verify is waited the next round's pass is built with its kargs bound from a device block, the verify's tail lands the round's accepted count and copies that count's kargs into the block, and the pass - the commit of the accepted rows off the verify's captures, then the block from the next anchor - runs as the verify ends, with no wait for the host. A single stream's held greedy round over a model whose verify takes its rows off the device; 0 encodes the pass after the verify lands (the A/B rail)."
    pass_ahead : bool = true

    @clarg_doc = "The DFlash2 selector's greedy walk as its split form: a threadgroup a (position, predecessor slot) scores the position's candidates under every predecessor it can have - the anchor at position 0, the position before's candidates past it - and lands each pair's first best slot and its confidence, so the positions run side by side and the walk itself is a load a position; 0 steps the positions in series in one threadgroup, each waiting the pick before it (the A/B rail, and the form a sampled walk keeps)."
    dflash_walk_split : bool = true

    @clarg_doc = "An n-gram side-input model's speculative commit stage as two buffers instead of five waited ones: the conv ring's save and the verify's rows into the ring encoded at the verify's tail, and a rejected round's ring restore and committed rows encoded after the recurrent replay in its buffer, which then commits unwaited like any model's replay; 0 runs the five waited buffers (the A/B rail)."
    commit_one : bool = true

    @clarg_doc = "The NextN head's depth-1 round on a model whose n-gram side input reads the draft's id on the host: the draft is committed at its seat as a command buffer of its own that ends in the device argmax, and the verify is encoded while it runs, then committed once the winner lands and the side rows are poked, the wait on the draft spinning under DASLLAMA_METAL_WAIT_SPIN; 0 waits the draft and reads its logits back before the verify is encoded (the A/B rail)."
    mtp_hold_draft : bool = true

    @clarg_doc = "Apply the box profile's tensor-lane crowns (its runtime.metal_tensor set), so every family the box's race crowned serves its tensor twin; 0 leaves the set empty and every family on its base form past the routed twins' knee (`set_metal_moe_kq_twin_avg`) and the dev-W route, which ride the toolchain probe - what a GPU without the tensor lane (the M4 class) serves - the arm that proves a change, and the base kernel set, on that class from an M5."
    tensor : bool = true

    @clarg_doc = "Fused prefill qk_norm+rope pass (one panel rewrite, q panel dual-stores its f16 twin); 0 restores the split norm/rope/cvt dispatches (the A/B rail)."
    qk_rope : bool = true

    @clarg_doc = "1-D-grid tall hmm GEMM twin: the threadgroup launch order is forced linear (M-fastest) instead of the driver's 2-D walk; experiment rail, off by default."
    grid1d : bool = false

    @clarg_doc = "Last-layer FFN tail narrowing: the final dense layer's FFN runs the last row alone (only the classifier reads past the final attention); 0 pins the full-panel tail (the A/B rail). Session keep_hidden opts a forward out."
    lastrow : bool = true

    @clarg_doc = "Double-buffered W staging on the dense staged prefill GEMMs (q8 and kq stamps; the MoE family measured a loss and stays single-tile): two ping-pong tiles, one barrier per 64-chunk, staging overlaps the tensor op; 0 pins the single-tile forms (the A/B rail)."
    dbuf : bool = true

    @clarg_doc = "Split-K on the short window's prefill tiles (q8, every dense K-quant, grid and per-32 format, bf16): a 32-row tile grid of at most half the sidecar's metal_split_k_tgs threadgroups divides its K across up to eight threadgroups a tile, the partial planes summed by one reduce dispatch; 0 pins the whole-K tiles (the A/B rail)."
    split_k : bool = true

    @clarg_default_doc = "~4 layers/chunk"
    @clarg_doc = "Command-buffer split: each chunk commits as encoded so the scheduler overlaps chunk k with k-1."
    ncb : int = 0

    @clarg_doc = "Skip per-dispatch retain/release on the prefill command buffers."
    unretained : bool = false

    @clarg_doc = "Record each prefill chunk as a step graph and replay on a concurrent encoder; 0 is serial-encode rollback."
    pf_capture : bool = true

    @clarg_doc = "Graph scheduling mode for replay; 0 keeps capture order."
    sched : int = 1

    @clarg_doc = "Concurrent encoder for the single-stream decode step, with barriers only at detected hazards."
    decode_concurrent : bool = true

    @clarg_doc = "Every decode sandwich seam as one residual step (the branch's post norm, the add, the next norm); 0 restores the split chain for A/B."
    fuse : bool = true

    @clarg_default_doc = "-1 (adaptive)"
    @clarg_doc = "The single-row Metal decode's greedy chain (the next step pre-encoded on the GPU's own argmax): 0 off, 1 forced, -1 adaptive (backs off after a miss). A session sampled at temp > 0 never chains, whatever the mode."
    spec : Option<int>

    @clarg_doc = "Rows per MoE router/expert GEMV threadgroup, clamped 1..32 (the dense GEMV geometry is fixed)."
    gemv_tg : int = 4

    @clarg_doc = "The single-row decode's step wait and the speculative verify's wait spin on the command buffer's GPU end time before the blocking wait: the calling thread owns the step and a blocking wake returns late on a box whose cores the jobque lanes fill (M4 Pro: 0.35 ms per token, a step every third step); 0 blocks in waitUntilCompleted alone - the A/B rail."
    wait_spin : bool = true

    @clarg_doc = "Single-pass B8 twin for K-quant small-batch mv at B=5..8; 0 is the A/B rail."
    kq_b8 : bool = true

    @clarg_doc = "The decode step's fused dispatches: 0 the plain chain, 1 the fat-threadgroup iq4xs GEMV shape at every single-row site it serves and the deltanet conv + scan + gate as one dispatch wherever a group holds one row (the single row, the batch's rows), 2 the single row's fused chain as well - the layer norms in the GEMV prologues, the residual adds in the wo / deltanet-out epilogues, the router under its own norm, the routed gate, up and act in one dispatch and the routed down with the shared expert's and the combine onto the residual in one, no seam dispatch (a model every layer of which the chain serves; the plain chain elsewhere), 3 that chain over a two-row verify's rows too, its dense sites on the row-grid family (the affine members: an x row a threadgroup, four weight rows a simdgroup, the norm folded into the x read)."
    kq_fat : int = 3

    @clarg_doc = "The all-queries form of a step's attention: the rows from which a one-stream step past the tile form's far count attends, on a full-context layer at a head of 256 with eight q heads a K/V head, on the form that stages each 32-key tile of K and V once for every query of the head. 0 keeps the tile forms."
    attn_all : int = 2

    @clarg_doc = "The device-side KV mirror's idle budget in MiB: the bytes idle mirrors evict down to once a step is served. A live step's demand is bounded by the device's largest buffer alone (unified memory: what fits, serves), and a batched step past that steps its rows one at a time with one logged line."
    kv_mirror_mb : int = 4096

    @clarg_doc = "A released paged session's KV mirror goes to the next session whose leading pages are the same pool groups, its rows not uploaded again; 0 uploads every attached row - the A/B rail."
    mirror_adopt : bool = true

    @clarg_doc = "An f16-KV prefill writes its K/V rows into the session's KV mirror and its attention reads the cached rows there (the device pair, at any row count), so a continuation gathers nothing on the CPU and the first decode step uploads nothing; without the attn_dev crown the attention keeps its f32 panels and the gather, and the whole panel still converts into the mirror, so that first step uploads nothing there either; 0 keeps the panels and leaves the mirror to the decode step's upload - the A/B rail."
    pf_mirror : bool = true

    @clarg_doc = "A mirror-fed window's attention at a head of 256 runs one pass - scores, row softmax and P V a 16-key step on simdgroup-scope products, no score slab - on a layer with no window, soft cap, sinks, ring or uniform span, where the box's probe of the form passes; 0 keeps the three-pass device pair - the A/B rail."
    pf_attn_flash : bool = true

    @clarg_doc = "The fewest rows of a window segment the one-pass attention serves; a shorter segment takes the three-pass device pair. One tile of the one-pass form walks every key in series, so a few tiles behind a long context pay the whole walk with nothing beside them, where the pair's cost follows the rows."
    pf_attn_flash_min_rows : int = 256

    @clarg_doc = "Pin the served working set (weight regions, planes, the recycled pool buffers) in an MTLResidencySet, macOS 15+: the per-commit residency pass stays a no-op, so the first submission after a CPU-only window stops repaying it (~15 ms/encode on the M1 Max released-rig image cell; 0 is the A/B rail."
    residency : bool = true

    @clarg_doc = "Seconds the residency-set heartbeat keeps re-requesting residency after the last served step (a requested set still un-wires over a long CPU-only window; 0 disables the heartbeat - the A/B rail."
    heartbeat_s : int = 180

    @clarg_doc = "Barrier at every dispatch instead of at tracker-detected hazards (correctness bisect)."
    hazard_paranoid : bool = false

    @clarg_doc = "Treat every detected hazard as strict, widening barriers (correctness bisect)."
    hazard_strict : bool = false

    @clarg_doc = "Per-step pipeline trace: GPU envelope and true inter-step handoff idle, first steps plus outliers."
    pipe_debug : bool = false

    @clarg_doc = "Comma-separated dispatch names to skip in decode - a bring-up bisect that breaks correctness."
    decode_skip : string = ""

    @clarg_doc = "Comma-separated kernel-name fragments: a dispatch of a kernel whose census name holds one is bound but not issued - per-kernel timing attribution, output is garbage."
    kernel_skip : string = ""

    @clarg_doc = "Prefill twin of DASLLAMA_METAL_DECODE_SKIP."
    prefill_skip : string = ""

    @clarg_env = "DASLLAMA_MTP_DEBUG"
    @clarg_doc = "MTP bring-up bisect: cold logs why the Metal seats left a round to the plain step (the forced reject is set_mtp_force_reject_every)."
    mtp_debug : string = ""

    @clarg_doc = "Batch size at which batched decode switches from GEMV to GEMM; floor 2."
    batch_gemm_min : int = 5

    @clarg_doc = "Split-K in the batched decode GEMM."
    batch_sk : bool = true

    @clarg_doc = "Command buffers per batched decode step, clamped 1..16."
    batch_ncb : int = 4

    @clarg_doc = "Concurrent encoder for batched decode."
    batch_concurrent : bool = true

    @clarg_doc = "Epilogue fusion in batched decode."
    batch_fuse : bool = true

    @clarg_doc = "Fixed-B GEMV forms for small batched decode."
    batch_mv : bool = true

    @clarg_doc = "The column-tiling MV8 probe for batched decode."
    batch_mv8 : bool = true

    @clarg_doc = "Pipelined batched decode submission."
    batch_pipe : bool = false

    @clarg_doc = "The batched decode pre-encodes the next step under the current one's GPU run and pokes its token inputs at commit. Off by default: it times the same as building at the call and holds a second step's buffers."
    batch_pre : bool = false

    @clarg_doc = "The mul_mm rail for batched decode; measured negative at M-pad-32, kept as the A/B rail."
    batch_mm : bool = false
}

// ===== Vulkan backend =====

[EnvConfig(env_prefix = "DASLLAMA"), arch(at="../ARCHITECTURE_RUNTIME.md#env-knobs")]
struct public VulkanEnv {
    @clarg_doc = "Probe and serve Vulkan on macOS (MoltenVK). Off, the Vulkan home declines on macOS by name - no device, no arm - and every Vulkan test skips on its no-device path: the Mac build carries the module so its sources compile there, and Vulkan runtime evidence comes from a Linux box. On, the macOS probe runs as on any other host"
    vk_mac : bool = false

    @clarg_default_doc = "auto"
    @clarg_doc = "Cooperative-matrix mode (auto = cm2 where the device has NV_cooperative_matrix2, else mm, else sdot4; `f16` and `int8` pick the KHR f16 and int8 batch tiles, which auto never does); the flash-attention twin needs it even when the GEMM runs sdot4."
    coopmat : string = ""

    @clarg_default_doc = "32"
    @clarg_doc = "Small-batch tier: 32 = sdot4 (default, beats both coopmat tiles below the crossover), 64 = coopmat M, 128 = always-L."
    mm_small : string = ""

    @clarg_doc = "Small-d cutoff routing narrow roles (k/v) to the small tier; widening measured worse, so this is an instrument."
    mm_smalld : int64 = 64l

    @clarg_doc = "Fused add+rms+requant on every site of the decode token command and the prefill's batch pairs, plus the fused qk-norm+rope; 0 pins the split dispatches for a same-build A/B."
    vk_fuse : bool = true

    @clarg_doc = "The whole-model driver's greedy chain: the next one-row step submitted behind the running one on the device's own pick; 0 off, 1 every greedy step, -1 adaptive (backs off after a miss). A sampled session never chains."
    vk_chain : int = 0

    @clarg_doc = "The resident prefill's FFN GEMMs (gate, up, down) take the f16 activation feed where the tile family admits it; 0 pins the FFN group to the Q8 activation blocks the CPU chain quantizes, while the attention group keeps its own pick - the A/B rail that takes the feed's rounding out of a resident-vs-CPU compare (gemma's logits move with it)."
    vk_f16_ffn : bool = true

    @clarg_doc = "Stream expert uploads on the dedicated transfer queue, overlapped via a timeline semaphore, and land the resident token command's logits there behind a compute-timeline wait; 0 keeps the single-queue rail, where the token command copies its own logits under its fence."
    vk_xferq : bool = true

    @clarg_doc = "Run the cm2 tiles' four-wide decode callback where the device has VK_NV_cooperative_matrix_decode_vector; 0 strips it and serves the scalar callback - the same-build A/B and the fallback probe."
    vk_decvec : bool = true

    @clarg_doc = "The resident prefill window's per-layer-embedding gate and projection serve a file's f32 rows on the staged KHR tile (the rows' words rounded to f16 on the tile's stage ahead of the KHR multiply, at subgroup 32); 0 keeps them on the scalar f32 tile - the same-build A/B."
    vk_ple_f32_tile : bool = true

    @clarg_doc = "Stream mirrors import the mapped .dlim (VK_EXT_external_memory_host) instead of pinned copies, on the copy arm alone (`DASLLAMA_VK_STREAM_FILE_READ=0`): the file-read arm, the default, reads into mirrors of its own and never imports; =0 restores the copy path."
    vk_import : bool = true

    @clarg_doc = "A streamed stack's planes are read off the .dlim file straight into its pinned memory, the mapping's expert pages never faulted; =0 copies them out of the mapping (the A/B arm)."
    vk_stream_file_read : bool = true

    @clarg_doc = "A resident plane's bytes are read off the .dlim lane file into the upload's staging, the mapping's device-twin pages never faulted; =0 copies them out of the mapping (the A/B arm)."
    lane_read : bool = true

    @clarg_doc = "The most readers a resident plane's read off the .dlim lane file is cut over, a file handle each; 1 reads every plane on the load's thread."
    lane_readers : int = 8

    @clarg_doc = "The expert cache's pinned budget in MiB for the streamed layers' expert stacks: the resident slots of every streamed layer and the transient ring together; 0 holds every streamed expert resident (the whole stacks in pinned memory, as a box with the RAM does). Under it each streamed layer keeps a quota of its experts resident and the rest are read off the lane file on demand into the ring, through the format's row-major kernels on the host and the DMA on the device alike; needs a mapped lane (a chunk-built image has no file to read from)."
    expert_cache_mb : int64 = 0l

    @clarg_doc = "The expert cache's transient ring in experts a plane kind (gate, up, down): the slots the on-demand reads land in, freed at a window's or a token's end. 0 sizes it to the largest streamed layer's non-resident count, so one window's misses always fit."
    expert_ring : int64 = 0l

    @clarg_doc = "The expert cache's reader threads: the on-demand reads off the lane in flight at once, each thread one read at a time on its own file handle. 0 reads on the calling thread, one at a time."
    expert_readers : int64 = 8l

    @clarg_doc = "The experts one bundle of the streamed expert chain takes at most (0 = a sixteenth of the layer's experts, 1 to 32). A bundle is the unit the device claims at the meet, at most two in flight, so the cap sets the device's pace against the host's share; the A/B lever."
    vk_xf_bundle : int64 = 0l

    @clarg_doc = "Tag every device allocation priority 1.0 (VK_EXT_memory_priority). Off by default: on the NVIDIA WDDM driver the tag makes the tagged weights the pageable set, and a resident model then decodes at PCIe speed once anything is demoted."
    vk_memprio : bool = false

    @clarg_doc = "Vulkan flash attention: the decode fa kernel pick AND the cm2 prefill fa tile; 0 falls back to the chunked/scalar paths."
    vk_fa : bool = true

    @clarg_doc = "On a device in the cm2 mode an indexer layer's prompt window attends past the dense rows through the gather tile (a row's picked keys alone); 0 keeps the masked cm2 tile over every key."
    vk_qsa_gather : bool = true

    @clarg_doc = "The gather tile on the cm2 matrices (the picked keys loaded through a decode callback) in place of the gather tile's KHR fragments, on a device in the cm2 mode."
    vk_qsa_gather_cm2 : bool = false

    @clarg_doc = "The prompt window's indexer key and query projections on the f16 GEMM's cm2 tile (a device in the cm2 mode); 0 keeps the plain per-element kernel."
    vk_qsa_proj_cm2 : bool = true

    @clarg_doc = "The prompt window's indexer scores on the cm2 tile (a device in the cm2 mode, a 128-wide indexer key); 0 keeps the plain per-element kernel."
    vk_qsa_score_cm2 : bool = true

    @clarg_doc = "GigaAM's lane policy on the discrete tower homes (the Vulkan tower, and the CUDA tower under the CUDA ask): 1 prefers the exact lane - the block GEMMs on the f16 GEMM over the carrier's own halfwords - over the q8 image for an un-pinned load; 0 (the default, until the two lanes are timed on a discrete card) keeps the q8 image. Both lanes serve on the device on the f16 GEMM feed alone (off it, the load fails naming the feed); the family's lane pin overrides it, `set_vulkan_gigaam_exact_lane` / `set_cuda_gigaam_exact_lane` are the in-process levers."
    vk_gigaam_exact : bool = false

    @clarg_doc = "Serve the transducer greedy decode (parakeet, GigaAM's RNNT head) on the Vulkan ASR-decoder driver: the joint's encoder projection off the encode's device rows where the lane's projection is f32, and the whole loop in command buffers of rounds, the tokens read back once; 0 pins the CPU decoder on a CPU image - the A/B rail - while a Vulkan image's decode refuses: the image never runs on the CPU."
    vk_rnnt : bool = true

    @clarg_doc = "Merged k|v prefill GEMM - one dispatch over the adjacent k+v arena planes; 0 pins the split k + v dispatches for a same-build A/B."
    vk_kv_merge : bool = true

    @clarg_doc = "The last layer's FFN runs on the window's last 32 rows only (the classifier reads one); 0 runs it over the whole window for a same-build A/B."
    vk_ffn_slice : bool = true

    @clarg_doc = "Prefill record/execute overlap: the window chain submits in ramped chunks (1,2,4,8 layers) so the GPU starts while the CPU still records; 0 pins the single fenced submit (the per-role GPU profile pins it too on a discrete GPU, so a chunk gap never bills to a role; on an integrated GPU the profile keeps the chunks, one submit of a long window running past the driver's watchdog)."
    vk_overlap : bool = true

    @clarg_doc = "Layers one prefill submit holds at most (the overlap ramp's cap, 1..8); 0 = 1 on an integrated GPU, 8 on a discrete one. A Linux amdgpu resets the device under a job past its watchdog (about 10 s), which an iGPU's 8-layer chunk reaches on a long prompt."
    vk_chunk : int64 = 0l

    @clarg_doc = "Device-side token-embedding gather for the resident prefill and every token command (the one-row step, the N-row command, the NextN verify and draft): a q8 or K-quant table off its own plane (the tied classifier's, or an untied table's where it fits the room past the weights and the K/V); 0 keeps the CPU embed loop. `set_gpu_resident_embed` pins it for the next loads in process, and the table's home named by word (`set_token_table`, the server's `token_table`: host, card or auto) stands over both."
    vk_gpu_embed : bool = true

    @clarg_doc = "Pin REQUIRE_FULL_SUBGROUPS on every class pipeline (instrument; measured slower than plain pipelines on the mm_a gate shape, so those are the default)."
    vk_fullsg : bool = false

    @clarg_doc = "The subgroup width every class pipeline pins where the device's own differs and its compute stage may pin it (Vulkan 1.3 subgroupSizeControl; RDNA runs 32 or 64 lanes and defaults to 64): the coopmat tiles, the h128 attention twin and the tower tiles own four 32-lane fragments a workgroup, so a device left at 64 serves the sdot4 tiles and the scalar attention instead. 0 = the device's own width."
    vk_subgroup : int64 = 32l

    @clarg_doc = "The compute shared-memory cap, in bytes, the tier holds its kernel classes to where it is below the device's own maxComputeSharedMemorySize: a class whose workgroup arrays pass the cap declines by name, and a family with a small-slab twin serves from the twin - 32768 runs any device as a driver that reports 32 KiB does. 0, or a value at or above the device's limit, leaves the device's limit."
    vk_wg_cap : int64 = 0l

    @clarg_doc = "The workgroups the decode attention counts as one wave of the device, in place of the device's own count (0 = the device's: its SM count, or an AMD device's active compute units, or 16 on a device that reports neither): the token command splits a head's keys into pieces to fill two waves, and the N-row command into the pieces its rows leave of one"
    vk_attn_wave : int64 = 0l

    @clarg_doc = "The decode attention's tile form - the verify's and the peel's rows, the rows of one session, scored with a K/V head's query heads as one flash tile and each K and V row read once: 1 serves it on every layer and device that takes it, 0 never, -1 where the device's prefill flash is the KHR cooperative-matrix arm"
    vk_attn_tile : int64 = -1l

    @clarg_doc = "The Vulkan one-row command's wide twin (the form past the wide position) attends on the decode tile form on a flat layer of head 512 or 256 wherever the device has the tile's stamps: each K and V row read once for every query head of its K/V head, where the row form reads them once a group of query heads. 0 = the row form's wide pieces."
    vk_attn_tile_far : int64 = 1l

    @clarg_default_doc = "the device's own"
    @clarg_doc = "The classifier rows a speculative draft scores on the Vulkan home: the NextN head's draft and the block drafter's selected pass score the lowest token ids alone, so a token past the cut is never drafted and the verify's own pick stands at its position - the verify scores the whole vocabulary. 0 = the whole vocabulary; -1 = the device's own: 98304 rows on an AMD device, the whole vocabulary elsewhere."
    vk_draft_rows : int64 = -1l

    @clarg_doc = "The Vulkan home's prefill flash pass at a head of 256 on its wide cm2 stamps - 128 query rows of a head a workgroup, the keys walked once for all of them (the deltanet hybrids' attention, gemma-3's global layers): a whole pass with no softcap. 0 = the 64-row stamps."
    vk_fa_wide : int64 = 1l

    @clarg_doc = "The alternate stamps the class slots serve, a bit a slot, in place of the box's raced set (the sidecar's vk_alt_stamps): bit 0 the q8 decode GEMV's load-ahead stamp at the device's own subgroup width, bit 1 every format's KHR window tile with its K walk rotated a weight tile, bit 2 the window's deltanet scan on the per-token stamp in place of the chunked one, bit 3 the q8 decode GEMV that carries the residual step with every row's K walk rotated, bits 4 to 7 the routed block's columns on the int8 tiles (the gate and up m pieces, their s pieces, the down's m pieces, its s pieces), bit 8 every KHR flash-attention stamp with its workgroups tile-first, bit 9 the one-row step's routed gate and up on their own dispatches in place of the fused gate-up leaf, bit 10 the N-column GEMV leaves' rotated twins over a plane whose quant rows sit a power of two apart, bit 11 a wide step's routed down GEMV on a per-32 plane with a region's rows together. 0 serves every class its own stamp; -1 leaves the box's set."
    vk_alt_stamps : int64 = -1l

    @clarg_doc = "Place the planes in the ReBAR device-local host-visible memory type (one larger than 1 GB present) and write uploads straight into them. Off by default: on the NVIDIA WDDM driver a mapped plane is a host-side shadow the manager parks in system memory under pressure, and a host-experts plan then decodes at PCIe speed (gemma-4 26B Q8_0 8.1 tok/s mapped against 32.7 staged, the 35B-A3B 38 against 71, read on an RTX 5060 Ti 16 GB) - the default stages every upload into unmapped device-local planes."
    vk_rebar : bool = false

    @clarg_doc = "Where the weight slabs sit on an integrated device whose BIOS sets a dedicated-memory carve-out aside (the UMA frame buffer): 1 = the host heap's memory type, which the kernel never places in the carve-out - a slab placed there reads at about half the rate; 0 = device-local memory like every other buffer; -1 (the default) = 1 on an AMD integrated device whose kernel driver reports a carve-out of 512 MB or less (Linux), 0 on every other device. A discrete card is never touched."
    vk_carve_out_weights : int64 = -1l

    @clarg_doc = "Arm the resident driver with f32 KV mirrors instead of the default codec (A/B instrument; only sessions of the armed codec are served)."
    vk_kv32 : int64 = 0l

    @clarg_doc = "`benchmarks/lcpp_bench.das --npl N` only: drops a class of dispatch from the recorded N-row token command so a profile prices it - bits 1 = no attention, 2 = the one-column GEMVs (row 0 alone), 4 = no q/k norm and no rope, 8 = no activation requant; the logits are garbage under any bit. The bits reach the head and the dense triple; the routed block and the per-layer-embedding branch run their one-row leaves and column forms whole."
    vk_nrow_bisect : int64 = 0l

    @clarg_doc = "Keeps a fused form of the token command on its split dispatches (a same-build A/B; the logits stay right; the N-row command shares the gate-up and the fused q/k norm through the layer flags read at load) - bits 1 = the wo GEMV's residual epilogue, 2 = the down GEMV's, 4 = the fused gate-up twin, 8 = the prologue's add+rms+requant stamp, 16 = the post-attention one (the wo epilogue too), 32 = the post-FFN one (the down epilogue too), 64 = the fused qk-norm+rope; the load log names each bit as taken or inert on the model"
    vk_fuse_bisect : int64 = 0l

    @clarg_doc = "cm2 prefill tile pick: 0 = the wave model's pick (`cm2_gemm_pick` on Vulkan, the CUDA towers' own `cut_cm2_tc`), 32 = force the s tile, 128 = force the m tile, 256 = force the l tile (A/B instrument: on Vulkan the window's and the towers' GEMMs; on CUDA the towers' GEMMs alone, the column held at a split site too - the CUDA window keeps its own pick, `cud_cm2_pick`, and never reads this knob; the f16 lane's f16 tile, which has no l column, takes 32 and 128 alone, its own pick `f16_cm2_col` otherwise). Inert on the KHR arm (DASLLAMA_COOPMAT=mm, or a device without NV_coopmat2), whose kq tile has one geometry."
    cm2_tile : int64 = 0l

    @clarg_doc = "cm2 split-k: 0 = the pick's own (the Vulkan wave model `cm2_gemm_pick`; the CUDA home's `cud_cm2_pick` splits a grid short of two blocks an SM until it fills the card and runs a full grid whole), 1 = off, N = force N k-chunks on either home (A/B instrument; shrinks if N strands an empty tail). On the KHR arm the chunks ride its one 128-column geometry."
    cm2_splitk : int64 = 0l

    @clarg_doc = "The CUDA home's window chain on the MMQ GEMMs: the int8 one (`q8_mmq` and the leaves of Q4_K, IQ4_XS, Q4_0, IQ4_NL, Q5_0, Q5_1), the activations requantized to Q8_0 blocks between the GEMMs, as the token step's feeds are; and NVFP4's FP4 tensor leaf (`nv4_mmq`, W4A4: the activations quantized to e2m1 per token); a routed layer's MXFP4 or NVFP4 expert stacks ride the same rung fed from the expert schedule (`mx4_fp4_mmq_moe` / `nv4_fp4_mmq_moe`, the gathered rows as the stacks' FP4 feed; 0 keeps them on the cm2 s and e tiles). 1 = every plane whose format's leaf beat the cm2 tiles in the measured cards' windows, where its shape fits the tile (the output width a multiple of 128, the reduction of 256), runs on that leaf, the other planes on the f16-fed cm2 tiles; 2 = every leaf, the ones the cards split or lost on too (Q5_0, Q5_1) - a new card's own measurement; 0 = the cm2 tiles everywhere (A/B instrument). The FP4 leaf needs compute capability 120; below it an nv4 plane stays on the tiles under every value. The first window reads the value once and keeps it. The load log names the pick, and the value with the setter that gave it (`set_cuda_mmq_pin` under a test's pin)."
    cuda_mmq : int64 = 1l

    @clarg_doc = "The CUDA home's decode attention tile form - the verify's rows, the rows of one session, scored with a K/V head's query heads as one flash tile and each K and V row read once, past the unsplit position, on every layer that takes it (an f16 mirror, a head of 512 or 256, no softcap, no sinks, enough rows to fill its tiles); the block drafter's dense layer rides the same form: 0 = never"
    cuda_attn_tile : int64 = 1l

    @clarg_doc = "The key count from which the CUDA home's one-row token step attends on the decode tile form on a flat layer the tile's stamps serve: the row form reads the K and V rows once a group of query heads, the tile form once for all of them, so the tile form wins where the keys are many (gemma-4's global layers after a long prompt). -1 (the default) lets the driver pick by the device: 128 from 64 SMs up, 2048 under. 0 = the row form at every position."
    cuda_attn_tile_far : int64 = -1l

    @clarg_doc = "The key pieces the CUDA home's far row splits a (K/V head, q tile) into, 128 at most. 0 = the driver's pick by the keys an SM serves: a block every second SM, a block an SM, two. A probe's knob."
    cuda_attn_tile_pieces : int64 = 0l

    @clarg_doc = "The rows from which the CUDA home's N-row step (a verify, a batched step) feeds a routed layer's MXFP4 or NVFP4 expert stacks through the window's FP4 chain - the activations quantized to e2m1, where the one-row step feeds Q8_0. -1 (the default) is the driver's rule over the experts the rows touch; 0 = never, the rows on the one-row step's feed. A test's `set_cuda_moe_fp4_rows` pins over it."
    cuda_moe_fp4_rows : int64 = -1l

    @clarg_doc = "The form of the CUDA home's routed gate and up, a same-build A/B: 1 = the one-row step on the fused gate-up stamp - a routed layer's gate and up dots, the act and its Q8_0 requant in one dispatch, where the two stacks share a format with the stamp - and, on such a layer, a superblock down stack reading the hidden rows as Q8_0 blocks at every row count; 2 = one GEMV over the gate slots' rows then the up slots', at any row count, where the two stacks share a format, the act and the down stack as they are; 0 = the gate GEMV, the up GEMV and the act as three dispatches."
    cuda_moe_gu : int64 = 1l

    @clarg_doc = "The CUDA home's token command on a model whose routed experts the host sums, a same-build A/B: 1 = one captured graph a token - the device waits the host inside it on words of a page-locked block both sides see (a routed layer's hit records, then its routed sum), with no launch between, where every routed layer's pool keeps a fixed hit chain; 0 = a graph a segment, each launched by the host, and a graph a hit chain."
    cuda_token_graph : int64 = 1l

    @clarg_doc = "The CUDA home's token graph picks a routed layer's experts on the device, a same-build A/B: 1 = the router's top-k and the cache ring's lookup run in the graph - the hit chain starts off the device's own records, and the host reads the picks and sums the ones the ring does not hold; 0 = the host picks off the logits and posts the hit records."
    cuda_dev_picks : int64 = 1l

    @clarg_doc = "The CUDA home serves the QSA indexer of a model that has one: 1 = an indexer layer's keys ride the device - written by the token step and the prompt window, moved with a session's K/V rows - and a token step's rows attend over their picks; 2 = as 1 with a prompt window's projections on the plain kernel in place of the f16 matrix tile, a same-build A/B; 0 = the home has no indexer and its attention layers attend to every key, as the load's warning says."
    cuda_qsa : int64 = 0l

    @clarg_doc = "The keys a prompt window holds at which an indexer layer's attention on the CUDA home gathers: a block a window row and K/V head walks the cells of the row's listed blocks, so a row's cost is its picks' whatever the context holds - where under the count the masked wide tile walks every key once for all the rows of its tile. 0 = the home's own count; 1 = every window that picks gathers; a count past the context keeps the masked tile at every length (the A/B rail)."
    cuda_qsa_knee : int64 = 0l

    @clarg_doc = "The CUDA home's kernel shapes that replaced an older one, a bit a shape, every one on by default (-1); a mask names the shapes left on, so a cleared bit puts the shape it replaced back - a same-build A/B: bit 0 = a hyper-connection site's scatter logits on the router GEMV's four-wide stamp (a lane steps a float4 of the row and of the streams' rows a load, a quarter of the one-float stamp's loads); bit 1 = a one-row Q8_0 GEMV over rows of 4096 or more on the stamp that gives a row a workgroup of 512 lanes (256 blocks a load wave, where a subgroup walks 16 a wave); bit 2 = the one-row fused Q8_0 gate-up GEMV (a shared expert's) on its 1024-lane stamp, a subgroup an output row where the 256-lane stamp's subgroup walks four rows in turn; bit 3 = a mixer site's grouped rms and its scatter logits in one dispatch, a workgroup of 1024 lanes a wide row, in place of the norm's dispatch and the logits' GEMV; bit 4 = the routed combine of a step whose experts all ride the device at 1024 lanes a position, four slots' loads in flight; bit 5 = the recurrent step holding a part's state rows in registers across the dots and the write, in place of reading them twice; bit 6 = the token step's indexer scores with a block's 128-wide pooled key loaded once as sixteen 16-byte words and every query head dotted off the registers, in place of an element a loop step a head; bit 7 = the prompt window's mixer sites on bit 3's fused norm and scatter logits, a workgroup a window row, in place of the norm's dispatch and the logits' GEMM; bit 8 = the prompt window's mixer read fused - a block's scatter, the norm, the scatter logits, the down GEMM's Q8 feed and the half-float streams in one pass over the wide rows; bit 9 = the prompt window's FP4 expert feed quantized once a position and gathered in that form, in place of a float gather a slot and its quantize; bit 10 = a fused mixer site's up GEMM stores its rows as half floats, the tail reading them so; bit 11 = the chunked deltanet scan's gates, lower matrix, its inverse and the query-key triangle made for every chunk of a window part at once ahead of the scan, which reads them; bit 12 = a token step's hyper-connection mixer site of up to sixteen rows over Q8_0 planes in one launch whose blocks meet on counters in device memory, in place of the norm, the feed's requant, the down product, the low-rank requant, the up product and the gated mean as launches of their own; bit 13 = a hyper-connection model's routed layer runs its shared expert on a side stream beside the picked experts' launches, which wait on the card's memory, in place of after them; bit 14 = a token step of an indexer model whose every row sits within the indexer's dense rows stores the indexer's keys and attends through the mirror's plain stamp, in place of scoring, selecting and listing blocks that are all kept; bit 15 = on the hyper-connection chain a recurrent head's beta and alpha projections run on a side stream beside its merged q, k, v and z projection, in place of after it; bit 16 = an indexer layer's key chain runs on a side stream beside its q, k and v projections and its K/V store, in place of after them; bit 17 = the recurrent step over a half state reads and writes eight elements a load, a thread holding eight columns of a row group as the words it read, in place of one element a load (a head of 64 or 128 alone); bit 18 = a step of nine rows or more runs its routed layers' router and its indexer projection on the token router, a launch every sixteen rows, a workgroup of 512 or 256 threads a weight row, in place of the router GEMV's 256 threads a row in column tiles of eight; bit 19 = a step of several rows runs a superblock format's picked gate, up and activation in the one fused launch, in place of three; bit 20 = under bit 6, the token step's indexer scores a query head a lane, four lanes a block, in place of a block a thread; bit 21 = the indexer's selection finds its bar two bits a pass, in place of a bit a pass; bit 22 = the indexer's selection finds its bar's bin off a histogram of its scores and the bar by rank in that bin, in place of the passes; bit 23 = a step of several rows splits its indexer attention's keys into the pieces that keep the step's workgroups on the card at once, in place of the split raced over one row; bit 24 = the indexer's pooled keys are FP8 E4M3, a plain cast, in place of halves; bit 25 = under bit 24, the token step scores its FP8 pooled keys on the f16 tensor-core product, in place of a scalar sum a query head; bit 26 = the token step's selection runs 1,024 threads a row and writes the pick lists, in place of a 256-thread selection and a list launch; bit 27 = under bit 4, a device routed layer's scatter sums its expert slots itself, in place of the routed combine's launch then the scatter's; bit 28 = under bit 24, the token step's indexer store, pool and query prep are one launch, in place of three; bit 29 = a routed layer's token router runs on the f16 tensor-core product, in place of scalar sums; bit 30 = a dense site of more than sixteen token rows takes the rows tensor leaf thirty-two columns a weight pass, in place of a pass every sixteen columns; bit 31 = a Q8_0 dense site of 256 to 1023 wide takes the rows tensor leaf, in place of the N-column GEMV's eight-column tiles; bit 32 = a row that sees more than 8,192 indexer score blocks selects its blocks over a workgroup every 8,192 blocks, four launches and a fifth for a token step's pick lists, in place of one workgroup a row; bit 33 = a prompt window scores a chunk of its rows over the FP8 pooled keys read once, in place of the matrix tile's products and their head sums"
    cuda_alt : int64 = -1l

    @clarg_doc = "Where a GPU home's n-gram side input takes its table rows: 0 = the host gathers the rows and sends them, on every home; 1 = the table's bytes on the card, the card hashes and gathers; 2 = on the CUDA home the table in page-locked host memory the card's kernel reads through the mapped pointer, on the Vulkan home the card as 1; 3 = on the card where it fits with room to spare, else on the CUDA home in page-locked host memory and on the Vulkan home the host's gather (the default). The Metal home gathers off the mapped image at 1, 2 and 3 (DASLLAMA_METAL_NGRAM_DEV is its own lever)"
    gpu_ngram : int64 = 3l

    @clarg_doc = "A cache ring layer's hit chain on the CUDA home, a same-build A/B: 1 = where the layer's formats stamp the region-skipping GEMV the chain keeps one region count and marks the picks the ring does not hold, which is what the token graph runs; 0 = the chain is captured a hit count, the hits packed to its front, as on a layer whose formats have no such stamp."
    cuda_ring_fixed : int64 = 1l

    @clarg_doc = "The CUDA home's prefill flash pass at a head of 512 or 256 on its wide tile - 48 query rows of a head a block at 512 and 96 at 256, the keys walked once for all of them, the K and V rows of a step staged in shared memory (gemma-4's global layers, the deltanet hybrids' attention). 0 = the narrower tiles every home shares."
    cuda_fa_wide : int64 = 1l

    @clarg_doc = "The CUDA home's launches under programmatic dependent launch: a kernel is launched while the one before it in the stream still runs, and its entry wait (`griddepcontrol.wait`, in every emitted kernel on sm_90 and up) holds its reads until that one completes, so the launch latency rides under the predecessor's tail. 1 = on where the card is sm_90 or newer, 0 = plain stream order (A/B instrument). The TTS seats' shots launch in plain stream order under every value (`rail_tts_shot`). The device-ready log line names the state."
    cuda_pdl : int64 = 1l

    @clarg_doc = "The window chain's deltanet scan on the discrete homes: 1 = the chunked form on the 16 x 16 cooperative tiles (`dn_scan_chunk_cls`: sixteen tokens a chunk, the state advanced once a chunk) wherever the device has them - CUDA, and Vulkan with KHR cooperative matrices at subgroup 32 where the box's served set (vk_alt_stamps, bit 2) leaves the scan there - the per-token scan elsewhere; 0 = the per-token scan everywhere (A/B instrument). The token step's fused scan is not this knob's."
    dn_chunk : int64 = 1l

    @clarg_doc = "The CUDA home's greedy chain: the next one-row step launched behind the running one on the device's own pick; 0 off, 1 every greedy step, -1 adaptive (backs off after a miss). A sampled session never chains."
    cuda_chain : int = 0

    @clarg_doc = "The CUDA home's tower chains replayed from captured graphs: a chain whose rail state recurs is walked dry (each launch's parameters hashed, nothing launched) and replayed as one graph launch where the walk matches the captured one; 1 = on, 0 = every chain launched kernel by kernel (A/B instrument)."
    cuda_graphs : int64 = 1l

    @clarg_path
    @clarg_default_doc = ".cache/daslang/cuda under the working directory"
    @clarg_doc = "The folder of the CUDA home's cubin cache: every kernel text NVRTC compiled, under a key of the toolkit, the driver, the options and the text, which a process's first kernel load prewarms on job workers and every load reads. The test runner fills it ahead of its first child where it holds nothing, and the fleet's run ahead of the suites (`harness/cuda_prewarm.das`)."
    cuda_cache_dir : string = ""

    @clarg_path
    @clarg_doc = "Directory of <kernel>.spv files served instead of the emitted words at pipeline creation (offline spirv-opt / hand-patched A/B instrument)."
    vk_spv_override : string = ""

    @clarg_path
    @clarg_doc = "Directory to write each kernel's emitted words as <kernel>.spv at pipeline creation (the override instrument's capture half)."
    vk_spv_dump : string = ""

    @clarg_doc = "Barrier at every dispatch (correctness bisect)."
    vk_hazard_paranoid : bool = false

    @clarg_doc = "Log every detected hazard and the barrier it produced."
    vk_hazard_trace : bool = false
}

// ===== MoltenVK (foreign knobs the vulkan tier arms on Apple) =====

[EnvConfig(env_prefix = "MVK_CONFIG")]
struct public MoltenVkEnv {
    @clarg_default_doc = "unset (tier forces 0)"
    @clarg_doc = "MoltenVK's own knob. Its argument-buffers default miscompiles the batch tile kernels (stores never land, silently); the tier forces discrete bindings when this is unset."
    use_metal_argument_buffers : Option<bool>
}

// ===== Accelerate / AMX backend =====

[EnvConfig(env_prefix = "DASLLAMA")]
struct public AccelerateEnv {
    @clarg_doc = "Arm the Apple Accelerate / AMX float-batch override."
    accel : bool = false

    @clarg_doc = "Use the BNNS f16 lane inside the Accelerate backend."
    accel_f16 : bool = false

    @clarg_default_doc = "0"
    @clarg_doc = "Strip count for the f16 lane; 0 lets the backend choose."
    accel_f16_strips : Option<int64>

    @clarg_default_doc = "d/256, max 8"
    @clarg_doc = "Strip count for the f32 sgemm lane; 0 keeps the shape-derived default."
    accel_strips : Option<int64>

    @clarg_default_doc = "backend default"
    @clarg_doc = "Minimum MMAC count below which Accelerate declines and the daslang kernel runs."
    accel_min_mmac : Option<int64>

    @clarg_default_doc = "32"
    @clarg_doc = "Minimum token count for the Accelerate float-batch override, floor 1."
    accel_min_ntok : Option<int64>
}

// ===== Harness — tuner and probes =====

[EnvConfig(env_prefix = "DASLLAMA")]
struct public HarnessEnv {
    @clarg_path
    @clarg_doc = "Directory holding the .gguf models the probes, benches and tests load. dasllama-server's model catalog downloads here too when set."
    models_dir : string = ""

    @clarg_path
    @clarg_default_doc = "auto-resolved from the models dir"
    @clarg_doc = "Model used by the tuner's confirm gate (FULL path, not a bare filename). Unset: the gate auto-resolves from the models dir - the preferred confirm carrier, else the largest present q8 gguf; the fallback pins only when the box has no q8 model at all."
    confirm_model : string = ""

    @clarg_path
    @clarg_default_doc = "auto-resolved from the models dir"
    @clarg_doc = "IQ2_XXS vehicle for the tuner's serving-crown confirm (FULL path). Unset: the confirm auto-resolves the first *IQ2_XXS*.gguf in the models dir; none found = no crown (the base kernel serves)."
    confirm_iq2xxs : string = ""

    @clarg_path
    @clarg_default_doc = "auto-resolved from the models dir"
    @clarg_doc = "gemma-4 vehicle for the tuner's assistant-depth confirm (FULL path; its mtp- head must sit beside it). Unset: the confirm auto-resolves the first gemma-4*.gguf with a head in the models dir; none found = depth 1 serves"
    confirm_mtp_gemma : string = ""

    @clarg_doc = "Override the batched-dispatch chunk count in the 1-core GEMM probe."
    batch_chunks : string = ""

    @clarg_doc = "Model filename (inside the models dir) the image-turn attribution probe loads."
    probe_model : string = "Qwen3VL-8B-Instruct-Q8_0.gguf"

    @clarg_doc = "harness/rows8_mt_race.das: a comma list of the arm names to race; empty races every arm."
    rows8_arms : string = ""

    @clarg_doc = "harness/rows8_mt_race.das: a comma list of words, a shape racing where its tag holds one; empty races every shape."
    rows8_shapes : string = ""

    @clarg_doc = "harness/rows8_mt_race.das: the rounds of the in-threadgroup split race, each timing every arm once."
    rows8_rounds : int = 3

    @clarg_doc = "harness/rows8_mt_race.das: race the in-threadgroup K split arms against the split-K form and its reduce."
    rows8_tg : bool = false

    @clarg_doc = "harness/moe_pair_race.das: a comma list of the arm names to race; empty races every arm (the two bases always run)."
    moe_pair_arms : string = ""

    @clarg_doc = "harness/moe_pair_race.das: per mille of a later row's picks drawn from the earlier rows' experts (450 reads ~38 distinct of 64 at eight rows)."
    moe_pair_reuse : int = 450

    @clarg_doc = "harness/moe_pair_race.das: the rows (streams), 1 to 8."
    moe_pair_rows : int = 8

    @clarg_doc = "harness/moe_pair_race.das: mlx4b races the engine's affine stamps on the Flash-Next MLX pack's routed block (the per-stack route against the fused pair, at one row and at eight) in place of the iq4xs raw-MSL forms."
    moe_pair_fmt : string = "iq4xs"

    @clarg_doc = "harness/hc_mix_race.das: a comma list of the arm names to race; empty races every arm (the two bases always run)."
    hc_mix_arms : string = ""

    @clarg_doc = "harness/rows8_tensor_probe.das: probe only the cooperative layout of this name; empty probes every one."
    rows8_probe : string = ""

    @clarg_doc = "Use the 2D batch grid in the parity probe."
    batch_grid_2d : Option<int>

    @clarg_doc = "Restrict the 1-core GEMM probe to one backend."
    focus_backend : string = ""

    @clarg_doc = "Restrict the 1-core GEMM probe to one shape."
    focus_shape : string = ""

    @clarg_doc = "Restrict the 1-core GEMM probe to one token count."
    focus_ntok : Option<int64>

    @clarg_doc = "Run the 1-core GEMM probe through the fork pool rather than inline."
    focus_forked : bool = false

    @clarg_env = "GEN_TUNE_COMPILE_ONLY"
    @clarg_doc = "Compile the generated tune probe without running it."
    gen_tune_compile_only : bool = false

    @clarg_env = "SMMLA_PROBE_COMPILE_ONLY"
    @clarg_doc = "Compile the smmla probe without running it."
    smmla_probe_compile_only : bool = false

    @clarg_env = "METAL"
    @clarg_doc = "Run the Accelerate contention probe against the Metal backend."
    metal_contention : bool = false

    @clarg_env = "DAS_DETAIL"
    @clarg_doc = "Per-job dump in the dispatch probe."
    das_detail : bool = false

    @clarg_env = "DAS_SPIN_NS"
    @clarg_doc = "Synthetic per-job spin in nanoseconds for the dispatch probe."
    das_spin_ns : Option<int64>

    @clarg_env = "DAS_BATCH_DISPATCH"
    @clarg_doc = "Exercise batched dispatch in the dispatch probe."
    das_batch_dispatch : bool = false

    @clarg_env = "DAS_TWO_WAVE"
    @clarg_doc = "Exercise the two-wave dispatch shape in the dispatch probe."
    das_two_wave : bool = false

    @clarg_env = "DAS_FORK_SKIP_HEAP_RESET"
    @clarg_doc = "Skip restartHeaps on pooled fork-context reuse (A/B for the fork-pool heap cost)."
    das_fork_skip_heap_reset : bool = false

    @clarg_env = "DAS_WORKER_SPIN_US"
    @clarg_doc = "Worker spin-before-park window in microseconds, applied via set_jobque_spin_us."
    das_worker_spin_us : Option<int>

    @clarg_env = "DAS_JOBQUE_JOIN_SPIN"
    @clarg_doc = "Join-side spin window for the 1-core GEMM probe."
    das_jobque_join_spin : Option<int>
}

// ===== Benchmarks =====

[EnvConfig(env_prefix = "DASLLAMA")]
struct public BenchmarkEnv {
    @clarg_doc = "Let a bench cell measure on fallback/absent tune winners, and skip the auto-tune mint entirely (untuned kernels keep fallback stamps instead of paying the minutes-long tune). The gate exists because a stale sidecar silently downgrades every kernel and the whole board sandbags; only set for dev runs whose numbers are never published."
    allow_untuned : bool = false

    @clarg_doc = "Model name for the isolated GEMM bench."
    bench_model : string = "tinyllama"

    @clarg_doc = "Token count for the isolated GEMM bench."
    bench_ntok : Option<int64>

    @clarg_doc = "Skip the row-major arm of the isolated GEMM bench."
    bench_skip_rowmajor : bool = false

    @clarg_doc = "Per-run detail from the comparison bench (lcpp_bench)."
    bench_verbose : bool = false

    @clarg_doc = "Override the minimum rows per dispatch chunk in the GEMM bench."
    min_chunk_rows : Option<int>

    @clarg_doc = "Exercise the fused decode arm in the emission bench."
    fused_decode : Option<bool>

    @clarg_env = "DASMETAL_LAB_ROUNDS"
    @clarg_doc = "Timing rounds per cell in the Metal kernel labs."
    lab_rounds : int = 3

    @clarg_env = "DASMETAL_LAB_PASSES"
    @clarg_doc = "Passes per round in the Metal MoE lab."
    lab_passes : int = 4

    @clarg_env = "DASMETAL_LAB_ATTN_NSGS"
    @clarg_doc = "Simdgroups per threadgroup in the Metal attention lab."
    lab_attn_nsgs : int = 16

    @clarg_env = "DASMETAL_LAB_DUMP_MSL"
    @clarg_doc = "Dump generated MSL from the Metal labs instead of running it."
    lab_dump_msl : string = ""

    @clarg_env = "DASMETAL_LAB_ARMS"
    @clarg_doc = "Substring filter restricting which arms the Metal MoE lab runs."
    lab_arms : string = ""

    @clarg_env = "DASMETAL_LAB_SHAPES"
    @clarg_doc = "Substring filter restricting which shapes the Metal GEMV/GEMM labs run."
    lab_shapes : string = ""

    @clarg_env = "DASMETAL_LAB_VARIANTS"
    @clarg_doc = "Substring filter restricting which kernel variants the Metal GEMV/GEMM labs run."
    lab_variants : string = ""

    @clarg_env = "PROBE_PATH"
    @clarg_path
    @clarg_doc = "Scratch file the write-cliff probe writes, cwd-relative by default; point it at the drive under test."
    probe_path : string = "_wcliff.bin"

    @clarg_env = "PROBE_GB"
    @clarg_doc = "Gigabytes the write-cliff probe writes before reporting."
    probe_gb : int64 = 50l
}

// ===== Profiling and baselines =====

[EnvConfig(env_prefix = "DASLLAMA")]
struct public ProfilingEnv {
    @clarg_env = "DASLANG_BIN"
    @clarg_path
    @clarg_doc = "daslang binary the profiling harness shells out to."
    daslang_bin : string = "bin/daslang"

    @clarg_default_doc = "probed"
    @clarg_doc = "Override the box identifier recorded in a profile."
    box : string = ""

    @clarg_default_doc = "~/.bench-history where it exists"
    @clarg_doc = "Folder a bench tool writes its card into, under <box>/<YYYY-MM>/."
    bench_history : string = ""

    @clarg_default_doc = "probed"
    @clarg_doc = "Override the CPU name recorded in a profile."
    cpu : string = ""

    @clarg_env = "DASLLAMA_OS"
    @clarg_default_doc = "probed"
    @clarg_doc = "Override the OS name recorded in a profile."
    os_name : string = ""

    @clarg_default_doc = "probed"
    @clarg_doc = "Override the RAM size in GiB recorded in a profile."
    ram_gb : Option<int>

    @clarg_default_doc = "probed"
    @clarg_doc = "Override the thread count recorded in a profile."
    threads : Option<int>

    @clarg_default_doc = "probed"
    @clarg_doc = "Override the GPU name recorded in a box profile."
    gpu_name : string = ""

    @clarg_env = "LLAMA_BENCH"
    @clarg_path
    @clarg_doc = "Path to the llama-bench binary used to establish reference baselines."
    llama_bench : string = ""

    @clarg_env = "LLAMA_BENCH_CLEAN"
    @clarg_path
    @clarg_doc = "Path to a clean-build llama-bench for the reference column."
    llama_bench_clean : string = ""

    @clarg_env = "LLAMA_BENCH_STOCK"
    @clarg_path
    @clarg_doc = "Path to a stock-build llama-bench for the reference column; its sibling llama-mtmd-cli serves as the metal/amx image-chat reference."
    llama_bench_stock : string = ""

    @clarg_env = "LLAMA_BENCH_VULKAN"
    @clarg_path
    @clarg_doc = "Path to a Vulkan-build llama-bench (setup_lcpp_ref's vulkan flavor) for the vulkan leg's reference column."
    llama_bench_vulkan : string = ""

    @clarg_env = "LLAMA_BENCH_CUDA"
    @clarg_path
    @clarg_doc = "Path to a CUDA-build llama-bench (-DGGML_CUDA=ON at the reference tag) for the cuda leg's reference column."
    llama_bench_cuda : string = ""

    @clarg_env = "WHISPER_CPP"
    @clarg_path
    @clarg_doc = "whisper.cpp checkout used for ASR reference baselines."
    whisper_cpp : string = "../whisper.cpp"

    @clarg_env = "WHISPER_CPP_MODELS"
    @clarg_path
    @clarg_doc = "Directory of whisper.cpp models for ASR reference baselines."
    whisper_cpp_models : string = ""

    @clarg_env = "CRISPASR"
    @clarg_path
    @clarg_doc = "CrispASR checkout used for the GigaAM ASR reference baselines (its Metal build in build/, its CPU-only build in build-cpu/)."
    crispasr : string = "../CrispASR"

    @clarg_env = "MARIAN"
    @clarg_path
    @clarg_doc = "Mozilla translations checkout whose patched inference/build/marian-decoder is the Bergamot translation reference."
    marian : string = "../translations"

    @clarg_env = "MTMD_BIN"
    @clarg_path
    @clarg_doc = "llama-mtmd-cli binary for multimodal reference baselines."
    mtmd_bin : string = ""

    @clarg_env = "DASLLAMA_BASE_PYTHON"
    @clarg_path
    @clarg_doc = "Base CPython 3.10-3.12 for creating the ASR oracle venvs, when neither PATH names nor uv resolve one in range."
    base_python : string = ""

    @clarg_env = "NEMO_PY"
    @clarg_path
    @clarg_doc = "Python interpreter of the NeMo oracle venv, for canary/parakeet baselines."
    nemo_py : string = ""

    @clarg_env = "ONNX_PY"
    @clarg_path
    @clarg_doc = "Python interpreter of the ONNX oracle venv, for parakeet baselines."
    onnx_py : string = ""

    @clarg_env = "MLX_PY"
    @clarg_path
    @clarg_doc = "Python interpreter of the MLX reference venv (mlx-audio, mlx-lm), for the Apple-GPU baselines."
    mlx_py : string = ""

    @clarg_env = "TTS_PY"
    @clarg_path
    @clarg_doc = "Python interpreter of the TTS reference venv (kokoro, kittentts, onnxruntime, pocket-tts), for the text-to-speech baselines."
    tts_py : string = ""

    @clarg_env = "GIGAAM_PY"
    @clarg_path
    @clarg_doc = "Python interpreter of the GigaAM oracle venv (upstream gigaam + torch), for the GigaAM external-reference dumps."
    gigaam_py : string = ""

    @clarg_env = "NMT_PY"
    @clarg_path
    @clarg_doc = "Python interpreter of the translation oracle venv (numpy, sentencepiece), for the Bergamot marian stage dumps."
    nmt_py : string = ""

    @clarg_env = "OS"
    @clarg_default_doc = "set by Windows"
    @clarg_doc = "Read to detect Windows (Windows_NT); set by the OS, not by dasLLAMA."
    win_os : string = ""

    @clarg_env = "PROCESSOR_ARCHITECTURE"
    @clarg_default_doc = "set by Windows"
    @clarg_doc = "Read for the CPU architecture on Windows; set by the OS, not by dasLLAMA."
    win_arch : string = ""

    @clarg_env = "NUMBER_OF_PROCESSORS"
    @clarg_default_doc = "set by Windows"
    @clarg_doc = "Read for the core count on Windows; set by the OS, not by dasLLAMA."
    win_ncpu : int = 0
}

// ===== Tests =====

[EnvConfig(env_prefix = "DASLLAMA")]
struct public TestEnv {
    @clarg_doc = "Run the FULL parity matrix. Without it the big-model rows silently skip."
    parity_full : bool = false

    @clarg_doc = "Comma-separated filter restricting which parity arms run."
    test_arms : string = ""

    @clarg_doc = "Comma-separated filter restricting which model families run."
    test_family : string = ""

    @clarg_doc = "Comma-separated model categories the tests run: with none named, a test opens no category's model file; with some named, it opens theirs and no other model. Set by tests/run.das --category."
    test_categories : string = ""

    @clarg_doc = "Comma-separated dynamic module folder names (dasVulkan, dasCUDA) the test children leave out: tests/run.das starts every child, and a test every child it spawns, with `--disable-module <name>` for each, so a guarded `require ?vulkan` / `require ?cuda` resolves as absent and a GPU home's run compiles only its own module. harness/pod_fleet.das sets it per home on a two-pod fleet."
    disable_modules : string = ""

    @clarg_doc = "Debug: dasllama-server runs its validated collection at every lifecycle safe point, so a pointer left to a freed value fails at the tick that left it."
    gc_stress : bool = false

    @clarg_path
    @clarg_doc = "Directory of llama2.c reference checkpoints for the forward/decode parity tests; unset, the models directory."
    llama2c_dir : string = ""

    @clarg_path
    @clarg_doc = "Directory of whisper models for the audio tests."
    whisper_dir : string = ""

    @clarg_env = "DISPLAY"
    @clarg_doc = "Ambient platform variable; read only by the browser examples' smoke tests (storyteller, storywish, parrot) to tell whether a Linux box has a window server for the example's window."
    display : string = ""

    @clarg_env = "WAYLAND_DISPLAY"
    @clarg_doc = "Ambient platform variable (the Wayland twin of DISPLAY); read only by the browser examples' smoke tests."
    wayland_display : string = ""

    @clarg_path
    @clarg_doc = "Directory of audio corpus files for the transcription tests."
    corpus_dir : string = ""

    @clarg_path
    @clarg_doc = "Directory the test runner's children make their scratch folders under (handed to each child as TMPDIR); unset, they make them under the runner's own. A box whose TMPDIR is a network folder points it at a local disk."
    scratch_dir : string = ""

    @clarg_env = "TMPDIR"
    @clarg_path
    @clarg_default_doc = "/tmp"
    @clarg_doc = "Scratch directory for test artifacts; set by the OS on macOS."
    tmpdir : string = ""

    @clarg_env = "TEMP"
    @clarg_path
    @clarg_doc = "Windows scratch-directory fallback when TMPDIR is unset (the test runner's log dir)."
    temp_dir : string = ""
}

// ===== Examples and tutorials =====

[EnvConfig(env_prefix = "DASLLAMA")]
struct public ExampleEnv {
    @clarg_path
    @clarg_doc = "Model path for the dasLLAMA tutorials when none is passed on the command line."
    model : string = ""
}

// ===== daslang core knobs dasLLAMA honours =====

[EnvConfig(env_prefix = "DASLLAMA")]
struct public ExchangeEnv {
    @clarg_doc = "Sidecar exchange base URL override (tests, mirrors); unset = the baked-in dasllama.io. Setting it is an expressed choice to use the exchange - the first-contact consent question is skipped (announced at boot)."
    exchange_url : string = ""

    @clarg_doc = "One-shot exchange accept-policy override: verified | any | off; unset = the app config's exchange_accept. A host may arm 'any' for one relaunch to adopt an unverified sidecar over finishing a tune. Setting it is an expressed choice to use the exchange - the first-contact consent question is skipped (announced at boot)."
    exchange_accept : string = ""
}

[EnvConfig(env_prefix = "DAS")]
struct public CoreEnv {
    @clarg_env = "HF_HOME"
    @clarg_path
    @clarg_default_doc = "~/.cache/huggingface"
    @clarg_doc = "Hugging Face hub root; fetch_models --convert resolves checkpoint blobs under <HF_HOME>/hub. Falls back to HOME's default cache location when unset."
    hf_home : string = ""

    @clarg_env = "HOME"
    @clarg_path
    @clarg_doc = "Ambient platform variable; read to derive the per-user ~/.dasllama directory (when USERPROFILE is unset) and the default Hugging Face cache when HF_HOME is unset."
    home : string = ""

    @clarg_env = "USERPROFILE"
    @clarg_path
    @clarg_doc = "Ambient platform variable (Windows twin of HOME); read only to derive the per-user ~/.dasllama directory."
    user_profile : string = ""

    @clarg_default_doc = "conservative default"
    @clarg_doc = "Total compute lanes for job queues (N-1 workers plus the caller). Overrides set_jobque_threads_cap; see skills/internal/environment_variables.md."
    jobque_threads : Option<int>

    @clarg_default_doc = "2 on darwin (engine [init]), else 0"
    @clarg_doc = "Worker affinity: 0 off, 1 ideal-processor hint, 2 hard mask - on darwin mode 2 is QoS classification (no pin API) and dasLLAMA defaults it on. Matters on big SMT boxes."
    jobque_affinity : Option<int>

    @clarg_default_doc = "profile-driven"
    @clarg_doc = "Team-dispatch rank gate. When set, it suppresses the box profile's own team_rank_gate knob."
    jobque_team_rank_gate : Option<int>

    @clarg_path
    @clarg_default_doc = "<app>.tune.json"
    @clarg_doc = "Kernel-tuning sidecar to read/write. Point it somewhere writable when the app dir is read-only."
    tune_manifest : string = ""

    @clarg_doc = "Kernel-tuning mode. The [tune] framework owns these; see skills/tune.md."
    tune_mode : string = ""

    @clarg_path
    @clarg_doc = "A tune sidecar taken whatever its age against the binary. The [tune] framework owns these; see skills/tune.md. tests/run.das sets it for its children to the manifest in effect."
    tune_force : string = ""

    @clarg_default_doc = "warning (daslang's to_log floor); tests/run.das sets info for itself and its children when unset"
    @clarg_doc = "The to_log floor daslang reads per call (trace, debug, info, warning, error or critical); see skills/internal/environment_variables.md."
    log_level : string = ""

    @clarg_default_doc = "DAS_LOG_LEVEL, then warning"
    @clarg_doc = "The daslib/logger floor, read once at init; it wins over DAS_LOG_LEVEL where both are set. See skills/internal/environment_variables.md."
    logger_level : string = ""

    @clarg_doc = "Kernel-tuning policy override. The [tune] framework owns these; see skills/tune.md."
    tune_policy : string = ""

    @clarg_doc = "Semicolon-separated kernel fallbacks for the generated tune probe."
    tune_compile_fallbacks : string = ""
}

// ===== the loaded config globals =====
// One load per context, at init. Read sites touch fields; nothing hot ever calls the OS.

let public g_env_engine = env_config(type<EngineEnv>)
let public g_env_vision = env_config(type<VisionEnv>)
let public g_env_gpu = env_config(type<GpuTierEnv>)
let public g_env_metal = env_config(type<MetalEnv>)
let public g_env_vulkan = env_config(type<VulkanEnv>)
let public g_env_mvk = env_config(type<MoltenVkEnv>)
let public g_env_accel = env_config(type<AccelerateEnv>)
let public g_env_harness = env_config(type<HarnessEnv>)
let public g_env_bench = env_config(type<BenchmarkEnv>)
let public g_env_prof = env_config(type<ProfilingEnv>)
let public g_env_test = env_config(type<TestEnv>)
let public g_env_exchange = env_config(type<ExchangeEnv>)
let public g_env_core = env_config(type<CoreEnv>)

let public PF_WINDOW_MIN = 128l   //! the prompt window's floor and its rounding unit: the chain's tiles step rows by 128
let public PF_ROWS_DEFAULT = 2_048l   //! the prompt window where neither a pin, the knob nor the driver's pick names one
let public PF_ROWS_WIDE = 4_096l      //! the window the driver tries first: one expert sweep for a 3k prompt
let public PF_ROWS_WIDEST = 8_192l    //! the window a home may ask the driver to try ahead of the wide one (`set_rdec_pf_rows_widest`): a prompt past 4k tokens in half the windows

var private g_pf_rows_pin = 0l    //! the prompt window a program pinned in process (0 = the knob's)
var private g_pf_rows_auto = 0l   //! the window the driver's plan picked where no pin and no knob named one (0 = none yet)

//! the prompt window a program asks of the driver for the loads that follow, over DASLLAMA_GPU_PF_ROWS; 0 lifts the pin
def public set_pf_window_rows_pin(rows : int64) {
    g_pf_rows_pin = rows
}

//! the pin as it was written (0 = none): a fixture puts back what it found
def public pf_window_rows_pin : int64 => g_pf_rows_pin

//! the driver's own pick, under a pin and the knob: the widest window its plan fits with (0 = none picked)
def public set_pf_window_rows_auto(rows : int64) {
    g_pf_rows_auto = rows
}

//! true where neither a pin nor the knob names the window: the driver picks it at the plan
def public pf_window_rows_unasked : bool => g_pf_rows_pin <= 0l && g_env_gpu.gpu_pf_rows <= 0l

def public pf_window_rows : int64 {
    let asked = g_pf_rows_pin > 0l ? g_pf_rows_pin : (g_env_gpu.gpu_pf_rows > 0l ? g_env_gpu.gpu_pf_rows : (g_pf_rows_auto > 0l ? g_pf_rows_auto : PF_ROWS_DEFAULT))
    let units = asked / PF_WINDOW_MIN
    return (units < 1l ? 1l : units) * PF_WINDOW_MIN   // nolint:PERF015 — the env module sees no math
}

//! The per-user dasLLAMA directory under `home`: the standalone programs' models, config, tune
//! state and logs, so an install directory can stay read-only.
def public dasllama_home_dir_from(home : string) : string => path_join(home, ".dasllama")

//! The user's home: USERPROFILE (Windows), else HOME.
def public user_home_dir() : string =>
    !empty(g_env_core.user_profile) ? g_env_core.user_profile : g_env_core.home

//! `<home>/.dasllama`.
def public dasllama_home_dir() : string => dasllama_home_dir_from(user_home_dir())

//! Where a bench run's card goes: the folder `asked` names (the `DASLLAMA_BENCH_HISTORY` knob);
//! else `<home>/.bench-history` where that folder is already there, so no program starts one in
//! a home that never asked for it; else "".
def public bench_history_root_from(asked, home : string) : string {
    return asked if (!empty(asked))
    let kept = path_join(home, ".bench-history")
    return (!empty(home) && stat(kept).is_dir) ? kept : ""
}

def public bench_history_root() : string =>
    bench_history_root_from(g_env_prof.bench_history, user_home_dir())

//! A tool's `card:` line, which names the knob where it moved the history folder.
def public bench_card_line(card : string) : string =>
    empty(g_env_prof.bench_history) ? "card: {card}" : "card: {card} (DASLLAMA_BENCH_HISTORY)"

//! A dasLLAMA app's config `name`, looked for in the working directory, then in `dasllama_home`,
//! then in `anchor_dir` (beside the program or its script); "" when none exists. The one lookup
//! the server, its CLI and the tune exchange share.
def public dasllama_find_config(name, dasllama_home, anchor_dir : string) : string {
    for (dir in [".", dasllama_home, anchor_dir]) {
        let path = dir == "." ? name : path_join(dir, name)
        return path if (stat(path).is_valid)
    }
    return ""
}

//! The rig/probe/test models-dir resolution (DASLLAMA_MODELS_DIR, else the primary rig's dir),
//! trailing separator guaranteed — callers concat "{models_dir_resolved()}{file}". The server's
//! catalog resolves its own chain (model_catalog.das: env > models_dir key > ~/.dasllama/models).
def public models_dir_resolved() : string {
    let env = g_env_harness.models_dir
    if (empty(env)) {
        return "/Users/borisbatkin/Work/llama.cpp/models/"
    }
    return ends_with(env, "/") || ends_with(env, "\\") ? env : "{env}/"
}

// Dynamic-name reads (`env_is_set` / `env_value_of` — the ONE sanctioned escape hatch: the
// bench repro-line forwarder, lever env names from data, lab filter variables, `env_set_knobs`) and the doc
// renderers both come from daslib/env_registry, re-exported public above.

// Compile-time knobs are not runtime config — no struct field would tell the truth about them —
// so their doc rows are declared here and appended to their section.
def private core_extra_rows() : array<EnvDocRow> {
    return <- [EnvDocRow(name = "JOBQUE_PROFILING", kind = "flag", dflt = "off",
        doc = "Compile the jobque marker rail in (read at COMPILE time by daslib/build_const). Without it trace_tag/trace_marker erase from the program; decode_prof --trace refuses on a build without it.")]
}

//! Renders every declared knob as the `ENVIRONMENT.md` body, grouped by area. `modules/dasLLAMA/
//! ENVIRONMENT.md` is this output verbatim — `harness/gen_env_doc.das` writes it and
//! `tests/test_env_registry.das` fails when the checked-in file drifts from it.
def public env_markdown() : string {
    return build_string() $(var w) {
        w |> write("# dasLLAMA environment variables\n\n")
        w |> write("GENERATED from the `[EnvConfig]` declarations in `dasllama/dasllama_env.das` - do not edit\n")
        w |> write("by hand. Regenerate with `daslang modules/dasLLAMA/harness/gen_env_doc.das`; a knob read\n")
        w |> write("anywhere in the tree without a declaration fails `tests/test_env_registry.das`.\n\n")
        write_env_doc_semantics(w)
        write_env_section(w, "Engine",
            "Read by the inference engine itself, so these affect any program that loads a model.")
        write_env_info_rows(w, get_env_config_info(type<EngineEnv>))
        write_env_info_rows(w, get_env_config_info(type<GpuTierEnv>))
        write_env_section(w, "Vision",
            "The image preprocessing rail: dynamic-resolution token bounds and the debug dump.")
        write_env_info_rows(w, get_env_config_info(type<VisionEnv>))
        write_env_section(w, "Metal backend",
            "Apple GPU backend. Absent on non-Apple builds, where setting them does nothing.")
        write_env_info_rows(w, get_env_config_info(type<MetalEnv>))
        write_env_section(w, "Vulkan backend",
            "Vulkan GPU backend. Present only where the dasVulkan package is installed.")
        write_env_info_rows(w, get_env_config_info(type<VulkanEnv>))
        write_env_section(w, "MoltenVK (macOS)",
            "MoltenVK's own configuration - listed because the vulkan tier arms it on Apple.")
        write_env_info_rows(w, get_env_config_info(type<MoltenVkEnv>))
        write_env_section(w, "Accelerate / AMX backend",
            "Apple Accelerate / AMX float lane. `DASLLAMA_ACCEL` arms the whole group.")
        write_env_info_rows(w, get_env_config_info(type<AccelerateEnv>))
        write_env_section(w, "Harness - tuner and probes", "")
        write_env_info_rows(w, get_env_config_info(type<HarnessEnv>))
        write_env_section(w, "Benchmarks", "")
        write_env_info_rows(w, get_env_config_info(type<BenchmarkEnv>))
        write_env_section(w, "Profiling and baselines", "")
        write_env_info_rows(w, get_env_config_info(type<ProfilingEnv>))
        write_env_section(w, "Tests", "")
        write_env_info_rows(w, get_env_config_info(type<TestEnv>))
        write_env_section(w, "Examples and tutorials", "")
        write_env_info_rows(w, get_env_config_info(type<ExampleEnv>))
        write_env_section(w, "Sidecar exchange", "Overrides for the dasllama.io exchange client.")
        write_env_info_rows(w, get_env_config_info(type<ExchangeEnv>))
        write_env_section(w, "daslang core knobs dasLLAMA honours",
            "Owned by daslang, not by dasLLAMA - listed because dasLLAMA's behaviour depends on them. `DAS_TUNE_*` is covered in `skills/tune.md`.")
        write_env_info_rows(w, get_env_config_info(type<CoreEnv>))
        var extras <- core_extra_rows()
        for (e in extras) {
            write_env_row(w, e)
        }
        delete extras
    }
}

//! Every declared knob name, in documentation order — the coverage test, the bench repro-line
//! forwarder and `env_set_knobs` consume this.
def public registered_env_names() : array<string> {
    var out : array<string>
    out |> reserve(140)
    push_info_names(out, get_env_config_info(type<EngineEnv>))
    push_info_names(out, get_env_config_info(type<GpuTierEnv>))
    push_info_names(out, get_env_config_info(type<VisionEnv>))
    push_info_names(out, get_env_config_info(type<MetalEnv>))
    push_info_names(out, get_env_config_info(type<VulkanEnv>))
    push_info_names(out, get_env_config_info(type<MoltenVkEnv>))
    push_info_names(out, get_env_config_info(type<AccelerateEnv>))
    push_info_names(out, get_env_config_info(type<HarnessEnv>))
    push_info_names(out, get_env_config_info(type<BenchmarkEnv>))
    push_info_names(out, get_env_config_info(type<ProfilingEnv>))
    push_info_names(out, get_env_config_info(type<TestEnv>))
    push_info_names(out, get_env_config_info(type<ExampleEnv>))
    push_info_names(out, get_env_config_info(type<ExchangeEnv>))
    push_info_names(out, get_env_config_info(type<CoreEnv>))
    var extras <- core_extra_rows()
    for (e in extras) {
        out |> push(e.name)
    }
    delete extras
    return <- out
}

//! whether the knob `name` is part of a pass's key (`env_set_knobs`): every one but the five that say only where a run
//! writes or how much it logs
def public env_knob_keyed(name : string) : bool
    => (name != "TMPDIR" && name != "TEMP" && name != "DASLLAMA_SCRATCH_DIR" && name != "DAS_LOG_LEVEL"
        && name != "DASLLAMA_BENCH_HISTORY")

//! Every declared knob the environment sets, a `NAME=value` line each in declaration order, but the five that say only
//! where a run writes or how much it logs (`TMPDIR`, `TEMP`, `DASLLAMA_SCRATCH_DIR`, `DAS_LOG_LEVEL`, `DASLLAMA_BENCH_HISTORY`): what a test's
//! verdict can rest on beside its sources, for the key of a pass on record
def public env_set_knobs() : string {
    var names <- registered_env_names()
    let text = build_string() $(var w) {
        for (n in names) {
            continue if (!env_knob_keyed(n) || !env_is_set(n))
            w |> write("{n}={env_value_of(n)}\n")
        }
    }
    delete names
    return text
}

//! a tri-state pin over an environment knob: -1 the environment's `env`, 0 off, any other value on
def pin_over_env(pin : int; env : bool) : bool => pin < 0 ? env : pin != 0

//! whether the kernel policy `policy` (DAS_TUNE_POLICY) keeps the Metal crowns a box races: every policy but `reference` and
//! `fallback`, the portable tier's arm, crownless by its own contract
def public tune_policy_keeps_crowns(policy : string) : bool => policy != "reference" && policy != "fallback"

//! true in the full suite (`DASLLAMA_PARITY_FULL=1`): the large tier's cells run, and the cells no test wall admits
def public parity_full_mode() : bool => g_env_test.parity_full
