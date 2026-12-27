options gen2
options indenting = 4

// The public bench record's shape (schema: modules/dasLLAMA/METHODOLOGY.md "The record").
// Engine-free: the rig and a bench run's card write one record.

module bench_record shared public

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
    engine : string          // "das" | "das <family>", a model family's own code | the reference engine's stored name (pinned by tests/test_bench_records_schema.das) | ASR references ("whisper-cli", "parakeet-cli", "llama-mtmd-cli", "onnx", "nemo")
    backend : string         // "cpu" | "metal" | "vulkan" | "cuda"
    flavor : string          // das: "tuned" | "accel" (+AMX tier), on a model bench card the server's own tune word ("fat" | "tuned" | "untuned" | "none"); reference build flavor: "stock" | "clean-cpu"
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
    @optional tune : string     // das gen-kernel stamp provenance — required for reproducibility; on a model bench card the server's `/v1/stats` tune words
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
    @optional exec_tier : string // how the engine's program ran: "exe-native" | "jit" | "interpreted" - a das row's
                                // own `exec_tier_word`, on a model bench card the server's `/v1/stats` `exec` word
    @optional env : string      // the arming environment `cmd` was run under — see [[bench_env_line]].
                                // Load-bearing: most GPU/tier levers arm via env, so a `cmd` alone
                                // does NOT reproduce a row and two configs can look identical
    @optional files : array<InputFile> // every input the run read (weights, mmproj, clips)
    @optional comment : string  // merged from records/annotations.json by gen_site_records —
                                // never written by sweep tools, so re-sweeps cannot wipe it
    @optional void_clips : string // merged from annotations like `comment`, and written by the
                                  // recorder's outlier pass: clips whose cross-engine ratio is
                                  // meaningless (no-win render)
    @optional held : string       // merged from annotations like `comment`: the reason that
                                  // keeps this row off the board; the row stays in the records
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
