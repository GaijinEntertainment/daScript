# dasLLAMA Architecture - the allowed asymmetries between the GPU backends

Companion to `ARCHITECTURE_GPU.md`; a section is cited by its anchor. This document carries
the closed list of the ways the GPU backends - Metal, Vulkan and CUDA - are allowed to differ. The GPU
backend role table the list reads against - the role files, the tier's seats, the kernel-binding
asymmetries a stamp family ledgers - stays in `ARCHITECTURE_GPU.md#gpu-backends`.

### The allowed asymmetries between the backends {#gpu-asymmetries}

**This list is closed; a new asymmetry lands with its entry here** - one of the CUDA home alone (the int8 MMQ prefill, the FP4 expert rung, the nv4 nibble decode, the MMQ pin and the N-row form knees) in `ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-asymmetries`:

- **A step holds sixteen rows on Vulkan (`RDEC_NROW_MAX`) and sixty-four on CUDA (`CUD_NROW_MAX`)**: each is a whole count of
  its home's widest column tiles, and more streams run as several steps (`ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command`)
- **A K/V mirror region past 2^32 units is one region on the CUDA and Metal homes and split slabs on Vulkan, whose indexer keys are a plane a layer** (`ARCHITECTURE_GPU_SHARED_ROWS.md#nrow-kernel-rows`): the CUDA driver API has no binding range, so its kernels reach a region by a 64-bit offset off the token block's two words (the `WIDE` stamps, `moe_gpu_mirror_regions_apart`) and 2^32 units bound one region; Metal's kernels step their planes to a stream's slice and take every offset inside it in 64 bits (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena`). A Vulkan slab's regions share one binding, whose range a 32-bit offset covers, and a mirror past it splits into slabs.
- **The chunked deltanet scan is the discrete homes' alone** (`dn_scan_chunk_cls`, `DASLLAMA_DN_CHUNK`: the window's recurrent state advanced once a sixteen-token chunk on the cooperative tiles). Metal's window walks a token at a time over half rows (`#prefill-dn-scan` in `ARCHITECTURE_GPU_PREFILL_WINDOW.md`): a chunked body on the 8 x 8 simdgroup matrices - correct to 1e-7 of the sequential rule - raced 1.64 ms a layer against the walk's 0.97 at the 35B's 2048-row window and read pp512 4% and pp2048 5% under it on Qwen3.5-35B-A3B; a chunk's fixed cost (seven barriers, the gates, the o rows) alone is 0.4 ms.
- **The speculation ask is the discrete homes' alone** (`set_gpu_resident_speculation`, its unsized block-drafter spelling `set_gpu_resident_block_rounds`; `ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command`): the shared resident driver sizes a trunk's verify rows and a block drafter's room by it, where Metal's verify prepares `MTP_MAX_ROWS` on every trunk (`metal_mtp_verify_rows_cap`) and has nothing to ask.
- **`metal_tower_mel_encodes` is Metal's mel counter, a function of its own**: it rises once a mel the device mel seat served (`register_whisper_mel_gpu`), the qwen3a mel and the chat towers' chunked mel alike. Vulkan counts the same seat as the `mels` field of `vulkan_tower_stats()`, where Metal's `metal_tower_stats()` carries no mel field. The caller outside the backend is `test_log_mel_chunks_gpu` (`tests/test_audio.das`).
- **The Zapformer's attention reads f32 K and V panels on Metal, halves on the discrete homes** (`rail_fa_kv32`): Metal's rail attention is its tower trio over f32 panels, where the discrete homes' flash tile reads K and V as halves, so the shared chain body pads K and V straight to f32 on Metal (`tower_attn_pad_kv`) and stages no halfword panel there (`ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-metal-seat`).
- **The device-home seat is Metal's alone** (`register_device_home_seat`, `DeviceHomeSeat`): the facade's device-home verbs - park, adopt, claim, checkpoint and the pool moves - reach the whole-model driver's region table on the discrete homes (`gpu_device_kv_*_`), which has no entry for a Metal session: the Metal home cuts its sessions' regions from an arena of its own (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena`), so the same verbs reach it through the seat, its claims negative where the driver's are positive. A Metal-image model's scheduler starts in device mode (`create_scheduler`), a discrete home's when a caller asks it (`set_device_kv`): a Metal stream's rows live in its region whatever the mode, which decides only whether a finished turn parks them, while a discrete home's mode moves a stream's K/V between the host and the card - the regions its driver armed at the load, a projector or a draft head that cannot run there (`device_media_check`) deciding whether it may.
- **The streaming lane mint and the trimmed lane are Vulkan-only** (`vulkan_mint_begin` / `vulkan_mint_end`): the Vulkan lane carries a device twin the GPU
  walk collects, so its mint streams the walk's entries into the save and drops the planar families the arena holds
  whole; the Metal flavor bakes device-form blobs the CPU planes convert into, with no walk to collect from and no
  family to drop. The lane's other host-side verbs are the discrete homes' with it: the live walk with no sink (`vulkan_live_begin` / `vulkan_live_end`), the trim's plane drop and its stream check (`trim_drop_planes`, `trim_stream_decline`), the lane-file read's lever (`set_lane_read` / `lane_read` with its `restore_lane_read` form) and the re-arm source's forget at a parse (`vk_image_source_forget`).
- **The whole-model driver's seats both discrete families fill, two Vulkan seats ruled apart.** Every
  `install_moe_gpu_tier`, `set_moe_gpu_*`, `install_rdec_*` and `install_moe_gpu_resident_*` seat of the resident driver
  both homes register (the prepared-image seats among them: each home mints its own lane,
  `ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint`; the assistant drafter among them, each discrete home's own
  `register_mtp_assistant`; the hyper-connection chain's among them). Two seats the Vulkan registration fills stay off the CUDA registration by this entry - `REVIEW.das`'s
  `check_discrete_seat_parity`'s licensed set, `CUDA_SEATS_RULED`: the
  mint census's host-bytes line `set_moe_gpu_host_bytes_fn` (the CUDA home keeps no host-visible count) and the mapping's
  unmap notice `set_moe_gpu_unmap_notify` (the CUDA home imports no mapping). The property the two share: each serves a
  mechanism the CUDA home does not have - a host-visible plane count, a mapped
  import - so no CUDA code could fill it; a seat the CUDA home could fill and does not is a finding, never a ruling. The
  check finds a seat the Vulkan registration installs that the CUDA registration neither installs nor rules, and a ruled
  seat either registration contradicts. The tier's
  entry in `ARCHITECTURE_GPU.md#gpu-backends` enumerates the seats; a new seat lands in that entry, not as a new entry here.
  The one seat outside that rule is the deltanet mirror room seat, its own entry here.
- **A hyper-connection MoE's routed experts ride the device on the Vulkan tier alone of the discrete homes**
  (`ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command`, `install_rdec_hc_whole`): where the card holds the stacks the
  Vulkan chain selects and sums on the device and steps several streams' rows in one command; the CUDA home's chain,
  and the Vulkan chain under a host-layers ask or on a card too small, cuts its command at every routed block and the
  host sums the experts between the segments (`vk_rdec_token_split`). Metal serves the same model whole from unified
  memory and its drivers split nothing.
- **The QSA indexer's device seat on the CUDA home is installed under a knob** (`ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa`): the Vulkan seat serves the trunk's slots and the draft head's; the CUDA home's seat (`cud_rdec_set_qsa`, installed under the setting a load reads - `set_qsa_indexer`, the server's `qsa_indexer`, else `DASLLAMA_CUDA_QSA` - and off by default - without it the registration
  hands the seat back and an indexer layer of its chain attends to every key, said once at the load, `resident_upload_qsa`) serves the same slots; the Metal home serves both over an f16 mirror on stamps of its own (`ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa`). The fused mixer's and the routed fold's templates sit in the discrete
  file under a one-home license: the CUDA home's family does not stamp them. The mixer seats take superblock-format planes on the Vulkan and Metal homes, k4 and k5 ones on the CUDA home.
- **The window's f32 per-layer-embedding gate and projection run through an f16 stage on Vulkan alone**
  (`ARCHITECTURE_GPU_VULKAN_KHR.md#f32-rows-staged-tile`, the knob `DASLLAMA_VK_PLE_F32_TILE`, Vulkan's alone): the
  staged KHR tile reads the file's f32 rows, rounds each weight to f16 on its stage, feeds f16 rows and accumulates in
  f16, because the f32 scalar tile is the only f32-exact form the Vulkan tier has and runs at a twenty-fifth of its rate; Metal
  serves the same planes on its f32-exact tile, and has no form to pick between.
- **The hot expert pool is the discrete homes'** (`ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool`, the tier's four hot
  seats, `DASLLAMA_GPU_HEAT`): where routed experts live on the host the Vulkan and the CUDA driver keep the hottest in
  per-layer device slots (the CUDA home's slots, hit chain and the pool's place in its segments: `ARCHITECTURE_GPU.md#gpu-backends`;
  its window's pool prefix, its DMA fill and its placement batch the Vulkan form's over the home's copy stream); Metal has every expert
  resident, so nothing is hot or cold.
- **A plain MoE's host-layer form is the discrete homes'** (`ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command`,
  `ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain`, the host-rows seat): a plain MoE a discrete card does not hold whole beside a context
  asked whole, or one whose host-layers ask names them, moves its first routed layers' experts to the host,
  the token command and the window cut at those layers (the CUDA home's cut and segments: `ARCHITECTURE_GPU.md#gpu-backends`); Metal holds the model whole from unified memory and
  cuts nothing.
- **The host-layers ask is read by the discrete homes' plan alone** (`set_gpu_host_layers`,
  `DASLLAMA_GPU_HOST_LAYERS`, `ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool`): it names how many routed
  layers' experts the resident plan moves to the host whatever the card holds; Metal moves no expert off the
  device, so the ask has nothing to move.
- **The streamed prompt and its levers are the discrete homes'** (`set_gpu_want_pf_stream`,
  `DASLLAMA_GPU_PF_STREAM`, `set_pf_window_rows_pin`, `DASLLAMA_GPU_PF_ROWS`,
  `set_expert_cache_mb`, `DASLLAMA_EXPERT_CACHE_MB`, `DASLLAMA_EXPERT_RING`, `DASLLAMA_EXPERT_READERS`,
  `DASLLAMA_VK_XF_BUNDLE`, `DASLLAMA_GPU_HOT_DMA`, `DASLLAMA_GPU_DEC_MEET`,
  `ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split`, `#expert-cache`,
  `ARCHITECTURE_GPU_VULKAN_POOL.md#pool-dma-fill`): a routed layer whose experts serve on the host streams
  its stack to the device for the prompt window - the Vulkan tier over its transfer queue, the CUDA home over its
  copy stream (`dasllama_cuda_stream`) - the window's rows cut at `DASLLAMA_GPU_PF_ROWS`, the stacks held in the
  pinned memory of the expert cache the two share, the pool's misses filled by DMA and a decode token's picks met
  over the pool under the two experiment knobs; the cache's partial form - a quota of a layer's experts resident,
  the rest read off the lane by its readers under `DASLLAMA_EXPERT_CACHE_MB` - rides either home's own lane
  (`ARCHITECTURE_GPU_VULKAN_STREAM.md#expert-cache`; a load with no lane keeps every streamed stack whole, the ask
  said once); Metal holds every expert in unified memory, streams nothing and reads none of these.
- **The strict context pin is read by the Vulkan plan alone** (`set_gpu_ctx_strict`,
  `DASLLAMA_GPU_CTX_STRICT`, `ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan`): Metal's mirror is the
  model's own context in unified memory, so no plan shortens it and the pin has nothing to hold.
- **The K/V mirror codec pin is read by the Vulkan plan alone** (`set_gpu_kv_dtype`, `DASLLAMA_GPU_KV`,
  `ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs`): the Vulkan driver arms one mirror for every
  session at load, so its codec is asked before the load; Metal mirrors each session in that session's
  own codec, and the pin has nothing to pick.
- **The NextN head on the hyper-connection chain splits on the discrete homes alone** (`ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head`,
  `#hc-verify-rows`): the Vulkan and CUDA drivers run a routed head as one more chain layer, its experts
  summed on the host, and verify the rows through the split command; Metal's batch rail runs the same head
  whole from unified memory (`ARCHITECTURE_GPU_MTP_DECODE.md`) and splits nothing. The CUDA verify writes no
  n-gram ring slot - the round's commit lands the kept rows in the ring (`crd_ring_commit`) - where Vulkan's
  commits every row and copies the ring aside for a reject.
- **Metal sits ABOVE `dasllama_common`** (typed `Model`/`Session` access, shapes unconditional);
  **Vulkan sits BELOW it** (untyped pointer/array seams - the family never requires common).
  Both tiers ENTER from the transformer umbrella (`?das_metal` requires; the single `?vulkan`
  require of the `dasllama_math_vulkan` facade); the inversion that remains is the
  kernels<->common require DIRECTION, and it is why their seam shapes differ.
- **UMA vs discrete VRAM**: Metal never grows Vulkan's VRAM machinery - arenas, upload
  economics, mirrors and hydration are Vulkan's alone. Metal's residency artifacts are the
  `MTLResidencySet` pin in `_common` (`DASLLAMA_METAL_RESIDENCY`) plus its keep-alive
  heartbeat (`DASLLAMA_METAL_HEARTBEAT_S`, a dasMetal background re-request that stops the OS
  collecting the set over a CPU-only window, `ARCHITECTURE_RUNTIME.md#the-post-cpu-burn-gpu-ramp-and`) - a
  driver-cost shield, not a placement mechanism; memory is still memory. The collection is per
  allocation: a buffer outside the set that no submission references for about a second is
  un-wired while the GPU stays busy on other buffers - a decode turn is such a window for a plane
  only the prefill reads - and the next submission to reference it pays the driver span for its
  bytes (20 ms for the 5.4 GB baked dev-W plane of Llama-3.2-3B Q8_0). The first `residency_note`
  therefore makes the set, so a region cached before any driver entry flushes is in it.
- **The weights-epoch drop reaches the two tiers through different seams.** `bump_weights_epoch`'s
  listener seat (`register_weights_epoch_listener`) has two subscribers: `_common`'s `metal_weights_drop`,
  which runs the registered reload preps (`register_reload_prep`; the decode driver registers
  `discard_pre_encoded_steps`, the tower `tw_weights_drop`, the Metal TTS seat file its `tts_forget`), quiesces, and
  releases the address-keyed region caches; and each discrete home's TTS seat file, whose `tts_forget` over its rail drops
  the slabs, stored planes and Pocket state that home holds (a no-op where another home holds them) - every TTS seat file
  drops them because a TTS slab's key is an address a reload reuses. Vulkan's LLM
  reload story stays the unmap notify (`set_moe_gpu_unmap_notify`) - a different seam for a different ownership model.
- **The Vulkan block-codec decode attention quantizes the query to q8_0 blocks; Metal's keeps it f32**
  (`DaAttnT`'s `KVBLK` stamps, `ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs`, against `MetalSqAttnDQuantT`):
  Vulkan scores a K word against a query word in one packed integer dot, the CPU chain's own query quantization, so
  the two agree to it; Metal's per-key loop dequantizes the block into float multiplies against the f32 query. The
  codec cells of each home hold their own chain to the CPU's.
- **The batched pre-encoded step is Metal-only**: the batch driver encodes the next step under the
  current one's GPU run (`ARCHITECTURE_GPU_MTP_DECODE.md#batch-pre-encode`, `DASLLAMA_METAL_BATCH_PRE`);
  Vulkan's N-row token command records once and resubmits, so it has no encode to move.
- **The K-quant rows sites' half-x rail is Metal-only** (`DASLLAMA_METAL_KQ_HALF`, `set_metal_kq_half`): under a
  `kq_rows_half_<fmt>` crown the decode's two-to-eight-row K-quant sites read x as the f16 twin the row producer stores
  beside it (`ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown`), and the knob keeps the f32 forms for an A/B; Vulkan's rows
  sites read f32 x alone.
- **The short window's split-K lever is Metal-only** (`DASLLAMA_METAL_SPLIT_K`, `set_metal_prefill_split_k`): `0` keeps every
  prefill tile whole - the split sums a tile's K in another f32 order, so the window's numerics move with it
  (`ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-split-k`); Vulkan's short-window split has no environment lever, its controls
  the box's knees, one a format (`vk_split_k_tgs`, `ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split`, `0` runs the window whole).
- **The superblock MoE twins' knee is Metal-only** (`set_metal_moe_kq_twin_avg`): on a box whose sidecar carries no
  `moe_mulmm_<fmt>` crown for a routed format the site takes the tensor twin where the window's mean rows an expert sit
  at or under the knee (`ARCHITECTURE_GPU_PREFILL_MOE.md#prefill-moe-kq-twin-pick`); Vulkan's expert tiles have no twin
  to pick.
- **The window chain's form levers are Metal-only** (`set_metal_prefill_held` holding one crowned form off for an
  A/B on one loaded model, `set_metal_moe_gather_min` / `set_metal_moe_tall_avg` moving the routed block's two
  engage points, `metal_prefill_keep_moe_rows` / `metal_prefill_moe_rows` recording the rows a window routed, and the
  tower's `set_metal_fc_attn_dev`): each picks between two forms the Metal prefill or
  tower driver carries side by side, and the Vulkan chain has one form at each of those sites, so nothing to pick.
  The callers outside the backend are the probe `harness/p0_ko_probe.das` and the cells that hold both forms.
- **The FastConformer chain's profile replay is Metal-only** (`set_metal_fc_prof_replay`): the Metal chain is one
  command buffer, which leaves no per-kernel split, so under the asr_prof rail the lever replays the rotary form's head
  restrides and slab trio after the readback (`ARCHITECTURE_GPU_TOWER_FC.md#tower-fc-rotary`); the Vulkan chain
  carries no replay.
- **The audio towers' exact lane needs the tensor toolchain on Metal alone**: every home's exact lane is the f16 lane (the file's
  GEMMs as halfwords, f32 accumulation; whisper's `whisper-f16-q8`, `ARCHITECTURE_MEDIA.md#tower-weight-lane`), and Metal's
  rides the half tensor GEMM, so a Mac whose Metal toolchain carries no tensor ops (`pf_hmm_ready` false) serves the q8 lane on
  the device and fails an exact-lane load naming the family (`tw_half_pick`), never mapping the CPU image - where the
  discrete homes serve the exact lane on their f16 tiles.
- **The tower's decline stand-ins are Metal-only setters** (`set_metal_take_max_probe_`: the device's largest
  buffer under the pooled scratch takes, the seam of the tower's `memory` decline and the translation driver's
  `device` decline; `set_metal_vad_lanes_probe_`: the VAD recurrence pipeline's thread cap, the `device` decline's
  seam): Metal reads both limits off the device and the pipeline, so a
  cell reaches those declines through a stand-in; the Vulkan limits are fields of the device record (`g_gpu.msr`,
  `g_gpu.has_coopmat`) a cell sets and restores directly, so the Vulkan tower has no such setter.
- **The prefill window's toolchain stand-in is a Metal-only setter** (`set_metal_prefill_twin_panels_off_probe_`: the forward
  wants no twin panel, the path of a toolchain that builds no tensor-op stamp, where a region-fed window takes its own Q
  scratch): the discrete homes stage no twin panel, so they have no such setter.
- **The decode step's per-form A/B levers are Metal-only setters** (`set_metal_batch_gather`: the batched step takes the
  rows the host embeds instead of gathering them off their ids; `set_metal_moe_g4_unfused`: the gemma-4 MoE tail on its
  unfused chain instead of the one-step `MetalMoeCombG4`): the Metal decode driver encodes each step afresh, so a setter
  flips one form between two steps and drops the pre-encoded step; the Vulkan driver builds its token commands' sets at
  the load and resubmits them, so its counterparts are load-time pins over every command - `set_gpu_resident_embed(0)` for the host-embedded
  rows, the `g_vk_fuse` pin of `DASLLAMA_VK_FUSE` for the split MoE tail - and no per-step setter.
- **The ask ahead of an engine call answers on the discrete homes alone.** `eval_unserved_why` reads the whole-model driver's
  gates (`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-pass-hydrate`) and answers "" for a Metal model: a call the Metal home
  cannot serve for a blob model fails by name (`blob_only_panic`) with no ask ahead of it. A round's cold seat has a registrant
  on every home - `metal_mtp_cold_why` (`ARCHITECTURE_GPU_MTP.md#mtp-round-one-join`), `rdec_round_cold_why` - as the draft,
  verify, verify-rows and rollback seats do, and the round is the common one (`mtp_spec_round_k`) everywhere.
- **The assistant drafter's drafts reach its verify on the device on Metal alone.** Metal's verify gathers the draft rows' embeds off
  the chain's token buffer, so drafts and verify run behind one another with no join between
  (`ARCHITECTURE_GPU_MTP.md#mtp-round-one-join`). The Vulkan N-row command takes host-staged ids and rope rows - each row's id
  staged for its gather and its rope row built on the host at its own position - so the draft command lands its ids on the host first, one join a round
  (`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-assistant-drafter`).
- **The device KV room seat is Metal-only.** `set_gpu_kv_room_hook` has one registrant, the Metal mirror's ceiling
  (`kv_region_rows_within_ceiling`); `gpu_kv_room_rows` reads unbounded elsewhere and `device_kv_max_rows` the model's
  own context, since the Vulkan plan sizes its regions at the load (`set_gpu_ctx_max`).
- **The window's output-only form is Metal-only** (`ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-kv-region`: an embedding
  window attends over an f16 copy of its own rows and stores none, beside the region-fed form every storing window takes,
  the counter `metal_prefill_region_served`): the Vulkan resident driver's window chain has the one form, which writes its
  K/V into the region the decode reads.
- **The NextN draft seat is the discrete homes'.** `register_mtp_draft_override("vulkan", ...)` has one registrant, the resident driver's head (`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head`), which the Vulkan and the CUDA home fill through the tier's seats (`install_rdec_draft`, `install_rdec_verify`, `install_rdec_rollback`, `install_rdec_dn_snaps`, `install_rdec_head_warm`; the CUDA home's forms in `ARCHITECTURE_GPU.md#gpu-backends`); Metal drafts inside its round seat. Each backend's owner (`register_mtp_seat_owner`, `mtp_seats_own`) claims the round its own way: Metal's a blob model alone, so a planar one under the metal overrides runs the CPU round, Vulkan's the resident driver armed on a NextN model. The head's prompt warm is a seat on the discrete homes (`install_rdec_head_warm`: the window chain's extra layer, `ARCHITECTURE_GPU_VULKAN_MTP.md#resident-head-prompt-warm`), where Metal's prefill driver warms the slab inside its own loop; the CPU warm stands down behind either once the driver landed the logits (`prefill_override_logits_done`).
- **Lens depth**: both lenses generate `enc_*` builders from kernel classes - Metal via
  `[metal_dispatch]`, Vulkan via `[vk_dispatch]` (per-class set layouts + push constants, and
  NonWritable derived per binding from the access classification - `ARCHITECTURE_GPU_VULKAN.md#vk-readonly-lens` carries the rule, its refusal and its reading; Metal lowers a read role to `device const`
  already) - and both speak the multi-kernel form (`kernel=` names the method, one macro instance per kernel, declared roles must cover every kernel).
- **`family=` is Vulkan-only.** A vulkan family shares the per-class surface - the `VkdClass`
  global, the `set_*` builder, the pipe slots - across classes with one binding layout. Metal's
  generated surface is the `enc_*` builder and its `<builder>_pso` twin, both per class, so there
  is nothing for a family to share; cross-class PSO/source sharing on Metal is a PSO-lifecycle
  question, not a lens one.
- **The `<builder>_pso` form is Metal-only.** `[metal_dispatch]` also generates each builder over a
  pipeline the caller passes (`ARCHITECTURE_GPU.md` names it), so a kernel gate under `tests/`
  dispatches its own pipeline through the production bind list while the engine's builder reads
  its module-private pipeline global; `[vk_dispatch]` has no counterpart, since a Vulkan cell binds
  through the class's `VkdClass` global and its `set_*` builder, which the tests reach directly.
- **`@default` is Metal-only.** A `[metal_dispatch]` field may name a fallback global
  (`@default = g_one`) that the generated builder binds when the caller passes null;
  `[vk_dispatch]` has no counterpart - vulkan callers pass a real buffer at every slot, and an
  optional-bind shape there takes this same annotation, not a new spelling.
- **The workgroup-footprint gate is Vulkan-only.** `[vk_dispatch]` sums a class's `@workgroup`
  members (`lens_wg_bytes`: a fixed array counts where its extent is an integer literal, bare or a template constant's under `int(...)`, and as no bytes under any other extent expression) and its generated `ensure_*` declines by name (`vkd_wg_fits`) before the pipeline
  build, because MoltenVK's over-cap failure is an opaque `INITIALIZATION_FAILED` - and the
  resident driver declines residency with it (`vk_rdec_prepare`). `[metal_dispatch]` has no
  footprint gate: Metal's own pipeline compile fails loudly with the footprint in the error.
- **Vulkan has no shapes module yet** - `resident_upload` declines ad hoc by feature name, and
  every decline says its reason: the whole-model driver's gates speak through one
  `resident driver declined - <reason>; the load fails` line, and the
  per-call resident overrides say each pass-to-CPU reason once per armed model
  (`rdec_pass_once`) and count every pass by reason in the tier (`gpu_cpu_passes`, zeroed as a
  model arms), which the server's `/v1/stats` carries as `gpu_cpu_passes`; the tier hands out each reason with a
  reader-facing sentence beside its count (`rdec_pass_words`; `REVIEW.das`'s `check_rdec_pass_words` holds every `RdecPass` value to an arm there,
  licensing no names). The missing module is a gap, not a precedent to copy.
- **A shared opening copied slice to slice is Metal-only.** Metal keeps its device-home sessions' regions itself
  (`DeviceHomeSeat`, `ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena`), so a new stream copies an opening a live or
  parked stream's slice holds on the device, a parked claim whose rows stand in another slice goes first, and `auto` leaves
  out the host pool where its pages would pass the device's working set (`#kv-prefix-copy` there). The discrete homes'
  regions sit in the whole-model driver's mirror (`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan`): a stream there adopts
  a parked claim or takes an opening up from the host pool (`ARCHITECTURE_ENGINE_SERVING.md#device-home-pool`), and `auto` keeps
  the pool, whose pages are host RAM.
- **The dev-W f16 scratch panels are Metal-only.** Metal's dense Q8_0, K-quant, iquant and per-32 prefill sites
  dequantize a site's plane into a per-window scratch panel past their row floor
  (`ARCHITECTURE_GPU_PREFILL_GEMM.md#devw-panel-knees`); Vulkan's prefill tiles read each plane's
  own blocks in the tile load, so that tier has no f16 weight panel.
- **The device-side token-embedding gather covers different tables and calls per backend.** The
  engine asks a probe before it embeds; on true it stashes the token ids, skips the CPU embed
  loop, and a late decline backfills the stash on the CPU (`embed_backfill_rows`). Vulkan answers a
  prefill through the one installed seat (`register_embed_gpu_gate`, `dasllama_common.das`) - the
  ids-form prefill installs SEPARATELY from the resident driver bundle (`install_rdec_prefill_ids`),
  so a tier without it never arms the gate - and a decode step through its own gate under its
  override name (`register_embed_dev_gates("vulkan")`); Metal registers both gates under its name
  (`register_embed_dev_gates("metal")`). A batched step's rows ride each backend's batch gate
  (`register_embed_batch_gate`, the hub embedding them late where the override declines). Both gather
  the window's rows, the decode step's row and a batched step's rows on the device off the table's q8
  or K-quant plane by its format - Vulkan off the tied
  classifier's plane or an untied table's own plane in the arena (`EmbGather`, the `KqEmb<Fmt>`
  leaves, `ARCHITECTURE_GPU_SHARED_ROWS.md#token-table-gather`), Metal off the blob planes
  (`MetalEmbedKqT`, one stamp a format; `emb_dev_gather_ok`) - and the step reads a 4-byte token id
  in place of the row (Vulkan's recorded command off a host-visible word, Metal's poke). Metal
  also gathers an F32/F16/BF16 table off its exact f32 rows in the blob; a discrete home gathers a
  quantized plane alone.
- **The deltanet-resident seats are the discrete homes' alone.** The whole-model driver's recurrent arm
  installs SEPARATELY from the resident bundle (`install_moe_gpu_resident_dn`: a recurrent
  layer's plane set, its beta/alpha rows, the per-token owner bind, the slot's zero fill and the
  prefill's slot handoff), so a tier without the seats declines a recurrent layer by name
  (`resident_layer_decline`) and the load fails naming it. Metal has no seat to install: its
  whole-forward driver carries the recurrent branch inside its layer encoder.
- **The short window's gathered expert route and its knee are Metal-only** (`set_metal_moe_gemv_max`, the
  sidecar's `metal_moe_gemv_max`, `ARCHITECTURE_GPU_PREFILL_MOE.md#prefill-moe-gemv-route`): the Metal prefill
  serves a routed block of few tokens through the decode step's gathered GEMVs instead of its bucketed tiles; the
  Vulkan window chain's routed block rides its expert tiles over a device-side gather at every window size - the
  cm2 expert chain (`ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-expert-chain`), the KHR tile
  (`ARCHITECTURE_GPU_SHARED_GEMM.md#khr-mm-kq-tile`) or, on a device with neither, the Q8-fed chain's batch tiles
  (`ARCHITECTURE_GPU_VULKAN_MOE.md#vk-moe-q8-chain`) - and has no tile-per-expert form to route away from.
- **An nv4 expert stack under a per-expert `.scale` serves on the discrete homes alone**
  (`ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale`): Vulkan and CUDA fold the factor off the word the gather writes
  into each slice's device scale rows; the Metal routed block binds the compact scale row, which carries no word for it,
  so `moe_fmts_unserved` and `shexp_fmts_unserved` decline such a stack by layer, site and member and, under the Metal
  mode, the load or the call fails naming it.
- **The single row's form levers are Metal-only** (`DASLLAMA_METAL_B32_WIDE` / `set_metal_b32_wide`,
  `DASLLAMA_METAL_B32_MOE_WIDE` / `set_metal_b32_moe_wide`, `DASLLAMA_METAL_B32_GLU` / `set_metal_b32_glu`,
  `ARCHITECTURE_GPU_QUANT_PLANES.md#metal-b32-wide-gemv`, `#metal-b32-glu`; `DASLLAMA_METAL_KQ_FAT` / `set_metal_kq_fat`,
  `ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain`): each picks between one-row forms the Metal decode carries side by side
  and that round apart - the per-32 wide form folds a block's scale once where the K-split form folds every quad, the fused
  gate|up stores `act(gate) * up` with no panel between, the fat chain's prologue norms hold its rows within 1.2e-3 of the
  plain chain's; the discrete homes' one-row GEMVs carry one form a format (Vulkan's fused tail its own pin, `DASLLAMA_VK_FUSE`).
- **The indexer's, the hyper-connection window's, the attention's and the routed down's form levers are Metal-only**
  (`DASLLAMA_METAL_QSA_SCORE_MT`, `_QSA_PROJ_TILE`, `_QSA_MASK`, `ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa`; `_HC_ROUTER_TILE`,
  `ARCHITECTURE_GPU_PREFILL_MOE.md#prefill-moe-buckets`; `_ATTN_ALL`, `_PF_ATTN_FLASH_MIN_ROWS`, `_MOE_ROW_TILES`):
  each picks between two forms the Metal window or step carries side by side, whose numerics move with the form - halves
  against f32 rows, a mask against a gather, one pass against three; no discrete home reads them.
- **The affine members' fused levers are Metal-only** (`DASLLAMA_METAL_HC_FUSED_AFF`, `DASLLAMA_METAL_MOE_AFF_PAIR`): the
  one-row hyper-connection mixer's fused pair and the routed fused pair over mlx4b / mlx8b stacks, each against its staged
  chain in another sum order; the discrete homes stamp no affine member (`ARCHITECTURE_ENGINE_FORMATS_MLX.md`), so they serve none.
- **The eight-row forms' levers are Metal-only** (`DASLLAMA_METAL_ROWS_MM8`, `DASLLAMA_METAL_ROWS_MT`, `DASLLAMA_METAL_ROWS8_MIN`
  - their fewest rows, 3 -, `DASLLAMA_METAL_HC_MIX8`, `DASLLAMA_METAL_MOE_UNION`; `ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#rows8-matrix-unit`,
  `ARCHITECTURE_GPU_MTP_DECODE_HC.md#metal-hc-mix8`, `ARCHITECTURE_GPU_MTP_DECODE.md#moe-union`): the verify's and the batch
  step's rows take the eight-row tensor stamps, the matrix-unit form with exact-half codes and an fp32 scale, the four-dispatch
  mixer, or - bit for bit the fused pair - the rows' expert union, each over the row forms it would replace; past eight rows,
  to 32, a batched step's and a joint verify's sites take the matrix-unit form over row tiles of eight. The discrete homes'
  N-row commands carry one form a site at a row count: no twin to pick (the CUDA rows leaf's knee is `ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-asymmetries`'s).
- **The n-gram gather's and the few-row deltanet forms' levers are Metal-only** (`DASLLAMA_METAL_NGRAM_DEV`, `DASLLAMA_METAL_ROWGRID_ROWS`, `DASLLAMA_METAL_DN_ROWS_FUSED`; `ARCHITECTURE_GPU_MTP_ROUND.md#ngram-device-gather`, `ARCHITECTURE_GPU_QUANT_PLANES.md#metal-row-grid-gemv`, `ARCHITECTURE_GPU_MTP.md#dn-group-stages`): the n-gram heads gather on the device against the host's gather poked in, a deltanet layer's projections share one row-grid dispatch against a site each in another sum order, and a verify's deltanet rows run as one fused dispatch against the staged three, bit for bit. The discrete homes gather the heads on the device where the table's home puts the table there (`ngram_table`, `DASLLAMA_GPU_NGRAM`) and on the host otherwise, both by one kernel body (`NgramGatherT`: the hash, the row's 64-bit byte offset and the three row decoders) over the same table forms, an FP8, a half-float or an IQ4_NL table at any head of whole blocks (`ngram_table_form`), each home's stamp supplying its two 64-bit operations: the CUDA home over one pointer, on the card or in page-locked memory, a row's 64-bit byte offset read through the high word of its product (`cud_rdec_ngram_table`); the Vulkan home over shards of whole heads on the device (`vk_rdec_ngram_table`, `ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain`); both carry one form of each deltanet stage.
- **The block drafter's joint rounds and its levers are Metal-only; its selector and verify A/B seats and its scaled planes are the discrete homes'.** Every home registers the device arm (`register_dflash_device`); Metal alone registers `register_dflash_joint` and `register_mtp_block_rounds` and carries the levers (`DASLLAMA_METAL_DFLASH_SELECT` / `set_metal_dflash_select`, `DASLLAMA_METAL_DFLASH_SOFT_PICK` / `set_metal_dflash_soft_pick`, `DASLLAMA_METAL_DFLASH_ACCEPT` / `set_metal_dflash_accept`, `DASLLAMA_METAL_VERIFY_AHEAD` / `set_metal_verify_ahead`, `DASLLAMA_METAL_PASS_AHEAD` / `set_metal_pass_ahead`, `DASLLAMA_METAL_DFLASH_WALK_SPLIT` / `set_metal_dflash_walk_split`; `ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-sampled-drafts`, `ARCHITECTURE_GPU_MTP_ROUND.md#verify-ahead`, `ARCHITECTURE_GPU_MTP_ROUND.md#pass-ahead`, `ARCHITECTURE_GPU_MTP_ROUND.md#walk-split`): a sampled round's draw off the stream's rng and the greedy accept run on the device, the verify is encoded behind the pass, the next round's pass is committed behind the verify off the device's accepted count, the greedy walk scores its predecessors side by side, and a tick's streams draft and verify jointly (`ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-tick-rounds`); a discrete home's round is a stream's - its pass unwaited where the round lets it hold, the drafts reaching the verify's rows on the device (`vk_rdec_verify_dev_ids`, `cud_rdec_verify_dev_ids`) and landing at the verify seat (`rdec_held_drafts`) - and its accept is walked on the host (`ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-dflash-pass`), so no accepted count lands on the device for a next pass to read, and its walk is the series `GkDflashWalk` alone - neither seam exists there. The discrete homes' A/B seats - `set_dflash_device_selector` (the selector's top-k and walk on the device, or its logits or lists landed for the host's) and `set_gpu_resident_seat_accept` (the verify seat's greedy accept, or every row's logits for the round's walk) - have nothing to flip on Metal, whose arm registers no `selector` and whose verify is no resident seat. A drafter whose planes carry a per-tensor scale (`DflashW.scale`, an NVFP4 tensor's `.scale`) drafts on the device on the discrete homes, whose repack hands the factor to the gather (`site_scale`), and on Metal the attach fails naming the scale no stamp of the Metal arm applies, and panics under the Metal mode (`df_refusal`'s `dflash_scaled`, through `df_ready`). A float source's whole-superblock matrices mint as Q4_K on the Metal lane and as Q8_0 on the discrete lanes (`dflash_float_fmt`, `ARCHITECTURE_IMAGE_GPU_PLANES.md#dflash-drafter-image`), so the homes' drafts can differ at a near tie.
- **The indexer's room probe is a Vulkan-only setter** (`set_vk_qsa_probe`): Vulkan alone binds a plane under a storage range.
  Its one-workgroup probe (`set_vk_qsa_one_wg_probe`) is Vulkan's too: CUDA's switch between the same two selections is `DASLLAMA_CUDA_ALT`'s bit 32, and Metal selects on one form.
- **How many rows of a window go as a step's is raced and set on Vulkan alone** (`set_vk_few_rows`): a CUDA driver goes by a fixed sixteen rows, and Metal's races of a step's rows are its own (`settle_step_tiles`).
- **The draft's classifier row cut is Vulkan's and Metal's** (`DASLLAMA_VK_DRAFT_ROWS` / `set_vk_draft_rows_`, `DASLLAMA_METAL_DRAFT_ROWS` / `set_metal_draft_rows_`, 98304 rows on Metal by default): a draft's logits GEMV scores the classifier's lowest rows there and the landed row marks the rest unscored, where the classifier's read is the round's cost on an integrated device (`ARCHITECTURE_GPU_MTP_ACCEPT.md#vk-draft-rows`). CUDA scores the whole table: no reading there shows the draft's classifier read as a round's cost.
- **The pricing rail's in-process setters are the discrete homes'** (`set_cuda_kernel_skip`, `set_vulkan_kernel_skip`): a
  launch of a kernel whose name holds a listed fragment is dropped, the output garbage by design, and each setter drops its
  decode driver's recorded commands, so the next step re-records under the list (on CUDA a drafter's or a tower's captured
  command keeps the list it was captured under). Metal's rail is `DASLLAMA_METAL_KERNEL_SKIP`, read once at the driver's init.
- **The speculative rollback's buffer levers are Metal-only** (`DASLLAMA_METAL_REPLAY_UNWAITED` / `set_metal_replay_unwaited`,
  `DASLLAMA_METAL_REPLAY_TAPE` / `set_metal_replay_tape`, `DASLLAMA_METAL_COMMIT_ONE` / `set_metal_commit_one`,
  `DASLLAMA_METAL_DN_FOLD` / `set_metal_dn_fold`, with the settle hook `register_dn_owed_settle`;
  `ARCHITECTURE_GPU_MTP_DECODE.md#mtp-replay-form`, `ARCHITECTURE_GPU_MTP_ROUND.md#commit-one`,
  `ARCHITECTURE_GPU_MTP_ROUND.md#mtp-dn-fold`): a rejected Metal round replays its recurrent layers off the verify's tape,
  so the replay can read the tape in place and queue unwaited, an n-gram commit can fold into the buffers it follows, and a single stream's verify can store no state and owe its mirror
  the kept rows' fold, which every other reader of a mirror settles first; the discrete homes' verify copies each row's state
  into rollback rows (`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback`) and replays nothing, so no fold is owed there.
