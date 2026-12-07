options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options indenting = 4
options _dasllama_internal = true

// Shared foundation for the dasLLAMA profiling suite: the ASR catalog (the text model table lives
// in model_specs.das, re-exported here), the small/large tier gate, the per-box platform block, and
// the baseline-TSV I/O that the reference establisher writes and the das-side generator reads. The suite is deliberately self-contained (it does not cross-require the
// tests/ tier helper) so it lives entirely under modules/dasLLAMA/performance/.

module profile_common shared public

require dasllama/dasllama_lint public
require daslib/fio public
require dasllama/dasllama_env  // the g_env_* knob globals ([EnvConfig] declarations; ENVIRONMENT.md is generated from them)
require strings public
require math
require daslib/strings_boost public
require daslib/logger public              // structured, ISO-8601-timestamped ndjson event log
require daslib/json public                // JV(...) for logger field payloads
require daslib/json_boost                 // ?[] / ?? navigation — the sidecar provenance reader
require dasllama/dasllama_common public   // QuantMode
require dasllama/dasllama_exchange_schema // the board policy the recorder, the site projection and the ladder share
require dasllama/dasllama_math            // active_kernel_backend — the exec_fmt layout receipt
require dasllama/dasllama_bench           // bench_row — the batched reference row's fold over its runs
require daslib/strings_convert            // try_to_float — the batched reference exe's table cells
require [tune_framework]                  // nolint:STYLE030,LINT019 — tune_status, the stamp provenance; empty without the framework
require model_specs public                // the model-set table + its llm/official views
require ../harness/tts_corpus.das public   // tts_corpus_path / tts_corpus_head - the TTS cells' sentences
require ../harness/_corpus.das public     // load_corpus - the prompt corpus reader the served instrument shares
require ../../../utils/common/verified_download.das   // file_sha256, write_sha_sidecar: the .sha sidecar the downloads write
require box_ident public                  // derive_box_name, box_ram_gb, wmi_*, run_capture_argv — the box tag and the engine-free box probes, re-exported to the rigs

// ===== Box + model roots =====

//! Shared log name for the whole profiling suite: one timestamped ndjson file per box
//! ({das_root}/logs/dasllama_profile_<box>.log), appended across all four tools (LLM/ASR ×
//! establisher/generator). `tail`/`type` it for live, per-model, wall-clock-stamped progress — the
//! logger fflushes every record, so there is no stdout-buffering blind spot.
def public prof_log_name() : string => "dasllama_profile_{box_name()}"

// Machine-local model root; override with DASLLAMA_MODELS_DIR (the x64/handoff boxes).
def models_dir() : string =>
    models_dir_resolved()  // ONE resolution, in dasllama_env — the tuner's confirm ladder shares it

// Short box tag baked into the JSON/TSV filenames (profile_llm_<box>.json). DASLLAMA_BOX
// overrides; otherwise DERIVED FROM HARDWARE (box_ident) — a defaulted tag silently serves
// another box's crowns and poisons its store.
def box_name() : string => derive_box_name(g_env_prof.box)

//! this box's shared tune manifest (`box_tune_manifest`)
def public rig_tune_manifest() : string => box_tune_manifest(g_env_prof.box)

//! Profiling lane/thread count: min(16, physical performance cores), same count both engines,
//! pinned — one rule for every box (M1 Max 8, M4 Pro 10, M3 Air 4, big x86 16). Fixed by policy:
//! no per-engine detection, no thread matrix (METHODOLOGY.md carries the why). Override with
//! DASLLAMA_THREADS.
def profile_threads() : int {
    if (is_some(g_env_prof.threads)) {
        return max(unwrap(g_env_prof.threads), 1)
    }
    // Intel hybrid (12th-gen+/Core Ultra) tripwire: the rig pins against the slow cores on
    // Apple but has NO E-core avoidance on x86 yet — measuring through E-cores would publish
    // garbage that looks plausible. Fail loudly until P/E pinning is implemented.
    let cpu = platform_cpu()
    if (find(cpu, "Intel") >= 0 && (find(cpu, "th Gen") >= 0 || find(cpu, "Core(TM) Ultra") >= 0)) {
        panic("profile_threads: Intel hybrid CPU detected ({cpu}) - P/E pinning is not implemented; set DASLLAMA_THREADS + affinity manually or implement the P-core mask first")
    }
    let phys = physical_perf_cores()
    return phys > 0 ? min(16, phys) : 16
}

//! True when profiling lanes get explicit scheduling treatment. Windows/x64: pin to distinct
//! physical cores (OS placement is a lottery — SMT pairs measured pp512 bimodal on the 3990X).
//! darwin: jobque mode 2 maps to QoS classification — unclassified workers demote under ambient
//! load (big-model decode measured -5% tg). The llama-bench CPU mask stays Windows-only: lcpp_mask_on.
def affinity_on() : bool => is_windows() || get_platform_name() == "darwin"

//! True when llama-bench gets explicit CPU-mask arguments — Windows only; macOS llama-bench has
//! no thread-affinity support, and the das-side darwin treatment (QoS) has no llama-bench counterpart.
def lcpp_mask_on() : bool => is_windows()

//! llama-bench affinity arguments — an empty array when lcpp_mask_on() is false: the first
//! `threads` physical cores as a logical-CPU mask — SMT siblings are adjacent on Windows, so even
//! bits (16 -> 0x55555555) — plus --cpu-strict so the pins hold. The das-side mirror is jobque affinity.
def lcpp_affinity_argv(threads : int) : array<string> {
    var args : array<string>
    if (lcpp_mask_on()) {
        var mask = 0ul
        for (i in range(min(threads, 32))) {
            mask |= 1ul << uint64(2 * i)
        }
        args <- ["--cpu-mask", "0x{mask:x}", "--cpu-strict", "1"]
    }
    return <- args
}

// Models at or above this are large-tier (deferred unless --tier large|all). 6 GiB splits the
// ~5GB-and-under carriers (incl. gemma-4-E2B at 4.63GB) from the 7GB+ heavies.
let LARGE_TIER_BYTES = 6ul * 1024ul * 1024ul * 1024ul


//! Tier selector matching the --tier flag.
enum Tier {
    small
    large
    all
}

def parse_tier(s : string) : Tier {
    if (s == "large") {
        return Tier.large
    }
    if (s == "all") {
        return Tier.all
    }
    return Tier.small
}

//! The cell sets one `-w` workload string selects; `known` false = an unknown workload (every set false).
struct WorkloadScope {
    known : bool
    llm : bool
    asr : bool
    image : bool
    tts : bool
}

//! The record rig's `-w` workload scope, shared by the publishing sweep and the oracle: which
//! of the text (`llm`), audio (`asr`), image-chat (`image`) and synthesis (`tts`) cell sets a
//! workload string selects. Image cells ride the llm sweep, so `llm`/`all` imply them and
//! `image` narrows to just them.
def workload_scope(w : string) : WorkloadScope {
    var s = WorkloadScope(llm = w == "llm" || w == "all", asr = w == "asr" || w == "all", tts = w == "tts" || w == "all")
    s.image = s.llm || w == "image"
    s.known = s.llm || s.asr || s.image || s.tts
    return s
}

//! The rig leg that produced a stored das row, from its `(backend, flavor)` stamp:
//! `"metal"` | `""` (the plain cpu leg — neon) | `"accel"` (amx). False = no rig leg
//! produces that stamp (a foreign backend, a stale flavor) — the oracle skips such a row
//! loudly instead of racing it on the wrong leg.
def stored_row_leg(backend, flavor : string; var leg : string&) : bool {
    leg = ""
    if (backend == "metal" && flavor == "tuned") {
        leg = "metal"
        return true
    }
    if (backend == "cpu" && flavor == "tuned") {
        return true
    }
    if (backend == "cpu" && flavor == "accel") {
        leg = "accel"
        return true
    }
    return false
}

// Full path to a catalog entry's GGUF.
def model_path(m : ModelSpec) : string => "{models_dir()}{m.file}"

//! The scoreboard spelling of a quant mode (the JSON `quant` cell).
def quant_str(q : QuantMode) : string => q == QuantMode.q8 ? "q8" : "fp32"

//! The scoreboard quant cell for a catalog entry: its explicit label when set (the kq-native
//! Q4_K_M carriers load under QuantMode.q8), else the plain quant-mode spelling.
def model_quant_str(m : ModelSpec) : string =>
    empty(m.quant_label) ? quant_str(m.quant) : m.quant_label

//! Active (per-token) parameter count in billions, derived from `t`'s Config geometry: the full
//! embedding (also the tied classifier) + attention + FFN, counting only the `n_expert_used` routed
//! experts for MoE. Dense models get ~total; MoE gets the compute-relevant active size. Norms/biases
//! (negligible) and the per-layer PLE embedding table (an embedding lookup, not a matmul) are omitted.
def active_params_b(t : Model) : double {
    let c = t.config
    var p = c.vocab_size * c.dim   // token embedding (also the tied classifier when shared_weights)
    for (l in range64(c.n_layers)) {
        let qd = layer_qd(c, l)
        let kvd = layer_kv_dim(c, l)
        p += c.dim * qd + c.dim * kvd + qd * c.dim   // wq, wk, wo
        if (t.wv_offs[l] >= 0l) {
            p += c.dim * kvd                         // wv (absent on gemma-4 V-from-K layers)
        }
        if (c.moe) {
            p += c.dim * c.n_expert                        // router
            p += c.n_expert_used * 3l * c.dim * c.n_ff_exp // ACTIVE routed experts only
            if (c.n_ff_shexp > 0l) {
                p += 3l * c.dim * c.n_ff_shexp             // shared expert
            }
        } else {
            p += 3l * c.dim * layer_hidden(t, l)           // dense gate / up / down
        }
    }
    if (!c.shared_weights) {
        p += c.dim * c.vocab_size                          // untied classifier
    }
    return double(p) / 1.0e9lf
}

def private exec_fmt_add(var seen : table<string>; a : array<KqFmt>) {
    if (empty(a)) {
        seen |> insert("q8")
        return
    }
    for (f in a) {
        seen |> insert("{f}")
    }
}

//! What this loaded das Model EXECUTES — per-site weight formats, activation/scale treatment,
//! and the weight layout — the bench record's apples-to-apples receipt (`BenchRun.exec_fmt`).
//! A kq entry (k4/k5/k6/q40/q51) means the DISK format runs natively; q8 planes on a K-quant file
//! are tensors the file itself ships as Q8_0 (norms/embeddings ride fblob, not listed).
def model_exec_fmt(t : Model) : string {
    if (t.quant != QuantMode.q8) {
        return quant_str(t.quant)
    }
    var seen : table<string>
    exec_fmt_add(seen, t.wq_fmt)
    exec_fmt_add(seen, t.wk_fmt)
    exec_fmt_add(seen, t.wv_fmt)
    exec_fmt_add(seen, t.wo_fmt)
    exec_fmt_add(seen, t.w1_fmt)
    exec_fmt_add(seen, t.w2_fmt)
    exec_fmt_add(seen, t.w3_fmt)
    if (t.experts_mx4) {
        seen |> insert("mxfp4")
    } elif (t.config.moe) {
        exec_fmt_add(seen, t.we1_fmt)
        exec_fmt_add(seen, t.we2_fmt)
        exec_fmt_add(seen, t.we3_fmt)
    }
    // deltanet hybrids carry their own projection tags (kq-native since IMAGE_VERSION 5) — walk
    // the recurrent rows only (others hold resize defaults) or the receipt hides dn plane
    // formats (27B: k5 ssm_out ran unlisted). Empty arrays = not a deltanet model, add nothing.
    if (!empty(t.dnqkv_fmt) || !empty(t.dngate_fmt) || !empty(t.dnout_fmt)) {
        for (l in range64(t.config.n_layers)) {
            if (layer_is_recurrent(t.config, l)) {
                if (!empty(t.dnqkv_fmt)) { seen |> insert("{t.dnqkv_fmt[l]}") }
                if (!empty(t.dngate_fmt)) { seen |> insert("{t.dngate_fmt[l]}") }
                if (!empty(t.dnout_fmt)) { seen |> insert("{t.dnout_fmt[l]}") }
            }
        }
    }
    seen |> insert("{t.config.shared_weights ? t.emb_fmt : t.wcls_fmt}")
    var names <- [for (k in keys(seen)); k]
    sort(names)
    let weights = join(names, "/")
    let scales = t.wscale_f16 ? "f16 scales" : "f32 scales"
    var layout = "planar {active_kernel_backend()}"
    if (t.metal_blob) {
        layout = "metal blob"
    } elif (t.kq_repacked || t.mx4_repacked) {
        layout = "planar {active_kernel_backend()} (repacked)"
    }
    return "weights {weights} native; q8 activations; {scales}; {layout}"
}

//! The reference sibling's execution receipt, derived from the build flavor: every gguf tensor
//! runs in its disk format; the cpu backend additionally layout-repacks supported types at load
//! (GGML_CPU_REPACK is ON in both pinned ref flavors).
def lcpp_exec_fmt(backend : string) : string =>
    backend == "cpu" ? "native gguf formats; cpu runtime layout repack" : "native gguf formats"

//! True when `m` is present on disk AND in the requested tier. `sz` receives the file size (0 if absent).
def model_selected(m : ModelSpec; tier : Tier; var sz : uint64&) : bool {
    let st = stat(model_path(m))
    sz = st.is_valid ? st.size : 0ul
    if (!st.is_valid) {
        return false
    }
    let is_large = st.size >= LARGE_TIER_BYTES
    if (tier == Tier.all) {
        return true
    }
    return tier == Tier.large ? is_large : !is_large
}

// ===== Platform block =====

//! The per-box platform header stored at the top of every profile JSON.
struct PlatformInfo {
    cpu : string
    os : string
    threads : int
    daslang : string
    llama_cpp : string
    date : string
    box_profile : string
    parsec_off : bool
    // core-pinning provenance ("das jobque mode 1; llama-bench --cpu-mask 0x55555555 --cpu-strict 1");
    // absent = unpinned (the m1 rig)
    @optional affinity : string
    // gen-kernel stamp provenance ("fname=suffix (manifest|fallback|reference)") — an untuned
    // box publishing fallback-tier numbers must be visible in the profile itself
    @optional tune : string
}

//! Run a child STREAMING: every line it emits (stdout+stderr, merged by popen_argv) prints to OUR
//! stdout the moment it arrives — the visibility contract: stdout alone tells how far the process
//! is and what it does, at every stage, without waiting for the child to exit. A rolling tail is
//! retained for failure reporting. Returns the exit code.
def run_and_stream(args : array<string>; var tail_out : string&; keep_tail : int = 4096) : int {
    var acc = ""
    let rc = unsafe(popen_argv(args, 0.0, $(f) {
        if (f == null) {
            to_log(LOG_ERROR, "dasLLAMA bench: could not spawn {args[0]} (no child, no output)\n")
            return
        }
        while (true) {
            let line = fgets(f)
            if (empty(line)) {   // fgets keeps the newline, so "" only at EOF
                break
            }
            print(line)
            acc = "{acc}{line}"
            // rolling tail: acc is a fresh string on every line and never exceeds 2 * keep_tail,
            // so the trim below runs once per keep_tail bytes of child output
            if (length(acc) > keep_tail * 2) {
                acc = slice(acc, length(acc) - keep_tail)   // nolint:PERF031 - bounded source, one slice per trim
            }
        }
    }))
    tail_out = length(acc) > keep_tail ? slice(acc, length(acc) - keep_tail) : acc
    return rc
}

// a `~` a shell expands stands outside the quotes: the home is spelled first, the rest is
// quoted when it must be, and the receipt still runs on any box - on either separator
def private tilde_outside_quotes(a : string; needs_quotes : bool) : string {
    let t = tilde_home(a)
    if (t |> starts_with("~/") || t |> starts_with("~\\")) {
        let home = slice(t, 0, 2)
        let rest = slice(t, 2)
        return needs_quotes ? "{home}\"{rest}\"" : t
    }
    return needs_quotes ? "\"{t}\"" : t
}

//! The display form of an argv for receipts — one line, elements with spaces quoted, every
//! home directory spelled `~` outside the quotes.
[arch(at="../ARCHITECTURE_MEASUREMENT.md#one-benchmark-rig")]
def argv_line(args : array<string>) : string {
    return build_string() $(w) {
        var first = true
        for (a in args) {
            if (!first) {
                w |> write(" ")
            }
            first = false
            w |> write(tilde_outside_quotes(a, find(a, " ") >= 0))
        }
    }
}

// Run `cmd`, return its trimmed stdout (first line only when `first_line`). fread reads a
// pipe to EOF (the fio fallback for non-regular files), so the whole stream arrives.
def run_capture(cmd : string; first_line : bool) : string {
    var out = ""
    unsafe(popen(cmd) $(f) {
        if (f != null) {   // popen can hand a null handle on spawn failure (bad binary path)
            out = fread(f)
        }
    })
    out = strip(out)
    if (first_line) {
        let nl = find(out, "\n")
        if (nl >= 0) {
            out = slice(out, 0, nl)
        }
    }
    return out
}

// The running daslang's version, via the box's binary (DASLANG_BIN, default bin/daslang from the
// repo-root cwd these tools run in). Takes the last token of the first --version line ("0.6.3").
def das_version() : string {
    let bin = g_env_prof.daslang_bin
    var out = ""
    if (run_and_capture([bin, "--version"], out) != 0) {
        return "unknown"
    }
    var line = strip(out)
    let nl = find(line, "\n")
    if (nl >= 0) {
        line = slice(line, 0, nl)
    }
    let toks <- split(line, " ")
    return empty(toks) ? "unknown" : toks[length(toks) - 1]
}

// True on a Windows box (cmd sets OS=Windows_NT). macOS/Linux leave it empty.
def private is_windows() : bool => g_env_prof.win_os == "Windows_NT"

// The CPU brand string: env override (DASLLAMA_CPU) → the box tag's own probe.
def private platform_cpu() : string {
    let ov = g_env_prof.cpu
    return empty(ov) ? probe_cpu_brand() : ov
}

// The OS string: env override (DASLLAMA_OS) → OS-native probe (`ver` / sw_vers / os-release+kernel).
def private platform_os() : string {
    let ov = g_env_prof.os_name
    if (!empty(ov)) {
        return ov
    }
    if (is_windows()) {
        return run_capture("ver", true)
    }
    if (is_macos()) {
        return strip("{run_capture("sw_vers -productName", true)} {run_capture("sw_vers -productVersion", true)}")
    }
    // linux: PRETTY_NAME from os-release + kernel, e.g. `Debian GNU/Linux 12 (bookworm) 6.1.0-49-amd64`
    return strip("{run_capture(". /etc/os-release && echo $PRETTY_NAME", true)} {run_capture("uname -r", true)}")
}

//! generic on purpose: the row type lives in the framework, and this file compiles without it
def private tune_row_str(r) : string {
    let sfx = empty(r.suffix) ? "reference" : r.suffix
    return "{r.fname}={sfx} ({r.source})"
}

//! One-line gen-kernel stamp provenance — "" (omitted from JSON) when the driver declares no
//! `[tune_policy]` (tune_status is empty then).
def tune_summary() : string {
    static_if (typeinfo module_exists(llvm_tune)) {
        var st <- tune_status()
        var parts <- [for (r in st); tune_row_str(r)]
        let s = join(parts, "; ")
        delete parts
        delete st
        return s
    } else {
        return ""
    }
}

//! The bench cells' provenance gate: REFUSE to measure on fallback kernel winners. A
//! stale/absent sidecar silently downgrades every ``[tune]`` kernel with only [I]-level
//! warnings — the m4 pilot shipped a full board that way. Four worlds, because
//! ``tune_status()`` populates in two of them:
//! * **fat exe** (``daspkg release --fat``): the kernels are the class profiles' clones and the
//!   status rows name each clone's class and source - the gate passes when every clone this
//!   box runs came from a profile; a fat run is never a box mint, so it is no board row.
//! * **standalone exe** (the board rig): winners are BAKED at build time, so the status table
//!   is empty by design — provenance is the sidecar the release shipped beside the binary.
//! * **``DAS_TUNE_MANIFEST`` pinned**: stamps apply, status stays empty (framework gap,
//!   ledgered) — gate on the FILE: present, newer than the binary, carrying kernels.
//! * **plain script**: the policy rail ran, so every row must stamp a manifest winner.
//! A build without the framework (no dasLLVM, the portable tier) has no winners at all - every
//! kernel is its reference body - and the gate refuses by name.
//! ``DASLLAMA_ALLOW_UNTUNED=1`` is the dev-run escape in every world (it also suppresses the
//! auto-mint at ``[init]`` — see ``dasllama_math_gen_register`` — so the gate is reached at all).
var private g_tune_gate_bypassed = false

//! True once `tune_gate` let a cell through on `DASLLAMA_ALLOW_UNTUNED=1` - the flavor stamp
//! carries it so no such number reads as a tuned one.
def tune_gate_bypassed() : bool => g_tune_gate_bypassed

def tune_gate() : bool {
    static_if (typeinfo module_exists(llvm_tune)) {
        return tune_gate_verdict(tune_gate_why(0))
    } else {
        return tune_gate_verdict("this build carries no tune framework (dasLLVM absent) - every kernel runs its reference body")
    }
}

def private tune_gate_verdict(why : string) : bool {
    if (empty(why)) {
        return true
    }
    if (g_env_bench.allow_untuned) {
        g_tune_gate_bypassed = true
        to_log(LOG_WARNING, "tune gate: {why} - measuring anyway (DASLLAMA_ALLOW_UNTUNED=1, numbers are NOT publishable)\n")
        return true
    }
    to_log(LOG_ERROR, "tune gate: {why}. Mint with: DAS_TUNE_MODE=tune bin/daslang -jit modules/dasLLAMA/harness/dasllama_tuner.das -dasroot <repo>; DASLLAMA_ALLOW_UNTUNED=1 overrides for dev runs\n")
    return false
}

//! The four-world refusal text, "" when the cell may measure. Generic on purpose (the unused
//! parameter is what keeps it one): it names framework functions, so its body must instantiate
//! only from `tune_gate`'s framework arm - a plain function would compile in every build.
def private tune_gate_why(_) : string {
    var why = ""
    let mpath = g_env_core.tune_manifest
    if (is_standalone_exe() && tune_fat_built()) {
        why = fat_gate_why(0)
    } elif (is_standalone_exe()) {
        // the release ships <exe>.tune.json from the same mint that baked the winners in
        let sc = tune_manifest_path()
        if (!stat(sc).is_valid) {
            why = "no sidecar beside the exe ({sc}) - the release did not ship its mint"
        } elif (find(fread(sc), "\"kernels\"") < 0) {
            why = "the exe's sidecar ({sc}) carries no kernels section - not a minted manifest"
        }
    } elif (!empty(mpath)) {
        var mst, bst : FStat
        let args <- get_command_line_arguments()
        if (!stat(mpath, mst)) {
            why = "DAS_TUNE_MANIFEST='{mpath}' does not exist - every kernel runs its fallback"
        } elif (stat(args[0], bst) && bst.mtime > mst.mtime) {
            why = "DAS_TUNE_MANIFEST='{mpath}' is OLDER than the binary ({args[0]}) - the staleness rule drops every kernel to its fallback (the runtime knobs still apply)"
        } elif (find(fread(mpath), "\"kernels\"") < 0) {
            why = "DAS_TUNE_MANIFEST='{mpath}' carries no kernels section - not a minted manifest"
        }
    } else {
        // per-script sidecar world: tune_status populates — require all-manifest stamps
        var st <- tune_status()
        var total = 0
        var bad = 0
        var sample = ""
        for (r in st) {
            total++
            if (r.source != "manifest") {
                bad++
                if (empty(sample)) {
                    sample = tune_row_str(r)
                }
            }
        }
        delete st
        if (total == 0) {
            why = "tune_status is EMPTY - the cell cannot prove its kernel provenance"
        } elif (bad > 0) {
            why = "{bad}/{total} kernels stamp non-manifest winners (first: {sample}) - the sidecar is stale or absent; a class-profile stamp covers the kernels but is not this box's mint"
        }
    }
    return why
}

// the fat exe's world: of each kernel's clones, the one this box runs is the most capable class
// of the mask, and it must have come from a profile. Generic for the same reason as tune_gate_why.
def private fat_gate_why(_) : string {
    var st <- tune_status()
    var bestBit : table<string; int>
    var bestSrc : table<string; string>
    for (r in st) {
        continue if (r.klass == CpuClass.none)
        let bit = tune_fat_class_bit(r.klass)
        continue if ((tune_fat_mask() & bit) == 0)
        let cur = (bestBit |> key_exists(r.fname)) ? bestBit[r.fname] : 2147483647
        if (bit < cur) {
            bestBit[r.fname] = bit
            bestSrc[r.fname] = "{r.source}:{cpu_class_name(r.klass)}"
        }
    }
    delete st
    var bad = 0
    var sample = ""
    for (fname, src in keys(bestSrc), values(bestSrc)) {
        if (!(src |> starts_with("profile:"))) {
            bad++
            if (empty(sample)) {
                sample = "{fname}={src}"
            }
        }
    }
    if (empty(bestSrc)) {
        return "fat exe: tune_status carries no clone rows - the exe cannot name its kernels"
    }
    if (bad > 0) {
        return "fat exe: {bad}/{length(bestSrc)} kernels run a clone that came from no profile (first: {sample}) - ship a profile for that class"
    }
    return ""
}

//! True when a das run cannot name the winners it measured under — an empty ``tune`` or
//! ``tune_sha`` stamp. The store-time gate reads this: the M4 board stored 7 such rows under a
//! mis-shipped stale sidecar (the file-level gate passed — the sidecar WAS a valid old mint;
//! the staleness drop to fallback happened later, leaving stamps empty and nothing checking).
def das_run_unstamped(r : BenchRun) : bool =>
    r.engine == "das" && (empty(r.tune) || empty(r.tune_sha))

// Gather the platform block. `llama_cpp` (the reference commit) and `date` are passed in — the caller
// reads them from the freshly-run baseline / the environment so they stay honest per run. CPU/OS come
// from OS-native probes with DASLLAMA_CPU / DASLLAMA_OS env overrides for boxes without a clean probe.
def gather_platform(threads : int; llama_cpp, date, box_profile : string; parsec_off : bool) : PlatformInfo {
    let cpu = platform_cpu()
    let os = platform_os()
    let das_ver = das_version()
    return PlatformInfo(
        cpu = empty(cpu) ? "unknown" : cpu,
        os = empty(os) ? "unknown" : os,
        threads = threads,
        daslang = empty(das_ver) ? "unknown" : das_ver,
        llama_cpp = llama_cpp,
        date = date,
        box_profile = box_profile,
        parsec_off = parsec_off,
        tune = tune_summary())
}

// ===== Hardware block (public bench records — schema in modules/dasLLAMA/METHODOLOGY.md) =====

//! Auto-gathered hardware identity for a public bench record. Always probed, never typed by the
//! submitter — community records depend on this block being trustworthy. Probes are best-effort
//! per OS; a field the box cannot answer is omitted (`@optional`). Env overrides for boxes with
//! no clean probe: DASLLAMA_CPU, DASLLAMA_OS, DASLLAMA_GPU_NAME, DASLLAMA_RAM_GB.
struct HardwareInfo {
    cpu : string
    arch : string
    os : string
    @optional perf_cores : int    // performance cores (Apple asymmetric SoCs); 0 elsewhere
    @optional total_cores : int   // physical on macOS, logical on Windows/Linux (best-effort)
    @optional ram_gb : int
    @optional gpu : string
    @optional model_id : string   // machine model (mac: hw.model e.g. "MacBookPro18,2")
    @optional ram_config : string // module layout ("4×32 GB DDR4-3200") — bandwidth identity on PC
    @optional power_plan : string // Windows active power scheme — throttling identity
    @optional smt : string        // "on" | "off" when determinable; "" elsewhere
    @optional remote_desktop : string  // measurement-time probe: "parsec" when parsecd ran,
                                       // "off" = probed clean, "" = never probed (legacy row)
}

// The remote-desktop probe: parsecd's GPU encoder moved Metal cell times 1.7x between runs
// (tune-hardening measurements) — "Parsec off" is a standing bench rule, so the row records
// whether it actually was. Process-list probe; "off" is a probed verdict, "" means unprobed.
def private platform_remote_desktop() : string {
    // macOS ships its OWN daemon named parsecd (CoreParsec.framework, a Spotlight helper) —
    // only the Parsec app's daemon counts
    return process_listed("parsecd", "CoreParsec.framework") ? "parsec" : "off"
}

//! True when `listing` - one executable a line, a bare name or a path - names `name`; a line that contains `except_path` does not count.
def executable_in(listing : string; name : string; except_path : string) : bool {
    for (exe in split(listing, "\n")) {
        continue if (!empty(except_path) && find(exe, except_path) >= 0)
        return true if (base_name(strip(exe)) == name)
    }
    return false
}

//! True when a process whose executable is named `name` runs. Reads executable names, never command lines - the probe's own command line carries `name`.
def process_listed(name : string; except_path : string = "") : bool {
    if (is_windows()) {
        let out = run_capture("tasklist /FI \"IMAGENAME eq {name}.exe\" 2>nul", false)
        return find(out, name) >= 0
    }
    return executable_in(run_capture("ps -e -o comm= 2>/dev/null", false), name, except_path)
}

def private is_macos() : bool => !is_windows() && run_capture("uname -s", true) == "Darwin"

def private platform_arch() : string {
    if (is_windows()) {
        return g_env_prof.win_arch
    }
    return run_capture("uname -m", true)
}

def private platform_ram_gb() : int {
    if (is_some(g_env_prof.ram_gb)) {
        return unwrap(g_env_prof.ram_gb)
    }
    return box_ram_gb()
}

// display-adapter names that belong to a virtual/remote stack (Parsec, RDP, Hyper-V, VMware,
// Citrix, the driverless fallback), not the physical GPU; matched case-insensitively
def private is_virtual_gpu(name : string) : bool {
    let low = to_lower(name)
    for (marker in fixed_array("virtual", "remote display", "basic display", "hyper-v", "vmware", "citrix")) {
        if (find(low, marker) >= 0) {
            return true
        }
    }
    return false
}

// first non-virtual adapter, else the first at all — remote-desktop stacks enumerate their
// virtual display ahead of the physical GPU
def private pick_gpu_name(names : array<string>) : string {
    for (name in names) {
        if (!is_virtual_gpu(name)) {
            return name
        }
    }
    return empty(names) ? "" : names[0]
}

def private platform_gpu() : string {
    let ov = g_env_prof.gpu_name
    if (!empty(ov)) {
        return ov
    }
    if (is_windows()) {
        return pick_gpu_name(wmi_prop("Win32_VideoController", "Name"))
    }
    if (is_macos()) {
        let raw = run_capture("system_profiler SPDisplaysDataType", false)
        let chip = line_value(raw, "Chipset Model")
        let cores = line_value(raw, "Total Number of Cores")
        if (empty(chip)) {
            return ""
        }
        return empty(cores) ? chip : "{chip} ({cores}-core)"
    }
    // nvidia-smi names the card a container's lspci cannot see; lspci matches on its class column,
    // since a bare "vga" also hits "Non-VGA unclassified device" (a chipset bridge)
    let nv = run_capture("nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null", true)
    if (!empty(nv)) {
        return nv
    }
    var inscope names : array<string>
    let raw = run_capture("lspci 2>/dev/null", false)
    for (ln in split(raw, "\n")) {
        for (cls in fixed_array("VGA compatible controller: ", "3D controller: ", "Display controller: ")) {
            let i = find(ln, cls)
            if (i >= 0) {
                names |> push(strip(slice(ln, i + length(cls))))
            }
        }
    }
    return pick_gpu_name(names)
}

def private platform_cores() : tuple<perf : int; total : int> {
    if (is_windows()) {
        return (perf = 0, total = g_env_prof.win_ncpu)
    }
    if (is_macos()) {
        return (
            perf = to_int(run_capture("sysctl -n hw.perflevel0.physicalcpu", true)),
            total = to_int(run_capture("sysctl -n hw.physicalcpu", true)))
    }
    return (perf = 0, total = to_int(run_capture("nproc", true)))
}

//! Physical core count — the thread-policy input ([[profile_threads]]); 0 when the box can't answer (policy then falls back to its cap)
def physical_perf_cores() : int {
    if (is_windows()) {
        var cores = 0
        for (n in wmi_prop("Win32_Processor", "NumberOfCores")) {   // physical cores per socket, summed: the logical count would double-count SMT
            cores += to_int(n)
        }
        return cores
    }
    if (is_macos()) {
        return to_int(run_capture("sysctl -n hw.perflevel0.physicalcpu", true))
    }
    // cores per socket × sockets; lscpu -p would need parsing, the two -e fields are stable
    let cps = to_int(run_capture("lscpu | grep \"Core(s) per socket\" | grep -oE \"[0-9]+\"", true))
    let sk = to_int(run_capture("lscpu | grep \"Socket(s)\" | grep -oE \"[0-9]+\"", true))
    return cps * max(sk, 1)
}

// mac machine model ("MacBookPro18,2" / "Mac16,11") — the two-different-M1-Pros disambiguator
def private platform_model_id() : string =>
    is_macos() ? run_capture("sysctl -n hw.model", true) : ""

// RAM module layout — the bandwidth identity on PC ("4×32 GB DDR4-3200"). Apple unified memory
// has no modules; the chip name already implies the bandwidth class there.
def private platform_ram_config() : string {
    if (!is_windows()) {
        return ""
    }
    let mods = ram_modules_of(wmi_lines("Win32_PhysicalMemory", "Capacity,Speed"))
    if (mods.count == 0) {
        return ""
    }
    return mods.speed > 0 ? "{mods.count}x{mods.cap_gb} GB @ {mods.speed} MT/s" : "{mods.count}x{mods.cap_gb} GB"
}

// Windows active power scheme name — a "Power saver" sweep is not a "High performance" sweep
def private platform_power_plan() : string {
    if (!is_windows()) {
        return ""
    }
    let ln = run_capture("powercfg /getactivescheme", true)
    let i = find(ln, "(")
    let j = find(ln, ")")
    return (i >= 0 && j > i) ? slice(ln, i + 1, j) : ""
}

// SMT state, where logical vs physical counts can answer it (Windows/Linux; Apple has no SMT)
def private platform_smt() : string {
    if (is_windows()) {
        let phys = physical_perf_cores()
        let logical = g_env_prof.win_ncpu
        if (phys > 0 && logical > 0) {
            return logical > phys ? "on" : "off"
        }
        return ""
    }
    if (is_macos()) {
        return ""
    }
    let tpc = to_int(run_capture("lscpu | grep \"Thread(s) per core\" | grep -oE \"[0-9]+\"", true))
    return tpc > 1 ? "on" : (tpc == 1 ? "off" : "")
}

var private g_box_hardware : HardwareInfo   //! the fields of the box nothing changes while a process runs
var private g_box_hardware_read = false

//! the box's own fields, probed - a handful of child processes, seconds of them on Windows
def private probe_box_hardware : HardwareInfo {
    let cpu = platform_cpu()
    let os = platform_os()
    let cores = platform_cores()
    return HardwareInfo(
        cpu = empty(cpu) ? "unknown" : cpu,
        arch = platform_arch(),
        os = empty(os) ? "unknown" : os,
        perf_cores = cores.perf,
        total_cores = cores.total,
        ram_gb = platform_ram_gb(),
        gpu = platform_gpu(),
        model_id = platform_model_id(),
        ram_config = platform_ram_config(),
        smt = platform_smt())
}

//! This box's hardware identity (see `HardwareInfo`). The box's own fields are probed once a process; the power plan
//! and the remote-desktop state are read at every call - they are the measurement's, and they change under a run.
def gather_hardware : HardwareInfo {
    if (!g_box_hardware_read) {
        g_box_hardware = probe_box_hardware()
        g_box_hardware_read = true
    }
    var hardware = g_box_hardware
    hardware.power_plan = platform_power_plan()
    hardware.remote_desktop = platform_remote_desktop()
    return hardware
}

// ===== Input-file identity (.sha sidecars) =====

// process-lifetime cache: path -> "sha256\tsize\tmtime" (the sidecar payload)
var private g_sha_cache : table<string; string>

//! Content identity of one input file, served from a `{path}.sha` sidecar so a 22 GB gguf is
//! hashed once per box, not once per run. The sidecar is `sha256\tsize\tmtime`; a size or mtime
//! mismatch (re-download, re-quantize) recomputes and rewrites it. `sha256` is "" only when the
//! file is missing or the box has no hash tool — callers store the InputFile regardless, so the
//! gap is visible in the record rather than silently absent.
    //! sha256 of this process's tune sidecar — the sidecar GENERATION a measurement runs under.
    //! Rows minted under different generations are not comparable; "" when the sidecar is absent.
def tune_manifest_sha() : string {
    static_if (typeinfo module_exists(llvm_tune)) {
        return sidecar_generation_sha(tune_manifest_path())
    } else {
        return ""
    }
}

//! The mint's noise verdict from the sidecar provenance ("ok" | "overridden"; "" when the
//! sidecar or its provenance is absent, and in a build without the framework) — records copy it
//! so a mint taken through a failing noise gate is visible on the board, not only inside the sidecar.
def tune_manifest_noise() : string {
    static_if (typeinfo module_exists(llvm_tune)) {
        return sidecar_noise_verdict(tune_manifest_path())
    } else {
        return ""
    }
}

def private sidecar_noise_verdict(path : string) : string {
    if (!stat(path).is_valid) {
        return ""
    }
    var err = ""
    var doc = read_json(fread(path), err)
    let verdict = doc?["provenance"]?["noise"] ?? ""   // string-heap value; safe past delete_json (nodes only)
    delete_json(doc)
    return verdict
}

    //! sha256 of an explicit sidecar file — the oracle's current-generation probe; "" when absent.
def sidecar_generation_sha(path : string) : string =>
    stat(path).is_valid ? file_sha256(path) : ""

def file_identity(path : string; role : string) : InputFile {
    var fi = InputFile(role = role, name = base_name(path))
    let st = stat(path)
    if (!st.is_valid) {
        return fi
    }
    fi.bytes = int64(st.size)
    let stamp = "{st.size}\t{format_time(st.mtime, "%Y-%m-%dT%H:%M:%S")}"
    if (key_exists(g_sha_cache, path)) {
        let hit = g_sha_cache?[path] ?? ""
        if (ends_with(hit, stamp)) {
            fi.sha256 = slice(hit, 0, find(hit, "\t"))
            return fi
        }
    }
    let side = "{path}.sha"
    if (stat(side).is_valid) {
        let txt = strip(fread(side))
        var cols <- split(txt, "\t")
        if (length(cols) == 3 && "{cols[1]}\t{cols[2]}" == stamp && length(cols[0]) == 64) {
            fi.sha256 = cols[0]
            g_sha_cache[path] = "{cols[0]}\t{stamp}"
            delete cols
            return fi
        }
        delete cols
    }
    let sha = file_sha256(path)
    if (empty(sha)) {
        to_log(LOG_WARNING, "dasLLAMA bench: no sha256 for {path} - identity recorded without hash\n")
        return fi
    }
    fi.sha256 = sha
    g_sha_cache[path] = "{sha}\t{stamp}"
    write_sha_sidecar(side, path, sha)
    return fi
}

// ===== Baseline TSV I/O (reference tok/s the establisher writes, the generator reads) =====

//! One reference-tool baseline row for a model: llama-bench prefill / emission tok/s (CPU), its
//! build commit, and the total parameter count llama-bench reported. -1 means "not measured".
struct LlmBaseline {
    model : string
    prefill_tok_s : double
    emission_tok_s : double
    lcpp_commit : string
    n_params : int64
}

// `suffix` distinguishes measurement axes on the same box (e.g. "_metal" for the GPU-offload sweep);
// the default "" is the canonical CPU baseline that gen_profile merges.
def baseline_llm_path(suffix : string = "") : string =>
    "modules/dasLLAMA/performance/baseline_llm_{box_name()}{suffix}.tsv"

def write_llm_baselines(rows : array<LlmBaseline>; suffix : string = "") {
    fopen(baseline_llm_path(suffix), "wb") $(f) {
        if (f == null) {
            return
        }
        fwrite(f, "model\tprefill_tok_s\temission_tok_s\tlcpp_commit\tn_params\n")
        for (r in rows) {
            fwrite(f, "{r.model}\t{r.prefill_tok_s}\t{r.emission_tok_s}\t{r.lcpp_commit}\t{r.n_params}\n")
        }
    }
}

def read_llm_baselines(suffix : string = "") : array<LlmBaseline> {
    var rows : array<LlmBaseline>
    let text = fread(baseline_llm_path(suffix))
    var first = true
    for (line in split(text, "\n")) {
        if (first) {   // header
            first = false
            continue
        }
        if (empty(strip(line))) {
            continue
        }
        var inscope col <- split(line, "\t")
        if (length(col) < 5) {
            continue
        }
        rows |> emplace(LlmBaseline(
            model = col[0],
            prefill_tok_s = to_double(col[1]),
            emission_tok_s = to_double(col[2]),
            lcpp_commit = col[3],
            n_params = to_int64(col[4])))
    }
    return <- rows
}

// ===== Profile JSON (the deliverable — one per box, das + reference tok/s) =====

//! One phase (prefill or emission) of a model's LLM profile. `llama_cpp_tok_s` is @optional: when the
//! reference wasn't measured on this box it stays 0.0 and is omitted from the JSON (absent key = no ref).
struct PhaseRec {
    context : int
    das_tok_s : double
    @optional llama_cpp_tok_s : double
}

//! One text-LLM row in a profile: model + metadata, plus its prefill and emission phases.
struct LlmRec {
    model : string
    arch : string
    quant : string
    active_b : double
    prefill : PhaseRec
    emission : PhaseRec
}

//! A complete per-box LLM profile: the platform block + one row per measured model. Serialized with
//! `sprint_json` and round-tripped with `sscan_json` — the machine-readable handoff for the website.
struct LlmProfile {
    platform : PlatformInfo
    tests : array<LlmRec>
}

def profile_llm_path() : string => "modules/dasLLAMA/performance/profile_llm_{box_name()}.json"

def write_llm_profile(p : LlmProfile) {
    let text = sprint_json(p, true)
    fopen(profile_llm_path(), "wb") $(f) {
        if (f != null) {
            fwrite(f, text)
        }
    }
}

// Load the existing per-box profile into `p` for a merge run; false if none exists yet.
def read_llm_profile(var p : LlmProfile) : bool {
    let path = profile_llm_path()
    if (!stat(path).is_valid) {
        return false
    }
    return sscan_json(fread(path), p)
}

// Update-or-insert `rec` into `tests` keyed by model name — lets a small-tier run and a later
// large-tier run merge into one file without clobbering each other's rows.
def upsert_llm(var tests : array<LlmRec>; rec : LlmRec) {
    for (c in tests) {
        if (c.model == rec.model) {
            c = rec
            return
        }
    }
    tests |> push(rec)
}

// ===== ASR: audio-model roots + corpus =====

// whisper.cpp model root (the ggml-*.bin parakeet/whisper carriers, shared by das and the *-cli
// references). Override with WHISPER_CPP_MODELS.
def whisper_models_dir() : string {
    let env = g_env_prof.whisper_cpp_models
    if (empty(env)) {
        return "{whisper_cpp_root()}/models/"
    }
    // callers concat "{whisper_models_dir()}{file}" — guarantee the separator (a slashless
    // override silently skipped every whisper/parakeet catalog entry on the m4 pilot)
    return ends_with(env, "/") || ends_with(env, "\\") ? env : "{env}/"
}

// The bench corpus (relative to the repo-root cwd these tools run in).
def asr_corpus_dir() : string => "modules/dasLLAMA/benchmarks/asr/corpus/"

// The five standard corpus buckets, shortest→longest (11 s .. 547 s).
def corpus_buckets() : array<string> =>
    <- ["jfk.wav", "jfk3.wav", "gb1.wav", "hp0.wav", "hp0x2.wav"]

// ===== ASR: the audio-model catalog =====

//! A reference tool bound to one ASR model + the per-tool handle to invoke it: the onnx variant key,
//! the NeMo HF id, or the mtmd mmproj basename. Empty when the tool loads the model's own das_model
//! directly (the whisper.cpp `parakeet-cli` / `whisper-cli`).
struct AsrRef {
    tool : string      // parakeet-cli | whisper-cli | crispasr | onnx | nemo | mtmd | mlx
    handle : string
    @optional exec_fmt : string   // the reference's precision, stamped onto its BenchRun rows
    //! the row's flavor, "" = "stock": a second ref of one tool on one model (another carrier) names
    //! its own, since the store keys a run by box, engine, backend, flavor and workload
    @optional flavor : string
    // non-empty = this reference times ONLY these clips (a slow tool capped below the
    // spec's ladder); empty = the spec's buckets
    @optional buckets : array<string>
}

//! One ASR model to profile: the das-side load (basename under `root`, plus `mmproj` for the two-file
//! audio-chat models), its ordered reference tools, the corpus buckets to time, and a short tag (`v2` /
//! `tiny` …) — non-empty only for models that also join the LibriSpeech dictation aggregate.
struct AsrModelSpec {
    display : string
    das_model : string
    das_mmproj : string
    root : string
    refs : array<AsrRef>
    buckets : array<string>
    libri_short : string
    lang : string          // create_session language: "en" for the pure-ASR models, "auto" for audio-chat
    // DECLARED, not derived from file size the way the LLM tier is: ASR cost is clip-duration x
    // model-speed, and bytes mis-sort it — large-v3-turbo is 1.51 GB against Parakeet's 2.33 GB
    // yet costs 97.5 s per rep against Parakeet's 38.6 s (m1, the five corpus buckets).
    tier : Tier = Tier.small
    metal_served : bool = false
    chat : bool = false    //! a chat model that also hears audio (workload "audio-chat"), not a speech-to-text model
    // provenance facet ([[models_provenance]]): `prov` pins the das-side carrier itself
    // (ProvEntry.root is the symbolic "llm"/"whisper", not this spec's resolved dir);
    // companions carry the mmproj + reference-side derivatives fetched/verified with it
    prov : ProvEntry
    companions : array<ProvEntry>
}

//! Full path to the spec's das-side carrier — the one source for what four call sites spelled
//! inline as "{spec.root}{spec.das_model}".
def asr_model_path(spec : AsrModelSpec) : string => "{spec.root}{spec.das_model}"

//! True when the model's carrier is on disk AND it is in the requested tier — the ASR twin of
//! model_selected. The tier is the spec's own field; only presence is probed here.
def asr_model_selected(spec : AsrModelSpec; tier : Tier) : bool {
    if (!stat(asr_model_path(spec)).is_valid) {
        return false
    }
    return tier == Tier.all || tier == spec.tier
}

// The audio models the suite profiles. Absent files are skipped at run time. The das side is uniform
// (load_asr_model + transcribe drives every entry); the heterogeneity is which reference tool(s) apply.
[arch(at="../ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-cpu-references")]
def asr_catalog() : array<AsrModelSpec> {   // nolint:STYLE038 — flat catalog table, one entry per model
    let wroot = whisper_models_dir()
    let lroot = models_dir()
    return <- [
        // libri_short only on Parakeet v3 — the LibriSpeech aggregate is deliberately scoped to
        // the fastest model (one-model dictation stats; anything wider is box-hours, not signal)
        // cli references run the q8_0 siblings (setup_asr_rig --refs quantizes them from the
        // fp bins via the upstream quantize tools): apples with the das q8 default AND the
        // references' own measured-best config on-box
        AsrModelSpec(display = "Parakeet-TDT v2", das_model = "ggml-parakeet-tdt-0.6b-v2-f32.bin",
            das_mmproj = "", root = wroot, metal_served = true,
            refs <- [AsrRef(tool = "parakeet-cli", handle = "ggml-parakeet-tdt-0.6b-v2-q8_0.bin", exec_fmt = "q8_0"),
                     AsrRef(tool = "onnx", handle = "v2-int8", exec_fmt = "int8"),
                     AsrRef(tool = "mlx", handle = "parakeet-v2", exec_fmt = "bf16")],
            buckets <- corpus_buckets(), libri_short = "", lang = "en",
            prov = ProvEntry(name = "ggml-parakeet-tdt-0.6b-v2-f32.bin", root = "whisper",
                url = "{FORMATS_HF}/parakeet-tdt-0.6b-v2/ggml-parakeet-tdt-0.6b-v2-f32.bin",
                bytes = 2471664028l, sha256 = "9dde716823d0dfe587cb7396a7cc251708c30a8475f6fccc8af36ee769fcd808",
                recipe = PARAKEET_V2_NOTE),
            companions <- [ProvEntry(name = "ggml-parakeet-tdt-0.6b-v2-q8_0.bin", root = "whisper",
                url = "{FORMATS_HF}/parakeet-tdt-0.6b-v2/ggml-parakeet-tdt-0.6b-v2-q8_0.bin",
                bytes = 658909748l, sha256 = "e6e008e2456cef5037dbb15f0e3f6c211cc4b6819316014323301d04e799257b",
                recipe = REF_Q8_RECIPE, rig_derived = true)]),
        AsrModelSpec(display = "Parakeet-TDT v3", das_model = "ggml-parakeet-tdt-0.6b-v3-f32.bin",
            das_mmproj = "", root = wroot, metal_served = true,
            refs <- [AsrRef(tool = "parakeet-cli", handle = "ggml-parakeet-tdt-0.6b-v3-q8_0.bin", exec_fmt = "q8_0"),
                     AsrRef(tool = "onnx", handle = "int8", exec_fmt = "int8"),
                     AsrRef(tool = "mlx", handle = "parakeet-v3", exec_fmt = "bf16")],
            buckets <- corpus_buckets(), libri_short = "v3", lang = "en",
            prov = serve_asr_tower(),
            companions <- [ProvEntry(name = "ggml-parakeet-tdt-0.6b-v3-q8_0.bin", root = "whisper",
                url = "{PARAKEET_BIN_AT}/ggml-parakeet-tdt-0.6b-v3-q8_0.bin",
                bytes = 668757119l, sha256 = "4d64e9e96c2792186d072fde0034df0ad670cf680a2f53069052ead827fd600e"),
                         ProvEntry(name = "parakeet-tdt-0.6b-v3-Q4_K_M.gguf", root = "llm",
                url = "{PARAKEET_GGUF_AT}/parakeet-tdt-0.6b-v3-Q4_K_M.gguf",
                bytes = 485425504l, sha256 = "b68557be1e3c40207fd7c4bd9d63f1d3316b963f15325bfb0cc16a8bb0ffd181",
                recipe = PARAKEET_GGUF_RECIPE),
                         ProvEntry(name = "parakeet-tdt-0.6b-v3-F32.gguf", root = "llm",
                url = "{PARAKEET_GGUF_AT}/parakeet-tdt-0.6b-v3-F32.gguf",
                bytes = 2508435616l, sha256 = "bbd36acd8c6fbb817e658e3acc9f75002cb6a74932c687e74fefccfcc7b9f47e",
                recipe = PARAKEET_GGUF_RECIPE),
                         ProvEntry(name = "parakeet-tdt-0.6b-v3-F16.gguf", root = "llm",
                url = "{PARAKEET_GGUF_AT}/parakeet-tdt-0.6b-v3-F16.gguf",
                bytes = 1255869856l, sha256 = "d9ec7e2c39da7b4fec3e01e71e82c7f7bbe97741e08c0c054091bf3d520a41d3",
                recipe = PARAKEET_GGUF_RECIPE),
                         ProvEntry(name = "parakeet-tdt-0.6b-v3-Q8_0.gguf", root = "llm",
                url = "{PARAKEET_GGUF_AT}/parakeet-tdt-0.6b-v3-Q8_0.gguf",
                bytes = 739508576l, sha256 = "5859f77944efcd8eafa23a6350731960b2b55b2203df51f319665c807d802cc7",
                recipe = PARAKEET_GGUF_RECIPE)]),
        AsrModelSpec(display = "GigaAM v3 e2e-RNNT", das_model = "gigaam-v3-e2e-rnnt-f16.gguf",
            das_mmproj = "", root = lroot, metal_served = true,
            refs <- [AsrRef(tool = "crispasr", handle = "gigaam-v3-e2e-rnnt-q8_0.gguf", exec_fmt = "q8_0"),
                     AsrRef(tool = "crispasr", handle = "gigaam-v3-e2e-rnnt-f16.gguf", exec_fmt = "f16", flavor = "stock-f16"),
                     AsrRef(tool = "onnx", handle = "gigaam-v3-e2e-rnnt-int8", exec_fmt = "int8")],
            buckets <- ["ru_short.wav", "ru_mid.wav", "ru_long.wav"], libri_short = "", lang = "ru",
            prov = ProvEntry(name = "gigaam-v3-e2e-rnnt-f16.gguf", root = "llm",
                url = "{GIGAAM_AT}/gigaam-v3-e2e-rnnt-f16.gguf",
                bytes = 452254784l, sha256 = "b2cf76333a2ceb4f0b8257166d91931429b11d4d935faaaeaa1b61b83d615b2d",
                recipe = GIGAAM_RECIPE),
            companions <- [ProvEntry(name = "gigaam-v3-e2e-ctc-f16.gguf", root = "llm",
                url = "{GIGAAM_AT}/gigaam-v3-e2e-ctc-f16.gguf",
                bytes = 448972736l, sha256 = "782c70d7eaa47dcc782f74dbd7a620802566f4b69d150db4aba8acf5937d888e",
                recipe = GIGAAM_RECIPE),
                         ProvEntry(name = "gigaam-v3-rnnt-f16.gguf", root = "llm",
                url = "{GIGAAM_AT}/gigaam-v3-rnnt-f16.gguf",
                bytes = 450966176l, sha256 = "fbf1118cfb695f60c9506546d69e8566784dfb9cfb5e739c0bc53c93ea3b868b",
                recipe = GIGAAM_RECIPE),
                         ProvEntry(name = "gigaam-v3-ctc-f16.gguf", root = "llm",
                url = "{GIGAAM_AT}/gigaam-v3-ctc-f16.gguf",
                bytes = 448626752l, sha256 = "63cd48a032ffb9ca41238af8cb7d31d9d71cc3b02d2658f479d05a9fe6dc7412",
                recipe = GIGAAM_RECIPE),
                         ProvEntry(name = "gigaam-v3-e2e-rnnt-q4_k.gguf", root = "llm",
                url = "{GIGAAM_AT}/gigaam-v3-e2e-rnnt-q4_k.gguf",
                bytes = 154393472l, sha256 = "d7ce1f45afa7b6abf3462310c06d1ace1b017cb0c26e99a9cc9099c9b8e45d6d",
                recipe = GIGAAM_Q4K_RECIPE),
                         ProvEntry(name = "gigaam-v3-e2e-rnnt-q8_0.gguf", root = "llm",
                url = "{GIGAAM_AT}/gigaam-v3-e2e-rnnt-q8_0.gguf",
                bytes = 248765312l, sha256 = "3aa25ce8a3e8ea9ebc66fc1f1a650a8d515f85c1846c76aaba1af84c1ded56b0"),
                         crisp_derived("gigaam-v3-e2e-rnnt-q4_k-mix-local.gguf", "gigaam-v3-e2e-rnnt-f16.gguf", GIGAAM_KQ_MIX_ARGS,
                "Q4_K attention, Q6_K FF, Q8_0 conv pointwise", "the kq lane's mixed-member carrier (tests/test_gigaam.das, tests/test_audio.das)",
                "{ASR_HF}/gigaam-v3-e2e-rnnt-q4_k-mix-local.gguf", 193321856l,
                "7e895d6da64d8cf6ce0960834c72ae99240e06dae63db7098d5e164eaf9992e8")]),
        AsrModelSpec(display = "GigaAM v4 e2e-RNNT", das_model = "gigaam-v4-e2e-rnnt-f16.gguf",
            das_mmproj = "", root = lroot,
            buckets <- ["ru_short.wav", "ru_mid.wav", "ru_long.wav"], libri_short = "", lang = "ru",
            prov = ProvEntry(name = "gigaam-v4-e2e-rnnt-f16.gguf", root = "llm",
                url = "{GIGAAM_V4_AT}/gigaam-v4-e2e-rnnt-f16.gguf",
                bytes = 484664480l, sha256 = "c9fccb4c7a8c8d6919068d4b98364154ee5d61fe63d64a2eff05f76781b43117",
                recipe = GIGAAM_V4_RECIPE),
            companions <- [ProvEntry(name = "gigaam-v4-e2e-ctc-f16.gguf", root = "llm",
                url = "{GIGAAM_V4_AT}/gigaam-v4-e2e-ctc-f16.gguf",
                bytes = 477790912l, sha256 = "7cba8b6ba70e1a4d0abb6a278b5984905c1514e57c520453ebb05ed90f5a291d",
                recipe = GIGAAM_V4_RECIPE),
                         zap_kq_derived("gigaam-v4-e2e-rnnt-q4_k-local.gguf", "gigaam-v4-e2e-rnnt-f16.gguf", GIGAAM_V4_KQ_ARGS,
                GIGAAM_V4_KQ_MEMBERS, "{ASR_HF}/gigaam-v4-e2e-rnnt-q4_k-local.gguf", 146318592l,
                "30352b42643d340cb60e9f17315c32df2be529631556e736584fb40918655a80"),
                         zap_kq_derived("gigaam-v4-e2e-ctc-q4_k-local.gguf", "gigaam-v4-e2e-ctc-f16.gguf", GIGAAM_V4_KQ_ARGS,
                GIGAAM_V4_KQ_MEMBERS, "{ASR_HF}/gigaam-v4-e2e-ctc-q4_k-local.gguf", 139444992l,
                "57f7fbf40671dd2c2f33b6f004d5bf9dc7ee72ae91c0f3f219b47eca32630eae")]),
        AsrModelSpec(display = "GigaAM-Multilingual-v2 e2e-RNNT", das_model = "gigaam-multilingual-v2-e2e-rnnt-f16.gguf",
            das_mmproj = "", root = lroot,
            buckets <- ["ru_short.wav", "ru_mid.wav", "ru_long.wav"], libri_short = "", lang = "ru",
            prov = ProvEntry(name = "gigaam-multilingual-v2-e2e-rnnt-f16.gguf", root = "llm",
                url = "{GIGAAM_ML2_AT}/gigaam-multilingual-v2-e2e-rnnt-f16.gguf",
                bytes = 1579513408l, sha256 = "2bcb0ad78fbbc814357ed3c18a87ad5ca12586110b80d38c733163ad6ea9f98c",
                recipe = GIGAAM_ML2_RECIPE),
            companions <- [zap_kq_derived("gigaam-multilingual-v2-e2e-rnnt-q4_k-mix-local.gguf", "gigaam-multilingual-v2-e2e-rnnt-f16.gguf",
                GIGAAM_ML2_KQ_MIX_ARGS, "Q4_K attention, projection and conv GEMMs, Q6_K FF",
                "{ASR_HF}/gigaam-multilingual-v2-e2e-rnnt-q4_k-mix-local.gguf", 599611008l,
                "d63bf12b258683938c3790b5fec8f246766b67282c7bd8ae699c2a3199b67bd7")]),
        AsrModelSpec(display = "Whisper tiny", das_model = "ggml-tiny.bin",
            das_mmproj = "", root = wroot, metal_served = true,
            refs <- [AsrRef(tool = "whisper-cli", handle = "ggml-tiny-q8_0.bin", exec_fmt = "q8_0"),
                     AsrRef(tool = "onnx", handle = "whisper-tiny-int8", exec_fmt = "int8")],
            buckets <- corpus_buckets(), libri_short = "", lang = "en",
            prov = ProvEntry(name = "ggml-tiny.bin", root = "whisper",
                url = "{WHISPER_BIN_AT}/ggml-tiny.bin",
                bytes = 77691713l, sha256 = "be07e048e1e599ad46341c8d2a135645097a538221678b7acdd1b1919c6e1b21"),
            companions <- [ProvEntry(name = "ggml-tiny-q8_0.bin", root = "whisper",
                url = "{WHISPER_BIN_AT}/ggml-tiny-q8_0.bin",
                bytes = 43537433l, sha256 = "c2085835d3f50733e2ff6e4b41ae8a2b8d8110461e18821b09a15c40c42d1cca")]),
        AsrModelSpec(display = "Whisper large-v3-turbo", das_model = "ggml-large-v3-turbo.bin",
            das_mmproj = "", root = wroot, metal_served = true,
            refs <- [AsrRef(tool = "whisper-cli", handle = "ggml-large-v3-turbo-q8_0.bin", exec_fmt = "q8_0"),
                     AsrRef(tool = "onnx", handle = "whisper-turbo-int8", exec_fmt = "int8"),
                     AsrRef(tool = "mlx", handle = "whisper-turbo-fp16", exec_fmt = "fp16")],
            buckets <- corpus_buckets(), libri_short = "", lang = "en", tier = Tier.large,
            prov = ProvEntry(name = "ggml-large-v3-turbo.bin", root = "whisper",
                url = "{WHISPER_BIN_AT}/ggml-large-v3-turbo.bin",
                bytes = 1624555275l, sha256 = "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69"),
            companions <- [ProvEntry(name = "ggml-large-v3-turbo-q8_0.bin", root = "whisper",
                url = "{FORMATS_HF}/whisper-large-v3-turbo/ggml-large-v3-turbo-q8_0.bin",
                bytes = 874188075l, sha256 = "317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1",
                recipe = REF_Q8_RECIPE, rig_derived = true)]),
        // canary caps at gb1: the model's trained envelope is 40 s audio / 1024 total tokens
        // (model card) — hp0-class single-window greedy decode runaway-loops on repetitive
        // audio in BOTH engines, the model's limitation, not a budget choice; 40 s chunked
        // long-form (the NVIDIA-sanctioned usage) is ledgered
        AsrModelSpec(display = "Canary-Qwen 2.5B", das_model = "canary-qwen-2.5b-decoder-q8_0.gguf",
            das_mmproj = "canary-qwen-2.5b-encoder-f32.bin", root = lroot, metal_served = true,
            refs <- [AsrRef(tool = "nemo", handle = "nvidia/canary-qwen-2.5b", exec_fmt = "bf16")],
            buckets <- ["jfk.wav", "jfk3.wav", "gb1.wav"], libri_short = "", lang = "auto", tier = Tier.large,
            prov = ProvEntry(name = "canary-qwen-2.5b-decoder-q8_0.gguf", root = "llm",
                url = "{FORMATS_HF}/canary-qwen-2.5b/canary-qwen-2.5b-decoder-q8_0.gguf",
                bytes = 1834425984l, sha256 = "24c5f521ef7fce86f3752a9566605527921e3c534d27dd9ab262879b4690cabe",
                recipe = CANARY_DEC_RECIPE),
            companions <- [ProvEntry(name = "canary-qwen-2.5b-encoder-f32.bin", root = "llm",
                url = "{FORMATS_HF}/canary-qwen-2.5b/canary-qwen-2.5b-encoder-f32.bin",
                bytes = 3252768256l, sha256 = "37d1057ced3150cfde2fb996c1fc0a3d702d23a97f9347aedb52795ebec03e5c",
                recipe = CANARY_ENC_RECIPE),
                         ProvEntry(name = "canary-qwen-2.5b-decoder-f16.gguf", root = "llm",
                url = "{FORMATS_HF}/canary-qwen-2.5b/canary-qwen-2.5b-decoder-f16.gguf",
                bytes = 3447348864l, sha256 = "db035e415f77aeb48222c81f92a49a68906ae80cef4e0600cde8ea699c12b496",
                recipe = CANARY_DEC_F16_RECIPE)]),
        // jfk3 (33 s) replaced gemma4a_test2.wav — the one corpus clip with no traceable
        // provenance; every published input must be re-fetchable (B2/B3)
        //! the 0.6B AuT pair (fetch_models-pinned): the small dense thinker, so its cells are
        //! cheap - the cpu/accel rows pin the tower and prefill drivers off
        AsrModelSpec(display = "Qwen3-ASR-0.6B", das_model = "Qwen3-ASR-0.6B-Q8_0.gguf",
            das_mmproj = "mmproj-Qwen3-ASR-0.6B-bf16.gguf", root = lroot, metal_served = true,
            // mtmd's CPU AuT encode runs near xRT 1 — the same per-rep budget cap as omni's
            refs <- [AsrRef(tool = "mtmd", handle = "mmproj-Qwen3-ASR-0.6B-bf16.gguf",
                            exec_fmt = "bf16/q8_0", buckets <- ["jfk.wav", "jfk3.wav", "gb1.wav"]),
                     AsrRef(tool = "mlx", handle = "qwen3-asr-0.6b-8bit", exec_fmt = "8bit")],
            buckets <- corpus_buckets(), libri_short = "", lang = "auto",
            prov = ProvEntry(name = "Qwen3-ASR-0.6B-Q8_0.gguf", root = "llm",
                url = "{QWEN3_ASR_AT}/Qwen3-ASR-0.6B-Q8_0.gguf",
                bytes = 804749248l, sha256 = "bca259818b50ca7c4c05e9bdb35a5dc04fa039653a6d6f3f0f331f96f6aa1971"),
            companions <- [ProvEntry(name = "mmproj-Qwen3-ASR-0.6B-bf16.gguf", root = "llm",
                url = "{QWEN3_ASR_AT}/mmproj-Qwen3-ASR-0.6B-bf16.gguf",
                bytes = 378575520l, sha256 = "dae36c855f9a82a8916bea2238b24bda69a39d8da8b2f46dee7c103775656039")]),
        // gemma4a caps at hp0: its audio tokenizer runs ~25 tok/s, so hp0x2 (547 s) is 13.7k
        // tokens against the 8192 decoder window — a single-window architectural limit
        // (asr_ctx_guard panics), the onnx-rel-pos class of honest cap, not a budget choice
        // the E2B carrier's provenance AND its mmproj companion live on its official
        // [[model_specs]] row — a companion rides the row that pins its carrier
        AsrModelSpec(display = "Gemma-4 E2B audio", das_model = "gemma-4-E2B-it-Q8_0.gguf", chat = true,
            das_mmproj = "mmproj-gemma-4-E2B-it-bf16.gguf", root = lroot, metal_served = true,
            //! short reference ladder: mtmd encodes on the GPU in its Metal build, so a CPU-only
            //! run sits near xRT 1 and needs the per-rep budget capped
            refs <- [AsrRef(tool = "mtmd", handle = "mmproj-gemma-4-E2B-it-bf16.gguf",
                            exec_fmt = "bf16/q8_0", buckets <- ["jfk.wav", "jfk3.wav", "gb1.wav"])],
            buckets <- ["jfk.wav", "jfk3.wav", "gb1.wav", "hp0.wav"], libri_short = "", lang = "auto", tier = Tier.large),
        AsrModelSpec(display = "Qwen3-Omni-30B audio", das_model = "Qwen3-Omni-30B-A3B-Instruct-Q8_0.gguf", chat = true,
            das_mmproj = "mmproj-Qwen3-Omni-30B-A3B-Instruct-bf16.gguf", root = lroot, metal_served = true,
            //! short reference ladder: near xRT 1 on a CPU-only box, far worse on zen2
            refs <- [AsrRef(tool = "mtmd", handle = "mmproj-Qwen3-Omni-30B-A3B-Instruct-bf16.gguf",
                            exec_fmt = "bf16/q8_0", buckets <- ["jfk.wav", "jfk3.wav", "gb1.wav"])],
            buckets <- corpus_buckets(), libri_short = "", lang = "auto", tier = Tier.large,
            prov = ProvEntry(name = "Qwen3-Omni-30B-A3B-Instruct-Q8_0.gguf", root = "llm",
                url = "{QWEN3_OMNI_AT}/Qwen3-Omni-30B-A3B-Instruct-Q8_0.gguf",
                bytes = 32484494336l, sha256 = "8a50e5a7d29ae6a28fea9ca45e3bb0a142e76ec07e6787a7703cd498eb08ffaa"),
            companions <- [ProvEntry(name = "mmproj-Qwen3-Omni-30B-A3B-Instruct-bf16.gguf", root = "llm",
                url = "{QWEN3_OMNI_AT}/mmproj-Qwen3-Omni-30B-A3B-Instruct-bf16.gguf",
                bytes = 2207465568l, sha256 = "f0dfe825fb692d426362b1ac79678fc08daa4758f7151526cad110515f122883")])
    ]
}

//! Two entries of one name as one: each of url, bytes, sha256 and recipe one side leaves empty comes from the other, so a
//! url + sha entry wins whichever row names it first. `differ` lists the fields the two state differently, "" when they
//! agree.
def prov_merge(a, b : ProvEntry) : tuple<merged : ProvEntry; differ : string> {
    var differ : array<string>
    if (!empty(a.url) && !empty(b.url) && a.url != b.url) {
        differ |> push("url")
    }
    if (a.bytes != 0l && b.bytes != 0l && a.bytes != b.bytes) {
        differ |> push("bytes")
    }
    if (!empty(a.sha256) && !empty(b.sha256) && a.sha256 != b.sha256) {
        differ |> push("sha256")
    }
    var merged = a
    merged.url = empty(a.url) ? b.url : a.url
    merged.bytes = a.bytes == 0l ? b.bytes : a.bytes
    merged.sha256 = empty(a.sha256) ? b.sha256 : a.sha256
    merged.recipe = empty(a.recipe) ? b.recipe : a.recipe
    return (merged = merged, differ = join(differ, ", "))
}

def private prov_add_companion(var out : array<ProvEntry>; var at : table<string; int>; c : ProvEntry) {
    let i = at?[c.name] ?? -1
    if (i < 0) {
        at |> insert(c.name, length(out))
        out |> push(c)
        return
    }
    let m = prov_merge(out[i], c)
    if (!empty(m.differ)) {
        panic("provenance: two rows name {c.name} with different {m.differ}")
    }
    out[i] = m.merged
}

//! Every provenance-carrying file of [[model_specs]] + [[asr_catalog]] the two filters admit: a spec's own pin where
//! `spec_on` takes the row, the companions `companion_on` takes beside it, then every ASR carrier and companion.
//! A companion two rows name is one entry, [[prov_merge]]d; two that state different pins panic by name.
def private provenance_walk(spec_on : block<(s : ModelSpec) : bool>; companion_on : block<(s : ModelSpec; c : ProvEntry) : bool>) : array<ProvEntry> {
    var inscope specs <- model_specs()
    var inscope aspecs <- asr_catalog()
    var out : array<ProvEntry>
    out |> reserve(length(specs) + length(aspecs) + 16)   // + a few companions per pinned spec
    var inscope at : table<string; int>
    for (s in specs) {
        continue if (!invoke(spec_on, s))
        if (!empty(s.url) || !empty(s.recipe)) {
            out |> push(ProvEntry(name = s.file, root = "llm", url = s.url,
                bytes = s.bytes, sha256 = s.sha256, recipe = s.recipe, quantize = s.quantize))
        }
        for (c in s.companions) {
            if (invoke(companion_on, s, c)) {
                prov_add_companion(out, at, c)
            }
        }
    }
    for (a in aspecs) {
        if (!empty(a.prov.name)) {
            out |> push(a.prov)
        }
        for (c in a.companions) {
            prov_add_companion(out, at, c)
        }
    }
    return <- out
}

//! The provenance-manifest view over [[model_specs]] + [[asr_catalog]] (BRINGUP.md §2): one
//! row per provenance-carrying file — every spec's own pin, with its companions adjacent.
//! fetch_models.das is the fetch/verify driver over this view.
def models_provenance() : array<ProvEntry> =>
    <- provenance_walk($(_s : ModelSpec) => true, $(_s : ModelSpec; _c : ProvEntry) => true)

//! The provenance a board box needs: the official rows and their companions, every ASR catalog
//! carrier and companion, and the model rows an ASR or TTS catalog entry loads - those with only
//! the companions a registry serves (the parity oracles minted on-box are a test fixture, not a
//! board input).
def board_provenance() : array<ProvEntry> {
    var inscope asr_media : table<string>
    for (a in asr_catalog()) {
        asr_media |> insert(a.das_model)
        if (!empty(a.das_mmproj)) {
            asr_media |> insert(a.das_mmproj)
        }
    }
    return <- provenance_walk($(s : ModelSpec) => s.official || !empty(s.tts.voice) || key_exists(asr_media, s.file),
                              $(s : ModelSpec; c : ProvEntry) => s.official || !empty(c.url))
}

// ===== ASR: reference tools (paths, parsers, runners, versions) =====

//! "audio-chat" for a chat model that also hears audio (`AsrModelSpec.chat`), else "asr" - the
//! `BenchRun.workload` classifier. A speech-to-text model whose reference is llama-mtmd-cli is "asr".
def asr_workload(spec : AsrModelSpec) : string => spec.chat ? "audio-chat" : "asr"

//! The `BenchRun.engine` name for a reference tool — the tool IS the engine identity here
//! (parakeet-cli lives in the whisper.cpp tree, but the row names what actually ran).
def asr_engine_name(tool : string) : string {
    if (tool == "mtmd") return "llama-mtmd-cli"
    if (tool == "mlx") return "mlx-audio"
    return tool
}

// Box-neutral defaults: every reference lands where setup_asr_rig puts it — the checkouts as
// siblings of the repo root, the venvs inside the repo — so a fresh box needs NO exports
// (the env vars remain the overrides). A laptop-absolute default here is a BRINGUP bug.
def whisper_cpp_root() : string => g_env_prof.whisper_cpp

//! A cmake-built binary under `bin_dir` across layouts: MSVC multi-config (`Release\x.exe`),
//! Ninja/single-config (`x.exe`), Mac/Make (`x`); the bare path when none exists.
def cmake_built_bin(bin_dir, cli : string) : string {
    for (c in [normalize("{bin_dir}/Release/{cli}.exe"),
               normalize("{bin_dir}/{cli}.exe"),
               normalize("{bin_dir}/{cli}")]) {
        if (stat(c).is_valid) {
            return c
        }
    }
    return normalize("{bin_dir}/{cli}")
}

def whisper_cpp_bin(cli : string) : string => cmake_built_bin("{whisper_cpp_root()}/build/bin", cli)

[arch(at="../ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-cpu-references")]
def crispasr_root() : string => g_env_prof.crispasr

//! The CrispASR exe of one build: `gpu` the Metal build (`build/`), else the CPU-only one
//! (`build-cpu/`, Metal OFF) - setup_asr_rig builds both.
[arch(at="../ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-gpu-pairs")]
def crispasr_bin(gpu : bool; cli : string = "crispasr") : string =>
    cmake_built_bin("{crispasr_root()}/{gpu ? "build" : "build-cpu"}/bin", cli)

def marian_root() : string => g_env_prof.marian

//! The patched marian-decoder of the translation reference (setup_asr_rig --refs builds it).
def marian_bin() : string => cmake_built_bin("{marian_root()}/inference/build", "marian-decoder")

//! The translation benches, oracle and patches; these tools run from the repo-root cwd.
def nmt_dir() : string => "modules/dasLLAMA/benchmarks/nmt"

//! A venv's interpreter across layouts — POSIX puts it in bin/, Windows in Scripts/.
def venv_python(venv : string) : string {
    // native separators: cmd parses a bare `foo/Scripts/python.exe` as command `foo` + switches
    let posix = "{venv}/bin/python"
    return normalize(stat(posix).is_valid ? posix : "{venv}/Scripts/python.exe")
}

//! A reference venv's interpreter: the env override when set, else `.venv-<name>` beside the asr benches.
def ref_py(env_py, name : string) : string =>
    normalize(empty(env_py) ? venv_python("modules/dasLLAMA/benchmarks/asr/.venv-{name}") : env_py)

def onnx_py() : string => ref_py(g_env_prof.onnx_py, "onnx")

def nemo_py() : string => ref_py(g_env_prof.nemo_py, "nemo")

def mlx_py() : string => ref_py(g_env_prof.mlx_py, "mlx")

def gigaam_py() : string => ref_py(g_env_prof.gigaam_py, "gigaam")

def nmt_py() : string => ref_py(g_env_prof.nmt_py, "nmt")

//! The Metal twin of mtmd_bin() — the same patched checkout built with Metal ON
//! (setup_asr_rig's build-metal, Apple boxes); "" when absent, and the gpu ref leg skips loudly.
[arch(at="../ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-gpu-pairs")]
def mtmd_bin_metal() : string {
    let c = normalize("../llama.cpp-mtmd-ref/build-metal/bin/llama-mtmd-cli")
    return stat(c).is_valid ? c : ""
}

// The clean CPU-only reference build (LLAMA_CPP_COMMIT in setup_asr_rig, Accelerate ON, Metal OFF, no dasprof)
// patched with patches/mtmd-timing.patch. CPU-only is deliberate: the fast historical mtmd numbers
// rode Metal (GPU) despite the "CPU-only" label — ggml's Conformer audio ops don't route through
// BLAS/AMX, so a genuine CPU encode is ~16 s (and das's optimized scalar Conformer beats it).
def mtmd_bin() : string {
    let env = g_env_prof.mtmd_bin
    if (!empty(env)) {
        return normalize(env)
    }
    return cmake_built_bin("../llama.cpp-mtmd-ref/build-cpu/bin", "llama-mtmd-cli")
}

// The python bench scripts live beside the corpus (asr/); these tools run from the repo-root cwd.
def asr_dir() : string => "modules/dasLLAMA/benchmarks/asr"

// The numeric token immediately before an "ms" token on a whitespace line (whisper.cpp timing lines:
// "whisper_print_timings:  total time =  1234.56 ms"). -1 if none.
def private ms_before_ms_token(line : string) : double {
    let toks <- [for (t in split(line, " ")); t; where !empty(t)]
    for (i in range(length(toks))) {
        if (toks[i] == "ms" && i > 0) {
            return to_double(toks[i - 1])
        }
    }
    return -1.0lf
}

//! whisper.cpp transcribe ms = total time - load time, from the *_print_timings lines. -1 on failure.
def parse_cli_ms(out : string) : double {
    var load = -1.0lf
    var total = -1.0lf
    for (line in split(out, "\n")) {
        if (find(line, "_print_timings") < 0) {
            continue
        }
        if (find(line, "load time") >= 0) {
            load = ms_before_ms_token(line)
        }
        if (find(line, "total time") >= 0) {
            total = ms_before_ms_token(line)
        }
    }
    return (load >= 0.0lf && total >= 0.0lf) ? total - load : -1.0lf
}

//! Best (min) ms over the BENCH lines whose clip basename == `wav_base` (onnx_bench / canary_qwen_bench
//! emit "BENCH\t<model>\t<base>\t<audio_s>\t<rep>\t<ms>\t<speed>"). Also reports the audio seconds. -1 if none.
def parse_bench_best(out, wav_base : string; var audio_s : double&) : double {
    var best = -1.0lf
    audio_s = -1.0lf
    for (line in split(out, "\n")) {
        var inscope c <- split(line, "\t")
        if (length(c) < 6 || c[0] != "BENCH" || c[2] != wav_base) {
            continue
        }
        audio_s = to_double(c[3])
        let ms = to_double(c[5])
        if (ms > 0.0lf && (best < 0.0lf || ms < best)) {
            best = ms
        }
    }
    return best
}

//! The patched llama-mtmd-cli emits "MTMD_TIMING encode_prefill_ms E decode_ms D total_ms T". Returns
//! (total, encode) ms; (-1, -1) if the line is absent.
def parse_mtmd_ms(out : string) : tuple<total : double; encode : double> {
    for (line in split(out, "\n")) {
        if (find(line, "MTMD_TIMING") < 0) {
            continue
        }
        var inscope toks <- [for (t in split(line, " ")); t; where !empty(t)]
        var enc = -1.0lf
        var tot = -1.0lf
        for (i in range(length(toks))) {
            if (toks[i] == "encode_prefill_ms" && i + 1 < length(toks)) {
                enc = to_double(toks[i + 1])
            }
            if (toks[i] == "total_ms" && i + 1 < length(toks)) {
                tot = to_double(toks[i + 1])
            }
        }
        return (total = tot, encode = enc)
    }
    return (total = -1.0lf, encode = -1.0lf)
}

//! The stock build's llama-mtmd-cli sits beside the stock llama-bench (`LLAMA_BENCH_STOCK`);
//! "" in = no stock ref set, "" out = no such sibling on disk — either way the image ref pass
//! skips loudly instead of spawning a missing binary.
def sibling_mtmd(refStock : string) : string {
    if (empty(refStock)) {
        return ""
    }
    for (name in ["llama-mtmd-cli", "llama-mtmd-cli.exe"]) {
        let p = path_join(dir_name(refStock), name)
        if (stat(p).is_valid) {
            return p
        }
    }
    return ""
}

//! The image-chat pair's turn definition, ONE home for both engines: `lcpp_bench --image`'s
//! default question and decode budget, and the driver's llama-mtmd-cli `-p` / `-n`. A second
//! copy would let the two sides silently price different turns.
def image_turn_prompt() : string => "What is in this picture? Answer in one sentence."

//! The image turn's decode budget (tokens), same contract as [[image_turn_prompt]].
def image_turn_steps() : int => 32

//! One image turn's timing split from patched llama-mtmd-cli output, the image-chat ref cell's
//! shape: `enc_ms` sums every "mtmd batch encoding done in N ms" line (one per media chunk),
//! and the MTMD_TIMING tail supplies encode+prefill / decode ms with the position counts, so
//! both engines price prefill and decode as own-positions over own-time. `ok` = both sources
//! present, the counts positive, and encode strictly under encode+prefill (equality would
//! divide a rate by zero); prefill_ms is already net of the encode.
def parse_mtmd_image(out : string) : tuple<ok : bool; enc_ms : double; prefill_ms : double; decode_ms : double; n_prefill : int; n_decode : int> {
    var enc = 0.0lf
    var seen_enc = false
    var ep = -1.0lf
    var dec = -1.0lf
    var np = 0
    var nd = 0
    for (line in split(out, "\n")) {
        let e = find(line, "mtmd batch encoding done in ")
        if (e >= 0) {
            var inscope tail_ <- split(slice(line, e + length("mtmd batch encoding done in ")), " ")
            let v = empty(tail_) ? -1.0lf : to_double(tail_[0])
            if (v > 0.0lf) {   // to_double("") and garbage read 0 - a zero-ms encode is no encode
                enc += v
                seen_enc = true
            }
            continue
        }
        if (find(line, "MTMD_TIMING") < 0) {
            continue
        }
        var inscope toks <- [for (t in split(line, " ")); t; where !empty(t)]
        for (i in range(length(toks) - 1)) {
            if (toks[i] == "encode_prefill_ms") {
                ep = to_double(toks[i + 1])
            } elif (toks[i] == "decode_ms") {
                dec = to_double(toks[i + 1])
            } elif (toks[i] == "n_prefill") {
                np = to_int(toks[i + 1])
            } elif (toks[i] == "n_decode") {
                nd = to_int(toks[i + 1])
            }
        }
    }
    let ok = seen_enc && ep > 0.0lf && dec > 0.0lf && np > 0 && nd > 0 && ep > enc
    return (ok = ok, enc_ms = enc, prefill_ms = ep - enc, decode_ms = dec, n_prefill = np, n_decode = nd)
}

//! whisper.cpp parakeet-cli / whisper-cli — one process per clip (load is ~ms; parse_cli_ms
//! subtracts it regardless). Best over `reps`. Returns the winning command line too — the receipt.
def run_asr_cli(cli, model_path, wav_path : string; threads, reps : int; var cmd_out : string&; gpu : bool = false) : double {
    var args <- [whisper_cpp_bin(cli), "-m", model_path, "-f", wav_path, "-t", "{threads}"]
    if (cli == "whisper-cli") {
        // greedy both modes (the das side is greedy — same search, only the device axis flips);
        // the cpu mode also drops flash (-nf), the gpu mode keeps the tool's flash default
        args |> push_from(gpu ? ["-bs", "1", "-bo", "1"] : ["-bs", "1", "-bo", "1", "-nf"])
    }
    if (!gpu) {
        args |> push("-ng")
    }
    var best = -1.0lf
    cmd_out = argv_line(args)
    for (_rep in range(reps)) {
        let ms = parse_cli_ms(run_capture_argv(args))
        if (ms > 0.0lf && (best < 0.0lf || ms < best)) {
            best = ms
        }
    }
    return best
}

//! One parakeet-cli process over MANY clips (`file0 file1 ...`): the per-file timing blocks
//! repeat the load and ACCUMULATE `total time`, so parse_cli_ms on the full output (last
//! total − load) is the whole-set engine time. A block-count mismatch (an unreadable clip
//! mid-list) discards the rep — a partial cumulative total would mispair. Best over `reps`.
def run_asr_cli_multi(cli, model_path : string; wav_paths : array<string>; threads, reps : int; var cmd_out : string&) : double {
    var args <- [whisper_cpp_bin(cli), "-m", model_path, "-t", "{threads}", "-ng"]
    args |> push_from(wav_paths)
    cmd_out = argv_line(args)
    var best = -1.0lf
    for (_rep in range(reps)) {
        let out = run_capture_argv(args)
        var blocks = 0
        for (line in split(out, "\n")) {
            if (find(line, "_print_timings") >= 0 && find(line, "total time") >= 0) {
                blocks++
            }
        }
        if (blocks != length(wav_paths)) {
            to_log(LOG_WARNING, "run_asr_cli_multi: {blocks}/{length(wav_paths)} files timed - rep discarded\n")
            continue
        }
        let ms = parse_cli_ms(out)
        if (ms > 0.0lf && (best < 0.0lf || ms < best)) {
            best = ms
        }
    }
    return best
}

//! patched llama-mtmd-cli — one process per clip (30B load is heavy; MTMD_TIMING excludes it).
//! Best total over `reps`; `gpu` runs the Metal-ON sibling ([[mtmd_bin_metal]]) at -ngl 99.
def run_asr_mtmd(model_path, mmproj_path, wav_path : string; threads, reps : int;
                 var cmd_out : string&; var encode_out : double&; var text_out : string&; gpu : bool = false) : double {
    var best = -1.0lf
    encode_out = 0.0lf
    text_out = ""
    let args <- [gpu ? mtmd_bin_metal() : mtmd_bin(), "-m", model_path, "--mmproj", mmproj_path, "--audio", wav_path,
                 "-p", "Transcribe the audio.", "--temp", "0", "--jinja", "--reasoning", "off",
                 "-ngl", gpu ? "99" : "0", "-t", "{threads}"]
    cmd_out = argv_line(args)
    for (_rep in range(reps)) {
        let out = run_capture_argv(args)
        let r = parse_mtmd_ms(out)
        if (r.total > 0.0lf && (best < 0.0lf || r.total < best)) {
            best = r.total
            encode_out = max(r.encode, 0.0lf)   // the best rep's already-parsed encode split
            // the transcript is stored on a public row; a log line in it that names the model
            // path spells the home ~ like every other receipt field
            text_out = tilde_home(mtmd_response_text(out))
        }
    }
    return best
}

//! The response body out of a captured llama-mtmd-cli run. The capture MERGES stderr
//! (popen_argv does, by design — same hazard json_array_tail guards for llama-bench), so
//! engine log lines ride the stream; they are dropped by their tag shape (`identifier:` as
//! the first token), the transcript prose never starts that way.
def mtmd_response_text(out : string) : string {
    var inscope parts : array<string>
    for (line in split(out, "\n")) {
        let s = strip(line)
        continue if (empty(s) || find(s, "MTMD_TIMING") >= 0 || mtmd_log_line(s))
        parts |> push(s)
    }
    return join(parts, " ")
}

// the engine-log tag shape: a lowercase identifier ending in ':' as the first token
// (llama_model_loader:, print_info:, main:, ...), or a bare ggml/llama/clip/mtmd prefix
def private mtmd_log_line(s : string) : bool {
    for (p in ["ggml", "llama_", "clip_", "mtmd_", "common_", "build:", "system_info", "encoding audio", "audio slice"]) {
        return true if (starts_with(s, p))
    }
    let sp = find(s, " ")
    let head = sp > 0 ? slice(s, 0, sp) : s
    if (!ends_with(head, ":")) {
        return false
    }
    var tag_shape = true
    peek_data(head) $(bytes) {
        for (i in range(length(bytes) - 1)) {
            let c = int(bytes[i])
            if (!((c >= 'a' && c <= 'z') || is_number(c) || c == '_' || c == '.')) {
                tag_shape = false
                break
            }
        }
    }
    return tag_shape
}

//! One transcription of a CrispASR process: its wall in ms and the transcript it printed.
struct CrispasrRun {
    ms : double
    text : string
}

//! The wall of one `crispasr: transcribed <a>s audio in <t>s (<r>x realtime)` line: the seconds
//! field resolves 10 ms, the realtime factor 0.1 over the exact `samples` count, so the field
//! with the finer relative step answers. -1 when neither field parses.
[arch(at="../ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-cpu-references")]
def crispasr_line_ms(line : string; samples : int) : double {
    var inscope toks <- [for (t in split(strip(line), " ")); t; where !empty(t)]
    var stok = ""
    var rtok = ""
    for (i in range(length(toks))) {
        if (toks[i] == "in" && i + 1 < length(toks) && ends_with(toks[i + 1], "s")) {
            stok = toks[i + 1]
        } elif (toks[i] == "realtime)" && i > 0 && starts_with(toks[i - 1], "(") && ends_with(toks[i - 1], "x")) {
            rtok = toks[i - 1]
        }
    }
    let secs = empty(stok) ? -1.0lf : (try_to_double(chop(stok, 0, length(stok) - 1)) |> unwrap_or(-1.0lf))
    let rtf = empty(rtok) ? -1.0lf : (try_to_double(chop(rtok, 1, length(rtok) - 2)) |> unwrap_or(-1.0lf))
    let rtf_ok = rtf > 0.0lf && samples > 0
    if (secs <= 0.0lf) {
        return rtf_ok ? 1000.0lf * double(samples) / 16000.0lf / rtf : -1.0lf
    }
    return (rtf_ok && 0.05lf / rtf < 0.005lf / secs) ? 1000.0lf * double(samples) / 16000.0lf / rtf : 1000.0lf * secs
}

//! Every transcription out of a captured CrispASR run, in the order the process took its files:
//! a `crispasr: audio: <n> samples` line opens a file, its `transcribed` line times it, and the
//! untagged lines after that are its transcript (the capture merges stderr; stdout is flushed).
def parse_crispasr_runs(out : string) : array<CrispasrRun> {
    var runs : array<CrispasrRun>
    runs |> reserve(8)
    var samples = 0
    var timed = false
    for (line in split(out, "\n")) {
        let s = strip(line)
        continue if (empty(s))
        if (starts_with(s, "crispasr: audio: ")) {
            var inscope toks <- split(s, " ")
            samples = length(toks) > 2 ? (try_to_int(toks[2]) |> unwrap_or(0)) : 0
            timed = false
        } elif (starts_with(s, "crispasr: transcribed ")) {
            let ms = crispasr_line_ms(s, samples)
            timed = ms > 0.0lf
            if (timed) {
                runs |> push(CrispasrRun(ms = ms, text = ""))
            }
        } elif (timed && !starts_with(s, "crispasr") && !mtmd_log_line(s)) {
            let last = length(runs) - 1
            runs[last].text = empty(runs[last].text) ? s : "{runs[last].text} {s}"
        }
    }
    return <- runs
}

//! CrispASR over one clip in one process: `--warmup` transcribes a silence buffer off the clock,
//! then the clip runs `reps` times; the best rep's ms, its transcript in `text_out`. `gpu` runs
//! the Metal build, else the CPU-only build ([[crispasr_bin]]). -1 when a rep went untimed.
[arch(at="../ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-cpu-references")]
def run_asr_crispasr(model_path, wav_path : string; threads, reps : int;
                     var cmd_out : string&; var text_out : string&; gpu : bool = false) : double {
    var args <- [crispasr_bin(gpu), "-m", model_path, "--warmup", "-t", "{threads}"]
    args |> reserve(length(args) + reps)
    for (_rep in range(reps)) {
        args |> push(wav_path)
    }
    cmd_out = argv_line(args)
    var inscope runs <- parse_crispasr_runs(run_capture_argv(args))
    let best = crispasr_best(runs, reps)
    text_out = best.text
    return best.ms
}

//! The fastest of a CrispASR process's `reps` timed runs, its ms and transcript; -1 ms and no text unless every rep timed.
def crispasr_best(runs : array<CrispasrRun>; reps : int) : tuple<ms : double; text : string> {
    if (length(runs) != reps) {
        to_log(LOG_WARNING, "run_asr_crispasr: {length(runs)}/{reps} reps timed - clip discarded\n")
        return (ms = -1.0lf, text = "")
    }
    var best = (ms = -1.0lf, text = "")
    for (r in runs) {
        if (best.ms < 0.0lf || r.ms < best.ms) {
            best = (ms = r.ms, text = r.text)
        }
    }
    return best
}

//! The onnx/nemo bench invocation over a clip set — ONE process for all clips (python model load
//! is expensive, amortize it); the caller parses per-clip rows out with [[parse_bench_best]].
//! The onnx rows ALSO land in [[asr_pybench_out_path]] via --out: parakeet-variant loaders
//! wreck the child's stdout pipe on Windows (~1 byte then EOF while the run continues), so
//! the caller re-reads the file whenever the captured stream carries no rows - onnx only.
//! `device` reaches the nemo script alone (its torch-MPS arm); onnx stays CPU.
[arch(at="../ARCHITECTURE_MEASUREMENT_AUDIO.md#mlx-asr-reference")]
def asr_pybench_args(tool, handle : string; clips : array<string>; threads, reps : int; device : string = "") : array<string> {
    var args : array<string>
    if (tool == "onnx") {
        args <- [onnx_py(), "{asr_dir()}/onnx_bench.py", "--variant", handle, "--out", asr_pybench_out_path()]
    } elif (tool == "mlx") {
        args <- [mlx_py(), "{asr_dir()}/mlx_asr_bench.py", "--variant", handle]
    } else {
        args <- [nemo_py(), "{asr_dir()}/canary_qwen_bench.py"]
    }
    if (tool == "nemo" && !empty(device)) {
        args |> push_from(["--device", device])
    }
    args |> push_from(["--threads", "{threads}", "--reps", "{reps}"])
    for (c in clips) {
        args |> push_from(["--wav", "{asr_corpus_dir()}{c}"])
    }
    return <- args
}

def asr_pybench_out_path() : string => "{asr_dir()}/_pybench_rows.txt"

[arch(at="../ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-gpu-pairs")]
def asr_gpu_pair_tool(tool : string) : bool =>
    tool == "whisper-cli" || tool == "mtmd" || tool == "nemo" || tool == "crispasr"

//! A reference that runs on the Apple GPU alone - its one row is the GPU leg, paired with
//! whatever das legs the family serves, and a box without Metal has no row for it.
[arch(at="../ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-gpu-pairs")]
def asr_gpu_only_tool(tool : string) : bool => tool == "mlx"

//! The mlx-lm reference's argv: the MLX venv over `benchmarks/mlx/mlx_lm_bench.py` in llama-bench's
//! shape (prompt, generated tokens, trials), plus the batched row when `npl` is past one.
def mlx_lm_bench_args(repo : string; plen, ngen, reps, npl : int) : array<string> {
    var args <- [mlx_py(), "modules/dasLLAMA/benchmarks/mlx/mlx_lm_bench.py", "--model", repo,
                 "-p", "{plen}", "-n", "{ngen}", "-r", "{reps}"]
    if (npl > 1) {
        args |> push_from(["--npl", "{npl}"])
    }
    return <- args
}

//! The mlx-lm bench's `ROW <test> <tok/s> <stddev>` lines as (test, rate, stddev); a line of
//! any other shape, or a rate that is not a positive number, is not a row.
def mlx_lm_rows(out : string) : array<tuple<test : string; tok_s : double; stddev : double>> {
    var rows : array<tuple<test : string; tok_s : double; stddev : double>>
    for (line in split(out, "\n")) {
        var inscope c <- split(strip(line), "\t")
        continue if (length(c) != 4 || c[0] != "ROW")
        let rate = try_to_double(c[2])
        let sd = try_to_double(c[3])
        continue if (!(rate |> is_ok) || !(sd |> is_ok) || (rate |> unwrap) <= 0.0lf)
        rows |> push((test = c[1], tok_s = rate |> unwrap, stddev = sd |> unwrap))
    }
    return <- rows
}

//! The record run's exit verdict: any FAILED cell reds the run, and a run that measured
//! ZERO cells reds too — every selected cell skipping or declining is never a green board.
def records_run_verdict(nfailed, cells : int) : tuple<rc : int; msg : string> {
    if (nfailed > 0) {
        return (rc = 1, msg = "{nfailed} FAILED cell(s)")
    }
    if (cells == 0) {
        return (rc = 1, msg = "ZERO cells measured - every selected cell skipped or declined; an empty run is never a green board")
    }
    return (rc = 0, msg = "")
}

// ===== Reference-engine version capture (B4 — never hand-typed) =====

// 9-hex short commit of the git checkout containing `path`; "" when not a checkout
def git_commit_at(path : string) : string {
    let out = run_capture("git -C \"{path}\" rev-parse --short=9 HEAD 2>&1", true)
    if (length(out) != 9) {
        return ""
    }
    var hex = true
    peek_data(out) $(arr) {
        for (b in arr) {
            let c = int(b)
            hex = hex && (is_number(c) || (c >= 'a' && c <= 'f'))
        }
    }
    return hex ? out : ""
}

// -uno: tracked modifications only — untracked files (.dlim caches, our .sha sidecars) don't
// change what was built, and counting them would taint every reference tree as dirty
def private git_dirty_at(path : string) : bool =>
    !empty(strip(run_capture("git -C \"{path}\" status --porcelain -uno 2>&1", false)))

//! Version line for the whisper.cpp checkout (whisper-cli AND parakeet-cli — one tree). A dirty
//! tree taints the identity loudly: nobody can rebuild "+dirty".
def whisper_cpp_versions() : string => checkout_versions("whisper.cpp", whisper_cpp_root())

//! Version line for the CrispASR checkout - both of its builds (Metal and CPU-only) are one tree.
def crispasr_versions() : string => checkout_versions("CrispASR", crispasr_root())

//! `<name> @ <commit>` for an unpatched reference checkout; "" when `root` is not one. A dirty
//! tree taints the identity loudly: nobody can rebuild "+dirty".
def private checkout_versions(name, root : string) : string {
    let commit = git_commit_at(root)
    if (empty(commit)) {
        return ""
    }
    if (git_dirty_at(root)) {
        to_log(LOG_WARNING, "dasLLAMA bench: {root} has uncommitted changes - reference identity is DIRTY\n")
        return "{name} @ {commit}+dirty"
    }
    return "{name} @ {commit}"
}

//! Version line for a patched mtmd build: base commit + the patch file's content hash. The
//! checkout is EXPECTED dirty (the patch is applied); the patch sha is what makes that ok.
//! `bin` "" = the dedicated CPU ref build ([[mtmd_bin]]); pass another llama-mtmd-cli path
//! (the stock build) to stamp that checkout instead.
def mtmd_versions(bin : string = "") : string {
    let commit = git_commit_at(dir_name(empty(bin) ? mtmd_bin() : bin))
    let ptag = patch_tag("{asr_dir()}/patches", "mtmd-timing.patch")
    return empty(commit) ? "llama.cpp + {ptag}" : "llama.cpp @ {commit} + {ptag}"
}

//! the patch `name` under `dir` as a version tag: its name and the first 8 hex of its sha256, `(unhashed)` where unread
def private patch_tag(dir, name : string) : string {
    let patch = file_identity("{dir}/{name}", "patch")
    return empty(patch.sha256) ? "{name}(unhashed)" : "{name}@{slice(patch.sha256, 0, 8)}"
}

//! `Mozilla translations @ <commit>` plus both marian patches' hashes; "" when the checkout is absent.
def marian_versions() : string {
    let commit = git_commit_at(marian_root())
    return "" if (empty(commit))
    let tags <- [for (name in ["marian-oracle.patch", "marian-sentencepiece.patch"]); patch_tag("{nmt_dir()}/patches", name)]
    return "Mozilla translations @ {commit} + {join(tags, " + ")}"
}

//! The `VERSIONS` line of a venv probe's stdout - the probe's stderr (a package's import-time
//! warning) never reaches the field.
def private py_versions(py, imports, fields : string) : string =>
    ref_versions_line(run_capture("{py} -c \"{imports}; print('VERSIONS' + chr(9) + {fields})\"", false))

def onnx_versions() : string =>
    py_versions(onnx_py(), "import onnx_asr, onnxruntime",
        "'onnx-asr', getattr(onnx_asr, '__version__', '?'), '/ onnxruntime', onnxruntime.__version__, '(requirements-onnx.txt)'")

def nemo_versions() : string =>
    py_versions(nemo_py(), "import nemo, torch", "'nemo', nemo.__version__, '/ torch', torch.__version__, '(requirements-nemo.txt)'")

def mlx_versions() : string =>
    py_versions(mlx_py(), "from importlib.metadata import version as v",
        "'mlx-audio', v('mlx-audio'), '/ mlx-lm', v('mlx-lm'), '/ mlx', v('mlx'), '(requirements-mlx.txt)'")

//! The version line for one reference tool — dispatch by catalog tool name.
def asr_tool_versions(tool : string) : string {
    if (tool == "parakeet-cli" || tool == "whisper-cli") {
        return whisper_cpp_versions()
    }
    if (tool == "mtmd") {
        return mtmd_versions()
    }
    if (tool == "crispasr") {
        return crispasr_versions()
    }
    if (tool == "onnx") {
        return onnx_versions()
    }
    if (tool == "nemo") {
        return nemo_versions()
    }
    if (tool == "mlx") {
        return mlx_versions()
    }
    return ""
}

// ===== ASR: the LibriSpeech dictation set (setup_asr_rig --libri) =====

//! The dictation set's corpus-relative wav paths, sorted — exactly 25 or empty (a partial
//! fetch would sum a different set on each side of a pair; the legs skip with a warning).
def libri_wavs() : array<string> {
    var out : array<string>
    dir("{asr_corpus_dir()}librispeech") $(name : string) {
        if (name |> ends_with(".wav")) {
            out |> push("librispeech/{name}")
        }
    }
    if (length(out) != 25) {
        out |> clear()
        return <- out
    }
    sort(out)
    return <- out
}

//! The one BenchTest key both sides of the LibriSpeech aggregate record under: total
//! best-of-reps ms over the 25 clips (+ total audio seconds) — the dictation stat is a
//! whole-set number, never 25 table rows.
def libri_test_key() : string => "asr:librispeech25"

// ===== TTS: the synthesis cells (lcpp_bench --tts) and their package references =====

//! The sentences a TTS cell synthesizes from the head of the g2p corpus - the reference instrument's own default.
let TTS_BENCH_SENTENCES = 20

//! Best-of passes per sentence, both engines - the reference instrument's own default.
let TTS_BENCH_REPS = 3

//! One TTS model of the board: its GGUF and its `model_specs()` row's TTS cell.
struct TtsModelSpec {
    display : string   // the board's model label
    file : string      // the GGUF under models_dir()
    voice : string     // the das voice; the reference takes the same name
    ref : string       // the model's name in harness/tts_ref_bench.py
    package : string   // the torch-engine reference row's `engine`
    torch_gpu : bool   // the package serves a torch GPU device
}

//! The TTS board: a view over the `model_specs()` rows whose `tts.voice` is set.
def tts_catalog() : array<TtsModelSpec> {
    var inscope specs <- model_specs()
    return <- [for (s in specs); TtsModelSpec(display = s.tts.display, file = s.file, voice = s.tts.voice, ref = s.tts.ref,
                                               package = s.tts.package, torch_gpu = s.tts.torch_gpu); where !empty(s.tts.voice)]
}

//! The catalog row whose GGUF is `path`'s file; an empty `file` back = no row.
def tts_spec_of(path : string) : TtsModelSpec {
    let name = base_name(path)
    var inscope cat <- tts_catalog()
    for (s in cat) {
        return s if (s.file == name)
    }
    return TtsModelSpec()
}

//! The GPU seats' engage verdict over a TTS cell, from each seat's call and serve deltas: `none`
//! where no seat served, `all` where every seat a call reached served every call, else `partial`
//! - some chunk fell back to the CPU chain, so the cell is neither a CPU row nor a GPU one.
def tts_seat_verdict(calls, served : array<int>) : string {
    var any_served = false
    var every = true
    for (c, s in calls, served) {
        any_served = any_served || s > 0
        every = every && s == c
    }
    return !any_served ? "none" : (every ? "all" : "partial")
}

def tts_row_backend(gpu : bool; verdict : string; cuda_served : bool) : string {
    //! a TTS das row's backend: metal on the Metal arm, under an `all` verdict the discrete home that served
    //! (cuda or vulkan), else cpu
    return "metal" if (gpu)
    return "cpu" if (verdict != "all")
    return cuda_served ? "cuda" : "vulkan"
}

//! The one test key both engines record a TTS cell under: the sentence count and the voice.
def tts_test_key(sentences : int; voice : string) : string => "tts:g2p{sentences}@{voice}"

//! The test key's sentence-set label as the reference prints it in its BENCH row.
def tts_bench_label(sentences : int) : string => "g2p{sentences}"

def tts_py() : string => ref_py(g_env_prof.tts_py, "tts")

//! The reference row's `engine`: mlx-audio for the MLX ports, the family's package otherwise.
def tts_ref_engine(spec : TtsModelSpec; mlx : bool) : string => mlx ? "mlx-audio" : spec.package

//! The reference invocation over the corpus head - one model a process; `mlx` runs the MLX
//! ports from the mlx venv, else the packages from the tts venv on torch `device`.
def tts_ref_args(spec : TtsModelSpec; mlx : bool; device : string; sentences, passes, threads : int) : array<string> {
    var args <- [mlx ? mlx_py() : tts_py(), "modules/dasLLAMA/harness/tts_ref_bench.py",
                 "--models", "{spec.ref}:{spec.voice}", "--limit", "{sentences}", "--passes", "{passes}",
                 "--threads", "{threads}"]
    args |> push_from(mlx ? ["--engine", "mlx"] : ["--device", device])
    return <- args
}

//! The `VERSIONS` line a reference prints - the packages the run took; "" when absent.
def ref_versions_line(out : string) : string {
    for (line in split(out, "\n")) {
        return strip(slice(line, 9)) if (starts_with(line, "VERSIONS\t"))
    }
    return ""
}

// ===== Public bench records (schema: modules/dasLLAMA/METHODOLOGY.md "The record") =====

//! One measured test row, keyed in `BenchRun.tests` by the llama-bench test name
//! ("pp512", "tg128", ...) for LLM runs, or by clip ("asr:jfk.wav") for ASR runs.
//! LLM: mean tok/s over the timed reps ± sample stdev (higher is better).
//! ASR: best-of-reps transcribe wall ms + the clip's audio seconds (lower ms is better).
struct BenchTest {
    @optional tok_s : double
    @optional stddev : double
    @optional ms : double
    @optional audio_s : double
    @optional encode_ms : double   // ASR encode split of the best rep, where the engine reports one
    // the ASR transcript. A duration alone cannot distinguish "faster" from "decoded fewer
    // tokens", and under fast-math that is exactly the ambiguity — so the row carries the text
    // the timing came from, and two rows can be diffed rather than trusted.
    @optional text : string
}

//! One input file a run read, pinned by content hash. `sha256` comes from the `.sha` sidecar
//! rail ([[file_identity]]) so two boxes claiming "the same" gguf/clip are provably the same
//! bytes — or provably not.
struct InputFile {
    role : string            // "weights" | "mmproj" | "clip"
    name : string            // basename as the catalog knows it
    sha256 : string
    bytes : int64
}

//! One engine × backend × flavor run on one box — a first-class record. das and reference runs
//! are siblings in the same store; pairing and ratios are derived at render time, never stored.
//! `cmd` is the reproduction receipt: the exact invocation that produced the numbers.
struct BenchRun {
    engine : string          // "das" | the reference engine's stored name (pinned by tests/test_bench_records_schema.das) | ASR references ("whisper-cli", "parakeet-cli", "llama-mtmd-cli", "onnx", "nemo")
    backend : string         // "cpu" | "metal" | "vulkan" | "cuda"
    flavor : string          // das: "tuned" | "accel" (+AMX tier); reference build flavor: "stock" | "clean-cpu"
    box : string
    threads : int
    date : string            // YYYY-MM-DD
    cmd : string
    hardware : HardwareInfo
    tests : table<string; BenchTest>
    @optional workload : string // "" = text LLM; "asr" | "audio-chat" | "image-chat" — selects the tests-key shape
    @optional source : string   // "official" | "community" — stamped by the store driver, not the tool
    @optional sha : string      // engine commit (das: git HEAD; reference: build_commit)
    @optional version : string  // das release version
    @optional dasllama_version : int // dasLLAMA's own release counter (das rows only) — the
                                // sidecar-exchange roster key; see dasllama_version.das
    @optional versions : string // reference-tool version line (venv package pins, patch sha) — see B4
    @optional tune : string     // das gen-kernel stamp provenance — required for reproducibility
    @optional tune_sha : string // sha256 of the tune sidecar the exe shipped with — the sidecar
                                // GENERATION; rows across generations are not comparable
    @optional noise : string    // the mint's noise verdict from the sidecar provenance ("ok" |
                                // "overridden") — an overridden mint shows on the board, not only in the sidecar
    @optional parity : string   // "ok" = the model's pinned parity pregate (lcpp_bench --parity)
                                // matched its frozen fixture token-for-token on this box before
                                // its cells ran — stamped by the board driver on das rows
    @optional exec_fmt : string // what this engine EXECUTES for this file (weight formats per site
                                // class + activation/scale treatment) — the apples-to-apples receipt;
                                // das derives it from the loaded Model, reference rows from flavor
    @optional env : string      // the arming environment `cmd` was run under — see [[bench_env_line]].
                                // Load-bearing: most GPU/tier levers arm via env, so a `cmd` alone
                                // does NOT reproduce a row and two configs can look identical
    @optional files : array<InputFile> // every input the run read (weights, mmproj, clips)
    @optional comment : string  // merged from records/annotations.json by gen_site_records —
                                // never written by sweep tools, so re-sweeps cannot wipe it
    @optional void_clips : string // merged from annotations like `comment`, and written by the
                                  // recorder's outlier pass: clips whose cross-engine ratio is
                                  // meaningless (no-win render)
    @optional held : string       // merged from annotations like `comment`: the ledger row that
                                  // keeps this row off the board; the row stays in the records
}

// Every env var the dasLLAMA engine + the tune rail consult. Capturing the WHOLE set (not a curated
// "interesting" subset) is deliberate: an unrecorded var is exactly how two different configs come
// to look like the same row.
//! The environment a benchmark row records: every DASLLAMA_ name in it is a registered knob (`registered_env_names`)
let BENCH_ENV_VARS = fixed_array(
    "DAS_JOBQUE_AFFINITY", "DAS_JOBQUE_TEAM_RANK_GATE", "DAS_JOBQUE_THREADS",
    "DAS_TUNE_MANIFEST", "DAS_TUNE_MODE",
    "DASLLAMA_ACCEL", "DASLLAMA_ACCEL_F16", "DASLLAMA_ACCEL_F16_STRIPS", "DASLLAMA_ACCEL_MIN_MMAC",
    "DASLLAMA_ACCEL_MIN_NTOK", "DASLLAMA_ALLOW_INTERP_LOAD", "DASLLAMA_BATCH_GRID_2D",
    "DASLLAMA_BENCH_VERBOSE", "DASLLAMA_BOX", "DASLLAMA_CALLER_PRIO", "DASLLAMA_CM2_TILE", "DASLLAMA_CONV_PROF",
    "DASLLAMA_COOPMAT", "DASLLAMA_CPU", "DASLLAMA_CPU_PREFILL", "DASLLAMA_EXPERT_REUSE",
    "DASLLAMA_FUSED_DECODE", "DASLLAMA_GPU", "DASLLAMA_GPU_HEAT", "DASLLAMA_GPU_MIN_CTX",
    "DASLLAMA_GPU_MOE_SPLIT", "DASLLAMA_GPU_MOE_STREAM", "DASLLAMA_GPU_NAME", "DASLLAMA_GPU_PROF",
    "DASLLAMA_GPU_VRAM_MB", "DASLLAMA_IMAGE", "DASLLAMA_METAL_ATTN", "DASLLAMA_METAL_ATTN_D",
    "DASLLAMA_METAL_ATTN_SINGLE", "DASLLAMA_METAL_BATCH_CONCURRENT", "DASLLAMA_METAL_BATCH_FUSE",
    "DASLLAMA_METAL_BATCH_GEMM_MIN", "DASLLAMA_METAL_BATCH_MM", "DASLLAMA_METAL_BATCH_MV",
    "DASLLAMA_METAL_BATCH_MV8", "DASLLAMA_METAL_BATCH_NCB", "DASLLAMA_METAL_BATCH_PIPE",
    "DASLLAMA_METAL_BATCH_SK", "DASLLAMA_METAL_DECODE_CONCURRENT", "DASLLAMA_METAL_DECODE_SKIP",
    "DASLLAMA_METAL_FUSE", "DASLLAMA_METAL_GEMV_TG", "DASLLAMA_METAL_HAZARD_PARANOID",
    "DASLLAMA_METAL_HAZARD_STRICT", "DASLLAMA_METAL_KQ_B8", "DASLLAMA_METAL_KV_MIRROR_MB",
    "DASLLAMA_METAL_MULMM", "DASLLAMA_METAL_NCB",
    "DASLLAMA_METAL_PF_CAPTURE", "DASLLAMA_METAL_PIPE_DEBUG", "DASLLAMA_METAL_PREFILL_SKIP",
    "DASLLAMA_METAL_SCHED", "DASLLAMA_METAL_SPEC",
    "DASLLAMA_METAL_UNRETAINED",
    "DASLLAMA_MM_SMALL", "DASLLAMA_MODELS_DIR", "DASLLAMA_MTP_DEBUG", "DASLLAMA_NOISY",
    "DASLLAMA_OS", "DASLLAMA_PIN_BACKEND", "DASLLAMA_PIN_PREFILL", "DASLLAMA_PREFETCH",
    "DASLLAMA_RAM_GB", "DASLLAMA_THREADS", "DASLLAMA_TRUTH_REFRESH",
    "DASLLAMA_VK_FA", "DASLLAMA_VK_HAZARD_PARANOID", "DASLLAMA_VK_HAZARD_TRACE",
    "DASLLAMA_VK_IMPORT", "DASLLAMA_VK_KV32", "DASLLAMA_VK_MEMPRIO", "DASLLAMA_VK_NROW_BISECT", "DASLLAMA_VK_REBAR",
    "DASLLAMA_VK_XFERQ")

// quote on anything a shell reads as syntax, not just spaces — full cross-shell escaping is not
// well-defined (cmd and POSIX disagree on the rules), so widen the trigger rather than pretend
def private shell_quote(s : string) : string {
    var bare = !empty(s)
    peek_data(s) $(arr) {
        for (b in arr) {
            let c = int(b)
            bare = bare && (is_alpha(c) || is_number(c) || c == '_' || c == '.' || c == '/'
                || c == '\\' || c == ':' || c == '=' || c == '-' || c == '+' || c == ',')
        }
    }
    return bare ? s : "\"{s}\""
}

//! The run's REAL invocation, from the process argv — binary, interpreter flags, script and args
//! alike. Not a reconstruction: a rebuilt `-- {parsed args}` string loses the binary actually used
//! and silently drops anything the arg parser did not model.
def bench_cmd_line() : string => argv_receipt(get_command_line_arguments())

//! One argv as the receipt a public row carries: every element shell-quoted where it must be,
//! every home directory spelled `~` outside the quotes so a shell still expands it - the same
//! rule [[argv_line]] and [[bench_env_line]] apply.
[arch(at="../ARCHITECTURE_MEASUREMENT.md#one-benchmark-rig")]
def argv_receipt(args : array<string>) : string {
    var parts <- [for (a in args); tilde_outside_quotes(a, shell_quote(a) != a)]
    let line = join(parts, " ")
    delete parts
    return line
}

//! The set members of [[BENCH_ENV_VARS]] that are actually set, as a copy-pasteable `K=V ...`
//! prefix with every home directory spelled `~`. Pair with [[bench_cmd_line]] and the row
//! reproduces exactly.
[arch(at="../ARCHITECTURE_MEASUREMENT.md#one-benchmark-rig")]
def bench_env_line() : string {
    var parts <- [for (name in BENCH_ENV_VARS); env_receipt_part(name); where env_is_set(name)]
    let line = join(parts, " ")
    delete parts
    return line
}

// one `K=V` of the env receipt, the value read once
def private env_receipt_part(name : string) : string {
    let value = env_value_of(name)
    return "{name}={tilde_outside_quotes(value, shell_quote(value) != value)}"
}

//! One GGUF's identity plus every run measured against it. `gguf` (the exact filename) is the
//! store's primary key — it pins weights and quant.
struct BenchModel {
    gguf : string
    runs : array<BenchRun>
    @optional arch : string
    @optional quant : string
    @optional params_b : double    // total parameters, from llama-bench's model_n_params
    @optional active_b : double    // per-token active parameters (MoE-aware), from Config geometry
    @optional size_bytes : int64
    @optional note : string        // board caveat for this model (quant substitution, capability gap)
}

//! One hand-authored annotation (records/annotations.json): an honest note merged onto matching
//! records at site-gen time. Lives OUTSIDE the sweep output on purpose — re-profiling regenerates
//! the stores, and a comment explaining an anomaly must survive that. `gguf` alone annotates the
//! model (its `note`); any selector present narrows it to matching runs (their `comment`).
struct BenchAnnotation {
    gguf : string
    @optional box : string
    @optional engine : string
    @optional backend : string
    @optional flavor : string
    @optional workload : string
    comment : string
    @optional void_clips : string  // comma-separated test names whose cross-engine ratio this
                                   // note declares meaningless (ref behavior difference) - an audio
                                   // run's clips, an image-chat run's `img:<cell>`; the site renders
                                   // no win for them
    @optional held : string        // the ledger row that keeps the selected runs off the board
                                   // (a broken test is ledgered, not shown); the rows stay recorded
}

def annotations_path() : string => "modules/dasLLAMA/performance/records/annotations.json"

def read_annotations(var out : array<BenchAnnotation>) : bool {
    let path = annotations_path()
    if (!stat(path).is_valid) {
        return false
    }
    return sscan_json(fread(path), out)
}

def private anno_is_model_level(a : BenchAnnotation) : bool =>
    empty(a.box) && empty(a.engine) && empty(a.backend) && empty(a.flavor) && empty(a.workload)

def private anno_matches_run(a : BenchAnnotation; r : BenchRun) : bool =>
    key_selects(RunKey(box = a.box, engine = a.engine, backend = a.backend, flavor = a.flavor, workload = a.workload),
                RunKey(box = r.box, engine = r.engine, backend = r.backend, flavor = r.flavor, workload = r.workload))

//! Merge annotations onto the models they describe: model-level entries set `note`, run-level
//! entries set `comment` on every matching run. In-order application — a later, more specific
//! entry overwrites an earlier one where both match.
def apply_annotations(var models : array<BenchModel>; annos : array<BenchAnnotation>) {
    for (a in annos) {
        for (m in models) {
            if (m.gguf != a.gguf) {
                continue
            }
            if (anno_is_model_level(a)) {
                m.note = a.comment
            } else {
                for (r in m.runs) {
                    if (anno_matches_run(a, r)) {
                        r.comment = a.comment
                        if (!empty(a.void_clips)) {
                            r.void_clips = a.void_clips
                        }
                        if (!empty(a.held)) {
                            r.held = a.held
                        }
                    }
                }
            }
        }
    }
}

//! The audio length of every clip a model's runs of one workload recorded, keyed by the test name
//! past its workload prefix - the smallest positive `audio_s` any run wrote, since a run that
//! rounds (199 for 198.73) must never win. A reference row records no length, so it reads its
//! clips' lengths here.
def clip_lengths(models : array<BenchModel>; gguf, workload : string) : table<string; double> {
    var out : table<string; double>
    let prefix = audio_test_prefix(workload)
    for (m in models) {
        continue if (m.gguf != gguf)
        for (r in m.runs) {
            continue if (r.workload != workload)
            for (k, t in keys(r.tests), values(r.tests)) {
                borrow_clip_length(out, prefix, k, t.audio_s)
            }
        }
    }
    return <- out
}

//! One audio run's clip rates: each clip's best wall over its audio seconds - the run's own
//! `audio_s`, else the length `lengths` borrowed from the model's other runs (`rate_clip`).
def run_clip_rates(r : BenchRun; lengths : table<string; double>) : table<string; double> {
    let prefix = audio_test_prefix(r.workload)
    var rates : table<string; double>
    for (k, t in keys(r.tests), values(r.tests)) {
        if (k |> starts_with(prefix)) {
            rate_clip(rates, lengths, slice(k, length(prefix)), t.ms, t.audio_s)
        }
    }
    return <- rates
}

//! The clips of one audio run the outlier rule voids (`audio_outlier_clips`) over its clip rates
//! (`run_clip_rates`); a clip with no length is not rated.
def run_outlier_clips(r : BenchRun; lengths : table<string; double>) : array<string> {
    var inscope rates <- run_clip_rates(r, lengths)
    return <- audio_outlier_clips(rates)
}

//! The recorder's outlier pass over one audio run as it lands: every clip the rule flags is
//! re-measured once through `again` (its fresh test, `ms` 0 when the re-measure produced none),
//! and the clips still flagged after that land in the run's `void_clips`, each with a warning
//! that names the rate against the run's median. Returns the voided clips.
def void_outlier_clips(var r : BenchRun; lengths : table<string; double>; what : string;
                       again : block<(clip : string) : BenchTest>) : array<string> {
    let prefix = audio_test_prefix(r.workload)
    var flagged <- run_outlier_clips(r, lengths)
    for (clip in flagged) {
        let was = r.tests?["{prefix}{clip}"]?.ms ?? 0.0lf
        to_log(LOG_WARNING, "gen_bench_records: {what} {clip} = {was:.0f} ms runs past {AUDIO_OUTLIER_RATE_MULT:.0f}x the run's median rate - re-measuring once\n")
        let fresh = invoke(again, clip)
        if (fresh.ms > 0.0lf) {
            r.tests |> insert("{prefix}{clip}", fresh)
        }
    }
    delete flagged
    var voided <- run_outlier_clips(r, lengths)
    if (!empty(voided)) {
        r.void_clips = join(voided, ",")
        for (clip in voided) {
            let ms = r.tests?["{prefix}{clip}"]?.ms ?? 0.0lf
            to_log(LOG_WARNING, "gen_bench_records: VOID {what} {clip} = {ms:.0f} ms after the re-measure - still past {AUDIO_OUTLIER_RATE_MULT:.0f}x the run's median rate; the clip's ratio is withheld on the board (void_clips)\n")
        }
    }
    return <- voided
}

//! True on a macOS box — the gate for Metal cells in the record driver.
def is_apple_box : bool => !is_windows() && run_capture("uname -s", true) == "Darwin"

//! The official per-box record store the site build merges.
def bench_records_path : string => "modules/dasLLAMA/performance/records/{box_name()}.json"

//! Every per-box store under records/, STRICT: ``records/{box}.json`` only — a dotted stem is
//! a tune archive, ``annotations.json`` is the hand-note overlay, ``_``-prefixed is scratch.
//! The ONE lister both generators use; two copies drifted on the ``_`` rule once already.
def list_record_stores(root : string = "modules/dasLLAMA/performance/records") : array<string> {
    var out : array<string>
    dir(root) $(fn) {
        if (ends_with(fn, ".json") && !starts_with(fn, "_")) {
            let stem = slice(fn, 0, length(fn) - length(".json"))
            if (stem != "annotations" && find(stem, ".") < 0) {
                out |> push("{root}/{fn}")
            }
        }
    }
    sort(out)
    return <- out
}

def read_bench_records(path : string; var models : array<BenchModel>) : bool {
    if (!stat(path).is_valid) {
        return false
    }
    return sscan_json(fread(path), models)
}

def write_bench_records(path : string; models : array<BenchModel>) : bool =>
    write_records_text(path, sprint_json(models, true))

//! One record file, written whole; false (and a log line) when the path cannot be opened -
//! a caller writing several artifacts fails on the first, never reports a partial set as written.
def write_records_text(path : string; text : string) : bool {
    let wrote = fwrite(path, text)
    if (!wrote) {
        to_log(LOG_ERROR, "dasLLAMA bench: could not open {path} for writing - records NOT persisted\n")
    }
    return wrote
}

//! Update-or-insert one run; the identity is (box, engine, backend, flavor, workload) — a
//! re-measure replaces its row in place (fresh date/sha), never appends a superseded copy.
def upsert_bench_run(var runs : array<BenchRun>; var r : BenchRun) {
    for (c in runs) {
        if (c.box == r.box && c.engine == r.engine && c.backend == r.backend
                && c.flavor == r.flavor && c.workload == r.workload) {
            delete c
            c <- r
            return
        }
    }
    runs |> emplace(r)
}

//! Merge one incoming model (e.g. a --json-path cell from lcpp_bench) into the store: identity
//! fields refresh when the incoming side knows them, runs upsert per (box, engine, backend, flavor).
def upsert_bench_model(var models : array<BenchModel>; var incoming : BenchModel) {
    for (m in models) {
        if (m.gguf == incoming.gguf) {
            if (!empty(incoming.arch)) {
                m.arch = incoming.arch
            }
            if (!empty(incoming.quant)) {
                m.quant = incoming.quant
            }
            if (incoming.params_b > 0.0lf) {
                m.params_b = incoming.params_b
            }
            if (incoming.active_b > 0.0lf) {
                m.active_b = incoming.active_b
            }
            if (incoming.size_bytes > 0l) {
                m.size_bytes = incoming.size_bytes
            }
            if (!empty(incoming.note)) {
                m.note = incoming.note
            }
            for (i in range(length(incoming.runs))) {
                upsert_bench_run(m.runs, incoming.runs[i])
            }
            return
        }
    }
    models |> emplace(incoming)
}

// ===== Oracle mode (gen_bench_records --oracle: the stored rows re-verify against fresh cells) =====

//! Worst-case cell verdict of an oracle comparison — ``fail`` drives the nonzero exit.
enum OracleVerdict {
    ok
    warn
    fail
}

def oracle_verdict_str(v : OracleVerdict) : string =>
    v == OracleVerdict.fail ? "FAIL" : (v == OracleVerdict.warn ? "WARN" : "OK")

//! Gate a fresh das run against its stored row, one line per stored tok/s test key. One-sided:
//! a drop past ``fail_pct`` fails, past ``warn_pct`` warns; a gain reports (flagged as
//! suspicious past ``fail_pct``, but never failed). A stored key missing from the fresh run —
//! and a stored row with no tok/s tests at all — is a fail: the stored row is the coverage
//! contract. Returns the worst verdict across keys.
def oracle_compare(fresh, stored : BenchRun; warn_pct, fail_pct : double; var lines : array<string>) : OracleVerdict {
    var worst = OracleVerdict.ok
    var compared = 0
    var tkeys <- [for (k in keys(stored.tests)); k]
    sort(tkeys)
    for (k in tkeys) {
        let s_tok = stored.tests?[k]?.tok_s ?? 0.0lf
        if (s_tok <= 0.0lf) {
            // ms-shaped (ASR): the SAME one-sided gate, mirrored — for a duration, worse is HIGHER,
            // so the regression side is +delta. A row with neither metric stays uncomparable.
            let s_ms = stored.tests?[k]?.ms ?? 0.0lf
            if (s_ms <= 0.0lf) {
                continue
            }
            compared++
            let f_ms = fresh.tests?[k]?.ms ?? 0.0lf
            if (f_ms <= 0.0lf) {
                lines |> push("{k} MISSING from the fresh run (stored {s_ms:.1f} ms)")
                worst = OracleVerdict.fail
                continue
            }
            let d_ms = (f_ms - s_ms) * 100.0lf / s_ms
            var vm = OracleVerdict.ok
            if (d_ms > fail_pct) {
                vm = OracleVerdict.fail
            } elif (d_ms > warn_pct) {
                vm = OracleVerdict.warn
            }
            let note_ms = (vm == OracleVerdict.ok && d_ms < -fail_pct) ? " (suspicious gain - verify the cell)" : ""
            let sign_ms = d_ms < 0.0lf ? "" : "+"
            lines |> push("{k} {f_ms:.1f} vs {s_ms:.1f} ms ({sign_ms}{d_ms:.1f}%) {oracle_verdict_str(vm)}{note_ms}")
            if (int(vm) > int(worst)) {
                worst = vm
            }
            continue
        }
        compared++
        let f_tok = fresh.tests?[k]?.tok_s ?? 0.0lf
        if (f_tok <= 0.0lf) {
            lines |> push("{k} MISSING from the fresh run (stored {s_tok:.1f})")
            worst = OracleVerdict.fail
            continue
        }
        let s_sd = stored.tests?[k]?.stddev ?? 0.0lf
        let delta = (f_tok - s_tok) * 100.0lf / s_tok
        var v = OracleVerdict.ok
        if (delta < -fail_pct) {
            v = OracleVerdict.fail
        } elif (delta < -warn_pct) {
            v = OracleVerdict.warn
        }
        let note = (v == OracleVerdict.ok && delta > fail_pct) ? " (suspicious gain - verify the cell)" : ""
        let sign = delta < 0.0lf ? "" : "+"
        lines |> push("{k} {f_tok:.1f} vs {s_tok:.1f}±{s_sd:.1f} ({sign}{delta:.1f}%) {oracle_verdict_str(v)}{note}")   // nolint:STYLE039 (plus-minus sign in the human-facing oracle report row)
        if (int(v) > int(worst)) {
            worst = v
        }
    }
    delete tkeys
    if (compared == 0) {
        lines |> push("no comparable tok/s or ms tests in the stored row")
        worst = OracleVerdict.fail
    }
    return worst
}

// ===== llama-bench invocation (shared by lcpp_bench --ref and the establisher) =====

//! One llama-bench `-o json` result row (prefill rows have n_gen=0, decode rows n_prompt=0).
struct LlamaBenchRow {
    n_prompt : int
    n_gen : int
    avg_ts : double
    @optional stddev_ts : double
    model_n_params : int64
    build_commit : string
}

// The capture merges stderr (popen_argv does, by design), and every reference build that logs a
// line — a Metal build announcing its device, say — therefore poisons the JSON. Cut the trailing
// `-o json` array back out: llama-bench prints exactly one, last, opening with `[` on its own
// line. "" when there is none, which is the honest signal that the child printed no result.
def private json_array_tail(raw : string) : string {
    var lines <- split(raw, "\n")
    var start = -1
    for (i in range(length(lines))) {
        if (strip(lines[i]) == "[") {
            start = i
        }
    }
    if (start < 0) {
        delete lines
        return ""
    }
    var keep <- [for (i in range(start, length(lines))); lines[i]]
    let out = join(keep, "\n")
    delete keep
    delete lines
    return out
}

//! Run a llama-bench command line (must include `-o json`) and parse its rows. False on a run or
//! parse failure. The child's stdout and stderr arrive merged, so the JSON array is cut back out
//! before parsing — a reference build that logs is normal, not a failure.
//! `raw` keeps what the child actually printed: a failure here is otherwise indistinguishable
//! from a silent one, and the caller has nothing to report but elapsed time.
def run_llama_bench(args : array<string>; var rows : array<LlamaBenchRow>; var raw : string&) : bool {
    raw = run_capture_argv(args)
    let js = json_array_tail(raw)
    if (empty(js)) {
        return false   // no result array at all: the child died or printed only diagnostics
    }
    return sscan_json(js, rows)
}

def run_llama_bench(args : array<string>; var rows : array<LlamaBenchRow>) : bool {
    var raw = ""
    return run_llama_bench(args, rows, raw)
}

//! the `llama-batched-bench` beside a llama-bench binary - the same directory, the same extension - or "" when
//! the reference checkout did not build it
def llama_batched_bench_sibling(bench : string) : string {
    let sibling = path_join(dir_name(bench), base_name(bench) |> replace("llama-bench", "llama-batched-bench"))
    return fexist(sibling) ? sibling : ""
}

//! the batched reference exe's `S_TG` cell - the summed decode rate - of its row at `npl` parallel sequences,
//! read from the markdown table it prints (`| PP | TG | B | N_KV | T_PP s | S_PP t/s | T_TG s | S_TG t/s | T s | S t/s |`);
//! 0 when no such row printed
def llama_batched_bench_tg(raw : string; npl : int64) : double {
    var lines <- split(raw, "\n")
    var tg = 0.0lf
    for (ln in lines) {
        continue if (!(strip(ln) |> starts_with("|")))
        var inscope cells <- split(ln, "|")
        if (length(cells) >= 10 && strip(cells[3]) == "{npl}") {
            let parsed = try_to_float(strip(cells[8]))
            if (parsed |> is_ok) {
                tg = double(parsed |> unwrap)
            }
        }
        delete cells
    }
    delete lines
    return tg
}

//! the batched reference row at `npl` parallel sequences: `reps` runs of the batched exe, each its own process,
//! the S_TG cells folded to a mean and a sample standard deviation. `extra` rides the command line after the
//! row's shape - the CPU leg's affinity and op-offload arms, the flat reference's own. `why` names the failure -
//! a run that printed no row - and the row then reads 0
def llama_batched_ref_row(bin, mpath : string; ngl, threads : int; plen, ngen, npl : int64; reps : int;
                          extra : array<string>) : tuple<row : BenchTest; cmd : string; why : string> {
    var args <- llama_batched_bench_args(bin, mpath, ngl, threads, plen, ngen, npl)
    args |> push_from(extra)
    let cmd = argv_line(args)
    var rates : array<double>
    rates |> reserve(reps)
    for (_rep in range(reps)) {
        let raw = run_capture_argv(args)
        let tg = llama_batched_bench_tg(raw, npl)
        if (tg <= 0.0lf) {
            let tail = slice(raw, max(0, length(raw) - 400))
            return (row = BenchTest(), cmd = cmd, why = "the batched reference exe printed no row at {npl} parallel sequences - tail: {tail}")
        }
        rates |> push(tg)
    }
    let st = bench_row("tg{ngen}@{npl}", rates)
    return (row = BenchTest(tok_s = st.mean, stddev = st.sd), cmd = cmd, why = "")
}
