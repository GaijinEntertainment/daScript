# dasLLAMA GPU Resident-Session Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture docs:
`ARCHITECTURE_GPU.md`, `ARCHITECTURE_GPU_MTP.md`, `ARCHITECTURE_GPU_VULKAN_NROW.md`,
`ARCHITECTURE_ENGINE_MEMORY.md`, `ARCHITECTURE_GPU_ASYMMETRIES.md`, `ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md`.
Planned work: the `followup_<theme>.md` files beside this file.

**A diff never hands a whole GPU call that the device served before the diff - a resident decode
or prefill, a stage a tower driver fills (an encoder or synthesis stage of an audio, vision or speech
model), or an ASR decoder step - to the CPU path silently; the shape it cannot serve on the device
declines by name instead.** A call that runs on the CPU gives the user who
selected the GPU a fraction of its speed.

**A diff that makes a GPU backend serve a call - one request the engine's API answers, entry to return, any
stage of which a GPU backend serves - or adds, changes, moves or removes a stage of a served call, puts on the
device, in the same change, every stage the CPU path runs inside that call, for every model and weight format
the call serves.** It binds where the stage would serve: its device present, its knobs on, its commands
succeeded. Only an entry of `ARCHITECTURE_GPU_ASYMMETRIES.md#gpu-asymmetries` or
`ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-asymmetries` ledgers a case. A host stage behind a device call
looks served.

**A diff that lands or changes a model family, a backend arm or a session shape so that, for any
model it serves, its batched decode step reads a weight plane once per row instead of once for all
the step's rows, ships that plane's batched read - one read serving every row of the step - in the
same change, or the arm declines that model with a decline naming the layer kind or model feature
it does not serve.** The weight stream is what the batch amortizes.

**A diff that adds such a per-row decline names the declined layer kind in the backend's
architecture doc in the same change - `ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command` for
Vulkan, `ARCHITECTURE_GPU_MTP.md#batch-same-slab` for Metal, the `dasllama_cuda_decode` entry of the
`dasllama_<gpu>_decode` row of `ARCHITECTURE_GPU.md#gpu-backends` for CUDA.**

**A diff in `dasllama/` that calls `create_device_session` or `create_device_session_` for a
session holding its own region, or turns a scheduler's device mode on (`set_device_kv`),
guards the call in code with a check that the live device-home sessions - a device-home session
keeps its K/V only in a device K/V region and has no host cache - stay within
`gpu_device_sessions()`, a scheduler in device mode counting as `max_streams` device-home
sessions, and declines the call when they would not.** The driver panics on a device-home session
that finds no region.

**A diff in `dasllama/` that creates device-home sessions the driver seats back to back in one
scratch region guards their creation in code with a check that one region no live device-home
session holds is free (`gpu_free_regions()` or `gpu_free_regions_()` above zero), and creates
host-cached sessions when none is.** The driver panics on a device-home session that finds no region.

**A diff that calls a listed setter calls it before the load it governs - the `set_gpu_*` and
`reset_gpu_*` functions of `dasllama/dasllama_core.das`, `set_gpu_resident_block_rounds_`, `set_gpu_resident_speculation_`, `set_rdec_spec_plan`, `set_pf_window_rows_pin`,
`set_expert_cache_mb`, `set_gpu_want_pf_stream`, `set_cuda_mmq_pin`, `set_resident_upload_fault`,
`set_cuda_window_fault_`, `set_moe_gpu_streams`, `set_rdec_dn_snaps`, `set_vk_alt_stamps`, `set_vk_qsa_probe`, `set_vk_qsa_one_wg_probe`, `vk_rdec_chain_mode_set`,
`cud_rdec_chain_mode_set`, `install_moe_gpu_resident_site_feeds`,
`install_moe_gpu_resident_kv_ring`,
`install_moe_gpu_resident_kv_share`, `install_moe_gpu_resident_ngram_device`, `install_moe_gpu_resident_ring`,
`install_moe_gpu_resident_ring_seed`, `install_moe_gpu_resident_dev_picks`, `install_rdec_prefill_hc_segs`,
`install_rdec_qsa_block_codecs`, `install_rdec_kv_shadow`, `install_rdec_qsa_by_setting`, `install_rdec_hc_emb_gather`, `install_rdec_hc_whole`, `install_rdec_dn_state_f16`, `install_rdec_nvfp4_kv`, `set_rdec_nv4_fp4_query`, `set_cud_attn_wave`,
`set_cud_attn_wave_blk`, `set_ngram_table_`, `set_token_table_`, `set_qsa_indexer_`, `set_recurrent_state_`, `set_rdec_home_scratch_fn`, `restore_rdec_home_scratch`, `set_rdec_pf_rows_widest`,
`set_rdec_ring_lend_fn`, `set_rdec_drafter_landed`, `set_moe_gpu_stream_sweep`, `set_nextn_head`, `set_nextn_head_`, `with_nextn_head`, and the home's seat
switchers `set_gpu_home_`, `reset_gpu_home_seats` and `reinstall_gpu_home_seats`; this list is the trigger.** The load reads these values once,
to decide what the whole-model GPU driver holds on the device; a value set after the load never
reaches that decision.

**A diff that defines a setter - a function that stores, in a module or process global, a value
the next load reads to plan what the whole-model GPU driver (`dasllama/dasllama_gpu_resident.das`
and the `dasllama/dasllama_<gpu>_decode.das` homes) holds on the device: a `set_*` knob, an
`install_*` declaration, or a function that fills or empties the home's seats alike - adds its
name to the list that opens "the `set_gpu_*` and `reset_gpu_*` functions of
`dasllama/dasllama_core.das`", in the same change.** The list is the trigger a reviewer reads; an
unlisted setter reaches no call-order check.

**A diff that adds or rewords an `RdecPass` value's sentence in `rdec_pass_words` writes it in
plain words a reader who never saw the engine understands, naming no part of the engine.** A
status page prints those words to a reader who never saw the engine.

**Weakening `REVIEW.das`'s `check_rdec_pass_words` is a defect.** That check requires every
`RdecPass` value to have its own sentence in `rdec_pass_words`.

**A diff that drops a model (`moe_gpu_drop_model`) a device-mode scheduler serves turns that
scheduler's device mode off (`set_device_kv(sch, false)`) before its next step, in the same
change.** The drop releases the regions, and a scheduler left in device mode admits the next
stream as device-home onto none.

**A diff that adds a model family, a weight format, or a model feature - a layer kind, a table, a
bias - that a discrete home serves ships it served from that home's trimmed lane, with a test that
loads the lane and serves from it - never a new `resident_trim_decline` answer, or a wider one,
that refuses the model for every run of the file.** A discrete home is a backend serving on a device whose memory is not the host's, its
trimmed lane the `.dlim` holding the device's planes and no host copy of them; a model with no
trimmed lane does not load on that home.

**A device allocation a diff adds that runs after the residency plan (`resident_plan_carved`) has
sized device memory - during the driver's load-time uploads or later - checks its result where it
is made, and a failed one refuses by name before any kernel launches over it: a decline during the
uploads, or a panic naming the call that needs it.** The plan sizes memory but does not reserve
it, so an allocation the plan counted can still come back null.

**An f16 store into any device buffer holding K or V rows that does not clamp to the f16 finite
range (+/-65504) is a defect.**

**Never gather, store or release K/V rows a layer borrows from another layer - a shared-KV layer
reading its donor layer's rows, held in a per-layer device K/V panel the prefill GEMMs write or in
the donor's slab of the Vulkan resident mirror - through the borrowing layer; do it only through
the donor.** A borrower that gathers, stores or releases them again frees the donor's storage
twice or overwrites its rows.

**A diff that adds or changes a resident override - a decode/prefill hook
`dasllama/dasllama_gpu_resident.das` registers in `dasllama/dasllama_common.das`'s override
registries - makes it check that the session's K/V rows use the codec the mirror is armed with (the
row encoding - f16, q8_0, tq4, nvfp4 or f32 - the mirror was built in) before it touches the mirror (the
device copy of the K/V cache a GPU decode reads), and moves bytes only between session
rows and mirror rows of one codec.** A cross-codec copy corrupts the host's authoritative cache.

**A diff that adds or changes a GPU path that runs a recurrent (deltanet) forward itself makes it
zero the deltanet state on a call at position zero, and decline every call at a nonzero position
other than the next position the state it advances expects - `Session.dn_pos` for the host
state, `DnSlot.pos` for a device mirror.** It runs the whole forward itself, so the engine's
own forward-only guard never runs.
