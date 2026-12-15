options gen2
options _dasllama_internal = true

module _child_override_announce shared

require dasllama/dasllama_common
require dasllama/dasllama_gpu_resident
require dasllama/dasllama_gpu_tier   // set_gpu_hot_dma, set_gpu_dec_meet
require dasllama/dasllama_blocks     // set_rare_batched, set_moe_host_first
require dasllama/dasllama_env        // set_pf_window_rows_pin
require ?das_metal dasllama/dasllama_metal_common
require ?das_metal dasllama/dasllama_metal_decode

// The fixture test_override_announces.das spawns: the override announces print through to_log, which no in-process cell
// reads, and DASLLAMA_METAL_FUSE is read at context init. Every case opens with a `CASE <name>` record on the same log
// stream, so the cell reads each case's lines between its marker and the next.

def private mark(name : string) {
    to_log(LOG_INFO, "CASE {name}\n")
}

//! a four-layer shell, every other layer sliding at `window` (0 = no sliding layer), one 64-wide K/V head a layer
def private ring_shell(window : int64) : Model {
    var t = Model()
    t.config.n_layers = 4l
    t.config.n_heads = 1l
    t.config.n_kv_heads = 1l
    t.config.head_size = 64l
    t.config.dim = 64l
    t.config.sliding_window = window
    t.config.swa_pattern = 2l
    t.config.seq_len = 8192l   // past a Metal ring's window and slack: the sliding layers ring
    t.kv_row_prefix <- [0l, 64l, 128l, 192l]
    return <- t
}

def private ring_cases {
    var sliding <- ring_shell(512l)
    var flat <- ring_shell(0l)
    with_gpu_kv_ring(1) {
        mark("ring_on")
        kv_ring_announce(sliding.config, "probe home", "the probe's rows")
        mark("ring_off")
        set_gpu_kv_ring(0)
        kv_ring_announce(sliding.config, "probe home", "the probe's rows")
        mark("ring_none")
        set_gpu_kv_ring(1)
        kv_ring_announce(flat.config, "probe home", "the probe's rows")
        set_gpu_kv_ring(0)
        kv_ring_announce(flat.config, "probe home", "the probe's rows")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            mark("metal_ring_twice")
            set_gpu_kv_ring(1)
            kv_region_rings(sliding)
            kv_region_rings(sliding)
            mark("metal_ring_flat")
            set_gpu_kv_ring(0)
            kv_region_rings(sliding)
        }
    }
    delete flat
    delete sliding
}

def private embed_cases {
    var c = Config()
    with_gpu_resident_embed(0) {
        mark("embed_pinned_off")
        resident_emb_pin_say(c, true)
        mark("embed_pinned_off_no_seat")
        resident_emb_pin_say(c, false)
        mark("embed_pinned_off_hc")
        c.hyper_conn = true
        resident_emb_pin_say(c, true)
        c.hyper_conn = false
        mark("embed_on")
        set_gpu_resident_embed(1)
        resident_emb_pin_say(c, true)
        mark("embed_gather_lines")
        resident_emb_gather_say("the tied classifier's q8 plane")
        resident_emb_gather_say("the table's own Q4_1 plane")
        mark("embed_rows_line")
        resident_emb_rows_say("the table's own Q4_1 plane")
    }
}

def private metal_cases {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        mark("metal_gather_off")
        set_metal_batch_gather(false)
        mark("metal_gather_on")
        set_metal_batch_gather(true)
        mark("metal_g4_unfused")
        let prior = set_metal_moe_g4_unfused(true)
        mark("metal_g4_fused")
        set_metal_moe_g4_unfused(prior)
        //! a recurrent shell's state precision, read once a load: halves, then - a weights drop between - floats by name
        var dn = ring_shell(0l)
        dn.config.recr_mask = 2ul
        dn.config.ssm_dt_rank = 2l
        dn.dn_a_off = 0l
        dn.fblob <- [for (_i in range(4 * 2)); -0.5]
        let named_was = recurrent_state_named()
        mark("metal_dn_default")
        dn_state_half(dn)
        mark("metal_dn_f32")
        set_recurrent_state_("f32")
        bump_weights_epoch()
        dn_state_half(dn)
        dn_state_half(dn)
        set_recurrent_state_(named_was)
        bump_weights_epoch()
        delete dn
        mark("metal_fuse_restore")
        set_metal_decode_fuse(-1)
        mark("metal_fuse_off")
        set_metal_decode_fuse(0)
        set_metal_decode_fuse(0)
        mark("metal_fuse_on_off")
        set_metal_decode_fuse(1)
        set_metal_decode_fuse(0)
        set_metal_decode_fuse(-1)
    }
}

//! the assistant drafter's sidecar lookup in a program whose resolver is not registered (dasllama/dasllama_mtp_gemma
//! registers it, and the test child links that module for its other verbs): unregistered here first
def private sidecar_cases {
    let none : function<(model_path : string) : string>
    register_mtp_sidecar(none)
    mark("sidecar_no_resolver")
    let side = mtp_drafter_sidecar_("gemma-4-26B-A4B-it-Q4_K_M.gguf")
    to_log(LOG_INFO, "SIDECAR '{side}'\n")
}

//! the streamed prompt's levers: every one at its default says nothing; every one moved says its line once, and put back says nothing
def private stream_lever_cases {
    mark("stream_levers_default")
    stream_levers_say()
    mark("stream_levers_moved")
    set_gpu_hot_dma(0)
    set_gpu_dec_meet(1)
    set_rare_batched(0)
    set_moe_host_first(8l)
    set_pf_window_rows_pin(300l)
    stream_levers_say()
    mark("stream_levers_restored")
    set_gpu_hot_dma(-1)
    set_gpu_dec_meet(-1)
    set_rare_batched(-1)
    set_moe_host_first(-1l)
    set_pf_window_rows_pin(0l)
    stream_levers_say()
}

let private KNOB_PIECES_CAP = 128l   //! the far row's key pieces at most, as the CUDA driver hands `cuda_attn_knobs_say`

//! every knob line of `gpu` and `vk` over a model that has what each knob moves (`reach`), or has none of it
def private knob_lines(gpu : GpuTierEnv; vk : VulkanEnv; reach : bool) {
    let n = reach ? 1l : 0l
    rdec_tail_cut_say(gpu, reach)
    rdec_pf_device_rows_say(gpu, reach)
    if (reach) {
        rdec_pf_odd_first_say(gpu)
    }
    resident_snaps_say(gpu.gpu_dn_snaps, reach)
    vk_attn_knobs_say(vk, 3l * n, 2l * n, false)
    vk_fa_wide_say(vk, reach)
    cuda_attn_knobs_say(vk, 4l * n, 3l * n, 2l * n, KNOB_PIECES_CAP)
    cuda_moe_fp4_rows_say(vk, 5l * n)
    cuda_moe_gu_say(vk, 6l * n)
    dflash_tile_knob_say("vulkan", "DASLLAMA_VK_ATTN_TILE", vk.vk_attn_tile, reach)
    dflash_tile_knob_say("cuda", "DASLLAMA_CUDA_ATTN_TILE", vk.cuda_attn_tile, reach)
}

//! the discrete homes' kernel-form knobs and the checkpoint rows, read off knob structs the case builds - the child's own
//! environment plays no part: every knob at its default says nothing; moved, each says its line once on a model that has what
//! it moves and nothing on one that has not; the CUDA tile form off silences its far count and pieces; the Vulkan tile form
//! asked says so on a cm2 device alone
def private knob_cases {
    var gpu = GpuTierEnv()
    var vk = VulkanEnv()
    mark("knobs_default")
    knob_lines(gpu, vk, true)
    gpu.gpu_pf_tail_cut = false
    gpu.gpu_pf_odd_first = true
    gpu.gpu_pf_device_rows = -1l
    gpu.gpu_dn_snaps = 9l
    vk.vk_attn_tile = 0l
    vk.vk_attn_tile_far = 0l
    vk.vk_fa_wide = 0l
    vk.cuda_attn_tile_far = 64l
    vk.cuda_attn_tile_pieces = 200l
    vk.cuda_moe_fp4_rows = 4l
    vk.cuda_moe_gu = 0l
    vk.cuda_fa_wide = 0l
    mark("knobs_moved")
    knob_lines(gpu, vk, true)
    mark("knobs_moved_no_reach")
    knob_lines(gpu, vk, false)
    vk.cuda_attn_tile = 0l
    mark("knobs_cuda_tile_off")
    cuda_attn_knobs_say(vk, 4l, 3l, 0l, KNOB_PIECES_CAP)
    dflash_tile_knob_say("cuda", "DASLLAMA_CUDA_ATTN_TILE", vk.cuda_attn_tile, true)
    vk.vk_attn_tile = 1l
    mark("knobs_vk_tile_on_cm2")
    vk_attn_knobs_say(vk, 3l, 0l, true)
    mark("knobs_vk_tile_on_khr")
    vk_attn_knobs_say(vk, 3l, 0l, false)
}

def public child_override_announce() {
    ring_cases()
    embed_cases()
    sidecar_cases()
    stream_lever_cases()
    knob_cases()
    metal_cases()
    mark("end")
    print("ROOT_DONE\n")
}
