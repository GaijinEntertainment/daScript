options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require math
require daslib/math_boost public  // round_up: re-exported for the engine's requirers
require dasllama/dasllama_env  // the g_env_* knob globals ([EnvConfig] declarations; ENVIRONMENT.md is generated from them)
require dasllama/dasllama_plane  // PlaneF/PlaneI8 — the borrowed-plane weight forms below
require dasllama/dasllama_config  // DlimVulkanConfig — the dry-bake seam's config argument
require daslib/jobque_boost public  // matmul's threaded path expands parallel_for; consumers need its symbols
require daslib/jobque_profile  // named trace categories + unit markers (set_trace_tags registers them)
require dasllama/dasllama_par  // maybe_parallel_for: thread-or-inline a kernel body on a runtime size flag
require dasllama/dasllama_tune  // [tuned]: reconstitute dot from dot_template with per-box loop hints
require dasllama/dasllama_gemm_tile_f32  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_grp  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_tune_scope  // nolint:STYLE029 — an ORDER dependency: the dasllama [tune_scope] must be on the AST before this module's [tune] and [tuned] kernels pick their perms
require dasllama/dasllama_gemm_schema  // kq_qsb/kq_ssb — the fmt-id kq plane strides
require dasllama/dasllama_gpu_tier public  // the device-cooperation seam (split out 2026-07-29) — re-exported for the 112 requirers
require dasllama/dasllama_gpu_math  // silu_f32: the one SiLU form the CPU and the kernel homes share
require daslib/cmp
require daslib/f16_cvt  // f16_to_f32: the half-weight GEMM reference widens B as it reads

// dasLLAMA numeric primitives — naive fp32 baseline (curriculum step 1).
// Correctness first; optimization (blocking, float4, threading) comes later.
//
// Every array param is `array<float> | #` (owning array OR borrowed view), so weights
// can be passed zero-copy as views into one big model blob and outputs can be written
// straight into a view (e.g. the KV cache). Dims/indices are int64 for large models.

def aot_kernels_linked() : bool =>
    is_aot_function(@@ < (var x : float?; size : int64) : void > silu)

//! The library-seam compiled-tier stop: dasLLAMA inference NEVER runs interpreted (kernels 10-40x
//! slower). The JIT, a standalone exe, and linked AOT stubs each pass; inference seams call it,
//! scaffolding that only parses or peeks never crosses it.
def guard_interp_inference(what : string) {
    if (!jit_enabled() && !is_standalone_exe() && !aot_kernels_linked()) {
        panic("dasLLAMA: {what} requires -jit, a compiled exe, or an AOT host with the engine's stubs - interpreted inference runs the kernels 10-40x slower")
    }
}

//! Dot product of two n-length float buffers, auto-vectorized (width-8, no bounds checks,
//! non-aliasing). `dot_template` is the single source (hot loop `[tune=1]`); the emitted `dot`
//! reconstitutes it via `[tuned]` — default `vec8_u2` is the original hints, bit-identical.
[hint(unsafe_range_check, noalias = a, noalias = b)]
def template dot_template(a, b : float const ?; n : int64) : float {
    var acc = 0.0
    for [tune = 1] (j in range64(n)) {
        acc = mad(unsafe(a[j]), unsafe(b[j]), acc)   // fused multiply-add (vectorizes to fmla)
    }
    return acc
}

[hint(unsafe_range_check, noalias = a, noalias = b), tuned]
def dot(a, b : float const?; n : int64) : float {}

// The elementwise kernels below share dot's tuning rig: each `<name>_template` holds the `[tune=1]`
// hot loop and `[tuned]` reconstitutes `<name>` with the per-box permutation from the app tune
// sidecar — default `vec8_u2` is bit-identical until the profiler picks a different perm.

//! AXPY: d[j] += scale * s[j] over n elements, auto-vectorized. Used single-threaded AND as the
//! V-accumulate in threaded prefill attention — `d`/`s` never overlap, so noalias holds inside
//! fork workers too (a captured `var d : float?` stays a writable pointer — capture freezes the binding, not the pointee).
[hint(unsafe_range_check, noalias = d, noalias = s)]
def template axpy_template(var d : float ?; s : float const ?; scale : float; n : int64) : void {
    for [tune = 1] (j in range64(n)) {
        unsafe {
            d[j] = mad(scale, s[j], d[j])
        }
    }
}
[hint(unsafe_range_check, noalias = d, noalias = s), tuned]
def axpy(var d : float?; s : float const?; scale : float; n : int64) {}

//! Dot of an f32 row against a bfloat16 (bf16-in-uint16) row: the widen is the exact high-half
//! shift, bit-identical to pre-expanding the weight to fp32 at half the bandwidth.
[hint(unsafe_range_check, noalias = a, noalias = b), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#jit-partition-inlining")]
def template dot_bf16_template(a : float const ?; b : uint16 const ?; n : int64) : float {
    var acc = 0.0
    for [tune = 1] (j in range64(n)) {
        acc = mad(unsafe(a[j]), unsafe(reinterpret<float>(uint(unsafe(b[j])) << 16u)), acc)
    }
    return acc
}

[hint(unsafe_range_check, noalias = a, noalias = b), tuned]
def dot_bf16(a : float const?; b : uint16 const?; n : int64) : float {}

// The KV-cache codec families (f16/q8_0/tq4 store/read/dot/axpy + the tq4 FWHT rotation) live in
// dasllama_kv_codec; the generic f16 row converts (cvt_f32_to_f16/cvt_f16_to_f32) in dasllama_convert.

//! d[j] += s[j], width-8 vectorized (the residual-stream update). The plain `for k; a[k]+=b[k]`
//! over bounds-checked arrays does NOT vectorize under the JIT — this pointer form is ~5x faster.
[hint(unsafe_range_check, noalias = d, noalias = s)]
def template add_inplace_template(var d : float ?; s : float const ?; n : int64) : void {
    for [tune = 1] (j in range64(n)) {
        unsafe {
            d[j] += s[j]
        }
    }
}
[hint(unsafe_range_check, noalias = d, noalias = s), tuned]
def add_inplace(var d : float?; s : float const?; n : int64) {}

//! d[j] = (d[j] + s[j]) * scale in ONE pass — the residual add fused with the per-layer output
//! scale (gemma4 layer_out_scale, the PLE 1/sqrt(2) fold). Bit-identical to add_inplace followed
//! by scale_inplace (same two fp ops per element, same order) at one RMW walk instead of two.
[hint(unsafe_range_check, noalias = d, noalias = s)]
def template add_scale_inplace_template(var d : float ?; s : float const ?; scale : float; n : int64) : void {
    for [tune = 1] (j in range64(n)) {
        unsafe {
            d[j] = (d[j] + s[j]) * scale
        }
    }
}
[hint(unsafe_range_check, noalias = d, noalias = s), tuned]
def add_scale_inplace(var d : float?; s : float const?; scale : float; n : int64) {}

//! d[j] *= s[j], width-8 vectorized — the SwiGLU/GeGLU gate multiply (act(W1·x) * (W3·x)).
[hint(unsafe_range_check, noalias = d, noalias = s)]
def template mul_inplace_template(var d : float ?; s : float const ?; n : int64) : void {
    for [tune = 1] (j in range64(n)) {
        unsafe {
            d[j] *= s[j]
        }
    }
}
[hint(unsafe_range_check, noalias = d, noalias = s), tuned]
def mul_inplace(var d : float?; s : float const?; n : int64) {}

//! d[j] *= scale (broadcast scalar), width-8 vectorized. Flash attention
//! multiplies the whole Q×KV score tile by 1/sqrt(head_size) in one sweep, replacing the old scalar
//! per-element multiply buried in the mask branch.
[hint(unsafe_range_check, noalias = d)]
def template scale_inplace_template(var d : float ?; scale : float; n : int64) : void {
    for [tune = 1] (j in range64(n)) {
        unsafe(d[j]) *= scale
    }
}
[hint(unsafe_range_check, noalias = d), tuned]
def scale_inplace(var d : float?; scale : float; n : int64) {}

//! d[j] = s[j], width-8 vectorized contiguous copy (the KV-cache store). Same reason as add_inplace:
//! a bounds-checked array copy does NOT vectorize under the JIT; this pointer form does. d (cache) and
//! s (the k_b/v_b scratch) are always distinct arrays, so noalias is correct and free.
[hint(unsafe_range_check, noalias = d, noalias = s)]
def template copy_floats_template(var d : float ?; s : float const ?; n : int64) : void {
    for [tune = 1] (j in range64(n)) {
        unsafe {
            d[j] = s[j]
        }
    }
}
[hint(unsafe_range_check, noalias = d, noalias = s), tuned]
def copy_floats(var d : float?; s : float const?; n : int64) {}

//! Exact capacity, then size: the buffer sized once and never regrown.
def reserve_resize(var a : array<auto(numT)>; n : int | int64) {
    a |> reserve(n)
    a |> resize(n)
}

//! Amortized grow-then-size for reused scratch whose need varies per call: capacity at least
//! doubles on growth (no per-call realloc churn); a re-added tail reads zero.
def grow_resize(@scratch var a : array<auto(numT)>; n : int | int64) {
    a |> ensure_capacity(n)
    a |> resize(n)
}

//! Grow-only sizing for reused scratch: the length becomes at least n and never shrinks - a
//! buffer sized once per tower keeps serving smaller calls with no realloc; the grown tail is
//! zeroed. The family towers' scratch shape.
def ensure_length(@scratch var a : array<auto(numT)>; n : int64) {
    if (long_length(a) < n) {
        a |> reserve(n)
        a |> resize(n)
    }
}

//! No-init sizing for scratch every consumer fully overwrites, the buffer's capacity kept: a size
//! inside it allocates nothing, and past it `delete` skips the realloc's old-block copy and
//! zero-fill while the exact reserve keeps the grow off the max_unreserved_size guard.
def overwrite_resize(@scratch var a : array<auto(numT)>; need : int64) {
    if (long_capacity(a) < need) {
        delete a
        a |> reserve(need)
    }
    a |> resize_no_init(need)
}

// Spin-before-park window for the jobque workers (see setup_dasllama_jobque). Runtime knob: the
// useful window tracks the box's serial-gap lengths, not the kernel. 30ms covers the between-call
// gaps of a decode/prefill loop, keeping workers hot through a whole token instead of parking.
var g_jobque_spin_us = 30000l
def set_jobque_spin_us_(v : int64) { g_jobque_spin_us = max(v, 0l) }
def get_jobque_spin_us_() : int64 => g_jobque_spin_us

var g_jobque_spin_gpu_us = 500l
def set_jobque_spin_gpu_us_(v : int64) { g_jobque_spin_gpu_us = max(v, 0l) }
def get_jobque_spin_gpu_us_() : int64 => g_jobque_spin_gpu_us
var g_dispatch_gpu_served = false
var g_dispatch_host_sums = false
let JOBQUE_SPIN_HOST_SUMS_US = 3_000_000l   //! the lanes' window while the host sums routed misses for a served model: no lane parks inside a reply
//! the window the pool runs: the GPU window while the resident driver serves the model - the long one where the host
//! sums a routed layer's misses between two of the device's segments -, the CPU window otherwise
def get_jobque_spin_in_force_() : int64 {
    return g_jobque_spin_us if (!g_dispatch_gpu_served)
    return g_dispatch_host_sums ? max(g_jobque_spin_gpu_us, JOBQUE_SPIN_HOST_SUMS_US) : g_jobque_spin_gpu_us
}

def public get_dispatch_gpu_served() : bool => g_dispatch_gpu_served

[arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#browser-workers-spin")]
def public set_dispatch_gpu_served(on : bool; host_sums : bool = false) {
    g_dispatch_gpu_served = on
    g_dispatch_host_sums = on && host_sums
    if (is_job_que_available()) {
        set_jobque_worker_spin(int(min(get_jobque_spin_in_force_(), 2147483647l)))
    }
}

// Join-poll level for fork/join joins (see setup_dasllama_jobque): level*1024*128 relax-rounds
// on the joining thread before it parks (0 = park immediately); the poll burns only the
// calling thread and is bounded (~100ms).
var g_jobque_join_poll = 50l
def public set_jobque_join_poll(v : int64) { g_jobque_join_poll = max(v, 0l) }
def public get_jobque_join_poll() : int64 => g_jobque_join_poll

// Worker-pool limit (JobQue::setWorkerLimit — workers above the limit sleep dormant): the
// tiny-model dial. An inline-dominated decode token runs FASTER with fewer awake workers (zen2
// 135M: T=8 176 t/s vs T=48 149 — T-1 pollers interfere with main-thread weight streaming). 0 = no limit.
var g_dispatch_worker_limit = 0
def set_dispatch_worker_limit_(v : int) { g_dispatch_worker_limit = max(v, 0) }
def get_dispatch_worker_limit_() : int => g_dispatch_worker_limit

// Per-op team rank gate (JobQue::setTeamRankGate — each team op admits only as many workers as
// its widest stage published chunks). Server-core boxes want it ON (135M T=48: +10% zen2/+48% SPR,
// >=1B neutral); heterogeneous P/E (M1) keep it off. Tri-state: -1 = que default, 0/1 = force.
var g_team_rank_gate = -1
def public set_team_rank_gate(v : int) { g_team_rank_gate = clamp(v, -1, 1) }
def public get_team_rank_gate() : int => g_team_rank_gate

// Trace op tags (jobque_trace_tag): stamped before dispatches so the lane-timeline viewer colors
// by OP rather than stage-count. Gated — set_trace_tags(true) rides with jobque_trace_start in
// the profiling harness; production dispatches never pay the extern call.
var g_trace_tags = false
def public set_trace_tags(on : bool) {   // nolint:LINT012,LINT019 — on is only read when JOBQUE_PROFILING_ENABLED compiles the body in
    static_if (JOBQUE_PROFILING_ENABLED) {
        g_trace_tags = on
        if (on && is_job_que_available()) {   // registries live on the que; stay que-independent like trace_tag
            register_trace_categories()
        }
    }
}
let public TRACE_TAG_NONE = 0   //! clears the tag: the dispatches after a stage carry no color
let public TRACE_TAG_ATTN_CHAIN = 1
let public TRACE_TAG_ATTN_STD = 2
let public TRACE_TAG_FFN_CHAIN = 3
let public TRACE_TAG_FFN_STD = 4
let public TRACE_TAG_CLS = 5
let public TRACE_TAG_MOE = 6
let public TRACE_TAG_SHEXP = 7
let public TRACE_TAG_PLE = 8
let public TRACE_TAG_ROUTE = 9   // MoE router GEMM + select/bucket (prefill section split)
let public TRACE_TAG_PARK = 10   // MoE park/reduce bookkeeping around the expert GEMMs
let public TRACE_TAG_DN = 11   // Gated DeltaNet layers (qwen35 hybrid) — separates dn from gated attn
// ASR encoder stages (dasllama_audio's shared whisper-core frontend + block loop + projector)
let public TRACE_TAG_ENC_CONV = 12
let public TRACE_TAG_ENC_ATTN_PROJ = 13
let public TRACE_TAG_ENC_ATTN = 14
let public TRACE_TAG_ENC_ATTN_OUT = 15
let public TRACE_TAG_ENC_FC1 = 16
let public TRACE_TAG_ENC_FC2 = 17
let public TRACE_TAG_ENC_PROJ = 18
// the host's routed sum over the experts the device does not hold, a pass a tag (`moe_routed_rail_k`)
let public TRACE_TAG_MISS_FEED = 19
let public TRACE_TAG_MISS_GATE = 20
let public TRACE_TAG_MISS_UP = 21
let public TRACE_TAG_MISS_ACT = 22
let public TRACE_TAG_MISS_DOWN = 23
let public TRACE_TAG_MISS_REDUCE = 24
def public trace_tag(t : int) {   // nolint:LINT012,LINT019 — t is only read when JOBQUE_PROFILING_ENABLED compiles the body in
    static_if (JOBQUE_PROFILING_ENABLED) {
        if (g_trace_tags) {
            jobque_trace_tag(t)
        }
    }
}
def public trace_marker(name : string; arg : int) {   // nolint:LINT012,LINT019 — args only read when JOBQUE_PROFILING_ENABLED compiles the body in
    // instant unit boundary ("token", "layer", "step") on the caller lane; same gate as trace_tag
    static_if (JOBQUE_PROFILING_ENABLED) {
        if (g_trace_tags && is_job_que_available()) {
            profile_marker(name, arg)
        }
    }
}
// names/colors match the lane-timeline viewer's dark-theme palette, so saved traces carry
// the exact legend the artifact hardcoded
def private register_trace_categories() {
    profile_category(TRACE_TAG_ATTN_CHAIN, "attn chain", 0x5E96DEu)
    profile_category(TRACE_TAG_ATTN_STD, "attn std", 0x5E96DEu)
    profile_category(TRACE_TAG_FFN_CHAIN, "ffn chain", 0x43B08Au)
    profile_category(TRACE_TAG_FFN_STD, "ffn per-op", 0x43B08Au)
    profile_category(TRACE_TAG_CLS, "classifier", 0xAC82E4u)
    profile_category(TRACE_TAG_MOE, "moe experts", 0xE08563u)
    profile_category(TRACE_TAG_SHEXP, "shexp", 0xC39536u)
    profile_category(TRACE_TAG_PLE, "ple", 0xC39536u)
    profile_category(TRACE_TAG_ROUTE, "router", 0x4FC3D0u)
    profile_category(TRACE_TAG_PARK, "park/reduce", 0xD678B4u)
    profile_category(TRACE_TAG_DN, "deltanet", 0x8385E8u)
    profile_category(TRACE_TAG_ENC_CONV, "enc conv", 0x4FA8A0u)
    profile_category(TRACE_TAG_ENC_ATTN_PROJ, "enc attn proj", 0x7FA8E8u)
    profile_category(TRACE_TAG_ENC_ATTN, "enc attn core", 0x4C7FC4u)
    profile_category(TRACE_TAG_ENC_ATTN_OUT, "enc attn out", 0x91B8ECu)
    profile_category(TRACE_TAG_ENC_FC1, "enc fc1", 0x3FA378u)
    profile_category(TRACE_TAG_ENC_FC2, "enc fc2", 0x6BC49Eu)
    profile_category(TRACE_TAG_ENC_PROJ, "enc proj", 0x9B7BD0u)
    profile_category(TRACE_TAG_MISS_FEED, "miss feed", 0x7A9AAEu)
    profile_category(TRACE_TAG_MISS_GATE, "miss gate", 0xE08563u)
    profile_category(TRACE_TAG_MISS_UP, "miss up", 0xC39536u)
    profile_category(TRACE_TAG_MISS_ACT, "miss act + requant", 0xD678B4u)
    profile_category(TRACE_TAG_MISS_DOWN, "miss down", 0x43B08Au)
    profile_category(TRACE_TAG_MISS_REDUCE, "miss reduce", 0x8385E8u)
}

//! Configure the job queue for dasLLAMA's pure fork/join matmul dispatch: pooled fork contexts,
//! batched dispatch, spin-before-park window, join-poll level. Call INSIDE `with_job_que` (or
//! after `create_job_que`) — the queue must exist. Engine spelling of `setup_dasllama_jobque`.
[arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#browser-workers-spin")]
def setup_dasllama_jobque_() {
    set_jobque_fork_pool(true, true)
    set_jobque_batch_dispatch(true)
    // team dispatch (#3368) as the runner default: fifo fork/join costs ~10us PER JOB, so a
    // 96-lane dispatch is ~1ms x ~160 dispatches/decoded token — EPYC 9654 measured Llama-1B
    // decode 7.6 -> 43 t/s (5.7x) and prefill-512 2x from this one switch
    set_jobque_team_mode(true)
    set_jobque_worker_spin(int(min(get_jobque_spin_in_force_(), 2147483647l)))
    set_jobque_join_spin(int(min(g_jobque_join_poll, 2147483647l)))
    set_jobque_worker_limit(g_dispatch_worker_limit > 0 ? g_dispatch_worker_limit : -1)   // -1 = unlimited
    if (g_team_rank_gate >= 0 && is_none(g_env_core.jobque_team_rank_gate)) {
        set_jobque_team_rank_gate(g_team_rank_gate != 0)
    }
    // The dispatch caller is load-bearing in team mode — only it publishes chains, so a
    // descheduled caller idles every lane (4B Q4 32L trace: 13 all-lane holes/token, 1.7% worst).
    // Que creation ran this thread at High; claim the top notch. DASLLAMA_CALLER_PRIO=<-2..2> is the A/B rail.
    set_current_thread_priority(clamp(g_env_engine.caller_prio, -2, 2))
}

[init, arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#jobque-policy")]
def private jobque_fork_pool_at_init() {
    if (is_job_que_available()) {
        set_jobque_fork_pool(true, true)
    }
}

//! `blk` inside a fresh `with_job_que` the engine has configured (`setup_dasllama_jobque_` first).
//! Engine spelling of `with_dasllama_jobque`.
def with_dasllama_jobque_(blk : block<void>) {
    with_job_que() {
        setup_dasllama_jobque_()
        invoke(blk)
    }
}

[init, arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#hybrid-pool-policy")]
def dasllama_jobque_threads_cap() {
    if (get_running_platform_name() == "emscripten") {   // a browser's core count can be a fingerprint cap of 2: the runtime's floor and cap size the pool there
        return
    }
    let cores = get_total_hw_cores()
    set_jobque_threads_cap(max(cores - 1, 1))
    let perf = get_total_perf_cores()
    if (perf > 0 && perf < cores && is_slow_tier_compute()) {
        set_jobque_threads(cores)
        set_gemv_lane_cap(perf)
        set_phase_decode_workers(max(perf - 1, 1))
    }
}

// darwin: unclassified workers demote under ambient load (big-model decode measured -5% tg);
// mode 2 there maps to QoS classification, not a core mask, so it is safe as an engine default.
// Elsewhere mode 2 is a REAL mask — stays opt-in. DAS_JOBQUE_AFFINITY and app calls override.
[init]
def dasllama_jobque_affinity_default() {
    if (get_platform_name() == "darwin" && empty(get_target_triple()) && get_jobque_affinity() < 0) {   // the HOST's darwin, never a cross artifact's
        set_jobque_affinity(2)
    }
}

// Chunks-per-hw-job for the quantized matmuls' row split (the fp32 kernels use 1). Q8's
// dequant-in-dot is compute-bound and balances better at 2 chunks/job (measured M1 Max).
// A per-box knob; clamped to >= 1.
var g_q8_chunks_per_job = 2
def public set_q8_chunks_per_job(v : int) { g_q8_chunks_per_job = max(v, 1) }
def public get_q8_chunks_per_job() : int => g_q8_chunks_per_job

// Oversplit factor for the quantized BATCH matmuls (prefill GEMM): chunks = hw_jobs * this.
// More chunks than workers lets awake workers pop a late-woken worker's remaining chunks off the
// fifo (3990X @32 workers: fork/join bill -41% -> -15% at x4; x8 is past the per-chunk-overhead knee).
var g_q8_batch_chunks_per_job = 4
def public set_q8_batch_chunks_per_job(v : int) { g_q8_batch_chunks_per_job = max(v, 1) }
def public get_q8_batch_chunks_per_job() : int => g_q8_batch_chunks_per_job

// Dispatch lanes for a fork/join chunk split: worker threads PLUS the calling thread (team mode
// by design). Sizing chunk counts to workers alone leaves the last wave short (7 workers x4 = 28
// chunks/8 lanes = 87.5%); sizing to lanes took decode GEMV ~109 -> ~118 GB/s on M1 Max.
var g_dispatch_caller_lane = true
def public set_dispatch_caller_lane(v : bool) { g_dispatch_caller_lane = v }
def public get_dispatch_caller_lane() : bool => g_dispatch_caller_lane
def public get_dispatch_lanes() : int {
    // The calling thread is the only lane, so every shaper answers "inline".
    if (!is_job_que_available() || get_single_thread_()) {
        return 1
    }
    // the live pool: dormant over-limit workers (set_jobque_worker_limit) never serve chunks,
    // so the shapers must size waves to the awake workers only
    let live = min(get_total_hw_jobs(), get_jobque_worker_limit())
    return live + (g_dispatch_caller_lane ? 1 : 0)
}

def public get_dispatch_slot_bound() : int {
    // exclusive upper bound on the slot maybe_parallel_for_indexed hands its block — size
    // per-slot scratch to this. Caller participates as the LAST slot; a worker limit only shrinks
    // the live set, so dormant workers keep their high slot numbers (bound stays pool-sized).
    return is_job_que_available() ? get_total_hw_jobs() + 1 : 1
}

// Min grain for matmul row splits (grain 16): without it a fixed
// lanes×oversplit chunk count shatters a small matmul into sub-grain work items on many-core
// boxes (EPYC 9654: kv 2048x512 GEMM 2.5x slower at 192 lanes than at 48). 0 disables.
var g_matmul_min_chunk_rows = 16
def public set_matmul_min_chunk_rows(v : int) { g_matmul_min_chunk_rows = max(v, 0) }
def public get_matmul_min_chunk_rows() : int => g_matmul_min_chunk_rows

// The dispatch invariant that killed the prefill regression: a chunk count > lanes MUST be a whole
// multiple of dispatch lanes, so no wave is ragged (a partial final wave makes the join wait on
// stragglers). Fires in debug/test builds so a future chunk-math change can't silently reintroduce it.
def private assert_wave_aligned(chunks, lanes : int) {
    assert(chunks <= lanes || chunks % lanes == 0, "matmul dispatch chunk count must be a whole number of dispatch-lane waves")
}

// ===== work-proportional dispatch (lanes sized to the matmul, not the box) =====

// MACs of work that justify one dispatch chunk: lanes_for_work invites one lane per this much
// work (grain floors still keep tiny matmuls inline). Default 1 = dispatch everything the grains
// admit — the old 1M default left every per-layer attn matmul of a <=4B model single-lane (-5..-17% tok/s).
var g_target_chunk_work = 1l
def public set_target_chunk_work(v : int64) { g_target_chunk_work = max(v, 1l) }
def public get_target_chunk_work() : int64 => g_target_chunk_work

// Per-regime lane caps (0 = uncapped). GEMV rides memory bandwidth — past the box's DRAM knee
// extra lanes just queue at the memory door (team_probe's streaming ladder finds the knee).
// Batch (GEMM) is compute-bound and caps at the overhead knee instead.
var g_gemv_lane_cap = 0
def public set_gemv_lane_cap(v : int) { g_gemv_lane_cap = max(v, 0) }
def public get_gemv_lane_cap() : int => g_gemv_lane_cap

var g_batch_lane_cap = 0
def public set_batch_lane_cap(v : int) { g_batch_lane_cap = max(v, 0) }
def public get_batch_lane_cap() : int => g_batch_lane_cap

var g_phase_decode_workers = -1   //! the decode-phase worker limit; -1 = per-phase parking off (homogeneous box)
def public set_phase_decode_workers(v : int) {
    if (v == 0) {
        to_log(LOG_WARNING, "dasLLAMA: set_phase_decode_workers(0) would park every worker - parking disabled instead\n")
    }
    g_phase_decode_workers = v < 1 ? -1 : v
}
def public get_phase_decode_workers() : int => g_phase_decode_workers

//! both phase entries move the same limit, so they share one admission test - a term added to
//! one and not the other would park a phase the other never wakes
def private phase_parking_armed() : bool =>
    g_phase_decode_workers >= 0 && g_dispatch_worker_limit <= 0 && is_job_que_available() && !get_single_thread_()

[arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#hybrid-pool-policy")]
def public dispatch_phase_decode {
    if (phase_parking_armed()) {
        set_jobque_worker_limit(g_phase_decode_workers)
    }
}

[arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#hybrid-pool-policy")]
def public dispatch_phase_batch {
    if (phase_parking_armed()) {
        set_jobque_worker_limit(-1)
    }
}

//! A CPU encode is batch-shaped work: a tower/ASR encode entry calls this with its row count
//! so a preceding decode's parked pool wakes for it; under 32 rows the slow tier cannot fill
//! past the dispatch grain, so short encodes keep the parked pool (the prefill guard's shape).
[arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#hybrid-pool-policy")]
def public dispatch_phase_encode(rows : int64) {
    if (rows >= 32l) {
        dispatch_phase_batch()
    }
}

//! the multiply-adds a lane takes of a sequential decode step's widest stage before one more lane pays for meeting the team
let STEP_LANE_WORK = 131072l

var private g_step_lane_work = STEP_LANE_WORK

//! The lanes a sequential decode step (a transducer's, a translation decoder's) publishes to: its widest stage's `work` over the
//! lane work, at least one, at most the pool - the width `dispatch_lanes_narrow` narrows the pool to. A pass with its own
//! measured grain names it: `lane_work` in place of the shared one (0 keeps it) and `min_lanes` as the floor.
def public step_lanes(work : int64; lane_work : int64 = 0l; min_lanes : int64 = 1l) : int =>
    int(clamp(work / (lane_work > 0l ? lane_work : g_step_lane_work), min_lanes, int64(get_dispatch_lanes())))

//! Probe seam: the lane work `step_lanes` divides by, in place of `STEP_LANE_WORK` (0 restores it), so a race arm sweeps a decode
//! team's width without narrowing an encoder's pool; answers the value it replaced.
def public set_step_lane_work_probe_(work : int64) : int64 {
    let was = g_step_lane_work
    g_step_lane_work = work > 0l ? work : STEP_LANE_WORK
    return was
}

//! A sequential run of steps too small to fill the pool - a transducer decode - narrows it to `lanes`: the workers past
//! `lanes - 1` go dormant (the caller is a lane), and the answer is the limit it replaced, for `dispatch_lanes_restore`.
//! Single-thread mode and an app's own worker limit leave the pool alone (-1).
[arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#hybrid-pool-policy")]
def public dispatch_lanes_narrow(lanes : int) : int {
    return -1 if (!is_job_que_available() || get_single_thread_() || g_dispatch_worker_limit > 0)
    let prev = get_jobque_worker_limit()
    if (lanes - 1 < min(prev, get_total_hw_jobs())) {
        set_jobque_worker_limit(max(lanes - 1, 0))
    }
    return prev
}

//! Puts back the worker limit `dispatch_lanes_narrow` answered; -1, a pool it left alone, stays as it is.
def public dispatch_lanes_restore(prev : int) {
    if (prev >= 0 && is_job_que_available()) {
        set_jobque_worker_limit(prev)
    }
}

//! Dispatch lanes proportional to work: clamp(work / target_chunk_work, 1,
//! min(get_dispatch_lanes(), lane_cap)). 1 means "not worth a dispatch" — the matmul_chunks
//! shapers return 1 and the num_jobs form of maybe_parallel_for runs inline. lane_cap 0 = uncapped.
def public lanes_for_work(work : int64; lane_cap : int) : int {
    let lanes = max(get_dispatch_lanes(), 1)
    let cap = lane_cap > 0 ? min(lanes, lane_cap) : lanes
    return int(clamp(work / g_target_chunk_work, 1l, int64(cap)))
}

//! Work-aware chunk count for a batch (GEMM) row split: L = lanes_for_work(work, batch cap);
//! 1 => inline; else chunks rounded DOWN to a whole number of L-waves so no ragged final wave
//! makes the join wait on stragglers. `rows` is the split range's total row count; `work` = MAC count.
def public matmul_chunks(rows : int; oversplit : int; work : int64) : int {
    let L = lanes_for_work(work, g_batch_lane_cap)
    if (L <= 1) {
        return 1
    }
    let want = L * max(oversplit, 1)
    if (g_matmul_min_chunk_rows <= 0) {
        return want
    }
    let cap = clamp(rows / g_matmul_min_chunk_rows, 1, want)   // grain-limited ceiling (<= want = L × oversplit)
    // the grain may only limit OVERSPLIT — never cut chunks below the admitted lanes (underfilling
    // L idles lanes for the whole dispatch, always worse than sub-grain chunks; rows < L is the
    // only natural floor)
    if (cap < L) {
        let chunks = clamp(rows, 1, L)
        assert_wave_aligned(chunks, L)
        return chunks
    }
    let chunks = (cap / L) * L                                 // whole L-waves within the grain cap
    assert_wave_aligned(chunks, L)
    return chunks
}

// ===== 2-D batch chunk grid (row-units × token-blocks) — the chunk-starved-shape remedy =====

// The per-box 2-D grid pin (box_profile "batch_grid_2d"): 0 = off (1-D always); 1/2 arm the
// per-dispatch auto-gate — 2-D engages only when the 1-D grain-capped chunk count can't fill one
// wave (a starved shape idles lanes); big GEMMs keep the weight-stationary 1-D walk regardless.
var g_batch_grid_2d = 0
def public set_batch_grid_2d(v : int) { g_batch_grid_2d = clamp(v, 0, 2) }
def public get_batch_grid_2d() : int => g_batch_grid_2d

def private gcd_int(a, b : int) : int {
    var x = max(a, 1)
    var y = max(b, 1)
    while (y != 0) {
        let t = y
        y = x % y
        x = t
    }
    return x
}

//! Chunk grid for the token-blocked batch GEMM: (row chunks, token chunks). y == 1 => stay 1-D.
//! With batch_grid_2d armed, a starved shape (1-D chunks < admitted lanes) goes 2-D: the token
//! axis supplies missing parallelism at the same row grain (cells decode rows-fastest, sharing LLC).
def public matmul_grid(units : int; unit_rows : int64; oversplit : int; work : int64; ntok : int64; tokq : int) : int2 {
    let rows = units * int(unit_rows)
    let c1 = matmul_chunks(rows, oversplit, work)
    if (g_batch_grid_2d == 0 || c1 <= 1) {
        return int2(c1, 1)
    }
    let L = lanes_for_work(work, g_batch_lane_cap)
    let ntile = int(ntok / int64(tokq))
    // grain-starved = the 1-D count only reaches L by going sub-grain (matmul_chunks fills to L);
    // the token axis supplies the missing parallelism at FULL row grain instead — weight rows
    // stream in grain-sized spans, re-read once per token cell
    let gcap = g_matmul_min_chunk_rows > 0 ? clamp(rows / g_matmul_min_chunk_rows, 1, c1) : c1
    if (gcap >= L || ntile < 2) {   // not grain-starved, or no token axis to split
        return int2(c1, 1)
    }
    let rc = clamp(gcap, 1, max(units, 1))   // row cells finer than one unit are empty claims
    var ntc = 1
    if (g_batch_grid_2d == 1) {
        ntc = min((int(ntok) + 15) / 16, ntile)
    } else {
        // smallest whole-wave ntc covering the oversplit target; alignment that can't fit the
        // available tiles stays 1-D (a clamped ntc would be unaligned = strategy 1 in disguise)
        let step = L / gcd_int(rc, L)
        let need = (L * max(oversplit, 1) + rc - 1) / rc
        ntc = ((need + step - 1) / step) * step
        if (ntc > ntile) {
            return int2(c1, 1)
        }
    }
    return ntc > 1 ? int2(rc, ntc) : int2(c1, 1)
}

// Coarser grain for GEMV-shaped splits (grain 16 -> 64 when either side is a single row):
// a decode matvec row is far less work than a GEMM row reused across ntok tokens (EPYC 9654:
// grain 64 = +13-15% decode at default threads). 0 disables.
var g_matmul_min_chunk_rows_gemv = 64
def public set_matmul_min_chunk_rows_gemv(v : int) { g_matmul_min_chunk_rows_gemv = max(v, 0) }
def public get_matmul_min_chunk_rows_gemv() : int => g_matmul_min_chunk_rows_gemv

// GEMV tail: the one-chunk-per-lane equal split leaves the join waiting out the SLOWEST lane's
// whole chunk (median lane idles 14-24% of every GEMV stage, per-lane trace 3990X). >1 publishes
// wave-aligned chunks per lane so finished lanes keep serving (only bites past 64*waves*lanes rows); 1 = equal split.
var g_gemv_chunks_per_lane = 8
def public set_gemv_chunks_per_lane(v : int) { g_gemv_chunks_per_lane = max(v, 1) }
def public get_gemv_chunks_per_lane() : int => g_gemv_chunks_per_lane

// Wave fill: when the grain-derived count lands below admitted lanes, round UP to one full wave —
// underfilling always idles more than going sub-grain (30B decode router: 128 rows/grain 64 = 2
// chunks on 16 lanes, 14 idle, ~3.3% of token). rows < lanes is the only natural floor.
var g_gemv_wave_fill = true
def public set_gemv_wave_fill(v : bool) { g_gemv_wave_fill = v }
def public get_gemv_wave_fill() : bool => g_gemv_wave_fill

//! matmul_chunks for GEMV-shaped dispatches (single-token mm/group3/groupn): L = lanes_for_work
//! (work, gemv cap); 1 => inline; else the coarser GEMV grain, capped at ONE chunk per lane (a
//! decode chunk is one bandwidth stream — EPYC T=24: last lane's +1 chunk = 37% of op wall).
def public matmul_chunks_gemv(rows : int; oversplit : int; work : int64) : int {
    let L = lanes_for_work(work, g_gemv_lane_cap)
    if (L <= 1) {
        return 1
    }
    if (g_matmul_min_chunk_rows_gemv <= 0) {
        return L * max(oversplit, 1)
    }
    if (g_gemv_chunks_per_lane > 1) {
        let waves = min(rows / (g_matmul_min_chunk_rows_gemv * L), g_gemv_chunks_per_lane)
        if (waves >= 1) {
            let chunks = waves * L
            assert_wave_aligned(chunks, L)
            return chunks
        }
        // fewer than one grain-sized chunk per lane — the grain-limited split below applies
    }
    let n = clamp(rows / g_matmul_min_chunk_rows_gemv, 1, L)
    let chunks = (g_gemv_wave_fill && n < L) ? clamp(rows, 1, L) : n
    assert_wave_aligned(chunks, L)
    return chunks
}

//! LPT (longest-processing-time-first) claim order for a region-list dispatch with known unequal
//! per-region costs: sort (id, cost) biggest-cost first (ties: lowest id) so the self-serve chunk
//! queue front-loads expensive regions and drains cheap ones last. Use whenever cost is known at build time.
def public lpt_order(var ord : array<int2>) {
    ord |> sort() <| cmp_by(-_.y, _.x)
}

//! Chunk count for a fused-chain stage over `groups` 32-row quant groups: the GEMV shaper's count,
//! except fine-grain mode (gemv_chunks_per_lane > 1) splits at GROUP granularity (capped at
//! lanes×fine) so a ragged last wave costs one 32-row chunk, not a whole lane's share (~25% join tail fix, 3990X).
def public chain_stage_chunks(groups : int; rows : int; work : int64) : int {
    if (g_gemv_chunks_per_lane > 1) {
        let L = lanes_for_work(work, g_gemv_lane_cap)
        if (L > 1) {
            return min(groups, L * g_gemv_chunks_per_lane)
        }
    }
    return matmul_chunks_gemv(rows, 1, work)
}

//! y = W·x — matrix-vector product, the dominant LLM compute kernel. W is row-major [d x n],
//! x is [n], y is [d]; each y[i] is one dot of W's row i with x (n = input width, d = output width).
//! Large matmuls thread output rows (requires an enclosing with_job_que); small stay single-thread.
def matmul(var y : array<float>; w : array<float> | #; x : array<float>; n, d : int64) {
    matmul_at(y, unsafe(addr<float const?>(w[0])), x, n, d)
}

//! Borrowed-plane form of the blob+offset matvec.
def matmul(var y : array<float>; w : PlaneF; woff : int64; x : array<float>; n, d : int64) {
    matmul_at(y, plane_at(w, woff), x, n, d)
}

//! Blob+offset form: the weight is rows [d x n] at element offset `woff` inside `w` — no
//! array_view (the view's block invoke is an LLVM optimization boundary; the kernel only ever
//! wanted the base pointer).
def matmul(var y : array<float>; w : array<float>; woff : int64; x : array<float>; n, d : int64) {
    matmul_at(y, unsafe(addr<float const?>(w[woff])), x, n, d)
}

//! y[i] = W[i] . x for the rows [rb, re) of `wp` [d][n], on the calling lane: `matmul`'s chunk body, and the whole
//! matvec where a dispatch costs more than it splits (the VAD's few-hundred-row chunks).
def matvec_rows(var yp : float?; wp, xp : float const?; n, rb, re : int64) {
    unsafe {
        for (i in range64(rb, re)) {
            yp[i] = dot(wp + i * n, xp, n)
        }
    }
}

def private matmul_at(var y : array<float>; wp : float const?; x : array<float>; n, d : int64) {
    unsafe {
        matmul(addr(y[0]), wp, addr<float const?>(x[0]), n, d)
    }
}

//! Borrowed pointers all round
def matmul(var yp : float?; wp, xp : float const?; n, d : int64) {
    unsafe {
        maybe_parallel_for(0, int(d), matmul_chunks_gemv(int(d), 1, n * d)) $(rb, re) {
            matvec_rows(yp, wp, xp, n, int64(rb), int64(re))
        }
    }
}

let PAR_COPY_CHUNK = 2_097_152l

[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-arena")]
def par_memcpy(var dst : void?; src : void?; bytes : int64) {
    if (bytes < PAR_COPY_CHUNK * 2l || !is_job_que_available()) {
        unsafe(memcpy(dst, src, bytes))
        return
    }
    let nch = int((bytes + PAR_COPY_CHUNK - 1l) / PAR_COPY_CHUNK)
    var d8 = unsafe(reinterpret<uint8?>(dst))
    var s8 = unsafe(reinterpret<uint8?>(src))
    maybe_parallel_for(0, nch, nch) $(cb, ce) {
        unsafe {
            for (c in range(cb, ce)) {
                let off = int64(c) * PAR_COPY_CHUNK
                memcpy(reinterpret<void?>(d8 + off), reinterpret<void?>(s8 + off), min(PAR_COPY_CHUNK, bytes - off))
            }
        }
    }
}

//! `bytes` zeroes at `dst`, the same split
def par_zero(var dst : void?; bytes : int64) {
    var d8 = unsafe(reinterpret<uint8?>(dst))
    let nch = int((bytes + PAR_COPY_CHUNK - 1l) / PAR_COPY_CHUNK)
    maybe_parallel_for(bytes >= PAR_COPY_CHUNK * 2l, 0, nch, nch) $(cb, ce) {
        unsafe {
            for (c in range(cb, ce)) {
                let off = int64(c) * PAR_COPY_CHUNK
                memset8(d8 + off, 0u8, int(min(PAR_COPY_CHUNK, bytes - off)))
            }
        }
    }
}

//! [C][T] -> [T][C]
def transpose_ct(x : array<float>; c, t : int64; @scratch var y : array<float>) {
    unsafe(scratch_resize(y, c * t))
    for (ci in range64(c)) {
        let row = ci * t
        for (ti in range64(t)) {
            y[ti * c + ci] = x[row + ti]
        }
    }
}

//! Batched fp32 GEMM for prefill: Y [ntok x d] = X [ntok x n]·Wᵀ, W row-major [d x n]. Both
//! token-major. Four weight rows by four tokens a tile, the tails through `dot`; a tile's outputs
//! agree with ntok× matmul to the tile's rounding, the tails bit-for-bit.
def matmul_batch(var y : array<float>; w : array<float> | #; x : array<float>; n, d, ntok : int64) {
    unsafe {
        matmul_batch_core(addr(y[0]), addr<float const?>(w[0]), addr<float const?>(x[0]), n, d, ntok)
    }
}

//! Four weight rows by four tokens, each output a dot over n in its own accumulator; `yp` at
//! y[t0 * d + i0] (token-major), `wp` at row i0, `xp` at token t0. Public: the tuner's
//! [dasllama_grid] scan reads it.
[hint(unsafe_range_check, noalias = yp, noalias = wp, noalias = xp)]
def template f32_batch_tile_template(var yp : float ?; wp, xp : float const ?; n, d : int64) : void {
    var a00 = 0.0; var a01 = 0.0; var a02 = 0.0; var a03 = 0.0
    var a10 = 0.0; var a11 = 0.0; var a12 = 0.0; var a13 = 0.0
    var a20 = 0.0; var a21 = 0.0; var a22 = 0.0; var a23 = 0.0
    var a30 = 0.0; var a31 = 0.0; var a32 = 0.0; var a33 = 0.0
    let w1 = unsafe(wp + n); let w2 = unsafe(wp + 2l * n); let w3 = unsafe(wp + 3l * n)
    let x1 = unsafe(xp + n); let x2 = unsafe(xp + 2l * n); let x3 = unsafe(xp + 3l * n)
    for [tune = 1] (j in range64(n)) {
        unsafe {
            let xa = xp[j]; let xb = x1[j]; let xc = x2[j]; let xd = x3[j]
            let wa = wp[j]
            a00 = mad(wa, xa, a00); a01 = mad(wa, xb, a01); a02 = mad(wa, xc, a02); a03 = mad(wa, xd, a03)
            let wb = w1[j]
            a10 = mad(wb, xa, a10); a11 = mad(wb, xb, a11); a12 = mad(wb, xc, a12); a13 = mad(wb, xd, a13)
            let wc = w2[j]
            a20 = mad(wc, xa, a20); a21 = mad(wc, xb, a21); a22 = mad(wc, xc, a22); a23 = mad(wc, xd, a23)
            let wd = w3[j]
            a30 = mad(wd, xa, a30); a31 = mad(wd, xb, a31); a32 = mad(wd, xc, a32); a33 = mad(wd, xd, a33)
        }
    }
    unsafe {
        yp[0l] = a00; yp[1l] = a10; yp[2l] = a20; yp[3l] = a30
        yp[d] = a01; yp[d + 1l] = a11; yp[d + 2l] = a21; yp[d + 3l] = a31
        yp[2l * d] = a02; yp[2l * d + 1l] = a12; yp[2l * d + 2l] = a22; yp[2l * d + 3l] = a32
        yp[3l * d] = a03; yp[3l * d + 1l] = a13; yp[3l * d + 2l] = a23; yp[3l * d + 3l] = a33
    }
}
[hint(unsafe_range_check, noalias = yp, noalias = wp, noalias = xp), tuned(fallback = "vec8")]
def f32_batch_tile(var yp : float?; wp, xp : float const?; n, d : int64) {}

//! The f32 tile over a bf16 weight plane: the same sixteen accumulators, each weight widened by the
//! exact high-half shift as it is read, so a bf16 plane pays half the weight bytes for the same products.
[hint(unsafe_range_check, noalias = yp, noalias = wp, noalias = xp)]
def template bf16_batch_tile_template(var yp : float ?; wp : uint16 const ?; xp : float const ?; n, d : int64) : void {
    var a00 = 0.0; var a01 = 0.0; var a02 = 0.0; var a03 = 0.0
    var a10 = 0.0; var a11 = 0.0; var a12 = 0.0; var a13 = 0.0
    var a20 = 0.0; var a21 = 0.0; var a22 = 0.0; var a23 = 0.0
    var a30 = 0.0; var a31 = 0.0; var a32 = 0.0; var a33 = 0.0
    let w1 = unsafe(wp + n); let w2 = unsafe(wp + 2l * n); let w3 = unsafe(wp + 3l * n)
    let x1 = unsafe(xp + n); let x2 = unsafe(xp + 2l * n); let x3 = unsafe(xp + 3l * n)
    for [tune = 1] (j in range64(n)) {
        unsafe {
            let xa = xp[j]; let xb = x1[j]; let xc = x2[j]; let xd = x3[j]
            let wa = reinterpret<float>(uint(wp[j]) << 16u)
            a00 = mad(wa, xa, a00); a01 = mad(wa, xb, a01); a02 = mad(wa, xc, a02); a03 = mad(wa, xd, a03)
            let wb = reinterpret<float>(uint(w1[j]) << 16u)
            a10 = mad(wb, xa, a10); a11 = mad(wb, xb, a11); a12 = mad(wb, xc, a12); a13 = mad(wb, xd, a13)
            let wc = reinterpret<float>(uint(w2[j]) << 16u)
            a20 = mad(wc, xa, a20); a21 = mad(wc, xb, a21); a22 = mad(wc, xc, a22); a23 = mad(wc, xd, a23)
            let wd = reinterpret<float>(uint(w3[j]) << 16u)
            a30 = mad(wd, xa, a30); a31 = mad(wd, xb, a31); a32 = mad(wd, xc, a32); a33 = mad(wd, xd, a33)
        }
    }
    unsafe {
        yp[0l] = a00; yp[1l] = a10; yp[2l] = a20; yp[3l] = a30
        yp[d] = a01; yp[d + 1l] = a11; yp[d + 2l] = a21; yp[d + 3l] = a31
        yp[2l * d] = a02; yp[2l * d + 1l] = a12; yp[2l * d + 2l] = a22; yp[2l * d + 3l] = a32
        yp[3l * d] = a03; yp[3l * d + 1l] = a13; yp[3l * d + 2l] = a23; yp[3l * d + 3l] = a33
    }
}
[hint(unsafe_range_check, noalias = yp, noalias = wp, noalias = xp), tuned(fallback = "vec8")]
def bf16_batch_tile(var yp : float?; wp : uint16 const?; xp : float const?; n, d : int64) {}

//! the walk's tile and tail dot by weight lattice: the f32 plane's and the bf16 plane's
def private batch_tile(var yp : float?; wp : float const?; xp : float const?; n, d : int64) {
    f32_batch_tile(yp, wp, xp, n, d)
}
def private batch_tile(var yp : float?; wp : uint16 const?; xp : float const?; n, d : int64) {
    bf16_batch_tile(yp, wp, xp, n, d)
}
def private row_dot(wrow : float const?; xrow : float const?; n : int64) : float => dot(wrow, xrow, n)
def private row_dot(wrow : uint16 const?; xrow : float const?; n : int64) : float => dot_bf16(xrow, wrow, n)

//! The tile walk over rows [r0, r1) by tokens [t0, t1) in token blocks of `x_block_tok`, over an f32 or a
//! bf16 weight plane
[hint(noalias = yp, noalias = wp, noalias = xp), arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#f32-batch-tile-lattice")]
def batch_tile_block(var yp : float?; wp : auto const?; xp : float const?; n, d, r0, r1, t0, t1, x_block_tok : int64) {
    let ra = min(r1, ((r0 + 3l) / 4l) * 4l)
    let r4 = ra + ((r1 - ra) / 4l) * 4l
    batch_dot_rows(yp, wp, xp, n, d, r0, ra, t0, t1)
    var tbeg = t0
    while (tbeg < t1) {
        let tend = min(tbeg + x_block_tok, t1)
        let t4 = tbeg + ((tend - tbeg) / 4l) * 4l
        var i = ra
        while (i < r4) {
            unsafe {
                let wrow = wp + i * n
                var tk = tbeg
                while (tk < t4) {
                    batch_tile(yp + tk * d + i, wrow, xp + tk * n, n, d)
                    tk += 4l
                }
            }
            batch_dot_rows(yp, wp, xp, n, d, i, i + 4l, t4, tend)
            i += 4l
        }
        batch_dot_rows(yp, wp, xp, n, d, r4, r1, tbeg, tend)
        tbeg = tend
    }
}

//! Rows [r0, r1) by tokens [t0, t1), each output its own `dot`: the tile walk's tails and the row nest
//! share it, and the outputs are independent, so the loop order moves no bit.
[hint(noalias = yp, noalias = wp, noalias = xp), arch(at = "../ARCHITECTURE_CPU_KERNELS.md#kernel-visibility-lifted-workers")]
def batch_dot_rows(var yp : float?; wp : auto const?; xp : float const?; n, d, r0, r1, t0, t1 : int64) {
    unsafe {
        for (i in range64(r0, r1)) {
            let wrow = wp + i * n
            for (tk in range64(t0, t1)) {
                yp[tk * d + i] = row_dot(wrow, xp + tk * n, n)
            }
        }
    }
}

//! The X rows one tile-walk block reads stay in one core's L2 while every row tile re-reads them: the
//! block's bytes, under the box's q8 budget, whole tiles. 256 KB is `harness/f32_batch_race.das`'s
//! pick; the setter is that race's lever.
var private g_f32_batch_x_block = 256l * 1024l
def public set_f32_batch_x_block(bytes : int64) { g_f32_batch_x_block = max(bytes, 4l * 1024l) }
def public get_f32_batch_x_block() : int64 => g_f32_batch_x_block
//! Under this dot length the row nest (`batch_dot_rows`) serves instead of the tile. Shipped at 1, so
//! the tile serves every length; the setter is the lever to the nest arm (`harness/f32_batch_race.das`,
//! `tests/test_prefill.das`'s bit-exact cells).
var private g_f32_batch_tile_min_n = 1l
def public set_f32_batch_tile_min_n(n : int64) { g_f32_batch_tile_min_n = max(n, 1l) }
def public get_f32_batch_tile_min_n() : int64 => g_f32_batch_tile_min_n

def private f32_batch_token_block(n, ntok : int64) : int64 {
    let fit = min(get_q8_l2_budget(), g_f32_batch_x_block) / max(n * 4l, 1l)
    return clamp((fit / 4l) * 4l, 4l, max(ntok, 4l))
}

//! The row nest over rows [0, d) by every token, the rows split across the lanes: every output the
//! per-token `dot`'s bits
def private batch_rows_core(var yp : float?; wp : auto const?; xp : float const?; n, d, ntok : int64) {
    var myp = yp
    let rch = matmul_chunks(int(d), get_q8_batch_chunks_per_job(), n * d * ntok)
    maybe_parallel_for(0, int(d), rch) $(rb, re) {
        batch_dot_rows(myp, wp, xp, n, d, int64(rb), int64(re), 0l, ntok)
    }
}

// The fp32 batch GEMM core: 1-D row split, except ROW-STARVED shapes (MoE router: d=n_expert=128,
// grain 16 => 8 chunks idling half a 16-lane box) split tokens too — a flat (row-chunk × token-block)
// domain. Disjoint stores, the same tile walk per (row range, token range) either way.
def private matmul_batch_core(var yp : float?; wp : auto const?; xp : float const?; n, d, ntok : int64) {
    return if (f32_tile_pin_serves(yp, wp, xp, n, d, ntok))
    var myp = yp
    if (n < g_f32_batch_tile_min_n) {   // the row nest: the knob's arm, reached under the lever alone
        batch_rows_core(yp, wp, xp, n, d, ntok)
        return
    }
    let row_tiles = (d + 3l) / 4l   // the dispatch unit: every chunk edge sits on the tile lattice
    let rch = matmul_chunks(int(row_tiles), get_q8_batch_chunks_per_job(), n * d * ntok)
    let L = lanes_for_work(n * d * ntok, g_batch_lane_cap)
    let tb = (rch < L && ntok >= 128l) ? min(int64((2 * L + rch - 1) / rch), ntok / 64l) : 1l
    let x_block_tok = f32_batch_token_block(n, ntok)
    if (tb <= 1l) {
        maybe_parallel_for(0, int(row_tiles), rch) $(rb, re) {
            batch_tile_block(myp, wp, xp, n, d, int64(rb) * 4l, min(int64(re) * 4l, d), 0l, ntok, x_block_tok)
        }
        return
    }
    let tiles_per = (row_tiles + int64(rch) - 1l) / int64(rch)
    let tok_per = (((ntok + tb - 1l) / tb + 3l) / 4l) * 4l   // whole tiles on the token axis too
    maybe_parallel_for(0, int(int64(rch) * tb), int(int64(rch) * tb)) $(cb, ce) {
        for (c in range(cb, ce)) {
            let rc = int64(c) / tb
            let tc = int64(c) % tb
            let r0 = min(rc * tiles_per * 4l, d)
            let r1 = min(r0 + tiles_per * 4l, d)
            let t1 = min(tc * tok_per + tok_per, ntok)
            batch_tile_block(myp, wp, xp, n, d, r0, r1, tc * tok_per, t1, x_block_tok)
        }
    }
}

// ===== float-plane batch override (the "+AMX"/accelerate tier) =====
// fp32/bf16 BATCH slots only (quant stays NEON — crossover verdict in the accelerate driver
// header). false = fall through to the portable body; off by default (raw tier bit-unchanged).
typedef FpBatchOverrideFn = function<(var yp : float?; wp : float const?; xp : float const?; n : int64; d : int64; ntok : int64) : bool>
typedef Bf16BatchOverrideFn = function<(var yp : float?; wp : uint16 const?; xp : float const?; n : int64; d : int64; ntok : int64) : bool>

[unused_argument(yp, wp, xp, n, d, ntok)]
def private fp_batch_override_unset(var yp : float?; wp : float const?; xp : float const?; n, d, ntok : int64) : bool => false

[unused_argument(yp, wp, xp, n, d, ntok)]
def private bf16_batch_override_unset(var yp : float?; wp : uint16 const?; xp : float const?; n, d, ntok : int64) : bool => false

var private g_mm_fp_batch_override : FpBatchOverrideFn = @@fp_batch_override_unset
var private g_mm_bf16_batch_override : Bf16BatchOverrideFn = @@bf16_batch_override_unset
var private g_fp_override_active = false
var private g_fp_override_min_ntok = 32l

//! Install the float-plane batch override (the accelerate driver). min_ntok gates the donor to
//! batch shapes; 1 arms it for decode GEMV too (the M4/M5-SME applicability probe lane).
def set_float_batch_override(fp : FpBatchOverrideFn; bf16 : Bf16BatchOverrideFn; min_ntok : int64) {
    g_mm_fp_batch_override = fp
    g_mm_bf16_batch_override = bf16
    g_fp_override_min_ntok = min_ntok
    g_fp_override_active = true
}

def clear_float_batch_override() {
    g_mm_fp_batch_override = @@fp_batch_override_unset
    g_mm_bf16_batch_override = @@bf16_batch_override_unset
    g_fp_override_active = false
}

[init]
def private restore_float_override_defaults {
    if (g_mm_fp_batch_override == null) {
        g_mm_fp_batch_override = @@fp_batch_override_unset
    }
    if (g_mm_bf16_batch_override == null) {
        g_mm_bf16_batch_override = @@bf16_batch_override_unset
    }
}

def float_batch_override_active() : bool => g_fp_override_active

//! The installed float-batch override as ``set_float_batch_override`` takes it, and whether one is installed - a caller
//! that clears it puts it back through ``set_float_batch_override`` where ``active`` reads true.
def float_batch_override() : tuple<active : bool; fp : FpBatchOverrideFn; bf16 : Bf16BatchOverrideFn; min_ntok : int64>
    => (active = g_fp_override_active, fp = g_mm_fp_batch_override, bf16 = g_mm_bf16_batch_override, min_ntok = g_fp_override_min_ntok)

//! The f32 tile pin: a parity rail's own seat, apart from the float-batch override, serving every fp32 batch GEMM
//! (`matmul_batch_core`'s f32 plane) ahead of that override; null is unpinned. The bf16 plane is never pinned.
var private g_f32_tile_pin : FpBatchOverrideFn
var private g_f32_tile_pin_said : table<string>   //! the pin's announce, made once

//! Seats `fn` as the f32 tile pin (null unpins) and answers the pin it replaced, for the caller to put back
def set_f32_tile_pin(fn : FpBatchOverrideFn) : FpBatchOverrideFn {
    if (fn != null) {
        gpu_said_once(g_f32_tile_pin_said, LOG_INFO, "math: ", "set_f32_tile_pin - a pinned tile serves every fp32 batch GEMM ahead of the float-batch override")
    }
    let prev = g_f32_tile_pin
    g_f32_tile_pin = fn
    return prev
}

def f32_tile_pinned() : bool => g_f32_tile_pin != null

def private f32_tile_pin_serves(var yp : float?; wp : float const?; xp : float const?; n, d, ntok : int64) : bool =>
    g_f32_tile_pin != null && invoke(g_f32_tile_pin, yp, wp, xp, n, d, ntok)
[unused_argument(yp, wp, xp, n, d, ntok)]
def private f32_tile_pin_serves(var yp : float?; wp : uint16 const?; xp : float const?; n, d, ntok : int64) : bool => false

//! the float-plane override's answer for an f32 batch: off while the tile pin holds the plane
def private fp_override_serves(var yp : float?; wp : float const?; xp : float const?; n, d, ntok : int64) : bool {
    return (g_fp_override_active && g_f32_tile_pin == null && ntok >= g_fp_override_min_ntok
        && invoke(g_mm_fp_batch_override, yp, wp, xp, n, d, ntok))
}

//! the stamped bf16-weight tile family's batch walk (dasllama_math_gen registers it): true when it
//! served the call, false where the family declines or the shape is off its lattice
typedef Bf16BatchGenFn = function<(var yp : float?; wp : uint16 const?; xp : float const?; n : int64; d : int64; ntok : int64) : bool>
var private g_bf16_batch_gen : Bf16BatchGenFn
def set_bf16_batch_gen(fn : Bf16BatchGenFn) {
    g_bf16_batch_gen = fn
}
def get_bf16_batch_gen() : Bf16BatchGenFn => g_bf16_batch_gen

// the one body: the float-override seam then the core. Both weight forms below reach it with a
// base pointer, so a borrowed plane and an owned blob take the identical route.
def private matmul_batch_at(var y : array<float>; wp : float const?; x : array<float>; n, d, ntok : int64) {
    unsafe {
        matmul_batch(addr(y[0]), wp, addr<float const?>(x[0]), n, d, ntok)
    }
}

def matmul_batch(var yp : float?; wp, xp : float const?; n, d, ntok : int64) {
    return if (fp_override_serves(yp, wp, xp, n, d, ntok))
    matmul_batch_core(yp, wp, xp, n, d, ntok)
}

//! Blob+offset form of matmul_batch (see the matmul woff overload).
def matmul_batch(var y : array<float>; w : array<float>; woff : int64; x : array<float>; n, d, ntok : int64) {
    matmul_batch_at(y, unsafe(addr<float const?>(w[woff])), x, n, d, ntok)
}

def matmul_batch_rows(var yp : float?; wp, xp : float const?; n, d, ntok : int64) {
    batch_rows_core(yp, wp, xp, n, d, ntok)
}

//! The blob+offset batch through the row nest, no knob and no override seam: every output the
//! per-token `matmul`'s bits. A batch whose outputs decide something decode decides on the GEMV's
//! bits - the MoE router's top-k - takes it; the tile's lanes would part a near tie.
def matmul_batch_rows(var y : array<float>; w : array<float>; woff : int64; x : array<float>; n, d, ntok : int64) {
    unsafe {
        matmul_batch_rows(addr(y[0]), addr<float const?>(w[woff]), addr<float const?>(x[0]), n, d, ntok)
    }
}

//! Borrowed-plane form: the weights live in a prepared image, indexed from `woff`.
def matmul_batch(var y : array<float>; w : PlaneF; woff : int64; x : array<float>; n, d, ntok : int64) {
    matmul_batch_at(y, plane_at(w, woff), x, n, d, ntok)
}

//! Both sides borrowed — a baked table (gemma4a's positional embedding) driving a baked weight.
def matmul_batch(var y : array<float>; w : PlaneF; woff : int64; x : PlaneF; n, d, ntok : int64) {
    var yp = unsafe(addr(y[0]))
    let wp = plane_at(w, woff)
    let xp = plane_at(x, 0l)
    return if (fp_override_serves(yp, wp, xp, n, d, ntok))
    matmul_batch_core(yp, wp, xp, n, d, ntok)
}

//! Batched matvec against a native-BF16 weight [d x n] at halfword offset woff: Y [ntok x d]
//! token-major, the fp32 tile walk over the halfword plane (the widen is exact, so the outputs are
//! matmul_batch's over the expanded plane). Decode (ntok == 1) takes the GEMV chunk shaper.
def matmul_bf16_batch(var y : array<float>; w : array<uint16>; woff : int64; x : array<float>; n, d, ntok : int64) {
    matmul_bf16_batch_at(y, unsafe(addr<uint16 const?>(w[woff])), x, n, d, ntok)
}

//! Borrowed-plane form: the BF16 weights live in a prepared image, indexed from `woff`.
def matmul_bf16_batch(var y : array<float>; w : PlaneU16; woff : int64; x : array<float>; n, d, ntok : int64) {
    matmul_bf16_batch_at(y, plane_at(w, woff), x, n, d, ntok)
}

def private matmul_bf16_batch_at(var y : array<float>; wp : uint16 const?; x : array<float>; n, d, ntok : int64) {
    unsafe {
        var yp = addr(y[0])
        let xp = addr<float const?>(x[0])
        if (g_fp_override_active && ntok >= g_fp_override_min_ntok && invoke(g_mm_bf16_batch_override, yp, wp, xp, n, d, ntok)) {
            return
        }
        if (ntok > 1l) {
            if (g_bf16_batch_gen != null && invoke(g_bf16_batch_gen, yp, wp, xp, n, d, ntok)) {
                return
            }
            matmul_batch_core(yp, wp, xp, n, d, ntok)
            return
        }
        let nch = matmul_chunks_gemv(int(d), 1, n * d)
        maybe_parallel_for(0, int(d), nch) $(rb, re) {
            unsafe {
                for (i in range(rb, re)) {
                    yp[int64(i)] = dot_bf16(xp, wp + int64(i) * n, n)
                }
            }
        }
    }
}

// ===== fp32 micro-GEMM: C[M x N] += A[M x K] * B[K x N] (B's N contiguous = SIMD dim) =====
// Broadcast-A FMA register-tile form (zero horizontal reduce) that makes flash attention's QKᵀ
// and P·V fast; single-thread, pointer-based (fork-callable). Tolerance-equal to scalar (FMA reorders low bits).

// Scalar C += A·B over rows [i0,i1) × cols [j0,j1) — the L-shaped remainder the 4×16 tile leaves.
[hint(noalias = cp, noalias = ap, noalias = bp)]
def private gemm_f32_region(var cp : float?; ap, bp : float const?; i0, i1, j0, j1, K, N : int64) {
    unsafe {
        for (i in range64(i0, i1)) {
            let crow = i * N
            for (kk in range64(K)) {
                let a = ap[i * K + kk]
                let brow = kk * N
                for (j in range64(j0, j1)) {
                    cp[crow + j] = mad(bp[brow + j], a, cp[crow + j])
                }
            }
        }
    }
}

// 4-row × 16-col tile: 16 float4 accumulators, broadcast-A FMA, no horizontal reduce. C += (cols
// [j0,j0+16) of rows [i0,i0+4)). N is the row stride of C/B; K the row stride / inner dim of A/B.
// Template public (not private): the tuner harness's cross-module [dasllama_grid] scan must see it.
[hint(noalias = cp, noalias = ap, noalias = bp)]
def template gemm_f32_uk_4x16_template(var cp : float ?; ap, bp : float const ?; i0, j0, K, N : int64) : void {
    unsafe {
        let o0 = (i0 + 0l) * N + j0; let o1 = (i0 + 1l) * N + j0
        let o2 = (i0 + 2l) * N + j0; let o3 = (i0 + 3l) * N + j0
        var r0a = *reinterpret<float4?>(cp + o0);       var r0b = *reinterpret<float4?>(cp + o0 + 4l)
        var r0c = *reinterpret<float4?>(cp + o0 + 8l);  var r0d = *reinterpret<float4?>(cp + o0 + 12l)
        var r1a = *reinterpret<float4?>(cp + o1);       var r1b = *reinterpret<float4?>(cp + o1 + 4l)
        var r1c = *reinterpret<float4?>(cp + o1 + 8l);  var r1d = *reinterpret<float4?>(cp + o1 + 12l)
        var r2a = *reinterpret<float4?>(cp + o2);       var r2b = *reinterpret<float4?>(cp + o2 + 4l)
        var r2c = *reinterpret<float4?>(cp + o2 + 8l);  var r2d = *reinterpret<float4?>(cp + o2 + 12l)
        var r3a = *reinterpret<float4?>(cp + o3);       var r3b = *reinterpret<float4?>(cp + o3 + 4l)
        var r3c = *reinterpret<float4?>(cp + o3 + 8l);  var r3d = *reinterpret<float4?>(cp + o3 + 12l)
        for [tune = 1] (kk in range64(K)) {             // fallback u2: ~3% over the rolled loop; same accumulation order
            let bo = kk * N + j0
            let b0 = *reinterpret<float4 const?>(bp + bo);      let b1 = *reinterpret<float4 const?>(bp + bo + 4l)
            let b2 = *reinterpret<float4 const?>(bp + bo + 8l); let b3 = *reinterpret<float4 const?>(bp + bo + 12l)
            let a0 = ap[(i0 + 0l) * K + kk]; let v0 = float4(a0, a0, a0, a0)
            r0a = mad(b0, v0, r0a); r0b = mad(b1, v0, r0b); r0c = mad(b2, v0, r0c); r0d = mad(b3, v0, r0d)
            let a1 = ap[(i0 + 1l) * K + kk]; let v1 = float4(a1, a1, a1, a1)
            r1a = mad(b0, v1, r1a); r1b = mad(b1, v1, r1b); r1c = mad(b2, v1, r1c); r1d = mad(b3, v1, r1d)
            let a2 = ap[(i0 + 2l) * K + kk]; let v2 = float4(a2, a2, a2, a2)
            r2a = mad(b0, v2, r2a); r2b = mad(b1, v2, r2b); r2c = mad(b2, v2, r2c); r2d = mad(b3, v2, r2d)
            let a3 = ap[(i0 + 3l) * K + kk]; let v3 = float4(a3, a3, a3, a3)
            r3a = mad(b0, v3, r3a); r3b = mad(b1, v3, r3b); r3c = mad(b2, v3, r3c); r3d = mad(b3, v3, r3d)
        }
        *reinterpret<float4?>(cp + o0) = r0a;       *reinterpret<float4?>(cp + o0 + 4l) = r0b
        *reinterpret<float4?>(cp + o0 + 8l) = r0c;  *reinterpret<float4?>(cp + o0 + 12l) = r0d
        *reinterpret<float4?>(cp + o1) = r1a;       *reinterpret<float4?>(cp + o1 + 4l) = r1b
        *reinterpret<float4?>(cp + o1 + 8l) = r1c;  *reinterpret<float4?>(cp + o1 + 12l) = r1d
        *reinterpret<float4?>(cp + o2) = r2a;       *reinterpret<float4?>(cp + o2 + 4l) = r2b
        *reinterpret<float4?>(cp + o2 + 8l) = r2c;  *reinterpret<float4?>(cp + o2 + 12l) = r2d
        *reinterpret<float4?>(cp + o3) = r3a;       *reinterpret<float4?>(cp + o3 + 4l) = r3b
        *reinterpret<float4?>(cp + o3 + 8l) = r3c;  *reinterpret<float4?>(cp + o3 + 12l) = r3d
    }
}

[hint(noalias = cp, noalias = ap, noalias = bp), tuned(fallback = "u2")]
def private gemm_f32_uk_4x16(var cp : float?; ap, bp : float const?; i0, j0, K, N : int64) {}

//! the family's reference values: no stamped tile, so the hand-written tile serves; a full tile is sixteen columns
def gemm_f32_mr_gen() : int => 0
def gemm_f32_cols_gen() : int => 16

[never_fast_math, hint(unsafe_range_check, noalias = cp, noalias = ap, noalias = bp)]
def gemm_f32_row_gen(var cp : float?; ap, bp : float const?; i0, j0, nc, kn, cs, astride, bs : int64) : void {
    //! one row of the reference: C[i0][j0 .. j0 + nc) += A[i0] x B over `kn` k positions, the planes' row strides `cs`,
    //! `astride` and `bs`. Fast math never reaches the family: a regrouped sum would land a tile shape's own bits
    unsafe {
        for (j in range64(j0, j0 + nc)) {
            var acc = cp[i0 * cs + j]
            for (kk in range64(kn)) {
                acc = mad(bp[kk * bs + j], ap[i0 * astride + kk], acc)
            }
            cp[i0 * cs + j] = acc
        }
    }
}

//! 1 where the target converts halves in hardware (the JIT's own answer), 0 from the reference body
def target_half_converts_gen() : int => 0

[never_fast_math,
 tune_perm(width = 128, mr = 4, nv = 4, kstep = 1, requires = "neon"),
 tune_perm(width = 128, mr = 6, nv = 2, kstep = 1),
 tune_perm(width = 128, mr = 4, nv = 2, kstep = 1),
 tune_perm(width = 256, mr = 6, nv = 2, kstep = 1, requires = "avx2"),
 tune_perm(width = 512, mr = 8, nv = 3, kstep = 1, requires = "avx512bw"),
 tune_companion(fn = "gemm_f32_row_gen", src = "gemm_f32_row_template"),
 tune_companion(fn = "gemm_f32_mr_gen", src = "grp_layout_template"),
 tune_companion(fn = "gemm_f32_cols_gen", src = "gemm_f32_cols_template"),
 tune_companion(fn = "target_half_converts_gen", src = "half_converts_template"),
 tune(src = "gemm_f32_tile_template", fallback = "width512_mr8_nv3_kstep1;width256_mr6_nv2_kstep1;width128_mr4_nv4_kstep1;width128_mr6_nv2_kstep1"),
 hint(unsafe_range_check, noalias = cp, noalias = ap, noalias = bp)]
def gemm_f32_tile_gen(var cp : float?; ap, bp : float const?; i0, j0, nc, kn, cs, astride, bs : int64) : void {
    for (r in range64(4l)) {
        gemm_f32_row_gen(cp, ap, bp, i0 + r, j0, nc, kn, cs, astride, bs)
    }
}

def gemm_f32_walk(M, N, mr, tc : int64; cols_outer : bool; tile : block<(i0, j0, nc : int64) : void>; row : block<(i0 : int64) : void>) {
    //! the tile family's walk over M rows by N columns: whole row blocks of `mr` rows through `tile` - the column blocks of
    //! `tc` outermost where `cols_outer` asks (B's strip stays hot across the row blocks), else one call a row block over
    //! every column - then each row past the last block through `row`
    let mt = M - M % mr
    if (cols_outer) {
        var jj = 0l
        while (jj < N) {
            let nc = min(tc, N - jj)
            var ii = 0l
            while (ii < mt) {
                invoke(tile, ii, jj, nc)
                ii += mr
            }
            jj += tc
        }
    } else {
        var ii = 0l
        while (ii < mt) {
            invoke(tile, ii, 0l, N)
            ii += mr
        }
    }
    for (i in range64(mt, M)) {
        invoke(row, i)
    }
}

let private GEMM_F32_STRIP = 2048l   //! the floats of B one column block's k block spans: 8 KB

//! One row past the walk's row blocks, C[i0][0 .. nc) += A[i0] x B over `kn` k positions with the k positions outermost: B is
//! read along its rows, as it is stored, where the stamped row walks it down a column a block - a call of fewer rows than a
//! row block (a decode step) is all such rows. Every output is the same sum in k order from C's own value
[never_fast_math, hint(unsafe_range_check, noalias = cp, noalias = ap, noalias = bp)]
def private gemm_f32_row_k(var cp : float?; ap, bp : float const?; i0, nc, kn, cs, astride, bs : int64) {
    unsafe {
        for (kk in range64(kn)) {
            let a = ap[i0 * astride + kk]
            for (j in range64(nc)) {
                cp[i0 * cs + j] = mad(bp[kk * bs + j], a, cp[i0 * cs + j])
            }
        }
    }
}

//! the stamped family over C[M x N] += A[M x K] x B[K x N]; false where no tile is stamped
[arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#f32-gemm-tile-family"), hint(noalias = cp, noalias = ap, noalias = bp)]
def private gemm_f32_family(var cp : float?; ap, bp : float const?; M, K, N : int64; cols_outer : bool) : bool {
    let mr = int64(gemm_f32_mr_gen())
    return false if (mr <= 0l)
    let tc = int64(gemm_f32_cols_gen())
    let kc = cols_outer ? max(GEMM_F32_STRIP / tc, 16l) : K
    var k0 = 0l
    unsafe {
        while (k0 < K) {
            let kn = min(kc, K - k0)
            gemm_f32_walk(M, N, mr, tc, cols_outer, $(i0, j0, nc : int64) {
                gemm_f32_tile_gen(cp, ap + k0, bp + k0 * N, i0, j0, nc, kn, N, K, N)
            }) $(i0 : int64) {
                gemm_f32_row_k(cp, ap + k0, bp + k0 * N, i0, N, kn, N, K, N)
            }
            k0 += kc
        }
    }
    return true
}

//! the target converts halves in hardware and the JIT is the tier: a loader asks before it keeps a weight plane as halves
def target_half_converts() : bool => target_half_converts_gen() != 0

let private GEMM_F16W_PACK = 2048l   //! the half-weight GEMM's widened strip in floats: 8 KB, resident in the first-level cache

[arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#f32-gemm-tile-family"), hint(noalias = cp, noalias = ap, noalias = bp)]
def gemm_f16w_jo(var cp : float?; ap : float const?; bp : uint16 const?; M, K, N : int64) {
    var pack : float[2048]
    let stamped = int64(gemm_f32_mr_gen())
    let mr = stamped > 0l ? stamped : 4l
    let tc = min(int64(gemm_f32_cols_gen()), 64l)
    let kc = GEMM_F16W_PACK / tc
    unsafe {
        var pp = addr(pack[0])
        var jj = 0l
        while (jj < N) {
            let nc = min(tc, N - jj)
            var k0 = 0l
            while (k0 < K) {
                let kn = min(kc, K - k0)
                for (kk in range64(kn)) {
                    let src = bp + (k0 + kk) * N + jj
                    for (j in range64(nc)) {
                        pp[kk * nc + j] = f16_to_f32(uint(src[j]))
                    }
                }
                gemm_f32_walk(M, nc, mr, nc, false, $(i0, j0, n : int64) {
                    gemm_f32_tile_gen(cp + jj, ap + k0, pp, i0, j0, n, kn, N, K, nc)
                }) $(i0 : int64) {
                    gemm_f32_row_gen(cp + jj, ap + k0, pp, i0, 0l, nc, kn, N, K, nc)
                }
                k0 += kc
            }
            jj += tc
        }
    }
}

[cold_path]
def gemm_f32_sum_bar(K : int64) : float {
    //! How far a fused k-ordered f32 sum of `K` products of operands within 1 can sit from the same sum in double: a rounding a
    //! step on a running sum of at most K + 2, and an ulp of slack - the bar the family's cell and its race hold a tile to.
    return 6.0e-8 * float(K) * (float(K) + 2.0) + 1.0e-6
}

//! Register-tiled fp32 GEMM, C[M x N] += A[M x K] · B[K x N]. 4×16 tile over the bulk; the
//! L-shaped remainder (cols N%16, rows M%4) falls back to scalar. General over M/K/N. C must be
//! pre-initialized (the kernel accumulates). 2-3.5× the scalar form on the attention tile shapes.
[hint(noalias = cp, noalias = ap, noalias = bp)]
def gemm_f32(var cp : float?; ap, bp : float const?; M, K, N : int64) {
    return if (gemm_f32_family(cp, ap, bp, M, K, N, false))
    let m4 = M - M % 4l
    let n16 = N - N % 16l
    var ii = 0l
    while (ii < m4) {
        var jj = 0l
        while (jj < n16) {
            gemm_f32_uk_4x16(cp, ap, bp, ii, jj, K, N)
            jj += 16l
        }
        ii += 4l
    }
    if (n16 < N) {                                   // right strip: rows [0,m4) × cols [n16,N)
        gemm_f32_region(cp, ap, bp, 0l, m4, n16, N, K, N)
    }
    if (m4 < M) {                                    // bottom strip: rows [m4,M) × all cols
        gemm_f32_region(cp, ap, bp, m4, M, 0l, N, K, N)
    }
}

//! gemm_f32 with the tile walk COLUMN-BLOCKS OUTER (jj outer, ii inner): the K×16 B strip stays
//! L1-hot across row blocks, so big-M streams B once instead of M/4 times — numerically identical
//! to gemm_f32. Wins on big-B multi-thread shapes (parakeet attn −20%); small/reused B keeps gemm_f32.
[hint(noalias = cp, noalias = ap, noalias = bp)]
def gemm_f32_jo(var cp : float?; ap, bp : float const?; M, K, N : int64) {
    return if (gemm_f32_family(cp, ap, bp, M, K, N, true))
    let m4 = M - M % 4l
    let n16 = N - N % 16l
    var jj = 0l
    while (jj < n16) {
        var ii = 0l
        while (ii < m4) {
            gemm_f32_uk_4x16(cp, ap, bp, ii, jj, K, N)
            ii += 4l
        }
        jj += 16l
    }
    if (n16 < N) {                                   // right strip: rows [0,m4) × cols [n16,N)
        gemm_f32_region(cp, ap, bp, 0l, m4, n16, N, K, N)
    }
    if (m4 < M) {                                    // bottom strip: rows [m4,M) × all cols
        gemm_f32_region(cp, ap, bp, m4, M, 0l, N, K, N)
    }
}

//! Q8_0 dequant-in-dot: `wq` int8 quants + fp32 scale `ws` per 32-block, `x` fp32. float4
//! accumulator carried across blocks (scale applied per block as broadcast fma), single
//! horizontal reduce at the end — won the kernel bench (see matmul_variants). n % 32 == 0.
def dot_q8(wq : int8 const?; ws : float const?; x : float const?; n : int64) : float {
    let nb = n / 32l
    var acc = float4(0.0, 0.0, 0.0, 0.0)
    for (bi in range64(nb)) {
        let base = bi * 32l
        let s = unsafe(ws[bi])
        var bacc = float4(0.0, 0.0, 0.0, 0.0)
        var c = 0l
        while (c < 32l) {
            let off = base + c
            unsafe {
                let q4 = float4(float(wq[off]), float(wq[off + 1l]), float(wq[off + 2l]), float(wq[off + 3l]))
                let x4 = *addr<float4?>(x[off])
                bacc += q4 * x4
            }
            c += 4l
        }
        acc += float4(s, s, s, s) * bacc
    }
    return acc.x + acc.y + acc.z + acc.w
}

//! Q8_0 matmul: y = W·x, W as int8 quants `wq` [d x n] + per-block scales `ws` [d x n/32]. Large
//! matmuls thread output rows at 2x worker count (Q8 is compute-bound, threads better than fp32).
//! n % 32 == 0. Blob+offset: woff in elements (scales at woff/32).
def matmul_q8(var y : array<float>; wq : array<int8>; ws : array<float>; woff : int64; x : array<float>; n, d : int64) {
    let nb = n / 32l
    unsafe {
        var yp = addr(y[0])
        let wp = addr<int8 const?>(wq[woff])
        let sp = addr<float const?>(ws[woff / 32l])
        let xp = addr(x[0])
        maybe_parallel_for(0, int(d), matmul_chunks_gemv(int(d), g_q8_chunks_per_job, n * d)) $(rb, re) {
            unsafe {
                for (i in range(rb, re)) {
                    yp[i] = dot_q8(wp + int64(i) * n, sp + int64(i) * nb, xp, n)
                }
            }
        }
    }
}

def matmul_q8(var y : array<float>; wq : array<int8> | #; ws : array<float> | #; x : array<float>; n, d : int64) {
    let nb = n / 32l
    unsafe {
        var yp = addr(y[0])
        let wp = addr<int8 const?>(wq[0])
        let sp = addr<float const?>(ws[0])
        let xp = addr(x[0])
        // default 2 chunks per hw job (knob): Q8 dequant-in-dot is compute-bound and threads better than fp32
        maybe_parallel_for(0, int(d), matmul_chunks_gemv(int(d), g_q8_chunks_per_job, n * d)) $(rb, re) {
            unsafe {
                for (i in range(rb, re)) {
                    yp[i] = dot_q8(wp + int64(i) * n, sp + int64(i) * nb, xp, n)
                }
            }
        }
    }
}

// ===== Token-block width (shared, ISA-agnostic) =====
// A token-blocked batch kernel (arm64 laneq, x64 grp4) tiles tokens into TB-sized blocks so a
// TB×n activation slice stays L2-resident. Tuned default 128 (Llama-3.2-1B, M1 Max); clamped >= 1.
var g_q8_token_block = 128l
def public set_q8_token_block(tb : int64) { g_q8_token_block = max(tb, 1l) }
def public get_q8_token_block() : int64 => g_q8_token_block
let BF16_TOKEN_BLOCK_FLOOR = 512l
var g_bf16_token_block_floor = BF16_TOKEN_BLOCK_FLOOR
//! the least token block a bf16 tile walk reads, where its pp512 stops gaining on Granite Rapids
def public bf16_token_block_floor() : int64 => g_bf16_token_block_floor
//! An instrument racing blocks under the floor moves it, and the move announces.
def public set_bf16_token_block_floor(tb : int64) {
    g_bf16_token_block_floor = max(tb, 1l)
    if (g_bf16_token_block_floor != BF16_TOKEN_BLOCK_FLOOR) {
        to_log(LOG_INFO, "dasLLAMA: the bf16 token block floor is {g_bf16_token_block_floor}, not {BF16_TOKEN_BLOCK_FLOOR} - a bf16 tile walk reads q8_token_block down to it\n")
    }
}

// ===== Token-block L2 budget (shared, ISA-agnostic) =====
// A token-blocked Q8·Q8 GEMM keeps TB×n L2-resident; past L2 the slice spills and prefill falls
// off a cliff (M1 Max: knee at TB ≈ L2/n). TB clamped to this budget; default 4MB is PROVISIONAL.
var g_q8_l2_budget = 4l * 1024l * 1024l
def public set_q8_l2_budget(bytes : int64) { g_q8_l2_budget = max(bytes, 1l) }
def public get_q8_l2_budget() : int64 => g_q8_l2_budget

//! Clamp a requested token-block width so the TB×n int8 activation slice stays within the per-box L2
//! budget. n = contraction dim (one int8 per activation element). Returns >= 1.
def public effective_token_block(tb, n : int64) : int64 =>
    clamp(tb, 1l, max(1l, g_q8_l2_budget / max(n, 1l)))  // floor 1 (a 0 block width infinite-loops the kernel)

// ===== Q8·Q8 matmul: pluggable kernel-backend registry =====
// A *backend* (KernelBackend) is a named kernel-set + weight repack, registered per ISA at [init];
// row-major backends auto-activate, repack backends (arm64 laneq) activate only at load (pin_kernel_backend forces one for A/B).
typedef MatmulQ8Q8Fn = function<(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n : int64; d : int64) : void>
typedef MatmulQ8Q8BatchFn = function<(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n : int64; d : int64; ntok : int64) : void>
typedef MatmulQ8Q8Group3Fn = function<(var y0p : float?; var y1p : float?; var y2p : float?; wp : int8 const?; sp : float const?; woff0 : int64; woff1 : int64; woff2 : int64; xqp : int8 const?; xsp : float const?; n : int64; d0 : int64; d1 : int64; d2 : int64) : void>
// Repack of one Q8 weight region [d rows x n cols] (raw pointers at the region start, `swidth` scale bytes a
// block: 4 = f32, 2 = binary16) into the active backend's preferred layout: read from the source planes `swp` / `ssp`
// where given, else in place. Default = disk order (in place a no-op, from a source a copy). n % 32 == 0.
typedef RepackQ8Q8Fn = function<(var wp : int8?; var sp : uint8?; swp : int8 const?; ssp : uint8 const?; swidth : int64; n : int64; d : int64) : void>
// MXFP4·Q8 GEMV: W kept in its native 4-bit form as two planes — `wn` packed nibbles (16 bytes per
// 32-block, row stride n/2) + `we` RAW E8M0 scale bytes (1 per block, row stride n/32) — against a
// pre-quantized Q8 activation. Native half-traffic path for MoE expert stacks (gpt-oss decode).
typedef MatmulMx4Q8Fn = function<(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; n : int64; d : int64) : void>
// Batched MXFP4·Q8 GEMM — the batch analog of MatmulMx4Q8Fn (Y token-major [ntok x d], activations
// pre-quantized per token like MatmulQ8Q8BatchFn). Grouped MoE prefill dispatches here INSTEAD of
// expanding the expert to Q8 scratch when the backend sets mx4_native_batch.
typedef MatmulMx4Q8BatchFn = function<(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; n : int64; d : int64; ntok : int64) : void>
// Repack of one MXFP4 region [d rows x n cols] (raw plane pointers at the region start) into the active backend's
// preferred layout, from the source planes `snp` / `sep` where given, else in place. Default = row-major. n % 32 == 0.
typedef RepackMx4Fn = function<(var np : uint8?; var ep : uint8?; snp : uint8 const?; sep : uint8 const?; n : int64; d : int64) : void>
// Repack of one per-32 region [d rows x n cols] (quant + scale plane pointers at the region start) into the active
// backend's grp<mr> layout, from the source planes `sqp` / `ssp` where given, else in place. Default = disk order.
typedef RepackQ51Fn = function<(var qp : uint8?; var sp : uint8?; sqp : uint8 const?; ssp : uint8 const?; n : int64; d : int64) : void>
// Region-list GEMV, ONE dispatch for N same-shape [d x n] projections (MoE decode fuse: all k
// routed experts' gates/ups/downs in one fork/join). `offs` packs PAIRS [weight offset, activation
// offset] per region; region r -> yp+r*d. bp folds a per-region bias at the store (~36us/layer saved).
typedef MatmulQ8Q8GroupNFn = function<(var yp : float?; wp : int8 const?; sp : float const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n : int64; d : int64) : void>
// Row-range GEMV core: compute y rows [rb,re) of ONE [d x n] region with NO internal dispatch —
// the caller owns threading, letting a fused multi-stage decode chain serve matmul rows from
// inside its own stage lambdas. rb/re must be multiples of 32; bit-identical to the mm slot.
typedef MatmulQ8Q8RowsFn = function<(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n : int64; rb : int64; re : int64) : void>
typedef MatmulMx4GroupNFn = function<(var yp : float?; wn : uint8 const?; we : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n : int64; d : int64) : void>
// Row-range MXFP4·Q8 GEMV core — the mx4 twin of MatmulQ8Q8RowsFn (wn/we are the REGION's
// nibble/exponent plane bases; same rb/re-multiples-of-32, no-internal-dispatch contract).
typedef MatmulMx4RowsFn = function<(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; n : int64; rb : int64; re : int64) : void>
// f16-weight-scale twins (the wscale_f16 rail): identical contracts to the Fn above them, except
// the per-32-block WEIGHT scale plane is raw binary16 halfwords (Model.qscales16) instead of f32 —
// on-disk byte parity, 34 vs 36 B per 32 weights. Activation scales (xsp) stay f32 everywhere.
typedef MatmulQ8Q8FnS16 = function<(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n : int64; d : int64) : void>
typedef MatmulQ8Q8BatchFnS16 = function<(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n : int64; d : int64; ntok : int64) : void>
typedef MatmulQ8Q8Group3FnS16 = function<(var y0p : float?; var y1p : float?; var y2p : float?; wp : int8 const?; sp : uint16 const?; woff0 : int64; woff1 : int64; woff2 : int64; xqp : int8 const?; xsp : float const?; n : int64; d0 : int64; d1 : int64; d2 : int64) : void>
typedef MatmulQ8Q8GroupNFnS16 = function<(var yp : float?; wp : int8 const?; sp : uint16 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n : int64; d : int64) : void>
typedef MatmulQ8Q8RowsFnS16 = function<(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n : int64; rb : int64; re : int64) : void>
// Is this backend selectable RIGHT NOW? Evaluated at (load-)select/pin time — NOT at registration
// ([init]s run before the JIT installs generated code, so a predicate reading a JIT-stamped value
// answers with its reference tier there). Lets a module register several runtime-dependent flavors.
typedef BackendAvailableFn = function<() : bool>
// Region-list batched MXFP4·Q8 GEMM — batch analog of MatmulMx4GroupNFn, the fused MoE
// shape: ONE dispatch runs every routed expert's [d x n] GEMM over its own row range of a shared
// token-row image. `offs` packs TRIPLES [weight offset, row0, cnt]; bit-exact vs a per-region loop.
typedef MatmulMx4Q8BatchGroupNFn = function<(var yp : float?; wn : uint8 const?; we : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n : int64; d : int64) : void>
// q51 (native Q5_1) kernels — mx4's shape with per-32-BLOCK planes: wq = 20B/block nibbles+qh
// (row stride (n/32)*20), ws = 4B/block f16 d+m (row stride (n/32)*4), Q8_0-form activations.
// No bias forms (no biased-q51 arch); offs conventions match the mx4/q8 groupn twins.
typedef MatmulQ51Q8BatchFn = function<(var yp : float?; wq : uint8 const?; ws : uint8 const?; xqp : int8 const?; xsp : float const?; n : int64; d : int64; ntok : int64) : void>
typedef MatmulQ51GroupNFn = function<(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n : int64; d : int64) : void>
typedef MatmulQ51Q8BatchGroupNFn = function<(var yp : float?; wq : uint8 const?; ws : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; n : int64; d : int64) : void>
// Native K-quant rows-range GEMV core (kq stage 4): rows [rb, re) of one plane-region pair
// (kqp/ksp = the format's quant/scale plane bases). One typedef per format; a backend's cores
// read ITS repacked kq layout — mixing backends across a load is as illegal as for the Q8 plane.
typedef MatmulKqRowsFn = function<(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; rb : int64; re : int64) : void>
// The fmt-branched full K-quant GEMV (fmt 4/5/6; internal fork over d rows) and plane repack.
typedef MatmulKqFn = function<(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; d : int64) : void>
typedef RepackKqFn = function<(fmt : int; var kq : uint8?; var ks : uint8?; skq : uint8 const?; sks : uint8 const?; n : int64; d : int64) : void>
// Batched K-quant GEMM (the kq prefill tile): activations an [ntok x n] image with per-token
// scale (n/32) and bsum (n/16) rows; Y token-major [ntok x d]. Bit-for-bit ntok x the fmt's
// per-position GEMV over the same repacked planes.
typedef MatmulKqBatchFn = function<(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; d : int64; ntok : int64) : void>
// Batched region-list K-quant GEMM (kq batch groupn — the fused MoE prefill
// shape): `offs` packs TRIPLES [weight offset, row0, cnt]; region r consumes/produces activation
// rows row0..row0+cnt (token-major). Plane bases pass whole; no bias form (biased arches are mx4).
typedef MatmulKqBatchGroupNFn = function<(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; d : int64) : void>
// Region-list K-quant GEMV (kq groupn — MoE routed-expert decode dispatch): `offs` packs
// (weight, activation) element-offset PAIRS, region r's rows land at y[r*d .. r*d+d); kqp/ksp are
// plane bases (each region computes its own superblock offset). No bias form: gpt-oss carries mx4, never kq.
typedef MatmulKqGroupNFn = function<(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; d : int64) : void>

//! One per-32 format's kernel slots (`KernelBackend.b32`, the active
//! `g_b32`): the q51 shapes over its planes, its grp<mr> repack and
//! its layout companion
struct B32Slots {
    batch : MatmulQ51Q8BatchFn
    groupn : MatmulQ51GroupNFn
    batch_groupn : MatmulQ51Q8BatchGroupNFn
    repack : RepackQ51Fn
    layout : function<() : int>
    live : function<() : bool>   //! the row's witness, read at activation: false seats the portable kernels instead (null: the row always serves)
    rows : MatmulKqRowsFn        //! rows [rb, re) against one Q8_0-form activation over the row's own plane layout - the fused chains' core (null: the chains decline the format)
}

//! One kernel backend: the three Q8·Q8 matmul kernels + the weight repack, plus selection metadata.
//! needs_repack = kernels read an interleaved layout, so the loader repacks first (mm_mx4/repack_mx4
//! follow the same flag). priority: higher wins auto-select (portable 0; arm64 sdot 10/laneq 20).
struct KernelBackend {
    name : string
    mm : MatmulQ8Q8Fn
    batch : MatmulQ8Q8BatchFn
    group3 : MatmulQ8Q8Group3Fn
    repack : RepackQ8Q8Fn
    mm_mx4 : MatmulMx4Q8Fn = @@mx4q8_unset_kernel
    // The mx4 BATCH kernels are optional (unlike mm_mx4): only dispatched when mx4_native_batch is
    // set, so backends without them keep the panic stubs (a row-major fallback over an interleaved
    // plane would read garbage, not just run slow) and use the expansion path instead.
    mx4_batch : MatmulMx4Q8BatchFn = @@mx4q8_unset_batch
    mx4_batch_groupn : MatmulMx4Q8BatchGroupNFn = @@mx4q8_unset_batch_groupn
    repack_mx4 : RepackMx4Fn = @@repack_mx4_identity
    groupn : MatmulQ8Q8GroupNFn = @@q8q8_unset_groupn
    groupn_mx4 : MatmulMx4GroupNFn = @@mx4q8_unset_groupn
    // the per-32 slots by int(KqFmt): an unset slot takes the portable
    // kernel, correct on every backend; a tuned backend sets its own
    @safe_when_uninitialized b32 : B32Slots[KQ_FMT_COUNT]
    // Optional row-range GEMV core (see MatmulQ8Q8RowsFn) — backends without one keep the panic
    // stub, and the fused multi-stage decode falls back to the per-op dispatch path.
    mm_rows : MatmulQ8Q8RowsFn = @@q8q8_unset_rows
    // Optional mx4 row-range GEMV core (see MatmulMx4RowsFn) — the fused MoE expert chain gates
    // on it the same way the dense chains gate on mm_rows.
    mx4_rows : MatmulMx4RowsFn = @@mx4q8_unset_rows
    // Optional f16-scale twins (the wscale_f16 rail). All-or-nothing per backend: the loader's
    // plane convert gates on kernel_backend_has_wscale16(), keyed off mm_s16 alone.
    mm_s16 : MatmulQ8Q8FnS16 = @@q8q8_unset_kernel_s16
    batch_s16 : MatmulQ8Q8BatchFnS16 = @@q8q8_unset_batch_s16
    group3_s16 : MatmulQ8Q8Group3FnS16 = @@q8q8_unset_group3_s16
    groupn_s16 : MatmulQ8Q8GroupNFnS16 = @@q8q8_unset_groupn_s16
    mm_rows_s16 : MatmulQ8Q8RowsFnS16 = @@q8q8_unset_rows_s16
    // Optional native K-quant slots (kq stage 4), all-or-nothing per backend, keyed off mm_kq
    // (kernel_backend_has_kq): once the loader repacks kq planes via repack_kq, EVERY kq matmul
    // must run these cores — the portable disk-order kernels would read garbage off the interleaved planes.
    mm_kq : MatmulKqFn = @@kq_unset_kernel
    kq_rows_k4 : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_k5 : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_k6 : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_q40 : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_iq4xs : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_k3 : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_iq3s : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_iq3xxs : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_iq4nl : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_k2 : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_iq2s : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_iq2xs : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_iq2xxs : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_iq3s4 : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_nv4 : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_iq1s : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_iq1m : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_tq2 : MatmulKqRowsFn = @@kq_unset_rows
    kq_rows_tq1 : MatmulKqRowsFn = @@kq_unset_rows
    kq_batch : MatmulKqBatchFn = @@kq_unset_batch
    kq_groupn : MatmulKqGroupNFn = @@kq_unset_groupn
    kq_batch_groupn : MatmulKqBatchGroupNFn = @@kq_unset_batch_groupn
    repack_kq : RepackKqFn = @@repack_kq_identity
    needs_repack : bool
    //! true for a GPU donor of the batch slots alone (its single-row GEMV panics): reachable through
    //! select_batch_backend only, never activated or pinned as the whole backend
    batch_only : bool = false
    // mx4_expand_interleaved: true when repack_mx4/repack Q8 layouts satisfy the byte-for-byte
    // interleave map (expand_mx4_region_q8's direct branch) — nibble byte `off` of group bg maps
    // positionally onto Q8 bytes. False on a row-major mx4 backend: prefill expands + repacks via `repack`.
    mx4_expand_interleaved : bool = false
    // mx4_native_batch: the backend's mx4_batch beats expand-to-Q8 + Q8 batch (x64: the expansion's
    // 3·d·n Q8 scratch round-trip through DRAM was 87% of gpt-oss prefill wall), so grouped MoE
    // prefill dispatches matmul_mx4q8_batch instead. Slot may be set without the flag (probe/A-B ref).
    mx4_native_batch : bool = false
    priority : int
    // see BackendAvailableFn — selection-time availability; default = always selectable
    available : BackendAvailableFn = @@backend_always_available
    // The Q8 interleave (mr) the backend's repack writes and its kernels read. Evaluated at
    // ACTIVATION time, never [init] (a JIT-stamped layout still answers with its reference tier then).
    // The mx4 expand's positional map and probes read the cached value via active_q8_layout_mr().
    q8_layout : function<() : int> = @@q8_layout_grp4
    // per-FORMAT kq plane interleave (kq v2: the k4/k5/k6 families tune separately, so their
    // grp layouts can differ from the q8 family's and from each other)
    kq_layout : function<(fmt : int) : int> = @@kq_layout_grp4_fmt
    // The additive bias the backend's repack bakes into GROUP-row weight bytes (128 for a
    // bias128 stamp, 0 everywhere else). Same activation-time contract as q8_layout;
    // the mx4->Q8 expand reads the cached value via active_q8_wbias().
    q8_wbias : function<() : int> = @@q8_wbias_zero
    // K-bytes per row per interleave group of the backend's Q8 plane (4 on every backend and
    // stamp). Same activation-time contract; the mx4->Q8
    // expand map and the token-tail generic read the cached value via active_q8_kgroup().
    q8_kgroup : function<() : int> = @@q8_kgroup_four
}

// Active kernels — the hot path reads these directly. A backend must register before any Q8·Q8 matmul
// runs (require dasllama/dasllama_math_default for the portable fallback); until then the stubs panic.
var g_mm_q8q8 = @@q8q8_unset_kernel
var g_mm_q8q8_batch = @@q8q8_unset_batch
var g_mm_q8q8_group3 = @@q8q8_unset_group3
var g_mm_mx4q8 = @@mx4q8_unset_kernel
var g_mm_mx4q8_batch = @@mx4q8_unset_batch
var g_mm_mx4q8_batch_groupn = @@mx4q8_unset_batch_groupn
var g_mm_q8q8_groupn = @@q8q8_unset_groupn
var g_mm_mx4q8_groupn = @@mx4q8_unset_groupn
var g_mm_q8q8_rows = @@q8q8_unset_rows
var g_active_has_rows = false       // does the active backend carry a row-range GEMV core?
var g_mm_mx4q8_rows = @@mx4q8_unset_rows
var g_active_has_mx4_rows = false   // ... and the mx4 row-range core (the fused MoE chain's gate)?
var g_mm_q8q8_s16 = @@q8q8_unset_kernel_s16
var g_mm_q8q8_batch_s16 = @@q8q8_unset_batch_s16
var g_mm_q8q8_group3_s16 = @@q8q8_unset_group3_s16
var g_mm_q8q8_groupn_s16 = @@q8q8_unset_groupn_s16
var g_mm_q8q8_rows_s16 = @@q8q8_unset_rows_s16
var g_active_has_wscale16 = false   // does the active backend carry the f16-scale twins?
var g_active_has_rows16 = false     // ... including the f16-scale row-range GEMV core?
var g_mm_kq = @@kq_unset_kernel
var g_kq_rows_k4 = @@kq_unset_rows
var g_kq_rows_k5 = @@kq_unset_rows
var g_kq_rows_k6 = @@kq_unset_rows
var g_kq_rows_q40 = @@kq_unset_rows
var g_kq_rows_iq4xs = @@kq_unset_rows
var g_kq_rows_k3 = @@kq_unset_rows
var g_kq_rows_iq3s = @@kq_unset_rows
var g_kq_rows_iq3xxs = @@kq_unset_rows
var g_kq_rows_iq4nl = @@kq_unset_rows
var g_kq_rows_k2 = @@kq_unset_rows
var g_kq_rows_iq2s = @@kq_unset_rows
var g_kq_rows_iq2xs = @@kq_unset_rows
var g_kq_rows_iq2xxs = @@kq_unset_rows
var g_kq_rows_iq3s4 = @@kq_unset_rows
var g_kq_rows_nv4 = @@kq_unset_rows
var g_kq_rows_iq1s = @@kq_unset_rows
var g_kq_rows_iq1m = @@kq_unset_rows
var g_kq_rows_tq2 = @@kq_unset_rows
var g_kq_rows_tq1 = @@kq_unset_rows
var g_mm_kq_batch = @@kq_unset_batch
var g_mm_kq_groupn = @@kq_unset_groupn
var g_mm_kq_batch_groupn = @@kq_unset_batch_groupn
var g_active_has_kq = false         // does the active backend carry the native K-quant slots?
var g_active_has_kq_batch = false   // ... including the batched kq GEMM (the prefill tile)?
var g_active_has_kq_groupn = false  // ... and the region-list kq GEMV (MoE expert dispatch)?
var g_active_has_kq_batch_groupn = false   // ... and the fused batched region-list GEMM (MoE prefill)?
var g_repack_q8q8 = @@repack_q8q8_identity   // no-op until a repack backend is selected
var g_repack_mx4 = @@repack_mx4_identity     // no-op until a repack backend is selected
var g_repack_kq = @@repack_kq_identity       // no-op until a kq-capable backend is selected

var g_kernel_backends : table<string; KernelBackend>
var g_active_backend = ""           // name of the active backend ("" = the unset stub)
var g_active_priority = -1          // priority of the active row-major default (auto-activate compare)
var g_active_needs_repack = false   // does the active backend need repacked weights?
var g_active_mx4_expand_interleaved = false   // see KernelBackend.mx4_expand_interleaved
var g_active_mx4_native_batch = false         // see KernelBackend.mx4_native_batch
var g_active_q8_layout_mr = 4l                // see KernelBackend.q8_layout (activation-time cache)
var g_active_kq_layout = @@kq_layout_grp4_fmt // see KernelBackend.kq_layout (activation-time cache)
var g_active_q8_wbias = 0l                    // see KernelBackend.q8_wbias (activation-time cache)
var g_active_q8_kgroup = 4l                   // see KernelBackend.q8_kgroup (activation-time cache)
var g_backend_pin = ""              // A/B: force this backend by name; "" = auto-select
var g_batch_pin = ""                // hybrid: donor backend for the BATCH-shaped slots; "" = whole-backend
var g_active_batch_backend = ""     // == g_active_backend unless a batch pin overrode the batch slots

//! the source planes copied where given: `qbytes` quant and `sbytes` scale bytes
def private copy_planes(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; qbytes, sbytes : int64) {
    unsafe {
        if (sqp != null) {
            memcpy(qp, sqp, qbytes)
        }
        if (ssp != null) {
            memcpy(sp, ssp, sbytes)
        }
    }
}

//! Default repack: weights stay row-major for the portable / sdot4x4 kernels (in place a no-op, from a source a copy).
def repack_q8q8_identity(var wp : int8?; var sp : uint8?; swp : int8 const?; ssp : uint8 const?; swidth, n, d : int64) {
    unsafe {
        copy_planes(reinterpret<uint8?>(wp), sp, reinterpret<uint8 const?>(swp), ssp, d * n, d * (n / 32l) * swidth)
    }
}

//! Default MXFP4 repack: the planes stay row-major for the portable / row-major kernels.
def repack_mx4_identity(var np : uint8?; var ep : uint8?; snp, sep : uint8 const?; n, d : int64) {
    copy_planes(np, ep, snp, sep, d * (n / 2l), d * (n / 32l))
}

//! Default K-quant repack: the kq planes stay disk-order for the portable kernels.
def repack_kq_identity(fmt : int; var kq : uint8?; var ks : uint8?; skq, sks : uint8 const?; n, d : int64) {
    copy_planes(kq, ks, skq, sks, d * (n / 256l) * kq_qsb(fmt), d * (n / 256l) * kq_ssb(fmt))
}

//! Default per-32 repack: the planes stay disk-order, in place only - `stream_collect_regions` collects a per-32 format's
//! regions only past mr 1, where the gen slot repacks
[unused_argument(qp, sp, n, d)]
def repack_b32_identity(var qp : uint8?; var sp : uint8?; sqp, ssp : uint8 const?; n, d : int64) {
    if (sqp != null || ssp != null) {
        panic("repack_b32_identity: a per-32 region from source planes - its format's byte counts are not this slot's")
    }
}

// ===== the per-32 slot tables, by int(KqFmt) =====

//! the active per-32 kernel slots
var g_b32 : B32Slots[KQ_FMT_COUNT]
//! the portable per-32 kernels (`register_b32_portable`); a
//! backend's unset slot takes them
var private g_b32_portable : B32Slots[KQ_FMT_COUNT]
//! each per-32 format's active interleave (the activation-time cache)
var private g_active_b32_mr : int64[KQ_FMT_COUNT]
//! the per-32 repacks for a bake whose target has grp<mr> planes: a
//! LOCAL registration may leave the slot unset (x64-gen keeps disk
//! order), so the gen module registers its generics here
var private g_bake_b32_repack : RepackQ51Fn[KQ_FMT_COUNT]

//! `slots` with each unset slot taken from `fallback`
def private b32_slots_or(slots, fallback : B32Slots) : B32Slots {
    return B32Slots(batch = slots.batch != null ? slots.batch : fallback.batch,
        groupn = slots.groupn != null ? slots.groupn : fallback.groupn,
        batch_groupn = slots.batch_groupn != null ? slots.batch_groupn : fallback.batch_groupn,
        repack = slots.repack != null ? slots.repack : fallback.repack,
        layout = slots.layout != null ? slots.layout : fallback.layout,
        rows = slots.rows != null ? slots.rows : fallback.rows)
}

//! the slots a backend's row seats at activation: the row over `fallback`, or `fallback` alone where the row's witness says its stamp declined
def private b32_slots_seat(slots, fallback : B32Slots) : B32Slots {
    return fallback if (slots.live != null && !invoke(slots.live))
    return b32_slots_or(slots, fallback)
}

//! seat `fmt`'s portable kernels (disk order: the identity repack at
//! mr 1); an active slot still unset takes them
def register_b32_portable(fmt : KqFmt; slots : B32Slots) {
    let i = int(fmt)
    g_b32_portable[i] = b32_slots_or(slots, B32Slots(repack = @@repack_b32_identity,
        layout = @@q51_layout_grp1))
    g_b32[i] = b32_slots_or(g_b32[i], g_b32_portable[i])
}

//! The active interleave of per-32 format `fmt` — 1 (disk order) on
//! every hand tier and before any activation; the stamped mr on a gen
//! backend that carries the family.
def active_b32_layout_mr(fmt : KqFmt) : int64 {
    return dlim_b32_mr(g_bake_cpu, fmt) if (g_bake_cpu_override)
    return max(g_active_b32_mr[int(fmt)], 1l)
}

def set_bake_b32_repack(fmt : KqFmt; f : RepackQ51Fn) {
    g_bake_b32_repack[int(fmt)] = f
}

//! The per-32 repack the LOAD path invokes — the gen generic under a
//! cross-box override with a grp<mr> target, else the active slot.
[mint_only(description = "this converts nothing itself: it hands out the per-32 repack that converts disk-order blocks into the backend's interleave")]
def active_repack_b32(fmt : KqFmt) : RepackQ51Fn {
    let bake = g_bake_cpu_override && dlim_b32_mr(g_bake_cpu, fmt) > 1l
    return bake ? g_bake_b32_repack[int(fmt)] : g_b32[int(fmt)].repack
}

//! does the active backend carry a rows core for per-32 format `fmt`?
def kernel_backend_has_b32_rows(fmt : KqFmt) : bool => g_b32[int(fmt)].rows != null

//! the active backend's rows core for per-32 format `fmt` - the chains' twin of `kq_rows_fn`; the panic stub where the backend has none
def b32_rows_fn(fmt : KqFmt) : MatmulKqRowsFn => g_b32[int(fmt)].rows != null ? g_b32[int(fmt)].rows : @@kq_unset_rows

//! `ntok` Q8_0-form activation rows against `fmt`'s planes at `woff`
def matmul_b32q8_batch(var y : array<float>; wq : array<uint8>; ws : array<uint8>; woff : int64;
                       xq : array<int8>; xs : array<float>; n, d, ntok : int64; fmt : KqFmt) {
    let blk = woff / KQ_B32_ELEMS
    unsafe {
        invoke(g_b32[int(fmt)].batch, addr(y[0]), addr<uint8 const?>(wq[blk * kq_qsb(fmt)]),
            addr<uint8 const?>(ws[kq_soff(fmt, blk)]), addr<int8 const?>(xq[0]),
            addr<float const?>(xs[0]), n, d, ntok)
    }
}

//! Region-list per-32·Q8 GEMV — mx4's groupn contract (offs pack
//! (weight, activation) element pairs) over `fmt`'s plane bases
def matmul_b32q8_groupn(var y : array<float>; wq : array<uint8> | #; ws : array<uint8> | #;
                        offs : array<int64>; nregions : int64; xq : array<int8>; xs : array<float>;
                        n, d : int64; fmt : KqFmt) {
    unsafe {
        invoke(g_b32[int(fmt)].groupn, addr(y[0]), addr<uint8 const?>(wq[0]),
            addr<uint8 const?>(ws[0]), addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d)
    }
}

//! Region-list batched per-32·Q8 GEMM — mx4's batch-groupn contract
//! (offs pack (weight, row0, cnt) triples) over `fmt`'s plane bases
def matmul_b32q8_batch_groupn(var y : array<float>; wq : array<uint8> | #; ws : array<uint8> | #;
                              offs : array<int64>; nregions : int64; xq : array<int8>;
                              xs : array<float>; n, d : int64; fmt : KqFmt) {
    unsafe {
        invoke(g_b32[int(fmt)].batch_groupn, addr(y[0]), addr<uint8 const?>(wq[0]),
            addr<uint8 const?>(ws[0]), addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d)
    }
}

def private no_backend() {
    panic("dasLLAMA: no Q8xQ8 kernel backend registered - require dasllama/dasllama_math_default")
}
def private backend_always_available() : bool => true
def private q8_layout_grp4() : int => 4
def private q51_layout_grp1() : int => 1

[unused_argument(fmt)]
def private kq_layout_grp4_fmt(fmt : int) : int => 4
def private q8_wbias_zero() : int => 0
def private q8_kgroup_four() : int => 4

// ===== cross-box bake: repack by NUMBERS =====
// The getters below are the one layout authority; a foreign-backend bake overrides them with the target's numbers — the generic grp<mr> repacks produce the exact bytes, and the local kernels never serve them (the foreign identity cannot load here)
var private g_bake_cpu_override = false
var private g_bake_cpu = DlimCpuConfig()

//! The backend name the dlim identity reports — the bake alias when a cross-box bake is armed.
def dlim_backend_name() : string => g_bake_cpu_override ? g_bake_cpu.backend : active_kernel_backend()

//! Pin the backend a bake targets: a registered name pins normally; a FOREIGN name arms
//! repack-by-numbers (the gen tier's generic grp<mr> primitives produce the target layout,
//! the identity reports the target backend). false = no route — the caller fail-closes.
def pin_backend_for_bake(cpu : DlimCpuConfig) : bool {
    if (key_exists(g_kernel_backends, cpu.backend)) {
        pin_kernel_backend(cpu.backend)
        return active_kernel_backend() == cpu.backend
    }
    select_matmul_backend_for_load_()   // the load enters repack stages only under a repack backend
    if (!kernel_backend_needs_repack(active_kernel_backend())) {
        to_log(LOG_WARNING, "dasLLAMA: cross-box bake for '{cpu.backend}' needs the generated repack family - none is active here\n")
        return false
    }
    g_bake_cpu := cpu
    g_bake_cpu_override = true
    return true
}

def clear_bake_backend_override() {
    g_bake_cpu_override = false
}

//! The Q8 interleave (mr) of the ACTIVE backend's weight layout — cached at activation from
//! KernelBackend.q8_layout (4 for every hand tier; the stamped mr on the gen backend).
def active_q8_layout_mr() : int64 => g_bake_cpu_override ? g_bake_cpu.q8_mr : g_active_q8_layout_mr

typedef Q8RepackLayout = tuple<repacked : bool; mr : int64; kgroup : int64; wbias : int64>

//! The q8 repack layout a gather and its residency key share: the active one when repacked, the disk-order rows (mr 1, kgroup 4, no bias) when not.
def active_q8_repack_layout(repacked : bool) : Q8RepackLayout => (repacked = repacked, mr = repacked ? active_q8_layout_mr() : 1l, kgroup = repacked ? active_q8_kgroup() : 4l, wbias = repacked ? active_q8_wbias() : 0l)

//! The active backend's kq plane interleave for `fmt` (4/5/6) — per-format since the kq v2
//! family split; the loader freezes these onto the Model at repack time.
def active_kq_layout_mr(fmt : int) : int64 {
    if (g_bake_cpu_override) {
        var f = KqFmt.q8
        if (!kq_fmt_of_id(fmt, f) || int(f) >= length(g_bake_cpu.kq_mr)) {
            panic("active_kq_layout_mr: the bake configuration carries no interleave for kq format id {fmt}")
        }
        return g_bake_cpu.kq_mr[int(f)]
    }
    return int64(invoke(g_active_kq_layout, fmt))
}

//! The weight-plane bias of the ACTIVE backend's Q8 layout — cached at activation from
//! KernelBackend.q8_wbias (0 for every hand tier; 128 on a bias128 stamp). The mx4->Q8
//! expand biases its LUT writes to match.
def active_q8_wbias() : int64 => g_bake_cpu_override ? g_bake_cpu.q8_wbias : g_active_q8_wbias

var private g_rows_f32_pin = 0   //! 1 floats, -1 halves, 0 the target's answer

def set_rows_f32(on : bool) {
    //! Pin how later loads serve a weight row held as half floats: as floats (`on`), or as the halves on any target;
    //! `reset_rows_f32` returns to the target's own answer.
    g_rows_f32_pin = on ? 1 : -1
}

def reset_rows_f32() {
    g_rows_f32_pin = 0
}

//! whether ``set_rows_f32`` holds a pin ``reset_rows_f32`` has not dropped
def rows_f32_pinned() : bool => g_rows_f32_pin != 0

def active_rows_f32() : bool {
    //! a weight row held as half floats is served as floats: the bake target's answer where one is armed, then the pin, else
    //! this target's - true where it converts halves in software
    return g_bake_cpu.rows_f32 if (g_bake_cpu_override)
    return g_rows_f32_pin != 0 ? g_rows_f32_pin > 0 : !target_half_converts()
}

//! The plane kgroup of the ACTIVE backend's Q8 layout — cached at activation from
//! KernelBackend.q8_kgroup (4 on every backend and stamp). The mx4->Q8
//! expand's positional map and the batch token-tail generic read it.
def active_q8_kgroup() : int64 => g_bake_cpu_override ? g_bake_cpu.q8_kgroup : g_active_q8_kgroup

// The bake twins (math_gen registers them) run inline on the main
// thread only; the REGISTERED slots stay global-free, since the eager
// loader fans them across pool lanes that can't read these globals.
var private g_bake_q8q8_repack = @@repack_q8q8_identity
var private g_bake_mx4_repack = @@repack_mx4_identity
var private g_bake_kq_repack = @@repack_kq_identity

def set_bake_q8q8_repack(f : RepackQ8Q8Fn) {
    g_bake_q8q8_repack = f
}

def set_bake_mx4_repack(f : RepackMx4Fn) {
    g_bake_mx4_repack = f
}

def set_bake_kq_repack(f : RepackKqFn) {
    g_bake_kq_repack = f
}

//! The repack to HOIST as a value into a job lane or call inline (stream_repack_one): the
//! registered slot normally, the bake twin while a cross-box override is armed.
[mint_only(description = "this converts nothing itself: it hands out the q8 repack that converts row-major Q8_0 planes into the backend's interleave")]
def active_repack_q8q8() : RepackQ8Q8Fn => g_bake_cpu_override ? g_bake_q8q8_repack : g_repack_q8q8

[mint_only(description = "this converts nothing itself: it hands out the MXFP4 repack that converts disk-order blocks into the backend's interleave")]
def active_repack_mx4() : RepackMx4Fn => g_bake_cpu_override ? g_bake_mx4_repack : g_repack_mx4

[mint_only(description = "this converts nothing itself: it hands out the K-quant repack that converts disk-order superblocks into the backend's interleave")]
def active_repack_kq() : RepackKqFn => g_bake_cpu_override ? g_bake_kq_repack : g_repack_kq

//! True while a cross-box bake override is armed (converter main thread only — the streaming
//! bake repacks inline, never on lanes).
def bake_cpu_override_active() : bool => g_bake_cpu_override

def bake_cpu_override_config() : DlimCpuConfig {
    //! The target `pin_backend_for_bake` armed last: what a caller that arms another re-arms where `bake_cpu_override_active`
    //! read true before it
    return <- clone_to_move(g_bake_cpu)
}
[unused_argument(yp, wp, sp, xqp, xsp, n, d)]
def private q8q8_unset_kernel(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n, d : int64) { no_backend() }
[unused_argument(yp, wp, sp, xqp, xsp, n, d, ntok)]
def private q8q8_unset_batch(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) { no_backend() }
[unused_argument(y0p, y1p, y2p, wp, sp, woff0, woff1, woff2, xqp, xsp, n, d0, d1, d2)]
def private q8q8_unset_group3(var y0p : float?; var y1p : float?; var y2p : float?; wp : int8 const?; sp : float const?; woff0, woff1, woff2 : int64; xqp : int8 const?; xsp : float const?; n, d0, d1, d2 : int64) { no_backend() }
[unused_argument(yp, wn, we, xqp, xsp, n, d)]
def private mx4q8_unset_kernel(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; n, d : int64) { no_backend() }
[unused_argument(yp, wn, we, xqp, xsp, n, d, ntok)]
def private mx4q8_unset_batch(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    // reachable with a registered backend (slot is optional — see KernelBackend.mx4_batch)
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' provides no MXFP4xQ8 batch kernel (mx4_batch)")
}
[unused_argument(yp, wn, we, offs, nregions, xqp, xsp, bp, boffs, n, d)]
def private mx4q8_unset_batch_groupn(var yp : float?; wn : uint8 const?; we : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n, d : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' provides no MXFP4xQ8 batch groupN kernel (mx4_batch_groupn)")
}
[unused_argument(yp, wp, sp, offs, nregions, xqp, xsp, bp, boffs, n, d)]
def private q8q8_unset_groupn(var yp : float?; wp : int8 const?; sp : float const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n, d : int64) { no_backend() }
[unused_argument(yp, wp, sp, xqp, xsp, n, rb, re)]
def private q8q8_unset_rows(var yp : float?; wp : int8 const?; sp : float const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) {
    // reachable with a registered backend: the slot is optional — gate on kernel_backend_has_rows()
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' provides no row-range GEMV core (mm_rows)")
}
[unused_argument(yp, wn, we, offs, nregions, xqp, xsp, bp, boffs, n, d)]
def private mx4q8_unset_groupn(var yp : float?; wn : uint8 const?; we : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n, d : int64) { no_backend() }
[unused_argument(yp, wn, we, xqp, xsp, n, rb, re)]
def private mx4q8_unset_rows(var yp : float?; wn : uint8 const?; we : uint8 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) {
    // reachable with a registered backend: the slot is optional — gate on kernel_backend_has_mx4_rows()
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' provides no mx4 row-range GEMV core (mx4_rows)")
}
// The f16-scale stubs are reachable with a registered backend (the twins are optional) — a
// wscale_f16 model must never activate a backend without them; the loader gates the convert.
[unused_argument(yp, wp, sp, xqp, xsp, n, d)]
def private q8q8_unset_kernel_s16(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, d : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' has no f16-scale kernels (mm_s16)")
}
[unused_argument(yp, wp, sp, xqp, xsp, n, d, ntok)]
def private q8q8_unset_batch_s16(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, d, ntok : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' has no f16-scale batch kernel (batch_s16)")
}
[unused_argument(y0p, y1p, y2p, wp, sp, woff0, woff1, woff2, xqp, xsp, n, d0, d1, d2)]
def private q8q8_unset_group3_s16(var y0p : float?; var y1p : float?; var y2p : float?; wp : int8 const?; sp : uint16 const?; woff0, woff1, woff2 : int64; xqp : int8 const?; xsp : float const?; n, d0, d1, d2 : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' has no f16-scale group3 kernel (group3_s16)")
}
[unused_argument(yp, wp, sp, offs, nregions, xqp, xsp, bp, boffs, n, d)]
def private q8q8_unset_groupn_s16(var yp : float?; wp : int8 const?; sp : uint16 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; bp : float const?; boffs : int64 const?; n, d : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' has no f16-scale groupN kernel (groupn_s16)")
}
[unused_argument(yp, wp, sp, xqp, xsp, n, rb, re)]
def private q8q8_unset_rows_s16(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' has no f16-scale row-range GEMV core (mm_rows_s16)")
}
// The kq stubs are reachable with a registered backend (the slots are optional) — dispatch
// gates on kernel_backend_has_kq(); when it is down the disk-order portable kernels serve.
[unused_argument(fmt, yp, kqp, ksp, xqp, xsp, xbsp, n, d)]
def private kq_unset_kernel(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' has no native K-quant kernels (mm_kq)")
}
[unused_argument(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)]
def private kq_unset_rows(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' has no K-quant row-range GEMV cores (kq_rows_*)")
}
[unused_argument(fmt, yp, kqp, ksp, offs, nregions, xqp, xsp, xbsp, n, d)]
def private kq_unset_groupn(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' has no K-quant region-list kernel (kq_groupn) - require dasllama/dasllama_math_gen, the generated tier that registers one")
}
[unused_argument(fmt, yp, kqp, ksp, offs, nregions, xqp, xsp, xbsp, n, d)]
def private kq_unset_batch_groupn(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' has no K-quant batched region-list kernel (kq_batch_groupn) - require dasllama/dasllama_math_gen, the generated tier that registers one")
}
[unused_argument(fmt, yp, kqp, ksp, xqp, xsp, xbsp, n, d, ntok)]
def private kq_unset_batch(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, ntok : int64) {
    panic("dasLLAMA: the active kernel backend '{g_active_backend}' has no K-quant batch kernel (kq_batch)")
}

def private activate(be : KernelBackend) {
    g_mm_q8q8 = be.mm
    g_mm_q8q8_batch = be.batch
    g_mm_q8q8_group3 = be.group3
    g_mm_mx4q8 = be.mm_mx4
    g_mm_mx4q8_batch = be.mx4_batch
    g_mm_mx4q8_batch_groupn = be.mx4_batch_groupn
    g_mm_q8q8_groupn = be.groupn
    g_mm_mx4q8_groupn = be.groupn_mx4
    for (i in range(KQ_FMT_COUNT)) {
        g_b32[i] = b32_slots_seat(be.b32[i], g_b32_portable[i])
        g_active_b32_mr[i] = g_b32[i].layout != null ? int64(invoke(g_b32[i].layout)) : 1l
    }
    g_mm_q8q8_rows = be.mm_rows
    g_active_has_rows = !(be.mm_rows == @@q8q8_unset_rows)
    g_mm_mx4q8_rows = be.mx4_rows
    g_active_has_mx4_rows = !(be.mx4_rows == @@mx4q8_unset_rows)
    g_mm_q8q8_s16 = be.mm_s16
    g_mm_q8q8_batch_s16 = be.batch_s16
    g_mm_q8q8_group3_s16 = be.group3_s16
    g_mm_q8q8_groupn_s16 = be.groupn_s16
    g_mm_q8q8_rows_s16 = be.mm_rows_s16
    g_active_has_wscale16 = !(be.mm_s16 == @@q8q8_unset_kernel_s16)
    g_active_has_rows16 = !(be.mm_rows_s16 == @@q8q8_unset_rows_s16)
    g_mm_kq = be.mm_kq
    g_kq_rows_k4 = be.kq_rows_k4
    g_kq_rows_k5 = be.kq_rows_k5
    g_kq_rows_k6 = be.kq_rows_k6
    g_kq_rows_q40 = be.kq_rows_q40
    g_kq_rows_iq4xs = be.kq_rows_iq4xs
    g_kq_rows_k3 = be.kq_rows_k3
    g_kq_rows_iq3s = be.kq_rows_iq3s
    g_kq_rows_iq3xxs = be.kq_rows_iq3xxs
    g_kq_rows_iq4nl = be.kq_rows_iq4nl
    g_kq_rows_k2 = be.kq_rows_k2
    g_kq_rows_iq2s = be.kq_rows_iq2s
    g_kq_rows_iq2xs = be.kq_rows_iq2xs
    g_kq_rows_iq2xxs = be.kq_rows_iq2xxs
    g_kq_rows_iq3s4 = be.kq_rows_iq3s4
    g_kq_rows_nv4 = be.kq_rows_nv4
    g_kq_rows_iq1s = be.kq_rows_iq1s
    g_kq_rows_iq1m = be.kq_rows_iq1m
    g_kq_rows_tq2 = be.kq_rows_tq2
    g_kq_rows_tq1 = be.kq_rows_tq1
    g_mm_kq_batch = be.kq_batch
    g_mm_kq_groupn = be.kq_groupn
    g_mm_kq_batch_groupn = be.kq_batch_groupn
    g_active_has_kq = !(be.mm_kq == @@kq_unset_kernel)
    g_active_has_kq_batch = !(be.kq_batch == @@kq_unset_batch)
    g_active_has_kq_groupn = !(be.kq_groupn == @@kq_unset_groupn)
    g_active_has_kq_batch_groupn = !(be.kq_batch_groupn == @@kq_unset_batch_groupn)
    g_repack_q8q8 = be.repack
    g_repack_mx4 = be.repack_mx4
    g_repack_kq = be.repack_kq
    g_active_backend = be.name
    g_active_needs_repack = be.needs_repack
    g_active_mx4_expand_interleaved = be.mx4_expand_interleaved
    g_active_mx4_native_batch = be.mx4_native_batch
    g_active_q8_layout_mr = int64(invoke(be.q8_layout))
    g_active_kq_layout = be.kq_layout
    g_active_q8_wbias = int64(invoke(be.q8_wbias))
    g_active_q8_kgroup = int64(invoke(be.q8_kgroup))
    g_active_batch_backend = be.name
    // a standing batch pin survives re-activation (auto-select, load-time select, explicit select)
    if (g_batch_pin != "") {
        apply_batch_override(g_batch_pin)
    }
}

// The batch half of a hybrid: overwrites only BATCH-shaped slots (prefill GEMM + mx4 batch) from
// the donor; GEMV-shaped slots stay with the active backend. Donor must read the same weight layout
// (same needs_repack, and for repack backends the same repack fn — laneq/grp4 are mutually unreadable).
def private apply_batch_override(name : string) {
    if (!key_exists(g_kernel_backends, name)) {
        to_log(LOG_WARNING, "dasLLAMA: batch backend '{name}' - no such backend registered; keeping '{g_active_backend}' batch kernels\n")
        return
    }
    let be = g_kernel_backends[name]
    if (be.needs_repack != g_active_needs_repack || (g_active_needs_repack && !(be.repack == g_repack_q8q8))) {
        to_log(LOG_WARNING, "dasLLAMA: batch backend '{name}' reads a different weight layout than active '{g_active_backend}'; keeping '{g_active_backend}' batch kernels\n")
        return
    }
    g_mm_q8q8_batch = be.batch
    g_mm_mx4q8_batch = be.mx4_batch
    g_mm_mx4q8_batch_groupn = be.mx4_batch_groupn
    for (i in range(KQ_FMT_COUNT)) {
        let slots = b32_slots_seat(be.b32[i], g_b32_portable[i])
        g_b32[i].batch = slots.batch
        g_b32[i].batch_groupn = slots.batch_groupn
    }
    g_active_mx4_native_batch = be.mx4_native_batch
    g_active_batch_backend = be.name
}

//! Register a kernel backend under its name. Auto-activates it as the row-major default when it is the
//! highest-priority backend that needs no repack — so direct callers get the best un-repacked kernel with
//! no load step. Repack backends are activated only by select_matmul_backend_for_load_ (at model load).
def register_kernel_backend(be : KernelBackend) {
    g_kernel_backends[be.name] = be
    if (g_backend_pin == "" && !be.needs_repack && be.priority > g_active_priority) {
        g_active_priority = be.priority
        activate(be)
    }
}

var private g_metal_device_witness : function<() : bool>

//! the Metal home's device witness, registered by the Metal GEMM module's [init] on a das_metal build
def register_metal_device_witness(fn : function<() : bool>) {
    g_metal_device_witness = fn
}

def metal_device_available_() : bool => g_metal_device_witness != null && invoke(g_metal_device_witness)

def kernel_backend_available_(name : string) : bool {
    if (!key_exists(g_kernel_backends, name)) {
        return false
    }
    return invoke(g_kernel_backends[name].available)
}

//! Activate a registered backend by name (explicit control / A/B benchmarking). No-op if unknown.
//! Runs the availability witness first — for some backends it doubles as the runtime enable
//! (amx = XTILEDATA arch_prctl); activating past it would SIGILL on the first tile op.
def select_kernel_backend(name : string) {
    if (!key_exists(g_kernel_backends, name)) {
        return
    }
    if (g_kernel_backends[name].batch_only) {
        to_log(LOG_WARNING, "dasLLAMA: select_kernel_backend('{name}') - a batch-only backend (select_batch_backend); keeping '{g_active_backend}'\n")
        return
    }
    if (!invoke(g_kernel_backends[name].available)) {
        to_log(LOG_WARNING, "dasLLAMA: select_kernel_backend('{name}') - backend reports itself unavailable in this configuration; keeping '{g_active_backend}'\n")
        return
    }
    activate(g_kernel_backends[name])
}

//! Why `name` cannot be pinned as the whole backend, "" when the pin takes: an unregistered name, a batch-only
//! backend (`select_batch_backend`), or one that reports itself unavailable in this configuration.
def kernel_backend_pin_refusal(name : string) : string {
    if (!key_exists(g_kernel_backends, name)) {
        return "no such backend registered"
    }
    if (g_kernel_backends[name].batch_only) {
        return "a batch-only backend (select_batch_backend)"
    }
    if (!invoke(g_kernel_backends[name].available)) {
        return "backend reports itself unavailable in this configuration (stamped layout mismatch?)"
    }
    return ""
}

//! Pin the active backend to `name` (forces it; suppresses auto-select on later registrations) - the A/B rail.
//! A pin that cannot take keeps the active backend and warns, but `DASLLAMA_PIN_BACKEND`'s own pin panics:
//! a run under it would measure the active backend under the pinned name.
def pin_kernel_backend(name : string) {
    pin_kernel_backend_env(name, g_env_engine.pin_backend)
}

//! `pin_kernel_backend` with the environment's pin read as `env_pin` - the seam the refusal cell drives
def pin_kernel_backend_env(name, env_pin : string) {
    let why = kernel_backend_pin_refusal(name)
    if (!empty(why)) {
        if (!empty(env_pin) && name == env_pin) {
            panic("dasLLAMA: DASLLAMA_PIN_BACKEND='{name}' cannot take - {why}; a run under it would measure '{g_active_backend}'")
        }
        to_log(LOG_WARNING, "dasLLAMA: pin_kernel_backend('{name}') - {why}; keeping '{g_active_backend}'\n")
        return
    }
    g_backend_pin = name
    select_kernel_backend(name)
}
def clear_kernel_backend_pin() {
    g_backend_pin = ""
}
//! The pinned backend's name, "" when none is pinned.
def kernel_backend_pin() : string => g_backend_pin

//! The active backend and its pin as a caller found them - what `restore_kernel_backend` puts back.
struct KernelBackendSeat {
    active : string
    pin : string
}

def kernel_backend_seat() : KernelBackendSeat => KernelBackendSeat(active = active_kernel_backend(), pin = kernel_backend_pin())

//! Put the backend and its pin back as `seat` recorded them: a caller that pinned for its own work leaves the pin an earlier
//! caller set, and no pin where none was.
def restore_kernel_backend(seat : KernelBackendSeat) {
    clear_kernel_backend_pin()
    if (!empty(seat.pin)) {
        pin_kernel_backend(seat.pin)
    }
    select_kernel_backend(seat.active)
}

//! Run `blk` with backend `name` pinned, then put back the backend and pin the caller had. A pin that does not take (an
//! unknown or unavailable backend) runs nothing, logs the refusal and returns false.
def with_kernel_backend(name : string; blk : block<() : void>) : bool {
    let seat = kernel_backend_seat()
    pin_kernel_backend(name)
    if (kernel_backend_pin() != name || active_kernel_backend() != name) {
        to_log(LOG_WARNING, "dasLLAMA: with_kernel_backend('{name}') - the pin did not take; the block does not run\n")
        restore_kernel_backend(seat)
        return false
    }
    invoke(blk)
    restore_kernel_backend(seat)
    return true
}

//! Pin the BATCH-shaped kernel slots (prefill GEMM + mx4 batch) to backend `name`, keeping the
//! active backend's GEMV slots — the hybrid for boxes where decode/prefill prefer different backends.
//! Survives later reselection; `""` clears it. Layout-incompatible/unknown donor warns and no-ops.
def select_batch_backend(name : string) {
    g_batch_pin = name
    if (name != "") {
        apply_batch_override(name)
    }
}

//! The backend serving the BATCH-shaped slots (== active_kernel_backend() unless a batch pin
//! overrode them — diagnostics / tests).
def active_batch_backend() : string => g_active_batch_backend

//! Select the best backend for a model load — INCLUDING repack backends (arm64 laneq). Honors a pin.
//! Returns true if the selected backend needs the loader to repack every weight tensor (via
//! repack_q8q8_weight) into its interleaved layout before any matmul runs.
def select_matmul_backend_for_load_() : bool {
    if (g_backend_pin != "") {
        select_kernel_backend(g_backend_pin)
        return g_active_needs_repack
    }
    var best = ""
    var bestpri = -1
    for (be in values(g_kernel_backends)) {
        if (be.priority > bestpri && invoke(be.available)) {
            bestpri = be.priority
            best = be.name
        }
    }
    if (best != "") {
        select_kernel_backend(best)
    }
    return g_active_needs_repack
}

//! The active backend's name (diagnostics / tests). "" until a backend registers.
def active_kernel_backend() : string => g_active_backend

//! Does the active backend carry a row-range GEMV core (mm_rows)? The fused multi-stage decode
//! chains gate on this and fall back to the per-op dispatch path when false.
def kernel_backend_has_rows() : bool => g_active_has_rows

//! The active backend's row-range GEMV core (see MatmulQ8Q8RowsFn). Read it into a local in the
//! MAIN context and capture that in worker lambdas — same rule as every kernel-pointer read.
def mm_q8q8_rows_fn() : MatmulQ8Q8RowsFn => g_mm_q8q8_rows

//! Does the active backend carry the mx4 row-range GEMV core (mx4_rows)? The fused MoE expert
//! chain gates on this and falls back to the per-op groupn dispatch path when false.
def kernel_backend_has_mx4_rows() : bool => g_active_has_mx4_rows

//! The active backend's mx4 row-range GEMV core (see MatmulMx4RowsFn) — the MoE chain's twin of
//! mm_q8q8_rows_fn. Same read-into-a-local-then-capture rule.
def mx4_rows_fn() : MatmulMx4RowsFn => g_mm_mx4q8_rows

//! Does the active backend carry the f16-scale kernel twins (the wscale_f16 rail)? The loader's
//! scale-plane convert gates on this — without them the model keeps the f32 plane (logged).
def kernel_backend_has_wscale16() : bool => g_active_has_wscale16

//! The active backend's f16-scale row-range GEMV core (see MatmulQ8Q8RowsFnS16) — the chains'
//! twin of mm_q8q8_rows_fn. Same read-into-a-local rule.
def mm_q8q8_rows16_fn() : MatmulQ8Q8RowsFnS16 => g_mm_q8q8_rows_s16

//! Does the active backend carry the f16-scale row-range GEMV core? The chains' twin of
//! kernel_backend_has_rows — a wscale_f16 model's fused chains gate on it.
def kernel_backend_has_rows16() : bool => g_active_has_rows16

//! Does the active backend carry the native K-quant slots (mm_kq + kq_rows_* + repack_kq)?
//! Decides at LOAD whether the kq planes get repacked; a Model records the answer
//! (kq_repacked) and every later dispatch routes off that record, not this live query.
def kernel_backend_has_kq() : bool => g_active_has_kq

//! The active backend's K-quant rows core for `fmt` (4/5/6/40) — the chains' kq twin of
//! mm_q8q8_rows_fn. Same read-into-a-local-then-capture rule. Any other id (kq_fi's q8
//! poison 0 included) gets the panic stub — never a silently-wrong format's core.
def kq_rows_fn(fmt : int) : MatmulKqRowsFn {
    if (fmt == 4) return g_kq_rows_k4
    if (fmt == 5) return g_kq_rows_k5
    if (fmt == 6) return g_kq_rows_k6
    if (fmt == 40) return g_kq_rows_q40
    if (fmt == 44) return g_kq_rows_iq4xs
    if (fmt == 35) return g_kq_rows_iq3s4
    if (fmt == 49) return g_kq_rows_nv4
    if (fmt == 3) return g_kq_rows_k3
    if (fmt == 33) return g_kq_rows_iq3s
    if (fmt == 34) return g_kq_rows_iq3xxs
    if (fmt == 45) return g_kq_rows_iq4nl
    if (fmt == 2) return g_kq_rows_k2
    if (fmt == 22) return g_kq_rows_tq2
    if (fmt == 21) return g_kq_rows_tq1
    if (fmt == 23) return g_kq_rows_iq2s
    if (fmt == 24) return g_kq_rows_iq2xs
    if (fmt == 25) return g_kq_rows_iq2xxs
    if (fmt == 13) return g_kq_rows_iq1s
    if (fmt == 16) return g_kq_rows_iq1m
    return @@kq_unset_rows
}

//! Does the active backend carry the batched kq GEMM (kq_batch — the prefill tile)? The
//! batched dispatch gates on it and falls back to serial per-position GEMVs when down.
def kernel_backend_has_kq_batch() : bool => g_active_has_kq_batch

//! A/B override for the grouped-MoE-prefill mx4 route: native mx4 batch GEMMs vs expand-to-Q8 +
//! Q8 batch. Safe to flip after load (both routes read the same repacked planes); forcing `true`
//! on a backend without mx4 batch slots hits their panic stubs — benchmark knob only.
def set_mx4_native_batch(on : bool) {
    g_active_mx4_native_batch = on
}

//! Does the active backend carry the region-list kq GEMV (kq_groupn — MoE expert dispatch)?
//! The MoE dispatch gates on it and falls back to per-region GEMVs when down.
def kernel_backend_has_kq_groupn() : bool => g_active_has_kq_groupn

//! Does the active backend carry the fused batched region-list kq GEMM (kq_batch_groupn — the
//! fused MoE prefill)? The grouped prefill gates on it and keeps per-expert tiles when down.
def kernel_backend_has_kq_batch_groupn() : bool => g_active_has_kq_batch_groupn

//! Batched region-list K-quant GEMM over REPACKED planes (triple offs — see the typedef).
//! Callers guard with kq_repacked && kernel_backend_has_kq_batch_groupn().
def matmul_kq_batch_groupn(fmt : int; var y : array<float> | #; kq : array<uint8> | #; ks : array<uint8> | #; offs : array<int64> | #; nregions : int64; xq : array<int8> | #; xs : array<float> | #; xbs : array<int> | #; n, d : int64) {
    unsafe {
        invoke(g_mm_kq_batch_groupn, fmt, addr(y[0]),
            addr<uint8 const?>(kq[0]), addr<uint8 const?>(ks[0]),
            addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            addr<int const?>(xbs[0]), n, d)
    }
}

//! Region-list K-quant GEMV over REPACKED planes (kq twin of mm_at_q8_groupn): `offs` packs
//! (weight, activation) element-offset pairs, region r's rows land at y[r*d .. r*d+d). Plane bases
//! pass whole; callers guard with kq_repacked && kernel_backend_has_kq_groupn().
def matmul_kq_groupn_active(fmt : int; var y : array<float> | #; kq : array<uint8> | #; ks : array<uint8> | #; offs : array<int64> | #; nregions : int64; xq : array<int8> | #; xs : array<float> | #; xbs : array<int> | #; n, d : int64) {
    unsafe {
        invoke(g_mm_kq_groupn, fmt, addr(y[0]),
            addr<uint8 const?>(kq[0]), addr<uint8 const?>(ks[0]),
            addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            addr<int const?>(xbs[0]), n, d)
    }
}

//! Batched K-quant GEMM over a REPACKED plane pair at plane-local element offset `woff`
//! (blob+offset form): ntok activation rows -> token-major Y [ntok x d]. Bit-for-bit ntok x
//! matmul_kq_active. Callers guard with kq_repacked && kernel_backend_has_kq_batch().
def matmul_kq_batch(fmt : int; var y : array<float> | #; kq : array<uint8> | #; ks : array<uint8> | #; woff : int64; xq : array<int8> | #; xs : array<float> | #; xbs : array<int> | #; n, d, ntok : int64) {
    let sb = woff / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    unsafe {
        invoke(g_mm_kq_batch, fmt, addr(y[0]),
            addr<uint8 const?>(kq[sb * qsb]), addr<uint8 const?>(ks[sb * ssb]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            addr<int const?>(xbs[0]), n, d, ntok)
    }
}

//! `matmul_kq_batch` over a REPACKED plane pair handed as the region's own base pointers - a borrowed plane's region at a
//! byte offset; `matmul_kq_rows_at` dispatches here for a repacked plane, after checking the backend carries the tile.
def matmul_kq_batch_at(fmt : int; var y : float?; kq, ks : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d, ntok : int64) {
    invoke(g_mm_kq_batch, fmt, y, kq, ks, xq, xs, xbs, n, d, ntok)
}

//! `repack_kq_weight` over the region's own base pointers (the quant plane's and the scale plane's), IN PLACE.
[mint_only(description = "this converts a K-quant region's disk-order planes into the active backend's interleave in place")]
def repack_kq_weight_at(fmt : int; var kq, ks : uint8?; n, d : int64) {
    invoke(g_repack_kq, fmt, kq, ks, null, null, n, d)
}

//! Native K-quant GEMV over a REPACKED plane pair at plane-local element offset `woff`
//! (blob+offset form — the repacked twin of dasllama_math_default's matmul_kq). Dispatches
//! to the active backend's mm_kq; callers guard with the model's kq_repacked record.
def matmul_kq_active(fmt : int; var y : array<float> | #; kq : array<uint8> | #; ks : array<uint8> | #; woff : int64; xq : array<int8> | #; xs : array<float> | #; xbs : array<int> | #; n, d : int64; yoff : int64 = 0l) {
    let sb = woff / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    unsafe {
        invoke(g_mm_kq, fmt, addr(y[yoff]),
            addr<uint8 const?>(kq[sb * qsb]), addr<uint8 const?>(ks[sb * ssb]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            addr<int const?>(xbs[0]), n, d)
    }
}

//! Repack one K-quant weight tensor (region at element offset woff in the fmt's planes, shape
//! [d rows x n cols]) into the active backend's kq layout, IN PLACE. No-op unless a kq-capable
//! backend is active. n % 256 == 0 (the K-quant row invariant).
[mint_only(description = "this converts a K-quant tensor's disk-order planes into the active backend's interleave in place")]
def repack_kq_weight(fmt : int; var kq : array<uint8>; var ks : array<uint8>; woff, n, d : int64) {
    let sb = woff / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    unsafe {
        invoke(g_repack_kq, fmt, addr(kq[sb * qsb]), addr(ks[sb * ssb]), null, null, n, d)
    }
}

//! Registered backend names (diagnostics / tests).
def kernel_backend_names() : array<string> => <- [for (k in keys(g_kernel_backends)); k]

//! Backend `name`'s f32 batch kernel (a batch-only donor's small-ntok / unsupported-shape
//! fallback rail — the metal backend delegates to "portable" through this). The panic stub
//! when unknown.
def kernel_backend_batch_fn(name : string) : MatmulQ8Q8BatchFn {
    return kernel_backend_read(name, @@q8q8_unset_batch) $(be : KernelBackend) : MatmulQ8Q8BatchFn {
        return be.batch
    }
}

//! `field` of registered backend `name`, `miss` when no backend carries the name
def private kernel_backend_read(name : string; miss : auto(TT); field : block<(be : KernelBackend) : TT>) : TT {
    var r = miss
    g_kernel_backends |> get(name) $(be) {
        r = invoke(field, be)
    }
    return r
}

//! Repack one Q8 weight tensor (region at element offset woff in qblob, shape [d rows x n cols]) into
//! the active backend's layout, IN PLACE. No-op unless the laneq backend is enabled. n % 32 == 0.
def repack_q8q8_weight(var qblob : array<int8>; var qscales : array<float>; woff, n, d : int64) {
    unsafe {
        invoke(g_repack_q8q8, addr(qblob[woff]), addr<uint8?>(qscales[woff / 32l]), null, null, 4l, n, d)
    }
}

//! `repack_q8q8_weight` read from the region's planar quants `sq` and f32 scales `ss` (both from element 0) into qblob /
//! qscales at `woff`: the destination written once, in the active backend's layout (row-major without one)
[mint_only(description = "this converts planar Q8_0 quants and scales into the active backend's interleave")]
def repack_q8q8_weight_from(var qblob : array<int8>; var qscales : array<float>; woff, n, d : int64; sq : array<int8>; ss : array<float>) {
    if (long_length(sq) < n * d || long_length(ss) < n * d / 32l) {
        panic("repack_q8q8_weight_from: source planes of {long_length(sq)} quants / {long_length(ss)} scales, want {n * d} / {n * d / 32l}")
    }
    unsafe {
        invoke(g_repack_q8q8, addr(qblob[woff]), addr<uint8?>(qscales[woff / 32l]), addr<int8 const?>(sq[0]), addr<uint8 const?>(ss[0]), 4l, n, d)
    }
}

//! Repack one native-MXFP4 weight tensor (region at weight-element offset woff in the mxq/mxs
//! planes, shape [d rows x n cols]) into the active backend's layout, IN PLACE. No-op unless a
//! repack backend is enabled. n % 32 == 0.
def repack_mx4_weight(var mxq : array<uint8>; var mxs : array<uint8>; woff, n, d : int64) {
    unsafe {
        invoke(g_repack_mx4, addr(mxq[woff / 2l]), addr(mxs[woff / 32l]), null, null, n, d)
    }
}

//! True for a registered backend that serves the batch slots alone - never the whole backend.
def kernel_backend_batch_only(name : string) : bool {
    return kernel_backend_read(name, false) $(be : KernelBackend) : bool {
        return be.batch_only
    }
}

//! Does backend `name` read an interleaved (repacked) weight layout? false for unknown names.
//! Lets tests / direct callers skip layout-mismatched A/Bs (a repack backend cannot run on
//! row-major buffers).
def kernel_backend_needs_repack(name : string) : bool {
    return kernel_backend_read(name, false) $(be : KernelBackend) : bool {
        return be.needs_repack
    }
}

//! Q8·Q8 matmul: y = W·x with W as int8 quants `wq` [d x n] + scales `ws` [d x n/32] and the
//! activation PRE-quantized to (xq [n], xs [n/32]) by the caller (it's shared across all d rows, so
//! quantizing once amortizes). Dispatches to the active backend (g_mm_q8q8). n % 32 == 0.
def matmul_q8q8(var y : array<float>; wq : array<int8> | #; ws : array<float> | #; xq : array<int8>; xs : array<float>; n, d : int64) {
    unsafe {
        invoke(g_mm_q8q8, addr(y[0]),
            addr<int8 const?>(wq[0]), addr<float const?>(ws[0]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d)
    }
}

//! Blob+offset form: the weight region at element offset `woff` in the whole quantized blob
//! (scales at woff/32) — no array_view (see the matmul woff overload).
def matmul_q8q8(var y : array<float>; wq : array<int8>; ws : array<float>; woff : int64; xq : array<int8>; xs : array<float>; n, d : int64) {
    unsafe {
        invoke(g_mm_q8q8, addr(y[0]),
            addr<int8 const?>(wq[woff]), addr<float const?>(ws[woff / 32l]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d)
    }
}

//! Batched Q8·Q8 GEMM for prefill over PRE-quantized activations (xq [ntok x n], xs [ntok x n/32]),
//! Y token-major [ntok x d], n % 32 == 0. Bit-for-bit ntok× matmul_q8q8 on the portable backend;
//! a generated backend's tile and token-tail perms fold differently (test_q8q8_family holds them within the dot's envelope).
def matmul_q8q8_batch(var y : array<float>; wq : array<int8> | #; ws : array<float> | #; xq : array<int8>; xs : array<float>; n, d, ntok : int64) {
    unsafe {
        invoke(g_mm_q8q8_batch, addr(y[0]),
            addr<int8 const?>(wq[0]), addr<float const?>(ws[0]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d, ntok)
    }
}

//! Blob+offset form (weights at woff, scales at woff/32) — no array_view.
def matmul_q8q8_batch(var y : array<float>; wq : array<int8>; ws : array<float>; woff : int64; xq : array<int8>; xs : array<float>; n, d, ntok : int64) {
    unsafe {
        invoke(g_mm_q8q8_batch, addr(y[0]),
            addr<int8 const?>(wq[woff]), addr<float const?>(ws[woff / 32l]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d, ntok)
    }
}

//! Borrowed-plane form: the Q8 quant and scale planes live in a prepared image. Scales index
//! at woff/32, exactly as the array form does.
def matmul_q8q8_batch(var y : array<float>; wq : PlaneI8; ws : PlaneF; woff : int64; xq : array<int8>; xs : array<float>; n, d, ntok : int64) {
    unsafe {
        invoke(g_mm_q8q8_batch, addr(y[0]),
            plane_at(wq, woff), plane_at(ws, woff / 32l),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d, ntok)
    }
}

//! Fused Q8·Q8 for three independent row-groups sharing one activation (attention Q/K/V): one
//! parallel_for over combined d0+d1+d2 rows so idle workers fill in on small K/V rows instead of
//! running single-thread (~23% faster than sequential Q-parallel + K,V-single on real shapes).
def matmul_q8q8_group3(var y0 : array<float>; var y1 : array<float>; var y2 : array<float>;
                       wq : array<int8>; ws : array<float>; woff0, woff1, woff2 : int64;
                       xq : array<int8>; xs : array<float>; n, d0, d1, d2 : int64) {
    unsafe {
        invoke(g_mm_q8q8_group3, addr(y0[0]), addr(y1[0]), addr(y2[0]),
            addr<int8 const?>(wq[0]), addr<float const?>(ws[0]),
            woff0, woff1, woff2,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d0, d1, d2)
    }
}

// ===== f16-weight-scale overloads (the wscale_f16 rail) — same contracts, ws is the raw
// binary16 plane (Model.qscales16); overload resolution keys on the scale array type =====

//! Blob+offset form over the f16 scale plane — dispatches to the backend's mm_s16 twin.
def matmul_q8q8(var y : array<float>; wq : array<int8>; ws : array<uint16>; woff : int64; xq : array<int8>; xs : array<float>; n, d : int64) {
    unsafe {
        invoke(g_mm_q8q8_s16, addr(y[0]),
            addr<int8 const?>(wq[woff]), addr<uint16 const?>(ws[woff / 32l]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d)
    }
}

//! Blob+offset batch form over the f16 scale plane (batch_s16).
def matmul_q8q8_batch(var y : array<float>; wq : array<int8>; ws : array<uint16>; woff : int64; xq : array<int8>; xs : array<float>; n, d, ntok : int64) {
    unsafe {
        invoke(g_mm_q8q8_batch_s16, addr(y[0]),
            addr<int8 const?>(wq[woff]), addr<uint16 const?>(ws[woff / 32l]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d, ntok)
    }
}

//! Q/K/V group form over the f16 scale plane (group3_s16).
def matmul_q8q8_group3(var y0 : array<float>; var y1 : array<float>; var y2 : array<float>;
                       wq : array<int8>; ws : array<uint16>; woff0, woff1, woff2 : int64;
                       xq : array<int8>; xs : array<float>; n, d0, d1, d2 : int64) {
    unsafe {
        invoke(g_mm_q8q8_group3_s16, addr(y0[0]), addr(y1[0]), addr(y2[0]),
            addr<int8 const?>(wq[0]), addr<uint16 const?>(ws[0]),
            woff0, woff1, woff2,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d0, d1, d2)
    }
}

//! Region-list form over the f16 scale plane (groupn_s16).
def matmul_q8q8_groupn(var y : array<float>; wq : array<int8> | #; ws : array<uint16> | #; offs : array<int64>; nregions : int64;
                       xq : array<int8>; xs : array<float>; n, d : int64) {
    unsafe {
        invoke(g_mm_q8q8_groupn_s16, addr(y[0]),
            addr<int8 const?>(wq[0]), addr<uint16 const?>(ws[0]),
            addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            null, null, n, d)
    }
}

//! Biased region-list form over the f16 scale plane (groupn_s16).
def matmul_q8q8_groupn(var y : array<float>; wq : array<int8> | #; ws : array<uint16> | #; offs : array<int64>; nregions : int64;
                       xq : array<int8>; xs : array<float>; bias : array<float> | #; boffs : array<int64>; n, d : int64) {
    unsafe {
        invoke(g_mm_q8q8_groupn_s16, addr(y[0]),
            addr<int8 const?>(wq[0]), addr<uint16 const?>(ws[0]),
            addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            addr<float const?>(bias[0]), addr<int64 const?>(boffs[0]), n, d)
    }
}

// ===== MXFP4·Q8: native 4-bit weights (MoE expert stacks) =====
// 32-elem block: 16 packed nibble bytes (low=elem j, high=j+16) + one E8M0 scale byte, in two planes
// (16-byte-regular for TBL); nibbles index the DOUBLED e2m1 table, e8m0_half compensates the doubling.

//! E8M0 scale byte -> fp32 * 0.5 = 2^(e-128), pairing with the DOUBLED e2m1 nibble values in
//! mxfp4_fill_lut. e < 2 lands in fp32-denormal territory -> precomputed bit patterns.
def e8m0_half(e : uint) : float => e8m0_half_f32(e)

//! Fill a 16-byte LUT with the MXFP4 codebook (`mx4_lut`) — the table `tbl16_lo`/`tbl16_hi` and the
//! scalar kernels index.
def mxfp4_fill_lut(var lut : int8[16]) {
    lut = mx4_lut()
}

//! MXFP4·Q8 GEMV: y = W·x with W native 4-bit — `wn` packed nibbles [d x n/2 bytes] + `we` raw E8M0
//! scale bytes [d x n/32] — and the activation PRE-quantized to (xq [n], xs [n/32]) by the caller.
//! Dispatches to the active backend (g_mm_mx4q8). n % 32 == 0.
def matmul_mx4q8(var y : array<float>; wn : array<uint8> | #; we : array<uint8> | #; xq : array<int8>; xs : array<float>; n, d : int64) {
    unsafe {
        invoke(g_mm_mx4q8, addr(y[0]),
            addr<uint8 const?>(wn[0]), addr<uint8 const?>(we[0]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d)
    }
}

//! Blob+offset form: weight region at ELEMENT offset `woff` in the whole nibble/exponent planes
//! (nibbles at woff/2, E8M0 at woff/32) — no array_view.
def matmul_mx4q8(var y : array<float>; wn : array<uint8>; we : array<uint8>; woff : int64; xq : array<int8>; xs : array<float>; n, d : int64) {
    unsafe {
        invoke(g_mm_mx4q8, addr(y[0]),
            addr<uint8 const?>(wn[woff / 2l]), addr<uint8 const?>(we[woff / 32l]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d)
    }
}

//! Batched MXFP4·Q8 GEMM for prefill — batch analog of matmul_mx4q8 (Y token-major [ntok x d],
//! activations pre-quantized per token). Only backends flagged mx4_native_batch provide one (the
//! stub panics — grouped prefill routes through the Q8 expansion elsewhere). n % 32 == 0.
def matmul_mx4q8_batch(var y : array<float>; wn : array<uint8> | #; we : array<uint8> | #; xq : array<int8>; xs : array<float>; n, d, ntok : int64) {
    unsafe {
        invoke(g_mm_mx4q8_batch, addr(y[0]),
            addr<uint8 const?>(wn[0]), addr<uint8 const?>(we[0]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d, ntok)
    }
}

//! Blob+offset form (nibbles at woff/2, E8M0 at woff/32) — no array_view.
def matmul_mx4q8_batch(var y : array<float>; wn : array<uint8>; we : array<uint8>; woff : int64; xq : array<int8>; xs : array<float>; n, d, ntok : int64) {
    unsafe {
        invoke(g_mm_mx4q8_batch, addr(y[0]),
            addr<uint8 const?>(wn[woff / 2l]), addr<uint8 const?>(we[woff / 32l]),
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), n, d, ntok)
    }
}

//! Region-list batched MXFP4·Q8 GEMM — every routed expert's [d x n] GEMM over its own row range
//! of one token-row image, in ONE dispatch (see the MatmulMx4Q8BatchGroupNFn doc for the packed
//! `offs` triples). Only backends flagged mx4_native_batch provide one. n % 32 == 0.
def matmul_mx4q8_batch_groupn(var y : array<float>; wn : array<uint8> | #; we : array<uint8> | #; offs : array<int64>; nregions : int64;
                              xq : array<int8>; xs : array<float>; n, d : int64) {
    unsafe {
        invoke(g_mm_mx4q8_batch_groupn, addr(y[0]),
            addr<uint8 const?>(wn[0]), addr<uint8 const?>(we[0]),
            addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            null, null, n, d)
    }
}

//! Biased form: folds bias[boffs[r] + row] into every store of region r (per-expert bias vectors).
def matmul_mx4q8_batch_groupn(var y : array<float>; wn : array<uint8> | #; we : array<uint8> | #; offs : array<int64>; nregions : int64;
                              xq : array<int8>; xs : array<float>; bias : array<float> | #; boffs : array<int64>; n, d : int64) {
    unsafe {
        invoke(g_mm_mx4q8_batch_groupn, addr(y[0]),
            addr<uint8 const?>(wn[0]), addr<uint8 const?>(we[0]),
            addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            addr<float const?>(bias[0]), addr<int64 const?>(boffs[0]), n, d)
    }
}

//! Region-list Q8·Q8 GEMV: ONE dispatch for `nregions` same-shape [d x n] projections (see the
//! MatmulQ8Q8GroupNFn doc for the packed `offs` pairs). wq/ws are the WHOLE blob (offsets are
//! absolute); xq/xs hold the activation row(s) the offs pairs index. Region r -> y[r*d .. r*d+d).
def matmul_q8q8_groupn(var y : array<float>; wq : array<int8> | #; ws : array<float> | #; offs : array<int64>; nregions : int64;
                       xq : array<int8>; xs : array<float>; n, d : int64) {
    unsafe {
        invoke(g_mm_q8q8_groupn, addr(y[0]),
            addr<int8 const?>(wq[0]), addr<float const?>(ws[0]),
            addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            null, null, n, d)
    }
}

//! Biased form: adds bias[boffs[r] + row] at the store (see the MatmulQ8Q8GroupNFn doc).
def matmul_q8q8_groupn(var y : array<float>; wq : array<int8> | #; ws : array<float> | #; offs : array<int64>; nregions : int64;
                       xq : array<int8>; xs : array<float>; bias : array<float> | #; boffs : array<int64>; n, d : int64) {
    unsafe {
        invoke(g_mm_q8q8_groupn, addr(y[0]),
            addr<int8 const?>(wq[0]), addr<float const?>(ws[0]),
            addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            addr<float const?>(bias[0]), addr<int64 const?>(boffs[0]), n, d)
    }
}

//! Region-list MXFP4·Q8 GEMV — the native-4-bit twin of matmul_q8q8_groupn (offsets in weight
//! elements into the whole nibble/scale planes; the kernels derive the /2 and /32 byte positions).
def matmul_mx4q8_groupn(var y : array<float>; wn : array<uint8> | #; we : array<uint8> | #; offs : array<int64>; nregions : int64;
                        xq : array<int8>; xs : array<float>; n, d : int64) {
    unsafe {
        invoke(g_mm_mx4q8_groupn, addr(y[0]),
            addr<uint8 const?>(wn[0]), addr<uint8 const?>(we[0]),
            addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            null, null, n, d)
    }
}

//! Biased form: adds bias[boffs[r] + row] at the store (see the MatmulQ8Q8GroupNFn doc).
def matmul_mx4q8_groupn(var y : array<float>; wn : array<uint8> | #; we : array<uint8> | #; offs : array<int64>; nregions : int64;
                        xq : array<int8>; xs : array<float>; bias : array<float> | #; boffs : array<int64>; n, d : int64) {
    unsafe {
        invoke(g_mm_mx4q8_groupn, addr(y[0]),
            addr<uint8 const?>(wn[0]), addr<uint8 const?>(we[0]),
            addr<int64 const?>(offs[0]), nregions,
            addr<int8 const?>(xq[0]), addr<float const?>(xs[0]),
            addr<float const?>(bias[0]), addr<int64 const?>(boffs[0]), n, d)
    }
}

// noalias only on `weight` — `o` and `x` alias in-place for the Gemma2 post-norms (rms_at(buf,…,buf)),
// so a vectorize perm pays a runtime alias check and falls back to scalar exactly when they alias.
[hint(noalias = weight)]
def template rmsnorm_template(var o : float ?; x : float const ?; weight : float const ?; size : int64; eps : float = 1.0e-5) : void {
    unsafe {
        var ss = 0.0
        for [tune = 1] (j in range64(size)) {
            ss += x[j] * x[j]
        }
        ss /= float(size)
        ss += eps
        ss = 1.0 / sqrt(ss)
        for [tune = 1] (j in range64(size)) {
            o[j] = weight[j] * (x[j] * ss)
        }
    }
}

//! RMSNorm: o[i] = weight[i] * x[i] / sqrt(mean(x^2) + eps). eps defaults to 1e-5 (Llama-2/3);
//! Qwen2/Gemma2 pass 1e-6. `o`/`x` may alias (in-place post-norms) — the sum over x completes
//! before any write to o. Tuned fallback "plain" is byte-identical; a vectorized perm reorders low bits.
[hint(noalias = weight), tuned(fallback = "plain")]
def rmsnorm(var o : float?; x : float const?; weight : float const?; size : int64; eps : float = 1.0e-5) {}
def rmsnorm(var o : array<float> | #; x : array<float> | #; weight : array<float> | #; size : int64; eps : float = 1.0e-5) {
    // reinterpret strips the temporary (#) qualifier — rms_at passes array_view (#) slices. Output `o`
    // keeps a non-const pointer (it's written); the read-only x/weight add const.
    unsafe {
        rmsnorm(addr<float?>(o[0]), addr<float const?>(x[0]),
            addr<float const?>(weight[0]), size, eps)
    }
}

//! Horizontal max of the first `n` floats, hand-vectorized (two float4 accumulators; ~9x over scalar).
//! Reassociated by hand for bit-exactness — LLVM won't auto-vectorize a max-reduction without
//! nnan/nsz fast-math. Safe for n < 8; returns -FLT_MAX for n <= 0.
def hmax(x : float const?; n : int64) : float {
    if (n <= 0l) return -FLT_MAX
    unsafe {
        let pf4 = reinterpret<float4 const?>(x)
        let n8 = n / 8l
        var acc0 = float4(x[0], x[0], x[0], x[0])
        var acc1 = acc0
        for (k in 0l..n8) {
            acc0 = max(acc0, pf4[2l * k])
            acc1 = max(acc1, pf4[2l * k + 1l])
        }
        let acc = max(acc0, acc1)
        var maxv = max(max(acc.x, acc.y), max(acc.z, acc.w))
        for (i in n8 * 8l .. n) {
            maxv = max(maxv, x[i])
        }
        return maxv
    }
}

//! the softmax probability of `id` over the raw row `logits`: exp(x[id] - max) / Σ exp(x - max), the sum in double ([[hlse]])
def token_prob(logits : array<float>; id : int64) : float {
    let mx = hmax(unsafe(addr<float const?>(logits[0])), long_length(logits))
    return float(exp(double(logits[id]) - double(mx) - log(hlse(logits, mx))))
}

//! Σ exp(x[i] − mx) — exp4-vectorized, groups of 4 accumulated in double (the mel dot's
//! rounding pattern). With the greedy pick's max ([[parallel_argmax]]) this is its logsumexp half:
//! logprob = x[best] − (log(hlse) + mx).
def hlse(x : array<float> | #; mx : float) : double {
    let n = long_length(x)
    if (n <= 0l) return 0.0lf
    var sum = 0.0lf
    unsafe {
        let p = addr<float const?>(x[0])
        let m4 = float4(mx, mx, mx, mx)
        var i = 0l
        while (i + 4l <= n) {
            let e = exp4(max(float4(p[i], p[i + 1l], p[i + 2l], p[i + 3l]) - m4, EXP4_LO))
            sum += double(e.x + e.y + e.z + e.w)
            i += 4l
        }
        while (i < n) {
            sum += double(exp(max(p[i] - mx, -80.0)))
            i++
        }
    }
    return sum
}

def template softmax_template(var x : float ?; size : int64) : void {
    if (size <= 0) return   // seeds the reduction with x[0]; size<=0 must be a no-op (same contract as the array overload)
    unsafe {
        let maxv = hmax(x, size)   // hand-vectorized max reduction (see hmax)
        // exp4 fold (like the flash softmax folds): clamp underflow to -80 (exp -> ~0, negligible)
        let m4 = float4(maxv, maxv, maxv, maxv)
        var sum4 = float4(0.0)
        var i = 0l
        while (i + 4l <= size) {
            let e = exp4(max(float4(x[i], x[i + 1l], x[i + 2l], x[i + 3l]) - m4, EXP4_LO))
            x[i] = e.x
            x[i + 1l] = e.y
            x[i + 2l] = e.z
            x[i + 3l] = e.w
            sum4 += e
            i += 4l
        }
        var sum = sum4.x + sum4.y + sum4.z + sum4.w
        while (i < size) {
            let e = exp(max(x[i] - maxv, -80.0))
            x[i] = e
            sum += e
            i++
        }
        let inv_sum = 1.0 / sum   // scale by the reciprocal, not a per-element /=
        for [tune = 1] (j in range64(size)) {
            x[j] *= inv_sum
        }
    }
}

//! Pointer core — the threaded prefill attention runs in fork contexts and can only touch raw
//! addresses; the array overload forwards here, so both are bit-identical. Output `x` is a `var
//! float?` written in place (a hoisted/captured fork pointer binds directly — no const-strip).
[tuned]
def softmax(var x : float?; size : int64) {}
def softmax(var x : array<float> | #; size : int64) {
    if (size <= 0) return   // empty array: addr(x[0]) would index out of range; old loop form no-op'd
    softmax(unsafe(addr(x[0])), size)
}

def template softmax_sink_template(var x : float ?; size : int64; sink : float) : void {
    if (size <= 0) return
    unsafe {
        let maxv = max(hmax(x, size), sink)
        // exp4 fold — same shape (and clamp convention) as softmax_template
        let m4 = float4(maxv, maxv, maxv, maxv)
        var sum4 = float4(0.0)
        var i = 0l
        while (i + 4l <= size) {
            let e = exp4(max(float4(x[i], x[i + 1l], x[i + 2l], x[i + 3l]) - m4, EXP4_LO))
            x[i] = e.x
            x[i + 1l] = e.y
            x[i + 2l] = e.z
            x[i + 3l] = e.w
            sum4 += e
            i += 4l
        }
        var sum = sum4.x + sum4.y + sum4.z + sum4.w
        while (i < size) {
            let e = exp(max(x[i] - maxv, -80.0))
            x[i] = e
            sum += e
            i++
        }
        sum += exp(max(sink - maxv, -80.0))
        let inv_sum = 1.0 / sum
        for [tune = 1] (j in range64(size)) {
            x[j] *= inv_sum
        }
    }
}

//! Softmax with an attention-sink logit (gpt-oss): `sink` joins the max and denominator as one
//! extra virtual score with NO value contribution — x sums to sum/(sum+e^(sink-max)) < 1 by design.
//! Shares softmax's loop shape, so the tuner mirrors softmax's winning perm onto its profile key.
[tuned]
def softmax_sink(var x : float?; size : int64; sink : float) {}
def softmax_sink(var x : array<float> | #; size : int64; sink : float) {
    if (size <= 0) return
    softmax_sink(unsafe(addr(x[0])), size, sink)
}

//! Vectorized expf, 4 lanes (the ARM optimized-routines algorithm): ~2 ulp vs libm, ~7x scalar exp()
//! (which scalarizes on Darwin-ARM, no vector libm). FAST PATH ONLY (no |n|>126 guard) — valid for
//! x in ~[-87, 88]; callers must clamp (the flash softmax fold clamps to -80 before calling).
def exp4(x : float4) : float4 {
    let z = mad(x, float4(1.4426950216293335), float4(12582912.0))   // x*log2e + 1.5*2^23
    let n = z - float4(12582912.0)                                   // round(x*log2e)
    let b = mad(n, float4(-1.428606765330187e-06), mad(n, float4(-0.693145751953125), x))  // x - n*ln2
    let u = b * b
    let p = mad(mad(mad(float4(0.008247390389442444), b, float4(0.04189976677298546)), u,
        mad(float4(0.16668395698070526), b, float4(0.4999912679195404))), u, float4(0.9999994039535522) * b)
    unsafe {
        let zbits = reinterpret<uint4>(z)
        let k = reinterpret<float4>((zbits << 23) + uint4(0x3f800000u, 0x3f800000u, 0x3f800000u, 0x3f800000u))
        return mad(p, k, k)                                          // 2^n * (1 + poly(b))
    }
}

//! gelu_erf(x) = 0.5 x (1 + erf(x / sqrt 2)) in place on the float lattice: erfc(|x| / sqrt 2) as the NR
//! rational fit (fractional error under 1.2e-7) over exp4's polynomial a lane, the sign picking 0.5 x erfc
//! or 0.5 x (2 - erfc) so both tails keep relative accuracy; all arithmetic, so the loop vectorizes.
[hint(unsafe_range_check, noalias = x)]
def template gelu_erf_template(var x : float ?; n : int64) : void {
    for [tune = 1] (i in range64(n)) {
        unsafe {
            let v = x[i]
            let z = abs(v) * 0.7071067811865476
            let t = 1.0 / (1.0 + 0.5 * z)
            let a = max(-z * z - 1.26551223 + t * (1.00002368 + t * (0.37409196 + t * (0.09678418 + t * (-0.18628806
                + t * (0.27886807 + t * (-1.13520398 + t * (1.48851587 + t * (-0.82215223 + t * 0.17087277)))))))), -87.0)
            let zz = mad(a, 1.4426950216293335, 12582912.0)
            let nn = zz - 12582912.0
            let b = mad(nn, -1.428606765330187e-06, mad(nn, -0.693145751953125, a))
            let u = b * b
            let p = mad(mad(mad(0.008247390389442444, b, 0.04189976677298546), u,
                mad(0.16668395698070526, b, 0.4999912679195404)), u, 0.9999994039535522 * b)
            let k = reinterpret<float>((reinterpret<uint>(zz) << 23u) + 0x3f800000u)
            let erfc = t * mad(p, k, k)
            x[i] = v >= 0.0 ? 0.5 * v * (2.0 - erfc) : 0.5 * v * erfc
        }
    }
}

[hint(unsafe_range_check, noalias = x), tuned]
def gelu_erf(var x : float?; n : int64) {}

//! Index of the max element, first-index-wins on ties — the greedy-decode argmax. Chunked team
//! scan (serial 151-262k-vocab scan idled every lane 210-284us/token); combine folds candidates
//! in index order with strict >, so the result is bit-identical to the serial loop for ANY split.
let ARGMAX_MAX_CHUNKS = 64   // partials cap: enough for any current box's lanes*2

def public parallel_argmax(x : float const?; n : int64) : int64 {
    if (n <= 1l) {
        return 0l
    }
    let nch = int(min(min(int64(get_dispatch_lanes()) * 2l, n / 4096l), int64(ARGMAX_MAX_CHUNKS)))
    unsafe {
        if (nch <= 1) {
            var best = 0l
            for (i in range64(1l, n)) {
                if (x[i] > x[best]) {
                    best = i
                }
            }
            return best
        }
        // fixed-size worker partials: no heap on the hot path (fork-pool context clones forbid
        // a global scratch); ARGMAX_MAX_CHUNKS caps chunking, not correctness
        var cm : float[ARGMAX_MAX_CHUNKS]
        var ci : int64[ARGMAX_MAX_CHUNKS]
        var cmp = addr(cm[0])
        var cip = addr(ci[0])
        let nn = n
        let nc = int64(nch)
        maybe_parallel_for(0, nch, nch) $(cb, ce) {
            unsafe {
                for (c in range(cb, ce)) {
                    let r0 = int64(c) * nn / nc
                    let r1 = (int64(c) + 1l) * nn / nc
                    var b = r0
                    for (i in range64(r0 + 1l, r1)) {
                        if (x[i] > x[b]) {
                            b = i
                        }
                    }
                    cmp[c] = x[b]
                    cip[c] = b
                }
            }
        }
        var best = ci[0]
        var bm = cm[0]
        for (c in range(1, nch)) {
            if (cm[c] > bm) {
                bm = cm[c]
                best = ci[c]
            }
        }
        return best
    }
}

//! Array overload — forwards to the pointer core.
def public parallel_argmax(x : array<float> | #; n : int64) : int64 {
    if (n <= 0l) {
        return 0l
    }
    return parallel_argmax(unsafe(addr(x[0])), n)
}

//! SiLU (a.k.a. swish) activation: silu(x) = x * sigmoid(x) = x / (1 + exp(-x)), in place.
//! The nonlinearity in the SwiGLU FFN gate; smooth, ~identity for large x, dips slightly negative near zero.
def silu(var x : float?; size : int64) {
    unsafe {
        for (i in range64(size)) {
            x[i] = silu_f32(x[i])
        }
    }
}
def silu(var x : array<float> | #; size : int64) {
    if (size <= 0) return   // empty array: addr(x[0]) would index out of range; old loop form no-op'd
    silu(unsafe(addr(x[0])), size)
}

//! Row-wise L2 normalization in place: scale = 1 / max(sqrt(Σx²), eps), the
//! square-sum accumulated in double. Used on the deltanet q/k heads.
[hint(noalias = v)]
def l2_norm_rows(var v : float?; rows, row_size : int64; eps : float) {
    unsafe {
        for (r in range64(rows)) {
            let base = r * row_size
            var sum = 0.0lf
            for (i in range64(row_size)) {
                let x = v[base + i]
                sum += double(x * x)
            }
            let scale = 1.0 / max(sqrt(float(sum)), eps)
            for (i in range64(row_size)) {
                v[base + i] *= scale
            }
        }
    }
}

//! GELU, tanh approximation (HF's gelu_pytorch_tanh): the GeGLU gate nonlinearity (Gemma2).
//! gelu(x) = 0.5x(1 + tanh(sqrt(2/pi)(x + 0.044715 x^3))), computed directly rather than via
//! a reference fp16 LUT approximation — near-ties against the LUT are expected, not bugs.
def gelu(var x : float?; size : int64) {
    let k = 0.7978845608028654  // sqrt(2/pi)
    unsafe {
        for (i in range64(size)) {
            let v = x[i]
            x[i] = 0.5 * v * (1.0 + tanh(k * (v + 0.044715 * v * v * v)))
        }
    }
}
def gelu(var x : array<float> | #; size : int64) {
    if (size <= 0) return   // empty array: addr(x[0]) would index out of range; old loop form no-op'd
    gelu(unsafe(addr(x[0])), size)
}

//! Fused SwiGLU gate: g[i] = silu(g[i]) * u[i] in place (g = W1·x gate, u = W3·x up). One pass
//! instead of silu-then-mul avoids round-tripping the intermediate through memory; bit-exact vs the split path.
def swiglu(var g : float?; u : float const?; size : int64) {
    unsafe {
        for (i in range64(size)) {
            let v = g[i]
            g[i] = silu_f32(v) * u[i]
        }
    }
}
def swiglu(var g : array<float> | #; u : array<float> | #; size : int64) {
    if (size <= 0) return
    swiglu(unsafe(addr(g[0])), unsafe(addr(u[0])), size)
}

//! Fused GeGLU gate (Gemma2): g[i] = gelu(g[i]) * u[i] in place, tanh-approx gelu. Same fusion
//! rationale and bit-exactness as swiglu.
def geglu(var g : float?; u : float const?; size : int64) {
    let k = 0.7978845608028654  // sqrt(2/pi)
    unsafe {
        for (i in range64(size)) {
            let v = g[i]
            g[i] = (0.5 * v * (1.0 + tanh(k * (v + 0.044715 * v * v * v)))) * u[i]
        }
    }
}
def geglu(var g : array<float> | #; u : array<float> | #; size : int64) {
    if (size <= 0) return
    geglu(unsafe(addr(g[0])), unsafe(addr(u[0])), size)
}

// gpt-oss clamped-SwiGLU constants (fixed by the arch, carried in no GGUF key)
let SWIGLU_OAI_ALPHA = 1.702
let SWIGLU_OAI_LIMIT = 7.0

//! Fused clamped SwiGLU (gpt-oss): x = min(g, 7), y = clamp(u, -7, 7),
//! g = (x · sigmoid(1.702·x)) · (y + 1). The clamps and the +1 on the up branch are part of the
//! trained activation, not an optimization. Same fusion contract as swiglu.
def swiglu_oai(var g : float?; u : float const?; size : int64) {
    unsafe {
        for (i in range64(size)) {
            let x = min(g[i], SWIGLU_OAI_LIMIT)
            let y = clamp(u[i], -SWIGLU_OAI_LIMIT, SWIGLU_OAI_LIMIT)
            g[i] = (x / (1.0 + exp(-SWIGLU_OAI_ALPHA * x))) * (y + 1.0)
        }
    }
}
def swiglu_oai(var g : array<float> | #; u : array<float> | #; size : int64) {
    if (size <= 0) return
    swiglu_oai(unsafe(addr(g[0])), unsafe(addr(u[0])), size)
}

// exp4 valid range (fast-path, no overflow guard) — clamp the exp argument here so an outlier
// gate value can never feed exp4 out of range (silu saturates to 0/v, gelu to ±1 there anyway).
let EXP4_LO = float4(-80.0, -80.0, -80.0, -80.0)
let EXP4_HI = float4(80.0, 80.0, 80.0, 80.0)

//! Vectorized fused SwiGLU gate (default): g[i] = silu(g[i]) * u[i], float4 with exp4. sigmoid =
//! 1/(1+exp4(-v)); ~4.5x the scalar swiglu (which pays a libm expf per element). ~2 ulp, NOT bit-exact
//! (that's the scalar swiglu, kept as the opt-in reference). Tail (<4 elems) runs the scalar form.
def swiglu4(var g : float?; u : float const?; size : int64) {
    let one = float4(1.0, 1.0, 1.0, 1.0)
    unsafe {
        var g4 = reinterpret<float4?>(g)
        let u4 = reinterpret<float4 const?>(u)
        let n4 = size / 4l
        for (k in range64(n4)) {
            let v = g4[k]
            let arg = clamp(-v, EXP4_LO, EXP4_HI)
            g4[k] = (v / (one + exp4(arg))) * u4[k]
        }
        for (i in range64(n4 * 4l, size)) {
            let v = g[i]
            g[i] = silu_f32(v) * u[i]
        }
    }
}

//! the tanh-form GELU of four lanes, by tanh(a) = 1 - 2 / (1 + exp(2a)): ~2 ulp of `gelu`
def gelu_tanh4(v : float4) : float4 {
    let one = float4(1.0)
    let two = float4(2.0)
    let sqrt2_over_pi = float4(0.7978845608028654)
    let a = sqrt2_over_pi * (v + float4(0.044715) * v * v * v)
    let tanh_a = one - two / (one + exp4(clamp(two * a, EXP4_LO, EXP4_HI)))
    return float4(0.5) * v * (one + tanh_a)
}

//! Vectorized fused GeGLU gate (default, Gemma2): g[i] = gelu(g[i]) * u[i], float4 with exp4 via the
//! identity tanh(a) = 1 - 2/(1+exp(2a)); ~4.8x the scalar geglu (which pays a libm tanhf per element —
//! the slowest transcendental, no vector path). ~2 ulp, NOT bit-exact. Tail runs the scalar form.
def geglu4(var g : float?; u : float const?; size : int64) {
    unsafe {
        var g4 = reinterpret<float4?>(g)
        let u4 = reinterpret<float4 const?>(u)
        let n4 = size / 4l
        for (k in range64(n4)) {
            g4[k] = gelu_tanh4(g4[k]) * u4[k]
        }
        let kk = 0.7978845608028654
        for (i in range64(n4 * 4l, size)) {
            let v = g[i]
            g[i] = (0.5 * v * (1.0 + tanh(kk * (v + 0.044715 * v * v * v)))) * u[i]
        }
    }
}

//! tanh-form GELU in place, float4: ~2 ulp of `gelu`, not bit-exact
def gelu4(var x : float?; size : int64) {
    unsafe {
        var x4 = reinterpret<float4?>(x)
        let n4 = size / 4l
        for (k in range64(n4)) {
            x4[k] = gelu_tanh4(x4[k])
        }
        gelu(x + n4 * 4l, size - n4 * 4l)
    }
}

def gelu4(var x : array<float> | #; size : int64) {
    if (size <= 0l) return
    gelu4(unsafe(addr(x[0])), size)
}

//! Vectorized fused clamped SwiGLU (gpt-oss), float4 with exp4. A very negative gate makes -alpha·x
//! large-positive; the EXP4_HI clamp keeps exp4 finite (exp4(80)≈5.5e34), driving sigmoid to ~0.
//! ~2 ulp, NOT bit-exact (scalar swiglu_oai is the opt-in reference); scalar tail for <4 elems.
def swiglu_oai4(var g : float?; u : float const?; size : int64) {
    let one = float4(1.0, 1.0, 1.0, 1.0)
    let lim = float4(SWIGLU_OAI_LIMIT)
    let nalpha = float4(-SWIGLU_OAI_ALPHA)
    unsafe {
        var g4 = reinterpret<float4?>(g)
        let u4 = reinterpret<float4 const?>(u)
        let n4 = size / 4l
        for (k in range64(n4)) {
            let x = min(g4[k], lim)
            let y = clamp(u4[k], -lim, lim)
            let arg = clamp(nalpha * x, EXP4_LO, EXP4_HI)
            g4[k] = (x / (one + exp4(arg))) * (y + one)
        }
        for (i in range64(n4 * 4l, size)) {
            let x = min(g[i], SWIGLU_OAI_LIMIT)
            let y = clamp(u[i], -SWIGLU_OAI_LIMIT, SWIGLU_OAI_LIMIT)
            g[i] = (x / (1.0 + exp(-SWIGLU_OAI_ALPHA * x))) * (y + 1.0)
        }
    }
}

//! Vectorized SiLU: x[i] = x[i] · σ(x[i]) in place, float4 with exp4; ~4x the scalar silu
//! (which pays a libm expf per element). ~2 ulp, NOT bit-exact — scalar silu stays the
//! reference the chat-model oracles pin; ungated conformer FFNs (parakeet) call this form.
def silu4(var x : float?; size : int64) {
    let one = float4(1.0, 1.0, 1.0, 1.0)
    unsafe {
        var x4 = reinterpret<float4?>(x)
        let n4 = size / 4l
        for (k in range64(n4)) {
            let v = x4[k]
            let arg = clamp(-v, EXP4_LO, EXP4_HI)
            x4[k] = v / (one + exp4(arg))
        }
        for (i in range64(n4 * 4l, size)) {
            let v = x[i]
            x[i] = silu_f32(v)
        }
    }
}
def silu4(var x : array<float> | #; size : int64) {
    if (size <= 0) return
    silu4(unsafe(addr(x[0])), size)
}

//! Threaded silu4 over a token-major image (npos rows x d columns): rows split across lanes.
//! Row length must be a multiple of 4 (keeps chunk starts 4-aligned so results stay bit-identical
//! at any lane count); measured M1 8 lanes: 3.6x on parakeet jfk ffn, 6.9x on gb1.
def silu4_batch(var x : array<float> | #; d, npos : int64) {
    if (d % 4l != 0l || npos <= 1l) {   // odd row length would shift the float4 grouping per chunk
        silu4(x, d * npos)
        return
    }
    unsafe {
        var xp = addr(x[0])
        maybe_parallel_for(0, int(npos), lanes_for_work(npos * d * 16l, 0)) $(rb, re) {
            silu4(unsafe(xp + int64(rb) * d), int64(re - rb) * d)
        }
    }
}

//! Sigmoid gate: x[i] *= σ(g[i]) over the first `size` elements — the gated-attention out-gate
//! shape (qwen35). Scalar reference form; the exp4 twin below is the production path.
def sigmoid_gate(var x : float?; g : float const?; size : int64) {
    unsafe {
        for (i in range64(size)) {
            x[i] *= sigmoid_f32(g[i])
        }
    }
}

//! Vectorized sigmoid gate: float4 with exp4, scalar tail. ~2 ulp, NOT bit-exact vs the scalar form.
def sigmoid_gate4(var x : float?; g : float const?; size : int64) {
    let one = float4(1.0, 1.0, 1.0, 1.0)
    unsafe {
        var x4 = reinterpret<float4?>(x)
        let g4 = reinterpret<float4 const?>(g)
        let n4 = size / 4l
        for (k in range64(n4)) {
            let arg = clamp(-g4[k], EXP4_LO, EXP4_HI)
            x4[k] = x4[k] / (one + exp4(arg))
        }
        for (i in range64(n4 * 4l, size)) {
            x[i] *= sigmoid_f32(g[i])
        }
    }
}

//! Fused SiLU gate into a destination: o[i] = a[i] · silu(z[i]), float4 with exp4, scalar tail.
//! ~2 ulp, NOT bit-exact. The deltanet chunked z-gated out-norm shape (o must not alias a/z).
def silu_mul4(var o : float?; a, z : float const?; size : int64) {
    let one = float4(1.0, 1.0, 1.0, 1.0)
    unsafe {
        var o4 = reinterpret<float4?>(o)
        let a4 = reinterpret<float4 const?>(a)
        let z4 = reinterpret<float4 const?>(z)
        let n4 = size / 4l
        for (k in range64(n4)) {
            let zv = z4[k]
            let arg = clamp(-zv, EXP4_LO, EXP4_HI)
            o4[k] = a4[k] * (zv / (one + exp4(arg)))
        }
        for (i in range64(n4 * 4l, size)) {
            let zv = z[i]
            o[i] = a[i] * silu_f32(zv)
        }
    }
}

//! Logit soft-capping (Gemma2): x = cap*tanh(x/cap), bounding values to (-cap, cap). Applied to
//! attention scores (cap 50, after the 1/sqrt(head_size) scale) and final classifier logits (cap 30).
def softcap(var x : float?; size : int64; cap : float) {
    let inv = 1.0 / cap
    unsafe {
        for (i in range64(size)) {
            x[i] = cap * tanh(x[i] * inv)
        }
    }
}
def softcap(var x : array<float> | #; size : int64; cap : float) {
    softcap(unsafe(addr(x[0])), size, cap)
}

//! Vectorized logit soft-capping: x = cap*tanh(x/cap), float4 via the tanh(a)=1-2/(1+exp(2a)) identity.
//! ~2 ulp, NOT bit-exact vs scalar softcap. A 256k-vocab scalar-tanh pass cost 2-4ms/token; this
//! is the production path (scalar tail for the remainder).
def softcap4(var x : float?; size : int64; cap : float) {
    let one = float4(1.0, 1.0, 1.0, 1.0)
    let two = float4(2.0, 2.0, 2.0, 2.0)
    let cap4 = float4(cap)
    let invcap4 = float4(1.0 / cap)
    unsafe {
        var x4 = reinterpret<float4?>(x)
        let n4 = size / 4l
        for (k in range64(n4)) {
            let arg = clamp(two * (x4[k] * invcap4), EXP4_LO, EXP4_HI)   // 2 * (x/cap)
            let th = one - two / (one + exp4(arg))                       // tanh(x/cap)
            x4[k] = cap4 * th
        }
        let inv = 1.0 / cap
        for (i in range64(n4 * 4l, size)) {
            x[i] = cap * tanh(x[i] * inv)
        }
    }
}
def softcap4(var x : array<float> | #; size : int64; cap : float) {
    softcap4(unsafe(addr(x[0])), size, cap)
}

//! RoPE — rotary position embedding. Rotates each adjacent coordinate pair (2j, 2j+1) within a
//! head by angle pos*freq, freq = 1/10000^(2j/head_size); encodes position as rotation so a later
//! Q·K dot product depends only on relative token offset. In place.
def rope(var vec : array<float> | #; pos, head_size, n : int64) {
    for (p in range64(n / 2l)) {
        let i = p * 2l
        let head_dim = i % head_size
        let freq = 1.0 / pow(10000.0, float(head_dim) / float(head_size))
        let angle = float(pos) * freq
        let fcr = cos(angle)
        let fci = sin(angle)
        let v0 = vec[i]
        let v1 = vec[i + 1]
        vec[i] = v0 * fcr - v1 * fci
        vec[i + 1] = v0 * fci + v1 * fcr
    }
}

//! RoPE with explicit base frequency θ and optional per-pair frequency factors (GGUF `rope_freqs`,
//! Llama-3.1 NTK-by-parts). Empty factors => plain RoPE at θ; (θ=10000, empty) matches rope() bit-for-bit.
//! fscale is linear position scaling (angle = pos*fscale*freq); `has_ff` gates the `ff` pointer (pass null when false).
[hint(noalias = v, noalias = ff)]
def rope_scaled(var v : float?; pos, head_size, n : int64; theta, fscale : float; has_ff : bool; ff : float const?; mscale : float = 1.0) {
    unsafe {
        let posf = float(pos) * fscale
        for (p in range64(n / 2l)) {
            let i = p * 2l
            let head_dim = i % head_size
            var freq = 1.0 / pow(theta, float(head_dim) / float(head_size))
            if (has_ff) {
                freq /= ff[head_dim / 2l]
            }
            let angle = posf * freq
            // mscale (YaRN/LongRoPE attn_factor) scales cos/sin — it applies to NORM and NEOX
            // alike (mistral3 YaRN = 1.416); the 1.0 default multiplies out bit-exactly elsewhere
            let fcr = cos(angle) * mscale
            let fci = sin(angle) * mscale
            let v0 = v[i]
            let v1 = v[i + 1]
            v[i] = v0 * fcr - v1 * fci
            v[i + 1] = v0 * fci + v1 * fcr
        }
    }
}
def rope_scaled(var vec : array<float> | #; pos, head_size, n : int64; theta, fscale : float; freq_factors : array<float> | #; mscale : float = 1.0) {
    let has_ff = !empty(freq_factors)
    unsafe {
        let ff = has_ff ? addr<float const?>(freq_factors[0]) : null
        rope_scaled(addr<float?>(vec[0]), pos, head_size, n, theta, fscale, has_ff, ff, mscale)
    }
}

//! NEOX-style RoPE (Qwen2/Phi3/Gemma2): rotated pair is offset by head_size/2 (vec[base+j] with
//! vec[base+j+half]) instead of the adjacent (2j, 2j+1) pair NORM rope uses; same per-pair frequencies.
[hint(noalias = v, noalias = ff)]
def rope_scaled_neox(var v : float?; pos, head_size, n : int64; theta, fscale : float; has_ff : bool; ff : float const?; mscale : float = 1.0) {
    unsafe {
        let half = head_size / 2l
        let posf = float(pos) * fscale
        for (h in range64(n / head_size)) {
            let base = h * head_size
            for (j in range64(half)) {
                var freq = 1.0 / pow(theta, float(2l * j) / float(head_size))
                if (has_ff) {
                    freq /= ff[j]
                }
                let angle = posf * freq
                // mscale (LongRoPE attn_factor) scales cos/sin — i.e. the rotated magnitude (Phi3 = 1.19)
                let fcr = cos(angle) * mscale
                let fci = sin(angle) * mscale
                let v0 = v[base + j]
                let v1 = v[base + j + half]
                v[base + j] = v0 * fcr - v1 * fci
                v[base + j + half] = v0 * fci + v1 * fcr
            }
        }
    }
}
def rope_scaled_neox(var vec : array<float> | #; pos, head_size, n : int64; theta, fscale : float; freq_factors : array<float> | #; mscale : float = 1.0) {
    let has_ff = !empty(freq_factors)
    unsafe {
        let ff = has_ff ? addr<float const?>(freq_factors[0]) : null
        rope_scaled_neox(addr<float?>(vec[0]), pos, head_size, n, theta, fscale, has_ff, ff, mscale)
    }
}

//! Table-driven RoPE (NORM, adjacent pairs); bit-identical to rope_scaled (cos/sin hoisted into a
//! precomputed table since angle pos*freq is identical across heads/layers).
//! Looped per head, not flat p%half — dropping the per-pair modulo is ~2.3x; NEON vectorize doesn't help (bandwidth-bound).
[hint(noalias = v, noalias = cosrow, noalias = sinrow)]
def rope_scaled_tab(var v : float?; head_size, n : int64; cosrow : float const?; sinrow : float const?) {
    unsafe {
        let half = head_size / 2l
        for (h in range64(n / head_size)) {
            let base = h * head_size
            for (j in range64(half)) {
                let i = base + j * 2l
                let fcr = cosrow[j]
                let fci = sinrow[j]
                let v0 = v[i]
                let v1 = v[i + 1]
                v[i] = v0 * fcr - v1 * fci
                v[i + 1] = v0 * fci + v1 * fcr
            }
        }
    }
}

[hint(noalias = v, noalias = cosrow, noalias = sinrow)]
def template rope_scaled_neox_tab_template(var v : float ?; head_size, n : int64; cosrow : float const ?; sinrow : float const ?) : void {
    unsafe {
        let half = head_size / 2l
        for (h in range64(n / head_size)) {
            let base = h * head_size
            for [tune = 1] (j in range64(half)) {
                let fcr = cosrow[j]
                let fci = sinrow[j]
                let v0 = v[base + j]
                let v1 = v[base + j + half]
                v[base + j] = v0 * fcr - v1 * fci
                v[base + j + half] = v0 * fci + v1 * fcr
            }
        }
    }
}

//! Table-driven NEOX RoPE; bit-identical to rope_scaled_neox (mscale baked into cosrow/sinrow).
//! Contiguous v0/v1 split layout vectorizes width-8 (~5-10% over scalar, bit-exact — no fma contract);
//! the NORM leaf's interleaved stride-2 layout can't do that.
[hint(noalias = v, noalias = cosrow, noalias = sinrow), tuned]
def rope_scaled_neox_tab(var v : float?; head_size, n : int64; cosrow : float const?; sinrow : float const?) {}

//! NEOX RoPE over only the FIRST `rot` dims of each head (partial rotary — qwen35: 64 of 256).
//! Pairs are (base+j, base+j+rot/2), frequencies run over `rot`; heads stride by full head_size,
//! dims >= rot pass through untouched (text-only M-RoPE degenerates to this).
[hint(noalias = v, noalias = ff)]
def rope_scaled_neox_part(var v : float?; pos, head_size, rot, n : int64; theta, fscale : float; has_ff : bool; ff : float const?; mscale : float = 1.0) {
    unsafe {
        let half = rot / 2l
        let posf = float(pos) * fscale
        for (h in range64(n / head_size)) {
            let base = h * head_size
            for (j in range64(half)) {
                var freq = 1.0 / pow(theta, float(2l * j) / float(rot))
                if (has_ff) {
                    freq /= ff[j]
                }
                let angle = posf * freq
                let fcr = cos(angle) * mscale
                let fci = sin(angle) * mscale
                let v0 = v[base + j]
                let v1 = v[base + j + half]
                v[base + j] = v0 * fcr - v1 * fci
                v[base + j + half] = v0 * fci + v1 * fcr
            }
        }
    }
}

//! Table form of rope_scaled_neox_part: cosrow/sinrow are one position's rot/2-wide row of a
//! table built by build_rope_table with head_size = rot. Bit-identical to the direct form.
[hint(noalias = v, noalias = cosrow, noalias = sinrow)]
def rope_scaled_neox_tab_part(var v : float?; head_size, rot, n : int64; cosrow : float const?; sinrow : float const?) {
    unsafe {
        let half = rot / 2l
        for (h in range64(n / head_size)) {
            let base = h * head_size
            for (j in range64(half)) {
                let fcr = cosrow[j]
                let fci = sinrow[j]
                let v0 = v[base + j]
                let v1 = v[base + j + half]
                v[base + j] = v0 * fcr - v1 * fci
                v[base + j + half] = v0 * fci + v1 * fcr
            }
        }
    }
}

//! YaRN's per-pair rope divisors over `rot` rotated dims: a pair under the NTK-by-parts band rotates at full
//! frequency, a pair above it interpolates by `factor`, the band ramps between (pair j against the band's dims,
//! as llama.cpp's rope_yarn_ramp reads i0/2); the 1 + 0.1 ln(factor) magnitude is the caller's
[arch(at = "../ARCHITECTURE_ENGINE_MECHANISMS.md#rope-scaling-bake")]
def yarn_rope_freqs(rot : int64; theta, factor, beta_fast, beta_slow : float; orig_ctx : int64) : array<float> {
    let fscale = 1.0 / factor
    let denom = 2.0 * log(theta)
    let lo = max(0.0, floor(float(rot) * log(float(orig_ctx) / (beta_fast * 2.0 * PI)) / denom))
    let hi = min(float(rot - 1l), ceil(float(rot) * log(float(orig_ctx) / (beta_slow * 2.0 * PI)) / denom))
    return <- [for (j in range64(rot / 2l)); 1.0 / (fscale + (1.0 - clamp((float(j) - lo) / max(0.001, hi - lo), 0.0, 1.0)) * (1.0 - fscale))]
}

//! Dispatch RoPE by the model's convention: NEOX (Qwen2/Phi3/Gemma2) or default NORM (Llama).
//! mscale is the YaRN/LongRoPE magnitude factor; both paths apply it (mistral3 = NORM + YaRN).
def rope_apply(var vec : float?; pos, head_size, n : int64; theta, fscale : float; has_ff : bool; ff : float const?; neox : bool; mscale : float = 1.0) {
    if (neox) {
        rope_scaled_neox(vec, pos, head_size, n, theta, fscale, has_ff, ff, mscale)
    } else {
        rope_scaled(vec, pos, head_size, n, theta, fscale, has_ff, ff, mscale)
    }
}
//! `use_ff = false` drops the freq-factors for this call even when they're loaded — p-RoPE arches
//! (gemma4) apply them to global layers only.
def rope_apply(var vec : array<float> | #; pos, head_size, n : int64; theta, fscale : float; freq_factors : array<float> | #; neox : bool; mscale : float = 1.0; use_ff : bool = true) {
    let has_ff = use_ff && !empty(freq_factors)
    unsafe {
        let ff = has_ff ? addr<float const?>(freq_factors[0]) : null
        rope_apply(addr<float?>(vec[0]), pos, head_size, n, theta, fscale, has_ff, ff, neox, mscale)
    }
}

// Function values do not survive the -exe bake's global serialization (the
// dasllama_config restore names the defect) — every @@-defaulted seam in this
// module boot-restores here; a real registrar wins via the null guards.
[init]
def private restore_math_fn_defaults { // nolint:STYLE037,STYLE038 — flat seam list, one guard per global
    if (g_repack_q8q8 == null) {
        g_repack_q8q8 = @@repack_q8q8_identity
    }
    if (g_repack_mx4 == null) {
        g_repack_mx4 = @@repack_mx4_identity
    }
    if (g_mm_q8q8 == null) {
        g_mm_q8q8 = @@q8q8_unset_kernel
    }
    if (g_mm_q8q8_batch == null) {
        g_mm_q8q8_batch = @@q8q8_unset_batch
    }
    if (g_mm_q8q8_group3 == null) {
        g_mm_q8q8_group3 = @@q8q8_unset_group3
    }
    if (g_mm_mx4q8 == null) {
        g_mm_mx4q8 = @@mx4q8_unset_kernel
    }
    if (g_mm_mx4q8_batch == null) {
        g_mm_mx4q8_batch = @@mx4q8_unset_batch
    }
    if (g_mm_mx4q8_batch_groupn == null) {
        g_mm_mx4q8_batch_groupn = @@mx4q8_unset_batch_groupn
    }
    if (g_mm_q8q8_groupn == null) {
        g_mm_q8q8_groupn = @@q8q8_unset_groupn
    }
    if (g_mm_mx4q8_groupn == null) {
        g_mm_mx4q8_groupn = @@mx4q8_unset_groupn
    }
    for (i in range(KQ_FMT_COUNT)) {
        if (g_b32[i].repack == null) {
            g_b32[i].repack = @@repack_b32_identity
        }
        if (g_bake_b32_repack[i] == null) {
            g_bake_b32_repack[i] = @@repack_b32_identity
        }
    }
    if (g_mm_q8q8_rows == null) {
        g_mm_q8q8_rows = @@q8q8_unset_rows
    }
    if (g_mm_mx4q8_rows == null) {
        g_mm_mx4q8_rows = @@mx4q8_unset_rows
    }
    if (g_mm_q8q8_s16 == null) {
        g_mm_q8q8_s16 = @@q8q8_unset_kernel_s16
    }
    if (g_mm_q8q8_batch_s16 == null) {
        g_mm_q8q8_batch_s16 = @@q8q8_unset_batch_s16
    }
    if (g_mm_q8q8_group3_s16 == null) {
        g_mm_q8q8_group3_s16 = @@q8q8_unset_group3_s16
    }
    if (g_mm_q8q8_groupn_s16 == null) {
        g_mm_q8q8_groupn_s16 = @@q8q8_unset_groupn_s16
    }
    if (g_mm_q8q8_rows_s16 == null) {
        g_mm_q8q8_rows_s16 = @@q8q8_unset_rows_s16
    }
    if (g_mm_kq == null) {
        g_mm_kq = @@kq_unset_kernel
    }
    if (g_kq_rows_k4 == null) {
        g_kq_rows_k4 = @@kq_unset_rows
    }
    if (g_kq_rows_k5 == null) {
        g_kq_rows_k5 = @@kq_unset_rows
    }
    if (g_kq_rows_k6 == null) {
        g_kq_rows_k6 = @@kq_unset_rows
    }
    if (g_kq_rows_q40 == null) {
        g_kq_rows_q40 = @@kq_unset_rows
    }
    if (g_kq_rows_iq4xs == null) {
        g_kq_rows_iq4xs = @@kq_unset_rows
    }
    if (g_kq_rows_k3 == null) {
        g_kq_rows_k3 = @@kq_unset_rows
    }
    if (g_kq_rows_iq3s == null) {
        g_kq_rows_iq3s = @@kq_unset_rows
    }
    if (g_kq_rows_iq3xxs == null) {
        g_kq_rows_iq3xxs = @@kq_unset_rows
    }
    if (g_kq_rows_iq4nl == null) {
        g_kq_rows_iq4nl = @@kq_unset_rows
    }
    if (g_kq_rows_k2 == null) {
        g_kq_rows_k2 = @@kq_unset_rows
    }
    if (g_kq_rows_iq2s == null) {
        g_kq_rows_iq2s = @@kq_unset_rows
    }
    if (g_kq_rows_iq2xs == null) {
        g_kq_rows_iq2xs = @@kq_unset_rows
    }
    if (g_kq_rows_iq3s4 == null) {
        g_kq_rows_iq3s4 = @@kq_unset_rows
    }
    if (g_kq_rows_nv4 == null) {
        g_kq_rows_nv4 = @@kq_unset_rows
    }
    if (g_kq_rows_tq2 == null) {
        g_kq_rows_tq2 = @@kq_unset_rows
    }
    if (g_kq_rows_tq1 == null) {
        g_kq_rows_tq1 = @@kq_unset_rows
    }
    if (g_kq_rows_iq2xxs == null) {
        g_kq_rows_iq2xxs = @@kq_unset_rows
    }
    if (g_kq_rows_iq1s == null) {
        g_kq_rows_iq1s = @@kq_unset_rows
    }
    if (g_kq_rows_iq1m == null) {
        g_kq_rows_iq1m = @@kq_unset_rows
    }
    if (g_mm_kq_batch == null) {
        g_mm_kq_batch = @@kq_unset_batch
    }
    if (g_mm_kq_groupn == null) {
        g_mm_kq_groupn = @@kq_unset_groupn
    }
    if (g_mm_kq_batch_groupn == null) {
        g_mm_kq_batch_groupn = @@kq_unset_batch_groupn
    }
    if (g_bake_q8q8_repack == null) {
        g_bake_q8q8_repack = @@repack_q8q8_identity
    }
    if (g_bake_mx4_repack == null) {
        g_bake_mx4_repack = @@repack_mx4_identity
    }
    if (g_bake_kq_repack == null) {
        g_bake_kq_repack = @@repack_kq_identity
    }
    if (g_repack_kq == null) {
        g_repack_kq = @@repack_kq_identity
    }
    if (g_active_kq_layout == null) {
        g_active_kq_layout = @@kq_layout_grp4_fmt
    }
}
