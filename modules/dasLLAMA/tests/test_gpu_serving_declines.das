// The Vulkan tier-gate cells (the ple f32 tile, the h128 twin, the
// subgroup pin, the prefill chunk cap) and the census cells (a
// kernel's count, the lens spec's seeded census) skip without the
// vulkan module; the subgroup pin cell also skips without a Vulkan
// device, and the chunk-cap cell when DASLLAMA_VK_CHUNK is set. The undriven-load cell skips where the run arms a GPU
// home (DASLLAMA_GPU).
options gen2
options stack = 524288   // three Model shells live in one cell's frame - the default test stack overflows on them
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_common
require dasllama/dasllama_gguf   // set_nextn_head_, NEXTN_OFF_ASK: the NextN head ask the refusals name
require _override_probes   // decode_declines: the fake override's step
require _model_form   // own_load: the CPU-image cell loads a shell image of its own
require _metal_blob_twin   // metal_home_seat, restore_metal_home: the Metal home a Metal-mode cell puts back
require dasllama/dasllama_lever   // with_put_back: the Metal home put back however a Metal-mode cell leaves
require dasllama/dasllama_sampling
require dasllama/dasllama_gpu_resident
require dasllama/dasllama_blocks   // rm_dev_serves - the formats the host reads a host layer's experts in, device layout
require dasllama/dasllama_kqformat   // KqFmt - every member walked against rm_dev_serves
require dasllama/dasllama_gpu_tier   // install_moe_gpu_resident_bias - the bias seat a served qwen2 needs
require dasllama/dasllama_env   // set_pf_window_rows_pin - the ring cells' 512-row window
require ?vulkan dasllama/dasllama_vulkan_decode   // rd_routed_slots_fit - the N-row command's slot cap, where the module exists
require ?vulkan dasllama/dasllama_vulkan_prefill  // ple_proj_gemv_why - the window projection's tile gate, where the module exists
require dasllama/dasllama_gpu_kernels_common  // gk_half_pairs, ple_proj_hw - the halfword projections' stamp picks on every home; the DFlash2 top-k's slice arithmetic
require dasllama/dasllama_gpu_kernels_discrete   // fa_dec_groups, fa_dec_pieces - the decode tile's dispatch arithmetic on both discrete homes
require dasllama/dasllama_gpu_rail   // kernel_skip_parse, kernel_skip_hit: the pricing rail's skip list
require dasllama/dasllama_gpu_knee   // vk_alt_gemv_by_vendor - the load-ahead GEMV's device rule
require ?vulkan dasllama/dasllama_vulkan_classes
require ?vulkan dasllama/dasllama_vulkan_common   // GpuState / g_gpu - the device shell ple_proj_gemv_why reads, where the module exists
require ?vulkan vulkan/vulkan_boost   // subgroup_properties / compute_subgroup_size_pinnable - the pin cell's own reading of the device
require ?vulkan dasllama/dasllama_vulkan_tower   // vulkan_tower_front_route - the fronts' route asked before any device is up, where the module exists
require ?cuda dasllama/dasllama_cuda_common   // cud_draft_rows: the draft cut of that home
require dasllama/dasllama_metal_shapes   // moe_metal_ok - the Metal routed block's admission, portable
require ?das_metal dasllama/dasllama_metal_common   // decline - the required-mode panic, where the module exists
require ?das_metal dasllama/dasllama_metal_decode   // the metal decode override `set_metal_mode` selects
require ?das_metal dasllama/dasllama_metal_prefill   // the metal prefill override beside it
require dasllama/dasllama_math   // kernel_backend_seat / restore_kernel_backend - the backend pin the metal mode sets, put back
require dasllama/dasllama_image   // save_model_image / load_model_image / image_identity - the trimmed lane's map under the ring pin
require dasllama/dasllama_arch_llama   // the arch the trimmed lane's shell names, registered for its map
require dasllama/dasllama_ple   // ple_check_table, ple_gather_row: the per-layer embedding table's host reads on a trimmed lane
require daslib/fio
require daslib/rtti   // this_context().last_exception: a refused load's words
require daslib/defer   // defer() { reset_rows_f32() } - a rows pin never outlives its cell
require strings
require daslib/strings_boost
require daslib/enum_trait   // the format-set drift guard walks the whole KqFmt enum
require dasllama/dasllama_safetensors   // with_hf_snapshot: the head-off ask over an MLX snapshot's draft head
require _gguf_writer   // write_safetensors, half_bytes, write_tiny_gguf: the synthetic snapshot and gguf
require dasllama/dasllama_load   // load_gguf_streaming, FillJob: the plan-load whose model records the head ask

[unused_argument(rows)]
def private test_upload_bias(rows : array<float>) {}

[unused_argument(rows)]
def private test_upload_sinks(rows : array<float>) : bool => true

// The whole-model driver's decline reasons, decided from a Config or a synthetic Model shell
// (no weights on disk): every feature and layer shape the driver has no arm for is named in
// the text a user reads, and a shape it serves yields no text at all. The speculative round's seat
// ownership rides the same shells: a decode override's seats take a round only on a model its owner claims.

def private shell(n_layers : int64; recr_mask : uint64) : Model {
    var m = Model()
    m.config.n_layers = n_layers
    m.config.recr_mask = recr_mask
    m.config.hidden_dim = 64l
    m.config.head_size = 32l
    m.config.n_heads = 2l
    m.config.n_kv_heads = 1l
    m.kv_src <- [for (l in range64(n_layers)); l]
    m.wq_offs |> resize(n_layers)
    m.wk_offs |> resize(n_layers)
    m.wv_offs |> resize(n_layers)
    return <- m
}

[test(description = "`resident_unserved_features` returns empty for a plain or qwen35-shaped Config and names each unserved attention feature, the sinks and the qkv bias only while their seat is uninstalled")]
def test_resident_unserved_features(t : T?) {
    t |> run("a plain dense config has no unserved feature") @(t : T?) {
        let c = Config()
        t |> equal(resident_unserved_features(c), "")
    }
    t |> run("the qwen35 shape is served whole (nextn block, gated q, partial rope over qk-norm); without qk-norm the two attention arms are named") @(t : T?) {
        var c = Config()
        c.q_gated = true
        c.qk_norm = true
        c.n_layer_nextn = 1l
        c.head_size = 256l
        c.rope_dim = 64l
        t |> equal(resident_unserved_features(c), "")
        c.qk_norm = false
        let s = resident_unserved_features(c)
        t |> success(contains(s, "gated attention without qk-norm"), "gated attention named: {s}")
        t |> success(contains(s, "partial rotary (64 of 256) without qk-norm"), "partial rotary named with its widths: {s}")
        t |> equal(length(split(s, ", ")), 2)
    }
    t |> run("one feature alone is one name, no separator") @(t : T?) {
        var c = Config()
        c.q_gated = true
        t |> equal(resident_unserved_features(c), "gated attention without qk-norm")
    }
    t |> run("the attention sinks are named only while no sink seat is installed; a seat serves them at head size 64 alone, and the output bias is served") @(t : T?) {
        var c = Config()
        c.attn_sinks = true
        c.head_size = 64l
        let saved_seat = g_rdec_upload_sinks
        let saved_installed = g_rdec_sinks_installed
        g_rdec_sinks_installed = false
        t |> equal(resident_unserved_features(c), "attention sinks")
        install_moe_gpu_resident_sinks(@@test_upload_sinks)
        t |> equal(resident_unserved_features(c), "", "gpt-oss's sinks are served with the seat installed")
        c.attn_out_bias = true
        t |> equal(resident_unserved_features(c), "", "the attention output bias rides the norms plane into the residual step")
        c.head_size = 128l
        t |> equal(resident_unserved_features(c), "attention sinks at head size 128 (the sink stamps serve 64)")
        g_rdec_upload_sinks = saved_seat
        g_rdec_sinks_installed = saved_installed
    }
    t |> run("the q/k/v projection bias is named only while no bias seat is installed; a seat serves the qwen2 shape") @(t : T?) {
        var c = Config()
        c.attn_qkv_bias = true
        c.rope_neox = true
        let saved_seat = g_rdec_upload_bias
        let saved_installed = g_rdec_bias_installed
        g_rdec_bias_installed = false
        t |> equal(resident_unserved_features(c), "attention qkv bias")
        install_moe_gpu_resident_bias(@@test_upload_bias)
        t |> equal(resident_unserved_features(c), "")
        g_rdec_upload_bias = saved_seat
        g_rdec_bias_installed = saved_installed
    }
}

//! a three-layer shell whose layer 1 is recurrent with every deltanet plane at offset 0, its qkv/z/out planes Q4_K
def private dn_shell() : Model {
    var m <- shell(3l, 2ul)
    m.config.ssm_d_inner = 256l
    m.dnqkv_offs <- [-1l, 0l, -1l]
    m.dngate_offs <- [-1l, 0l, -1l]
    m.dnout_offs <- [-1l, 0l, -1l]
    m.dnbeta_offs <- [-1l, 0l, -1l]
    m.dnalpha_offs <- [-1l, 0l, -1l]
    m.dnqkv_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
    m.dngate_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
    m.dnout_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
    m.dnbeta_fmt <- [KqFmt.q8, KqFmt.q8, KqFmt.q8]
    m.dnalpha_fmt <- [KqFmt.q8, KqFmt.q8, KqFmt.q8]
    return <- m
}

//! `dn_shell` with two value heads a layer, its `a` rows held on the host and every one negative
def private dn_state_shell() : Model {
    var m <- dn_shell()
    m.config.ssm_dt_rank = 2l
    m.dn_a_off = 0l
    m.fblob <- [for (_i in range(3 * 2)); -0.5]
    return <- m
}

[test(description = "On a deltanet shell the whole-model driver accepts q8, K-quant and per-32 recurrent planes (q20 and q10 among them) by tag and names an mx4 plane")]
def test_dn_plane_format_declines(t : T?) {
    t |> run("the whole-model driver reads q8, superblock and per-32 beta/alpha planes by tag and names an mx4 one") @(t : T?) {
        var m <- dn_shell()
        t |> success(!contains(resident_layer_decline(m, 1l), "beta/alpha planes carry"), "q8 beta/alpha planes draw no format decline")
        m.dnbeta_fmt[1] = KqFmt.iq4xs
        m.dnalpha_fmt[1] = KqFmt.k4
        let sk = resident_layer_decline(m, 1l)
        t |> success(!contains(sk, "beta/alpha planes carry"), "K-quant beta/alpha planes draw no format decline - the resident GEMVs and tiles read them by tag: '{sk}'")
        for (f in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032, KqFmt.q20, KqFmt.q10]) {
            m.dnbeta_fmt[1] = f
            m.dnalpha_fmt[1] = f
            let sp = resident_layer_decline(m, 1l)
            t |> success(!contains(sp, "beta/alpha planes carry"), "{f} beta/alpha planes draw no format decline - the per-32 GEMVs and tiles read them: '{sp}'")
        }
        m.dnbeta_fmt[1] = KqFmt.mx4
        t |> success(contains(resident_layer_decline(m, 1l), "layer 1's beta/alpha planes carry a format"), "an mx4 beta plane is named: no resident GEMV or tile reads it (the control)")
        delete m
    }
}

[test(description = "On a routed shell whose K-quant planes the CPU backend left in disk order, the whole-model driver draws no format decline on k4 planes of a shared expert or of a dense shared expert, names an mx4 one by layer and format, and names a gate and up pair of two activation-quant forms")]
def test_shexp_plane_format_needs_no_cpu_repack(t : T?) {
    t |> run("the device reads the mint's gather, so a disk-order K-quant shared expert draws no format decline") @(t : T?) {
        if (!rdec_moe_ok(int(KqFmt.k4), int(KqFmt.k4), int(KqFmt.k4))) {
            t |> skip("no home here serves k4 expert stacks, and a layer's stack decline comes before its shared expert's")
            return
        }
        var m <- shexp_shell(KqFmt.k4)
        t |> success(!m.kq_repacked, "the shell's K-quant planes are in disk order")
        let sk = resident_layer_decline(m, 1l)
        t |> success(!contains(sk, "shared expert carries a format"), "k4 shared-expert planes in disk order draw no format decline: '{sk}'")
        m.wsh3_fmt[1] = KqFmt.mx4
        t |> success(contains(resident_layer_decline(m, 1l), "layer 1's shared expert carries a format (k4/mx4/k4)"),
            "an mx4 up plane is named by layer and format: no resident GEMV reads it (the control)")
        m.wsh3_fmt[1] = KqFmt.q8
        t |> success(contains(resident_layer_decline(m, 1l), "gate and up planes mix activation-quant forms (k4/q8)"),
            "a q8 up plane beside a k4 gate is named by format: one feed serves both")
        delete m
    }
    t |> run("a disk-order K-quant dense shared expert draws no format decline either") @(t : T?) {
        if (!rdec_moe_ok(int(KqFmt.k4), int(KqFmt.k4), int(KqFmt.k4))) {
            t |> skip("no home here serves k4 expert stacks, and a layer's stack decline comes before its shared expert's")
            return
        }
        var m <- moe_shell(KqFmt.k4)
        m.config.moe_dense_shexp = true
        m.w1_offs <- [0l, 0l]
        m.w2_offs <- [0l, 0l]
        m.w3_offs <- [0l, 0l]
        m.w1_fmt <- [KqFmt.k4, KqFmt.k4]
        m.w2_fmt <- [KqFmt.k4, KqFmt.k4]
        m.w3_fmt <- [KqFmt.k4, KqFmt.k4]
        let dk = resident_layer_decline(m, 1l)
        t |> success(!contains(dk, "dense shared expert carries a format"), "k4 dense shared-expert planes in disk order draw no format decline: '{dk}'")
        m.w3_fmt[1] = KqFmt.mx4
        t |> success(contains(resident_layer_decline(m, 1l), "layer 1's dense shared expert carries a format (k4/mx4/k4)"),
            "an mx4 up plane is named by layer and format (the control)")
        delete m
    }
}

[test(description = "The recurrent state's precision, decided a load on a hybrid shell: `auto` keeps halves on a home that serves them while every recurrent head's `a` is negative, and floats - with no decline - on a home that keeps floats, under a positive `a`, and over `a` rows the host does not hold; `f32` keeps floats on a home that serves halves; `f16` keeps halves where they serve, and `resident_recurrent_state_decline` names the home that keeps floats alone and the layer and head of a positive `a`, ignoring a positive value in an attention layer's row; a model with no recurrent layer keeps no state and draws no decline")]
def test_recurrent_state_decline(t : T?) {
    var m <- dn_state_shell()
    var dense <- shell(3l, 0ul)
    let named_was = recurrent_state_named()
    let served_was = rdec_dn_state_f16_served()
    with_put_back($ {
        set_recurrent_state_(named_was)
        install_rdec_dn_state_f16(served_was)
    }) {
        set_recurrent_state_("auto")
        install_rdec_dn_state_f16(false)
        t |> success(!resident_dn_state_f16(m) && empty(resident_recurrent_state_decline(m)), "auto on a home that keeps floats: floats, no decline")
        install_rdec_dn_state_f16(true)
        t |> success(resident_dn_state_f16(m) && empty(resident_recurrent_state_decline(m)), "auto on a home that serves halves, every `a` negative: halves")
        t |> success(!resident_dn_state_f16(dense), "a model with no recurrent layer keeps no state")
        m.fblob[1 * 2 + 1] = 0.25
        t |> success(!resident_dn_state_f16(m) && empty(resident_recurrent_state_decline(m)), "auto under a positive `a`: floats, no decline")
        m.fblob[1 * 2 + 1] = -0.5
        m.dn_a_off = 2l
        t |> success(!resident_dn_state_f16(m) && empty(resident_recurrent_state_decline(m)), "auto over `a` rows that end past the host's plane: floats, no decline")
        m.dn_a_off = 0l
        set_recurrent_state_("f32")
        t |> success(!resident_dn_state_f16(m) && empty(resident_recurrent_state_decline(m)), "f32 on a home that serves halves: floats, no decline")
        set_recurrent_state_("f16")
        t |> success(resident_dn_state_f16(m) && empty(resident_recurrent_state_decline(m)), "f16 on a home that serves halves, every `a` negative: halves")
        m.fblob[1 * 2 + 1] = 0.25
        let grows = resident_recurrent_state_decline(m)
        t |> success(contains(grows, "layer 1's head 1") && contains(grows, "decays past 1"), "f16 under a positive `a`: the decline names the layer and the head: '{grows}'")
        m.fblob[1 * 2 + 1] = -0.5
        m.fblob[0] = 0.25
        t |> equal(resident_recurrent_state_decline(m), "", "control: a positive value in an attention layer's row of the plane moves nothing")
        install_rdec_dn_state_f16(false)
        let unserved = resident_recurrent_state_decline(m)
        t |> success(contains(unserved, "recurrent_state f16") && contains(unserved, "f32 alone"), "f16 on a home that keeps floats: the decline names the setting and the home's precision: '{unserved}'")
        t |> equal(resident_recurrent_state_decline(dense), "", "a model with no recurrent layer has no state to keep: no decline on that home")
    }
    delete dense
    delete m
}

[test(description = "With no discrete GPU home asked for, `f16` by name over a hybrid shell is declined where the CPU serves, the decline naming the setting and the homes that serve halves, draws none under the Metal home while every recurrent head's `a` is negative, and under a positive `a` is declined there by layer and head; `auto`, `f32` and a model with no recurrent layer draw no decline on either")]
def test_recurrent_state_with_no_discrete_home(t : T?) {
    var m <- dn_state_shell()
    var dense <- shell(3l, 0ul)
    let named_was = recurrent_state_named()
    with_put_back($ {
        set_recurrent_state_(named_was)
    }) {
        for (word in ["auto", "f32"]) {
            set_recurrent_state_(word)
            t |> success(empty(undriven_recurrent_state_decline(m, false)) && empty(undriven_recurrent_state_decline(m, true)), "{word}: no decline, the CPU serving or the Metal home")
        }
        set_recurrent_state_("f16")
        let cpu = undriven_recurrent_state_decline(m, false)
        t |> success(contains(cpu, "recurrent_state f16") && contains(cpu, "CUDA and Metal homes"), "f16 where the CPU serves: the decline names the setting and the homes that serve halves: '{cpu}'")
        t |> equal(undriven_recurrent_state_decline(m, true), "", "f16 under the Metal home, every `a` negative: no decline")
        m.fblob[1 * 2 + 1] = 0.25
        let grows = undriven_recurrent_state_decline(m, true)
        t |> success(contains(grows, "layer 1's head 1") && contains(grows, "decays past 1"), "f16 under the Metal home and a positive `a`: the decline names the layer and the head: '{grows}'")
        m.fblob[1 * 2 + 1] = -0.5
        m.fblob[0] = 0.25
        t |> equal(undriven_recurrent_state_decline(m, true), "", "control: a positive value in an attention layer's row of the plane moves nothing")
        t |> success(empty(undriven_recurrent_state_decline(dense, false)) && empty(undriven_recurrent_state_decline(dense, true)), "a model with no recurrent layer has no state to keep: no decline")
    }
    delete dense
    delete m
}

[test(description = "A hybrid shell's load with no GPU home asked for fails under `f16` by name, its panic naming the setting and that the load fails, and passes under `auto`")]
def test_recurrent_state_fails_the_undriven_load(t : T?) {
    if (g_env_gpu.gpu ?? false) {
        t |> skip("the run arms a GPU home (DASLLAMA_GPU): the load this cell fails is the one the CPU serves")
        return
    }
    var m <- dn_state_shell()
    let named_was = recurrent_state_named()
    with_put_back($ {
        set_recurrent_state_(named_was)
    }) {
        with_metal_mode(MetalMode.off) {
            set_recurrent_state_("f16")
            let why = panic_text() $ {
                moe_gpu_upload_resident(m)
            }
            t |> success(contains(why, "recurrent_state f16") && contains(why, "the load fails"), "f16 where the CPU serves: the load panics naming the setting: '{why}'")
            set_recurrent_state_("auto")
            let none = panic_text() $ {
                moe_gpu_upload_resident(m)
            }
            t |> equal(none, "", "control: under auto the same shell's load passes")
        }
    }
    delete m
}

[test(description = "`dn_state_f32_why` names why a hybrid shell's state stays f32 on a home that serves halves - `f32` asked by name with the home's word, the layer and head whose `a` is positive, or under `auto` the `a` rows the host does not hold - and is empty where the state keeps halves and on a model with no recurrent layer; on a home that serves halves `dn_state_f16_for` is true exactly where it is empty on a hybrid shell, and false on a home that serves none")]
def test_recurrent_state_f32_line(t : T?) {
    var m <- dn_state_shell()
    var dense <- shell(3l, 0ul)
    let named_was = recurrent_state_named()
    with_put_back($ {
        set_recurrent_state_(named_was)
    }) {
        set_recurrent_state_("auto")
        t |> success(empty(dn_state_f32_why(m, "Metal")) && dn_state_f16_for(m, true), "auto, every `a` negative: halves, no line")
        m.fblob[1 * 2 + 1] = 0.25
        let grows = dn_state_f32_why(m, "Metal")
        t |> success(contains(grows, "layer 1's head 1") && contains(grows, "recurrent_state auto") && !dn_state_f16_for(m, true), "auto under a positive `a`: floats, the line names the layer and the head: '{grows}'")
        set_recurrent_state_("f16")
        t |> success(contains(dn_state_f32_why(m, "Metal"), "layer 1's head 1") && !dn_state_f16_for(m, true), "f16 under a positive `a`: the same head, and no halves - the load's decline fails it")
        m.fblob[1 * 2 + 1] = -0.5
        t |> success(empty(dn_state_f32_why(m, "Metal")) && dn_state_f16_for(m, true), "f16, every `a` negative: halves, no line")
        m.dn_a_off = 2l
        t |> success(empty(dn_state_f32_why(m, "Metal")) && dn_state_f16_for(m, true), "f16 over `a` rows the host does not hold: halves by name")
        set_recurrent_state_("auto")
        let unheld = dn_state_f32_why(m, "Metal")
        t |> success(contains(unheld, "`a` rows are not on the host") && !dn_state_f16_for(m, true), "auto over `a` rows the host does not hold: floats, and the line says why: '{unheld}'")
        m.dn_a_off = 0l
        set_recurrent_state_("f32")
        let asked = dn_state_f32_why(m, "Metal")
        t |> success(contains(asked, "`f32` is asked") && contains(asked, "the Metal home") && !dn_state_f16_for(m, true), "f32 by name: floats, the line names the setting and the home: '{asked}'")
        set_recurrent_state_("auto")
        t |> success(!dn_state_f16_for(m, false), "a home whose kernels serve no halves keeps floats whatever is asked")
        t |> success(empty(dn_state_f32_why(dense, "Metal")) && !dn_state_f16_for(dense, true), "a model with no recurrent layer: no state, no line")
    }
    delete dense
    delete m
}

[test(description = "`resident_decline_reason` declines a hybrid shell that passes its earlier checks with the recurrent state's own text - `f16` asked on a home that serves halves, under a head whose `a` is positive - and names no precision for the same shell under `auto`")]
def test_recurrent_state_declines_the_driver(t : T?) {
    var m <- dn_state_shell()
    m.quant = QuantMode.q8
    m.fblob[1 * 2 + 1] = 0.25
    let named_was = recurrent_state_named()
    let served_was = rdec_dn_state_f16_served()
    let installed_was = g_rdec_installed
    let override_was = active_prefill_override()
    with_put_back($ {
        set_recurrent_state_(named_was)
        install_rdec_dn_state_f16(served_was)
        g_rdec_installed = installed_was
        select_prefill_override(override_was)
    }) {
        g_rdec_installed = true
        select_prefill_override("")
        install_rdec_dn_state_f16(true)
        set_recurrent_state_("f16")
        let state_why = resident_recurrent_state_decline(m)
        t |> success(contains(state_why, "layer 1's head 1"), "f16 under a positive `a` has its decline: '{state_why}'")
        t |> equal(resident_decline_reason(m), state_why, "the whole-model driver declines the shell with that text")
        set_recurrent_state_("auto")
        let auto_why = resident_decline_reason(m)
        t |> success(!contains(auto_why, "recurrent_state"), "control: under auto the same shell draws no precision decline: '{auto_why}'")
    }
    delete m
}

[test(description = "A hybrid shell's checkpoint rows and its chain snapshot charge a recurrent state element two bytes where the load keeps halves and four where it keeps floats, a checkpoint row's conv ring staying floats under both")]
def test_recurrent_state_byte_charges(t : T?) {
    var m <- dn_state_shell()
    m.config.ssm_d_state = 16l
    m.config.ssm_n_group = 2l
    m.config.ssm_d_conv = 4l
    let state_elems = m.config.ssm_dt_rank * m.config.ssm_d_state * m.config.ssm_d_state   // the shell's one recurrent layer
    let ring_bytes = 2l * dn_conv_dim(m.config) * (m.config.ssm_d_conv - 1l) * 4l
    let rows = gpu_resident_regions_want() * int64(rdec_dn_snaps())
    let named_was = recurrent_state_named()
    let served_was = rdec_dn_state_f16_served()
    let snaps_was = g_rdec_dn_snaps_installed
    let charged_was = rdec_chain_charged()
    with_put_back($ {
        set_recurrent_state_(named_was)
        install_rdec_dn_state_f16(served_was)
        g_rdec_dn_snaps_installed = snaps_was
        set_rdec_chain_charged(charged_was)
    }) {
        install_rdec_dn_state_f16(true)
        g_rdec_dn_snaps_installed = true
        set_rdec_chain_charged(true)
        set_recurrent_state_("f16")
        t |> equal(rdec_dn_snap_bytes(m), rows * (state_elems * 2l + ring_bytes), "halves: a checkpoint row's state at two bytes an element, its ring at four")
        t |> equal(rdec_chain_snap_bytes(m), state_elems * 2l, "halves: the chain's snapshot at two bytes an element")
        set_recurrent_state_("f32")
        t |> equal(rdec_dn_snap_bytes(m), rows * (state_elems * 4l + ring_bytes), "control: floats, the state part twice the halves', the ring as it was")
        t |> equal(rdec_chain_snap_bytes(m), state_elems * 4l, "control: floats, the chain's snapshot twice the halves'")
    }
    delete m
}

//! the tied classifier on a table no device plane carries: an fp32 table (no q8 plane, no K-quant plane) is named, where the
//! resident plan would seat a q8 plane at an offset that holds no bytes; a q8, a K-quant and an untied table pass
[test(description = "`resident_cls_decline` names a tied classifier over a float token table with no classifier plane, and passes a model with no output layer, a tied q8 table, a tied K-quant table and an untied classifier")]
def test_resident_cls_decline(t : T?) {
    t |> run("the tied classifier of a token table with no q8 or K-quant plane declines the whole-model driver by name") @(t : T?) {
        var m = Model()
        m.config.shared_weights = true
        t |> success(contains(resident_cls_decline(m), "tied classifier"), "a tied table with no classifier plane is named")
        m.wcls_off = -1l
        t |> equal(resident_cls_decline(m), "", "a model that loads no output layer (an embedding model) has no classifier to seat")
        m.wcls_off = 0l
        m.cls_q8 = true
        t |> equal(resident_cls_decline(m), "", "a tied q8 table's plane serves (the control)")
        m.cls_q8 = false
        m.kquant_native = true
        m.emb_fmt = KqFmt.k6
        t |> equal(resident_cls_decline(m), "", "a tied K-quant table's plane serves")
        m.emb_fmt = KqFmt.q8
        m.config.shared_weights = false
        t |> equal(resident_cls_decline(m), "", "an untied classifier carries its own plane")
        delete m
    }
}

[test(description = "`resident_layer_decline` names by layer a recurrent layer without deltanet planes, an untileable out plane, an upward K/V donor, missing planes, off-shape heads and missing expert planes, while serving the shapes the kernels cover")]
def test_resident_layer_decline(t : T?) {
    t |> run("a recurrent layer without deltanet planes is named by number; the attention layers around it pass") @(t : T?) {
        var m <- shell(3l, 2ul)
        t |> equal(resident_layer_decline(m, 0l), "")
        t |> success(contains(resident_layer_decline(m, 1l), "layer 1 lacks a deltanet plane"), "layer 1 named")
        t |> equal(resident_layer_decline(m, 2l), "")
        m.dnqkv_offs <- [-1l, 0l, -1l]
        m.dngate_offs <- [-1l, 0l, -1l]
        m.dnout_offs <- [-1l, 0l, -1l]
        m.dnbeta_offs <- [-1l, 0l, -1l]
        m.dnalpha_offs <- [-1l, 0l, -1l]
        // a K-quant qkv/z pair (same activation class) is served by the resident GEMVs, so the
        // format is no decline - the reason, if any, is downstream (the seat install, the FFN width)
        m.dnqkv_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
        m.dngate_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
        m.dnout_fmt <- [KqFmt.q8, KqFmt.q8, KqFmt.q8]
        let sq = resident_layer_decline(m, 1l)
        t |> success(!contains(sq, "kq-tagged") && !contains(sq, "do not serve"), "a K-quant qkv/z pair is no format decline: '{sq}'")
        m.dnout_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
        let so = resident_layer_decline(m, 1l)
        t |> success(!contains(so, "out plane"), "a K-quant out plane is no format decline: '{so}'")
        //! an inner width off the format's block leaves the out plane untileable - the decline names it
        m.config.ssm_d_inner = 100l
        t |> success(contains(resident_layer_decline(m, 1l), "layer 1's deltanet out plane carries a format"), "an untileable out plane is named")
        delete m
    }
    t |> run("shared K/V, a missing plane and a head size off the kernels' shape each name the layer; a differing FFN width or a sliding window is served") @(t : T?) {
        var m <- shell(3l, 0ul)
        m.kv_src[2] = 1l
        t |> equal(resident_layer_decline(m, 2l), "", "a layer sharing the K/V of a layer below it is served (Q only, the donor's rows)")
        m.kv_src[1] = 2l
        t |> success(contains(resident_layer_decline(m, 1l), "layer 1 shares layer 2's K/V, a layer above it"), "a donor above the sharing layer is named")
        m.kv_src[1] = 1l
        m.kv_src[2] = 2l
        m.wq_offs[0] = -1l
        t |> success(contains(resident_layer_decline(m, 0l), "layer 0 lacks a q/k plane"), "missing plane named")
        m.wq_offs[0] = 0l
        m.wv_offs[0] = -1l
        t |> success(contains(resident_layer_decline(m, 0l), "layer 0 lacks a v plane"), "a missing v plane is named where the layer is not V-from-K")
        m.config.v_from_k_mask = 1ul
        t |> equal(resident_layer_decline(m, 0l), "", "a V-from-K layer needs no v plane: V is its k row at its own rms")
        m.ffn_w <- [64l, 96l, 64l]
        t |> equal(resident_layer_decline(m, 1l), "", "a layer's own dense FFN width is its registration's, not a decline")
        m.config.sliding_window = 128l
        m.config.swa_pattern = 2l
        t |> equal(resident_layer_decline(m, 1l), "", "a sliding layer is served (its window rides the attention push)")
        m.config.head_size = 512l
        t |> equal(resident_layer_decline(m, 1l), "", "a 512 head is served (two elements a thread)")
        m.config.head_size = 544l
        t |> success(contains(resident_layer_decline(m, 1l), "layer 1 head size 544"), "a head past the kernels' 512 is named by layer")
        m.config.head_size = 40l
        t |> success(contains(resident_layer_decline(m, 1l), "layer 1 head size 40"), "a head off the 32-multiple is named by layer")
        delete m
    }
    t |> run("a MoE layer's dense width is its shared expert's; a layer past the dense lead without expert planes is named") @(t : T?) {
        var m <- shell(3l, 0ul)
        m.config.n_expert = 8l
        m.config.n_expert_used = 2l
        m.config.n_ff_exp = 256l
        m.config.n_ff_shexp = 512l
        m.config.n_layer_dense_lead = 1l
        t |> success(!layer_is_moe(m, 1l), "no expert offsets at all: no layer routes")
        m.we1_offs <- [-1l, 0l, 0l]
        m.we3_offs <- [-1l, 0l, 0l]
        m.we2_offs <- [-1l, 0l, -1l]
        t |> success(!layer_is_moe(m, 0l) && layer_is_moe(m, 1l) && !layer_is_moe(m, 2l), "a layer routes only past the dense lead with all three expert planes")
        t |> equal(resident_dense_width(m, 0l), 64l, "the dense-lead layer's width is its FFN's")
        t |> equal(resident_dense_width(m, 1l), 512l, "an MoE layer's width is the shared expert's")
        t |> success(contains(resident_layer_decline(m, 2l), "layer 2 lacks an expert plane"), "a layer past the dense lead without its expert planes is named")
        t |> equal(resident_layer_decline(m, 0l), "", "the dense-lead layer's own width is its registration's, whatever the shared expert's")
        delete m
    }
}

[test(description = "For MoE configs `resident_unserved_features` serves softmax routers, router bias, 512 experts at ten picks and gpt-oss's stacks, and names the sigmoid router, selection bias and counts past the select's reach")]
def test_resident_unserved_moe_features(t : T?) {
    t |> run("the routed block's reach: a softmax router with plain expert stacks is served, every other router shape is named") @(t : T?) {
        var c = Config()
        c.n_expert = 60l
        c.n_expert_used = 4l
        t |> equal(resident_unserved_features(c), "", "a plain softmax MoE names nothing")
        c.moe_gate = MoeGate.sigmoid
        t |> equal(resident_unserved_features(c), "a sigmoid router", "the router shape the kernels do not serve is named by its form")
        c.moe_gate = MoeGate.softmax_weight
        t |> equal(resident_unserved_features(c), "", "gpt-oss's softmax over the picks is served (the renormalized select is the same weights)")
        c.moe_gate = MoeGate.softmax
        c.moe_router_bias = true
        c.moe_exp_probs = true
        let s = resident_unserved_features(c)
        t |> success(!contains(s, "router bias") && contains(s, "an expert selection bias"), "the router bias is served (the select adds it), the expert selection bias named: {s}")
        c.moe_router_bias = false
        c.moe_exp_probs = false
        c.n_expert = 512l
        c.n_expert_used = 10l
        t |> equal(resident_unserved_features(c), "", "512 experts at ten picks (Qwen3-Next, Qwen3.5-397B) are inside the select's reach: the driver admits them")
        c.n_expert = 513l
        c.n_expert_used = 70l
        let g = resident_unserved_features(c)
        t |> success(contains(g, "513 experts") && contains(g, "70 routed experts"), "the kernels' reach named with the counts, one expert past it the control: {g}")
        c.n_expert = 60l
        c.n_expert_used = 4l
        c.moe_exps_bias = true
        c.ffn_act = FfnAct.swiglu_oai
        c.layer_out_scale = true
        t |> equal(resident_unserved_features(c), "", "gpt-oss's biased expert stacks, its clamped swiglu and the layer output scale are all served")
        c.moe_exps_bias = false
        c.ffn_act = FfnAct.gelu
        c.moe_dense_shexp = true
        t |> equal(resident_unserved_features(c), rdec_moe_installed() ? "" : "dense shared expert",
            "gemma-4's parallel dense shared expert is served where a backend installed the MoE seats, named where none did (installed here: {rdec_moe_installed()})")
        var d = Config()
        d.moe_gate = MoeGate.sigmoid
        t |> equal(resident_unserved_features(d), "", "a dense model's router field is no feature")
        var p = Config()
        p.n_embd_per_layer = 256l
        t |> equal(resident_unserved_features(p), rdec_ple_installed() ? "" : "per-layer embeddings",
            "the E-series per-layer embeddings are served where a backend installed the ple seats, named where none did (installed here: {rdec_ple_installed()})")
    }
}

// a routed shell the Metal admission accepts: dim and expert width on the 256 lattice, offsets
// on every plane's alignment, softmax router, silu experts, no shared expert
def private moe_shell(fmt : KqFmt) : Model {
    var m <- shell(2l, 0ul)
    m.config.dim = 256l
    m.config.moe = true
    m.config.n_expert = 8l
    m.config.n_expert_used = 2l
    m.config.n_ff_exp = 256l
    m.config.norm_topk_prob = true
    m.router_f16 = true
    m.we1_offs <- [0l, 0l]
    m.we2_offs <- [0l, 0l]
    m.we3_offs <- [0l, 0l]
    m.we1_fmt <- [fmt, fmt]
    m.we2_fmt <- [fmt, fmt]
    m.we3_fmt <- [fmt, fmt]
    return <- m
}

//! `moe_shell` with a shared expert as wide as its routed ones, its three planes in `fmt`
def private shexp_shell(fmt : KqFmt) : Model {
    var m <- moe_shell(fmt)
    m.config.n_ff_shexp = 256l
    m.wshk1_offs <- [0l, 0l]
    m.wshk2_offs <- [0l, 0l]
    m.wshk3_offs <- [0l, 0l]
    m.wsh1_fmt <- [fmt, fmt]
    m.wsh2_fmt <- [fmt, fmt]
    m.wsh3_fmt <- [fmt, fmt]
    return <- m
}

//! the Metal prefill's one-row GEMV predicate (`kq_fmt_one_row_gemv`): q8 at any width, a served superblock format at a
//! whole-superblock width and not at a partial one, a per-32 plane at whole 32-blocks, and an mx4 plane at no width
[test(description = "`kq_fmt_one_row_gemv` admits q8 at any width, superblock formats at whole superblocks, per-32 formats at whole 32-blocks and Q4_0 via its repack, and rejects partial blocks and mx4")]
def test_kq_fmt_one_row_gemv(t : T?) {
    t |> run("the last-layer narrowing admits q8 at any width, a served superblock format at whole superblocks and a per-32 plane at whole blocks") @(t : T?) {
        t |> success(kq_fmt_one_row_gemv(KqFmt.q8, 100l), "q8 has a one-row GEMV at any width")
        t |> success(kq_fmt_one_row_gemv(KqFmt.k4, 8192l), "a served K-quant at whole superblocks")
        t |> success(!kq_fmt_one_row_gemv(KqFmt.k4, 8191l), "... and not at a partial superblock")
        t |> success(kq_fmt_one_row_gemv(KqFmt.iq3s4, 8192l), "the lut-form IQ3_S rides the iq4 family's form")
        t |> success(!kq_fmt_one_row_gemv(KqFmt.mx4, 8192l), "an mx4 plane has none")
        t |> success(kq_fmt_one_row_gemv(KqFmt.q51, 896l), "a per-32 Q5_1 plane has its GEMV at whole 32-blocks")
        t |> success(kq_fmt_one_row_gemv(KqFmt.iq4nl32, 896l), "... and the per-32 IQ4_NL plane")
        t |> success(kq_fmt_one_row_gemv(KqFmt.q4032, 896l), "... and the per-32 Q4_0 plane off the 256 lattice")
        t |> success(kq_fmt_one_row_gemv(KqFmt.q5032, 896l), "... and the per-32 Q5_0 plane")
        t |> success(!kq_fmt_one_row_gemv(KqFmt.q51, 900l), "... and not at a partial block")
        t |> success(kq_fmt_one_row_gemv(KqFmt.q40, 8192l), "Q4_0 repacks to whole superblocks, so it has the form")
    }
}

//! the Metal deltanet gates over every recurrent plane's tag: `dn_metal_ok` admits a plane with a one-row GEMV at its
//! width, `dn_ba_metal_window_ok` a beta/alpha plane with the expert-form GEMV the window's rows ride
[test(description = "`dn_metal_ok` and `dn_ba_metal_window_ok` admit q8, IQ4_XS, Q2_K, lut IQ3_S, per-32 and mlx recurrent planes by tag, and decline an mx4 beta or out plane and an out width off whole superblocks")]
def test_dn_metal_plane_formats(t : T?) {
    t |> run("the deltanet gates read each recurrent plane by its tag") @(t : T?) {
        var m <- shell(3l, 2ul)
        m.config.dim = 256l
        m.config.ssm_d_inner = 256l
        m.config.ssm_d_state = 128l
        m.config.ssm_d_conv = 4l
        t |> success(dn_metal_ok(m) && dn_ba_metal_window_ok(m), "untagged (q8) planes serve")
        m.dnqkv_fmt <- [KqFmt.q8, KqFmt.iq4xs, KqFmt.q8]
        m.dngate_fmt <- [KqFmt.q8, KqFmt.iq4xs, KqFmt.q8]
        m.dnout_fmt <- [KqFmt.q8, KqFmt.iq4xs, KqFmt.q8]
        m.dnbeta_fmt <- [KqFmt.q8, KqFmt.iq4xs, KqFmt.q8]
        m.dnalpha_fmt <- [KqFmt.q8, KqFmt.iq4xs, KqFmt.q8]
        t |> success(dn_metal_ok(m) && dn_ba_metal_window_ok(m), "IQ4_XS planes serve on both")
        m.dnbeta_fmt[1] = KqFmt.k2
        t |> success(dn_metal_ok(m), "a Q2_K beta plane has the one-row GEMV the step reads")
        t |> success(dn_ba_metal_window_ok(m), "... and the expert-form GEMV the window's rows read")
        m.dnbeta_fmt[1] = KqFmt.iq3s4
        t |> success(dn_metal_ok(m) && dn_ba_metal_window_ok(m), "a lut-form IQ3_S beta plane has both forms")
        for (f in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032, KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b]) {
            m.dnbeta_fmt[1] = f
            m.dnalpha_fmt[1] = f
            m.dnout_fmt[1] = f
            t |> success(dn_metal_ok(m) && dn_ba_metal_window_ok(m), "{f} beta/alpha/out planes have the per-32 GEMV and expert form")
        }
        m.dnalpha_fmt[1] = KqFmt.iq4xs
        m.dnout_fmt[1] = KqFmt.iq4xs
        m.dnbeta_fmt[1] = KqFmt.mx4
        t |> success(!dn_ba_metal_window_ok(m), "an mx4-tagged beta plane has no expert-form GEMV for the window's rows")
        m.dnbeta_fmt[1] = KqFmt.iq4xs
        m.dnout_fmt[1] = KqFmt.mx4
        t |> success(!dn_metal_ok(m), "an out plane in a format the Metal kernels lack declines")
        m.dnout_fmt[1] = KqFmt.iq4xs
        m.config.ssm_d_inner = 200l
        t |> success(!dn_metal_ok(m), "an out plane whose width is no whole superblock declines")
        delete m
    }
}

[test(description = "`discrete_unstamped_plane` passes k4 expert stacks and names, in exact text, an mlx4b routed down plane and an mlx8 shared-expert up plane the discrete homes stamp no kernel for")]
def test_discrete_unstamped_routed_planes(t : T?) {
    t |> run("the discrete homes' decline names a routed or shared-expert plane in a member they stamp no kernel for") @(t : T?) {
        var m <- moe_shell(KqFmt.k4)
        t |> equal(discrete_unstamped_plane(m), "", "k4 stacks are stamped (the control)")
        m.we2_fmt[1] = KqFmt.mlx4b
        t |> equal(discrete_unstamped_plane(m), "the expert stack down plane of layer 1 is mlx4b")
        m.we2_fmt[1] = KqFmt.k4
        m.wsh3_fmt <- [KqFmt.k4, KqFmt.mlx8]
        t |> equal(discrete_unstamped_plane(m), "the shared expert up plane of layer 1 is mlx8")
        delete m
    }
}

[test(description = "`moe_metal_ok` admits exactly the expert formats with Metal kernels, declining mx4 tags, mlx6b, repacked mx4 and NextN head stacks out of set, and a whole-`KqFmt` walk pins the kernel roster equal to `moe_site_ok`")]
def test_moe_metal_expert_formats(t : T?) {
    t |> run("the Metal routed block admits exactly the expert plane formats it has kernels for; every other format declines") @(t : T?) {
        for (f in [KqFmt.q8, KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032, KqFmt.k4, KqFmt.k5, KqFmt.k6, KqFmt.k3, KqFmt.k2, KqFmt.tq2, KqFmt.tq1, KqFmt.iq1s, KqFmt.iq1m, KqFmt.q40, KqFmt.nv4, KqFmt.iq4xs, KqFmt.iq4nl, KqFmt.iq3s, KqFmt.iq3xxs, KqFmt.iq2s, KqFmt.iq2xs, KqFmt.iq2xxs, KqFmt.iq3s4,
                   KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b, KqFmt.q20, KqFmt.q10]) {
            var m <- moe_shell(f)
            t |> success(moe_metal_ok(m), "{f} expert planes are served")
            delete m
        }
        var mx <- moe_shell(KqFmt.mx4)
        t |> success(!moe_metal_ok(mx), "an mx4 expert plane tag declines the routed block (the mx4 stacks key off `experts_mx4`)")
        delete mx
        var m6 <- moe_shell(KqFmt.mlx6b)
        t |> success(!moe_metal_ok(m6), "an mlx6b expert stack declines the routed block: the 6-bit member stamps no routed form")
        t |> success(!moe_site_ok(KqFmt.mlx6b, 0l, 64l), "... and moe_site_ok agrees")
        t |> success(moe_site_ok(KqFmt.q20, 512l, 64l) && !moe_site_ok(KqFmt.q20, 256l, 64l), "a q20 stack binds at a 512-element offset, not at 256")
        t |> success(moe_site_ok(KqFmt.q10, 1024l, 128l) && !moe_site_ok(KqFmt.q10, 512l, 128l) && !moe_site_ok(KqFmt.q10, 1024l, 64l),
            "a q10 stack binds at a 1024-element offset over whole 128-groups, not at 512 nor over a 64-element expert")
        delete m6
        var mixed <- moe_shell(KqFmt.k4)
        mixed.we2_fmt[1] = KqFmt.mx4
        t |> success(!moe_metal_ok(mixed), "one mx4-tagged down plane declines a q4_K model")
        mixed.we2_fmt[1] = KqFmt.iq3s4
        t |> success(moe_metal_ok(mixed), "a lut-form IQ3_S down plane beside q4_K stacks is served")
        delete mixed
    }
    t |> run("the native-MXFP4 stacks serve under the plain routed gate as under gpt-oss's; only the repacked planes decline") @(t : T?) {
        var m <- moe_shell(KqFmt.q8)
        m.experts_mx4 = true
        t |> success(moe_metal_ok(m), "mx4 stacks under a softmax / silu gate are served")
        m.mx4_repacked = true
        t |> success(!moe_metal_ok(m), "the CPU laneq repack has no GPU carry")
        delete m
        var g <- moe_shell(KqFmt.q8)
        g.config.moe_gate = MoeGate.softmax_weight
        t |> success(!moe_metal_ok(g), "gpt-oss's gate over q8 expert stacks has no biased Metal arm")
        delete g
    }
    t |> run("the NextN head's routed stacks are walked like a trunk layer's") @(t : T?) {
        var m <- moe_shell(KqFmt.k4)
        m.config.n_layer_nextn = 1l
        m.we1_offs |> push(0l)
        m.we2_offs |> push(0l)
        m.we3_offs |> push(0l)
        m.we1_fmt |> push(KqFmt.k4)
        m.we2_fmt |> push(KqFmt.k4)
        m.we3_fmt |> push(KqFmt.k4)
        t |> success(moe_metal_ok(m), "a head stack in a served format is admitted")
        m.we2_fmt[2] = KqFmt.mx4
        t |> success(!moe_metal_ok(m), "a head down stack the routed kernels lack declines the routed block")
        delete m
    }
    t |> run("the resident driver names a biased expert stack feeding a K-quant down plane by layer; a per-32 down plane draws no such decline") @(t : T?) {
        var kb <- moe_shell(KqFmt.k6)
        kb.config.moe_exps_bias = true
        t |> success(contains(resident_layer_decline(kb, 0l), "layer 0's biased expert stacks feed a K-quant down plane"), "the biased K-quant down is named")
        delete kb
        var qb <- moe_shell(KqFmt.q8)
        qb.config.moe_exps_bias = true
        t |> success(!contains(resident_layer_decline(qb, 0l), "biased expert stacks"), "a biased stack over a Q8_0 down plane draws no bias decline")
        delete qb
    }
    t |> run("the kernel roster and the site-alignment gate name ONE format set - every KqFmt reads the same on both") @(t : T?) {
        // No format the site gate admits is refused by the roster: the two lists are identical,
        // so a roster that answered true for everything is caught only by walking the WHOLE enum -
        // mx4 is the member that must read false on both. A format added to one
        // list and not the other reds here.
        for (f in type<KqFmt>) {
            t |> equal(moe_fmt_metal_served(f), moe_site_ok(f, 0l, 512l), "{f}: the roster and the site gate agree")
        }
    }
}

[test(description = "The Metal routed block admits 256 and 512 experts and declines 513 on an otherwise unchanged shell, so the select stamps' ladder alone caps the expert count")]
def test_moe_metal_expert_count(t : T?) {
    t |> run("the select stamps' ladder reaches 512 experts and no further") @(t : T?) {
        var m <- moe_shell(KqFmt.k4)
        m.config.n_expert = 256l
        t |> success(moe_metal_ok(m), "256 experts ride the 8-deep select stamp")
        m.config.n_expert = 512l
        t |> success(moe_metal_ok(m), "512 experts ride enc_moe_select_512's 16-deep ladder")
        m.config.n_expert = 513l
        t |> success(!moe_metal_ok(m), "513 experts: no select stamp holds that many logits per lane, so the routed block declines")
        m.config.n_expert = 512l
        t |> success(moe_metal_ok(m), "and the count alone decided it - nothing else about the shell moved")
        delete m
    }
}

[test(description = "A global `expert_weights_scale` of 2.5 leaves `moe_metal_ok` admitting the routed block, with 513 experts on the same shell declining as the control")]
def test_moe_metal_expert_weights_scale(t : T?) {
    t |> run("a global expert_weights_scale serves on Metal: the select carries it") @(t : T?) {
        var m <- moe_shell(KqFmt.k4)
        m.config.expert_weights_scale = 2.5
        t |> success(moe_metal_ok(m), "a scale of 2.5 serves (the select's args carry it)")
        m.config.n_expert = 513l
        t |> success(!moe_metal_ok(m), "the control: the same shell past the select stamps' reach still declines")
        delete m
    }
}

[test(description = "`decode_shape_decline` ignores an off-lattice dense width on a routed model with no dense FFN on both the decode and batch masks, while the same width declines shape on a dense twin and a lattice width passes")]
def test_decode_shape_dense_width(t : T?) {
    t |> run("the decode shape gate reads the dense FFN width only where a dense FFN dispatches") @(t : T?) {
        let saved_rope = get_rope_table_mode()
        set_rope_table_mode(true)   // the gate declines rope_mode off the table; this claim is about the width
        var routed <- moe_shell(KqFmt.k4)
        routed.quant = QuantMode.q8
        routed.blocks.ffn_is_dense = false
        routed.config.hidden_dim = 5488l   // off the 32 lattice the dense arm checks, dispatched by no layer
        t |> success(!has_dense_ffn(routed), "a routed model with no dense lead and no dense shared branch has no dense FFN")
        // mint_time skips the backend-repack clause, whose value this box decides
        t |> equal(decode_shape_decline(routed, DECODE_NEEDS_OK, true, false, false, mint_time = true), MetalDecodeDecline.none,
            "the routed model's odd dense width gates nothing")
        t |> equal(decode_shape_decline(routed, BATCH_NEEDS_OK, true, false, false, mint_time = true), MetalDecodeDecline.none,
            "and the batch gate reads the same width the same way")
        delete routed
        var dense <- shell(2l, 0ul)
        dense.quant = QuantMode.q8
        dense.config.dim = 256l
        dense.config.hidden_dim = 5488l
        t |> success(has_dense_ffn(dense), "a dense model dispatches its width")
        t |> equal(decode_shape_decline(dense, DECODE_NEEDS_OK, true, false, false, mint_time = true), MetalDecodeDecline.shape,
            "the same odd width on a dense model declines shape")
        t |> equal(decode_shape_decline(dense, BATCH_NEEDS_OK, true, false, false, mint_time = true), MetalDecodeDecline.shape,
            "the batch gate declines it too")
        dense.config.hidden_dim = 5472l
        t |> equal(decode_shape_decline(dense, DECODE_NEEDS_OK, true, false, false, mint_time = true), MetalDecodeDecline.none,
            "and its lattice width passes - the width is what declined, not the rest of the shell")
        delete dense
        set_rope_table_mode(saved_rope)
    }
}

[test(description = "A routed model whose router rows are f32 rows, not the halves the Metal home binds off the image, is declined by the routed block with a line naming the plane; a router kept in the file's quantized format serves at whole 64-row tiles with no bias row; a model that routes nothing holds no router rows.")]
def test_metal_router_rows_decline(t : T?) {
    t |> run("a routed model whose router rows are f32 declines the routed block and names the plane under graph") @(t : T?) {
        var m <- moe_shell(KqFmt.k4)
        t |> success(moe_metal_ok(m), "a shell holding its router rows as halves is served (the control)")
        t |> equal(router_rows_metal_unserved(m), "")
        m.router_f16 = false
        t |> success(!moe_metal_ok(m), "the routed block declines f32 router rows")
        t |> equal(metal_fmt_decline_line("decode", "{MetalDecodeDecline.graph}", m),
            "dasLLAMA metal decode: declined graph - the routed layers' router rows as f32 rows of `fblob`, a format the Metal kernels do not read there; the CPU serves the call")
        m.router_fmt <- [KqFmt.mlx8b, KqFmt.mlx8b]
        t |> equal(router_rows_metal_unserved(m), "a quantized router of 8 experts, off the window tile's 64 rows", "a router the file quantizes, kept in its format")
        m.config.n_expert = 64l
        t |> equal(router_rows_metal_unserved(m), "", "... serves at a whole number of the window's 64-row tiles")
        m.config.moe_router_bias = true
        t |> equal(router_rows_metal_unserved(m), "a quantized router under a bias row")
        m.config.moe_router_bias = false
        m.config.n_expert = 0l
        t |> equal(router_rows_metal_unserved(m), "", "a model that routes nothing holds no router rows")
        delete m
    }
}

//! a plane format the Metal kernels do not read declines with a line naming the site and the `KqFmt` member: a dense plane under
//! `kquant_native`, a routed stack under `graph`; the enum value the declines-by-reason table counts stays the gate's
[test(description = "A dense, token-table, classifier or routed plane the Metal kernels cannot read, including nv4 under a per-tensor scale, is named by layer, site and member in the exact decline line, while the gate keeps its enum reason")]
def test_metal_fmt_decline_names_site(t : T?) {
    t |> run("a dense plane's unserved format names its layer, site and member; the decode gate still answers kquant_native") @(t : T?) {
        var m <- shell(2l, 0ul)
        m.quant = QuantMode.q8
        m.kquant_native = true
        m.wq_fmt <- [KqFmt.k4, KqFmt.k4]
        m.wk_fmt <- [KqFmt.k4, KqFmt.k4]
        m.wv_fmt <- [KqFmt.k6, KqFmt.k6]
        m.wo_fmt <- [KqFmt.k4, KqFmt.k4]
        m.w1_fmt <- [KqFmt.k4, KqFmt.k4]
        m.w3_fmt <- [KqFmt.k4, KqFmt.k4]
        m.w2_fmt <- [KqFmt.k6, KqFmt.k6]
        t |> equal(kq_load_gpu_unserved(m), "", "every plane in a served format: nothing to name")
        t |> equal(metal_fmt_decline_line("decode", "kquant_native", m), "", "and no line")
        m.w3_fmt[1] = KqFmt.mx4
        t |> equal(kq_load_gpu_unserved(m), "layer 1's FFN up plane is mx4")
        t |> equal(decode_shape_decline(m, DECODE_NEEDS_OK, true, false, false, mint_time = true), MetalDecodeDecline.kquant_native,
            "the gate's reason is the enum value the declines table counts")
        t |> equal(metal_fmt_decline_line("decode", "{MetalDecodeDecline.kquant_native}", m),
            "dasLLAMA metal decode: declined kquant_native - layer 1's FFN up plane is mx4, a format the Metal kernels do not read there; the CPU serves the call")
        t |> equal(metal_fmt_decline_line("decode", "{MetalDecodeDecline.shape}", m), "", "a decline no plane format decided says no format line")
        m.w3_fmt[1] = KqFmt.k4
        m.emb_fmt = KqFmt.mx4
        t |> equal(kq_load_gpu_unserved(m), "the token table plane is mx4")
        m.emb_fmt = KqFmt.q8
        m.wcls_fmt = KqFmt.mx4
        t |> equal(kq_load_gpu_unserved(m), "the classifier plane is mx4")
        delete m
    }
    t |> run("an nv4 plane serves; the same plane under a per-tensor .scale names its layer, site and member") @(t : T?) {
        var m <- shell(2l, 0ul)
        m.quant = QuantMode.q8
        m.kquant_native = true
        m.wq_fmt <- [KqFmt.nv4, KqFmt.nv4]
        m.wk_fmt <- [KqFmt.nv4, KqFmt.nv4]
        m.wv_fmt <- [KqFmt.nv4, KqFmt.nv4]
        m.wo_fmt <- [KqFmt.nv4, KqFmt.nv4]
        m.w1_fmt <- [KqFmt.nv4, KqFmt.nv4]
        m.w3_fmt <- [KqFmt.nv4, KqFmt.nv4]
        m.w2_fmt <- [KqFmt.nv4, KqFmt.nv4]
        m.wq_offs <- [0l, 1024l]   //! every site its own plane offset: the key is format and offset
        m.wk_offs <- [0l, 2048l]
        m.wv_offs <- [0l, 3072l]
        m.wo_offs <- [0l, 4096l]
        m.w1_offs <- [0l, 5120l]
        m.w3_offs <- [0l, 6144l]
        m.w2_offs <- [0l, 7168l]
        t |> equal(kq_load_gpu_unserved(m), "", "every dense plane nv4 with no .scale: served")
        for (off, role in [1024l, 2048l, 3072l, 4096l, 5120l, 6144l, 7168l], ["attn_q", "attn_k", "attn_v", "attn_output", "ffn_gate", "ffn_up", "ffn_down"]) {
            m.site_scale[site_scale_key(KqFmt.nv4, off)] = 0.01
            t |> equal(kq_load_gpu_unserved(m), "layer 1's {kq_site_words(role)} plane is nv4 under a per-tensor .scale")
            t |> equal(decode_shape_decline(m, DECODE_NEEDS_OK, true, false, false, mint_time = true), MetalDecodeDecline.kquant_native,
                "{role}: the gate's reason is the enum value the declines table counts")
            m.site_scale |> clear()
        }
        t |> equal(kq_load_gpu_unserved(m), "", "the .scale gone, the planes serve again")
        delete m
    }
    t |> run("a routed stack's unserved format names its layer, site and member under graph") @(t : T?) {
        var m <- moe_shell(KqFmt.k4)
        t |> equal(moe_fmts_unserved(m), "", "a k4 stack has the routed block's kernels")
        m.we2_fmt[1] = KqFmt.mx4
        t |> success(!moe_metal_ok(m), "the routed block declines the stack")
        t |> equal(moe_fmts_unserved(m), "layer 1's expert stack down plane is mx4")
        t |> equal(metal_fmt_decline_line("prefill", "{MetalPrefillDecline.graph}", m),
            "dasLLAMA metal prefill: declined graph - layer 1's expert stack down plane is mx4, a format the Metal kernels do not read there; the CPU serves the call")
        m.we2_fmt[1] = KqFmt.nv4
        t |> equal(moe_fmts_unserved(m), "", "an nv4 stack with no .scale has the routed block's kernels")
        m.site_scale[site_scale_key(KqFmt.nv4, m.we2_offs[1])] = 0.01
        t |> success(!moe_metal_ok(m), "the routed block declines an nv4 stack under a per-expert .scale: no Metal kernel reads the factor")
        t |> equal(moe_fmts_unserved(m), "layer 1's expert stack down plane is nv4 under a per-tensor .scale")
        delete m
    }
}

//! the routed block's other `graph` declines name their plane the same way: a sigmoid-gated shared expert's, a deltanet plane's
[test(description = "A sigmoid-gated shared expert or deltanet plane in an unread format, mx4 or nv4 under a per-tensor scale, declines the Metal graph gate and is named by layer, site and member in the exact decline line")]
def test_metal_graph_decline_names_site(t : T?) {
    t |> run("a sigmoid-gated shared expert's unserved format names its layer, site and member under graph") @(t : T?) {
        var m <- shexp_shell(KqFmt.k4)
        m.config.moe_shexp_gated = true
        t |> equal(shexp_fmts_unserved(m), "", "k4 shared-expert planes have their one-row GEMVs")
        m.wsh3_fmt[1] = KqFmt.mx4
        t |> success(!moe_metal_ok(m), "the routed block declines the shared expert's plane")
        t |> equal(shexp_fmts_unserved(m), "layer 1's shared expert up plane is mx4")
        t |> equal(metal_fmt_decline_line("decode", "{MetalDecodeDecline.graph}", m),
            "dasLLAMA metal decode: declined graph - layer 1's shared expert up plane is mx4, a format the Metal kernels do not read there; the CPU serves the call")
        m.wsh3_fmt[1] = KqFmt.nv4
        t |> equal(shexp_fmts_unserved(m), "", "an nv4 shared-expert plane with no .scale has its one-row GEMV")
        m.site_scale[site_scale_key(KqFmt.nv4, m.wshk3_offs[1])] = 0.01
        t |> success(!moe_metal_ok(m), "the routed block declines an nv4 shared-expert plane under a .scale")
        t |> equal(shexp_fmts_unserved(m), "layer 1's shared expert up plane is nv4 under a per-tensor .scale")
        delete m
    }
    t |> run("a deltanet plane's unserved format names its layer, site and member under graph") @(t : T?) {
        var m <- shell(3l, 2ul)
        m.config.dim = 256l
        m.config.ssm_d_inner = 256l
        m.config.ssm_d_state = 128l
        m.config.ssm_d_conv = 4l
        m.dnqkv_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
        m.dngate_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
        m.dnout_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
        m.dnbeta_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
        m.dnalpha_fmt <- [KqFmt.q8, KqFmt.k4, KqFmt.q8]
        t |> equal(dn_fmts_unserved(m), "", "k4 deltanet planes have their one-row GEMVs")
        t |> equal(dn_ba_window_fmts_unserved(m), "", "and the beta/alpha planes their expert-form GEMV")
        m.dngate_fmt[1] = KqFmt.mx4
        t |> success(!dn_metal_ok(m), "the deltanet gate declines the hybrid")
        t |> equal(dn_fmts_unserved(m), "layer 1's deltanet gate plane is mx4")
        t |> equal(metal_fmt_decline_line("prefill", "{MetalPrefillDecline.graph}", m),
            "dasLLAMA metal prefill: declined graph - layer 1's deltanet gate plane is mx4, a format the Metal kernels do not read there; the CPU serves the call")
        m.dngate_fmt[1] = KqFmt.k4
        m.dnalpha_fmt[1] = KqFmt.mx4
        t |> success(!dn_ba_metal_window_ok(m), "the window's beta/alpha gate declines an mx4 alpha plane")
        t |> equal(dn_ba_window_fmts_unserved(m), "layer 1's deltanet alpha plane is mx4")
        m.dnalpha_fmt[1] = KqFmt.k4
        m.dnqkv_fmt <- [KqFmt.nv4, KqFmt.nv4, KqFmt.nv4]
        m.dngate_fmt <- [KqFmt.nv4, KqFmt.nv4, KqFmt.nv4]
        m.dnout_fmt <- [KqFmt.nv4, KqFmt.nv4, KqFmt.nv4]
        m.dnbeta_fmt <- [KqFmt.nv4, KqFmt.nv4, KqFmt.nv4]
        m.dnalpha_fmt <- [KqFmt.nv4, KqFmt.nv4, KqFmt.nv4]
        m.dnqkv_offs <- [0l, 8192l, 16384l]   //! every site its own plane offset: the key is format and offset
        m.dngate_offs <- [0l, 9216l, 17408l]
        m.dnout_offs <- [0l, 10240l, 18432l]
        m.dnbeta_offs <- [0l, 11264l, 19456l]
        m.dnalpha_offs <- [0l, 12288l, 20480l]
        t |> equal(dn_fmts_unserved(m), "", "nv4 deltanet planes with no .scale: served")
        for (off, words in [8192l, 9216l, 10240l, 11264l, 12288l],
                            ["deltanet qkv", "deltanet gate", kq_site_words("ssm_out"), kq_site_words("ssm_beta"), kq_site_words("ssm_alpha")]) {
            m.site_scale[site_scale_key(KqFmt.nv4, off)] = 0.01
            t |> success(!dn_metal_ok(m), "{words}: a deltanet plane under a per-tensor .scale declines the hybrid")
            t |> equal(dn_fmts_unserved(m), "layer 1's {words} plane is nv4 under a per-tensor .scale")
            m.site_scale |> clear()
        }
        delete m
    }
}

//! under `MetalMode.required` a plane-format decline panics with the words its warning line logs, not the bare reason
[test(description = "On a das_metal build a required-mode plane-format decline panics with the site and member words its warning logs, while a shape decline panics with the bare reason as the control")]
def test_metal_decline_panic_names_site(t : T?) {
    t |> run("the required-mode panic carries the site and member the warning line names") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            var m <- shell(2l, 0ul)
            m.quant = QuantMode.q8
            m.kquant_native = true
            m.w3_fmt <- [KqFmt.k4, KqFmt.mx4]
            let words = metal_fmt_decline_words("decode", "{MetalDecodeDecline.kquant_native}", m)
            t |> equal(words, "kquant_native - layer 1's FFN up plane is mx4, a format the Metal kernels do not read there")
            var why, bare : string
            with_metal_mode(MetalMode.required) {
                why = panic_text() $ { decline(MetalDecodeDecline.kquant_native, words) }
                bare = panic_text() $ { decline(MetalDecodeDecline.shape) }
            }
            t |> success(find(why, "decode declined: {words} (the GPU cannot serve this call)") >= 0, "the panic names the site and member: {why}")
            t |> success(find(bare, "decode declined: shape (") >= 0, "a decline no plane format decided panics with its reason alone (the control): {bare}")
            delete m
        } else {
            t |> skip("the required-mode panic is the Metal drivers' - no das_metal in this build")
        }
    }
}

[test(description = "`mm_tile_widths_64_ok` passes a routed model's off-lattice dense width that no layer dispatches, and declines it once a dense lead layer or a dense twin dispatches it, a lattice width passing")]
def test_mm_tile_widths_64_dense_width(t : T?) {
    t |> run("the mul_mm tile gate reads the dense FFN width only where a dense FFN dispatches: a routed model's odd dense width gates nothing") @(t : T?) {
        var routed <- moe_shell(KqFmt.k4)
        routed.blocks.ffn_is_dense = false
        routed.config.n_kv_heads = 2l   // the shell's one kv head x 32 sits off the 64 lattice the gate also checks
        routed.config.hidden_dim = 5472l   // Qwen3-Coder-30B-A3B's feed_forward_length: off the 64 lattice, dispatched by no layer
        t |> success(!has_dense_ffn(routed), "a routed model with no dense lead has no dense FFN")
        t |> success(mm_tile_widths_64_ok(routed), "the routed model passes the tile gate on its odd dense width")
        routed.config.n_layer_dense_lead = 1l
        t |> success(has_dense_ffn(routed) && !mm_tile_widths_64_ok(routed), "a dense lead layer dispatches the width: the odd width declines")
        delete routed
        var dense <- shell(2l, 0ul)
        dense.config.dim = 256l
        dense.config.n_kv_heads = 2l
        dense.config.hidden_dim = 5472l
        t |> success(has_dense_ffn(dense) && !mm_tile_widths_64_ok(dense), "a dense model's odd FFN width declines")
        dense.config.hidden_dim = 6144l
        t |> success(mm_tile_widths_64_ok(dense), "and its lattice width passes")
        delete dense
    }
}

[test(description = "`resident_region_ctx` gives each region its integer share of the one binding, keeps a session context under that share or with no cap known, and plans one region for a count under one")]
def test_resident_region_ctx(t : T?) {
    t |> run("a region's context is its share of the mirror side's one binding") @(t : T?) {
        t |> equal(resident_region_ctx(131072l, 65535l, 1l), 65535l, "one region takes the whole binding")
        t |> equal(resident_region_ctx(131072l, 65535l, 4l), 16383l, "four regions take a quarter each")
        t |> equal(resident_region_ctx(8192l, 65535l, 4l), 8192l, "a session context under its share stands")
        t |> equal(resident_region_ctx(131072l, 0l, 4l), 131072l, "no binding cap known: the context stands")
        t |> equal(resident_region_ctx(131072l, 65535l, 0l), 65535l, "a region count under one plans one region")
    }
}

[test(description = "`resident_fit_ctx` returns the largest context whose mirror and block-codec shadow fill the room past weights, staged rows, hot pool and fixed rings less its eighth of slack, one position more not fitting")]
def test_resident_fit_ctx(t : T?) {
    t |> run("a plan past its room shortens to the context the room holds: a block codec's shadow shortens with the mirror") @(t : T?) {
        let mb = 1_048_576l
        let asked = 100000l
        let kv_pos = 3456l          // 24 layers' K and V rows of 128 elements at tq4's 18 bytes a 32-block
        let shadow_pos = 512l       // both sides' rows of one layer as halves
        let staged = 10l * mb
        var plan = ResidentPlan(usable_bytes = 800l * mb, weight_bytes = 500l * mb, kv_bytes = asked * kv_pos, scratch_bytes = staged + asked * shadow_pos)
        let room = 800l * mb - 500l * mb - staged
        let want = (room / 8l * 7l) / (kv_pos + shadow_pos)
        t |> equal(resident_fit_ctx(plan, asked, shadow_pos), want, "the room past the weights and the staged rows, over the mirror's and the shadow's bytes a position")
        t |> success(want * (kv_pos + shadow_pos) <= room / 8l * 7l && (want + 1l) * (kv_pos + shadow_pos) > room / 8l * 7l, "the mirror and its shadow at that context fill the room less its slack, and one position more does not fit")
        let shadow_whole = ((room - asked * shadow_pos) / 8l * 7l) / kv_pos
        t |> success(want > shadow_whole, "the shadow charged whole at the asked context holds fewer positions ({shadow_whole} against {want})")
        plan.scratch_bytes = staged
        t |> equal(resident_fit_ctx(plan, asked, 0l), (room / 8l * 7l) / kv_pos, "a scalar codec has no shadow: the room over the mirror's bytes a position")
        plan.hot_bytes = 100l * mb
        t |> equal(resident_fit_ctx(plan, asked, 0l), ((room - 100l * mb) / 8l * 7l) / kv_pos, "the hot pool's bytes come off the room")
        plan.weight_bytes = 900l * mb
        t |> equal(resident_fit_ctx(plan, asked, 0l), 0l, "weights past the room: no context fits")
    }
    t |> run("a ringed mirror's rings are bytes the context does not scale: they come off the room, and the rest of the mirror scales") @(t : T?) {
        let mb = 1_048_576l
        let asked = 100000l
        let flat_pos = 1000l        //! the global layers' rows a position
        let ring_bytes = 40l * mb   //! the sliding layers' rings, fixed at any context past their reach
        let plan = ResidentPlan(usable_bytes = 800l * mb, weight_bytes = 500l * mb, kv_bytes = asked * flat_pos + ring_bytes, kv_ring_bytes = ring_bytes)
        let room = 800l * mb - 500l * mb - ring_bytes
        let want = (room / 8l * 7l) / flat_pos
        t |> equal(resident_fit_ctx(plan, asked, 0l), want, "the room past the weights and the rings, over the global layers' bytes a position")
        let scaled = ((800l * mb - 500l * mb) / 8l * 7l) / ((asked * flat_pos + ring_bytes) / asked)
        t |> success(scaled < want, "the rings charged a position at the asked context hold fewer positions ({scaled} against {want})")
    }
}

[test(description = "`resident_binding_ctx` is one binding over the widest attention layer's row on hybrid, dense and shared-KV shells alike, block codecs stop at their byte cap where f16 takes the wider range, and no attention reads 0")]
def test_resident_binding_ctx(t : T?) {
    t |> run("the KV mirror's binding cap is one slab's range over the widest attention layer's row, whatever the layer count") @(t : T?) {
        let bcap = 4_294_967_295l   //! the 4 GiB maxStorageBufferRange of the NV/AMD drivers
        //! 32 layers, attention every fourth (3, 7, ..., 31), kv width 8 x 128 in f16: one layer's row is 2048 B a position
        var hy <- shell(32l, 0x7777_7777ul)
        hy.config.n_kv_heads = 8l
        hy.config.head_size = 128l
        t |> success(layer_is_recurrent(hy.config, 0l) && layer_kv_dim(hy.config, 0l) == 0l, "layer 0 is recurrent: its kv width reads 0")
        t |> equal(resident_binding_ctx(hy, KVDtype.f16, bcap), 2097151l, "the hybrid's ctx is the range over one attention layer's row, not skipped for layer 0's zero width")
        t |> equal(resident_binding_ctx(hy, KVDtype.f32, bcap), 1048575l, "f32 rows halve it")
        t |> equal(resident_binding_ctx(hy, KVDtype.f16, 0l), 0l, "no cap known reads 0")
        //! a block codec's kernels address bytes in 32 bits: past that many bytes the device's range no longer raises the context
        let wide = 4l * BLOCK_CODEC_SIDE_BYTES
        t |> equal(resident_binding_ctx(hy, KVDtype.q8_0, wide), resident_binding_ctx(hy, KVDtype.q8_0, BLOCK_CODEC_SIDE_BYTES), "a q8_0 mirror stops at the byte cap on a device that binds four times it")
        t |> equal(resident_binding_ctx(hy, KVDtype.tq4, wide), resident_binding_ctx(hy, KVDtype.tq4, BLOCK_CODEC_SIDE_BYTES), "... and a tq4 mirror")
        t |> equal(resident_binding_ctx(hy, KVDtype.f16, wide), wide / 2048l, "control: an f16 mirror, addressed by element, takes the wider range over its 2048-byte row")
        let was_apart = moe_gpu_mirror_regions_apart()
        set_moe_gpu_mirror_regions_apart(true)
        t |> equal(resident_binding_ctx(hy, KVDtype.q8_0, wide, 4l), wide / 1088l, "regions apart: a q8_0 mirror of four regions takes the whole range over its 1088-byte row")
        t |> equal(resident_binding_ctx(hy, KVDtype.q8_0, wide, 1l), resident_binding_ctx(hy, KVDtype.q8_0, BLOCK_CODEC_SIDE_BYTES), "... and one region stops at the byte span")
        set_moe_gpu_mirror_regions_apart(false)
        t |> equal(resident_binding_ctx(hy, KVDtype.q8_0, wide, 4l), resident_binding_ctx(hy, KVDtype.q8_0, BLOCK_CODEC_SIDE_BYTES), "control: a home that addresses the side from its start stops four regions at one span")
        set_moe_gpu_mirror_regions_apart(was_apart)
        t |> success(resident_binding_ctx(hy, KVDtype.tq4, bcap) > resident_binding_ctx(hy, KVDtype.q8_0, bcap)
            && resident_binding_ctx(hy, KVDtype.q8_0, bcap) > resident_binding_ctx(hy, KVDtype.f16, bcap), "under the cap one range holds more tq4 positions than q8_0, and more q8_0 than f16")
        delete hy
        var dense <- shell(32l, 0ul)
        dense.config.n_kv_heads = 8l
        dense.config.head_size = 128l
        t |> equal(resident_binding_ctx(dense, KVDtype.f16, bcap), 2097151l, "the dense twin's thirty-two rows read the same: a slab holds whole layers, so the widest row bounds the context and the layers fill slabs")
        for (k in range64(8l)) {   //! every fourth layer shares the K/V of the layer below it: eight sharers, twenty-four owners
            dense.kv_src[4l * k + 1l] = 4l * k
        }
        t |> equal(resident_binding_ctx(dense, KVDtype.f16, bcap), 2097151l, "a shared-KV layer adds no row of its own and moves nothing")
        delete dense
        var recr <- shell(4l, 0xFul)
        t |> equal(resident_binding_ctx(recr, KVDtype.f16, bcap), 0l, "no attention layer reads 0")
        delete recr
    }
}

[test(description = "`resident_mirror_slabs` cuts owner layers into contiguous least-charge slabs at one stride, seats a sharer at its donor and the NextN head last, pinned by exact slab and base tables, and `resident_mirror_bytes` charges that cut")]
def test_resident_mirror_slabs(t : T?) {
    t |> run("the mirror's slabs: contiguous layer runs under the cap, cut for the least charge, one stride for every slab, the donor's seat for a sharer, the head last") @(t : T?) {
        //! 8 layers, kv width 32 in f16: a layer's rows are 100 x 32 = 3200 units; a slab of 13000 holds four
        var dense <- shell(8l, 0ul)
        var s <- resident_mirror_slabs(dense, 100l, KVDtype.f16, 13000l, false)
        t |> equal(s.n_slabs, 2l, "eight attention layers over a cap of four: two slabs of four")
        t |> equal(s.units, 12800l, "every slab takes the widest slab's stride - four layers' rows, no padding")
        t |> equal("{s.slab}", "{[0l, 0l, 0l, 0l, 1l, 1l, 1l, 1l, -1l]}", "the layers fill slabs in order, and no head")
        t |> equal("{s.base}", "{[0l, 3200l, 6400l, 9600l, 0l, 3200l, 6400l, 9600l, -1l]}", "a layer's base restarts at every slab")
        delete s
        delete dense
        //! layer 2 recurrent: seven owners, which no cut into two or three slabs fills evenly
        var m <- shell(8l, 0x4ul)
        s <- resident_mirror_slabs(m, 100l, KVDtype.f16, 13000l, false)
        t |> equal(s.n_slabs, 7l, "seven layers over a cap of four: the cut that charges least is a slab a layer (22400 units) - four and three would pad to 25600")
        t |> equal(s.units, 3200l, "at one layer's stride")
        t |> equal("{s.slab}", "{[0l, 1l, -1l, 2l, 3l, 4l, 5l, 6l, -1l]}", "the recurrent layer sits in no slab")
        delete s
        m.kv_src[4l] = 3l
        s <- resident_mirror_slabs(m, 100l, KVDtype.f16, 13000l, false)
        t |> equal(s.n_slabs, 2l, "a shared-KV layer holds no rows: six owners cut three and three")
        t |> equal(s.units, 9600l, "at three layers' stride, no padding")
        t |> equal("{s.slab}", "{[0l, 0l, -1l, 0l, 0l, 1l, 1l, 1l, -1l]}", "the sharer carries its donor's slab")
        t |> equal("{s.base}", "{[0l, 3200l, -1l, 6400l, 6400l, 0l, 3200l, 6400l, -1l]}", "and its donor's base")
        delete s
        s <- resident_mirror_slabs(m, 100l, KVDtype.f16, 0l, false)
        t |> equal(s.n_slabs, 1l, "no cap: one slab")
        t |> equal(s.units, 19200l, "of every owner's rows")
        t |> equal(s.base[7l], 16000l, "the last owner sits after the five before it")
        delete s
        m.config.n_layer_nextn = 1l
        s <- resident_mirror_slabs(m, 100l, KVDtype.f16, 13000l, true)
        t |> equal(s.n_slabs, 7l, "the head's rows seat after the last layer's: seven owners again, a slab each")
        t |> equal(s.slab[8l], 6l, "... the head in the last slab")
        t |> equal(s.base[8l], 0l, "... at its start")
        delete s
        s <- resident_mirror_slabs(m, 100l, KVDtype.f16, 26000l, true)
        t |> equal(s.n_slabs, 1l, "a cap past every row: one slab")
        t |> equal(s.base[8l], 19200l, "the head's rows after the six layers'")
        delete s
        s <- resident_mirror_slabs(m, 100l, KVDtype.f16, 3000l, true)
        t |> equal(s.n_slabs, 7l, "a cap under one layer's rows gives every owner its own slab (the binding cap bounds the context before the partition)")
        t |> equal(s.units, 3200l, "at one layer's stride")
        delete s
        s <- resident_mirror_slabs(m, 100l, KVDtype.q8_0, 7000l, true)
        t |> equal(s.units, 700l, "a block codec counts blocks: six owners and the head at 100 x 1 blocks each")
        t |> equal(s.n_slabs, 1l, "... in one slab, since the cap counts the same units")
        delete s
        m.config.n_layer_nextn = 0l
        var cut <- resident_mirror_slabs(m, 100l, KVDtype.f16, resident_slab_cap_units(KVDtype.f16, 2l), false)
        t |> equal(resident_mirror_bytes(m, 100l, KVDtype.f16, 2l), 2l * 2l * cut.n_slabs * (cut.units + moe_gpu_mirror_slack()) * 2l, "the plan charges both sides of every slab at the widest slab's stride plus the tier's slack, times the regions ({cut.n_slabs} slabs of {cut.units} units under this box's cap)")
        delete cut
        delete m
        var recr <- shell(4l, 0xFul)
        var s4 <- resident_mirror_slabs(recr, 100l, KVDtype.f16, 7000l, false)
        t |> equal(s4.n_slabs, 0l, "no attention layer: no slab")
        t |> equal(s4.units, 0l, "and no stride")
        delete s4
        delete recr
    }
}

[test(description = "`slab_limit` picks the stride of the fewest slabs that keep every slab under the cap on varied widths, one slab for a cap past the total, one layer's width for a cap under it")]
def test_slab_limit(t : T?) {
    t |> run("the cut's stride on varied widths: the fewest slabs the total admits can leave one past the cap, which no cut may") @(t : T?) {
        t |> equal(slab_limit([9l, 2l, 9l], 10l), 9l, "two slabs would hold 11 and 9 against a cap of 10, so three of at most 9 cut")
        t |> equal(slab_limit([9l, 2l, 9l], 20l), 20l, "a cap past the total: one slab")
        t |> equal(slab_limit([5l, 5l, 5l, 5l], 10l), 10l, "uniform widths that divide: two slabs of two charge the total, as four of one would - the fewer win")
        t |> equal(slab_limit([5l, 5l, 5l, 5l], 3l), 5l, "a cap under one layer: one layer's stride")
    }
}

[test(description = "`resident_shadow_ctx` caps a block codec's region context at one binding of the widest K/V row as halves, equal under q8_0 and tq4, halved by a doubled row, 0 for a scalar codec, no attention or a home that reads the mirror in place")]
def test_resident_shadow_ctx(t : T?) {
    t |> run("a block codec's f16 shadow caps a region's context at one binding of the widest K/V row's halves") @(t : T?) {
        let bcap = 4_294_967_295l
        let shadow_was = rdec_kv_shadow()
        install_rdec_kv_shadow(true)
        var hy <- shell(32l, 0x7777_7777ul)
        hy.config.n_kv_heads = 8l
        hy.config.head_size = 128l   // a 1024-wide K/V row: 2048 B of halves a position
        t |> equal(resident_shadow_ctx(hy, KVDtype.q8_0, bcap), 2097151l, "the range over one layer's row as halves, whatever the layer count")
        t |> equal(resident_shadow_ctx(hy, KVDtype.tq4, bcap), 2097151l, "the shadow is the same halves under tq4")
        t |> equal(resident_shadow_ctx(hy, KVDtype.f16, bcap), 0l, "control: a scalar codec has no shadow, so no cap")
        t |> equal(resident_shadow_ctx(hy, KVDtype.q8_0, 0l), 0l, "no cap known reads 0")
        hy.config.head_size = 256l
        t |> equal(resident_shadow_ctx(hy, KVDtype.q8_0, bcap), 1048575l, "a row twice as wide halves it")
        install_rdec_kv_shadow(false)
        t |> equal(resident_shadow_ctx(hy, KVDtype.q8_0, bcap), 0l, "a home that reads the mirror in place has no shadow, so no cap")
        install_rdec_kv_shadow(true)
        delete hy
        var recr <- shell(4l, 0xFul)
        t |> equal(resident_shadow_ctx(recr, KVDtype.q8_0, bcap), 0l, "no attention layer reads 0")
        install_rdec_kv_shadow(shadow_was)
        delete recr
    }
}

let private TRIM_KIND_PROBE = "trim-kind-probe"

//! a prefill override that passes every call to the CPU layer loop: the foreign override the trim-kind cell selects
[unused_argument(tr, s, npos, start_pos)]
def private pass_prefill_probe(tr : Model; var s : Session; npos : int64; start_pos : int64) : bool => false

[test(description = "A foreign prefill override selected in-process is the decline the resident chain names, and the override put back clears it")]
def test_trim_decline_kind(t : T?) {
    t |> run("a foreign prefill override selected in-process is a run-mode decline the chain names") @(t : T?) {
        let found = active_prefill_override()
        register_prefill_override(TRIM_KIND_PROBE, @@pass_prefill_probe)
        select_prefill_override(TRIM_KIND_PROBE)
        let why = resident_run_mode_decline()
        t |> equal(why, "the '{TRIM_KIND_PROBE}' prefill override is active")
        select_prefill_override(found)
        t |> success(empty(resident_run_mode_decline()) || active_prefill_override() == found, "control: the override put back, the decline reads as the process found it")
    }
}

[test(description = "The mirror arms the asked KV codec where the head geometry holds it, steps tq4 down to q8_0 or f16 and f32 to f16 otherwise, the ask restores exactly, and codec names and ordinals round-trip with a named panic")]
def test_resident_mirror_codec_ask(t : T?) {
    t |> run("a block codec's geometry: whole 32-blocks a row and a head, a power-of-two head under tq4") @(t : T?) {
        var m <- shell(2l, 0ul)
        t |> success(empty(kv_codec_geometry_why(m.config, KVDtype.q8_0)) && empty(kv_codec_geometry_why(m.config, KVDtype.tq4)), "a 32-wide head holds both block codecs")
        m.config.head_size = 96l
        t |> success(empty(kv_codec_geometry_why(m.config, KVDtype.q8_0)), "a 96-wide head is whole blocks: q8_0 holds it")
        t |> success(find(kv_codec_geometry_why(m.config, KVDtype.tq4), "power-of-two head_size") >= 0, "tq4 names the head it cannot rotate")
        m.config.head_size = 48l
        t |> success(find(kv_codec_geometry_why(m.config, KVDtype.q8_0), "multiples of 32") >= 0, "a 48-wide head is no whole block: q8_0 names it")
        t |> success(empty(kv_codec_geometry_why(m.config, KVDtype.f16)), "a scalar codec holds any head")
        delete m
    }
    t |> run("the mirror codec the plan arms: the ask where the model holds it, the served codec where it does not, f16 for an f32 ask") @(t : T?) {
        let pin0 = gpu_kv_want_pin()
        set_gpu_kv_want(KVDtype.tq4)
        if (resident_mirror_dtype() != KVDtype.tq4) {
            t |> skip("the environment arms a {resident_mirror_dtype()} mirror over the ask (DASLLAMA_VK_KV32=1) - the cell needs that unset")
        } else {
            var m <- shell(2l, 0ul)
            t |> equal(resident_mirror_dtype_of(m), KVDtype.tq4, "tq4 asked of a 32-wide head arms tq4")
            m.config.head_size = 96l
            t |> equal(resident_mirror_dtype_of(m), KVDtype.q8_0, "tq4 asked of a 96-wide head arms q8_0, the codec the sessions step down to")
            m.config.head_size = 32l
            m.config.attn_qkv_bias = true
            t |> equal(resident_mirror_dtype_of(m), KVDtype.q8_0, "tq4 asked of a Q/K/V-biased attention arms q8_0")
            m.config.attn_qkv_bias = false
            m.config.head_size = 48l
            t |> equal(resident_mirror_dtype_of(m), KVDtype.f16, "tq4 asked of a 48-wide head arms f16: no block codec holds it")
            m.config.head_size = 96l
            set_gpu_kv_want(KVDtype.q8_0)
            t |> equal(resident_mirror_dtype_of(m), KVDtype.q8_0, "control: q8_0 holds the same head")
            set_gpu_kv_want(KVDtype.f32)
            t |> equal(resident_mirror_dtype(), KVDtype.f16, "an f32 ask arms f16: the f32 mirror is DASLLAMA_VK_KV32=1's alone")
            reset_gpu_kv_want()
            t |> success(!gpu_kv_want_pin().pinned, "the reset lifts the ask")
            delete m
        }
        restore_gpu_kv_want(pin0)
    }
    t |> run("the fixtures' put-back of the codec ask: the pin again where one stood, the reset where none did") @(t : T?) {
        let found = gpu_kv_want_pin()
        set_gpu_kv_want(KVDtype.q8_0)
        let pinned = gpu_kv_want_pin()
        set_gpu_kv_want(KVDtype.tq4)
        restore_gpu_kv_want(pinned)
        t |> success(gpu_kv_want_pin().pinned && gpu_kv_want_pin().value == KVDtype.q8_0, "a pinned ask comes back as the pin it was, not the one set after it")
        reset_gpu_kv_want()
        let lifted = gpu_kv_want_pin()
        set_gpu_kv_want(KVDtype.tq4)
        restore_gpu_kv_want(lifted)
        t |> success(!gpu_kv_want_pin().pinned, "an unpinned ask comes back lifted")
        restore_gpu_kv_want(found)
    }
    t |> run("a codec's spelling, in any case, and its ordinal across the tier's seam") @(t : T?) {
        let upper = kv_dtype_named("Q8_0")
        t |> success(upper.known && upper.dt == KVDtype.q8_0, "an upper-case spelling names the codec")
        t |> success(kv_dtype_named("tq4").dt == KVDtype.tq4 && kv_dtype_named("f32").dt == KVDtype.f32 && kv_dtype_named("f16").known, "every codec has its spelling")
        let auto_dt = kv_dtype_named("Auto")
        t |> success(auto_dt.known && auto_dt.dt == KVDtype.automatic && kv_dtype_named("automatic").dt == KVDtype.automatic, "`auto` and `automatic` name the machine's pick, known")
        let bogus = kv_dtype_named("bogus")
        t |> success(!bogus.known && bogus.dt == KVDtype.f16, "a spelling that names no codec reads f16, marked unknown")
        t |> equal(kv_dtype_of(int(KVDtype.tq4)), KVDtype.tq4, "an ordinal names its codec")
        let why = panic_text() $ {
            kv_dtype_of(99)
        }
        t |> success(find(why, "no KVDtype has ordinal 99") >= 0, "an ordinal no codec carries panics by name: {why}")
    }
}

//! `blk` on the default home scratch seam - no scratch of the home's own, its pool on a batch chain, the reserve whole - the
//! seam it found put back however `blk` leaves
def private with_default_home_scratch(blk : block<() : void>) {
    let seat = rdec_home_scratch_pin()
    set_rdec_home_scratch_fn(@@rdec_home_scratch_none, true, false)
    with_put_back($ {
        restore_rdec_home_scratch(seat)
    }, blk)
}

[test(description = "With dasVulkan, the Vulkan home's scratch charges a region exactly the indexer planes it holds - a raw key a position and a pooled key a block, a 128-wide half-float key, over ten indexer layers of 32768 positions and four cells a block - with the scratch of the selection in parts where a row's scores take two parts and none where they take one, and charges a model with no indexer nothing")]
def test_vk_home_scratch_qsa_region(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (gpu_want_cuda()) {
            t |> skip("DASLLAMA_CUDA seats the CUDA home's scratch")
            return
        }
        var ask = RdecHomeScratchAsk(rows = 2048l, dim = 2048l, n_layers = 40l, regions = 1l, seq_cap = 32768l, qsa_slots = 10l, qsa_hs = 128l, qsa_nh = 4l, qsa_ratio = 4l, qsa_keep = 512l)
        let one = rdec_home_scratch(ask)
        let keys = 10l * (32768l + 8193l + 64l) * 256l   // the score tile's 64 pooled rows of slack behind a layer's
        let weights = 10l * (640l * 2048l * 2l + 2l * 128l * 4l) + 64l * 4l   // a layer's projections and gains, the rope's frequencies
        let row = 640l * 4l + 16384l / 8l + 528l * 4l   // a row's projections, mask and pick list
        let selp = 512l * 2441l * 4l   // the selection in parts: 512 rows of 2,441 words
        let step = 16l * (row + 16384l * 4l) + 32l * 1024l + selp   // sixteen token rows with their scores, their queries' halves, and the selection's scratch
        let window = 2048l * row + 67108864l + 2064l * 1024l   // the window's rows, its score scratch, and its queries' halves
        t |> equal(one, keys + weights + step + window, "one region costs its keys, the projections and the row planes")
        ask.regions = 2l
        let two = rdec_home_scratch(ask)
        t |> equal(two - one, 10l * (32768l + 8193l) * 256l, "one more region costs its raw keys and its pooled keys")
        ask.regions = 1l
        ask.seq_cap = 32764l   // a row's scores come to one part of 8,192 blocks
        let keys1 = 10l * (32764l + 8192l + 64l) * 256l
        let row1 = row - 8192l / 8l
        t |> equal(rdec_home_scratch(ask), keys1 + weights + 16l * (row1 + 8192l * 4l) + 32l * 1024l + 2048l * row1 + 67108864l + 2064l * 1024l,
            "rows of one part hold no scratch for the selection in parts")
        ask.qsa_slots = 0l
        t |> equal(rdec_home_scratch(ask), 0l, "a model with no indexer layer asks nothing of this home")
    } else {
        t |> skip("dasVulkan not present")
    }
}

let private FIT_HOME_POS = 4096l   //! the fit cell's home planes, bytes a position
let private FIT_HOME_FLAT = 3_000_000l   //! ... and at any context

def private fit_home(ask : RdecHomeScratchAsk) : int64 => FIT_HOME_FLAT + ask.seq_cap * FIT_HOME_POS
[unused_argument(ask)]
def private fit_home_flat(ask : RdecHomeScratchAsk) : int64 => FIT_HOME_FLAT + 100000l * FIT_HOME_POS

var private g_fit_budget = 0l
def private fit_budget : int64 => g_fit_budget

//! the fit cell's device-layout planes: a byte an element, whichever home the build carries
[unused_argument(fmt)]
def private fit_plane_bytes(n, rows : int64; fmt : int) : int64 => n * rows

[test(description = "A plan past its room, on a home whose own planes grow with the context as an indexer's keys do, shortens to a context that fits and fills the room less its eighth of slack; the same bytes held at any context leave the model no context")]
def test_plan_pick_home_planes_shorten(t : T?) {
    let seat = rdec_home_scratch_pin()
    let budget_was = g_moe_gpu_budget_report
    let plane_was = g_moe_gpu_plane_bytes_fn
    let want_was = g_gpu_want
    with_put_back($ {
        restore_rdec_home_scratch(seat)
        set_moe_gpu_budget_hooks(budget_was, plane_was)
        g_gpu_want = want_was
    }) {
        if (is_some(g_env_gpu.gpu_vram_mb)) {
            t |> skip("DASLLAMA_GPU_VRAM_MB stands over the cell's room")
            return
        }
        let asked = 100000l
        var m <- shell(2l, 0ul)
        m.config.dim = 64l
        m.config.seq_len = asked
        m.wo_offs <- [0l, 0l]
        m.w1_offs <- [0l, 0l]
        m.w2_offs <- [0l, 0l]
        m.w3_offs <- [0l, 0l]
        g_gpu_want.vram_mb = 1l   // a pinned cap takes no headroom and reads no room: the budget below is the room
        set_moe_gpu_budget_hooks(@@fit_budget, @@fit_plane_bytes)   //! the plan sums the planes through the home's sizing, which a build without the GPU modules answers 0 for
        set_rdec_home_scratch_fn(@@fit_home, true, false)
        g_fit_budget = 1_000_000_000_000l
        let whole = resident_plan(m, asked, KVDtype.f16, KVDtype.f16)
        let need = whole.weight_bytes + whole.kv_bytes + whole.scratch_bytes
        let pos_bytes = whole.kv_bytes / asked + FIT_HOME_POS
        t |> success(whole.fits && whole.kv_bytes > 0l, "the whole context fits an open budget ({need} bytes)")
        g_fit_budget = need - asked / 2l * pos_bytes   // the room of half the context
        var ctx = 0l
        let plan = resident_plan_pick(m, KVDtype.f16, ctx, false)
        t |> success(plan.fits, "half the context's room holds a shorter context ({ctx} positions; '{plan.reason}')")
        t |> success(ctx > asked * 7l / 16l - 64l && ctx <= asked / 2l, "... seven eighths of the half the room holds ({ctx})")
        set_rdec_home_scratch_fn(@@fit_home_flat, true, false)
        var flat_ctx = 0l
        let flat = resident_plan_pick(m, KVDtype.f16, flat_ctx, false)
        t |> success(!flat.fits, "the control: the same planes at any context leave no room ({flat_ctx} positions)")
        delete m
    }
}

[test(description = "`plan_room` gives the tier cap less WDDM's 27 percent or the 2 GiB floor with no OS answer, the OS budget less other processes and a 1 GiB reserve when it answers, and a pinned cap whole")]
def test_plan_room(t : T?) {
    with_default_home_scratch() {
        t |> run("the plan's room: the tier cap less headroom, capped by the OS's room when it answers") @(t : T?) {
            let gib = 1_073_741_824l
            let silent = (budget = 0l, usage = 0l, adapter_dedicated = 0l, adapter_shared = 0l)
            t |> equal(16l * gib * 27l / 100l, plan_headroom(16l * gib, true), "no OS answer on WDDM: 27% of a 16 GiB cap, past the 2 GiB floor, is the headroom")
            t |> equal(2l * gib, plan_headroom(4l * gib, true), "no OS answer on WDDM: the 2 GiB floor wins on a small cap")
            t |> equal(2l * gib, plan_headroom(16l * gib, false), "no OS answer off WDDM: the 2 GiB floor alone - the driver refuses an over-commit out loud, nothing demotes")
            let no_os = plan_room(16l * gib, false, silent)
            t |> equal(plan_headroom(16l * gib, get_platform_name() == "windows"), no_os.headroom, "no OS answer: the plan takes this platform's headroom")
            t |> equal(16l * gib - no_os.headroom, no_os.usable, "no OS answer: the cap less the headroom")
            t |> equal(0l, no_os.others, "no OS answer: nobody else is counted")
            let os = (budget = 14l * gib, usage = 1l * gib, adapter_dedicated = 5l * gib, adapter_shared = 0l)
            let answered = plan_room(16l * gib, false, os)
            t |> equal(0l, answered.headroom, "an OS answer takes no headroom")
            t |> equal(4l * gib, answered.others, "the other processes hold the adapter's dedicated usage less ours")
            t |> equal(14l * gib - 4l * gib - 1l * gib, answered.usable, "the OS budget less the others and the 1 GiB reserve")
            let pinned = plan_room(8l * gib, true, os)
            t |> equal(8l * gib, pinned.usable, "a pinned cap fills itself and reads no room")
            t |> equal(0l, pinned.others, "a pinned cap counts nobody else")
        }
    }
}

[test(description = "With dasVulkan, `heap_room` takes the largest device-local heap by live budget on a discrete card and sums every heap on an integrated one, `uma_spill_pick` picks only a coherent host-heap type, and `carve_out_weights_off` moves the weight slabs out of the carve-out by the knob on an integrated device, else on an AMD integrated device with 512 MB of it or less")]
def test_heap_room(t : T?) {
    t |> run("the plan's heaps: one device-local heap on a discrete card, every heap on an integrated device") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let gib = 1_073_741_824l
            let heaps <- array<HeapRow>(
                HeapRow(size = 10l * gib, budget = 9l * gib, used = 1l * gib, device_local = false),
                HeapRow(size = 21l * gib, budget = 20l * gib, used = 2l * gib, device_local = true),
                HeapRow(size = 8l * gib, budget = 7l * gib, used = 0l, device_local = true))
            let discrete = heap_room(false, true, heaps)
            t |> equal(21l * gib, discrete.size, "a discrete card's room is its largest device-local heap")
            t |> equal(20l * gib, discrete.budget, "at that heap's live budget")
            t |> equal(2l * gib, discrete.used, "and its usage")
            let joined = heap_room(true, true, heaps)
            t |> equal(39l * gib, joined.size, "an integrated device's room is every heap - one DRAM")
            t |> equal(36l * gib, joined.budget, "their budgets summed")
            t |> equal(3l * gib, joined.used, "and their usage summed")
            let sized <- array<HeapRow>(
                HeapRow(size = 8l * gib, budget = 0l, used = 0l, device_local = true),
                HeapRow(size = 16l * gib, budget = 0l, used = 0l, device_local = true))
            t |> equal(16l * gib, heap_room(false, false, sized).size, "no budget extension: the largest device-local heap by size")
            let hostOnly <- array<HeapRow>(HeapRow(size = 4l * gib, budget = 4l * gib, used = 0l, device_local = false))
            t |> equal(0l, heap_room(false, true, hostOnly).size, "a discrete card with no device-local heap has no room")
            let crowded <- array<HeapRow>(
                HeapRow(size = 24l * gib, budget = 4l * gib, used = 20l * gib, device_local = true),
                HeapRow(size = 16l * gib, budget = 12l * gib, used = 4l * gib, device_local = true))
            t |> equal(16l * gib, heap_room(false, true, crowded).size, "with a budget the live budget ranks the heaps, not their size")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t |> run("the spill's memory type: host-visible and coherent on a heap that is not device-local, never the refusing heap's own host-visible type") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            // the 760M's layout: heap 0 the host heap, heap 1 device-local; type 0 device-local, type 1 device-local AND
            // host-visible (the refusing heap's), type 2 the host heap's coherent type, type 3 host-visible but not coherent
            let heaps <- array<HeapRow>(HeapRow(device_local = false), HeapRow(device_local = true))
            let types <- array<MemTypeRow>(
                MemTypeRow(heap = 1, host_visible = false, host_coherent = false),
                MemTypeRow(heap = 1, host_visible = true, host_coherent = true),
                MemTypeRow(heap = 0, host_visible = true, host_coherent = true),
                MemTypeRow(heap = 0, host_visible = true, host_coherent = false))
            t |> equal(2, uma_spill_pick(0xFu, types, heaps), "the host heap's coherent type, past the device-local heap's own host-visible type")
            t |> equal(-1, uma_spill_pick(0x3u, types, heaps), "a requirement that admits only the device-local heap's types spills nowhere")
            t |> equal(-1, uma_spill_pick(0xBu, types, heaps), "a host-visible type that is not coherent is not a spill target")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t |> run("the weight slabs keep out of the carve-out: by the knob on an integrated device, else on an AMD integrated device with 512 MB of it or less") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let amd = 0x1002u
            t |> success(carve_out_weights_off(-1l, true, amd, 512l), "auto on an AMD integrated device whose kernel reports 512 MB")
            t |> success(!carve_out_weights_off(-1l, false, amd, 512l), "control: a discrete AMD card keeps its slabs device-local")
            t |> success(!carve_out_weights_off(-1l, true, 0x10DEu, 512l), "control: another vendor's integrated device")
            t |> success(!carve_out_weights_off(-1l, true, amd, -1l), "control: no kernel counter (another OS, another driver)")
            t |> success(!carve_out_weights_off(-1l, true, amd, 4096l), "control: a carve-out past {CARVE_OUT_AUTO_MAX_MB} MB is the knob's to name")
            t |> success(carve_out_weights_off(1l, true, 0x10DEu, -1l), "the knob at 1 on any integrated device")
            t |> success(!carve_out_weights_off(1l, false, amd, 512l), "the knob at 1 never moves a discrete card's slabs")
            t |> success(!carve_out_weights_off(0l, true, amd, 512l), "the knob at 0 keeps the slabs device-local")
            t |> equal(488l, carve_out_counter_mb("512000000 "), "a counter file's bytes as megabytes")
            t |> equal(-1l, carve_out_counter_mb(""), "control: no file, no number")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "`resident_hot_slots` and `resident_hot_fit` size the hot expert pool to the slots beside the mirror up to 32 taken from its context, an ask from the floor's room, none under four, charging the chain scratch only with a pool")]
def test_resident_hot_slots(t : T?) {
    with_default_home_scratch() {
        t |> run("the hot expert pool's slots: every slot that fits beside the whole mirror, up to 32 out of the mirror's context, a count asked from the floor's room, none under four") @(t : T?) {
            let mib = 1_048_576l
            let column = 125l * mib
            t |> equal(72l, resident_hot_slots(-1l, 9000l * mib, 12000l * mib, column, 512l), "unasked, 72 slots fit beside the whole mirror: the pool takes every one and the mirror keeps its context")
            t |> equal(40l, resident_hot_slots(-1l, 5000l * mib, 12000l * mib, column, 512l), "unasked, 40 fit beside the mirror: past 32, the mirror yields nothing")
            t |> equal(32l, resident_hot_slots(-1l, 681l * mib, 5600l * mib, column, 512l), "unasked, five fit beside the mirror: the mirror's context yields the room of 32")
            t |> equal(20l, resident_hot_slots(-1l, 681l * mib, 2500l * mib, column, 512l), "... and no more than the floor's room holds")
            t |> equal(31l, resident_hot_slots(-1l, 31l * column, -500l * mib, column, 512l), "unasked, 31 fit beside the mirror and the floor's room is past the plan: the yield never takes the slots beside the mirror away")
            t |> equal(44l, resident_hot_slots(48l, 681l * mib, 5600l * mib, column, 512l), "a count asked is served from the floor's room")
            t |> equal(16l, resident_hot_slots(16l, 9000l * mib, 12000l * mib, column, 512l), "a count asked under the room stands")
            t |> equal(0l, resident_hot_slots(0l, 9000l * mib, 12000l * mib, column, 512l), "0 asks no pool")
            t |> equal(0l, resident_hot_slots(-1l, 0l, 3l * column, column, 512l), "three slots do not pay for their submit: no pool")
            t |> equal(0l, resident_hot_slots(-1l, -500l * mib, -100l * mib, column, 512l), "a plan already past its room takes none")
            t |> equal(8l, resident_hot_slots(-1l, 9000l * mib, 12000l * mib, column, 8l), "a layer's experts cap its slots")
        }
        t |> run("the pool's share of the plan: the chain's scratch is charged with a pool and never without one, and the slots are sized past it") @(t : T?) {
            let mib = 1_048_576l
            let column = 125l * mib
            let chain = RDEC_HOT_CHAIN_BYTES
            let none = resident_hot_fit(0l, HOT_SLOTS_AUTO, 9000l * mib, 12000l * mib, column, 512l)
            t |> equal(0l, none.slots, "no pool asked: no slots")
            t |> equal(0l, none.chain_bytes, "no pool asked: the chain's scratch is not charged")
            t |> equal(0l, none.hot_bytes, "no pool asked: no pool bytes")
            let tight = resident_hot_fit(HOT_SLOTS_AUTO, HOT_SLOTS_AUTO, 0l, 3l * column + chain, column, 512l)
            t |> equal(0l, tight.slots, "three slots past the chain's scratch: no pool")
            t |> equal(0l, tight.chain_bytes, "... and nothing charged for the chain the pool would have ridden")
            let some = resident_hot_fit(HOT_SLOTS_AUTO, HOT_SLOTS_AUTO, 64l * column + chain, 12000l * mib, column, 512l)
            t |> equal(64l, some.slots, "64 slots fit beside the mirror once the chain's scratch is taken off the room")
            t |> equal(chain, some.chain_bytes, "a pool charges the chain's scratch")
            t |> equal(64l * column, some.hot_bytes, "the pool's bytes are its slots'")
            let short = resident_hot_fit(HOT_SLOTS_AUTO, HOT_SLOTS_AUTO, 64l * column, 12000l * mib, column, 512l)
            t |> equal(61l, short.slots, "the chain's scratch comes out of the same room: 320 MB is two and a half slots of 125 MB, so 61 fit where 64 did")
            let capped = resident_hot_fit(HOT_SLOTS_AUTO, 16l, 9000l * mib, 12000l * mib, column, 512l)
            t |> equal(16l, capped.slots, "a cap a first plan settled holds the count")
            t |> equal(chain, capped.chain_bytes, "... with the chain still charged")
        }
    }
}

[test(description = "The capped mirror's arm floor follows built-in, env and pin with a 256 minimum and a strict pin raising it, the fewest leading MoE layers go to the host, and a strict context past a region's binding declines")]
def test_resident_arm_floor(t : T?) {
    t |> run("the smallest context a capped mirror arms at: the built-in floor, the env floor, and a caller's pin under either") @(t : T?) {
        t |> equal(4096l, resident_arm_floor(0l, 0l), "no env floor, no pin: the built-in 4096")
        t |> equal(1024l, resident_arm_floor(1024l, 0l), "the env floor stands in for the built-in one")
        t |> equal(256l, resident_arm_floor(100l, 0l), "an env floor under 256 reads 256")
        t |> equal(648l, resident_arm_floor(0l, 648l), "a pin under the floor is the floor: the pin is the shape the caller serves")
        t |> equal(4096l, resident_arm_floor(0l, 8192l), "a pin over the floor leaves the floor alone")
        t |> equal(512l, resident_arm_floor(1024l, 512l), "a pin under the env floor wins over it too")
        t |> equal(256l, resident_arm_floor(0l, 64l), "a pin under 256 reads 256")
    }
    t |> run("a strict pin is the floor whatever its size: the mirror holds the context asked or the driver declines") @(t : T?) {
        t |> equal(131072l, resident_arm_floor(0l, 131072l, true), "a strict pin over the built-in floor raises the floor to the pin")
        t |> equal(131072l, resident_arm_floor(1024l, 131072l, true), "... over the env floor too")
        t |> equal(648l, resident_arm_floor(0l, 648l, true), "a strict pin under the floor is the floor, as a plain pin is")
        t |> equal(256l, resident_arm_floor(0l, 64l, true), "a strict pin under 256 reads 256")
        t |> equal(4096l, resident_arm_floor(0l, 0l, true), "strict with no pin asks nothing: the built-in floor")
        t |> equal(4096l, resident_arm_floor(0l, 131072l, false), "control: the same pin, not strict, leaves the floor alone")
    }
    t |> run("a plain MoE the card does not hold whole moves its first routed layers' experts to the host: the fewest that make the rest fit") @(t : T?) {
        var need <- [for (_i in range(6)); 100l]
        t |> equal(0l, resident_host_layers_fit(need, 600l), "every layer's experts fit: none to the host")
        t |> equal(1l, resident_host_layers_fit(need, 599l), "one byte short: the first layer goes")
        t |> equal(3l, resident_host_layers_fit(need, 300l), "half the room: half the layers")
        t |> equal(6l, resident_host_layers_fit(need, 0l), "no room: every layer")
        t |> equal(-1l, resident_host_layers_fit(need, -1l), "the dense planes alone pass the card: no count makes it fit")
        var uneven <- [for (i in range(3)); 100l * int64(i + 1)]
        t |> equal(1l, resident_host_layers_fit(uneven, 500l), "the first layers go first whatever their size: 200 + 300 fit after 100 leaves")
        delete need
        delete uneven
    }
    t |> run("the hot expert pool yields to a context asked whole: the mirror's floor is the plan's context, not 32768") @(t : T?) {
        t |> equal(131072l, resident_hot_floor_ctx(131072l, true), "a strict 131072 keeps every position before a slot is counted")
        t |> equal(32768l, resident_hot_floor_ctx(131072l, false), "unasked, the pool keeps the 32768 floor and takes the rest")
        t |> equal(8192l, resident_hot_floor_ctx(8192l, false), "a plan under the floor keeps its own context either way")
        t |> equal(8192l, resident_hot_floor_ctx(8192l, true), "a strict context under the built-in floor is the pool's floor too")
    }
    t |> run("the binding range over the regions bounds a strict context too, and a strict context past it is a decline, not a shorter mirror") @(t : T?) {
        t |> equal(resident_region_ctx(131072l, 196608l, 4l), 49152l, "four regions share one binding's 196608 positions: 49152 each, under the 131072 asked")
        t |> equal(resident_region_ctx(131072l, 196608l, 1l), 131072l, "one region holds the ask")
        t |> success(resident_region_ctx_declines(131072l, 49152l, true), "asked whole, the 49152 a region holds is a decline")
        t |> success(!resident_region_ctx_declines(131072l, 49152l, false), "unasked, the plan takes the 49152 and says so")
        t |> success(!resident_region_ctx_declines(131072l, 131072l, true), "a region that holds the ask declines nothing")
    }
}

[test(description = "Every KqFmt member the discrete homes stamp is a format the host reads a host layer's experts in, device layout through its row-major kernel (`rm_dev_serves`), and no member they leave unstamped (the MLX group formats) is")]
def test_host_reads_every_expert_format(t : T?) {
    t |> run("each stamped member reads in device layout, each unstamped one has no device layout to read") @(t : T?) {
        for (f in type<KqFmt>) {
            t |> equal(rm_dev_serves(f), !kq_discrete_unstamped(f), "{f}: read in device layout exactly where a discrete home stamps it")
        }
    }
}

[test(description = "With dasVulkan, `rd_routed_slots_fit` admits a rows-times-picks product up to the 160 routed slots (16x10, 20x8, 5x32) and rejects one past it (16x11, 6x32)")]
def test_routed_slots_fit(t : T?) {
    t |> run("the routed planes' slot cap: every row's picks fit the 160 slots or the N-row command declines the model") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            t |> success(rd_routed_slots_fit(16l, 10l), "sixteen rows of ten picks fill the slots (the 512-expert trunk's sixteen-row step)")
            t |> success(!rd_routed_slots_fit(16l, 11l), "sixteen rows of eleven picks pass them")
            t |> success(rd_routed_slots_fit(20l, 8l), "twenty rows of eight picks fit")
            t |> success(rd_routed_slots_fit(5l, 32l), "five rows of thirty-two picks fit")
            t |> success(!rd_routed_slots_fit(6l, 32l), "six rows of thirty-two pass them")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

let private PROBE_OWNED = "mtp_seat_probe"   //! a fake decode override whose seats carry an owner the probe answers
let private PROBE_UNOWNED = "mtp_seat_probe_unowned"   //! ... and one whose seats carry none
var private g_probe_owns = false
var private g_probe_seat_calls = 0l

[unused_argument(t)]
def private probe_owner(t : Model) : bool => g_probe_owns

[unused_argument(t)]
def private probe_rows(t : Model) : int64 {
    g_probe_seat_calls++
    return 5l
}

[unused_argument(t, s, pos, k)]
def private probe_cold(t : Model; s : Session; pos, k : int64) : string {
    g_probe_seat_calls++
    return "the probe's own cold reason"
}

//! how many seat reads reached the probe's seats, how many round entries opened the CPU round, the batch tick's answer, and the
//! two seat answers the engine read back (the verify-rows cap and the cold reason)
struct private SeatDispatch {
    seat : int64
    cpu : int64
    batch : int64
    rows : int64
    cold : string
}

//! the round entries and the seat reads once each under the fake override `name` (its owner answering `owns`) on a Model shell;
//! the session carries a parked token, so the CPU round's opening refuses it before any forward and counts as a CPU call
[cold_path]
def private seat_dispatch(name : string; owns : bool) : SeatDispatch {
    for (nm in [PROBE_OWNED, PROBE_UNOWNED]) {
        register_decode_override(nm, @@decode_declines)
        register_mtp_verify_rows_override(nm, @@probe_rows)
        register_mtp_cold_override(nm, @@probe_cold)
    }
    register_mtp_seat_owner(PROBE_OWNED, @@probe_owner)
    g_probe_owns = owns
    g_probe_seat_calls = 0l
    let prev = active_decode_override()
    select_decode_override(name)
    var m = Model()
    var s : Session
    s.mtp_pre_drawn = true
    var out : SeatDispatch
    try {
        var acc = 0l
        mtp_spec_eval(m, s, 1l, acc)
    } recover {
        out.cpu++
    }
    try {
        mtp_spec_round(m, s, 1l)
    } recover {
        out.cpu++
    }
    var sessions : array<Session?>
    let toks : array<int64>
    var accepted : array<int64>
    out.batch = mtp_spec_eval_batch(m, sessions, toks, accepted)
    out.rows = mtp_verify_rows_cap(m)
    out.cold = mtp_round_cold_seat(m, s, 1l, 1l)
    select_decode_override(prev)
    for (nm in [PROBE_OWNED, PROBE_UNOWNED]) {
        unregister_decode_override(nm)
    }
    out.seat = g_probe_seat_calls
    delete s
    delete m
    delete accepted
    return out
}

[test(description = "`resident_claim_of` serves a call on the armed model's planes, declines one on a model holding its host planes or any call while the driver is not armed, and refuses one on another model holding no host plane, an armed key of 0 holding no model")]
def test_resident_claim_of(t : T?) {
    t |> run("the armed driver serves its own model, leaves a CPU-home model to the CPU chain and refuses an unheld discrete-home model") @(t : T?) {
        let own = resident_claim_of(true, 7ul, 7ul, false)
        t |> success(own == ResidentClaim.serves, "the armed model's call is served ({own})")
        let cpu_home = resident_claim_of(true, 7ul, 9ul, true)
        t |> success(cpu_home == ResidentClaim.declines, "a model holding its host planes is the CPU chain's ({cpu_home})")
        let unheld = resident_claim_of(true, 7ul, 9ul, false)
        t |> success(unheld == ResidentClaim.refuses, "a model holding no host plane the driver does not hold is refused ({unheld})")
        let unarmed = resident_claim_of(false, 7ul, 7ul, false)
        t |> success(unarmed == ResidentClaim.declines, "with the driver not armed every call is the CPU chain's ({unarmed})")
        let none = resident_claim_of(true, 0ul, 0ul, false)
        t |> success(none == ResidentClaim.refuses, "an armed key of 0 holds no model, so a key of 0 is not served ({none})")
    }
}

[test(description = "Under a probe decode override the speculative seats are read only when its owner claims the model, returning the seat's rows cap and cold reason, while both round entries always open the common round")]
def test_mtp_seat_owner(t : T?) {
    t |> run("the speculative seats serve only a model the active decode override's owner claims; the round itself is the common one on every home") @(t : T?) {
        let refused = seat_dispatch(PROBE_OWNED, false)
        t |> equal(refused.seat, 0l, "an owner refusing the model reaches no seat")
        t |> equal(refused.cpu, 2l, "mtp_spec_eval and mtp_spec_round open the common round")
        t |> equal(refused.batch, 0l, "the batch tick steps each stream alone")
        t |> equal(refused.rows, 0l, "the verify-rows cap reads no cap")
        t |> equal(refused.cold, "", "the cold seat answers no reason")
        let unowned = seat_dispatch(PROBE_UNOWNED, true)
        t |> equal(unowned.seat, 0l, "seats registered with no owner are never read")
        t |> equal(unowned.cpu, 2l, "... and the common round runs")
        t |> equal(unowned.rows, 0l, "... reading no cap")
        let owned = seat_dispatch(PROBE_OWNED, true)
        t |> equal(owned.seat, 2l, "an owner claiming the model hands every seat read to its seat")
        t |> equal(owned.cpu, 2l, "the round entries still open the common round - no home registers a round of its own")
        t |> equal(owned.batch, 0l, "the batch tick steps each stream through the common round")
        t |> equal(owned.rows, 5l, "the verify-rows cap is the seat's answer")
        t |> equal(owned.cold, "the probe's own cold reason", "the cold reason is the seat's answer")
    }
}

//! the CPU round's opening on a session carrying an unconsumed landed pick, under the unowned probe override
[cold_path]
def private round_refuses_pick() : bool {
    register_decode_override(PROBE_UNOWNED, @@decode_declines)
    let prev = active_decode_override()
    select_decode_override(PROBE_UNOWNED)
    var m = Model()
    var s : Session
    land_pick(s, 3l)
    var refused = false
    try {
        var acc = 0l
        mtp_spec_eval(m, s, 1l, acc)
    } recover {
        refused = true
    }
    select_decode_override(prev)
    delete s
    delete m
    return refused
}

[test(description = "A landed pick is returned once by the next `sample_` over the logits argmax, a second landing before it panics and keeps the first, and the CPU round refuses a session with an unsampled pick")]
def test_land_pick(t : T?) {
    t |> run("a landed pick is the next sample_'s answer in place of a logits row, consumed once; a second landing before that, and a round opened on it, refuse") @(t : T?) {
        var s : Session
        s.logits |> resize(4)
        s.logits[2] = 9.0
        t |> equal(sample_(s, SamplingParams()), 2l, "with no pick landed the bare argmax reads the logits row")
        land_pick(s, 3l)
        t |> success(s.pick_ready, "the landing arms the pick")
        t |> equal(sample_(s, SamplingParams()), 3l, "the next sample_ returns the pick, whatever the logits row holds")
        t |> success(!s.pick_ready, "... and consumes it")
        t |> equal(sample_(s, SamplingParams()), 2l, "the sample_ after it reads the logits row again")
        land_pick(s, 5l)
        var refused = false
        try {
            land_pick(s, 6l)
        } recover {
            refused = true
        }
        t |> success(refused, "a second landing before a sample_ is refused: the first pick would be lost")
        t |> equal(s.pick_tok, 5l, "the refused landing left the first pick standing")
        delete s
        t |> success(round_refuses_pick(), "the CPU round's opening refuses a session whose landed pick nobody sampled")
    }
}

let private ROUND_SEATS = "mtp_round_probe"   //! a fake decode override claiming every model, with a draft, a verify and a rollback seat
let private ROUND_SEATS_NO_ROLLBACK = "mtp_round_probe_no_rollback"   //! ... and one with the draft and verify seats alone
let private ROUND_DIM = 4l
let private ROUND_CONV = 6l   //! the shell's conv history floats: what a snapshot must size its buffer to
let private ROUND_STATE = 8l
let private ROUND_TOKEN = 3l
var private g_round_pick = 5l   //! the fake draft's token
var private g_round_truth = 5l   //! the fake verify's row-0 pick: the draft accepts, any other token rejects
var private g_round_rollback_ok = true
var private g_round_draft_calls = 0l
var private g_round_verify_calls = 0l
var private g_round_rollback_calls = 0l

[unused_argument(t)]
def private round_owner(t : Model) : bool => true

[unused_argument(t, s, token, pos, pick_only)]
def private round_draft(t : Model; var s : Session; token, pos : int64; pick_only : bool) : int64 {
    g_round_draft_calls++
    return g_round_pick
}

//! the fake verify: serves, every row's pick landed (row 0's `g_round_truth`), every row's hidden a constant row in `mtp_hrows`
//! (row 0's copied to `mtp_h0` as the real seat does), the carry's watermark past its rows as the real seat leaves it
[unused_argument(toks, pick_only)]
def private round_verify(t : Model; var s : Session; toks : array<int64>; n, pos : int64; pick_only : bool) : bool {
    g_round_verify_calls++
    s.mtp_h_pos1 = pos + n
    s.mtp_picks |> resize(n)
    s.mtp_picks[0] = g_round_truth
    for (i in range64(1l, n)) {
        s.mtp_picks[i] = 9l + i
    }
    let dim = t.config.dim
    s.mtp_hrows |> reserve(n * dim)
    s.mtp_hrows |> resize(n * dim)
    for (i in range64(n * dim)) {
        s.mtp_hrows[i] = 0.25
    }
    s.mtp_h0 |> resize(dim)
    copy_floats(s.mtp_hrows, 0l, s.mtp_h0, 0l, dim)
    return true
}

[unused_argument(t, s, pos, a)]
def private round_rollback(t : Model; var s : Session; pos, a : int64) : bool {
    g_round_rollback_calls++
    return g_round_rollback_ok
}

//! a NextN shell a round can open on: one head, a small width, room for the round's two rows; `recurrent` sets layer 0 recurrent
def private round_shell(recurrent : bool) : Model {
    var m = Model()
    m.config.n_layer_nextn = 1l
    m.config.n_layers = 1l
    m.config.dim = ROUND_DIM
    m.config.seq_len = 64l
    m.config.recr_mask = recurrent ? 1ul : 0ul
    return <- m
}

//! a session at position 1 with the carry's watermark there, the carry and the verify batch sized, and a recurrent state
//! sized so a snapshot has something to copy
def private round_session() : Session {
    var s <- Session(n_past = 1l, mtp_h_pos1 = 1l)
    s.mtp_h |> reserve(ROUND_DIM)
    s.mtp_h |> resize(ROUND_DIM)
    s.mtp_vbatch |> resize(2l)
    s.dn_conv_state |> reserve(ROUND_CONV)
    s.dn_conv_state |> resize(ROUND_CONV)
    s.dn_state |> reserve(ROUND_STATE)
    s.dn_state |> resize(ROUND_STATE)
    return <- s
}

//! the fake seats registered under both names, the counters zeroed, the round's outcome dialed: the draft `pick`, the verify's
//! row-0 `truth`, the rollback seat's answer
def private round_seats_arm(pick, truth : int64; rollback_ok : bool) {
    for (nm in [ROUND_SEATS, ROUND_SEATS_NO_ROLLBACK]) {
        register_decode_override(nm, @@decode_declines)
        register_mtp_seat_owner(nm, @@round_owner)
        register_mtp_draft_override(nm, @@round_draft)
        register_mtp_verify_override(nm, @@round_verify)
    }
    register_mtp_rollback_override(ROUND_SEATS, @@round_rollback)
    g_round_pick = pick
    g_round_truth = truth
    g_round_rollback_ok = rollback_ok
    g_round_draft_calls = 0l
    g_round_verify_calls = 0l
    g_round_rollback_calls = 0l
}

//! one round of `ROUND_TOKEN` on `s` under the fake override `name`: the panic's text, "" where none fired
[cold_path]
def private round_under(name : string; var s : Session; m : Model; var hit : bool&) : string {
    let prev = active_decode_override()
    select_decode_override(name)
    let why = panic_text() $ {
        var acc = 0l
        hit = mtp_spec_eval(m, s, ROUND_TOKEN, acc)
    }
    select_decode_override(prev)
    return why
}

[test(description = "The speculative round fails closed on fake seats: a pick ask beside a sampled walk panics before any draft, and a rollback seat declining after a served verify panics naming the override")]
def test_mtp_round_panics(t : T?) {
    t |> run("the round's fail-closed exits on a Model shell: a pick ask beside a sampled walk panics before any draft; a rollback seat declining after its verify seat served panics naming the override") @(t : T?) {
        round_seats_arm(5l, 7l, false)
        var m <- round_shell(true)
        var s <- round_session()
        var sp = SamplingParams(temp = 0.7)
        s.spec_params = unsafe(addr(sp))
        s.pick_asked = true
        var hit = false
        let asked = round_under(ROUND_SEATS, s, m, hit)
        to_log(LOG_INFO, "pick ask beside a sampled walk: {empty(asked) ? "no panic" : asked}\n")
        t |> success(contains(asked, "asked for a pick") && contains(asked, "sample"), "a pick ask beside a sampled walk panics, naming both: '{asked}'")
        t |> equal(g_round_draft_calls, 0l, "the panic fired before the draft")
        s.spec_params = null
        s.pick_asked = false
        let declined = round_under(ROUND_SEATS, s, m, hit)
        to_log(LOG_INFO, "rollback seat declining after a served verify: {empty(declined) ? "no panic" : declined}\n")
        t |> success(contains(declined, "rollback seat declined a reject after its verify seat served") && contains(declined, ROUND_SEATS), "the reject panics naming the override whose rollback seat declined: '{declined}'")
        t |> equal(g_round_verify_calls, 1l, "the verify seat served the round")
        t |> equal(g_round_rollback_calls, 1l, "the rollback seat was asked once and declined")
        delete s
        delete m
    }
}

[test(description = "On fake seats a recurrent round without a rollback seat takes the CPU snapshot sized to the state, a plain one takes none, and a serving rollback seat rolls a reject back and re-seeds the carry from row 0")]
def test_mtp_verify_snapshot(t : T?) {
    t |> run("mtp_verify_two's snapshot on a Model shell: a recurrent model with a verify seat that serves and no rollback seat takes the CPU snapshot before the seat, a non-recurrent one skips it, and a rollback seat that serves takes none - the reject rolling back through it and re-seeding the carry from row 0") @(t : T?) {
        round_seats_arm(5l, 5l, true)
        var m <- round_shell(true)
        var s <- round_session()
        var hit = false
        let why = round_under(ROUND_SEATS_NO_ROLLBACK, s, m, hit)
        t |> success(empty(why), "the round completed ({why})")
        t |> success(hit, "the fake verify's row-0 pick is the draft: the round accepted")
        t |> equal(s.n_past, 3l, "an accept commits the token and the draft")
        t |> equal(long_length(s.mtp_snap.conv), ROUND_CONV, "recurrent, no rollback seat: the CPU snapshot ran before the seat - its conv buffer sized to the history")
        t |> equal(long_length(s.mtp_snap.state), ROUND_STATE, "... and its state buffer to the state")
        t |> equal(g_round_verify_calls, 1l, "the verify seat served")
        delete s
        delete m
        var plain <- round_shell(false)
        var ps <- round_session()
        let why_plain = round_under(ROUND_SEATS_NO_ROLLBACK, ps, plain, hit)
        t |> success(empty(why_plain) && hit, "the non-recurrent round completed and accepted ({why_plain})")
        t |> equal(long_length(ps.mtp_snap.conv), 0l, "non-recurrent: no snapshot - nothing to restore")
        round_seats_arm(5l, 7l, true)
        let why_reject = round_under(ROUND_SEATS_NO_ROLLBACK, ps, plain, hit)
        t |> success(empty(why_reject) && !hit, "the non-recurrent reject completed ({why_reject})")
        t |> equal(g_round_rollback_calls, 0l, "a non-recurrent reject never reaches a rollback seat")
        t |> equal(ps.n_past, 4l, "the reject commits the token alone: one row past the accepted round's position")
        delete ps
        delete plain
        round_seats_arm(5l, 7l, true)
        var rm <- round_shell(true)
        var rs <- round_session()
        let why_rolled = round_under(ROUND_SEATS, rs, rm, hit)
        t |> success(empty(why_rolled) && !hit, "the recurrent reject through a serving rollback seat completed ({why_rolled})")
        t |> equal(g_round_rollback_calls, 1l, "the rollback seat served the reject")
        t |> equal(long_length(rs.mtp_snap.conv), 0l, "a rollback seat behind the verify seat: no snapshot was taken")
        t |> equal(rs.n_past, 2l, "the reject commits the token alone")
        t |> equal(rs.mtp_h_pos1, 2l, "the carry's watermark sits at the token's row")
        t |> equal(rs.mtp_h[0], 0.25, "the carry re-seeds from the verify's row-0 hidden")
        delete rs
        delete rm
    }
}

//! the shape arms that keep a short window off the token command's peel, one at a time on a dense shell that fits
[test(description = "`rdec_peel_shape_why` fits dense, NextN and per-layer-embedding shells, names a hyper-connection chain and a recurrent model without the in-order rows command, and no unarmed model takes the segmented window")]
def test_peel_shape_arms(t : T?) {
    t |> run("the peel's shape arms name the hyper-connection chain, the per-layer embedding and the recurrent state apart; a NextN head fits") @(t : T?) {
        var fits <- shell(2l, 0ul)
        t |> equal(rdec_peel_shape_why(fits.config), "", "a dense shell fits the peel")
        var nextn <- shell(2l, 0ul)
        nextn.config.n_layer_nextn = 1l
        t |> equal(rdec_peel_shape_why(nextn.config), "", "a NextN head fits the peel: the token commands draft off the head")
        var hc <- shell(2l, 0ul)
        hc.config.hyper_conn = true
        t |> equal(rdec_peel_shape_why(hc.config), "a hyper-connection chain", "a hyper-connection chain keeps the chain")
        var ple <- shell(2l, 0ul)
        ple.config.n_embd_per_layer = 64l
        t |> equal(rdec_peel_shape_why(ple.config), "", "a per-layer embedding fits the peel: the token commands carry the side rows")
        var recr <- shell(2l, 1ul)
        let recr_why = rdec_token_seq_installed() ? "" : "a recurrent model (no in-order rows command installed)"
        t |> equal(rdec_peel_shape_why(recr.config), recr_why, "a recurrent state keeps the chain unless the in-order rows command is installed")
        t |> success(!gpu_device_prefill_segments_(fits), "with no driver armed on it, no model's device-home tick takes the segmented window")
        delete fits
        delete nextn
        delete hc
        delete ple
        delete recr
    }
}

//! gemma-4-26B-A4B's attention geometry on a shell: thirty layers, every sixth global (two kv heads of 512), the other twenty-five
//! sliding over 1024 positions (eight kv heads of 256)
def private gemma4_26b_shell() : Model {
    var m <- shell(30l, 0ul)
    m.config.sliding_window = 1024l
    m.config.swa_pattern = 6l
    m.config.head_size = 512l
    m.config.n_kv_heads = 2l
    m.config.head_size_swa = 256l
    m.config.n_kv_heads_swa = 8l
    m.config.n_heads = 16l
    return <- m
}

let private HOUSE_26B_FLAT_PLAN_MB = 39949l   //! the 26B UD-IQ3_XXS's strict 32768 x 4 plan with every mirror row flat, read on the pod's 32 GB card
let private HOUSE_32GB_ROOM_MB = 28527l       //! that card's plan room, read in the same load log

let private RING_CELL_WINDOW = 512l   //! the ring cells' prompt window: the rows a sliding ring holds past its window

//! the sliding layers' rings in the plan (`../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring`): on the 26B at 32768 positions over four
//! regions - the house shape - a sliding layer holds its window and the window chain's rows (pinned at 512 here), rounded to 64, and a
//! global layer every position; the flat pin charges every layer the whole context, and the ring bytes are what the context does not
//! scale; the pod's flat plan less the flat mirror plus the ringed one fits that card's room
[test(description = "On a gemma-4-26B shell at 32768 x 4 the sliding rings hold 1536 rows a layer, the ringed mirror is under a seventh of the flat one, and the house flat plan re-costed with rings fits the 32 GB card's room")]
def test_resident_ring_mirror(t : T?) {
    t |> run("the 26B's mirror at 32768 x 4 under the rings: 1536 rows a sliding layer, every position a global one") @(t : T?) {
        var m <- gemma4_26b_shell()
        let window_was = pf_window_rows_pin()
        set_pf_window_rows_pin(RING_CELL_WINDOW)
        with_gpu_kv_ring(1) {
            t |> equal(kv_ring_rows(m.config, 0l, 32768l, 512l), 1536l, "a sliding layer: its 1024-position window and the 512 rows a window writes")
            t |> equal(kv_ring_rows(m.config, 5l, 32768l, 512l), 0l, "a global layer keeps every position")
            t |> equal(kv_ring_rows(m.config, 0l, 1536l, 512l), 0l, "a ring that would reach the context keeps every position")
            t |> equal(kv_ring_rows(m.config, 0l, 32768l, 100l), 1152l, "the slack rounds the ring up to the tiles' 64-row step")
            t |> equal(resident_layer_ring(m, 0l, 32768l), 1536l, "the plan's ring: the window chain's 512 rows of slack")
            let sliding_units = 25l * 1536l * 2048l
            let global_units = 5l * 32768l * 1024l
            t |> equal(resident_ring_bytes(m, 32768l, KVDtype.f16, 4l), 2l * 4l * sliding_units * 2l, "the rings' bytes: both sides of every region, f16")
            let ringed = resident_mirror_bytes(m, 32768l, KVDtype.f16, 4l)
            t |> success(ringed >= 2l * 4l * (sliding_units + global_units) * 2l, "the ringed mirror charges every row it seats ({ringed >> 20l} MB)")
            set_gpu_kv_ring(0)
            let flat = resident_mirror_bytes(m, 32768l, KVDtype.f16, 4l)
            t |> equal(resident_ring_bytes(m, 32768l, KVDtype.f16, 4l), 0l, "control: the flat pin rings nothing")
            t |> success(flat >= 2l * 4l * 32768l * (25l * 2048l + 5l * 1024l) * 2l, "the flat mirror charges the whole context on every layer ({flat >> 20l} MB)")
            to_log(LOG_INFO, "26B at 32768 x 4, f16: the ringed mirror {ringed >> 20l} MB against {flat >> 20l} MB flat\n")
            t |> success(ringed * 7l < flat, "the rings cut the mirror past seven times ({ringed >> 20l} MB against {flat >> 20l} MB)")
            let rest = HOUSE_26B_FLAT_PLAN_MB - (flat >> 20l)
            t |> success((ringed >> 20l) + rest < HOUSE_32GB_ROOM_MB,
                "the house plan fits the 32 GB card's room under the rings: {(ringed >> 20l) + rest} MB of {HOUSE_32GB_ROOM_MB} (flat {HOUSE_26B_FLAT_PLAN_MB})")
        }
        set_pf_window_rows_pin(window_was)
        delete m
    }
}

//! the decline mapping the image at `path` as the home of `tag` raises (empty where it maps), and whether it mapped
def private lane_map(path, tag : string) : tuple<why : string; mapped : bool> {
    var mapped = false
    let why = panic_text() $ {
        var back = Model()
        mapped = load_model_image(path, back, tag)
        delete back
    }
    return (why = why, mapped = mapped)
}

//! the ring pin sits outside a trimmed vulkan lane's identity (`../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint`): it moves the
//! mirror the plan charges, the plan a lane's map asks again, and no byte of the image - so a lane mapped by name declines under
//! the run's knobs and names the pin among the knobs its identity leaves out
[test(description = "The KV ring pin leaves a trimmed vulkan lane's image identity unchanged while moving its planned mirror, and mapping a trimmed lane declines naming the ring pin, a planar shell mapping cleanly on the CPU home as control")]
def test_trim_lane_ring_pin(t : T?) {
    t |> run("the ring pin moves the plan a trimmed lane's map asks again, never the lane's identity, and the map's decline names it") @(t : T?) {
        var m <- gemma4_26b_shell()
        var ids : array<string>
        var mirrors : array<int64>
        let window_was = pf_window_rows_pin()
        set_pf_window_rows_pin(RING_CELL_WINDOW)
        for (pin in [1, 0]) {
            with_gpu_kv_ring(pin) {
                ids |> push(image_identity(moe_gpu_bake_tag()))
                mirrors |> push(resident_mirror_bytes(m, 32768l, KVDtype.f16, 4l))
            }
        }
        set_pf_window_rows_pin(window_was)
        t |> equal(ids[0], ids[1], "the lane's identity reads the same under either pin: the image holds no K/V row")
        t |> success(mirrors[0] * 7l < mirrors[1], "the plan charges the ringed mirror under one pin and the flat one under the other ({mirrors[0] >> 20l} MB against {mirrors[1] >> 20l} MB)")
        var terr = ""
        let stem = path_join(temp_directory(terr), "dasllama_trim_lane_ring_{ref_time_ticks()}")
        for (trimmed in [true, false]) {
            let path = trimmed ? "{stem}.vulkan.dlim" : "{stem}.dlim"   //! the trimmed shell a vulkan lane, the planar one the CPU's
            var lane = Model()
            lane.arch = "llama"
            lane.quant = QuantMode.q8
            lane.config.n_layers = 2l
            lane.planes_trimmed = trimmed
            t |> success(save_model_image(lane, path), "a {trimmed ? "trimmed" : "planar"} shell's image saves")
            var r = (why = "", mapped = false)
            if (trimmed) {
                r = lane_map(path, "")
            } else {
                with_cpu_home_() {   //! the planar shell is a CPU image: the CPU home maps it, in its own turn
                    r = lane_map(path, "")
                }
            }
            let why = r.why
            let mapped = r.mapped
            if (trimmed) {
                t |> success(find(why, "is a vulkan lane the whole-model driver does not serve this run") >= 0
                    && find(why, "DASLLAMA_GPU_KV_RING / set_gpu_kv_ring") >= 0 && find(why, "sit outside the lane's identity") >= 0, "the trimmed lane's map declines under this run's knobs, naming the ring pin: {why}")
            } else {
                t |> success(empty(why) && mapped, "control: the planar shell maps with no decline ({why})")
            }
            delete lane
            remove(path)
        }
        delete ids
        delete mirrors
        delete m
    }
}

//! a two-layer planar shell's image - the CPU home's - saved at `path`
def private planar_shell_image(t : T?; path : string) {
    var shell = Model()
    shell.arch = "llama"
    shell.quant = QuantMode.q8
    shell.config.n_layers = 2l
    t |> success(save_model_image(shell, path), "the planar shell's image saves")
    delete shell
}

//! `blk` under Metal mode `mode`, the Metal home it found put back however `blk` leaves
def private with_metal_mode(mode : MetalMode; blk : block<() : void>) {
    let seat = metal_home_seat()
    set_metal_mode(mode)
    with_put_back($ {
        restore_metal_home(seat)
    }, blk)
}

//! a planar shell's image - the CPU home's - asked onto a GPU home: the map fails naming that a CPU-home image arms no GPU
//! home (`cpu_image_arm_refused`), the same file's `planar_only` load is the CPU home's and maps it, as `with_cpu_home_` does
[test(description = "With a GPU home asked, mapping a planar shell's CPU-home image fails naming that a CPU-home image cannot arm a GPU home, while its planar_only load and its map under with_cpu_home_ both map it cleanly")]
def test_cpu_image_arm_refused(t : T?) {
    own_load("loads a copy of the file that the cell itself writes: a planar shell image, no model file")
    t |> run("a CPU-home image never arms a GPU home: the map refuses by name, planar_only loads it on the CPU home") @(t : T?) {
        var terr = ""
        let path = path_join(temp_directory(terr), "dasllama_cpu_image_arm_{ref_time_ticks()}.dlim")
        planar_shell_image(t, path)
        let want0 = g_gpu_want
        var want = want0
        want.auto_tier = true
        set_gpu_tier_want_(want)
        if (!gpu_want_auto()) {
            t |> skip("DASLLAMA_GPU turns every GPU home off in this environment: no home is asked, so nothing reaches the arm")
        } else {
            let r = lane_map(path, "")   //! the CPU tag by name: past the open, the arm refuses it
            t |> success(!r.mapped && find(r.why, "this is the CPU home's image") >= 0,
                "the map with a GPU home asked fails by name: '{r.why}'")
            var mapped = false
            let why = panic_text() $ {
                var m <- load_model_cached(path, QuantMode.q8, [planar_only = true])
                mapped = m.image_map != null
                delete m
            }
            t |> success(empty(why) && mapped, "control: the planar_only load maps it on the CPU home ({why})")
        }
        set_gpu_tier_want_(want0)
        var c = (why = "", mapped = false)
        with_cpu_home_() {
            c = lane_map(path, "")
        }
        t |> success(empty(c.why) && c.mapped, "control: the CPU home maps it ({c.why})")
        remove(path)
    }
}

//! the image at `path` with its meta layout fingerprint flipped: a map that reads the meta declines it, one that refuses the image's
//! home first never gets there
def private flip_layout_fingerprint(path : string) {
    var inscope bytes : array<uint8>
    bytes |> resize(int64(stat(path).size))
    fopen(path, "rb") $(f) {
        long_fread(f, bytes)
    }
    bytes[IMAGE_LAYOUT_FP_AT] = uint8(0xFF - int(bytes[IMAGE_LAYOUT_FP_AT]))
    fopen(path, "wb") $(f) {
        long_fwrite(f, bytes)
    }
}

let private IMAGE_LAYOUT_FP_AT = 48l   //! the header's meta layout fingerprint (`load_image`'s second gate, after the home's)

//! `blk` with this build's GPU home asked: Metal on a das_metal build, else the discrete home's want - each put back after; the
//! box's skip said where no GPU home answers an image tag
def private with_gpu_image_home(t : T?; blk : block<() : void>) {
    let want0 = g_gpu_want
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_metal_mode(MetalMode.required) {
            invoke(blk)
        }
    } else {
        var want = want0
        want.auto_tier = true
        set_gpu_tier_want_(want)
        if (empty(asked_image_tag())) {
            t |> skip("no GPU home answers an image tag on this box: nothing asks another home's image")
        } else {
            invoke(blk)
        }
        set_gpu_tier_want_(want0)
    }
}

//! a CPU-home image mapped with the default tag under a GPU home's ask refuses by the image's home before its meta is read: the
//! same image with its meta fingerprint flipped still refuses by home, where the CPU home's map reads the meta and declines it
[test(description = "Under a GPU home's ask, mapping a CPU-home image with load_model_image's default tag refuses naming both homes before the image's meta is read - an image whose meta layout fingerprint is flipped refuses the same way - while the CPU home's map of that image reads the meta and declines it with no refusal (the control)")]
def test_default_tag_refuses_before_meta(t : T?) {
    own_load("loads a copy of the file that the cell itself writes: a planar shell image, no model file")
    t |> run("the default tag is the asked home's: another home's image refuses at the open") @(t : T?) {
        let path = path_join(test_temp_dir(), "dasllama_default_tag_{ref_time_ticks()}.dlim")
        planar_shell_image(t, path)
        flip_layout_fingerprint(path)
        with_gpu_image_home(t) {
            var mapped = false
            let why = panic_text() $ {
                var back = Model()
                mapped = load_model_image(path, back)
                delete back
            }
            t |> success(!mapped && find(why, "this is the CPU home's image") >= 0,
                "the open refuses the CPU image by its home, the meta unread: '{why}'")
        }
        var c = (why = "", mapped = false)
        with_cpu_home_() {
            c = lane_map(path, "")
        }
        t |> success(empty(c.why) && !c.mapped, "control: the CPU home's map reads the meta and declines the flipped fingerprint ({c.why})")
        remove(path)
    }
}

[test(description = "`asked_image_tag` answers the home a load asks: Metal's tag under a Metal mode, the CPU's \"\" inside the CPU-home scope and for a planar_only load under that same mode, and \"\" with no GPU home asked")]
def test_asked_image_tag_arms(t : T?) {
    t |> run("each arm of the asked home's tag") @(t : T?) {
        if (get_metal_mode() == MetalMode.off && moe_gpu_bake_tag() == "") {
            t |> equal(asked_image_tag(), "", "no GPU home asked: the CPU's tag")
        }
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_mode(MetalMode.required) {
                t |> equal(asked_image_tag(), METAL_IMAGE_TAG, "a Metal mode asks the Metal image")
                t |> equal(asked_image_tag(true), "", "a planar_only load asks the CPU image under it")
                with_cpu_home_() {
                    t |> equal(asked_image_tag(), "", "inside the CPU-home scope nothing asks a GPU home")
                }
            }
        } else {
            with_cpu_home_() {
                t |> equal(asked_image_tag(), "", "inside the CPU-home scope nothing asks a GPU home")
            }
            t |> equal(asked_image_tag(true), "", "a planar_only load asks the CPU image")
        }
    }
}

[test(description = "`kv_ring_floor_check` continues a call at or past the session's ring floor, panics on one under it, and a start at 0 clears the floor so the same call then continues")]
def test_kv_ring_floor_check(t : T?) {
    t |> run("a call at or past the ring floor continues, one under it panics, and a start at 0 rebuilds the history and clears the floor") @(t : T?) {
        var s : Session
        s.kv_ring_floor = 6l
        t |> success(empty(panic_text() $ { kv_ring_floor_check(s, 8l) }), "a call past the floor continues")
        t |> success(empty(panic_text() $ { kv_ring_floor_check(s, 6l) }), "a call at the floor continues")
        t |> equal(s.kv_ring_floor, 6l, "and leaves the floor standing")
        t |> success(!empty(panic_text() $ { kv_ring_floor_check(s, 3l) }), "a call under the floor panics: the ring holds no window under it")
        t |> success(empty(panic_text() $ { kv_ring_floor_check(s, 0l) }), "a start at 0 continues nothing")
        t |> equal(s.kv_ring_floor, 0l, "and clears the floor")
        t |> success(empty(panic_text() $ { kv_ring_floor_check(s, 3l) }), "so the same call at 3 continues the rebuilt history (the control)")
        delete s
    }
}

[test(description = "The host-layers pin reads back, lifts on a negative and restores as found, and `resident_host_layers_want` passes an ask capped at the routed count only where the plain split form takes the model")]
def test_resident_host_layers_pin(t : T?) {
    t |> run("the host-layers pin: set reads back, a negative lifts it, zero pins the plan's own count, put back as found") @(t : T?) {
        let pin0 = gpu_host_layers_pin_()
        set_gpu_host_layers_(3l)
        t |> equal(gpu_host_layers_pin_(), 3l, "a pin of 3 reads back")
        set_gpu_host_layers_(-7l)
        t |> equal(gpu_host_layers_pin_(), HOST_LAYERS_UNPINNED, "a negative ask lifts the pin")
        set_gpu_host_layers_(0l)
        t |> equal(gpu_host_layers_pin_(), 0l, "zero is a pin - the plan's own count over the environment's ask")
        set_gpu_host_layers_(pin0)
        t |> equal(gpu_host_layers_pin_(), pin0, "the pin put back reads as found")
    }
    t |> run("the host-layer count an ask puts to the plan: none for no ask, capped at the routed layers where the plain split form takes the model, none where it does not") @(t : T?) {
        var c = Config()
        c.n_expert = 64l
        c.n_expert_used = 4l
        let plain = rdec_hc_installed()   //! the split seats sit on the Vulkan tier; without them no ask applies
        t |> equal(resident_host_layers_want(c, 24l, 0l), -1l, "no ask leaves the plan its own count")
        t |> equal(resident_host_layers_want(c, 24l, 4l), plain ? 4l : -1l, "an ask under the routed count passes whole where the split form takes the model")
        t |> equal(resident_host_layers_want(c, 24l, 40l), plain ? 24l : -1l, "an ask past the routed count is capped at it")
        var hc = Config()
        hc.n_expert = 512l
        hc.n_expert_used = 10l
        hc.hyper_conn = true
        t |> equal(resident_host_layers_want(hc, 24l, 4l), -1l, "a hyper-connection model takes no ask: every routed layer serves on the host regardless")
        let dense = Config()
        t |> equal(resident_host_layers_want(dense, 0l, 4l), -1l, "a dense model takes no ask")
    }
}

//! the E-series pre-step's shape gates: Metal's `metal_ple_dev_ok` serves any model dim on either projection form, any ple width,
//! and a table bound on its own format's blocks, naming a table off them; Vulkan's bf16 projection takes the word-pair stamp at an
//! even dim and base and the halfword stamp off them (`gk_half_pairs`); the Vulkan window names a width no f16 tile walks
[test(description = "`metal_ple_dev_ok` serves any dim and ple width and names a PLE table off its format's blocks by offset and block, `gk_half_pairs` needs an even dim and base, and the Vulkan window names a row width no f16 tile walks")]
def test_ple_proj_dim_gates(t : T?) {
    t |> run("the pre-step's shapes on each home") @(t : T?) {
        var m = Model()
        m.config.n_layers = 2l
        m.config.n_embd_per_layer = 256l
        m.metal_blob = true
        m.ple_model_bf16 = true
        m.config.dim = 1536l
        t |> success(metal_ple_dev_ok(m), "the bf16 rows serve an even dim (the E2B's 1536)")
        m.config.dim = 1537l
        t |> success(metal_ple_dev_ok(m), "... and an odd one")
        m.ple_model_bf16 = false
        t |> success(metal_ple_dev_ok(m), "the f32 rows serve a dim off the float4 lattice")
        m.config.n_embd_per_layer = 2048l
        t |> success(metal_ple_dev_ok(m), "a ple width past 1024 serves")
        m.config.n_embd_per_layer = 48l
        t |> success(metal_ple_dev_ok(m), "... and one off the 32-lane step")
        m.config.n_embd_per_layer = 0l
        t |> equal(metal_ple_pre_unserved(m), "", "a model with no PLE has nothing to decline")
        t |> success(!metal_ple_dev_ok(m), "... and no device pre-step")
        m.config.n_embd_per_layer = 48l
        m.ple_emb_fmt = KqFmt.q51
        m.ple_emb_off = 96l
        t |> success(metal_ple_dev_ok(m), "a per-32 table off a superblock serves on its own blocks (96 elements a row at 96)")
        m.ple_emb_off = 112l
        let off = metal_ple_pre_unserved(m)
        t |> success(find(off, "PLE table") >= 0 && find(off, "q51") >= 0 && find(off, "112") >= 0 && find(off, "32-element") >= 0,
            "... a base off them is named by site, format, offset and block: '{off}'")
        t |> success(!metal_ple_dev_said("decode", m), "the driver's verdict is the predicate's")
        m.ple_emb_off = 0l
        m.config.n_embd_per_layer = 40l
        t |> success(find(metal_ple_pre_unserved(m), "80 elements a row") >= 0, "... and a row off them")
        m.ple_emb_fmt = KqFmt.k4
        m.config.n_embd_per_layer = 128l
        t |> success(metal_ple_dev_ok(m), "a superblock table on its superblocks serves (256 elements a row)")
        m.ple_emb_off = 32l
        t |> success(find(metal_ple_pre_unserved(m), "256-element") >= 0, "... off them is named at the superblock")
        t |> success(gk_half_pairs(1536l, 0l), "the bf16 rows step word pairs at an even dim (the E2B's 1536)")
        t |> success(!gk_half_pairs(1537l, 0l), "... and halfwords at an odd one")
        t |> success(!gk_half_pairs(1536l, 3l), "... or off an odd base")
    }
    t |> run("the window's projection names a row width no f16 tile walks") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            var shell = GpuState(coopmat_mode = COOPMAT_CM2, msr = 1l << 20l)   //! a cm2 device shell
            var live = g_gpu
            g_gpu = unsafe(addr(shell))
            let dim = int64(F16G_BK) * F16G_SPLIT
            t |> equal(ple_proj_gemv_why(dim, 256l), "", "the control: a width on the cm2 tile's k chunks takes the tile")
            t |> success(find(ple_proj_gemv_why(dim + 1l, 256l), "no f16 tile serves it") >= 0,
                "an off-lattice width names the tile")
            g_gpu = live
        } else {
            t |> skip("no dasVulkan module on this build")
        }
    }
}

//! the window's f32 per-layer rows: the staged tile on its k step under the knob, the scalar tile off either; the gate's k chunks
//! fit the split-k scratch; the resident projection's f16 rows take the halfword stamp at an odd dim
[test(description = "On a Vulkan shell the f32 PLE rows take the staged tile only with the knob on, dims on the 32 k step and subgroup 32, `pf_f32_split` never splits past the scratch, and odd dims take the f16 halfword stamp")]
def test_ple_f32_tile_gates(t : T?) {
    t |> run("the window's f32 per-layer rows take the staged tile only on its k step") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            var shell = GpuState(coopmat_mode = COOPMAT_CM2, has_coopmat = true, subgroup_size = 32l)   //! a KHR-capable shell at subgroup 32
            var live = g_gpu
            g_gpu = unsafe(addr(shell))
            t |> success(ple_f32_tile_ok(1536l, 256l, true), "the control: the E2B's dim and ple take the staged tile")
            t |> success(!ple_f32_tile_ok(1536l, 256l, false), "... and the knob off (DASLLAMA_VK_PLE_F32_TILE=0) keeps the scalar f32 tile")
            let roomy = 1l << 30l
            t |> equal(pf_f32_split(1536l, 512l, 256l, roomy), 6l, "the E2B gate's K 1536 splits six ways, a chunk of 256 each")
            t |> equal(pf_f32_split(2560l, 512l, 256l, roomy), 5l, "the E4B gate's K 2560 five ways, the most chunks of 512 cm2_chunk admits")
            t |> equal(pf_f32_split(256l, 512l, 256l, roomy), 1l, "the projection's K 256 runs whole")
            t |> equal(pf_f32_split(1536l, 512l, 256l, 3l * 512l * 256l * 4l), 3l, "a scratch of three 512-row partial planes cuts the E2B gate to three chunks")
            t |> equal(pf_f32_split(1536l, 512l, 256l, 512l * 256l * 4l), 1l, "... one plane's room runs it whole - never a split past the scratch")
            t |> success(!ple_f32_tile_ok(1544l, 256l, true), "a dim off the 32-deep k step keeps the scalar f32 tile (its last row read would pass the plane)")
            t |> success(!ple_f32_tile_ok(1536l, 48l, true), "... and so does a ple width off it")
            shell.subgroup_size = 64l
            t |> success(!ple_f32_tile_ok(1536l, 256l, true), "... and a wave64 device, which has no KHR kq tile")
            t |> success(!ple_proj_hw(1536l), "the resident projection's f16 rows take the word-pair stamp at the E2B's even dim")
            t |> success(ple_proj_hw(1537l), "... and the halfword stamp at an odd one")
            g_gpu = live
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "On a Vulkan device shell the indexer's selection in parts takes 1,024 invocations a workgroup and subgroups of 32, and a prompt window's rows select in parts from four of them on, no more than the scratch's 512 rows a launch where the score plane holds more")]
def test_vk_qsa_parts_gates(t : T?) {
    t |> run("the selection in parts: its device, and a window's parts and rows a launch") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            var shell = GpuState(max_wg_invocations = 1024l, subgroup_size = 32l)
            var live = g_gpu
            g_gpu = unsafe(addr(shell))
            t |> success(qsa_select_parts_device_fits(), "the control: 1,024 invocations in subgroups of 32 take it")
            shell.subgroup_size = 64l
            t |> success(!qsa_select_parts_device_fits(), "subgroups of 64 decline")
            shell.subgroup_size = 32l
            shell.max_wg_invocations = 1023l
            t |> success(!qsa_select_parts_device_fits(), "... and so does a device under 1,024 invocations a workgroup")
            g_gpu = live
            let split = @@(seat_parts, cap : int64) : int2 {
                let shape = pf_qsa_select_shape(seat_parts, 1l << 28l, cap, 2048l)
                return int2(int(shape.parts), int(shape.rows))
            }
            t |> equal(split |> invoke(33l, 4l * 8192l), int2(4, 512), "four parts select in parts, 512 rows a launch of the 2048 the plane holds")
            t |> equal(split |> invoke(33l, 33l * 8192l), int2(33, 248), "33 parts take the 248 rows the plane holds")
            t |> equal(split |> invoke(33l, 3l * 8192l), int2(1, 2048), "three parts select on one workgroup a row, the window whole")
            t |> equal(split |> invoke(1l, 4l * 8192l), int2(1, 2048), "... and so do four under a load holding one")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the h128 coopmat attention twin serves a KHR device at subgroup 32 alone: its fragment owners are 32-lane subgroups
[test(description = "On a Vulkan device shell `h128_twin_on` holds only for a coopmat device at subgroup 32, declining a wave64 device and one without coopmat")]
def test_h128_twin_gate(t : T?) {
    t |> run("the h128 twin declines a wave64 device") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            var shell = GpuState(coopmat_mode = COOPMAT_MM, has_coopmat = true, subgroup_size = 32l)   //! a KHR-only shell at subgroup 32
            var live = g_gpu
            g_gpu = unsafe(addr(shell))
            t |> success(h128_twin_on(), "the control: a coopmat device at subgroup 32 takes the twin")
            shell.subgroup_size = 64l
            t |> success(!h128_twin_on(), "a coopmat device at subgroup 64 (RDNA's wave64) takes the generic chunked tile")
            shell.subgroup_size = 32l
            shell.has_coopmat = false
            t |> success(!h128_twin_on(), "... and so does a device without coopmat")
            g_gpu = live
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the subgroup pin: the class pipelines run at DASLLAMA_VK_SUBGROUP where the device's own width differs and it can pin, and
//! the width-keyed routes read the pinned width
[test(description = "On the live Vulkan device the tier pins DASLLAMA_VK_SUBGROUP only where it differs from the device width and is pinnable, and the KHR kq tile and coopmat mode resolve at the pinned width")]
def test_vk_subgroup_pin(t : T?) {
    t |> run("a device whose own width differs from the knob's pins where it can, and the routes read the pin") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            let own = subgroup_properties(g_gpu.phys).subgroupSize
            let want = g_env_vulkan.vk_subgroup
            if (want <= 0l || uint(want) == own) {
                t |> equal(g_gpu.sg_pin, 0u, "the knob off, or a device already at its width ({int(own)}): no pin")
                t |> equal(g_gpu.subgroup_size, int64(own), "... and the tier runs at the device's own width")
            } elif (compute_subgroup_size_pinnable(g_gpu.phys, uint(want))) {
                t |> equal(g_gpu.sg_pin, uint(want), "a device at {int(own)} that can pin {want} pins it")
                t |> equal(g_gpu.subgroup_size, want, "... the tier runs at the pinned width")
                t |> equal(khr_kq_tile_on(), g_gpu.has_coopmat && want == 32l, "... and the KHR kq tile reads it")
                t |> equal(g_gpu.coopmat_mode != COOPMAT_SDOT4, g_gpu.has_coopmat && want == 32l,
                    "... and the coopmat mode resolved at the pinned width, not the device's own (a tile mode on a coopmat device)")
            } else {
                t |> equal(g_gpu.sg_pin, 0u, "a device at {int(own)} that cannot pin {want} runs at its own width")
                t |> equal(g_gpu.subgroup_size, int64(own), "... which the tier reads")
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "`vk_attn_wave` answers the pin where it is positive, else the SM count, else an AMD device's active compute units, else the placeholder ATTN_WAVE_UNKNOWN - never zero - and the live tier's wave is that rule's answer under this run's DASLLAMA_VK_ATTN_WAVE")]
def test_vk_attn_wave(t : T?) {
    t |> run("the rule") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            t |> equal(vk_attn_wave(36, 0, 0l), 36, "an SM count is the wave")
            t |> equal(vk_attn_wave(0, 40, 0l), 40, "no SM count: an AMD device's active compute units")
            t |> equal(vk_attn_wave(36, 40, 0l), 36, "the SM count ahead of the compute units")
            t |> equal(vk_attn_wave(0, 0, 0l), ATTN_WAVE_UNKNOWN, "a device that reports neither takes the placeholder")
            t |> equal(vk_attn_wave(36, 40, 64l), 64, "a positive pin ahead of both")
            t |> equal(vk_attn_wave(0, 0, 8l), 8, "... and ahead of the placeholder")
            t |> equal(vk_attn_wave(36, 0, -1l), 36, "a negative pin is no pin")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t |> run("the live tier's wave") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            t |> success(g_gpu.attn_wave > 0, "a live tier's wave is never zero ({g_gpu.attn_wave})")
            let pin = g_env_vulkan.vk_attn_wave
            if (pin > 0l) {
                t |> equal(g_gpu.attn_wave, int(pin), "this run's DASLLAMA_VK_ATTN_WAVE ({pin}) is the wave")
            } elif (g_gpu.sm_count > 0) {
                t |> equal(g_gpu.attn_wave, g_gpu.sm_count, "the device's SM count is the wave")
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the shared-memory cap pin: DASLLAMA_VK_WG_CAP lowers the cap the class gates read and never raises it
[test(description = "`vk_wg_cap` answers the device's shared-memory limit unless the pin is positive and lower, and the live tier's class gate and row-slab route read the cap this run's DASLLAMA_VK_WG_CAP gives")]
def test_vk_wg_cap_pin(t : T?) {
    t |> run("the pin lowers the cap and never raises it") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            t |> equal(vk_wg_cap(49152u, 0l), 49152u, "no pin: the device's limit")
            t |> equal(vk_wg_cap(49152u, 32768l), 32768u, "a pin under the device's limit is the cap")
            t |> equal(vk_wg_cap(32768u, 49152l), 32768u, "a pin over the device's limit leaves it")
            t |> equal(vk_wg_cap(32768u, 32768l), 32768u, "a pin at the device's limit leaves it")
            t |> equal(vk_wg_cap(49152u, -1l), 49152u, "a negative pin is no pin")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t |> run("the live tier reads the cap") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            var props : VkPhysicalDeviceProperties
            vkGetPhysicalDeviceProperties(g_gpu.phys, props)
            let own = props.limits.maxComputeSharedMemorySize
            t |> equal(g_gpu.max_wg_bytes, vk_wg_cap(own, g_env_vulkan.vk_wg_cap), "the class gate's cap is the device's {int(own)} B under this run's DASLLAMA_VK_WG_CAP ({g_env_vulkan.vk_wg_cap})")
            t |> equal(g_gpu.dn_shared_ok, g_gpu.max_wg_bytes >= ROW_SLAB_SMALL_WG_BYTES, "... and the row-slab route follows the cap, not the device's own limit")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the row slab the add+rms family and the attention prep stage under a shared-memory cap
[test(description = "`row_slab_dim` answers the 8192-float row where the shared-memory cap holds the row slab's 33280 B, and the small-slab twins' 8064 floats one byte under it and at the twins' own 32768 B")]
def test_row_slab_dim(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        t |> equal(row_slab_dim(33280u), 8192l, "a cap of 33280 B holds the 8192-float slab")
        t |> equal(row_slab_dim(65536u), 8192l, "... and so does a wider cap")
        t |> equal(row_slab_dim(33279u), 8064l, "one byte under it the twins' 8064-float slab serves")
        t |> equal(row_slab_dim(32768u), 8064l, "... as at the twins' own 32768 B")
    } else {
        t |> skip("dasVulkan not present")
    }
}

[test(description = "A class pipeline's dispatch count stays with its kernel's name when the driver hands that pipeline's handle to another kernel's: the census reads each kernel's own count, a kernel rebuilt on its own handle keeps its count whole, and a reset leaves neither a count")]
def test_vk_census_count_keeps_its_kernel(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        var handle = 0x7ul   // a handle no live pipeline holds
        while (key_exists(g_pipe_names, handle) || key_exists(g_vk_kcov, handle)) {
            handle += 2ul
        }
        let first = "census_cell_first_spv"
        let second = "census_cell_second_spv"
        vkd_pipe_register(handle, 1u, 2u, first)
        g_vk_kcov[handle] += 5l
        vkd_pipe_register(handle, 1u, 2u, second)
        g_vk_kcov[handle] += 3l
        var inscope moved <- vk_kernel_coverage()
        t |> equal(moved?[first] ?? 0l, 5l, "the first kernel keeps the five dispatches its pipeline took before its handle went to another")
        t |> equal(moved?[second] ?? 0l, 3l, "the second kernel counts its own three alone")
        vkd_pipe_register(handle, 1u, 2u, second)
        g_vk_kcov[handle] += 2l
        var inscope rebuilt <- vk_kernel_coverage()
        t |> equal(rebuilt?[second] ?? 0l, 5l, "a kernel rebuilt on its own handle adds to its count")
        t |> equal(rebuilt?[first] ?? 0l, 5l, "... and the first kernel's count stands")
        vk_kernel_coverage_reset()
        var inscope cleared <- vk_kernel_coverage()
        t |> equal((cleared?[first] ?? 0l) + (cleared?[second] ?? 0l), 0l, "a reset leaves no count under either name")
        g_pipe_names |> erase(handle)
        g_pipe_access |> erase(handle)
    } else {
        t |> skip("no vulkan module in this build")
    }
}

[test(description = "Device-free: the compile-time Vulkan lens spec seeds the coverage census with at least 40 kernels, every one reading zero after a reset")]
def test_vulkan_kernel_coverage_rail(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        //! an earlier cell may have dispatched on a live device
        vk_kernel_coverage_reset()
        var inscope cov <- vk_kernel_coverage()
        t |> success(length(cov) >= 40, "the lens spec seeds {length(cov)} kernels (floor 40)")
        var zeros = 0
        for (n in values(cov)) {
            if (n == 0l) {
                zeros++
            }
        }
        t |> equal(zeros, length(cov), "every seeded kernel reads zero after the reset")
    } else {
        t |> skip("no vulkan module in this build")
    }
}

//! the pin's arm of the served set: `DASLLAMA_VK_ALT_STAMPS` at 0 or more is the set, the box's stored set and the device's rules unread
[test(description = "`vk_alt_served_of` answers a pin's bits alone where the pin is 0 or more - the box's stored set and the device's own rule bits unread, a pin of 0 serving no alternate - and the stored set joined with the device's where the pin is negative")]
def test_vk_alt_pin_is_the_served_set(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        t |> equal(vk_alt_served_of(5l, 2l, 1024l), 5l, "DASLLAMA_VK_ALT_STAMPS=5 is the served set: the stored 2 and the device's 1024 are unread")
        t |> equal(vk_alt_served_of(0l, 2l, 1024l), 0l, "DASLLAMA_VK_ALT_STAMPS=0 serves no alternate, the device's own among them")
        t |> equal(vk_alt_served_of(-1l, 2l, 1024l), 1026l, "control: with no pin the stored set and the device's own join")
        t |> equal(vk_alt_served_of(-1l, 2l, 0l), 2l, "... the stored set alone on a device with no rule")
    } else {
        t |> skip("dasVulkan not present")
    }
}

//! a class that opts out of the subgroup pin: its workgroup width holds as many of the device's own subgroups as the pinned one held
[test(description = "`vk_own_wg_x` scales a class's declared workgroup width by the device's own subgroup width over the pinned one, and answers 0 - the class builds at the tier's width - with no pin, no declared width, or a width past the device's widest workgroup")]
def test_vk_own_wg_x(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        t |> equal(vk_own_wg_x(64, 64u, 32u, 1024u), 128u, "a 64-lane device pinned at 32: two subgroups a workgroup stay two")
        t |> equal(vk_own_wg_x(256, 64u, 32u, 1024u), 512u, "... and eight stay eight")
        t |> equal(vk_own_wg_x(64, 16u, 32u, 1024u), 32u, "a device narrower than the pin shrinks the workgroup")
        t |> equal(vk_own_wg_x(64, 64u, 0u, 1024u), 0u, "no pin: the tier's width is the device's own")
        t |> equal(vk_own_wg_x(0, 64u, 32u, 1024u), 0u, "no declared width: the class did not opt out")
        t |> equal(vk_own_wg_x(1024, 64u, 32u, 1024u), 0u, "past the device's widest workgroup: the tier's width")
        t |> equal(vk_own_wg_x(512, 64u, 32u, 1024u), 1024u, "at the device's widest workgroup: served")
    } else {
        t |> skip("dasVulkan not present")
    }
}

//! the load-ahead q8 GEMV's device rule: an AMD device serves it with no race, any other vendor leaves it to the race
[test(description = "`vk_alt_gemv_by_vendor` answers true for AMD's vendor id and false for NVIDIA's, Intel's and an unset one")]
def test_vk_alt_gemv_by_vendor(t : T?) {
    t |> success(vk_alt_gemv_by_vendor(VK_VENDOR_AMD), "AMD (0x1002): the load-ahead GEMV serves")
    t |> success(!vk_alt_gemv_by_vendor(0x10DEu), "control: NVIDIA races it")
    t |> success(!vk_alt_gemv_by_vendor(0x8086u), "control: Intel races it")
    t |> success(!vk_alt_gemv_by_vendor(0u), "control: an unset vendor races it")
}

//! the integrated GPU's window cap: the driver's window near a context's start, fewer rows the further in, never under a step
[test(description = "`pf_igpu_window_rows` keeps a 4096-row window at a context's start, brings it down in 256-row steps as the keys before it grow - 1024 rows at 28672 positions of a 1024-wide key row - holds every window's rows x keys x width under the cap or at the 256-row floor, and never grows with the context")]
def test_pf_igpu_window_rows(t : T?) {
    t |> equal(pf_igpu_window_rows(4096l, 0l, 1024l), 4096l, "the Llama-3.2-3B's key row at a context's start: the whole window")
    t |> equal(pf_igpu_window_rows(4096l, 28672l, 1024l), 1024l, "... 28672 positions in: 1024 rows")
    t |> equal(pf_igpu_window_rows(512l, 0l, 1024l), 512l, "a recurrent model's 512-row window is under the cap as it is")
    t |> equal(pf_igpu_window_rows(4096l, 28672l, 1024l, 0l), 4096l, "the cap lifted (the knob at 0): the whole window at any depth")
    t |> equal(pf_igpu_window_rows(4096l, 28672l, 1024l, 4l * PF_IGPU_KEY_ELEMS), 3840l, "a cap four times the default 28672 positions in: 3840 rows")
    t |> equal(pf_igpu_window_rows(4096l, 250000l, 4096l), PF_IGPU_ROWS_STEP, "a wide key row deep into a long context: the floor, one step")
    var prev = 4096l
    var over = 0
    var grew = 0
    for (k in range(64)) {
        let keys0 = int64(k) * 4096l
        let rows = pf_igpu_window_rows(4096l, keys0, 1024l)
        over += (rows > PF_IGPU_ROWS_STEP && rows * (keys0 + rows) * 1024l > PF_IGPU_KEY_ELEMS) || rows % PF_IGPU_ROWS_STEP != 0l ? 1 : 0
        grew += rows > prev ? 1 : 0
        prev = rows
    }
    t |> equal(over, 0, "every window past the floor is under the cap and a whole count of steps")
    t |> equal(grew, 0, "the window never grows as the context does")
    t |> success(pf_igpu_window_rows(4096l, 28672l, 2048l) < pf_igpu_window_rows(4096l, 28672l, 1024l), "control: a key row twice as wide takes fewer rows at the same depth")
}

[test(description = "`pf_window_overlaps` keeps the window chain's chunked submits under the per-role profile on an integrated GPU, pins one submit under it on a discrete one, and is off with the knob off or a host-served expert layer")]
def test_pf_window_overlaps(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        t |> success(pf_window_overlaps(true, false, false, false) && pf_window_overlaps(true, false, true, false), "no profile: the chain overlaps on both kinds of device")
        t |> success(pf_window_overlaps(true, true, true, false), "the profile on an integrated GPU keeps the chunks: one submit of a long window runs past the driver's watchdog")
        t |> success(!pf_window_overlaps(true, true, false, false), "the profile on a discrete GPU pins one fenced submit")
        t |> success(!pf_window_overlaps(false, false, true, false) && !pf_window_overlaps(false, true, true, false), "control: the knob off pins one submit on any device")
        t |> success(!pf_window_overlaps(true, false, true, true) && !pf_window_overlaps(true, true, true, true), "control: a host-served expert layer pins one submit")
    } else {
        t |> skip("dasVulkan not present")
    }
}

[test(description = "`vk_alt_rule_bits` answers the load-ahead GEMV, the rotated residual GEMV, the tile-first flash, the split routed gate-up, the rotated N-column leaves and the region-major routed down GEMV's bits for AMD's vendor id - no raced bit and no int8 column among them - and no bit for NVIDIA's, Intel's and an unset one")]
def test_vk_alt_rule_bits(t : T?) {
    let amd = vk_alt_rule_bits(VK_VENDOR_AMD)
    t |> equal(amd, (1l << int64(VK_ALT_Q8_GEMV)) | (1l << int64(VK_ALT_Q8_AR_ROT)) | (1l << int64(VK_ALT_FA_TFIRST)) | (1l << int64(VK_ALT_EGU_SPLIT)) | (1l << int64(VK_ALT_N_ROT)) | (1l << int64(VK_ALT_B32_RMAJOR)), "AMD (0x1002): the two GEMV alternates, the tile-first flash stamps, the split routed gate-up, the rotated N-column leaves and the region-major routed down GEMV")
    t |> equal(amd & ((1l << int64(VK_ALT_KHR_ROT)) | (1l << int64(VK_ALT_DN_TOKEN)) | VK_ALT_MMQ_AMD), 0l, "... and neither a raced bit nor an int8 column, which wait for the race and the device check")
    t |> equal(vk_alt_rule_bits(0x10DEu), 0l, "control: NVIDIA takes none")
    t |> equal(vk_alt_rule_bits(0x8086u), 0l, "... nor Intel")
    t |> equal(vk_alt_rule_bits(0u), 0l, "... nor an unset vendor")
}

[test(description = "The draft cut's rule: `vk_draft_rows_by_vendor` answers 98,304 rows for AMD's vendor id and none for NVIDIA's, Intel's and an unset one; `draft_rows_of` takes an ask of 0 or more over the device's own - 0 and a count at or past the vocabulary scoring every row - and the device's own under a negative ask")]
def test_vk_draft_rows(t : T?) {
    t |> equal(vk_draft_rows_by_vendor(VK_VENDOR_AMD), VK_DRAFT_ROWS_AMD, "AMD (0x1002): the drafts score the lowest 98,304 rows")
    t |> equal(VK_DRAFT_ROWS_AMD, 98_304l, "... 32,768 + 65,536")
    t |> equal(vk_draft_rows_by_vendor(0x10DEu), 0l, "control: NVIDIA scores the whole vocabulary")
    t |> equal(vk_draft_rows_by_vendor(0x8086u), 0l, "... as Intel")
    t |> equal(vk_draft_rows_by_vendor(0u), 0l, "... and an unset vendor")
    let vocab = 248_320l
    t |> equal(draft_rows_of(-1l, VK_DRAFT_ROWS_AMD, vocab), VK_DRAFT_ROWS_AMD, "no ask: the device's own rows")
    t |> equal(draft_rows_of(-1l, 0l, vocab), vocab, "no ask on a device with no rule: every row")
    t |> equal(draft_rows_of(0l, VK_DRAFT_ROWS_AMD, vocab), vocab, "an ask of 0 scores every row over the device's own")
    t |> equal(draft_rows_of(4096l, VK_DRAFT_ROWS_AMD, vocab), 4096l, "an ask stands over the device's own")
    t |> equal(draft_rows_of(vocab, 0l, vocab), vocab, "an ask of the vocabulary is every row")
    t |> equal(draft_rows_of(vocab + 1l, 0l, vocab), vocab, "an ask past the vocabulary is every row")
    t |> equal(draft_rows_of(-1l, VK_DRAFT_ROWS_AMD, 30_000l), 30_000l, "the device's rows past a small vocabulary are every row")
}

[test(description = "`DASLLAMA_DRAFT_ROWS` empty and at `auto` leaves a draft's cut to the home, `all` lifts it and a number of 1 or more is the cut; 0, a number below it or past 64 bits and any other word are answered with the setting, what it says and what it takes")]
def test_draft_rows_setting(t : T?) {
    for (said, rows in ["", "auto", "all", "1", "4096"], [-1l, -1l, 0l, 1l, 4096l]) {
        with_draft_rows_said(said) {
            t |> equal(draft_rows_asked(), rows, "'{said}'")
            t |> equal(refuse_draft_rows(), "", "'{said}' loads")
        }
    }
    for (said in ["0", "-1", "ALL", "4096x", "64k", "1.5", "99999999999999999999"]) {
        with_draft_rows_said(said) {
            let why = refuse_draft_rows()
            t |> success(why |> starts_with("DASLLAMA_DRAFT_ROWS={said} ") && find(why, "auto") > 0 && find(why, "all (every id)") > 0, "'{said}' is refused: {why}")
            t |> equal(draft_rows_asked(), -1l, "... and cuts nothing")
        }
    }
}

[test(description = "Under `DASLLAMA_DRAFT_ROWS=0` the cached load, the plain one, the load with no image and the Metal load into memory each fail naming the setting, before they look for the file")]
def test_draft_rows_refused_at_every_load(t : T?) {
    own_load("no file is opened: each load is refused before it looks for one")
    let loads <- [
        (name = "cached", load = @@(path : string) : Model => <- load_model_cached(path)),
        (name = "plain", load = @@(path : string) : Model => <- load_model_(path)),
        (name = "no image", load = @@(path : string) : Model => <- load_model_uncached(path)),
        (name = "Metal, in memory", load = @@(path : string) : Model => <- load_model_metal_memory(path))]
    with_draft_rows_said("0") {
        for (l in loads) {
            var why = ""
            try {
                var m <- invoke(l.load, "no_such_model.gguf")
                delete m
            } recover {
                why = clone_string(this_context().last_exception)
            }
            t |> success(find(why, "DASLLAMA_DRAFT_ROWS=0 ") >= 0, "{l.name}: {why}")
        }
    }
}

[test(description = "On CUDA a draft's cut is the number asked, or the vocabulary where it is past it, `all`, or not asked")]
def test_cud_draft_rows(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        for (said, rows in ["auto", "all", "257", "151937"], [151936l, 151936l, 257l, 151936l]) {
            with_draft_rows_said(said) {
                t |> equal(cud_draft_rows(151936l), rows, "'{said}' of 151936")
            }
        }
    } else {
        t |> skip("no dasCUDA on this build")
    }
}

[test(description = "On Metal a draft's cut is rounded up to whole groups of 256 ids and never passes the vocabulary, the largest count there is included; `all` is the vocabulary")]
def test_metal_draft_rows(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        for (said, rows in ["1", "256", "257", "151935", "9223372036854775807", "all"], [256l, 256l, 512l, 151936l, 151936l, 151936l]) {
            with_draft_rows_said(said) {
                t |> equal(metal_draft_rows(151936l), rows, "'{said}' of 151936")
            }
        }
    } else {
        t |> skip("no das_metal on this build")
    }
}

[test(description = "The mirror poison's V word: the largest finite half (0x7BFF twice) where a KHR flash tile reads an f16 mirror's V rows, and all-ones - NaN - where no KHR tile reads them or the mirror is not f16")]
def test_vk_poison_v_word(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        t |> equal(rdec_poison_v_word(true, true), 0x7BFF7BFFu, "a KHR tile over an f16 mirror: its zero probability times the largest finite half stays zero")
        t |> equal(rdec_poison_v_word(false, true), 0xFFFFFFFFu, "control: an f16 mirror no KHR tile reads keeps NaN")
        t |> equal(rdec_poison_v_word(true, false), 0xFFFFFFFFu, "... as a block codec's or an f32 mirror under a KHR tile, which reads no row past the window's end")
        t |> equal(rdec_poison_v_word(false, false), 0xFFFFFFFFu, "... and one with neither")
    } else {
        t |> skip("dasVulkan is not built: no mirror to poison")
    }
}

//! the int8 columns' device rule: an AMD device takes the gate and up pieces and the down's s pieces, any other vendor none
[test(description = "`vk_alt_mmq_by_vendor` answers the gate / up m and s bits and the down's s bit for AMD's vendor id, the down's m bit never, and no bit for NVIDIA's, Intel's and an unset one")]
def test_vk_alt_mmq_by_vendor(t : T?) {
    let amd = vk_alt_mmq_by_vendor(VK_VENDOR_AMD)
    t |> equal(amd, (1l << int64(VK_ALT_MMQ_GU_M)) | (1l << int64(VK_ALT_MMQ_GU_S)) | (1l << int64(VK_ALT_MMQ_DN_S)), "AMD (0x1002): the gate and up pieces whole, the down's s pieces")
    t |> equal(amd & (1l << int64(VK_ALT_MMQ_DN_M)), 0l, "... and the down's m pieces stay on the f16 tile")
    t |> equal(vk_alt_mmq_by_vendor(0x10DEu), 0l, "control: NVIDIA takes none")
    t |> equal(vk_alt_mmq_by_vendor(0x8086u), 0l, "control: Intel takes none")
    t |> equal(vk_alt_mmq_by_vendor(0u), 0l, "control: an unset vendor takes none")
}

//! the prefill window's chunk cap: one layer a submit on an integrated GPU (the amdgpu watchdog), the ramp's hold on a discrete one
[test(description = "`pf_chunk_cap` holds the prefill ramp at `PF_CHUNK_MAX` layers a submit on a discrete device shell and caps it at one layer on an integrated one")]
def test_pf_chunk_cap(t : T?) {
    t |> run("an integrated GPU submits the window one layer at a time") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (g_env_vulkan.vk_chunk > 0l) {
                t |> skip("DASLLAMA_VK_CHUNK is set - the device's own cap is not what this process runs")
                return
            }
            var shell = GpuState(integrated = false)
            var live = g_gpu
            g_gpu = unsafe(addr(shell))
            t |> equal(pf_chunk_cap(), PF_CHUNK_MAX, "the control: a discrete GPU holds the ramp at {PF_CHUNK_MAX} layers")
            shell.integrated = true
            t |> equal(pf_chunk_cap(), 1l, "an integrated GPU caps a submit at one layer")
            g_gpu = live
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the expert cache's profile beside the lane: a file the writer made reads back whole for its model's shape, and another
//! model's shape, a bad magic or a short file reads empty (the cache then keeps the first ids)
[test(description = "An expert heat profile written for a layers-by-experts shape reads back element for element, while another shape, a missing file, a bad magic or a short file reads empty")]
def test_expert_heat_profile(t : T?) {
    let path = path_join(test_temp_dir(), "expert_heat_probe.heat")
    var heat <- [for (i in range64(3l * 4l)); i * 7l + 1l]
    t |> success(expert_heat_write_to(path, 3l, 4l, heat), "the profile wrote")
    let back <- expert_heat_read(path, 3l, 4l)
    t |> equal(long_length(back), 12l, "the model's shape reads every pick")
    var same = long_length(back) == 12l
    for (b, h in back, heat) {
        same = same && b == h
    }
    t |> success(same, "... as written")
    t |> equal(long_length(expert_heat_read(path, 4l, 3l)), 0l, "another model's shape reads empty")
    t |> equal(long_length(expert_heat_read(path_join(test_temp_dir(), "expert_heat_none.heat"), 3l, 4l)), 0l, "a missing profile reads empty")
    fopen(path, "wb") $(f) {
        fwrite(f, [int64(0x12345678), 3l, 4l])
        fwrite(f, heat)
    }
    t |> equal(long_length(expert_heat_read(path, 3l, 4l)), 0l, "a bad magic reads empty")
    var short_heat <- [for (i in range64(5l)); i]
    t |> success(expert_heat_write_to(path, 3l, 4l, short_heat), "a short profile wrote")
    t |> equal(long_length(expert_heat_read(path, 3l, 4l)), 0l, "a short profile reads empty")
    remove(path)
}

[test(description = "`kv_codec_served` serves tq4 as asked on a plain 32-wide head, steps it to q8_0 naming a qkv bias or a non-power-of-two head, and lands tq4 and q8_0 at f16 on a 48-wide head and on a model with a QSA indexer where no home's indexer seats read a block codec or the indexer's seat is set off, serving them as asked where the seats are installed and the seat set on; nvfp4 serves a 64-wide head where a home installs it, lands at q8_0 naming the home or its 64-element group, and is the automatic ask's pick for a model trained under it")]
def test_kv_codec_serving_rule(t : T?) {
    t |> run("the serving rule: tq4 steps down to q8_0 on a Q/K/V-biased attention and on a head it cannot rotate, to f16 where q8_0 holds no block either") @(t : T?) {
        var m <- shell(2l, 0ul)
        var why = ""
        t |> equal(kv_codec_served(m.config, KVDtype.tq4, why), KVDtype.tq4, "a 32-wide head without a bias serves tq4 as asked")
        t |> success(empty(why), "and names no step down")
        m.config.attn_qkv_bias = true
        t |> equal(kv_codec_served(m.config, KVDtype.tq4, why), KVDtype.q8_0, "a Q/K/V bias steps tq4 down to q8_0")
        t |> success(find(why, "Q/K/V bias") >= 0, "and names the bias ({why})")
        t |> equal(kv_codec_served(m.config, KVDtype.q8_0, why), KVDtype.q8_0, "q8_0 serves a biased attention")
        t |> success(empty(why) && empty(kv_codec_serving_why(m.config, KVDtype.f16)), "as does f16, neither naming a step")
        m.config.attn_qkv_bias = false
        m.config.head_size = 96l
        t |> equal(kv_codec_served(m.config, KVDtype.tq4, why), KVDtype.q8_0, "a 96-wide head steps tq4 down to q8_0")
        t |> success(find(why, "power-of-two") >= 0, "naming the rotation ({why})")
        m.config.head_size = 48l
        t |> equal(kv_codec_served(m.config, KVDtype.tq4, why), KVDtype.f16, "a 48-wide head holds no block codec: tq4 lands at f16")
        t |> equal(kv_codec_served(m.config, KVDtype.q8_0, why), KVDtype.f16, "and so does q8_0")
        m.config.head_size = 32l
        m.config.indexer_ratio = 4l
        let seat_was = rdec_qsa_block_codecs_installed()
        install_rdec_qsa_block_codecs(false)
        t |> equal(kv_codec_served(m.config, KVDtype.q8_0, why), KVDtype.f16, "a model with a QSA indexer lands q8_0 at f16 where no home's indexer seats read a block codec")
        t |> success(find(why, "indexer") >= 0, "naming the indexer ({why})")
        t |> equal(kv_codec_served(m.config, KVDtype.tq4, why), KVDtype.f16, "and tq4 with it: q8_0 is no step down there")
        t |> equal(kv_codec_served(m.config, KVDtype.automatic, why), KVDtype.f16, "as does the automatic ask, whatever the box's rows")
        t |> success(empty(kv_codec_serving_why(m.config, KVDtype.f16)), "f16 serves it")
        let named_was = qsa_indexer_named()
        let by_setting_was = rdec_qsa_by_setting()
        with_put_back($ {
            set_qsa_indexer_(named_was)
            install_rdec_qsa_by_setting(by_setting_was)
            install_rdec_qsa_block_codecs(seat_was)
        }) {
            install_rdec_qsa_block_codecs(true)
            install_rdec_qsa_by_setting(true)
            set_qsa_indexer_("on")
            t |> equal(kv_codec_served(m.config, KVDtype.q8_0, why), KVDtype.q8_0, "a home whose indexer seats read a block codec, the seat set_qsa_indexer_(\"on\") asks, serves q8_0 as asked")
            t |> equal(kv_codec_served(m.config, KVDtype.tq4, why), KVDtype.tq4, "and tq4, the seat set_qsa_indexer_(\"on\") asks")
            set_qsa_indexer_("off")
            t |> equal(kv_codec_served(m.config, KVDtype.q8_0, why), KVDtype.f16, "the same seats installed, set_qsa_indexer_(\"off\") lands q8_0 at f16")
        }
        delete m
    }
    t |> run("the serving rule: nvfp4 serves where the armed home installs it, and steps down by name everywhere else") @(t : T?) {
        var m <- shell(2l, 0ul)
        m.config.head_size = 64l   // an nvfp4 group's elements
        var why = ""
        let was_installed = rdec_nvfp4_kv()
        install_rdec_nvfp4_kv(false)
        t |> equal(kv_codec_served(m.config, KVDtype.nvfp4, why), KVDtype.q8_0, "with no home installing it, nvfp4 lands at q8_0")
        t |> success(find(why, "nvfp4") >= 0 && find(why, "Blackwell") >= 0, "naming the codec and the home that serves it ({why})")
        install_rdec_nvfp4_kv(true)
        t |> equal(kv_codec_served(m.config, KVDtype.nvfp4, why), KVDtype.nvfp4, "installed, a 64-wide head serves nvfp4 as asked")
        t |> success(empty(why), "and names no step down")
        m.config.head_size = 32l
        t |> equal(kv_codec_served(m.config, KVDtype.nvfp4, why), KVDtype.q8_0, "a 32-wide head holds no 64-element group: nvfp4 lands at q8_0")
        t |> success(find(why, "multiples of 64") >= 0, "naming the group ({why})")
        m.config.head_size = 48l
        t |> equal(kv_codec_served(m.config, KVDtype.nvfp4, why), KVDtype.f16, "a 48-wide head holds no 32-element block either: nvfp4 lands at f16")
        t |> success(find(why, "multiples of 32") >= 0, "naming the geometry ({why})")
        m.config.head_size = 64l
        t |> equal(kv_codec_served(m.config, KVDtype.automatic, why), default_kv_dtype_(), "installed, a model with no nvfp4 mark keeps the box's default under auto")
        m.config.kv_trained_nvfp4 = true
        t |> equal(kv_codec_served(m.config, KVDtype.automatic, why), KVDtype.nvfp4, "a model trained under nvfp4 takes it under auto")
        t |> success(empty(why), "naming no step down")
        install_rdec_nvfp4_kv(false)
        t |> equal(kv_codec_served(m.config, KVDtype.automatic, why), default_kv_dtype_(), "and the box's default where no home serves nvfp4")
        install_rdec_nvfp4_kv(was_installed)
        delete m
    }
}

[test(description = "A model's name carries the nvfp4-trained mark where it starts with `Qwen4`, spelled with a dash or a space; the architecture's name inside another model's name, an earlier generation's name and an empty name do not")]
def test_kv_trained_nvfp4_name(t : T?) {
    t |> success(kv_trained_nvfp4_name("Qwen4-35B-A3B"), "a Qwen4 file's name carries the mark")
    t |> success(kv_trained_nvfp4_name("Qwen4 35B A3B"), "and so does a base model's name, as a converter spells it")
    t |> success(!kv_trained_nvfp4_name("micro-qwen4exp-realqsa"), "the architecture's name inside another model's name does not")
    t |> success(!kv_trained_nvfp4_name("Qwen3-30B-A3B") && !kv_trained_nvfp4_name(""), "nor an earlier generation's name, nor a file with none")
}

[test(description = "`KVDtype.automatic` is f16 where half rows are served as halves and q8_0 where they are served as floats (the rows pin stands in for a CPU with no hardware convert); a 48-wide head keeps f16 with no step-down reason; a default session and pool land on the resolved codec, and the mirror's unpinned ask is the same codec")]
def test_kv_codec_auto(t : T?) {
    reset_rows_f32()
    defer() {
        reset_rows_f32()
    }
    var m <- shell(2l, 0ul)
    m.config.seq_len = 8l
    m.config.dim = 64l
    var why = "unset"
    set_rows_f32(false)
    t |> equal(default_kv_dtype_(), KVDtype.f16, "halves served as halves: auto names f16")
    t |> equal(kv_codec_served(m.config, KVDtype.automatic, why), KVDtype.f16, "and a model serves it")
    t |> success(empty(why), "naming no step down")
    set_rows_f32(true)
    t |> equal(default_kv_dtype_(), KVDtype.q8_0, "halves served as floats: auto names q8_0")
    t |> equal(kv_codec_served(m.config, KVDtype.automatic, why), KVDtype.q8_0, "a 32-wide head serves it")
    t |> equal(kv_codec_for(m.config, KVDtype.automatic), KVDtype.q8_0, "the constructors' resolve agrees")
    var pool <- create_kv_pool_(m.config, 4l, KVDtype.automatic, KVDtype.automatic)
    t |> success(pool.kdt == KVDtype.q8_0 && pool.vdt == KVDtype.q8_0, "a pool asked at auto holds q8_0 pages")
    delete pool
    let pin0 = gpu_kv_want_pin()
    reset_gpu_kv_want()
    if (g_env_vulkan.vk_kv32 == 0l && empty(g_env_gpu.gpu_kv)) {
        t |> equal(resident_mirror_dtype(), KVDtype.q8_0, "the mirror's unpinned ask names the sessions' default")
        t |> equal(resident_mirror_dtype_of(m), KVDtype.q8_0, "and a model serves it")
        set_rows_f32(false)
        t |> equal(resident_mirror_dtype(), KVDtype.f16, "and follows it back to f16 (the control)")
        set_rows_f32(true)
    } else {
        t |> skip("the environment names the mirror's codec (DASLLAMA_GPU_KV / DASLLAMA_VK_KV32) - the unpinned ask needs both unset")
    }
    restore_gpu_kv_want(pin0)
    m.config.head_size = 48l
    why = "unset"
    t |> equal(kv_codec_served(m.config, KVDtype.automatic, why), KVDtype.f16, "a 48-wide head holds no block: auto keeps f16")
    t |> success(empty(why), "with no step-down reason - nothing was asked")
    t |> equal(kv_codec_served(m.config, KVDtype.q8_0, why), KVDtype.f16, "where a named q8_0 steps down")
    t |> success(!empty(why), "and says why (the control)")
    delete m
}

[test(description = "With no Vulkan device up, `vulkan_tower_front_route` answers false without a null dereference, so the scratch sizing can ask it ahead of the arm")]
def test_vulkan_tower_route_before_a_device(t : T?) {
    t |> run("the audio fronts' route answers off before a device is up - the scratch sizing asks it ahead of the arm") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (g_gpu != null) {
                t |> skip("a device is up in this process - the no-device answer is not reachable here")
                return
            }
            t |> success(!vulkan_tower_front_route(), "no device - no f16 GEMM feed, and no null dereference")
        } else {
            t |> skip("a build without dasVulkan has no Vulkan tower")
        }
    }
}

[test(description = "The pricing rail's kernel-skip list parses a comma list into its non-empty fragments in order - none from an empty list or bare commas - and `kernel_skip_hit` matches a kernel name holding any fragment as a substring, an empty list or a fragment the name lacks matching none")]
def test_kernel_skip_list(t : T?) {
    t |> equal(length(kernel_skip_parse("")), 0, "an empty list carries no fragment")
    t |> equal(length(kernel_skip_parse(",,")), 0, "bare commas carry none")
    var one <- kernel_skip_parse("gemv_n")
    t |> equal(join(one, "|"), "gemv_n", "one fragment")
    var several <- kernel_skip_parse("attn,,rope_kv,")
    t |> equal(join(several, "|"), "attn|rope_kv", "several fragments in order, the empty ones dropped")
    let nothing : array<string>
    t |> success(!kernel_skip_hit(nothing, "cud_gemv_n4_k4"), "an empty list skips nothing")
    t |> success(kernel_skip_hit(one, "cud_gemv_n4_k4"), "a name holding the fragment inside it is skipped")
    t |> success(!kernel_skip_hit(one, "cud_gemv_k4"), "a name without the fragment is not")
    t |> success(kernel_skip_hit(several, "dflash_attn_rows"), "a name holding the first of several fragments is skipped")
    t |> success(kernel_skip_hit(several, "rope_kv_store_b"), "... and one holding the last")
    t |> success(!kernel_skip_hit(several, "rms_rows"), "a name holding no fragment is not skipped (the miss)")
    delete one
    delete several
}

[test(description = "`gk_dflash_topk_slices` splits a row into whole GK_DFLASH_SEL_SPAN slices rounded up - none at 0 logits, one at 1 and at 4096, two at 4097, 61 at the 27B drafter's 248320 - and `gk_dflash_topk_args` hands the slice stage the row's vocabulary and the merge stage the slices' lists, slices x k entries, both at the call's k")]
def test_dflash_topk_slices(t : T?) {
    t |> equal(GK_DFLASH_SEL_SPAN, 4096, "a slice workgroup reads 4096 logits")
    for (c in fixed_array((vocab = 0l, slices = 0l), (vocab = 1l, slices = 1l), (vocab = 4096l, slices = 1l), (vocab = 4097l, slices = 2l),
                          (vocab = 248320l, slices = 61l))) {
        t |> equal(gk_dflash_topk_slices(c.vocab), c.slices, "{c.vocab} logits split into {c.slices} slices")
        let ka = gk_dflash_topk_args(c.vocab, 7l)
        t |> equal(ka.slices.vocab, uint(c.vocab), "{c.vocab} logits: the slice stage reads the row whole")
        t |> equal(ka.merge.vocab, uint(c.slices * 7l), "{c.vocab} logits: the merge stage reads {c.slices} lists of 7")
        t |> success(ka.slices.k == 7u && ka.merge.k == 7u, "{c.vocab} logits: both stages keep the call's k")
    }
}

[test(description = "`fa_dec_groups` counts a decode tile piece's workgroups as the K/V heads times the tiles of sixteen (row, query head) pairs, a short tile whole; `fa_dec_pieces` brings a launch to its budget of workgroups - whole pieces, one at least, the cap at most - and holds them to a sliding layer's 64-key steps, as `fa_dec_window_pieces` holds a named count")]
def test_fa_dec_dispatch(t : T?) {
    for (c in fixed_array((kv = 1l, rows = 8l, mul = 8l, groups = 4l), (kv = 1l, rows = 1l, mul = 8l, groups = 1l), (kv = 1l, rows = 3l, mul = 8l, groups = 2l),
                          (kv = 4l, rows = 8l, mul = 2l, groups = 4l), (kv = 2l, rows = 16l, mul = 4l, groups = 8l), (kv = 8l, rows = 1l, mul = 4l, groups = 8l), (kv = 2l, rows = 17l, mul = 1l, groups = 4l))) {
        t |> equal(fa_dec_groups(c.kv, c.rows, c.mul), c.groups, "{c.kv} K/V heads, {c.rows} rows of {c.mul} query heads each: {c.groups} workgroups a piece")
    }
    t |> equal(fa_dec_pieces(128l, 8l, 64l), 16l, "a budget of 128 workgroups at 8 a piece: 16 pieces")
    t |> equal(fa_dec_pieces(127l, 8l, 64l), 15l, "... of 127: whole pieces, 15")
    t |> equal(fa_dec_pieces(128l, 1l, 64l), 64l, "... at one workgroup a piece: the cap")
    t |> equal(fa_dec_pieces(4l, 8l, 64l), 1l, "a budget under one piece's workgroups: one piece")
    t |> equal(fa_dec_pieces(32l, 0l, 64l), 32l, "a piece of no workgroups counts as one")
    t |> equal(fa_dec_pieces(128l, 8l, 64l, 512l), 8l, "a 512-key window holds the pieces to its eight steps")
    t |> equal(fa_dec_pieces(128l, 8l, 64l, 4096l), 16l, "... and a window of more steps than pieces moves nothing")
    t |> equal(fa_dec_pieces(128l, 8l, 64l, 40l), 1l, "a window under a step is one piece")
    t |> equal(fa_dec_window_pieces(128l, 0l), 128l, "a flat layer keeps a named count")
    t |> equal(fa_dec_window_pieces(128l, 1024l), 16l, "a 1024-key window holds a named count to its sixteen steps")
}

[test(description = "On a planes-trimmed model with per-layer embeddings the table's go-live check passes with no host plane - the device holds the table - and a host gather of one of its rows panics, while the same shell untrimmed fails the check for its missing plane")]
def test_ple_trimmed_host_reads(t : T?) {
    var m = Model()
    m.config.n_layers = 2l
    m.config.n_embd_per_layer = 256l
    m.config.vocab_size = 8l
    m.ple_emb_fmt = KqFmt.q8
    var short_plane = false
    try {
        ple_check_table(m, "the cell's shell")
    } recover {
        short_plane = true
    }
    t |> success(short_plane, "control: untrimmed, a shell with no plane fails the table's go-live check")
    m.planes_trimmed = true
    var checked = true
    try {
        ple_check_table(m, "the cell's shell")
    } recover {
        checked = false
    }
    t |> success(checked, "trimmed, the check passes: the lane holds the table on the device alone")
    var dst <- [for (_i in range(512)); 0.0]
    var refused = false
    try {
        ple_gather_row(m, 3l, dst, 0l)
    } recover {
        refused = true
    }
    t |> success(refused, "a host gather of a row panics: the lane carries no plane to read it from")
    delete dst
    delete m
}

[test(description = "A load of host layers under a hot pool with the prompt stream off fails by name on a home whose chain opens no pool-only prompt window (the CUDA home), naming the model, the home, the host layers, the pool, the knob that turned the stream off (the environment's or the in-process pin) and what to ask instead; a home that serves it (the Vulkan home), no host layer, no pool or the stream on refuses nothing")]
def test_pool_prompt_refusal(t : T?) {
    t |> equal(pool_prompt_refusal(true, 2l, 60l, false, -1, "m.gguf", "vulkan"), "", "the Vulkan home's batch chain reads the pool's planes: it serves")
    t |> equal(pool_prompt_refusal(false, 0l, 60l, false, -1, "m.gguf", "cuda"), "", "no host layer: nothing to refuse")
    t |> equal(pool_prompt_refusal(false, 2l, 0l, false, -1, "m.gguf", "cuda"), "", "no pool: the host sums every pick")
    t |> equal(pool_prompt_refusal(false, 2l, 60l, true, -1, "m.gguf", "cuda"), "", "the prompt stream on: the windows ride the streamed group")
    let env = pool_prompt_refusal(false, 2l, 60l, false, -1, "/m/cut.gguf", "cuda")
    t |> success(find(env, "'/m/cut.gguf' on the cuda home: 2 routed layers' experts are on the host under a hot pool of 60 slots") == 0, env)
    t |> success(find(env, "the prompt stream is off (DASLLAMA_GPU_PF_STREAM=0 asked it)") > 0 && find(env, "this configuration is not supported") > 0,
        "the knob and the verdict: {env}")
    t |> success(find(env, "leave the prompt stream on, ask no host layers (set_gpu_host_layers, DASLLAMA_GPU_HOST_LAYERS), or ask no pool (DASLLAMA_GPU_HEAT=0)") > 0, "what to ask instead: {env}")
    let pinned = pool_prompt_refusal(false, 2l, 60l, false, 0, "", "cuda")
    t |> success(find(pinned, "this model on the cuda home: ") == 0 && find(pinned, "set_gpu_want_pf_stream(0) pinned it in process") > 0, "the in-process pin, no path: {pinned}")
}

[test(description = "A NextN head the device does not serve is refused naming the load that takes the trunk alone; a speculative ask of a model with no draft path fails naming that ask when the model was loaded taking no head, whatever the process asks now, and passes when it was loaded taking one")]
def test_nextn_off_refusals(t : T?) {
    t |> run("the head's refusal names the way out, and speculation of a headless load refuses by name") @(t : T?) {
        let why = head_off_refusal("layer 8 mixes activation-quant forms (qkv k6/q8/q8)")
        t |> success(find(why, "the NextN draft head stays off the device (layer 8 mixes activation-quant forms (qkv k6/q8/q8))") >= 0, "the refusal keeps the head's reason: '{why}'")
        t |> success(find(why, "load it with speculation off ({NEXTN_OFF_ASK})") >= 0, "... and names the head-off load: '{why}'")
        var m = Model(nextn_ask = false)
        var refused = ""
        with_nextn_head_(true) {   //! the process asks the head again after the model's head-off load
            refused = panic_text() $ {
                mtp_head_left_refusal(m)
            }
        }
        m.nextn_ask = true
        var served = ""
        with_nextn_head_(false) {
            served = panic_text() $ {
                mtp_head_left_refusal(m)
            }
        }
        t |> success(find(refused, "speculation is asked of a model loaded without its NextN draft head ({NEXTN_OFF_ASK})") >= 0, "a speculative ask of a headless model loaded taking no head fails by name, the process asking the head now: '{refused}'")
        t |> equal(served, "", "control: a model loaded taking the head passes the ask to its own rule, the process asking none now")
    }
}

//! a one-layer MLX qwen4_exp snapshot whose draft head carries its two 8-bit input projections; "" where a write failed
def private write_headed_snapshot() : string {
    var err = ""
    let dir = create_temp_directory("dasllama_st_head_", err)
    return "" if (!empty(err))
    var ts : array<tuple<name : string; dtype : string; shape : string; data : array<uint8>>>
    ts |> reserve(9)
    for (h in ["mtp.fc_embedding", "mtp.fc_hidden"]) {
        ts |> emplace((name = "{h}.weight", dtype = "U32", shape = "[2,16]", data <- [for (i in range(2 * 64)); uint8(i & 255)]))
        ts |> emplace((name = "{h}.scales", dtype = "F16", shape = "[2,1]", data <- half_bytes([0.5, 1.5], false)))
        ts |> emplace((name = "{h}.biases", dtype = "F16", shape = "[2,1]", data <- half_bytes([-1.0, 1.0], false)))
    }
    let ple = "language_model.model.layers.0.ple.ple_embedding"
    for (part, v in ["layer_multipliers", "ngram_heads_offsets", "ngram_heads_vocab_sizes"], [3, 0, 16]) {
        ts |> emplace((name = "{ple}.{part}", dtype = "I64", shape = "[1]", data <- [for (b in range(8)); uint8(b == 0 ? v : 0)]))
    }
    let ok = write_safetensors(path_join(dir, "model.safetensors"), ts, 0) && fwrite(path_join(dir, "config.json"), HEADED_CONFIG)
    return ok ? dir : ""
}

let private HEADED_CONFIG = "\{\"model_type\":\"qwen4_exp\",\"image_token_id\":5,\"quantization\":\{\"group_size\":64,\"bits\":8\},\"text_config\":\{\"hidden_size\":64,\"num_hidden_layers\":1,\"num_attention_heads\":4,\"num_key_value_heads\":2,\"head_dim\":16,\"max_position_embeddings\":1024,\"rms_norm_eps\":1e-06,\"rope_parameters\":\{\"rope_theta\":10000000,\"partial_rotary_factor\":0.25\},\"linear_conv_kernel_dim\":4,\"linear_key_head_dim\":16,\"linear_num_key_heads\":2,\"linear_num_value_heads\":4,\"linear_value_head_dim\":16,\"output_gate_type\":\"sigmoid\",\"hc_count\":2,\"hc_lowrank\":4,\"indexer_n_heads\":2,\"indexer_head_dim\":16,\"indexer_budget\":8,\"indexer_compress_ratio\":4,\"layer_types\":[\"full_attention\"],\"ple_layer_ids\":[1],\"ngram_size\":2,\"heads_per_ngram\":1,\"ple_embed_dim\":32,\"ple_conv_kernel_size\":4,\"eos_token_id\":1,\"mtp_num_hidden_layers\":1\}\}"

//! the snapshot meta of `dir` under the head ask `on`: whether the draft head's `eh_proj` is in it, and the head count it carries
def private snapshot_head(dir : string; on : bool) : tuple<eh_proj : bool; nextn : int64> {
    var res = (eh_proj = false, nextn = -1l)
    with_nextn_head_(on) {
        with_hf_snapshot(dir) $(m, _bytes) {
            res = (eh_proj = gguf_find_tensor(m, "blk.1.nextn.eh_proj.weight") >= 0, nextn = m.nextn_sidecar)
        }
    }
    return res
}

[test(description = "An MLX qwen4_exp snapshot read by a load that takes no NextN head copies none of the draft head's input projection onto the host and carries no head count; the same snapshot read taking the head synthesizes the projection and carries the head, the control")]
def test_nextn_off_snapshot_head(t : T?) {
    let dir = write_headed_snapshot()
    t |> success(!empty(dir), "the synthetic headed snapshot is written")
    return if (empty(dir))
    let on = snapshot_head(dir, true)
    t |> success(on.eh_proj && on.nextn == 1l, "control: taking the head, the projection is synthesized and the head counted ({on})")
    let off = snapshot_head(dir, false)
    t |> success(!off.eh_proj && off.nextn == 0l, "taking no head, no projection is copied and no head is counted ({off})")
    rmdir_rec(dir)
}

//! the head ask a planar shell's image, saved and mapped on the CPU home under the ask `on`, records on the mapped model
def private mapped_head_ask(t : T?; on : bool) : bool {
    var terr = ""
    let path = path_join(temp_directory(terr), "dasllama_nextn_ask_{on}_{ref_time_ticks()}.dlim")
    var asked = !on
    with_nextn_head_(on) {
        with_cpu_home_() {
            planar_shell_image(t, path)
            var back = Model(nextn_ask = !on)
            t |> success(load_model_image(path, back), "the shell's image maps under the ask {on}")
            asked = back.nextn_ask
            delete back
        }
    }
    remove(path)
    return asked
}

//! the head ask a plan-load of a synthetic one-layer llama gguf under the ask `on` records on its model
def private parsed_head_ask(t : T?; on : bool) : bool {
    let path = path_join(test_temp_dir(), "dasllama_nextn_ask_{on}.gguf")
    var inscope ts <- tiny_model_tensors(256l, 512l, 64l, false)
    t |> success(write_tiny_gguf(path, "llama", 256l, 512l, 64l, ts), "the synthetic gguf is written")
    let prior_backend = kernel_backend_seat()   //! the load picks a backend: later cells read the one they found
    var mt = Model(nextn_ask = !on)
    var jobs : array<FillJob>
    with_nextn_head_(on) {
        load_gguf_streaming(path, QuantMode.q8, mt, jobs) $ [unused_argument(gm, gb)] (gm : GGUFMeta; gb : array<uint8>) => true
    }
    restore_kernel_backend(prior_backend)
    let asked = mt.nextn_ask
    delete jobs
    delete mt
    remove(path)
    return asked
}

[test(description = "A model records the NextN head ask its load ran under: parsed off a gguf, the ask the parse ran under; mapped off an image, the ask its identity matched - a head-off load's model reads loaded without its head, a head-taking load's model, the control, reads loaded with it")]
def test_nextn_off_load_records_ask(t : T?) {
    own_load("parses a synthetic gguf and maps a shell image the cell itself writes, no model file")
    t |> success(!parsed_head_ask(t, false), "the head-off parse's model records the head-off load")
    t |> success(parsed_head_ask(t, true), "control: the head-taking parse's model records the head taken")
    t |> success(!mapped_head_ask(t, false), "the head-off image's model records the head-off load")
    t |> success(mapped_head_ask(t, true), "control: the head-taking image's model records the head taken")
}

[test(description = "A live gguf's re-arm whose re-parse counts other NextN layers than the loaded model holds - the gguf or its split head changed since the load - fails naming both counts, before any plane streams")]
def test_gguf_live_rearm_head_count(t : T?) {
    own_load("parses a synthetic one-layer llama gguf the cell writes, under a shell model that holds a NextN layer")
    let path = path_join(test_temp_dir(), "dasllama_rearm_heads.gguf")
    var inscope ts <- tiny_model_tensors(256l, 512l, 64l, false)
    t |> success(write_tiny_gguf(path, "llama", 256l, 512l, 64l, ts), "the synthetic gguf is written")
    let prior_backend = kernel_backend_seat()
    let want = g_gpu_want
    var m = Model(nextn_ask = true)
    m.config.n_layer_nextn = 1l
    m.fblob |> push(0.0)
    let key = model_planes_key(m)
    rearm_source_set(key, path, 0l, 0l)
    let why = panic_text() $ {
        gguf_live_rearm(GpuTierWant(), m)
    }
    set_gpu_tier_want_(want)
    restore_kernel_backend(prior_backend)
    vk_image_source_forget(unsafe(reinterpret<void?>(key)))
    delete m
    remove(path)
    t |> success(find(why, "the gguf parses to 0 NextN layers where the loaded model holds 1") >= 0, "the re-arm fails naming both counts: '{why}'")
}

[test(description = "The host-layer walk settles on the first count whose plan holds, never past the routed layer count: a walk no count holds ends at every routed layer on the host, and an ask past the floor starts there")]
def test_host_layers_walk(t : T?) {
    t |> equal(host_layers_walk(22l, 48l) $(h) => h >= 23l, 23l, "the first count that holds")
    t |> equal(host_layers_walk(22l, 48l) $(_h) => false, 48l, "no count holds: every routed layer on the host, never 49 of 48")
    t |> equal(host_layers_walk(48l, 48l) $(_h) => false, 48l, "a walk from the last count stays there")
    var tried = 0l
    let at = host_layers_walk(30l, 48l) $(_h) {
        tried++
        return true
    }
    t |> success(at == 30l && tried == 1l, "the first count tried that holds ends the walk at once ({at}, {tried} tried)")
}

[test(description = "The resident plan sets the token table's room aside before it sizes the hot pool: on a card where a pool sized over the table's room would leave the table no room, the table stays on the card and the pool takes the slots the rest holds; with no table the pool takes that room, and with no pool the table rides alone")]
def test_resident_pool_after_table(t : T?) {
    with_default_home_scratch() {
        let gib = 1l << 30l
        let base = ResidentPlan(usable_bytes = 20l * gib, weight_bytes = 10l * gib, scratch_bytes = gib, kv_bytes = 2l * gib)
        var p = base
        let room = resident_pool_and_table(p, true, gib, 2l * gib, HOT_SLOTS_AUTO, HOT_SLOTS_AUTO, gib, 512l)
        t |> equal(room, 8l * gib, "the pool's room leaves the table's bytes out")
        t |> equal(p.emb_bytes, gib, "the table stays on the card")
        t |> equal(p.hot_slots, 5l, "the pool takes the slots the room past the table and the mirror holds")
        t |> success(p.weight_bytes + p.kv_bytes + p.scratch_bytes + p.hot_bytes + p.emb_bytes <= p.usable_bytes, "and the whole plan fits the card ({p})")
        var tied = base
        resident_pool_and_table(tied, true, 0l, 2l * gib, HOT_SLOTS_AUTO, HOT_SLOTS_AUTO, gib, 512l)
        t |> success(tied.hot_slots == 6l && tied.emb_bytes == 0l, "control: with no table to set aside the pool takes its room ({tied.hot_slots} slots)")
        var no_pool = base
        resident_pool_and_table(no_pool, false, gib, 0l, HOT_SLOTS_NONE, HOT_SLOTS_AUTO, 0l, 512l)
        t |> success(no_pool.hot_slots == 0l && no_pool.hot_bytes == 0l && no_pool.emb_bytes == gib, "with no pool the table rides alone ({no_pool})")
    }
}

[test(description = "A hyper-connection model's plan sets its token table aside on the card only where every routed layer's experts sit there: with experts on the host the N-row command, the table's one reader, has no form, so the plan leaves the table's room to the hot pool; with no tier's seat for the gather it sets none aside at all")]
def test_resident_table_wants_card_experts(t : T?) {
    let seat_was = rdec_hc_emb_gather_installed()
    with_token_table("auto") {
        install_rdec_hc_emb_gather(true)
        let hc = Config(hyper_conn = true)
        t |> success(resident_emb_plan_want(hc, 0l), "every expert on the card: the table is set aside")
        t |> success(!resident_emb_plan_want(hc, 49l), "experts on the host: no table is set aside")
        install_rdec_hc_emb_gather(false)
        t |> success(!resident_emb_plan_want(hc, 0l), "control: with no seat a hyper-connection model's table is not wanted at all")
        install_rdec_hc_emb_gather(seat_was)
    }
}

[test(description = "The plan's speculation ask sizes a load: no verify rows under no speculation, the head's depth plus one under the head, the round's widest under a block drafter and on a head-less trunk with no ask; a sized drafter's planes, rows and every region's ring are set aside under the drafter ask alone, a position of context adding its ring's bytes a region, and the block-rounds ask is the drafter ask unsized")]
def test_resident_speculation_plan(t : T?) {
    t |> run("the verify rows a load prepares, by the ask") @(t : T?) {
        t |> equal(verify_rows_planned(RdecSpec.none, true, false, 4l), 0l, "nothing speculates: no rows beside a homed head")
        t |> equal(verify_rows_planned(RdecSpec.none, false, true, 4l), 0l, "... and none on a head-less trunk whose home would step a drafter's rows")
        t |> equal(verify_rows_planned(RdecSpec.nextn, true, false, 4l), 4l, "the head: its depth plus one")
        t |> equal(verify_rows_planned(RdecSpec.nextn, false, true, 4l), 0l, "the head asked of a trunk with none: no rows")
        t |> equal(verify_rows_planned(RdecSpec.drafter, true, false, 4l), MTP_MAX_ROWS, "a block drafter beside a head: the round's widest")
        t |> equal(verify_rows_planned(RdecSpec.drafter, false, true, 4l), MTP_MAX_ROWS, "a block drafter on a head-less trunk: the round's widest")
        t |> equal(verify_rows_planned(RdecSpec.drafter, false, false, 4l), 0l, "... and none where the home steps no head-less rows")
        t |> equal(verify_rows_planned(RdecSpec.unsaid, true, false, 4l), 4l, "no ask, a head: its depth plus one")
        t |> equal(verify_rows_planned(RdecSpec.unsaid, false, true, 4l), MTP_MAX_ROWS, "no ask, no head: a drafter attached past the load finds its rows")
    }
    t |> run("the drafter's bytes the load sets aside") @(t : T?) {
        let spec0 = rdec_spec_plan()
        let need0 = rdec_drafter_need()
        let regions0 = gpu_resident_regions_want()
        let mb = 1_048_576l
        let need = RdecDrafterNeed(fixed = 500l * mb, ring_base = 40l * mb, ring_pos = 2048l)
        set_gpu_resident_regions_(2l)
        t |> equal(gpu_kv_regions_asked(), 2l, "the regions asked of the resident driver are the regions asked of the home that keeps its own")
        set_rdec_spec_plan(RdecSpec.drafter, need)
        t |> equal(rdec_drafter_bytes(1000l), 500l * mb + 2l * (40l * mb + 1000l * 2048l), "the planes and rows once, a ring a region at the context")
        t |> equal(rdec_drafter_pos_bytes(), 2l * 2048l, "a position adds its ring's bytes a region")
        t |> equal(rdec_drafter_bytes(1001l) - rdec_drafter_bytes(1000l), rdec_drafter_pos_bytes(), "... which is what one more position charges")
        set_rdec_spec_plan(RdecSpec.drafter)
        t |> success(rdec_drafter_bytes(1000l) == 0l && rdec_drafter_pos_bytes() == 0l, "a drafter asked with no size: nothing set aside")
        set_rdec_spec_plan(RdecSpec.nextn, need)
        t |> success(rdec_drafter_bytes(1000l) == 0l && rdec_drafter_pos_bytes() == 0l, "control: the head's ask sets no drafter's bytes aside")
        set_gpu_resident_block_rounds_(true)
        t |> success(rdec_spec_plan() == RdecSpec.drafter && rdec_drafter_need().fixed == 0l, "the block-rounds ask is the drafter ask, unsized")
        set_gpu_resident_block_rounds_(false)
        t |> equal(rdec_spec_plan(), RdecSpec.unsaid, "... and off puts back no ask")
        set_gpu_resident_regions_(regions0)
        t |> equal(gpu_kv_regions_asked(), regions0, "... and the ask put back is put back there")
        set_rdec_spec_plan(spec0, need0)
    }
}
