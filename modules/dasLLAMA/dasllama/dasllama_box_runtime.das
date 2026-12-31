options gen2
options indenting = 4
options _dasllama_internal = true

module dasllama_box_runtime shared private

require dasllama/dasllama_lint public
require dasllama/dasllama_common
require dasllama/dasllama_env
require daslib/fio
require daslib/json_boost
require daslib/strings_boost
require daslib/module_path   // get_this_module_dir, is_standalone_exe - the engine's own source directory, for the kernel digest
require daslib/tune
require ?das_metal dasllama/dasllama_metal_prefill  // metal_tensor_race (Apple static_if half)
require ?das_metal dasllama/dasllama_metal_kernels  // metal_tensor_race_decode (Apple static_if half)
require ?das_metal dasllama/dasllama_metal_mul      // metal_step_tiles_race (Apple static_if half)

//! What a program with no tune sidecar of its own knows of its box: the per-box file of the Metal twin crowns and knees, raced
//! into where none valid for these kernels stands. A Metal driver that serves by the crowns requires this module for its
//! `[init]`, or it reads no crown and every tensor twin stays unserved. Nothing here loads a model or spawns a child.

struct public CrownRace {
    wins : array<string>        //!< the families whose tensor twin won
    lost : array<string>        //!< ... whose base form won
    ran : bool                  //!< a device raced at all: false = no Metal device, or a build without the Metal module
}

def public crown_list(race : CrownRace) : string => metal_crown_list(race.wins, race.lost)

// one METAL_TWIN race row: log it and bank the family. Untyped `r` on
// purpose: the two race halves come through different require paths and their element types
// do not unify into one typed parameter
def private absorb_twin(var race : CrownRace; r) {
    race.ran = true
    let note = empty(r.note) ? "" : " ({r.note})"
    to_log(LOG_INFO, "METAL_TWIN {r.family}: base={r.base_ms}ms tensor={r.twin_ms}ms -> {r.winner}{note}\n")
    if (r.winner == "tensor") {
        race.wins |> push(r.family)
    } elif (r.winner == "simdgroup") {
        race.lost |> push(r.family)
    }
}

//! the raced crowns kept for this process alone (the sidecar could not be written) - unless `DASLLAMA_METAL_TENSOR=0`
//! keeps every family on its base form, as the box-profile apply does for a written sidecar
def public hold_crowns(crowns : string) {
    if (g_env_metal.tensor) {
        set_metal_tensor_crowns(crowns)
    } else {
        to_log(LOG_WARNING, "dasLLAMA: DASLLAMA_METAL_TENSOR=0 - the raced crowns NOT applied; every family serves its base form, and a model of dasLLAMA_LLM runs the races of its steps' rows on what is left\n")
    }
}

//! The Metal-4 tensor twin race: each tensor pso twin against its shipped simdgroup kernel on
//! this box's GPU, prefill and decode halves; `crown_list` is what the tune file keeps of it as `"metal_tensor"`.
//! Synthetic: no model, no child process
def public dasllama_metal_crown_race() : CrownRace {
    var race : CrownRace   // nolint:LINT003,LINT019 — written by the das_metal arm
    static_if (typeinfo builtin_module_exists(das_metal)) {
        for (r in metal_tensor_race()) {
            absorb_twin(race, r)
        }
        for (r in metal_tensor_race_decode()) {
            absorb_twin(race, r)
        }
    }
    return <- race
}

//! `race` with the races of a step's rows in `formats`: under the crowns it won, and the knees `dasllama_metal_knee_race` set, so a caller runs both ahead
[arch(at="../ARCHITECTURE_MEASUREMENT_FAT_START.md#box-runtime-file")]
def public with_step_races(var race : CrownRace; formats : array<KqFmt>) : CrownRace {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let own = get_metal_tensor_crowns()
        set_metal_tensor_crowns(crown_list(race))
        for (r in metal_step_tiles_race(formats)) {
            absorb_twin(race, r)
        }
        set_metal_tensor_crowns(own)
    }
    return <- race
}

//! `crowns` without the races of a step's rows: they timed the cuts the knees chose, so behind a mint of new knees a load runs them again
[arch(at="../ARCHITECTURE_MEASUREMENT_FAT_START.md#gpu-knees-mint")]
def public crowns_without_step_races(crowns : string) : string {
    let kept <- [for (c in split(crowns, ",")); c; where !(c |> starts_with("kq_tile") || c |> starts_with("-kq_tile")
        || c |> starts_with("kq_window") || c |> starts_with("-kq_window"))]
    return join(kept, ",")
}

//! The box's split-K knees (`metal_split_knee_race`), applied to this process so the snapshot after it records them; `ran` false
//! = no Metal device, the knobs keep their values
def public dasllama_metal_knee_race() : bool {
    var ran = false   // nolint:LINT003,LINT019 — written by the das_metal arm
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let kn = metal_split_knee_race()
        if (kn.ran) {
            set_metal_split_k_tgs(kn.q8_tgs)
            set_metal_split_k_tgs_kq(kn.kq_tgs)
            set_metal_q8_n32_rows(kn.q8_n32_rows)
            set_metal_split_k_tgs_base(kn.q8_base_tgs)
            set_metal_split_k_tgs_kq_base(kn.kq_base_tgs)
            set_metal_devw_min_tgs(kn.devw_min_tgs)
            set_metal_split_k_tgs_hmm(kn.hmm_tgs)
            set_metal_attn_tile_tgs(kn.attn_tile_tgs)
            set_metal_attn_tilepk_tgs(kn.attn_tilepk_tgs)
            set_metal_attn_all_tgs(kn.attn_all_tgs)
            for (kdt, rows in METAL_SHARED_WALK_KV, kn.shared_walk_rows) {
                set_metal_shared_walk_rows(kdt, rows)
                to_log(LOG_INFO, "METAL_SHARED_WALK: metal_shared_walk_rows_{kdt}={rows}\n")
            }
            to_log(LOG_INFO, "METAL_ATTN_TGS: metal_attn_tile_tgs={kn.attn_tile_tgs} metal_attn_tilepk_tgs={kn.attn_tilepk_tgs} metal_attn_all_tgs={kn.attn_all_tgs}\n")
            to_log(LOG_INFO, "METAL_KNEE: metal_split_k_tgs={kn.q8_tgs} metal_split_k_tgs_kq={kn.kq_tgs} metal_q8_n32_rows={kn.q8_n32_rows} metal_split_k_tgs_base={kn.q8_base_tgs} metal_split_k_tgs_kq_base={kn.kq_base_tgs} metal_devw_min_tgs={kn.devw_min_tgs} metal_split_k_tgs_hmm={kn.hmm_tgs}\n")
            ran = true
        }
    }
    return ran
}

//! the files of `dir` whose names `keep` admits, sorted, each as its name and the FNV-1a hash of its bytes
def private digest_files(dir : string; keep : block<(fname : string) : bool>; var w : StringBuilderWriter) : int {
    var names : array<string>
    fio::dir(dir) $(fname) {
        if (fname |> ends_with(".das") && invoke(keep, fname)) {
            names |> push(fname)
        }
    }
    sort(names)
    for (n in names) {
        fopen(path_join(dir, n), "rb") $(f) {
            return if (f == null)
            fread(f) $(text) {
                let h = fnv1a(unsafe(reinterpret<string>(text)))   // the hash reads the temp text, keeps none
                write(w, "{n}:{h};")
            }
        }
    }
    return length(names)
}

//! The digest of the Metal kernel sources under `engine_dir` - every `dasllama_metal*.das`, the shared kernel templates
//! and the spliced math helpers - and the MSL emitter's under `emitter_dir`: each file's name and the hash of its
//! content, so two copies of one source set agree; "" where `engine_dir` holds none of them.
def public dasllama_kernel_sources_digest_of(engine_dir, emitter_dir : string) : string {
    var seen = 0
    let acc = build_string() $(w) {
        seen = digest_files(engine_dir, $(fname) => (fname |> starts_with("dasllama_metal")
            || fname == "dasllama_gpu_kernels_common.das" || fname == "dasllama_gpu_math.das"), w)
        digest_files(emitter_dir, $(_fname) => true, w)
    }
    return seen > 0 ? "{fnv1a(acc)}" : ""
}

//! The digest of the sources this process compiles its Metal kernels from (`dasllama_kernel_sources_digest_of`): the
//! engine's own source directory and the MSL emitter under `modules/dasMetal/metal/`; "" where the engine's sources are
//! not on disk.
def public dasllama_kernel_sources_digest() : string {
    let dir = get_this_module_dir()
    let emitter = path_join(path_join(path_join(dir, ".."), ".."), path_join("dasMetal", "metal"))
    return dasllama_kernel_sources_digest_of(dir, emitter)
}

//! Where every run on this box keeps the runtime section it raced: `<dasllama home>/tune/box-<box key>.tune.json`, the
//! key this box's identity folded as the sidecar staleness rule folds it.
def public dasllama_box_runtime_path_from(dasllama_home : string) : string {
    var key : string
    static_if (typeinfo builtin_module_exists(llvm)) {
        key = "{fnv1a(box_match_key(tune_box_identity()))}"
    } else {
        key = "nobox"
    }
    return path_join(path_join(dasllama_home, "tune"), "box-{key}.tune.json")
}

def public dasllama_box_runtime_path() : string => dasllama_box_runtime_path_from(dasllama_home_dir())

//! True when the per-box runtime file at `path` is this box's, carries a runtime section, and was raced over the kernel
//! sources this process compiles (`digest`); anything else is another box's or another build's state.
def public dasllama_box_runtime_valid(path, digest : string) : bool {
    let text = fread(path)
    return false if (empty(text))
    var err = ""
    var doc = read_json(text, err)
    return false if (doc == null)
    let box : string = doc?["provenance"]?["box"] ?? ""
    let kl : string = doc?["kernel_library"] ?? ""
    let rt = doc?["runtime"]
    var same_box : bool
    static_if (typeinfo builtin_module_exists(llvm)) {
        same_box = !empty(box) && box_match_key(box) == box_match_key(tune_box_identity())
    } else {
        same_box = false
    }
    let ok = same_box && kl == digest && rt != null && rt.value is _object
    delete_json(doc)
    return ok
}

//! The runtime keys of the Metal knee race, as this process holds them: what every writer of a runtime section puts there
def public metal_knee_rows() : table<string; JsonValue?> {
    var rows <- {
        "metal_split_k_tgs" => JV(metal_split_k_tgs()), "metal_split_k_tgs_kq" => JV(metal_split_k_tgs_kq()),
        "metal_q8_n32_rows" => JV(metal_q8_n32_rows()), "metal_split_k_tgs_base" => JV(metal_split_k_tgs_base()),
        "metal_split_k_tgs_kq_base" => JV(metal_split_k_tgs_kq_base()), "metal_devw_min_tgs" => JV(metal_devw_min_tgs()),
        "metal_split_k_tgs_hmm" => JV(metal_split_k_tgs_hmm()), "metal_attn_tile_tgs" => JV(metal_attn_tile_tgs()),
        "metal_attn_tilepk_tgs" => JV(metal_attn_tilepk_tgs()), "metal_attn_all_tgs" => JV(metal_attn_all_tgs())
    }
    for (kdt in METAL_SHARED_WALK_KV) {
        rows |> insert("metal_shared_walk_rows_{kdt}", JV(metal_shared_walk_rows(kdt)))
    }
    return <- rows
}

def public add_metal_knee_rows(var runtime : JsonValue?) {
    var rows <- metal_knee_rows()
    for (k, v in keys(rows), values(rows)) {
        (runtime.value as _object) |> insert(k, v)
    }
}

//! Write the per-box file at `path`: the box identity, `digest`, and a runtime section of the crown list `crowns` and -
//! where `knees` says the knee race ran - the raced knees as this process holds them (`metal_knee_rows`). The crowns and the raced knees
//! alone: the knobs a process holds at its first apply are its own, not the box's. True when the file was written, in
//! one rename, so a reader never sees a half-written file
def public dasllama_box_runtime_write(path, digest, crowns : string; knees : bool) : bool {
    static_if (typeinfo builtin_module_exists(llvm)) {
        var runtime = JV((metal_tensor = crowns))
        if (knees) {
            add_metal_knee_rows(runtime)
        }
        var doc = JV((kernel_library = digest, provenance = JV((box = tune_box_identity(),
            platform = get_platform_name(), arch = get_architecture_name())), runtime = runtime))
        mkdir_rec(dir_name(path))
        let wrote = write_in_one_rename(path, write_json(doc))
        delete_json(doc)
        return wrote
    } else {
        return false
    }
}

//! Race the Metal twin crowns and knees on this box and write them to `path` (`dasllama_box_runtime_write`) - the
//! per-box file every run on the box reads from then on. True when the file was written.
def public dasllama_box_runtime_race(path, digest : string) : bool {
    static_if (typeinfo builtin_module_exists(llvm)) {
        let t0 = get_clock()
        to_log(LOG_INFO, "dasLLAMA: first run on this box with these kernels - racing the Metal twin crowns, kept in {path} for every run on it\n")
        tune_progress_plan("dasllama_box_start", 1)
        tune_progress_kernel_begin("metal_crowns", 0)
        let knees = dasllama_metal_knee_race()
        var race <- dasllama_metal_crown_race()
        let crowns = crown_list(race)
        tune_progress_kernel_end("metal_crowns", join(race.wins, ","), !race.ran ? "skipped" : (empty(race.wins) ? "holds" : "beats"))
        tune_progress_finish()
        let wrote = dasllama_box_runtime_write(path, digest, crowns, knees)
        let secs = get_clock() - t0
        if (wrote) {
            to_log(LOG_WARNING, "dasLLAMA: metal crowns raced for this box ({secs} s) -> {path}\n")
        } else {
            to_log(LOG_WARNING, "dasLLAMA: could not write {path} - the crowns hold for this process only\n")
            hold_crowns(crowns)
        }
        delete race
        return wrote
    } else {
        return false
    }
}

// once per process: an unwritable per-box file would otherwise race again on every apply
var private g_box_race_ran = false

//! The per-box runtime file a run that keeps no sidecar of its own reads: "" where this process keeps its manifest - a
//! fat exe (its own per-user sidecar), an explicit `DAS_TUNE_MANIFEST`, a standalone exe with its sidecar beside it, a
//! run on the reference or fallback kernel policy (the portable tier's arm, crownless by its own contract) - else the
//! file's path, raced and written first when none valid for these kernels exists.
[arch(at = "../ARCHITECTURE_MEASUREMENT_FAT_START.md#box-runtime-file")]
def public dasllama_box_runtime_file() : string {
    static_if (typeinfo builtin_module_exists(llvm)) {
        return "" if (tune_fat_built() || tune_manifest_explicit() || is_standalone_exe()
            || !tune_policy_keeps_crowns(tune_policy_env()))
        let path = dasllama_box_runtime_path()
        let digest = dasllama_kernel_sources_digest()
        return path if (dasllama_box_runtime_valid(path, digest))
        return "" if (g_box_race_ran)
        g_box_race_ran = true
        return dasllama_box_runtime_race(path, digest) ? path : ""
    } else {
        return ""
    }
}

[init]
def private register_box_runtime {
    set_box_runtime_hook(@@dasllama_box_runtime_file)
}
