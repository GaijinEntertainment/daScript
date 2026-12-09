options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama   // the public facade - engine + arch registrations
require dasllama/dasllama_common   // set_metal_mode, allow_cpu_prefill, generate, generate_mtp_greedy, the overrides
require dasllama/dasllama_dflash   // the subject: the DFlash2 block drafter's loader, seams and CPU arm
require dasllama/dasllama_sampling   // generate_, generate_mtp_sampled, set_seed_: the sampled walks
require dasllama/dasllama_gguf   // gguf_header_read, gguf_find_tensor: the drafter file's disk types against the loader's tags; gguf_put_le, gguf_put_str: the synthesized header's words
require dasllama/dasllama_math   // with_dasllama_jobque
require dasllama/dasllama_image   // with_image_destination, image_path_for: the drafter's lane images
require dasllama/dasllama_layout   // q8_repack, metal_kq_scale_form: the attach-time route the lanes are held to
require dasllama/dasllama_gemm_schema   // dev_block_bytes, Q8_BLOCK_ELEMS: the device planes' strides
require ?das_metal dasllama/dasllama_metal_kernels   // nolint:STYLE030,LINT019 - the Metal decode driver, inside the das_metal half
require ?das_metal dasllama/dasllama_metal_dflash   // nolint:STYLE030,LINT019 - the drafter's device arm registers at init; its site counters
require ?das_metal dasllama/dasllama_metal_decode   // nolint:STYLE030,LINT019 - the Metal decode driver registers at init
require ?das_metal dasllama/dasllama_metal_prefill   // nolint:STYLE030,LINT019 - metal_rows8_on
require ?das_metal metal/das_metal_boost   // nolint:STYLE030,LINT019 - the system device the rows8 layout probe runs on
require ?das_metal _metal_kernel_common   // nolint:STYLE030,LINT019 - with_metal_cell: the probe's planes
require ?das_metal _rows8_probe   // nolint:STYLE030,LINT019 - rows8_probe_ok: the rows8 witnesses' layout fact
require dasllama/dasllama_env   // nolint:STYLE030,LINT019 - g_env_metal.rows_mt, inside the das_metal half
require daslib/fio
require strings   // find: the refusal text's words
require _gguf_writer   // gguf_header, gguf_tensor_info, gguf_pad_data: the synthesized drafter header
require _dflash_fixture   // synth_dflash_head, mint_lane, f32_bits: the synthesized drafter's header, a lane's mint, a plane's bits
require _model_tier   // _model_tier::models_dir() + model_available() presence/size-tier gate
require _scratch_dir   // scratch_path / scratch_file: the refusal fixtures' files
require _dflash_cells   // the walks every trunk runs: lossless, sampled, the planes' tags, the discrete legs
require _mtp_cpu_cells   // invariance_ok, forced_invariance_ok, MTP_PROMPT: the NextN head's invariance pair on the large -MTP- carriers
require _compares   // first_mismatch: the facade streams' ids; nan_wide_diff: the quants' distance
require _metal_blob_twin   // metal_kernel_count: the tile attention's dispatches
require _scheduler_rig   // make_req, drain, toks_of
require _resident_feed   // resident_trunk, load_resident_at: the discrete homes' trunk
require _cpu_gpu_model   // with_cpu_and_gpu_model, the forms: the 27B trunk's block
require _parity_cells   // the parity cells the block's parity knob reaches (`_::`): the 27B trunk's model_specs parity row on its block
require dasllama/dasllama_gpu_resident   // moe_gpu_resident_verifies: the discrete walks' verifies on the resident driver
require dasllama/dasllama_gpu_tier   // RdecSpec, rdec_spec_plan, rdec_drafter_need: what the speculation ask left the plan
require ?vulkan dasllama/dasllama_vulkan_dflash   // nolint:STYLE030,LINT019 - the Vulkan arm registers at init
require ?cuda dasllama/dasllama_cuda_dflash   // nolint:STYLE030,LINT019 - the CUDA arm registers at init
require _kernel_census   // nolint:STYLE030,LINT019 - kernel_census_reset_metal, inside the das_metal halves
require _metal_mtp_cells   // the Metal MTP rail's arms on the 27B trunks' served images
require _mlx_cells   // the 27B snapshot's own cells against mlx-lm, on its snapshot block

// The DFlash2 block drafter (`dasllama/dasllama_dflash`): the loader's refusal contract, and the lossless gate every arm of
// the pass is held to - a greedy speculative walk's ids equal the plain walk's, with drafts accepted along the way - on the
// CPU arm over the planar Qwen3.8-27B (the `qwen35-27b` category) and on the Metal home's device arm over the served
// trunk, whose taped walk the CPU arm replays in the CPU home's turn at the same counts. The drafter sidecars are the 27B's own
// DFlash2 Q8_0 file and its Q4_K_M file (Q4_K planes, Q6_K at some layers' v and down) under `drafters/`; the regular DFlash
// drafter runs on the routed gemma-4-26B and, on the Metal home, on the dense Qwen3-4B (its Q8_0 file), whose device arm is a
// counted skip: its device pass does not reproduce the CPU arm's drafts. The 27B trunk's CPU cells and its discrete-home legs
// ride one load a form (`test_dflash_27b_trunk`); the routed 26B's CPU and discrete-home cells ride that trunk's block in
// `test_gpu_resident_gemma4_moe.das`; the regular DFlash drafter's Metal arms on the routed 26B and the dense Qwen3-4B ride
// the Metal form of those trunks' blocks (`metal_drafter_cell`, `_dflash_cells.das`), the 26B's prompt-capture rows its
// CPU and Metal forms (`test_mtp_gemma_drafter.das`); the 27B GGUF trunk's Metal cells ride its block's Metal form, the blob
// twin under the required mode, beside its served images for the batch rail's verify
// and, with the split NextN head, the MTP rail's arms (`_metal_mtp_cells.das`); the 27B
// snapshot trunk's Metal cells ride its snapshot block's blob twin (the same model's affine
// 4-bit snapshot: mlx4b planes, no NextN head); the E2B facade's Metal cells ride the E2B
// block's required blob twin (`dflash_e2b_facade_cell`, `_dflash_cells.das`). A cell skips
// without its files (the trunk, the drafters, the 27B snapshot), on a model file whose category the run does not name
// (`../TEST_CATEGORIES.md`), on the 27B snapshot without DASLLAMA_PARITY_FULL=1, and
// on the Metal device arms on a build without das_metal; the discrete-home cells skip on a build with no discrete GPU home,
// with no armed GPU tier (`gpu_tier_armed`), where the residency plan does not fit the card, and when interpreted. The two
// model-free cut cells' trunk-default legs skip where the environment asks a cut of its own (`DASLLAMA_DFLASH_CONFIDENCE`,
// `DASLLAMA_MTP_CHAIN_MIN_P`): there is no default left to read.
// The NextN head's lossless gate on the large -MTP- carriers sits beside them:
// self-speculative greedy decode token for token against plain decode on the
// 64-trunk-layer Qwen3.6-27B-MTP, on its block's CPU form beside its served image's MTP
// rail arms, and on the non-recurrent GLM-4.5-Air (forced rejects included), the first
// the `qwen35-27b` category's and the second the `glm45-air` category's, the invariance
// pair `_mtp_cpu_cells.das`'s.

[init]
def private allow_cpu_prefill_intent() {
    allow_cpu_prefill()   // the CPU arm prefills on the CPU by design
}

let private DRAFTER_FILE = "drafters/Qwen3.8-27B-DFlash2-GGUF/Qwen3.8-27B-DFlash2-Q8_0.gguf"
let private DRAFTER_K4_FILE = "drafters/Qwen3.8-27B-DFlash2-GGUF/Qwen3.8-27B-DFlash2-Q4_K_M.gguf"
let private DRAFTER_NV4_FILE = "drafters/Qwen3.8-27B-DFlash2-NVFP4-GGUF/Qwen3.8-27B-DFlash2-NVFP4.gguf"   //! every weight plane NVFP4, no `.scale` beside any

//! a one-layer `dflash` file 256 wide whose fc.weight is of disk type `fc_type`, its selector codebook Q8_0, and no other
//! weight tensor: the loader reads the header, then fc.weight is the first plane it plans; `fc_scale` past 0 adds the
//! tensor's `.scale` companion (one f32)
def private synth_dflash(fc_type : int; without : string = ""; fc_scale : float = 0.0) : array<uint8> {
    let d = 256ul
    var b : array<uint8>
    gguf_header(b, fc_scale != 0.0 ? 3ul : 2ul, empty(without) ? 17ul : 16ul)
    gguf_kv_str(b, "general.architecture", "dflash")
    for (kv in [("block_count", 1ul), ("embedding_length", d), ("feed_forward_length", d), ("attention.head_count", 2ul),
                ("attention.head_count_kv", 1ul), ("attention.key_length", 128ul), ("block_size", 8ul), ("conv_kernel_size", 2ul),
                ("conv_group_size", 64ul), ("selector_rank", d), ("selector_top_k", 4ul), ("attention.sliding_window", 2048ul)]) {
        if (kv._0 != without) {
            gguf_kv_u32(b, "dflash.{kv._0}", kv._1)
        }
    }
    for (kv in [("attention.layer_norm_rms_epsilon", 0x358637BDul), ("rope.freq_base", 0x49742400ul)]) {   //! 1e-6 and 1e6 as f32 bits
        gguf_kv_f32_bits(b, "dflash.{kv._0}", kv._1)
    }
    gguf_put_str(b, "dflash.target_layers")
    gguf_put_le(b, GGUF_ARRAY, 4)
    gguf_put_le(b, GGUF_I32, 4)
    gguf_put_le(b, 1ul, 8)
    gguf_put_le(b, 2ul, 4)
    gguf_kv_u32(b, "tokenizer.ggml.mask_token_id", 3ul)
    let fc_bytes = ggml_type_bytes(fc_type, int64(d * d))
    let fc_span = (fc_bytes + 31l) & ~31l
    gguf_tensor_info(b, "fc.weight", [d, d], fc_type, 0ul)
    gguf_tensor_info(b, "selector_predecessor.weight", [d, 4ul], GGML_TYPE_Q8_0, uint64(fc_span))
    let sel_span = (ggml_type_bytes(GGML_TYPE_Q8_0, int64(d) * 4l) + 31l) & ~31l
    if (fc_scale != 0.0) {
        gguf_tensor_info(b, "fc.scale", [1ul], GGML_TYPE_F32, uint64(fc_span + sel_span))
    }
    gguf_pad_data(b)
    let data0 = long_length(b)
    b |> resize(data0 + fc_span + sel_span + 32l)
    if (fc_scale != 0.0) {
        *unsafe(addr<float?>(b[data0 + fc_span + sel_span])) = fc_scale
    }
    return <- b
}

//! a synthesized drafter's bytes written under `name` in the scratch folder and loaded
def private load_synth_dflash(bytes : array<uint8>; name : string) : DflashDrafter {
    let p = path_join(scratch_path("."), name)
    fopen(p, "wb") $(f) {
        fwrite(f, bytes)
    }
    return <- load_dflash_drafter(p)
}

[test(description = "Off the matrix-unit form the Metal verify seat takes a block drafter's round with no depth set at three drafts and their seed, and the round's widest rows on the form, under a set depth, and for a trunk with no block drafter")]
def test_dflash_metal_seat_rows(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> equal(metal_verify_rows_for(true, false, false), METAL_ROWS_DRAFTS + 1l, "off the form a block drafter's round verifies the row forms' drafts and their seed")
        t |> equal(METAL_ROWS_DRAFTS, 3l, "... three drafts")
        t |> equal(metal_verify_rows_for(true, true, false), MTP_MAX_ROWS, "control: on the matrix-unit form the round keeps its widest rows")
        t |> equal(metal_verify_rows_for(true, false, true), MTP_MAX_ROWS, "control: a set depth takes its own rows")
        t |> equal(metal_verify_rows_for(false, false, false), MTP_MAX_ROWS, "control: a round with no block drafter keeps its rows")
    } else {
        t |> skip("the Metal verify seat's rows: no Metal home in this build")
    }
}

[test(description = "The drafts a block round asks with no depth set: the whole block over a dense trunk, five over a trunk of routed experts and the whole block there under a set confidence cut, three for a selector-less drafter whatever the trunk and the cut, and never more than the block holds")]
def test_dflash_default_drafts(t : T?) {
    var dr = DflashDrafter(v2 = true, nblock = 16l)
    t |> equal(dflash_default_drafts(false, dr, false), 15l, "a dense trunk: the block's drafts")
    t |> equal(dflash_default_drafts(true, dr, false), DFLASH_ROUTED_DRAFTS, "a routed trunk with no cut set: the routed cap")
    t |> equal(dflash_default_drafts(true, dr, true), 15l, "a routed trunk under a set cut: the block's, the cut ending the round")
    dr.nblock = 4l
    t |> equal(dflash_default_drafts(true, dr, false), 3l, "a block under the routed cap: the block's")
    dr.nblock = 16l
    dr.v2 = false
    t |> equal(dflash_default_drafts(false, dr, false), DFLASH_PLAIN_DRAFTS, "a selector-less drafter: its own cap")
    t |> equal(dflash_default_drafts(true, dr, true), DFLASH_PLAIN_DRAFTS, "... over a routed trunk under a set cut too: no selector, no confidence to cut by")
    delete dr
}

[test(description = "The block drafter's confidence cut: a pick's confidence is its share of its position's scored slots' softmax (an empty slot adds nothing), a round keeps the leading drafts whose confidences' running product stays at or above the cut, the setter clamps a negative cut to off, and unset a routed hyper-connection trunk runs its own default cut where every other trunk runs none; a landed round's drafts past a device cut's kept depth, landed as -1, are counted out of its drafted count")]
def test_dflash_confidence_cut(t : T?) {
    t |> run("a pick's confidence is its softmax share of the scored slots") @(t : T?) {
        let scores <- [2.0, 1.0, 0.0, -3.4e38]
        let want = 1.0 / (1.0 + exp(-1.0) + exp(-2.0))
        t |> success(abs(dflash_pick_conf(scores, 4l, 0l) - want) < 1.0e-6, "the best of three scored slots and an empty one")
        t |> success(abs(dflash_pick_conf(scores, 4l, 1l) - want * exp(-1.0)) < 1.0e-6, "control: the second slot's share is the best's times e^-1")
        t |> success(abs(dflash_pick_conf(scores, 1l, 0l) - 1.0) < 1.0e-7, "one slot holds the whole share")
        let ties <- [0.5, 0.5]
        t |> success(abs(dflash_pick_conf(ties, 2l, 0l) - 0.5) < 1.0e-7, "two equal slots halve it")
    }
    t |> run("a round keeps its drafts while the running product stays at or above the cut") @(t : T?) {
        let conf <- [0.9, 0.9, 0.5, 0.9]
        t |> equal(dflash_conf_keep(conf, 4l, 0.5), 2l, "0.9, 0.81, then 0.405 under 0.5: two drafts")
        t |> equal(dflash_conf_keep(conf, 4l, 0.4), 3l, "0.405 holds at 0.4, 0.3645 does not: three drafts")
        t |> equal(dflash_conf_keep(conf, 4l, 0.3), 4l, "every product at or above 0.3: all four")
        t |> equal(dflash_conf_keep(conf, 4l, 0.95), 0l, "the first draft under the cut: none, the round steps plain")
        t |> equal(dflash_conf_keep(conf, 2l, 0.3), 2l, "the count never passes the drafts asked")
        let edge <- [0.5]
        t |> equal(dflash_conf_keep(edge, 1l, 0.5), 1l, "a product equal to the cut is kept")
    }
    t |> run("a landed round's drafts the device cut left unverified leave its count") @(t : T?) {
        let cut <- [11l, 5l, 7l, -1l, -1l, 9l]   //! the anchor, two kept drafts, two past the kept depth, a slot past the round
        t |> equal(dflash_unverified(cut, 4l), 2l, "two of four drafts landed past the kept depth")
        t |> equal(dflash_unverified(cut, 2l), 0l, "the kept drafts alone: none")
        let whole <- [11l, 5l, 7l, 8l]
        t |> equal(dflash_unverified(whole, 3l), 0l, "control: a round no cut touched counts every draft")
    }
    t |> run("the setter clamps a negative cut to off and the getter reads it back") @(t : T?) {
        let prior = get_dflash_confidence()
        set_dflash_confidence(0.5)
        t |> equal(get_dflash_confidence(), 0.5, "the cut set")
        t |> equal(block_drafter_confidence(), 0.5, "... and read through the public surface")
        set_block_drafter_confidence(-1.0)
        t |> equal(get_dflash_confidence(), 0.0, "a negative cut is off")
        set_dflash_confidence(prior)
        unset_dflash_confidence()
    }
    t |> run("unset, a round over a hyper-connection trunk of routed experts runs the default cut and any other trunk none; a set cut stands on both, a negative one is off") @(t : T?) {
        unset_dflash_confidence()
        if (dflash_confidence_set()) {
            t |> skip("DASLLAMA_DFLASH_CONFIDENCE asks a cut in this process: no trunk default to read")
            return
        }
        var hc <- Model()
        hc.config.hc_count = 4l
        hc.config.n_expert = 8l
        var plain <- Model()
        plain.config.n_expert = 8l
        var dense <- Model()
        dense.config.hc_count = 4l
        t |> equal(dflash_round_cut(hc), DFLASH_ROUTED_CUT, "the routed hyper-connection trunk's own default")
        t |> equal(dflash_round_cut(plain), 0.0, "a routed trunk without hyper-connections keeps every draft")
        t |> equal(dflash_round_cut(dense), 0.0, "as does a hyper-connection trunk without routed experts")
        t |> equal(dflash_trunk_cut(true, false, "cuda", true), DFLASH_ROUTED_CUT, "a routed trunk on the CUDA home: the default cut")
        t |> equal(dflash_trunk_cut(true, false, "vulkan", true), DFLASH_ROUTED_CUT, "... and on the Vulkan home")
        t |> equal(dflash_trunk_cut(true, false, "metal", true), 0.0, "a routed trunk off the discrete homes keeps every draft")
        t |> equal(dflash_trunk_cut(true, true, "metal", true), DFLASH_ROUTED_CUT, "a hyper-connection routed trunk cuts on any home")
        t |> equal(dflash_trunk_cut(false, false, "cuda", true), 0.0, "a dense trunk on a discrete home keeps every draft")
        t |> equal(dflash_trunk_cut(true, true, "cuda", false), 0.0, "no cut where the selector's confidences do not reach the host")
        set_dflash_confidence(0.3)
        t |> equal(dflash_round_cut(hc), 0.3, "a set cut stands over the default")
        t |> equal(dflash_round_cut(plain), 0.3, "... and on a trunk with none")
        set_dflash_confidence(-1.0)
        t |> equal(dflash_round_cut(hc), 0.0, "a negative cut keeps every draft where the default would cut")
        unset_dflash_confidence()
        t |> equal(dflash_round_cut(hc), DFLASH_ROUTED_CUT, "unset again, the default is back")
        delete hc
        delete plain
        delete dense
    }
}

[test(description = "Unset, `mtp_round_chain_min_p` answers `MTP_HC_CHAIN_MIN_P` for a greedy round over a hyper-connection trunk of routed experts and none for its sampled round or for any other trunk; a set cut stands on every trunk and round, a cut set to zero keeps the whole depth, and the pin puts the unset state back")]
def test_mtp_chain_cut_default(t0 : T?) {
    t0 |> run("the NextN chain cut's trunk default, a set cut over it, and the pin") @(t : T?) {
        let pin = mtp_chain_min_p_pin()
        if (pin.pinned) {
            t |> skip("DASLLAMA_MTP_CHAIN_MIN_P asks a cut in this process: no trunk default to read")
            return
        }
        var hc <- Model()
        hc.config.hc_count = 4l
        hc.config.n_expert = 8l
        var plain <- Model()
        plain.config.n_expert = 8l
        var dense <- Model()
        dense.config.hc_count = 4l
        t |> equal(mtp_round_chain_min_p(hc, false), MTP_HC_CHAIN_MIN_P, "the routed hyper-connection trunk's greedy round runs the default")
        t |> equal(mtp_round_chain_min_p(hc, true), 0.0, "its sampled round drafts the whole depth")
        t |> equal(mtp_round_chain_min_p(plain, false), 0.0, "a routed trunk without hyper-connections drafts the whole depth")
        t |> equal(mtp_round_chain_min_p(dense, false), 0.0, "as does a hyper-connection trunk without routed experts")
        set_mtp_chain_min_p(0.3)
        t |> equal(mtp_round_chain_min_p(hc, false), 0.3, "a set cut stands over the default")
        t |> equal(mtp_round_chain_min_p(hc, true), 0.3, "... on a sampled round")
        t |> equal(mtp_round_chain_min_p(plain, false), 0.3, "... and on a trunk with no default")
        set_mtp_chain_min_p(0.0)
        t |> equal(mtp_round_chain_min_p(hc, false), 0.0, "a cut set to zero keeps the whole depth where the default would cut")
        restore_mtp_chain_min_p(pin)
        t |> equal(mtp_round_chain_min_p(hc, false), MTP_HC_CHAIN_MIN_P, "the pin puts the default back")
        delete hc
        delete plain
        delete dense
    }
}

[test(description = "`load_dflash_drafter` refuses a missing path, a non-GGUF file, a synthesized drafter with an IQ4_XS fc.weight (naming tensor, disk type and member) and one with a `.scale` beside a Q4_K fc.weight, each with a reason and no weights, while a Q4_K fc.weight passes tagged k4 with no scale (control) and an NVFP4 one passes tagged nv4 carrying the `.scale` beside it, or none where the file has none")]
def test_dflash_refusals(t : T?) {
    if (!arm_on(t, "dflash-refuse")) {
        return
    }
    t |> run("a missing path refuses with a reason instead of panicking") @(t : T?) {
        var dr <- load_dflash_drafter(path_join(scratch_path("."), "no-such-drafter.gguf"))
        t |> success(!dr.ok, "ok is false")
        t |> success(!empty(dr.why), "why names the refusal: '{dr.why}'")
        t |> success(empty(dr.blob) && empty(dr.fblob), "a refused load carries no weights")
        delete dr
    }
    t |> run("a file with no GGUF magic refuses with a reason") @(t : T?) {
        let p = scratch_file("junk_dflash.gguf", "not a gguf file at all, but long enough to pass the length gate")
        var dr <- load_dflash_drafter(p)
        t |> success(!dr.ok, "ok is false")
        t |> success(!empty(dr.why), "why names the refusal: '{dr.why}'")
        delete dr
    }
    t |> run("a plane of a format no arm serves refuses naming the tensor, its type and its member") @(t : T?) {
        var inscope bytes <- synth_dflash(GGML_TYPE_IQ4_XS)
        var dr <- load_synth_dflash(bytes, "iq4xs_dflash.gguf")
        t |> success(!dr.ok, "ok is false")
        t |> success(find(dr.why, "'fc.weight'") >= 0 && find(dr.why, "IQ4_XS") >= 0 && find(dr.why, "iq4xs") >= 0,
            "why names the site, the disk type and the member: '{dr.why}'")
        delete dr
    }
    t |> run("a file with three of the four DFlash2 keys refuses naming the count") @(t : T?) {
        var inscope bytes <- synth_dflash(GGML_TYPE_Q4_K, "selector_top_k")
        var dr <- load_synth_dflash(bytes, "three_key_dflash.gguf")
        t |> success(!dr.ok, "ok is false")
        t |> success(find(dr.why, "this one carries 3") >= 0, "why names the keys it carries: '{dr.why}'")
        delete dr
    }
    t |> run("the control: the same file with a Q4_K fc.weight loads that plane and refuses on the next, absent one") @(t : T?) {
        var inscope bytes <- synth_dflash(GGML_TYPE_Q4_K)
        var dr <- load_synth_dflash(bytes, "k4_dflash.gguf")
        t |> success(!dr.ok, "ok is false")
        t |> equal(dr.why, "missing tensor 'selector_hidden.weight'", "fc.weight passed the format check")
        t |> equal(dr.fc.fmt, KqFmt.k4, "fc.weight is tagged k4, its disk type")
        t |> equal(dr.fc.scale, 0.0, "a plane with no `.scale` beside it carries none")
        delete dr
    }
    t |> run("a `.scale` beside a plane of any format but NVFP4 refuses naming the tensor and its type") @(t : T?) {
        var inscope bytes <- synth_dflash(GGML_TYPE_Q4_K, "", 3.0)
        var dr <- load_synth_dflash(bytes, "k4_scaled_dflash.gguf")
        t |> success(!dr.ok, "ok is false")
        t |> success(find(dr.why, "'fc.weight'") >= 0 && find(dr.why, "per-tensor scale") >= 0 && find(dr.why, "Q4_K") >= 0,
            "why names the site, the scale and the disk type: '{dr.why}'")
        delete dr
    }
    t |> run("an NVFP4 fc.weight loads tagged nv4 with its `.scale` read, and with none beside it carries none") @(t : T?) {
        for (scale in fixed_array(3.0, 0.0)) {
            var inscope bytes <- synth_dflash(GGML_TYPE_NVFP4, "", scale)
            var dr <- load_synth_dflash(bytes, "nv4_dflash.gguf")
            t |> equal(dr.why, "missing tensor 'selector_hidden.weight'", "fc.weight passed the format check and the loader went on to the next plane")
            t |> equal(dr.fc.fmt, KqFmt.nv4, "fc.weight is tagged nv4, its disk type")
            t |> equal(dr.fc.scale, scale, "the plane carries the `.scale` the file holds ({scale})")
            delete dr
            }
    }
}

//! a whole one-layer DFlash2 drafter of `vocab` 4 and width 256: the selector projection, predecessor codebook and the
//! attention and FFN planes across Q4_K / Q5_K / Q6_K, the successor codebook and the rest Q8_0, the norms and conv bases f32,
//! every data byte hashed; `causal` writes the file's `attention.causal` key
def private synth_dflash_full(causal : bool = false) : array<uint8> {
    let d = 256ul
    let f32 = GGML_TYPE_F32
    let q8 = GGML_TYPE_Q8_0
    let ts <- [(name = "fc.weight", k = d, rows = d, gt = q8), (name = "selector_hidden.weight", k = d, rows = d, gt = GGML_TYPE_Q4_K),
        (name = "selector_predecessor.weight", k = d, rows = 4ul, gt = GGML_TYPE_Q4_K), (name = "selector_successor.weight", k = d, rows = 4ul, gt = q8),
        (name = "enc.output_norm.weight", k = d, rows = 1ul, gt = f32), (name = "output_norm.weight", k = d, rows = 1ul, gt = f32),
        (name = "blk.0.attn_q.weight", k = d, rows = d, gt = GGML_TYPE_Q4_K), (name = "blk.0.attn_k.weight", k = d, rows = 128ul, gt = GGML_TYPE_Q6_K),
        (name = "blk.0.attn_v.weight", k = d, rows = 128ul, gt = q8), (name = "blk.0.attn_output.weight", k = d, rows = d, gt = GGML_TYPE_Q5_K),
        (name = "blk.0.ffn_gate.weight", k = d, rows = d, gt = GGML_TYPE_Q4_K), (name = "blk.0.ffn_up.weight", k = d, rows = d, gt = q8),
        (name = "blk.0.ffn_down.weight", k = d, rows = d, gt = GGML_TYPE_Q6_K), (name = "blk.0.attn_conv_proj.weight", k = d, rows = 16ul, gt = q8),
        (name = "blk.0.ffn_conv_proj.weight", k = d, rows = 16ul, gt = q8), (name = "blk.0.attn_conv_base", k = 4ul * d, rows = 1ul, gt = f32),
        (name = "blk.0.ffn_conv_base", k = 4ul * d, rows = 1ul, gt = f32), (name = "blk.0.attn_norm.weight", k = d, rows = 1ul, gt = f32),
        (name = "blk.0.ffn_norm.weight", k = d, rows = 1ul, gt = f32), (name = "blk.0.attn_q_norm.weight", k = 128ul, rows = 1ul, gt = f32),
        (name = "blk.0.attn_k_norm.weight", k = 128ul, rows = 1ul, gt = f32)]
    var b : array<uint8>
    synth_dflash_head(b, uint64(long_length(ts)), causal)
    var off = 0l
    for (te in ts) {
        gguf_tensor_info(b, te.name, te.rows == 1ul ? [te.k] : [te.k, te.rows], te.gt, uint64(off))
        off += (ggml_type_bytes(te.gt, int64(te.k * te.rows)) + 31l) & ~31l
    }
    gguf_pad_data(b)
    let data0 = long_length(b)
    b |> resize(data0 + off)
    for (i in range64(off)) {
        b[data0 + i] = uint8(((uint(i) + 7u) * 2654435761u) >> 24u)
    }
    return <- b
}

//! the synthesized whole drafter written to `name` in the scratch folder; its path back
def private synth_dflash_file(name : string; causal : bool = false) : string {
    var inscope bytes <- synth_dflash_full(causal)
    let p = path_join(scratch_path("."), name)
    fopen(p, "wb") $(f) {
        fwrite(f, bytes)
    }
    return p
}

//! the device form the attach-time route built off the CPU lane's planes for `site` (`q8_repack` of the blob, the engine's
//! gather of the disk-order kq planes): the quants and the scales
def private old_route_site(cpu : DflashDrafter; sv : DflashSitePlane) : tuple<q : array<uint8>; s : array<uint8>> {
    var q, s : array<uint8>
    if (sv.w.fmt == KqFmt.q8) {
        var qs : array<uint16>
        var bases <- q8_repack(cpu.blob, [(boff = sv.w.off, n = sv.n * sv.d)], q, qs)
        s |> resize(length(qs) * 2)
        unsafe {
            memcpy(addr(s[0]), addr(qs[0]), length(qs) * 2)
        }
        delete bases
        delete qs
        return (q <- q, s <- s)
    }
    var shell = Model()
    let fi = int(sv.w.fmt)
    shell.kq[fi].q := cpu.kq[fi].q
    shell.kq[fi].s := cpu.kq[fi].s
    layout_gather_dispatch(shell, sv.w.fmt, sv.w.off, sv.n, sv.d, 0l, q, s)
    delete shell
    return (q <- q, s <- s)
}

//! `dev`'s device planes of `sv` (its first block `sv.w.off`) against the old route's bytes off the CPU lane `cpu`'s same site
def private dev_site_same(cpu : DflashDrafter; csv : DflashSitePlane; dev : DflashDrafter; dsv : DflashSitePlane) : bool {
    var inscope want <- old_route_site(cpu, csv)
    let q8 = dsv.w.fmt == KqFmt.q8
    let b = dev_block_bytes(dsv.w.fmt)
    let q0 = dsv.w.off * (q8 ? Q8_BLOCK_ELEMS : b.qsb)
    let s0 = dsv.w.off * (q8 ? 2l : b.ssb)
    return span_same(dev.dq, want.q, q0) && span_same(dev.ds, want.s, s0) if (q8)
    return span_same(dev.kq[int(dsv.w.fmt)].q, want.q, q0) && span_same(dev.kq[int(dsv.w.fmt)].s, want.s, s0)
}

//! `want` whole at `at` of `got`
def private span_same(got, want : array<uint8>; at : int64) : bool
    => at + long_length(want) <= long_length(got) && mismatch_exact(got, want, int(at), 0, length(want)) == 0

[test(description = "The block drafter's image a home, off a synthesized whole DFlash2 file: the CPU lane mints once, its image maps back with no second mint and the same planes, and with the image gone the load mints again (control); the Metal lane is the CPU lane's planes with each superblock scale plane in the Metal form and the codebooks untouched, unlike the CPU lane's own (control); the Vulkan and CUDA lanes hold no blob and lay every GEMV site byte for byte as the attach-time route built it off the CPU lane's planes, one writer for both")]
def test_dflash_image_lanes(t : T?) {
    return if (!arm_on(t, "dflash-image"))
    let p = synth_dflash_file("lanes_dflash.gguf")
    var mints = 0l
    var cpu <- mint_lane(p, DFLASH_LANE_CPU, mints)
    t |> success(cpu.ok, "the whole drafter loads: '{cpu.why}'")
    return if (!cpu.ok)
    t |> equal(mints, 1l, "the CPU lane's first load mints")
    t |> success(cpu.image_map != null, "... and serves from the image it minted")
    t |> success(!empty(cpu.book_q) && !empty(cpu.book_s) && cpu.sel_prev.fmt == KqFmt.k4, "the codebooks ride the book planes")
    let img = image_path_for(p, DFLASH_LANE_CPU)
    let m0 = dflash_mints()
    var warm <- load_dflash_drafter(img, DFLASH_LANE_CPU)
    t |> equal(dflash_mints() - m0, 0l, "the image maps back with no mint")
    t |> success(warm.image_map != null && warm.lane == DFLASH_LANE_CPU, "... served from the mapping")
    t |> success(mismatch_exact(warm.blob, cpu.blob) == 0 && mismatch_exact(warm.kq[int(KqFmt.k4)].s, cpu.kq[int(KqFmt.k4)].s) == 0
        && mismatch_exact(warm.book_q, cpu.book_q) == 0 && mismatch_exact(f32_bits(warm.fblob), f32_bits(cpu.fblob)) == 0, "... with the mint's planes")
    delete warm
    remove(img)
    var again <- mint_lane(p, DFLASH_LANE_CPU, mints)
    t |> equal(mints, 1l, "control: with the image gone the load mints again")
    delete again
    var metal <- mint_lane(p, DFLASH_LANE_METAL, mints)
    t |> equal(mints, 1l, "the Metal lane mints its own image")
    for (f in fixed_array(KqFmt.k4, KqFmt.k5, KqFmt.k6)) {
        var form := cpu.kq[int(f)].s
        metal_kq_scale_form(f, form)
        t |> success(mismatch_exact(metal.kq[int(f)].q, cpu.kq[int(f)].q) == 0, "{f}: the Metal lane's quants are the CPU lane's")
        t |> success(mismatch_exact(metal.kq[int(f)].s, form) == 0, "{f}: its scale plane is the Metal form of the CPU lane's")
        t |> success(mismatch_exact(metal.kq[int(f)].s, cpu.kq[int(f)].s) != 0, "{f}: control - the Metal form is not the CPU lane's plane")
        delete form
    }
    t |> success(mismatch_exact(metal.book_q, cpu.book_q) == 0 && mismatch_exact(metal.book_s, cpu.book_s) == 0, "the Metal lane's codebooks are the walk's form, untouched")
    var csites : array<DflashSitePlane>
    dflash_device_sites(cpu, csites)
    for (lane in fixed_array(DFLASH_LANE_VULKAN, DFLASH_LANE_CUDA)) {
        var dev <- mint_lane(p, lane, mints)
        t |> success(dev.ok && empty(dev.blob) && !empty(dev.dq) && !empty(dev.ds), "{lane}: no blob, the Q8_0 sites in the device form")
        var dsites : array<DflashSitePlane>
        dflash_device_sites(dev, dsites)
        var same = 0
        for (csv, dsv in csites, dsites) {
            same += !csv.on || dev_site_same(cpu, csv, dev, dsv) ? 1 : 0
        }
        t |> equal(same, length(csites), "{lane}: every GEMV site is the attach-time route's bytes")
        t |> success(mismatch_exact(dev.book_q, cpu.book_q) == 0, "{lane}: the codebooks are the walk's form")
        delete dsites
        delete dev
    }
    delete csites
    delete metal
    delete cpu
    for (lane in fixed_array(DFLASH_LANE_CPU, DFLASH_LANE_METAL, DFLASH_LANE_VULKAN, DFLASH_LANE_CUDA)) {
        remove(image_path_for(p, lane))
    }
    remove(p)
}

[test(description = "A block drafter's device need, off a synthesized whole DFlash2 file on the CUDA lane: the planes-and-rows term holds more than the lane's planes, a session's ring is two planes of the layout's bytes, a hundred dense slots adding a hundred positions' bytes; and the speculation ask plans the head's rounds, nothing, or - a drafter named with no discrete home asked - the drafter's round with nothing sized")]
def test_dflash_device_need(t : T?) {
    return if (!arm_on(t, "dflash-image"))
    let p = synth_dflash_file("need_dflash.gguf")
    var mints = 0l
    var dev <- mint_lane(p, DFLASH_LANE_CUDA, mints)
    t |> success(dev.ok, "the whole drafter loads on the CUDA lane: '{dev.why}'")
    if (dev.ok) {
        dflash_ring_layout(dev, true)
        let need = dflash_device_need(dev)
        let planes = long_length(dev.dq) + long_length(dev.ds) + long_length(dev.book_q) + long_length(dev.book_s)
        t |> success(planes > 0l && need.fixed > planes, "the planes-and-rows term holds the lane's planes and the pass's rows past them ({need.fixed} over {planes})")
        t |> equal(need.ring_base, 2l * dflash_ring_bytes(dev, 0l, DFLASH_DEVICE_ROWS), "a session's ring with no dense slot: the K and the V plane")
        t |> equal(need.ring_base + 100l * need.ring_pos, 2l * dflash_ring_bytes(dev, 100l, DFLASH_DEVICE_ROWS), "a hundred dense slots add a hundred positions' bytes")
    }
    delete dev
    let spec0 = rdec_spec_plan()
    let need0 = rdec_drafter_need()
    set_gpu_resident_speculation_(true)
    t |> equal(rdec_spec_plan(), RdecSpec.nextn, "no drafter named, the head taken: the head's rounds")
    set_gpu_resident_speculation_(false)
    t |> equal(rdec_spec_plan(), RdecSpec.none, "no drafter named, no head taken: nothing speculates")
    if (!gpu_want_arms_tier()) {
        set_gpu_resident_speculation_(false, p)
        t |> success(rdec_spec_plan() == RdecSpec.drafter && rdec_drafter_need().fixed == 0l, "a drafter named with no discrete home asked: its round planned, nothing sized")
    }
    set_rdec_spec_plan(spec0, need0)
    remove(image_path_for(p, DFLASH_LANE_CUDA))
    remove(p)
}

[test(description = "A drafter file's `attention.causal` key lands on the loaded drafter and comes back off its image with no second mint, and a file without the key loads as attending both ways")]
def test_dflash_causal_flag(t : T?) {
    return if (!arm_on(t, "dflash-image"))
    let p = synth_dflash_file("causal_dflash.gguf", true)
    var mints = 0l
    var dr <- mint_lane(p, DFLASH_LANE_CPU, mints)
    t |> success(dr.ok, "the causal drafter loads: '{dr.why}'")
    t |> success(dr.causal, "the file's key lands on the drafter")
    t |> equal(mints, 1l, "its first load mints")
    delete dr
    let m0 = dflash_mints()
    var warm <- load_dflash_drafter(image_path_for(p, DFLASH_LANE_CPU), DFLASH_LANE_CPU)
    t |> equal(dflash_mints() - m0, 0l, "the image maps back with no mint")
    t |> success(warm.ok && warm.causal, "... and holds the flag")
    delete warm
    var both <- mint_lane(synth_dflash_file("both_ways_dflash.gguf"), DFLASH_LANE_CPU, mints)
    t |> success(both.ok && !both.causal, "control: a file without the key attends both ways")
    delete both
}

[test(description = "The block drafter's device seat is keyed by the home asked: the discrete homes' one decode override maps to the tier's discrete home and every other override to itself, and on a discrete build the asked home's own arm is seated under its name")]
def test_dflash_home_keyed_seat(t : T?) {
    t |> run("an attach looks its arm up under the home asked") @(t : T?) {
        t |> equal(dflash_home_of("vulkan", "cuda"), "cuda", "the discrete override with the CUDA home asked: the CUDA arm")
        t |> equal(dflash_home_of("vulkan", "vulkan"), "vulkan", "the discrete override with the Vulkan home asked: the Vulkan arm")
        t |> equal(dflash_home_of("metal", "cuda"), "metal", "the Metal override: the Metal arm")
        t |> equal(dflash_home_of("", "cuda"), "", "no override: the CPU arm")
        static_if (typeinfo builtin_module_exists(vulkan) || typeinfo builtin_module_exists(cuda)) {
            static_if (!typeinfo builtin_module_exists(das_metal)) {
                t |> success(dflash_seated(gpu_home()), "the {gpu_home()} home's arm is seated under its own name")
            }
        }
    }
}

[test(description = "With the Metal home active an attach whose arm declines - a trunk that is not the metal-blob flavor - fails naming the arm's reason and leaves no drafter attached, where on the CPU home attaches over the CPU lane (control)")]
def test_dflash_gpu_decline_fails(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return if (!arm_on(t, "dflash-image"))
        let p = synth_dflash_file("decline_dflash.gguf")
        var m = Model()
        m.config.dim = 256l
        m.config.vocab_size = 4l
        m.config.n_layers = 2l
        on_metal_trunk() {
            let why = attach_dflash_drafter(m, p)
            t |> success(find(why, "the metal arm declines the drafter") >= 0 && find(why, "metal-blob") >= 0, "the attach fails naming the arm's reason: '{why}'")
            t |> success(!dflash_drafter_attached(m), "... and no drafter is attached")
        }
        let cpu_why = attach_dflash_drafter(m, p)
        t |> equal(cpu_why, "", "control: on the CPU home the same drafter attaches")
        t |> success(!dflash_on_device(), "... its pass on the CPU")
        detach_dflash_drafter()
        delete m
        for (lane in fixed_array(DFLASH_LANE_CPU, DFLASH_LANE_METAL)) {
            remove(image_path_for(p, lane))
        }
        remove(p)
    } else {
        t |> skip("the Metal home's decline: no Metal home in this build")
    }
}

let private SHALLOW_DEPTH = 3l   //! the asked round's drafts, under the block's seven

//! the device arm's greedy walk round by round at `depth` (0 = no depth set, the drafter's whole block): every drafting round's
//! verify runs `depth` rows (unset: past SHALLOW_DEPTH) and the anchor's (`metal_verify_split`) and the round counts every one
//! of those rows' drafts, the confidence cut pinned off (`set_dflash_confidence(0)`) - the ids the plain walk's
def private depth_walk(t : T?; m : Model; drafter : string; depth : int64; tag : string) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let why = attach_dflash_drafter(m, path_join(_model_tier::models_dir(), drafter))
        t |> equal(why, "", "{tag}: the drafter attaches")
        return if (!empty(why))
        let pin = mtp_depth_pin()
        if (depth > 0l) {
            set_mtp_depth(depth)
        } else {
            clear_mtp_depth()
        }
        let prompt <- encode(m, PROMPT, true)
        let np = long_length(prompt)
        let total = np - 1l + STEPS
        var s1 = make_run_state(m.config, KVDtype.f16, KVDtype.f16)
        let plain <- generate(m, s1, prompt, int(total))
        var s2 = make_run_state(m.config, KVDtype.f16, KVDtype.f16)
        let spec0 = get_mtp_spec()
        set_mtp_spec(true)
        var ids <- [for (i in range64(1l, np)); prompt[i]]
        ids |> reserve(total)
        forward_prefill(m, s2, prompt, np, 0l)
        s2.n_past = np
        let vocab = m.config.vocab_size
        var tok = parallel_argmax(s2.logits, vocab)
        var rounds = 0l
        var off = 0l
        let conf0 = get_dflash_confidence()
        let conf0_set = dflash_confidence_set()
        set_dflash_confidence(0.0)   //! no cut: every row's draft counts
        while (long_length(ids) < total) {
            ids |> push(tok)
            break if (long_length(ids) >= total)
            let d0 = s2.mtp_drafted
            let a = mtp_spec_round(m, s2, tok)
            let drafted = s2.mtp_drafted - d0
            if (drafted > 0l) {
                rounds++
                let rows = metal_verify_split().rows
                let deep_ok = depth > 0l ? rows == depth + 1l : rows > SHALLOW_DEPTH + 1l
                let count_ok = drafted == rows - 1l
                if (!deep_ok || !count_ok) {
                    off++
                    to_log(LOG_WARNING, "{tag}: a round drafted {drafted} and verified {rows} rows\n")
                }
            }
            for (j in range64(a)) {
                break if (long_length(ids) >= total)
                ids |> push(s2.mtp_vbatch[j + 1l])
            }
            break if (long_length(ids) >= total)
            tok = parallel_argmax(s2.logits, vocab)
        }
        set_mtp_spec(spec0)
        restore_mtp_depth(pin)
        if (conf0_set) {
            set_dflash_confidence(conf0)
        } else {
            unset_dflash_confidence()
        }
        detach_dflash_drafter()
        let asked = depth > 0l ? "{depth}" : "the whole block"
        t |> success(rounds > 0l && off == 0l, "{tag}: {rounds - off} of {rounds} drafting rounds verified {asked} and the anchor and counted every draft, the confidence cut off")
        var same = 0l
        while (same < long_length(plain) && same < long_length(ids) && plain[same] == ids[same]) {
            same++
        }
        t |> equal(same, long_length(plain), "{tag}: the walk == plain token for token (plain '{decode(m, plain)}', the walk '{decode(m, ids)}')")
        t |> equal(length(ids), length(plain), "{tag}: the walks are the same length")
        delete s1
        delete s2
    }
}

//! the rows8 form's layout probe, run by this test on the system device: false where the box's cooperative layout is another
//! generation's or no Metal-4 pipeline compiles (false off the Metal build)
def private rows8_layout_probe(t : T?) : bool {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var dev = metal_create_system_default_device()
        return false if (dev == null)
        var queue = metal_new_command_queue(dev)
        var ok = false
        with_metal_cell(dev, queue) $(var mc : MetalCell) {
            var err : string
            ok = rows8_probe_ok(t, mc, err)
        }
        metal_release(queue)
        metal_release(dev)
        return ok
    } else {
        return false
    }
}

//! the device arm's weight sites since the attach: every format in `fmts` among the pass's sites, and where the box runs the rows8
//! form - this test's layout probe passes and DASLLAMA_METAL_ROWS_MT is on, the engine's rows8 gate held to the same answer - among
//! its sites; and every format in `trunk_fmts` among the trunk's rows8 sites
def private site_witnesses(t : T?; fmts, trunk_fmts : array<KqFmt>; tag : string; rows8 : bool = true) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        for (f in fmts) {
            t |> success(metal_dflash_sites(f) > 0l, "{tag}: the device arm encoded {metal_dflash_sites(f)} sites over {f} planes")
        }
        let probe = rows8_layout_probe(t)
        let knob = g_env_metal.rows_mt
        t |> equal(metal_rows8_on(), probe && knob,
            "{tag}: the engine's rows8 gate is the layout probe's answer ({probe}) under DASLLAMA_METAL_ROWS_MT={knob}")
        return if (!probe || !knob || !rows8)   //! `rows8` off: the drafter's formats have no rows8 member
        t |> success(metal_dflash_rows8_sites() > 0l, "{tag}: the rows8 form served {metal_dflash_rows8_sites()} of the device arm's sites")
        for (f in fmts) {
            t |> success(metal_dflash_rows8_sites_of(f) > 0l, "{tag}: the rows8 form served {metal_dflash_rows8_sites_of(f)} sites over {f} planes")
        }
        for (f in trunk_fmts) {
            t |> success(metal_rows8_sites_of(f) > 0l, "{tag}: the rows8 form served {metal_rows8_sites_of(f)} of the trunk's verify sites over {f} planes")
        }
    }
}

//! the drafter's record knob and the Metal drafter's select, accept, replay, pass-ahead and walk-split knobs
struct private MetalDflashKnobs {
    record : bool
    select : bool
    accept : bool
    tape : bool
    unwaited : bool
    pass_ahead : bool
    walk_split : bool
}

//! every knob as its getter reads it (the Metal ones false off the Metal build)
def private metal_dflash_knobs() : MetalDflashKnobs {
    var k = MetalDflashKnobs(record = dflash_record_on())
    static_if (typeinfo builtin_module_exists(das_metal)) {
        k.select = get_metal_dflash_select()
        k.accept = get_metal_dflash_accept()
        k.tape = get_metal_replay_tape()
        k.unwaited = get_metal_replay_unwaited()
        k.pass_ahead = get_metal_pass_ahead()
        k.walk_split = get_metal_dflash_walk_split()
    }
    return k
}

//! every knob of `k` written through its setter
def private set_metal_dflash_knobs(k : MetalDflashKnobs) {
    set_dflash_record(k.record)
    static_if (typeinfo builtin_module_exists(das_metal)) {
        set_metal_dflash_select(k.select)
        set_metal_dflash_accept(k.accept)
        set_metal_replay_tape(k.tape)
        set_metal_replay_unwaited(k.unwaited)
        set_metal_pass_ahead(k.pass_ahead)
        set_metal_dflash_walk_split(k.walk_split)
    }
}

//! the lossless gate on the Metal home's device arm over the served `trunk` with the drafter file `drafter`, every format in
//! `fmts` counted among the pass's sites and the rows8 form serving where the box runs it - and every format in `trunk_fmts`
//! among the trunk's rows8 sites -, every pass's selector on the device and held for the verify, every held verify's accept on
//! the device, every reject's replay unwaited over the tape in place; the same walk with the host's accept over every landed
//! row and every replay waited, then with the host's selector over the device pass and the tape copied back,
//! each drafting the same ids and accepting the same count; the first walk taped for the CPU home's arm (`cpu_arm_on_device_tape`)
def private metal_lossless_legs(t : T?; var m : Model; drafter : string; fmts, trunk_fmts : array<KqFmt>;
                                tag : string; rows8 : bool) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let knobs0 = metal_dflash_knobs()
        let fold0 = get_metal_dn_fold()
        var knobs = MetalDflashKnobs(record = true, select = true, accept = true, tape = true, unwaited = true, pass_ahead = true)
        knobs.walk_split = knobs0.walk_split
        set_metal_dflash_knobs(knobs)
        set_metal_dn_fold(false)   //! these legs count the reject's replays: the shadow region's round
        //! the device selector draws over the draft cut's rows, the host's selector over the vocabulary: uncut, one distribution
        with_metal_draft_rows(0l) {
            metal_lossless_trunk_legs(t, m, drafter, fmts, trunk_fmts, tag, rows8)
        }
        set_metal_dn_fold(fold0)
        set_metal_dflash_knobs(knobs0)
    }
}

//! `metal_lossless_legs`' walks on the Metal trunk, its knobs set
def private metal_lossless_trunk_legs(t : T?; var m : Model; drafter : string; fmts, trunk_fmts : array<KqFmt>;
                                      tag : string; rows8 : bool) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        on_metal_trunk() {
            let rp0 = metal_verify_replays()
            let tape0 = metal_verify_replays_in_place()
            let fold0 = metal_verify_folds()
            let dev = metal_lossless_walk(t, m, drafter, true, "{tag} device arm", tape = true)
            var inscope dev_drafts <- dflash_recorded_drafts()
            let rp1 = metal_verify_replays()
            let tape1 = metal_verify_replays_in_place()
            let fold1 = metal_verify_folds()
            t |> success(fold1.alone == fold0.alone && fold1.adopted == fold0.adopted,
                "{tag}: the fold off, no verify folds its kept rows ({fold1.alone - fold0.alone} alone, {fold1.adopted - fold0.adopted} at a verify's head)")
            t |> success(rp1.total > rp0.total && rp1.unwaited - rp0.unwaited == rp1.total - rp0.total,
                "{tag}: every rejected round's recurrent replay committed unwaited ({rp1.unwaited - rp0.unwaited} of {rp1.total - rp0.total})")
            t |> equal(tape1 - tape0, rp1.total - rp0.total, "{tag}: every replay read the verify's tape in place")
            let sel = metal_dflash_selected()
            t |> success(sel.held > 0l && sel.held == sel.selected, "{tag}: the device selector ended {sel.selected} passes, {sel.held} of them held for the verify unwaited")
            t |> equal(metal_dflash_accepted(), sel.held, "{tag}: every held pass's verify landed its accept on the device")
            site_witnesses(t, fmts, trunk_fmts, tag, rows8)
            let pa = metal_pass_ahead_rounds()
            t |> success(pa.taken > 0l && pa.lost == 0l,
                "{tag}: the rounds took {pa.taken} passes committed behind their verifies and dropped {pa.lost} ({pa.declined} rounds built none)")
            detach_dflash_drafter()
            set_metal_dflash_accept(false)
            set_metal_replay_unwaited(false)
            set_dflash_record(true)
            let host_acc = metal_lossless_walk(t, m, drafter, true, "{tag} device arm, the host's accept, the replays waited")
            var inscope host_acc_drafts <- dflash_recorded_drafts()
            t |> success(metal_dflash_selected().held > 0l && metal_dflash_accepted() == 0l, "{tag}: the knob off, the held passes' verifies land every row for the host's accept")
            let rp2 = metal_verify_replays()
            t |> success(rp2.total > rp1.total && rp2.unwaited == rp1.unwaited, "{tag}: the replay knob off, every replay waited in the rollback seat ({rp2.total - rp1.total})")
            detach_dflash_drafter()
            set_metal_dflash_accept(true)
            set_metal_replay_unwaited(true)
            t |> equal(host_acc, dev, "{tag}: the host's accept over every landed row accepts the device accept's count")
            same_drafts(t, m, dev_drafts, host_acc_drafts, "{tag}: the device accept's rounds draft the host accept's")
            set_metal_dflash_select(false)
            set_metal_replay_tape(false)
            set_dflash_record(true)
            let tape2 = metal_verify_replays_in_place()
            let rp3 = metal_verify_replays()
            let host_sel = metal_lossless_walk(t, m, drafter, true, "{tag} device arm, the host's selector, the tape copied back")
            var inscope host_drafts <- dflash_recorded_drafts()
            t |> equal(metal_dflash_selected().selected, 0l, "{tag}: the knob off, no pass ends on the device selector")
            t |> success(metal_verify_replays().total > rp3.total && metal_verify_replays_in_place() == tape2,
                "{tag}: the tape knob off, every replay copied its tape back into the stage planes")
            detach_dflash_drafter()
            set_metal_dflash_select(true)
            set_metal_replay_tape(true)
            set_dflash_record(false)
            t |> equal(host_sel, dev, "{tag}: the host's selector over the device pass accepts the device selector's count")
            same_drafts(t, m, dev_drafts, host_drafts, "{tag}: the device selector's drafts are the host selector's")
            metal_pass_ahead_legs(t, m, drafter, dev, dev_drafts, tag)
            metal_dn_fold_legs(t, m, drafter, dev, dev_drafts, tag)
            depth_walk(t, m, drafter, SHALLOW_DEPTH, "{tag} device arm at depth {SHALLOW_DEPTH}")
            depth_walk(t, m, drafter, 0l, "{tag} device arm, no depth set")
        }
    }
}

//! the device arm's walk again with the pass encoded after its verify lands (no pass taken), drafting `dev_drafts` and
//! accepting `dev`: the pass-ahead knob moves only where the next pass's command buffer is committed, so both walks' logits are
//! bit-identical
def private metal_pass_ahead_legs(t : T?; var m : Model; drafter : string; dev : int64; dev_drafts : array<int64>; tag : string) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let pa0 = get_metal_pass_ahead()
        set_metal_pass_ahead(false)
        set_dflash_record(true)
        let waited = metal_lossless_walk(t, m, drafter, true, "{tag} device arm, the pass encoded after the verify")
        var inscope waited_drafts <- dflash_recorded_drafts()
        t |> equal(metal_pass_ahead_rounds().taken, 0l, "{tag}: the knob off, no pass is committed behind a verify")
        detach_dflash_drafter()
        set_metal_pass_ahead(pa0)
        set_dflash_record(false)
        t |> equal(waited, dev, "{tag}: the pass encoded after the verify accepts the count of the pass committed behind it")
        same_drafts(t, m, dev_drafts, waited_drafts, "{tag}: the pass committed behind the verify drafts the waited round's ids")
    }
}

//! the device arm's walk again with the recurrent verify's kept rows folded, drafting `dev_drafts` and accepting `dev`: alone
//! where no pass stands behind the verify, then at the next verify's head behind a pass committed ahead; the fold runs the
//! rows stamp's arithmetic in the same order, held bit for bit by `dn_fold_gate` (`test_metal_prefill_kernels.das`), so the
//! folded walks' logits are the replayed walk's bit for bit
def private metal_dn_fold_legs(t : T?; var m : Model; drafter : string; dev : int64; dev_drafts : array<int64>; tag : string) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let fold0 = get_metal_dn_fold()
        let pa0 = get_metal_pass_ahead()
        set_metal_dn_fold(true)
        set_metal_pass_ahead(false)
        set_dflash_record(true)
        let f0 = metal_verify_folds()
        let alone = metal_lossless_walk(t, m, drafter, true, "{tag} device arm, the kept rows folded, the pass after the verify")
        var inscope alone_drafts <- dflash_recorded_drafts()
        let f1 = metal_verify_folds()
        t |> success(f1.alone > f0.alone,
            "{tag}: no pass behind the verify, {f1.alone - f0.alone} rejects folded alone ({f1.adopted - f0.adopted} full accepts at the next verify's head)")
        detach_dflash_drafter()
        t |> equal(alone, dev, "{tag}: the folded round accepts the replayed round's count")
        same_drafts(t, m, dev_drafts, alone_drafts, "{tag}: the folded round drafts the replayed round's ids")
        set_metal_pass_ahead(true)
        set_dflash_record(true)
        let head = metal_lossless_walk(t, m, drafter, true, "{tag} device arm, the kept rows folded, the pass behind the verify")
        var inscope head_drafts <- dflash_recorded_drafts()
        let f2 = metal_verify_folds()
        let pa = metal_pass_ahead_rounds()
        t |> success(f2.adopted - f1.adopted > f1.adopted - f0.adopted && pa.taken > 0l && pa.lost == 0l,
            "{tag}: behind {pa.taken} passes committed ahead, {f2.adopted - f1.adopted} verifies folded at their heads ({f2.alone - f1.alone} folds alone)")
        t |> success(f2.alone - f1.alone < f1.alone - f0.alone, "{tag}: a reject behind whose verify a pass stands folds at the next verify's head, not alone")
        detach_dflash_drafter()
        set_metal_dn_fold(fold0)
        set_metal_pass_ahead(pa0)
        set_dflash_record(false)
        t |> equal(head, dev, "{tag}: the round folding at the verify's head accepts the replayed round's count")
        same_drafts(t, m, dev_drafts, head_drafts, "{tag}: the round folding at the verify's head drafts the replayed round's ids")
    }
}

//! the lossless legs (`metal_lossless_legs`) over the served trunk `m`, the drafter file present
def private lossless_metal_cell(t : T?; var m : Model; drafter : string;
                                fmts, trunk_fmts : array<KqFmt>; tag : string;
                                rows8 : bool = true) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return if (!model_available(t, path_join(_model_tier::models_dir(), drafter)))
        metal_lossless_legs(t, m, drafter, fmts, trunk_fmts, tag, rows8)
    } else {
        t |> skip("{tag}: no das_metal in this build")
    }
}


//! the 27B trunk's CPU cells on the CPU form `m`, each under its arm, the Metal mode off (put back): the sampled acceptances
//! and the lossless walk of each drafter file, the K-quant and NVFP4 files' planes held to their disk types
[cold_path]
def private dflash_27b_cpu_cells(t : T?; var m : Model) {
    with_cpu_drafter_scope(m) {
        unsafe {   //! the cells capture the loaded trunk by reference
            t |> run("On the 27B trunk with the Q8_0 DFlash2 drafter on the CPU arm, the exact-accept sampled speculative walk spends one draw a judged row with drafts accepted and opens on the plain seeded sampled walk's first id, honors a stop id, and both rejection walks accept some drafts and reject some") @capture(& m)(t : T ?) {
                return if (!arm_on(t, "dflash-27b-sampled-cpu") || !model_available(t, path_join(_model_tier::models_dir(), DRAFTER_FILE)))
                sampled_modes_walk(t, m, DRAFTER_FILE, false, "sampled cpu")
            }
            t |> run("On the planar 27B Q4_K_M trunk with the Q8_0 DFlash2 drafter on the CPU arm, the greedy speculative walk emits the plain greedy walk's ids token for token with drafts accepted") @capture(& m)(t : T ?) {
                return if (!arm_on(t, "dflash-27b-cpu"))
                cpu_drafter_lossless(t, m, DRAFTER_FILE, "cpu", false)
            }
            t |> run("The Q4_K_M DFlash2 drafter tags every plane with its disk type's format, and on the CPU arm its greedy speculative walk emits the plain greedy walk's ids token for token with drafts accepted") @capture(& m)(t : T ?) {
                return if (!arm_on(t, "dflash-27b-k4-cpu"))
                cpu_drafter_lossless(t, m, DRAFTER_K4_FILE, "k4 cpu", true)
            }
            t |> run("The NVFP4 DFlash2 drafter tags every plane nv4, and on the CPU arm its greedy speculative walk emits the plain greedy walk's ids token for token with drafts accepted") @capture(& m)(t : T ?) {
                return if (!arm_on(t, "dflash-27b-nv4-cpu"))
                cpu_drafter_lossless(t, m, DRAFTER_NV4_FILE, "nv4 cpu", true)
            }
        }
    }
}

//! the 27B trunk's discrete-home cell on the drafter form `m`: each drafter file's legs on the device arm
def private dflash_27b_discrete_cells(t : T?; m : Model) {
    discrete_drafter_cell(t, m, "On the 27B's resident trunk on the serving discrete home, the Q8_0, Q4_K_M and NVFP4 DFlash2 drafters' greedy walks on the device arm are the plain walk's on the same device (a driver-against-itself compare, every walk's trunk served on the driver and its verifies on the resident driver), every pass ending on the device's top-k and walk, and the host's walk and selector draft the same ids",
        "dflash-27b-discrete", [DRAFTER_FILE, DRAFTER_K4_FILE, DRAFTER_NV4_FILE], "27B discrete")
}

//! the 27B trunk's Metal cells on its Metal form `m` (the blob twin, required), each under its arm and with its drafter file:
//! the sampled acceptances, the lossless gate of each drafter file, the joint streams
[cold_path]
def private dflash_27b_metal_cells(t : T?; var m : Model) {
    unsafe {   //! the cells capture the loaded trunk by reference
        t |> run("On the Metal device arm over the 27B GGUF trunk, the exact-accept sampled walk spends one draw a judged row and equals the plain seeded sampled walk token for token with drafts accepted, honors a stop id, both rejection walks accept some drafts and reject some, drawn drafts end on the device selector, and verify-ahead off or the soft pick off reproduce the same stream") @capture(& m)(t : T ?) {
            let drafter = path_join(_model_tier::models_dir(), DRAFTER_FILE)
            return if (!arm_on(t, "dflash-27b-sampled-metal") || !model_available(t, drafter))
            on_metal_trunk() {
                //! the device selector draws over the draft cut's rows, the host's walk over the vocabulary: uncut, one distribution
                with_metal_draft_rows(0l) {
                    sampled_modes_walk(t, m, DRAFTER_FILE, device = true, tag = "sampled metal", tokens_hold = true)
                }
            }
        }
        t |> run("On the Metal device arm over the 27B GGUF trunk the greedy DFlash walk is lossless; device accept and selector match the host's drafts and accept count, replays commit unwaited on the tape, the CPU arm on the device's captures accepts the same counts in the CPU home's turn, and depth pins hold") @capture(& m)(t : T ?) {
            let drafter = path_join(_model_tier::models_dir(), DRAFTER_FILE)
            return if (!arm_on(t, "dflash-27b-metal") || !model_available(t, drafter))
            metal_lossless_legs(t, m, DRAFTER_FILE, [KqFmt.q8], array<KqFmt>(), "metal", true)
        }
        t |> run("The Q4_K_M DFlash2 drafter tags planes by disk type and its greedy walk on the Metal device arm is lossless, with k4 and k6 sites encoded by the pass and device and host accept and selector agreeing") @capture(& m)(t : T ?) {
            let drafter = path_join(_model_tier::models_dir(), DRAFTER_K4_FILE)
            return if (!arm_on(t, "dflash-27b-k4-metal") || !model_available(t, drafter))
            planes_tag_disk_types(t, drafter, "k4 metal")
            metal_lossless_legs(t, m, DRAFTER_K4_FILE, [KqFmt.k4, KqFmt.k6], array<KqFmt>(),
                "k4 metal", true)
        }
        t |> run("The NVFP4 DFlash2 drafter's greedy walk on the Metal device arm is the plain walk's on the same device (a driver-against-itself compare, every walk's trunk calls counted on the device), with nv4 sites encoded by the pass, the selector walking its NVFP4 codebooks on the device, and device and host accept and selector agreeing") @capture(& m)(t : T ?) {
            let drafter = path_join(_model_tier::models_dir(), DRAFTER_NV4_FILE)
            return if (!arm_on(t, "dflash-27b-nv4-metal") || !model_available(t, drafter))
            planes_tag_disk_types(t, drafter, "nv4 metal")
            metal_lossless_legs(t, m, DRAFTER_NV4_FILE, [KqFmt.nv4], array<KqFmt>(), "nv4 metal",
                false)
        }
        t |> run("On the 27B hybrid's Metal home with its DFlash2 drafter attached, two streams through the scheduler ride the verify seat's joint groups, each the plain scheduler's token for token, together accepting what each accepts alone within a fifth") @capture(& m)(t : T ?) {
            let drafter = path_join(_model_tier::models_dir(), DRAFTER_FILE)
            return if (!arm_on(t, "dflash-27b-joint") || !model_available(t, drafter))
            on_metal_trunk() {
                t |> equal(attach_block_drafter(m, drafter), "", "the drafter attaches")
                joint_streams_leg(t, m)
                detach_block_drafter()
            }
        }
    }
}

let private DFLASH_27B_METAL_ARMS = fixed_array("dflash-27b-sampled-metal", "dflash-27b-metal",
    "dflash-27b-k4-metal",     "dflash-27b-nv4-metal", "dflash-27b-joint")

//! whether a 27B cell's arm is on, no skip registered: a block none of whose arms the filter keeps loads nothing
def private dflash_27b_arms_on() : bool {
    return (any_arm_on(["dflash-27b-sampled-cpu", "dflash-27b-cpu", "dflash-27b-k4-cpu",
        "dflash-27b-nv4-cpu", "dflash-27b-discrete"]) || any_arm_on(DFLASH_27B_METAL_ARMS))
}

[test(description = "`arms_reached` keeps a list of arms when the arm filter is empty or one of its stripped tokens is a substring of one of the names, and drops it when no token reaches any name")]
def test_arms_reached(t : T?) {
    t |> success(arms_reached("", ["a-cpu"]), "an empty filter reaches every list")
    t |> success(arms_reached("x, -metal", fixed_array("a-cpu", "b-metal")), "a token, its comma space stripped, reaches the second name")
    t |> success(!arms_reached("gpu", ["a-cpu", "b-metal"]), "no token reaches any name (the control)")
    t |> success(!arms_reached("cpu", array<string>()), "an empty list under a filter")
}

[test(description = "`on_metal_dflash_trunk` (`on_metal_trunk` with the block drafter) runs its body under the Metal decode override, then puts back the override it found, the block drafter and the decode and prefill drivers down with no Metal object left; a skip on a build without das_metal")]
def test_on_metal_trunk(t : T?) {
    static_if (!typeinfo builtin_module_exists(das_metal)) {
        t |> skip("no das_metal in this build")
    } else {
        let found = active_decode_override()
        select_decode_override("")
        var inside = ""
        on_metal_dflash_trunk() {
            inside = active_decode_override()
        }
        t |> equal(inside, "metal", "the body runs under the Metal decode override")
        t |> equal(active_decode_override(), "", "the override found (none) is back")
        t |> equal(metal_log_leaks_if_any(), 0l, "no Metal object left after the drivers' shutdown")
        select_decode_override(found)
    }
}

[test(description = "On the planar Qwen3.8-27B Q4_K_M trunk on the CPU arm, with the Q8_0 DFlash2 drafter the exact-accept sampled speculative walk spends one draw a judged row with drafts accepted and opens on the plain seeded sampled walk's first id, honors a stop id, and both rejection walks accept some drafts and reject some, and the greedy speculative walks of the Q8_0, Q4_K_M and NVFP4 drafters emit the plain greedy walk's ids token for token with drafts accepted, the K-quant and NVFP4 files' planes tagged with their disk types; on the serving discrete home's drafter form each drafter's greedy walk on the device arm is the plain walk's on the same device, every pass ending on the device's top-k and walk, the host's walk and selector drafting the same ids; on the Metal form, the file's blob twin under the required mode, the exact sampled walk holds the CPU arm's draws and equals the plain seeded sampled walk token for token, the rejection walks accept some drafts and reject some with drawn drafts on the device selector, each drafter file's greedy walk on the device arm is lossless with its formats' sites encoded by the pass, device and host accept and selector agreeing, replays unwaited on the tape and the CPU arm on the device's captures accepting the same count, depth pins hold, and two streams through the scheduler ride the verify seat's joint groups, each the plain scheduler's token for token; on the Metal home's served image, one load on a das_metal build, the batch rail serves a same-slab verify's recurrent deltanet rows as one group, with no decline, the rows within 2.0 of the plain GPU step; on the served image with the Q8_0 NextN head loaded as a split shard beside the trunk, where the head file sits, the Metal MTP rail's verify rows within 0.5 of the plain GPU step and speculative free-run matching plain exactly; on the parity row's CPU form, on every box, the file's frozen greedy ids token for token with its chunked-prefill arm; each form loads once")]
def test_dflash_27b_trunk(t : T?) {
    return if (!family_on(t, "qwen35"))
    var forms <- dflash_27b_forms(t)
    let parity = empty(arm_why("dflash-27b-cpu"))
    if (empty(forms) && !parity) {
        delete forms
        return
    }
    with_cpu_and_gpu_model(t, "llm", "Qwen3.8-27B-Q4_K_M.gguf", HOST_CTX, forms, parity = parity) $(var m, form) {
        if (form.metal_image) {
            dflash_27b_image_cells(t, m, form)
        } elif (form.on_metal) {
            dflash_27b_metal_cells(t, m)
        } elif (form.on_gpu) {
            dflash_27b_discrete_cells(t, m)
        } else {
            dflash_27b_cpu_cells(t, m)
        }
    }
    delete forms
}

let private DFLASH_27B_TRUNK = "Qwen3.8-27B-Q4_K_M.gguf"   //! the drafter cells' trunk
//! the 27B trunk's Q8_0 NextN head as a split shard
let private SPLIT_HEAD_FILE = "mtp-Qwen3.8-27B-Q8_0.gguf"

//! the 27B trunk's forms: the drafter's CPU, discrete and Metal twin
//! forms where the arm filter keeps a drafter cell; the served image
//! for the batch rail's verify where its arms reach it; the served
//! image with the split head pinned where the head file sits
def private dflash_27b_forms(t : T?) : array<ModelForm> {
    var forms : array<ModelForm>
    if (dflash_27b_arms_on()) {
        forms |> push(cpu_cells_form())
        static_if (typeinfo module_exists(dasllama_vulkan_dflash)
                || typeinfo module_exists(dasllama_cuda_dflash)) {
            forms |> push(discrete_drafter_form())
        } else {
            skip_cell(t, ("{DFLASH_27B_TRUNK}, {form_name(discrete_drafter_form())}: " +
                "27B discrete: no discrete GPU home in this build"))
        }
        if (any_arm_on(DFLASH_27B_METAL_ARMS)) {
            forms |> push(metal_form(ctx = HOST_CTX))
        }
    } else {
        skip_cell(t, ("the arm filter keeps none of the 27B trunk's drafter cells " +
            "(DASLLAMA_TEST_ARMS={g_env_test.test_arms})"))
    }
    var inscope verify_arms <- mtp_verify_arms(mtp_verify_qwen38_27b().tag)
    if (any_arm_on(verify_arms)) {
        forms |> push(metal_form(image = true, ctx = METAL_MTP_CELLS_CTX))
    }
    let split = metal_form(image = true, ctx = METAL_MTP_CELLS_CTX, mtp_head = SPLIT_HEAD_FILE)
    var split_on = false
    unsafe {   //! the head file's skip lands on a subtest naming the form
        t |> run("{DFLASH_27B_TRUNK}, {form_name(split)}") @capture(& split_on)(t : T ?) {
            split_on = model_available(t, path_join(_model_tier::models_dir(), SPLIT_HEAD_FILE))
        }
    }
    if (split_on) {
        forms |> push(split)
    }
    return <- forms
}

//! the 27B trunk's served-image cells: the batch rail's verify on the
//! plain image, the MTP rail's arms on the split-head image
def private dflash_27b_image_cells(t : T?; var m : Model; form : ModelForm) {
    if (empty(form.mtp_head)) {
        mtp_verify_metal(t, m, form, mtp_verify_qwen38_27b())
    } else {
        mtp_parity_metal(t, m, form, mtp_parity_qwen38_27b_split_head())
    }
}

//! the three acceptances on the Metal home's device arm over the
//! served trunk `m` with the Q8_0 drafter
[cold_path]
def private sampled_walks_cell(t : T?; var m : Model; tag : string) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return if (!model_available(t, path_join(_model_tier::models_dir(), DRAFTER_FILE)))
        on_metal_trunk() {
            //! the device selector draws over the draft cut's rows, the host's walk over the vocabulary: uncut, one distribution
            with_metal_draft_rows(0l) {
                sampled_modes_walk(t, m, DRAFTER_FILE, true, tag)
            }
        }
    } else {
        t |> skip("{tag}: no das_metal in this build")
    }
}

//! the 27B snapshot's forms: its drafter cells' blob twin under the
//! required mode where the arm filter keeps one, beside the
//! snapshot's own forms against mlx-lm (`mlx_qwen38_27b_forms`)
def private dflash_27b_mlx_forms(t : T?; drafter : bool) : array<ModelForm> {
    var forms : array<ModelForm>
    if (drafter) {
        forms |> push(metal_form(ctx = HOST_CTX))
    } else {
        skip_cell(t, ("the arm filter keeps none of the 27B snapshot's drafter cells " +
            "(DASLLAMA_TEST_ARMS={g_env_test.test_arms})"))
    }
    var inscope mlx <- mlx_qwen38_27b_forms(t)
    forms |> push_from(mlx)
    return <- forms
}

//! the 27B snapshot's drafter cells on its required blob twin `m`: the
//! sampled walks and the lossless gate, each under its arm
def private dflash_27b_mlx_cells(t : T?; var m : Model; sampled, lossless : bool) {
    unsafe {   //! the cells capture the loaded trunk by reference
        if (sampled) {
            let title = ("the sampled DFlash walks on the Metal device arm over the 27B mlx " +
                "4-bit snapshot trunk")
            t |> run(title) @capture(& m)(t : T ?) {
                sampled_walks_cell(t, m, "mlx sampled metal")
            }
        }
        if (lossless) {
            let title = ("the lossless greedy DFlash gate on the Metal device arm over the 27B " +
                "mlx 4-bit snapshot trunk")
            t |> run(title) @capture(& m)(t : T ?) {
                lossless_metal_cell(t, m, DRAFTER_FILE, [KqFmt.q8], [KqFmt.mlx4b], "mlx metal")
            }
        }
    }
}

[test(description = "Over the 27B affine mlx 4-bit snapshot trunk on the Metal home's blob twin under the required mode, one load on a das_metal build: the sampled DFlash walks on the device arm hold - exact spends one draw a judged row with drafts accepted and opens on the plain sampled walk's first id, rejection walks accept and reject, and device and host draws give the same stream; the lossless greedy DFlash gate on the device arm holds, with device and host accept and selector agreeing and mlx4b planes among the trunk's rows8 verify sites where rows8 runs; on the snapshot's own forms (`mlx_qwen38_27b_forms`) its cells against mlx-lm - on the snapshot's Metal twin the teacher-forced logits and the served window and greedy steps, on its CPU form the mlx4b planes, the tokenizer's ids and the teacher-forced logits, the served cell's CPU side on the portable CPU form; each form loads once")]
def test_dflash_27b_mlx(t : T?) {
    return if (!family_on(t, "qwen35"))
    let sampled = empty(arm_why("dflash-27b-mlx-sampled"))
    let lossless = empty(arm_why("dflash-27b-mlx-metal"))
    var served : MlxServedKept
    var forms <- dflash_27b_mlx_forms(t, sampled || lossless)
    if (empty(forms)) {
        delete forms
        return
    }
    with_cpu_and_gpu_snapshot(t, "llm", "mlx-community/Qwen3.8-27B-4bit", HOST_CTX, forms,
            false) $(var m, form) {
        if (form.on_metal && form.ctx == HOST_CTX) {
            dflash_27b_mlx_cells(t, m, sampled, lossless)
        } else {
            mlx_qwen38_27b_cells(t, m, form, served)
        }
    }
    mlx_served_verdict(t, served)
    delete forms
}

// Qwen3.6-27B-MTP Q4_K_M — the 64-trunk-layer carrier: its draft block sits at layer index 64, the
// exact index where the pre-fix per-layer masks wrapped (mask >> 64 == mask >> 0 on x86) — this
// arm regresses that whole bug class (layer_is_recurrent / layer_is_sliding / wv_offs guards)
// besides being the model the feature is FOR (1.39x decode when frozen). The `qwen35-27b`
// category's (~16 GB): run.das --category qwen35-27b. Its served image on the Metal home carries
// the MTP rail's arms.
[test(description = "On Qwen3.6-27B-MTP Q4_K_M, whose draft block sits at layer index 64 where per-layer masks once wrapped, on the q8 CPU form self-speculative greedy decode emits plain decode's counting tokens exactly; on the Metal home's served image, one load on a das_metal build, the Metal MTP rail's verify rows within 0.5 of the plain GPU step on forced feed and its replayed rounds, and speculative free-run emitting the plain run's tokens exactly; on the parity row's CPU form, on every box, the file's frozen greedy ids token for token; each form loads once")]
def test_mtp_invariance_27b(t : T?) {
    var forms <- [cpu_cells_form(), metal_form(image = true, ctx = METAL_MTP_CELLS_CTX)]
    with_cpu_and_gpu_model(t, "llm", "Qwen3.6-27B-MTP-Q4_K_M.gguf", MTP_27B_CTX, forms,
            parity = true) $(var m, form) {
        if (form.on_metal) {
            mtp_parity_metal(t, m, form, mtp_parity_qwen36_27b())
        } elif (alone_pass_of(form, cpu_cells_form())) {
            let title = ("MTP self-spec output-invariance (Qwen3.6-27B-MTP Q4_K_M, draft block " +
                "at layer 64)")
            unsafe {   //! the cell reads the block's model by reference
                t |> run(title) @capture(& m)(t : T ?) {
                    t |> equal(m.config.n_layer_nextn, 1l)
                    t |> equal(m.config.n_layers, 64l)
                    with_pinned_kernels() {
                        t |> invariance_ok(m, MTP_PROMPT, 48, "counting-27b")
                    }
                }
            }
        }
    }
    delete forms
}

let private MTP_27B_CTX = 2048l   //! the invariance pair's sessions and the parity row's

// GLM-4.5-Air Q4_K_M — the only NON-RECURRENT MTP model we have, so this is the sole arm covering
// mtp_spec_eval's `recr_mask == 0` reject branch (a rejected draft consumes the verify's own row-0
// logits + h0 instead of paying a second full forward; every qwen35 MTP file is a deltanet hybrid
// and takes the restore-and-re-advance branch instead). The code fixture's own reject count rides
// the kernels' summation order (it has read zero), so the arm reaches the branch through the
// engine's seam - every third draft rejected whatever the verify said - and holds the stream to
// plain decode there too. It is also the first arch combining
// attn_qkv_bias with a NextN block — the shape where the qkv/out bias arrays were sized by the
// TRUNK layer count, so blk.<n_layers>.attn_{q,k,v}.bias never loaded and the draft read past the
// end of t.bq. And glm4moe ships nextn.embed_tokens/shared_head_head as copies of the trunk's own
// tables, which the loader shape-checks rather than disabling the head over.
// The `glm45-air` category's (~73 GB, 2 shards): run.das --category glm45-air.
[test(description = "On non-recurrent GLM-4.5-Air with qkv bias and a NextN head, self-speculative decode of a code prompt emits plain decode's tokens exactly, including with every third draft forced through the recr_mask-zero reject branch")]
def test_mtp_invariance_glm(t : T?) {
    t |> run("MTP self-spec output-invariance (GLM-4.5-Air Q4_K_M, non-recurrent reject path)") @(t : T?) {
        let path = path_join(models_dir(), "glm45air/Q4_K_M/GLM-4.5-Air-Q4_K_M-00001-of-00002.gguf")
        return if (!jit_model_available(t, path))
        var tr <- load_model_(path, QuantMode.q8)   // load_model: this arm encodes its prompt in-test
        t |> equal(tr.config.n_layer_nextn, 1l)    // head ENABLED, not disabled over the table copies
        t |> equal(tr.config.n_layers, 46l)        // block_count 47 - nextn 1
        // the two properties that make this arm load-bearing — asserted so a future file losing
        // either tells us the coverage moved instead of silently passing
        t |> equal(tr.config.recr_mask, 0ul)
        t |> success(tr.config.attn_qkv_bias, "glm4moe carries qkv bias (the layers_ld sizing case)")
        tr.config.seq_len = 2048l
        with_pinned_kernels() {
            // A CODE prompt on purpose. Strict token-identity is only meaningful on a NEAR-TIE-FREE
            // fixture: on K-quant planes the accept path reads BATCH-kernel logits (mm_gemm/mm_b_f)
            // while plain decode reads GEMV (mm_kq), and those differ in reduction order — a
            // legitimate FP difference that `with_pinned_kernels` does NOT cover (it pins attention
            // mode, activations and deltanet, not the matmul family). At Q4_K that delta is far
            // below the model's own quantization error, so on tie-dense PROSE the two paths pick
            // differently at ties and identity fails for no defect (measured: prose diverges every
            // run, this fixture is bit-identical at 95% accept). Code is strongly determined ⇒ no
            // ties to break ⇒ identity is a real assertion. Same reasoning as the 27B arm's
            // deliberately near-tie-free counting fixture.
            // FOLLOW-UP: a margin-gated arm can cover prose — assert that any divergence sits below
            // the quantization noise floor; mtp_verify_logits already computes the margin.
            let code <- encode(tr, "def fibonacci(n):", true, false)
            let ref_ids <- invariance_ok(t, tr, code, 40, "code-glm")
            forced_invariance_ok(t, tr, code, 40, ref_ids, "code-glm")
        }
        delete tr
    }
}
