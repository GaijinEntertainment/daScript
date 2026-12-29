options gen2
options indenting = 4
options _dasllama_internal = true

module dasllama_fat_start shared private

require dasllama/dasllama_lint public
require dasllama/dasllama_box_runtime public   // the Metal races, and the per-box file they fill
require dasllama/dasllama_common
require dasllama/dasllama_env   // nolint:STYLE030,LINT019 - dasllama_home_dir, used only inside the dasLLVM static_if half
require daslib/fio
require dasllama/dasllama_math   // the runtime knob getters the snapshot records
require dasllama/dasllama_par    // get_total_hw_jobs - the advisory "threads" entry
require daslib/json_boost
require daslib/strings_boost   // nolint:STYLE030,LINT019 - join, used only inside the dasLLVM static_if half
require daslib/tune
require ?vulkan dasllama/dasllama_vulkan_classes  // vk_split_knee_race: the Vulkan short window's knee (a build with dasVulkan)
require ?vulkan dasllama/dasllama_vulkan_common  // vk_moe_init: the race brings the device up where the GPU tier is asked for
require dasllama/dasllama_gpu_tier   // gpu_want_arms_tier
require dasllama/dasllama_gpu_knee   // vk_split_k_tgs, cud_split_k_tgs: the snapshot's discrete-home knees
require ?cuda dasllama/dasllama_cuda_classes   // cud_race_picks: the CUDA home's races

//! The runtime section of the app sidecar, and the races that fill it without a tuner: the mint
//! writes it at the end of the kernel half, and a fat exe - which ships no tuner and no policy
//! rail - races its Metal twins once at first start and writes the same section beside itself.
//! Nothing here loads a model or spawns a child; every confirm stays in the harness.

//! The `"runtime"` section as a mint or a first-start race writes it: the CURRENT runtime knobs
//! (defaults unless this process changed them), so the file is complete and hand-editable, plus
//! the Metal twin crowns. TB/L2-budget refinement stays manual (`harness/tune_tb.das` shows the
//! cliff; edit under the knee); `threads` is a receipt of the lanes at mint time, 0 when no job
//! queue exists yet - a fat exe's first start runs before the application opens its queue.
def public dasllama_runtime_snapshot(metal_crowns : string) : JsonValue? {
    let lanes = is_job_que_available() ? get_total_hw_jobs() + 1 : 0
    return JV((q8_token_block = get_q8_token_block(), q8_l2_budget = get_q8_l2_budget(),
        matmul_min_chunk_rows = get_matmul_min_chunk_rows(),
        matmul_min_chunk_rows_gemv = get_matmul_min_chunk_rows_gemv(),
        target_chunk_work = get_target_chunk_work(), gemv_lane_cap = get_gemv_lane_cap(),
        batch_lane_cap = get_batch_lane_cap(), batch_grid_2d = get_batch_grid_2d(),
        dispatch_worker_limit = get_dispatch_worker_limit_(),
        team_rank_gate = get_team_rank_gate(),   // -1 = unset (apply skips negatives; env/que default rules)
        attn_par_threshold = get_attn_par_threshold(),
        requant_par_threshold = get_requant_par_threshold(), norm_par_threshold = get_norm_par_threshold(),
        rope_par_threshold = get_rope_par_threshold(), kv_store_par_threshold = get_kv_store_par_threshold(),
        act_par_threshold = get_act_par_threshold(), q8_chunks_per_job = get_q8_chunks_per_job(),
        q8_batch_chunks_per_job = get_q8_batch_chunks_per_job(),
        jobque_spin_us = get_jobque_spin_us_(), jobque_join_poll = get_jobque_join_poll(),
        threads = lanes, metal_tensor = metal_crowns,   // total lanes (workers + computing main), the DAS_JOBQUE_THREADS unit
        mtp_depth_nextn = get_mtp_depth_nextn(), mtp_depth_assistant = get_mtp_depth_assistant(),
        metal_tall_floor = metal_tall_floor(), metal_devw_small_panel_mb = metal_devw_small_panel_mb(),
        metal_cvt_min_rows = metal_cvt_min_rows(), metal_split_k_tgs = metal_split_k_tgs(), metal_split_k_tgs_kq = metal_split_k_tgs_kq(),
        metal_q8_n32_rows = metal_q8_n32_rows(), metal_split_k_tgs_base = metal_split_k_tgs_base(),
        metal_split_k_tgs_kq_base = metal_split_k_tgs_kq_base(), metal_devw_min_tgs = metal_devw_min_tgs(),
        metal_split_k_tgs_hmm = metal_split_k_tgs_hmm(), metal_attn_tile_tgs = metal_attn_tile_tgs(), metal_attn_tilepk_tgs = metal_attn_tilepk_tgs(),
        metal_attn_all_tgs = metal_attn_all_tgs(), vk_split_k_tgs = vk_split_k_tgs(), cud_split_k_tgs = cud_split_k_tgs(),
        vk_alt_stamps = vk_alt_stamps(), cud_attn_wave = cud_attn_wave(), cud_attn_wave_blk = cud_attn_wave_blk(),
        cud_fa_masked_fp4 = cud_fa_masked_fp4(), cud_mmq_split_tgs = cud_mmq_split_tgs(), cud_raced_nvrtc = cud_raced_nvrtc()))
}

//! The Vulkan short window's knee (`vk_split_knee_race`) where the GPU tier is asked for and a device comes up; false = no race
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split")]
def public dasllama_vulkan_knee_race() : bool {
    var ran = false   // nolint:LINT003,LINT019 — written by the vulkan arm
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (gpu_want_arms_tier() && !gpu_want_cuda() && vk_moe_init()) {   // under the CUDA ask the Vulkan tier stands down: no device of its own in this process
            let tgs = vk_split_knee_race()
            to_log(LOG_INFO, "dasLLAMA vulkan: short-window knee vk_split_k_tgs={tgs}\n")
            ran = true
        }
    }
    return ran
}

//! The Vulkan home's alternate stamps (`vk_alt_stamp_race`) where the GPU tier is asked for and a device comes up; false = no race
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-alt-stamps")]
def public dasllama_vulkan_alt_race() : bool {
    var ran = false   // nolint:LINT003,LINT019 — written by the vulkan arm
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (gpu_want_arms_tier() && !gpu_want_cuda() && vk_moe_init()) {
            let bits = vk_alt_stamp_race()
            to_log(LOG_INFO, "dasLLAMA vulkan: alternate stamps vk_alt_stamps={bits}\n")
            ran = true
        }
    }
    return ran
}

//! The CUDA home's picks (`cud_race_picks`) where the home is asked for and its device comes up; false = no race
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split")]
def public dasllama_cuda_knee_race() : bool {
    static_if (typeinfo builtin_module_exists(cuda)) {
        return false if (!gpu_want_arms_tier() || !gpu_want_cuda() || !cud_init())
        return cud_race_picks()
    } else {
        return false
    }
}

//! the runtime keys the Metal knee race sets, as this process holds them; none where it did not run
def private metal_knee_keys(ran : bool) : table<string; JsonValue?> {
    var none : table<string; JsonValue?>
    return <- none if (!ran)
    return <- {
        "metal_split_k_tgs" => JV(metal_split_k_tgs()), "metal_split_k_tgs_kq" => JV(metal_split_k_tgs_kq()),
        "metal_q8_n32_rows" => JV(metal_q8_n32_rows()), "metal_split_k_tgs_base" => JV(metal_split_k_tgs_base()),
        "metal_split_k_tgs_kq_base" => JV(metal_split_k_tgs_kq_base()), "metal_devw_min_tgs" => JV(metal_devw_min_tgs()),
        "metal_split_k_tgs_hmm" => JV(metal_split_k_tgs_hmm()), "metal_attn_tile_tgs" => JV(metal_attn_tile_tgs()),
        "metal_attn_tilepk_tgs" => JV(metal_attn_tilepk_tgs()), "metal_attn_all_tgs" => JV(metal_attn_all_tgs())
    }
}

//! Every home's knee races, and the runtime keys of the races that ran: what a mint of the knees alone merges into the
//! runtime section (`--tune-only gpu_knees`), every other key of it left as the sidecar holds it
[arch(at = "../ARCHITECTURE_MEASUREMENT_FAT_START.md#gpu-knees-mint")]
def public dasllama_knee_races() : table<string; JsonValue?> {
    var keys <- metal_knee_keys(dasllama_metal_knee_race())
    if (dasllama_vulkan_knee_race()) {
        keys |> insert("vk_split_k_tgs", JV(vk_split_k_tgs()))
    }
    if (dasllama_vulkan_alt_race()) {
        keys |> insert("vk_alt_stamps", JV(vk_alt_stamps()))
    }
    if (dasllama_cuda_knee_race()) {
        keys |> insert("cud_split_k_tgs", JV(cud_split_k_tgs()))
        keys |> insert("cud_attn_wave", JV(cud_attn_wave()))
        keys |> insert("cud_attn_wave_blk", JV(cud_attn_wave_blk()))
        keys |> insert("cud_fa_masked_fp4", JV(cud_fa_masked_fp4()))
        keys |> insert("cud_mmq_split_tgs", JV(cud_mmq_split_tgs()))
        keys |> insert("cud_raced_nvrtc", JV(cud_raced_nvrtc()))
    }
    return <- keys
}

//! Write this process's runtime section - the knob snapshot under the crown list `crowns` - into the app sidecar
//! (`tune_manifest_path()`), the kernels section untouched. True when the sidecar was written; an unwritable location
//! keeps the crowns for the process.
[arch(at = "../ARCHITECTURE_MEASUREMENT_FAT_START.md#fat-first-start")]
def public dasllama_write_runtime_section(crowns : string) : bool {
    static_if (typeinfo builtin_module_exists(llvm)) {
        var runtime = dasllama_runtime_snapshot(crowns)
        let noKernels : table<string; string>
        let wrote = tune_sidecar_merge(noKernels, runtime)
        if (!wrote) {
            hold_crowns(crowns)
        }
        return wrote
    } else {
        return false
    }
}

//! Race the runtime section on this box and write it into the app sidecar (`dasllama_write_runtime_section`): the
//! Metal twins and every home's knees under the tune progress display. True when the sidecar was written.
[arch(at = "../ARCHITECTURE_MEASUREMENT_FAT_START.md#fat-first-start")]
def public dasllama_race_runtime_section() : bool {
    static_if (typeinfo builtin_module_exists(llvm)) {
        let path = tune_manifest_path()
        to_log(LOG_INFO, "dasLLAMA: first start on this box - minting the runtime section (the Metal twin kernels race where a Metal device exists); it is kept in {path} and the next start reads it\n")
        tune_progress_plan("dasllama_first_start", 1)
        tune_progress_kernel_begin("metal_crowns", 0)
        var race <- dasllama_metal_crown_race()
        let crowns = join(race.wins, ",")
        dasllama_metal_knee_race()
        dasllama_vulkan_knee_race()
        dasllama_vulkan_alt_race()
        dasllama_cuda_knee_race()
        tune_progress_kernel_end("metal_crowns", crowns, !race.ran ? "skipped" : (empty(crowns) ? "holds" : "beats"))
        tune_progress_finish()
        if (!race.ran) {
            to_log(LOG_INFO, "dasLLAMA: no Metal device - the runtime section records the knob defaults\n")
        }
        delete race
        let wrote = dasllama_write_runtime_section(crowns)
        if (!wrote) {
            to_log(LOG_WARNING, "dasLLAMA: could not write {path} - the crowns hold for this process only; set DAS_TUNE_MANIFEST to a writable path to keep them\n")
        }
        return wrote
    } else {
        return false
    }
}

// once per process: an unwritable sidecar would otherwise race again on every apply
var private g_fat_start_ran = false

//! The first-start hook a fat exe fires, once per process: a build that is not fat has a policy
//! rail and a tuner for its runtime section and does nothing here.
def public dasllama_fat_first_start() : bool {
    static_if (typeinfo builtin_module_exists(llvm)) {
        return false if (!tune_fat_built() || tune_library_built() || g_fat_start_ran)
        g_fat_start_ran = true
        return dasllama_race_runtime_section()
    } else {
        return false
    }
}

//! Where a fat exe keeps its sidecar: `<dasllama home>/tune/<exe name>.tune.json`, so an installed
//! exe never writes beside itself. `beside` is the default path next to the exe.
def public dasllama_fat_sidecar_path(dasllama_home, beside : string) : string =>
    path_join(path_join(dasllama_home, "tune"), base_name(beside))

//! Make `home_path`'s directory, and copy the sidecar at `beside` there when `home_path` has none.
def public dasllama_adopt_sidecar(beside, home_path : string) {
    mkdir_rec(dir_name(home_path))
    if (!stat(home_path).is_valid && stat(beside).is_valid) {
        var err = ""
        if (copy_file(beside, home_path, false, err)) {
            to_log(LOG_INFO, "dasLLAMA: the tune sidecar {beside} is copied to {home_path}, which every start reads from now on\n")
        }
    }
}

//! Point a fat exe's sidecar at the per-user directory, unless its location was chosen already
//! (`DAS_TUNE_MANIFEST`, or an earlier call); a sidecar an earlier version wrote beside the exe is
//! copied there once.
[arch(at = "../ARCHITECTURE_MEASUREMENT_FAT_START.md#fat-first-start")]
def public dasllama_place_fat_sidecar {
    static_if (typeinfo builtin_module_exists(llvm)) {
        return if (!tune_fat_built() || tune_library_built() || tune_manifest_explicit())
        let beside = tune_manifest_path()
        let home_path = dasllama_fat_sidecar_path(dasllama_home_dir(), beside)
        dasllama_adopt_sidecar(beside, home_path)
        set_tune_manifest_runtime_path(home_path)
    }
}

[init]
def private register_fat_start {
    set_runtime_race_hook(@@dasllama_fat_first_start)
    set_sidecar_place_hook(@@dasllama_place_fat_sidecar)
}
