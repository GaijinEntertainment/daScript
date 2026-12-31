options gen2
options _dasllama_internal = true
options stack = 524288
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_common
require dasllama/dasllama_math  // the knob setters/getters (incl. set/get_q8_token_block) + the backend registry (engine-level, not re-exported)
require daslib/fio
require daslib/json_boost
require daslib/strings_boost
require dasllama/dasllama_env
require dasllama/dasllama_lever   // with_put_back
require dasllama/dasllama_gpu_knee   // vk_split_k_tgs: the Vulkan short window's knee the runtime section applies
require daslib/tune    // tune_box_identity
require _child_run   // the metal_tensor knob is read at context init, so a child shows what it leaves unapplied
require daslib/strings_boost
require strings

// The tune sidecar's "runtime" section: apply_box_profile_runtime(path) sets the runtime knobs
// and logs each applied entry. The explicit-path form keeps the test independent of the app's
// real sidecar (<app>.tune.json / DAS_TUNE_MANIFEST); knobs are restored after each case. The held races' cells
// skip under DASLLAMA_METAL_TENSOR=0.

def private restore_defaults() {
    set_q8_token_block(128l)
    set_q8_l2_budget(4l * 1024l * 1024l)
    set_target_chunk_work(1_000_000l)
    set_gemv_lane_cap(0)
    set_batch_lane_cap(0)
    set_attn_par_threshold(100_000l)
    set_requant_par_threshold(256_000l)
    set_norm_par_threshold(256_000l)
    set_rope_par_threshold(100_000l)
    set_kv_store_par_threshold(256_000l)
    set_act_par_threshold(100_000l)
    set_q8_chunks_per_job(2)
    set_q8_batch_chunks_per_job(4)
    set_jobque_spin_us_(30000l)
    set_jobque_spin_gpu_us_(500l)
    set_jobque_join_poll(50l)
    set_team_rank_gate(-1)
    clear_mtp_depth()
    set_mtp_depth_nextn(1l)
    set_mtp_depth_assistant(1l)
    set_mtp_round_kind(MtpRoundKind.nextn)
}

[test(description = "apply_box_profile_runtime sets every CPU runtime knob in a sidecar runtime section to its written value, read back through each getter")]
def test_runtime_section_applies(t : T?) {
    var terr = ""
    let dir = temp_directory(terr)
    t |> success(terr == "", "temp_directory resolves")
    let path = path_join(dir, "dasllama_test_box_profile.json")
    let js = ("\{\"dot\":\"vec8_u2\",\"runtime\":\{\"q8_token_block\":256,\"q8_l2_budget\":8388608,"
        + "\"target_chunk_work\":500000,\"gemv_lane_cap\":12,\"batch_lane_cap\":24,"
        + "\"attn_par_threshold\":50000,\"requant_par_threshold\":128000,"
        + "\"norm_par_threshold\":128000,\"rope_par_threshold\":50000,\"kv_store_par_threshold\":128000,"
        + "\"act_par_threshold\":50000,\"q8_chunks_per_job\":3,"
        + "\"q8_batch_chunks_per_job\":2,\"jobque_spin_us\":1000,\"jobque_spin_gpu_us\":250,\"jobque_join_poll\":10,"
        + "\"team_rank_gate\":1\}\}")
    t |> success(fwrite(path, js), "profile written")
    apply_box_profile_runtime(path)
    t |> equal(get_q8_token_block(), 256l, "q8_token_block applied")
    t |> equal(get_q8_l2_budget(), 8388608l, "q8_l2_budget applied")
    t |> equal(get_target_chunk_work(), 500000l, "target_chunk_work applied")
    t |> equal(get_gemv_lane_cap(), 12, "gemv_lane_cap applied")
    t |> equal(get_batch_lane_cap(), 24, "batch_lane_cap applied")
    t |> equal(get_attn_par_threshold(), 50000l, "attn_par_threshold applied")
    t |> equal(get_requant_par_threshold(), 128000l, "requant_par_threshold applied")
    t |> equal(get_norm_par_threshold(), 128000l, "norm_par_threshold applied")
    t |> equal(get_rope_par_threshold(), 50000l, "rope_par_threshold applied")
    t |> equal(get_kv_store_par_threshold(), 128000l, "kv_store_par_threshold applied")
    t |> equal(get_act_par_threshold(), 50000l, "act_par_threshold applied")
    t |> equal(get_q8_chunks_per_job(), 3, "q8_chunks_per_job applied")
    t |> equal(get_q8_batch_chunks_per_job(), 2, "q8_batch_chunks_per_job applied")
    t |> equal(get_jobque_spin_us_(), 1000l, "jobque_spin_us stored")
    t |> equal(get_jobque_spin_gpu_us_(), 250l, "jobque_spin_gpu_us stored")
    t |> equal(get_jobque_join_poll(), 10l, "jobque_join_poll stored")
    t |> equal(get_team_rank_gate(), 1, "team_rank_gate stored")
    remove(path)
    restore_defaults()
}

[test(description = "team_rank_gate is tri-state: a profile 0 stores force-off, a negative value is skipped as unset, and setup_dasllama_jobque_ lands 1 or 0 on the live que while unset leaves the que alone")]
def test_team_rank_gate_tristate(t : T?) {
    restore_defaults()
    var terr = ""
    let dir = temp_directory(terr)
    let path = path_join(dir, "dasllama_test_box_profile_gate.json")

    // 0 = force off is a real value (apply_i64_knob fires on v >= 0)
    t |> success(fwrite(path, "\{\"runtime\":\{\"team_rank_gate\":0\}\}"), "gate-off profile written")
    apply_box_profile_runtime(path)
    t |> equal(get_team_rank_gate(), 0, "profile 0 stored (force off)")

    // negative profile value = unset (skipped, same as absent) — the tuner writes -1 on unset boxes
    set_team_rank_gate(-1)
    t |> success(fwrite(path, "\{\"runtime\":\{\"team_rank_gate\":-1\}\}"), "unset profile written")
    apply_box_profile_runtime(path)
    t |> equal(get_team_rank_gate(), -1, "negative profile value skipped (stays unset)")

    // setup_dasllama_jobque_ lands the stored knob on the live que — unless the env override is
    // present (the sweep rigs' A/B rail; also how the gate-forced suite run reaches this test)
    if (is_none(g_env_core.jobque_team_rank_gate)) {
        with_job_que() {
            set_team_rank_gate(1)
            setup_dasllama_jobque_()
            t |> success(get_jobque_team_rank_gate(), "profile 1 lands on the que")
            set_team_rank_gate(0)
            setup_dasllama_jobque_()
            t |> success(!get_jobque_team_rank_gate(), "profile 0 lands on the que")
            set_jobque_team_rank_gate(true)   // unset must leave whatever the que already has
            set_team_rank_gate(-1)
            setup_dasllama_jobque_()
            t |> success(get_jobque_team_rank_gate(), "unset leaves the que state alone")
        }
    }
    remove(path)
    restore_defaults()
}

[test(description = "A partial runtime section applies only its present key, and a sidecar with no runtime section, a missing file, invalid JSON or a threads-only advisory leaves every knob at its default")]
def test_partial_and_missing_are_no_ops(t : T?) {
    restore_defaults()
    var terr = ""
    let dir = temp_directory(terr)
    let path = path_join(dir, "dasllama_test_box_profile_partial.json")

    // only one runtime key set — everything else keeps its default
    t |> success(fwrite(path, "\{\"runtime\":\{\"q8_token_block\":512\}\}"), "partial profile written")
    apply_box_profile_runtime(path)
    t |> equal(get_q8_token_block(), 512l, "the one present key applied")
    t |> equal(get_target_chunk_work(), 1_000_000l, "absent keys keep defaults")
    restore_defaults()

    // kernel-perms-only profile (no "runtime" section) — a no-op for the runtime knobs
    t |> success(fwrite(path, "\{\"dot\":\"vec8_u2\"\}"), "flat profile written")
    apply_box_profile_runtime(path)
    t |> equal(get_q8_token_block(), 128l, "no runtime section = no-op")

    // missing file — silent no-op
    remove(path)
    apply_box_profile_runtime(path)
    t |> equal(get_q8_token_block(), 128l, "missing file = no-op")

    // invalid JSON — warns, applies nothing
    t |> success(fwrite(path, "not json"), "garbage written")
    apply_box_profile_runtime(path)
    t |> equal(get_q8_token_block(), 128l, "invalid JSON = no-op")

    // "threads" is a logged receipt — and must NOT call get_total_hw_jobs(), which throws when no
    // job queue exists (model loads may legally run outside with_job_que)
    t |> success(fwrite(path, "\{\"runtime\":\{\"threads\":8\}\}"), "threads-advisory profile written")
    apply_box_profile_runtime(path)
    t |> equal(get_q8_token_block(), 128l, "threads key applies no knob")
    remove(path)
}

[test(description = "A runtime section jobque_pool and phase_decode_workers set the next job queue thread count and decode worker count to the written values")]
def test_jobque_pool_knobs_apply(t : T?) {
    //! these knobs declare the NEXT que, never a live one - the [init] tier heuristic seeds
    //! them and a profile overrides
    let saved_pool = get_jobque_threads()
    let saved_decode = get_phase_decode_workers()
    var terr = ""
    let dir = temp_directory(terr)
    let path = path_join(dir, "dasllama_test_box_profile_pool.json")
    t |> success(fwrite(path, "\{\"runtime\":\{\"jobque_pool\":14,\"phase_decode_workers\":9\}\}"), "pool profile written")
    apply_box_profile_runtime(path)
    t |> equal(get_jobque_threads(), 14, "jobque_pool applied")
    t |> equal(get_phase_decode_workers(), 9, "phase_decode_workers applied")
    set_jobque_threads(saved_pool)
    set_phase_decode_workers(saved_decode)
    remove(path)
}

// a sidecar minted before the hybrid split spells "uncapped" as gemv_lane_cap 0; on a slow-tier
// box that value would hand the GEMV every lane, so the apply REFUSES it and the seeded
// fast-tier cap stands. Any other value still applies.
[test(description = "On a slow-tier hybrid box a sidecar gemv_lane_cap of 0 is refused and the seeded cap stands, while a nonzero cap in the same profile shape applies")]
def test_gemv_lane_cap_zero_refused_on_hybrid(t : T?) {
    if (!is_slow_tier_compute()) {
        t |> skip("homogeneous box - a 0 cap is the honest uncapped value here, nothing to refuse")
        return
    }
    restore_defaults()
    var terr = ""
    let dir = temp_directory(terr)
    let path = path_join(dir, "dasllama_test_box_profile_gemv0.json")
    set_gemv_lane_cap(6)
    t |> success(fwrite(path, "\{\"runtime\":\{\"gemv_lane_cap\":0\}\}"), "uncapped profile written")
    apply_box_profile_runtime(path)
    t |> equal(get_gemv_lane_cap(), 6, "gemv_lane_cap 0 refused on a hybrid box - the seeded cap stands")
    t |> success(fwrite(path, "\{\"runtime\":\{\"gemv_lane_cap\":9\}\}"), "capped profile written")
    apply_box_profile_runtime(path)
    t |> equal(get_gemv_lane_cap(), 9, "a nonzero cap from the same profile shape still applies")
    remove(path)
    restore_defaults()
}

[test(description = "A box classified as compute slow tier reports a known nonzero perf-core count strictly below its total hardware core count"), arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#hybrid-pool-policy")]
def test_slow_tier_kind_contract(t : T?) {
    if (is_slow_tier_compute()) {
        t |> success(get_total_perf_cores() > 0, "compute slow tier implies known perf-core topology")
        t |> success(get_total_perf_cores() < get_total_hw_cores(), "compute slow tier implies a genuine second tier")
    } else {
        t |> success(true, "homogeneous/Efficiency/unknown topology: extension stays off")
    }
}

[test(description = "The Vulkan alternate-stamp set in a runtime section applies as written, a section without it leaves the set standing, and the setter refuses a negative set")]
def test_vk_alt_stamps_apply(t : T?) {
    var terr = ""
    let path = path_join(temp_directory(terr), "dasllama_test_box_profile_vk_alt.json")
    let prior = vk_alt_stamps()
    t |> success(fwrite(path, "\{\"runtime\":\{\"vk_alt_stamps\":5\}\}"), "the profile written")
    apply_box_profile_runtime(path)
    t |> equal(vk_alt_stamps(), 5l, "vk_alt_stamps applied")
    t |> success(fwrite(path, "\{\"runtime\":\{\"vk_split_k_tgs\":{vk_split_k_tgs()}\}\}"), "a profile without the set written")
    apply_box_profile_runtime(path)
    t |> equal(vk_alt_stamps(), 5l, "control: a section without the set leaves it standing")
    set_vk_alt_stamps(-1l)
    t |> equal(vk_alt_stamps(), 5l, "a negative set is refused by the setter")
    set_vk_alt_stamps(prior)
    remove(path)
}

//! runs `blk` as in a process that has raced no CUDA pick, read no profile and has no card up, then puts the picks back as they were
def private with_no_cud_picks(blk : block<void>) {
    let live = cud_live_nvrtc()
    let picks = cud_box_picks()
    var knees <- take_cud_splits()
    with_put_back(${ put_cud_splits(knees); put_cud_box_picks(picks); set_cud_live_nvrtc(live); }) {
        set_cud_live_nvrtc(0l)
        set_cud_card("")
        put_cud_box_picks(CudBoxPicks())
        invoke(blk)
    }
}

[test(description = "The CUDA decode attention waves in a runtime section apply as written and each setter refuses a negative")]
def test_cuda_attn_wave_knobs_apply(t : T?) {
    var terr = ""
    let path = path_join(temp_directory(terr), "dasllama_test_box_profile_wave.json")
    with_no_cud_picks() {
        t |> success(fwrite(path, "\{\"runtime\":\{\"cud_attn_wave\":40,\"cud_attn_wave_blk\":80\}\}"), "wave profile written")
        apply_box_profile_runtime(path)
        t |> equal(cud_attn_wave(), 40l, "cud_attn_wave applied")
        t |> equal(cud_attn_wave_blk(), 80l, "cud_attn_wave_blk applied")
        set_cud_attn_wave(-1l)
        set_cud_attn_wave_blk(-1l)
        t |> success(cud_attn_wave() == 40l && cud_attn_wave_blk() == 80l, "a negative attention wave is refused by either setter")
    }
    remove(path)
}

[test(description = "The key pieces a CUDA decode attention wave gives a row are the most whose workgroups stay inside the wave, one at least and the cap at most")]
def test_attn_wave_nsplit(t : T?) {
    t |> equal(attn_wave_nsplit(40l, 8l, 16l), 5l, "a wave of 40 over a row of 8 workgroups: five pieces, the most that stay inside it")
    t |> equal(attn_wave_nsplit(80l, 4l, 16l), 16l, "a wave past the cap's reach takes the cap")
    t |> equal(attn_wave_nsplit(40l, 64l, 16l), 1l, "a row wider than the wave stays whole")
}

[test(description = "The CUDA MMQ leaf's split grid in a runtime section applies as written, a grid of 0 turns the split off, the setter refuses a negative, and under a compiler other than the one on record the grid reads unraced.")]
def test_cuda_mmq_split_knob_applies(t : T?) {
    var terr = ""
    let path = path_join(temp_directory(terr), "dasllama_test_box_profile_mmq_split.json")
    with_no_cud_picks() {
        t |> success(fwrite(path, "\{\"runtime\":\{\"cud_mmq_split_tgs\":256,\"cud_raced_nvrtc\":13040\}\}"), "a split grid profile written")
        apply_box_profile_runtime(path)
        t |> equal(cud_mmq_split_tgs(), 256l, "the grid applied")
        set_cud_mmq_split_tgs(-1l)
        t |> equal(cud_mmq_split_tgs(), 256l, "a negative grid is refused")
        set_cud_live_nvrtc(12080l)
        t |> equal(cud_mmq_split_tgs(), 0l, "under another compiler the grid reads unraced: no site splits")
        set_cud_live_nvrtc(0l)
        t |> success(fwrite(path, "\{\"runtime\":\{\"cud_mmq_split_tgs\":0\}\}"), "... and a grid of 0 written over it")
        apply_box_profile_runtime(path)
        t |> equal(cud_mmq_split_tgs(), 0l, "a grid of 0 applied: the split off")
    }
    remove(path)
}

[test(description = "A runtime section that lacks one of the CUDA home's five picks or all, or holds their defaults, leaves the races to be run, and so do two that name all five between them and one that sets a wave to 0 after a full one; one with all five does not, nor one that names none after it")]
def test_cuda_picks_missing_from_a_profile(t : T?) {
    var terr = ""
    let path = path_join(temp_directory(terr), "dasllama_test_box_profile_missing.json")
    let picks <- ["\"cud_split_k_tgs\":16", "\"cud_attn_wave\":40", "\"cud_attn_wave_blk\":80", "\"cud_fa_masked_fp4\":2", "\"cud_mmq_split_tgs\":32"]
    with_no_cud_picks() {
        t |> success(cud_picks_unraced(), "none on record")
        for (left_out in range(-1, length(picks))) {
            set_cud_picks_on_record(CudPicked())
            var inscope on_record <- [for (i, pick in count(), picks); pick; where i != left_out]
            t |> success(fwrite(path, "\{\"runtime\":\{{join(on_record, ",")}\}\}"), "a profile written")
            apply_box_profile_runtime(path)
            t |> equal(cud_picks_unraced(), left_out >= 0, left_out < 0 ? "all five" : "without {picks[left_out]}")
        }
        for (first in range(2)) {
            var inscope half <- [for (i, pick in count(), picks); pick; where(i < 3) == (first == 0)]
            t |> success(fwrite(path, "\{\"runtime\":\{{join(half, ",")}\}\}"), "a profile of some of them written")
            apply_box_profile_runtime(path)
            t |> success(cud_picks_unraced(), "two profiles that each lack a pick are no race between them")
        }
        for (wave in ["\"cud_attn_wave\":0", "\"cud_attn_wave_blk\":0"]) {
            t |> success(fwrite(path, "\{\"runtime\":\{{join(picks, ",")}\}\}"), "a profile of all five written")
            apply_box_profile_runtime(path)
            t |> success(!cud_picks_unraced(), "all five on record")
            t |> success(fwrite(path, "\{\"runtime\":\{\"vk_split_k_tgs\":{vk_split_k_tgs()}\}\}"), "a profile of another home's knob written")
            apply_box_profile_runtime(path)
            t |> success(!cud_picks_unraced(), "a profile that names none of the five leaves them on record")
            t |> success(fwrite(path, "\{\"runtime\":\{{wave}\}\}"), "a profile of a wave at its default written")
            apply_box_profile_runtime(path)
            t |> success(cud_picks_unraced(), "a wave set back to its default is no race's pick: {wave}")
        }
        set_cud_picks_on_record(CudPicked())
        t |> success(fwrite(path, "\{\"runtime\":\{\"cud_split_k_tgs\":64,\"cud_attn_wave\":0,\"cud_attn_wave_blk\":0,\"cud_fa_masked_fp4\":0,\"cud_mmq_split_tgs\":0\}\}"), "a profile of a box not raced for CUDA")
        apply_box_profile_runtime(path)
        t |> success(cud_picks_unraced(), "five defaults are no race's picks")
        cud_picks_ran("card A")
        set_cud_attn_wave(48l)
        apply_box_profile_runtime(path)
        t |> equal(cud_attn_wave(), 48l, "a process's own race stands over a profile applied after it")
        t |> success(!cud_picks_unraced(), "a card that lacks a race's kernels: that race has run, and is not run again")
        for (picked in [CudPicked(), CudPicked.split_k | CudPicked.wave | CudPicked.wave_blk | CudPicked.masked | CudPicked.mmq]) {
            set_cud_picks_on_record(picked)
            set_cud_split_k_tgs(-1l)
            set_cud_attn_wave(-1l)
            set_cud_attn_wave_blk(-1l)
            set_cud_fa_masked_fp4(-1l)
            set_cud_mmq_split_tgs(-1l)
            t |> equal(cud_picks_unraced(), picked == CudPicked(), "a value that is refused changes nothing on record")
        }
    }
    remove(path)
}

//! runs `blk` as in a process that has raced no Vulkan pick, read no profile and has no card up, then puts the picks back as they were
def private with_no_vk_picks(blk : block<void>) {
    let picks = vk_box_picks()
    var knees <- take_vk_splits()
    with_put_back(${ put_vk_splits(knees); put_vk_box_picks(picks); }) {
        set_vk_card("")
        put_vk_box_picks(VkBoxPicks())
        invoke(blk)
    }
}

[test(description = "A runtime section holds the Vulkan home's races where it has both picks and names the card this process drives; one with a pick alone, no card or another leaves them to be run, another card's picks read as the defaults, and none changes what this process raced itself")]
def test_vulkan_picks_hold_for_their_card(t : T?) {
    let path = path_join(test_temp_dir(), "vulkan_picks.json")
    let both = "\"vk_split_k_tgs\":192,\"vk_alt_stamps\":4"
    let on = ",\"vk_raced_on\":\"card A\""
    with_no_vk_picks() {
        let none = VkBoxPicks().split_k
        for (rows, live, unraced, knee in [both, "{both}{on}", "{both}{on}", "{both}{on}", "\"vk_split_k_tgs\":192{on}"], ["card A", "", "card A", "card B", "card A"], [true, false, false, true, true], [192l, 192l, 192l, none, 192l]) {
            put_vk_box_picks(VkBoxPicks())
            set_vk_card(live)
            t |> success(fwrite(path, "\{\"runtime\":\{{rows}\}\}"), "a profile written")
            apply_box_profile_runtime(path)
            t |> equal(vk_split_k_tgs(), knee, "{rows}")
            t |> equal(vk_picks_unraced(), unraced, "'{rows}' on '{live}'")
        }
        for (rows, alt in ["{both}{on}", "\"vk_split_k_tgs\":192"], [4l, 0l]) {
            t |> success(fwrite(path, "\{\"runtime\":\{{rows}\}\}"), "a profile written")
            apply_box_profile_runtime(path)
            t |> equal(vk_alt_stamps(), alt, "'{rows}', one profile after the other: card A's other pick goes with its record")
        }
        set_vk_split_k_tgs(320l)
        vk_picks_ran("card A")
        apply_box_profile_runtime(path)
        t |> success(vk_split_k_tgs() == 320l && !vk_picks_unraced(), "this process's own race stands")
    }
    remove(path)
}

def private picks_said : string {
    let p = vk_box_picks()
    return "{p.split_k} {p.alt} {p.raced_on}"
}

[test(description = "A profile applied while a model on the card goes by the Vulkan home's picks changes neither of them nor the card they are of; with no such model it does")]
def test_vulkan_picks_stay_under_a_model(t : T?) {
    let path = path_join(test_temp_dir(), "vulkan_picks_used.json")
    with_no_vk_picks() {
        put_vk_box_picks(VkBoxPicks(split_k = 192l, alt = 4l, raced_on = "card A"))
        t |> success(fwrite(path, "\{\"runtime\":\{\"vk_split_k_tgs\":64,\"vk_alt_stamps\":2,\"vk_raced_on\":\"card B\"\}\}"), "a profile written")
        let was = set_vk_picks_used(@@() => true)
        with_put_back(${ set_vk_picks_used(was); }) {
            apply_box_profile_runtime(path)
            t |> equal(picks_said(), "192 4 card A", "a model goes by them")
            set_vk_picks_used(@@() => false)
            apply_box_profile_runtime(path)
            t |> equal(picks_said(), "64 2 card B", "no model does")
        }
    }
    remove(path)
}

[test(description = "A runtime section that names the card its CUDA picks were raced on holds for that card alone")]
def test_cuda_picks_hold_for_their_card(t : T?) {
    let path = path_join(test_temp_dir(), "cuda_picks_card.json")
    let five = "\"cud_split_k_tgs\":16,\"cud_attn_wave\":40,\"cud_attn_wave_blk\":80,\"cud_fa_masked_fp4\":2,\"cud_mmq_split_tgs\":32"
    with_no_cud_picks() {
        t |> success(fwrite(path, "\{\"runtime\":\{{five},\"cud_raced_on\":\"card A\"\}\}"), "a profile written")
        apply_box_profile_runtime(path)
        for (live, wave in ["", "card A", "card B"], [40l, 40l, 0l]) {
            set_cud_card(live)
            t |> equal(cud_attn_wave(), wave, "on '{live}'")
            t |> equal(cud_picks_unraced(), wave == 0l, "... whose races are to be run")
        }
    }
    remove(path)
}

[test(description = "The picks and the formats' knees a load raced on a CUDA card go into the box's file beside its other rows: a later process on that card reads them and the knees already there, one on another card reads none")]
def test_cuda_races_are_kept(t : T?) {
    let path = path_join(test_temp_dir(), "cuda_races_kept.json")
    let body = "\{\"kernel_library\":\"one\",\"runtime\":\{\"metal_tensor\":\"here_won\",\"cud_split_own\":\"k5-224,k4-96,zz-1\",\"cud_split_on\":\"card A\"\}\}"
    with_no_cud_picks() {
        t |> success(fwrite(path, body), "the box's file written")
        apply_box_profile_runtime_at(path)
        t |> equal(cud_split_k_tgs(KqFmt.k5), 224l, "a knee of the file")
        set_cud_card("card A")
        t |> success(cud_split_raced(KqFmt.k5), "... that holds for its card")
        set_cud_split_k_tgs(KqFmt.k4, 256l)
        set_cud_attn_wave(48l)
        cud_picks_ran("card A")
        t |> equal(keep_cuda_races(), path)
        for (live, wave, knees in ["card A", "card B"], [48l, 0l], [[224l, 256l], [CudBoxPicks().split_k, CudBoxPicks().split_k]]) {
            put_cud_box_picks(CudBoxPicks())
            set_cud_card(live)
            apply_box_profile_runtime_at(path)
            t |> equal(cud_attn_wave(), wave, "the wave on {live}")
            var section = JV((metal_tensor = ""))
            put_rows(section, cuda_pick_rows())
            t |> equal(section?["cud_raced_on"] ?? "", wave == 0l ? "" : "card A", "the card a new file would name on {live}")
            delete_json(section)
            t |> equal(cud_picks_unraced(), wave == 0l, "... and whether the races are to be run")
            t |> equal([cud_split_k_tgs(KqFmt.k5), cud_split_k_tgs(KqFmt.k4)], knees, "two formats' knees on {live}")
        }
        set_cud_split_k_tgs(KqFmt.k6, 128l)
        t |> equal(keep_cuda_races(), path, "a card that raced a format alone, with no room for the picks: its knee takes the place of another card's")
        var err = ""
        var doc = read_json(fread(path), err)
        for (key, want in ["cud_split_own", "cud_split_on", "cud_raced_on", "metal_tensor"], ["k6-128", "card B", "card A", "here_won"]) {
            t |> equal(doc?["runtime"]?[key] ?? "", want, key)
        }
        delete_json(doc)
        apply_box_profile_runtime(path)
    }
    remove(path)
}

[test(description = "The picks a load raced on a Vulkan card go into the box's file, and a later process on that card reads them, one on another card reads the defaults and races its own")]
def test_vulkan_races_are_kept(t : T?) {
    let path = path_join(test_temp_dir(), "vulkan_races_kept.json")
    with_no_vk_picks() {
        t |> success(fwrite(path, "\{\"kernel_library\":\"one\",\"runtime\":\{\"metal_tensor\":\"\"\}\}"), "the box's file written")
        apply_box_profile_runtime_at(path)
        set_vk_split_k_tgs(320l)
        set_vk_alt_stamps(5l)
        vk_picks_ran("card A")
        t |> equal(keep_vulkan_races(), path)
        for (live, picks in ["card A", "card B"], [[320l, 5l], [VkBoxPicks().split_k, 0l]]) {
            put_vk_box_picks(VkBoxPicks())
            set_vk_card(live)
            apply_box_profile_runtime_at(path)
            t |> equal([vk_split_k_tgs(), vk_alt_stamps()], picks, "the picks on {live}")
            t |> equal(vk_picks_unraced(), live != "card A", "whether the races are to be run on {live}")
        }
        apply_box_profile_runtime(path)
    }
    remove(path)
}

[test(description = "How many rows of a window go as a step's is kept for each model a load raced, beside the file's other models; a later process on that card reads them all, and one on another card none")]
def test_few_rows_are_kept(t : T?) {
    let path = path_join(test_temp_dir(), "few_rows_kept.json")
    let models = ["0x1a", "0x2b", "0x3c", "0x4d", "0x5e"]
    with_no_vk_picks() {
        t |> success(fwrite(path, "\{\"kernel_library\":\"one\",\"runtime\":\{\"vk_split_on\":\"card A\",\"vk_few_rows\":\"0x1a-9,0x2b-31,0x3c\"\}\}"), "the box's file written")
        apply_box_profile_runtime_at(path)
        set_vk_card("card A")
        t |> success(fwrite(path, "\{\"kernel_library\":\"one\",\"runtime\":\{\"vk_split_on\":\"card A\",\"vk_few_rows\":\"0x1a-9,0x2b-31,0x3c,0x5e-7\"\}\}"), "another process's model comes into the file")
        set_vk_few_rows("0x2b", 12l)
        set_vk_few_rows("0x4d", 0l)
        t |> equal(keep_vulkan_races(), path)
        for (live, rows in ["card B", "card A"], [[-1l, -1l, -1l, -1l, -1l], [9l, 12l, -1l, 0l, 7l]]) {
            set_vk_card(live)
            apply_box_profile_runtime_at(path)
            t |> equal([for (model in models); vk_few_rows(model)], rows, "five models on {live}")
        }
        apply_box_profile_runtime(path)
    }
    remove(path)
}

[test(description = "The CUDA masked wide tile's form in a runtime section applies as written - the product, then the f16 stamp - and the setter refuses a negative.")]
def test_cuda_masked_form_knob_applies(t : T?) {
    var terr = ""
    let path = path_join(temp_directory(terr), "dasllama_test_box_profile_masked.json")
    with_no_cud_picks() {
        t |> success(fwrite(path, "\{\"runtime\":\{\"cud_fa_masked_fp4\":2\}\}"), "masked form profile written")
        apply_box_profile_runtime(path)
        t |> equal(cud_fa_masked_fp4(), CUD_FA_MASKED_PRODUCT, "the product form applied")
        t |> success(fwrite(path, "\{\"runtime\":\{\"cud_fa_masked_fp4\":1\}\}"), "... and the f16 form written over it")
        apply_box_profile_runtime(path)
        t |> equal(cud_fa_masked_fp4(), CUD_FA_MASKED_F16, "the f16 form applied")
        set_cud_fa_masked_fp4(-1l)
        t |> equal(cud_fa_masked_fp4(), CUD_FA_MASKED_F16, "a negative form is refused")
    }
    remove(path)
}

[test(description = "The box's CUDA picks hold for the NVRTC they were raced under: with a section raced under 12.8 on record, a process compiling with 13.4 reads the waves, the knee and the masked tile's form unraced, one compiling with 12.8 reads them as written, and so does a process whose device is not up or a section with no compiler on record.")]
def test_cuda_picks_hold_for_their_compiler(t : T?) {
    var terr = ""
    let path = path_join(temp_directory(terr), "dasllama_test_box_profile_nvrtc.json")
    with_no_cud_picks() {
        t |> success(fwrite(path, "\{\"runtime\":\{\"cud_attn_wave\":40,\"cud_attn_wave_blk\":80,\"cud_split_k_tgs\":16,\"cud_fa_masked_fp4\":2,\"cud_mmq_split_tgs\":32,\"cud_raced_nvrtc\":12080\}\}"), "a section raced under NVRTC 12.8 written")
        apply_box_profile_runtime(path)
        t |> success(cud_picks_hold() && cud_attn_wave() == 40l && cud_fa_masked_fp4() == CUD_FA_MASKED_PRODUCT, "no device up: the picks read as written")
        set_cud_live_nvrtc(13040l)
        t |> success(!cud_picks_hold() && cud_picks_unraced(), "a process compiling with 13.4: the picks do not hold")
        t |> success(cud_attn_wave() == 0l && cud_attn_wave_blk() == 0l && cud_fa_masked_fp4() == 0l, "... the waves and the masked tile's form read unraced")
        t |> equal(cud_split_k_tgs(), 64l, "... and the knee reads its unraced value")
        set_cud_live_nvrtc(12080l)
        t |> success(cud_picks_hold() && !cud_picks_unraced() && cud_attn_wave() == 40l && cud_attn_wave_blk() == 80l && cud_split_k_tgs() == 16l
            && cud_fa_masked_fp4() == CUD_FA_MASKED_PRODUCT, "a process compiling with 12.8: every pick as written")
        set_cud_raced_nvrtc(0l)
        set_cud_live_nvrtc(13040l)
        t |> success(cud_picks_hold() && !cud_picks_unraced() && cud_attn_wave() == 40l, "no compiler on record: the picks hold under any")
        set_cud_live_nvrtc(0l)
    }
    remove(path)
}

[test(description = "A runtime section with a CUDA pick replaces all five and the NVRTC they were raced under: one with none on record takes an older compiler off the record, and one of a compiler alone dates no pick")]
def test_cuda_picks_replace_with_their_compiler(t : T?) {
    var terr = ""
    let path = path_join(temp_directory(terr), "dasllama_test_box_profile_replace.json")
    let five = "\"cud_split_k_tgs\":16,\"cud_attn_wave\":40,\"cud_attn_wave_blk\":80,\"cud_fa_masked_fp4\":2,\"cud_mmq_split_tgs\":32"
    with_no_cud_picks() {
        set_cud_live_nvrtc(13040l)
        for (next, compiler, unraced in [five, "\"cud_raced_nvrtc\":13040", "\"cud_attn_wave\":48"], [0l, 12080l, 0l], [false, true, true]) {
            t |> success(fwrite(path, "\{\"runtime\":\{{five},\"cud_raced_nvrtc\":12080\}\}"), "a section raced under 12.8 written")
            apply_box_profile_runtime(path)
            t |> success(cud_picks_unraced() && !cud_picks_hold(), "a process compiling with 13.4: its picks do not hold")
            t |> success(fwrite(path, "\{\"runtime\":\{{next}\}\}"), "... and another over it")
            apply_box_profile_runtime(path)
            t |> equal(cud_raced_nvrtc(), compiler, "the compiler on record after {next}")
            t |> equal(cud_picks_unraced(), unraced, "... and whether the races are to be run")
        }
        t |> equal([cud_attn_wave(), cud_attn_wave_blk(), cud_split_k_tgs(), cud_mmq_split_tgs()], [48l, 0l, CudBoxPicks().split_k, 0l], "a section of one pick leaves none of the older compiler's")
    }
    remove(path)
}

[test(description = "The Metal, Vulkan and CUDA prefill knobs in a runtime section apply as written, a zero floor, panel or cvt row count is refused while a zero knee applies, and each setter refuses a negative knee")]
def test_metal_prefill_knobs_apply(t : T?) {
    var terr = ""
    let dir = temp_directory(terr)
    let path = path_join(dir, "dasllama_test_box_profile_metal.json")
    with_no_cud_picks() {
        let prior_gemv_max = metal_moe_gemv_max()
        let prior_split = metal_split_k_tgs()
        let prior_split_kq = metal_split_k_tgs_kq()
        let prior_n32 = metal_q8_n32_rows()
        let prior_base = metal_split_k_tgs_base()
        let prior_base_kq = metal_split_k_tgs_kq_base()
        let prior_devw = metal_devw_min_tgs()
        let prior_hmm = metal_split_k_tgs_hmm()
        let prior_vk = vk_split_k_tgs()
        let prior_cud = cud_split_k_tgs()
        t |> success(fwrite(path, ("\{\"runtime\":\{\"metal_tall_floor\":96,"
            + "\"metal_devw_small_panel_mb\":24,\"metal_cvt_min_rows\":320,\"metal_moe_gemv_max\":24,\"metal_split_k_tgs\":384,"
            + "\"metal_split_k_tgs_kq\":512,\"metal_q8_n32_rows\":96,\"metal_split_k_tgs_base\":128,"
            + "\"metal_split_k_tgs_kq_base\":1024,\"metal_devw_min_tgs\":48,\"metal_split_k_tgs_hmm\":96,\"vk_split_k_tgs\":192,\"cud_split_k_tgs\":160\}\}")),
            "metal-knob profile written")
        apply_box_profile_runtime(path)
        t |> equal(metal_tall_floor(), 96l, "metal_tall_floor applied")
        t |> equal(metal_devw_small_panel_mb(), 24l, "metal_devw_small_panel_mb applied")
        t |> equal(metal_cvt_min_rows(), 320l, "metal_cvt_min_rows applied")
        t |> equal(metal_moe_gemv_max(), 24l, "metal_moe_gemv_max applied")
        t |> equal(metal_split_k_tgs(), 384l, "metal_split_k_tgs applied")
        t |> equal(metal_split_k_tgs_kq(), 512l, "metal_split_k_tgs_kq applied")
        t |> equal(metal_q8_n32_rows(), 96l, "metal_q8_n32_rows applied")
        t |> equal(metal_split_k_tgs_base(), 128l, "metal_split_k_tgs_base applied")
        t |> equal(metal_split_k_tgs_kq_base(), 1024l, "metal_split_k_tgs_kq_base applied")
        t |> equal(metal_devw_min_tgs(), 48l, "metal_devw_min_tgs applied")
        t |> equal(metal_split_k_tgs_hmm(), 96l, "metal_split_k_tgs_hmm applied")
        t |> equal(vk_split_k_tgs(), 192l, "vk_split_k_tgs applied")
        t |> equal(cud_split_k_tgs(), 160l, "cud_split_k_tgs applied")

        // out-of-range values are refused with a warning — the stored value stands; a knee of 0 is a value (the route off)
        t |> success(fwrite(path, ("\{\"runtime\":\{\"metal_tall_floor\":0,"
            + "\"metal_devw_small_panel_mb\":0,\"metal_cvt_min_rows\":0,\"metal_moe_gemv_max\":0,\"metal_split_k_tgs\":0\}\}")), "zero-knob profile written")
        apply_box_profile_runtime(path)
        t |> equal(metal_tall_floor(), 96l, "tall_floor 0 refused (the measured-bad unfloored config)")
        t |> equal(metal_devw_small_panel_mb(), 24l, "devw panel 0 refused")
        t |> equal(metal_cvt_min_rows(), 320l, "cvt_min_rows 0 refused (a numerics form flip from JSON)")
        t |> equal(metal_moe_gemv_max(), 0l, "metal_moe_gemv_max 0 applied (the gathered route off)")
        t |> equal(metal_split_k_tgs(), 0l, "metal_split_k_tgs 0 applied (every tile whole)")
        set_metal_split_k_tgs(-1l)
        t |> equal(metal_split_k_tgs(), 0l, "a negative split-K knee is refused by the setter")
        set_metal_split_k_tgs(prior_split)
        set_metal_split_k_tgs_kq(-1l)
        t |> equal(metal_split_k_tgs_kq(), 512l, "a negative K-quant knee is refused by the setter")
        set_metal_q8_n32_rows(-1l)
        t |> equal(metal_q8_n32_rows(), 96l, "negative one-way rows are refused by the setter")
        set_metal_split_k_tgs_base(-1l)
        t |> equal(metal_split_k_tgs_base(), 128l, "a negative q8 base knee is refused by the setter")
        set_metal_split_k_tgs_kq_base(-1l)
        t |> equal(metal_split_k_tgs_kq_base(), 1024l, "a negative K-quant base knee is refused by the setter")
        set_metal_split_k_tgs_kq(prior_split_kq)
        set_metal_q8_n32_rows(prior_n32)
        set_metal_devw_min_tgs(-1l)
        t |> equal(metal_devw_min_tgs(), 48l, "a negative dev-W grid floor is refused by the setter")
        set_metal_split_k_tgs_hmm(-1l)
        t |> equal(metal_split_k_tgs_hmm(), 96l, "a negative dev-W split knee is refused by the setter")
        set_vk_split_k_tgs(-1l)
        t |> equal(vk_split_k_tgs(), 192l, "a negative Vulkan short-window knee is refused by the setter")
        set_cud_split_k_tgs(-1l)
        t |> equal(cud_split_k_tgs(), 160l, "a negative CUDA short-window knee is refused by the setter")
        set_metal_split_k_tgs_base(prior_base)
        set_metal_split_k_tgs_kq_base(prior_base_kq)
        set_metal_devw_min_tgs(prior_devw)
        set_metal_split_k_tgs_hmm(prior_hmm)
        set_vk_split_k_tgs(prior_vk)
        set_cud_split_k_tgs(prior_cud)
        set_metal_moe_gemv_max(-2l)
        t |> equal(metal_moe_gemv_max(), 0l, "a knee under -1 is refused by the setter")
        set_metal_moe_gemv_max(prior_gemv_max)
        set_metal_tall_floor(64l)
        set_metal_devw_small_panel_mb(32l)
        set_metal_cvt_min_rows(256l)
    }
    remove(path)
}

[test(description = "The Metal attention threadgroup counts in a runtime section apply as written, and each setter refuses a negative count")]
def test_metal_attn_tgs_knobs_apply(t : T?) {
    var terr = ""
    let dir = temp_directory(terr)
    let path = path_join(dir, "dasllama_test_box_profile_metal_attn.json")
    let prior_attn_tile = metal_attn_tile_tgs()
    let prior_attn_pk = metal_attn_tilepk_tgs()
    let prior_attn_all = metal_attn_all_tgs()
    t |> success(fwrite(path, "\{\"runtime\":\{\"metal_attn_tile_tgs\":188,\"metal_attn_tilepk_tgs\":160,\"metal_attn_all_tgs\":240\}\}"),
        "attention-knob profile written")
    apply_box_profile_runtime(path)
    t |> equal(metal_attn_tile_tgs(), 188l, "metal_attn_tile_tgs applied")
    t |> equal(metal_attn_tilepk_tgs(), 160l, "metal_attn_tilepk_tgs applied")
    t |> equal(metal_attn_all_tgs(), 240l, "metal_attn_all_tgs applied")
    set_metal_attn_tile_tgs(-1l)
    t |> equal(metal_attn_tile_tgs(), 188l, "a negative tile attention threadgroup count is refused by the setter")
    set_metal_attn_tilepk_tgs(-1l)
    t |> equal(metal_attn_tilepk_tgs(), 160l, "a negative packed tile attention threadgroup count is refused by the setter")
    set_metal_attn_all_tgs(-1l)
    t |> equal(metal_attn_all_tgs(), 240l, "a negative all-queries attention threadgroup count is refused by the setter")
    set_metal_attn_tile_tgs(prior_attn_tile)
    set_metal_attn_tilepk_tgs(prior_attn_pk)
    set_metal_attn_all_tgs(prior_attn_all)
    remove(path)
}

[test(description = "The rows from which a round reads its keys once apply from a runtime section, each cache format's own, the setter refuses a negative count, and a format without the kernel never takes it")]
def test_metal_shared_walk_knobs_apply(t : T?) {
    let path = path_join(test_temp_dir(), "shared_walk.json")
    let prior = [for (kdt in METAL_SHARED_WALK_KV); metal_shared_walk_rows(kdt)]
    t |> success(fwrite(path, "\{\"runtime\":\{\"metal_shared_walk_rows_f16\":3,\"metal_shared_walk_rows_q8_0\":4,\"metal_shared_walk_rows_tq4\":5,\"metal_shared_walk_rows_nvfp4\":6\}\}"),
        "shared-walk profile written")
    apply_box_profile_runtime(path)
    t |> equal([for (kdt in METAL_SHARED_WALK_KV); metal_shared_walk_rows(kdt)], [3l, 4l, 5l, 6l], "each format's floor is its own")
    set_metal_shared_walk_rows(KVDtype.q8_0, -1l)
    t |> equal(metal_shared_walk_rows(KVDtype.q8_0), 4l, "a negative floor is refused by the setter")
    t |> equal(metal_shared_walk_rows(KVDtype.f32), SHARED_WALK_NEVER, "floats have no such kernel")
    for (kdt, rows in METAL_SHARED_WALK_KV, prior) {
        set_metal_shared_walk_rows(kdt, rows)
    }
    remove(path)
}

[test(description = "A race that a load ran for want of it in the tune file goes on holding when the file is applied again, but not against the file's own result, and one run under pinned crowns goes with them")]
def test_held_races_outlive_the_next_apply(t : T?) {
    if (!g_env_metal.tensor) {
        t |> skip("DASLLAMA_METAL_TENSOR=0: no file's crowns are applied")
        return
    }
    let path = path_join(test_temp_dir(), "held_races.json")
    let own = get_metal_tensor_crowns()
    var inscope held <- take_held_races()
    t |> success(fwrite(path, "\{\"runtime\":\{\"metal_tensor\":\"race_in_file\"\}\}"), "profile written")
    apply_box_profile_runtime(path)
    hold_metal_tensor_race("race_lost", false)
    hold_metal_tensor_race("race_won", true)
    hold_metal_tensor_race("race_in_file", false)
    pin_metal_tensor_crowns("")
    hold_metal_tensor_race("race_under_pins", true)
    unpin_metal_tensor_crowns()
    apply_box_profile_runtime(path)
    t |> success(metal_tensor_raced("race_lost") && !metal_tensor_crowned("race_lost"), "a lost race")
    t |> success(metal_tensor_crowned("race_won"), "a won race")
    t |> success(metal_tensor_crowned("race_in_file"), "the file's own")
    t |> success(!metal_tensor_raced("race_under_pins"), "a race under pinned crowns")
    put_held_races(held)
    set_metal_tensor_crowns(own)
    remove(path)
}

[test(description = "Held races go into the file the runtime section was read from, beside its own results, knobs and kernels, but not into a file of other kernels, one chosen by hand or gone, nor under pinned crowns")]
def test_held_races_are_kept(t : T?) {
    if (!g_env_metal.tensor) {
        t |> skip("DASLLAMA_METAL_TENSOR=0: no file's crowns are applied")
        return
    }
    let path = path_join(test_temp_dir(), "held_races_kept.json")
    let own = get_metal_tensor_crowns()
    let block_was = get_q8_token_block()
    var inscope held <- take_held_races()
    let body = "\{\"kernel_library\":\"one\",\"kernels\":\{\"dot\":\"vec8_u2\"\},\"runtime\":\{\"q8_token_block\":320,\"metal_tensor\":\"here_won,-here_lost\"\}\}"
    let other = replace(body, "one", "two")
    t |> success(fwrite(path, body), "profile written")
    apply_box_profile_runtime_at(path)
    hold_metal_tensor_race("load_won", true)
    hold_metal_tensor_race("load_lost", false)
    hold_metal_tensor_race("here_won", false)
    var err = ""
    set_mtime(path, mktime(2020, 1, 1, 0, 0, 0), err)
    var was, now : FStat
    stat(path, was)
    t |> equal(keep_held_races(), path)
    stat(path, now)
    t |> success(now.mtime <= was.mtime, "the file is no newer than it was: its date tells the age of its kernel winners")
    var doc = read_json(fread(path), err)
    let names <- split(doc?["runtime"]?["metal_tensor"] ?? "", ",")
    for (race in ["here_won", "-here_lost", "load_won", "-load_lost"]) {
        t |> success(has_value(names, race), "{race} in {names}")
    }
    t |> success(!has_value(names, "-here_won"), "the file's own result stands")
    t |> equal(doc?["runtime"]?["q8_token_block"] ?? 0, 320)
    t |> equal(doc?["kernels"]?["dot"] ?? "", "vec8_u2")
    delete_json(doc)

    t |> success(fwrite(path, other), "another build's file over it")
    t |> equal(keep_held_races(), "", "a file of other kernels")
    t |> equal(fread(path), other)

    t |> success(fwrite(path, body), "profile written")
    apply_box_profile_runtime_at(path)
    pin_metal_tensor_crowns("")
    t |> equal(keep_held_races(), "", "under pinned crowns")
    unpin_metal_tensor_crowns()
    set_tune_manifest_runtime_path(path)
    t |> equal(keep_held_races(), "", "a file chosen by hand")
    set_tune_manifest_runtime_path("")
    place_own_sidecar(path)
    t |> equal(keep_held_races(), path, "a file the program placed itself")
    place_own_sidecar("")
    t |> success(fwrite(path, body), "profile written")
    apply_box_profile_runtime(path)
    t |> equal(keep_held_races(), "", "a path the caller named")
    t |> equal(fread(path), body, "none of them wrote")

    apply_box_profile_runtime_at(path)
    remove(path)
    t |> equal(keep_held_races(), "", "a file that is gone")
    apply_box_profile_runtime(path)
    put_held_races(held)
    set_metal_tensor_crowns(own)
    set_q8_token_block(block_was)
}

[test(description = "A runtime backend pin naming an unregistered backend keeps the active backend, and a pin to portable makes it the active kernel backend")]
def test_backend_pin_applies(t : T?) {
    var terr = ""
    let dir = temp_directory(terr)
    let path = path_join(dir, "dasllama_test_box_profile_pin.json")
    let before = active_kernel_backend()

    // unknown backend name: pin is rejected (warn + keep) — active backend unchanged
    t |> success(fwrite(path, "\{\"runtime\":\{\"backend\":\"no-such-backend\"\}\}"), "bad-pin profile written")
    apply_box_profile_runtime(path)
    t |> equal(active_kernel_backend(), before, "unknown pin keeps the active backend")

    // the portable backend always registers, so pinning it must take everywhere
    t |> success(fwrite(path, "\{\"runtime\":\{\"backend\":\"portable\"\}\}"), "portable-pin profile written")
    apply_box_profile_runtime(path)
    t |> equal(active_kernel_backend(), "portable", "known pin applies")
    clear_kernel_backend_pin()
    select_kernel_backend(before)   // restore for any later test in this process
    remove(path)
}

//! a sidecar fixture in the temp dir - `runtime` the q8_token_block knob at 320 (a kernels-only file when `kernels_only`),
//! `box` its provenance ("" = none), back-dated under the binary when `stale`; the path to apply and remove
def private write_profile(t : T?; name : string; box : string; stale : bool; kernels_only : bool = false) : string {
    var terr = ""
    let dir = temp_directory(terr)
    t |> success(terr == "", "temp_directory resolves")
    let path = path_join(dir, "dasllama_test_box_profile_{name}.json")
    let prov = empty(box) ? "" : ",\"provenance\":\{\"box\":\"{box}\"\}"
    let body = kernels_only ? "\"kernels\":\{\"dot\":\"vec8_u2\"\}" : "\"kernels\":\{\},\"runtime\":\{\"q8_token_block\":320\}"
    t |> success(fwrite(path, "\{{body}{prov}\}"), "profile written")
    if (stale) {
        var err : string
        let mtime_set = set_mtime(path, mktime(2020, 1, 1, 0, 0, 0), err)
        t |> success(mtime_set, "mtime set into the past ({err})")
    }
    return path
}

// The checked route (what the no-path apply takes): a sidecar older than the binary keeps its
// runtime section - the knobs are this box's state and only the kernel winners died with the
// rebuild - while another box's sidecar applies nothing.
[test(description = "A sidecar of this box back-dated under the binary reads stale_binary, and the checked apply still applies its runtime knobs and raises the applied flag")]
def test_stale_binary_sidecar_keeps_runtime(t : T?) {
    let path = write_profile(t, "stale", tune_box_identity(), true)
    t |> equal(box_profile_verdict_at(path), "stale_binary", "reads as binary-stale")
    apply_box_profile_runtime_checked(path)
    t |> equal(get_q8_token_block(), 320l, "runtime knob applied off a binary-stale sidecar")
    t |> success(box_profile_runtime_applied(), "the applied flag is up")
    remove(path)
    restore_defaults()
}

[test(description = "A sidecar whose provenance names another box reads foreign_box, and the checked apply sets no runtime knob and records foreign_box as the decline")]
def test_foreign_sidecar_applies_nothing(t : T?) {
    let path = write_profile(t, "foreign", "dasllama-test-foreign-box", false)
    t |> equal(box_profile_verdict_at(path), "foreign_box", "reads as another box's")
    apply_box_profile_runtime_checked(path)
    t |> equal(get_q8_token_block(), 128l, "runtime knob NOT applied off another box's sidecar")
    t |> equal(box_profile_runtime_declined(), "foreign_box", "the decline names its reason")
    remove(path)
    restore_defaults()
}

[test(description = "A back-dated sidecar of another box reads foreign_box rather than stale, and the checked apply sets no knob and declines naming the box, not the date")]
def test_stale_foreign_sidecar_applies_nothing(t : T?) {
    let path = write_profile(t, "stale_foreign", "dasllama-test-foreign-box", true)
    t |> equal(box_profile_verdict_at(path), "foreign_box", "another box's sidecar reads foreign whatever its date")
    apply_box_profile_runtime_checked(path)
    t |> equal(get_q8_token_block(), 128l, "runtime knob NOT applied off another box's back-dated sidecar")
    t |> equal(box_profile_runtime_declined(), "foreign_box", "the decline names the box, not the date")
    remove(path)
    restore_defaults()
}

[test(description = "A back-dated sidecar with no provenance reads unreadable rather than stale, and the checked apply sets no knob and declines as unreadable")]
def test_stale_unreadable_sidecar_applies_nothing(t : T?) {
    let path = write_profile(t, "stale_unreadable", "", true)   // no provenance: not a tune sidecar, whatever its date
    t |> equal(box_profile_verdict_at(path), "unreadable", "a provenance-less sidecar reads unreadable, not stale")
    apply_box_profile_runtime_checked(path)
    t |> equal(get_q8_token_block(), 128l, "runtime knob NOT applied off a provenance-less back-dated sidecar")
    t |> equal(box_profile_runtime_declined(), "unreadable", "the decline names the read, not the date")
    remove(path)
    restore_defaults()
}

// DASLLAMA_METAL_TENSOR is read at context init, so a child process shows what the knob leaves unapplied
[test(description = "In a child process DASLLAMA_METAL_TENSOR=0 leaves the profile Metal tensor crowns unapplied, while the same profile with the knob unset crowns mulmm_q8")]
def test_metal_tensor_knob_leaves_the_crowns_unapplied(t : T?) {
    var out : string
    let rc = run_verb_child(child_verb_cmd("metal-tensor", [(name = "DASLLAMA_METAL_TENSOR", value = "0")]), out)
    t |> equal(0, rc, "the child ran (rc {rc}):\n{out}")
    t |> success(find(out, "CROWNS=[]") >= 0, "under DASLLAMA_METAL_TENSOR=0 the profile's crowns stay unapplied:\n{out}")
    var out2 : string
    let rc2 = run_verb_child(child_verb_cmd("metal-tensor", [(name = "DASLLAMA_METAL_TENSOR", value = "")]), out2)
    t |> equal(0, rc2, "the control child ran (rc {rc2}):\n{out2}")
    t |> success(find(out2, "CROWNS=[mulmm_q8]") >= 0, "with the knob unset the same profile crowns mulmm_q8:\n{out2}")
}

[test(description = "A sidecar of this box carrying only kernel winners and no runtime section makes the checked apply decline as no_runtime_section")]
def test_kernels_only_sidecar_declines_as_no_runtime(t : T?) {
    let path = write_profile(t, "kernels_only", tune_box_identity(), false, true)
    apply_box_profile_runtime_checked(path)
    t |> equal(box_profile_runtime_declined(), "no_runtime_section", "a fallback-stamp sidecar declines by name")
    remove(path)
    restore_defaults()
}

[test(description = "The applied flag and decline reason describe only the most recent checked apply: an own-box apply clears an earlier foreign decline, and a later foreign one lowers the flag again")]
def test_apply_status_describes_the_last_checked_apply(t : T?) {
    let foreign = write_profile(t, "last_foreign", "dasllama-test-foreign-box", false)
    let own = write_profile(t, "last_own", tune_box_identity(), false)
    apply_box_profile_runtime_checked(foreign)
    t |> equal(box_profile_runtime_declined(), "foreign_box", "the first apply declines")
    apply_box_profile_runtime_checked(own)
    t |> success(box_profile_runtime_applied(), "the second apply applies")
    t |> equal(box_profile_runtime_declined(), "", "a later apply clears the earlier decline reason")
    apply_box_profile_runtime_checked(foreign)
    t |> success(!box_profile_runtime_applied(), "a later decline lowers the applied flag")
    t |> equal(box_profile_runtime_declined(), "foreign_box", "and names its reason")
    remove(foreign)
    remove(own)
    restore_defaults()
}

// The speculative depth: the box knobs decide per round kind until an explicit set wins.
[test(description = "The profile mtp_depth_nextn and mtp_depth_assistant knobs set the draft depth per round kind, an assistant round on a discrete home drafts three whatever the knob says, an explicit set_mtp_depth wins over all, clearing it hands the knobs back, and a refused decode override leaves the discrete home's flag as it stood")]
def test_mtp_depth_knobs_apply_per_round_kind(t : T?) {
    var terr = ""
    let dir = temp_directory(terr)
    t |> success(terr == "", "temp_directory resolves")
    let path = path_join(dir, "dasllama_test_box_profile_mtp.json")
    let js = "\{\"runtime\":\{\"mtp_depth_nextn\":1,\"mtp_depth_assistant\":2\}\}"
    t |> success(fwrite(path, js), "profile written")
    apply_box_profile_runtime(path)
    t |> equal(get_mtp_depth_assistant(), 2l, "assistant knob applied")
    t |> equal(get_mtp_depth_nextn(), 1l, "nextn knob applied")
    let home_discrete = mtp_home_discrete()
    set_mtp_home_discrete(false)
    set_mtp_round_kind(MtpRoundKind.nextn)
    t |> equal(get_mtp_depth(), 1l, "a NextN round drafts the nextn depth")
    set_mtp_round_kind(MtpRoundKind.assistant)
    t |> equal(get_mtp_depth(), 2l, "an assistant round drafts the assistant depth")
    set_mtp_round_kind(MtpRoundKind.assistant_discrete)
    t |> equal(get_mtp_depth(), MTP_DEPTH_ASSISTANT_DISCRETE, "an assistant round on a discrete home drafts its own depth, whatever the box knob says")
    t |> equal(MTP_DEPTH_ASSISTANT_DISCRETE, 3l, "... which is three")
    set_mtp_round_kind(MtpRoundKind.nextn)
    set_mtp_home_discrete(true)
    t |> equal(get_mtp_depth(), MTP_DEPTH_NEXTN_DISCRETE, "a NextN round on a discrete home drafts that home's depth, whatever the box knob says")
    t |> equal(mtp_depth_nextn_discrete(), MTP_DEPTH_NEXTN_DISCRETE, "... the depth the resident driver sizes its verify rows off")
    t |> equal(MTP_DEPTH_NEXTN_DISCRETE, 3l, "... which is three")
    set_mtp_round_kind(MtpRoundKind.assistant)
    t |> equal(get_mtp_depth(), 2l, "an assistant round there keeps the assistant knob")
    set_mtp_round_kind(MtpRoundKind.nextn)
    set_mtp_depth(2l)
    t |> equal(get_mtp_depth(), 2l, "an explicit depth wins over the discrete home's")
    t |> equal(mtp_depth_nextn_discrete(), 2l, "... at the driver's arm too")
    clear_mtp_depth()
    t |> success(!select_decode_override("no such override"), "an unknown decode override is refused")
    t |> success(mtp_home_discrete(), "... and the refused selection leaves the home's flag as it stood")
    set_mtp_home_discrete(false)
    t |> equal(get_mtp_depth(), 1l, "control: the home given back, the NextN round drafts the nextn knob")
    set_mtp_round_kind(MtpRoundKind.assistant)
    set_mtp_depth(3l)
    t |> equal(get_mtp_depth(), 3l, "an explicit depth wins over the knobs")
    clear_mtp_depth()
    t |> equal(get_mtp_depth(), 2l, "clearing the explicit depth hands the knobs back")
    set_mtp_home_discrete(home_discrete)
    remove(path)
    restore_defaults()
}
