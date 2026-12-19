options gen2

//! The JIT's and the tune framework's environment knobs, declared as
//! `[EnvConfig]` structs (daslib/clargs) — one field per variable,
//! the doc line on the declaration. `modules/dasLLVM/ENVIRONMENT.md`
//! is GENERATED from these
//! (`modules/dasLLVM/harness/gen_env_doc.das`) and
//! `modules/dasLLVM/tests/llvm_env_registry.das` fails on a read
//! without a declaration here.
//!
//! Both structs load ONCE at context init (`g_env_jit`, `g_env_tune`); `set_env_variable`
//! after startup is invisible to this process and arms CHILDREN only (the tuner's re-exec
//! model). In-process overrides go through the tune setters instead
//! (`set_tune_manifest_runtime_path`, `tune_set_verbosity`, `tune_set_noise_cv`,
//! `tune_set_noise_override`, `tune_set_history_dir`), which also arm the child environment.
//! Ambient variables the module lists but does not own stay live-read via `env_value_of`.

module jit_env shared public

require daslib/clargs
require daslib/env_registry public
require daslib/rtti
require daslib/fio

// ===== JIT =====

[EnvConfig(env_prefix = "DAS")]
struct public JitEnv {
    @clarg_doc = "Split-JIT LTO probe: partitions emit bitcode and the link runs lld LTO (pass /opt:lldlto=2 plus the CRT /LIBPATHs via --jit-linker-string). Dev instrument for measuring cross-module-inlining recovery; needs --jit-split-modules + --jit-obj-cache=0, announces itself, and folds into the cache keys so a probe artifact never serves a normal run."
    jit_probe_lto : bool = false

    @clarg_doc = "AOT objects (jit_emit_object) hold LLVM IR instead of machine code, for a host whose link runs LTO; the host linker must read the IR of this LLVM version."
    jit_aot_lto : bool = false

    @clarg_doc = "Split-JIT key forensics: log every (partition, mangled name, aot hash) the obj-cache chain folds. Diff two runs to locate WHERE a key diverged - distinguishes a changed hash from a changed fold order."
    jit_dump_hashes : bool = false

    @clarg_doc = "Comma-separated x64 CPU features to force on (e.g. avx2,f16c), bypassing detection; LLVM target-feature spellings. Also satisfies cpu_supports-based tune eligibility. Executing a forced instruction the host lacks is an illegal instruction, not a diagnostic."
    jit_x64_force_features : string = ""

    @clarg_doc = "The arm64 twin (e.g. dotprod,i8mm)."
    jit_arm64_force_features : string = ""

    // Target, tier gates, requires= and profile ladder read the class's
    // features, so the -exe runs class-wide. Env-only: the module cache
    // keys on DAS*; a flag would serve stamps minted for another class.
    @clarg_default_doc = "unset (the build targets the running box)"
    @clarg_doc = "Build for a CPU class (cpu_class) of the build's arch, not this box"
    jit_baseline : string = ""

    @clarg_path
    @clarg_default_doc = "unset (nothing is recorded)"
    @clarg_doc = "Record every cached JIT DLL this process loads or writes, and every split exe it links from cached objects, as an empty file <folder>.<key> in this directory. A cache sweep keeps what the directory names and deletes the rest."
    jit_manifest : string = ""
}

let public g_env_jit = env_config(type<JitEnv>)

[arch(at = "ARCHITECTURE.md#jit-manifest")]
def public jit_manifest_record(artifact, key : string) {
    //! records `artifact` under DAS_JIT_MANIFEST so a cache sweep
    //! keeps it; none for an empty `key`
    if (empty(key) || empty(g_env_jit.jit_manifest)) return
    mkdir_rec(g_env_jit.jit_manifest)
    let name = "{base_name(dir_name(artifact))}.{base_name(artifact)}"
    to_log(LOG_INFO, "JIT: DAS_JIT_MANIFEST records {name}\n")
    if (!fwrite(path_join(g_env_jit.jit_manifest, name), "")) {
        to_log(LOG_WARNING, "JIT: cannot record {name} in {g_env_jit.jit_manifest}\n")
    }
}

// ===== Kernel tuning =====

[EnvConfig(env_prefix = "DAS")]
struct public TuneEnv {
    @clarg_default_doc = "normal"
    @clarg_doc = "Compile-time tune mode: normal, tune, test, or fat (a standalone exe or library with one kernel clone per CPU class)."
    tune_mode : string = ""

    @clarg_path
    @clarg_default_doc = "<app>.tune.json beside the app"
    @clarg_doc = "The tune sidecar to read and write - how you tune when the application directory is read-only. Setting it also gates the tune policy off (a redirect means manual)."
    tune_manifest : string = ""

    @clarg_path
    @clarg_default_doc = "unset"
    @clarg_doc = "Build against this tune sidecar or class profile, whichever box minted it and whenever: its kernels stamp with no box or age check. For an artifact built for other hardware; set DAS_JIT_BASELINE to the class it was minted for."
    tune_force : string = ""

    @clarg_path
    @clarg_default_doc = "<home>/.tune-history/<box>/"
    @clarg_doc = "Where mint archives land. Every mint archives (failures kept, marked .FAILED.json); the history is never deleted."
    tune_history : string = ""

    @clarg_default_doc = "2"
    @clarg_doc = "The noise probe's note threshold in percent (a louder probe stamps the mint noisy; refusal sits at max(10, this)) - a calibration lever. Garbage or <= 0 reads as unset."
    tune_noise_cv : float = 0.0

    @clarg_doc = "Mint through the busy-box refusal (a probe cv past the hard ceiling). The sidecar is stamped noise overridden, so the escape always leaves a mark. Validation never refuses - a winner that does not hold is demoted per kernel."
    tune_noise_override : bool = false

    @clarg_default_doc = "normal"
    @clarg_doc = "What a tune shows: silent, normal, or verbose. Anything unrecognized reads as normal, so a typo never silences a tune."
    tune_verbosity : string = ""

    @clarg_default_doc = "declared by [tune_policy]"
    @clarg_doc = "Override the missing-scope policy: fallback, reference, warn, error, auto, or restart. The announce line says when the environment shaped the policy."
    tune_policy : string = ""

    @clarg_path
    @clarg_doc = "A supervisor's stop channel: while the named file exists, tune_interrupt_requested() is true and tuners abort at the next kernel-family boundary without minting. The watchdog sets it and owns the file's lifetime; the measurement in flight always completes."
    tune_control : string = ""

    @clarg_default_doc = "unset (every family races)"
    @clarg_doc = "Comma-separated re-mint filter: a tuner races only kernel families whose name contains one of these tokens, and every skipped family's sidecar entry survives the upsert. Set by --tune-only on the application; the tuner children inherit it."
    tune_only : string = ""

    @clarg_default_doc = "unset (every class this box is in)"
    @clarg_doc = "Runtime pin for a fat exe (DAS_TUNE_MODE=fat): the one CPU class whose kernel clones run, in place of every class cpuid says this box is in. A class the box is not in refuses to start. The A/B lever for the clones an exe carries."
    tune_fat_class : string = ""

    @clarg_default_doc = "0"
    @clarg_doc = "Relaunch depth, armed by the auto policy's re-exec for its child. A relaunched process that still reads a scope as untuned neither tunes nor relaunches again - it reports that the tune did not converge and runs the stamps it has - so a tune that cannot converge costs one restart instead of stacking processes until the box runs out of memory."
    tune_relaunch : int = 0
}

let public g_env_tune = env_config(type<TuneEnv>)

// ===== the generated documentation (ENVIRONMENT.md) =====

// Variables dasLLVM reads but does not own - documented so the coverage scan knows them.
def private ambient_rows() : array<EnvDocRow> {
    return <- [
        EnvDocRow(name = "PATH", kind = "path list", dflt = "unset",
            doc = "Executable and Windows runtime DLL search path; standalone tests prepend the producing SDK's binary directory for their children."),
        EnvDocRow(name = "HOME", kind = "path", dflt = "unset",
            doc = "The tune-history home (USERPROFILE on Windows when unset)."),
        EnvDocRow(name = "USERPROFILE", kind = "path", dflt = "unset",
            doc = "Windows fallback for the tune-history home."),
        EnvDocRow(name = "PROCESSOR_IDENTIFIER", kind = "text", dflt = "unset",
            doc = "Half of the Windows tune box identity (measurements are a property of the box AND its OS)."),
        EnvDocRow(name = "OS", kind = "text", dflt = "unset",
            doc = "The other half of the Windows tune box identity."),
        EnvDocRow(name = "ASAN_OPTIONS", kind = "text", dflt = "unset",
            doc = "The asan runtime's options; the sanitizer tests add exitcode for the children they start, so a stop reads off the exit code."),
        EnvDocRow(name = "UBSAN_OPTIONS", kind = "text", dflt = "unset",
            doc = "The ubsan runtime's options; the sanitizer tests add exitcode for the children they start, as for ASAN_OPTIONS."),
        EnvDocRow(name = "DAS_LOG_LEVEL", kind = "text", dflt = "warning",
            doc = "The runtime's log floor; the tests that read a child's IR dump or its LLVM JIT lines set info for the child, so those print.")
    ]
}

//! Renders every declared knob as the `ENVIRONMENT.md` body. `modules/dasLLVM/ENVIRONMENT.md`
//! is this output verbatim - `harness/gen_env_doc.das` writes it and
//! `tests/llvm_env_registry.das` fails when the checked-in file drifts from it.
def public env_markdown() : string {
    return build_string() $(var w) {
        w |> write("# dasLLVM environment variables\n\n")
        w |> write("GENERATED from the `[EnvConfig]` declarations in `daslib/jit_env.das` - " +
            "do not edit by\n")
        w |> write("hand. It is regenerated in the daslang source tree (`modules/dasLLVM/harness/\n")
        w |> write("gen_env_doc.das`; `modules/dasLLVM/tests/llvm_env_registry.das` fails on drift and on any\n")
        w |> write("variable read in the module without a declaration).\n\n")
        write_env_doc_semantics(w)
        write_env_section(w, "JIT",
            "Loaded once at context init into `g_env_jit`. The force-features pair exists to reproduce another box's codegen locally or check that a feature-gated kernel is the one being measured; both override `cpu_supports`, which `requires=` on a `[tune_perm]` and `suffix:requires` fallback entries match against.")
        write_env_info_rows(w, get_env_config_info(type<JitEnv>))
        write_env_section(w, "Kernel tuning",
            "Loaded once at context init into `g_env_tune`; tuner children inherit the environment at spawn, and in-process overrides go through the tune setters (`set_tune_manifest_runtime_path`, `tune_set_verbosity`, `tune_set_noise_cv`, `tune_set_noise_override`, `tune_set_history_dir`), which arm the child environment too. The framework itself is documented in `skills/tune.md`.")
        write_env_info_rows(w, get_env_config_info(type<TuneEnv>))
        write_env_section(w, "Ambient variables dasLLVM reads but does not own",
            "Read live at the point of use (`env_value_of`), not loaded at context init.")
        var extras <- ambient_rows()
        for (e in extras) {
            write_env_row(w, e)
        }
        delete extras
    }
}

//! Every declared name, in documentation order - the coverage test consumes this.
def public registered_env_names() : array<string> {
    var out : array<string>
    out |> reserve(16)
    push_info_names(out, get_env_config_info(type<JitEnv>))
    push_info_names(out, get_env_config_info(type<TuneEnv>))
    var extras <- ambient_rows()
    for (e in extras) {
        out |> push(e.name)
    }
    delete extras
    return <- out
}
