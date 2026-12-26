options gen2
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true

// The CUDA home's ASR decoder and VAD stamps (`dasllama_cuda_classes_asr.das`, the oracle-only combine in `_cuda_cell.das`) on
// the case bodies the Vulkan cells of `test_vulkan_tower_kernels.das` run (`_discrete_cells.das`): the whisper decoder's K/V
// store, chunked attention and fused Q8_0 row passes with the clamped Q8_0 feed beside them, the transducer's gates,
// projection, joint and pick, the CTC head's pick and the silero VAD's encoder and recurrence; and the DFlash2 block drafter's
// pass stamps (`dasllama_cuda_classes_dflash.das`: the conv, the head norm and rope, the block attention, the two-stage top-k
// and the selector walk) on the case bodies the Vulkan drafter cells run, and its takes on one of their own. Model-free; every cell but the
// closing leak gate skips without a CUDA device and NVRTC, and a stamp NVRTC refuses on a box with a device reds its cell. The
// leak gate never skips.

require dastest/testing_boost public
require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_cuda_classes_asr
require dasllama/dasllama_cuda_classes_dflash
require dasllama/dasllama_cuda_dflash   // df_walk_why: the attach's walk refusal
require dasllama/dasllama_dflash   // DflashDrafter, DflashW: the refusal cell's synthetic selector
require dasllama/dasllama_convert   // cvt_f32_to_f16_sat_array: the takes' halves
require strings   // find: the refusal cell's words
require _compares   // check_exact
require _cuda_cell
require _discrete_cells

[test(description = "The whisper decoder K/V store into the f16 plane and the chunked causal and cross attention partials, merged by the CPU combine, on the CUDA home match the CPU decoder forms, with causal-versus-cross and scaled-keys controls")]
def test_cud_wdec_classes(t0 : T?) {
    t0 |> run("the whisper decoder's f16 K/V store and chunked attention partials on the CUDA home == the CPU decoder forms") <| @(t : T?) {
        return if (!cuda_up(t) || !stamps_built(t, ensure_tower_wdec_kv16_cls() && ensure_tower_wdec_attn_part_cls(), "the K/V store and attention stamps"))
        with_cu_planes() $(var cp) {
            wdec_classes_case(t, cp)
        }
    }
}

[test(description = "The layernorm, post-add and bias-activation fused with the Q8_0 requant on the CUDA home land within a quant step of the separate pass then requant, and they and the attention combine fused with the requant match the CPU forms, at three widths incl. whisper tiny and turbo")]
def test_cud_wdec_fused_rq(t0 : T?) {
    t0 |> run("the layernorm, the post-add, the bias-activation and the attention combine fused with the Q8_0 requant on the CUDA home: the first three within a quant step of the pass then the requant, all == the CPU forms, at the other cells' width, whisper tiny's and turbo's") <| @(t : T?) {
        return if (!cuda_up(t) || !stamps_built(t, ensure_tower_ln_rq_cls() && ensure_tower_post_add_ln_rq_cls() && ensure_tower_bias_act_rq_cls() && ensure_tower_wdec_attn_comb_rq_cls()
            && ensure_tower_ln_cls() && ensure_tower_post_add_ln_cls() && ensure_tower_bias_act_cls() && ensure_tower_clamp_rq_cls(), "the fused row passes and their separate twins"))
        with_cu_planes() $(var cp) {
            wdec_fused_rq_case(t, cp, false)   // NVRTC compiles the home's kernels under fast math
        }
    }
}

//! the clamped Q8_0 feed (`CuTowerClampRq`) against the CPU clamp and requant; a poisoned scale reds it, the unclamped requant misses
[test(description = "tower_clamp_rq on the CUDA home reproduces the CPU clamp then Q8_0 requant of the rows, a poisoned scale reds it, and the unclamped requant misses as the control")]
def test_cud_tower_clamp_rq(t0 : T?) {
    t0 |> run("tower_clamp_rq on the CUDA home == the clamped rows requantized as the CPU does") <| @(t : T?) {
        return if (!cuda_up(t) || !stamps_built(t, ensure_tower_clamp_rq_cls(), "tower_clamp_rq_cls"))
        with_cu_planes() $(var cp) {
            clamp_rq_case(t, cp)
        }
    }
}

//! the silero VAD's two stamps against `_vad_oracle.das` at the approx bar: the encoder over three chunks, the recurrence at one and five
[test(description = "The silero VAD encoder over three chunks and its recurrence at one and five chunks from a nonzero state on the CUDA home match the CPU VAD oracle at the approx bar")]
def test_cud_tower_vad(t0 : T?) {
    t0 |> run("the silero VAD's encoder and recurrence on the CUDA home == the CPU references") <| @(t : T?) {
        return if (!cuda_up(t) || !stamps_built(t, ensure_tower_vad_enc_cls() && ensure_tower_vad_lstm_cls(), "the VAD stamps"))
        with_cu_planes() $(var cp) {
            vad_case(t, cp)
        }
    }
}

[test(description = "The block drafter's dynamic two-tap convolution, head norm and rope, and block attention over its ring on the CUDA home match their in-test CPU forms, with a block-boundary, a position-shift and an unwindowed control")]
def test_cud_dflash_pass_kernels(t0 : T?) {
    t0 |> run("the block drafter's conv, head norm + rope and block attention on the CUDA home == the in-test CPU forms") <| @(t : T?) {
        return if (!cuda_up(t) || !stamps_built(t, ensure_dflash_conv_cls() && ensure_dflash_qkn_cls() && ensure_dflash_attn_tile_cls() && ensure_dflash_attn_merge_cls(), "the block drafter's pass stamps"))
        with_cu_planes() $(var cp) {
            df_conv_case(t, cp)
            df_qkn_case(t, cp)
            df_attn_case(t, cp)
        }
    }
}

//! five rows of 196 values (off the 64 grid) as part `part` of rows three parts wide, as they are and as halves of a sixteenth
def private df_take_case(t : T?; part : int) {
    let rows = 5
    let dim = 196
    let wide = 3 * dim
    let room = (rows + 1) * wide    // a row past the last: a lane that missed the count check writes there
    let wgs = rq_wgs(false, int64(rows * dim))
    var inscope x <- [for (i in range(rows * dim)); float((i * 37 + 11) % 4096) * 0.125 - 256.0]
    var inscope sixteenth <- [for (v in x); v * 0.0625]
    var inscope packed <- cvt_f32_to_f16_sat_array(sixteenth)
    var inscope want <- [for (i in range(room)); i < rows * wide && i % wide / dim == part ? x[i / wide * dim + i % dim] : -77.0]
    var inscope want_half <- [for (i in range(room)); i < rows * wide && i % wide / dim == part ? packed[i / wide * dim + i % dim] : uint16(0x7E00)]
    var pc = GkClampArgs(nelem = uint(rows * dim), lo = -FLT_MAX, hi = FLT_MAX, scale = 1.0, hoff = uint(part * dim), rown = uint(dim), hxs = uint(wide))
    with_cu_planes() $(var cp) {
        let xp = cp |> in_(x)
        let fp = cp |> out_words(int64(room) * 4l, 0xC29A0000u)     // -77.0
        let hp = cp |> out_words(int64(room) * 2l, 0x7E007E00u)
        cp |> cell_launch(t, "dflash_take") $(var rl) {
            enc_dflash_take_cls(rl, seats(fixed_array(xp, fp)), pc, wgs)
            pc.scale = 0.0625
            enc_dflash_take_half_cls(rl, seats(fixed_array(xp, hp)), pc, wgs)
        }
        var inscope floats <- cp |> plane_as(fp, type<float>, room)
        var inscope halves <- cp |> plane_as(hp, type<uint16>, room)
        check_exact(t, "dflash_take: part {part} of three, the rest at its sentinel", floats, want)
        check_exact(t, "dflash_take_half: ... as halves of a sixteenth", halves, want_half)
    }
}

[test(description = "The two stamps that take a trunk layer's rows into one part of the block drafter's wide rows land every row at the part's place a wide row apart, bit for bit as they are and as halves of a sixteenth, and leave the other parts and what is past the last row alone")]
def test_cud_dflash_take(t0 : T?) {
    t0 |> run("the block drafter's takes on the CUDA home: a layer's rows into their part of the wide rows, as floats and as halves") <| @(t : T?) {
        return if (!cuda_up(t) || !stamps_built(t, ensure_dflash_take_cls() && ensure_dflash_take_half_cls(), "the block drafter's takes"))
        for (part in range(3)) {
            df_take_case(t, part)
        }
    }
}

[test(description = "The block drafter's two-stage top-k on the CUDA home lands the oracle's slice lists and rows bit for bit, the slots past every run at their sentinel, the ids-descending tie rule missing as the control (the Metal gate's legs)")]
def test_cud_dflash_topk(t0 : T?) {
    t0 |> run("the block drafter's two-stage top-k on the CUDA home == the oracle's lists and rows") <| @(t : T?) {
        return if (!cuda_up(t) || !stamps_built(t, ensure_dflash_topk_slices_cls() && ensure_dflash_topk_merge_cls(), "the block drafter's top-k stamps"))
        with_cu_planes() $(var cp) {
            df_topk_case(t, cp)
        }
    }
}

[test(description = "The block drafter's selector walk on the CUDA home picks the oracle's and the host walk's ids over Q8_0, Q4_K, Q5_K, Q6_K and NVFP4 codebooks and lands each pick's confidence within 1e-4 of the host walk's, a confidence cut keeping the host's count over them; the last-best rule and the logit-alone walk miss as controls")]
def test_cud_dflash_walk(t0 : T?) {
    t0 |> run("the block drafter's selector walk on the CUDA home == the oracle's and the host's walk") <| @(t : T?) {
        return if (!cuda_up(t) || !stamps_built(t, ensure_dflash_walk_cls(), "the block drafter's walk stamp"))
        with_cu_planes() $(var cp) {
            df_walk_case(t, cp, true)
        }
    }
}

[test(description = "A selector drafter whose codebook carries a per-tensor scale, or whose rank passes the walk's staged row, has no device walk on the CUDA home and its attach is refused naming why, while the same drafter with unscaled NVFP4 codebooks on the block lattice walks on the device")]
def test_cud_dflash_walk_refusals(t0 : T?) {
    t0 |> run("the CUDA home's selector walk refuses a scaled codebook and an oversized rank by name, an unscaled NVFP4 pair walks") <| @(t : T?) {
        return if (!cuda_up(t))
        var dr = DflashDrafter(v2 = true, rank = KQ_SB_ELEMS, topk = 2l, sel_prev = DflashW(fmt = KqFmt.nv4, off = 0l), sel_next = DflashW(fmt = KqFmt.nv4, off = KQ_SB_ELEMS))
        t |> equal(df_walk_why(dr), "", "control: unscaled NVFP4 codebooks on the block lattice walk on the device")
        dr.sel_next.scale = 2.0
        let scaled = df_walk_why(dr)
        t |> success(find(scaled, "next-token codebook carries a per-tensor scale") >= 0, "a scaled codebook has no device walk, named: '{scaled}'")
        dr.sel_next.scale = 0.0
        dr.rank = 2048l
        let wide = df_walk_why(dr)
        t |> success(find(wide, "staged row") >= 0, "a rank past the staged row has no device walk, named: '{wide}'")
        dr.v2 = false
        t |> equal(df_walk_why(dr), "", "a drafter with no selector asks no walk")
    }
}

//! the transducer decode's four stamps on the Vulkan cell's legs (`test_vkt_rnnt`) at both `rc_shapes`, against `_rnnt_oracle.das`
[test(description = "The transducer decode gates, projection, joint and pick stamps on the CUDA home match the CPU RNNT oracle at both rc_shapes")]
def test_cud_rnnt(t0 : T?) {
    t0 |> run("the transducer decode's gates, projection, joint and pick on the CUDA home == the CPU references") <| @(t : T?) {
        return if (!cuda_up(t) || !stamps_built(t, ensure_rnnt_gates_cls() && ensure_rnnt_proj_cls() && ensure_rnnt_joint_cls() && ensure_rnnt_pick_cls(), "the transducer stamps"))
        with_cu_planes() $(var cp) {
            rnnt_case(t, cp)
        }
    }
}

//! the CTC head's pick on `ctc_pick_cases` (the Vulkan cell's widths, tie, NaN pads, all-NaN row) against the CPU row loop
[test(description = "The CTC pick on the CUDA home writes every record with the CPU class exactly and plogs within 1e-5 relative over three widths, a tie taking the lower class and an all-NaN row class 0, a poisoned bias the control")]
def test_cud_ctc_pick(t0 : T?) {
    t0 |> run("the CTC head's pick on the CUDA home == the CPU row loop, a tie picking the lower class, a NaN row picking class 0") <| @(t : T?) {
        return if (!cuda_up(t) || !stamps_built(t, ensure_ctc_pick_cls(), "the CTC pick stamp"))
        with_cu_planes() $(var cp) {
            ctc_pick_case(t, cp)
        }
    }
}

//! the leak gate: every device buffer the cells above made is freed, every module released at the shutdown, nothing counted live
[test(description = "After the ASR stamp cells, the CUDA tier shutdown leaves no CUDA object or device allocation live, as counted by the leak log")]
def test_cud_asr_shutdown_leaks(t0 : T?) {
    t0 |> run("the CUDA tier shuts down with nothing live after the ASR stamps' cells") <| @(t : T?) {
        cud_init()
        cud_shutdown()
        t |> equal(cuda_log_leaks_if_any(), 0l, "no CUDA object or allocation outlives the tier")
    }
}
