options gen2
options indenting = 4
options _dasllama_internal = true

module dasllama_math_cuda shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_math
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_env   // PF_ROWS_WIDEST: the window this home's plan tries first
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_config   // DlimVulkanConfig, dlim_vulkan_tag: the lane's section and tag
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_decode
require dasllama/dasllama_cuda_stream   // the streamed prompt's seats
require dasllama/dasllama_gpu_stream_cache   // the expert cache's seats, shared with the Vulkan home
require dasllama/dasllama_gpu_host_twin   // the host twin both discrete homes register

// The CUDA home's registration: under DASLLAMA_CUDA it takes the GPU tier's seats the Vulkan home otherwise fills - the
// "cuda" kernel backend (no GEMV core: the resident driver is its only dispatch), the arm, the budget and report hooks,
// and the resident seats dasllama_cuda_decode serves. The home serves whole models through the resident driver alone.

var private g_cud_arm_said = -1

def private cuda_backend_available : bool => cud_init()

//! the arm: the GPU want on, the device up; idempotent, re-run on every re-arm
def cuda_moe_gpu_arm : bool {
    if (!gpu_want_arms_tier()) {
        arm_say(g_cud_arm_said, 0, "GPU tier NOT armed - no rail requested (set DASLLAMA_GPU=1 or call set_gpu_tier_want_)")
        return false
    }
    if (!cud_init()) {
        arm_say(g_cud_arm_said, 2, "GPU tier NOT armed - {g_cud.why}")
        moe_gpu_arm_declined(g_cud.why)
        return false
    }
    if (!moe_gpu_tier_installed()) {
        install_moe_gpu_tier(@@cud_moe_upload_stack, @@cud_moe_drop_stacks)
        install_moe_gpu_os_memory(@@cud_os_memory_now)
        install_cud_stream_seats()
    }
    cud_mint_dry_adopt()
    install_rdec_nvfp4_kv(g_cud.sm >= FP4_RUNG_SM)
    arm_say(g_cud_arm_said, 1, "GPU tier armed - cuda ({g_cud.name}), the whole-model driver")
    return true
}

[unused_argument(yp, wp, sp, xqp, xsp, n, d)]
def private cuda_no_gemv(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n, d : int64) {
    panic("dasLLAMA cuda backend has no GEMV core - the resident driver is its only dispatch")
}

[unused_argument(yp, wp, sp, xqp, xsp, n, d, ntok)]
def private cuda_no_batch(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    panic("dasLLAMA cuda backend has no batch core - the resident driver is its only dispatch")
}

[unused_argument(y0p, y1p, y2p, wp, sp, woff0, woff1, woff2, xqp, xsp, n, d0, d1, d2)]
def private cuda_no_group3(var y0p : float?; var y1p : float?; var y2p : float?; wp : int8 const?; sp : float const?; woff0, woff1, woff2 : int64; xqp : int8 const?; xsp : float const?; n, d0, d1, d2 : int64) {
    panic("dasLLAMA cuda backend has no group3 core - the resident driver is its only dispatch")
}

[unused_argument(wp, sp, swp, ssp, swidth, n, d)]
def private cuda_repack_noop(var wp : int8?; var sp : uint8?; swp : int8 const?; ssp : uint8 const?; swidth, n, d : int64) {}

//! the streamed prompt's seats: the tier's word that it streams expert stacks, the f16-fed chain's three hook sets, the pool
//! window, the expert cache's seats (the shared module's), the pool's DMA fill and placement batch, the pool planes the chain reads
def private install_cud_stream_seats {
    set_moe_gpu_streams(true)
    set_moe_gpu_ffn_xf_hooks(@@cud_moe_ffn_xf, @@cud_moe_ffn_xf_ok)
    set_moe_gpu_ffn_xf_async_hooks(@@cud_moe_ffn_xf_begin, @@cud_moe_ffn_xf_join, @@cud_moe_ffn_xf_async_rows, false, true)   // no batch chain: a pool-only prompt window has no route
    set_moe_gpu_ffn_xf_meet_hooks(@@cud_moe_ffn_xf_open, @@cud_moe_ffn_xf_push, @@cud_moe_ffn_xf_bundle_end, @@cud_moe_ffn_xf_close)
    set_moe_gpu_ffn_xf_steal_hooks(@@cud_moe_ffn_xf_steal, @@cud_moe_ffn_xf_stolen_kept)
    set_moe_gpu_ffn_xf_walk_hook(@@cud_moe_ffn_xf_walk)
    set_moe_gpu_ffn_xf_out_hook(@@cud_moe_ffn_xf_out)
    set_moe_gpu_ffn_xf_push_host_hook(@@cud_moe_ffn_xf_push_host)
    set_moe_gpu_stream_ahead_hook(@@cud_ring_ahead)
    set_moe_gpu_xf_pool_window_fn(@@cud_xf_pool_window)
    set_moe_gpu_stream_cache_fns(@@stream_expert, @@stream_fetch, @@stream_cache_layer, @@stream_cache_ring, @@stream_ring_release)
    set_moe_gpu_stream_view_fn(@@stream_view)
    set_moe_gpu_stream_request_fns(@@stream_request, @@stream_ready)
    set_moe_gpu_stream_cache_stats_fn(@@stream_cache_stats)
    set_moe_gpu_stream_cache_order_fn(@@stream_cache_order)
    install_moe_gpu_resident_hot_dma(@@cud_rdec_hot_dma, @@cud_rdec_hot_dma_flush)
    install_moe_gpu_resident_ring(@@cud_ring_pool_form, @@cud_rdec_ring_has, @@cud_rdec_ring_offer)
    set_rdec_ring_window_fn(@@cud_ring_window_want)
    set_rdec_ring_lend_fn(@@cud_ring_lend)
    set_rdec_home_scratch_fn(@@cud_rdec_home_scratch, false, true)
    set_rdec_pf_rows_widest(PF_ROWS_WIDEST)
    install_moe_gpu_resident_ring_seed(@@cud_rdec_ring_seed_note, @@cud_rdec_ring_seed_run)
    install_moe_gpu_resident_hot_batch(@@cud_rdec_hot_batch)
    set_cxf_pool_planes_fn(@@crd_xf_pool_planes)
    set_cxf_bias_planes_fn(@@crd_xf_bias_planes)
    install_host_twin()
}

let private CUD_VRAM_HEADROOM = 512l << 20l   //! the bytes the budget leaves the driver, the kernels' modules and the display

//! the plan's room record in the Vulkan home's terms: this process's ceiling (the card less the headroom), what it holds
//! (the boost's allocation count), what every process holds on the adapter (the card less the driver's free bytes)
def private cud_os_memory_now : tuple<budget : int64; usage : int64; adapter_dedicated : int64; adapter_shared : int64> {
    return (budget = 0l, usage = 0l, adapter_dedicated = 0l, adapter_shared = 0l) if (!cud_init())
    let total = int64(cuda_device_total_memory(g_cud.cc))
    let free_ = int64(cuda_device_free_memory())
    return (budget = total - CUD_VRAM_HEADROOM, usage = cuda_device_bytes_allocated(), adapter_dedicated = total - free_, adapter_shared = 0l)
}

def private cud_device_name : string => g_cud.ready ? g_cud.name : ""

//! what the resident driver may spend on planes, less the streamed slots' carve: the VRAM pin where one is set (`gpu_want_vram_mb`,
//! as the Vulkan home's weight cap reads it), else the device's free bytes less the headroom, probed cold so the gate answers
//! "would it fit?"
def private cud_weight_budget : int64 {
    return 0l if (!cud_init())
    let dry = cud_dry_budget()   // a mint's dry walk plans against the lane identity's cap, not the free memory left beside what this process holds
    let pin = gpu_want_vram_mb()
    let room = dry > 0l ? dry : (pin > 0l ? pin * 1_000_000l : int64(cuda_device_free_memory()) - CUD_VRAM_HEADROOM + cud_drafter_held())
    return max(room - cud_stream_carve(), 0l)
}

//! the attached block drafter's bytes on the card where the plan charges the drafter itself (`RdecSpec.drafter`): the free
//! bytes already miss them, and a re-arm's plan would charge them twice
def private cud_drafter_held : int64 => rdec_spec_plan() == RdecSpec.drafter ? rdec_drafter_landed() : 0l

def private cud_plane_bytes(n, rows : int64; fmt : int) : int64 {
    return 0l if (!kq_rows_ok(n, fmt))
    let b = dev_rows_bytes(kq_fmt_of_slot(fmt), n, rows)
    return b.q + b.s
}

//! what the carve took off the cap: the streamed slots
def private cud_weight_carve : int64 => cud_init() ? cud_stream_carve() : 0l

//! the discrete tier's config section as this home bakes and maps it (`DlimVulkanConfig`, its `home` "cuda"): the wants both
//! homes fill alike, the card's weight budget, a warp, no binding range; false with no CUDA device armed
def private cud_dlim_source(var v : DlimVulkanConfig) : bool {
    return false if (!cuda_moe_gpu_arm())
    gpu_dlim_wants_fill(v)
    v.home = "cuda"
    v.coopmat_mode = 0
    v.subgroup_size = int(g_cud.subgroup_size)
    v.max_storage_range = 1l << 62l   // no storage range on the driver API: the lane's identity word
    v.vram_mb = cud_identity_cap() / 1_000_000l
    return true
}

//! the weight cap the lane's identity folds: the pin, else the card's whole memory less the headroom - a number that holds across
//! the mint and the map, where the live budget (`cud_weight_budget`, off the free memory) moves by what the device holds
def private cud_identity_cap : int64 {
    let pin = gpu_want_vram_mb()
    return pin * 1_000_000l if (pin > 0l)
    return max(int64(cuda_device_total_memory(g_cud.cc)) - CUD_VRAM_HEADROOM, 0l)
}

//! the lane's tag: the section's, "" where the home is not armed (no lane then: the CPU lane's load)
def private cud_bake_tag : string {
    var v : DlimVulkanConfig
    return cud_dlim_source(v) ? dlim_vulkan_tag(v) : ""
}

//! MoeGpuDryBakeArmFn: the converter's offline bake on this home - the walk under the dry flag against the config's wants
//! (a config disagreeing with this process' knobs would write a lane whose identity lies about its plan: fail closed, name both);
//! the card's own budget stands in for a dry config's, since the home arms off a device alone
def private cud_dry_bake_arm(v : DlimVulkanConfig) : bool {
    if (v.home != "cuda") {   // the home is refused before the device is asked, as the vulkan arm does, so a foreign home fails by name on any box
        to_log(LOG_ERROR, "dasLLAMA cuda tier: dry-bake config names home '{v.home}' - this process bakes the cuda lane alone (a config another home wrote mints there)\n")
        return false
    }
    return false if (!cuda_moe_gpu_arm() || !dlim_dry_wants_ok(v, "cuda"))
    cud_mint_dry(true)
    cud_mint_dry_budget(v.vram_mb * 1_000_000l)
    return true
}

//! MoeGpuWouldAcceptFn: whether a gather the baked plan lacks is a refusal the walk makes anyway (pure arithmetic: the format
//! and the row lattice; the row count moves no refusal here) - a streamed stack asks the lattice alone
[unused_argument(rows)]
def private cud_moe_would_accept(n : int64; rows : int64; fmt : int; stream : bool) : bool => kq_rows_ok(n, fmt) && (stream || cud_serves_fmt(fmt))

//! the driver API has no binding range, and the kernels reach a region of a mirror slab by a 64-bit offset and the rows inside
//! it by 32-bit ones: a region's slice of a slab side stays under 4 GiB with its slack, whatever the regions, and a mirror
//! whose region passes it splits into slabs
def private cud_binding_cap(regions : int64) : int64 => max(regions, 1l) * ((1l << 32l) - RDEC_MIR_SLACK * 4l)

def private cud_mirror_slack : int64 => RDEC_MIR_SLACK

[init, arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def dasllama_math_cuda_register() {
    register_kernel_backend(KernelBackend(name = "cuda", mm = @@cuda_no_gemv, batch = @@cuda_no_batch,
        group3 = @@cuda_no_group3, repack = @@cuda_repack_noop,
        needs_repack = false, batch_only = true, priority = -1, available = @@cuda_backend_available))   //! the witness answers under either home
    register_gpu_home("cuda", @@cuda_install_seats)
    return if (!gpu_want_cuda())
    cuda_install_seats()
}

//! the CUDA home's seats in the tier: at [init] where the home is asked for, or when `set_gpu_home("cuda")` moves the tier here
def cuda_install_seats() {
    set_moe_gpu_arm("cuda", @@cuda_moe_gpu_arm)
    set_moe_gpu_bake_tag(@@cud_bake_tag)
    set_dlim_vulkan_source(@@cud_dlim_source)
    set_moe_gpu_dry_bake_arm(@@cud_dry_bake_arm)
    set_moe_gpu_would_accept_fn(@@cud_moe_would_accept)
    set_moe_gpu_mint_dry_fn(@@cud_mint_dry)
    set_moe_gpu_vram_report(@@cud_resident_bytes)
    set_moe_gpu_device_report(@@cud_device_name)
    set_moe_gpu_budget_hooks(@@cud_weight_budget, @@cud_plane_bytes)
    set_moe_gpu_carve_fn(@@cud_weight_carve)
    set_moe_gpu_binding_cap(@@cud_binding_cap)
    set_moe_gpu_mirror_regions_apart(true)
    set_moe_gpu_mirror_slack(@@cud_mirror_slack)
    install_rdec_prefill_ids(@@cud_rdec_prefill_ids, @@cud_rdec_set_emb)
    install_rdec_prefill_side_ids(@@cud_rdec_prefill_side_ids)
    install_moe_gpu_resident(@@cud_rdec_reserve, @@cud_rdec_place, @@cud_rdec_prepare,
        @@cud_rdec_upload_norms, @@cud_rdec_set_layer, @@cud_rdec_set_cls, @@cud_rdec_token, @@cud_rdec_prefill,
        @@cud_rdec_kv_sync, @@cud_rdec_kv_read)
    install_moe_gpu_resident_regions(@@cud_rdec_select_region)
    install_moe_gpu_resident_batch(@@cud_rdec_token_n, @@cud_rdec_token_n_rows)
    install_moe_gpu_resident_dn(@@cud_rdec_set_dn_layer, @@cud_rdec_upload_dn_ba, @@cud_rdec_dn_own, @@cud_rdec_prefill_dn_own, @@cud_rdec_dn_own_zero)
    install_moe_gpu_resident_site_feeds(true)
    install_moe_gpu_resident_moe(@@cud_rdec_moe_ok, @@cud_rdec_prepare_moe, @@cud_rdec_set_moe_layer, @@cud_rdec_set_moe_experts)
    install_moe_gpu_resident_bias(@@cud_rdec_upload_bias)
    install_moe_gpu_resident_sinks(@@cud_rdec_upload_sinks)
    install_moe_gpu_resident_kv_share(true)
    install_rdec_ple(@@cud_rdec_set_ple, @@cud_rdec_set_ple_layer, @@cud_rdec_set_ple_proj, @@cud_rdec_set_ple_table)
    set_moe_gpu_dn_state_hooks(@@cud_dn_step_flush, @@cud_dn_step_invalidate, @@cud_dn_step_release)
    install_rdec_prefill_segs(@@cud_rdec_prefill_segs)
    install_rdec_prefill_hc_segs(@@cud_rdec_prefill_hc_segs)
    install_rdec_prefill_caps(@@cud_rdec_prefill_caps)
    install_rdec_carry(@@cud_rdec_land_carry)
    install_rdec_draft(@@cud_rdec_set_head, @@cud_rdec_draft)
    install_rdec_verify(@@cud_rdec_verify, @@cud_rdec_verify_rows, @@cud_rdec_verify_landed_logits)
    install_rdec_verify_why(@@rdec_v_last_why)
    install_rdec_verify_groups(@@rdec_no_verify_groups)
    install_rdec_tick_streams(@@rdec_no_tick_streams)
    install_rdec_hc_whole(true)
    install_rdec_hc_emb_gather(true)
    install_moe_gpu_resident_qsa(@@cud_rdec_set_qsa, @@cud_rdec_qsa_rows)
    install_rdec_qsa_block_codecs(true)   // its pick-list rows and its masked window are stamped a mirror codec
    install_rdec_kv_shadow(true)
    install_rdec_qsa_by_setting(true)
    install_rdec_dn_state_f16(true)
    install_moe_gpu_resident_hc_fmts(@@cud_rdec_hc_fmt_ok, @@cud_rdec_set_hc_fmts)
    install_rdec_rollback(@@cud_rdec_rollback)
    install_rdec_select(@@cud_rdec_sel_ask, @@cud_rdec_sel_landing, @@cud_rdec_sel_land_rows)
    install_rdec_kv_xfer(@@cud_rdec_kv_xfer)
    install_rdec_token_seq(@@cud_rdec_token_seq)
    install_rdec_chain(@@cud_rdec_chain_wanted, @@cud_rdec_chain_ask)
    set_rdec_chain_charged(cud_rdec_chain_mode() != 0)
    cud_rdec_chain_announce()
    install_rdec_note_weight_bytes(@@cud_rdec_note_weight_bytes)
    install_rdec_dn_snaps(@@cud_rdec_dn_snap_save, @@cud_rdec_dn_snap_load)
    install_rdec_dn_peek(@@cud_rdec_dn_peek)
    install_rdec_dn_snap_ring(@@cud_rdec_dn_snap_ring)
    install_rdec_head_warm(@@cud_rdec_head_warm_ask, @@cud_rdec_head_warm_rows)
    install_rdec_hidden(@@cud_rdec_hidden_ask, @@cud_rdec_hidden_rows)
    install_rdec_segs_packed(@@cud_rdec_segs_packed)
    install_rdec_seg_slots(@@cud_rdec_seg_slots)
    install_rdec_block_caps(@@cud_rdec_block_caps_arm, @@cud_rdec_block_caps_rows)
    install_rdec_verify_plain()
    install_rdec_logits_rows(@@cud_rdec_logits_rows)
    install_moe_gpu_resident_hc(@@cud_rdec_set_hc, @@cud_rdec_set_ngram, @@cud_rdec_set_host_experts, @@cud_rdec_token_split, @@cud_rdec_ngram_ring, @@cud_rdec_prefill_hc)
    install_moe_gpu_resident_ngram_device(@@cud_rdec_ngram_table)
    install_moe_gpu_resident_hot(@@cud_rdec_hot_layer, @@cud_rdec_hot_upload, @@cud_rdec_hot_submit, @@cud_rdec_hot_submit_rows)
    install_moe_gpu_resident_dev_picks(@@cud_rdec_ring_table, @@cud_rdec_dev_picks)
    set_moe_gpu_drop_model_hook(@@cud_drop_model)
    cuda_moe_gpu_arm()
}
