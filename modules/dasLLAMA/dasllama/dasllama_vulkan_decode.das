options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_vulkan_decode shared public
options _cyclomatic_complexity = 0   // whole-token record/setup walks — split queued for the dedup phase
options _function_length = 0   // same

require dasllama/dasllama_lint public
require dasllama/dasllama_vulkan_common   // g_gpu/g_rd state, plumbing, hazard rail, fill metas
require dasllama/dasllama_vulkan_classes   // the class-kernel rail (generated set_/enc_ + gemv_cls_*)
require dasllama/dasllama_kqformat   // kq_sb — the Q8_K-form activation pick per consumer plane
require dasllama/dasllama_gemm_schema   // Q8_BLOCK_ELEMS - the hyper-connection seams' q8 scale planes
require dasllama/dasllama_common
require dasllama/dasllama_convert
require dasllama/dasllama_par   // maybe_parallel_for: the N-row logits land a row a lane
require vulkan
require vulkan/vulkan_boost
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math   // ACT_*, act_code: the act word the act classes read
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_env
require math
require daslib/strings_boost
require daslib/algorithm
require daslib/cmp

// The Vulkan DECODE driver (dasllama_metal_decode's twin): the resident whole-stack token step
// (prepare/set_layer/set_cls + the once-per-epoch recorded command + vk_rdec_token), the KV
// mirror sync/read seams, the deltanet decode step, the FFN GEMV / qkv-group / classifier
// decode arms, and the heat-pinned expert cache.

let private RD_RMAJOR_REGIONS = 48l   //! the routed regions of a step from which the down GEMV walks region-major where the device's rule says (`vk_b32_rmajor`): under them the interleaved walk is the faster
let RD_NB_MAX = RDEC_NROW_MAX   //! the N-row token command's rows, and the same-slab verify's at most
let RD_PICK_CHUNKS = int64(CLS_ARGMAX_CHUNKS)   //! the pick's first pass: a workgroup a (row, chunk)
let NROW_BX_ATTN = 1        //! `DASLLAMA_VK_NROW_BISECT`, the N-row command's probe bits: no attention
let NROW_BX_NCOL1 = 2       //! the one-column GEMV leaves over row 0
let NROW_BX_ROPE = 4        //! no rope (and no q/k norm)
let NROW_BX_ACTRQ = 8       //! no act + requant
var g_rd_nrow_bisect = 0   //! a probe's bisect of the N-row command, the `NROW_BX_*` bits - the logits are garbage under anyder any

//! Resident-driver prepare: allocate all per-token + session buffers for a model's geometry. One
//! resident model at a time (the arbiter guarantees it). Call before set_layer / token.
//! `kv_dtype` is the mirror codec, a `KVDtype`'s ordinal (f16 default upstream) — sessions of the same codec byte-copy.
[arch(at="../ARCHITECTURE_GPU_VULKAN.md#vk-prefill-window-chain"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-tq4-basis"), arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#dn-discrete-kernels")]
def vk_rdec_prepare(n_layers, n_attn, dim, qd, kv_dim, head_size, n_heads, hidden, vocab, seq_cap : int64;
                    neox : bool; eps, scale : float; qk_norm : bool; kv_dtype : int; q_gated : bool; rot : int64; dn : RdecDnGeom;
                    mir_units, n_slabs, cos_elems, regions : int64; carry, head : bool; verify_rows : int64) : bool {
    if (!gpu_want_arms_tier() || !vk_moe_init()) {
        return false
    }
    let dt = kv_dtype_of(kv_dtype)
    let kvtq4 = dt == KVDtype.tq4
    let kvq = kv_block_codec(dt)
    let pf_flash_mirror = dt != KVDtype.f32
    let unit_bytes = kv_unit_bytes(dt)
    let mir_slack_units = kv_row_units(dt, RDEC_MIR_SLACK)
    let gated_stamp = q_gated && !kvtq4
    // a slab's every region and its slack bind in one range: past maxStorageBufferRange, or the shaders' uint word index, every mirror read is undefined
    let mir_bound = (mir_units + mir_slack_units) * regions
    let byte_offset_ok = !kvq || mir_bound * unit_bytes <= RDEC_CODEC_BYTE_SPAN
    if (!vk_range_ok(mir_bound * unit_bytes) || mir_bound > 4_294_967_295l || !byte_offset_ok) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: a KV mirror slab ({n_attn} layers over {n_slabs} slabs x {seq_cap} positions, {mir_units} units a region plus the {mir_slack_units} slack) exceeds maxStorageBufferRange {vk_max_storage_range()} / the 32-bit word index / a block codec's 32-bit byte offset\n")
        return false
    }
    // the residual-stream kernels stage a whole row in ar_row, and the per-head ones a whole head
    // in their row slabs — over either slab they would write past the workgroup array with no diagnostic;
    // the mirror slack covers a flash fragment at a KV row up to RDEC_AR_MAX_DIM wide
    let slab_dim = g_gpu.dry && !g_gpu.holds_device ? RDEC_AR_MAX_DIM : row_slab_dim(g_gpu.max_wg_bytes)   // the offline bake's tier carries no cap
    if (dim > slab_dim || head_size > 512l || kv_dim > slab_dim) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: dim {dim} or kv_dim {kv_dim} > {slab_dim}, or head_size {head_size} > 512, exceeds the workgroup row slabs and the mirror slack\n")
        return false
    }
    let hybrid = dn.cd > 0l
    if (hybrid && !dn_geom_fits(dn.ds, dn.nvh, dn.nkh, dn.kd, dn.di, dn.cd, dn.dconv)) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: deltanet geometry (cd {dn.cd}, kd {dn.kd}, di {dn.di}, heads {dn.nvh}/{dn.nkh}, state {dn.ds}, conv {dn.dconv}) is outside the step kernel's capacity\n")
        return false
    }
    if (g_gpu.dry) {
        return true   // guards above ARE the plan decision; everything below is device state
    }
    if (hybrid && (!vk_range_ok(dn.nvh * dn.ds * dn.ds * 4l * regions)
            || !vk_range_ok((vk_dn_sm_hist() + regions * 2l * dn.cd * (dn.dconv - 1l) + DN_SM_SLACK) * 4l))) {   // a layer's state slots and its ring pairs each bind as one range
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the deltanet state slots ({regions} regions x {dn.nvh} heads x {dn.ds}^2) pass the device's storage range {vk_max_storage_range()}\n")
        return false
    }
    if (hybrid && !g_gpu.dn_shared_ok) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the device's shared-memory cap declined the deltanet chain - resident driver declines, the load fails\n")
        return false
    }
    if (hybrid && !(rd_dn_step_compiled(dn.zsig, dn.state_f16) && (!dn.ba_f32 || ensure_router_gemv_cls()))) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the deltanet step class rail declined on this device - resident driver declines, the load fails\n")
        return false
    }
    g_rd_has_host_layers = false
    if (kvq) {
        vkd_set_kv_codec(fa_codec_of(dt))
        if (!kv_codec_cls_ensure(dt)) {
            to_log(LOG_WARNING, "dasLLAMA vulkan resident: a {dt} K/V mirror kernel class declined on this device - resident driver declines, the load fails\n")
            return false
        }
    }
    // all-or-nothing: pre-flight every prefill-attention class pf_setup may pick for this head size
    // (the fa tile with its cap stamp at 256, the h128 twin, the chunked pair - a capped or gated
    // layer falls through the ladder) so a declined kernel declines residency PRE-upload
    let will_facm2 = cm2_fa_on() && vk_fa_on() && pf_flash_mirror && fa_head_ok(head_size)
    let will_fakhr = !will_facm2 && khr_kq_tile_on() && vk_fa_on() && pf_flash_mirror && fa_khr_serves(head_size, 0.0, gated_stamp)
    var fa_ok = true
    if (will_facm2 || will_fakhr) {
        let gated256 = gated_stamp && head_size == 256l   // the gated stamp exists at head 256 alone
        let stamp_ok = fa_stamp_ensure(will_fakhr, head_size, gated256, false, false, false, false, false, kvq)
        fa_ok = stamp_ok && (head_size != 256l || gated256 || fa_stamp_ensure(will_fakhr, 256l, false, true, false, false, false, false, kvq))   // an ungated 256 pre-flights its softcap twin
    }
    let chunked_ok = da_attn_b_stamp_ensure(h128_twin_on() && head_size == 128l, false, pf_flash_mirror, kvq)
    if (!(fa_ok && chunked_ok)) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the prefill-attention class rail declined on this device - resident driver declines, the load fails\n")
        return false
    }
    g_rd = new RDec(ready = false, n_layers = n_layers, dim = dim, qd = qd, kv_dim = kv_dim,
                 head_size = head_size, n_heads = n_heads, kv_mul = n_heads / (kv_dim / head_size),
                 hidden = hidden, vocab = vocab, seq_cap = seq_cap, neox = neox, eps = eps, scale = scale,
                 qk_norm = qk_norm, kv_dt = dt)
    var r & = unsafe(*g_rd)
    r.draft_rows = vk_draft_rows(vocab)
    if (g_env_vulkan.vk_draft_rows >= 0l) {
        to_log(LOG_INFO, "dasLLAMA vulkan resident: DASLLAMA_VK_DRAFT_ROWS={g_env_vulkan.vk_draft_rows} - a draft scores the classifier's lowest {r.draft_rows} of {vocab} rows\n")
    } elif (r.draft_rows < vocab) {
        to_log(LOG_INFO, "dasLLAMA vulkan resident: a draft scores the classifier's lowest {r.draft_rows} of {vocab} rows, this device's own cut (DASLLAMA_VK_DRAFT_ROWS names another, 0 the whole table)\n")
    }
    if (g_gpu.integrated && g_env_gpu.gpu_pf_key_gelems != 32l) {
        to_log(LOG_INFO, "dasLLAMA vulkan resident: DASLLAMA_GPU_PF_KEY_GELEMS={g_env_gpu.gpu_pf_key_gelems} - a prompt window comes down in 256-row steps until its rows x keys x key-row width is under that many billions\n")
    }
    r.q_gated = q_gated
    r.rot = rot
    rdq_reset()
    g_rdq_prev_last = 0ul   // the device clock's last sampled stamp is this file's: a new model starts with none
    r.nb = RD_NB_MAX
    let nb = r.nb
    r.verify_rows = min(nb, verify_rows)
    r.head_planned = head
    let wide = max(max(max(qd, hidden), dim), head ? 2l * dim : 0l)
    r.log_xfer = g_gpu.xfer_fam >= 0
    r.carry = carry
    r.carry_live = carry && get_mtp_spec()
    r.x_dev = make_call_buf(dim * 4l * nb)
    r.xb_dev = make_call_buf(dim * 4l * nb, r.log_xfer)   //! the carry's rows leave on the transfer queue as the logits do - an assistant drafter arms the carry after the load (`vk_rdec_carry_arm`)
    if (carry) {
        r.hid_host = make_host_buf(dim * 4l * nb, false, [cached = true, xfer_shared = r.log_xfer])
    }
    if (head && !vk_range_ok(2l * dim * 4l * nb)) {   // the head's cat planes bind whole: the widest of the head block's buffers
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the NextN head's cat planes ({2l * dim * 4l * nb} bytes over {nb} rows) pass the device's storage range {vk_max_storage_range()} - resident driver declines, the load fails\n")
        return false
    }
    if (head) {
        r.head_norm_base = rdec_head_norm_base(n_layers, dim, qk_norm ? head_size : 0l)
        r.head_cat_in_dev = make_device_buf(2l * dim * 4l * nb)
        r.head_cat_dev = make_device_buf(2l * dim * 4l * nb)
        r.head_cat_host = make_host_buf(2l * dim * 4l * nb, false, [cached = true])
        r.head_tok = make_host_buf(TOK_META_BYTES * nb, true)
        r.head_cos_dev = make_device_buf(cos_elems * 4l * nb)
        r.head_cos_host = make_host_buf(cos_elems * 4l * nb, false, [cached = true])
    }
    r.xq_dev = make_call_buf(wide * nb)            // int8 quants, 1 byte/elem
    r.xs_dev = make_device_buf((wide / 32l) * 4l * nb)
    r.kv_dev = make_device_buf((qd + 2l * kv_dim) * 4l * nb)
    r.q_dev = q_gated ? make_device_buf(2l * qd * 4l * nb) : r.kv_dev   //! an ungated q row is the k/v row's front (its first qd elements): one q+k+v GEMV dispatch lands all three
    r.attn_dev = make_device_buf(qd * 4l * nb)
    r.attn_nsplit = da_nsplit(da_attn_row_wgs(n_heads, n_heads / (kv_dim / head_size), 1l), int64(g_gpu.attn_wave))
    r.attn_cnt_off = n_heads * max(r.attn_nsplit, RD_TILE_FAR_PIECES) * (head_size + 2l) * nb   // the pieces: no dispatch splits past the one-row form's count or the far row's
    r.attn_part_dev = make_device_buf((r.attn_cnt_off + n_heads * nb) * 4l)   //! a counter a (row, kv head, slab) group: a head a group at most, whatever a layer's GQA group
    upload_zeros(r.attn_part_dev, r.attn_cnt_off * 4l, n_heads * nb * 4l)   //! the arrival counters start at rest; the last piece of each group rearms its own
    r.ar_cnt_dev = make_device_buf(16l)
    upload_zeros(r.ar_cnt_dev, 0l, 16l)   //! the counter starts at zero; every epilogue dispatch leaves it there
    r.aq_dev = make_device_buf(qd * nb)
    r.as_dev = make_device_buf((qd / 32l) * 4l * nb)
    r.gate_dev = make_device_buf(hidden * 4l * max(nb, 2l))   // the merged gate-up GEMV lands both rows here at one row
    r.up_dev = make_device_buf(hidden * 4l * nb)
    r.ffnout_dev = make_device_buf(dim * 4l * nb)
    r.xb2_dev = make_device_buf(dim * 4l * nb)
    r.n_attn = n_attn
    r.mir_units = mir_units + mir_slack_units
    if (dt == KVDtype.nvfp4 && (r.mir_units & 1l) != 0l) {
        panic("vk decode: an nvfp4 mirror's region is whole 64-element groups, whose words its stamps read - {r.mir_units} units is half a group off")
    }
    r.regions = regions
    // the largest allocations of the load, one pair a slab: a heap the last model fragmented can refuse them though the plan fit - decline, never die mid-upload
    r.k_slabs |> reserve(max(n_slabs, 1l))
    r.v_slabs |> reserve(max(n_slabs, 1l))
    for (_si in range64(max(n_slabs, 1l))) {
        let mir = zeroed_pair(rd_mir_bytes())
        r.k_slabs |> push(mir.a)
        r.v_slabs |> push(mir.b)
        if (mir.a == 0ul || mir.b == 0ul) {
            to_log(LOG_WARNING, "dasLLAMA vulkan resident: the KV mirror ({(2l * rd_mir_bytes() * max(n_slabs, 1l)) >> 20l} MB in {max(n_slabs, 1l)} slab pairs for {regions} regions of ctx {seq_cap}) found no room on the device - resident driver declines, the load fails\n")
            return false
        }
    }
    if (kvtq4) {
        var signs : array<float>
        tq4_fill_signs(signs, KV_TQ4_SIGNS)
        r.tq4_signs_dev = make_device_buf(KV_TQ4_SIGNS * 4l)
        upload_region_at(r.tq4_signs_dev, 0l, unsafe(addr<uint8 const?>(signs[0])), KV_TQ4_SIGNS * 4l)
        delete signs
    }
    if (kvq) {
        r.kst_dev = make_device_buf(kv_dim * 4l * nb)
        r.vst_dev = make_device_buf(kv_dim * 4l * nb)
        r.stage_tok = make_host_buf(TOK_META_BYTES * nb, true)
        unsafe {
            var sm = reinterpret<TokMeta?>(r.stage_tok.mapped)
            for (i in range64(nb)) {   // row i stands at position i in region 0: its key count is the rows to it
                sm[i] = TokMeta(pos = uint(i), cnt = uint(i + 1l))
            }
        }
    }
    r.hybrid = hybrid
    if (hybrid) {
        r.dn_cd = dn.cd; r.dn_kd = dn.kd; r.dn_di = dn.di; r.dn_nvh = dn.nvh; r.dn_nkh = dn.nkh; r.dn_ds = dn.ds; r.dn_dconv = dn.dconv
        r.dn_ba_f32 = dn.ba_f32
        r.dn_zsig = dn.zsig
        r.dn_state_f16 = dn.state_f16
        if (r.dn_state_f16) {
            to_log(LOG_INFO, "dasLLAMA vulkan resident: the recurrent state is half floats on the device (set_recurrent_state, the server's recurrent_state; `f32` keeps floats) - {(dn.nvh * dn.ds * dn.ds * 2l) >> 10l} KB a layer a region\n")
        }
        r.dn_proj_dev = make_device_buf((dn.cd + dn.di) * 4l * nb)
        r.dn_oq_dev = make_device_buf(DND_OQ_BYTES * nb)
        r.dn_os_dev = make_device_buf(DND_OS_BYTES * nb)
        r.dn_of_dev = make_device_buf(DND_OQ_BYTES * 4l * nb)
        r.dn_parity |> resize(regions)
        r.pf_dn_cur |> resize(regions)
        ensure_dnd_state()   // the staging buffers the state uploads and flushes ride
    }
    // the eps/ascale pair sits past `rdec_norms_len`'s floats; the fused ar+requant reads it (its binding 4 is the scale output)
    r.ar_scal_off = rdec_norms_len(n_layers, dim, qk_norm ? head_size : 0l, head)
    r.norms_bytes = (r.ar_scal_off + 2l) * 4l
    r.norms_dev = make_device_buf(r.norms_bytes)
    // cos layout: this token's cos[half]+sin[half] per rope class, one class's row after the other
    // (the qkn class twin reads its norm rows from the norms buffer directly, so nothing else rides the cos plane)
    r.cos_elems = cos_elems
    r.cos_dev = make_call_buf(r.cos_elems * 4l * nb)   //! a row's rope row each, the N-row command's rows behind the first
    r.logits_dev = make_device_buf(vocab * 4l * nb, r.log_xfer)
    r.dummy = make_device_buf(256l)
    r.x_host = make_host_buf(dim * 4l * nb, false, [cached = true])
    r.cos_host = make_host_buf(r.cos_elems * 4l * nb, false, [cached = true])
    verify(int64(typeinfo sizeof(type<TokMeta>)) == TOK_META_BYTES, "vk decode: the TokMeta row and TOK_META_BYTES disagree")
    r.tok_meta = make_host_buf(TOK_META_BYTES * nb, true)   // the one-row command's row is row 0
    r.logits_host = make_host_buf(vocab * 4l * nb, false, [cached = true, xfer_shared = r.log_xfer])
    r.pick_dev = make_device_buf(4l * nb, r.log_xfer)
    r.pick_part_max_dev = make_device_buf(4l * nb * RD_PICK_CHUNKS)
    r.pick_part_id_dev = make_device_buf(4l * nb * RD_PICK_CHUNKS)
    r.pick_host = make_host_buf(4l * nb, false, [cached = true, xfer_shared = r.log_xfer])
    for (k in range(3)) {
        r.xlog_recorded[k] |> resize(nb + 1l)
        alloc_cmds(r.xlog_cmd[k], nb + 1l, r.log_xfer, true)
    }
    verify(cls_sel_layout_agrees(), "vk decode: the selection kernel's layout and the engine's SEL_* constants disagree")
    r.sel_words = make_host_buf(SEL_WORDS * 4l * nb, true)
    r.sel_hdr_dev = make_device_buf(cls_sel_plane_bytes(0l, nb), r.log_xfer)
    r.sel_id_dev = make_device_buf(cls_sel_plane_bytes(1l, nb), r.log_xfer)
    r.sel_val_dev = make_device_buf(cls_sel_plane_bytes(2l, nb), r.log_xfer)
    r.sel_rec_dev = make_device_buf(cls_sel_plane_bytes(3l, nb), r.log_xfer)
    r.sel_host = make_host_buf(cls_sel_plane_off(4l, nb), false, [cached = true, xfer_shared = r.log_xfer])
    r.sel_recorded |> resize(nb + 1l)
    alloc_cmds(r.sel_cmd, nb + 1l, true)
    r.unsplit_on = r.attn_nsplit > 1l   //! the twins' availability is the device's, decided where their buffers are allocated: never a record's side effect
    r.wide_on = r.attn_nsplit > RD_SPLIT_PIECES
    r.tok_n_recorded |> resize(nb + 1l)
    alloc_cmds(r.cmd_n, nb + 1l, true)
    alloc_cmds(r.cmd_n_unsplit, nb + 1l, r.unsplit_on)
    r.tok_seq_recorded |> resize(nb + 1l)
    alloc_cmds(r.cmd_seq, nb + 1l, true)
    alloc_cmds(r.cmd_seq_unsplit, nb + 1l, r.unsplit_on)
    r.kv_readback = make_host_buf(2l * kv_dim * 4l * KV_READBACK_ROWS, false, [cached = true])
    ensure_ffn_state()   // hq_dev/hs_dev for the FFN act+requant
    r.tok_recorded |> resize(regions)
    r.tok_wide_recorded |> resize(regions)
    r.head_draft_recorded |> resize(head ? regions : 0l)
    if (r.verify_rows > 0l) {
        let vsets = (hybrid ? regions : 1l) * (nb + 1l)
        r.v_recorded |> resize(vsets)
        alloc_cmds(r.v_cmd, vsets, true)
        alloc_cmds(r.v_cmd_unsplit, vsets, r.unsplit_on)
    }
    alloc_cmds(r.cmd, regions, true)
    alloc_cmds(r.cmd_unsplit, regions, r.unsplit_on)
    alloc_cmds(r.cmd_wide, regions, r.wide_on)
    alloc_cmds(r.head_draft_cmd, head ? regions : 0l, true)
    return true
}

def private alloc_cmds(var arr : array<VkCommandBuffer>; n : int64; on : bool; xfer : bool = false) {
    arr |> reserve(long_length(arr) + n)
    for (_i in range64(n)) {
        arr |> push(!on ? VkCommandBuffer() : (xfer ? alloc_xfer_cmd() : alloc_cmd()))
    }
}

def private zeroed_pair(bytes : int64) : tuple<a : uint64; b : uint64> {
    let pair = (a = try_call_buf(bytes), b = try_call_buf(bytes))
    if (pair.a != 0ul && pair.b != 0ul) {
        cmd_one_shot() $(raw : VkCommandBuffer; var _h : VkHaz) {
            cmd_fill_zero(raw, pair.a, 0l, bytes)
            cmd_fill_zero(raw, pair.b, 0l, bytes)
        }
    }
    return pair
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def vk_rdec_select_region(region : int64) {
    assert(g_rd != null && region >= 0l && region < g_rd.regions, "vk_rdec_select_region: no such mirror region")
    if (region != g_rd.region) {
        rd_chain_settle()
    }
    g_rd.region = region
}

//! Upload the norm-weight rows once: [rms_att[0], rms_ffn[0], ..., rms_att[L-1], rms_ffn[L-1],
//! rms_final], dim floats each, exactly the layout the layer w_offs index. Under qk_norm the
//! per-head [rms_q[l], rms_k[l]] x L rows (head_size floats each) follow.
[cold_path]
def vk_rdec_upload_norms(norms : array<float>; obias : bool) {
    if (g_gpu != null && g_gpu.dry) {
        return
    }
    assert(g_rd != null, "vk_rdec_upload_norms before prepare")
    g_rd.has_obias = obias
    upload_region_at(g_rd.norms_dev, 0l, unsafe(addr<uint8 const?>(norms[0])), long_length(norms) * 4l)
    // the fused-rail constants: eps/ascale past the norm rows (qk_norm rows serve in place — the
    // qkn class twin binds the norms buffer directly)
    var pair : float[2]
    pair[0] = g_rd.eps
    pair[1] = 1.0   // ascale — the residual add is unscaled in the decode driver
    upload_region_at(g_rd.norms_dev, g_rd.ar_scal_off * 4l, unsafe(addr<uint8 const?>(pair[0])), 8l)
    // norms are the last upload of the resident arm sequence — report the accumulated cost
    vk_upload_report(key_exists(g_gpu.dev_mapped, g_rd.norms_dev))
}


//! ... over the resident x feed: the `dim`-wide quant rows of the `nb` regions at `xq_dev` / `xs_dev`
def private arena_gemv_set_x(fmt : int; p : tuple<wq : uint64; ws : uint64; wqb : int64; wsb : int64>; meta : uint64; y : uint64; y_bytes : int64; ybit : uint) : VkDescriptorSet {
    let dim = g_rd.dim
    let nb = g_rd.nb
    return gemv_planes_set(fmt, p, meta, META_BYTES, 0u, g_rd.xq_dev, g_rd.xs_dev, dim * nb, (dim / 32l) * 4l * nb, VHZ_XQ, y, y_bytes, ybit)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private rd_ffn_sets(var L : RLayer; b1, b3, b2 : int64; f1, f3, f2 : int) {
    let dim = g_rd.dim
    let hid = L.hid
    let nb = g_rd.nb
    let p1 = arena_planes(f1, b1)
    let p3 = arena_planes(f3, b3)
    let p2 = arena_planes(f2, b2)
    rd_tail_sets_bare(L, f1, f3, f2)
    L.b1 = b1; L.b3 = b3; L.b2 = b2
    L.m_gate = rd_meta(); L.m_up = rd_meta(); L.m_gu = rd_meta(); L.m_down = rd_meta()
    // gate/up GEMV
    L.s_gate = arena_gemv_set_x(f1, p1, L.m_gate.buf, g_rd.gate_dev, hid * 4l * nb, VHZ_GATE)
    L.s_up = arena_gemv_set_x(f3, p3, L.m_up.buf, g_rd.up_dev, hid * 4l * nb, VHZ_UP)
    // act+requant (class): gate@0, up@1, hq@2, hs@3
    L.s_actrq = set_actrq_cls(fixed_array(g_rd.gate_dev, g_rd.up_dev, g_gpu.hq_dev, g_gpu.hs_dev),
        fixed_array(hid * 4l * nb, hid * 4l * nb, BATCH_HQ_BYTES, BATCH_HS_BYTES),
        fixed_array(VHZ_GATE, VHZ_UP, VHZ_HQ, VHZ_HQ))
    //! the fused form: gate and up q8 planes over the Q8_0 x, the hidden row's Q8_0 quants out (DASLLAMA_VK_FUSE=0 keeps the three dispatches)
    L.gate_up_fused = rd_gu_fits(f1, f3, f2) && vk_fuse_on() && (vk_fuse_bisect_bits() & FUSE_BX_GU) == 0l
    L.gu_merged = !L.gate_up_fused && vk_fuse_on() && f1 == f3 && arena_slab_idx(b1) == arena_slab_idx(b3)
    if (L.gu_merged) {
        L.s_gu_merged = arena_gemv_set_x(f1, p1, L.m_gu.buf, g_rd.gate_dev, hid * 4l * max(nb, 2l), VHZ_GATE)
        L.s_actrq_merged = set_actrq_cls(fixed_array(g_rd.gate_dev, g_rd.gate_dev, g_gpu.hq_dev, g_gpu.hs_dev),
            fixed_array(hid * 4l * max(nb, 2l), hid * 4l * max(nb, 2l), BATCH_HQ_BYTES, BATCH_HS_BYTES),
            fixed_array(VHZ_GATE, VHZ_GATE, VHZ_HQ, VHZ_HQ))
    }
    if (L.gate_up_fused) {
        verify(ensure_q8_gemv_gu_n1_cls(), "vk decode: the fused gate-up class rail must engage on a live device")
        let gu = rd_gu_binds(L)
        L.s_gu = set_q8_gemv_gu_n1_cls(gu.bufs, gu.sizes, gu.bits)
    }
    // down GEMV -> ffnout
    L.s_down = gemv_planes_set(f2, p2, L.m_down.buf, META_BYTES, 0u, g_gpu.hq_dev, g_gpu.hs_dev, hid * nb, (hid / 32l) * 4l * nb, VHZ_HQ, g_rd.ffnout_dev, dim * 4l * nb, VHZ_FFO)
}

def private rd_gu_fits(f1, f3, f2 : int) : bool => f1 == int(KqFmt.q8) && f3 == int(KqFmt.q8) && !kq_sb(f2)

def private rd_wo_ar_fits(L : RLayer) : bool => !L.recurrent && L.fo == int(KqFmt.q8) && L.rq_ffn_stamp == RqStamp.rq

def private rd_down_ar_fits(L : RLayer) : bool => has_dense_triple(L) && L.f2 == int(KqFmt.q8) && (L.ple || L.rq_next_stamp == RqStamp.rq)

def private rd_gu_binds(L : RLayer) : tuple<bufs : uint64[8]; sizes : int64[8]; bits : uint[8]> {
    let dim = g_rd.dim
    let nb = g_rd.nb
    let p1 = arena_planes(L.f1, L.b1)
    let p3 = arena_planes(L.f3, L.b3)
    return (bufs = fixed_array(p1.wq, p1.ws, p3.wq, p3.ws, g_rd.xq_dev, g_rd.xs_dev, g_gpu.hq_dev, g_gpu.hs_dev),
        sizes = fixed_array(p1.wqb, p1.wsb, p3.wqb, p3.wsb, dim * nb, (dim / 32l) * 4l * nb, BATCH_HQ_BYTES, BATCH_HS_BYTES),
        bits = fixed_array(0u, 0u, 0u, 0u, VHZ_XQ, VHZ_XQ, VHZ_HQ, VHZ_HQ))
}

def private rd_topk_binds() : tuple<bufs : uint64[8]; sizes : int64[8]; bits : uint[8]> {
    let slots_bytes = MAX_ROUTED_SLOTS * 4l
    return (bufs = fixed_array(g_rd.moe_dlog_dev, g_rd.moe_meta1_dev, g_rd.moe_meta3_dev, g_rd.moe_meta2_dev, g_rd.moe_dw_dev, g_rd.moe_ds_dev, g_rd.moe_rb_dev, g_rd.moe_eidx_dev),
        sizes = fixed_array(g_rd.ner * 4l * g_rd.nb, META_BYTES, META_BYTES, META_BYTES, slots_bytes, g_rd.moe_ds_bytes, g_rd.moe_rb_bytes, slots_bytes),
        bits = fixed_array(VHZ_MRT, VHZ_MRT, VHZ_MRT, VHZ_MRT, VHZ_MRT, 0u, 0u, VHZ_MRT))
}

def private rd_quant_xb_set() : VkDescriptorSet => rd_rq_set(g_rd.xb_dev, VHZ_XB, g_rd.xq_dev, g_rd.xs_dev, VHZ_XQ, g_rd.dim)

def private rd_rq_set(src : uint64; sbit : uint; q, s : uint64; qbit : uint; n : int64) : VkDescriptorSet {
    let nb = g_rd.nb
    return set_rq_cls(fixed_array(src, q, s), fixed_array(n * 4l * nb, n * nb, (n / 32l) * 4l * nb), fixed_array(sbit, qbit, qbit))
}

def private rd_ar_set(add : uint64; abit : uint; out : uint64; obit : uint) : VkDescriptorSet {
    let rb = g_rd.dim * 4l * g_rd.nb
    return set_cls_ar(fixed_array(g_rd.x_dev, add, g_rd.norms_dev, out), fixed_array(rb, rb, g_rd.norms_bytes, rb), fixed_array(VHZ_X, abit, 0u, obit))
}

def private rd_quad_all(L : RLayer; pred : block<(f : int) : bool>) : bool
    => invoke(pred, L.fq) && (L.kv_shared || (invoke(pred, L.fk) && (L.vfk || invoke(pred, L.fv)))) && invoke(pred, L.fo)

def private rd_triple_all(f1, f3, f2 : int; pred : block<(f : int) : bool>) : bool => invoke(pred, f1) && invoke(pred, f3) && invoke(pred, f2)

def private rd_layer_slot(l : int64) {
    while (long_length(g_rd.layers) <= l) {
        g_rd.layers |> emplace(RLayer())
    }
}

//! a layer's attention geometry, from the resident plan's per-layer record
def private rd_layer_geom(var L : RLayer; g : RdecLayerGeom) {
    L.hs = g.hs; L.qd = g.qd; L.kvd = g.kvd; L.hid = g.hid; L.rot = g.rot
    L.kv_mul = g.kvd > 0l ? g_rd.n_heads / (g.kvd / g.hs) : 1l
    L.pre_post = g.pre_post
    L.gelu = g.gelu
    L.vfk = g.vfk
    L.vnorm = g.vnorm
    L.out_scale = g.out_scale
    L.kv_shared = g.kv_shared
    L.attn_cap = g.attn_cap
    L.moe_g4 = g.moe_g4
    L.window = g.window
    L.ring = g.ring
    L.mir_base = g.mir_base
    L.mir_slab = g.mir_slab
    L.cbase = g.cbase
    L.boff = g.boff
    if (g_rd.kv_dt == KVDtype.nvfp4 && g.kvd > 0l && ((L.mir_base & 1l) != 0l || L.kvd % 64l != 0l || L.hs % 64l != 0l)) {
        panic("vk decode: an nvfp4 layer's base, rows and heads are whole 64-element groups, whose words its stamps read - base {L.mir_base} units, kv_dim {L.kvd}, head {L.hs}")
    }
}

//! Register a dense layer's arena block indices + formats and build its descriptor sets. Called
//! once per layer after prepare. `mir_idx` is the layer's K/V mirror slot (attention layers only).
def vk_rdec_set_layer(l, mir_idx : int64; bq, bk, bv, bo, b1, b3, b2 : int64; fq, fk, fv, fo, f1, f3, f2 : int; g : RdecLayerGeom) {
    if (g_gpu != null && g_gpu.dry) {
        return
    }
    assert(g_rd != null, "vk_rdec_set_layer before prepare")
    rd_layer_slot(l)
    var L & = unsafe(g_rd.layers[l])
    rd_layer_geom(L, g)
    L.qsa_slot = g_rd.qsa ? mir_idx : -1l
    rd_attn_sets(L, mir_idx, bq, bk, bv, bo, fq, fk, fv, fo, f1, f3, f2, g_rd.tok_meta.buf, g_rd.cos_dev)
    rd_ffn_sets(L, b1, b3, b2, f1, f3, f2)
    L.made = true
    rd_invalidate_token()   //! the recorded chain references the replaced sets
}

//! the attention half of a layer's registration: the quad's blocks, formats and sets (f1 / f3 / f2
//! name the layer's FFN feed forms for the class-rail check); the layer's geometry is set already. `tok` and `cos` are the
//! TokMeta block and rope rows its rope and attention read: the trunk's, or the NextN head's own
[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-tq4-basis")]
def private rd_attn_sets(var L : RLayer; mir_idx : int64; bq, bk, bv, bo : int64; fq, fk, fv, fo, f1, f3, f2 : int; tok, cos : uint64) {
    unsafe {
        L.recurrent = false
        L.mir_idx = mir_idx
        L.bq = bq; L.bk = bk; L.bv = bv; L.bo = bo
        L.fq = fq; L.fk = fk; L.fv = fv; L.fo = fo
        let dim = g_rd.dim
        let qd = L.qd
        let kvd = L.kvd
        let nb = g_rd.nb
        let pq = arena_planes(fq, bq)
        let pk = L.kv_shared ? pq : arena_planes(fk, bk)   //! a shared-KV layer has no k/v planes: the q planes fill the slots, the k/v sets stay unused
        let pv = (L.vfk || L.kv_shared) ? pk : arena_planes(fv, bv)   //! no v plane: the k planes fill the slot, the v set stays unused
        let po = arena_planes(fo, bo)
        let anykq = kq_sb(fq) || kq_sb(fo) || kq_sb(f1) || kq_sb(f2)   //! kq consumers take the Q8_K quant/act forms
        let dt = g_rd.kv_dt
        let kv16 = rd_kv16()
        let kvq = rd_kv_block_codec()
        verify(ensure_cls_dn_rq() && ensure_cls_ar() && ensure_cls_ar_rq_b() && ensure_q8_actrq_cls() && ensure_q8_gemv_gu_n1_cls()
            && (kv16 ? ensure_rope_kv_f16_cls() : ensure_rope_kv_cls())
            && (kvq || da_attn_stamp_ensure(dt, DaSlab.four))
            && (kvq || da_slab_of(g_rd.has_sinks, L.kv_mul) != DaSlab.two || da_attn_stamp_ensure(dt, DaSlab.two))
            && (!g_rd.qk_norm || (ensure_qk_rms_cls()
                && (kv16 ? ensure_qkn_rope_f16_cls() : ensure_qkn_rope_cls())))
            && (!anykq || (ensure_cls_q8k_rq() && ensure_q8k_actrq_cls()))
            && (rd_quad_all(L) $(f) => gemv_cls_ensure(f))
            && (rd_triple_all(f1, f3, f2) $(f) => gemv_cls_ensure(f)),
            "vk decode: the class rails must engage on a live device")
        L.m_q = rd_meta(); L.m_k = rd_meta(); L.m_v = rd_meta(); L.m_wo = rd_meta()
        L.s_quant_xb = rd_quant_xb_set()
        let qbytes = (g_rd.q_gated ? 2l * qd : qd) * 4l
        let qplane = g_rd.q_gated ? qbytes * nb : (qd + 2l * kvd) * 4l * nb   //! the q rows' plane: an ungated row's q sits in its projection row, a row every `qd + 2 kvd`
        // q/k/v class GEMV: planes @0/1, regions@2, xq@3, xs@4, out@5
        L.s_q = arena_gemv_set_x(fq, pq, L.m_q.buf, g_rd.q_dev, qplane, VHZ_Q)
        if (!L.kv_shared) {
            L.s_k = arena_gemv_set_x(fk, pk, L.m_k.buf, g_rd.kv_dev, (qd + 2l * kvd) * 4l * nb, VHZ_KVK)
        }
        if (!L.vfk && !L.kv_shared) {
            L.s_v = arena_gemv_set_x(fv, pv, L.m_v.buf, g_rd.kv_dev, (qd + 2l * kvd) * 4l * nb, VHZ_KVV)
        }
        L.kv_merged = !L.vfk && !L.kv_shared && fk == fv && arena_slab_idx(bk) == arena_slab_idx(bv)   //! same-format k/v in one slab: one two-region dispatch fills both halves
        if (L.kv_merged) {
            L.s_kv = arena_gemv_set_x(fk, pk, L.m_k.buf, g_rd.kv_dev, (qd + 2l * kvd) * 4l * nb, VHZ_KVK | VHZ_KVV)
        }
        L.qkv_merged = (vk_fuse_on() && !g_rd.q_gated && !L.kv_shared && fq == fk && (L.vfk || fq == fv) && qd % kvd == 0l
            && arena_slab_idx(bq) == arena_slab_idx(bk) && (L.vfk || arena_slab_idx(bq) == arena_slab_idx(bv)))   //! q, k (and v) of one format in one slab: one dispatch of kvd-row regions fills the whole row
        if (L.qkv_merged) {
            L.s_qkv = arena_gemv_set_x(fq, pq, L.m_q.buf, g_rd.kv_dev, (qd + 2l * kvd) * 4l * nb, VHZ_Q | VHZ_KVK | VHZ_KVV)
        }
        let mirbytes = rd_mir_bytes()
        let cosbytes = g_rd.cos_elems * 4l
        let bias_bind = rd_bias_bind()
        let stagebytes = g_rd.kv_dim * 4l * nb
        let (kmir, vmir) = rd_slab(L)
        let kstore = kvq ? g_rd.kst_dev : kmir
        let vstore = kvq ? g_rd.vst_dev : vmir
        let storebytes = kvq ? stagebytes : mirbytes
        let storebit = kvq ? VHZ_VST : VHZ_MIR
        let storetok = kvq ? g_rd.stage_tok.buf : tok
        if (g_rd.qk_norm) {
            // per-head q/k rmsnorm (class): q rows, k rows (kv_dev — kbase=qd rides the push), norms
            L.s_qkn = set_qk_rms_cls(fixed_array(g_rd.q_dev, g_rd.kv_dev, g_rd.norms_dev),
                fixed_array(qplane, (qd + 2l * kvd) * 4l * nb, g_rd.norms_bytes),
                fixed_array(VHZ_Q, VHZ_KVK, 0u))
            // the fused twin (class): norm rows bind the norms buffer, mirror row rides TokMeta, the bias rows their buffer, the V source the projection rows
            let qrbufs = fixed_array(g_rd.q_dev, g_rd.kv_dev, kstore, vstore, cos, g_rd.norms_dev, storetok, bias_bind.buf, g_rd.kv_dev)
            let qrsizes = fixed_array(qplane, (qd + 2l * kvd) * 4l * nb, storebytes, storebytes, cosbytes * nb, g_rd.norms_bytes, TOK_META_BYTES * nb, bias_bind.bytes,
                (qd + 2l * kvd) * 4l * nb)
            let qrbits = fixed_array(VHZ_Q, VHZ_KVK | VHZ_KVV, storebit, storebit, VHZ_COS, 0u, 0u, 0u, VHZ_KVK | VHZ_KVV)
            L.s_qkn_rope = (kv16 ? set_qkn_rope_f16_cls(qrbufs, qrsizes, qrbits)
                : set_qkn_rope_cls(qrbufs, qrsizes, qrbits))
        }
        //! rope+store on the shared template's class: the [q | k | v] rows as the k and v views, the cos/sin plane as the cos and sin views
        let kvbytes = (qd + 2l * kvd) * 4l * nb
        let rbufs = fixed_array(g_rd.q_dev, g_rd.kv_dev, g_rd.kv_dev, kstore, vstore, bias_bind.buf, cos, cos, storetok)
        let rsizes = fixed_array(qplane, kvbytes, kvbytes, storebytes, storebytes, bias_bind.bytes, cosbytes * nb, cosbytes * nb, TOK_META_BYTES * nb)
        let rbits = fixed_array(VHZ_Q, VHZ_KVK | VHZ_KVV, VHZ_KVK | VHZ_KVV, storebit, storebit, 0u, VHZ_COS, VHZ_COS, 0u)
        L.s_rope = kv16 ? set_rope_kv_f16_cls(rbufs, rsizes, rbits) : set_rope_kv_cls(rbufs, rsizes, rbits)
        if (rd_kvq8() || rd_kvnv4()) {   //! the nvfp4 store takes the q8_0 store's planes
            let sbufs = fixed_array(g_rd.kst_dev, g_rd.vst_dev, kmir, vmir, tok)
            let ssizes = fixed_array(stagebytes, stagebytes, mirbytes, mirbytes, TOK_META_BYTES * nb)
            let sbits = fixed_array(VHZ_VST, VHZ_VST, VHZ_MIR, VHZ_MIR, 0u)
            L.s_kv_store = rd_kvnv4() ? set_kv_nv4_store_cls(sbufs, ssizes, sbits) : set_kv_q8_store_cls(sbufs, ssizes, sbits)
        }
        if (rd_kvtq4()) {
            let signbytes = KV_TQ4_SIGNS * 4l
            L.s_kv_store = set_kv_tq4_store_cls(fixed_array(g_rd.q_dev, g_rd.kst_dev, g_rd.vst_dev, kmir, vmir, g_rd.tq4_signs_dev, tok),
                fixed_array(qplane, stagebytes, stagebytes, mirbytes, mirbytes, signbytes, TOK_META_BYTES * nb),
                fixed_array(VHZ_Q, VHZ_VST, VHZ_VST, VHZ_MIR, VHZ_MIR, 0u, 0u))
            L.s_unrot = set_kv_tq4_unrot_cls(fixed_array(g_rd.attn_dev, g_rd.q_dev, g_rd.tq4_signs_dev),
                fixed_array(qd * 4l * nb, qplane, signbytes), fixed_array(VHZ_ATT, VHZ_Q, 0u))
        }
        // the partials ride the attention-out bit (written and read within the pass); the folded requant lands in the wo feed's aq/as
        let partbytes = (g_rd.attn_cnt_off + g_rd.n_heads * nb) * 4l
        if (L.qsa_slot >= 0l) {
            verify(L.qsa_slot < g_rd.qsa_slots && !da_slab_is_g2(L.kv_mul), "vk decode: an indexer layer is one of the indexer's slots, its group over two query heads")
            L.s_attn = da_attn_qsa_set(dt,
                fixed_array(g_rd.q_dev, kmir, vmir, g_rd.attn_dev, tok, g_rd.attn_part_dev, g_rd.aq_dev, g_rd.as_dev, g_rd.qsa_list_dev),
                fixed_array(qplane, mirbytes, mirbytes, qd * 4l * nb, TOK_META_BYTES * nb, partbytes, qd * nb, (qd / 32l) * 4l * nb, g_rd.qsa_lw * 4l * nb),
                fixed_array(VHZ_Q, VHZ_MIR, VHZ_MIR, VHZ_ATT, 0u, VHZ_ATT, VHZ_AQ, VHZ_AQ, VHZ_QSA))
        } else {
            L.s_attn = da_attn_stamp_set(dt, da_slab_of(g_rd.has_sinks, L.kv_mul),
                fixed_array(g_rd.q_dev, kmir, vmir, g_rd.attn_dev, tok, g_rd.attn_part_dev, g_rd.aq_dev, g_rd.as_dev, g_rd.sinks_dev),
                fixed_array(qplane, mirbytes, mirbytes, qd * 4l * nb, TOK_META_BYTES * nb, partbytes, qd * nb, (qd / 32l) * 4l * nb, g_rd.sinks_bytes),
                fixed_array(VHZ_Q, VHZ_MIR, VHZ_MIR, VHZ_ATT, 0u, VHZ_ATT, VHZ_AQ, VHZ_AQ, 0u))
        }
        L.attn_tile = rd_attn_tile_ok(L)
        L.attn_tile_far = rd_attn_tile_far_ok(L)
        if (L.attn_tile || L.attn_tile_far) {
            L.s_attn_tile = set_fa_khr_dec_cls(fixed_array(g_rd.q_dev, kmir, vmir, g_rd.attn_part_dev, tok),
                fixed_array(qplane, mirbytes, mirbytes, partbytes, TOK_META_BYTES * nb), fixed_array(VHZ_Q, VHZ_MIR, VHZ_MIR, VHZ_ATT, 0u))
        }
        // quantize attn -> aq/as
        L.s_quant_at = rd_rq_set(g_rd.attn_dev, VHZ_ATT, g_rd.aq_dev, g_rd.as_dev, VHZ_AQ, qd)
        // wo GEMV -> xb2
        L.s_wo = gemv_planes_set(fo, po, L.m_wo.buf, META_BYTES, 0u, g_rd.aq_dev, g_rd.as_dev, qd * nb, (qd / 32l) * 4l * nb, VHZ_AQ, g_rd.xb2_dev, dim * 4l * nb, VHZ_XB2)
    }
}

// ===== the MoE form: the router plane, the routed block of the token command =====

let private MOE_MAX_EXPERTS = TOPK_EXPERTS_MAX   //! the select kernels' one-workgroup reach (`topk_depth`)

var private g_rd_has_host_layers = false   //! some of the loaded model's routed layers serve their experts on the host (`vk_rdec_set_host_experts`): there the router alone runs on the device and the host selects and sums

//! call after the prepare, before the MoE prepare (it then allocates the host sums' landings) and before the layers register (a host layer: `be1 < 0`)
def vk_rdec_set_host_experts(on : bool) {
    g_rd_has_host_layers = on
    if (g_rd != null) {
        g_rd.experts_host = on
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def vk_rdec_prepare_moe(ne, k, nfe, nsh, n_moe : int64; sh_gated, norm_topk, is_gelu, act_oai : bool; wscale : float; router16 : array<uint16>; dscale : array<float>;
                        rbias : array<float>; gbias : array<float>; ubias : array<float>; dbias : array<float>) : bool {
    let ner = ne + (nsh > 0l && sh_gated ? 1l : 0l)
    let reach = (g_rd_has_host_layers || ne <= MOE_MAX_EXPERTS) && k <= MAX_ROUTED_SLOTS && nfe % 32l == 0l
    if (g_gpu != null && g_gpu.dry) {
        return reach   //! the reach IS the plan decision; everything below is device state
    }
    assert(g_rd != null, "vk_rdec_prepare_moe before prepare")
    let dim = g_rd.dim
    if (!reach || k * max(nfe, dim) * 4l > Y_BYTES || dim % 64l != 0l) {   //! the router tile steps K by 64
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the MoE geometry ({ne} experts, {k} routed, expert width {nfe}, dim {dim}) is outside the routing kernels' reach\n")
        return false
    }
    if (!vk_range_ok((n_moe * ner + ROUTER16_SLACK_ROWS) * dim * 2l)) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the router plane ({n_moe} layers x {ner} rows x {dim}) passes the device's storage range {vk_max_storage_range()}\n")
        return false
    }
    var r & = unsafe(*g_rd)
    r.moe = true
    r.ne = ne
    r.k = k
    if (k > 0l && !rd_routed_slots_fit(r.nb, k)) {   //! the per-row planes hold RD_NB_MAX rows; the N-row command steps as many as the slot planes hold a row's picks for
        r.nb = max(1l, MAX_ROUTED_SLOTS / k)
        r.verify_rows = min(r.verify_rows, r.nb)
        to_log(LOG_INFO, "dasLLAMA vulkan resident: the N-row command steps {r.nb} rows at once - {k} picks a row over {MAX_ROUTED_SLOTS} routed slots\n")
    }
    r.nfe = nfe
    r.nsh = nsh
    r.n_moe = n_moe
    r.ner = ner
    r.sh_gated = sh_gated
    r.norm_topk = norm_topk
    r.is_gelu = is_gelu
    r.act_oai = act_oai
    r.wscale = wscale
    r.router_bias = !empty(rbias)
    r.exps_bias = !empty(gbias)
    if (!(ensure_router_gemv_cls() && ensure_router_gemv_half_cls() && topk_n_ensure(ne) && ensure_cls_ar_comb()
            && ensure_q8_actrq_cls() && ensure_q8k_actrq_cls() && (!r.exps_bias || ensure_q8_actrq_b_cls()))) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the routing class rails declined on this device\n")
        return false
    }
    r.moe_rb_dev = r.dummy
    r.moe_rb_bytes = 256l
    if (r.router_bias) {
        assert(long_length(rbias) == n_moe * ne, "vk_rdec_prepare_moe: the router-bias plane is not [n_moe x ne]")
        r.moe_rb_bytes = long_length(rbias) * 4l
        r.moe_rb_dev = rd_upload_rows(rbias)
    }
    r.moe_gb_dev = r.dummy
    r.moe_ub_dev = r.dummy
    r.moe_gub_bytes = 256l
    if (!r.exps_bias) {   //! the combine reads the down-bias row unconditionally at row base 0: a biasless model binds a ZERO ROW of the model dim, never the one-float dummy
        r.moe_db_bytes = dim * 4l
        r.moe_db_dev = make_device_buf(r.moe_db_bytes)
        upload_zeros(r.moe_db_dev, 0l, r.moe_db_bytes)
    } else {
        assert(long_length(gbias) == n_moe * ne * nfe && long_length(ubias) == n_moe * ne * nfe && long_length(dbias) == n_moe * ne * dim,
            "vk_rdec_prepare_moe: the expert-bias planes are not [n_moe x ne x nfe] / [n_moe x ne x dim]")
        if (!vk_range_ok(max(long_length(gbias), long_length(dbias)) * 4l)) {   //! each bias plane binds as one range
            to_log(LOG_WARNING, "dasLLAMA vulkan resident: an expert-bias plane ({n_moe} layers x {ne} experts x {max(nfe, dim)}) passes the device's storage range {vk_max_storage_range()}\n")
            return false
        }
        r.moe_gub_bytes = long_length(gbias) * 4l
        r.moe_db_bytes = long_length(dbias) * 4l
        r.moe_gb_dev = rd_upload_rows(gbias)
        r.moe_ub_dev = rd_upload_rows(ubias)
        r.moe_db_dev = rd_upload_rows(dbias)
    }
    r.moe_eidx_dev = make_device_buf(MAX_ROUTED_SLOTS * 4l)
    if (vk_pick_log_()) {
        r.pick_log_dev = make_device_buf(n_moe * MAX_ROUTED_SLOTS * 4l)
    }
    let halves = n_moe * r.ner * dim
    if (long_length(router16) < halves) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the model holds {long_length(router16)} router halves of the {halves} the routed layers read ({n_moe} x {r.ner} x {dim}), the one form this home's router reads\n")
        return false
    }
    r.router16_bytes = (halves + ROUTER16_SLACK_ROWS * dim) * 2l
    r.router16_dev = rd_upload_halves(router16, halves, ROUTER16_SLACK_ROWS * dim)
    if (empty(dscale)) {
        r.moe_ds_dev = r.dummy
        r.moe_ds_bytes = 256l
    } else {
        assert(long_length(dscale) == n_moe * ne, "vk_rdec_prepare_moe: the down-scale plane is not [n_moe x ne]")
        r.moe_ds_bytes = long_length(dscale) * 4l
        r.moe_ds_dev = rd_upload_rows(dscale)
    }
    r.moe_ident_dev = make_ramp_buf(MAX_ROUTED_SLOTS, 0l)
    let nb = r.nb
    if (g_rd_has_host_layers) {
        r.ones_dev = make_device_buf(MAX_ROUTED_SLOTS * 4l)
        upload_fill(r.ones_dev, 0l, MAX_ROUTED_SLOTS * 4l, F32_ONE_WORD)
        r.hacc_dev = make_device_buf(dim * 4l * nb)
        r.hx_host = make_host_buf(dim * 4l * nb, false, [cached = true])
        r.hlog_host = make_host_buf(r.ner * 4l * nb, false, [cached = true])
        r.hacc_host = make_host_buf(dim * 4l * nb, false, [cached = true])
    }
    r.moe_dlog_dev = make_device_buf(r.ner * 4l * nb)
    r.moe_dw_dev = make_device_buf(MAX_ROUTED_SLOTS * 4l)
    r.moe_meta1_dev = make_device_buf(META_BYTES)
    r.moe_meta3_dev = make_device_buf(META_BYTES)
    r.moe_meta2_dev = make_device_buf(META_BYTES)
    r.moe_xq_dev = make_device_buf(dim * nb)
    r.moe_xs_dev = make_device_buf((dim / 32l) * 4l * nb)
    r.egate_dev = make_device_buf(k * nfe * 4l * nb)
    r.eup_dev = make_device_buf(k * nfe * 4l * nb)
    r.edown_dev = make_device_buf(k * dim * 4l * nb)
    return true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private rd_moe_sets(var L : RLayer) {
    let dim = g_rd.dim
    let nb = g_rd.nb
    let nfe = g_rd.nfe
    let k = g_rd.k
    if (g_rd.experts_host && L.be1 < 0l) {
        L.experts_host = true
        let rx = L.moe_g4 ? g_rd.x_dev : g_rd.xb_dev   //! the gemma-4 router norms x itself: xb holds the routed feed the host reads
        L.s_router = rd_router_set(rx, L.moe_g4 ? VHZ_X : VHZ_XB, dim * 4l * nb)
        if (!g_rd.hc) {
            let rows_bytes = dim * 4l * nb
            let slots_bytes = MAX_ROUTED_SLOTS * 4l
            if (L.moe_g4) {   //! the host's sum lands as the one routed row of weight one
                verify(ensure_cls_ar_comb_g4(), "vk decode: a host layer's gemma-4 combine class rail must engage on a live device")
                L.s_addr_next = set_cls_ar_comb_g4(fixed_array(g_rd.x_dev, g_rd.moe_ident_dev, g_rd.ones_dev, g_rd.hacc_dev,
                        g_rd.ffnout_dev, g_rd.norms_dev, g_rd.xb_dev),
                    fixed_array(rows_bytes, slots_bytes, slots_bytes, rows_bytes, rows_bytes, g_rd.norms_bytes, rows_bytes),
                    fixed_array(VHZ_X, 0u, 0u, VHZ_MDN, VHZ_FFO, 0u, VHZ_XB))
                return
            }
            verify(ensure_cls_ar_comb(), "vk decode: a host layer's combine-folded residual class rail must engage on a live device")
            L.s_addr_next = set_cls_ar_comb(fixed_array(g_rd.x_dev, g_rd.ffnout_dev, g_rd.norms_dev, g_rd.xb_dev,
                    g_rd.moe_ident_dev, g_rd.ones_dev, g_rd.hacc_dev, g_rd.moe_dlog_dev, g_rd.moe_db_dev, g_rd.moe_eidx_dev),
                fixed_array(rows_bytes, rows_bytes, g_rd.norms_bytes, rows_bytes, slots_bytes, slots_bytes, rows_bytes, g_rd.ner * 4l * nb, g_rd.moe_db_bytes, slots_bytes),
                fixed_array(VHZ_X, VHZ_FFO, 0u, VHZ_XB, 0u, 0u, VHZ_MDN, VHZ_MRT, 0u, 0u))
        }
        return
    }
    let pe1 = arena_planes(L.fe1, L.be1)
    let pe3 = arena_planes(L.fe3, L.be3)
    let pe2 = arena_planes(L.fe2, L.be2)
    verify((rd_triple_all(L.fe1, L.fe3, L.fe2) $(f) => gemv_cls_ensure(f))
        && (kq_sb(L.fe1) ? ensure_cls_q8k_rq() : ensure_cls_dn_rq())
        && (kq_sb(L.fe2) ? ensure_q8k_actrq_cls() : ensure_q8_actrq_cls()),
        "vk decode: the expert class rails must engage on a live device")
    L.xe_own = has_dense_triple(L) && (kq_sb(L.fe1) != kq_sb(L.f1) || L.moe_g4)   //! the gemma-4 routed feed is its own norm of x
    let xqb = L.xe_own ? g_rd.moe_xq_dev : g_rd.xq_dev
    let xsb = L.xe_own ? g_rd.moe_xs_dev : g_rd.xs_dev
    let xq_bytes = dim * nb
    let xs_bytes = (dim / Q8_BLOCK_ELEMS) * 4l * nb
    let rows_bytes = dim * 4l * nb
    let egu_bytes = nb * k * nfe * 4l
    let edn_bytes = nb * k * dim * 4l
    let slots_bytes = MAX_ROUTED_SLOTS * 4l
    if (L.xe_own) {
        L.s_quant_xe = rd_rq_set(g_rd.xb_dev, VHZ_XB, g_rd.moe_xq_dev, g_rd.moe_xs_dev, VHZ_XQ, dim)
    }
    L.pre2_fused = L.moe_g4 && L.xe_own && vk_fuse_on()
    if (L.pre2_fused) {
        L.pre2_stamp = rq_stamp(L.fe1, false)
        verify(ensure_ar_rq_stamp(L.pre2_stamp), "vk decode: the routed feed's fused norm+requant must engage on a live device")
        L.s_pre2_rq = set_ar_rq_stamp(L.pre2_stamp, g_rd.x_dev, VHZ_X, g_rd.moe_xq_dev, g_rd.moe_xs_dev)   //! add off: the aa slot binds x itself
    }
    L.rtn_fused = L.moe_g4 && vk_fuse_on()
    L.s_router = rd_router_set(L.rtn_fused ? g_rd.x_dev : g_rd.xb_dev, L.rtn_fused ? VHZ_X : VHZ_XB, rows_bytes)
    let tk = rd_topk_binds()
    L.s_topk = set_topk_n_cls(tk.bufs, tk.sizes, tk.bits)
    L.s_egate = gemv_planes_set(L.fe1, pe1, g_rd.moe_meta1_dev, META_BYTES, VHZ_MRT, xqb, xsb, xq_bytes, xs_bytes, VHZ_XQ, g_rd.egate_dev, egu_bytes, VHZ_GATE)
    L.s_eup = gemv_planes_set(L.fe3, pe3, g_rd.moe_meta3_dev, META_BYTES, VHZ_MRT, xqb, xsb, xq_bytes, xs_bytes, VHZ_XQ, g_rd.eup_dev, egu_bytes, VHZ_UP)
    if (g_rd.exps_bias) {   //! the biased act: the picks' gate and up bias rows join before the activation
        L.s_eact = set_q8_actrq_b_cls(fixed_array(g_rd.egate_dev, g_rd.eup_dev, g_gpu.hq_dev, g_gpu.hs_dev, g_rd.moe_gb_dev, g_rd.moe_ub_dev, g_rd.moe_eidx_dev),
            fixed_array(egu_bytes, egu_bytes, BATCH_HQ_BYTES, BATCH_HS_BYTES, g_rd.moe_gub_bytes, g_rd.moe_gub_bytes, slots_bytes),
            fixed_array(VHZ_GATE, VHZ_UP, VHZ_HQ, VHZ_HQ, 0u, 0u, VHZ_MRT))
    } else {
        L.s_eact = set_actrq_cls(fixed_array(g_rd.egate_dev, g_rd.eup_dev, g_gpu.hq_dev, g_gpu.hs_dev),
            fixed_array(egu_bytes, egu_bytes, BATCH_HQ_BYTES, BATCH_HS_BYTES),
            fixed_array(VHZ_GATE, VHZ_UP, VHZ_HQ, VHZ_HQ))
    }
    //! one slab: the gate and up stacks share the quant buffer the fused dispatch binds once; the kq twins carry no bias rows and no
    //! clamped act, so a biased or gpt-oss-activated kq stack takes the three dispatches; the per-32 twin (`Mx4GemvGu`, gpt-oss and
    //! gemma-4's MXFP4 stacks) carries both, under its own set layout
    let gu_b32 = !kq_sb(L.fe1)
    // the fused step's hidden rows are Q8_0 blocks: a superblock down stack reads them through its `GEMV_SHELL_XB` stamp, a scale a block
    let down_xb = kq_sb(L.fe2) && gemv_shell_fmt(L.fe2, GEMV_SHELL_XB)
    L.egu = (L.fe1 == L.fe3 && gemv_shell_fmt(L.fe1, GEMV_SHELL_GU) && (!kq_sb(L.fe2) || down_xb) && nfe % Q8_BLOCK_ELEMS == 0l && pe1.wq == pe3.wq
        && (gu_b32 || !g_rd.exps_bias && !g_rd.act_oai) && vk_fuse_on() && !vk_egu_split() && gemv_shell_ensure(L.fe1, GEMV_SHELL_GU)
        && (!down_xb || gemv_shell_ensure(L.fe2, GEMV_SHELL_XB)))
    if (L.egu && gu_b32) {
        L.s_egu = set_mx4_gemv_gu_cls(fixed_array(pe1.wq, pe1.ws, g_rd.moe_meta1_dev, xqb, xsb, g_rd.egate_dev, g_rd.moe_meta3_dev, g_rd.moe_gb_dev, g_rd.moe_ub_dev, g_rd.moe_eidx_dev, g_gpu.hq_dev, g_gpu.hs_dev),
            fixed_array(pe1.wqb, pe1.wsb, META_BYTES, dim, (dim / Q8_BLOCK_ELEMS) * 4l, k * nfe * 4l, META_BYTES, g_rd.moe_gub_bytes, g_rd.moe_gub_bytes, MAX_ROUTED_SLOTS * 4l, BATCH_HQ_BYTES, BATCH_HS_BYTES),
            fixed_array(0u, 0u, VHZ_MRT, VHZ_XQ, VHZ_XQ, VHZ_GATE, VHZ_MRT, 0u, 0u, VHZ_MRT, VHZ_HQ, VHZ_HQ))
    } elif (L.egu) {
        L.s_egu = set_kq_gemv_k4_gu_cls(fixed_array(pe1.wq, pe1.ws, g_rd.moe_meta1_dev, xqb, xsb, g_rd.egate_dev, kq_grid_dev(), g_rd.moe_meta3_dev, g_gpu.hq_dev, g_gpu.hs_dev),
            fixed_array(pe1.wqb, pe1.wsb, META_BYTES, dim, (dim / Q8_BLOCK_ELEMS) * 4l, k * nfe * 4l, KQ_GRID_BYTES, META_BYTES, BATCH_HQ_BYTES, BATCH_HS_BYTES),
            fixed_array(0u, 0u, VHZ_MRT, VHZ_XQ, VHZ_XQ, VHZ_GATE, 0u, VHZ_MRT, VHZ_HQ, VHZ_HQ))
    }
    L.s_edown = gemv_planes_set(L.fe2, pe2, g_rd.moe_meta2_dev, META_BYTES, VHZ_MRT, g_gpu.hq_dev, g_gpu.hs_dev, BATCH_HQ_BYTES, BATCH_HS_BYTES, VHZ_HQ, g_rd.edown_dev, edn_bytes, VHZ_MDN)
    L.edown_sum = L.moe_g4 && gemv_shell_fmt(L.fe2, GEMV_SHELL_SUM) && vk_fuse_on() && gemv_shell_ensure(L.fe2, GEMV_SHELL_SUM)
    if (L.edown_sum) {
        L.s_edown_sum = set_q51_gemv_sum_cls(fixed_array(pe2.wq, pe2.ws, g_rd.moe_meta2_dev, g_gpu.hq_dev, g_gpu.hs_dev, g_rd.edown_dev, g_rd.moe_dw_dev),
            fixed_array(pe2.wqb, pe2.wsb, META_BYTES, BATCH_HQ_BYTES, BATCH_HS_BYTES, edn_bytes, slots_bytes),
            fixed_array(0u, 0u, VHZ_MRT, VHZ_HQ, VHZ_HQ, VHZ_MDN, VHZ_MRT))
    }
    if (L.moe_g4) {
        verify(ensure_cls_ar_comb_g4(), "vk decode: the gemma-4 combine-folded residual class rail must engage on a live device")
        L.s_addr_next = set_cls_ar_comb_g4(fixed_array(g_rd.x_dev, g_rd.moe_ident_dev, g_rd.moe_dw_dev, g_rd.edown_dev,
                g_rd.ffnout_dev, g_rd.norms_dev, g_rd.xb_dev),
            fixed_array(rows_bytes, slots_bytes, slots_bytes, edn_bytes, rows_bytes, g_rd.norms_bytes, rows_bytes),
            fixed_array(VHZ_X, 0u, VHZ_MRT, VHZ_MDN, VHZ_FFO, 0u, VHZ_XB))
        return
    }
    verify(ensure_cls_ar_comb(), "vk decode: the combine-folded residual class rail must engage on a live device")
    L.s_addr_next = set_cls_ar_comb(fixed_array(g_rd.x_dev, g_rd.ffnout_dev, g_rd.norms_dev, g_rd.xb_dev,
            g_rd.moe_ident_dev, g_rd.moe_dw_dev, g_rd.edown_dev, g_rd.moe_dlog_dev, g_rd.moe_db_dev, g_rd.moe_eidx_dev),
        fixed_array(rows_bytes, rows_bytes, g_rd.norms_bytes, rows_bytes, slots_bytes, slots_bytes, edn_bytes, g_rd.ner * 4l * nb, g_rd.moe_db_bytes, slots_bytes),
        fixed_array(VHZ_X, VHZ_FFO, 0u, VHZ_XB, 0u, VHZ_MRT, VHZ_MDN, VHZ_MRT, 0u, VHZ_MRT))
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private rd_ensure_comb_sets {
    if (g_rd.comb_sets_made) return
    let nl = g_rd.n_layers
    let dim = g_rd.dim
    let nb = g_rd.nb
    let rows_bytes = dim * 4l * nb
    let slots_bytes = MAX_ROUTED_SLOTS * 4l
    let edn_bytes = nb * g_rd.k * dim * 4l
    for (l in range64(nl)) {
        var L & = unsafe(g_rd.layers[l])
        continue if (!L.moe || L.experts_host)   // a host layer's combine writes the float row: the next head requants it
        let fn = rd_next_feed(l)
        L.comb_rq = vk_fuse_on() && fn.fmt == int(KqFmt.q8) && !fn.storex && (L.moe_g4 ? ensure_cls_ar_comb_g4_rq() : ensure_cls_ar_comb_rq())
        continue if (!L.comb_rq)
        if (L.moe_g4) {
            L.s_comb_rq = set_cls_ar_comb_g4_rq(fixed_array(g_rd.x_dev, g_rd.moe_ident_dev, g_rd.moe_dw_dev, g_rd.edown_dev, g_rd.ffnout_dev, g_rd.norms_dev, g_rd.xq_dev, g_rd.xs_dev),
                fixed_array(rows_bytes, slots_bytes, slots_bytes, edn_bytes, rows_bytes, g_rd.norms_bytes, dim * nb, (dim / Q8_BLOCK_ELEMS) * 4l * nb),
                fixed_array(VHZ_X, 0u, VHZ_MRT, VHZ_MDN, VHZ_FFO, 0u, VHZ_XQ, VHZ_XQ))
        } else {
            L.s_comb_rq = set_cls_ar_comb_rq(fixed_array(g_rd.x_dev, g_rd.ffnout_dev, g_rd.norms_dev, g_rd.xq_dev,
                    g_rd.moe_ident_dev, g_rd.moe_dw_dev, g_rd.edown_dev, g_rd.moe_dlog_dev, g_rd.moe_db_dev, g_rd.moe_eidx_dev, g_rd.xs_dev),
                fixed_array(rows_bytes, rows_bytes, g_rd.norms_bytes, dim * nb, slots_bytes, slots_bytes, edn_bytes, g_rd.ner * 4l * nb, g_rd.moe_db_bytes, slots_bytes, (dim / Q8_BLOCK_ELEMS) * 4l * nb),
                fixed_array(VHZ_X, VHZ_FFO, 0u, VHZ_XQ, 0u, VHZ_MRT, VHZ_MDN, VHZ_MRT, 0u, VHZ_MRT, VHZ_XQ))
        }
    }
    g_rd.comb_sets_made = true
}

//! a layer without a dense triple (an MoE layer with no shared expert): the tail sets the token
//! command encodes around the routed block - the FFN norm, its requant and the residual step
def private rd_tail_sets_bare(var L : RLayer; f1, f3, f2 : int) {
    L.b1 = -1l; L.b3 = -1l; L.b2 = -1l
    L.f1 = f1; L.f3 = f3; L.f2 = f2
    L.s_addr_ffn = rd_ar_set(g_rd.xb2_dev, VHZ_XB2, g_rd.xb_dev, VHZ_XB)
    L.s_quant_xb2 = rd_quant_xb_set()
    L.s_addr_next = rd_ar_set(g_rd.ffnout_dev, VHZ_FFO, g_rd.xb_dev, VHZ_XB)
    rd_unmake_sets()
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token")]
def vk_rdec_set_moe_experts(l, router_slot, be1, be3, be2 : int64; fe1, fe3, fe2 : int) {
    if (g_gpu != null && g_gpu.dry) {
        return
    }
    assert(g_rd != null && g_rd.moe, "vk_rdec_set_moe_experts before prepare_moe")
    var L & = unsafe(l == g_rd.n_layers ? g_rd.head : g_rd.layers[l])
    assert(L.made, "vk_rdec_set_moe_experts before the layer's own registration")
    L.moe = true
    L.router_slot = router_slot
    L.be1 = be1; L.be3 = be3; L.be2 = be2
    L.fe1 = fe1; L.fe3 = fe3; L.fe2 = fe2
    rd_moe_sets(L)
    rd_unmake_sets()
    rd_invalidate_token()
}

//! the dense triple is the shared expert's; b1 < 0 = the layer has none.
[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token")]
def vk_rdec_set_moe_layer(l, mir_idx, router_slot, bq, bk, bv, bo, b1, b3, b2, be1, be3, be2 : int64; fq, fk, fv, fo, f1, f3, f2, fe1, fe3, fe2 : int; g : RdecLayerGeom) {
    if (g_gpu != null && g_gpu.dry) {
        return
    }
    assert(g_rd != null && g_rd.moe, "vk_rdec_set_moe_layer before prepare_moe")
    rd_layer_slot(l)
    var L & = unsafe(g_rd.layers[l])
    rd_layer_geom(L, g)
    L.qsa_slot = g_rd.qsa ? mir_idx : -1l
    rd_attn_sets(L, mir_idx, bq, bk, bv, bo, fq, fk, fv, fo, f1, f3, f2, g_rd.tok_meta.buf, g_rd.cos_dev)
    if (b1 >= 0l) {
        rd_ffn_sets(L, b1, b3, b2, f1, f3, f2)
    } else {
        rd_tail_sets_bare(L, f1, f3, f2)
    }
    L.made = true
    vk_rdec_set_moe_experts(l, router_slot, be1, be3, be2, fe1, fe3, fe2)
}

//! a recurrent layer's colds staged into the host smalls image: eps and the q scale at words 0 and 1, the conv taps,
//! the out-norm weights, a and dt at their offsets - the resident driver's staging
def dn_stage_colds(convw : float const?; wnormp : float const?; ap : float const?; dtp : float const?; cd, dconv, nvh, ds : int64; eps : float) {
    unsafe {
        var sp = reinterpret<float?>(g_gpu.dn_smalls.mapped)
        sp[0] = eps
        sp[1] = 1.0 / sqrt(float(ds))
        memcpy(reinterpret<void?>(sp + vk_dn_sm_taps()), reinterpret<void?>(convw), cd * dconv * 4l)
        memcpy(reinterpret<void?>(sp + vk_dn_sm_wnorm()), reinterpret<void?>(wnormp), ds * 4l)
        memcpy(reinterpret<void?>(sp + vk_dn_sm_a()), reinterpret<void?>(ap), nvh * 4l)
        memcpy(reinterpret<void?>(sp + vk_dn_sm_dt()), reinterpret<void?>(dtp), nvh * 4l)
    }
}

//! one recurrent layer's constants (conv taps, out-norm weights, a, dt) into its smalls
def private rdn_upload_constants(L : RLayer; convw : float const?; wnormp : float const?; ap : float const?; dtp : float const?) {
    dn_stage_colds(convw, wnormp, ap, dtp, g_rd.dn_cd, g_rd.dn_dconv, g_rd.dn_nvh, g_rd.dn_ds, g_rd.eps)
    for (h in range64(g_rd.dn_nvh)) {
        g_rd.dn_decay_grows ||= unsafe(ap[h]) > 0.0
    }
    batch_cmd_one_shot() $(raw : VkCommandBuffer) {
        cmd_copy_range(raw, g_gpu.dn_smalls.buf, 0l, L.dn[0].smalls_dev, 0l, vk_dn_sm_hist() * 4l)
    }
}

//! the fused step's class for the out-gate and the state's element type, compiled on this device
def private rd_dn_step_compiled(zsig, half : bool) : bool {
    return zsig ? ensure_dn_step_sig_st16_cls() : ensure_dn_step_st16_cls() if (half)
    return zsig ? ensure_dn_step_sig_cls() : ensure_dn_step_cls()
}

//! the host floats at `src` into `bytes` of slot state in the mapped block at `dst`, narrowed where the device keeps halves (`half`)
def private rdn_state_to_mapped(var dst : void?; src : float const?; bytes : int64; half : bool) {
    unsafe {
        if (half) {
            cvt_f32_to_f16(reinterpret<uint16?>(dst), src, bytes / 2l)
        } else {
            memcpy(dst, reinterpret<void?>(src), bytes)
        }
    }
}

//! `bytes` of slot state in the mapped block at `src` - a slot's, or a checkpoint row's copy of one - into the host floats at
//! `dst`, widened where the device keeps halves (`half`)
def private rdn_state_from_mapped(var dst : float?; src : void?; bytes : int64; half : bool) {
    unsafe {
        if (half) {
            cvt_f16_to_f32(dst, reinterpret<uint16 const?>(src), bytes / 2l)
        } else {
            memcpy(reinterpret<void?>(dst), src, bytes)
        }
    }
}

//! the session's state and history into the slot, the history into the region's current parity image
def private rdn_state_upload(var st : DnStep; stp : float const?; histp : float const?; cur_par : int) {
    rdn_state_to_mapped(g_gpu.dn_state_stage.mapped, stp, st.slot_state_bytes, g_rd.dn_state_f16)
    unsafe {
        memcpy(reinterpret<void?>(reinterpret<float?>(g_gpu.dn_smalls.mapped) + vk_dn_sm_hist()), reinterpret<void?>(histp), st.ring_image_bytes)
    }
    batch_cmd_one_shot() $(raw : VkCommandBuffer) {
        cmd_copy_range(raw, g_gpu.dn_state_stage.buf, 0l, st.state_dev, st.state_byte_off, st.slot_state_bytes)
        cmd_copy_range(raw, g_gpu.dn_smalls.buf, vk_dn_sm_hist() * 4l, st.smalls_dev,
            st.hist_off * 4l + int64(cur_par) * st.ring_image_bytes, st.ring_image_bytes)
    }
    dn_slot_bind(st.own, stp, histp, cur_par, false)
}

//! Register a RECURRENT (deltanet) layer: the qkv / z / out arena planes, the beta/alpha rows (the
//! planes `bbeta`/`balpha` in `fbeta`/`falpha`, or the f32 rows at `ba_off` in the `vk_rdec_upload_dn_ba` buffer), the FFN
//! triple, and the layer's device state + smalls; the session's state arrives through `vk_rdec_dn_own`.
[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def vk_rdec_set_dn_layer(l, bqkv, bz, bout, bbeta, balpha, b1, b3, b2, ba_off : int64; fqkv, fz, fout, fbeta, falpha, f1, f3, f2 : int;
                         convw : float const?; wnormp : float const?; ap : float const?; dtp : float const?) {
    if (g_gpu != null && g_gpu.dry) {
        return
    }
    assert(g_rd != null && g_rd.hybrid, "vk_rdec_set_dn_layer before a hybrid prepare")
    rd_layer_slot(l)
    var L & = unsafe(g_rd.layers[l])
    L.recurrent = true
    L.mir_idx = -1l
    L.hid = g_rd.hidden   //! a recurrent layer's dense triple takes the model's width; its attention fields stay unused
    L.out_scale = 1.0     //! a PLE layer's residual step is unscaled: its row is the gate's feed
    L.bqkv = bqkv; L.bz = bz; L.bout = bout; L.bbeta = bbeta; L.balpha = balpha
    L.fqkv = fqkv; L.fz = fz; L.fout = fout
    L.fbeta = fbeta; L.falpha = falpha
    L.ba_off = ba_off
    let dim = g_rd.dim
    let nb = g_rd.nb
    let cd = g_rd.dn_cd
    let di = g_rd.dn_di
    let nvh = g_rd.dn_nvh
    let ds = g_rd.dn_ds
    let anykq = kq_sb(f1) || kq_sb(f2)
    verify(ensure_cls_dn_rq() && ensure_cls_ar() && ensure_cls_ar_rq_b() && ensure_q8_actrq_cls()
        && (!anykq || (ensure_cls_q8k_rq() && ensure_q8k_actrq_cls()))
        && (!kq_sb(fout) || ensure_cls_q8k_rq())
        && (rd_triple_all(fqkv, fz, fout) $(f) => gemv_cls_ensure(f))
        && (g_rd.dn_ba_f32 || (gemv_cls_ensure(fbeta) && gemv_cls_ensure(falpha) && ensure_cls_q8k_rq()))
        && (rd_triple_all(f1, f3, f2) $(f) => gemv_cls_ensure(f)),
        "vk decode: the class rails must engage on a live device")
    L.m_dnqkv = rd_meta(); L.m_dnz = rd_meta(); L.m_dnout = rd_meta()
    L.s_quant_xb = rd_quant_xb_set()
    let nslot = g_rd.regions
    let state_bytes = nvh * ds * ds * rdec_dn_state_elem_bytes(g_rd.dn_state_f16)
    let ring_elems = cd * (g_rd.dn_dconv - 1l)
    let smalls_bytes = (vk_dn_sm_hist() + nslot * 2l * ring_elems + DN_SM_SLACK) * 4l
    let state_dev = make_device_buf(state_bytes * nslot)
    let smalls_dev = make_device_buf(smalls_bytes)
    L.dn |> resize(nslot)
    for (s in range64(nslot)) {
        L.dn[s] = DnStep(state_dev = state_dev, smalls_dev = smalls_dev, slot_state_bytes = state_bytes, ring_image_bytes = ring_elems * 4l,
                         smalls_bytes = smalls_bytes, state_byte_off = s * state_bytes, hist_off = vk_dn_sm_hist() + s * 2l * ring_elems)
    }
    rdn_upload_constants(L, convw, wnormp, ap, dtp)
    if (g_rd.dn_state_f16 && g_rd.dn_decay_grows) {
        panic("vk decode: a recurrent state of half floats under a head whose decay passes 1 (layer {l}, a positive `a`) - its state outgrows a half float's range, and a load keeps such a model at f32 or refuses it by name ahead of the driver")
    }
    let pqkv = arena_planes(fqkv, bqkv)
    let pz = arena_planes(fz, bz)
    let pout = arena_planes(fout, bout)
    // qkv + z GEMVs into one projection row: planes @0/1, regions@2, xq@3, xs@4, out@5
    L.s_dnqkv = arena_gemv_set_x(fqkv, pqkv, L.m_dnqkv.buf, g_rd.dn_proj_dev, (cd + di) * 4l * nb, VHZ_DNP)
    L.s_dnz = arena_gemv_set_x(fz, pz, L.m_dnz.buf, g_rd.dn_proj_dev, (cd + di) * 4l * nb, VHZ_DNZ)
    if (g_rd.dn_ba_f32) {
        L.s_dnba = set_router_gemv_cls(fixed_array(g_rd.dn_ba_dev, g_rd.xb_dev, smalls_dev, g_rd.norms_dev),
            fixed_array(g_rd.dn_ba_bytes, dim * 4l * nb, smalls_bytes, g_rd.norms_bytes),
            fixed_array(0u, VHZ_XB, VHZ_DNSM, 0u))
    } else {
        L.m_dnbeta = rd_meta(); L.m_dnalpha = rd_meta()
        let pb = arena_planes(fbeta, bbeta)
        let pa = arena_planes(falpha, balpha)
        L.s_dnbeta = arena_gemv_set_x(fbeta, pb, L.m_dnbeta.buf, smalls_dev, smalls_bytes, VHZ_DNSM)
        L.s_dnalpha = arena_gemv_set_x(falpha, pa, L.m_dnalpha.buf, smalls_dev, smalls_bytes, VHZ_DNSM)
    }
    // the fused step: proj @0, state @1 (in place), smalls @2 (rw), o scales @3, o quants @4, tok @5, o f32 @6
    let step_bufs = fixed_array(g_rd.dn_proj_dev, state_dev, smalls_dev, g_rd.dn_os_dev, g_rd.dn_oq_dev, g_rd.tok_meta.buf, g_rd.dn_of_dev)
    let step_bytes = fixed_array((cd + di) * 4l * nb, state_bytes * nslot, smalls_bytes, DND_OS_BYTES * nb, DND_OQ_BYTES * nb, TOK_META_BYTES * nb, DND_OQ_BYTES * 4l * nb)
    let step_bits = fixed_array(VHZ_DNP | VHZ_DNZ, VHZ_DNST, VHZ_DNSM, VHZ_DNO, VHZ_DNO, 0u, VHZ_DNO)
    if (g_rd.dn_state_f16) {
        L.s_dnstep = g_rd.dn_zsig ? set_dn_step_sig_st16_cls(step_bufs, step_bytes, step_bits) : set_dn_step_st16_cls(step_bufs, step_bytes, step_bits)
    } else {
        L.s_dnstep = g_rd.dn_zsig ? set_dn_step_sig_cls(step_bufs, step_bytes, step_bits) : set_dn_step_cls(step_bufs, step_bytes, step_bits)
    }
    if (kq_sb(fout)) {
        L.s_quant_dno = rd_rq_set(g_rd.dn_of_dev, VHZ_DNO, g_rd.dn_oq_dev, g_rd.dn_os_dev, VHZ_DNO, DND_OQ_BYTES)
    }
    L.s_dnout = gemv_planes_set(fout, pout, L.m_dnout.buf, META_BYTES, 0u, g_rd.dn_oq_dev, g_rd.dn_os_dev, di * nb, (di / 32l) * 4l * nb, VHZ_DNO, g_rd.xb2_dev, dim * 4l * nb, VHZ_XB2)
    if (b1 >= 0l) {
        rd_ffn_sets(L, b1, b3, b2, f1, f3, f2)
    } else {
        rd_tail_sets_bare(L, f1, f3, f2)   //! a recurrent MoE layer without a shared expert
    }
    L.made = true
    rd_invalidate_token()
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_ATTN.md#vk-attn-planes")]
def vk_rdec_upload_bias(rows : array<float>) {
    if (g_gpu != null && g_gpu.dry) {
        return
    }
    assert(g_rd != null, "vk_rdec_upload_bias before prepare")
    g_rd.bias_bytes = long_length(rows) * 4l
    g_rd.bias_dev = rd_upload_rows(rows)
    g_rd.has_bias = true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_ATTN.md#vk-attn-planes")]
def vk_rdec_upload_sinks(rows : array<float>) : bool {
    if (g_gpu != null && g_gpu.dry) {
        return true
    }
    assert(g_rd != null, "vk_rdec_upload_sinks before prepare")
    if (!(rd_pf_flash_mirror() && vk_fa_on() && (cm2_fa_on() || khr_kq_tile_on()) && g_rd.head_size == 64l)) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: attention sinks ride the flash tiles at head size 64 - no cm2 or KHR flash arm over this K/V mirror here, the resident driver declines\n")
        return false
    }
    let khr = !cm2_fa_on()
    let stamps_ok = (fa_stamp_pair_ensure(khr, 64l, false, false, true, true)
        && da_attn_stamp_ensure(g_rd.kv_dt, DaSlab.sink))
    if (!stamps_ok) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: an attention-sink kernel class declined on this device, the resident driver declines\n")
        return false
    }
    g_rd.sinks_bytes = long_length(rows) * 4l
    g_rd.sinks_dev = rd_upload_rows(rows)
    g_rd.has_sinks = true
    return true
}

//! hasb 0 leaves the binding unread - the norms buffer only fills the slot
def private rd_bias_bind() : tuple<buf : uint64; bytes : int64> =>
    g_rd.has_bias ? (buf = g_rd.bias_dev, bytes = g_rd.bias_bytes) : (buf = g_rd.norms_dev, bytes = g_rd.norms_bytes)

def private rd_bias_off(L : RLayer) : uint => uint(L.boff)

//! The f32 arm's beta/alpha rows for every recurrent layer, in layer order: per layer `[beta rows
//! (nvh x dim) ; alpha rows (nvh x dim)]`; a layer's base is its `ba_off` at set_dn_layer. The
//! device keeps the file's f32: the decode GEMV and the prefill tile GEMM read the f32 rows.
def vk_rdec_upload_dn_ba(rows : array<float>) {
    if (g_gpu != null && g_gpu.dry) {
        return
    }
    assert(g_rd != null && g_rd.hybrid, "vk_rdec_upload_dn_ba before a hybrid prepare")
    g_rd.dn_ba_bytes = long_length(rows) * 4l
    g_rd.dn_ba_dev = rd_upload_rows(rows)
}

def private rd_upload_rows(rows : array<float>) : uint64 => dev_upload(rows)

let private ROUTER16_SLACK_ROWS = 16l   //! zero rows past the half-float router plane: the KHR GEMM's last fragment reads them

//! the first `count` of the minted halves `rows` on the device as they sit, `slack` zero elements after them
def private rd_upload_halves(rows : array<uint16>; count, slack : int64) : uint64 {
    let dev = make_device_buf((count + slack) * 2l)
    upload_region_at(dev, 0l, unsafe(addr<uint8 const?>(rows[0])), count * 2l)
    if (slack > 0l) {
        upload_fill(dev, count * 2l, slack * 2l, 0u)
    }
    return dev
}

def private rd_dn_advance_parity(slot : int64) {
    g_rd.dn_parity[slot] = 1 - g_rd.dn_parity[slot]
    for (L in g_rd.layers) {
        if (L.recurrent) {
            dn_slot_advance(L.dn[slot].own, g_rd.dn_parity[slot])
        }
    }
}

//! Bind a recurrent layer's device slot (the selected region's) to the calling session's state (`stp`) and conv history (`histp`) before a token
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner"), arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def vk_rdec_dn_own(l : int64; stp : float?; histp : float?) {
    var L & = unsafe(g_rd.layers[l])
    let slot = g_rd.region
    var st & = unsafe(L.dn[slot])
    return if (dn_slot_holds(st.own, stp))
    dn_require_host_copy(l, histp)
    rd_chain_settle()   //! another session's state takes the slot: a chained step on the old owner's is discarded first
    if (dn_slot_writes_back(st.own)) {
        dnd_flush_down(st)
    }
    rdn_state_upload(st, stp, histp, g_rd.dn_parity[slot])
}

//! layer `l`'s slot in the selected region zeroed where it stands and bound to the session `stp` / `histp` name
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def vk_rdec_dn_own_zero(l : int64; stp : float?; histp : float?) {
    let slot = g_rd.region
    var st & = unsafe(g_rd.layers[l].dn[slot])
    rd_chain_settle()
    dnd_send_home(st)
    let par = g_rd.dn_parity[slot]
    batch_cmd_one_shot() $(raw : VkCommandBuffer) {
        dnd_zero_slot(raw, st, par)
    }
    dn_slot_bind(st.own, stp, histp, par, false)
}

//! the slot's state and its ring image of parity `par` zeroed in `raw`
def dnd_zero_slot(raw : VkCommandBuffer; st : DnStep; par : int) {
    cmd_fill_zero(raw, st.state_dev, st.state_byte_off, st.slot_state_bytes)
    cmd_fill_zero(raw, st.smalls_dev, st.hist_off * 4l + int64(par) * st.ring_image_bytes, st.ring_image_bytes)
}

//! the pre-step's projection rows over `ncols` columns of x into the plane its set binds, under the CPU's 1/sqrt(dim) (`ple_pre_finish`)
def ple_proj_enc(raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; ncols : uint) {
    let all = g_rd.n_layers * g_rd.ple
    var pcr = GkRouterArgs(ne = uint(all), dim = uint(g_rd.dim), eps = g_rd.eps, ncols = ncols, yscale = 1.0 / sqrt(float(g_rd.dim)))
    router_enc_cols(true, raw, h, set_, pcr, all, ple_proj_hw(g_rd.dim))
}

//! The per-layer-embedding seats: the side-input row buffers at the model's ple width (after prepare, before the layers)
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def vk_rdec_set_ple(ple : int64; gate_f32 : array<float>; proj_f32 : array<float>) : bool {
    if (g_gpu != null && g_gpu.dry) {
        return true
    }
    assert(g_rd != null, "vk_rdec_set_ple before prepare")
    //! the gate GEMV's output and the act's requant take 32-blocks; the f32 rows want the router GEMV and the f32 act
    if (ple <= 0l || ple % 32l != 0l || ((!empty(gate_f32) || !empty(proj_f32)) && !(ensure_router_gemv_cls() && ensure_ple_act_f32_cls()))) {
        return false
    }
    let gate_bytes = long_length(gate_f32) * 4l
    let proj_bytes = long_length(proj_f32) * 4l
    if (!vk_range_ok(gate_bytes) || !vk_range_ok(proj_bytes)) {   //! each f32 plane binds whole in its router GEMV set
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the per-layer-embedding f32 gate rows ({gate_bytes} bytes) or projection rows ({proj_bytes}) pass the device's storage range {vk_max_storage_range()}\n")
        return false
    }
    g_rd.ple = ple
    let row_bytes = g_rd.n_layers * ple * 4l * g_rd.nb
    g_rd.ple_host = make_host_buf(row_bytes, false, [cached = true])
    g_rd.ple_dev = make_device_buf(row_bytes)
    g_rd.pleg_dev = make_device_buf(ple * 4l * g_rd.nb)
    g_rd.pleact_dev = make_device_buf(ple * 4l * g_rd.nb)
    g_rd.ple_gf32_bytes = gate_bytes
    g_rd.ple_gf32_dev = empty(gate_f32) ? 0ul : rd_upload_rows(gate_f32)
    g_rd.ple_pf32_bytes = proj_bytes
    g_rd.ple_pf32_dev = empty(proj_f32) ? 0ul : rd_upload_rows(proj_f32)
    rd_unmake_sets()
    rd_invalidate_token()
    return true
}

//! One layer's per-layer-embedding branch: the gate [dim x ple] and proj [ple x dim] planes and the sets of its four steps; a
//! block of -1 is the kind's f32 rows, on the router GEMV (`GkRouterGemv`) with the act's f32 rows between
def vk_rdec_set_ple_layer(l, bgate, bproj : int64; fgate, fproj : int) {
    if (g_gpu != null && g_gpu.dry) {
        return
    }
    assert(g_rd != null && g_rd.ple > 0l, "vk_rdec_set_ple_layer before set_ple")
    let nb = g_rd.nb
    rd_layer_slot(l)
    let dim = g_rd.dim
    let ple = g_rd.ple
    var L & = unsafe(g_rd.layers[l])
    L.ple = true
    L.bpg = bgate; L.bpp = bproj; L.fpg = fgate; L.fpp = fproj
    let gf32 = bgate < 0l
    let pf32 = bproj < 0l
    verify((gf32 || gemv_cls_ensure(fgate)) && (pf32 || gemv_cls_ensure(fproj))
        && (pf32 || (kq_sb(fproj) ? ensure_q8k_actrq_cls() : ensure_q8_actrq_cls())) && ensure_cls_dn_rq() && (!kq_sb(fgate) || ensure_cls_q8k_rq()),
        "vk decode: the per-layer-embedding rails must engage on a live device")
    L.m_pg = rd_meta(); L.m_pp = rd_meta()
    let all = g_rd.n_layers * ple
    // the residual row as it is -> xq/xs in the gate's feed form (the gate reads the unnormed stream)
    L.s_ple_x = rd_rq_set(g_rd.x_dev, VHZ_X, g_rd.xq_dev, g_rd.xs_dev, VHZ_XQ, dim)
    // gate GEMV [dim -> ple] into pleg (the FFN gate plane's hazard bit, free by then)
    if (gf32) {
        L.s_ple_gate = set_router_gemv_cls(fixed_array(g_rd.ple_gf32_dev, g_rd.x_dev, g_rd.pleg_dev, g_rd.norms_dev),
            fixed_array(g_rd.ple_gf32_bytes, dim * 4l * nb, ple * 4l * nb, g_rd.norms_bytes), fixed_array(0u, VHZ_X, VHZ_GATE, 0u))
    } else {
        L.s_ple_gate = arena_gemv_set_x(fgate, arena_planes(fgate, bgate), L.m_pg.buf, g_rd.pleg_dev, ple * 4l * nb, VHZ_GATE)
    }
    // gelu(gate) x this layer's side-input row -> the proj's feed: hq/hs, or the f32 rows (the row's layer base rides the push;
    // the side rows ride the cos plane's bit)
    if (pf32) {
        L.s_ple_act = set_ple_act_f32_cls(fixed_array(g_rd.pleg_dev, g_rd.ple_dev, g_rd.pleact_dev),
            fixed_array(ple * 4l * nb, all * 4l * nb, ple * 4l * nb), fixed_array(VHZ_GATE, VHZ_COS, VHZ_HQ))
        L.s_ple_proj = set_router_gemv_cls(fixed_array(g_rd.ple_pf32_dev, g_rd.pleact_dev, g_rd.ffnout_dev, g_rd.norms_dev),
            fixed_array(g_rd.ple_pf32_bytes, ple * 4l * nb, dim * 4l * nb, g_rd.norms_bytes), fixed_array(0u, VHZ_HQ, VHZ_FFO, 0u))
    } else {
        L.s_ple_act = set_actrq_cls(fixed_array(g_rd.pleg_dev, g_rd.ple_dev, g_gpu.hq_dev, g_gpu.hs_dev),
            fixed_array(ple * 4l * nb, all * 4l * nb, BATCH_HQ_BYTES, BATCH_HS_BYTES),
            fixed_array(VHZ_GATE, VHZ_COS, VHZ_HQ, VHZ_HQ))
        // proj GEMV [ple -> dim] into ffnout (the residual step's add partner slot)
        L.s_ple_proj = gemv_planes_set(fproj, arena_planes(fproj, bproj), L.m_pp.buf, META_BYTES, 0u, g_gpu.hq_dev, g_gpu.hs_dev, ple * nb,
            (ple / Q8_BLOCK_ELEMS) * 4l * nb, VHZ_HQ, g_rd.ffnout_dev, dim * 4l * nb, VHZ_FFO)
    }
    L.ple_fused = (vk_fuse_on() && !gf32 && !pf32 && kq_fmt_of_slot(fgate) == KqFmt.q8 && kq_fmt_of_slot(fproj) == KqFmt.q8 && ple <= 256l
        && ple % Q8_BLOCK_ELEMS == 0l
        && ensure_cls_ar_rq_b() && ensure_q8_gemv_pleact_cls())
    if (L.ple_fused) {
        let pp = arena_planes(fproj, bproj)
        L.s_ple_ar_rq = set_ar_rq_stamp(RqStamp.rq, g_rd.ffnout_dev, VHZ_FFO, g_rd.xq_dev, g_rd.xs_dev)
        L.s_ple_pa = set_q8_gemv_pleact_cls(fixed_array(pp.wq, pp.ws, g_rd.pleg_dev, g_rd.ple_dev, g_rd.ffnout_dev),
            fixed_array(pp.wqb, pp.wsb, ple * 4l * nb, all * 4l * nb, dim * 4l * nb),
            fixed_array(0u, 0u, VHZ_GATE, VHZ_COS, VHZ_FFO))
    }
    rd_unmake_sets()
    rd_invalidate_token()
}

//! the prologue's set (xb = rms_att[0](x), add off: the aa slot binds x itself, add_on=0 never reads it) and the final
//! xb's quantize set
def private rd_final_norm_sets() {
    g_rd.s_prologue = rd_ar_set(g_rd.x_dev, VHZ_X, g_rd.xb_dev, VHZ_XB)
    rd_unmake_sets()
    g_rd.s_quant_final = rd_quant_xb_set()
}

//! Register the classifier plane (arena block + format) and build the prologue / final-norm / cls sets, and the logits
//! epilogue where the model has one (softcap `cap`, suppressed ids `supp`); after all layers. `cls_block` -1 (an
//! embedding model) builds the prologue and the final norm alone.
def vk_rdec_set_cls(cls_block : int64; cls_fmt : int; cap : float; supp : array<int64>) {
    if (g_gpu != null && g_gpu.dry) {
        return
    }
    assert(g_rd != null, "vk_rdec_set_cls before prepare")
    if (cls_block < 0l) {
        rd_final_norm_sets()
        g_rd.cls_blk = -1l
        rd_invalidate_token()
        g_rd.ready = true
        return
    }
    let dim = g_rd.dim
    let vocab = g_rd.vocab
    let nb = g_rd.nb
    g_rd.cls_cap = cap
    g_rd.nsupp = long_length(supp)
    unsafe {
        verify(ensure_cls_ar() && ensure_cls_ar_rq_b() && ensure_cls_dn_rq() && gemv_cls_ensure(cls_fmt)
            && (!kq_sb(cls_fmt) || ensure_cls_q8k_rq())
            && (!rd_cls_epi_on() || ensure_cls_epi()) && ensure_cls_argmax_part() && ensure_cls_argmax_fin(),
            "vk decode: the class rails must engage on a live device")
        let part_bytes = 4l * nb * RD_PICK_CHUNKS
        g_rd.s_pick_part = set_cls_argmax_part(fixed_array(g_rd.logits_dev, g_rd.pick_part_max_dev, g_rd.pick_part_id_dev), fixed_array(vocab * 4l * nb, part_bytes, part_bytes), fixed_array(VHZ_LOG, VHZ_LOG, VHZ_LOG))
        g_rd.s_pick_fin = set_cls_argmax_fin(fixed_array(g_rd.pick_part_max_dev, g_rd.pick_part_id_dev, g_rd.pick_dev), fixed_array(part_bytes, part_bytes, 4l * nb), fixed_array(VHZ_LOG, VHZ_LOG, VHZ_LOG))
        g_rd.sel_on = g_gpu.max_wg_invocations >= int64(CLS_SELECT_WG) && ensure_cls_select()   //! a device whose workgroups stop under the selection's 1024 threads lands the rows
        if (!g_rd.sel_on) {
            to_log(LOG_INFO, "vk decode: the classifier tail's selection is off on this device (maxComputeWorkGroupInvocations {g_gpu.max_wg_invocations} under {CLS_SELECT_WG}) - a sampled stream's step lands its rows\n")
        }
        if (g_rd.sel_on) {
            g_rd.s_select = set_cls_select(fixed_array(g_rd.logits_dev, g_rd.sel_words.buf, g_rd.sel_hdr_dev, g_rd.sel_id_dev, g_rd.sel_val_dev, g_rd.sel_rec_dev),
                fixed_array(vocab * 4l * nb, SEL_WORDS * 4l * nb, cls_sel_plane_bytes(0l, nb), cls_sel_plane_bytes(1l, nb), cls_sel_plane_bytes(2l, nb), cls_sel_plane_bytes(3l, nb)),
                fixed_array(VHZ_LOG, VHZ_LOG, VHZ_LOG, VHZ_LOG, VHZ_LOG, VHZ_LOG))
        }
        if (rd_cls_epi_on()) {
            var supp_bytes = 256l
            if (g_rd.nsupp > 0l) {
                supp_bytes = g_rd.nsupp * 4l
                g_rd.supp_dev = make_staged_buf(supp_bytes) $(var words : uint?) {
                    for (i in range64(g_rd.nsupp)) {
                        words[i] = uint(supp[i])
                    }
                }
            }
            g_rd.cls_epi_set = set_cls_epi(fixed_array(g_rd.logits_dev, g_rd.nsupp > 0l ? g_rd.supp_dev : g_rd.dummy),
                fixed_array(vocab * 4l * nb, supp_bytes), fixed_array(VHZ_LOG, 0u))
        }
        rd_final_norm_sets()
        // cls GEMV (class): a device one-pair regions buffer replaces the device-filled meta
        // (device for the same reason — every vocab-row subgroup reads it)
        g_rd.cls_regions_dev = cls_regions_buf(uint(arena_local_blk(cls_block)))
        let pc = arena_planes(cls_fmt, cls_block)
        g_rd.cls_set = gemv_planes_set(cls_fmt, pc, g_rd.cls_regions_dev, CLS_META_BYTES, 0u, g_rd.xq_dev, g_rd.xs_dev, dim * nb, (dim / 32l) * 4l * nb, VHZ_XQ, g_rd.logits_dev, vocab * 4l * nb, VHZ_LOG)
        g_rd.cls_fmt_marker = cls_fmt
        g_rd.cls_blk = cls_block
        rd_invalidate_token()   // the recorded chain references the replaced cls/prologue sets
        g_rd.ready = true
    }
    rd_attn_knobs_say()
}

//! a q8 mixer plane's GEMV set over the arena block `blk`: the feed pair `xq`/`xs` of `n` elements into `y` of `d` rows
//! the feed and the output bind over the driver's `nb` rows, so the rows form's columns stay in range
def private rd_hc_gemv_set(fmt : int; blk : int64; var meta : HostBuf; xq, xs : uint64; n : int64; xbit : uint; y : uint64; d : int64; ybit : uint) : VkDescriptorSet {
    meta = rd_meta()
    fill_gemv_regions(meta, blk)
    let nb = g_rd.nb
    return gemv_planes_set(fmt, arena_planes(fmt, blk), meta.buf, META_BYTES, 0u, xq, xs, n * nb, (n / Q8_BLOCK_ELEMS) * 4l * nb, xbit, y, d * 4l * nb, ybit)
}

var private g_vk_hc_fdown : array<int>   //! the mixer sites' down formats `vk_rdec_set_hc_fmts` took, for the `vk_rdec_set_hc` that follows
var private g_vk_hc_fup : array<int>     //! ... and their up formats

//! Whether the mixer seats serve a plane of format `fmt` beside q8 (`RdecHcFmtOkFn`): a superblock format whose K is whole
//! superblocks - the GEMV family's Q8_K feed and the window's tiles take it as the dense layers' planes
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def vk_rdec_hc_fmt_ok(fmt : int; kdim : int64; rows : int64) : bool => kq_sb(fmt) && kq_rows_ok(kdim, fmt) && rows % Q8_BLOCK_ELEMS == 0l

//! The mixer planes' formats (`RdecSetHcFmtsFn`), kept for the seat's sets
def vk_rdec_set_hc_fmts(down_fmts : array<int>; up_fmts : array<int>) {
    g_vk_hc_fdown := down_fmts
    g_vk_hc_fup := up_fmts
}

//! the mixer seats' rails for the formats handed over: every format's GEMV, and the Q8_K requant pair where a plane is a superblock format's
def private rd_hc_fmt_rails() : bool {
    var kq = false
    for (fd, fu in g_vk_hc_fdown, g_vk_hc_fup) {
        return false if (!(gemv_cls_ensure(fd) && gemv_cls_ensure(fu)))
        kq = kq || kq_sb(fd) || kq_sb(fu)
    }
    return !kq || (ensure_cls_q8k_rq() && ensure_hc_lo_rqk_cls())
}

//! the roped query heads of `rows` rows as half floats, with 16 rows of slack: the score tile loads whole 16-row fragments
def vk_qsa_q16_bytes(rows, nh, hs : int64) : int64 => (rows + 16l) * nh * hs * 2l

let VK_QSA_PARTS_ROWS = 512l   //! the most rows one launch of the selection in parts takes: its scratch holds that many

//! the scratch of the selection over rows of `parts` parts, 0 where a row is one
def vk_qsa_selp_bytes(parts : int64) : int64 => parts >= 2l ? VK_QSA_PARTS_ROWS * int64(QSA_SELP_WORDS) * 4l : 0l

var private g_qsa_range_probe = 0l          //! PROBE SEAM (`set_vk_qsa_probe`)
var private g_qsa_no_room_probe = 0l        //! ... and its no-room half
var private g_qsa_buf_count = 0l            //! the device buffers the last arm of the indexer asked

//! PROBE SEAM: the storage range an indexer key plane is held to, under the device's own (0 = the device's), and which of the
//! indexer's device buffers, counted from 1 as the arm asks them, is to find no room (0 = none)
def set_vk_qsa_probe(range_bytes : int64; no_room_at : int64 = 0l) {
    g_qsa_range_probe = range_bytes
    g_qsa_no_room_probe = no_room_at
}

//! the probe's two halves as they stand, for a test's put-back
def vk_qsa_probe : tuple<range_bytes : int64; no_room_at : int64> => (range_bytes = g_qsa_range_probe, no_room_at = g_qsa_no_room_probe)

var private g_qsa_one_wg_probe = false       //! PROBE SEAM (`set_vk_qsa_one_wg_probe`)

//! PROBE SEAM: the next arm of the indexer selects on one workgroup a row whatever its context (true), or in the parts its context takes
def set_vk_qsa_one_wg_probe(on : bool) {
    g_qsa_one_wg_probe = on
}

//! the probe as it stands, for a test's put-back
def vk_qsa_one_wg_probe : bool => g_qsa_one_wg_probe

//! the device buffers the last arm of the indexer asked, the one that found no room its last
def vk_qsa_buf_count : int64 => g_qsa_buf_count

//! whether the indexer's arm asks its next device buffer: not past one that found no room, the probe's among them
def private rd_qsa_asks(var oom : bool&) : bool {
    return false if (oom)
    g_qsa_buf_count++
    oom = g_qsa_buf_count == g_qsa_no_room_probe
    return !oom
}

//! a device buffer of the indexer's arm: 0 and `oom` where the card has no room, and for every buffer after it
def private rd_qsa_buf(var oom : bool&; bytes : int64) : uint64 => rd_qsa_asks(oom) ? soft_device_buf(oom, bytes) : 0ul

//! ... holding `rows`
def private rd_qsa_buf_of(var oom : bool&; rows : array<auto(TT)>) : uint64
    => rd_qsa_asks(oom) ? vk_dev_from(oom, unsafe(addr<uint8 const?>(rows[0])), long_length(rows) * int64(typeinfo sizeof(type<TT>))) : 0ul

//! whether an indexer key plane of `bytes` binds whole
def private rd_qsa_range_ok(bytes : int64) : bool => vk_range_ok(bytes) && (g_qsa_range_probe <= 0l || bytes <= g_qsa_range_probe)

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
def rd_qsa_key_sets(slot : int64; tok : uint64; rp : QsaRowPlanes) : QsaKeySets {
    let r & = unsafe(*g_rd)
    let tokb = TOK_META_BYTES * r.nb
    let rawk = r.qsa_raw_dev[slot]
    let pool = r.qsa_pool_dev[slot]
    var ks = QsaKeySets(
        store = set_qsa_store_cls(fixed_array(rp.proj, tok, rawk), fixed_array(rp.proj_bytes, tokb, r.qsa_raw_bytes), fixed_array(VHZ_QSA, 0u, VHZ_QSA)),
        pool = set_qsa_pool_cls(fixed_array(rawk, tok, r.qsa_gain_dev, r.qsa_freq_dev, pool),
            fixed_array(r.qsa_raw_bytes, tokb, r.qsa_gain_bytes, r.qsa_freq_bytes, r.qsa_pool_bytes), fixed_array(VHZ_QSA, 0u, 0u, 0u, VHZ_QSA)),
        score = set_qsa_score_cls(fixed_array(rp.proj, tok, pool, rp.score),
            fixed_array(rp.proj_bytes, tokb, r.qsa_pool_bytes, rp.score_bytes), fixed_array(VHZ_QSA, 0u, VHZ_QSA, VHZ_QSA)))
    if (rp.khr) {
        ks.score_khr = set_qsa_score_khr_cls(fixed_array(rp.q16, pool, rp.score, tok),
            fixed_array(rp.q16_bytes, r.qsa_pool_bytes, rp.score_bytes, tokb), fixed_array(VHZ_QSA, VHZ_QSA, VHZ_QSA, 0u))
    }
    if (rp.cm2) {
        ks.score_cm2 = set_qsa_score_cm2_cls(fixed_array(rp.proj, pool, rp.score),
            fixed_array(rp.proj_bytes, r.qsa_pool_bytes, rp.score_bytes), fixed_array(VHZ_QSA, VHZ_QSA, VHZ_QSA))
    }
    return ks
}

def private rd_qsa_step_planes() : QsaRowPlanes {
    let r & = unsafe(*g_rd)
    return QsaRowPlanes(proj = r.qsa_proj_dev, q16 = r.qsa_q16_dev, score = r.qsa_score_dev, proj_bytes = (r.qsa_hs + r.qsa_nh * r.qsa_hs) * 4l * r.nb,
        q16_bytes = r.qsa_q16_bytes, score_bytes = r.qsa_cap * 4l * r.nb, khr = r.qsa_tile)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
def vk_rdec_set_qsa(layers : array<int64>; nh, hs, ratio, top_k, half, seq : int64; proj16 : array<uint16>; gains, freq : array<float>; eps, mscale : float) : bool {
    if (g_gpu != null && g_gpu.dry) {
        return true
    }
    assert(g_rd != null, "vk_rdec_set_qsa: after prepare")
    var r & = unsafe(*g_rd)
    let slots = long_length(layers)
    let prow = hs + nh * hs
    let nb = r.nb
    let cap = qsa_score_cap(seq, ratio)
    let raw_bytes = qsa_raw_bytes(r.regions, seq, hs)
    let pool_bytes = qsa_pool_bytes(r.regions, seq, ratio, hs)
    if (hs != 128l || !(rd_kv16() || rd_kv_block_codec()) || raw_bytes / 2l >= 4294967296l || !rd_qsa_range_ok(max(raw_bytes, pool_bytes)) || !vk_range_ok(long_length(proj16) * 2l)) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the QSA indexer serves a 128-wide key over an f16 or a block-codec mirror with a layer's rows in one storage range (key {hs}, mirror {g_rd.kv_dt}, a layer's raw-key rows {raw_bytes >> 20l} MB over {r.regions} regions of {seq} positions, projection {long_length(proj16) * 2l >> 20l} MB, range {vk_max_storage_range() >> 20l} MB)\n")
        return false
    }
    if (!(ensure_qsa_proj_cls() && ensure_qsa_store_cls() && ensure_qsa_pool_cls() && ensure_qsa_query_cls() && ensure_qsa_score_cls()
            && ensure_qsa_select_cls() && ensure_qsa_list_tok_cls() && da_attn_qsa_ensure(g_rd.kv_dt))) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the QSA indexer's class rails declined on this device\n")
        return false
    }
    let tile = f16_gemm_on() && f16_gemm_khr() && hs % 16l == 0l && cap % 64l == 0l && ensure_qsa_query_f16_cls() && ensure_qsa_score_khr_cls()
    let step = qsa_row_planes_bytes(nb, prow, cap, top_k / ratio)
    let q16_bytes = tile ? vk_qsa_q16_bytes(nb, nh, hs) : 0l
    var oom = false
    g_qsa_buf_count = 0l
    r.qsa_raw_dev <- [for (_slot in range64(slots)); rd_qsa_buf(oom, raw_bytes)]
    r.qsa_pool_dev <- [for (_slot in range64(slots)); rd_qsa_buf(oom, pool_bytes)]
    r.qsa_proj_dev = rd_qsa_buf(oom, step.proj)
    r.qsa_score_dev = rd_qsa_buf(oom, step.score)
    r.qsa_mask_dev = rd_qsa_buf(oom, step.mask)
    r.qsa_list_dev = rd_qsa_buf(oom, step.list)
    let parts = qsa_select_parts_of(cap, cap)
    r.qsa_parts = !g_qsa_one_wg_probe && qsa_select_parts_fits(cap, parts) ? parts : 1l
    r.qsa_selp_bytes = vk_qsa_selp_bytes(r.qsa_parts)
    if (r.qsa_selp_bytes > 0l) {
        r.qsa_selp_dev = rd_qsa_buf(oom, r.qsa_selp_bytes)
    } elif (parts >= 2l) {
        let why = (g_qsa_one_wg_probe ? "the one-workgroup probe is on"
            : !qsa_select_parts_shape_fits(cap, parts) ? "a row selects in {QSA_SELP_PARTS} parts at most"
            : !qsa_select_parts_device_fits() ? "the device runs {g_gpu.max_wg_invocations} invocations a workgroup in subgroups of {g_gpu.subgroup_size}, the parts need {QSA_SELW_WG} in subgroups of 32"
            : "its kernels did not load")
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the QSA indexer's {slots} layers select on one workgroup a row over {parts} parts of 8192 score blocks, slow past 131072 positions - {why}\n")
    }
    if (tile) {
        r.qsa_q16_dev = rd_qsa_buf(oom, q16_bytes)
    }
    r.qsa_w_dev = rd_qsa_buf_of(oom, proj16)
    r.qsa_gain_dev = rd_qsa_buf_of(oom, gains)
    r.qsa_freq_dev = rd_qsa_buf_of(oom, freq)
    if (oom) {   // the load's drop sweeps the planes that were made
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the QSA indexer found no room on the device - {slots} layers' keys of {(raw_bytes + pool_bytes) >> 20l} MB each over {r.regions} regions of {seq} positions: ask a shorter context or fewer streams\n")
        return false
    }
    r.qsa = true
    r.qsa_slots = slots
    r.qsa_nh = nh
    r.qsa_hs = hs
    r.qsa_ratio = ratio
    r.qsa_keep = top_k / ratio
    r.qsa_half = half
    r.qsa_seq = seq
    r.qsa_cap = cap
    r.qsa_eps = eps
    r.qsa_mscale = mscale
    r.qsa_lw = qsa_list_words(r.qsa_keep)
    r.qsa_tile = tile
    r.qsa_q16_bytes = q16_bytes
    let wbytes = long_length(proj16) * 2l
    let gbytes = long_length(gains) * 4l
    let fbytes = long_length(freq) * 4l
    r.qsa_w_bytes = wbytes
    r.qsa_gain_bytes = gbytes
    r.qsa_freq_bytes = fbytes
    r.qsa_raw_bytes = raw_bytes
    r.qsa_pool_bytes = pool_bytes
    r.s_qsa_proj = set_qsa_proj_cls(fixed_array(r.xb_dev, r.qsa_w_dev, r.qsa_proj_dev), fixed_array(r.dim * 4l * nb, wbytes, prow * 4l * nb), fixed_array(VHZ_XB, 0u, VHZ_QSA))
    r.qsa_trunk = rd_qsa_tok_sets(r.tok_meta.buf)
    r.qsa_keys <- [for (slot in range64(slots)); rd_qsa_key_sets(slot, r.tok_meta.buf, rd_qsa_step_planes())]
    to_log(LOG_INFO, "dasLLAMA vulkan resident: the QSA indexer rides the device - {slots} layers, a region's keys {slots * (raw_bytes + pool_bytes) / r.regions >> 20l} MB, {cap} score blocks a row in {r.qsa_parts} parts\n")
    return true
}

//! the indexer kernels' push for `nrows` rows of indexer layer `L` in the selected region: positions off the token blocks under `wtok`, else from `pos0`
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
def rd_qsa_args(L : RLayer; nrows : int64; wtok : bool; pos0 : int64; treg : bool = false) : GkQsaArgs {
    let hs = g_rd.qsa_hs
    let prow = hs + g_rd.qsa_nh * hs   // nolint:LINT021 — the bases below multiply 64-bit before the push fields narrow; the arm bounds them
    let reg = treg ? 0l : g_rd.region   // nolint:LINT021 — as `prow`; under `treg` a row's region comes off its token block
    return GkQsaArgs(treg = treg ? 1u : 0u, mir_units = uint(max(g_rd.mir_units, 1l)), rstride = uint(g_rd.qsa_seq * hs),
        pstride = uint((g_rd.qsa_seq / g_rd.qsa_ratio + 1l) * hs),
        dim = uint(g_rd.dim), hs = uint(hs), nh = uint(g_rd.qsa_nh), ratio = uint(g_rd.qsa_ratio), keep = uint(g_rd.qsa_keep), rows = uint(nrows),
        wbase = uint(L.qsa_slot * prow * g_rd.dim), nbase = uint(L.qsa_slot * 2l * hs), rbase = uint(reg * g_rd.qsa_seq * hs),
        pbase = uint(reg * (g_rd.qsa_seq / g_rd.qsa_ratio + 1l) * hs), prow = uint(prow), cap = uint(g_rd.qsa_cap), wtok = wtok ? 1u : 0u, pos0 = uint(pos0),
        half = uint(g_rd.qsa_half), eps = g_rd.qsa_eps, wscale = 1.0 / sqrt(float(hs)), mscale = g_rd.qsa_mscale)
}

//! indexer layer `L`'s dispatches over `nrows` rows: their raw keys and the blocks they complete and, but under `keys_only`,
//! their queries, scores and pick lists. The draft head's rows read the head's token meta, so they ride the head's sets
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
def private rd_encode_qsa(raw : VkCommandBuffer; var h : VkHaz; L : RLayer; nrows : int64; keys_only : bool = false) {
    let hs = g_rd.qsa_hs
    let nh = g_rd.qsa_nh
    let prow = hs + nh * hs
    var ts = L.qsa_slot == g_rd.qsa_head_slot ? g_rd.qsa_head : g_rd.qsa_trunk
    var ks = g_rd.qsa_keys[L.qsa_slot]
    var pa = rd_qsa_args(L, nrows, true, 0l, g_rd_rows_each)
    pa.lw = uint(g_rd.qsa_lw)
    enc_qsa_proj_cls(raw, h, g_rd.s_qsa_proj, pa, nrows * prow)
    enc_qsa_store_cls(raw, h, ks.store, pa, (nrows * hs + 255l) / 256l)
    enc_qsa_pool_cls(raw, h, ks.pool, pa, nrows)
    if (keys_only) {
        rd_ts(raw, "a:qsa_keys")
        return
    }
    let tile = g_rd.qsa_tile   // a token, a verify row and a batched step's row ride one arithmetic, so a round's picks are the plain walk's
    if (tile) {
        enc_qsa_query_f16_cls(raw, h, ts.query16, pa, nrows * nh)
    } else {
        enc_qsa_query_cls(raw, h, ts.query, pa, nrows * nh)
    }
    rd_ts(raw, "a:qsa_keys")
    if (tile) {
        // one session's rows in order share their tiles (the last row sees the most blocks); rows of their own regions take a tile row each
        enc_qsa_score_khr_cls(raw, h, ks.score_khr, pa, (g_rd_rows_each ? nrows : (nrows + 63l) / 64l) * (g_rd.qsa_cap / 64l))
    } else {
        enc_qsa_score_cls(raw, h, ks.score, pa, (nrows * g_rd.qsa_cap + 255l) / 256l)
    }
    rd_ts(raw, "a:qsa_score")
    if (g_rd.qsa_parts >= 2l) {
        enc_qsa_select_parts(raw, h, ts.select_parts, pa, nrows, g_rd.qsa_parts, true)
    } else {
        enc_qsa_select_cls(raw, h, ts.select, pa, nrows)
        enc_qsa_list_tok_cls(raw, h, ts.list, pa, nrows)
    }
    rd_ts(raw, "a:qsa_select")
}

//! the indexer's token-step sets over the token meta block `tok` (`QsaTokSets`): the trunk's over the token command's block, the
//! draft head's over its own (`g_rd.head_tok`), both reading and writing the seat's one set of buffers
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
def private rd_qsa_tok_sets(tok : uint64) : QsaTokSets {
    let r & = unsafe(*g_rd)
    let nb = r.nb
    let prow = r.qsa_hs + r.qsa_nh * r.qsa_hs
    let cap = r.qsa_cap
    let tokb = TOK_META_BYTES * nb
    var ts = QsaTokSets(
        query = set_qsa_query_cls(fixed_array(r.qsa_proj_dev, tok, r.qsa_gain_dev, r.qsa_freq_dev),
            fixed_array(prow * 4l * nb, tokb, r.qsa_gain_bytes, r.qsa_freq_bytes), fixed_array(VHZ_QSA, 0u, 0u, 0u)),
        select = set_qsa_select_cls(fixed_array(r.qsa_score_dev, tok, r.qsa_mask_dev), fixed_array(cap * 4l * nb, tokb, cap / 8l * nb), fixed_array(VHZ_QSA, 0u, VHZ_QSA)),
        list = set_qsa_list_tok_cls(fixed_array(r.qsa_mask_dev, r.qsa_list_dev, tok), fixed_array(cap / 8l * nb, r.qsa_lw * 4l * nb, tokb), fixed_array(VHZ_QSA, VHZ_QSA, 0u)))
    if (r.qsa_parts >= 2l) {
        ts.select_parts = set_qsa_select_parts(fixed_array(r.qsa_score_dev, tok, r.qsa_mask_dev, r.qsa_list_dev, r.qsa_selp_dev),
            fixed_array(cap * 4l * nb, tokb, cap / 8l * nb, r.qsa_lw * 4l * nb, r.qsa_selp_bytes), fixed_array(VHZ_QSA, 0u, VHZ_QSA, VHZ_QSA, VHZ_QSA))
    }
    if (r.qsa_tile) {
        ts.query16 = set_qsa_query_f16_cls(fixed_array(r.qsa_proj_dev, tok, r.qsa_gain_dev, r.qsa_freq_dev, r.qsa_q16_dev),
            fixed_array(prow * 4l * nb, tokb, r.qsa_gain_bytes, r.qsa_freq_bytes, r.qsa_q16_bytes), fixed_array(VHZ_QSA, 0u, 0u, 0u, VHZ_QSA))
    }
    return ts
}

//! The hyper-connection mixers' planes (`RdecSetHcFn`): the wide residual and every site's device state.
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def vk_rdec_set_hc(hc, lr, n_sites : int64; norm_rows : array<float>; inject_rows : array<float>; down_blks, up_blks : array<int64>; head_norm : array<float>; head_down, head_up : int64;
                   mtp_head_norm : array<float>; mtp_head_down, mtp_head_up : int64; hnorm_rows : array<float>) : bool {
    if (g_gpu != null && g_gpu.dry) {
        return true
    }
    assert(g_rd != null, "vk_rdec_set_hc: after prepare")
    let dim = g_rd.dim
    let hcd = hc * dim
    let nb = g_rd.nb
    if (!(ensure_hc_init_cls() && ensure_hc_norm_cls() && ensure_router_gemv_cls() && ensure_cls_dn_rq() && gemv_cls_ensure(int(KqFmt.q8))
            && ensure_hc_lo_rq_cls() && ensure_hc_mix_cls() && ensure_hc_comb_cls() && rd_hc_fmt_rails())) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the hyper-connection class rails declined on this device\n")
        return false
    }
    if (hcd % Q8_BLOCK_ELEMS != 0l || lr % Q8_BLOCK_ELEMS != 0l) {   //! the streams' width and the low rank feed q8 GEMVs; no seam stages a whole wide row, so the row slabs do not bound them
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the hyper-connection geometry (hc {hc} x dim {dim}, low rank {lr}) is off the q8 GEMV's 32-block lattice\n")
        return false
    }
    var r & = unsafe(*g_rd)
    r.hc = true
    r.hc_n = hc
    r.hc_lr = lr
    r.hcres_dev = make_device_buf(hcd * 4l * nb)
    r.hccarry_out_dev = make_device_buf(hcd * 4l * nb, r.carry && r.log_xfer)   // the carry's source on this model: it leaves on the transfer queue as the logits do
    if (r.carry) {
        destroy_host_buf(r.hid_host)
        r.hid_host = make_host_buf(hcd * 4l * nb, false, [cached = true, xfer_shared = r.log_xfer])
    }
    r.hcxn_dev = make_device_buf(hcd * 4l * nb)
    r.hcxnq_dev = make_device_buf(hcd * nb)
    r.hcxns_dev = make_device_buf((hcd / Q8_BLOCK_ELEMS) * 4l * nb)
    r.hclo_dev = make_device_buf(lr * 4l * nb)
    r.hcloq_dev = make_device_buf(lr * nb)
    r.hclos_dev = make_device_buf((lr / Q8_BLOCK_ELEMS) * 4l * nb)
    r.hcgate_dev = make_device_buf(hcd * 4l * nb)
    r.hcinj_dev = make_device_buf(hc * 4l * nb)
    assert(long_length(norm_rows) == n_sites * hcd && long_length(head_norm) == hcd && long_length(inject_rows) == n_sites * hc * hcd,
        "vk_rdec_set_hc: the norm rows are [sites x hc x dim], the head's [hc x dim], the inject rows [sites x hc x hc_dim]")
    r.hc_nextn = mtp_head_down >= 0l
    assert(!r.hc_nextn || (long_length(mtp_head_norm) == hcd && long_length(hnorm_rows) == hcd), "vk_rdec_set_hc: the NextN head's mixer norm and the carry's norm rows are [hc x dim]")
    let nextn_norm_rows = r.hc_nextn ? 2l : 0l   // the NextN head's own head mixer's, then the carry's
    r.hcn_bytes = (n_sites + 1l + nextn_norm_rows) * hcd * 4l
    r.hcn_dev = make_device_buf(r.hcn_bytes)
    upload_region_at(r.hcn_dev, 0l, unsafe(addr<uint8 const?>(norm_rows[0])), n_sites * hcd * 4l)
    upload_region_at(r.hcn_dev, n_sites * hcd * 4l, unsafe(addr<uint8 const?>(head_norm[0])), hcd * 4l)
    r.hc_final_site = n_sites
    if (r.hc_nextn) {
        r.hc_mtp_site = n_sites + 1l
        r.hc_hnorm_row = n_sites + 2l
        upload_region_at(r.hcn_dev, r.hc_mtp_site * hcd * 4l, unsafe(addr<uint8 const?>(mtp_head_norm[0])), hcd * 4l)
        upload_region_at(r.hcn_dev, r.hc_hnorm_row * hcd * 4l, unsafe(addr<uint8 const?>(hnorm_rows[0])), hcd * 4l)
        r.hccarry_dev = make_device_buf(hcd * 4l)
        r.hcsrc_dev = make_device_buf(hcd * 4l * nb)
        r.hemb_dev = make_device_buf(dim * 4l * nb)
        r.hemb_host = make_host_buf(dim * 4l * nb, false, [cached = true])
    }
    r.hcinjw_bytes = long_length(inject_rows) * 4l
    if (!vk_range_ok(r.hcinjw_bytes) || !vk_range_ok(r.hcn_bytes) || !vk_range_ok(pf_window_rows() * hcd * 4l)) {   //! the inject rows, the norm rows and a window's wide panels bind as one range each
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the hyper-connection inject rows ({n_sites} sites x {hc} x {hcd}) pass the device's storage range {vk_max_storage_range()}\n")
        return false
    }
    r.hcinjw_dev = rd_upload_rows(inject_rows)
    r.s_hc_init = set_hc_init_cls(fixed_array(r.x_dev, r.hcres_dev), fixed_array(dim * 4l * nb, hcd * 4l * nb), fixed_array(VHZ_X, VHZ_X))
    r.s_hc_norm = set_hc_norm_cls(fixed_array(r.hcres_dev, r.hcxn_dev, r.hcn_dev), fixed_array(hcd * 4l * nb, hcd * 4l * nb, r.hcn_bytes), fixed_array(VHZ_X, VHZ_XB2, 0u))
    r.s_hc_inj = set_router_gemv_cls(fixed_array(r.hcinjw_dev, r.hcxn_dev, r.hcinj_dev, r.norms_dev),
        fixed_array(r.hcinjw_bytes, hcd * 4l * nb, hc * 4l * nb, r.norms_bytes), fixed_array(0u, VHZ_XB2, VHZ_MRT, 0u))
    r.s_hc_xnrq = rd_rq_set(r.hcxn_dev, VHZ_XB2, r.hcxnq_dev, r.hcxns_dev, VHZ_XQ, hcd)
    r.s_hc_lorq = set_hc_lo_rq_cls(fixed_array(r.hclo_dev, r.hcloq_dev, r.hclos_dev), fixed_array(lr * 4l * nb, lr * nb, (lr / Q8_BLOCK_ELEMS) * 4l * nb), fixed_array(VHZ_GATE, VHZ_HQ, VHZ_HQ))
    r.s_hc_mix = set_hc_mix_cls(fixed_array(r.hcxn_dev, r.hcgate_dev, r.xb_dev), fixed_array(hcd * 4l * nb, hcd * 4l * nb, dim * 4l * nb), fixed_array(VHZ_XB2, VHZ_UP, VHZ_XB))
    r.s_hc_comb_a = set_hc_comb_cls(fixed_array(r.hcres_dev, r.xb2_dev, r.hcinj_dev, r.dummy, r.dummy),
        fixed_array(hcd * 4l * nb, dim * 4l * nb, hc * 4l * nb, 256l, 256l), fixed_array(VHZ_X, VHZ_XB2, VHZ_MRT, 0u, 0u))
    verify(ensure_hc_stream_mean_cls(), "vk decode: the stream-mean class rail must engage on a live device")
    r.s_hc_cap = set_hc_stream_mean_cls(fixed_array(r.hcres_dev, r.xb2_dev), fixed_array(hcd * 4l * nb, dim * 4l * nb), fixed_array(VHZ_X, VHZ_XB2))
    if (r.moe) {   //! the FFN seam's scatter on a routed model reads the routed sum and the gate logit off the router row
        if (r.hacc_dev == 0ul) {
            r.hacc_dev = make_device_buf(dim * 4l * nb)
        }
        r.s_hc_comb_f = set_hc_comb_cls(fixed_array(r.hcres_dev, r.ffnout_dev, r.hcinj_dev, r.hacc_dev, r.moe_dlog_dev),
            fixed_array(hcd * 4l * nb, dim * 4l * nb, hc * 4l * nb, dim * 4l * nb, r.ner * 4l * nb), fixed_array(VHZ_X, VHZ_FFO, VHZ_MRT, VHZ_MDN, VHZ_MRT))
        verify(ensure_combine_cls(), "vk decode: the routed fold's class rail must engage on a live device")
        r.s_hc_fold = set_combine_cls(fixed_array(r.hacc_dev, r.moe_ident_dev, r.moe_dw_dev, r.edown_dev),
            fixed_array(dim * 4l * nb, MAX_ROUTED_SLOTS * 4l, MAX_ROUTED_SLOTS * 4l, nb * r.k * dim * 4l), fixed_array(VHZ_MDN, 0u, VHZ_MRT, VHZ_MDN))
    } else {
        r.s_hc_comb_f = set_hc_comb_cls(fixed_array(r.hcres_dev, r.ffnout_dev, r.hcinj_dev, r.dummy, r.dummy),
            fixed_array(hcd * 4l * nb, dim * 4l * nb, hc * 4l * nb, 256l, 256l), fixed_array(VHZ_X, VHZ_FFO, VHZ_MRT, 0u, 0u))
    }
    if (r.hc_nextn) {
        r.s_hc_norm_carry = set_hc_norm_cls(fixed_array(r.hccarry_dev, r.hcxn_dev, r.hcn_dev), fixed_array(hcd * 4l, hcd * 4l * nb, r.hcn_bytes), fixed_array(VHZ_X, VHZ_XB2, 0u))
        r.s_hc_norm_vsrc = set_hc_norm_cls(fixed_array(r.hcsrc_dev, r.hcxn_dev, r.hcn_dev), fixed_array(hcd * 4l * nb, hcd * 4l * nb, r.hcn_bytes), fixed_array(VHZ_GATE, VHZ_XB2, 0u))
        r.head_cat_in_dev = make_device_buf(2l * dim * 4l * hc * nb)
        r.head_cat_dev = make_device_buf(2l * dim * 4l * hc * nb)
        destroy_host_buf(r.head_cat_host)
        r.head_cat_host = make_host_buf((dim + hcd) * 4l, false, [cached = true])
        r.hcatq_dev = make_device_buf(2l * dim * hc * nb)
        r.hcats_dev = make_device_buf((2l * dim * hc / Q8_BLOCK_ELEMS) * 4l * nb)
        alloc_cmds(r.hc_draft_cmd, long_length(r.head_draft_cmd), true)
    }
    r.hc_sites |> resize(n_sites + 1l + (r.hc_nextn ? 1l : 0l))
    for (si in range64(long_length(r.hc_sites))) {
        var S & = unsafe(r.hc_sites[si])
        S.bdown = si < n_sites ? down_blks[si] : (si == n_sites ? head_down : mtp_head_down)
        S.bup = si < n_sites ? up_blks[si] : (si == n_sites ? head_up : mtp_head_up)
        S.fdown = si < long_length(g_vk_hc_fdown) ? g_vk_hc_fdown[si] : int(KqFmt.q8)   //! a caller that hands no formats registers q8 planes
        S.fup = si < long_length(g_vk_hc_fup) ? g_vk_hc_fup[si] : int(KqFmt.q8)
        S.s_down = rd_hc_gemv_set(S.fdown, S.bdown, S.m_down, r.hcxnq_dev, r.hcxns_dev, hcd, VHZ_XQ, r.hclo_dev, lr, VHZ_GATE)
        S.s_up = rd_hc_gemv_set(S.fup, S.bup, S.m_up, r.hcloq_dev, r.hclos_dev, lr, VHZ_HQ, r.hcgate_dev, hcd, VHZ_UP)
    }
    rd_host_segments_setup(r)   // the chain's commands are its segments in either form: one where no layer is the host's
    rd_invalidate_token()
    return true
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private rd_host_segments_setup(var r : RDec) {
    r.nseg = 1l
    r.seg_layer |> clear()
    for (l in range64(long_length(r.layers))) {
        if (r.layers[l].moe && r.layers[l].experts_host) {
            r.seg_layer |> push(l)
            r.nseg++
        }
    }
    r.seg_layer |> push(-1l)
    r.cmd_seg |> clear()
    alloc_cmds(r.cmd_seg, r.regions * r.nseg, true)
    r.seg_recorded |> clear()
    r.seg_recorded |> resize(r.regions)
}

//! The n-gram side input's planes (`RdecSetNgramFn`): the key and value q8 arena blocks, the conv ring a region, the norm rows
//! and the taps in one f32 plane; the side row itself arrives per token (`vk_rdec_token_split`'s `side`).
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), unused_argument(fkey, fval)]   // q8 on this home, as the mixers'
def vk_rdec_set_ngram(l, ind, nrows, kern, dil, bkey, bval : int64; norm_rows : array<float>; conv_taps : array<float>; fkey, fval : int) : bool {
    if (g_gpu != null && g_gpu.dry) {
        return true
    }
    assert(g_rd != null && g_rd.hc, "vk_rdec_set_ngram: after the hyper-connection planes")
    let dim = g_rd.dim
    let hc = g_rd.hc_n
    let hcd = hc * dim
    if (!(ensure_ple_gate_cls() && ensure_ple_conv_cls())) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the n-gram side input's class rails declined on this device\n")
        return false
    }
    if (ind % Q8_BLOCK_ELEMS != 0l || kern > 32l) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the n-gram side input's width {ind} is off the q8 GEMV's 32-block lattice, or its {kern} taps pass the kernel's reach\n")
        return false
    }
    assert(long_length(norm_rows) == 3l * hcd && long_length(conv_taps) == hcd * kern, "vk_rdec_set_ngram: the norm rows are [3 x hc x dim], the taps [hc_dim x kern]")
    var r & = unsafe(*g_rd)
    r.ngram = true
    r.ngram_layer = l
    r.ngram_ind = ind
    r.ngram_nrows = nrows
    r.ngram_kern = kern
    r.ngram_dil = dil
    r.ple_bkey = bkey
    r.ple_bval = bval
    let nb = r.nb
    r.ple_emb_dev = make_device_buf(ind * 4l * nb)
    r.ple_emb_host = make_host_buf(ind * 4l * nb, false, [cached = true])
    r.pleq_dev = make_device_buf(ind * nb)
    r.ples_dev = make_device_buf((ind / Q8_BLOCK_ELEMS) * 4l * nb)
    r.plekey_dev = make_device_buf(hcd * 4l * nb)
    r.pleval_dev = make_device_buf(dim * 4l * nb)
    r.plegated_dev = make_device_buf(hcd * 4l * nb)
    r.plepanel_dev = make_device_buf(hcd * 4l * nb)
    let hist_bytes = r.regions * nrows * hcd * 4l
    r.plehist_dev = make_call_buf(hist_bytes)
    upload_zeros(r.plehist_dev, 0l, hist_bytes)
    r.plew_bytes = (3l * hcd + hcd * kern) * 4l
    if (!vk_range_ok(hist_bytes) || !vk_range_ok(r.plew_bytes)) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the n-gram side input's conv ring ({hist_bytes} bytes) or its weights ({r.plew_bytes}) pass the device's storage range {vk_max_storage_range()}\n")
        return false
    }
    r.plew_dev = make_device_buf(r.plew_bytes)
    upload_region_at(r.plew_dev, 0l, unsafe(addr<uint8 const?>(norm_rows[0])), 3l * hcd * 4l)
    upload_region_at(r.plew_dev, 3l * hcd * 4l, unsafe(addr<uint8 const?>(conv_taps[0])), hcd * kern * 4l)
    r.s_ple_rq = rd_rq_set(r.ple_emb_dev, VHZ_COS, r.pleq_dev, r.ples_dev, VHZ_XQ, ind)
    r.s_ple_key = rd_hc_gemv_set(int(KqFmt.q8), bkey, r.m_ple_key, r.pleq_dev, r.ples_dev, ind, VHZ_XQ, r.plekey_dev, hcd, VHZ_Q)
    r.s_ple_val = rd_hc_gemv_set(int(KqFmt.q8), bval, r.m_ple_val, r.pleq_dev, r.ples_dev, ind, VHZ_XQ, r.pleval_dev, dim, VHZ_ATT)
    r.s_ple_gate = set_ple_gate_cls(fixed_array(r.plekey_dev, r.hcres_dev, r.pleval_dev, r.plegated_dev, r.plehist_dev, r.plew_dev, r.tok_meta.buf, r.plepanel_dev),
        fixed_array(hcd * 4l * nb, hcd * 4l * nb, dim * 4l * nb, hcd * 4l * nb, hist_bytes, r.plew_bytes, TOK_META_BYTES * nb, hcd * 4l * nb), fixed_array(VHZ_Q, VHZ_X, VHZ_ATT, VHZ_AQ, VHZ_DNSM, 0u, 0u, VHZ_DNSM))
    r.s_ple_conv = set_ple_conv_cls(fixed_array(r.hcres_dev, r.plegated_dev, r.plehist_dev, r.plew_dev, r.tok_meta.buf, r.plepanel_dev),
        fixed_array(hcd * 4l * nb, hcd * 4l * nb, hist_bytes, r.plew_bytes, TOK_META_BYTES * nb, hcd * 4l * nb), fixed_array(VHZ_X, VHZ_AQ, VHZ_DNSM, 0u, 0u, VHZ_DNSM))
    if (nb > 1l) {
        verify(ensure_ple_commit_cls(), "vk decode: the n-gram ring commit class must engage where the side input's did")
        r.s_ple_commit = set_ple_commit_cls(fixed_array(r.plepanel_dev, r.plehist_dev, r.tok_meta.buf),
            fixed_array(hcd * 4l * nb, hist_bytes, TOK_META_BYTES * nb), fixed_array(VHZ_DNSM, VHZ_DNSM, 0u))
    }
    rd_invalidate_token()
    return true
}

//! the one-row command's side row as its last step left it - gathered and finished on the device under the projection - read back
//! into `out` (a cell's witness of the device pre-step against the CPU's)
[cold_path]
def vk_rdec_ple_side_row(@exact_size var out : array<float>) {
    assert(g_rd != null && g_rd.ple > 0l, "vk_rdec_ple_side_row before set_ple")
    let n = g_rd.n_layers * g_rd.ple
    out |> reserve(n)
    out |> resize(n)
    var stage = make_host_buf(n * 4l, false, [cached = true])
    readback_range(g_rd.ple_dev, VHZ_COS, 0l, stage, unsafe(addr(out[0])), n * 4l)
    destroy_host_buf(stage)
}

let private VK_NGRAM_SHARD_BYTES = 2147418112l   //! a table shard's bytes at the most: under the 2 GiB a device may cap one allocation at

//! the bytes of a ctx plane of `rows` rows: the rows' words, then the word that says they are live
def rd_ngram_ctx_bytes(rows : int64) : int64 => (rows * NGRAM_CTX_WORDS + 1l) * 4l

//! a call's `rows` side rows staged for its command: the ctx words the tier kept where the device gathers and they cover the
//! call, the plane's live word saying which, else the gathered rows of `side`
def private rd_stage_side(side : array<float>; rows : int64) {
    if (g_rd.ngram_dev) {
        let took = rdec_ngram_ctx_take(true, rows)
        unsafe {
            var words = reinterpret<uint?>(g_rd.ngram_ctx_host.mapped)
            words[g_rd.nb * NGRAM_CTX_WORDS] = took ? 1u : 0u
            if (took) {
                memcpy(g_rd.ngram_ctx_host.mapped, rdec_ngram_ctx_at(0l, g_rd.ngram_n), rows * g_rd.ngram_n * 4l)
            }
        }
        return if (took)
    }
    verify(long_length(side) >= g_rd.ngram_ind * rows, "vk decode: the n-gram side rows are short of the call's rows")
    unsafe {
        memcpy(g_rd.ple_emb_host.mapped, addr<void?>(side[0]), g_rd.ngram_ind * 4l * rows)
    }
}

//! the gather's stamp of table form `form`, compiled on this device
def private rd_ngram_cls_ensure(form : int) : bool {
    return ensure_ngram_gather_nl4_cls() if (form == NGRAM_FORM_NL4)
    return ensure_ngram_gather_f16_cls() if (form == NGRAM_FORM_F16)
    return form == NGRAM_FORM_F8 && ensure_ngram_gather_f8_cls()
}

//! the gather of `rows` side rows over every shard of the table: the decode step's planes, or under `window` the prefill
//! window's, whose ctx plane is always live
def rd_enc_ngram_gather(raw : VkCommandBuffer; var h : VkHaz; rows : int64; window : bool) {
    let wgs = rd_ngram_wg_count()
    assert(rows <= wgs, "dasLLAMA vulkan tier: one head of the n-gram gather outgrows a dispatch's workgroups")
    let step = max(1l, wgs / max(1l, rows))   //! the heads one dispatch takes: a workgroup a row and head
    for (sh in g_rd.ngram_shards) {
        var s = window ? sh.s_pf : sh.s_dec
        var k = 0l
        while (k < sh.nh) {
            let nh = min(step, sh.nh - k)
            var pc = NgramDevArgs(n = uint(g_rd.ngram_n), per = uint(g_rd.ngram_per), hd = uint(g_rd.ngram_hd), scale = g_rd.ngram_scale,
                h0 = uint(sh.h0 + k), nh = uint(nh), row0 = uint(sh.row0), live = window ? NGRAM_LIVE_ALWAYS : uint(g_rd.nb * NGRAM_CTX_WORDS))
            if (g_rd.ngram_form == NGRAM_FORM_NL4) {
                enc_ngram_gather_nl4_cls(raw, h, s, pc, rows * nh)
            } elif (g_rd.ngram_form == NGRAM_FORM_F16) {
                enc_ngram_gather_f16_cls(raw, h, s, pc, rows * nh)
            } else {
                enc_ngram_gather_f8_cls(raw, h, s, pc, rows * nh)
            }
            k += nh
        }
    }
}

//! a shard's bytes as bound: whole 16-byte words, the gather's read unit - the last row's last word may pass the shard's bytes
def rd_ngram_shard_bind(bytes : int64) : int64 => (bytes + 15l) & ~15l

//! the workgroups one gather dispatch takes at the most: the device's count, or a cell's pin under it
def rd_ngram_wg_count() : int64 {
    let pin = ngram_gather_pins_().wg_count
    return pin > 0l ? min(pin, g_gpu.max_wg_count) : g_gpu.max_wg_count
}

//! the table's heads cut into shards of whole heads, each a run of table rows whose bound bytes stay within `cap`; none where one
//! head's rows pass it
def vk_ngram_shards(head_vocab, head_off : array<int64>; heads, row_bytes, cap : int64) : array<VkNgramShard> {
    var shards : array<VkNgramShard>
    var h0 = 0l
    while (h0 < heads) {
        var lo = head_off[h0]
        var hi = head_off[h0] + head_vocab[h0]
        var nh = 1l
        while (h0 + nh < heads) {
            let nlo = min(lo, head_off[h0 + nh])
            let nhi = max(hi, head_off[h0 + nh] + head_vocab[h0 + nh])
            break if (rd_ngram_shard_bind((nhi - nlo) * row_bytes) > cap)
            lo = nlo
            hi = nhi
            nh++
        }
        if (rd_ngram_shard_bind((hi - lo) * row_bytes) > cap) {
            shards |> clear()
            return <- shards
        }
        shards |> push(VkNgramShard(bytes = (hi - lo) * row_bytes, h0 = h0, nh = nh, row0 = lo))
        h0 += nh
    }
    return <- shards
}

//! the shards the n-gram table rides on the device, 0 where the host gathers: a cell's witness of the shard cut
def vk_rdec_ngram_shard_count() : int64 => g_rd != null && g_rd.ngram_dev ? long_length(g_rd.ngram_shards) : 0l

//! a table shard's cap in bytes: `VK_NGRAM_SHARD_BYTES`, or the pinned cap (`NgramGatherPins.shard_cap`), within the device's
//! storage range
def private rd_ngram_shard_cap : int64 {
    let pin = ngram_gather_pins_().shard_cap
    return min(pin > 0l ? pin : VK_NGRAM_SHARD_BYTES, vk_max_storage_range())
}

//! whether the device has room for `bytes` of table under the table's home `mode`: asked by name it is tried, and `auto`
//! takes it where the device's budget keeps `NGRAM_CARD_SPARE` free past it
def private rd_ngram_room(mode, bytes : int64) : bool {
    return false if (ngram_gather_pins_().no_room)
    return true if (mode != NGRAM_TABLE_AUTO)
    let room = query_heap_info(g_gpu.phys)
    return room.budget > 0l && room.budget - room.used >= bytes + NGRAM_CARD_SPARE
}

//! the host keeps the n-gram gather for `why`, said on one line, the tier told
def private rd_ngram_declined(why, words : string) : bool {
    note_rdec_ngram_decline(why)
    to_log(LOG_WARNING, "dasLLAMA vulkan resident: the n-gram table's home (DASLLAMA_GPU_NGRAM, or the server's ngram_table) asks the device to gather the side input, and {words} - the host gathers\n")
    return false
}

//! RdecNgramTableFn: the table's bytes onto the device a shard of whole heads, the hash words and the step's ctx plane; the
//! home `pinned` is served as `card`. A table the gather does not stamp, no 64-bit integers, a head past a shard, or no room
//! keeps the host's gather, the reason said on one line and to the tier (`rdec_ngram_decline`)
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def vk_rdec_ngram_table(tab : uint8 const?; rows, row_bytes : int64; ggml_type : int; scale : float; mult : array<uint64>; head_vocab, head_off : array<int64>; n, per, hd : int64) : bool {
    return false if (g_gpu == null || g_gpu.dry || g_rd == null || !g_rd.ngram)
    var r & = unsafe(*g_rd)
    r.ngram_dev = false
    r.ngram_shards |> clear()
    let mode = ngram_table_home()
    if (mode == NGRAM_TABLE_HOST) {
        note_rdec_ngram_decline(NGRAM_DECLINE_HOST)
        return false
    }
    let pins = ngram_gather_pins_()
    let heads = (n - 1l) * per
    let form = pins.no_form ? NGRAM_FORM_NONE : ngram_table_admits(rows, row_bytes, ggml_type, mult, head_vocab, head_off, n, per, hd, r.ngram_ind)
    let form_why = "this table (GGML type {ggml_type}, {row_bytes} bytes a row of {hd} elements, {rows} rows, {heads} heads of an n-gram of {n}) is not an FP8, a half-float or an IQ4_NL table at a head of whole blocks the gather stamps"
    return rd_ngram_declined(NGRAM_DECLINE_FORM, form_why) if (form == NGRAM_FORM_NONE)
    if (!g_gpu.has_int64 || pins.no_int64) {   //! ahead of the pipeline: its module declares Int64
        return rd_ngram_declined(NGRAM_DECLINE_INT64, "the device has no 64-bit shader integers (shaderInt64), which the gather's hash takes")
    }
    if (pf_window_rows() > rd_ngram_wg_count()) {
        return rd_ngram_declined(NGRAM_DECLINE_WINDOW, "a prompt window of {pf_window_rows()} rows passes the {rd_ngram_wg_count()} workgroups one dispatch takes on this device")
    }
    return rd_ngram_declined(NGRAM_DECLINE_FORM, form_why) if (!rd_ngram_cls_ensure(form))
    let cap = rd_ngram_shard_cap()
    r.ngram_shards <- vk_ngram_shards(head_vocab, head_off, heads, row_bytes, cap)
    var shards & = unsafe(r.ngram_shards)
    if (empty(shards)) {
        return rd_ngram_declined(NGRAM_DECLINE_SHARD, "a head's rows of {row_bytes} bytes pass a {cap >> 20l} MB shard (the device's storage range {vk_max_storage_range() >> 20l} MB)")
    }
    var bytes = 0l
    for (sh in shards) {
        bytes += sh.bytes
    }
    if (!rd_ngram_room(mode, bytes)) {
        shards |> clear()
        return rd_ngram_declined(NGRAM_DECLINE_ROOM, "the table's {bytes >> 20l} MB leave under {NGRAM_CARD_SPARE >> 20l} MB of the device's budget free (the table's home `card` puts it there whatever the room)")
    }
    let t_up = ref_time_ticks()
    var ok = true
    for (sh in shards) {
        sh.dev = ok ? try_device_buf(rd_ngram_shard_bind(sh.bytes)) : 0ul
        ok = ok && sh.dev != 0ul
        if (ok) {
            upload_region_at(sh.dev, 0l, unsafe(tab + sh.row0 * row_bytes), sh.bytes)
        }
    }
    if (!ok) {
        for (sh in shards) {
            release_device_buf(sh.dev)
        }
        shards |> clear()
        return rd_ngram_declined(NGRAM_DECLINE_ROOM, "the table's {bytes >> 20l} MB found no room on the device")
    }
    var inscope hm <- ngram_hash_words(mult, head_vocab, head_off, n, heads)
    r.ngram_hm_bytes = long_length(hm) * 4l
    r.ngram_hm_dev = make_device_buf(r.ngram_hm_bytes)
    upload_region_at(r.ngram_hm_dev, 0l, unsafe(addr<uint8 const?>(hm[0])), r.ngram_hm_bytes)
    let ctxbytes = rd_ngram_ctx_bytes(r.nb)
    r.ngram_ctx_host = make_host_buf(ctxbytes, false, [cached = true])
    r.ngram_ctx_dev = make_device_buf(ctxbytes)
    for (sh in shards) {
        verify(vk_range_ok(rd_ngram_shard_bind(sh.bytes)), "vk decode: an n-gram table shard binds past the device's storage range")
        sh.s_dec = set_ngram_gather_cls(fixed_array(r.ngram_ctx_dev, sh.dev, r.ngram_hm_dev, r.ple_emb_dev),
            fixed_array(ctxbytes, rd_ngram_shard_bind(sh.bytes), r.ngram_hm_bytes, r.ngram_ind * 4l * r.nb), fixed_array(VHZ_COS, 0u, 0u, VHZ_COS))
    }
    r.ngram_form = form
    r.ngram_n = n
    r.ngram_per = per
    r.ngram_heads = heads
    r.ngram_hd = hd
    r.ngram_scale = scale
    r.ngram_dev = true
    rd_invalidate_token()
    to_log(LOG_INFO, "dasLLAMA vulkan resident: the n-gram side input gathers on the device - {heads} heads over a {bytes >> 20l} MB table in {length(shards)} shard(s), up in {get_time_usec(t_up) / 1000} ms (home {ngram_table_word(mode)}{mode == NGRAM_TABLE_PINNED ? ", served as card: the Vulkan home has no page-locked table" : ""}; DASLLAMA_GPU_NGRAM=0, or the server's ngram_table `host`, keeps the host's gather)\n")
    return true
}

//! The selected region's conv ring against the session's host ring (`RdecNgramRingFn`): the host's rows up after a CPU prefill or
//! pass (the device slot then holds what the CPU wrote), or the device's down before the CPU rails read the session again.
[cold_path]
def vk_rdec_ngram_ring(var host : float?; up : bool) {
    assert(g_rd != null && g_rd.ngram, "vk_rdec_ngram_ring before the n-gram planes")
    let bytes = g_rd.ngram_nrows * g_rd.hc_n * g_rd.dim * 4l
    let off = g_rd.region * bytes
    if (up) {
        upload_region_at(g_rd.plehist_dev, off, unsafe(reinterpret<uint8 const?>(host)), bytes)
    } else {
        var stage = make_host_buf(bytes, false, [cached = true])
        readback_range(g_rd.plehist_dev, VHZ_DNSM, off, stage, host, bytes)
        destroy_host_buf(stage)
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private rd_encode_hc_mix(raw : VkCommandBuffer; var h : VkHaz; site : int64; head : bool; nrows : int64 = 1l) {
    let dim = g_rd.dim
    let hc = g_rd.hc_n
    let hcd = hc * dim
    let lr = g_rd.hc_lr
    var S & = unsafe(g_rd.hc_sites[site])
    var pcn = GkHcNormArgs(dim = uint(dim), hc = uint(hc), woff = uint(site * hcd), row0 = 0u, eps = g_rd.eps)
    enc_hc_norm_cls(raw, h, g_rd.s_hc_norm, pcn, hc * nrows)
    if (!head) {
        var pci = GkRouterArgs(ne = uint(hc), dim = uint(hcd), woff = uint(site * hc * hcd), obase = 0u, norm_on = 0u, nwoff = 0u, eps = g_rd.eps, ncols = uint(nrows))
        router_enc_cols(false, raw, h, g_rd.s_hc_inj, pci, hc)
    }
    rq_enc(raw, h, g_rd.s_hc_xnrq, kq_sb(S.fdown), 0l, hcd * nrows)
    rd_gemv(S.fdown, raw, h, S.s_down, hcd, lr, uint(nrows), uint(lr))
    hc_lo_rq_enc(raw, h, g_rd.s_hc_lorq, kq_sb(S.fup), 1.0 / float(hc), lr * nrows)
    rd_gemv(S.fup, raw, h, S.s_up, lr, hcd, uint(nrows), uint(hcd))
    var pcm = GkHcMixArgs(dim = uint(dim), hc = uint(hc), rows = uint(nrows))
    enc_hc_mix_cls(raw, h, g_rd.s_hc_mix, pcm, (dim * nrows + 255l) / 256l)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private rd_encode_hc_scatter(raw : VkCommandBuffer; var h : VkHaz; L : RLayer; ffn : bool; nrows : int64 = 1l) {
    let hcd = g_rd.hc_n * g_rd.dim
    let moe = ffn && L.moe
    var pcc = GkHcCombArgs(dim = uint(g_rd.dim), hc = uint(g_rd.hc_n), moe_on = moe ? 1u : 0u, sh_on = (moe && has_dense_triple(L)) ? 1u : 0u,
        gated = (moe && g_rd.sh_gated) ? 1u : 0u, rows = uint(nrows), row0 = 0u, lstride = uint(g_rd.ner))
    enc_hc_comb_cls(raw, h, ffn ? g_rd.s_hc_comb_f : g_rd.s_hc_comb_a, pcc, (hcd * nrows + 255l) / 256l)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def private rd_encode_hc_side(raw : VkCommandBuffer; var h : VkHaz; nrows : int64 = 1l; each : bool = false) {
    let dim = g_rd.dim
    let hc = g_rd.hc_n
    let hcd = hc * dim
    let ind = g_rd.ngram_ind
    rq_enc(raw, h, g_rd.s_ple_rq, false, 0l, ind * nrows)
    rd_gemv(int(KqFmt.q8), raw, h, g_rd.s_ple_key, ind, hcd, uint(nrows), uint(hcd))
    rd_gemv(int(KqFmt.q8), raw, h, g_rd.s_ple_val, ind, dim, uint(nrows), uint(dim))
    let win = nrows > 1l
    var pcg = GkPleGateArgs(dim = uint(dim), hc = uint(hc), nrows = uint(g_rd.ngram_nrows), rows = win ? uint(nrows) : 0u, pos0 = win ? PLE_POS_TOK : 0u, eps = g_rd.eps, inv_sq = 1.0 / sqrt(float(dim)))
    enc_ple_gate_cls(raw, h, g_rd.s_ple_gate, pcg, hc * nrows)
    var pcc = GkPleConvArgs(dim = uint(dim), hc = uint(hc), kern = uint(g_rd.ngram_kern), dil = uint(g_rd.ngram_dil), rows = win ? uint(nrows) : 0u, pos0 = win ? PLE_POS_TOK : 0u,
        each = each ? 1u : 0u)
    enc_ple_conv_cls(raw, h, g_rd.s_ple_conv, pcc, (hcd * nrows + 255l) / 256l)
    if (win) {
        if (g_rd.ring_roll_dev != 0ul && (!each || g_rd_grp_n > 0l)) {
            let rb = rd_ngram_ring_bytes()
            vhz_dep(raw, h, VHZ_DNSM, 0u, true)
            if (g_rd_grp_n == 0l) {
                cmd_copy_range(raw, g_rd.plehist_dev, g_rd.region * rb, g_rd.ring_roll_dev, g_rd.region * rb, rb)
            }
            for (g in range64(g_rd_grp_n)) {
                cmd_copy_range(raw, g_rd.plehist_dev, g_rd_grp_region[g] * rb, g_rd.ring_roll_dev, g_rd_grp_region[g] * rb, rb)
            }
            cmd_full_barrier(raw)   //! the commit below writes the ring the copy just read
        }
        var pcm = PleCommitArgs(dim = uint(dim), hc = uint(hc), nrows = uint(g_rd.ngram_nrows), rows = uint(nrows), each = each ? 1u : 0u)
        enc_ple_commit_cls(raw, h, g_rd.s_ple_commit, pcm, (hcd * nrows + 255l) / 256l)
    }
}

//! one stack serves both the window's expert chain and the decode hit chain
def private rd_hot_stack(base : int64; fmt : int; slots, blocks, elems : int64) : int =>
    rd_hot_stack(base, fmt, slots, elems, (wq = blocks * arena_block_bytes(fmt).wq, ws = arena_ws_bytes(fmt, blocks)))

def private rd_hot_stack(base : int64; fmt : int; slots, elems : int64; pb : tuple<wq : int64; ws : int64>) : int {
    let si = make_stack_shell(base, slots * elems, fmt, slots * pb.wq, slots * pb.ws, [per_call = true])
    g_gpu.stacks[si].batch_meta_ring = XF_RING   //! the pool window runs the per-expert chain over these stacks: XF_RING metas ahead, as a stream slot's
    return si
}

def private rd_hot_planes(si : int) : tuple<wq : uint64; ws : uint64; wqb : int64; wsb : int64>
    => (wq = g_gpu.stacks[si].wqbuf, ws = g_gpu.stacks[si].wsbuf, wqb = g_gpu.stacks[si].wqbytes, wsb = ws_range(si))

//! the pool's planes every routed layer shares: the region records and weights the host writes a step, the hit rows' feed, act and combine
def private rd_hot_shared(slots : int64) {
    var r & = unsafe(*g_rd)
    return if (r.hot_slots > 0l)
    let dim = r.dim
    let nb = r.nb
    let egu_bytes = nb * r.k * r.nfe * 4l
    let slots_bytes = MAX_ROUTED_SLOTS * 4l
    r.hot_slots = slots
    r.hot_meta1 = rd_meta()
    r.hot_meta3 = rd_meta()
    r.hot_meta2 = rd_meta()
    r.hot_w = make_host_buf(slots_bytes, true)
    r.hot_ident1_dev = make_ramp_buf(MAX_ROUTED_SLOTS, 1l)
    unsafe {
        var wp = reinterpret<float?>(r.hot_w.mapped)
        for (i in range64(MAX_ROUTED_SLOTS)) {
            wp[i] = 0.0
        }
    }
    ensure_ffn_state()
    r.s_hot_rq = rd_rq_set(r.xb_dev, VHZ_XB, r.moe_xq_dev, r.moe_xs_dev, VHZ_XQ, dim)
    r.s_hot_act = set_actrq_cls(fixed_array(r.egate_dev, r.eup_dev, g_gpu.hq_dev, g_gpu.hs_dev),
        fixed_array(egu_bytes, egu_bytes, BATCH_HQ_BYTES, BATCH_HS_BYTES), fixed_array(VHZ_GATE, VHZ_UP, VHZ_HQ, VHZ_HQ))
    r.s_hot_comb = set_combine_cls(fixed_array(r.hacc_dev, r.hot_ident1_dev, r.hot_w.buf, r.edown_dev),
        fixed_array(dim * 4l * nb, slots_bytes, slots_bytes, nb * r.k * dim * 4l), fixed_array(VHZ_MDN, 0u, 0u, VHZ_MDN))
}

//! Routed layer `l`'s hot expert pool (`RdecHotLayerFn`): `slots` slots of the gate, up and down planes in their formats, the
//! hit chain's sets over them; returns the gate stack's offset base, the up and down stacks a `stride` and two past it.
//! `base` under 0 = no pool on this layer (a class rail, a form the chain does not take, the planes' range)
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def vk_rdec_hot_layer(l, slots : int64; f1, f3, f2 : int) : tuple<base : int64; stride : int64> {
    let none = (base = -1l, stride = 0l)
    let at = (base = HOT_BASE + l * 3l * HEAT_STRIDE, stride = HEAT_STRIDE)
    if (g_gpu != null && g_gpu.dry) {
        return at
    }
    assert(g_rd != null && g_rd.experts_host && g_rd.moe, "vk_rdec_hot_layer: after the MoE prepare of a model with host layers")
    assert(g_rd.hot_slots == 0l || g_rd.hot_slots == slots, "vk_rdec_hot_layer: one slot count serves every layer")
    let dim = g_rd.dim
    let nb = g_rd.nb
    let nfe = g_rd.nfe
    let k = g_rd.k
    if (g_rd.exps_bias || kq_sb(f1) != kq_sb(f3) || !kq_rows_ok(dim, f1) || !kq_rows_ok(dim, f3) || !kq_rows_ok(nfe, f2)
            || k * 2l * 4l > META_BYTES || k * nfe > BATCH_HQ_BYTES) {
        to_log(LOG_INFO, "dasLLAMA vulkan resident: the hot expert pool skips layer {l} (formats {f1}/{f3}/{f2}, {k} picks a step: a biased stack, a mixed gate and up feed, a row off its block lattice, or more picks than the region records or the hidden plane hold)\n")
        return none
    }
    if (!((rd_triple_all(f1, f3, f2) $(f) => gemv_cls_ensure(f)) && (kq_sb(f1) ? ensure_cls_q8k_rq() : ensure_cls_dn_rq())
            && (kq_sb(f2) ? ensure_q8k_actrq_cls() : ensure_q8_actrq_cls()) && ensure_combine_cls())) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the hot expert pool's class rails declined on this device (layer {l}, formats {f1}/{f3}/{f2})\n")
        return none
    }
    var H = RdHotLayer(f1 = f1, f3 = f3, f2 = f2, blk1 = kq_blocks_for(dim, nfe, f1), blk3 = kq_blocks_for(dim, nfe, f3),
        blk2 = kq_blocks_for(nfe, dim, f2), xnb2 = nfe / kq_unit(f2), xnb1 = dim / kq_unit(f1))
    let widest = max(max(H.blk1 * arena_block_bytes(f1).wq, H.blk3 * arena_block_bytes(f3).wq), H.blk2 * arena_block_bytes(f2).wq)
    if (!vk_range_ok(slots * widest) || slots * dim * nfe >= HEAT_STRIDE) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: layer {l}'s pool of {slots} slots passes the device's storage range {vk_max_storage_range()} - its experts stay on the host\n")
        return none
    }
    H.st1 = rd_hot_stack(at.base, f1, slots, H.blk1, dim * nfe)
    H.st3 = rd_hot_stack(at.base + at.stride, f3, slots, H.blk3, dim * nfe)
    H.st2 = rd_hot_stack(at.base + 2l * at.stride, f2, slots, H.blk2, dim * nfe)
    rd_hot_shared(slots)
    let p1 = rd_hot_planes(H.st1)
    let p3 = rd_hot_planes(H.st3)
    let p2 = rd_hot_planes(H.st2)
    let xq_bytes = dim * nb
    let xs_bytes = (dim / 32l) * 4l * nb
    H.s_gate = gemv_planes_set(f1, p1, g_rd.hot_meta1.buf, META_BYTES, 0u, g_rd.moe_xq_dev, g_rd.moe_xs_dev, xq_bytes, xs_bytes, VHZ_XQ,
        g_rd.egate_dev, nb * k * nfe * 4l, VHZ_GATE)
    H.s_up = gemv_planes_set(f3, p3, g_rd.hot_meta3.buf, META_BYTES, 0u, g_rd.moe_xq_dev, g_rd.moe_xs_dev, xq_bytes, xs_bytes, VHZ_XQ,
        g_rd.eup_dev, nb * k * nfe * 4l, VHZ_UP)
    H.s_down = gemv_planes_set(f2, p2, g_rd.hot_meta2.buf, META_BYTES, 0u, g_gpu.hq_dev, g_gpu.hs_dev, BATCH_HQ_BYTES, BATCH_HS_BYTES, VHZ_HQ,
        g_rd.edown_dev, nb * k * dim * 4l, VHZ_MDN)
    H.cmds |> resize(nb * k + 1l)
    H.recorded |> resize(nb * k + 1l)
    H.on = true
    while (long_length(g_rd.hot_layers) <= l) {
        g_rd.hot_layers |> emplace(RdHotLayer())
    }
    g_rd.hot_layers[l] <- H
    rd_invalidate_token()
    return at
}

//! RdecHotBatchFn: the pool's placement run lands in one submit (`upload_batch_open` / `upload_batch_close`)
def vk_rdec_hot_batch(open : bool) {
    return if (g_gpu == null || g_gpu.dry)
    if (open) {
        upload_batch_open()
    } else {
        upload_batch_close()
    }
}

//! One expert's planes into slot `slot` of layer `l`'s pool (`RdecHotUploadFn`), in the gather's device layout.
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def vk_rdec_hot_upload(l, slot : int64; wq1 : array<uint8>; ws1 : array<uint8>; wq3 : array<uint8>; ws3 : array<uint8>; wq2 : array<uint8>; ws2 : array<uint8>) {
    return if (g_gpu != null && g_gpu.dry)
    let H & = unsafe(g_rd.hot_layers[l])
    assert(H.on && slot >= 0l && slot < g_rd.hot_slots, "vk_rdec_hot_upload: a slot outside the layer's pool")
    let b1 = arena_block_bytes(H.f1)
    let b3 = arena_block_bytes(H.f3)
    let b2 = arena_block_bytes(H.f2)
    if (long_length(wq1) != H.blk1 * b1.wq || long_length(wq3) != H.blk3 * b3.wq || long_length(wq2) != H.blk2 * b2.wq
            || long_length(ws1) < arena_ws_bytes(H.f1, H.blk1) || long_length(ws3) < arena_ws_bytes(H.f3, H.blk3)
            || long_length(ws2) < arena_ws_bytes(H.f2, H.blk2)) {
        panic("vk_rdec_hot_upload: layer {l}'s gathered planes ({long_length(wq1)}/{long_length(wq3)}/{long_length(wq2)} quant bytes) are not one expert's in formats {H.f1}/{H.f3}/{H.f2}")
    }
    let p1 = rd_hot_planes(H.st1)
    let p3 = rd_hot_planes(H.st3)
    let p2 = rd_hot_planes(H.st2)
    unsafe {
        upload_region_at(p1.wq, slot * H.blk1 * b1.wq, addr<uint8 const?>(wq1[0]), H.blk1 * b1.wq)
        upload_region_at(p1.ws, arena_ws_off(H.f1, slot * H.blk1), addr<uint8 const?>(ws1[0]), arena_ws_bytes(H.f1, H.blk1))
        upload_region_at(p3.wq, slot * H.blk3 * b3.wq, addr<uint8 const?>(wq3[0]), H.blk3 * b3.wq)
        upload_region_at(p3.ws, arena_ws_off(H.f3, slot * H.blk3), addr<uint8 const?>(ws3[0]), arena_ws_bytes(H.f3, H.blk3))
        upload_region_at(p2.wq, slot * H.blk2 * b2.wq, addr<uint8 const?>(wq2[0]), H.blk2 * b2.wq)
        upload_region_at(p2.ws, arena_ws_off(H.f2, slot * H.blk2), addr<uint8 const?>(ws2[0]), arena_ws_bytes(H.f2, H.blk2))
    }
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rd_record_hot(l, nhit : int64; nrows : int64 = 1l) {
    var H & = unsafe(g_rd.hot_layers[l])
    let dim = g_rd.dim
    let nfe = g_rd.nfe
    var cmd = alloc_cmd()
    record_cmd(cmd, false) $(raw : VkCommandBuffer; var h : VkHaz) {
        rq_enc(raw, h, g_rd.s_hot_rq, H.f1, dim * nrows)
        enc_routed_ffn(raw, h, H.f1, H.f3, H.f2, H.s_gate, H.s_up, g_rd.s_hot_act, H.s_down, dim, nfe, nhit, act_code(g_rd.act_oai, g_rd.is_gelu))
    }
    H.cmds[nhit] = cmd
    H.recorded[nhit] = true
}

//! The hits of layer `l`'s routed step (`RdecHotSubmitFn`): their region records and weights written, the hit chain submitted unwaited.
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def vk_rdec_hot_submit(l, nhit : int64; slots : int64 const?; w : float const?) {
    let H & = unsafe(g_rd.hot_layers[l])
    assert(H.on && nhit <= g_rd.k, "vk_rdec_hot_submit: a layer with no pool, or more hits than routed slots")
    rd_hot_stage(H, nhit, g_rd.k, slots, w)
    return if (nhit == 0l)
    rd_hot_go(l, nhit, 1l)
    g_rd.hot_hits += nhit
}

//! the hit chain's records and weights staged in the driver's mapped blocks (`hot_stage`)
def private rd_hot_stage(H : RdHotLayer; nreg, wlen : int64; slots : int64 const?; w : float const?) {
    unsafe {
        hot_stage(H, reinterpret<uint?>(g_rd.hot_meta1.mapped), reinterpret<uint?>(g_rd.hot_meta3.mapped), reinterpret<uint?>(g_rd.hot_meta2.mapped),
            reinterpret<float?>(g_rd.hot_w.mapped), g_rd.k, nreg, wlen, slots, w)
    }
}

def private rd_hot_go(l, nreg, nrows : int64) {
    var H & = unsafe(g_rd.hot_layers[l])
    if (!H.recorded[nreg]) {
        rd_record_hot(l, nreg, nrows)
    }
    g_gpu.pend_wait = max(g_gpu.pend_wait, H.dma_value)   //! the slots a DMA fill is still landing in: this chain reads them after
    submit_nofence(H.cmds[nreg])
    g_rd.hot_submits++
}

let private HOT_DMA_RING = 4   //! DMA fill batches in flight: a layer's a batch, the ring's oldest waited before it re-records
var private g_rd_hot_dma_said : table<string>   //! the DMA fill's declines, a reason once

//! RdecHotDmaFn: false where no transfer queue serves, the tier is dry, or the stream stacks do not hold the expert - the host's fill then takes it
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#pool-dma-fill")]
def vk_rdec_hot_dma(l, slot, e, woff1 : int64; f1 : int) : bool {
    return false if (g_gpu == null || g_gpu.dry)
    if (g_gpu.xfer_fam < 0) {
        gpu_said_once(g_rd_hot_dma_said, LOG_WARNING, "vk_rdec_hot_dma: ", "no transfer queue serves (DASLLAMA_VK_XFERQ) - the host fill takes every miss of the pool")
        return false
    }
    let g = stream_group_of(woff1, f1)
    if (g < 0) {
        gpu_said_once(g_rd_hot_dma_said, LOG_WARNING, "vk_rdec_hot_dma: ", "a routed layer's expert stack (fmt {f1}) is not a streamed stack - the host fill takes its misses")
        return false
    }
    let H & = unsafe(g_rd.hot_layers[l])
    assert(H.on && slot >= 0l && slot < g_rd.hot_slots, "vk_rdec_hot_dma: a slot outside the layer's pool")
    if (!g_rd.hot_dma_open) {
        if (empty(g_rd.hot_dma_cmds)) {
            g_rd.hot_dma_cmds |> reserve(HOT_DMA_RING)
            g_rd.hot_dma_vals |> reserve(HOT_DMA_RING)
            for (_i in range(HOT_DMA_RING)) {
                g_rd.hot_dma_cmds |> push(alloc_xfer_cmd())
                g_rd.hot_dma_vals |> push(0ul)
            }
        }
        let at = g_rd.hot_dma_at
        if (g_rd.hot_dma_vals[at] > 0ul) {
            xfer_wait(g_rd.hot_dma_vals[at], false)   //! the entry's earlier batch retired: its command is free to re-record
        }
        cmd_open(g_rd.hot_dma_cmds[at], true)
        g_rd.hot_dma_open = true
    }
    var raw = g_rd.hot_dma_cmds[g_rd.hot_dma_at]
    let sts = fixed_array(H.st1, H.st3, H.st2)
    let blks = fixed_array(H.blk1, H.blk3, H.blk2)
    let fmts = fixed_array(H.f1, H.f3, H.f2)
    for (k in range(3)) {
        let src = stream_slot(g * 3 + k, e)
        if (!src.present) {
            gpu_said_once(g_rd_hot_dma_said, LOG_WARNING, "vk_rdec_hot_dma: ", "a pool miss outside the streamed stack's resident experts - the host fill takes every such miss (a partial expert cache, DASLLAMA_EXPERT_CACHE_MB, leaves the non-resident experts to it)")
            return false
        }
        let bb = arena_block_bytes(fmts[k])
        let p = rd_hot_planes(sts[k])
        let qlen = g_stream_stacks[g * 3 + k].qlen
        let slen = g_stream_stacks[g * 3 + k].slen
        if (qlen != blks[k] * bb.wq) {   //! the host's gather decodes the expert into the slot's form; a copy cannot
            gpu_said_once(g_rd_hot_dma_said, LOG_WARNING, "vk_rdec_hot_dma: ", "layer {l}'s pool slot ({blks[k] * bb.wq} quant bytes under format {fmts[k]}) and its streamed expert ({qlen} bytes in stack {g * 3 + k}, format {g_stream_stacks[g * 3 + k].fmt}) differ - the host fill takes it")
            return false
        }
        cmd_copy_range(raw, src.qbuf, src.qoff, p.wq, slot * blks[k] * bb.wq, qlen)
        if (slen > 0l) {
            cmd_copy_range(raw, src.sbuf, src.soff, p.ws, arena_ws_off(fmts[k], slot * blks[k]), min(slen, arena_ws_bytes(fmts[k], blks[k])))
        }
    }
    g_rd.hot_dma_fills++
    return true
}

//! RdecHotDmaFlushFn: layer `l`'s open DMA batch submitted on the transfer queue, its landing waited by the next compute submit and the layer's next hit chain
def vk_rdec_hot_dma_flush(l : int64) {
    return if (!g_rd.hot_dma_open)
    let at = g_rd.hot_dma_at
    var raw = g_rd.hot_dma_cmds[at]
    cmd_close(raw)
    let v = xfer_submit_after(raw, XFER_NO_WAIT)
    g_rd.hot_dma_vals[at] = v
    g_rd.hot_layers[l].dma_value = v
    g_gpu.pend_wait = max(g_gpu.pend_wait, v)
    g_rd.hot_dma_at = (at + 1) % HOT_DMA_RING
    g_rd.hot_dma_open = false
}

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def vk_rdec_hot_submit_rows(l, nrows : int64; slots : int64 const?; w : float const?) {
    let H & = unsafe(g_rd.hot_layers[l])
    let k = g_rd.k
    let nreg = nrows * k
    if (!H.on) {
        panic("vk_rdec_hot_submit_rows: layer {l} has no pool")
    }
    if (nreg > MAX_ROUTED_SLOTS || nrows > g_rd.nb) {
        panic("vk_rdec_hot_submit_rows: {nrows} rows x {k} = {nreg} regions against {MAX_ROUTED_SLOTS}, the planes hold {g_rd.nb} rows")
    }
    rd_hot_stage(H, nreg, MAX_ROUTED_SLOTS, slots, w)
    rd_hot_go(l, nreg, nrows)
    var hits = 0l
    for (j in range64(nreg)) {
        hits += unsafe(w[j]) != 0.0 ? 1l : 0l
    }
    g_rd.hot_hits += hits
}

//! the hit chains submitted and the picks they served since the driver armed
def vk_rdec_hot_stats() : tuple<submits : int64; hits : int64>
    => g_rd != null ? (submits = g_rd.hot_submits, hits = g_rd.hot_hits) : (submits = 0l, hits = 0l)

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rd_encode_routed_sum(raw : VkCommandBuffer; var h : VkHaz; l : int64; nrows : int64 = 1l) {
    let hot = l < long_length(g_rd.hot_layers) && g_rd.hot_layers[l].on
    if (hot) {
        h.w = VHZ_MDN
        h.pend_compute = true
    }
    vhz_dep(raw, h, 0u, VHZ_MDN, true)
    cmd_copy_whole(raw, g_rd.hacc_host.buf, g_rd.hacc_dev, g_rd.dim * 4l * nrows)
    if (hot) {
        var pcc = GkMoeCombArgs(n = uint(g_rd.dim), k = uint(g_rd.k), r0 = 1u, r1 = uint(nrows * g_rd.k) + 1u)
        enc_combine_cls(raw, h, g_rd.s_hot_comb, pcc, nrows)
    }
}

def private rd_router_set(rx : uint64; xbits : uint; xbytes : int64) : VkDescriptorSet
    => set_router_gemv_half_cls(fixed_array(g_rd.router16_dev, rx, g_rd.moe_dlog_dev, g_rd.norms_dev),
        fixed_array(g_rd.router16_bytes, xbytes, g_rd.ner * 4l * g_rd.nb, g_rd.norms_bytes), fixed_array(0u, xbits, VHZ_MRT, 0u))

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private rd_encode_host_cut(raw : VkCommandBuffer; var h : VkHaz; var L : RLayer; l, nrows : int64; stamp : string) {
    if (L.moe_g4) {   //! the routed feed the host reads; the router norms x itself
        rd_encode_g4_pre2(raw, h, L, l, nrows, false)
    }
    var pcr = GkRouterArgs(ne = uint(g_rd.ner), dim = uint(g_rd.dim), woff = uint(L.router_slot * g_rd.ner * g_rd.dim), obase = 0u,
        norm_on = L.moe_g4 ? 1u : 0u, nwoff = L.moe_g4 ? uint(rd_norm_off(l, RD_NORM_ROUTER)) : 0u, eps = g_rd.eps, ncols = uint(nrows))
    router_half_enc_cols(raw, h, L.s_router, pcr, g_rd.ner)
    if (!empty(stamp)) {
        rd_ts(raw, stamp)
    }
    host_land(raw, h, g_rd.xb_dev, g_rd.hx_host, g_rd.moe_dlog_dev, g_rd.hlog_host, nrows)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private rd_host_resume(var raw : VkCommandBuffer&; var next : VkCommandBuffer; var h : VkHaz; l, nrows : int64) {
    h = cmd_reopen(raw, next)
    raw = next
    rd_encode_routed_sum(raw, h, l, nrows)
}

def private rd_encode_hc_layer(raw : VkCommandBuffer; var h : VkHaz; var L : RLayer; l, nrows : int64; seq, fuse_qkr : bool; nlfin : int64) {
    let dim = g_rd.dim
    let ncols = uint(nrows)
    rd_encode_hc_mix(raw, h, 2l * l, false, nrows)
    rq_enc(raw, h, L.s_quant_xb, L.recurrent ? L.fqkv : L.fq, dim * nrows)
    rd_ts(raw, "p:hcmix")
    if (L.recurrent) {
        rd_encode_dn_head(raw, h, L, nrows, ncols, seq, seq)
    } else {
        rd_encode_attn_head(raw, h, L, l, fuse_qkr, nlfin, rd_layer_pieces(L, rd_split_pieces(), nrows), nrows, ncols, 0)
    }
    rd_encode_hc_scatter(raw, h, L, false, nrows)
    rd_encode_hc_mix(raw, h, 2l * l + 1l, false, nrows)
    rq_enc(raw, h, L.s_quant_xb2, L.f1, dim * nrows)
    rd_ts(raw, "p:hcmix")
    if (has_dense_triple(L)) {
        rd_encode_ffn(raw, h, L, l, nlfin, nrows, ncols, 0)
    }
}

//! `in_cat`: the normed embed row is the cat's own row 0 first half (the draft), else the rows of `xb2_dev` (the verify warm)
def private rd_encode_hc_cat_eh(raw : VkCommandBuffer; var h : VkHaz; nrows : int64; in_cat : bool; pfx : string) {
    let dim = g_rd.dim
    let hc = g_rd.hc_n
    var pcc = GkCat2Args(d = uint(dim), rows = uint(nrows * hc), rep = uint(hc), as_ = in_cat ? uint(2l * dim) : 0u)
    enc_cat2_cls(raw, h, in_cat ? g_rd.head_s_cat2_self : g_rd.head_s_cat2_emb, pcc, (nrows * hc * dim + 255l) / 256l)
    rq_enc(raw, h, g_rd.head_s_cat_rq, g_rd.head_eh_fmt, 2l * dim * hc * nrows)
    rd_ts(raw, "{pfx}cat")
    rd_gemv(g_rd.head_eh_fmt, raw, h, g_rd.head_s_eh_hc, 2l * dim, dim, uint(hc * nrows), uint(dim))
    rd_ts(raw, "{pfx}eh")
}

//! a device routed layer's block on the chain: the routed block over the FFN-mixed rows, then every row's k slot rows under their
//! weights into the routed sum's rows - the rows a host layer's sum lands in, which the FFN seam's scatter reads
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private rd_encode_hc_routed(raw : VkCommandBuffer; var h : VkHaz; var L : RLayer; l, nrows : int64) {
    rd_encode_moe(raw, h, L, l, nrows)
    var pcc = GkMoeCombArgs(n = uint(g_rd.dim), k = uint(g_rd.k), r0 = 0u, r1 = uint(nrows * g_rd.k))
    enc_combine_cls(raw, h, g_rd.s_hc_fold, pcc, nrows)
    rd_ts(raw, "m:fold")
}

//! the joint verify being recorded or staged: its streams' rows group after group. 0 groups = one stream's rows in the selected region
var private g_rd_grp_n = 0l
var private g_rd_grp_region : int64[16]
var private g_rd_grp_pos : int64[16]
var private g_rd_grp_rows : int64[16]
var private g_rd_grp_off : int64[16]
var private g_rdq_vj : RdqStamps

//! the group row `i` of the rows being recorded sits in
def private rd_row_group(i : int64) : int64 {
    for (g in range64(g_rd_grp_n)) {
        return g if (i < g_rd_grp_off[g] + g_rd_grp_rows[g])
    }
    return max(g_rd_grp_n - 1l, 0l)
}

//! ... its region
def private rd_row_region(i : int64) : int64 => g_rd_grp_n == 0l ? g_rd.region : g_rd_grp_region[rd_row_group(i)]

def private rd_row_ends_stream(i, nrows : int64) : bool {
    return i + 1l == nrows if (g_rd_grp_n == 0l)
    let g = rd_row_group(i)
    return i + 1l == g_rd_grp_off[g] + g_rd_grp_rows[g]
}

//! ... and its rollback row: a stream's rows but its last take one each, the streams' rows packed
def private rd_row_roll(i : int64) : int64 => g_rd_grp_n == 0l ? i : i - rd_row_group(i)

var private g_rd_rows_each = false   //! the chain's rows being recorded are tokens of their own regions (`rd_record_hc_segments_n` under `each`)

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-rows-each"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-groups")]
def private rd_record_hc_segments_n(nrows : int64; seq : bool; var segs : array<VkCommandBuffer>; seg0 : int64; each : bool = false) {
    let rows_each = each || g_rd_grp_n > 0l
    g_rd_rows_each = rows_each
    rd_fill_gemv_regions_all()
    let dim = g_rd.dim
    let hc = g_rd.hc_n
    let hcd = hc * dim
    let nlfin = rd_norm_final()
    let (_fuse, fuse_qkr) = rd_fuse_gates()
    let ncols = uint(nrows)
    var seg = 0l
    var raw = segs[seg0]
    unsafe {
        var h = cmd_open(raw, true)
        if (g_rd.nseg == 1l) {   // the pool holds one command's stamps: a chain cut at a host layer reports its host wall alone
            rd_stamps_begin(raw)
        }
        vhz_dep(raw, h, 0u, VHZ_X, true)
        cmd_copy_whole(raw, g_rd.x_host.buf, g_rd.x_dev, dim * 4l * nrows)
        vhz_dep(raw, h, 0u, VHZ_COS, true)
        cmd_copy_whole(raw, g_rd.cos_host.buf, g_rd.cos_dev, g_rd.cos_elems * 4l * nrows)
        if (g_rd.ngram) {
            cmd_copy_whole(raw, g_rd.ple_emb_host.buf, g_rd.ple_emb_dev, g_rd.ngram_ind * 4l * nrows)
        }
        if (g_rd.ngram_dev) {   //! the rows of a call whose ctx words came gather over the staged ones
            cmd_copy_whole(raw, g_rd.ngram_ctx_host.buf, g_rd.ngram_ctx_dev, rd_ngram_ctx_bytes(g_rd.nb))
            rd_enc_ngram_gather(raw, h, nrows, false)
        }
        var pci = GkHcInitArgs(dim = uint(dim), hc = uint(hc), rows = uint(nrows))   //! the wide rows opened on the window's form
        enc_hc_init_cls(raw, h, g_rd.s_hc_init, pci, (nrows * hcd + 255l) / 256l)
        for (l in range64(g_rd.n_layers)) {
            var L & = g_rd.layers[l]
            if (g_rd.ngram && l == g_rd.ngram_layer) {
                rd_encode_hc_side(raw, h, nrows, rows_each)
            }
            rd_encode_hc_layer(raw, h, L, l, nrows, seq, fuse_qkr, nlfin)
            if (L.moe && L.experts_host) {
                rd_encode_host_cut(raw, h, L, l, nrows, "")
                seg++
                rd_host_resume(raw, segs[seg0 + seg], h, l, nrows)
            } elif (L.moe) {
                rd_encode_hc_routed(raw, h, L, l, nrows)
            }
            rd_encode_hc_scatter(raw, h, L, true, nrows)
            rd_hc_cap(raw, h, l, nrows)
            rd_ts(raw, "p:hcscat")
        }
        vhz_dep(raw, h, VHZ_X, rd_carry_bit(), true)
        cmd_copy_whole(raw, g_rd.hcres_dev, g_rd.hccarry_out_dev, hcd * 4l * nrows)
        rd_encode_hc_mix(raw, h, g_rd.hc_final_site, true, nrows)
        rd_encode_tail(raw, h, nrows, ncols, false, false)
        if (nrows > 1l && !g_rd.v_plain && !each) {
            rd_encode_hc_verify_warm(raw, h, nrows)
        }
        pfq_end(raw)
        cmd_close(raw)
    }
    g_rd_rows_each = false
    verify(seg + 1l == g_rd.nseg, "vk decode: the split command's segments must be the host-expert layers plus one")
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private rd_record_segments {
    if (g_rd.nseg == 0l) {
        rd_host_segments_setup(*g_rd)
    }
    let seg0 = g_rd.region * g_rd.nseg
    if (g_rd.hc) {
        rd_with_form_stamps() {
            rd_record_hc_segments_n(1l, false, g_rd.cmd_seg, seg0)
            rd_take_stamps(g_rdq_hc_token, g_pfq_n)
        }
    } else {
        rd_fill_gemv_regions_all()
        rd_encode_token(g_rd.cmd_seg[seg0], 1l, rd_split_pieces(), false, seg0)
        g_rdq_n = g_pfq_n
    }
    g_rd.seg_recorded[g_rd.region] = true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-groups")]
def private rd_encode_hc_verify_warm(raw : VkCommandBuffer; var h : VkHaz; nrows : int64) {
    let dim = g_rd.dim
    let hc = g_rd.hc_n
    let hcd = hc * dim
    let rowb = dim * 4l
    let wrowb = hcd * 4l
    let hb = uint(g_rd.head_norm_base)
    var L & = unsafe(g_rd.head)
    vhz_dep(raw, h, 0u, VHZ_X, true)
    cmd_copy_whole(raw, g_rd.hemb_host.buf, g_rd.hemb_dev, rowb * nrows)
    cmd_copy_range(raw, g_rd.head_cat_host.buf, rowb, g_rd.hccarry_dev, 0l, wrowb)
    vhz_dep(raw, h, 0u, VHZ_COS, true)
    cmd_copy_whole(raw, g_rd.head_cos_host.buf, g_rd.head_cos_dev, g_rd.cos_elems * 4l * nrows)
    vhz_dep(raw, h, VHZ_X | rd_carry_bit(), VHZ_GATE, true)
    if (g_rd_grp_n == 0l) {
        cmd_copy_whole(raw, g_rd.hccarry_dev, g_rd.hcsrc_dev, wrowb)
        cmd_copy_range(raw, g_rd.hccarry_out_dev, 0l, g_rd.hcsrc_dev, wrowb, (nrows - 1l) * wrowb)
    }
    for (g in range64(g_rd_grp_n)) {
        let off = g_rd_grp_off[g]
        cmd_copy_range(raw, g_rd.h0_host.buf, g * wrowb, g_rd.hcsrc_dev, off * wrowb, wrowb)
        if (g_rd_grp_rows[g] > 1l) {
            cmd_copy_range(raw, g_rd.hccarry_out_dev, off * wrowb, g_rd.hcsrc_dev, (off + 1l) * wrowb, (g_rd_grp_rows[g] - 1l) * wrowb)
        }
    }
    var pce = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = hb + uint(RDEC_HEAD_ENORM * dim), eps = g_rd.eps, ascale = 1.0, row0 = 0u)
    enc_cls_ar(raw, h, g_rd.head_s_emb_ar, pce, nrows)
    var pcn = GkHcNormArgs(dim = uint(dim), hc = uint(hc), woff = uint(g_rd.hc_hnorm_row * hcd), row0 = 0u, eps = g_rd.eps)
    enc_hc_norm_cls(raw, h, g_rd.s_hc_norm_vsrc, pcn, hc * nrows)
    vhz_dep(raw, h, VHZ_XB2, VHZ_XB, true)
    rd_encode_hc_cat_eh(raw, h, nrows, false, "t:warm_")
    rd_encode_hc_mix(raw, h, 2l * g_rd.n_layers, false, nrows)
    rq_enc(raw, h, L.s_quant_xb, L.fq, dim * nrows)
    rd_encode_attn_head(raw, h, L, g_rd.n_layers, rd_head_fuse_qkr(), rd_norm_final(), rd_layer_pieces(L, rd_split_pieces(), nrows), nrows, uint(nrows), 0, true, "t:warm_")
}

//! the one-row command's TokMeta row at `pos` with `cnt` cached positions (the window chain's: its first position and its rows): the region rides the push, so `mirbase` is 0
def rd_tok_row(pos, cnt : int64) {
    var tm = unsafe(reinterpret<TokMeta?>(g_rd.tok_meta.mapped))
    unsafe(tm[0]) = TokMeta(pos = uint(pos), cnt = uint(cnt), parity = g_rd.hybrid ? uint(g_rd.dn_parity[g_rd.region]) : 0u,
        mirbase = 0u, dnslot = uint(g_rd.region))
}

//! the step's row into the recorded command's input: where the table gathers on the device, the id word - `token`, or
//! `EMB_ID_HOST` for a step that brings none (`token` under 0), whose row goes to the staging row - else the row into the plain feed
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def private rd_stage_row(x : array<float>; token : int64) {
    unsafe {
        if (!rd_emb_on()) {
            memcpy(g_rd.x_host.mapped, addr<void?>(x[0]), g_rd.dim * 4l)
        } else {
            *reinterpret<uint?>(g_rd.tok_ids_host.mapped) = token >= 0l ? uint(token) : EMB_ID_HOST
            if (token < 0l) {
                memcpy(g_rd.tok_xh_host.mapped, addr<void?>(x[0]), g_rd.dim * 4l)
            } else {
                g_rdec_tok_gathered++
            }
        }
    }
}

//! the draft's head row under the device gather: the token id, or `EMB_ID_HOST` and the host's unscaled row beside it where `token` is -1
def private rd_stage_head_id(x : array<float>; token : int64) {
    unsafe {
        *reinterpret<uint?>(g_rd.tok_ids_host.mapped) = token >= 0l ? uint(token) : EMB_ID_HOST
        if (token < 0l) {
            memcpy(g_rd.tok_xh_host.mapped, addr<void?>(x[0]), g_rd.dim * 4l)
        } else {
            g_rdec_head_emb_gathered++
        }
    }
}

//! The split token (`RdecTokenSplitFn`); `side` is the n-gram side input's gathered row, empty on a model without one.
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def vk_rdec_token_split(x : array<float>; cossin : array<float>; side : array<float>; pos, cnt : int64; pick_only : bool; var logits : array<float>; experts : RdecHostExpertsFn) : int64 {
    assert(g_rd != null && g_rd.ready && (g_rd.experts_host || g_rd.hc), "vk_rdec_token_split on a model with no host layers and no hyper-connection chain")
    rd_carry_sync()
    if (g_rd.nseg == 0l || !g_rd.seg_recorded[g_rd.region]) {
        rd_record_segments()
    }
    let ts0 = ref_time_ticks()
    let prof = vk_prof()
    var picked : int64
    let guard = rd_guard_step(g_rd.tokens_served)
    let picks_only = pick_only && !guard
    rd_sel_guard(guard)
    let seg0 = g_rd.region * g_rd.nseg
    rd_stage_row(x, -1l)
    unsafe {
        memcpy(g_rd.cos_host.mapped, addr<void?>(cossin[0]), g_rd.cos_elems * 4l)
        if (g_rd.ngram) {
            rd_stage_side(side, 1l)
        }
        rd_tok_row(pos, cnt)
        let t1 = ref_time_ticks()
        let host_us = rd_run_host_segments(g_rd.cmd_seg, seg0) $(l : int64) {
            invoke(experts, l, reinterpret<float const?>(g_rd.hx_host.mapped), reinterpret<float const?>(g_rd.hlog_host.mapped), reinterpret<float?>(g_rd.hacc_host.mapped))
        }
        let t_seg = ref_time_ticks()
        var last = g_rd.cmd_seg[seg0 + g_rd.nseg - 1l]
        let t = rd_submit_wait(last, 1l, picks_only, prof)
        picked = rd_land_one(pick_only, logits)
        if (prof) {
            rdq_host_add(g_rdq_token_ledger, ts0, t1, t.t1, t.t3, ref_time_ticks())
            g_rdq_token_ledger.submit_us -= rdq_segments_add(g_rdq_token_ledger, t1, t_seg, host_us)
        }
    }
    rd_token_close(ts0, guard)
    if (prof) {
        g_rdq_token_ledger.wall_us += double(get_time_usec(ts0))
        if (g_rdq_hc_token.n > 2u) {
            if (g_rdq_token_ledger.count % 32l == 31l) {
                rdq_host_report(g_rdq_token_ledger, "token", 1l)
            }
            rdq_sample(g_rdq_token_ledger, "token", rd_layer_census_words(), g_rdq_hc_token)
        } else {
            g_rdq_token_ledger.count++
            if (g_rdq_token_ledger.count % 32l == 0l) {
                rdq_host_report(g_rdq_token_ledger, "token", 1l)
            }
        }
    }
    return picked
}

//! the classifier epilogue has work: a final softcap or suppressed ids
def rd_cls_epi_on : bool => g_rd.cls_cap > 0.0 || g_rd.nsupp > 0l

//! the epilogue over the `nrows` logits rows the classifier GEMV just wrote (the prefill's tail encodes one row the same)
def rd_enc_cls_epi(raw : VkCommandBuffer; var h : VkHaz; nrows : int64 = 1l) {
    var pce = GkClsEpiArgs(vocab = uint(g_rd.vocab), cap = g_rd.cls_cap, nsupp = uint(g_rd.nsupp), rows = uint(nrows))
    enc_cls_epi(raw, h, g_rd.cls_epi_set, pce, cls_epi_wgs(g_rd.vocab, nrows))
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def vk_rdec_set_head(beh : int64; feh : int; bq, bk, bv, bo, b1, b3, b2 : int64; fq, fk, fv, fo, f1, f3, f2 : int; g : RdecLayerGeom) : bool {
    return true if (g_gpu != null && g_gpu.dry)
    assert(g_rd != null && g_rd.ready && g_rd.head_norm_base > 0l, "vk_rdec_set_head on a driver prepared without the head, or before set_cls")
    if (!(gemv_cls_ensure(feh) && ensure_cls_ar() && ensure_cls_dn_rq() && (!kq_sb(feh) || ensure_cls_q8k_rq()))) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the NextN head's eh_proj format {feh} found no GEMV or requant class on this device - the head's seat declines, the load fails naming it\n")
        return false
    }
    if (g_rd.hc_nextn && !(gemv_cls_ensure_n(feh, g_rd.hc_n) && ensure_cat2_cls())) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: the NextN head's eh_proj format {feh} has no N-column GEMV leaf for the {g_rd.hc_n} streams on this device - the head's seat declines, the load fails naming it\n")
        return false
    }
    let dim = g_rd.dim
    let nb = g_rd.nb
    var L & = unsafe(g_rd.head)
    rd_layer_geom(L, g)
    L.qsa_slot = g_rd.qsa && g_rd.n_attn < g_rd.qsa_slots ? g_rd.n_attn : -1l   //! the seat's last slot, where the load handed the head's layer over
    g_rd.qsa_head_slot = L.qsa_slot
    if (L.qsa_slot >= 0l) {
        g_rd.qsa_head = rd_qsa_tok_sets(g_rd.head_tok.buf)
        g_rd.qsa_keys[L.qsa_slot] = rd_qsa_key_sets(L.qsa_slot, g_rd.head_tok.buf, rd_qsa_step_planes())
    }
    rd_attn_sets(L, g_rd.n_attn, bq, bk, bv, bo, fq, fk, fv, fo, f1, f3, f2, g_rd.head_tok.buf, g_rd.head_cos_dev)
    rd_ffn_sets(L, b1, b3, b2, f1, f3, f2)
    L.made = true
    g_rd.head_eh_blk = beh
    g_rd.head_eh_fmt = feh
    g_rd.head_m_eh = rd_meta()
    let cat_rows = g_rd.hc_nextn ? g_rd.hc_n * nb : nb   // on the chain each head row feeds hc cat rows, one a stream
    let cat_bytes = 2l * dim * 4l * cat_rows
    g_rd.head_s_cat_ar = set_cls_ar(fixed_array(g_rd.head_cat_in_dev, g_rd.head_cat_in_dev, g_rd.norms_dev, g_rd.head_cat_dev),
        fixed_array(cat_bytes, cat_bytes, g_rd.norms_bytes, cat_bytes),
        fixed_array(VHZ_X, VHZ_X, 0u, VHZ_XB))
    let xq_bytes = 2l * dim * cat_rows
    let xs_bytes = (2l * dim / Q8_BLOCK_ELEMS) * 4l * cat_rows
    if (g_rd.hc_nextn) {
        g_rd.head_s_cat_rq = set_rq_cls(fixed_array(g_rd.head_cat_dev, g_rd.hcatq_dev, g_rd.hcats_dev),
            fixed_array(cat_bytes, xq_bytes, xs_bytes),
            fixed_array(VHZ_XB, VHZ_XQ, VHZ_XQ))
        g_rd.head_s_eh_hc = gemv_planes_set(feh, arena_planes(feh, beh), g_rd.head_m_eh.buf, META_BYTES, 0u, g_rd.hcatq_dev, g_rd.hcats_dev, xq_bytes, xs_bytes, VHZ_XQ,
            g_rd.hcres_dev, g_rd.hc_n * dim * 4l * nb, VHZ_X)
        g_rd.head_s_emb_ar = set_cls_ar(fixed_array(g_rd.hemb_dev, g_rd.hemb_dev, g_rd.norms_dev, g_rd.xb2_dev),
            fixed_array(dim * 4l * nb, dim * 4l * nb, g_rd.norms_bytes, dim * 4l * nb), fixed_array(VHZ_X, VHZ_X, 0u, VHZ_XB2))
        let xn_bytes = g_rd.hc_n * dim * 4l * nb
        g_rd.head_s_cat2_self = set_cat2_cls(fixed_array(g_rd.head_cat_dev, g_rd.head_cat_dev, g_rd.hcxn_dev),
            fixed_array(cat_bytes, cat_bytes, xn_bytes), fixed_array(VHZ_XB, VHZ_XB, VHZ_XB2))
        g_rd.head_s_cat2_emb = set_cat2_cls(fixed_array(g_rd.head_cat_dev, g_rd.xb2_dev, g_rd.hcxn_dev),
            fixed_array(cat_bytes, dim * 4l * nb, xn_bytes), fixed_array(VHZ_XB, VHZ_XB2, VHZ_XB2))
    } else {
        g_rd.head_s_cat_rq = set_rq_cls(fixed_array(g_rd.head_cat_dev, g_rd.xq_dev, g_rd.xs_dev),
            fixed_array(cat_bytes, xq_bytes, xs_bytes),
            fixed_array(VHZ_XB, VHZ_XQ, VHZ_XQ))
    }
    g_rd.head_s_eh = gemv_planes_set(feh, arena_planes(feh, beh), g_rd.head_m_eh.buf, META_BYTES, 0u, g_rd.xq_dev, g_rd.xs_dev, xq_bytes, xs_bytes, VHZ_XQ,
        g_rd.x_dev, dim * 4l * nb, VHZ_X)
    g_rd.head_s_hx_ar = set_cls_ar(fixed_array(g_rd.x_dev, g_rd.x_dev, g_rd.norms_dev, g_rd.head_cat_dev),
        fixed_array(dim * 4l * nb, dim * 4l * nb, g_rd.norms_bytes, cat_bytes),
        fixed_array(VHZ_X, VHZ_X, 0u, VHZ_XB))
    g_rd.head_on = true
    if (g_rd.hybrid) {
        rd_roll_alloc()
    }
    rd_invalidate_token()
    return true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-groups")]
def private rd_roll_alloc {
    var off = 0l
    for (l in range64(long_length(g_rd.layers))) {
        var L & = unsafe(g_rd.layers[l])
        continue if (!L.recurrent)
        L.roll_off = off
        off += L.dn[0].slot_state_bytes + 2l * L.dn[0].ring_image_bytes
    }
    g_rd.roll_row_bytes = off
    g_rd.roll_rows = max(g_rd.verify_rows - 1l, 0l)
    g_rd.roll_region = -1l
    if (g_rd.roll_rows > 0l) {
        if (off > 0l) {
            g_rd.roll_dev = make_device_buf(off * g_rd.roll_rows)
        }
        if (g_rd.ngram) {   //! the n-gram ring rolls back whether or not a recurrent layer's state does
            g_rd.ring_roll_dev = make_device_buf(rd_ngram_ring_bytes() * g_rd.regions)
        }
    }
}

// Record the whole-token cmd ONCE per set_layer/set_cls epoch: constant metas + scalars fill here;
// per-token state is only x/cos (in-cmd copies) and the rope/attn position words (host-visible)
[cold_path]   // once per epoch (set replacement re-records); the rerecord A/B leg is opt-in
def private rd_record_token {
    rd_fill_gemv_regions_all()
    rd_record_unsplit_twin()
    rd_encode_token(g_rd.cmd[g_rd.region], 1l, rd_split_pieces())
    g_rdq_n = g_pfq_n   // decode's stamp count (prefill re-arms the shared pool per window)
    g_rd.tok_recorded[g_rd.region] = true
    g_rd.tok_wide_recorded[g_rd.region] = false
}

//! the split form's pieces on this device: the ladder's count, never past the partials plane's (`attn_nsplit`)
def private rd_split_pieces : int64 => min(RD_SPLIT_PIECES, g_rd.attn_nsplit)
def private rd_wide_pieces : int64 => min(RD_SPLIT_WIDE_PIECES, g_rd.attn_nsplit)

//! the ladder's pieces for an attended span: one under RD_UNSPLIT_POS, the split form's to RD_WIDE_POS, the wide form's past it
def private rd_pieces_for_span(span : int64) : int64 {
    if (span < RD_UNSPLIT_POS) return 1l
    return span < RD_WIDE_POS ? RD_SPLIT_PIECES : RD_SPLIT_WIDE_PIECES
}

[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split")]
def private rd_layer_pieces(L : RLayer; nsplit, rows : int64) : int64 {
    let span = L.window == 0l ? nsplit : min(nsplit, rd_pieces_for_span(L.window))
    let wave = max(1l, int64(g_gpu.attn_wave) / (da_attn_row_wgs(g_rd.n_heads, L.kv_mul, 1l) * max(rows, 1l)))   // the command's own rows, never the planes' height
    return min(span, wave)
}

//! whether every attention layer takes as many pieces in a command over `rows_a` at `pieces_a` as in an N-row command
//! over `rows_b` at the split form's
def private rd_pieces_alike(pieces_a, rows_a, rows_b : int64) : bool {
    for (L in g_rd.layers) {
        continue if (L.recurrent)
        return false if (rd_layer_pieces(L, pieces_a, rows_a) != rd_layer_pieces(L, rd_split_pieces(), rows_b))
    }
    return true
}

//! whether the N-row command over `rows` splits every layer's keys into the pieces the one-row command's form at `pos` does, so
//! the two sum the keys in one order: false where the rows' workgroups over the pieces run past one wave of the SMs (the N-row
//! command takes fewer) and past the wide position (the wide twin takes more; `ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split`)
def vk_rdec_rows_split_alike(rows, pos : int64) : bool {
    if (g_rd == null || !g_rd.ready) return true
    let form = rd_form_at(pos)
    return true if (form == RdForm.unsplit)
    return rd_pieces_alike(form == RdForm.wide ? rd_wide_pieces() : rd_split_pieces(), 1l, rows)
}

//! whether the N-row commands over `rows_a` and `rows_b` split every layer's keys into one count of pieces, so the two sum
//! the keys in one order: false where one command's rows' workgroups over the pieces run past one wave and the other's do not
def vk_rdec_row_counts_split_alike(rows_a, rows_b : int64) : bool {
    if (g_rd == null || !g_rd.ready) return true
    return rd_pieces_alike(rd_split_pieces(), rows_a, rows_b)
}

//! the attention form a one-row step at `pos` takes
def private rd_form_at(pos : int64) : RdForm {
    if (g_rd.unsplit_on && pos < RD_UNSPLIT_POS) return RdForm.unsplit
    return (g_rd.wide_on && pos >= RD_WIDE_POS) ? RdForm.wide : RdForm.split
}

//! the wide twin: the same chain at RD_SPLIT_WIDE_PIECES into `cmd_wide`, its stamp names kept apart (ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split)
[cold_path]
def private rd_record_wide_twin {
    rd_with_form_stamps() {
        rd_encode_token(g_rd.cmd_wide[g_rd.region], 1l, rd_wide_pieces())
        rd_take_stamps(g_rdq_wide, g_pfq_n)
    }
    g_rd.tok_wide_recorded[g_rd.region] = true
}

def private rd_with_form_stamps(rec : block<() : void>) {
    var one : RdqStamps
    rd_take_stamps(one, g_rdq_n)
    invoke(rec)
    rd_put_back_stamps(one)
}

//! the recorder's working list moved into a form's own slot, with the stamp count `n` (`g_pfq_n` right after the form's encode,
//! `g_rdq_n` for the split form's list a twin recorder borrows) and the overflow flag as the last encode left it
def private rd_take_stamps(var st : RdqStamps; n : uint) {
    delete st.names
    st.names <- g_rdq_stamp_names
    st.n = n
    st.overflow = g_rdq_overflow
}

def private rd_put_back_stamps(var st : RdqStamps) {
    delete g_rdq_stamp_names
    g_rdq_stamp_names <- st.names
    g_rdq_n = st.n
    g_rdq_overflow = st.overflow
}

//! every GEMV's (rel_wblock, xblock) region table, filled for the planes each layer holds
def private rd_fill_gemv_regions_all {
    for (l in range64(g_rd.n_layers)) {
        rd_fill_layer_regions(g_rd.layers[l])
    }
}

def private rd_fill_layer_regions(L : RLayer) {
    if (L.recurrent) {
        fill_gemv_regions(L.m_dnqkv, L.bqkv)
        fill_gemv_regions(L.m_dnz, L.bz)
        fill_gemv_regions(L.m_dnout, L.bout)
        if (!g_rd.dn_ba_f32) {
            fill_gemv_regions(L.m_dnbeta, L.bbeta)
            fill_gemv_regions(L.m_dnalpha, L.balpha)
        }
    } elif (L.qkv_merged) {
        fill_gemv_regions_qkv(L.m_q, L.bq, L.bk, L.bv, L.qd / L.kvd, L.kvd * (g_rd.dim / kq_unit(L.fq)), !L.vfk)
        fill_gemv_regions(L.m_wo, L.bo)
    } else {
        fill_gemv_regions(L.m_q, L.bq)
        if (!L.kv_shared) {   // a shared-KV layer has no k/v planes of its own
            if (L.kv_merged) {
                fill_gemv_regions2(L.m_k, L.bk, L.bv)   // k, v regions land at qd, qd+kvd (push ybase)
            } else {
                fill_gemv_regions(L.m_k, L.bk)
                if (!L.vfk) {
                    fill_gemv_regions(L.m_v, L.bv)
                }
            }
        }
        fill_gemv_regions(L.m_wo, L.bo)
    }
    if (has_dense_triple(L)) {
        fill_gemv_regions(L.m_gate, L.b1)
        fill_gemv_regions(L.m_up, L.b3)
        if (L.gu_merged) {
            fill_gemv_regions2(L.m_gu, L.b1, L.b3)
        }
        fill_gemv_regions(L.m_down, L.b2)
    }
    if (L.ple) {
        if (L.bpg >= 0l) {
            fill_gemv_regions(L.m_pg, L.bpg)
        }
        if (L.bpp >= 0l) {
            fill_gemv_regions(L.m_pp, L.bpp)
        }
    }
}

//! the unsplit twin on a split device: the same chain at one split into `cmd_unsplit`, its stamp names and overflow flag kept apart
[cold_path]   // beside rd_record_token, and the rerecord probe's per-token leg
def private rd_record_unsplit_twin {
    if (!g_rd.unsplit_on) return
    rd_encode_token(g_rd.cmd_unsplit[g_rd.region], 1l, 1l)
    rd_take_stamps(g_rdq_unsplit, g_pfq_n)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private rq_stamp(kfmt : int; storex : bool) : RqStamp {
    if (kq_sb(kfmt)) {
        return storex ? RqStamp.rqkx : RqStamp.rqk
    }
    return storex ? RqStamp.rqx : RqStamp.rq
}

//! a fused site's set: x, its add partner (the FFN site's xb2, the next site's ffnout), the norms, the quant feed and - on a row-storing stamp - xb;
//! the rows stamp binds the same five over the N-row command's planes
def private set_ar_rq_stamp(stamp : RqStamp; add : uint64; aclass : uint; xq, xs : uint64) : VkDescriptorSet {
    let dim = g_rd.dim
    let norms_bytes = g_rd.norms_bytes
    let rows = g_rd.nb
    let xbytes = dim * 4l * rows
    let bufs = fixed_array(g_rd.x_dev, add, g_rd.norms_dev, xq, xs)
    let sizes = fixed_array(xbytes, xbytes, norms_bytes, dim * rows, (dim / 32l) * 4l * rows)
    let bits = fixed_array(VHZ_X, aclass, 0u, VHZ_XQ, VHZ_XQ)
    if (stamp == RqStamp.rq || stamp == RqStamp.rq_b) return set_cls_ar_rq_b(bufs, sizes, bits)
    if (stamp == RqStamp.rqk) return set_cls_ar_rqk(bufs, sizes, bits)
    let bufs_x = fixed_array(g_rd.x_dev, add, g_rd.norms_dev, xq, xs, g_rd.xb_dev)
    let sizes_x = fixed_array(xbytes, xbytes, norms_bytes, dim * rows, (dim / 32l) * 4l * rows, xbytes)
    let bits_x = fixed_array(VHZ_X, aclass, 0u, VHZ_XQ, VHZ_XQ, VHZ_XB)
    if (stamp == RqStamp.rqx) return set_cls_ar_rqx(bufs_x, sizes_x, bits_x)
    return set_cls_ar_rqkx(bufs_x, sizes_x, bits_x)
}

def private ensure_ar_rq_stamp(stamp : RqStamp) : bool {
    if (stamp == RqStamp.rq || stamp == RqStamp.rq_b) return ensure_cls_ar_rq_b()
    if (stamp == RqStamp.rqx) return ensure_cls_ar_rqx()
    if (stamp == RqStamp.rqk) return ensure_cls_ar_rqk()
    return ensure_cls_ar_rqkx()
}

//! the stamp's dispatch: one workgroup on the one-row stamps, a workgroup a row on the rows stamp
def private enc_ar_rq_stamp(stamp : RqStamp; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : GkAddRmsArgs; rows : int64 = 1l) {
    if (stamp == RqStamp.rq || stamp == RqStamp.rq_b) {
        enc_cls_ar_rq_b(raw, h, s, pc, stamp == RqStamp.rq ? 1l : rows)
    } elif (stamp == RqStamp.rqx) {
        enc_cls_ar_rqx(raw, h, s, pc, 1l)
    } elif (stamp == RqStamp.rqk) {
        enc_cls_ar_rqk(raw, h, s, pc, 1l)
    } else {
        enc_cls_ar_rqkx(raw, h, s, pc, 1l)
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private rd_head_feed(L : RLayer) : tuple<fmt : int; storex : bool> => (fmt = L.recurrent ? L.fqkv : L.fq, storex = L.recurrent)

//! the feed of the head after layer `l`: the next layer's, or the classifier's - which stores the float row where the step lands the carry this step
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-spec-knob-gate")]
def private rd_next_feed(l : int64) : tuple<fmt : int; storex : bool>
    => l + 1l < g_rd.n_layers ? rd_head_feed(g_rd.layers[l + 1l]) : (fmt = g_rd.cls_fmt_marker, storex = g_rd.carry_live)

//! the rows form's fused add+rms+requant stamp writes Q8_0 blocks and no float row: it serves a head whose feed is that and nothing more
def private rd_rows_fuse(feed : tuple<fmt : int; storex : bool>) : bool => !kq_sb(feed.fmt) && !feed.storex

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private rd_ensure_fused_sets {
    if (g_rd.fused_sets_made) {
        return
    }
    let nl = g_rd.n_layers
    var used : bool[4]
    unsafe {
        let f0 = rd_head_feed(g_rd.layers[0])
        g_rd.rq_pro_stamp = rq_stamp(f0.fmt, f0.storex)
        used[int(g_rd.rq_pro_stamp)] = true
        for (l in range64(nl)) {
            var L & = g_rd.layers[l]
            L.rq_ffn_stamp = rq_stamp(L.f1, L.moe)   //! a bare MoE layer's f1 is the experts' feed format; a MoE site stores the row its router reads
            used[int(L.rq_ffn_stamp)] = true
            continue if (L.moe)   //! a MoE layer's next site is the combine, which carries its own norm and store - its quantizing form is `rd_ensure_comb_sets`'s
            let fn = rd_next_feed(l)
            L.rq_next_stamp = rq_stamp(fn.fmt, fn.storex)
            used[int(L.rq_next_stamp)] = true
        }
    }
    verify((!used[int(RqStamp.rq)] || ensure_cls_ar_rq_b()) && (!used[int(RqStamp.rqx)] || ensure_cls_ar_rqx())
        && (!used[int(RqStamp.rqk)] || ensure_cls_ar_rqk()) && (!used[int(RqStamp.rqkx)] || ensure_cls_ar_rqkx()),
        "vk decode: the fused add+rms+requant rails must engage on a live device")
    let dim = g_rd.dim
    g_rd.s_prologue_rq = set_ar_rq_stamp(g_rd.rq_pro_stamp, g_rd.x_dev, VHZ_X, g_rd.xq_dev, g_rd.xs_dev)   // add off: the aa slot binds x itself
    for (l in range64(nl)) {
        var L & = unsafe(g_rd.layers[l])
        L.s_addr_ffn_rq = set_ar_rq_stamp(L.rq_ffn_stamp, g_rd.xb2_dev, VHZ_XB2, g_rd.xq_dev, g_rd.xs_dev)
        L.wo_ar = rd_wo_ar_fits(L) && (vk_fuse_bisect_bits() & (FUSE_BX_WO_AR | FUSE_BX_POST_ATT_RQ)) == 0l && ensure_q8_gemv_ar_cls()
        if (L.wo_ar) {
            let po = arena_planes(L.fo, L.bo)
            let nb = g_rd.nb
            L.s_wo_ar = set_q8_gemv_ar_cls(fixed_array(po.wq, po.ws, g_rd.aq_dev, g_rd.as_dev, g_rd.xb2_dev, g_rd.x_dev, g_rd.norms_dev, g_rd.xq_dev, g_rd.xs_dev, g_rd.ar_cnt_dev),
                fixed_array(po.wqb, po.wsb, L.qd * nb, (L.qd / 32l) * 4l * nb, dim * 4l * nb, dim * 4l * nb, g_rd.norms_bytes, dim * nb, (dim / 32l) * 4l * nb, 16l),
                fixed_array(0u, 0u, VHZ_AQ, VHZ_AQ, VHZ_XB2, VHZ_X, 0u, VHZ_XQ, VHZ_XQ, VHZ_XB2))
        }
        if (!L.moe) {
            L.s_addr_next_rq = set_ar_rq_stamp(L.rq_next_stamp, g_rd.ffnout_dev, VHZ_FFO, g_rd.xq_dev, g_rd.xs_dev)
            //! a PLE layer joins whatever its next stamp is: its step quantizes the row as it is, for the gate's feed
            L.down_ar = rd_down_ar_fits(L) && (vk_fuse_bisect_bits() & (FUSE_BX_DOWN_AR | FUSE_BX_POST_FFN_RQ)) == 0l && ensure_q8_gemv_ar_cls()
            if (L.down_ar) {
                let p2 = arena_planes(L.f2, L.b2)
                let rows = g_rd.nb
                L.s_down_ar = set_q8_gemv_ar_cls(fixed_array(p2.wq, p2.ws, g_gpu.hq_dev, g_gpu.hs_dev, g_rd.ffnout_dev, g_rd.x_dev, g_rd.norms_dev, g_rd.xq_dev, g_rd.xs_dev, g_rd.ar_cnt_dev),
                    fixed_array(p2.wqb, p2.wsb, BATCH_HQ_BYTES, BATCH_HS_BYTES, dim * 4l * rows, dim * 4l * rows, g_rd.norms_bytes, dim * rows, (dim / 32l) * 4l * rows, 16l),
                    fixed_array(0u, 0u, VHZ_HQ, VHZ_HQ, VHZ_FFO, VHZ_X, 0u, VHZ_XQ, VHZ_XQ, VHZ_FFO))
            }
        }
    }
    rd_ensure_comb_sets()
    g_rd.fused_sets_made = true
    rd_announce_fuse_bisect()
}

//! PROBE SEAM: the routed layers whose one-row step takes the fused gate-up leaf
def rd_egu_layers_ : int64 {
    var n = 0l
    for (L in g_rd.layers) {
        n += L.egu ? 1l : 0l
    }
    return n
}

//! the fused sites' announce: every site fused, or the bits DASLLAMA_VK_FUSE_BISECT keeps split, each named as taken or inert here
def private rd_announce_fuse_bisect {
    let bx = vk_fuse_bisect_bits()
    if (bx == 0l) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: fused add+rms+requant on every decode site (DASLLAMA_VK_FUSE=0 pins the split dispatches, DASLLAMA_VK_FUSE_BISECT one form at a time)\n")
        return
    }
    var wo_elig = false
    var down_elig = false
    var gu_elig = false
    for (L in g_rd.layers) {
        wo_elig = wo_elig || rd_wo_ar_fits(L)
        down_elig = down_elig || rd_down_ar_fits(L)
        gu_elig = gu_elig || rd_gu_fits(L.f1, L.f3, L.f2)
    }
    let names <- [
        (bit = FUSE_BX_WO_AR, name = "the wo epilogue", live = wo_elig),
        (bit = FUSE_BX_DOWN_AR, name = "the down epilogue", live = down_elig),
        (bit = FUSE_BX_GU, name = "the fused gate-up", live = gu_elig),
        (bit = FUSE_BX_PROLOGUE_RQ, name = "the prologue requant stamp", live = true),
        (bit = FUSE_BX_POST_ATT_RQ, name = "the post-attention requant stamp", live = true),
        (bit = FUSE_BX_POST_FFN_RQ, name = "the post-FFN requant stamp", live = true),
        (bit = FUSE_BX_QKN_ROPE, name = "the fused qk-norm+rope", live = g_rd.qk_norm && !g_rd.q_gated)]
    var taken, inert : array<string>
    for (e in names) {
        continue if ((bx & e.bit) == 0l)
        if (e.live) {
            taken |> push("{e.name} ({e.bit})")
        } else {
            inert |> push("{e.name} ({e.bit})")
        }
    }
    let inert_part = empty(inert) ? "" : "; inert on this model: {join(inert, ", ")}"
    to_log(LOG_INFO, "dasLLAMA vulkan tier: DASLLAMA_VK_FUSE_BISECT={bx} keeps on the split dispatches: {join(taken, ", ")}{inert_part}\n")
    if (!empty(inert)) {
        to_log(LOG_WARNING, "dasLLAMA vulkan tier: DASLLAMA_VK_FUSE_BISECT names a form this model never fuses - that arm's A/B is a tie by construction\n")
    }
}

[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-tq4-basis")]
def private rd_attn_rqk(L : RLayer) : uint => da_rqk_pick(rd_kvtq4(), L.fo, L.hs)

//! A block codec's store of `rows` staged rows through set `s`: the token stamp, or under `window` the stamp that lands them
//! at consecutive positions from `pos0`. tq4's store also rotates `nqh` q heads a row in place (`qrow` a row's stride in the q
//! plane, `qstride` a head's); `nkh` is the K heads a row stores, 0 on a shared-KV layer.
[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-tq4-basis")]
def rd_enc_kv_store(raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; window : bool; kvd, hs, rows, nqh, nkh : int64; layerbase, pos0, qrow, qstride : uint;
                    ring : int64) {
    if ((rd_kvq8() || rd_kvnv4()) && nkh > 0l) {
        var pcs = KvQStoreArgs(kvd = uint(kvd), rows = uint(rows), layerbase = layerbase, pos0 = pos0, ring = uint(ring))
        let wgs = (kv_row_units(KVDtype.q8_0, kvd) * rows * 32l + int64(WG_X) - 1l) / int64(WG_X)   // a lane an element
        if (rd_kvnv4()) {
            if (window) {
                enc_kv_nv4_store_b_cls(raw, h, s, pcs, wgs)
            } else {
                enc_kv_nv4_store_cls(raw, h, s, pcs, wgs)
            }
        } elif (window) {
            enc_kv_q8_store_b_cls(raw, h, s, pcs, wgs)
        } else {
            enc_kv_q8_store_cls(raw, h, s, pcs, wgs)
        }
    } elif (rd_kvtq4() && nqh + nkh > 0l) {
        var pct = KvTqStoreArgs(kvd = uint(kvd), hs = uint(hs), layerbase = layerbase, pos0 = pos0, nqh = uint(nqh), nkh = uint(nkh),
            qrow = qrow, qstride = qstride, inv_sqrt_hs = 1.0 / sqrt(float(hs)), ring = uint(ring))
        if (window) {
            enc_kv_tq4_store_b_cls(raw, h, s, pct, rows * (nqh + 2l * nkh))
        } else {
            enc_kv_tq4_store_cls(raw, h, s, pct, rows * (nqh + 2l * nkh))
        }
    }
}

//! tq4's un-rotation of `rows` attention rows of `orow` elements through set `s`; a `qstride` past `hs` gates each head by its gate half after it
[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-tq4-basis")]
def rd_enc_tq4_unrot(raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; hs, rows : int64; orow, qrow, qstride : uint) {
    var pcu = KvTqUnrotArgs(hs = uint(hs), nh = uint(g_rd.n_heads), orow = orow, qrow = qrow, qstride = qstride, inv_sqrt_hs = 1.0 / sqrt(float(hs)))
    enc_kv_tq4_unrot_cls(raw, h, s, pcu, g_rd.n_heads * rows)
}

//! whether a layer's rows of one session attend on the flash tile's decode form: an f16 mirror, a head of 512 or 256, no
//! softcap and no sinks (the tile's decode stamps carry neither), KHR cooperative matrices, and the knob's word
//! (DASLLAMA_VK_ATTN_TILE; unset, a device whose prefill flash is the KHR arm)
def private rd_attn_tile_ok(L : RLayer) : bool {
    let knob = g_env_vulkan.vk_attn_tile
    if (knob == 0l || (knob < 0l && cm2_fa_on())) return false
    return rd_attn_tile_stamps(L)
}

//! the layer is of the tile's shape: an f16 mirror, a head of 512 or 256, no softcap and no sinks, KHR cooperative matrices
def private rd_attn_tile_shape(L : RLayer) : bool
    => rd_kv16() && !g_rd.has_sinks && L.attn_cap == 0.0 && khr_kq_tile_on() && (L.hs == 512l || L.hs == 256l)

//! the layer has the tile's decode stamps: its shape (`rd_attn_tile_shape`), and the stamp of its head built
def private rd_attn_tile_stamps(L : RLayer) : bool {
    if (!rd_attn_tile_shape(L)) return false
    return L.hs == 512l ? ensure_fa_khr_dec_h512_cls() : ensure_fa_khr_dec_h256_cls()
}

//! the decode tile knobs said once every layer is set (`vk_attn_knobs_say`)
def private rd_attn_knobs_say {
    var tile = 0l
    var far = 0l
    for (L in g_rd.layers) {
        continue if (L.recurrent || !rd_attn_tile_shape(L))
        tile++
        far += L.window == 0l ? 1l : 0l
    }
    vk_attn_knobs_say(g_env_vulkan, tile, far, cm2_fa_on())
}

//! whether a flat layer's one row past the wide position attends on the tile form (DASLLAMA_VK_ATTN_TILE_FAR): the row form reads
//! the K and V rows once a group of query heads, the tile once, and past the wide position the keys are many
[arch(at="../ARCHITECTURE_GPU_VULKAN_ATTN.md#decode-far-row")]
def private rd_attn_tile_far_ok(L : RLayer) : bool => g_env_vulkan.vk_attn_tile_far != 0l && L.window == 0l && rd_attn_tile_stamps(L)

let private RD_TILE_FAR_PIECES = 64l   //! the far row's key pieces a (K/V head, q tile), at most: the partials plane sizes to it

//! the tile form's key pieces over `groups` (kv head, q tile) workgroups a piece: two waves of the device, never past the
//! one-row form's pieces a head - the far row's own cap for `one` row - or the 64-key steps of a sliding layer's window
[arch(at="../ARCHITECTURE_GPU_VULKAN_ATTN.md#decode-far-row")]
def private rd_tile_pieces(L : RLayer; groups : int64; one : bool) : int64
    => fa_dec_pieces(2l * int64(g_gpu.attn_wave), groups, one ? RD_TILE_FAR_PIECES : max(g_rd.attn_nsplit, 1l), L.window)

//! `ncols` the GEMV leaves' columns and `nrow_bx` the N-row bisect bits (the one-row values at one row); `kv_only` the verify's head re-warm, its stamps under `pfx`
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-tq4-basis")]
def private rd_encode_attn_head(raw : VkCommandBuffer; var h : VkHaz; var L : RLayer; l : int64; fuse_qkr : bool; nlfin, nsplit, nrows : int64; ncols : uint; nrow_bx : int;
                                kv_only : bool = false; pfx : string = "a:"; tile_rows : bool = false) {
    let dim = g_rd.dim
    let qd = L.qd
    let kvd = L.kvd
    let one = nrows == 1l
    let nr = uint(nrows)
    let qrows = g_rd.q_gated ? 2l * qd : qd
    let qstride = uint(g_rd.q_gated ? 2l * L.hs : L.hs)
    let kvrow = uint(qd + 2l * kvd)   //! a row's stride in the projection plane, where the ungated q row sits in front of its k and v
    let q_plane_row = uint(g_rd.q_gated ? 2l * qd : qd + 2l * kvd)   //! a gated q's [q | gate] heads fill a plane of their own; an ungated q rides the projection row
    if (L.qkv_merged) {   //! q in kvd-row pieces, then k, then v: one dispatch writes the whole projection row
        let nreg = qd / kvd + (L.vfk ? 1l : 2l)
        var pcqkv = GemvArgs(n = uint(dim), d = uint(kvd), nreg = uint(nreg), ybase = 0u, ncols = ncols, ystride = kvrow)
        gemv_enc(L.fq, raw, h, L.s_qkv, pcqkv, nreg * kvd)
        rd_ts(raw, "{pfx}qkv")
    } elif (!kv_only) {
        rd_gemv(L.fq, raw, h, L.s_q, dim, qrows, ncols, q_plane_row)
        rd_ts(raw, "{pfx}q")
    }
    if (L.kv_shared || L.qkv_merged) {   //! a shared-KV layer projects Q only: the donor layer's rows already sit in the mirror
    } elif (L.kv_merged) {
        var pckv = GemvArgs(n = uint(dim), d = uint(kvd), nreg = 2u, ybase = uint(qd), ncols = ncols, ystride = kvrow)
        gemv_enc(L.fk, raw, h, L.s_kv, pckv, 2l * kvd)
        rd_ts(raw, "{pfx}kv")
    } else {
        var pck = GemvArgs(n = uint(dim), d = uint(kvd), nreg = 1u, ybase = uint(qd), ncols = ncols, ystride = kvrow)
        gemv_enc(L.fk, raw, h, L.s_k, pck, kvd)
        rd_ts(raw, "{pfx}kv")
        if (!L.vfk) {   //! a V-from-K layer has no v plane: the rope store takes V off the k row
            var pcv = GemvArgs(n = uint(dim), d = uint(kvd), nreg = 1u, ybase = uint(qd + kvd), ncols = ncols, ystride = kvrow)
            gemv_enc(L.fv, raw, h, L.s_v, pcv, kvd)
            rd_ts(raw, "{pfx}kv")   // the split v stamp folds into the kv slot
        }
    }
    if ((nrow_bx & (NROW_BX_ATTN | NROW_BX_ROPE)) == (NROW_BX_ATTN | NROW_BX_ROPE)) {
        rd_gemv(L.fo, raw, h, L.s_wo, qd, dim, ncols, uint(dim))
        rd_ts(raw, "{pfx}wo")
        return
    }
    let hs = L.hs
    let hsmax = g_rd.head_size   // nolint:LINT021 — the q/k norm rows sit at the widest class's stride; the row offset multiplies run 64-bit before the push-field narrow
    let mirbase = uint(one ? rd_mir_base(L) : L.mir_base)   //! the one-row command's region rides its push; an N-row step's rows carry theirs in TokMeta
    let nkh = L.kv_shared ? 0l : kvd / hs   //! the k-head groups also store the mirror row: none on a shared-KV layer
    let storebase = rd_kv_block_codec() ? 0u : mirbase
    let nqh = kv_only ? 0l : g_rd.n_heads
    if (fuse_qkr && (nrow_bx & NROW_BX_ROPE) == 0) {
        var pcf = GkQknRopeArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(hs), half = uint(L.rot / 2l),
            neox = g_rd.neox ? 1u : 0u, nh = uint(nqh), layerbase = storebase,
            qwoff = uint(nlfin + dim + l * 2l * hsmax), kwoff = uint(nlfin + dim + (l * 2l + 1l) * hsmax),
            eps = g_rd.eps, qstride = qstride, boff = rd_bias_off(L), hasb = g_rd.has_bias ? 1u : 0u, cbase = uint(L.cbase),
            vfk = L.vfk ? 1u : 0u, vnorm = L.vnorm ? 1u : 0u,
            rowwg = uint(nqh + nkh), kvrow = kvrow, qrow = q_plane_row, cosrow = uint(g_rd.cos_elems), ring = uint(L.ring))
        if (rd_kv16()) {
            enc_qkn_rope_f16_cls(raw, h, L.s_qkn_rope, pcf, (nqh + nkh) * nrows)
        } else {
            enc_qkn_rope_cls(raw, h, L.s_qkn_rope, pcf, (nqh + nkh) * nrows)
        }
        rd_ts(raw, "{pfx}qknrope")
    } elif ((nrow_bx & NROW_BX_ROPE) == 0) {
        if (g_rd.qk_norm) {
            var pcn = GkQkRmsArgs(hs = uint(hs), nh = uint(nqh), nkvh = uint(nkh),
                qstride = kvrow, kstride = kvrow, kbase = uint(qd),
                qwoff = uint(nlfin + dim + l * 2l * hsmax), kwoff = uint(nlfin + dim + (l * 2l + 1l) * hsmax),
                eps = g_rd.eps, qhs = uint(hs))
            enc_qk_rms_cls(raw, h, L.s_qkn, pcn, (nqh + nkh) * nrows)
            rd_ts(raw, "{pfx}qkn")
        }
        let qpairs = kv_only ? 0l : qd / 2l
        let npairs = qpairs + (L.kv_shared ? 0l : kvd / 2l)   // the k pairs also store the mirror row: none on a shared-KV layer
        //! the whole head rotates (`rot = hs`): a partial-rope class's table carries the (1, 0) pairs past its rotated width
        var pcr = gk_rope_kv_args(qd, kvd, hs, qpairs, npairs, g_rd.neox, g_rd.has_bias, hs, int64(rd_bias_off(L)), L.cbase,
            int64(nr), int64(kvrow), int64(q_plane_row), g_rd.cos_elems, int64(storebase), L.ring)
        let rwgs = (npairs * nrows + int64(WG_X) - 1l) / int64(WG_X)
        if (rd_kv16()) {
            enc_rope_kv_f16_cls(raw, h, L.s_rope, pcr, rwgs)
        } else {
            enc_rope_kv_cls(raw, h, L.s_rope, pcr, rwgs)
        }
        rd_ts(raw, "{pfx}rope")
    }
    if ((nrow_bx & NROW_BX_ROPE) == 0) {
        rd_enc_kv_store(raw, h, L.s_kv_store, false, kvd, hs, nrows, nqh, nkh, mirbase, 0u, q_plane_row, qstride, L.ring)
    }
    let qsa = L.qsa_slot >= 0l
    if (kv_only) {   //! the head's warm rows: their K/V rows and, on an indexer head, the keys those rows carry
        if (qsa) {
            rd_encode_qsa(raw, h, L, nrows, true)
        }
        return
    }
    if (qsa && (nrow_bx & NROW_BX_ATTN) == 0) {
        rd_encode_qsa(raw, h, L, nrows)
    }
    let rqk = rd_attn_rqk(L)
    let rowwgs = da_attn_row_wgs(g_rd.n_heads, L.kv_mul, nsplit)   //! a row's workgroups: the kernel's row index and the grid share it
    var pca = DaAttnArgs(kvd = uint(kvd), hs = uint(hs), kv_mul = uint(L.kv_mul),
        kbase = mirbase, vbase = mirbase, scale = g_rd.scale, qstride = qstride, gated = rd_attn_gated() ? 1u : 0u,
        window = uint(L.window), cap = L.attn_cap, nsplit = uint(nsplit), rqk = rqk, sinkoff = uint(l * g_rd.n_heads),
        rowwg = uint(rowwgs), qrow = q_plane_row, cntoff = uint(g_rd.attn_cnt_off), ring = uint(L.ring))
    if ((nrow_bx & NROW_BX_ATTN) == 0 && tile_rows) {   // the rows of one session: the tile's pieces, then the combine
        let groups = fa_dec_groups(kvd / hs, nrows, L.kv_mul)
        let pieces = rd_tile_pieces(L, groups, nrows == 1l)
        var pct = FaArgs(rows = nr, qd = uint(qd), kvd = uint(kvd), kv_mul = uint(L.kv_mul), kvbase = mirbase, scale = g_rd.scale,
            qstride = q_plane_row, qhs = qstride, window = uint(L.window), ring = uint(L.ring), vbase = mirbase, nsplit = uint(pieces))
        if (hs == 512l) {
            enc_fa_khr_dec_h512_cls(raw, h, L.s_attn_tile, pct, groups * pieces)
        } else {
            enc_fa_khr_dec_h256_cls(raw, h, L.s_attn_tile, pct, groups * pieces)
        }
        let rowgroups = da_attn_comb_wgs(g_rd.n_heads)
        pca.nsplit = da_attn_comb_pieces(pieces)
        pca.rowwg = uint(rowgroups)
        pca.comb = 1u
        da_attn_stamp_enc(g_rd.kv_dt, da_slab_of(g_rd.has_sinks, L.kv_mul), raw, h, L.s_attn, pca, rowgroups * nrows)
    } elif ((nrow_bx & NROW_BX_ATTN) == 0 && qsa) {
        pca.qsa_ratio = uint(g_rd.qsa_ratio)
        pca.qsa_lw = uint(g_rd.qsa_lw)
        da_attn_qsa_enc(g_rd.kv_dt, raw, h, L.s_attn, pca, rowwgs * nrows)
        if (rd_kvtq4()) {
            rd_enc_tq4_unrot(raw, h, L.s_unrot, hs, nrows, uint(qd), q_plane_row, qstride)
        }
    } elif ((nrow_bx & NROW_BX_ATTN) == 0) {
        da_attn_stamp_enc(g_rd.kv_dt, da_slab_of(g_rd.has_sinks, L.kv_mul), raw, h, L.s_attn, pca, rowwgs * nrows)
        if (rd_kvtq4()) {
            rd_enc_tq4_unrot(raw, h, L.s_unrot, hs, nrows, uint(qd), q_plane_row, qstride)
        }
    }
    rd_ts(raw, "{pfx}attn")
    if (rqk == DA_RQ_NONE) {   //! a head the fold cannot block (a K-quant wo plane under a head off 256): the separate requant
        rq_enc(raw, h, L.s_quant_at, L.fo, qd * nrows)
        rd_ts(raw, "{pfx}rq_a")
    }
    if (one && L.wo_ar) {
        var pcwa = GemvArArgs(n = uint(qd), d = uint(dim), wblk = uint(arena_local_blk(L.bo)), xblk = 0u, add_on = 1u,
            woff = uint(rd_norm_off(l, RD_NORM_FFN)), pwoff = uint(rd_norm_off(l, RD_NORM_POST_ATT)), pre_on = L.pre_post ? 1u : 0u,
            no_norm = 0u, eps = g_rd.eps, ascale = 1.0, abias_on = g_rd.has_obias ? 1u : 0u, aboff = uint(rd_norm_off(l, RD_NORM_OBIAS)))
        enc_q8_gemv_ar_cls(raw, h, L.s_wo_ar, pcwa, rd_ar_wgs(dim))
        rd_ts(raw, "{pfx}wo_ar")
        return
    }
    rd_gemv(L.fo, raw, h, L.s_wo, qd, dim, ncols, uint(dim))
    rd_ts(raw, "{pfx}wo")
}

//! the epilogue GEMV's workgroups: eight rows a 256-thread workgroup (four times the family's 64-thread rows)
def private rd_ar_wgs(rows : int64) : int64 => ar_epilogue_wgs(rows, g_gpu.rows_per_wg)

def private rd_gemv(fmt : int; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; n, d : int64; ncols, ystride : uint) {
    var pc = GemvArgs(n = uint(n), d = uint(d), nreg = 1u, ybase = 0u, ncols = ncols, ystride = ystride)
    gemv_enc(fmt, raw, h, s, pc, d)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def private rd_encode_dn_head(raw : VkCommandBuffer; var h : VkHaz; var L : RLayer; nrows : int64; ncols : uint; seq, roll : bool) {
    let dim = g_rd.dim
    let cd = g_rd.dn_cd
    let di = g_rd.dn_di
    let nvh = g_rd.dn_nvh
    let nr = uint(nrows)
    rd_gemv(L.fqkv, raw, h, L.s_dnqkv, dim, cd, ncols, uint(cd + di))
    rd_ts(raw, "d:qkv")
    var pcz = GemvArgs(n = uint(dim), d = uint(di), nreg = 1u, ybase = uint(cd), ncols = ncols, ystride = uint(cd + di))
    gemv_enc(L.fz, raw, h, L.s_dnz, pcz, di)
    rd_ts(raw, "d:z")
    if (g_rd.dn_ba_f32) {
        var pcb = GkRouterArgs(ne = uint(2l * nvh), dim = uint(dim), woff = uint(L.ba_off), obase = uint(DN_SM_BETA),
            ne_split = uint(nvh), obase_split = uint(vk_dn_sm_g()), ncols = nr)
        router_enc_cols(false, raw, h, L.s_dnba, pcb, 2l * nvh)
    } else {
        //! the row above sits in the qkv plane's feed form; a beta or alpha plane of the other activation class takes its own requant (no stamp: it bills to the ba role)
        if (kq_sb(L.fbeta) != kq_sb(L.fqkv)) {
            rq_enc(raw, h, L.s_quant_xb, L.fbeta, dim * nrows)
        }
        var pcb = GemvArgs(n = uint(dim), d = uint(nvh), nreg = 1u, ybase = uint(DN_SM_BETA), ncols = ncols, ystride = uint(nvh))
        gemv_enc(L.fbeta, raw, h, L.s_dnbeta, pcb, nvh)
        if (kq_sb(L.falpha) != kq_sb(L.fbeta)) {
            rq_enc(raw, h, L.s_quant_xb, L.falpha, dim * nrows)
        }
        var pcg = GemvArgs(n = uint(dim), d = uint(nvh), nreg = 1u, ybase = uint(vk_dn_sm_g()), ncols = ncols, ystride = uint(nvh))
        gemv_enc(L.falpha, raw, h, L.s_dnalpha, pcg, nvh)
    }
    rd_ts(raw, "d:ba")
    var pcd = dn_step_args(cd, g_rd.dn_kd, g_rd.dn_nkh, g_rd.dn_ds, g_rd.dn_dconv, g_rd.eps)
    pcd.out_f32 = kq_sb(L.fout) ? 1u : 0u
    pcd.beta_row_stride = uint(nvh)
    if (seq) {
        for (i in range64(nrows)) {
            pcd.row0 = uint(i)
            rd_enc_dn_step(raw, h, L, pcd, nvh)
            rd_ts(raw, "d:dn_seq")
            if (roll && !rd_row_ends_stream(i, nrows) && g_rd.roll_dev != 0ul) {
                rd_encode_roll_copy(raw, h, L, i)
                rd_ts(raw, "d:roll")
            }
        }
    } else {
        rd_enc_dn_step(raw, h, L, pcd, nvh * nrows)
        rd_ts(raw, "d:step")
    }
    if (kq_sb(L.fout)) {   // no stamp here - the requant bills to the out role
        rq_enc(raw, h, L.s_quant_dno, L.fout, di * nrows)
    }
    rd_gemv(L.fout, raw, h, L.s_dnout, di, dim, ncols, uint(dim))
    rd_ts(raw, "d:out")
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private rd_enc_dn_step(raw : VkCommandBuffer; var h : VkHaz; var L : RLayer; var pcd : DnStepArgs; wgs : int64) {
    if (g_rd.dn_state_f16) {
        if (g_rd.dn_zsig) {
            enc_dn_step_sig_st16_cls(raw, h, L.s_dnstep, pcd, wgs)
        } else {
            enc_dn_step_st16_cls(raw, h, L.s_dnstep, pcd, wgs)
        }
    } elif (g_rd.dn_zsig) {
        enc_dn_step_sig_cls(raw, h, L.s_dnstep, pcd, wgs)
    } else {
        enc_dn_step_cls(raw, h, L.s_dnstep, pcd, wgs)
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback")]
def private rd_encode_roll_copy(raw : VkCommandBuffer; var h : VkHaz; L : RLayer; i : int64) {
    let st & = unsafe(L.dn[rd_row_region(i)])
    let dst = rd_row_roll(i) * g_rd.roll_row_bytes + L.roll_off
    vhz_dep(raw, h, VHZ_DNST | VHZ_DNSM, 0u, true)
    cmd_copy_range(raw, st.state_dev, st.state_byte_off, g_rd.roll_dev, dst, st.slot_state_bytes)
    cmd_copy_range(raw, st.smalls_dev, st.hist_off * 4l, g_rd.roll_dev, dst + st.slot_state_bytes, 2l * st.ring_image_bytes)
}

//! the token command's fuse gates; a gated, partial-rope or v-normed model rides the fused qk-norm+rope pair whatever the fuse lever says - the split pair lacks those arms
def private rd_fuse_gates : tuple<fuse : bool; fuse_qkr : bool> {
    let fuse = vk_fuse_on()
    var need = false
    for (L in g_rd.layers) {
        need = need || (!L.recurrent && (L.rot != L.hs || L.vfk || L.vnorm))
    }
    return (fuse = fuse, fuse_qkr = g_rd.qk_norm && ((fuse && (vk_fuse_bisect_bits() & FUSE_BX_QKN_ROPE) == 0l) || g_rd.q_gated || need))
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private rd_ts(raw : VkCommandBuffer; name : string) {
    let n0 = g_pfq_n
    pfq_ts(raw)
    if (g_pfq_n != n0) {
        g_rdq_stamp_names |> push(name)
    } elif (g_pfq_on) {
        g_rdq_overflow = true
    }
}

def private rd_stamps_begin(raw : VkCommandBuffer) {
    pfq_begin(raw)
    g_rdq_stamp_names |> clear()
    g_rdq_overflow = false
    rd_ts(raw, "")
}

[cold_path]   // DASLLAMA_GPU_PROF reporting leg
def private rd_layer_census_words : string {
    var ndn = 0l
    var nmoe = 0l
    for (L in g_rd.layers) {
        ndn += L.recurrent ? 1l : 0l
        nmoe += L.moe ? 1l : 0l
    }
    return "attention layers {long_length(g_rd.layers) - ndn}, recurrent {ndn}, MoE {nmoe}"
}

//! a layer's three profile tables by stamp-name prefix: its head's, its dense triple's (a MoE layer's is its shared expert) and its tail's
[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private rd_head_pfx(L : RLayer) : string => L.recurrent ? "d:" : "a:"

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private rd_ffn_pfx(L : RLayer) : string => L.moe ? "m:sh_" : rd_head_pfx(L)

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private rd_tail_pfx(L : RLayer) : string => L.moe ? "m:" : rd_head_pfx(L)

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private rd_encode_ffn(raw : VkCommandBuffer; var h : VkHaz; var L : RLayer; l, nxt, nrows : int64; ncols : uint; nrow_bx : int) {
    let dim = g_rd.dim
    let hid = L.hid
    let pfx = rd_ffn_pfx(L)
    let act = L.gelu ? ACT_GELU : ACT_SILU
    let one = nrows == 1l
    let nr = uint(nrows)
    if (L.gate_up_fused && (nrow_bx & (NROW_BX_NCOL1 | NROW_BX_ACTRQ)) == 0) {
        if (one) {
            var pcgu = GuNArgs(n = uint(dim), d = uint(hid), gblk = uint(arena_local_blk(L.b1)), ublk = uint(arena_local_blk(L.b3)), act = act, ncols = 1u)
            enc_q8_gemv_gu_n1_cls(raw, h, L.s_gu, pcgu, hid / 32l)
        } else {
            var pcgu = GuNArgs(n = uint(dim), d = uint(hid), gblk = uint(arena_local_blk(L.b1)), ublk = uint(arena_local_blk(L.b3)), act = act, ncols = nr)
            q8_gemv_gu_n_enc(raw, h, L.s_gu_n, pcgu, hid / 32l)
        }
        rd_ts(raw, L.moe ? "m:sh_gu" : "{pfx}gu")
    } else {
        let merged = one && L.gu_merged
        if (merged) {
            var pc_gu_merged = GemvArgs(n = uint(dim), d = uint(hid), nreg = 2u, ybase = 0u, ncols = 1u, ystride = uint(hid))
            gemv_enc(L.f1, raw, h, L.s_gu_merged, pc_gu_merged, 2l * hid)
            rd_ts(raw, "{pfx}gu")
        } else {
            rd_gemv(L.f1, raw, h, L.s_gate, dim, hid, ncols, uint(hid))
            rd_ts(raw, "{pfx}gate")
            rd_gemv(L.f3, raw, h, L.s_up, dim, hid, ncols, uint(hid))
            rd_ts(raw, "{pfx}up")
        }
        if ((nrow_bx & NROW_BX_ACTRQ) == 0) {
            var pc_act = ActArgs(nelem = uint(hid) * nr, act = act, ubase = merged ? uint(hid) : 0u)
            actrq_enc(raw, h, merged ? L.s_actrq_merged : L.s_actrq, kq_sb(L.f2), pc_act, hid * nrows)
            rd_ts(raw, L.moe ? "m:sh_act" : "{pfx}actrq")
        }
    }
    if (one && L.down_ar) {   //! the post-FFN residual step rides the GEMV's last workgroup (a PLE layer's quantizes the row as it is, unscaled: the gate's feed)
        var pcda = GemvArArgs(n = uint(hid), d = uint(dim), wblk = uint(arena_local_blk(L.b2)), xblk = 0u, add_on = 1u,
            woff = uint(nxt), pwoff = uint(rd_norm_off(l, RD_NORM_POST_FFN)), pre_on = L.pre_post ? 1u : 0u,
            no_norm = L.ple ? 1u : 0u, eps = g_rd.eps, ascale = L.ple ? 1.0 : L.out_scale)
        enc_q8_gemv_ar_cls(raw, h, L.s_down_ar, pcda, rd_ar_wgs(dim))
        rd_ts(raw, "{pfx}down_ar")
        return
    }
    rd_gemv(L.f2, raw, h, L.s_down, hid, dim, ncols, uint(dim))
    rd_ts(raw, "{pfx}down")
}

//! The per-layer-embedding branch after the FFN residual, over `nrows` rows: gelu(gate . x) x side[l] -> proj -> ffnout (the next-norm step adds it under the ple post norm)
def private rd_encode_ple(raw : VkCommandBuffer; var h : VkHaz; var L : RLayer; l, nrows : int64; ncols : uint) {
    let dim = g_rd.dim
    let ple = g_rd.ple
    let all = g_rd.n_layers * ple
    let nr = uint(nrows)
    if (L.bpg < 0l) {   //! the f32 rows read the stream as it is
        var pcg = gk_ple_gate_args(ple, dim, l, nr)
        router_enc_cols(false, raw, h, L.s_ple_gate, pcg, ple)
    } else {
        if (!L.ple_fused) {   //! unfused: the gate's feed still wants its own quants of the rows
            rq_enc(raw, h, L.s_ple_x, kq_sb(L.fpg), 0l, dim * nrows)
            rd_ts(raw, "p:rq_x")
        }
        rd_gemv(L.fpg, raw, h, L.s_ple_gate, dim, ple, ncols, uint(ple))
    }
    rd_ts(raw, "p:gate")
    if (L.ple_fused) {
        var pcf = gk_ple_fused_args(ple, dim, arena_local_blk(L.bpp), l, all, nr)
        pleact_enc_cols(raw, h, L.s_ple_pa, pcf, rd_ar_wgs(dim))
        rd_ts(raw, "p:actproj")
        return
    }
    if (L.bpp < 0l) {
        var pcf = gk_ple_act_f32_args(ple, l, all, nr)
        enc_ple_act_f32_cls(raw, h, L.s_ple_act, pcf, (ple * nrows + 255l) / 256l)
        rd_ts(raw, "p:act")
        var pcp = gk_ple_proj_args(ple, dim, l, nr)
        router_enc_cols(false, raw, h, L.s_ple_proj, pcp, dim)
    } else {
        var pca = gk_ple_act_args(ple, l, all, nr)
        actrq_enc(raw, h, L.s_ple_act, kq_sb(L.fpp), pca, ple * nrows)
        rd_ts(raw, "p:act")
        rd_gemv(L.fpp, raw, h, L.s_ple_proj, ple, dim, ncols, uint(dim))
    }
    rd_ts(raw, "p:proj")
}

//! layer l's gemma-4 routed feed as a residual step with no partner: x under the routed branch's pre norm, the decode's and the
//! window's
def rd_g4_pre2_args(l : int64) : GkAddRmsArgs
    => GkAddRmsArgs(dim = uint(g_rd.dim), add_on = 0u, woff = uint(rd_norm_off(l, RD_NORM_PRE_FFN2)), eps = g_rd.eps, ascale = 1.0)

//! the gemma-4 routed feed: x under the routed branch's pre norm into xb, or (`fused`) straight into the experts' Q8 image
[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#vk-gemma4-moe-block")]
def private rd_encode_g4_pre2(raw : VkCommandBuffer; var h : VkHaz; var L : RLayer; l, nrows : int64; fused : bool) {
    var pcn = rd_g4_pre2_args(l)
    if (fused) {
        enc_ar_rq_stamp(L.pre2_stamp, raw, h, L.s_pre2_rq, pcn)
        rd_ts(raw, "m:pre2_rq")
    } else {
        enc_cls_ar(raw, h, L.s_addr_ffn, pcn, nrows)
        rd_ts(raw, "m:pre2")
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token")]
def private rd_encode_moe(raw : VkCommandBuffer; var h : VkHaz; var L : RLayer; l, nrows : int64) {
    let dim = g_rd.dim
    let nfe = g_rd.nfe
    let k = g_rd.k
    let one = nrows == 1l
    let nr = uint(nrows)
    if (L.moe_g4) {   //! the dense triple's requant took the FFN-normed row already
        rd_encode_g4_pre2(raw, h, L, l, nrows, one && L.pre2_fused)
    }
    if (L.xe_own && !(one && L.pre2_fused)) {
        rq_enc(raw, h, L.s_quant_xe, L.fe1, dim * nrows)
        rd_ts(raw, "m:rq_e")
    }
    if (L.moe_g4 && !L.rtn_fused) {   //! the router's input: a weightless rms of x under the router scale over sqrt(dim), into xb
        var pcn = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = uint(rd_norm_off(l, RD_NORM_ROUTER)), eps = g_rd.eps, ascale = 1.0)
        enc_cls_ar(raw, h, L.s_addr_ffn, pcn, nrows)
        rd_ts(raw, "m:rtn")
    }
    var pcr = GkRouterArgs(ne = uint(g_rd.ner), dim = uint(dim), woff = uint(L.router_slot * g_rd.ner * dim), obase = 0u,
        norm_on = L.rtn_fused ? 1u : 0u, nwoff = uint(rd_norm_off(l, RD_NORM_ROUTER)), eps = g_rd.eps, ncols = nr)
    router_half_enc_cols(raw, h, L.s_router, pcr, g_rd.ner)
    rd_ts(raw, "m:router")
    var pct = gk_topk_routing(g_rd.ne, k, g_rd.norm_topk, g_rd.wscale, g_rd.ner, g_rd.router_bias, uint(L.router_slot * g_rd.ne),
        L.moe_g4 ? uint(L.router_slot * g_rd.ne) : GK_NO_DSCALE)
    pct.base1 = uint(arena_local_blk(L.be1)); pct.stride1 = uint(nfe * dim / kq_unit(L.fe1))
    pct.base3 = uint(arena_local_blk(L.be3)); pct.stride3 = uint(nfe * dim / kq_unit(L.fe3))
    pct.base2 = uint(arena_local_blk(L.be2)); pct.stride2 = uint(nfe * dim / kq_unit(L.fe2))
    pct.xnb2 = uint(nfe / kq_unit(L.fe2)); pct.xnb1 = uint(dim / kq_unit(L.fe1))
    if (one) {
        topk_n_enc(g_rd.ne, raw, h, L.s_topk, pct, 1l)
    } else {
        topk_n_enc(g_rd.ne, raw, h, L.s_topk_n, pct, nrows)
    }
    rd_ts(raw, "m:topk")
    if (g_rd.pick_log_dev != 0ul) {
        vhz_dep(raw, h, VHZ_MRT, 0u, true)
        cmd_copy_range(raw, g_rd.moe_eidx_dev, 0l, g_rd.pick_log_dev, L.router_slot * MAX_ROUTED_SLOTS * 4l, nrows * k * 4l)
    }
    var pcg = GemvArgs(n = uint(dim), d = uint(nfe), nreg = uint(k) * nr, ybase = 0u)
    if (one && L.egu) {   //! a workgroup an activated Q8_0 block of the hidden rows
        pcg.lanes_per_row = gemv_lanes_per_row(L.fe1, dim)
        pcg.act = act_code(g_rd.act_oai, g_rd.is_gelu)
        pcg.bias_on = g_rd.exps_bias ? 1u : 0u
        pcg.gboff = uint(L.router_slot * g_rd.ne * nfe)
        gemv_shell_enc(L.fe1, GEMV_SHELL_GU, raw, h, L.s_egu, pcg, k * nfe / Q8_BLOCK_ELEMS)
        rd_ts(raw, "m:e_gu")
    } else {
        gemv_enc(L.fe1, raw, h, L.s_egate, pcg, k * nfe * nrows)
        rd_ts(raw, "m:e_gate")
        gemv_enc(L.fe3, raw, h, L.s_eup, pcg, k * nfe * nrows)
        rd_ts(raw, "m:e_up")
        let dkq = kq_sb(L.fe2) && !L.egu   // a layer whose one-row step fuses gate and up feeds its down stack Q8_0 blocks at every row count
        let slot_elems = k * nfe * nrows
        var pca = ActArgs(nelem = uint(slot_elems), act = act_code(g_rd.act_oai, g_rd.is_gelu), nblk = uint(slot_elems / kq_unit(dkq)),
            bias_on = g_rd.exps_bias ? 1u : 0u, gboff = uint(L.router_slot * g_rd.ne * nfe), brow = uint(nfe))
        if (g_rd.exps_bias) {
            verify(!dkq, "vk decode: biased expert stacks feed a Q8_K down plane - the biased act has no Q8_K twin")
            enc_q8_actrq_b_cls(raw, h, L.s_eact, pca, rq_wgs(dkq, slot_elems))
        } else {
            actrq_enc(raw, h, L.s_eact, dkq, pca, slot_elems)
        }
        rd_ts(raw, "m:e_act")
    }
    var pcd = GemvArgs(n = uint(nfe), d = uint(dim), nreg = uint(k) * nr, ybase = 0u)
    if (L.edown_sum) {   //! each row's k slots folded under their weights into the row's own output row, the one-row command's sum
        pcd.ncols = nr
        gemv_shell_enc(L.fe2, GEMV_SHELL_SUM, raw, h, L.s_edown_sum, pcd, gemv_wgs(dim * nrows, 0u))
        rd_ts(raw, "m:e_down_sum")
    } elif (L.egu && kq_sb(L.fe2)) {   // the Q8_0 hidden rows of either act under a superblock down stack: the XB stamp, a scale a block, so a row reads the same at any row count
        pcd.lanes_per_row = gemv_lanes_per_row(L.fe2, nfe)
        gemv_shell_enc(L.fe2, GEMV_SHELL_XB, raw, h, L.s_edown, pcd, gemv_wgs(k * dim * nrows, pcd.lanes_per_row))
        rd_ts(raw, "m:e_down")
    } else {
        pcd.rmajor = k * nrows >= RD_RMAJOR_REGIONS && vk_b32_rmajor() ? 1u : 0u
        gemv_enc(L.fe2, raw, h, L.s_edown, pcd, k * dim * nrows)
        rd_ts(raw, "m:e_down")
    }
}

//! PROBE SEAM: the picks routed slot `slot`'s block wrote in the last command that ran it - its last prompt window under `window` -
//! `k` a row over its first `rows` rows, appended to `picks`; false where the load was not asked for the log (`set_vk_pick_log_`)
//! or the slot or the rows are past it
[arch(at="../ARCHITECTURE_ENGINE_MECHANISMS.md#moe-pick-tape")]
def vk_rdec_pick_log_(slot, rows : int64; window : bool; var picks : array<int64>) : bool {
    rd_chain_settle()
    return false if (g_rd == null || !g_rd.ready || slot < 0l || slot >= g_rd.n_moe || rows <= 0l)
    let log = window ? g_rd.pf_pick_log : g_rd.pick_log_dev
    let slot_words = window ? g_rd.pf_np * g_rd.k : MAX_ROUTED_SLOTS
    let words = rows * g_rd.k
    return false if (log == 0ul || words > slot_words)
    var stage = make_host_buf(words * 4l, false, [cached = true])
    var landed : array<uint>
    landed |> resize(words)
    readback_range(log, VHZ_MRT, slot * slot_words * 4l, stage, unsafe(addr<float?>(landed[0])), words * 4l)
    destroy_host_buf(stage)
    picks |> reserve(long_length(picks) + words)
    for (w in landed) {
        picks |> push(int64(w))
    }
    delete landed
    return true
}

//! the gemma-4 step's args (`GkMoeCombG4`): the k slots off the slot map, both branches normed, their sum normed, the step scaled,
//! the next norm at `woff`; `presummed` where the down GEMV folded the k rows; a host layer's sum is one slot of weight one
def rd_g4_comb_args(L : RLayer; l, woff : int64; presummed : bool) : GkMoeCombArgs
    => GkMoeCombArgs(n = uint(g_rd.dim), k = L.experts_host ? 1u : uint(g_rd.k), eps = g_rd.eps, ascale = L.out_scale, presummed = presummed ? 1u : 0u,
        rpost_off = uint(rd_norm_off(l, RD_NORM_POST_FFN2)), dpost_off = uint(rd_norm_off(l, RD_NORM_POST_FFN1)),
        spost_off = uint(rd_norm_off(l, RD_NORM_POST_FFN)), nwoff = uint(woff))

//! The residual step's push block over a MoE layer's combine: the shared row at its gate when the layer has
//! one, the k routed rows through the slot map, then the norm at `woff`.
def rd_ar_comb_args(L : RLayer; woff : int64) : GkAddRmsArgs {
    if (L.experts_host) {   // the host's sum lands as one row of weight one, the expert bias already in it
        return GkAddRmsArgs(dim = uint(g_rd.dim), add_on = has_dense_triple(L) ? 1u : 0u, woff = uint(woff), eps = g_rd.eps, ascale = 1.0,
            slots = 1u, lstride = uint(g_rd.ner), gated = g_rd.sh_gated ? 1u : 0u, dbias_on = 0u, dboff = uint(L.router_slot * g_rd.ne * g_rd.dim))
    }
    return GkAddRmsArgs(dim = uint(g_rd.dim), add_on = has_dense_triple(L) ? 1u : 0u, woff = uint(woff), eps = g_rd.eps, ascale = 1.0,
        slots = uint(g_rd.k), lstride = uint(g_rd.ner), gated = g_rd.sh_gated ? 1u : 0u,
        dbias_on = g_rd.exps_bias ? 1u : 0u, dboff = uint(L.router_slot * g_rd.ne * g_rd.dim))
}

//! layer `l`'s output rows - `nrows` rows of the residual plane - into the capture block ([slot][nb][dim]) where the block
//! drafter captures the layer: a copy inside the recorded command, read off the mapped block once the command lands
def private rd_cap(raw : VkCommandBuffer; var h : VkHaz; l, nrows : int64) {
    return if (!rdec_caps_layer(g_rd.cap_slots, l))
    vhz_dep(raw, h, VHZ_X, 0u, true)
    cmd_copy_range(raw, g_rd.x_dev, 0l, g_rd.cap_host.buf, g_rd.cap_slots[l] * g_rd.nb * g_rd.dim * 4l, nrows * g_rd.dim * 4l)
}

//! `rd_cap` on the hyper-connection chain: the layer's output rows are the streams' mean of the wide residual, taken into the
//! attention block's output plane (dead past its scatter) and copied from there
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-hc-capture")]
def private rd_hc_cap(raw : VkCommandBuffer; var h : VkHaz; l, nrows : int64) {
    return if (!rdec_caps_layer(g_rd.cap_slots, l))
    let dim = g_rd.dim
    var pcm = GkHcMixArgs(dim = uint(dim), hc = uint(g_rd.hc_n), rows = uint(nrows))
    enc_hc_stream_mean_cls(raw, h, g_rd.s_hc_cap, pcm, (nrows * dim + 255l) / 256l)
    vhz_dep(raw, h, VHZ_XB2, 0u, true)
    cmd_copy_range(raw, g_rd.xb2_dev, 0l, g_rd.cap_host.buf, g_rd.cap_slots[l] * g_rd.nb * dim * 4l, nrows * dim * 4l)
}

//! a prefill call's `npos` rows fit the window chain's capture block, grown to them where the block drafter captures layers
def rd_cap_win_room(npos : int64) {
    return if (g_rd.cap_n <= 0l || npos <= g_rd.cap_win_rows)
    if (g_rd.cap_win_host.buf != 0ul) {
        destroy_host_buf(g_rd.cap_win_host)
    }
    g_rd.cap_win_host = make_host_buf(g_rd.cap_n * npos * g_rd.dim * 4l, false, [cached = true])
    g_rd.cap_win_rows = npos
}

//! the window chain's rows of layer `l` - `wlen` rows of `pf_x` from the call's row `w0` - into the window capture block
def rd_cap_window(raw : VkCommandBuffer; var h : VkHaz; l, w0, wlen : int64) {
    return if (!rdec_caps_layer(g_rd.cap_slots, l))
    vhz_dep(raw, h, VHZ_X, 0u, true)
    cmd_copy_range(raw, g_rd.pf_x, 0l, g_rd.cap_win_host.buf, (g_rd.cap_slots[l] * g_rd.cap_win_rows + w0) * g_rd.dim * 4l, wlen * g_rd.dim * 4l)
}

//! every recorded token, row, verify, head and chain command forgotten: the next use re-records it
def private rd_recorded_forget {
    rd_invalidate_token()
    g_rd.vj_sig |> clear()
    fill(g_rd.sel_recorded, false)
    fill(g_rd.ch_pro_recorded, false)
    fill(g_rd.ch_xlog_recorded, false)
    fill(g_rd.v_seg_recorded, false)
    for (a in g_rd.xlog_recorded) {
        fill(a, false)
    }
}

def private rd_caps_free {
    if (g_rd.cap_host.buf != 0ul) {
        destroy_host_buf(g_rd.cap_host)
        g_rd.cap_host = HostBuf()
    }
    if (g_rd.cap_win_host.buf != 0ul) {
        destroy_host_buf(g_rd.cap_win_host)
        g_rd.cap_win_host = HostBuf()
    }
    g_rd.cap_win_rows = 0l
    g_rd.cap_n = 0l
    g_rd.cap_slots |> clear()
}

//! `layers`: the trunk layers whose output rows every token, verify and prefill command captures from here on (empty = none);
//! a layer whose routed experts serve on the host is captured past its resume; false where a layer is off the trunk (`RdecBlockCapsArmFn`)
[cold_path]
def vk_rdec_block_caps_arm(layers : array<int64>) : bool {
    rd_chain_settle()
    return false if (g_rd == null || !g_rd.ready)
    rd_caps_free()
    rd_recorded_forget()
    return true if (empty(layers))
    if (!rdec_caps_slots(layers, g_rd.n_layers, g_rd.cap_slots)) {
        rdec_caps_decline_say("vulkan", long_length(layers), "a capture layer is off the trunk")
        return false
    }
    g_rd.cap_host = make_host_buf(long_length(layers) * g_rd.nb * g_rd.dim * 4l, false, [cached = true])
    g_rd.cap_n = long_length(layers)
    return true
}

//! The capture rows `row0 .. row0 + n - 1` of the last token or verify command (`window` false: its rows) or prefill call
//! (`window` true: the call's rows, the segments back to back) into `img`, [row][slot][dim] (`RdecBlockCapsRowsFn`)
def vk_rdec_block_caps_rows(window : bool; row0, n : int64; var img : array<float>) {
    rd_chain_settle()
    assert(g_rd != null && g_rd.cap_n > 0l, "vk_rdec_block_caps_rows on a driver with no capture armed")
    let stride = window ? g_rd.cap_win_rows : g_rd.nb
    let host = window ? g_rd.cap_win_host.mapped : g_rd.cap_host.mapped
    let dim = g_rd.dim
    assert(row0 >= 0l && row0 + n <= stride && long_length(img) >= n * g_rd.cap_n * dim, "vk_rdec_block_caps_rows: the rows are past the captured rows, or the image is short of them")
    rdec_caps_unpack(host, stride, g_rd.cap_n, dim, row0, n, img)
}

//! every form stamps its dispatches into the recorder's working list; the caller moves it into the form's own slot
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]   // recording leg (also the rerecord A/B probe) — not the steady-state token path
def private rd_encode_token(var first_seg_raw : VkCommandBuffer; nrows, nsplit : int64; verify : bool = false; split_seg_base : int64 = -1l; seq : bool = false) {
    let dim = g_rd.dim
    let nlfin = rd_norm_final()   // rms_final offset in the norms buffer
    let one = nrows == 1l
    let nr = uint(nrows)
    let nrow_bx = (one || verify) ? 0 : g_rd_nrow_bisect   // the bisect knob reaches the N-row command alone
    let ncols = (nrow_bx & NROW_BX_NCOL1) != 0 ? 1u : nr
    var raw : VkCommandBuffer = first_seg_raw
    var seg = 0l
    unsafe {
        var h = cmd_open(raw, true, one && !verify)   //! the one-row command: a chained step submits it again while the running step still holds it
        rd_stamps_begin(raw)
        if (!seq && rd_emb_on()) {   //! each row off its token id, or the host's staged row in place: no gathered row crosses the bus ahead of the command
            rd_emb_enc(raw, h, g_rd.s_tok_emb, nrows, g_rd.emb_scale)
        } else {
            vhz_dep(raw, h, 0u, VHZ_X, true)
            cmd_copy_whole(raw, g_rd.x_host.buf, g_rd.x_dev, dim * 4l * nrows)
        }
        vhz_dep(raw, h, 0u, VHZ_COS, true)
        cmd_copy_whole(raw, g_rd.cos_host.buf, g_rd.cos_dev, g_rd.cos_elems * 4l * nrows)
        if (g_rd.ple > 0l && (!verify || rd_emb_on()) && !seq && g_rd.ple_tok_on) {   //! each row's side row off the table at its token id (the cos plane's hazard bit, as the copy's)
            emb_cls_enc(g_rd.ple_tbl_fmt, raw, h, g_rd.s_tok_ple, nrows, g_rd.n_layers * g_rd.ple, arena_local_blk(g_rd.ple_tbl_blk), sqrt(float(g_rd.ple)))
        } elif (g_rd.ple > 0l) {   //! the side-input rows ride the cos plane's hazard bit: written here, read by the act step
            cmd_copy_whole(raw, g_rd.ple_host.buf, g_rd.ple_dev, g_rd.n_layers * g_rd.ple * 4l * nrows)
        }
        rd_ts(raw, "p:upload")
        if (g_rd.ple > 0l && g_rd.ple_gpu) {   //! the pre-step's finish: the projection of the embedded rows, normed a slice at a time and averaged into the gathered rows
            ple_proj_enc(raw, h, g_rd.s_tok_pleproj, nr)
            rd_ts(raw, "t:pleproj")
            var pcf = GkPleFinArgs(ple = uint(g_rd.ple), eps = g_rd.eps)
            enc_ple_finish_cls(raw, h, g_rd.s_tok_ple_ar, pcf, g_rd.n_layers * nrows)
            rd_ts(raw, "t:plefin")
        }
        let (fuse, fuse_qkr) = rd_fuse_gates()
        if (one && fuse) {
            rd_ensure_fused_sets()
        }
        var pc_pro = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = 0u, eps = g_rd.eps, ascale = 1.0)
        //! the rows form fuses a site wherever its feed is Q8_0 (the `rq_b` stamp, a row a workgroup); the one-row form fuses under the lever and its bisect
        let bx = vk_fuse_bisect_bits()
        let f0 = rd_head_feed(g_rd.layers[0])
        let pro_fused = one ? fuse && (bx & FUSE_BX_PROLOGUE_RQ) == 0l : rd_rows_fuse(f0)
        let att_fused = one && fuse && (bx & FUSE_BX_POST_ATT_RQ) == 0l
        let next_fused = one && fuse && (bx & FUSE_BX_POST_FFN_RQ) == 0l
        if (pro_fused) {   // rms_att[0](x) -> xq/xs (and xb where layer 0's head reads it)
            if (one) {
                enc_ar_rq_stamp(g_rd.rq_pro_stamp, raw, h, g_rd.s_prologue_rq, pc_pro)
            } else {
                enc_ar_rq_stamp(RqStamp.rq_b, raw, h, g_rd.s_prologue_rq_b, pc_pro, nrows)
            }
        } else {
            enc_cls_ar(raw, h, g_rd.s_prologue, pc_pro, nrows)   // xb = rms_att[0](x)
        }
        rd_ts(raw, "p:prologue")
        //! the head's feed is quantized already: the fused prologue, a fused next site, or a MoE layer's quantizing combine (which leaves no float row to requant)
        var xq_ready = pro_fused
        for (l in range64(g_rd.n_layers)) {
            var L & = g_rd.layers[l]
            let hpfx = rd_head_pfx(L)
            let tpfx = rd_tail_pfx(L)
            if (!xq_ready) {
                rq_enc(raw, h, L.s_quant_xb, L.recurrent ? L.fqkv : L.fq, dim * nrows)
                rd_ts(raw, "{hpfx}rq_x")
            }
            if (L.recurrent) {
                rd_encode_dn_head(raw, h, L, nrows, ncols, verify || seq, verify)
            } else {
                let far_row = one && !verify && !seq && L.attn_tile_far && nsplit == rd_wide_pieces() && nsplit > rd_split_pieces()   // the wide twin's record
                rd_encode_attn_head(raw, h, L, l, fuse_qkr, nlfin, rd_layer_pieces(L, nsplit, nrows), nrows, ncols, nrow_bx, false, "a:", ((verify || seq) && nsplit > 1l && L.attn_tile) || far_row)   // the tile form past the unsplit position: under it the rows' spans are a few steps and the unsplit pass is the faster
            }
            var pc8 = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = uint(rd_norm_off(l, RD_NORM_FFN)), eps = g_rd.eps, ascale = 1.0,
                pre_on = L.pre_post ? 1u : 0u, pwoff = uint(rd_norm_off(l, RD_NORM_POST_ATT)),
                abias_on = g_rd.has_obias ? 1u : 0u, aboff = uint(rd_norm_off(l, RD_NORM_OBIAS)))
            let ffn_fused = one ? att_fused : (!kq_sb(L.f1) && !L.moe)   //! the rows form: the shared expert's feed, or on a bare routed block the experts' own (their format is the layer's f1)
            if (ffn_fused) {
                if (!(one && L.wo_ar)) {   //! else the wo GEMV's epilogue took the step
                    if (one) {
                        enc_ar_rq_stamp(L.rq_ffn_stamp, raw, h, L.s_addr_ffn_rq, pc8)
                    } else {
                        enc_ar_rq_stamp(RqStamp.rq_b, raw, h, L.s_addr_ffn_rq_b, pc8, nrows)
                    }
                    rd_ts(raw, "{tpfx}arrq_f")
                }
            } else {
                enc_cls_ar(raw, h, L.s_addr_ffn, pc8, nrows)
                rd_ts(raw, "{tpfx}ar1")
                rq_enc(raw, h, L.s_quant_xb2, L.f1, dim * nrows)
                rd_ts(raw, "{tpfx}rq_f")
            }
            let nxt = l + 1l < g_rd.n_layers ? rd_norm_off(l + 1l, RD_NORM_ATT) : nlfin   //! rms_att[l+1] | final
            let fn = rd_next_feed(l)
            if (has_dense_triple(L)) {
                rd_encode_ffn(raw, h, L, l, nxt, nrows, ncols, nrow_bx)
            }
            if (L.moe && L.experts_host) {
                verify(split_seg_base >= 0l, "vk decode: a host layer takes the split command alone")
                rd_encode_host_cut(raw, h, L, l, nrows, "m:router")
                seg++
                var next = verify ? g_rd.v_seg[split_seg_base + seg] : (one ? g_rd.cmd_seg[split_seg_base + seg] : g_rd.n_seg[split_seg_base + seg])
                rd_host_resume(raw, next, h, l, nrows)
                if (L.moe_g4) {   //! the host's sum is the one routed row of weight one: the gemma-4 step over the set its class built
                    var pcg = rd_g4_comb_args(L, l, nxt, false)
                    enc_cls_ar_comb_g4(raw, h, L.s_addr_next, pcg, nrows)
                } else {
                    var pc14h = rd_ar_comb_args(L, nxt)
                    enc_cls_ar_comb(raw, h, L.s_addr_next, pc14h, nrows)
                }
                rd_ts(raw, "m:ar2")
                rd_cap(raw, h, l, nrows)
                xq_ready = false
                continue
            }
            if (L.moe) {
                rd_encode_moe(raw, h, L, l, nrows)
            }
            if (L.ple) {
                // the FFN residual first (no scale, the normed output unused); the branch leaves its projection in ffnout for the step below
                var pc14a = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = uint(nxt), eps = g_rd.eps, ascale = 1.0,
                    pre_on = L.pre_post ? 1u : 0u, pwoff = uint(rd_norm_off(l, RD_NORM_POST_FFN)))
                if (one && L.down_ar) {   //! the down GEMV's epilogue took the step
                } elif (L.ple_fused) {   //! the step quantizes the rows it writes, as they are: the gate's feed
                    pc14a.no_norm = 1u
                    if (one) {
                        enc_ar_rq_stamp(RqStamp.rq, raw, h, L.s_ple_ar_rq, pc14a)
                    } else {
                        enc_ar_rq_stamp(RqStamp.rq_b, raw, h, L.s_ple_ar_rq_n, pc14a, nrows)
                    }
                    rd_ts(raw, "{tpfx}ar2a_rq")
                } else {
                    enc_cls_ar(raw, h, L.s_addr_next, pc14a, nrows)
                    rd_ts(raw, "{tpfx}ar2a")
                }
                rd_encode_ple(raw, h, L, l, nrows, ncols)
            }
            var pc14 = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = uint(nxt), eps = g_rd.eps, ascale = L.out_scale,
                pre_on = (L.pre_post || L.ple) ? 1u : 0u, pwoff = uint(rd_norm_off(l, L.ple ? RD_NORM_PLE_POST : RD_NORM_POST_FFN)))
            if (L.moe_g4) {
                //! the summing down GEMV folded each row's k slots, on the one-row command and the rows alike
                var pcg = rd_g4_comb_args(L, l, nxt, L.edown_sum)
                if (L.comb_rq) {   //! the next head's Q8_0 feed quantized here
                    enc_cls_ar_comb_g4_rq(raw, h, L.s_comb_rq, pcg, nrows)
                } else {
                    enc_cls_ar_comb_g4(raw, h, L.s_addr_next, pcg, nrows)
                }
                rd_ts(raw, "m:ar2")
                rd_cap(raw, h, l, nrows)
                xq_ready = L.comb_rq
                continue
            }
            if (L.moe) {
                var pc14c = rd_ar_comb_args(L, nxt)
                if (L.comb_rq) {   //! the next head's Q8_0 feed quantized here
                    enc_cls_ar_comb_rq(raw, h, L.s_comb_rq, pc14c, nrows)
                } else {
                    enc_cls_ar_comb(raw, h, L.s_addr_next, pc14c, nrows)
                }
                rd_ts(raw, "m:ar2")
                rd_cap(raw, h, l, nrows)
                xq_ready = L.comb_rq
                continue
            }
            let nxt_fused = one ? next_fused : rd_rows_fuse(fn)
            if (nxt_fused) {
                if (!(one && L.down_ar) || L.ple) {   //! a PLE layer's down epilogue took the FFN step; this is the branch's
                    if (one) {
                        enc_ar_rq_stamp(L.rq_next_stamp, raw, h, L.s_addr_next_rq, pc14)
                    } else {
                        enc_ar_rq_stamp(RqStamp.rq_b, raw, h, L.s_addr_next_rq_b, pc14, nrows)
                    }
                    rd_ts(raw, "{tpfx}arrq_n")
                }
            } else {
                enc_cls_ar(raw, h, L.s_addr_next, pc14, nrows)
                rd_ts(raw, "{tpfx}ar2")
            }
            rd_cap(raw, h, l, nrows)
            xq_ready = nxt_fused
        }
        rd_encode_tail(raw, h, nrows, ncols, verify, xq_ready)
        pfq_end(raw)
        cmd_close(raw)
    }
    verify(split_seg_base < 0l || seg + 1l == g_rd.nseg, "vk decode: the split command's segments must be the host layers plus one")
}

def private rd_encode_tail(raw : VkCommandBuffer; var h : VkHaz; nrows : int64; ncols : uint; verify, xq_ready : bool) {
    let dim = g_rd.dim
    if (!xq_ready) {   //! a split last site stored the normed rows: quantized here for the classifier
        rq_enc(raw, h, g_rd.s_quant_final, g_rd.cls_fmt_marker, dim * nrows)
        rd_ts(raw, "t:fin_rq")
    }
    rd_gemv(g_rd.cls_fmt_marker, raw, h, g_rd.cls_set, dim, g_rd.vocab, ncols, uint(g_rd.vocab))
    rd_ts(raw, "t:cls")
    if (rd_cls_epi_on()) {
        rd_enc_cls_epi(raw, h, nrows)
        rd_ts(raw, "t:epi")
    }
    var pcp = ArgmaxArgs(vocab = uint(g_rd.vocab))   //! the passes run every step; the ask decides only what lands (`rd_submit_land`)
    enc_cls_argmax_part(raw, h, g_rd.s_pick_part, pcp, nrows * RD_PICK_CHUNKS)
    enc_cls_argmax_fin(raw, h, g_rd.s_pick_fin, pcp, nrows)
    rd_ts(raw, "t:pick")
    if (verify && !g_rd.v_plain) {   //! a block drafter's round steps the trunk rows alone
        rd_encode_verify_warm(raw, h, nrows)
    }
    if (!g_rd.log_xfer) {   //! the transfer queue carries the logits down (`rd_xlog`); without one the command copies them itself
        vhz_dep(raw, h, VHZ_LOG, 0u, true)   // compute -> transfer for the logits DMA
        cmd_copy_whole(raw, g_rd.logits_dev, g_rd.logits_host.buf, g_rd.vocab * 4l * nrows)
        cmd_copy_whole(raw, g_rd.pick_dev, g_rd.pick_host.buf, 4l * nrows)
        if (g_rd.carry_live) {
            vhz_dep(raw, h, rd_carry_bit(), 0u, true)
            cmd_copy_whole(raw, rd_carry_src(), g_rd.hid_host.buf, rd_carry_width() * 4l * nrows)
        }
        rd_ts(raw, "t:dma")   //! the logits' trip to host memory, billed apart: on a box whose host-visible memory is slow it is the step's largest interval
    }
}

def private rdq_group_line(led : RdqLedger; pfx : string; n : double) : string {
    return build_string() $(w) {
        for (nm in led.print_order) {
            if (nm |> starts_with(pfx)) {
                w |> write("{slice(nm, length(pfx))} {int((led.us_by_name?[nm] ?? 0.0lf) / n)} ")
            }
        }
    }
}

def private rdq_has_group(led : RdqLedger; pfx : string) : bool {
    for (nm in led.print_order) {
        return true if (nm |> starts_with(pfx))
    }
    return false
}

var private g_rdq_prev_last = 0ul   //! the last stamp of the command sampled before, whatever its form, on the device clock

[cold_path]   // DASLLAMA_GPU_PROF reporting leg
def private rdq_host_report(led : RdqLedger; what : string; rows : int64) {
    let n = double(led.count + 1l)
    let of = rows > 1l ? " of {rows} rows" : ""
    let hx = led.host_experts_us > 0.0lf ? " + host experts {int(led.host_experts_us / n)}" : ""
    let sg = led.segments_us > 0.0lf ? " + segments {int(led.segments_us / n)}" : ""
    to_log(LOG_INFO, "vk_rdec host wall/{what} over {led.count + 1l}{of}: {int(led.wall_us / n)} us (memcpys {int(led.memcpy_us / n)}{sg} + submit {int(led.submit_us / n)} + wait {int(led.wait_us / n)} + landing copy {int(led.land_us / n)}{hx})\n")
}

[cold_path]   // DASLLAMA_GPU_PROF reporting leg
def private rdq_sample(var led : RdqLedger; what, shape : string; st : RdqStamps) {
    let want = length(st.names)
    let n = st.n
    unsafe {   //! the idle between commands: what the host spent between them, plus whatever the device holds outside the stamps
        var tp = reinterpret<uint64?>(g_pfq_buf.mapped)
        if (g_rdq_prev_last != 0ul && led.count > 0l) {
            led.idle_us += double(tp[0u] - g_rdq_prev_last) * double(g_pfq_period) / 1000.0lf
        }
        g_rdq_prev_last = tp[n - 1u]
    }
    if (st.overflow || n != uint(want)) {
        // a bare stamp or a full query pool: the whole command's GPU span reads off the first and last stamps
        unsafe {
            let tp = reinterpret<uint64?>(g_pfq_buf.mapped)
            led.total += double(tp[n - 1u] - tp[0u]) * double(g_pfq_period) / 1000.0lf
        }
        if (led.count == 0l) {
            var top <- [for (i in range(1, int(n))); (us = pfq_us(uint(i)), at = uint(i))]
            top |> sort() <| cmp_by(-_.us)
            let line = build_string() $(w) {
                for (k in range(min(8, length(top)))) {
                    w |> write("#{top[k].at} {int(top[k].us)}us ")
                }
            }
            to_log(LOG_INFO, "vk_rdec first {what}: {n} stamps, longest gaps {line}\n")
            delete top
        }
        led.count++
        if (led.count % 32l == 0l) {
            let why = st.overflow ? "the query pool filled at PFQ_CAP" : "{n} stamps, the recorder named {want}"
            to_log(LOG_INFO, "vk_rdec gpu avg/{what} over {led.count}: total {int(led.total / double(led.count))} us (roles unaggregated: {why})\n")
        }
        return
    }
    for (i in range(1, want)) {   // stamp 0 is the anchor
        let nm = st.names[i]
        if (!key_exists(led.us_by_name, nm)) {
            led.print_order |> push(nm)
            led.us_by_name[nm] = 0.0lf
        }
        led.us_by_name[nm] += pfq_us(uint(i))
    }
    unsafe {
        let tp = reinterpret<uint64?>(g_pfq_buf.mapped)
        led.total += double(tp[n - 1u] - tp[0u]) * double(g_pfq_period) / 1000.0lf
    }
    led.count++
    if (led.count % 32l == 0l) {
        let cnt = double(led.count)
        to_log(LOG_INFO, "vk_rdec gpu avg/{what} over {led.count}: {rdq_group_line(led, "p:", cnt)}{rdq_group_line(led, "a:", cnt)}{rdq_group_line(led, "t:", cnt)}total {int(led.total / cnt)} ({shape}); idle between commands {int(led.idle_us / cnt)}\n")
        if (rdq_has_group(led, "m:")) {
            to_log(LOG_INFO, "vk_rdec moe avg/{what} (the MoE layers' tails, summed over the layers): {rdq_group_line(led, "m:", cnt)}\n")
        }
        if (rdq_has_group(led, "d:")) {
            to_log(LOG_INFO, "vk_rdec dn avg/{what}: {rdq_group_line(led, "d:", cnt)}\n")
        }
    }
}

//! The resident driver's device weight bytes (rdec_note_weight_bytes's seat; the plan hands them over after prepare)
def vk_rdec_note_weight_bytes(bytes : int64) {
    if (g_rd != null) {
        g_rd.weight_bytes = bytes
    }
}

//! whether the step at `served` tokens so far reads its logits row for the guard: the first four tokens and every 256th
def private rd_guard_step(served : int64) : bool => served < 4l || ((served + 1l) & 255l) == 0l

def private rd_guard_rows(served, n : int64) : bool {
    for (i in range64(n)) {
        return true if (rd_guard_step(served + i))
    }
    return false
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-plan-room")]
def private rd_logits_guard(logits : float const?; n : int64) {
    for (i in range64(n)) {
        let v = unsafe(logits[i])
        return if (v != 0.0 && v > -1.0e29)   //! a suppressed id's pin is not a live logit
    }
    panic("dasLLAMA vulkan tier: the device returned an all-zero logits row - the card is over-committed (planes demoted past what the driver can page back) or lost; close other GPU applications, lower DASLLAMA_GPU_VRAM_MB, or restart")
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-plan-room")]   // once per armed driver
def private rd_warmup_check(wall_us : int64) {
    vk_demotion_check("decode warm-up")
    rdec_paging_check(g_rd.weight_bytes, wall_us)
}

//! what a command's landing carries to host memory on the transfer queue beside the picks and the carry row: the logits, nothing, or the selection's planes
enum RdXlog {
    rows
    picks
    sel
}

//! the landing's trip to host memory on the transfer queue: the copy command for `nrows` rows under `kind` - the picks, the
//! carry row where it is live, and the logits (`rows`) or the selection's four planes (`sel`) - recorded on first use
def private rd_xlog(kind : RdXlog; nrows : int64) : VkCommandBuffer {
    let k = int(kind)
    var cmd = g_rd.xlog_cmd[k][nrows]
    if (!g_rd.xlog_recorded[k][nrows]) {
        record_cmd(cmd, false) $(raw : VkCommandBuffer; var _h : VkHaz) {
            if (kind == RdXlog.rows) {
                cmd_copy_whole(raw, g_rd.logits_dev, g_rd.logits_host.buf, g_rd.vocab * 4l * nrows)
            }
            cmd_copy_whole(raw, g_rd.pick_dev, g_rd.pick_host.buf, 4l * nrows)
            if (g_rd.carry_live) {
                cmd_copy_whole(raw, rd_carry_src(), g_rd.hid_host.buf, rd_carry_width() * 4l * nrows)
            }
            if (kind == RdXlog.sel) {
                rd_sel_copies(raw, nrows, g_rd.nb)
            }
        }
        g_rd.xlog_recorded[k][nrows] = true
    }
    return cmd
}

var private g_rd_sel_ask = false     //! the next command's landing is the selection ([[vk_rdec_sel_ask]]), consumed at the submit
var private g_rd_sel_landed = 0l     //! the rows the last command landed through the selection (0 = its rows or picks landed)

//! a guard step lands its rows whatever was asked: the over-commit check reads a row
def private rd_sel_guard(guard : bool) {
    if (guard) {
        g_rd_sel_ask = false
    }
}

//! the selection command for `nrows` rows: every earlier submit's writes fenced (the token command's logits), the dispatch, and
//! the copy of its planes into the host landing where no transfer family carries it; recorded on first use
def private rd_sel_cmd(slot : int64) : VkCommandBuffer {
    var cmd = g_rd.sel_cmd[slot]
    if (!g_rd.sel_recorded[slot]) {
        let nb = g_rd.nb
        let nrows = max(slot, 1l)   // slot 0 is the draft's one row over the rows it scored
        let vocab = slot == 0l ? g_rd.draft_rows : g_rd.vocab
        record_cmd(cmd, false) $(raw : VkCommandBuffer; var h : VkHaz) {
            cmd_full_barrier(raw)
            var pc = GkClsSelArgs(vocab = uint(vocab))
            enc_cls_select(raw, h, g_rd.s_select, pc, nrows)
            if (!g_rd.log_xfer) {
                vhz_dep(raw, h, VHZ_LOG, 0u, true)
                rd_sel_copies(raw, nrows, nb)
            }
        }
        g_rd.sel_recorded[slot] = true
    }
    return cmd
}

//! the selection's four planes for `nrows` rows into their slots of the packed host landing
def private rd_sel_copies(raw : VkCommandBuffer; nrows, nb : int64) {
    cmd_copy_range(raw, g_rd.sel_hdr_dev, 0l, g_rd.sel_host.buf, cls_sel_plane_off(0l, nb), cls_sel_plane_bytes(0l, nrows))
    cmd_copy_range(raw, g_rd.sel_id_dev, 0l, g_rd.sel_host.buf, cls_sel_plane_off(1l, nb), cls_sel_plane_bytes(1l, nrows))
    cmd_copy_range(raw, g_rd.sel_val_dev, 0l, g_rd.sel_host.buf, cls_sel_plane_off(2l, nb), cls_sel_plane_bytes(2l, nrows))
    cmd_copy_range(raw, g_rd.sel_rec_dev, 0l, g_rd.sel_host.buf, cls_sel_plane_off(3l, nb), cls_sel_plane_bytes(3l, nrows))
}

//! The selection ask for the next command of `nrows` rows (`words` SEL_WORDS a row); false on a device without the selection kernel
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def vk_rdec_sel_ask(nrows : int64; words : array<uint>) : bool {
    return false if (g_rd == null || !g_rd.ready || !g_rd.sel_on)
    verify(nrows >= 1l && nrows <= g_rd.nb && long_length(words) >= SEL_WORDS * nrows, "vk_rdec_sel_ask: rows past the driver's planes, or words short of them")
    unsafe {
        memcpy(g_rd.sel_words.mapped, addr<void?>(words[0]), SEL_WORDS * 4l * nrows)
    }
    g_rd_sel_ask = true
    return true
}

//! The last command's selection landing: pointers into the packed host landing, rows = 0 where the command landed its rows or picks
def vk_rdec_sel_landing() : SelLanding {
    var l : SelLanding
    g_rd_sel_ask = false   //! an ask the seat declined before any submit dies here, never on a later command
    return l if (g_rd == null || g_rd_sel_landed == 0l)
    let nb = g_rd.nb
    unsafe {
        let base = reinterpret<uint8?>(g_rd.sel_host.mapped)
        l.rows = g_rd_sel_landed
        l.cap = SEL_CAP
        l.recent_cap = SEL_RECENT
        l.hdr = reinterpret<uint const?>(base + cls_sel_plane_off(0l, nb))
        l.ids = reinterpret<uint const?>(base + cls_sel_plane_off(1l, nb))
        l.vals = reinterpret<float const?>(base + cls_sel_plane_off(2l, nb))
        l.rec = reinterpret<float const?>(base + cls_sel_plane_off(3l, nb))
    }
    return l
}

//! The late landing of rows `row0 .. row0 + nrows` of the last command's logits plane into `dst`, intact until the next command
def vk_rdec_sel_land_rows(row0, nrows : int64; var dst : array<float>) {
    verify(g_rd != null && g_rd_sel_landed > 0l && row0 + nrows <= g_rd_sel_landed, "vk_rdec_sel_land_rows: no selection landed these rows")
    if (g_rd.log_xfer) {   //! the rows stayed on the device: the late landing brings the asked ones alone
        vk_rdec_logits_rows(row0, nrows, dst)
        return
    }
    host_buf_read(g_rd.logits_host, unsafe(addr<void?>(dst[0])), g_rd.vocab * 4l * nrows, g_rd.vocab * 4l * row0)
}

//! RdecLogitsRowsFn: rows `row0 .. row0 + nrows` of the last command's logits off the device plane, where a command that landed
//! the rows' picks alone left them
def vk_rdec_logits_rows(row0, nrows : int64; var dst : array<float>) {
    verify(g_rd != null && g_rd.ready && row0 >= 0l && row0 + nrows <= g_rd.nb && long_length(dst) >= g_rd.vocab * nrows,
        "vk_rdec_logits_rows: no driver, rows past the command's, or a destination short of them")
    let row_bytes = g_rd.vocab * 4l
    if (g_rd.log_xfer && empty(g_rd.late_cmd)) {
        alloc_cmds(g_rd.late_cmd, g_rd.nb, true, true)
        g_rd.late_recorded |> resize(g_rd.nb)
    }
    for (i in range64(nrows)) {
        let row = row0 + i
        if (g_rd.log_xfer) {
            if (!g_rd.late_recorded[row]) {
                record_cmd(g_rd.late_cmd[row], false) $(raw : VkCommandBuffer; var _h : VkHaz) {
                    cmd_copy_range(raw, g_rd.logits_dev, row * row_bytes, g_rd.logits_host.buf, 0l, row_bytes)
                }
                g_rd.late_recorded[row] = true
            }
            xfer_wait(xfer_submit_after(g_rd.late_cmd[row], g_gpu.cmp_value), true)
        } else {
            batch_cmd_one_shot() $(raw : VkCommandBuffer) {
                cmd_copy_range(raw, g_rd.logits_dev, row * row_bytes, g_rd.logits_host.buf, 0l, row_bytes)
            }
        }
        host_buf_read(g_rd.logits_host, unsafe(addr<void?>(dst[i * g_rd.vocab])), row_bytes)
    }
}

var private g_rd_xlog_wait = 0ul   //! the transfer timeline value the step's landing (logits or picks) completes at (0 = the command carried its own copy, the fence is the wait)

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-transfer-queue")]
def private rd_submit_land(var cmd : VkCommandBuffer; nrows : int64; picks_only : bool) {
    g_rd_sel_landed = 0l
    if (g_rd_sel_ask) {
        g_rd_sel_ask = false
        g_rd_sel_landed = nrows
        var sel = rd_sel_cmd(g_rd_sel_draft ? 0l : nrows)
        if (g_rd.log_xfer) {
            submit_signal(cmd)
            let cv = submit_signal(sel)
            g_rd_xlog_wait = xfer_submit_after(rd_xlog(RdXlog.sel, nrows), cv)
        } else {
            submit_nofence(cmd)
            submit_nowait(sel)
            g_rd_xlog_wait = 0ul
        }
        return
    }
    if (g_rd.log_xfer) {
        let cv = submit_signal(cmd)
        g_rd_xlog_wait = xfer_submit_after(rd_xlog(picks_only ? RdXlog.picks : RdXlog.rows, nrows), cv)
    } else {
        submit_nowait(cmd)
        g_rd_xlog_wait = 0ul
    }
}

//! ... and its wait: the step's landing is in host memory when it returns, and the next submit starts a new one
def private rd_wait_land {
    if (g_rd_xlog_wait != 0ul) {
        xfer_wait(g_rd_xlog_wait, true)
        g_rd_xlog_wait = 0ul
    } else {
        wait_fence()
    }
}

//! the split command's segment loop between `t_a` and `t_b` into the ledger: the host sums `host_us` to their piece, the rest to the
//! segments'; returns the loop's wall, which the caller takes off the piece the loop fell in
def private rdq_segments_add(var led : RdqLedger; t_a, t_b, host_us : int64) : double {
    let wall = double(get_time_usec(t_a)) - double(get_time_usec(t_b))
    led.host_experts_us += double(host_us)
    led.segments_us += wall - double(host_us)
    return wall
}

//! a profiled submit's host wall into its ledger's pieces: the memcpys and meta to `t1`, the submit to `t2`, the wait to `t3`, the landing copy to `t4`
def private rdq_host_add(var led : RdqLedger; ts0, t1, t2, t3, t4 : int64) {
    led.memcpy_us += double(get_time_usec(ts0)) - double(get_time_usec(t1))
    led.submit_us += double(get_time_usec(t1)) - double(get_time_usec(t2))
    led.wait_us += double(get_time_usec(t2)) - double(get_time_usec(t3))
    led.land_us += double(get_time_usec(t3)) - double(get_time_usec(t4))
}

//! the carry as this step's knob wants it, read at every served entry: a flip re-picks the last site's fused stamps and
//! re-records every command and landing copy whose last site stores or lands the row, so a round switched off pays no carry
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-spec-knob-gate")]
def rd_carry_sync {
    let want = g_rd.carry && (get_mtp_spec() || g_rd.carry_assist)
    return if (want == g_rd.carry_live)
    g_rd.carry_live = want
    rd_unmake_sets()
    rd_invalidate_token()
    for (k in range(3)) {   //! every landing kind copies the carry: a command recorded under a spec-off stream would land none
        fill(g_rd.xlog_recorded[k], false)
    }
}

//! the driver holds the token table: a quantized plane in the arena
def rd_emb_on : bool => g_rd.emb_blk >= 0l

//! `npos` rows of the table gathered through `set_` - the q8 or superblock stamp off the arena block
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def rd_emb_enc(raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; npos : int64; escale : float) {
    emb_cls_enc(g_rd.emb_fmt, raw, h, set_, npos, g_rd.dim, arena_local_blk(g_rd.emb_blk), escale)
}

var private g_rdec_tok_gathered = 0l

//! The one-row steps whose row the device gathered off the step's token id, in this process (a cell's served witness)
def vk_rdec_token_gathered : int64 => g_rdec_tok_gathered

var private g_rdec_nrow_gathered = 0l

//! The N-row commands' rows whose side row the device gathered off the row's token id, in this process (a cell's served witness)
def vk_rdec_nrow_side_gathered : int64 => g_rdec_nrow_gathered

var private g_rdec_nrow_emb_gathered = 0l

//! The N-row commands' rows whose token row the device gathered off the row's token id, in this process (a cell's served witness)
def vk_rdec_nrow_embed_gathered : int64 => g_rdec_nrow_emb_gathered

var private g_rdec_head_emb_gathered = 0l

//! The NextN head rows - a draft's, a verify re-warm's - whose embed half the device gathered off the row's token id, in this process (a cell's served witness)
def vk_rdec_head_embed_gathered : int64 => g_rdec_head_emb_gathered

let private RDEC_POISON_NAN = 0xFFFFFFFFu      //! all-ones words: NaN under f32, f16 and a block codec's scale
let private RDEC_POISON_HALF_MAX = 0x7BFF7BFFu   //! the largest finite half, twice: the KHR flash tile's zero probability times it stays zero

//! the word the poison fills a V plane with: the largest finite half where a KHR flash tile reads an f16 mirror's V rows, else NaN
//! (a block codec's tile reads no row past the window's end)
def rdec_poison_v_word(khr_reads_v, kv16 : bool) : uint => khr_reads_v && kv16 ? RDEC_POISON_HALF_MAX : RDEC_POISON_NAN

//! whether a KHR flash tile reads this mirror's V rows: the prefill's arm, or a layer of the decode tile's shape
def private rd_fa_khr_reads_v : bool {
    return true if (g_rd.pf_fakhr)
    for (L in g_rd.layers) {
        return true if (!L.recurrent && rd_attn_tile_shape(L))
    }
    return false
}

//! whether the resident driver is up, its K/V mirrors standing
def vk_rdec_mirror_up : bool => g_rd != null && g_rd.ready

//! every region of the K/V mirror, the head's rows with it, poisoned so a key row nothing wrote reads NaN; false where no driver is up
[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#flash-attn-tile")]
def vk_rdec_poison_mirror : bool {
    return false if (!vk_rdec_mirror_up())
    rd_chain_settle()
    let v_word = rdec_poison_v_word(rd_fa_khr_reads_v(), rd_kv16())
    for (k, v in g_rd.k_slabs, g_rd.v_slabs) {
        upload_fill(k, 0l, rd_mir_bytes(), RDEC_POISON_NAN)
        upload_fill(v, 0l, rd_mir_bytes(), v_word)
    }
    return true
}

//! the token commands gather the E-series side rows off the rows' ids: the per-layer table, the projection and the ids ride the device
def vk_rdec_side_gather_on : bool => g_rd != null && g_rd.ple_tok_on

//! the token commands gather their token rows off the rows' ids: the driver holds the table
def vk_rdec_token_gather_on : bool => g_rd != null && rd_emb_on()

var private g_vk_chain_pin = RDEC_CHAIN_ENV   //! unset: the mode is the environment's (`rdec_chain_mode`)
var private g_rdec_chain_hits = 0l
var private g_rdec_chain_misses = 0l

//! pins the greedy chain's mode (`DASLLAMA_VK_CHAIN`): 0 off, 1 every greedy step, -1 adaptive
def vk_rdec_chain_mode_set(mode : int) {
    g_vk_chain_pin = mode
    set_rdec_chain_charged(vk_rdec_chain_mode() != 0)
    vk_rdec_chain_announce()
}

//! the chain's mode: the pin, else the environment's; `vk_rdec_chain_mode_set(vk_rdec_chain_pin())` puts a pin back as found
def vk_rdec_chain_mode : int => rdec_chain_mode(g_vk_chain_pin, vk_chain_env())

//! the greedy chain's announce, where its mode moved off the default off
def vk_rdec_chain_announce {
    let mode = vk_rdec_chain_mode()
    return if (mode == 0)
    let pinned = g_vk_chain_pin != RDEC_CHAIN_ENV
    let knob = pinned ? "vk_rdec_chain_mode_set({mode})" : "DASLLAMA_VK_CHAIN={mode}"
    let form = mode < 0 ? "adaptively, backing off after a miss" : "on every greedy step"
    to_log(LOG_INFO, "dasLLAMA vulkan tier: {knob} - the greedy chain runs {form}\n")
}

def vk_rdec_chain_pin : int => g_vk_chain_pin

//! the chained steps taken (hits) and those a wrong prediction at
//! their own step discarded (misses) in this process; a chain
//! dropped at a switch or a settle counts as neither
def vk_rdec_chain_stats : tuple<hits : int64; misses : int64> => (hits = g_rdec_chain_hits, misses = g_rdec_chain_misses)

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def vk_rdec_chain_wanted : bool {
    return false if (g_rd == null || !g_rd.ready || vk_rdec_chain_mode() == 0)
    return (g_rd.log_xfer && rd_emb_on() && (g_rd.ple == 0l || g_rd.ple_tok_on) && !g_rd.carry_live && !g_rd.experts_host && !g_rd.hc
        && !vk_prof() && !vk_rdec_rerecord_on())
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def vk_rdec_chain_ask(cos_next : array<float>) {
    return if (g_rd == null)
    g_rd.ch.ask = true
    g_rd.ch.cos_next |> grow_resize(g_rd.cos_elems)
    copy_floats(cos_next, 0l, g_rd.ch.cos_next, 0l, g_rd.cos_elems)
}

[cold_path]
def private rd_chain_alloc {
    return if (!empty(g_rd.ch_meta))
    g_rd.ch_meta |> reserve(2)
    g_rd.ch_cos |> reserve(2)
    g_rd.ch_logits |> reserve(2)
    g_rd.ch_pick |> reserve(2)
    for (_s in range(2)) {
        g_rd.ch_meta |> push(make_host_buf(TOK_META_BYTES, false))
        g_rd.ch_cos |> push(make_host_buf(g_rd.cos_elems * 4l, false, [cached = true]))
        g_rd.ch_logits |> push(make_host_buf(g_rd.vocab * 4l, false, [cached = true, xfer_shared = true]))
        g_rd.ch_pick |> push(make_host_buf(4l, false, [cached = true, xfer_shared = true]))
    }
    alloc_cmds(g_rd.ch_pro_cmd, g_rd.regions * 2l, true)
    g_rd.ch_pro_recorded |> resize(g_rd.regions * 2l)
    alloc_cmds(g_rd.ch_xlog_cmd, 4l, true, true)
    g_rd.ch_xlog_recorded |> resize(4)
    var snap = 0l
    for (L in g_rd.layers) {
        snap += L.recurrent ? L.dn[0].slot_state_bytes : 0l
    }
    if (snap > 0l) {
        g_rd.ch_snap_dev = make_device_buf(snap)
    }
}

//! the chained step's prologue for region `r` and staging slot `slot`: the running step's pick into the gather's id, the staged
//! TokMeta and rope rows into the live ones, the region's recurrent states into the snapshot - fenced off both neighbours
def private rd_chain_prologue(r : int64; slot : int) : VkCommandBuffer {
    let i = r * 2l + int64(slot)
    var cmd = g_rd.ch_pro_cmd[i]
    if (!g_rd.ch_pro_recorded[i]) {
        record_cmd(cmd, true) $(raw : VkCommandBuffer; var _h : VkHaz) {
            cmd_full_barrier(raw)
            cmd_copy_range(raw, g_rd.pick_dev, 0l, g_rd.tok_ids_host.buf, 0l, 4l)
            cmd_copy_range(raw, g_rd.ch_meta[slot].buf, 0l, g_rd.tok_meta.buf, 0l, TOK_META_BYTES)
            cmd_copy_range(raw, g_rd.ch_cos[slot].buf, 0l, g_rd.cos_host.buf, 0l, g_rd.cos_elems * 4l)
            rd_chain_snap_walk(r) $(st, off) {
                cmd_copy_range(raw, st.state_dev, st.state_byte_off, g_rd.ch_snap_dev, off, st.slot_state_bytes)
            }
            cmd_full_barrier(raw)
        }
        g_rd.ch_pro_recorded[i] = true
    }
    return cmd
}

//! region `r`'s recurrent state slots in layer order with each one's offset in the chain's snapshot
def private rd_chain_snap_walk(r : int64; blk : block<(st : DnStep; off : int64) : void>) {
    var off = 0l
    for (L in g_rd.layers) {
        continue if (!L.recurrent)
        invoke(blk, L.dn[r], off)
        off += L.dn[r].slot_state_bytes
    }
}

//! the chained step's landing copy for `slot`: its pick, and its logits row where the step lands them
def private rd_chain_xlog(slot : int; logits_on : bool) : VkCommandBuffer {
    let i = slot * 2 + (logits_on ? 1 : 0)
    var cmd = g_rd.ch_xlog_cmd[i]
    if (!g_rd.ch_xlog_recorded[i]) {
        record_cmd(cmd, false) $(raw : VkCommandBuffer; var _h : VkHaz) {
            if (logits_on) {
                cmd_copy_whole(raw, g_rd.logits_dev, g_rd.ch_logits[slot].buf, g_rd.vocab * 4l)
            }
            cmd_copy_whole(raw, g_rd.pick_dev, g_rd.ch_pick[slot].buf, 4l)
        }
        g_rd.ch_xlog_recorded[i] = true
    }
    return cmd
}

//! the one-row command recorded for `form` on the selected region
def private rd_form_cmd(form : RdForm) : VkCommandBuffer {
    if (form == RdForm.unsplit) return g_rd.cmd_unsplit[g_rd.region]
    return form == RdForm.wide ? g_rd.cmd_wide[g_rd.region] : g_rd.cmd[g_rd.region]
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def private rd_chain_submit(pos_next : int64; logits_on : bool; wait_xv : uint64) {
    g_rd.ch.ask = false
    if (vk_rdec_chain_mode() < 0 && g_rd.ch.backoff > 0) {
        g_rd.ch.backoff--
        return
    }
    let r = g_rd.region
    let form = rd_form_at(pos_next)
    return if (wait_xv == 0ul || rd_guard_step(g_rd.tokens_served + 1l) || (form == RdForm.wide && !g_rd.tok_wide_recorded[r]))
    rd_chain_alloc()
    let slot = g_rd.ch.next_slot
    g_rd.ch.next_slot = 1 - slot
    unsafe {
        var tm = reinterpret<TokMeta?>(g_rd.ch_meta[slot].mapped)
        tm[0] = TokMeta(pos = uint(pos_next), cnt = uint(pos_next + 1l), parity = g_rd.hybrid ? uint(1 - g_rd.dn_parity[r]) : 0u,
            mirbase = 0u, dnslot = uint(r))
        memcpy(g_rd.ch_cos[slot].mapped, addr<void?>(g_rd.ch.cos_next[0]), g_rd.cos_elems * 4l)
    }
    var pro = rd_chain_prologue(r, slot)
    g_gpu.pend_wait = max(g_gpu.pend_wait, wait_xv)
    submit_nofence(pro)
    var cmd = rd_form_cmd(form)
    let cv = submit_signal(cmd)
    var xl = rd_chain_xlog(slot, logits_on)
    g_rd.ch.xv = xfer_submit_after(xl, cv)
    g_rd.ch.pend = true
    g_rd.ch.region = r
    g_rd.ch.pos = pos_next
    g_rd.ch.slot = slot
    g_rd.ch.logits = logits_on
    g_rd.ch.pred = -1l
}

//! `miss`: the chained step ran at the token's own region and position and predicted another
//! token; a chain dropped at a session switch or a settle predicted nothing and backs off nothing
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def private rd_chain_drop(miss : bool) {
    return if (!g_rd.ch.pend)
    g_rd.ch.pend = false
    xfer_wait(g_rd.ch.xv, true)
    if (g_rd.ch_snap_dev != 0ul) {
        let r = g_rd.ch.region
        batch_cmd_one_shot() $(raw : VkCommandBuffer) {
            rd_chain_snap_walk(r) $(st, off) {
                cmd_copy_range(raw, g_rd.ch_snap_dev, off, st.state_dev, st.state_byte_off, st.slot_state_bytes)
            }
        }
    }
    return if (!miss)
    g_rdec_chain_misses++
    if (vk_rdec_chain_mode() < 0) {
        rdec_chain_backoff(g_rd.ch.backoff_len, g_rd.ch.backoff)
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def rd_chain_settle {
    if (g_rd != null) {
        g_rd.ch.ask = false
        rd_chain_drop(false)
    }
}

//! The pricing rail, the CUDA home's `set_cuda_kernel_skip` on this one: a class dispatch of a kernel whose registered name
//! holds one of the comma-separated `frags` is dropped, so a run with and without a kernel class prices it; the output is
//! garbage, and empty restores every dispatch. The decode driver's recorded commands are forgotten, so its next step re-records
def set_vulkan_kernel_skip(frags : string) {
    vk_kernel_skip_set(frags)
    if (g_rd != null && g_rd.ready) {
        rd_chain_settle()
        rd_recorded_forget()
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def private rd_chain_take(pos : int64; pick_only : bool; var logits : array<float>) : int64 {
    let slot = g_rd.ch.slot
    let xv = g_rd.ch.xv
    g_rd.ch.pend = false
    g_rdec_chain_hits++
    g_rdec_tok_gathered++
    g_rd.ch.backoff_len = 0
    if (rd_form_at(pos) == RdForm.unsplit) {
        g_rd.unsplit_served++
    }
    if (g_rd.ch.ask) {
        rd_chain_submit(pos + 1l, !pick_only, xv)
    }
    xfer_wait(xv, true)
    let pk = unsafe(reinterpret<uint?>(g_rd.ch_pick[slot].mapped))
    let pick = int64(unsafe(pk[0]))
    if (pick >= g_rd.vocab) {
        panic("dasLLAMA vulkan tier: the device landed no pick for a chained step ({pick} of a {g_rd.vocab} vocab) - engine bug")
    }
    if (g_rd.ch.pend) {
        g_rd.ch.pred = pick
    }
    if (!pick_only) {
        host_buf_read(g_rd.ch_logits[slot], unsafe(addr<void?>(logits[0])), g_rd.vocab * 4l)
    }
    return pick_only ? pick : -1l
}

//! Resident-driver token: the stack from the row (`token` gathered where the table is placed, else `x`) and the rope row -> logits,
//! or under `pick_only` the argmax alone (a guard step lands logits too, keeping the over-commit check's cadence). `cnt` = cached
//! positions incl. this one; K/V for `pos` store into the mirror. Recorded once.
[hot_path]   // the per-token resident submit — no goo between the memcpys and the fence
def vk_rdec_token(x : array<float>; cossin : array<float>; ple_row : array<float>; token, pos, cnt : int64; pick_only : bool; var logits : array<float>) : int64 {
    assert(g_rd != null && g_rd.ready, "vk_rdec_token before prepare/set_cls")
    assert(!g_rd.experts_host, "vk_rdec_token on a model with host layers: the split command serves it")
    if (g_rd.ch.pend) {
        let same_step = g_rd.ch.region == g_rd.region && g_rd.ch.pos == pos && cnt == pos + 1l
        if (same_step && token >= 0l && token == g_rd.ch.pred && (pick_only || g_rd.ch.logits)) {
            let tsc = ref_time_ticks()
            let taken = rd_chain_take(pos, pick_only, logits)
            g_rd.ch.ask = false
            rd_token_close(tsc, false)
            return taken
        }
        rd_chain_drop(same_step)
    }
    rd_carry_sync()
    if (!g_rd.tok_recorded[g_rd.region]) {
        rd_record_token()
    } elif (vk_rdec_rerecord_on()) {   // probe arm: pay the full re-encode every token, the split form and its twins
        rd_record_unsplit_twin()
        rd_encode_token(g_rd.cmd[g_rd.region], 1l, rd_split_pieces())
        g_rd.tok_wide_recorded[g_rd.region] = false
    }
    let form = rd_form_at(pos)
    if (form == RdForm.wide && !g_rd.tok_wide_recorded[g_rd.region]) {
        rd_record_wide_twin()
    }
    let ts0 = ref_time_ticks()
    let prof = vk_prof()
    let unsplit = form == RdForm.unsplit
    var cmd = g_rd.cmd[g_rd.region]
    if (unsplit) {
        cmd = g_rd.cmd_unsplit[g_rd.region]
    } elif (form == RdForm.wide) {
        cmd = g_rd.cmd_wide[g_rd.region]
    }
    if (unsplit) {
        g_rd.unsplit_served++
    }
    let guard = rd_guard_step(g_rd.tokens_served)
    let picks_only = pick_only && !guard
    rd_sel_guard(guard)
    rd_stage_row(x, token)
    unsafe {
        memcpy(g_rd.cos_host.mapped, addr<void?>(cossin[0]), g_rd.cos_elems * 4l)
        if (g_rd.ple > 0l && !(g_rd.ple_tok_on && token >= 0l)) {   //! a step the device gathers brings no row
            assert(long_length(ple_row) >= g_rd.n_layers * g_rd.ple, "vk_rdec_token: the per-layer-embedding row is short")
            memcpy(g_rd.ple_host.mapped, addr<void?>(ple_row[0]), g_rd.n_layers * g_rd.ple * 4l)
        }
    }
    rd_tok_row(pos, cnt)
    var t : tuple<t1 : int64; t2 : int64; t3 : int64>
    if (prof || !g_rd.ch.ask) {
        t = rd_submit_wait(cmd, 1l, picks_only, prof)
    } else {   //! the next step chains behind this one before its landing is waited
        rd_submit_land(cmd, 1l, picks_only)
        rd_chain_submit(pos + 1l, !pick_only, g_rd_xlog_wait)
        rd_wait_land()
        if (g_rd.ch.pend) {
            g_rd.ch.pred = rd_landed_pick(0l)
        }
    }
    g_rd.ch.ask = false
    let picked = rd_land_one(pick_only, logits)
    if (prof) {
        rdq_host_add(g_rdq_token_ledger, ts0, t.t1, t.t2, t.t3, ref_time_ticks())
    }
    rd_token_close(ts0, guard)
    if (prof) {   // the ledger reads the submitted form's stamps: a run crossing a form edge, or arriving from the N-row command, restarts its averages
        g_rdq_token_ledger.wall_us += double(get_time_usec(ts0))
        if (g_rdq_token_ledger.count % 32l == 31l) {
            rdq_host_report(g_rdq_token_ledger, "token", 1l)
        }
        if (g_rdq_token_ledger.count > 0l && (form != g_rdq_attn_form || g_rdq_form_n)) {
            rdq_form_switch(form, pos)
        }
        g_rdq_form_n = false
        g_rdq_attn_form = form
        if (form == RdForm.unsplit && g_rdq_unsplit.n > 2u) {
            rdq_sample(g_rdq_token_ledger, "token", rd_layer_census_words(), g_rdq_unsplit)
        } elif (form == RdForm.wide && g_rdq_wide.n > 2u) {
            rdq_sample(g_rdq_token_ledger, "token", rd_layer_census_words(), g_rdq_wide)
        } elif (form == RdForm.split && g_rdq_n > 2u) {
            rdq_sample_split(g_rdq_token_ledger)
        }
    }
    return picked
}

[cold_path]   // DASLLAMA_GPU_PROF reporting leg
def private rdq_sample_split(var led : RdqLedger) {
    var split : RdqStamps
    rd_take_stamps(split, g_rdq_n)
    rdq_sample(led, "token", rd_layer_census_words(), split)
    rd_put_back_stamps(split)
}

// ===== the N-row token command: a batched decode step's rows through one weight pass =====

//! the routed planes hold `MAX_ROUTED_SLOTS` slots a step: every row's k picks must fit
def rd_routed_slots_fit(nb, k : int64) : bool => nb * k <= MAX_ROUTED_SLOTS

//! the rows the N-row command steps at once on the armed model; 0 where a layer or the tail has no N-row form
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def vk_rdec_token_n_rows : int64 {
    if (g_rd == null || !g_rd.ready) return 0l
    if (g_rd.hc && g_rd.experts_host) return rdec_n_decline(g_rd.n_decline_said, "a routed layer whose experts serve on the host under the hyper-connection chain (its split command steps a row at a time)")
    for (L in g_rd.layers) {
        continue if (L.recurrent)
        if (L.moe && !rd_routed_slots_fit(g_rd.nb, g_rd.k)) return rdec_n_decline(g_rd.n_decline_said, "more routed slots than the block's slot planes hold")
        if (L.moe && L.ple) return rdec_n_decline(g_rd.n_decline_said, "a per-layer-embedding layer with a routed block")
    }
    if (g_rd.n_rail == NRail.unasked) {   //! the command's kernel classes build once, before any step commits to it
        g_rd.n_rail = rd_ensure_n_rail() ? NRail.built : NRail.declined
    }
    return g_rd.n_rail == NRail.built ? g_rd.nb : 0l
}

//! the N-column leaves of every plane the command dispatches and its fused Q8_0 site, built on this device; false logs the decline once
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private rd_ensure_n_rail : bool {
    let nb = g_rd.nb
    var ok = gemv_cls_ensure_n(g_rd.cls_fmt_marker, nb) && ensure_cls_ar_rq_b()
    for (L in g_rd.layers) {
        break if (!ok)
        if (dasllama_noisy()) {
            to_log(LOG_INFO, "vk_rdec n rail: layer recurrent {L.recurrent} moe {L.moe} ple {L.ple} dense {has_dense_triple(L)} fq {L.fq} fk {L.fk} fv {L.fv} fo {L.fo} fqkv {L.fqkv} fz {L.fz} fout {L.fout} f1 {L.f1} f3 {L.f3} f2 {L.f2} fpg {L.fpg}\n")
        }
        let head_ok = (L.recurrent   //! its own statement: a `?:` binds looser than the `&&` chain below, which would then be the else arm alone
                ? ((rd_triple_all(L.fqkv, L.fz, L.fout) $(f) => gemv_cls_ensure_n(f, nb)) && (g_rd.dn_ba_f32 || (gemv_cls_ensure_n(L.fbeta, nb) && gemv_cls_ensure_n(L.falpha, nb))))
                : (rd_quad_all(L) $(f) => gemv_cls_ensure_n(f, nb)))
        ok = (head_ok
            && (!has_dense_triple(L) || (rd_triple_all(L.f1, L.f3, L.f2) $(f) => gemv_cls_ensure_n(f, nb)))
            && (!L.gate_up_fused || q8_gemv_gu_n_ensure(nb))   //! the fused gate-up's N form declines the rail whole, as the GEMV leaves do
            && (!L.moe || topk_n_ensure(g_rd.ne))
            && (!L.ple || ((L.bpg < 0l || gemv_cls_ensure_n(L.fpg, nb)) && (L.bpp < 0l || gemv_cls_ensure_n(L.fpp, nb)))))
    }
    if (!ok) {
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: a class of the N-row command declined on this device (an N-column GEMV leaf, the fused add+rms+requant rows stamp, the fused gate-up N form, the per-row top-k, or the per-layer-embedding gate's N leaf) - the batched step runs a row at a time\n")
    }
    return ok
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private rd_ensure_n_sets {
    if (g_rd.n_sets_made) return
    if (rd_rows_fuse(rd_head_feed(g_rd.layers[0]))) {
        g_rd.s_prologue_rq_b = set_ar_rq_stamp(RqStamp.rq_b, g_rd.x_dev, VHZ_X, g_rd.xq_dev, g_rd.xs_dev)
    }
    for (l in range64(g_rd.n_layers)) {
        var L & = unsafe(g_rd.layers[l])
        if (!kq_sb(L.f1)) {
            L.s_addr_ffn_rq_b = set_ar_rq_stamp(RqStamp.rq_b, g_rd.xb2_dev, VHZ_XB2, g_rd.xq_dev, g_rd.xs_dev)
        }
        if (rd_rows_fuse(rd_next_feed(l))) {
            L.s_addr_next_rq_b = set_ar_rq_stamp(RqStamp.rq_b, g_rd.ffnout_dev, VHZ_FFO, g_rd.xq_dev, g_rd.xs_dev)
        }
        if (L.gate_up_fused) {   // the rail ensured the class before any row count recorded
            let gu = rd_gu_binds(L)
            L.s_gu_n = q8_gemv_gu_n_set(gu.bufs, gu.sizes, gu.bits)
        }
        if (L.moe) {
            let tk = rd_topk_binds()
            L.s_topk_n = set_topk_n_cls(tk.bufs, tk.sizes, tk.bits)
        }
        if (L.ple && L.ple_fused) {
            L.s_ple_ar_rq_n = set_ar_rq_stamp(RqStamp.rq_b, g_rd.ffnout_dev, VHZ_FFO, g_rd.xq_dev, g_rd.xs_dev)
        }
    }
    rd_ensure_comb_sets()
    g_rd.n_sets_made = true
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private rd_record_n_form(var raw : VkCommandBuffer; nrows, nsplit : int64; form : RdForm; seq : bool = false; seg0 : int64 = -1l) {
    rd_with_form_stamps() {
        rd_encode_token(raw, nrows, nsplit, false, seg0, seq)
        if (form == RdForm.split) {
            rd_take_stamps(g_rdq_nrow, g_pfq_n)
        } else {
            rd_take_stamps(g_rdq_nrow_unsplit, g_pfq_n)
        }
    }
}


//! the landed pick of row `i` as a token id: the passes leave `0xFFFFFFFF` on a row with no element (never a served row)
def private rd_landed_pick(i : int64) : int64 {
    let pk = unsafe(reinterpret<uint?>(g_rd.pick_host.mapped))
    let pick = int64(unsafe(pk[i]))
    if (pick >= g_rd.vocab) {
        panic("dasLLAMA vulkan tier: the device landed no pick for row {i} ({pick} of a {g_rd.vocab} vocab) - engine bug")
    }
    return pick
}

//! the one-row landing: the pick under `pick_only`, else the logits row into `logits` (-1)
def private rd_land_one(pick_only : bool; var logits : array<float>) : int64 {
    if (pick_only) {
        return rd_landed_pick(0l)
    }
    if (g_rd_sel_landed == 0l) {
        host_buf_read(g_rd.logits_host, unsafe(addr<void?>(logits[0])), g_rd.vocab * 4l)
    }
    return -1l
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def private rd_carry_width : int64 => g_rd.hc ? g_rd.hc_n * g_rd.dim : g_rd.dim

def private rd_carry_src : uint64 => g_rd.hc ? g_rd.hccarry_out_dev : g_rd.xb_dev

def private rd_carry_bit : uint => g_rd.hc ? VHZ_X : VHZ_XB

//! An assistant drafter's carry, armed after the load (`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-spec-knob-gate`): the landing's host rows made
//! where the plan made none, and every step lands the post-final-norm row while `on` holds, the speculative knob notwithstanding; the
//! next served entry re-records the commands whose last site stores or lands it (`rd_carry_sync`). False where no driver is armed
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-spec-knob-gate")]
def vk_rdec_carry_arm(on : bool) : bool {
    return false if (g_rd == null || !g_rd.ready || g_rd.hc)
    if (on && !g_rd.carry) {
        g_rd.hid_host = make_host_buf(g_rd.dim * 4l * g_rd.nb, false, [cached = true, xfer_shared = g_rd.log_xfer])
        g_rd.carry = true
    }
    g_rd.carry_assist = on
    return true
}

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-transfer-queue")]   //! per token, reached through the tier's registered seat
def vk_rdec_land_carry(row : int64; var dst : array<float>) {
    assert(g_rd != null && g_rd.carry, "vk_rdec_land_carry on a driver prepared without the carry")
    let row_bytes = rd_carry_width() * 4l
    assert(row >= 0l && row < g_rd.nb && long_length(dst) * 4l >= row_bytes, "vk_rdec_land_carry: the row is past the landed rows, or the destination is short of a row")
    host_buf_read(g_rd.hid_host, unsafe(addr<void?>(dst[0])), row_bytes, row * row_bytes)
}

def private rd_fill_head_regions {
    rd_fill_layer_regions(g_rd.head)
    fill_gemv_regions(g_rd.head_m_eh, g_rd.head_eh_blk)
}

def private rd_head_fuse_qkr : bool
    => rd_fuse_gates().fuse_qkr || (g_rd.qk_norm && (g_rd.head.rot != g_rd.head.hs || g_rd.head.vfk || g_rd.head.vnorm))

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]   //! once per region and set epoch
def private rd_record_draft {
    let dim = g_rd.dim
    let l = g_rd.n_layers
    let hb = g_rd.head_norm_base
    var L & = unsafe(g_rd.head)
    rd_fill_head_regions()
    var raw = g_rd.head_draft_cmd[g_rd.region]
    var h = cmd_open(raw, true)
    var one : RdqStamps
    rd_take_stamps(one, g_rdq_n)
    rd_stamps_begin(raw)
    rd_encode_head_cat_eh(raw, h, 1l, "p:upload", "p:draft_", g_rd.s_prologue, L.s_quant_xb)
    rd_encode_attn_head(raw, h, L, l, rd_head_fuse_qkr(), rd_norm_final(), rd_layer_pieces(L, rd_split_pieces(), 1l), 1l, 1u, 0)
    var pcf = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = uint(hb + RDEC_HEAD_FFN * dim), eps = g_rd.eps, ascale = 1.0)
    enc_cls_ar(raw, h, L.s_addr_ffn, pcf, 1l)
    rd_ts(raw, "a:ar1")
    rq_enc(raw, h, L.s_quant_xb2, L.f1, dim)
    rd_ts(raw, "a:rq_f")
    let nxt = hb + RDEC_HEAD_OUT * dim
    rd_encode_ffn(raw, h, L, l, nxt, 1l, 1u, 0)
    if (L.moe) {   //! a routed head's block as a routed trunk layer's: the experts on the shared expert's feed, the combine's residual step
        rd_encode_moe(raw, h, L, l, 1l)
        if (L.moe_g4) {
            var pcg = rd_g4_comb_args(L, l, nxt, L.edown_sum)
            enc_cls_ar_comb_g4(raw, h, L.s_addr_next, pcg, 1l)
        } else {
            var pcc = rd_ar_comb_args(L, nxt)
            enc_cls_ar_comb(raw, h, L.s_addr_next, pcc, 1l)
        }
        rd_ts(raw, "m:ar2")
    } else {
        var pco = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = uint(nxt), eps = g_rd.eps, ascale = 1.0)
        enc_cls_ar(raw, h, L.s_addr_next, pco, 1l)
    }
    rd_encode_draft_pick(raw, h)
    if (!g_rd.log_xfer || !g_rd.carry_live) {   //! the head's own hidden lands whatever the knob says: the draft command copies it wherever the transfer command will not
        vhz_dep(raw, h, VHZ_XB, 0u, true)
        cmd_copy_whole(raw, g_rd.xb_dev, g_rd.hid_host.buf, dim * 4l)
    }
    rd_close_draft(raw, h)
    rd_take_stamps(g_rdq_draft, g_pfq_n)
    rd_put_back_stamps(one)
    g_rd.head_draft_recorded[g_rd.region] = true
}

var private g_rd_sel_draft = false   //! the next landing's selection reads the draft's rows: the rows under the draft cut

[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#vk-draft-rows")]
def private rd_encode_draft_pick(raw : VkCommandBuffer; var h : VkHaz) {
    rq_enc(raw, h, g_rd.s_quant_final, g_rd.cls_fmt_marker, g_rd.dim)
    rd_ts(raw, "t:draft_norm")
    rd_gemv(g_rd.cls_fmt_marker, raw, h, g_rd.cls_set, g_rd.dim, g_rd.draft_rows, 1u, uint(g_rd.vocab))
    rd_ts(raw, "t:draft_cls")
    if (rd_cls_epi_on()) {
        rd_enc_cls_epi(raw, h)
        rd_ts(raw, "t:draft_epi")
    }
    var pcp = ArgmaxArgs(vocab = uint(g_rd.draft_rows))
    enc_cls_argmax_part(raw, h, g_rd.s_pick_part, pcp, RD_PICK_CHUNKS)
    enc_cls_argmax_fin(raw, h, g_rd.s_pick_fin, pcp, 1l)
    rd_ts(raw, "t:draft_pick")
}

def private rd_close_draft(raw : VkCommandBuffer; var h : VkHaz) {
    if (!g_rd.log_xfer) {
        vhz_dep(raw, h, VHZ_LOG, 0u, true)
        cmd_copy_whole(raw, g_rd.logits_dev, g_rd.logits_host.buf, g_rd.vocab * 4l)
        cmd_copy_whole(raw, g_rd.pick_dev, g_rd.pick_host.buf, 4l)
        rd_ts(raw, "t:dma")
    }
    pfq_end(raw)
    cmd_close(raw)
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]   //! once per region and set epoch
def private rd_record_hc_draft {
    let dim = g_rd.dim
    let hc = g_rd.hc_n
    let hcd = hc * dim
    let l = g_rd.n_layers
    let nlfin = rd_norm_final()
    let (_fuse, fuse_qkr) = rd_fuse_gates()
    var L & = unsafe(g_rd.head)
    verify(L.moe, "vk decode: the hyper-connection chain's NextN head is a routed layer")
    rd_fill_head_regions()
    var raw = g_rd.head_draft_cmd[g_rd.region]
    var h = cmd_open(raw, true)
    var one : RdqStamps
    rd_take_stamps(one, g_rdq_n)
    rd_stamps_begin(raw)
    vhz_dep(raw, h, 0u, VHZ_X, true)
    cmd_copy_whole(raw, g_rd.head_cat_host.buf, g_rd.head_cat_in_dev, dim * 4l)
    cmd_copy_range(raw, g_rd.head_cat_host.buf, dim * 4l, g_rd.hccarry_dev, 0l, hcd * 4l)
    vhz_dep(raw, h, 0u, VHZ_COS, true)
    cmd_copy_whole(raw, g_rd.head_cos_host.buf, g_rd.head_cos_dev, g_rd.cos_elems * 4l)
    rd_ts(raw, "p:upload")
    var pce = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = uint(g_rd.head_norm_base + RDEC_HEAD_ENORM * dim), eps = g_rd.eps, ascale = 1.0, row0 = 0u)
    enc_cls_ar(raw, h, g_rd.head_s_cat_ar, pce, 1l)
    var pcn = GkHcNormArgs(dim = uint(dim), hc = uint(hc), woff = uint(g_rd.hc_hnorm_row * hcd), row0 = 0u, eps = g_rd.eps)
    enc_hc_norm_cls(raw, h, g_rd.s_hc_norm_carry, pcn, hc)
    vhz_dep(raw, h, VHZ_XB | VHZ_XB2, VHZ_XB, true)
    rd_encode_hc_cat_eh(raw, h, 1l, true, "p:draft_")
    rd_encode_hc_layer(raw, h, L, l, 1l, false, fuse_qkr, nlfin)
    if (L.experts_host) {
        rd_encode_host_cut(raw, h, L, l, 1l, "")
        pfq_end(raw)
        cmd_close(raw)
        rd_take_stamps(g_rdq_draft, g_pfq_n)
        raw = g_rd.hc_draft_cmd[g_rd.region]
        h = cmd_open(raw, true)
        rd_stamps_begin(raw)
        rd_encode_routed_sum(raw, h, l)
    } else {
        rd_encode_hc_routed(raw, h, L, l, 1l)
    }
    rd_encode_hc_scatter(raw, h, L, true)
    vhz_dep(raw, h, VHZ_X, rd_carry_bit(), true)
    cmd_copy_whole(raw, g_rd.hcres_dev, g_rd.hccarry_out_dev, hcd * 4l)
    if (!g_rd.log_xfer || !g_rd.carry_live) {   // the head's own carry lands whatever the knob says: the command copies it wherever the transfer command will not
        vhz_dep(raw, h, rd_carry_bit(), 0u, true)
        cmd_copy_whole(raw, g_rd.hccarry_out_dev, g_rd.hid_host.buf, hcd * 4l)
    }
    rd_encode_hc_mix(raw, h, g_rd.hc_mtp_site, true)
    rd_encode_draft_pick(raw, h)
    rd_close_draft(raw, h)
    rd_take_stamps(g_rdq_hc_draft_tail, g_pfq_n)
    rd_put_back_stamps(one)
    g_rd.head_draft_recorded[g_rd.region] = true
}

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]   //! per speculative round, reached through the tier's registered seat
def vk_rdec_draft(x : array<float>; token : int64; h : array<float>; cossin : array<float>; row : int64; pick_only : bool; var logits : array<float>; experts : RdecHostExpertsFn) : int64 {
    rd_chain_settle()
    return -1l if (g_rd == null || !g_rd.ready || !g_rd.head_on || !g_rd.carry)
    rd_carry_sync()
    let dim = g_rd.dim
    assert(row >= 0l, "vk_rdec_draft: a negative head row")
    let prof = vk_prof()
    let ts0 = ref_time_ticks()
    var pick : int64
    unsafe {
        if (!g_rd.head_draft_recorded[g_rd.region]) {
            if (g_rd.hc_nextn) {
                rd_record_hc_draft()
            } else {
                rd_record_draft()
            }
        }
        if (rd_emb_on() && !g_rd.hc_nextn) {   //! the embed half off the token's id (the host's row staged for the gather where the call brings none)
            rd_stage_head_id(x, token)
        } else {
            memcpy(g_rd.head_cat_host.mapped, addr<void?>(x[0]), dim * 4l)
        }
        memcpy(reinterpret<void?>(reinterpret<uint8?>(g_rd.head_cat_host.mapped) + dim * 4l), addr<void?>(h[0]), rd_carry_width() * 4l)
        memcpy(g_rd.head_cos_host.mapped, addr<void?>(cossin[0]), g_rd.cos_elems * 4l)
        var tm = reinterpret<TokMeta?>(g_rd.head_tok.mapped)
        tm[0] = TokMeta(pos = uint(row), cnt = uint(row + 1l), parity = 0u, mirbase = 0u, dnslot = uint(g_rd.region))   // the head's region rides the draft command's push
        var cmd = g_rd.head_draft_cmd[g_rd.region]
        let t1 = ref_time_ticks()
        if (g_rd.hc_nextn && g_rd.head.experts_host) {
            submit_wait(cmd)
            invoke(experts, g_rd.n_layers, reinterpret<float const?>(g_rd.hx_host.mapped), reinterpret<float const?>(g_rd.hlog_host.mapped), reinterpret<float?>(g_rd.hacc_host.mapped))
            cmd = g_rd.hc_draft_cmd[g_rd.region]
        }
        g_rd_sel_draft = g_rd.draft_rows < g_rd.vocab
        rd_submit_land(cmd, 1l, pick_only)
        g_rd_sel_draft = false
        let t2 = ref_time_ticks()
        rd_wait_land()
        let t3 = ref_time_ticks()
        pick = rd_land_draft(pick_only, logits)
        if (prof) {
            rdq_host_add(g_rdq_draft_ledger, ts0, t1, t2, t3, ref_time_ticks())
        }
    }
    if (prof) {
        g_rdq_draft_ledger.wall_us += double(get_time_usec(ts0))
        if (g_rdq_draft_ledger.count % 32l == 31l) {
            rdq_host_report(g_rdq_draft_ledger, "draft", 1l)
        }
        if (g_rd.hc_nextn && g_rdq_hc_draft_tail.n > 2u) {
            rdq_sample(g_rdq_draft_ledger, "draft tail", "the NextN head's second segment (the pool holds the last segment's stamps)", g_rdq_hc_draft_tail)
        } elif (!g_rd.hc_nextn && g_rdq_draft.n > 2u) {
            rdq_sample(g_rdq_draft_ledger, "draft", "the NextN head", g_rdq_draft)
        }
    }
    return pick
}

let private RD_UNDRAFTED = -1.0e30   //! a landed draft row's logit past the draft cut: the device scored no such row

[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#vk-draft-rows")]
def private rd_land_draft(pick_only : bool; var logits : array<float>) : int64 {
    let picked = rd_land_one(pick_only, logits)
    let cut = g_rd.draft_rows
    if (!pick_only && g_rd_sel_landed == 0l && cut < g_rd.vocab) {   // the row landed whole: its rows past the cut hold an earlier step's logits
        for (i in range64(cut, g_rd.vocab)) {
            logits[i] = RD_UNDRAFTED
        }
    }
    return picked >= 0l ? picked : rd_landed_pick(0l)
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]   //! once per armed model, behind the rail's latch
def private rd_ensure_v_rail : bool {
    let plain = !g_rd.head_planned   //! a trunk with no head: the rows step with no head row, on the N-row rail alone
    if (!plain && (!g_rd.head_on || !g_rd.carry)) return rd_v_decline("the NextN head is off the device (the load log names why)")
    if (plain && g_rd.ple > 0l && !(g_rd.ple_tok_on && rd_emb_on())) return rd_v_decline("the rows' side input is the host's to gather, and a verify with no head stages none")
    if (g_rd.experts_host) {
        if (g_rd.n_rail == NRail.unasked) {
            g_rd.n_rail = rd_ensure_n_rail() ? NRail.built : NRail.declined
        }
        if (g_rd.n_rail != NRail.built) return rd_v_decline("the N-row rail's leaves declined on this device (its line above)")
    } elif (vk_rdec_token_n_rows() < 2l) {
        return rd_v_decline("the N-row token command declined on this model (its line above)")
    }
    if (g_rd.verify_rows < 2l) return rd_v_decline("the driver was prepared for {g_rd.verify_rows} verify rows (the tier's verify seat was not installed at the load)")
    if (plain) {
        if (g_rd.hybrid && g_rd.roll_dev == 0ul) {
            rd_roll_alloc()
        }
        return true
    }
    let nb = g_rd.nb
    let L & = unsafe(g_rd.head)
    let leaves = (gemv_cls_ensure_n(g_rd.head_eh_fmt, nb) && gemv_cls_ensure_n(L.fq, nb) && gemv_cls_ensure_n(L.fk, nb) && (L.vfk || gemv_cls_ensure_n(L.fv, nb)))
    return leaves || rd_v_decline("a head plane's format (eh_proj {g_rd.head_eh_fmt}, q {L.fq}, k {L.fk}, v {L.fv}) has no N-column GEMV leaf on this device")
}

//! a verify rail's decline, its text kept on the driver for `vk_rdec_verify_why`
[cold_path]
def private rd_v_decline(why : string) : bool {
    g_rd.v_why = why
    return rdec_v_decline(why)
}

//! RdecVerifyWhy: why the armed driver's verify steps fewer than 2 rows of a round ("" where it steps them)
def vk_rdec_verify_why : string {
    return "the whole-model driver is not armed" if (g_rd == null || !g_rd.ready)
    return "" if (vk_rdec_verify_rows() >= 2l)
    return empty(g_rd.v_why) ? "the driver was prepared for {g_rd.verify_rows} verify rows" : g_rd.v_why
}

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]   // per speculative round, reached through the tier's registered seat
def vk_rdec_verify_rows : int64 {
    if (g_rd == null || !g_rd.ready) return 0l
    if (g_rd.v_rail == NRail.unasked) {
        g_rd.v_rail = (g_rd.hc ? rd_ensure_hc_v_rail() : rd_ensure_v_rail()) ? NRail.built : NRail.declined
    }
    return g_rd.v_rail == NRail.built ? g_rd.verify_rows : 0l
}

def private rd_v_idx(n : int64) : int64 => (g_rd.hybrid ? g_rd.region : 0l) * (g_rd.nb + 1l) + n

//! the head's prologue over `nrows` head rows, the draft's and the verify re-warm's one shape: the [embed ; carry] pairs and rope rows up,
//! the norms, the pair's requant, eh_proj with the rows as columns, the attention norm into `norm_set`, its feed requant through `rq_set`;
//! stamps `{pfx}cat` / `eh` / `attnorm` behind `upload_stamp` ("" for none)
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def private rd_encode_head_cat_eh(raw : VkCommandBuffer; var h : VkHaz; nrows : int64; upload_stamp, pfx : string; var norm_set : VkDescriptorSet; var rq_set : VkDescriptorSet) {
    let dim = g_rd.dim
    let hb = uint(g_rd.head_norm_base)
    let row_bytes = dim * 4l
    let L & = unsafe(g_rd.head)
    if (rd_emb_on()) {
        rd_emb_enc(raw, h, g_rd.s_tok_emb, nrows, 1.0)   // unscaled, as `forward_mtp` embeds
        vhz_dep(raw, h, VHZ_X, VHZ_X, true)
        cmd_copy_rows(raw, g_rd.x_dev, 0l, row_bytes, g_rd.head_cat_in_dev, 0l, 2l * row_bytes, row_bytes, nrows)
        vhz_dep(raw, h, 0u, VHZ_X, true)
        cmd_copy_range(raw, g_rd.head_cat_host.buf, row_bytes, g_rd.head_cat_in_dev, row_bytes, row_bytes)
    } else {
        vhz_dep(raw, h, 0u, VHZ_X, true)
        cmd_copy_whole(raw, g_rd.head_cat_host.buf, g_rd.head_cat_in_dev, 2l * row_bytes * nrows)
    }
    vhz_dep(raw, h, 0u, VHZ_COS, true)
    cmd_copy_whole(raw, g_rd.head_cos_host.buf, g_rd.head_cos_dev, g_rd.cos_elems * 4l * nrows)
    if (!empty(upload_stamp)) {
        rd_ts(raw, upload_stamp)
    }
    if (nrows > 1l) {
        vhz_dep(raw, h, VHZ_XB, VHZ_X, true)
        cmd_copy_rows(raw, g_rd.xb_dev, 0l, row_bytes, g_rd.head_cat_in_dev, 3l * row_bytes, 2l * row_bytes, row_bytes, nrows - 1l)
    }
    for (i in range64(nrows)) {   // a row pair a head row: the norms differ between the pair's halves, so each half takes its own dispatch
        var pce = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = hb + uint(RDEC_HEAD_ENORM * dim), eps = g_rd.eps, ascale = 1.0, row0 = uint(2l * i))
        enc_cls_ar(raw, h, g_rd.head_s_cat_ar, pce, 1l)
        var pch = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = hb + uint(RDEC_HEAD_HNORM * dim), eps = g_rd.eps, ascale = 1.0, row0 = uint(2l * i + 1l))
        enc_cls_ar(raw, h, g_rd.head_s_cat_ar, pch, 1l)
    }
    rq_enc(raw, h, g_rd.head_s_cat_rq, g_rd.head_eh_fmt, 2l * dim * nrows)
    rd_ts(raw, "{pfx}cat")
    rd_gemv(g_rd.head_eh_fmt, raw, h, g_rd.head_s_eh, 2l * dim, dim, uint(nrows), uint(dim))
    rd_ts(raw, "{pfx}eh")
    var pca = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = hb + uint(RDEC_HEAD_ATT * dim), eps = g_rd.eps, ascale = 1.0)
    enc_cls_ar(raw, h, norm_set, pca, nrows)
    rq_enc(raw, h, rq_set, L.fq, dim * nrows)
    rd_ts(raw, "{pfx}attnorm")
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def private rd_encode_verify_warm(raw : VkCommandBuffer; var h : VkHaz; nrows : int64) {
    var L & = unsafe(g_rd.head)
    rd_encode_head_cat_eh(raw, h, nrows, "", "t:warm_", g_rd.head_s_hx_ar, g_rd.head_s_cat_rq)
    rd_encode_attn_head(raw, h, L, g_rd.n_layers, rd_head_fuse_qkr(), rd_norm_final(), rd_layer_pieces(L, rd_split_pieces(), nrows), nrows, uint(nrows), 0, true, "t:warm_")
}

//! the verify command at `n` rows: whole into `v_cmd` (its unsplit twin beside it), or, from `seg0` on, the split command's segments
//! (`hc-verify-rows`) - once per row count, region and set epoch
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def private rd_record_verify(n : int64; seg0 : int64 = -1l) {
    rd_fill_gemv_regions_all()
    if (!g_rd.v_plain) {
        rd_fill_head_regions()
    }
    rd_ensure_n_sets()
    if (long_length(g_rdq_verify) <= n) {
        rd_verify_stamps_room(n)
    }
    if (seg0 >= 0l) {
        rd_with_form_stamps() {
            rd_encode_token(g_rd.v_seg[seg0], n, rd_split_pieces(), true, seg0)
            rd_take_stamps(g_rdq_verify[n], g_pfq_n)
        }
        return
    }
    let vi = rd_v_idx(n)
    rd_with_form_stamps() {
        rd_encode_token(g_rd.v_cmd[vi], n, rd_split_pieces(), true)
        rd_take_stamps(g_rdq_verify[n], g_pfq_n)
        if (g_rd.unsplit_on) {
            rd_encode_token(g_rd.v_cmd_unsplit[vi], n, 1l, true)
            rd_take_stamps(g_rdq_verify_unsplit[n], g_pfq_n)
        }
    }
    g_rd.v_recorded[vi] = true
}

//! once a driver: the split command's verify segments, `nseg` per (region, row count), and their recorded flags
[cold_path]
def private rd_v_seg_alloc() {
    if (g_rd.nseg == 0l) {
        rd_host_segments_setup(*g_rd)
    }
    let slots = g_rd.regions * (g_rd.nb + 1l)
    alloc_cmds(g_rd.v_seg, slots * g_rd.nseg, true)
    g_rd.v_seg_recorded |> reserve(slots)
    g_rd.v_seg_recorded |> resize(slots)
}

//! once a driver: the split command's N-row token segments, `nseg` per row count
[cold_path]
def private rd_n_seg_alloc() {
    alloc_cmds(g_rd.n_seg, (g_rd.nb + 1l) * g_rd.nseg, true)
}

//! the segments slot of the selected region's verify at `n` rows
def private rd_v_seg_slot(n : int64) : int64 => g_rd.region * (g_rd.nb + 1l) + n

//! the first segment of the selected region's verify at `n` rows, recorded on its first use through `record`
def private rd_v_seg_first(n : int64; record : block<(seg0 : int64) : void>) : int64 {
    if (long_length(g_rd.v_seg) == 0l) {
        rd_v_seg_alloc()
    }
    let slot = rd_v_seg_slot(n)
    let seg0 = slot * g_rd.nseg
    if (!g_rd.v_seg_recorded[slot]) {
        invoke(record, seg0)
        g_rd.v_seg_recorded[slot] = true
    }
    return seg0
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def private rd_ensure_hc_v_rail : bool {
    let plain = !g_rd.head_planned
    if (!plain && (!g_rd.head_on || !g_rd.carry || !g_rd.hc_nextn)) return rd_v_decline("the NextN head is off the chain (the load log names why)")
    if (g_rd.verify_rows < 2l) return rd_v_decline("the driver was prepared for {g_rd.verify_rows} verify rows (the tier's verify seat was not installed at the load)")
    if (plain && g_rd.roll_dev == 0ul && g_rd.ring_roll_dev == 0ul) {   // a trunk with no head made no rollback copies at the load: the states' and the ring's, here
        rd_roll_alloc()
    }
    if (g_rd.ngram && g_rd.ring_roll_dev == 0ul) return rd_v_decline("the n-gram ring has no rollback copy (the driver was prepared with no verify rows to roll back)")
    if (vk_rdec_token_n_rows() < 2l) return rd_v_decline("the N-row rail declined on this model (its line above); the hyper-connection verify is built on it")
    rd_ensure_n_sets()
    let nb = g_rd.nb
    let q8 = int(KqFmt.q8)
    if (!gemv_cls_ensure_n(q8, nb)) return rd_v_decline("the q8 mixer planes have no {nb}-column GEMV leaf on this device")
    return true if (plain)
    let L & = unsafe(g_rd.head)
    if (!gemv_cls_ensure_n(g_rd.head_eh_fmt, g_rd.hc_n * nb)) return rd_v_decline("the head's eh_proj format {g_rd.head_eh_fmt} has no {g_rd.hc_n * nb}-column GEMV leaf on this device")
    if (!gemv_cls_ensure_n(L.fq, nb)) return rd_v_decline("the head's q format {L.fq} has no {nb}-column GEMV leaf on this device")
    if (!gemv_cls_ensure_n(L.fk, nb)) return rd_v_decline("the head's k format {L.fk} has no {nb}-column GEMV leaf on this device")
    if (!(L.vfk || gemv_cls_ensure_n(L.fv, nb))) return rd_v_decline("the head's v format {L.fv} has no {nb}-column GEMV leaf on this device")
    return true
}

//! the verify's rows are not this driver's: logged once a model, the verify declines
[cold_path]
def private rd_v_rows_mismatch(n : int64) : bool {
    if (!g_rd.v_rows_said) {
        g_rd.v_rows_said = true
        to_log(LOG_WARNING, "dasLLAMA vulkan resident: a verify of {n} rows against the {g_rd.verify_rows} the driver was prepared for - the verify declines\n")
    }
    return false
}

var private g_rd_v_dev_ids = false   //! a command queued ahead of the next verify writes its draft rows' ids into the staging

//! whether the N-row verify takes its draft rows' ids off the device: it gathers the rows itself, on the plain rail
def vk_rdec_verify_takes_dev_ids : bool => g_rd != null && g_rd.ready && !g_rd.hc && rd_emb_on() && vk_rdec_verify_rows() >= 2l

//! the next verify's draft rows gather off ids a command ahead of it on the queue copies into `g_rd.tok_ids_host` from word 1:
//! the host stages row 0's id alone, since a host write after that copy would undo it
def vk_rdec_verify_dev_ids {
    g_rd_v_dev_ids = true
}

//! the verify's rows up: the host's rows, or - `ids` not empty - every row's token id, the trunk row and the head's embed half gathered off it
def private rd_verify_stage(x, cossin, hcos : array<float>; ids : array<int64>; pos, n : int64; plain : bool = false) {
    let r = g_rd.region
    let par = g_rd.hybrid ? g_rd.dn_parity[r] : 0
    unsafe {
        if (empty(ids)) {
            memcpy(g_rd.x_host.mapped, addr<void?>(x[0]), g_rd.dim * 4l * n)
        } else {
            var idp = reinterpret<uint?>(g_rd.tok_ids_host.mapped)
            let staged = g_rd_v_dev_ids ? 1l : n
            g_rd_v_dev_ids = false
            for (i in range64(staged)) {
                idp[i] = uint(ids[i])
            }
            g_rdec_nrow_emb_gathered += n
            g_rdec_head_emb_gathered += plain ? 0l : n
        }
        memcpy(g_rd.cos_host.mapped, addr<void?>(cossin[0]), g_rd.cos_elems * 4l * n)
        var tm = reinterpret<TokMeta?>(g_rd.tok_meta.mapped)
        for (i in range64(n)) {
            tm[i] = TokMeta(pos = uint(pos + i), cnt = uint(pos + i + 1l), parity = g_rd.hybrid ? uint(par ^ int(i & 1l)) : 0u,
                mirbase = uint(r * g_rd.mir_units), dnslot = uint(r))
        }
        if (!plain) {
            memcpy(g_rd.head_cos_host.mapped, addr<void?>(hcos[0]), g_rd.cos_elems * 4l * n)
            var hm = reinterpret<TokMeta?>(g_rd.head_tok.mapped)
            for (i in range64(n)) {
                hm[i] = TokMeta(pos = uint(pos - 1l + i), cnt = uint(pos + i), parity = 0u, mirbase = uint(r * g_rd.mir_units), dnslot = uint(r))
            }
        }
    }
}

def private rd_verify_land(n, width : int64; picks_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>; plain : bool = false) {
    if (!picks_only && g_rd_sel_landed == 0l) {
        host_buf_read(g_rd.logits_host, unsafe(addr<void?>(logits[0])), g_rd.vocab * 4l * n)
    }
    if (!plain || g_rd.carry_live) {   //! a trunk with no head lands no carry row
        host_buf_read(g_rd.hid_host, unsafe(addr<void?>(hid[0])), width * 4l * n)
    }
    for (i in range64(n)) {
        picks[i] = rd_landed_pick(i)
    }
}

def private rd_verify_close(n : int64; guard : bool) {
    let r = g_rd.region
    g_rd.tokens_served += n
    if (guard) {
        rd_logits_guard(unsafe(reinterpret<float const?>(g_rd.logits_host.mapped)), g_rd.vocab)
    }
    if (g_rd.hybrid) {
        for (_i in range64(n)) {
            rd_dn_advance_parity(r)
        }
        g_rd.roll_region = g_rd.roll_dev != 0ul ? r : -1l
        g_rd.roll_vrows = n
        if (r < long_length(g_rd.roll_grp_rows)) {
            g_rd.roll_grp_rows[r] = 0l   // the region's own verify is the one a reject rolls back
        }
    }
}

def private rd_token_close(ts0 : int64; guard : bool) {
    g_rd.tokens_served++
    if (guard) {
        rd_logits_guard(unsafe(reinterpret<float const?>(g_rd.logits_host.mapped)), g_rd.vocab)
    }
    if (g_rd.tokens_served == 8l) {
        rd_warmup_check(get_time_nsec(ts0) / 1000l)
    }
    if (g_rd.hybrid) {
        rd_dn_advance_parity(g_rd.region)
    }
}

def private rd_submit_wait(var cmd : VkCommandBuffer; n : int64; picks_only, prof : bool) : tuple<t1 : int64; t2 : int64; t3 : int64> {
    let t1 = prof ? ref_time_ticks() : 0l
    rd_submit_land(cmd, n, picks_only)
    let t2 = prof ? ref_time_ticks() : 0l
    rd_wait_land()
    let t3 = prof ? ref_time_ticks() : 0l
    return (t1 = t1, t2 = t2, t3 = t3)
}

def private rd_run_host_segments(var cmds : array<VkCommandBuffer>; seg0 : int64; host : block<(l : int64) : void>) : int64 {
    var host_us = 0l
    for (seg in range64(g_rd.nseg - 1l)) {
        var cmd = cmds[seg0 + seg]
        submit_wait(cmd)
        let th = ref_time_ticks()
        invoke(host, g_rd.seg_layer[seg])
        host_us += get_time_nsec(th) / 1000l
    }
    return host_us
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]   //! per speculative round, reached through the tier's registered seat
def private rd_hc_verify(x, cossin, hemb, hcos, h0, side : array<float>; pos, n : int64; pick_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>; experts : RdecHostExpertsRowsFn) : bool {
    if (g_rd.v_rail == NRail.unasked) {
        g_rd.v_rail = rd_ensure_hc_v_rail() ? NRail.built : NRail.declined
    }
    return false if (g_rd.v_rail != NRail.built)
    return rd_v_rows_mismatch(n) if (n < 2l || n > g_rd.verify_rows)
    let plain = empty(hcos)
    return false if (!plain && !g_rd.head_on)
    if (plain != g_rd.v_plain) {
        rd_v_plain_turn(plain)
    }
    rd_carry_sync()
    let dim = g_rd.dim
    let hcd = g_rd.hc_n * dim
    verify((plain || pos >= 1l) && long_length(logits) >= n * g_rd.vocab && long_length(picks) >= n && (plain || (long_length(hid) >= n * hcd && long_length(h0) >= hcd)),
        "vk_rdec_verify: a verify below row 1 (the head's first row is pos - 1), or a landing short of its rows")
    verify(!g_rd.ngram || long_length(side) >= n * g_rd.ngram_ind, "vk_rdec_verify: the side rows are short of the verify's rows")
    if (long_length(g_rdq_verify) <= n) {
        rd_verify_stamps_room(n)
    }
    let seg0 = rd_v_seg_first(n) $(s0 : int64) {
        rd_record_hc_verify(n, s0)
    }
    let guard = rd_guard_rows(g_rd.tokens_served, n)
    let picks_only = pick_only && !guard
    rd_sel_guard(guard)
    g_rd_verify_landed_logits = !picks_only && !g_rd_sel_ask
    let prof = vk_prof()
    let ts0 = ref_time_ticks()
    let noids : array<int64>   //! the hyper-connection chain gathers no row on the device
    rd_verify_stage(x, cossin, hcos, noids, pos, n, plain)
    unsafe {
        if (!plain) {
            memcpy(g_rd.hemb_host.mapped, addr<void?>(hemb[0]), dim * 4l * n)
            memcpy(reinterpret<void?>(reinterpret<uint8?>(g_rd.head_cat_host.mapped) + dim * 4l), addr<void?>(h0[0]), hcd * 4l)
        }
        if (g_rd.ngram) {
            rd_stage_side(side, n)
        }
        let t1 = ref_time_ticks()
        let host_us = rd_run_host_segments(g_rd.v_seg, seg0) $(l : int64) {
            invoke(experts, l, reinterpret<float const?>(g_rd.hx_host.mapped), reinterpret<float const?>(g_rd.hlog_host.mapped), reinterpret<float?>(g_rd.hacc_host.mapped), 0l, n)
        }
        let t_seg = ref_time_ticks()
        var last = g_rd.v_seg[seg0 + g_rd.nseg - 1l]
        let t = rd_submit_wait(last, n, picks_only, prof)
        rd_verify_land(n, hcd, picks_only, logits, picks, hid, plain)
        if (prof) {
            rdq_host_add(g_rdq_verify_ledger, ts0, t1, t.t1, t.t3, ref_time_ticks())
            g_rdq_verify_ledger.submit_us -= rdq_segments_add(g_rdq_verify_ledger, t1, t_seg, host_us)
        }
    }
    rd_verify_close(n, guard)
    if (prof) {
        g_rdq_verify_ledger.wall_us += double(get_time_usec(ts0))
        if (g_rdq_verify[n].n > 2u) {
            if (g_rdq_verify_ledger.count % 32l == 31l) {
                rdq_host_report(g_rdq_verify_ledger, "verify", n)
            }
            rdq_sample(g_rdq_verify_ledger, "verify", rd_layer_census_words(), g_rdq_verify[n])
        } else {
            g_rdq_verify_ledger.count++
            if (g_rdq_verify_ledger.count % 32l == 0l) {
                rdq_host_report(g_rdq_verify_ledger, "verify", n)
            }
        }
    }
    return true
}

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]   //! per speculative round, reached through the tier's registered seat
def vk_rdec_verify(x, cossin, hemb, hcos, h0, side : array<float>; ids : array<int64>; pos, n : int64; pick_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>; experts : RdecHostExpertsRowsFn) : bool {
    rd_chain_settle()
    if (g_rd != null && g_rd.ready && g_rd.hc) {
        return rd_hc_verify(x, cossin, hemb, hcos, h0, side, pos, n, pick_only, logits, picks, hid, experts)
    }
    return rd_v_rows_mismatch(n) if (n < 2l || n > vk_rdec_verify_rows())
    let plain = empty(hcos)   //! no head rope rows: a block drafter's round steps the trunk rows alone
    return false if (!plain && !g_rd.head_on)
    if (plain != g_rd.v_plain) {
        rd_v_plain_turn(plain)
    }
    rd_carry_sync()
    let dim = g_rd.dim
    verify((plain || pos >= 1l) && long_length(logits) >= n * g_rd.vocab && long_length(picks) >= n && (plain || long_length(hid) >= n * dim),
        "vk_rdec_verify: a verify below row 1 (the head's first row is pos - 1), or a landing short of its rows")
    let vi = rd_v_idx(n)
    let segmented = g_rd.experts_host
    var seg0 = -1l
    if (segmented) {
        seg0 = rd_v_seg_first(n) $(s0 : int64) {
            rd_record_verify(n, s0)
        }
    } elif (!g_rd.v_recorded[vi]) {
        rd_record_verify(n)
    }
    let unsplit = !segmented && g_rd.unsplit_on && pos + n - 1l < RD_UNSPLIT_POS
    let guard = rd_guard_rows(g_rd.tokens_served, n)
    let picks_only = pick_only && !guard
    rd_sel_guard(guard)
    g_rd_verify_landed_logits = !picks_only && !g_rd_sel_ask
    let prof = vk_prof()
    let ts0 = ref_time_ticks()
    let gather = rd_emb_on()   //! the recorded command gathers the trunk rows and the head's embed halves off the rows' ids
    verify(!gather || long_length(ids) >= n, "vk_rdec_verify: the device gathers the rows, and the call brings no id a row")
    let noids : array<int64>
    rd_verify_stage(x, cossin, hcos, gather ? ids : noids, pos, n, plain)
    if (!plain) {
        unsafe {
            let cat = reinterpret<uint8?>(g_rd.head_cat_host.mapped)
            if (!gather) {
                for (i in range64(n)) {
                    memcpy(reinterpret<void?>(cat + 2l * i * dim * 4l), addr<void?>(hemb[i * dim]), dim * 4l)
                }
            }
            memcpy(reinterpret<void?>(cat + dim * 4l), addr<void?>(h0[0]), dim * 4l)
        }
    }
    var host_us = 0l
    var cmd : VkCommandBuffer
    let t_seg0 = ref_time_ticks()
    if (segmented) {
        unsafe {
            host_us = rd_run_host_segments(g_rd.v_seg, seg0) $(l : int64) {
                invoke(experts, l, reinterpret<float const?>(g_rd.hx_host.mapped), reinterpret<float const?>(g_rd.hlog_host.mapped), reinterpret<float?>(g_rd.hacc_host.mapped), 0l, n)
            }
        }
        cmd = g_rd.v_seg[seg0 + g_rd.nseg - 1l]
    } else {
        cmd = unsplit ? g_rd.v_cmd_unsplit[vi] : g_rd.v_cmd[vi]
    }
    let t_seg = ref_time_ticks()
    let t = rd_submit_wait(cmd, n, picks_only, prof)
    rd_verify_land(n, dim, picks_only, logits, picks, hid, plain)
    if (prof) {
        rdq_host_add(g_rdq_verify_ledger, ts0, t.t1, t.t2, t.t3, ref_time_ticks())
        if (segmented) {
            g_rdq_verify_ledger.memcpy_us -= rdq_segments_add(g_rdq_verify_ledger, t_seg0, t_seg, host_us)
        }
    }
    if (unsplit) {
        g_rd.unsplit_served += n
    }
    rd_verify_close(n, guard)
    if (prof) {
        g_rdq_verify_ledger.wall_us += double(get_time_usec(ts0))
        if (g_rdq_verify_ledger.count % 32l == 31l) {
            rdq_host_report(g_rdq_verify_ledger, "verify", n)
        }
        if (unsplit && g_rdq_verify_unsplit[n].n > 2u) {
            rdq_sample(g_rdq_verify_ledger, "verify", rd_layer_census_words(), g_rdq_verify_unsplit[n])
        } elif (!unsplit && g_rdq_verify[n].n > 2u) {
            rdq_sample(g_rdq_verify_ledger, "verify", rd_layer_census_words(), g_rdq_verify[n])
        }
    }
    return true
}

//! the rollback rows a joint verify of `rows` rows past its streams' last needs: the plane grows to them once, and the
//! commands that copy into it record again
[cold_path]
def private rd_roll_room(rows : int64) {
    return if (rows <= g_rd.roll_rows || g_rd.roll_row_bytes == 0l)
    to_log(LOG_INFO, "dasLLAMA vulkan resident: the verify's rollback plane grows to {rows} rows ({g_rd.roll_row_bytes * rows / 1048576l} MB) for the streams' joint verify\n")
    g_rd.roll_dev = make_device_buf(g_rd.roll_row_bytes * rows)
    g_rd.roll_rows = rows
    fill(g_rd.v_seg_recorded, false)
    g_rd.vj_sig |> clear()
}

//! the joint verify's rows staged: every row's token block names its stream's region and its own position, the head's a
//! position below; a stream's first head row takes the stream's own carry
def private rd_verify_stage_groups(x, cossin, hemb, hcos, h0, side : array<float>; total : int64; plain : bool) {
    let dim = g_rd.dim
    let hcd = g_rd.hc_n * dim
    unsafe {
        memcpy(g_rd.x_host.mapped, addr<void?>(x[0]), dim * 4l * total)
        memcpy(g_rd.cos_host.mapped, addr<void?>(cossin[0]), g_rd.cos_elems * 4l * total)
        if (!plain) {
            memcpy(g_rd.head_cos_host.mapped, addr<void?>(hcos[0]), g_rd.cos_elems * 4l * total)
            memcpy(g_rd.hemb_host.mapped, addr<void?>(hemb[0]), dim * 4l * total)
            memcpy(g_rd.h0_host.mapped, addr<void?>(h0[0]), hcd * 4l * g_rd_grp_n)
        }
        if (g_rd.ngram) {
            rd_stage_side(side, total)
        }
        var tm = reinterpret<TokMeta?>(g_rd.tok_meta.mapped)
        var hm = reinterpret<TokMeta?>(g_rd.head_tok.mapped)
        for (g in range64(g_rd_grp_n)) {
            let r = g_rd_grp_region[g]
            let pos0 = uint(g_rd_grp_pos[g])
            let par = g_rd.hybrid ? g_rd.dn_parity[r] : 0
            for (i in range64(g_rd_grp_rows[g])) {
                let row = g_rd_grp_off[g] + i
                let pos = pos0 + uint(i)
                tm[row] = TokMeta(pos = pos, cnt = pos + 1u, parity = g_rd.hybrid ? uint(par ^ int(i & 1l)) : 0u,
                    mirbase = uint(r * g_rd.mir_units), dnslot = uint(r))
                if (!plain) {
                    hm[row] = TokMeta(pos = pos - 1u, cnt = pos, parity = 0u, mirbase = uint(r * g_rd.mir_units), dnslot = uint(r))
                }
            }
        }
    }
}

//! several streams' speculative rows in one command of the chain, each stream's rows a group in every plane and `h0` a pre-draft carry a stream; false = each stream verifies its own
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-groups")]   //! per joint round, reached through the tier's registered seat
def vk_rdec_verify_groups(x, cossin, hemb, hcos, h0, side : array<float>; regions, poss, rows : array<int64>; pick_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>) : bool {
    rd_chain_settle()
    return false if (g_rd == null || !g_rd.ready || !g_rd.hc)
    if (g_rd.v_rail == NRail.unasked) {
        g_rd.v_rail = rd_ensure_hc_v_rail() ? NRail.built : NRail.declined
    }
    let plain = empty(hcos)
    return false if (g_rd.v_rail != NRail.built || !g_rd.hybrid || (!plain && !g_rd.head_on))
    if (long_length(g_rd.v_seg) == 0l) {
        rd_v_seg_alloc()
    }
    return false if (g_rd.nseg != 1l)
    let ng = long_length(regions)
    var total = 0l
    for (g in range64(ng)) {
        return false if (rows[g] < 1l || rows[g] > g_rd.verify_rows || poss[g] < 1l)
        total += rows[g]
    }
    return false if (ng < 2l || ng > 16l || total > g_rd.nb)
    if (plain != g_rd.v_plain) {
        rd_v_plain_turn(plain)
    }
    rd_carry_sync()
    let dim = g_rd.dim
    let hcd = g_rd.hc_n * dim
    verify(long_length(logits) >= total * g_rd.vocab && long_length(picks) >= total && (plain || (long_length(hid) >= total * hcd && long_length(h0) >= ng * hcd)),
        "vk_rdec_verify_groups: a landing or the carries short of the streams' rows")
    verify(!g_rd.ngram || long_length(side) >= total * g_rd.ngram_ind, "vk_rdec_verify_groups: the side rows are short of the streams' rows")
    rd_roll_room(total - ng)
    if (g_rd.h0_host.buf == 0ul) {
        rd_vj_arm(hcd)
    }
    let tv0 = ref_time_ticks()
    g_rd_grp_n = ng
    var off = 0l
    for (g in range64(ng)) {
        g_rd_grp_region[g] = regions[g]
        g_rd_grp_pos[g] = poss[g]
        g_rd_grp_rows[g] = rows[g]
        g_rd_grp_off[g] = off
        off += rows[g]
    }
    var cmd = rd_vj_cmd(ng, total)
    let guard = rd_guard_rows(g_rd.tokens_served, total)
    let picks_only = pick_only && !guard
    rd_sel_guard(guard)
    g_rd_verify_landed_logits = !picks_only && !g_rd_sel_ask
    rd_verify_stage_groups(x, cossin, hemb, hcos, h0, side, total, plain)
    rd_submit_land(cmd, total, picks_only)
    rd_wait_land()
    rd_verify_land(total, hcd, picks_only, logits, picks, hid, plain)
    g_rd.tokens_served += total
    if (guard) {
        rd_logits_guard(unsafe(reinterpret<float const?>(g_rd.logits_host.mapped)), g_rd.vocab)
    }
    for (g in range64(ng)) {
        let r = regions[g]
        for (_i in range64(rows[g])) {
            rd_dn_advance_parity(r)
        }
        g_rd.roll_grp_rows[r] = g_rd.roll_dev != 0ul ? rows[g] : 0l
        g_rd.roll_grp_base[r] = g_rd_grp_off[g] - g
        g_rd.roll_grp_off[r] = g_rd_grp_off[g]
    }
    g_rd.roll_region = -1l
    g_rd_grp_n = 0l
    g_rd_vj_us += get_time_nsec(tv0) / 1000l
    g_rd_vj_rows += total
    g_rd_vj_n++
    if (g_rd_vj_n % 64l == 0l) {
        rd_vj_say()
    }
    return true
}

//! the verify turns to its plain form (no head warm) or back: every command recorded under the other form is forgotten - the
//! single stream's, the segments' and the joint verify's layouts
[cold_path]
def private rd_v_plain_turn(plain : bool) {
    g_rd.v_plain = plain
    fill(g_rd.v_recorded, false)
    fill(g_rd.v_seg_recorded, false)
    g_rd.vj_sig |> clear()
}

//! the chain's verify of `n` rows recorded into its segments from `seg0`: a row count's first use
[cold_path]
def private rd_record_hc_verify(n, seg0 : int64) {
    rd_with_form_stamps() {
        rd_record_hc_segments_n(n, true, g_rd.v_seg, seg0)
        rd_take_stamps(g_rdq_verify[n], g_pfq_n)
    }
}

//! the verify's stamp lists reach `n` rows
[cold_path]
def private rd_verify_stamps_room(n : int64) {
    g_rdq_verify |> resize(n + 1l)
    g_rdq_verify_unsplit |> resize(n + 1l)
}

//! the joint verify's first use: the streams' carry staging, a region's rollback words and the layouts' commands
[cold_path]
def private rd_vj_arm(hcd : int64) {
    g_rd.h0_host = make_host_buf(16l * hcd * 4l, false, [cached = true])
    g_rd.roll_grp_rows |> resize(g_rd.regions)
    g_rd.roll_grp_base |> resize(g_rd.regions)
    g_rd.roll_grp_off |> resize(g_rd.regions)
    alloc_cmds(g_rd.vj_seg, RD_VJ_SLOTS, true)
}

//! the layouts' words and their last-used ticks, made where none stand
[cold_path]
def private rd_vj_slots_room {
    g_rd.vj_sig |> resize(RD_VJ_SLOTS * RD_VJ_SIG)
    g_rd.vj_used |> resize(RD_VJ_SLOTS)
}

//! the layout of `ng` groups over `total` rows recorded into `slot`, its words kept
[cold_path]
def private rd_vj_record(slot, ng, total : int64) {
    rd_with_form_stamps() {
        rd_record_hc_segments_n(total, true, g_rd.vj_seg, slot)
        rd_take_stamps(g_rdq_vj, g_pfq_n)
    }
    let b = slot * RD_VJ_SIG
    g_rd.vj_sig[b] = ng
    for (g in range64(ng)) {
        g_rd.vj_sig[b + 1l + 2l * g] = g_rd_grp_region[g]
        g_rd.vj_sig[b + 2l + 2l * g] = g_rd_grp_rows[g]
    }
    g_rd_vj_records++
}

[cold_path]   //! once every 64 joint verifies
def private rd_vj_say {
    to_log(LOG_INFO, "vk_rdec joint verify over {g_rd_vj_n}: {g_rd_vj_us / g_rd_vj_n} us a verify of {float(g_rd_vj_rows) / float(g_rd_vj_n)} rows, {g_rd_vj_records} layouts recorded\n")
}

//! the N-row command of the hyper-connection chain recorded at `nrows` rows: its first use
[cold_path]
def private rd_record_hc_token_n(nrows : int64) {
    if (g_rd.nseg == 0l) {
        rd_host_segments_setup(*g_rd)
    }
    verify(g_rd.nseg == 1l, "vk_rdec_token_n: the hyper-connection chain steps several streams' rows where no layer's experts are the host's")
    rd_ensure_n_sets()
    verify(gemv_cls_ensure_n(int(KqFmt.q8), g_rd.nb), "vk_rdec_token_n: the q8 mixer planes need the device's N-column GEMV leaf")
    rd_with_form_stamps() {
        rd_record_hc_segments_n(nrows, false, g_rd.cmd_n, nrows, true)
        rd_take_stamps(g_rdq_nrow, g_pfq_n)
    }
    g_rd.tok_n_recorded[nrows] = true
}

let private RD_VJ_SLOTS = 16l   //! the joint verify's recorded layouts kept
let private RD_VJ_SIG = 33l     //! a layout's words: the groups, then a region and its rows a group

var private g_rd_vj_n = 0l
var private g_rd_vj_us = 0l
var private g_rd_vj_rows = 0l
var private g_rd_vj_records = 0l

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-groups")]
def private rd_vj_cmd(ng, total : int64) : VkCommandBuffer {
    if (long_length(g_rd.vj_sig) == 0l) {
        rd_vj_slots_room()
    }
    var slot = -1l
    var lru = 0l
    for (i in range64(RD_VJ_SLOTS)) {
        let b = i * RD_VJ_SIG
        var same = g_rd.vj_sig[b] == ng
        for (g in range64(ng)) {
            break if (!same)
            same = g_rd.vj_sig[b + 1l + 2l * g] == g_rd_grp_region[g] && g_rd.vj_sig[b + 2l + 2l * g] == g_rd_grp_rows[g]
        }
        if (same) {
            slot = i
            break
        }
        if (g_rd.vj_used[i] < g_rd.vj_used[lru]) {
            lru = i
        }
    }
    g_rd.vj_tick++
    if (slot < 0l) {
        slot = lru
        rd_vj_record(slot, ng, total)
    }
    g_rd.vj_used[slot] = g_rd.vj_tick
    return g_rd.vj_seg[slot]
}

let RD_JOINT_STREAMS = 2l   //! the streams whose rounds one joint verify carries: four streams' whole-depth rows read under the plain batched step

[hot_path, arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-tick-streams")]   //! per tick of several streams, reached through the tier's registered seat
def vk_rdec_tick_streams : int64 {
    return 0l if (g_rd == null || !g_rd.ready || !g_rd.hc)   // no word off a hyper-connection chain: the reading is that chain's
    let joint = g_rd.hybrid && (g_rd.head_on || !g_rd.head_planned) && !g_rd.experts_host && g_rd.regions > 1l
    return joint ? RD_JOINT_STREAMS : 1l
}

var private g_rd_verify_landed_logits = false   //! the last served verify landed its rows' logits: every round without the pick ask, and a guard round under it

//! Whether the last served verify landed the rows' logits (the tier's `landed_logits` seat): a guard round under the pick ask lands them for the over-commit check
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]   // per speculative round, reached through the tier's registered seat
def vk_rdec_verify_landed_logits : bool => g_rd_verify_landed_logits

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback")]   //! per rejected round, reached through the tier's registered seat
def vk_rdec_rollback(a : int64) : bool {
    rd_chain_settle()
    return false if (g_rd == null || !g_rd.ready || !g_rd.hybrid || g_rd.roll_dev == 0ul)
    let r = g_rd.region
    let grouped = r < long_length(g_rd.roll_grp_rows) && g_rd.roll_grp_rows[r] > 0l
    let vrows = grouped ? g_rd.roll_grp_rows[r] : g_rd.roll_vrows
    let base = grouped ? g_rd.roll_grp_base[r] : 0l
    let row0 = grouped ? g_rd.roll_grp_off[r] : 0l
    return false if ((!grouped && r != g_rd.roll_region) || a < 0l || base + a >= g_rd.roll_rows || a + 1l >= vrows)
    let src = (base + a) * g_rd.roll_row_bytes
    batch_cmd_one_shot() $(raw : VkCommandBuffer) {
        for (L in g_rd.layers) {
            continue if (!L.recurrent)
            let st & = unsafe(L.dn[r])
            cmd_copy_range(raw, g_rd.roll_dev, src + L.roll_off, st.state_dev, st.state_byte_off, st.slot_state_bytes)
            cmd_copy_range(raw, g_rd.roll_dev, src + L.roll_off + st.slot_state_bytes, st.smalls_dev, st.hist_off * 4l, 2l * st.ring_image_bytes)
        }
        if (g_rd.ring_roll_dev != 0ul) {
            let rb = rd_ngram_ring_bytes()
            cmd_copy_range(raw, g_rd.ring_roll_dev, r * rb, g_rd.plehist_dev, r * rb, rb)
            cmd_full_barrier(raw)
            var h = VkHaz()
            let hcd = g_rd.hc_n * g_rd.dim
            var pcm = PleCommitArgs(dim = uint(g_rd.dim), hc = uint(g_rd.hc_n), nrows = uint(g_rd.ngram_nrows), rows = uint(a + 1l), row0 = uint(row0))
            enc_ple_commit_cls(raw, h, g_rd.s_ple_commit, pcm, (hcd * (a + 1l) + 255l) / 256l)
        }
    }
    for (_i in range64(vrows - a - 1l)) {
        rd_dn_advance_parity(r)
    }
    if (grouped) {
        g_rd.roll_grp_rows[r] = 0l
    } else {
        g_rd.roll_region = -1l
    }
    return true
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def rd_snap_alloc {
    var off = 0l
    for (l in range64(long_length(g_rd.layers))) {
        var L & = unsafe(g_rd.layers[l])
        continue if (!L.recurrent)
        L.snap_off = off
        off += L.dn[0].slot_state_bytes + 2l * L.dn[0].ring_image_bytes
    }
    if (g_rd.ngram) {
        g_rd.snap_ring_off = off
        off += rd_ngram_ring_bytes()
    }
    g_rd.snap_row_bytes = off
    let rows = g_rd.regions * int64(rdec_dn_snaps())
    g_rd.snap_par |> resize(rows)
    if (off > 0l) {
        g_rd.snap_dev = make_device_buf(off * rows)
    }
}

//! the selected region's recurrent state - every slot and ring pair - into its checkpoint row `slot`, the region's parity beside it
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]   //! once per checkpoint stop, reached through the tier's registered seat
def vk_rdec_dn_snap_save(slot : int64) : bool {
    rd_chain_settle()
    return false if (g_rd == null || !g_rd.ready || !g_rd.hybrid || slot < 0l || slot >= int64(rdec_dn_snaps()))
    if (g_rd.snap_dev == 0ul) {
        rd_snap_alloc()
    }
    return false if (g_rd.snap_dev == 0ul)
    let r = g_rd.region
    let row = r * int64(rdec_dn_snaps()) + slot
    let dst = row * g_rd.snap_row_bytes
    batch_cmd_one_shot() $(raw : VkCommandBuffer) {
        for (L in g_rd.layers) {
            continue if (!L.recurrent)
            let st & = unsafe(L.dn[r])
            cmd_copy_range(raw, st.state_dev, st.state_byte_off, g_rd.snap_dev, dst + L.snap_off, st.slot_state_bytes)
            cmd_copy_range(raw, st.smalls_dev, st.hist_off * 4l, g_rd.snap_dev, dst + L.snap_off + st.slot_state_bytes, 2l * st.ring_image_bytes)
        }
        if (g_rd.ngram) {
            let rb = rd_ngram_ring_bytes()
            cmd_copy_range(raw, g_rd.plehist_dev, r * rb, g_rd.snap_dev, dst + g_rd.snap_ring_off, rb)
        }
    }
    g_rd.snap_par[row] = g_rd.dn_parity[r]
    return true
}

//! the n-gram conv ring's bytes a region: `ngram_nrows` rows of hc x dim floats
def private rd_ngram_ring_bytes() : int64 => g_rd.ngram_nrows * g_rd.hc_n * g_rd.dim * 4l

//! checkpoint row `slot`'s n-gram conv ring (the live region's where `slot` < 0) read back into `host` (`RdecDnSnapRingFn`)
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def vk_rdec_dn_snap_ring(slot : int64; var host : float?) : bool {
    rd_chain_settle()
    return false if (g_rd == null || !g_rd.ready || !g_rd.ngram || slot >= int64(rdec_dn_snaps()) || (slot >= 0l && g_rd.snap_dev == 0ul))
    let rb = rd_ngram_ring_bytes()
    var stage = make_host_buf(rb, false, [cached = true])
    if (slot < 0l) {
        readback_range(g_rd.plehist_dev, VHZ_DNSM, g_rd.region * rb, stage, host, rb)
    } else {
        readback_range(g_rd.snap_dev, VHZ_DNSM, (g_rd.region * int64(rdec_dn_snaps()) + slot) * g_rd.snap_row_bytes + g_rd.snap_ring_off, stage, host, rb)
    }
    destroy_host_buf(stage)
    return true
}

//! checkpoint row `slot` back into the selected region's slots and ring pairs, the region's parity the row's
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]   //! once per adoption, reached through the tier's registered seat
def vk_rdec_dn_snap_load(slot : int64) : bool {
    rd_chain_settle()
    return false if (g_rd == null || !g_rd.ready || !g_rd.hybrid || g_rd.snap_dev == 0ul || slot < 0l || slot >= int64(rdec_dn_snaps()))
    let r = g_rd.region
    let row = r * int64(rdec_dn_snaps()) + slot
    let src = row * g_rd.snap_row_bytes
    batch_cmd_one_shot() $(raw : VkCommandBuffer) {
        for (L in g_rd.layers) {
            continue if (!L.recurrent)
            let st & = unsafe(L.dn[r])
            cmd_copy_range(raw, g_rd.snap_dev, src + L.snap_off, st.state_dev, st.state_byte_off, st.slot_state_bytes)
            cmd_copy_range(raw, g_rd.snap_dev, src + L.snap_off + st.slot_state_bytes, st.smalls_dev, st.hist_off * 4l, 2l * st.ring_image_bytes)
        }
        if (g_rd.ngram) {
            let rb = rd_ngram_ring_bytes()
            cmd_copy_range(raw, g_rd.snap_dev, src + g_rd.snap_ring_off, g_rd.plehist_dev, r * rb, rb)
        }
    }
    if (g_rd.dn_parity[r] != g_rd.snap_par[row]) {
        rd_dn_advance_parity(r)
    }
    return true
}

//! the N-row landing: each row's logits at its pointer, or - where the pointer is null - its pick into `picks` (-1 on a landed row)
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private rd_land_rows_n(lrows : array<float?>; var picks : array<int64>; nrows : int64) {
    let row_bytes = g_rd.vocab * 4l
    var src = unsafe(reinterpret<uint8?>(g_rd.logits_host.mapped))
    var rowptrs = unsafe(addr<float ??>(lrows[0]))   // the row pointers as a raw pointer: the lanes' lambda captures no array
    for (i in range64(nrows)) {
        picks[i] = lrows[i] == null ? rd_landed_pick(i) : -1l
    }
    let jobs = min(int(nrows), get_dispatch_lanes())
    maybe_parallel_for(0, int(nrows), jobs) $(rb, re) {
        unsafe {
            for (i in range(rb, re)) {
                continue if (rowptrs[i] == null)
                memcpy(reinterpret<void?>(rowptrs[i]), reinterpret<void?>(src + int64(i) * row_bytes), row_bytes)
            }
        }
    }
}

//! the N-row command's rows under the device gather: a row's token id where `ids` carries one - its token row and, where the side
//! rows gather (`ple_tok_on`), its side row off the tables - else `EMB_ID_HOST` with the row's `x` row and side row staged
def private rd_stage_rows_ids(x, ple : array<float>; ids : array<int64>; nrows : int64) {
    let dim = g_rd.dim
    let w = g_rd.n_layers * g_rd.ple
    let side = g_rd.ple > 0l && g_rd.ple_tok_on
    unsafe {
        var idp = reinterpret<uint?>(g_rd.tok_ids_host.mapped)
        for (i in range64(nrows)) {
            let id = i < long_length(ids) ? ids[i] : -1l
            if (id >= 0l) {
                idp[i] = uint(id)
                g_rdec_nrow_emb_gathered++
                if (side) {
                    g_rdec_nrow_gathered++
                }
                continue
            }
            verify(long_length(x) >= (i + 1l) * dim, "vk_rdec_token_n: a row without its id brings no token row")
            idp[i] = EMB_ID_HOST
            memcpy(reinterpret<void?>(reinterpret<float?>(g_rd.tok_xh_host.mapped) + i * dim), addr<void?>(x[i * dim]), dim * 4l)
            if (side) {
                verify(long_length(ple) >= (i + 1l) * w, "vk_rdec_token_n: a row without its id brings no side row")
                memcpy(reinterpret<void?>(reinterpret<float?>(g_rd.ple_host.mapped) + i * w), addr<void?>(ple[i * w]), w * 4l)
            }
        }
    }
}

//! the N-row submit: `nrows` rows through one command, each row's logits landed at its own pointer, or - where the
//! pointer is null - the row's argmax id alone into `picks` (`RdecTokenNFn`)
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-rows-each")]
def vk_rdec_token_n(x : array<float>; cossin : array<float>; ple : array<float>; ple_raw : bool; ids : array<int64>; poss : array<int64>; cnts : array<int64>; regs : array<int64>; nrows : int64; lrows : array<float?>; var picks : array<int64>; experts : RdecHostExpertsRowsFn) {
    rd_chain_settle()
    assert(g_rd != null && g_rd.ready, "vk_rdec_token_n before prepare/set_cls")
    verify(long_length(picks) >= nrows, "vk_rdec_token_n: fewer pick slots than rows")
    verify(nrows >= 2l && nrows <= g_rd.nb, "vk_rdec_token_n: the row count is outside the per-row planes (a one-row step is the one-row command's: its region rides the push, the N-row rows' ride TokMeta)")
    verify(long_length(lrows) >= nrows, "vk_rdec_token_n: fewer logits rows than rows")
    verify(g_rd.ple <= 0l || (g_rd.ple_tok_on && long_length(ids) >= nrows) || long_length(ple) >= g_rd.n_layers * g_rd.ple * nrows,
        "vk_rdec_token_n: the per-layer-embedding rows are short")
    var all_pick = true   //! every row wants its argmax alone: the logits never leave the device
    for (i in range64(nrows)) {
        all_pick = all_pick && lrows[i] == null
    }
    assert(g_rd.ple <= 0l || ple_raw == g_rd.ple_gpu, "vk_rdec_token_n: raw per-layer-embedding rows without the projection on device, or finished rows with it")
    rd_carry_sync()
    let nsplit = rd_split_pieces()
    let segmented = g_rd.experts_host && !g_rd.hc   //! a host layer cuts the command: its segments run around the host's sums
    if (segmented && long_length(g_rd.n_seg) == 0l) {
        rd_n_seg_alloc()
    }
    let seg0 = nrows * g_rd.nseg
    if (!g_rd.tok_n_recorded[nrows] && g_rd.hc) {
        rd_record_hc_token_n(nrows)
    } elif (!g_rd.tok_n_recorded[nrows] && segmented) {
        rd_fill_gemv_regions_all()
        rd_ensure_n_sets()
        rd_record_n_form(g_rd.n_seg[seg0], nrows, nsplit, RdForm.split, false, seg0)
        g_rd.tok_n_recorded[nrows] = true
    } elif (!g_rd.tok_n_recorded[nrows]) {
        rd_fill_gemv_regions_all()
        rd_ensure_n_sets()
        rd_record_n_form(g_rd.cmd_n[nrows], nrows, nsplit, RdForm.split)
        if (g_rd.unsplit_on) {
            rd_record_n_form(g_rd.cmd_n_unsplit[nrows], nrows, 1l, RdForm.unsplit)
        }
        g_rd.tok_n_recorded[nrows] = true
    }
    var maxpos = 0l
    for (i in range64(nrows)) {
        maxpos = max(maxpos, poss[i])
    }
    //! the rows' form is the batch's furthest row's: the unsplit twin while every row sits under RD_UNSPLIT_POS, the split
    //! form past it at every span (the ruler reads the wide form slower at four rows, ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split)
    let unsplit = !segmented && !g_rd.hc && g_rd.unsplit_on && maxpos < RD_UNSPLIT_POS
    let form = unsplit ? RdForm.unsplit : RdForm.split
    let prof = vk_prof()
    let ts0 = ref_time_ticks()
    unsafe {
        if (g_rd.hc && g_rd.ngram) {
            rd_stage_side(ple, nrows)
        }
        if (rd_emb_on() && !g_rd.hc) {
            rd_stage_rows_ids(x, ple, ids, nrows)
        } else {
            verify(long_length(x) >= g_rd.dim * nrows, "vk_rdec_token_n: the rows are short, and no table on the device gathers them")
            memcpy(g_rd.x_host.mapped, addr<void?>(x[0]), g_rd.dim * 4l * nrows)
        }
        memcpy(g_rd.cos_host.mapped, addr<void?>(cossin[0]), g_rd.cos_elems * 4l * nrows)
        if (g_rd.ple > 0l && !g_rd.ple_tok_on) {
            memcpy(g_rd.ple_host.mapped, addr<void?>(ple[0]), g_rd.n_layers * g_rd.ple * 4l * nrows)
        }
        var tm = reinterpret<TokMeta?>(g_rd.tok_meta.mapped)
        for (i in range64(nrows)) {
            tm[i] = TokMeta(pos = uint(poss[i]), cnt = uint(cnts[i]), parity = g_rd.hybrid ? uint(g_rd.dn_parity[regs[i]]) : 0u,
                mirbase = uint(regs[i] * g_rd.mir_units), dnslot = uint(regs[i]))
        }
        var cmd = unsplit ? g_rd.cmd_n_unsplit[nrows] : g_rd.cmd_n[nrows]
        if (segmented) {
            rd_run_host_segments(g_rd.n_seg, seg0) $(l : int64) {
                invoke(experts, l, reinterpret<float const?>(g_rd.hx_host.mapped), reinterpret<float const?>(g_rd.hlog_host.mapped), reinterpret<float?>(g_rd.hacc_host.mapped), 0l, nrows)
            }
            cmd = g_rd.n_seg[seg0 + g_rd.nseg - 1l]
        }
        let t = rd_submit_wait(cmd, nrows, all_pick, prof)
        rd_land_rows_n(lrows, picks, nrows)
        if (prof) {
            rdq_host_add(g_rdq_token_ledger, ts0, t.t1, t.t2, t.t3, ref_time_ticks())
        }
    }
    g_rd.tokens_served += nrows
    if (unsplit) {
        g_rd.unsplit_served += nrows
    }
    if (g_rd.hybrid) {
        for (i in range64(nrows)) {
            rd_dn_advance_parity(regs[i])
        }
    }
    if (prof) {   // the ledger reads the N-row command's stamps apart from the one-row command's: a switch between them restarts the averages
        g_rdq_token_ledger.wall_us += double(get_time_usec(ts0))
        if (g_rdq_token_ledger.count % 32l == 31l) {
            rdq_host_report(g_rdq_token_ledger, "step", nrows)
        }
        if (g_rdq_token_ledger.count > 0l && (!g_rdq_form_n || form != g_rdq_attn_form)) {
            rdq_form_switch(form, maxpos)
        }
        g_rdq_form_n = true
        g_rdq_attn_form = form
        if (unsplit && g_rdq_nrow_unsplit.n > 2u) {
            rdq_sample(g_rdq_token_ledger, "token", rd_layer_census_words(), g_rdq_nrow_unsplit)
        } elif (!unsplit && g_rdq_nrow.n > 2u) {
            rdq_sample(g_rdq_token_ledger, "token", rd_layer_census_words(), g_rdq_nrow)
        }
    }
}

//! The short window's peel on a recurrent model: `nrows` consecutive rows of the selected region from `pos` (`x`, `cossin` a row
//! each) through the in-order rows command - every recurrent layer steps the rows one after another in the region's slot, each
//! row's ring image the one the row before it wrote - and the last row's logits into `logits`
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-peel")]   //! per short window, reached through the tier's registered seat
def vk_rdec_token_seq(x : array<float>; cossin : array<float>; pos, nrows : int64; var logits : array<float>) {
    rd_chain_settle()
    assert(g_rd != null && g_rd.ready, "vk_rdec_token_seq before prepare/set_cls")
    verify(nrows >= 2l && nrows <= g_rd.nb && long_length(logits) >= g_rd.vocab, "vk_rdec_token_seq: the row count is outside the per-row planes, or the logits row is short")
    rd_carry_sync()
    let nsplit = rd_split_pieces()
    if (!g_rd.tok_seq_recorded[nrows]) {
        rd_fill_gemv_regions_all()
        rd_ensure_n_sets()
        rd_record_n_form(g_rd.cmd_seq[nrows], nrows, nsplit, RdForm.split, true)
        if (g_rd.unsplit_on) {
            rd_record_n_form(g_rd.cmd_seq_unsplit[nrows], nrows, 1l, RdForm.unsplit, true)
        }
        g_rd.tok_seq_recorded[nrows] = true
    }
    let r = g_rd.region
    let unsplit = g_rd.unsplit_on && pos + nrows - 1l < RD_UNSPLIT_POS
    let par = g_rd.hybrid ? g_rd.dn_parity[r] : 0
    unsafe {
        memcpy(g_rd.x_host.mapped, addr<void?>(x[0]), g_rd.dim * 4l * nrows)
        memcpy(g_rd.cos_host.mapped, addr<void?>(cossin[0]), g_rd.cos_elems * 4l * nrows)
        var tm = reinterpret<TokMeta?>(g_rd.tok_meta.mapped)
        for (i in range64(nrows)) {
            tm[i] = TokMeta(pos = uint(pos + i), cnt = uint(pos + i + 1l), parity = g_rd.hybrid ? uint(par ^ int(i & 1l)) : 0u,
                mirbase = uint(r * g_rd.mir_units), dnslot = uint(r))
        }
    }
    g_rd_seq_lrows |> resize(nrows)
    g_rd_seq_picks |> resize(nrows)
    for (i in range64(nrows)) {
        g_rd_seq_lrows[i] = i == nrows - 1l ? unsafe(addr(logits[0])) : null
    }
    var cmd = unsplit ? g_rd.cmd_seq_unsplit[nrows] : g_rd.cmd_seq[nrows]
    rd_submit_wait(cmd, nrows, false, vk_prof())
    rd_land_rows_n(g_rd_seq_lrows, g_rd_seq_picks, nrows)
    g_rd.tokens_served += nrows
    g_rd.pf_head_rows = 0l   //! the in-order rows warm no head row: the head's rows the chain counted are another call's
    if (g_rd.hybrid) {
        for (_i in range64(nrows)) {
            rd_dn_advance_parity(r)
        }
    }
}

var private @scratch g_rd_seq_lrows : array<float?>
var private @scratch g_rd_seq_picks : array<int64>

//! layer `l`'s mirror rows [row0, row0 + nrows) up from the host cache `kp` / `vp` (from row 0), `l == n_layers` the NextN head; the
//! session codec matches the mirror codec (the arm gate), so the rows byte-copy
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-head-prompt-warm")]   //! per batch-decode row and per prefill, reached through the tier's registered seat
def vk_rdec_kv_sync(l, row0, nrows : int64; kp : uint8 const?; vp : uint8 const?) {
    rd_chain_settle()
    assert(g_rd != null, "vk_rdec_kv_sync before prepare")
    assert(l < g_rd.n_layers || (l == g_rd.n_layers && g_rd.head_on), "vk_rdec_kv_sync: a layer past the trunk, or a head row on a driver without the head")
    return if (nrows <= 0l)
    let L & = unsafe(l == g_rd.n_layers ? g_rd.head : g_rd.layers[l])
    return if (L.mir_idx < 0l)
    let rowb = rd_kv_row_units(L.kvd) * kv_unit_bytes(g_rd.kv_dt)
    let slab = rd_slab(L)
    rd_ring_runs(L, row0, nrows) $(p0, n : int64) {
        let base = rd_mir_row(L, p0) * kv_unit_bytes(g_rd.kv_dt)
        unsafe {
            upload_region_at(slab.k, base, kp + p0 * rowb, n * rowb)
            upload_region_at(slab.v, base, vp + p0 * rowb, n * rowb)
        }
    }
}

//! layer `l`'s mirror rows [row0, row0 + nrows) back into the host cache `kp` / `vp` (from row 0), `l == n_layers` the NextN head,
//! KV_READBACK_ROWS rows a submit - the hydration rail, the batch decode's row writeback and the head's pass
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-head-prompt-warm")]   //! per layer per batch-decode row, reached through the tier's registered seat
def vk_rdec_kv_read(l, row0, nrows : int64; var kp : uint8?; var vp : uint8?) {
    rd_chain_settle()
    assert(g_rd != null, "vk_rdec_kv_read before prepare")
    assert(l < g_rd.n_layers || (l == g_rd.n_layers && g_rd.head_on), "vk_rdec_kv_read: a layer past the trunk, or a head row on a driver without the head")
    return if (nrows <= 0l)
    let L & = unsafe(l == g_rd.n_layers ? g_rd.head : g_rd.layers[l])
    return if (L.mir_idx < 0l)
    let rowb = rd_kv_row_units(L.kvd) * kv_unit_bytes(g_rd.kv_dt)
    var raw = alloc_transient_cmd()   // re-recorded per chunk (the pool allows reset), freed below
    rd_ring_runs(L, row0, nrows) $(r0, nr : int64) {
        var p0 = 0l
        while (p0 < nr) {
            let rows = min(KV_READBACK_ROWS, nr - p0)
            let bytes = rows * rowb
            let off = rd_mir_row(L, r0 + p0) * kv_unit_bytes(g_rd.kv_dt)
            record_submit_wait(raw, false) $(r : VkCommandBuffer) {
                let slab = rd_slab(L)
                cmd_copy_range(r, slab.k, off, g_rd.kv_readback.buf, 0l, bytes)
                cmd_copy_range(r, slab.v, off, g_rd.kv_readback.buf, bytes, bytes)
            }
            unsafe {
                memcpy(reinterpret<void?>(kp + (r0 + p0) * rowb), g_rd.kv_readback.mapped, bytes)
                memcpy(reinterpret<void?>(vp + (r0 + p0) * rowb), reinterpret<uint8?>(g_rd.kv_readback.mapped) + bytes, bytes)
            }
            p0 += rows
        }
    }
    free_transient_cmd(raw)
}

let private POOL_XFER_CAP = 256l * 1024l * 1024l   //! the pool staging's ceiling: a move past it runs in batches of this size

let private QSA_POOL_ROWS = 16384l   //! the rows a pool dispatch takes: a workgroup a row, under the device's workgroup count

//! indexer layer `L`'s blocks that positions [row0, row0 + nrows) of the selected region complete, pooled a batch of rows a dispatch
def private rd_qsa_pool_layer_rows(raw : VkCommandBuffer; var h : VkHaz; L : RLayer; row0, nrows : int64) {
    var p0 = 0l
    while (p0 < nrows) {
        let n = min(QSA_POOL_ROWS, nrows - p0)
        var pa = rd_qsa_args(L, n, false, row0 + p0)   // the rows' positions off the push: the set's token block is bound and unread
        enc_qsa_pool_cls(raw, h, g_rd.qsa_keys[L.qsa_slot].pool, pa, n)
        p0 += n
    }
}

//! the blocks positions [row0, row0 + nrows) of the selected region complete, pooled off the raw keys the region holds: the token
//! command's own pool kernel over the rows, so a moved session's pooled keys are the ones its own steps wrote
def private rd_qsa_pool_rows(row0, nrows : int64) {
    cmd_one_shot() $(raw : VkCommandBuffer; var h : VkHaz) {
        for (L in g_rd.layers) {
            continue if (L.qsa_slot < 0l)
            rd_qsa_pool_layer_rows(raw, h, L, row0, nrows)
        }
        if (g_rd.qsa_head_slot >= 0l) {
            rd_qsa_pool_layer_rows(raw, h, g_rd.head, row0, nrows)
        }
    }
}

//! The selected region's raw indexer keys of positions [row0, row0 + nrows) moved to `keys` (`up` false) or from it - a slot after a
//! slot, the plane's own order - a copy a slot through the pool's staging; an up-move then pools the blocks its rows complete
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]   //! once per K/V move, reached through the tier's registered seat
def vk_rdec_qsa_rows(row0, nrows : int64; var keys : uint16?; up : bool) : bool {
    rd_chain_settle()
    return false if (g_rd == null || !g_rd.ready || !g_rd.qsa)
    return true if (nrows <= 0l)
    assert(row0 >= 0l && row0 + nrows <= g_rd.qsa_seq, "vk_rdec_qsa_rows: rows past the indexer planes")
    let hs = g_rd.qsa_hs
    let slots = g_rd.qsa_slots
    let cap = max(POOL_XFER_CAP / (slots * hs * 2l), 1l)   // rows a batch
    var p0 = 0l
    while (p0 < nrows) {
        let n = min(cap, nrows - p0)
        let run = n * hs * 2l   // a slot's bytes of the batch
        if (g_rd.pool_xfer.bytes < slots * run) {
            if (g_rd.pool_xfer.bytes > 0l) {
                destroy_host_buf(g_rd.pool_xfer)
            }
            g_rd.pool_xfer = make_host_buf(slots * run, false, [cached = true])
        }
        var stage = unsafe(reinterpret<uint8?>(g_rd.pool_xfer.mapped))
        if (up) {
            for (slot in range64(slots)) {
                unsafe {
                    memcpy(reinterpret<void?>(stage + slot * run), reinterpret<void?>(keys + (slot * nrows + p0) * hs), run)
                }
            }
        }
        batch_cmd_one_shot() $(raw : VkCommandBuffer) {
            for (slot in range64(slots)) {
                let at = (g_rd.region * g_rd.qsa_seq + row0 + p0) * hs * 2l
                if (up) {
                    cmd_copy_range(raw, g_rd.pool_xfer.buf, slot * run, g_rd.qsa_raw_dev[slot], at, run)
                } else {
                    cmd_copy_range(raw, g_rd.qsa_raw_dev[slot], at, g_rd.pool_xfer.buf, slot * run, run)
                }
            }
        }
        if (!up) {
            for (slot in range64(slots)) {
                unsafe {
                    memcpy(reinterpret<void?>(keys + (slot * nrows + p0) * hs), reinterpret<void?>(stage + slot * run), run)
                }
            }
        }
        p0 += n
    }
    if (up) {
        rd_qsa_pool_rows(row0, nrows)
    }
    return true
}
var private @scratch g_pool_xfer_runs : array<RdecKvSpan>

//! The selected region's mirror rows of every span moved to (`up` = false) or from the host in one submit a batch of up to
//! `POOL_XFER_CAP` bytes, where a span a call would move as a submit each (`vk_rdec_kv_read`): a pooled opening is many short page runs
[cold_path, arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]   //! once per pool move, reached through the tier's registered seat
def vk_rdec_kv_xfer(var spans_in : array<RdecKvSpan>; up : bool) : bool {
    rd_chain_settle()
    return false if (g_rd == null || !g_rd.ready)
    g_pool_xfer_runs |> clear()   //! each span cut to the runs its rows sit in back to back (`rd_ring_runs`)
    g_pool_xfer_runs |> reserve(length(spans_in))
    for (sp in spans_in) {
        let L & = unsafe(sp.l == g_rd.n_layers ? g_rd.head : g_rd.layers[sp.l])
        rd_ring_runs(L, sp.row0, sp.nrows) $(p0, n : int64) {
            g_pool_xfer_runs |> push(RdecKvSpan(l = sp.l, row0 = p0, nrows = n, kp = sp.kp, vp = sp.vp))
        }
    }
    let spans & = g_pool_xfer_runs
    var i = 0
    while (i < length(spans)) {
        var j = i
        var bytes = 0l
        while (j < length(spans)) {
            let L & = unsafe(spans[j].l == g_rd.n_layers ? g_rd.head : g_rd.layers[spans[j].l])
            let b = L.mir_idx < 0l ? 0l : 2l * spans[j].nrows * rd_kv_row_units(L.kvd) * kv_unit_bytes(g_rd.kv_dt)
            break if (j > i && bytes + b > POOL_XFER_CAP)
            bytes += b
            j ++
        }
        if (g_rd.pool_xfer.bytes < bytes) {
            if (g_rd.pool_xfer.bytes > 0l) {
                destroy_host_buf(g_rd.pool_xfer)
            }
            g_rd.pool_xfer = make_host_buf(bytes, false, [cached = true])
        }
        pool_xfer_batch(spans, i, j, up)
        i = j
    }
    g_pool_xfer_runs |> clear()
    return true
}

//! spans `[i, j)` through the staging in one submit: host rows into it before the copies up, out of it after the copies down
def private pool_xfer_batch(spans : array<RdecKvSpan>; i, j : int; up : bool) {
    if (up) {
        pool_xfer_host(spans, i, j, true)
    }
    batch_cmd_one_shot() $(raw : VkCommandBuffer) {
        pool_xfer_walk(spans, i, j) $(sp : RdecKvSpan; off, bytes, _rowb : int64) {
            let L & = unsafe(sp.l == g_rd.n_layers ? g_rd.head : g_rd.layers[sp.l])
            let slab = rd_slab(L)
            let at = rd_mir_row(L, sp.row0) * kv_unit_bytes(g_rd.kv_dt)   //! a span the xfer cut to a ring's run (`rd_ring_runs`)
            if (up) {
                cmd_copy_range(raw, g_rd.pool_xfer.buf, off, slab.k, at, bytes)
                cmd_copy_range(raw, g_rd.pool_xfer.buf, off + bytes, slab.v, at, bytes)
            } else {
                cmd_copy_range(raw, slab.k, at, g_rd.pool_xfer.buf, off, bytes)
                cmd_copy_range(raw, slab.v, at, g_rd.pool_xfer.buf, off + bytes, bytes)
            }
        }
    }
    if (!up) {
        pool_xfer_host(spans, i, j, false)
    }
}

var private @scratch g_pool_xfer_offs : array<int64>
var private @scratch g_pool_xfer_rowb : array<int64>
var private @scratch g_pool_xfer_at : array<int>

//! spans `[i, j)` between their host rows and the staging, a share of the spans a lane: one thread's memcpy is the move's floor
def private pool_xfer_host(spans : array<RdecKvSpan>; i, j : int; up : bool) {
    let base = unsafe(reinterpret<uint8?>(g_rd.pool_xfer.mapped))
    g_pool_xfer_offs |> clear()
    g_pool_xfer_rowb |> clear()
    pool_xfer_walk(spans, i, j) $(_sp : RdecKvSpan; off, _bytes, rowb : int64) {
        g_pool_xfer_offs |> push(off)
        g_pool_xfer_rowb |> push(rowb)
    }
    g_pool_xfer_at |> clear()   //! the span each walked entry is: the walk skips a span with no mirror slab
    for (s in range(i, j)) {
        let L & = unsafe(spans[s].l == g_rd.n_layers ? g_rd.head : g_rd.layers[spans[s].l])
        if (L.mir_idx >= 0l) {
            g_pool_xfer_at |> push(s)
        }
    }
    let k = length(g_pool_xfer_at)
    return if (k == 0)
    let sp0 = unsafe(addr<RdecKvSpan?>(spans[0]))   //! the lanes' lambda captures no array
    let at0 = unsafe(addr<int?>(g_pool_xfer_at[0]))
    let off0 = unsafe(addr<int64?>(g_pool_xfer_offs[0]))
    let rowb0 = unsafe(addr<int64?>(g_pool_xfer_rowb[0]))
    maybe_parallel_for(0, k, min(k, get_dispatch_lanes())) $(b, e) {
        unsafe {
            for (q in range(b, e)) {
                let sp & = sp0[at0[q]]
                let off = off0[q]
                let rowb = rowb0[q]
                let bytes = sp.nrows * rowb
                if (up) {
                    memcpy(reinterpret<void?>(base + off), reinterpret<void?>(sp.kp + sp.row0 * rowb), bytes)
                    memcpy(reinterpret<void?>(base + off + bytes), reinterpret<void?>(sp.vp + sp.row0 * rowb), bytes)
                } else {
                    memcpy(reinterpret<void?>(sp.kp + sp.row0 * rowb), reinterpret<void?>(base + off), bytes)
                    memcpy(reinterpret<void?>(sp.vp + sp.row0 * rowb), reinterpret<void?>(base + off + bytes), bytes)
                }
            }
        }
    }
}

//! each span of `[i, j)` with a mirror slab, its staging offset, its K side's bytes and its row's bytes
def private pool_xfer_walk(spans : array<RdecKvSpan>; i, j : int; blk : block<(sp : RdecKvSpan; off, bytes, rowb : int64) : void>) {
    var off = 0l
    for (k in range(i, j)) {
        let L & = unsafe(spans[k].l == g_rd.n_layers ? g_rd.head : g_rd.layers[spans[k].l])
        continue if (L.mir_idx < 0l)
        let rowb = rd_kv_row_units(L.kvd) * kv_unit_bytes(g_rd.kv_dt)
        let bytes = spans[k].nrows * rowb
        invoke(blk, spans[k], off, bytes, rowb)
        off += 2l * bytes
    }
}

// ===== deltanet decode step (npos == 1 through the same MoeGpuDnFn) =====
// One pre-recorded submit per layer per token: qkv+z GEMVs into a SHARED y buffer -> the fused
// step kernel -> out GEMV -> y DMA. State/ring stay device-resident; flush/invalidate = the seams.

[cold_path]
def private ensure_dnd_state {
    if (g_gpu.dnd_ready) {
        return
    }
    ensure_dn_state()   // pulls in ffn/batch state: batch_cmd + the dn staging bufs
    g_gpu.dnd_bg = make_host_buf(DND_BG_BYTES, false)
    g_gpu.dnd_oq_dev = make_device_buf(DND_OQ_BYTES)
    g_gpu.dnd_os_dev = make_device_buf(DND_OS_BYTES)
    g_gpu.dnd_of_dev = make_device_buf(DND_OQ_BYTES * 4l)
    g_gpu.dnd_ready = true
    to_log(LOG_INFO, "dasLLAMA vulkan tier: deltanet decode step engaged\n")
}

// create one layer's step chain: per-layer state/smalls buffers, the three sets, the once-filled
// GEMV metas (dn stacks never serve FFN GEMVs, so their host metas are ours to pin), and the
// warm cmd — per token only acts/β/γ refresh and the cmd resubmits as-is.
def private dn_step_args(cd, kd, nkh, ds, dconv : int64; eps : float) : DnStepArgs {
    return DnStepArgs(cd = uint(cd), kd = uint(kd), nkh = uint(nkh), ds = uint(ds),
        dconv = uint(dconv), beta_off = uint(DN_SM_BETA), g_off = uint(vk_dn_sm_g()),
        taps_off = uint(vk_dn_sm_taps()), wnorm_off = uint(vk_dn_sm_wnorm()), a_off = uint(vk_dn_sm_a()),
        dt_off = uint(vk_dn_sm_dt()), hist_off = uint(vk_dn_sm_hist()),
        eps = eps, qscale = 1.0 / sqrt(float(ds)))
}

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner"), unused_argument(histp)]
def vk_dn_step_flush(l : int64; var stp : float?; var histp : float?) {
    if (g_gpu == null || !g_gpu.dnd_ready) {
        return
    }
    if (g_rd != null && g_rd.hybrid && l < long_length(g_rd.layers) && g_rd.layers[l].recurrent) {
        var L & = unsafe(g_rd.layers[l])
        for (st in L.dn) {
            if (dn_slot_holds(st.own, stp)) {
                dnd_send_home(st)
            }
        }
    }
}

//! the owner's state goes back to the host where it has a host copy the device advanced past, and the slot is free
def private dnd_send_home(var st : DnStep) {
    if (dn_slot_writes_back(st.own)) {
        dnd_flush_down(st)
    }
    dnd_drop_slot(st)
}

def private dnd_drop_slot(var st : DnStep) {
    dn_slot_drop(st.own)
}

def private dnd_flush_down(st : DnStep) {
    batch_cmd_one_shot() $(raw : VkCommandBuffer) {
        cmd_copy_range(raw, st.state_dev, st.state_byte_off, g_gpu.dn_state_host.buf, 0l, st.slot_state_bytes)
        cmd_copy_range(raw, st.smalls_dev, st.hist_off * 4l + int64(st.own.parity) * st.ring_image_bytes,
            g_gpu.dn_tail_host.buf, 0l, st.ring_image_bytes)
    }
    unsafe {
        rdn_state_from_mapped(reinterpret<float?>(st.own.state_addr), g_gpu.dn_state_host.mapped, st.slot_state_bytes, g_rd.dn_state_f16)
        memcpy(reinterpret<void?>(st.own.hist_addr), g_gpu.dn_tail_host.mapped, st.ring_image_bytes)
    }
}

//! A copy of every listed recurrent layer's state and ring in the selected region - its live slots (`slot` -1), its slots as a
//! parked claim left them, its owner gone (-2), or its checkpoint row `slot` at the row's parity - through the pool staging in one submit, the region left as it stands, the slots' owner,
//! validity and dirt with it: the host pool's copy of a device-home stream's state. False where a slot or the row holds none.
[cold_path, arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]   //! once per pooled checkpoint, reached through the tier's registered seat
def vk_rdec_dn_peek(slot : int64; dsts : array<RdecDnDst>) : bool {
    rd_chain_settle()
    return false if (g_rd == null || !g_rd.ready || !g_rd.hybrid || empty(dsts) || slot >= int64(rdec_dn_snaps()) || (slot >= 0l && g_rd.snap_dev == 0ul))
    let row = g_rd.region * int64(rdec_dn_snaps()) + slot
    var bytes = 0l
    for (d in dsts) {
        return false if (d.l < 0l || d.l >= long_length(g_rd.layers) || !g_rd.layers[d.l].recurrent || (slot == -1l && !g_rd.layers[d.l].dn[g_rd.region].own.valid))
        let st & = unsafe(g_rd.layers[d.l].dn[g_rd.region])
        bytes += st.slot_state_bytes + st.ring_image_bytes
    }
    if (g_rd.pool_xfer.bytes < bytes) {
        if (g_rd.pool_xfer.bytes > 0l) {
            destroy_host_buf(g_rd.pool_xfer)
        }
        g_rd.pool_xfer = make_host_buf(bytes, false, [cached = true])
    }
    batch_cmd_one_shot() $(raw : VkCommandBuffer) {
        var off = 0l
        for (d in dsts) {
            let L & = unsafe(g_rd.layers[d.l])
            let st & = unsafe(L.dn[g_rd.region])
            if (slot < 0l) {
                cmd_copy_range(raw, st.state_dev, st.state_byte_off, g_rd.pool_xfer.buf, off, st.slot_state_bytes)
                cmd_copy_range(raw, st.smalls_dev, st.hist_off * 4l + int64(st.own.parity) * st.ring_image_bytes,
                    g_rd.pool_xfer.buf, off + st.slot_state_bytes, st.ring_image_bytes)
            } else {
                let src = row * g_rd.snap_row_bytes + L.snap_off
                cmd_copy_range(raw, g_rd.snap_dev, src, g_rd.pool_xfer.buf, off, st.slot_state_bytes)
                cmd_copy_range(raw, g_rd.snap_dev, src + st.slot_state_bytes + int64(g_rd.snap_par[row]) * st.ring_image_bytes,
                    g_rd.pool_xfer.buf, off + st.slot_state_bytes, st.ring_image_bytes)
            }
            off += st.slot_state_bytes + st.ring_image_bytes
        }
    }
    let base = unsafe(reinterpret<uint8?>(g_rd.pool_xfer.mapped))
    let st0 & = unsafe(g_rd.layers[dsts[0].l].dn[g_rd.region])   //! every recurrent layer's slot has one shape
    let sb = st0.slot_state_bytes
    let rb = st0.ring_image_bytes
    let dp = unsafe(addr<RdecDnDst?>(dsts[0]))   //! the lanes' lambda captures no array
    let half = g_rd.dn_state_f16
    maybe_parallel_for(0, length(dsts), min(length(dsts), get_dispatch_lanes())) $(b, e) {   //! a layer a lane: one thread's memcpy out of the staging is the copy's floor
        for (i in range(b, e)) {
            let off = int64(i) * (sb + rb)
            unsafe {
                rdn_state_from_mapped(reinterpret<float?>(dp[i].stp), reinterpret<void?>(base + off), sb, half)
                memcpy(reinterpret<void?>(dp[i].histp), reinterpret<void?>(base + off + sb), rb)
            }
        }
    }
    return true
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]   // once per prompt, before its first window records
def vk_rdec_dn_flush_owners(r : int64) {
    for (L in g_rd.layers) {
        continue if (!L.recurrent || !L.dn[r].own.valid)
        dnd_send_home(L.dn[r])
    }
}

//! the one walk over every recurrent layer's step slots, dropping the slots `drop` names
def private dnd_drop_slots(drop : block<(st : DnStep) : bool>) {
    if (g_gpu == null) {
        return
    }
    if (g_rd != null && g_rd.hybrid) {
        for (L in g_rd.layers) {
            continue if (!L.recurrent)
            for (st in L.dn) {
                if (invoke(drop, st)) {
                    dnd_drop_slot(st)
                }
            }
        }
    }
}

[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def vk_dn_step_invalidate {
    dnd_drop_slots() $(_st : DnStep) : bool {
        return true
    }
}

[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]   // per session reset, rollback and delete
def vk_dn_step_release(state_lo : uint64; state_hi : uint64) {
    dnd_drop_slots() $(st : DnStep) : bool {
        return dn_slot_in(st.own, state_lo, state_hi)
    }
}

// ===== decode dispatch (the FFN's GEMV arm) =====

def private enc_routed_ffn(raw : VkCommandBuffer; var h : VkHaz; f1, f3, f2 : int; var sg, su, sa, sd : VkDescriptorSet; n, nfe, nreg : int64; act : uint) {
    var pca = ActArgs(nelem = uint(nreg * nfe), act = act)
    enc_routed_ffn_form(raw, h, f1, f3, f2, sg, su, sa, sa, sd, n, nfe, nreg, pca)
}

//! the routed chain under an act push `pca` the caller built: the biased twin (`sab`) where the push carries bias
def private enc_routed_ffn_form(raw : VkCommandBuffer; var h : VkHaz; f1, f3, f2 : int; var sg, su, sa, sab, sd : VkDescriptorSet; n, nfe, nreg : int64; var pca : ActArgs) {
    var pcg = GemvArgs(n = uint(n), d = uint(nfe), nreg = uint(nreg), ybase = 0u)
    gemv_enc(f1, raw, h, sg, pcg, nreg * nfe)
    gemv_enc(f3, raw, h, su, pcg, nreg * nfe)
    ffn_actrq_enc(raw, h, sa, sab, kq_sb(f2), pca, nreg * nfe)
    var pcd = GemvArgs(n = uint(nfe), d = uint(n), nreg = uint(nreg), ybase = 0u)
    gemv_enc(f2, raw, h, sd, pcd, nreg * n)
}

//! the act + requant of `elems` gate/up floats under the push `pca`: the biased twin over `sab` (it stores Q8_0 alone - the walk
//! keeps a biased layer's down off the superblock formats) where the push carries bias, else the plain pair over `sa`
def ffn_actrq_enc(raw : VkCommandBuffer; var h : VkHaz; var sa, sab : VkDescriptorSet; kq : bool; var pca : ActArgs; elems : int64) {
    if (pca.bias_on == 0u) {
        actrq_enc(raw, h, sa, kq, pca, elems)
        return
    }
    assert(!kq, "dasLLAMA vulkan tier: the biased act stores Q8_0 alone - a biased layer's down plane is per-32")
    pca.nblk = uint(elems / 32l)
    enc_q8_actrq_b_cls(raw, h, sab, pca, rq_wgs(false, elems))
}


let private MAX_ROUTED_SLOTS = RDEC_ROUTED_SLOTS   //! routed slots a step's weight staging holds (n_expert_used)

// ===== heat-pinned expert cache (decode split-FFN) =====
// Per-layer slot pools live in the SYNTHETIC offset space, so the whole decode FFN GEMV rail
// (find_stack, metas) serves hit sets verbatim; uploads DMA-slice the pinned stream mirrors — no CPU gather on the decode path.

// ===== classifier dispatch (the head GEMV) =====

// One-time dispatch state for a resident classifier plane: the regions pair never changes (ONE
// region covering the whole plane, activations at image row 0), so it uploads device-local once
// and the command buffer records once — per token only the activation refresh and the submit remain.
def private cls_regions_buf(base : uint) : uint64 {
    return make_staged_buf(CLS_META_BYTES) $(var words : uint?) {
        unsafe {
            words[0] = base
            words[1] = 0u
        }
    }
}

//! prefill window fills of a decode mirror since the last mint - record_at_cmd's fill increments it,
//! the claim consumes it
var g_dat_mirror_fills = 0l

//! the model drop's decode-side reset: a dropped model's fills must not mint the next model's generation
def vk_decode_drop_state {
    g_dat_mirror_fills = 0l
    if (g_rd != null && g_rd.ch.pend) {   //! the drop frees what a chained step reads: it is waited out first
        g_rd.ch.pend = false
        xfer_wait(g_rd.ch.xv, true)
    }
}

//! the DMA fill's say-once declines are a model's: the next model says its own
def private rd_hot_dma_forget {
    g_rd_hot_dma_said |> clear()
}

//! the last command's selection landing is the dropped driver's: the next driver's first step lands its own
def private rd_sel_forget {
    g_rd_sel_ask = false
    g_rd_sel_landed = 0l
}

//! a verify's device ids asked of the dropped driver are that driver's: the next driver's first verify stages every row's id
def private rd_v_dev_ids_forget {
    g_rd_v_dev_ids = false
}

[init]
def private rd_register_drop_hooks {
    register_vk_drop_hook(@@rd_hot_dma_forget)
    register_vk_drop_hook(@@rd_sel_forget)
    register_vk_drop_hook(@@rd_v_dev_ids_forget)
}
