options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

require dastest/testing_boost public
require _model_tier
require dasllama/dasllama_core
require dasllama/dasllama_common
require dasllama/dasllama_load
require dasllama/dasllama_math
require dasllama/dasllama_tokenizer
require dasllama/dasllama_transformer   // umbrella fires each arch [init] registration for the load
require dasllama/dasllama   // nolint:STYLE030,LINT019 - the overrides, inside the das_metal halves
require _metal_blob_twin   // nolint:STYLE030,LINT019 - the census counts and the overrides' seat, inside the das_metal halves
require _compares   // argmax_of
require _cpu_gpu_model   // with_cpu_and_gpu_snapshot, the forms
require _metal_decode_cells   // decode_per32_mlx_3b_4bit: the 3B snapshot's per-32 row
require _mlx_cells   // the prompt, the oracles' gate, the teacher-forced rail, the snapshots' Metal cells
require _metal_format_census_cells   // the 35B snapshot's weight-format census row
require ?das_metal dasllama/dasllama_metal_decode   // nolint:STYLE030,LINT019 - metal_decode_stats, inside the das_metal halves
require ?das_metal dasllama/dasllama_metal_prefill   // nolint:STYLE030,LINT019 - metal_prefill_stats, inside the das_metal halves
require math
require ?das_metal dasllama/dasllama_metal_common   // nolint:STYLE030,LINT019 - metal_kernel_coverage_reset, inside the das_metal halves
require _metal_rows   // the headed cut's NextN rows on its served image
require _metal_mtp_cells   // mtp_parity_qwen36_35b_mlx_cut, METAL_MTP_CELLS_CTX

// The stocked safetensors snapshots, one block each
// (`with_cpu_and_gpu_snapshot`): on the snapshot's CPU form the
// per-plane format tags and teacher-forced logits against the
// snapshot's own runtime (the same weights; the gap is the activation
// forms), on its Metal form - the blob twin - the window and greedy
// steps against the CPU rails' (the portable-pinned CPU form), the
// Metal compares after the block. A cell skips where its snapshot is
// not stocked, where the snapshot sits above the large tier without
// DASLLAMA_PARITY_FULL=1, and the Metal forms where the build carries
// no dasMetal, the run is interpreted (`jit_only`) or the arm filter
// reaches none of their cells; the 35B cut's wide legs skip where the
// key-split flash does not serve (`metal_prefill_attn_split_on`). The Llama-3.2-1B 8-bit snapshot's
// block runs beside its GGUF twin's, in that twin's test
// (`test_gpu_resident_llama.das`); the Qwen3.8-27B 4-bit snapshot's
// cells ride its trunk's block (`mlx_qwen38_27b_forms`,
// `_mlx_cells.das`).

let private ORACLE_3B <- [(2l, 5.8398, 14924l, 5.7305), (220l, 7.9961, 2768l, 6.9570), (315l, 18.3438, 3363l, 16.9062), (9822l, 13.7266, 8494l, 13.5312), (374l, 18.9844, 11l, 18.2031), (12366l, 17.5625, 7559l, 14.8203), (13l, 19.5469, 11l, 18.9531), (578l, 16.7812, 1102l, 16.3750), (6864l, 16.7969, 3363l, 15.6719), (315l, 19.5156, 374l, 18.7656), (12366l, 17.7969, 22463l, 13.6641), (374l, 18.6406, 11l, 16.4219), (7295l, 16.6719, 1101l, 14.1953), (13l, 20.0625, 627l, 17.6250), (578l, 17.8438, 1628l, 14.9141), (6864l, 17.7500, 7928l, 15.5703), (4409l, 14.6016, 40214l, 13.3125), (22463l, 11.7344, 279l, 11.5000), (13l, 16.5312, 11l, 15.3906), (578l, 16.5781, 358l, 14.1953)]


//! mlx-lm's forward of Qwen3.6-35B-A3B-4bit on the GPU over
//! `PROMPT_27B` (the same tokenizer): the top-2 per position
let private ORACLE_35B <- [(2614l, 13.4375, 1156l, 11.9375), (314l, 17.5000, 3177l, 15.9375), (279l, 14.0000, 9338l, 11.7500), (11l, 19.0000, 369l, 18.6250), (11751l, 17.7500, 264l, 15.7500), (11l, 19.5000, 13l, 19.2500), (198l, 15.4375, 11751l, 15.2500), (6511l, 15.8750, 242476l, 13.7500), (314l, 21.7500, 3177l, 17.3750), (9564l, 16.7500, 17163l, 16.3750), (369l, 22.1250, 11l, 16.5000), (21047l, 19.7500, 43984l, 14.6250), (13l, 21.8750, 11l, 18.6250), (561l, 18.3750, 3437l, 16.1250), (6511l, 20.2500, 89798l, 13.5625), (1881l, 17.7500, 369l, 17.3750), (6105l, 17.5000, 279l, 16.6250), (13l, 20.8750, 11l, 17.5000), (561l, 15.9375, 271l, 15.5625)]

//! the 3B snapshot on its CPU form: mlx4 planes, the teacher-forced
//! logits against the snapshot runtime's, a greedy continuation
def private mlx_3b_cpu_cell(t : T?; var m : Model) {
    unsafe {
        t |> run("Llama-3.2-3B 4-bit snapshot: mlx4 planes, logits against the runtime oracle, a greedy continuation") @capture(& m)(t : T ?) {
            t |> equal(m.emb_fmt, KqFmt.mlx4, "the token table serves its own mlx4 planes")
            t |> equal(fmt_at(m.w2_fmt, 0l), KqFmt.mlx4, "the FFN down plane too")
            var inscope lg <- teacher_forced(m)
            oracle_gate(t, "3B", lg, ORACLE_3B)
            var s <- make_run_state(m.config)
            var tok = 0l
            var ids : array<int64>
            ids |> reserve(6)
            for (id, i in PROMPT_IDS, count()) {
                forward(m, s, id, int64(i))
                tok = argmax_of(s.logits)
            }
            for (i in range(6)) {
                ids |> push(tok)
                forward(m, s, tok, int64(length(PROMPT_IDS) + i))
                tok = argmax_of(s.logits)
            }
            let text = decode(m.tok, ids)
            to_log(LOG_INFO, "3B greedy continuation: '{text}'\n")
            t |> success(!empty(text), "the greedy continuation decodes to text ('{text}')")
            delete s
            delete ids
        }
    }
}

[test(description = "The Llama-3.2-3B MLX 4-bit snapshot serves mlx4 planes on the CPU, its teacher-forced logits within 0.4 of the snapshot runtime's top-1 at every position with no lead miss, and a greedy continuation decodes to text; on the Metal home's blob twin, on a das_metal build, it prefills in one device window and decodes 16 greedy steps on the affine GEMV and embed stamps, emitting the CPU rails' ids exactly, batches two to twelve per-32 streams token for token the single-row step's, and its prefill window, uncrowned and with the `kq_mulmm` tensor twins crowned, lands its last logits row within 4.0 max-abs of the CPU rails' while the one-token-short control lands outside; each form loads once")]
def test_mlx_llama_3b_4bit(t : T?) {
    return if (!family_on(t, "llama"))
    var forms <- [cpu_cells_form()]
    var inscope metal <- mlx_metal_forms(t, "mlx-community/Llama-3.2-3B-Instruct-4bit", ["metal-mlx4", "metal-prefill-mlx4", "batch-per32"])
    forms |> push_from(metal)
    var k : MlxLlamaMetalKept
    with_cpu_and_gpu_snapshot(t, "llm", "mlx-community/Llama-3.2-3B-Instruct-4bit", MLX_SNAPSHOT_CTX, forms) $(var m, form) {
        if (form.on_metal) {
            mlx_llama_metal_cells(t, m, form, KqFmt.mlx4, "metal-mlx4", "metal-prefill-mlx4", decode_per32_mlx_3b_4bit(), k)
        } elif (alone_pass_of(form, cpu_cells_form())) {
            mlx_3b_cpu_cell(t, m)
        } else {
            mlx_llama_metal_cpu(m, form, k)
        }
    }
    mlx_llama_metal_verdict(t, k)
    delete forms
}

//! the worst gap of our row at position i + `shift` to the oracle's
//! top-1 logit at position i
def private oracle_worst(lg : array<array<float>>; oracle : array<tuple<int64; float; int64; float>>; shift : int) : float {
    var worst = 0.0
    for (i in range(length(oracle) - shift)) {
        worst = max(worst, nan_wide_diff(lg[i + shift][oracle[i]._0], oracle[i]._1))
    }
    return worst
}

//! the routed FFN's planes of every layer tagged `f`: the three
//! expert stacks and the shared expert's triple
def private moe_planes_all(m : Model; f : KqFmt) : bool {
    for (l in range64(m.config.n_layers)) {
        for (g in [fmt_at(m.we1_fmt, l), fmt_at(m.we2_fmt, l), fmt_at(m.we3_fmt, l), fmt_at(m.wsh1_fmt, l), fmt_at(m.wsh2_fmt, l), fmt_at(m.wsh3_fmt, l)]) {
            return false if (g != f)
        }
    }
    return true
}

//! the 35B-A3B snapshot on its CPU form: the expert geometry off
//! config.json, every routed and shared plane in its own mlx4b
//! member, the teacher-forced logits against mlx-lm's forward, and a
//! greedy counting walk
def private q36_35b_cpu_cell(t : T?; var m : Model) {
    unsafe {
        t |> run("Qwen3.6-35B-A3B 4-bit snapshot: the expert geometry, mlx4b routed and shared planes, the logits against mlx-lm's") @capture(& m)(t : T ?) {
            let c = m.config
            t |> success(c.n_expert == 256l && c.n_expert_used == 8l && c.n_ff_exp == 512l && c.n_ff_shexp == 512l,
                "the expert geometry off config.json: 256 experts, top-8, 512-wide experts and shared expert")
            t |> success(c.moe_shexp_gated && c.norm_topk_prob, "the shared expert gated, the top-k weights renormed")
            t |> success(moe_planes_all(m, KqFmt.mlx4b), "every routed stack and shared-expert plane serves its own mlx4b planes")
            t |> equal(long_length(m.qblob), 0l, "no q8 copy of any plane")
            var inscope want <- [for (id in PROMPT_27B); id]
            var inscope lg <- teacher_forced(m, want)
            oracle_gate(t, "35B-A3B", lg, ORACLE_35B)
            let ctl = oracle_worst(lg, ORACLE_35B, 1)
            to_log(LOG_INFO, "35B-A3B control: each row against the next position's oracle, worst gap {ctl}\n")
            t |> success(is_finite(ctl), "the control's every logit and oracle value is finite (a NaN reads as an infinite gap)")
            t |> success(ctl > ORACLE_LOGIT_BAR, "the control - each row against the next position's oracle - lands outside the bar ({ctl})")
            var inscope count_ids <- encode(m, "1, 2, 3, 4, 5, 6, 7,", false, false)
            var s <- make_run_state(m.config)
            eval_(m, s, count_ids)
            var inscope walk <- greedy_eval_steps(m, s, 6)
            let text = decode(m.tok, walk)
            to_log(LOG_INFO, "35B-A3B greedy after the count: '{text}'\n")
            t |> equal(text, " 8, 9,", "the greedy walk continues the count")
            delete s
        }
    }
}

//! the routed snapshot's window against the CPU rails: the Metal
//! window's last row within the census bar of the CPU's (the
//! qwen35moe hybrid's deltanet drift under a 4-bit routed stack reads
//! 1.5-2.0 there, the one-step-off rows 10.9 and up)
let private MLX_MOE_BAR = 3.0

//! what the routed cell's Metal side keeps: the prompt, each window
//! leg's name and last row, the device's greedy ids; the CPU rails'
//! window rows and ids beside them
struct private RoutedKept {
    tag : string
    prompt : array<int64>
    nsteps : int
    legs : array<string>
    rows : array<array<float>>
    got : array<int64>
    cpu : array<float>
    cpu_short : array<float>
    want : array<int64>
    metal : bool
    cpu_ran : bool
}

//! one window leg of `routed_metal` over a fresh session: the routed
//! sites on the member's tensor twins (`base` false, the knee's pick)
//! or on its simdgroup base (the knee at 0 and the member's
//! `moe_mulmm_<f>` and `kq_mulmm_<f>` crowns pinned off - a crowned
//! family takes its twins at every shape), one device prefill whose
//! last row the leg keeps
def private routed_window_leg(t : T?; trg : Model; f : KqFmt; var k : RoutedKept; nstacks : int64; prev_crowns : string;
                              base : bool) : Session {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let tag = k.tag
        let leg = base ? "base" : "twins"
        set_metal_moe_kq_twin_avg(base ? 0l : 16l)
        if (base) {
            pin_metal_tensor_crowns(crowns_without(prev_crowns, ["moe_mulmm_{f}", "kq_mulmm_{f}"]))   //! the dense crown admits the routed twins too
            metal_prefill_shutdown()
        }
        var sg = make_run_state(trg.config, KVDtype.f16, KVDtype.f16)
        let pf0 = metal_prefill_stats().prefills
        let ba0 = metal_prefill_dn_ba_one_sites()
        metal_kernel_coverage_reset()
        eval_(trg, sg, k.prompt)
        t |> equal(metal_prefill_stats().prefills - pf0, 1l, "{tag} {leg}: the window was one prefill the device served")
        var nrec = 0l
        for (l in range64(trg.config.n_layers)) {
            nrec += layer_is_recurrent(trg.config, l) ? 1l : 0l
        }
        let ba = metal_prefill_dn_ba_one_sites() - ba0
        t |> equal(ba, nrec, "{tag} {leg}: every recurrent layer's beta and alpha planes ran as one site ({ba} sites, {nrec} layers)")
        let nb = metal_kernel_count("metal_moe_mulmm_{f}")
        let nt = routed_twin_dispatches(f, "metal_moe_mulmm_b32_t", false)
        if (base) {
            t |> success(nb >= nstacks && nt == 0l, "{tag} {leg}: every routed site rode the {f} base tile ({nb} base, {nt} twin dispatches, {nstacks} stacks)")
        } else {
            t |> success(nt >= nstacks, "{tag} {leg}: every routed site rode the {f} tensor twins ({nt} twin, {nb} base dispatches, {nstacks} stacks)")
        }
        k.legs |> push(leg)
        k.rows |> push_clone(sg.logits)
        return <- sg
    } else {
        return <- make_run_state(trg.config, KVDtype.f16, KVDtype.f16)
    }
}

//! the affine fat stamps' dispatches since the census reset: the normed, add and act seams of member `f`
def private fat_aff_dispatches(f : KqFmt) : int64 {
    let cls = "MetalKqFat{f == KqFmt.mlx4b ? "Mlx4b" : (f == KqFmt.mlx8b ? "Mlx8b" : (f == KqFmt.mlx8 ? "Mlx8" : "Mlx4"))}"
    return (metal_kernel_count("{cls}N_metal_kq_fat_aff") + metal_kernel_count("{cls}A_metal_kq_fat_aff")
        + metal_kernel_count("{cls}NX_metal_kq_fat_aff"))
}

//! The routed snapshot on the Metal form's twin `trg` over `text`'s
//! ids: the prefill window twice - the routed sites on the member's
//! tensor twins (the knee's pick), then on its simdgroup base (the
//! knee pinned to 0 and the member's routed and dense crowns pinned
//! off: a crowned family takes its twins at every shape) - each one
//! device prefill, then `nsteps` greedy device decodes from the base
//! leg's window, every step's routed sites on the member's
//! expert-indexed GEMV; the rows and ids kept for the CPU rails'
//! (`routed_cpu`). The base leg shuts the prefill driver down so its
//! pipelines compile under its crowns
[unused_argument(t, trg, f, text, nsteps, k)]
def private routed_metal(t : T?; var trg : Model; f : KqFmt; text : string; nsteps : int; var k : RoutedKept) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        k.metal = true
        k.nsteps = nsteps
        k.prompt <- encode(trg, text, true, false)
        let tag = k.tag
        let nstacks = 3l * trg.config.n_layers
        with_dasllama_jobque_() {
            with_metal_rails(MetalRails(decode = false)) {
                let knee = set_metal_moe_kq_twin_avg(16l)
                let prev_crowns = get_metal_tensor_crowns()
                let prev_pinned = metal_tensor_crowns_pinned()
                var sg <- routed_window_leg(t, trg, f, k, nstacks, prev_crowns, false)
                delete sg
                sg <- routed_window_leg(t, trg, f, k, nstacks, prev_crowns, true)
                if (prev_pinned) {
                    pin_metal_tensor_crowns(prev_crowns)
                } else {
                    unpin_metal_tensor_crowns()
                    set_metal_tensor_crowns(prev_crowns)
                }
                set_metal_moe_kq_twin_avg(knee)
                select_decode_override("metal")
                let de0 = metal_decode_stats().decodes
                metal_kernel_coverage_reset()
                k.got <- greedy_eval_steps(trg, sg, nsteps)
                t |> equal(metal_decode_stats().decodes - de0, int64(nsteps), "{tag}: every step was a device decode")
                let gv = routed_gemv_dispatches(f, kq_stem(f))
                t |> success(gv >= int64(nsteps) * nstacks, "{tag}: every step read every routed stack through the {f} routed stamps ({gv} stacks served, {int64(nsteps) * nstacks} stacks x steps)")
                routed_steps_form_cell(t, f, kq_stem(f), tag, int64(nsteps), trg.config.n_layers)
                //! the fused chain a layer: the attention or deltanet projections under the norm, the out projection onto the
                //! stream, the shared expert's gate and up with the act - every encoded step's, the one encoded ahead among them
                t |> equal(metal_fat_chain_why(trg), "", "{tag}: the fused chain serves the model")
                let fat = fat_aff_dispatches(f)
                let fat_step = 3l * trg.config.n_layers
                t |> success(fat >= int64(nsteps) * fat_step && fat % fat_step == 0l, "{tag}: every step read every layer's dense planes through the {f} fat stamps, three dispatches a layer ({fat} dispatches, {fat_step} a step)")
                //! the counters' control: two more steps with the fused chain off read no fat stamp, and a step runs no window
                let ba0 = metal_prefill_dn_ba_one_sites()
                with_metal_kq_fat(0) {
                    metal_kernel_coverage_reset()
                    var inscope more <- greedy_eval_steps(trg, sg, 2)
                    let fat_off = fat_aff_dispatches(f)
                    t |> equal(fat_off, 0l, "{tag} control: two steps with the fused chain off (set_metal_kq_fat(0)) read no {f} fat stamp ({fat_off} dispatches)")
                }
                t |> equal(metal_prefill_dn_ba_one_sites() - ba0, 0l, "{tag} control: the steps run no window, and no beta and alpha site counts")
                delete sg
            }
        }
    }
}

//! the routed cell's CPU side on the CPU rails' model `tr`
//! (`mlx_cpu_form`), once: the window's last row over the kept prompt
//! and the prompt one token short, the greedy ids after it
def private routed_cpu(var tr : Model; var k : RoutedKept) {
    return if (!k.metal || k.cpu_ran)
    k.cpu_ran = true
    var inscope short <- [for (i in range(length(k.prompt) - 1)); k.prompt[i]]
    k.cpu <- window_last_logits(tr, k.prompt)
    k.cpu_short <- window_last_logits(tr, short)
    with_dasllama_jobque_() {
        var sc = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
        eval_(tr, sc, k.prompt)
        k.want <- greedy_eval_steps(tr, sc, k.nsteps)
        delete sc
    }
    log_gen_texts(tr, "{k.tag} Metal", k.want, k.got)
}

//! the routed cell's compares after the block: the CPU row of the
//! prompt one token short outside `MLX_MOE_BAR` (the control), each
//! window leg's last row within it of the CPU rails', the Metal
//! greedy ids the CPU rails' token for token; a Metal side whose CPU
//! side never ran a failure
def private routed_verdict(t : T?; var k : RoutedKept) {
    let tag = k.tag
    if (k.metal && !k.cpu_ran) {
        t |> failure("{tag}: the Metal legs ran and the CPU rails' side did not - the block gives no `mlx_cpu_form()`")
    } elif (k.cpu_ran) {
        let ctl = logits_maxdiff(k.cpu_short, k.cpu)
        t |> success(all_finite(k.cpu_short) && all_finite(k.cpu), "{tag}: every logit the control reads is finite")
        t |> success(ctl > MLX_MOE_BAR, "{tag}: the control - the prompt one token short lands outside the bar ({ctl})")
        for (leg, row in k.legs, k.rows) {
            let d = logits_maxdiff(row, k.cpu)
            to_log(LOG_INFO, "{tag} {leg}: window last row vs the CPU rails maxd {d} (bar {MLX_MOE_BAR})\n")
            t |> success(d <= MLX_MOE_BAR, "{tag} {leg}: the window's last row within {MLX_MOE_BAR} of the CPU rails' (maxd {d})")
        }
        t |> equal(k.got, k.want, "{tag}: the Metal greedy ids are the CPU rails' token for token")
    }
    delete k
}

//! the 35B-A3B snapshot on its Metal form, under the arm `metal-35b`:
//! the teacher-forced logits against mlx-lm's, then the routed window
//! and walk kept for the CPU rails'
def private q36_35b_metal_cells(t : T?; var m : Model; var k : RoutedKept) {
    return if (!arm_on(t, "metal-35b"))
    metal_teacher_forced(t, m, "35B-A3B", ORACLE_35B)
    k.tag = "metal-35b"
    routed_metal(t, m, KqFmt.mlx4b, counting_text(24), 8, k)
}

[test(description = "The Qwen3.6-35B-A3B MLX snapshot, large tier, reads its expert geometry off config.json, serves every routed and shared plane as mlx4b, holds 0.4 of mlx-lm's top-1 logits (the one-position-shifted control outside), and greedily continues a count; on the Metal home's blob twin, on a das_metal build, it holds 0.4 of mlx-lm's top-1 logits per device decode, its routed window on tensor twins and on the base tile lands within 3.0 of the CPU row, and 8 greedy steps match the CPU ids; on the blob twin every routed stack loads as mlx4b with every site native, and the Metal window and six steps ride the mlx4b routed stamps within 3.0 of the portable CPU chain's replay; each form loads once")]
def test_mlx_qwen36_35b_a3b_4bit(t : T?) {
    return if (!family_on(t, "qwen35moe") || full_suite_only(t, "the 35B-A3B snapshot"))
    let row = format_census_mlx4b_moe()
    var forms <- [cpu_cells_form()]
    var inscope arms <- ["metal-35b", row.arm]
    var inscope metal <- mlx_metal_forms(t, "mlx-community/Qwen3.6-35B-A3B-4bit", arms)
    forms |> push_from(metal)
    var k : RoutedKept
    var census : CensusKept
    with_cpu_and_gpu_snapshot(t, "llm", "mlx-community/Qwen3.6-35B-A3B-4bit", MLX_SNAPSHOT_CTX, forms) $(var m, form) {
        if (form.on_metal) {
            format_census_metal(t, m, form, row, census)
            q36_35b_metal_cells(t, m, k)
        } elif (alone_pass_of(form, cpu_cells_form())) {
            q36_35b_cpu_cell(t, m)
        } elif (alone_pass_of(form, mlx_cpu_form())) {
            routed_cpu(m, k)
            format_census_cpu(t, m, form, row, census)
        }
    }
    routed_verdict(t, k)
    format_census_verdict(t, row, census)
    delete forms
}

let private WIDE_ROWS = fixed_array(4096, 8192)   //! the Metal home's idle window, and the comparison mode's
let private WIDE_PIECE = 2048   //! the window the wide ones are held to: the same ids in calls of this many rows
let private WIDE_BAR = 0.05   //! a wide window against the same driver's narrow ones (reads 0.0015; the two wide rows lie 2.8 apart)
let private Q36_CUT_CTX = 8704l   //! the cut cell's context: the widest window and the steps past it

//! the wide windows on the Metal form's twin `trg`, a driver-against-itself compare: a counting prompt's first 4096 and first
//! 8192 ids, each as one prefill call the device serves as one window, its last row within `WIDE_BAR` of the same ids' row
//! prefilled in 2048-row calls; the two wide rows outside the bar of each other (the control). Where the one-pass attention
//! serves on the box, each wide window's attention layers ride it and the same window with the knob off - the staged trio,
//! no one-pass segment counted - lands within the bar of it
def private wide_windows_metal(t : T?; var trg : Model) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope all <- encode(trg, counting_text(4000), true, false)
        t |> success(length(all) >= WIDE_ROWS[1], "the counting prompt holds {WIDE_ROWS[1]} ids ({length(all)})")
        return if (length(all) < WIDE_ROWS[1])
        var inscope wide : array<array<float>>
        var inscope wide3 : array<array<float>>   //! the staged trio's wide rows: their compare's control
        let flash_knob = get_metal_prefill_attn_flash()
        let split_on = metal_prefill_attn_split_on()
        let flash_say = "DASLLAMA_METAL_PF_ATTN_FLASH {flash_knob}, the key split ready {split_on}"
        if (!split_on) {
            t |> skip("metal-35b-cut: the key-split flash does not serve on this box ({flash_say}) - its legs do not run")
        }
        with_dasllama_jobque_() {
            with_metal_rails(MetalRails(decode = false)) {
                var natt = 0l
                for (l in range64(trg.config.n_layers)) {
                    natt += layer_is_recurrent(trg.config, l) ? 0l : 1l
                }
                for (n in WIDE_ROWS) {
                    var inscope ids <- [for (i in range(n)); all[i]]
                    var sg = make_run_state(trg.config, KVDtype.f16, KVDtype.f16)
                    let pf0 = metal_prefill_stats().prefills
                    let fl0 = metal_prefill_attn_flash_served()
                    eval_(trg, sg, ids)
                    t |> equal(metal_prefill_stats().prefills - pf0, 1l, "a {n}-row call was one window the device served")
                    if (split_on) {   //! the one-pass attention, then the same window on the staged trio
                        t |> equal(metal_prefill_attn_flash_served() - fl0, natt, "... its {natt} attention layer(s) on the one-pass form ({flash_say})")
                        set_metal_prefill_attn_flash(false)
                        var s3 = make_run_state(trg.config, KVDtype.f16, KVDtype.f16)
                        let fl1 = metal_prefill_attn_flash_served()
                        eval_(trg, s3, ids)
                        set_metal_prefill_attn_flash(flash_knob)
                        t |> equal(metal_prefill_attn_flash_served() - fl1, 0l, "the knob off: the staged trio serves, no one-pass segment ({flash_say})")
                        let d3 = logits_maxdiff(sg.logits, s3.logits)
                        log_logits_pair(trg, "metal-35b-cut {n}-row window: one-pass attention against the staged trio (bar {WIDE_BAR})", sg.logits, s3.logits, d3)
                        t |> success(all_finite(s3.logits) && d3 <= WIDE_BAR, "the {n}-row window's last row on the one-pass attention within {WIDE_BAR} of the staged trio's (maxd {d3}, {flash_say})")
                        wide3 |> push_clone(s3.logits)
                        delete s3
                    }
                    var sp = make_run_state(trg.config, KVDtype.f16, KVDtype.f16)
                    let pf1 = metal_prefill_stats().prefills
                    for (at in range(n / WIDE_PIECE)) {
                        var inscope piece <- [for (i in range(WIDE_PIECE)); ids[at * WIDE_PIECE + i]]
                        eval_(trg, sp, piece)
                    }
                    t |> equal(metal_prefill_stats().prefills - pf1, int64(n / WIDE_PIECE), "... and the same ids {n / WIDE_PIECE} windows of {WIDE_PIECE} rows")
                    let d = logits_maxdiff(sg.logits, sp.logits)
                    log_logits_pair(trg, "metal-35b-cut {n}-row window: last row against the {WIDE_PIECE}-row windows' (bar {WIDE_BAR})", sg.logits, sp.logits, d)
                    t |> success(all_finite(sg.logits) && d <= WIDE_BAR, "the {n}-row window's last row within {WIDE_BAR} of the {WIDE_PIECE}-row windows' (maxd {d})")
                    wide |> push_clone(sg.logits)
                    delete sg
                    delete sp
                }
                if (split_on) {
                    short_window_takes_the_split(t, trg, all, natt)
                }
            }
        }
        let ctl = logits_maxdiff(wide[0], wide[1])
        t |> success(ctl > WIDE_BAR, "the control - the two wide windows' rows lie outside the bar of each other ({ctl})")
        if (length(wide3) == 2) {
            let ctl3 = logits_maxdiff(wide3[0], wide3[1])
            t |> success(all_finite(wide3[0]) && all_finite(wide3[1]) && ctl3 > WIDE_BAR, ("the control - the staged " +
                "trio's two wide rows lie outside the bar of each other ({ctl3}, {flash_say})"))
        }
    }
}

let private SHORT_HEAD = 2048   //! the rows ahead of the short window, one window the one-pass form serves
let private SHORT_ROWS = 64   //! a window short of the masked flash's knee, which reaches indexer layers alone

//! a short window behind a head: the key-split flash serves its `natt` attention layers, with the flash knob off the staged
//! trio does (no one-pass segment counted), and the two last rows lie within `WIDE_BAR`; the knob put back
def private short_window_takes_the_split(t : T?; var trg : Model; all : array<int64>; natt : int64) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let flash_knob = get_metal_prefill_attn_flash()
        var inscope head <- [for (i in range(SHORT_HEAD)); all[i]]
        var inscope tail <- [for (i in range(SHORT_ROWS)); all[SHORT_HEAD + i]]
        var inscope rows : array<array<float>>
        var inscope head_row : array<float>   //! the head's own last row: a sequence 64 rows short, the compare's control
        rows |> reserve(2)
        for (leg in range(2)) {
            set_metal_prefill_attn_flash(leg == 0)
            var s = make_run_state(trg.config, KVDtype.f16, KVDtype.f16)
            eval_(trg, s, head)
            if (leg == 0) {
                head_row := s.logits
            }
            let pf0 = metal_prefill_stats().prefills
            let fl0 = metal_prefill_attn_flash_served()
            let sp0 = metal_prefill_attn_split_served()
            eval_(trg, s, tail)
            t |> equal(metal_prefill_stats().prefills - pf0, 1l, "the {SHORT_ROWS}-row window behind {SHORT_HEAD} rows was one window the device served")
            t |> equal(metal_prefill_attn_split_served() - sp0, leg == 0 ? natt : 0l,
                leg == 0 ? "its {natt} attention layer(s) on the key-split flash" : "the knob off: no key-split segment")
            t |> equal(metal_prefill_attn_flash_served() - fl0, leg == 0 ? natt : 0l,
                leg == 0 ? "... each a one-pass segment" : "... and the staged trio serves it: no one-pass segment")
            rows |> push_clone(s.logits)
            delete s
        }
        set_metal_prefill_attn_flash(flash_knob)
        let d = logits_maxdiff(rows[0], rows[1])
        log_logits_pair(trg, "metal-35b-cut {SHORT_ROWS}-row window behind {SHORT_HEAD}: the key-split flash against the staged trio (bar {WIDE_BAR})", rows[0], rows[1], d)
        t |> success(all_finite(rows[0]) && all_finite(rows[1]) && d <= WIDE_BAR, "the short window's last row on the key-split flash within {WIDE_BAR} of the staged trio's (maxd {d})")
        let ctl = logits_maxdiff(rows[0], head_row)
        t |> success(all_finite(rows[0]) && all_finite(head_row) && ctl > WIDE_BAR, ("the control - the split's row against " +
            "the head's own last row, {SHORT_ROWS} rows short, lies outside the bar ({ctl})"))
    }
}

let private Q36_CUT = "Qwen3.6-35B-A3B-4L-MLX-4bit-local"   //! the 35B pack's first four blocks (`harness/mlx_cut_layers.py`): three recurrent layers, one attention layer

[test(description = "The four-block cut of the Qwen3.6-35B-A3B MLX pack keeps the pack's 8-bit router in the file's format on the Metal blob, serves its routed window on the tensor twins and on the base tile within the routed bar of the CPU rails' last row (the prompt one token short outside it), and decodes eight greedy device steps the CPU rails' token for token.")]
def test_mlx_qwen36_35b_cut(t : T?) {
    return if (!family_on(t, "qwen35moe"))
    var inscope arms <- ["metal-35b-cut"]
    var forms <- mlx_metal_forms(t, Q36_CUT, arms)
    for (f in forms) {
        if (f.on_metal) {
            f.ctx = Q36_CUT_CTX
        }
    }
    var k : RoutedKept
    with_cpu_and_gpu_model(t, "llm", "Qwen3.6-35B-A3B-4L-MLX-4bit-local", Q36_CUT_CTX, forms) $(var m, form) {
        if (form.on_metal) {
            return if (!arm_on(t, "metal-35b-cut"))
            t |> equal(m.config.n_layers, 4l, "the cut loads its four blocks")
            t |> success(router_kq(m) && fmt_at(m.router_fmt, 0l) == KqFmt.mlx8b, "the router rides the pack's 8-bit planes, no half and no f32 row beside them")
            t |> success(empty(m.router16blob) && m.router_off < 0l, "... and the blob holds no other form of it")
            k.tag = "metal-35b-cut"
            routed_metal(t, m, KqFmt.mlx4b, counting_text(24), 8, k)
            wide_windows_metal(t, m)
        } elif (alone_pass_of(form, mlx_cpu_form())) {
            routed_cpu(m, k)
        }
    }
    routed_verdict(t, k)
    delete forms
}

[test(description = "The four-block cut of the Qwen3.6-35B-A3B MLX pack with the pack's own draft head file serves the NextN rail on its Metal image: the head block's expert stacks Q5_1, its float linears the trunk router's 8-bit member, then the MTP rows - the verify's row against the plain step, the speculative walk the plain walk's token for token.")]
def test_mlx_qwen36_35b_cut_head(t : T?) {
    return if (!family_on(t, "qwen35moe"))
    let mr = MetalRows(mtp = true, mp = mtp_parity_qwen36_35b_mlx_cut())
    var mk = MetalKept()
    var forms : array<ModelForm>
    var inscope no_arms : array<string>
    metal_rows_forms(t, forms, mr, METAL_MTP_CELLS_CTX, no_arms, no_arms)
    with_cpu_and_gpu_model(t, "llm", "Qwen3.6-35B-A3B-4L-MTP-MLX-4bit-local", METAL_MTP_CELLS_CTX, forms, false) $(var m, form) {
        if (form.on_metal && arm_on(t, "mtp-head-35b-mlx")) {
            let head = m.config.n_layers
            t |> equal(m.config.n_layer_nextn, 1l, "the pack's head file loads as the NextN block")
            t |> success(m.config.nextn_h_pre_norm, "the pack's runtime record names the hidden before the final norm as the head's")
            t |> success(fmt_at(m.we1_fmt, head) == KqFmt.q51 && fmt_at(m.we2_fmt, head) == KqFmt.q51 && fmt_at(m.we3_fmt, head) == KqFmt.q51,
                "the head's 4-bit 32-group expert modules serve as Q5_1 stacks")
            t |> success(fmt_at(m.we1_fmt, 0l) == KqFmt.mlx4b, "control: the trunk's stacks keep the pack's 4-bit member")
            t |> success(router_kq(m) && fmt_at(m.router_fmt, head) == KqFmt.mlx8b, "the head's float router rides the trunk router's 8-bit member")
            t |> success(m.mtp_ehproj_fmt == KqFmt.mlx8b && fmt_at(m.wq_fmt, head) == KqFmt.mlx8b && fmt_at(m.wo_fmt, head) == KqFmt.mlx8b
                && fmt_at(m.wsh1_fmt, head) == KqFmt.mlx8b, "... and so do its float input projection, attention projections and shared expert")
        }
        metal_rows_pass(t, m, form, mr, mk)
    }
    metal_rows_verdict(t, mr, mk)
    delete forms
}
