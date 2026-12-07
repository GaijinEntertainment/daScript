options gen2
options indenting = 4
options _dasllama_internal = true

//! The CUDA home's GigaAM seats: the Zapformer's encode - the shared chain body (`dasllama_tower_chains_zap`) on the CUDA rail off
//! the CUDA-flavored image's device block, on the q8, kq and f16 lanes, its rows left on the device as the FastConformer handoff's -
//! and the family's install, which routes a Zapformer image to it and a v3 image to the FastConformer seat (`dasllama_cuda_tower_fc`).
//! Installed by `dasllama_cuda_tower_audio`'s gigaam arm.
module dasllama_cuda_tower_zap shared public

require dasllama/dasllama_lint public
require math
require dasllama/dasllama_env   // g_env_vulkan.vk_gigaam_exact: the lane knob's env twin both homes read
require dasllama/dasllama_kqformat
require dasllama/dasllama_math   // ensure_length, grow_resize
require dasllama/dasllama_plane
require dasllama/dasllama_tower
require dasllama/dasllama_gpu_rail
require dasllama/dasllama_gpu_math   // tower_fc_hsp
require dasllama/dasllama_gpu_kernels_common   // tts_stats_floats
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_cuda_classes_front
require dasllama/dasllama_cuda_classes_blocks
require dasllama/dasllama_cuda_classes_tts
require dasllama/dasllama_cuda_rail
require dasllama/dasllama_cuda_tower_seat
require dasllama/dasllama_cuda_tower_fc
require dasllama/dasllama_gigaam
require dasllama/dasllama_gigaam_zap
require dasllama/dasllama_tower_chains_fc   // tower_ga_twin_piece, tower_fc_kq_fmts_piece
require dasllama/dasllama_tower_chains_zap

//! the Zapformer encode's planes the FastConformer residency does not carry, by role: the layer input, the bypass, the column
//! statistics and the session language's rows
let private CUZ_ROLES = fixed_array(TowerBuf.layer_in, TowerBuf.bypass, TowerBuf.col_stats, TowerBuf.lang)

let private CUZ_KQ_FMTS_PIECE = tower_fc_kq_fmts_piece(CUT_HOME)   //! the kq lane's format-word piece, named once
let private CUZ_FRONT16_PIECE = tower_front16_piece(CUT_HOME, "zap")   //! the front's halfword slab and bias slab pieces, named once
let private CUZ_FNORM_PIECE = tower_zap_fnorm_piece(CUT_HOME)

//! the Zapformer's residency: the FastConformer one (the image's planes, the front's stages and slabs, the kq lane's members and
//! seats), its own planes by role (`CUZ_ROLES`) and the key of the language rows `lang` holds - the resident's and the slot's
struct private CuzResident {
    fc : CufResident
    planes : CutRolePlanes
    lang_key : uint64
}

var private g_cuz = CuzResident(fc = CufResident(t = CutResident(family = "gigaam-zap")))
var private @scratch @exact_size g_cuz_sites : array<CutPick>   //! the site picks, `RAIL_SITES` a stack (`tower_zap_stack_sites`)

[cold_path]
def private cuz_release {
    cp_release(g_cuz.planes, CUZ_ROLES)
    cuf_release(g_cuz.fc)
    g_cuz.lang_key = 0ul
}

//! every class the Zapformer front dispatches on the activation `act`: the device mel, the im2cols and the f16 GEMM,
//! the biases and activations, the ConvNeXt's causal depthwise conv and seam, the f32 tile and the shuffle
def private cuz_front_classes(act : ZapAct) : bool {
    let acts = act == ZapAct.swish ? ensure_tower_bias_act_swr_cls() && ensure_tower_bias_act_swl_cls() : ensure_tower_bias_act_cls()
    return (acts && ensure_tower_ga_frames_cls() && ensure_tower_spec_dft_cls() && ensure_tower_mel_log_cls() && ensure_tower_im2col_zk1_cls()
        && ensure_tower_im2col_zk2_cls() && ensure_f16_gemm_cm2_w_cls() && ensure_tower_dw_conv_zk1_cls() && cut_f32_ensure(false)
        && ensure_tower_post_add_ln_cls() && ensure_tower_feat_shuffle_cls())
}

//! every class the Zapformer stacks dispatch on the activation `act` but the attention's: the f16 feed, the seams
//! and norms, the rope, the gates, the column mean, the depthwise conv, the f16 GEMM of the f16 lane and a language-conditioned
//! carrier's fusion concat (`fuse`)
def private cuz_block_classes(act : ZapAct; fuse : bool) : bool {
    let acts = act == ZapAct.swish ? ensure_tower_bias_act_swr_cls() && ensure_tower_act_swr_cls() : ensure_tower_act_cls()
    return (acts && (!fuse || ensure_tts_concat_cls()) && ensure_tower_bias_act_cls() && ensure_tower_clamp_cvt_cls() && ensure_tower_post_add_ln_cls()
        && ensure_tower_rms_cls() && ensure_tower_post_add_plain_cls() && ensure_tts_axpy_cls() && ensure_tower_affine_rows_cls()
        && ensure_tts_pk_rope_cls() && ensure_tower_gate_span_cls() && ensure_tower_gate_span_row_cls() && ensure_tts_colpart_sum_cls()
        && ensure_tts_colreduce_mean_cls() && ensure_tts_pk_row_scale_cls() && ensure_tower_ga_dw_cls() && ensure_f16_gemm_cm2_w_cls())
}

//! the attention's restrides and flash tile at the padded width of the carrier `z`'s heads, or at both widths where its meta
//! carries no encoder record (`tower_zap_shape_known`)
def private cuz_attn_classes(z : GigaamZap) : bool {
    return cut_attn_ensure(tower_fc_hsp(z.stacks[0].qd)) if (tower_zap_shape_known(z))
    return cut_attn_ensure(64l) && cut_attn_ensure(128l)
}

//! the Zapformer's whole chain on this home for the carrier `z` a flavor pick reads: both activations' front and stack classes, the
//! late fusion's and the attention's (`cuz_attn_classes`)
def private cuz_chain_classes(z : GigaamZap) : bool
    => (cuz_attn_classes(z) && cuz_front_classes(ZapAct.swish) && cuz_front_classes(ZapAct.silu) && cuz_block_classes(ZapAct.swish, true)
        && cuz_block_classes(ZapAct.silu, true))

//! the front's slabs for the key, where its planes carry none yet (`r.t.front`): the convs' halfword slab, the biases' slab with
//! the output norm's ones row as minted, the device mel's twiddles and window (one plane), the filters
[cold_path, arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-front-slab")]
def private cuz_front_slab(var r : CufResident; m : GigaamModel; zc : TowerZap) : bool {
    cut_put_piece(r.t, r.t.fw16, zc, CUZ_FRONT16_PIECE)
    cut_put_piece(r.t, r.t.fnorm, zc, CUZ_FNORM_PIECE)
    cut_put_piece(r.t, r.p.b[int(TowerBuf.twiddle)], zc, tower_ga_twin_piece(CUT_HOME))
    cp_up(r.t, r.p, TowerBuf.filters, unsafe(reinterpret<void?>(plane_at(m.filters, 0l))), m.n_mel * (m.n_fft / 2l + 1l) * 4l)
    r.t.front = !r.t.oom
    return !r.t.oom
}

//! the front's stages at `n_len` mel frames (`tower_zap_front_bytes`), grown to the longest clip served
def private cuz_front_scratch(var r : CufResident; zc : TowerZap; n_len : int64) : bool {
    let b = tower_zap_front_bytes(zc, n_len)
    cut_grow(r.t, r.t.planes, b.samples)
    cut_grow(r.t, r.t.col, b.col)
    cut_grow(r.t, r.t.stage1, b.stage1)
    for (role, n in fixed_array(TowerBuf.frames, TowerBuf.spec, TowerBuf.mel, TowerBuf.stage2, TowerBuf.stage3, TowerBuf.stage4, TowerBuf.stage5,
            TowerBuf.feat, TowerBuf.rows_out), fixed_array(b.frames, b.pow, b.mel, b.stage2, b.stage3, b.stage4, b.stage5, b.feat, b.rows_out)) {
        cp_grow(r.t, r.p, role, n)
    }
    return !r.t.oom || cut_decline(r.t, TowerDecline.memory)
}

//! each stack's site picks at its widths and rows over `tt` frames into `g_cuz_sites`, whole in k, every q8 tile built (else
//! `device`) and on the kq lane every member's tile at the pick's column (else `kq_lane`); false with the decline counted
def private cuz_sites(var r : CufResident; zc : TowerZap; tt : int64) : bool {
    let z = zc.z
    g_cuz_sites |> grow_resize(z.n_stack * int64(RAIL_SITES))
    for (s in range64(z.n_stack)) {
        let ts = zap_stack_rows(tt, z.stacks[s].ds)
        let base = s * int64(RAIL_SITES)
        for (i in range64(int64(RAIL_SITES))) {
            g_cuz_sites[base + i] = CutPick()
        }
        continue if (zc.f16w)
        for (site, width in tower_zap_site_list(), tower_zap_site_widths(z, s)) {
            continue if (width == 0l)
            let p = cut_pick(r.t, width, ts, width, false)
            g_cuz_sites[base + int64(int(site))] = p
            return cut_decline(r.t, TowerDecline.device) if (!cut_pick_ensure(p))
            for (fmt in range(KQ_FMT_COUNT)) {
                continue if (!zc.kq_lane || (zc.kq_fmts & (1u << uint(fmt))) == 0u)
                return cut_decline(r.t, TowerDecline.kq_lane) if (!cud_cm2_ensure(fmt, p.tci))
            }
        }
    }
    return true
}

//! the stacks' scratch at the cap rows of `tt` frames and the widest stack's widths (`tower_zap_widths`): the shared block planes
//! with the padded attention panels, the [v | g_in | g_out] rows, the rope tables, and the layer input, the bypass and the column
//! statistics; grown to the widest encode served
def private cuz_scratch(var r : CuzResident; zc : TowerZap; tt : int64) : bool {
    let w = tower_zap_widths(zc.z)
    return false if (!cut_scratch(r.fc.t, tt, w.dim, w.hidden, w.dp, 0l))
    let cap = r.fc.t.cap_rows
    cut_grow(r.fc.t, r.fc.t.qkv, cap * w.vg * 4l)
    cut_grow(r.fc.t, r.fc.t.tabs, cap * w.qd * 4l)
    cp_grow(r.fc.t, r.planes, TowerBuf.layer_in, cap * w.dim * 4l)
    cp_grow(r.fc.t, r.planes, TowerBuf.bypass, cap * w.dim * 4l)
    cp_grow(r.fc.t, r.planes, TowerBuf.col_stats, tts_stats_floats(cap, w.dim) * 4l)
    return !r.fc.t.oom || cut_decline(r.fc.t, TowerDecline.memory)
}

//! the q8 and kq lanes' schedule over every GEMM record (`tower_zap_rec`, the site picks per stack) walked and up; the f16 lane walks none
def private cuz_sched(var rl : CutRail; var r : CufResident; zc : TowerZap; tt : int64) : bool {
    return true if (zc.f16w)
    let nrec = tower_zap_nrec(zc.z)
    var map_words = 0l
    for (rid in range64(nrec)) {
        map_words += tower_zap_rec(rl, zc, r.kq_seats, g_cuz_sites, tt, rid).groups
    }
    cut_sched_begin(nrec, map_words)
    tower_sched_walk(rl.maps, unsafe(addr(g_cut_sched[0])), nrec) $(rid : int64) : TowerSchedRec {
        return tower_zap_rec(rl, zc, r.kq_seats, g_cuz_sites, tt, rid)
    }
    return cut_sched_up(r.t)
}

//! A language-conditioned carrier's session language on the `lang` plane: the slot's rows filled on the host where it moved
//! (`zap_lang_ready`), uploaded as the state holds them where the plane holds another slot's or another image's, counted
//! (`tower_zap_lang_count_upload`); false where the plane cannot be made
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-lang-plane")]
def private cuz_lang(var r : CuzResident; m : GigaamModel; var st : GigaamState) : bool {
    let bytes = tower_zap_lang_fill(m, st)
    return true if (bytes == 0l)
    if (r.planes.b[int(TowerBuf.lang)].bytes < bytes) {
        r.lang_key = 0ul
        cp_grow(r.fc.t, r.planes, TowerBuf.lang, bytes)
        return false if (r.fc.t.oom)
    }
    let dev = cp_dev(r.planes, TowerBuf.lang)
    let key = hash_combine64(r.fc.t.key, uint64(st.zap.lang_at + 1l))
    tower_zap_lang_put(m.zap, st.zap, r.lang_key, key) $(off, src, n) {
        cut_htod(dev + uint64(off), unsafe(reinterpret<void?>(src)), n)
    }
    return true
}

//! the stream's rope tables for `tt` frames into `tabs` (`zap_rope_fill`): the cosine rows, then the sine rows
def private cuz_rope(var st : GigaamState; m : GigaamModel; tabs : uint64; tt : int64) {
    tower_zap_rope_put(m.zap, st.zap, tt) $(off, src, n) {
        cut_htod(tabs + uint64(off), unsafe(reinterpret<void?>(src)), n)
    }
}

//! the encode's gates, each decline counted: the clip on the front's stamps and - past a front stop - on the stacks'
//! (`tower_zap_shape_ok`, the encode's row cap); the samples or mel rows it reads; the device and every class its stages dispatch
def private cuz_gate(r : CufResident; m : GigaamModel; st : GigaamState; zc : TowerZap; blocks, dev_mel : bool; n_in : int64) : bool {
    if (!tower_zap_clip_ok(zc, m, st, blocks, dev_mel, CUT_MAX_ENCODE_ROWS) || (dev_mel && !tower_zap_samples_ok(m, st.n_len, n_in))) {
        return cut_decline(r.t, TowerDecline.shape)
    }
    return false if (!cut_arm(r.t))
    if (!cuz_front_classes(zc.z.act) || (blocks && !(cuz_block_classes(zc.z.act, zc.z.lang.n_slot > 0l) && cuz_attn_classes(zc.z)))) {
        return cut_decline(r.t, TowerDecline.device)
    }
    return true
}

//! the encode's planes on the rail: the FastConformer residency's (`cuf_rail_seats`), then the Zapformer's own by role
def private cuz_rail_seats(var rl : CutRail; r : CuzResident) {
    cuf_rail_seats(rl, r.fc)
    cp_seats(rl, r.planes, CUZ_ROLES)
}

//! The Zapformer encode on the CUDA image (`#zap-cuda-seat`) off the device mel of `samples` (the CPU mel rows where null): its rows
//! into ``st.x`` and left on the device for the decoders (`cuda_tower_fc_rows_land`); a test's stage stop lands that stage's rows
//! (`tower_zap_stop_land`) and leaves none, answering their count; -1 with the gate, shape, arm or allocation decline counted
[hot_path, arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-cuda-seat")]
def private cuz_encode(m : GigaamModel; var st : GigaamState; samples : float const?; n_in : int64) : int64 {
    var rz & = g_cuz
    var r & = rz.fc
    cuda_tower_fc_rows_drop()
    return -1l if (!cut_gate(r.t, gigaam_gpu_lane_planes(m), m.dev_backend))
    let stop = tower_zap_dev_stop()
    let film = tower_zap_dev_film()
    let blocks = stop != TowerZapStop.front
    let zc = tower_zap_of(m, CUZ_KQ_FMTS_PIECE)
    let dev_mel = samples != null
    return -1l if (!cuz_gate(r, m, st, zc, blocks, dev_mel, n_in))
    let n_len = st.n_len
    let tt = tower_zap_front_geom(n_len, m.n_mel).t3
    if (!cuf_planes(r, zc) || (!r.t.front && !cuz_front_slab(r, m, zc))) {
        cut_decline(r.t, TowerDecline.memory)
        return -1l
    }
    return -1l if (!cuz_front_scratch(r, zc, n_len))
    var rl & = g_cut_rl
    rail_begin(rl, rail_lane_of(zc.f16w))
    if (blocks) {
        return -1l if (!cuz_sites(r, zc, tt) || !cuz_scratch(rz, zc, tt) || !cuz_sched(rl, r, zc, tt))
        if (!cuz_lang(rz, m, st)) {
            cut_decline(r.t, TowerDecline.memory)
            return -1l
        }
        cuz_rope(st, m, r.t.tabs.dev, tt)
    }
    if (dev_mel) {
        cut_htod(r.t.planes.dev, unsafe(reinterpret<void?>(samples)), ((n_len - 1l) * m.hop + m.n_fft) * 4l)
    } else {
        cut_htod(cp_dev(r.p, TowerBuf.mel), unsafe(addr<void?>(st.mel[0])), n_len * m.n_mel * 4l)
    }
    cuz_rail_seats(rl, rz)
    cut_chain(rl, "gigaam-zap", (n_len << 16l) | (int64(int(stop)) << 8l) | film) {
        tower_zap_encode(rl, zc, r.kq_seats, g_cuz_sites, n_len, dev_mel, stop, film)
    }
    let land = tower_zap_stop_land(zc.z, stop, film, tt)
    let bx = land.rows * land.width * 4l
    let out = rail_dev(rl, land.plane)
    ensure_length(st.x, land.rows * land.width)
    if (dev_mel) {
        cut_count_mel()
    }
    cut_count_stem()
    if (stop != TowerZapStop.none) {
        cut_dtoh(unsafe(addr<void?>(st.x[0])), out, bx)
        cut_sync("gigaam-zap")
        return land.rows
    }
    cut_served(r.t, out, st.x, bx, tt, zc.n_layer)
    cuda_tower_fc_rows_land(out, bx)
    return tt
}

//! GigaAM's CUDA chain serves a carrier on its lane (`e`, the lane's meta): v3's on the FastConformer seat's ask, a Zapformer
//! meta's on its lane, its carrier's shape on the chain (`tower_zap_flavor_shape`) and the chain's classes - each missing fails
//! the load by name
def private cuda_gigaam_serves_model(e : GigaamModel) : bool {
    return cuda_gigaam_fc_serves_model(e) if (!gigaam_is_zap(e))
    return cuda_gigaam_lane_serves(e) && tower_zap_flavor_shape(TowerDev.cuda, e.zap) && cut_flavor_classes("gigaam", cuz_chain_classes(e.zap))
}

//! GigaAM's seats on this home - its lane knob, each encoder's encode hook and the flavor
[arch(at = "../ARCHITECTURE_GPU_TOWER_RAIL.md#rail-audio-installs")]
def cuda_tower_install_gigaam {
    if (g_env_vulkan.vk_gigaam_exact) {
        to_log(LOG_INFO, "dasLLAMA cuda tower: DASLLAMA_VK_GIGAAM_EXACT=1 reaches this home too - GigaAM's un-pinned loads take the exact lane on CUDA (unset it for the q8 lane)\n")
    }
    set_cuda_gigaam_exact_lane(g_env_vulkan.vk_gigaam_exact)
    register_gigaam_gpu_encode(@@cuda_gigaam_fc_encode)
    register_gigaam_zap_gpu_encode(@@cuz_encode)
    register_gigaam_flavor(TowerDev.cuda, @@cuda_gigaam_serves_model, @@cuda_gigaam_bake)
}

[init]
def dasllama_cuda_tower_zap_register {
    cut_on_release(@@cuz_release)
}
