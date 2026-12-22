options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_common shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require dasllama/dasllama_lever
require daslib/fio
require dasllama/dasllama_version public  // DASLLAMA_RELEASE — re-exported so the facade chain carries the module's release counter
require dasllama/dasllama_env  // the g_env_* knob globals ([EnvConfig] declarations; ENVIRONMENT.md is generated from them)
require dasllama/dasllama_config  // DlimConfiguration — this module registers the cpu/metal sources
require dasllama/dasllama_kqformat public   // KqFmt + kq_sb + the stride truth — re-exported so every requirer keeps seeing the enum
require dasllama/dasllama_rope       // the RoPE angle/table generation (Model-facing wrappers below pass config params in)
require dasllama/dasllama_gpu_tier   // the device-cooperation seam (hooks the loader/dispatch arms call)
require daslib/array_boost   // temp_array
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gemm_schema   // Q8_BLOCK_ELEMS / Q8_BLOCK_BYTES: the Q8_0 blob rows' block strides
require dasllama/dasllama_gpu_knee   // the Vulkan short window's knee the runtime section applies
require daslib/jobque_profile  // JOBQUE_PROFILING_ENABLED — the compile-time gate on prof_ticks/prof_add
require dasllama/dasllama_kv_codec public  // the KV-cache codec families — kv_store_row/kv_load_row/kv_dot/kv_axpy dispatch into them
require dasllama/dasllama_convert   // cvt_f32_to_f16/cvt_f16_to_f32 — the f16 rows (wscale plane + the f16 KV codec)
require dasllama/dasllama_math_default  // registers the portable Q8·Q8 backend at [init] (the fallback everywhere)
require dasllama/dasllama_math_aarch64_neon  // registers the arm64 SDOT Q8·Q8 backend at [init] under arm64 + JIT alone; compiles everywhere (daslib/aarch64_neon carries scalar fallbacks)
require dasllama/dasllama_math_gen  // [init]-only: registers "arm64-gen" / "x64-gen" (the generated GEMM family) under the JIT alone; compiles everywhere - its reference bodies are the portable tier's kq kernels
require daslib/tune public  // the tune annotations + the auto-policy pass; PUBLIC so the pass and tune_status reach every app that requires this module
require ?das_metal dasllama/dasllama_metal_gemm  // [init]-only: registers the Metal home's device witness. STRICT guard: the C++ das_metal module exists on Apple builds only, so non-Apple lanes never compile the Metal driver
require ?das_accelerate dasllama/dasllama_math_accelerate  // [init]-only: arms the "+AMX" float-batch override when DASLLAMA_ACCEL=1. Same Apple-only guard shape as the metal driver
require dasllama/dasllama_gguf
require dasllama/dasllama_tokenizer  // Model owns its tokenizer; load_model populates it
require dasllama/dasllama_par  // maybe_parallel_for (+ get_total_hw_jobs): thread the prefill attention over heads
require dasllama/dasllama_tune  // [tuned]
require daslib/json_boost  // read_json / read_json_field for the box profile's "runtime" section
require math
require daslib/random  // int4 RNG state + random_float for token sampling
require daslib/math_bits
require daslib/strings_boost  // join() for the arch-registry diagnostic
require daslib/enum_trait   // the plane table walks the KqFmt enum
require daslib/apply  // the Model finalizer + the image save/load walk both iterate Model fields

// dasLLAMA inference engine. A model is split into two regions by role: a small fp32 aux blob
// (the embedding table + the norm weights, which forward always reads as fp32) and the big 2D
// weight matrices (attn q/k/v/o, ffn gate/down/up, untied classifier). Only the big weights are
// quantized, and only ONE representation is held — so a Q8 model never materializes the fp32
// weights ("load as stored"). All big-weight arrays are reserve()'d to exact size — no pow2
// slack, and a reserved resize never trips max_unreserved_size.

//! Which weight representation forward routes its 2D matmuls through. fp32 is the default;
//! q8 selects the fast integer rails (K-quant / mxfp4 / Q4_0 files keep their native planes).
enum QuantMode {
    fp32
    q8
}

//! FFN gate activation: silu = SwiGLU (Llama family), gelu = GeGLU (Gemma), swiglu_oai = the
//! clamped SwiGLU with +1 on the up branch (gpt-oss).
enum FfnAct {
    silu
    gelu
    swiglu_oai
}

//! MoE router probability function: softmax over all experts (Qwen-MoE), per-expert sigmoid
//! (the DeepSeek/GLM shape), or softmax over just the selected top-k weights AFTER selection on
//! raw logits (gpt-oss / bailingmoe2). GGUF `{arch}.expert_gating_func` overrides the arch default.
enum MoeGate {
    softmax
    sigmoid
    softmax_weight
}

//! Prefill attention algorithm (A/B selectable). `classic` streams the full causal K/V range per
//! query, O(npos²), the decode FMA order - the bit-exact reference the tests pin. `flash` (default)
//! tiles with online softmax — NOT bit-identical.
enum AttnPrefillMode {
    classic
    flash
}

//! Deltanet prefill algorithm (qwen35 hybrid). `recurrent` runs the per-token delta rule — the
//! bit-exact reference the parity fixtures pin. `chunked` (default) is the 64-token blocked form -
//! the fast rail; NOT bit-identical (chunk-parallel FP reassociation), tolerance-validated.
enum DnPrefillMode {
    recurrent
    chunked
}

//! GGUF `{arch}.pooling_type` values an embedding file names (0 = none and 4 = rank read as mean here)
let POOLING_NONE = 0l
let POOLING_MEAN = 1l
let POOLING_CLS = 2l
let POOLING_LAST = 3l

//! Model hyperparameters (the 7-int checkpoint header plus derived sizes).

struct Config {
    dim : int64
    hidden_dim : int64          // dense FFN width; the MAX across layers when it varies per layer (scratch sizing)
    n_layers : int64
    n_heads : int64
    n_kv_heads : int64
    vocab_size : int64
    seq_len : int64
    head_size : int64       // dim / n_heads
    kv_dim : int64          // (dim * n_kv_heads) / n_heads
    shared_weights : bool   // classifier aliases the token-embedding table
    rope_freq_base : float  // RoPE θ (set by the loader); Llama-2/TinyLlama 10000, Llama-3 500000
    // per-architecture capability flags — defaults encode the Llama family; the loader overrides per arch
    attn_qkv_bias : bool = false       // Qwen2: additive bias on the Q/K/V projections
    rope_neox : bool = false           // NEOX rope (pairs offset by head_size/2): Qwen2 / Phi3 / Gemma2
    rope_mscale : float = 1.0          // LongRoPE magnitude factor on cos/sin (Phi3 attn_factor)
    fused_qkv : bool = false           // Phi3: attn_qkv + ffn_up (gate_up) stored fused, split at load
    ffn_act : FfnAct = FfnAct.silu     // SwiGLU (silu) vs GeGLU (gelu, Gemma2)
    embed_scale : float = 1.0          // token-embedding multiplier (Gemma2: sqrt(dim))
    norm_eps : float = 1.0e-5          // RMSNorm epsilon (Gemma2: 1e-6)
    attn_logit_softcap : float = 0.0   // attention-score soft cap, 0 = off (Gemma2: 50)
    final_logit_softcap : float = 0.0  // output-logit soft cap, 0 = off (Gemma2: 30)
    sliding_window : int64 = 0         // sliding-window attention span, 0 = off (Gemma2: 4096, alt layers)
    swa_pattern : int64 = 2            // every swa_pattern-th layer is global, the rest sliding (Gemma2: 2, Gemma3: 6)
    rope_freq_scale : float = 1.0      // linear RoPE position scale, angle = pos*scale*freq (Gemma3-4B: 1/8)
    rope_freq_base_swa : float = 0.0   // sliding layers' θ; 0 = same as rope_freq_base (Gemma3: 10000)
    rope_freq_scale_swa : float = 1.0  // sliding layers' position scale (Gemma3: 1.0 — unscaled)
    pre_post_norm : bool = false       // Gemma2: extra post-attention / post-FFN norms
    qk_norm : bool = false             // Qwen3: per-head RMSNorm on Q/K before RoPE
    embed_scale_sqrt_dim : bool = false // Gemma: scale token embeddings by sqrt(dim) — resolved by the loader (dim unknown at configure time)
    // Gemma-4 (heterogeneous per-layer attention geometry — sliding vs global layers differ in
    // head size AND kv-head count, so head_size/kv_dim above describe the GLOBAL class and the
    // layer_* accessors below pick per layer)
    swa_mask : uint64 = 0ul            // explicit per-layer sliding mask (bit l = layer l slides); 0 = derive from swa_pattern
    head_size_swa : int64 = 0          // sliding layers' head size; 0 = same as head_size (gemma4-12B: 256 vs 512)
    n_kv_heads_swa : int64 = 0         // sliding layers' KV-head count; 0 = same as n_kv_heads (gemma4-12B: 8 vs 1)
    attn_scale : float = 0.0           // attention-score scale; 0 = the default 1/sqrt(head_size) (gemma4: 1.0 — QK-norm replaces it)
    v_norm : bool = false              // weightless per-head RMSNorm on V after projection (gemma4)
    rope_ff_global_only : bool = false // rope_freqs factors apply only to GLOBAL layers (gemma4 p-RoPE)
    layer_out_scale : bool = false     // per-layer scalar on the layer output (gemma4 layer_output_scale; loader-detected)
    v_from_k_mask : uint64 = 0ul       // bit l: layer l has no attn_v tensor — V reuses the pre-norm K projection (gemma4 global layers)
    // gemma-4 E-series (E2B/E4B): per-layer embeddings (PLE) + cross-layer KV sharing (both loader-detected)
    n_embd_per_layer : int64 = 0       // PLE input dim (E2B/E4B: 256); 0 = no PLE
    n_layer_kv_from_start : int64 = 0  // first N layers own their KV; later layers reuse a source layer's KV (0 = all own)
    // MoE FFN (qwen2moe shape: routed top-k + shared expert). `moe` is the arch opt-in that lets the
    // loader read the {arch}.expert_* keys; the geometry comes from metadata, 0 = dense FFN
    moe : bool = false                 // arch opt-in: this arch's FFN is router + experts
    n_expert : int64 = 0               // routed expert count (qwen2moe A2.7B: 60)
    n_expert_used : int64 = 0          // experts routed per token, the top-k (qwen2moe: 4)
    n_ff_exp : int64 = 0               // per-expert FFN width (qwen2moe: 1408)
    n_ff_shexp : int64 = 0             // shared-expert FFN width; 0 = no shared expert (qwen2moe: 5632)
    moe_gate : MoeGate = MoeGate.softmax  // router probability function
    norm_topk_prob : bool = false      // renormalize the selected top-k weights to sum 1 ({arch}.expert_weights_norm)
    expert_weights_scale : float = 0.0 // scale on the routed weights; 0/1 = off (DeepSeek {arch}.expert_weights_scale)
    // glm4moe (DeepSeek-V3 lineage): dense lead + selection bias + ungated shared expert
    n_layer_dense_lead : int64 = 0     // leading DENSE FFN layers before MoE starts ({arch}.leading_dense_block_count; glm4moe-Air: 1)
    moe_exp_probs : bool = false       // exp_probs_b per-expert SELECTION bias — biased top-k pick, unbiased mixing (loader-detected)
    moe_shexp_gated : bool = true      // shared expert scaled by σ(gate_vec·x) (qwen2moe); glm4moe's shexp is UNGATED (loader-detected)
    // gemma4 MoE (a dense/routed hybrid): the arch is MoE only when the file ships experts (12B/31B
    // dense, 26B-A4B MoE) and its shape differs from qwen2moe — a parallel DENSE shared expert,
    // fused gate_up stacks, three extra sandwich norms, a custom-normalized router.
    moe_optional : bool = false        // arch MAY be MoE — read expert keys only if the file carries them (gemma4)
    moe_dense_shexp : bool = false     // shared expert is a DENSE parallel FFN + gemma4 sandwich norms + custom router
    // gpt-oss (all loader-detected from tensor presence, except the norm-name flag which the arch sets)
    attn_sinks : bool = false          // per-head sink logit joins the attention softmax denominator
    attn_out_bias : bool = false       // additive bias on the attention output projection
    moe_router_bias : bool = false     // ffn_gate_inp.bias on the router logits
    moe_exps_bias : bool = false       // per-expert ffn_{gate,up,down}_exps.bias
    post_attn_is_ffn_norm : bool = false // the pre-FFN norm tensor is named post_attention_norm (NOT Gemma2's extra post-norm)
    // qwen35 hybrid (Qwen 3.5/3.6): Gated-DeltaNet recurrent layers between gated-attention layers.
    // The three bools are arch opt-ins (configure); the rest is loader-filled from {arch}.ssm.* keys.
    hybrid_deltanet : bool = false     // arch opt-in: read the ssm keys + the recurrent-layer mask
    partial_rope : bool = false        // arch opt-in: rope.dimension_count < head_size rotates rope_dim dims
    q_gated : bool = false             // attn_q is 2x-wide — per head [q | gate]; out ⊙ σ(gate) before wo
    recr_mask : uint64 = 0ul           // bit l: layer l is recurrent (deltanet) — no KV, no attn tensors
    rope_dim : int64 = 0               // partial rotary width (qwen35: 64 of 256); 0 = rope the full head
    // qwen3vl IMROPE: half-dim sections (t,h,w,e) from {arch}.rope.dimension_sections; a sum > 0
    // marks the mrope arch. Text rows carry equal positions in every section, which collapses to
    // plain NEOX — only image-span rows build their tables through build_rope_tabs_imrope.
    rope_sections : int4 = int4(0)
    // IMROPE interleaves the section walk (t,h,w repeating); plain MROPE reads the sections as
    // contiguous ranges — each arch's configure sets which, and the flag picks the builder
    mrope_interleaved : bool = false
    // qwen3vl deepstack: image-quantum embd rows arrive (1+n)·dim wide; slice l+1 adds to the
    // hidden state after layer l < n (text rows carry zero slices, so text serving is untouched)
    n_deepstack : int64 = 0
    ssm_d_conv : int64 = 0             // deltanet conv kernel width (4)
    ssm_d_state : int64 = 0            // deltanet q/k/v head dim (128)
    ssm_n_group : int64 = 0            // deltanet k-head count (16)
    ssm_dt_rank : int64 = 0            // deltanet v-head count (0.8B: 16, 35B: 32)
    ssm_d_inner : int64 = 0            // deltanet value width = ssm_dt_rank * ssm_d_state
    // MTP/NextN (qwen35 family -MTP files): block_count includes the appended draft block(s).
    // n_layers stays the TRUNK count everywhere; the MTP block lives at layer index n_layers.
    n_layer_nextn : int64 = 0          // 0 = no MTP block; 1 = single NextN head (only value supported)
    nextn_h_pre_norm : bool = false    //! the NextN head norms the trunk's hidden as it stands BEFORE the final norm (`{arch}.nextn_hidden_pre_norm`); off: after it
    pooling : int64 = POOLING_MEAN     //! how `embed` reads the hidden rows: the file's `{arch}.pooling_type` (GGUF: 1 mean, 2 cls, 3 last), mean where the file carries none
    // qwen4exp (Qwen3.8-Flash-Next): the residual is hc_count parallel streams, mixed into every block's input and
    // scattered back after it (hyper-connections); the mixers carry the norms (no attn_norm / ffn_norm / output_norm
    // tensors). The bools are arch opt-ins (configure); the geometry is loader-filled from {arch}.hyper_connection.*
    hyper_conn : bool = false
    hc_count : int64 = 0               // parallel residual streams (4)
    hc_low_rank : int64 = 0            // the mixer's bottleneck width (320)
    dn_z_sigmoid : bool = false        // deltanet out-gate σ(z) (qwen4exp) instead of silu(z) (qwen35)
    // qwen4exp PLE: an n-gram HASH table (not gemma-4's per-token-id table): loader-detected from
    // {arch}.ple.layers; the hash constants (multipliers, head offsets, head vocab sizes) are Model arrays
    ple_ngram : bool = false           // arch opt-in: read the ple.* keys when the file carries them
    ple_layer : int64 = -1             // the ONE layer whose block the n-gram side input precedes (-1 = none)
    ple_ngram_size : int64 = 0         // n of the widest n-gram (3: bigram + trigram heads)
    ple_heads_per_ngram : int64 = 0    // rows gathered per n-gram order (8)
    ple_head_dim : int64 = 0           // row width of the hash table (160) - NOT n_embd_per_layer (gemma-4's rail)
    ple_conv_kernel : int64 = 0        // the depthwise causal conv's taps (4), dilated by ple_ngram_size
    ple_eos_token : int64 = 0          // resets the n-gram window (a missing predecessor reads as this)
    ple_image_token : int64 = 0        // stands in for an embedding-fed row (0 = the EOS id)
    // qwen4exp QSA (query-sparse attention) indexer geometry; a compress ratio per layer is a Model array
    indexer_n_head : int64 = 0         // indexer query heads (4)
    indexer_head_size : int64 = 0      // indexer key width (128)
    indexer_top_k : int64 = 0          // the attended-token budget (2048); dense attention below it
    indexer_ratio : int64 = 0          // the keys one indexer block stands for (4): {arch}.attention.compress_ratios' one value; 0 = attention stays dense
    kv_trained_nvfp4 : bool = false
}

// Swappable block kernels — one per (attention|ffn) x (decode|prefill). Decode is the fused
// single-token path (forward); prefill is the batched path (forward_prefill). Declared before
// Model (which holds an ArchBlocks by value) so the AOT C++ emitter sees the complete type first.
typedef AttnDecodeFn  = function<(t : Model; var s : Session; l : int64; pos : int64) : void>
typedef FfnDecodeFn   = function<(t : Model; var s : Session; l : int64) : void>
typedef AttnPrefillFn = function<(t : Model; var s : Session; l : int64; npos : int64; start_pos : int64) : void>
typedef FfnPrefillFn  = function<(t : Model; var s : Session; l : int64; npos : int64) : void>
//! One layer of the CPU batched decode step over B sessions: the arch's own form where the std
//! batched attention (`attention_batch_decode`) does not fit its graph - null keeps the std form.
typedef AttnBatchFn   = function<(t : Model; var ws : BatchWorkspace; var sessions : array<Session?>; l : int64; nrows : int64) : void>
//! The arch's residual-shape seams around the layer loop (ArchBlocks.pre_stack_* / final_norm): the pre-stack step sees the
//! embedded row(s) and the token ids; final_norm writes the classifier's input row into xb from residual row `row` (decode: x; prefill: x_b)
typedef PreStackDecodeFn  = function<(t : Model; var s : Session; token : int64; pos : int64) : void>
typedef PreStackPrefillFn = function<(t : Model; var s : Session; tokens : array<int64>; npos : int64; start_pos : int64) : void>
typedef FinalNormFn       = function<(t : Model; var s : Session; row : int64; batched : bool) : void>

//! A whole-prefill override: claims the ENTIRE per-layer stack of one prefill. On true the KV
//! cache is filled for every position; x_b holds the final residual stream at row npos-1 always,
//! every row only under `Session.keep_hidden` (the Metal lastrow tail narrows). false = declined.
typedef PrefillOverrideFn = function<(t : Model; var s : Session; npos : int64; start_pos : int64) : bool>
typedef PrefillWindowCapFn = function<(t : Model) : int64>

//! One segment of a prefill over several sessions: `npos` rows of `s` from its position `start_pos`; `toki` is its chunk's
//! index in the caller's token arrays (a one-token chunk never rides the window, so the index and the segment count part).
struct PrefillSeg {
    s : Session?
    start_pos : int64
    npos : int64
    toki : int64
}

//! A whole-prefill override over several sessions' chunks as ONE window: on true every segment's KV cache is filled, its
//! x_b holds its last row's residual stream (every row under `Session.keep_hidden`) and, when the override set
//! `prefill_override_logits_done`, its logits stand. false = declined whole; the caller then runs each segment alone.
typedef PrefillSegmentsOverrideFn = function<(t : Model; var segs : array<PrefillSeg>) : bool>

// The prefill-override registry (see PrefillOverrideFn). Name-keyed like the kernel backends;
// nothing activates by default — an empty active name keeps the CPU layer loop.
var private g_prefill_overrides : table<string; PrefillOverrideFn>
var private g_prefill_window_caps : table<string; PrefillWindowCapFn>
var private g_prefill_seg_overrides : table<string; PrefillSegmentsOverrideFn>
var private g_prefill_override : PrefillOverrideFn
var private g_prefill_seg_override : PrefillSegmentsOverrideFn   //! the active override's segments form, picked at select so the step pays no table read
var private g_prefill_override_name = ""
var private g_prefill_split_span : table<string; bool>
var private g_prefill_mrope_tables : table<string; bool>
var private g_prefill_ds_adds : table<string; bool>

def register_prefill_override(name : string; fn : PrefillOverrideFn) {
    g_prefill_overrides[name] = fn
}

//! Registered beside the override under the same name: the window over several sessions' chunks. An override without one
//! prefills segments one at a time.
def register_prefill_segments_override(name : string; fn : PrefillSegmentsOverrideFn) {
    g_prefill_seg_overrides[name] = fn
}

//! Whether the active override takes several sessions' chunks as one window.
def active_prefill_serves_segments : bool => key_exists(g_prefill_seg_overrides, g_prefill_override_name)

//! Whether the active override's segments form serves every one of `segs` - the window the one-session call would decline
//! for a session roping from per-row tables or adding deepstack slices declines as a segment too
def segs_served_by_override(segs : array<PrefillSeg>) : bool {
    return false if (!active_prefill_serves_segments())
    for (sg in segs) {
        return false if ((!empty(sg.s.mrope_pos) && !active_prefill_serves_mrope()) || (sg.s.ds_active && !active_prefill_serves_ds()))
    }
    return true
}

//! Registered beside the override: `true` = this override cannot serve a fused mid-turn span
//! (a per-query non-causal mask), so `eval_embd_span_` keeps the three-eval splice while it
//! is active. Unregistered overrides — and the CPU layer loop — serve the fused mask.
def register_prefill_override_split_span(name : string) {
    g_prefill_split_span[name] = true
}

def active_prefill_splits_span : bool => g_prefill_split_span?[g_prefill_override_name] ?? false

//! Registered beside the override: `true` = this override ropes from the session's per-row
//! cos/sin tables, so an mrope quantum's grid map reaches it through `prefill_rope_tables`.
//! Unregistered overrides decline mrope quanta — scalar-position angles rope grid rows wrong.
def register_prefill_override_mrope_tables(name : string) {
    g_prefill_mrope_tables[name] = true
}

def active_prefill_serves_mrope : bool => g_prefill_mrope_tables?[g_prefill_override_name] ?? false

//! Registered beside the override: `true` = this override performs the deepstack per-layer
//! slice adds (Session.ds_embd). Unregistered overrides decline ds quanta to the CPU loop.
def register_prefill_override_ds_adds(name : string) {
    g_prefill_ds_adds[name] = true
}

def active_prefill_serves_ds : bool => g_prefill_ds_adds?[g_prefill_override_name] ?? false

//! Registered beside the override: the most rows one of its windows that stores K/V takes on model `t`, 0 for no bound -
//! a longer prefill goes in consecutive calls of that many rows
def register_prefill_window_cap(name : string; fn : PrefillWindowCapFn) {
    g_prefill_window_caps[name] = fn
}

//! the active override's window cap on `t` (`register_prefill_window_cap`), 0 where it bounds none
def prefill_window_cap(t : Model) : int64 {
    return 0l if (!key_exists(g_prefill_window_caps, g_prefill_override_name))
    return invoke(g_prefill_window_caps[g_prefill_override_name], t)   // nolint:PERF026 - key_exists above: the index cannot insert
}

//! Activate a registered whole-prefill override by name ("" deactivates). false = unknown name.
def select_prefill_override(name : string) : bool {
    if (empty(name)) {
        g_prefill_override_name = ""
        return true
    }
    if (!key_exists(g_prefill_overrides, name)) {
        to_log(LOG_ERROR, "dasLLAMA: unknown prefill override `{name}`\n")
        return false
    }
    g_prefill_override = g_prefill_overrides[name]
    g_prefill_seg_override = g_prefill_seg_overrides?[name] ?? PrefillSegmentsOverrideFn()   //! an override with no segments form leaves none cached
    g_prefill_override_name = name
    return true
}

def active_prefill_override : string => g_prefill_override_name

//! Drops the prefill override `name` and every seat registered under its name - the segments form, the split-span, mrope
//! and deepstack capabilities, the token-table gather gate - deselecting it first where it is the active one
def unregister_prefill_override(name : string) {
    if (g_prefill_override_name == name) {
        select_prefill_override("")
    }
    g_prefill_overrides |> erase(name)
    g_prefill_seg_overrides |> erase(name)
    g_prefill_split_span |> erase(name)
    g_prefill_mrope_tables |> erase(name)
    g_prefill_ds_adds |> erase(name)
    g_embed_dev_prefill_gates |> erase(name)
}

//! The GPU-PLE pre-step gates, one list per direction: every driver that builds the E-series PLE side input on device
//! registers its prefill gate and its decode gate (a build carries both GPU homes, each gate answering for its own armed
//! driver); the first gate that takes a call has the hub skip the CPU pre-step for that call only.
typedef PleGpuGateFn = function<(t : Model; s : Session; npos : int64; start_pos : int64) : bool>
var private g_ple_gpu_gates : array<PleGpuGateFn>
var private g_ple_gpu_decode_gates : array<PleGpuGateFn>

def register_ple_gpu_gate(fn : PleGpuGateFn) {
    g_ple_gpu_gates |> push(fn)
}

def register_ple_gpu_decode_gate(fn : PleGpuGateFn) {
    g_ple_gpu_decode_gates |> push(fn)
}

//! a gate of `gates` takes the call
def private ple_gate_taken(gates : array<PleGpuGateFn>; t : Model; s : Session; npos, pos : int64) : bool {
    for (g in gates) {
        return true if (invoke(g, t, s, npos, pos))
    }
    return false
}

//! the decode gates' answer for a step's rows: true when the armed driver gathers and projects the side input itself
def ple_gpu_decode_gate(t : Model; s : Session; npos, pos : int64) : bool => ple_gate_taken(g_ple_gpu_decode_gates, t, s, npos, pos)

typedef EmbedGpuGateFn = function<(t : Model; s : Session; npos : int64; start_pos : int64) : bool>
var private g_embed_gpu_gate : EmbedGpuGateFn
var private g_embed_gpu_gate_set = false

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def register_embed_gpu_gate(fn : EmbedGpuGateFn) {
    g_embed_gpu_gate = fn
    g_embed_gpu_gate_set = true
}

//! the gate as a fixture finds it, put back by `register_embed_gpu_gate` or, where none was installed, `unregister_embed_gpu_gate`
def embed_gpu_gate_installed() : bool => g_embed_gpu_gate_set

def embed_gpu_gate() : EmbedGpuGateFn => g_embed_gpu_gate

def unregister_embed_gpu_gate() {
    g_embed_gpu_gate_set = false
}

var private g_embed_dev_prefill_gates : table<string; EmbedGpuGateFn>
var private g_embed_dev_decode_gates : table<string; EmbedGpuGateFn>

//! An override's own token-table gather gates, keyed by its registered name: while that override is the active prefill
//! (decode) override, its gate answers whether its window (step) gathers the rows off the token ids itself - the host
//! leaves the rows unembedded and backfills them only where the override then declines.
[arch(at="../ARCHITECTURE_GPU_ASYMMETRIES.md#gpu-asymmetries")]
def register_embed_dev_gates(name : string; prefill, decode : EmbedGpuGateFn) {
    g_embed_dev_prefill_gates[name] = prefill
    g_embed_dev_decode_gates[name] = decode
}

//! whether the override `name` holds its own prefill gather gate (`register_embed_dev_gates`). Non-private: the knob
//! getters' tests read it
def has_embed_dev_prefill_gate(name : string) : bool => key_exists(g_embed_dev_prefill_gates, name)

var private g_embed_dev_batch_gates : table<string; EmbedGpuGateFn>
var private g_embed_batch_pre_stack : table<string; bool>   //! the batch overrides whose gate answers for a model with a pre-stack step

//! The batch-decode override `name`'s gather gate: while it is the armed batch override, the gate answers whether its batched
//! step gathers every row off the row's token id itself - the hub then embeds no row, and embeds them all where the step declines
[arch(at="../ARCHITECTURE_GPU_ASYMMETRIES.md#gpu-asymmetries")]
def register_embed_batch_gate(name : string; gate : EmbedGpuGateFn; pre_stack : bool = false) {
    g_embed_dev_batch_gates[name] = gate
    g_embed_batch_pre_stack[name] = pre_stack
}

//! a batched step's rows gather on the device: the armed batch override's gate, which a model with a pre-stack step asks only of an override registered `pre_stack`
def embed_batch_on_device(t : Model; s : Session; nrows, pos : int64) : bool {
    return false if (t.blocks.pre_stack_decode != null && !(g_embed_batch_pre_stack?[g_batch_decode_override_name] ?? false))
    let own = g_embed_dev_batch_gates?[g_batch_decode_override_name] ?? default<EmbedGpuGateFn>
    return own != default<EmbedGpuGateFn> && invoke(own, t, s, nrows, pos)
}

//! the prefill rows gather on the device: the active override's own gate where it registered one, else the installed seat's
def private embed_prefill_on_device(t : Model; s : Session; npos, start_pos : int64) : bool {
    let own = g_embed_dev_prefill_gates?[g_prefill_override_name] ?? default<EmbedGpuGateFn>
    if (own != default<EmbedGpuGateFn>) {
        return invoke(own, t, s, npos, start_pos)
    }
    return g_embed_gpu_gate_set && invoke(g_embed_gpu_gate, t, s, npos, start_pos)
}

//! the decode step's row gathers on the device: the active decode override's gate, on a model whose pre-stack steps read no host row
def private embed_decode_on_device(t : Model; s : Session; pos : int64) : bool {
    if (t.blocks.pre_stack_decode != null || has_ple(t.config)) {
        return false
    }
    let own = g_embed_dev_decode_gates?[g_decode_override_name] ?? default<EmbedGpuGateFn>
    return own != default<EmbedGpuGateFn> && invoke(own, t, s, 1l, pos)
}

// ===== gemma-4 PLE pre-step hooks (registered by dasllama_ple at [init]) =====
// PLE needs Model/Session, so it requires this module back and cannot be required from here — the
// forward path reaches its per-pass pre-step through these hooks, and the umbrella breaks the cycle.
typedef PlePreDecodeFn = function<(t : Model; var s : Session; token : int64) : void>
typedef PlePrePrefillFn = function<(t : Model; var s : Session; tokens : array<int64>; npos : int64) : void>
typedef PlePrePrefillPadFn = function<(t : Model; var s : Session; npos : int64) : void>

var private g_ple_pre_decode : PlePreDecodeFn
var private g_ple_pre_prefill : PlePrePrefillFn
var private g_ple_pre_prefill_pad : PlePrePrefillPadFn

def register_ple_pre_decode(fn : PlePreDecodeFn) {
    g_ple_pre_decode = fn
}
def register_ple_pre_prefill(fn : PlePrePrefillFn) {
    g_ple_pre_prefill = fn
}
def register_ple_pre_prefill_pad(fn : PlePrePrefillPadFn) {
    g_ple_pre_prefill_pad = fn
}

//! the gather half of the pre-step alone: every position's per-layer table row, scaled by sqrt(ple), position-major into `dst` - a device driver finishing the pre-step on its side takes these rows
typedef PleGatherRowsFn = function<(t : Model; tokens : array<int64>; npos : int64; var dst : array<float>) : void>
var private g_ple_gather_rows : PleGatherRowsFn

def register_ple_gather_rows(fn : PleGatherRowsFn) {
    g_ple_gather_rows = fn
}

def ple_gather_rows(t : Model; tokens : array<int64>; npos : int64; var dst : array<float>) {
    if (g_ple_gather_rows == null) ple_rail_missing()
    invoke(g_ple_gather_rows, t, tokens, npos, dst)
}

// Every call site is behind has_ple(config), so an unset rail means this program was built without
// dasllama/dasllama_ple yet loaded a model that needs it — say which require is missing, loudly.
def private ple_rail_missing() {
    panic("dasLLAMA: this model needs the PLE rail - the program must require dasllama/dasllama_ple")
}

//! Public as the late-decline fallback for a driver that claimed the token's pre-step via the gate.
def ple_pre_decode(t : Model; var s : Session; token : int64) {
    if (g_ple_pre_decode == null) ple_rail_missing()
    invoke(g_ple_pre_decode, t, s, token)
}

def ple_pre_prefill(t : Model; var s : Session; tokens : array<int64>; npos : int64) {
    if (g_ple_pre_prefill == null) ple_rail_missing()
    invoke(g_ple_pre_prefill, t, s, tokens, npos)
}

def ple_pre_prefill_pad(t : Model; var s : Session; npos : int64) {
    if (g_ple_pre_prefill_pad == null) ple_rail_missing()
    invoke(g_ple_pre_prefill_pad, t, s, npos)
}

//! The prefill pre-step over rows `tokens[off ..]`: offered to the device driver with the ids stashed, the CPU
//! pre-step on decline. The model_proj GEMM inside the finish is the whole cost, so an eligible driver gets the offer.
def ple_pre_prefill_gated(t : Model; var s : Session; tokens : array<int64>; off, npos, start_pos : int64) {
    s.ple_gpu_tokens |> resize(npos)
    for (p in range64(npos)) {
        s.ple_gpu_tokens[p] = tokens[off + p]
    }
    if (ple_gate_taken(g_ple_gpu_gates, t, s, npos, start_pos)) {
        s.ple_gpu_pending = true
    } else {
        ple_pre_prefill(t, s, s.ple_gpu_tokens, npos)
    }
}

//! The embd-prefill twin of the token path's PLE gate: offer the pre-step to the device driver
//! (pad ids stashed — the media path has no tokens), CPU pad impl on decline. The model_proj
//! GEMM inside the finish is the whole cost, so an eligible driver must get the offer here too.
def ple_pre_prefill_pad_gated(t : Model; var s : Session; npos, start_pos : int64) {
    if (ple_gate_taken(g_ple_gpu_gates, t, s, npos, start_pos)) {
        s.ple_gpu_tokens |> resize(npos)
        for (p in range64(npos)) {
            s.ple_gpu_tokens[p] = 0l
        }
        s.ple_gpu_pending = true
        return
    }
    ple_pre_prefill_pad(t, s, npos)
}

// set by an override that ALSO produced the last position's logits; reset before every invocation
var private g_prefill_logits_done = false

//! A whole-prefill override that computed s.logits for the LAST position itself (final norm +
//! classifier on its device, softcap/suppression semantics preserved or declined) calls this
//! from inside its forward — forward_prefill_body then skips the CPU final-norm/classifier step.
def prefill_override_logits_done {
    g_prefill_logits_done = true
}

var private g_prefill_logits_skipped = false

//! The prefill an override is serving reads no logits from it: its caller passed `skip_logits` (an embedding's pooling, an
//! image quantum's inner slice, a verify's batched classifier) - set before every invocation. Together with
//! `Session.keep_hidden` it names a forward whose reader is the hidden plane alone.
[arch(at="../ARCHITECTURE_GPU_PREFILL.md#prefill-hidden-only")]
def prefill_logits_skipped : bool => g_prefill_logits_skipped

//! The decode twin of PrefillOverrideFn: claims the ENTIRE per-layer stack of one single-token
//! forward. On true the KV row is stored for `pos` and s.x holds the final residual; false =
//! declined. NOTE: forward() also serves 1-token prefill chunks, so `pos` is arbitrary.
typedef DecodeOverrideFn = function<(t : Model; var s : Session; token, pos : int64) : bool>

//! The batched-decode twin, invoked in eval_batch_ after the embed + per-row rope tables: on true
//! every row's KV is stored and ws.scr.x_b holds the final residuals. The CPU tail (final rms,
//! classifier, suppress, n_past++) stays with the caller — the override NEVER touches n_past.

//! Caller-owned scratch for eval_batch, reused across calls (buffers grow to the largest B seen).
//! `scr` wraps a cache-less Session so the batched prefill blocks (mm_b / rms_batch / ffn_prefill)
//! apply unchanged; per call it impersonates the batch's cache geometry (dtypes + byte prefixes).
struct BatchWorkspace {
    scr : Session             // *_b scratch, rope tables, ple scratch — no KV cache / sampler state
    scr_codec_uid : uint64
    @scratch positions : array<int64>  // row i's absolute KV position (sessions[i].n_past at entry)
    @scratch row_tokens : array<int64> //! row i's token id this step: a device override gathers a row's own side input from it
    @scratch rope_positions : array<int64>   // row i's ROPE position (n_past + rope_pos_delta — mrope streams diverge)
    @scratch @exact_size logits_b : array<float>   // B x vocab classifier output, scattered per session after softcap
    // row i's cache base pointers (into sessions[i]; valid per call). @do_not_delete is load-bearing:
    // delete of a plain array<T?> CASCADES to the pointees, which would free the sessions' cache blobs
    @scratch @do_not_delete kbase : array<uint8?>
    @scratch @do_not_delete vbase : array<uint8?>
    @scratch @do_not_delete lrow : array<float?>   // row i's sessions[i].logits base (the threaded scatter)
    @scratch @exact_size runs_b : array<KVRun>     // per-row physical runs, flattened rows × max-runs (flat rows: 1 each)
    @scratch nrun_b : array<int64>     // per-row run count
}

typedef BatchDecodeOverrideFn = function<(t : Model; var ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64) : bool>

// The decode-override registries (see DecodeOverrideFn / BatchDecodeOverrideFn). Name-keyed like
// the prefill registry; nothing activates by default — an empty active name keeps the CPU loops.
var private g_decode_overrides : table<string; DecodeOverrideFn>
var private g_decode_override : DecodeOverrideFn
var private g_decode_override_name = ""
var private g_batch_decode_overrides : table<string; BatchDecodeOverrideFn>
var private g_batch_decode_override : BatchDecodeOverrideFn
var private g_batch_decode_override_name = ""

def register_decode_override(name : string; fn : DecodeOverrideFn) {
    g_decode_overrides[name] = fn
}

//! The MTP seam-row seat (forward_mtp(..., false)'s GPU twin): the head's row pos-1 before a continuation window's trunk body overwrites mtp_h; a declined seam on a model with CPU planes falls to the CPU seam
typedef MtpSeamOverrideFn = function<(t : Model; var s : Session; token, pos : int64) : bool>
var private g_mtp_seam_overrides : table<string; MtpSeamOverrideFn>

//! The MTP draft seat (`forward_mtp`'s GPU twin): the head's row `pos` from (embed(token), s.mtp_h) - the draft's id answered, `s.mtp_h`
//! the head's own hidden at `mtp_h_pos1` 0, `s.logits` the draft's unless `pick_only`; -1 declines (the CPU draft, which a blob-only or planes-trimmed model fails by name); a seat that drafts inside
//! its verify's command answers the committed token and writes the draft into `s.mtp_vbatch[1]` at the join. Consulted under `mtp_seats_own`
typedef MtpDraftOverrideFn = function<(t : Model; var s : Session; token, pos : int64; pick_only : bool) : int64>
var private g_mtp_draft_overrides : table<string; MtpDraftOverrideFn>

def register_mtp_draft_override(name : string; fn : MtpDraftOverrideFn) {
    g_mtp_draft_overrides[name] = fn
}

//! The MTP verify seat, the CPU verify's GPU twin over one stream's `n` rows `toks` at `pos`, leaving the session as `forward_prefill`,
//! `mtp_prefill_warm` and `mtp_verify_logits` do: every row's pick in `s.mtp_picks` and hidden in `s.mtp_hrows`, the logits in `s.mtp_logits_b`,
//! `s.mtp_logits` (row 0) and `s.logits` (the last) unless `pick_only`, where none land and the round publishes the committed row's pick (`land_pick`) or the seat landed the accept (`mtp_seat_accept_landed`); the head re-warmed from `s.mtp_xb_save`; false declines, the session untouched. Consulted under `mtp_seats_own`
typedef MtpVerifyOverrideFn = function<(t : Model; var s : Session; toks : array<int64>; n, pos : int64; pick_only : bool) : bool>
var private g_mtp_verify_overrides : table<string; MtpVerifyOverrideFn>

def register_mtp_verify_override(name : string; fn : MtpVerifyOverrideFn) {
    g_mtp_verify_overrides[name] = fn
}

//! The MTP rollback seat, a served verify's reject on the backend that served it: the session's recurrent state, cached rows and
//! head rows back to the state after verify row `a` (the rows the round committed), `dn_pos` at `pos + a + 1`. The round takes
//! no snapshot before a verify this seat follows, so false is an engine bug it panics on. Consulted where the verify seat served
typedef MtpRollbackOverrideFn = function<(t : Model; var s : Session; pos, a : int64) : bool>
var private g_mtp_rollback_overrides : table<string; MtpRollbackOverrideFn>

def register_mtp_rollback_override(name : string; fn : MtpRollbackOverrideFn) {
    g_mtp_rollback_overrides[name] = fn
}

//! The block drafter's seams (DFlash2), one a process: `captured` lands a `layers` trunk layer's rows (a step's `s.x`, a window's
//! `s.x_b` from `pos0`); `draft` fills `s.mtp_vbatch[1 .. n]` from the anchor at `pos` (n = 0: the round steps plain) or, unless
//! `landed`, leaves them on the device as the verify's rows for `land` to put there; `commit` rows `pos0 ..` into its context
struct MtpBlockSeams {
    attached : function<(t : Model) : bool>
    captured : function<(var s : Session; l, rows, pos0 : int64; window : bool) : void>
    captured_rows : function<(var s : Session; img : array<float>; rows, pos0 : int64) : void>   //! a device step's whole image, [rows][layer slot][dim]
    draft : function<(t : Model; var s : Session; tok, pos, k : int64; landed : bool) : int64>
    land : function<(var s : Session) : void>
    commit : function<(var s : Session; pos0, rows : int64) : void>
    layers : array<int64>
    drafts : int64
}
var private g_mtp_block : MtpBlockSeams
var private g_mtp_block_set = false
var private g_mtp_block_gen = 0l   //! moves at every attach and detach: a device home re-arms its capture rows when it does

def register_mtp_block_drafter(var seams : MtpBlockSeams) {
    delete g_mtp_block
    g_mtp_block <- seams
    g_mtp_block_set = true
    g_mtp_block_gen++
}

//! the attached block drafter's drafts a round, where its own rule moved past the attach (a confidence cut set or unset)
def mtp_block_drafts_set(drafts : int64) {
    if (g_mtp_block_set) {
        g_mtp_block.drafts = drafts
    }
}

def unregister_mtp_block_drafter() {
    g_mtp_block_set = false
    delete g_mtp_block
    g_mtp_block_gen++
}

//! the block drafter's registration count: a device home compares it to the one its capture rows were armed for
def mtp_block_gen() : int64 => g_mtp_block_gen

//! the `i`-th trunk layer the block drafter captures, in its slot order
def mtp_block_layer_at(i : int64) : int64 => g_mtp_block.layers[i]

//! a block drafter is attached and drafts for `t`
def mtp_block_attached(t : Model) : bool => g_mtp_block_set && invoke(g_mtp_block.attached, t)

//! the block drafter's slot for trunk layer `l`'s output (its index among the layers it reads), -1 = not captured
def mtp_block_layer_slot(l : int64) : int64 {
    return -1l if (!g_mtp_block_set)
    for (i in range64(long_length(g_mtp_block.layers))) {
        return i if (g_mtp_block.layers[i] == l)
    }
    return -1l
}

//! the layers the block drafter captures
def mtp_block_ncap() : int64 => g_mtp_block_set ? long_length(g_mtp_block.layers) : 0l

//! a device step's captured layer outputs for the block drafter: `img` [rows][slot][dim] of positions `pos0 ..`
def mtp_block_land_rows(var s : Session; img : array<float>; rows, pos0 : int64) {
    if (g_mtp_block_set) {
        invoke(g_mtp_block.captured_rows, s, img, rows, pos0)
    }
}

//! The trunk's two tables a block drafter reads on a device home whose image carries no CPU planes: the token rows of `toks`
//! into `dst` ([n][dim]), and the classifier over `n` normed rows into `logits` ([n][vocab]); false = the home declined
struct MtpBlockDeviceSeams {
    embed_rows : function<(t : Model; toks : array<int64>; var dst : array<float>) : bool>
    cls_rows : function<(t : Model; rows : array<float>; n : int64; var logits : array<float>) : bool>
}
var private g_mtp_block_dev : table<string; MtpBlockDeviceSeams>

def register_mtp_block_device(name : string; seams : MtpBlockDeviceSeams) {
    g_mtp_block_dev[name] = seams
}

//! the active decode override's device seams for the block drafter, where it registered them
def mtp_block_device_embed(t : Model; toks : array<int64>; var dst : array<float>) : bool {
    return false if (empty(g_decode_override_name) || !key_exists(g_mtp_block_dev, g_decode_override_name))
    return invoke(g_mtp_block_dev[g_decode_override_name].embed_rows, t, toks, dst)
}

def mtp_block_device_cls(t : Model; rows : array<float>; n : int64; var logits : array<float>) : bool {
    return false if (empty(g_decode_override_name) || !key_exists(g_mtp_block_dev, g_decode_override_name))
    return invoke(g_mtp_block_dev[g_decode_override_name].cls_rows, t, rows, n, logits)
}

//! the forward in flight landed trunk layer `l`'s output rows: the block drafter captures the layers it reads
def private mtp_block_capture(t : Model; var s : Session; l, rows, pos0 : int64; window : bool) {
    return if (!g_mtp_block_set || !invoke(g_mtp_block.attached, t))
    for (cl in g_mtp_block.layers) {
        if (cl == l) {
            invoke(g_mtp_block.captured, s, l, rows, pos0, window)
            return
        }
    }
}

//! the block drafter's drafts in `s.mtp_vbatch`, wherever its draft left them
def private mtp_block_land(var s : Session) {
    if (g_mtp_block_set) {
        invoke(g_mtp_block.land, s)
    }
}

//! the rows of positions `pos0 ..` the forward committed reach the block drafter's context
def mtp_block_commit(t : Model; var s : Session; pos0, rows : int64) {
    if (g_mtp_block_set && invoke(g_mtp_block.attached, t)) {
        invoke(g_mtp_block.commit, s, pos0, rows)
    }
}

//! the block drafter's drafts from the anchor `tok` at `pos`, landed into `s.mtp_vbatch[1 ..]`: their count, 0 = the round
//! steps plain (`MtpBlockSeams.draft`, then its `land`: a joint round's verify reads every stream's ids on the host)
def mtp_block_draft_landed(t : Model; var s : Session; tok, pos, k : int64) : int64 {
    let n = invoke(g_mtp_block.draft, t, s, tok, pos, k, true)
    invoke(g_mtp_block.land, s)
    return n
}

//! A GPU home's joint round of the block drafter: `serves` = its joint verify takes the trunk; `seat_serves` = its
//! single-stream verify seat takes the trunk's shape and the session's codec; `rounds` = a tick's streams each draft their
//! block and one verify carries every warm stream's rows - `MtpAssistantSeams.rounds`'s contract at depth `k`
struct MtpBlockRoundSeams {
    serves : function<(t : Model) : bool>
    seat_serves : function<(t : Model; s : Session) : bool>
    rounds : function<(t : Model; var sessions : array<Session?>; toks : array<int64>; k : int64; var acc : array<int64>) : int64>
}
var private g_mtp_block_rounds : table<string; MtpBlockRoundSeams>

def register_mtp_block_rounds(name : string; seams : MtpBlockRoundSeams) {
    g_mtp_block_rounds[name] = seams
}

//! the active home registered a block drafter's joint round
def private mtp_block_rounds_home() : bool => !empty(g_decode_override_name) && key_exists(g_mtp_block_rounds, g_decode_override_name)

typedef MtpTickStreamsFn = function<() : int64>

//! a home's joint verify of a tick's streams: stream g's `nr[g]` rows (`mtp_vbatch[0 .. nr[g])`) from `pos[g]`, every row's pick
//! and hidden row landed in its session as the home's own verify seat lands them; false = the home does not take the tick
//! together, before any session moved
typedef MtpVerifyGroupsFn = function<(t : Model; var sessions : array<Session?>; pos : array<int64>; nr : array<int64>; pick_only : bool) : bool>

var private g_mtp_verify_groups_overrides : table<string; MtpVerifyGroupsFn>

def register_mtp_verify_groups_override(name : string; fn : MtpVerifyGroupsFn) {
    g_mtp_verify_groups_overrides[name] = fn
}

var private g_mtp_tick_streams : table<string; MtpTickStreamsFn>   //! a home's answer: the streams a tick's rounds carry there, 0 = no word

def register_mtp_tick_streams(name : string; streams : MtpTickStreamsFn) {
    g_mtp_tick_streams[name] = streams
}

[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-tick-streams")]
def mtp_tick_rounds(t : Model; n : int64; picks : bool) : bool {
    return true if (n <= 1l || mtp_assistant_attached(t) || (mtp_block_attached(t) && mtp_block_rounds_home()))
    var carried = 0l
    if (key_exists(g_mtp_tick_streams, g_decode_override_name)) {
        carried = invoke(g_mtp_tick_streams[g_decode_override_name])   // nolint:PERF026,LINT019 — key_exists guards the index, so it cannot insert
    }
    return carried <= 0l || (n <= carried && picks)
}

//! the active home's single-stream verify seat takes a block drafter's round on `t` for `s` (a home with no word says yes)
def private mtp_block_seat_serves(t : Model; s : Session) : bool
    => !mtp_block_rounds_home() || invoke(g_mtp_block_rounds[g_decode_override_name].seat_serves, t, s)   // nolint:PERF026 — key_exists guards the index, so it cannot insert

//! the block drafter's round of `sessions` runs on the active home's joint verify: the home serves `t` there, and its seat
//! declines the trunk or the tick carries several streams
def private mtp_block_joint(t : Model; sessions : array<Session?>) : bool
    => mtp_block_attached(t) && mtp_block_joint_attached(t, sessions)

//! ... of a `t` with its block drafter attached
def private mtp_block_joint_attached(t : Model; sessions : array<Session?>) : bool {
    return false if (!mtp_block_rounds_home())
    let seams & = unsafe(g_mtp_block_rounds[g_decode_override_name])   // nolint:PERF026 — key_exists guards the index
    return invoke(seams.serves, t) && (long_length(sessions) > 1l || !invoke(seams.seat_serves, t, *sessions[0]))
}

//! the block drafter's round depth at the asked `k`: the drafter's whole block unless a depth is set
def private mtp_block_depth(k : int64) : int64 {
    let k_ask = clamp(k, 1l, MTP_MAX_ROWS - 1l)
    return g_mtp_depth_explicit ? min(g_mtp_block.drafts, k_ask) : min(g_mtp_block.drafts, MTP_MAX_ROWS - 1l)
}

//! whether the MTP seats registered under a decode override's name serve model `t`: the override that owns `t`'s
//! round - an override with no owner registered never takes a round, and a model its owner refuses runs the CPU round
typedef MtpSeatOwnerFn = function<(t : Model) : bool>
var private g_mtp_seat_owners : table<string; MtpSeatOwnerFn>

def register_mtp_seat_owner(name : string; fn : MtpSeatOwnerFn) {
    g_mtp_seat_owners[name] = fn
}

//! the active decode override owns `t`'s speculative round: its seats, where it registered them, serve the round
def mtp_seats_own(t : Model) : bool {
    return (!empty(g_decode_override_name) && key_exists(g_mtp_seat_owners, g_decode_override_name)
        && invoke(g_mtp_seat_owners[g_decode_override_name], t))   // nolint:PERF026 — key_exists guards the index, so it cannot insert
}

//! the active decode override holds a seat in `seats` and owns `t`'s round: the one lookup every MTP seat table answers through
def private mtp_seated(t : Model; seats : table<string; auto(FnT)>) : bool
    => mtp_seats_own(t) && key_exists(seats, g_decode_override_name)

//! the verify rows the active override's seat serves at most (0 = no cap: the CPU verify takes any count); a round deeper than
//! that caps its depth instead of passing its rows to the CPU verify, which a planes-trimmed image cannot run
typedef MtpVerifyRowsFn = function<(t : Model) : int64>
var private g_mtp_verify_rows_overrides : table<string; MtpVerifyRowsFn>

def register_mtp_verify_rows_override(name : string; fn : MtpVerifyRowsFn) {
    g_mtp_verify_rows_overrides[name] = fn
}

//! why the active override's seats cannot take this round ("" where they can): a home's own gates beside the engine's
//! (`mtp_round_cold_why`); a cold round steps plain, never reaching a seat that would decline into CPU rails the model has none of
typedef MtpColdFn = function<(t : Model; s : Session; pos, k : int64) : string>
var private g_mtp_cold_overrides : table<string; MtpColdFn>

def register_mtp_cold_override(name : string; fn : MtpColdFn) {
    g_mtp_cold_overrides[name] = fn
}

//! the active override's own cold reason for `s`'s round at `pos` over `k` drafts, "" where it has none
def mtp_round_cold_seat(t : Model; s : Session; pos, k : int64) : string {
    return "" if (!mtp_seated(t, g_mtp_cold_overrides))
    return invoke(g_mtp_cold_overrides[g_decode_override_name], t, s, pos, k)   // nolint:PERF026 — mtp_seated holds key_exists, so the index cannot insert
}

//! the rows the active override's verify seat serves at most for `t` (0 = no cap)
def mtp_verify_rows_cap(t : Model) : int64 {
    return 0l if (!mtp_seated(t, g_mtp_verify_rows_overrides))
    return invoke(g_mtp_verify_rows_overrides[g_decode_override_name], t)   // nolint:PERF026 — mtp_seated holds key_exists, so the index cannot insert
}

//! the active decode override's draft seat's token for `forward_mtp`'s draft of `token` at row `pos`; -1 where no seat served
def private mtp_draft_seat(t : Model; var s : Session; token, pos : int64; pick_only : bool) : int64 {
    return -1l if (!mtp_seated(t, g_mtp_draft_overrides))
    return invoke(g_mtp_draft_overrides[g_decode_override_name], t, s, token, pos, pick_only)   // nolint:PERF026 — key_exists guards the index, so it cannot insert
}

var private g_mtp_accept_asked = false   //! the round in flight walks greedy over a block drafter's drafts with no stop ids or forced reject
var private g_mtp_accept_landed = -1l    //! ... the count its verify seat landed, -1 = none

//! the verify seat may land the round's greedy accept itself, as `mtp_seat_accept_landed` says
def mtp_seat_accept_asked() : bool => g_mtp_accept_asked

//! the verify seat landed the round's accepted count `a`: every row's pick in `s.mtp_picks`, row a's logits in `s.logits` unless
//! the round asked picks alone, no row in `s.mtp_logits_b`
def mtp_seat_accept_landed(a : int64) {
    g_mtp_accept_landed = a
}

var private g_mtp_accept_walk_asked = false   //! the round in flight walks greedy over a block drafter's drafts with no forced reject, stop ids or none

//! the verify seat may land the round's greedy accept by walking its own landed picks on the host (`mtp_seat_accept_walk`):
//! the ask `mtp_seat_accept_asked` makes of a device accept, without its no-stop-ids clause - the host's walk cuts at a stop
def mtp_seat_accept_walk_asked() : bool => g_mtp_accept_walk_asked

//! the round's greedy walk over the `k` drafts against the picks the seat landed in `s.mtp_picks`: the count
//! `mtp_accept_walk` reaches over the same picks, its cut at a stop id included
def mtp_seat_accept_walk(var s : Session; k : int64) : int64 {
    var a = 0l
    while (a < k && s.mtp_picks[a] == s.mtp_vbatch[a + 1l]) {
        a++
    }
    return mtp_accept_cut_at_stop(s, a)
}

//! the verify seat took the round's `n` rows `toks` at `pos` (the caller asked `mtp_seated(t, g_mtp_verify_overrides)` first)
def private mtp_verify_served(t : Model; var s : Session; toks : array<int64>; n, pos : int64; pick_only : bool) : bool
    => invoke(g_mtp_verify_overrides[g_decode_override_name], t, s, toks, n, pos, pick_only)   // nolint:PERF026 — mtp_seated holds key_exists, so the index cannot insert

//! the rollback seat put the session back to the state after verify row `a` (the caller asked `mtp_seated(t, g_mtp_rollback_overrides)` first)
def private mtp_rollback_served(t : Model; var s : Session; pos, a : int64) : bool
    => invoke(g_mtp_rollback_overrides[g_decode_override_name], t, s, pos, a)   // nolint:PERF026 — mtp_seated holds key_exists, so the index cannot insert

//! How a sampled stream's walk judges a draft against its verify row: `exact` accepts where the row's draw equals the draft,
//! `typical` where the sampler's cuts admit it, `rejection` with probability min(1, p[d] / q[d]) off the head's recorded q,
//! else a residual draw ([[set_mtp_accept]])
enum MtpAccept {
    exact
    typical
    rejection
}

var private g_mtp_accept = MtpAccept.rejection   //! the lossless walk that uses the head's whole distribution; `exact` is the seeded decode's twin for the parity cells

[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-accept-modes")]
def set_mtp_accept(mode : MtpAccept) {
    g_mtp_accept = mode
    to_log(LOG_INFO, "dasLLAMA: set_mtp_accept({mode}) - a sampled stream's round judges its drafts {mode == MtpAccept.exact ? "where the row's draw equals the draft" : (mode == MtpAccept.typical ? "where the sampler's cuts admit them" : "by min(1, p / q) off the head's recorded q")}; a greedy stream is unchanged\n")
}

def get_mtp_accept() : MtpAccept => g_mtp_accept

//! the widest drafter distribution a round records a draft row: the head's survivors past it are dropped and the rest renormalized
let MTP_Q_CAP = 1024l

//! The rejection-sampling drafter's draw seam: `logits` is the head's row for draft row `qi`; the sampler's chain over it is the
//! drafter's distribution q, recorded as `s.mtp_q[qi * MTP_Q_CAP ..]` (`s.mtp_qn[qi]` entries, id ascending, summing to one),
//! and the draft is one draw from q
typedef MtpDraftDrawFn = function<(var s : Session; var logits : array<float>; vocab, qi : int64) : int64>
var private g_mtp_draft_draw : MtpDraftDrawFn
var private g_mtp_draft_draw_set = false

def register_mtp_draft_draw(fn : MtpDraftDrawFn) {
    g_mtp_draft_draw = fn
    g_mtp_draft_draw_set = true
}

//! The accept walk's judge seam (the decode-override shape: the engine never requires the sampler): the token row `off` of
//! `rows` stands for against `draft` (drawn from the q recorded at draft row `qi`) under `accept`, the row consumed
//! (`ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-accept-modes`); the last row (`draft` under 0) draws as the sampler does
typedef MtpJudgeFn = function<(var s : Session; var rows : array<float>; off, vocab, draft, qi : int64; accept : MtpAccept) : int64>
var private g_mtp_judge : MtpJudgeFn
var private g_mtp_judge_set = false

def register_mtp_judge(fn : MtpJudgeFn) {
    g_mtp_judge = fn
    g_mtp_judge_set = true
}

//! whether a sampled stream's round draws its drafts from the head's distribution ([[MtpAccept]] `rejection`, a sampler installed)
def mtp_drafts_sampled(s : Session) : bool => g_mtp_accept == MtpAccept.rejection && mtp_walk_samples(s) && g_mtp_draft_draw_set

//! the sampled draft for draft row `qi` off the head's `logits` (the seam's draw, q recorded)
def mtp_draft_sample(var s : Session; var logits : array<float>; vocab, qi : int64) : int64 {
    if (!g_mtp_draft_draw_set) {
        panic("dasLLAMA: a sampled stream reached the rejection-sampling drafter with no draw installed - the program must require dasllama/dasllama_sampling")
    }
    return invoke(g_mtp_draft_draw, s, logits, vocab, qi)
}

//! the selection a device driver landed for the last step ([[SelLanding]]): rows = 0 where the step landed its rows instead
var g_sel_landing : SelLanding
var private g_sel_on = true

//! Whether a sampled stream's device step asks for the selection in place of its rows ([[sel_wanted]]); on by default
def set_select_landing(on : bool) {
    g_sel_on = on
    to_log(LOG_INFO, "dasLLAMA: set_select_landing({on}) - a sampled stream's device step {on ? "asks for the selection in place of its rows where the sampler can read it (a greedy stream, a constrained one and a wide penalty window land the rows regardless)" : "lands its rows"}\n")
}

def get_select_landing() : bool => g_sel_on

//! the selection landed row `row` of `s`'s step (landing row `s.sel_row1 - 1 + row`)
def sel_landed(s : Session; row : int64) : bool => g_sel_landing.rows > 0l && s.sel_row1 > 0l && s.sel_row1 - 1l + row < g_sel_landing.rows

//! the landing row of row `row` of `s`'s step ([[sel_landed]] first)
def sel_row_of(s : Session; row : int64) : int64 => s.sel_row1 - 1l + row

//! every step opens with no selection landed: a device seat that serves the step lands one and names the session's row
def sel_reset(var s : Session) {
    g_sel_landing.rows = 0l
    s.sel_row1 = 0l
}

//! the drafts a round commits between its verify rows, listed in the ask beside the recent window: the walk's later rows penalize them
let SEL_ASK_EXTRA = MTP_MAX_ROWS

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def sel_wanted(s : Session) : bool {
    return false if (!g_sel_on || s.spec_params == null || s.constrain != null || s.pick_asked)
    let p = deref(s.spec_params)
    return false if (p.temp <= 0.0)   //! a penalized argmax reads the penalized row whole
    if (!penalties_off(p)) {
        //! a penalty that raises a logit (a repetition penalty under one, a negative presence or frequency penalty) can lift an
        //! unlanded token past the survivors: the rows land
        return false if ((p.penalty > 0.0 && p.penalty < 1.0) || p.presence_penalty < 0.0 || p.frequency_penalty < 0.0
                || p.penalty_last_n + SEL_ASK_EXTRA > SEL_RECENT)
    }
    return true
}

//! the selection ask of `s`'s verify lists the round's drafts (a penalty window over them): the host reads the drafted ids before
//! the verify is encoded
def sel_ask_reads_drafts(s : Session) : bool => sel_wanted(s) && !penalties_off(deref(s.spec_params))

//! the ids the last ask listed, in the order their logits land in the recent-window plane ([[sel_ask_words]])
var @scratch g_sel_ask_ids : array<int64>

//! the ask words for `nrows` rows of `s`'s step: the temperature and, under a penalty, the recent window's unique ids with `extra[0 .. nextra)`, the same list every row; `words` grown to fit
def sel_ask_words(s : Session; nrows : int64; extra : array<int64>; nextra : int64; @scratch var words : array<uint>) {
    let p = deref(s.spec_params)
    words |> grow_resize(SEL_WORDS * nrows)
    g_sel_ask_ids |> clear()
    if (!penalties_off(p)) {
        let n = long_length(s.recent)
        let start = max(0l, n - p.penalty_last_n)
        for (k in range64(start, n)) {
            let id = s.recent[k]
            g_sel_ask_ids |> push(id) if (find_index(g_sel_ask_ids, id) < 0)
        }
        for (k in range64(nextra)) {
            g_sel_ask_ids |> push(extra[k]) if (find_index(g_sel_ask_ids, extra[k]) < 0)
        }
    }
    verify(long_length(g_sel_ask_ids) <= SEL_RECENT, "dasLLAMA: the selection ask lists more recent ids than a row holds - sel_wanted gates the window; engine bug")
    for (r in range64(nrows)) {
        let base = r * SEL_WORDS
        words[base] = float_bits_to_uint(p.temp)
        words[base + 1l] = uint(length(g_sel_ask_ids))
        words[base + 2l] = 0u
        words[base + 3l] = 0u
        for (id, j in g_sel_ask_ids, count()) {
            words[base + 4l + int64(j)] = uint(id)
        }
    }
}

var private g_sel_fallbacks = 0l
var private g_sel_served = 0l
var private g_sel_selections = 0l
var private @scratch g_sel_words : array<uint>
var private g_sel_no_extra : array<int64>

//! How many device commands landed a sampled stream's selection in place of their rows in this process (a cell's served witness)
def sel_selections() : int64 => g_sel_selections

//! the active decode override's step under the selection ask: a sampled stream's step lands its survivors where the driver serves them
def private sel_decode_override_step(t : Model; var s : Session; token, pos : int64) : bool {
    sel_before(s, 1l, g_sel_no_extra, 0l)
    let done = invoke(g_decode_override, t, s, token, pos)
    if (done) {
        sel_after(s, "token", pos)
    }
    return done
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def sel_before(s : Session; nrows : int64; extra : array<int64>; nextra : int64) {
    return if (!sel_wanted(s))
    sel_ask_words(s, nrows, extra, nextra, g_sel_words)
    rdec_sel_ask(nrows, g_sel_words)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def sel_after(var s : Session; what : string; row : int64) {
    g_sel_landing = rdec_sel_landing()
    s.sel_row1 = g_sel_landing.rows > 0l ? 1l : 0l
    if (g_sel_landing.rows > 0l) {
        g_sel_selections++
    }
    for (i in range64(g_sel_landing.rows)) {
        let den = uint_bits_to_float(unsafe(g_sel_landing.hdr[i * SEL_HDR + SEL_HDR_DEN]))
        if (!(den > 0.0) || !is_finite(den)) {
            panic("dasLLAMA {what}: the device landed a selection whose denominator reads {den} at row {row + i} - a poisoned head or trunk row reached the classifier")
        }
    }
}

//! How many landed selections a sampler could not serve from and took the rows late in this process ([[sel_land_rows]])
def sel_fallbacks() : int64 => g_sel_fallbacks

//! How many rows a sampler drew or judged off a landed selection in this process (a cell's served witness)
def sel_served() : int64 => g_sel_served

def sel_served_note() {
    g_sel_served++
}

//! the late landing of `nrows` rows from landing row `row0` into `dst`, the landing cleared: the step's remaining rows take the row path
def sel_land_rows(row0, nrows : int64; var dst : array<float>) {
    rdec_sel_land_rows(row0, nrows, dst)
    g_sel_landing.rows = 0l
    g_sel_fallbacks++
}

//! No penalty of any kind is armed: a repetition penalty at or below zero counts as off (zero would
//! inf/NaN the logits, and additive-penalty clients send it).
def penalties_off(p : SamplingParams) : bool {
    let rep = p.penalty > 0.0 && p.penalty != 1.0
    return !rep && p.presence_penalty == 0.0 && p.frequency_penalty == 0.0
}

//! A sampler that is a bare argmax: temperature at or below zero and no penalty - the only sampler
//! whose pick equals the raw argmax the greedy accept walk compares.
def sampler_is_argmax(p : SamplingParams) : bool => p.temp <= 0.0 && penalties_off(p)

//! Whether a round's accept walk goes through the caller's sampler: one is pointed at, the row
//! sampler is installed, and the sampler is not a bare argmax (a penalized greedy sampler picks a
//! penalized argmax, which the raw-argmax walk would not). Otherwise the walk is the argmax match.
def mtp_walk_samples(s : Session) : bool {
    if (s.spec_params == null || sampler_is_argmax(deref(s.spec_params))) {
        return false
    }
    if (!g_mtp_judge_set) {
        panic("dasLLAMA: a sampled stream reached the speculative round with no row judge installed - the program must require dasllama/dasllama_sampling")
    }
    return true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-transfer-queue")]
def land_pick(var s : Session; pick : int64) {
    verify(!s.pick_ready, "dasLLAMA: a session's landed pick was never sampled before its next step - engine bug")
    s.pick_tok = pick
    s.pick_ready = true
}

//! Every speculative round opens here: a token the previous round parked, or a pick a device driver landed, must have
//! been consumed by the caller's sample_ - a caller that read s.logits instead would emit a stale token later.
def mtp_round_begin(var s : Session) {
    if (s.mtp_pre_drawn) {
        panic("dasLLAMA: the speculative round's parked token was never consumed - the caller samples through sample_ after every round")
    }
    if (s.pick_ready) {
        panic("dasLLAMA: a device-landed pick was never consumed before a speculative round - the caller samples through sample_ after every step")
    }
    s.mtp_qn |> clear()   //! the q records are a round's: a round that records none walks typical off an empty record, never an earlier round's
    sel_reset(s)   //! a round seat that does not run forward() (Metal) would otherwise read a plain step's landing
}

//! The sampled accept walk over the verify's k+1 rows in s.mtp_logits_b under `accept`; returns a. The recent-token
//! window is put back because the caller commits the accepted drafts itself.
[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-round-one-join"), arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-accept-modes")]
def mtp_walk_judged(var s : Session; k, vocab : int64; accept : MtpAccept) : int64 {
    if (!g_mtp_judge_set) {
        panic("dasLLAMA: a sampled stream reached the accept walk with no row judge installed - the program must require dasllama/dasllama_sampling")
    }
    let n0 = length(s.recent)
    var a = 0l
    while (true) {
        let judged = invoke(g_mtp_judge, s, s.mtp_logits_b, a * vocab, vocab, a < k ? s.mtp_vbatch[a + 1l] : -1l, a, accept)
        if (a >= k || judged != s.mtp_vbatch[a + 1l]) {
            s.mtp_pre_tok = judged
            s.mtp_pre_drawn = true
            break
        }
        s.recent |> push(judged)   // nolint:PERF026,LINT019 — fires from the [hot_path] rounds' compiles; the caller pushes these same tokens a step later, the window grows by the round's k at most
        a++
    }
    s.recent |> resize(n0)   // nolint:PERF026,LINT019 — fires from the [hot_path] rounds' compiles; shrinks back to the caller's window, the capacity stays
    return a
}

def mtp_walk_sampled(var s : Session; k, vocab : int64) : int64 => mtp_walk_judged(s, k, vocab, MtpAccept.exact)

def mtp_walk_typical(var s : Session; k, vocab : int64) : int64 => mtp_walk_judged(s, k, vocab, MtpAccept.typical)

def mtp_walk_rejection(var s : Session; k, vocab : int64) : int64 => mtp_walk_judged(s, k, vocab, MtpAccept.rejection)

//! the walk the process-wide acceptance picks: rejection walks typical where the round recorded no q (the assistant drafter's device picks)
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-accept-modes")]
def mtp_walk_by_accept(var s : Session; k, vocab : int64) : int64 {
    if (g_mtp_accept == MtpAccept.typical) return mtp_walk_typical(s, k, vocab)
    if (g_mtp_accept == MtpAccept.rejection && g_mtp_draft_draw_set) {
        return long_length(s.mtp_qn) >= k ? mtp_walk_rejection(s, k, vocab) : mtp_walk_typical(s, k, vocab)
    }
    return mtp_walk_sampled(s, k, vocab)
}

//! The round's accept walk over `k` drafts: the leading run of verify rows whose pick (`pick`) equals the draft the row
//! verifies - or, for a sampled stream, the sampled walk - with row a's logits landed as the session's next unless `picks_only`
//! (the caller publishes row a's pick); every round's walk, the NextN round's and the assistant round's on both backends
[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-round-one-join")]
def mtp_accept_walk(var s : Session; k, vocab : int64; pick : block<(row : int64) : int64>; picks_only : bool = false) : int64 {
    var a = 0l
    if (mtp_walk_samples(s)) {
        a = mtp_walk_by_accept(s, k, vocab)
    } else {
        while (a < k && invoke(pick, a) == s.mtp_vbatch[a + 1l]) {
            a++
        }
    }
    a = mtp_accept_cut_at_stop(s, a)
    if (!picks_only) {
        copy_floats(s.mtp_logits_b, a * vocab, s.logits, 0l, vocab)
    }
    return a
}

[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-round-one-join")]
def mtp_accept_cut_at_stop(var s : Session; a : int64) : int64 {
    return a if (s.spec_stops == null || a <= 0l)
    for (j in range64(a)) {
        if (find_index(*s.spec_stops, s.mtp_vbatch[j + 1l]) >= 0) {
            s.mtp_pre_drawn = false
            return j + 1l
        }
    }
    return a
}

//! The round's commit at `pos` after `a` of `k` drafts, the host half every backend shares: the carry's position, the tallies, `n_past`
def mtp_round_commit_host(var s : Session; pos, k, a : int64) {
    s.mtp_h_pos1 = pos + a + 1l
    s.mtp_accepted += a
    mtp_pos_note(k, a)
    s.n_past = pos + a + 1l
}

//! A tick's warm streams, the ones a round's verify carries: each stream's handle, its index among the tick's streams, its
//! anchor, its rows (the token and its drafts) and the home's word for it (`aux`: the Vulkan region it binds)
struct MtpRoundGather {
    @scratch sessions : array<Session?>
    @scratch idx : array<int64>
    @scratch pos : array<int64>
    @scratch nr : array<int64>
    @scratch aux : array<int64>
}

//! The round's opening over a tick's streams at depth `k`, every home's: each stream's accepted count zeroed, its round begun,
//! its depth under its cap; `warm` answers a stream's word (`aux`) or -1 where the stream steps plain this round (the block has
//! taken its plain step or queued it), and a warm stream's token heads its rows. Returns the warm streams gathered
[arch(at="../ARCHITECTURE_GPU_MTP_ASSISTANT.md#assistant-drafter-rounds")]
def mtp_round_gather(var g : MtpRoundGather; var sessions : array<Session?>; toks : array<int64>; k : int64; var acc : array<int64>;
                     warm : block<(var s : Session; i, pos, ki : int64) : int64>) : int64 {
    let n = long_length(sessions)
    acc |> resize(n)   // nolint:PERF026,LINT019 — fires from the [hot_path] rounds' compiles; grows to the stream count once, the callers pass reused scratch
    g.sessions |> clear()
    g.idx |> clear()
    g.pos |> clear()
    g.nr |> clear()
    g.aux |> clear()
    for (i in range64(n)) {
        var s & = unsafe(*sessions[i])
        acc[i] = 0l
        let pos = s.n_past
        mtp_round_begin(s)
        if (long_length(s.mtp_vbatch) < MTP_MAX_ROWS) {   // sized for the NextN carriers only at make_run_state
            s.mtp_vbatch |> reserve_resize(MTP_MAX_ROWS)   // nolint:PERF026,LINT019 — fires from the [hot_path] rounds' compiles; once per session
        }
        let ki = mtp_depth_for(s, k)
        let aux = invoke(warm, s, i, pos, ki)
        continue if (aux < 0l)
        s.mtp_vbatch[0] = toks[i]
        g.sessions |> push(sessions[i])
        g.idx |> push(i)
        g.pos |> push(pos)
        g.nr |> push(ki + 1l)
        g.aux |> push(aux)
    }
    return long_length(g.sessions)
}

//! a gather's verify rows into `toks`, a group's [token, drafts] after a group's; returns the rows
def mtp_round_rows(g : MtpRoundGather; var toks : array<int64>) : int64 {
    var rows = 0l
    for (nr in g.nr) {
        rows += nr
    }
    toks |> resize(rows)   // nolint:PERF026,LINT019 — fires from the [hot_path] rounds' compiles; grows to the round's rows once, the callers pass reused scratch
    var row = 0l
    for (gi in range64(long_length(g.nr))) {
        for (i in range64(g.nr[gi])) {
            toks[row] = g.sessions[gi].mtp_vbatch[i]
            row++
        }
    }
    return rows
}

let MTP_COLD_PAST_CONTEXT = "the round would run past the context"   //! the one cold reason that is the work's size

//! why neither home drafts the round ("" where it can): nothing evaled yet (the zero-init `mtp_h_pos1` sentinel collides with
//! position 0), a hidden row from another position or shorter than the drafter's width, or `MTP_COLD_PAST_CONTEXT`
def mtp_round_cold_why(t : Model; s : Session; pos, k, tdim : int64) : string {
    return "nothing is evaled at position 0" if (pos < 1l)
    return "the carried hidden row is from another position" if (s.mtp_h_pos1 != pos)
    return "the carried hidden row is shorter than the drafter's width" if (long_length(s.mtp_h) < tdim)
    return MTP_COLD_PAST_CONTEXT if (pos + k + 1l > t.config.seq_len)
    return ""
}

def mtp_round_cold_host(t : Model; s : Session; pos, k, tdim : int64) : bool => mtp_round_cold_why(t, s, pos, k, tdim) != ""

//! the round's `a` accepted drafts landed: the accepted row becomes the next round's hidden row, the draft count moves
def mtp_round_take(var s : Session; a, kd, dim : int64) {
    copy_floats(s.mtp_hrows, a * dim, s.mtp_h, 0l, dim)
    s.mtp_drafted += kd
}

//! A GPU driver's assistant-drafter seams (the gemma-4 drafter sidecar), one set a backend: the attach (`""`, or why it refused),
//! whether `t` has one attached on this backend, and the speculative rounds of a tick's streams at depth `k` - each stream's
//! accepted draft count in `acc`, the drafts in its `mtp_vbatch[1..]`, the streams whose rows one verify carried returned.
struct MtpAssistantSeams {
    attach : function<(t : Model; path : string) : string>
    attached : function<(t : Model) : bool>
    rounds : function<(t : Model; var sessions : array<Session?>; toks : array<int64>; k : int64; var acc : array<int64>) : int64>
    detach : function<() : void>
    stats : function<() : MtpAssistantStats>
}

//! An attached drafter's device rounds since its attach (the served cells' witness)
struct MtpAssistantStats {
    drafted : int64
    accepted : int64
    rounds : int64
    joint : int64      //! verifies whose rows carried two streams or more
    draft_us : int64   //! the round's time split, microseconds: the CPU draft chains (a GPU chain rides the verify's command buffer and sits in verify_us), the verify with its walks and commits, the plain steps of streams it could not take or whose verify it declined
    verify_us : int64
    cold_us : int64
}
var private g_mtp_assistants : table<string; MtpAssistantSeams>
var private g_mtp_sidecar : function<(model_path : string) : string>

[arch(at="../ARCHITECTURE_GPU_MTP_ASSISTANT.md#assistant-drafter-attach")]
def register_mtp_assistant(backend : string; seams : MtpAssistantSeams) {
    g_mtp_assistants[backend] = seams
}

//! Test seam: `backend`'s seams out of the registry
def drop_mtp_assistant(backend : string) {
    g_mtp_assistants |> erase(backend)
}

//! the registered backends and their seams, copied out: a seam runs after the walk, so a seam that panics never leaves the
//! registry locked
def private mtp_assistant_seats : array<tuple<name : string; seams : MtpAssistantSeams>> =>
    <- [for (name, seams in keys(g_mtp_assistants), values(g_mtp_assistants)); (name = name, seams = seams)]

//! The assistant drafter's sidecar resolver - backend-free, registered by the drafter's loader
def register_mtp_sidecar(fn : function<(model_path : string) : string>) {
    g_mtp_sidecar = fn
}

//! The assistant drafter file beside `model_path` ("" where none, or no loader is registered - logged with the module to require).
def mtp_drafter_sidecar_(model_path : string) : string {
    return invoke(g_mtp_sidecar, model_path) if (g_mtp_sidecar != null)
    to_log(LOG_WARNING, "dasLLAMA: no assistant drafter sidecar resolver is registered - require dasllama/dasllama_mtp_gemma (dasllama/dasllama_transformer requires it)\n")
    return ""
}

//! why no backend took the drafter: each registered backend's refusal (`whys`, "<backend>: <why>"), or that none is registered
def mtp_attach_refusal(whys : array<string>) : string
    => (empty(whys) ? "no GPU driver on this build carries an assistant drafter - require dasllama/dasllama_metal_mtp_gemma (dasMetal), dasllama/dasllama_vulkan_mtp_gemma (dasVulkan) or dasllama/dasllama_cuda_mtp_gemma (dasCUDA)"
        : join(whys, "; "))

//! Attach the assistant drafter at `path` to `t` on the backend that serves it: "" attached, else every backend's refusal, logged.
def attach_mtp_drafter_(t : Model; path : string) : string {
    var inscope seats <- mtp_assistant_seats()
    var whys : array<string>
    whys |> reserve(length(seats))
    for (seat in seats) {
        let why = invoke(seat.seams.attach, t, path)
        return "" if (empty(why))
        whys |> push("{seat.name}: {why}")
    }
    let none = mtp_attach_refusal(whys)
    to_log(LOG_WARNING, "dasLLAMA: the assistant drafter {path} is not attached - {none}\n")
    return none
}

//! Attach the assistant drafter that sits beside the model at `model_path` (`mtp_drafter_sidecar_`): its path where it attached,
//! "" where none sits there or every backend refused it (logged)
def attach_mtp_sidecar_(t : Model; model_path : string) : string {
    let side = mtp_drafter_sidecar_(model_path)
    return !empty(side) && empty(attach_mtp_drafter_(t, side)) ? side : ""
}

//! The backend `t`'s assistant drafter is attached on ("" = none)
def private mtp_assistant_backend(t : Model) : string {
    for (name, seams in keys(g_mtp_assistants), values(g_mtp_assistants)) {   //! `attached` only reads: no seam that refuses runs in the walk
        return name if (invoke(seams.attached, t))
    }
    return ""
}

//! An assistant drafter is attached to `t`.
def mtp_assistant_attached(t : Model) : bool => !empty(mtp_assistant_backend(t))

//! Detach `t`'s assistant drafter on the backend it is attached on (none attached: nothing)
def detach_mtp_drafter_(t : Model) {
    let be = mtp_assistant_backend(t)
    if (!empty(be)) {
        invoke(g_mtp_assistants[be].detach)
    }
}

//! `t`'s attached drafter's rounds since its attach (zeros with none attached)
def mtp_drafter_stats_(t : Model) : MtpAssistantStats {
    let be = mtp_assistant_backend(t)
    return empty(be) ? MtpAssistantStats() : invoke(g_mtp_assistants[be].stats)
}

//! The assistant rounds of `sessions` at depth `k` on the backend `t`'s drafter is attached on (`MtpAssistantSeams.rounds`)
def private mtp_assistant_rounds(t : Model; var sessions : array<Session?>; toks : array<int64>; k : int64; var acc : array<int64>) : int64 {
    let be = mtp_assistant_backend(t)
    return invoke(g_mtp_assistants[be].rounds, t, sessions, toks, k, acc)   // nolint:PERF026 — the backend was found in the table
}

//! `t` can run a speculative round: a NextN head of its own, an assistant drafter attached, or a block drafter attached.
def mtp_capable_(t : Model) : bool
    => t.config.n_layer_nextn > 0l || mtp_assistant_attached(t) || mtp_block_attached(t)

//! The refusal of a speculative ask - a scheduler's `mtp`, a round - of `t` loaded with no NextN head (`Model.nextn_ask`) that
//! drafts through nothing: the ask fails naming the knob that left the head out, never a round that drafts nothing
def mtp_head_left_refusal(t : Model) {
    if (!t.nextn_ask && !mtp_capable_(t)) {
        panic("dasLLAMA: speculation is asked of a model loaded without its NextN draft head ({NEXTN_OFF_ASK}): nothing drafts - load it with the head to speculate")
    }
}

//! One speculative round at the configured depth (get_mtp_depth): commits `tok`, returns the
//! accepted draft count a with the accepted drafts in s.mtp_vbatch[1..a]: the k-deep round (`mtp_spec_round_k`) on the active decode
//! override's seats where it owns `t` (`mtp_seats_own`), else on the CPU's.
[hot_path]   // the per-round entry a greedy walk re-enters once per committed token
def mtp_spec_round(t : Model; var s : Session; tok : int64) : int64 {
    let assistant = mtp_assistant_attached(t)
    if (assistant || mtp_block_attached(t)) {   //! a drafter's rounds seam takes a tick's streams: this one as a tick of one
        g_round1_s |> resize(1)
        g_round1_s[0] = unsafe(addr(s))
        g_round1_tok |> resize(1)
        g_round1_tok[0] = tok
        var ran = true
        if (assistant) {
            mtp_assistant_rounds(t, g_round1_s, g_round1_tok, get_mtp_depth(), g_round1_acc)
        } elif (mtp_block_joint_attached(t, g_round1_s)) {
            invoke(g_mtp_block_rounds[g_decode_override_name].rounds, t, g_round1_s, g_round1_tok, mtp_block_depth(get_mtp_depth()), g_round1_acc)   // nolint:PERF026 — mtp_block_joint_attached holds key_exists
        } else {
            ran = false
        }
        g_round1_s[0] = null   // borrowed
        return g_round1_acc[0] if (ran)
    }
    return mtp_spec_round_k(t, s, tok, get_mtp_depth())
}

def register_mtp_seam_override(name : string; fn : MtpSeamOverrideFn) {
    g_mtp_seam_overrides[name] = fn
}

var private g_mtp_seam_declines = 0l

//! Lifetime continuation windows whose seam seat declined on a blob model, leaving the draft head's seam row stale.
def mtp_seam_declines() : int64 => g_mtp_seam_declines

//! "would the metal drivers serve this loaded model?" - the model-level gate, registered at [init] by the module owning the
//! path masks: "" where they serve it, else the first gate that refuses it. Under a Metal mode a refusal fails the load.
typedef MetalServableFn = function<(t : Model) : string>

var private g_metal_servable : MetalServableFn
var private g_metal_servable_set = false

def register_metal_servable(fn : MetalServableFn) {
    g_metal_servable = fn
    g_metal_servable_set = true
}

def metal_model_servable(t : Model) : bool => empty(metal_model_unserved(t))

//! "" where the Metal drivers serve `t`'s shape, else the gate that refuses it
def metal_model_unserved(t : Model) : string
    => g_metal_servable_set ? invoke(g_metal_servable, t) : "no Metal servability gate is registered in this program"

// ===== disk->compute layout hooks (registered by dasllama_layout at [init]) =====

// The layout transforms live in dasllama_layout (which requires this module back for Model/KqFmt);
// the loader reaches them through these hooks. Unset hooks PANIC at first use — a program that
// loads models must require dasllama/dasllama_layout (umbrella + transformer facade both do).

typedef GatherStackFn = function<(t : Model; woff : int64; n, rows, slice_rows : int64; var wq : array<uint8>; var ws : array<uint8>) : void>
typedef GatherStackKqFn = function<(t : Model; fmt : KqFmt; woff : int64; n, rows, slice_rows : int64; var wq : array<uint8>;
                                    var ws : array<uint8>) : void>
typedef GatherStackB32Fn = function<(t : Model; woff : int64; n, rows, slice_rows : int64; var wq : array<uint8>; var ws : array<uint8>) : void>
var private g_layout_gather : GatherStackFn
var private g_layout_gather_kq : GatherStackKqFn
var private g_layout_gather_b32 : GatherStackKqFn
var private g_layout_gather_mx4 : GatherStackB32Fn
var private g_layout_hooks_set = false

def register_model_layout(gs : GatherStackFn; gskq, gsb32 : GatherStackKqFn; gsmx4 : GatherStackB32Fn) {
    g_layout_gather = gs
    g_layout_gather_kq = gskq
    g_layout_gather_b32 = gsb32
    g_layout_gather_mx4 = gsmx4
    g_layout_hooks_set = true
}

//! the per-format gather over `src`'s planes in the file's own order - a job view of the mint, whose offset 0 is the job's
//! `woff`, or a fixture's planes - into the device layout: a q8 region at one row a group and no bias, a superblock or
//! per-32 region unrepacked; no CPU interleave is ever read
[mint_only(description = "this converts a region in the file's own block order into a discrete home's device layout")]
def layout_gather_dispatch(src : Model; f : KqFmt; woff, n, rows, slice_rows : int64; var wq : array<uint8>; var ws : array<uint8>) {
    layout_hooks_check()
    let srows = slice_rows > 0l ? slice_rows : rows
    if (f == KqFmt.q8) {
        invoke(g_layout_gather, src, woff, n, rows, srows, wq, ws)
    } elif (kq_dense_b32(f)) {
        invoke(g_layout_gather_b32, src, f, woff, n, rows, srows, wq, ws)
    } elif (f == KqFmt.mx4) {
        invoke(g_layout_gather_mx4, src, woff, n, rows, srows, wq, ws)
    } else {
        invoke(g_layout_gather_kq, src, f, woff, n, rows, srows, wq, ws)
    }
}

def private layout_hooks_check {
    if (!g_layout_hooks_set) {
        panic("dasLLAMA: layout hooks unset - the program must require dasllama/dasllama_layout")
    }
}

// ===== whole-model GPU residency hook (registered by dasllama_gpu_resident at [init]) =====

// The residency rail requires this module back for Model, so the loader reaches its upload walk
// through this slot. Unset is NORMAL and means no-op: a program that never requires the rail has
// no GPU residency to arm, unlike the layout hooks, which are mandatory and panic.

typedef GpuUploadResidentFn = function<(t : Model) : void>

var private g_gpu_upload_resident : GpuUploadResidentFn

def register_gpu_upload_resident(fn : GpuUploadResidentFn) {
    g_gpu_upload_resident = fn
}

//! the first weight plane of `t` whose format the discrete GPU homes stamp no kernel for (`kq_discrete_unstamped`), named by
//! site and `KqFmt` member; "" where every plane has a stamp
def discrete_unstamped_plane(t : Model) : string {
    return "the token table is {t.emb_fmt}" if (kq_discrete_unstamped(t.emb_fmt))
    return "the classifier is {t.wcls_fmt}" if (!t.config.shared_weights && kq_discrete_unstamped(t.wcls_fmt))
    var why = ""
    for (l in range64(t.config.n_layers)) {
        for (site, f in ["attention q", "attention k", "attention v", "attention o", "FFN gate", "FFN down", "FFN up",
                         "deltanet qkv", "deltanet gate", "deltanet out", "deltanet beta", "deltanet alpha",
                         "expert stack gate", "expert stack up", "expert stack down", "shared expert gate", "shared expert up", "shared expert down"],
                [fmt_at(t.wq_fmt, l), fmt_at(t.wk_fmt, l), fmt_at(t.wv_fmt, l), fmt_at(t.wo_fmt, l), fmt_at(t.w1_fmt, l),
                 fmt_at(t.w2_fmt, l), fmt_at(t.w3_fmt, l), fmt_at(t.dnqkv_fmt, l), fmt_at(t.dngate_fmt, l),
                 fmt_at(t.dnout_fmt, l), fmt_at(t.dnbeta_fmt, l), fmt_at(t.dnalpha_fmt, l),
                 fmt_at(t.we1_fmt, l), fmt_at(t.we3_fmt, l), fmt_at(t.we2_fmt, l), fmt_at(t.wsh1_fmt, l), fmt_at(t.wsh3_fmt, l), fmt_at(t.wsh2_fmt, l)]) {
            if (empty(why) && kq_discrete_unstamped(f)) {
                why = "the {site} plane of layer {l} is {f}"
            }
        }
        return why if (!empty(why))
    }
    return ""
}

def gpu_upload_resident(t : Model) {
    let unstamped = moe_gpu_tier_installed() ? discrete_unstamped_plane(t) : ""
    if (!empty(unstamped)) {
        panic("dasLLAMA: a discrete GPU home is armed and the model cannot load on it - {unstamped}, a format the Vulkan and CUDA homes stamp no kernels for; the CPU does not serve a model in a GPU home's place")
    }
    if (g_gpu_upload_resident == null) {
        // A tier CAN arm without the rail — a program may require dasllama/dasllama_math_vulkan
        // directly without the umbrella (which carries both the tier and the rail). Silently skipping
        // the upload would leave a model the tier believes it serves with nothing on the device.
        if (moe_gpu_tier_installed()) {
            panic("dasLLAMA: a GPU tier is installed but no residency rail registered - the program must require dasllama/dasllama_gpu_resident")
        }
        return
    }
    invoke(g_gpu_upload_resident, t)
}

// ===== the GPU-flavor bake plan record (Model.vkplan's element; built by dasllama_gpu_resident) =====

//! One baked gather of a discrete home's plan: what it gathers (a format, an element offset, a row length, rows) and where its
//! quant and scale bytes sit in Model.vkblob. The slice walk finds an entry by what it gathers.
struct VkPlanEntry {
    fmt : int64   //! a format's slot, 64 bits wide so the stored record holds no padding byte
    woff : int64
    n : int64
    rows : int64
    wq_off : int64
    wq_bytes : int64
    ws_off : int64
    ws_bytes : int64
}

def register_batch_decode_override(name : string; fn : BatchDecodeOverrideFn) {
    g_batch_decode_overrides[name] = fn
}

//! Activate a registered whole-decode override by name ("" deactivates). The batch twin
//! registered under the same name (if any) activates alongside — a name with only the
//! single-stream form keeps eval_batch_ on the CPU path. false = unknown name.
def select_decode_override(name : string) : bool {
    if (!empty(name) && !key_exists(g_decode_overrides, name)) {
        to_log(LOG_ERROR, "dasLLAMA: unknown decode override `{name}`\n")
        return false
    }
    set_mtp_home_discrete(false)   // the home that sets it selects first
    if (empty(name)) {
        g_decode_override_name = ""
        g_batch_decode_override_name = ""
        return true
    }
    g_decode_override = g_decode_overrides[name]
    g_decode_override_name = name
    if (key_exists(g_batch_decode_overrides, name)) {
        g_batch_decode_override = g_batch_decode_overrides[name]
        g_batch_decode_override_name = name
    } else {
        g_batch_decode_override_name = ""
    }
    return true
}

//! The armed batch-decode override, or none — eval_batch_ (dasllama_batch) dispatches through these
//! two rather than the registry going public.
var private g_batch_same_slab = false
var private @scratch g_batch_same_rows : array<int64>   //! the same-slab step's groups: a group's row count each, its rows after the group before's

def set_batch_same_slab(on : bool) {
    g_batch_same_slab = on
}

def batch_same_slab() : bool => g_batch_same_slab

//! The same-slab step's groups (`ARCHITECTURE_GPU_MTP.md#batch-same-slab`): group g is `nr[g]` consecutive positions of one session, its
//! rows right after group g - 1's - one group a speculating stream of a joint verify. The step reads them under `set_batch_same_slab`
def set_batch_same_groups(nr : array<int64>) {
    g_batch_same_rows |> resize(long_length(nr))
    for (dst, src in g_batch_same_rows, nr) {
        dst = src
    }
}

def batch_same_group_count() : int64 => long_length(g_batch_same_rows)

def batch_same_group_rows(g : int64) : int64 => g_batch_same_rows[g]

def batch_decode_override_armed() : bool => !empty(g_batch_decode_override_name)

def batch_decode_override_invoke(t : Model; var ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64) : bool =>
    invoke(g_batch_decode_override, t, ws, sessions, nrows)

def active_decode_override : string => g_decode_override_name

//! Is a whole-prefill/decode override registered under `name`? (Apple builds register "metal"
//! at [init]; other platforms have none.)
def has_prefill_override(name : string) : bool => key_exists(g_prefill_overrides, name)

// CPU batched prefill above this length on a Metal-capable build is a measurement hazard, not a
// serving path — days of profiling time went to tools silently CPU-prefilling. forward_prefill_body
// PANICS there unless the caller declares CPU intent (the API below or DASLLAMA_CPU_PREFILL=1).
let CPU_PREFILL_PANIC_NPOS = 32l

//! Whether this process declared CPU prefill on purpose: the lever (`allow_cpu_prefill`, `set_cpu_prefill`), else
//! ``DASLLAMA_CPU_PREFILL``; `cpu_prefill_pin` / `restore_cpu_prefill` put a declaration back
[lever(name = cpu_prefill)]
def cpu_prefill_allowed() : bool => g_env_engine.cpu_prefill

//! Declare that this process runs CPU prefill ON PURPOSE — disarms the Metal-capable-build panic
//! on batched prefills longer than ``CPU_PREFILL_PANIC_NPOS`` tokens. ``DASLLAMA_CPU_PREFILL=1``
//! is the no-recompile equivalent (the test rail exports it).
def allow_cpu_prefill(on : bool = true) {
    set_cpu_prefill(on)
}

//! a routed layer's slot in the device's router plane ends on its shared expert's gate row
def router_gate_row(c : Config) : bool => c.n_ff_shexp > 0l && c.moe_shexp_gated

//! the rows of one routed layer in the device's router plane: its experts' rows, and the shared expert's gate row where it is gated
def router_plane_rows(c : Config) : int64 => c.n_expert + (router_gate_row(c) ? 1l : 0l)

//! where layer `l`'s rows start in `Model.router16blob`, `l` the model's layer index: a slot a layer past the dense lead
def router_half_at(c : Config; l : int64) : int64 => (l - c.n_layer_dense_lead) * router_plane_rows(c) * c.dim

// The blob-only tripwire: a metal-flavor (blob-only) model carries no planar CPU planes — any
// CPU inference against it is a wiring bug, never a fallback. (The gather paths — embed_row,
// PLE — read the blob directly and stay legal.)
def blob_only_panic(t : Model; what : string) {
    if (t.metal_blob) {
        panic("dasLLAMA: CPU {what} on a blob-only metal-flavor model - serve it on the GPU (set_metal_mode / fix the declined gate) or load the CPU-flavor image (metal mode off at load_model)")
    }
    if (t.planes_trimmed) {
        // the resident overrides serve only sessions in the ARMED mirror codec (f16 default)
        panic("dasLLAMA: CPU {what} on a planes-trimmed model (a GPU home's lane, or a gguf streamed onto the device: no weight plane is on the host) - the resident driver must serve it: create the session in the armed mirror codec (KVDtype.f16 by default), and a model whose slot is dropped is re-armed first (gpu_slot_rearm); the CPU does not serve in its place")
    }
}

def has_decode_override(name : string) : bool => key_exists(g_decode_overrides, name)

//! Drops the decode override `name` and every seat registered under its name - the batched step, the token-table gather
//! gates, the speculative round's seats - deselecting it first where it is the active one
def unregister_decode_override(name : string) {
    if (g_decode_override_name == name) {
        select_decode_override("")
    }
    g_decode_overrides |> erase(name)
    g_batch_decode_overrides |> erase(name)
    g_embed_dev_decode_gates |> erase(name)
    g_embed_dev_batch_gates |> erase(name)
    g_mtp_seam_overrides |> erase(name)
    g_mtp_draft_overrides |> erase(name)
    g_mtp_verify_overrides |> erase(name)
    g_mtp_verify_rows_overrides |> erase(name)
    g_mtp_rollback_overrides |> erase(name)
    g_mtp_cold_overrides |> erase(name)
    g_mtp_seat_owners |> erase(name)
}

//! How the Metal pipeline engages — ONE knob for all three GPU paths (prefill, single-stream
//! decode, batched decode). Asked for, the Metal home serves the bulk or the load or the call fails naming the reason.
enum MetalMode {
    off             //!< CPU loops only (deselects the "metal" overrides)
    required        //!< the Metal home serves: a model it cannot take fails the load, a capability decline panics
}

var private g_metal_mode = MetalMode.off

//! Select how the Metal pipeline engages (see `MetalMode`). `required` pins the row-major
//! "portable" kernel backend (call this BEFORE `load_model`, or the ARM repack backend interleaves
//! weights at load), activates the "metal" overrides, and panics on a build without them.
def set_metal_mode(mode : MetalMode) {
    if (mode == MetalMode.off) {
        select_prefill_override("")
        select_decode_override("")
        g_metal_mode = mode
        return
    }
    if (!has_prefill_override("metal") || !has_decode_override("metal")) {
        panic("dasLLAMA: metal mode `required`, but the metal overrides are not registered (non-Apple build or dasMetal missing)")
    }
    pin_kernel_backend("portable")
    select_prefill_override("metal")
    select_decode_override("metal")
    g_metal_mode = mode
}

//! the Metal mode a load and a step read: `set_metal_mode`'s, and `off` inside `with_cpu_home_`, where no GPU home is asked
def get_metal_mode : MetalMode => cpu_flavor_pinned() ? MetalMode.off : g_metal_mode

// set by an override that ALSO produced this position's logits; reset before every invocation
var private g_decode_logits_done = false

//! A whole-decode override that computed s.logits itself (final norm + classifier on its device), or landed the
//! row's pick in their place (`Session.pick_ready`), calls this from inside its forward — forward() then skips the
//! CPU final-norm/classifier step.
def decode_override_logits_done {
    g_decode_logits_done = true
}

// the batch twin — reset before every eval_batch_ invocation
var private g_batch_decode_logits_done = false

//! A batch-decode override that filled EVERY sessions[i].logits itself, or landed a row's pick in its place
//! (`Session.pick_ready`), calls this from inside its forward — eval_batch_ then skips the CPU
//! final-norm/classifier/scatter step (suppress pins and the n_past advance still run there).
def batch_decode_override_logits_done {
    g_batch_decode_logits_done = true
}

//! eval_batch_ arms the flag before dispatching and reads it after — the driver lives in
//! dasllama_batch, the registry here, so the flag is reached through these two instead of going public.
def batch_decode_logits_reset {
    g_batch_decode_logits_done = false
}

def batch_decode_logits_done() : bool => g_batch_decode_logits_done

//! Build one position's RoPE cos/sin row into caller arrays — bit-identical to the row forward()
//! hands the decode override (an encode-ahead driver pre-builds the NEXT position's row; the
//! global-rope class only — dual-rope configs pre-build the swa row with the twin below).
def public build_decode_rope_row(t : Model; pos : int64; @scratch var cos_tab, sin_tab : array<float>) {
    let c = t.config
    build_rope_table(cos_tab, sin_tab, t, c.rope_freq_base, c.rope_freq_scale, pos, 1l,
                     c.rope_dim > 0l ? c.rope_dim : c.head_size, true)
}

//! The sliding class's row (dual-rope configs) — bit-identical to forward()'s swa row build.
def public build_decode_rope_row_swa(t : Model; pos : int64; @scratch var cos_tab, sin_tab : array<float>) {
    let c = t.config
    let swa_hs = c.head_size_swa > 0l ? c.head_size_swa : c.head_size
    build_rope_table(cos_tab, sin_tab, t, c.rope_freq_base_swa, c.rope_freq_scale_swa, pos, 1l,
                     swa_hs, !c.rope_ff_global_only)
}

//! The copyable hot-path block pointers, resolved onto the Model at load and called per layer.
struct ArchBlocks {
    std_chain : bool              // OPT-IN: attention AND ffn are the standard chain (attention_std_*, ffn_*_decode) the decode span replaces whole - a custom block never rides it
    attn_decode : AttnDecodeFn
    ffn_decode : FfnDecodeFn
    attn_prefill : AttnPrefillFn
    ffn_prefill : FfnPrefillFn
    // eval_batch gate: attention is the std QKV/RoPE/causal shape (attention_std_prefill), so the
    // batched-decode worker applies. An arch registering custom attention sets this false and
    // names its own batched layer in attn_batch, or eval_batch falls back to per-row forward().
    attn_is_std : bool = true
    attn_batch : AttnBatchFn
    // Metal gate: the FFN is the plain dense gated pair (ffn_dense_*). Block sets that route
    // experts (or MAY, per file — gemma4) set this false and the GPU drivers decline `graph`.
    ffn_is_dense : bool = true
    // the residual's shape is the arch's: pre_stack_* runs after the embedding lands in x / x_b (null = nothing),
    // final_norm replaces the output_norm rmsnorm into xb (null = rms_at(rms_final_off)) - qwen4exp binds both
    pre_stack_decode : PreStackDecodeFn
    pre_stack_prefill : PreStackPrefillFn
    final_norm : FinalNormFn
}

//! One lattice format's planes on a Model: the quant plane, the scale plane, and the grp<mr>
//! interleave the load repacked them to (read only under `kq_repacked`; 0 until the load freezes it).
struct KqPlanes {
    q : array<uint8>
    s : array<uint8>
    mr : int64
}

//! The whole model. `fblob` holds the fp32 embedding + norm weights; the big 2D weights live in
//! exactly one of wblob (fp32) / qblob+qscales (Q8) per `quant`. A Q8 load of
//! a q8 token table (emb_q8) drops the fp32 table: rows read qblob; tied (cls_q8), the classifier reads it too.
struct Model {
    config : Config = Config()
    arch : string = ""              // GGUF general.architecture, resolved at load — drives the chat template
    chat_template_str : string = "" // GGUF tokenizer.chat_template (verbatim Jinja source, "" if absent) — sniffed, never executed
    tok : Tokenizer = Tokenizer()   // tokenizer loaded alongside the weights (unset unless loaded via load_model)
    blocks : ArchBlocks = ArchBlocks()   // per-arch attention/ffn kernels, resolved from the registry at load
    // fp32 aux: embedding + norms
    fblob : array<float>
    tok_emb_off : int64
    rms_att_off : int64
    rms_ffn_off : int64
    rms_final_off : int64
    // Gemma2 post-norms (extra RMSNorm after attn-out and after FFN-out); offsets valid only
    // when config.pre_post_norm, otherwise unused
    rms_post_att_off : int64
    rms_post_ffn_off : int64
    // Qwen3 QK-norm weights (one head_size(l) vector per layer); per-layer offsets valid only when
    // config.qk_norm (sizes differ per layer class on gemma4, so these are arrays not strides)
    rms_q_offs : array<int64>
    rms_k_offs : array<int64>
    // gemma4: a max-head-size vector of 1.0s (the weightless V-norm reuses rms_batch), and the
    // per-layer layer_output_scale scalars — both in fblob, valid per the config flags
    rms_ones_off : int64
    out_scale_off : int64
    // token ids whose logits pin to -inf after the classifier (gemma4 suppress_tokens); empty = none
    suppress : array<int64>
    // gemma-4 E-series cross-layer KV sharing: per-layer KV SOURCE (== l for own-KV layers; an
    // earlier layer for shared layers, which carry no attn_k/attn_v of their own). Filled by
    // layout_offsets; kv_row_prefix aliases a shared layer's slot onto its source's.
    kv_src : array<int64>
    // gemma-4 E-series per-layer embeddings (PLE) — offsets valid only when config.n_embd_per_layer > 0.
    // The token table (linear, gathered per token — NOT repacked) + the per-layer gate/proj live
    // in the big-weight planes; the fp32 model-proj + the two norm families live in fblob.
    ple_emb_off : int64     // qblob: Q8 per_layer_token_embd, linear [vocab x (ple*layers)]
    ple_model_off : int64   // fblob: fp32 per_layer_model_proj [dim x (ple*layers)]
    ple_pnorm_off : int64   // fblob: fp32 per_layer_proj_norm [ple]
    ple_post_off : int64    // fblob: fp32 per_layer_post_norm, layers x dim
    //! per layer: inp_gate [dim -> ple] and proj [ple -> dim] in their tags' planes (`ple_plane`), or in fblob under the f32 marks
    ple_gate_offs : array<int64>
    ple_proj_offs : array<int64>
    @exact_size ple_gate_fmt : array<KqFmt>   //! per layer, the file's format (empty = q8 everywhere)
    @exact_size ple_proj_fmt : array<KqFmt>
    ple_gate_f32 : bool = false   //! every inp_gate ships F32: the rows stay the file's f32 in fblob
    ple_proj_f32 : bool = false   //! every proj ships F32, the same
    // per-layer KV-ROW prefix (Σ layer_kv_dim of prior layers), filled by layout_offsets — makes
    // kv_cache_off O(1). seq_len-INDEPENDENT on purpose: tests cap seq_len after load, so the cache
    // offset multiplies by the live value at call time, never a baked one
    kv_row_prefix : array<int64>
    // big 2D weights — exactly one representation populated per `quant`
    wblob : array<float>
    qblob : array<int8>
    qscales : array<float>
    // wscale_f16 rail: the Q8 weight-scale plane as raw binary16 halfwords — upstream byte
    // parity (34 vs 36 B per 32 weights), written by the mint; exactly one of qscales/qscales16
    // is populated for a q8 model.
    qscales16 : array<uint16>
    wscale_f16 : bool = false
    // Metal-flavor blob rail (blob-only .dlim): q8 weights as 34-byte q8_0 blocks populated
    // INSTEAD of qblob + qscales/qscales16 (blob byte = (off/32)*34); k4s/k5s hold 16B compact
    // scale strips, k6s the GPU split form. CPU inference on a blob-only model PANICS.
    mblob : array<uint8>
    metal_blob : bool = false
    // P3-trimmed image: the big CPU weight families are EMPTY (GPU-resident consumers only);
    // embed reads embq/embs (device layout), re-gathers must slice from vkblob, CPU fallbacks fail closed
    planes_trimmed : bool = false
    //! the NextN head ask the load that built this model ran under (`nextn_head_`): a re-parse of its source
    //! (`gguf_live_rearm`) runs under it, and a speculative ask of it refuses by it. Not serialized - an image's lane
    //! (`-nohead`) and identity carry the ask, and a mapped image takes the ask its identity matched
    nextn_ask : bool = true
    // Native-MXFP4 expert stacks (valid when experts_mx4): the routed we1/we2/we3 stacks live here
    // as RAW disk bits (packed nibbles + E8M0 scale bytes) instead of qblob, halving resident size
    // and decode traffic vs the old MXFP4->Q8 transcode (and dropping its requant error).
    mxq : array<uint8>
    mxs : array<uint8>
    experts_mx4 : bool = false
    // gemma-4 E-series: per_layer_model_proj kept in its native BF16 halfwords — half the
    // per-token read; dot_bf16 widens by the exact bit shift, so the math matches the fp32
    // expand bit-for-bit. ple_model_off indexes bf16blob when set, fblob otherwise.
    bf16blob : array<uint16>
    ple_model_bf16 : bool = false
    // a discrete home's per_layer_model_proj: f16 rows [(ple*layers) x dim] minted once off the file's rows, the one form the
    // device's token GEMV and window tile both read; ple_model_off indexes it under ple_model_f16, and the host reads none of it
    ple16blob : array<uint16>
    ple_model_f16 : bool = false
    router16blob : array<uint16>
    router_f16 : bool = false   //! the router rows ride `router16blob` alone, in the device plane's layout (`router_half_at`): `router_off` and `shexp_gate_off` are -1
    router_fmt : array<KqFmt>   //! a routed layer's router format where the file quantizes the router and the Metal blob keeps it as stored (`router_kq`); empty elsewhere
    router_offs : array<int64>  //! ... and the layer's slot in that format's planes: the experts' rows, then the gate row (-1 = a layer with no router)
    // the indexer's projection rows as halves on the Vulkan home and in the Metal blob, a slot an indexer layer: its key rows, then its query heads' rows
    qsa16blob : array<uint16>
    // Native K-quant planes, by int(KqFmt), valid when kquant_native; the matching *_fmt tag says which pair a weight indexes.
    @safe_when_uninitialized kq : KqPlanes[KQ_FMT_COUNT]
    // the q51 tier's plane pair, per 32-BLOCK: 20B nibbles+qh / 4B f16 d+m (never repacked)
    q51q : array<uint8>
    q51s : array<uint8>
    // the iq4nl32 tier's plane pair, per 32-BLOCK: 16B nibbles / 2B f16 d
    iq4nl32q : array<uint8>
    iq4nl32s : array<uint8>
    q4032q : array<uint8>
    q4032s : array<uint8>
    q5032q : array<uint8>
    q5032s : array<uint8>
    mlx4q : array<uint8>
    mlx4s : array<uint8>
    mlx8q : array<uint8>
    mlx8s : array<uint8>
    mlx4bq : array<uint8>
    mlx4bs : array<uint8>
    mlx8bq : array<uint8>
    mlx8bs : array<uint8>
    mlx6bq : array<uint8>
    mlx6bs : array<uint8>
    q20q : array<uint8>
    q20s : array<uint8>
    q10q : array<uint8>
    q10s : array<uint8>
    kquant_native : bool = false
    // kq stage 4: the kq planes were repacked at load into the active backend's grp<mr> layout.
    // From then on every kq matmul MUST run the backend slots — disk-order portable kernels would
    // read garbage — and embed_row gathers rows through the grp layout too.
    kq_repacked : bool = false
    mx4_repacked : bool = false   // the mint laid the q8 planes in the CPU backend's interleave (mx4 stacks laneq when present — no GPU carry)
    // per-layer weight format tags (KqFmt; empty = all q8). Filled by detect_kq_formats before
    // layout_offsets so the layout walks each tensor into its format's cursor.
    wq_fmt : array<KqFmt>
    wk_fmt : array<KqFmt>
    wv_fmt : array<KqFmt>
    wo_fmt : array<KqFmt>
    w1_fmt : array<KqFmt>
    w2_fmt : array<KqFmt>
    w3_fmt : array<KqFmt>
    // MoE routed expert stacks — one tag per (layer, kind); the whole 3D stack is one tensor,
    // so every expert slice of a layer shares its tag (empty = all q8, like the arrays above)
    we1_fmt : array<KqFmt>
    we2_fmt : array<KqFmt>
    we3_fmt : array<KqFmt>
    //! deltanet projection tags (recurrent layers; empty = all q8) - the file's format on every
    //! load, one plane per tag; beta/alpha carry their own (q8 where they ship F32, dn_ba_f32)
    dnqkv_fmt : array<KqFmt>
    dngate_fmt : array<KqFmt>
    dnout_fmt : array<KqFmt>
    dnbeta_fmt : array<KqFmt>
    dnalpha_fmt : array<KqFmt>
    wcls_fmt : KqFmt = KqFmt.q8
    emb_fmt : KqFmt = KqFmt.q8
    //! the site scale a plane carries beside its blocks (NVFP4's per-tensor scale, the file's `<tensor>.scale`), keyed by
    //! `site_scale_key`: the matmul epilogues multiply their rows by it, never the plane; a plane with no entry scales by one
    site_scale : table<int64; float>
    //! a routed stack's per-expert scales (NVFP4's `ffn_*_exps.scale`, one an expert) keyed by the stack's plane offset: the
    //! rare rail's lanes read them as a pointer, the table above holds the same values under each expert's own offset
    exps_scale : table<int64; array<float>>
    // gemma4 E-series PLE token table (per_layer_token_embd) — gather-only (whole superblock-
    // aligned rows dequant per token), never repacked, never matmul'd; kq tag = native planes
    ple_emb_fmt : KqFmt = KqFmt.q8
    // Attention projections use PER-LAYER offsets — tensor shapes differ per layer class on gemma4
    // (SWA 16Q/8KV heads of 256 vs global 16Q/1KV of 512); uniform arches fill the flat strides.
    // wv_offs[l] = -1 marks a layer with no attn_v tensor (V reuses the pre-norm K projection).
    wq_offs : array<int64>
    wk_offs : array<int64>
    wv_offs : array<int64>
    wo_offs : array<int64>
    // dense FFN weights — PER-LAYER offsets (gemma-4 E2B varies the FFN width by layer: 6144 for
    // layers 0-14, 12288 for 15-34, the elastic MatFormer sub-model). Uniform arches fill these with
    // a flat stride. ffn_w[l] = layer l's FFN width (empty = uniform config.hidden_dim); layer_hidden(t, l).
    w1_offs : array<int64>
    w2_offs : array<int64>
    w3_offs : array<int64>
    ffn_w : array<int64>
    // MoE (valid when config.n_expert > 0; the dense w1/w2/w3 regions are not allocated then).
    // Router matrices + shared-expert gate vectors are small fp32 -> fblob; the routed expert
    // stacks (expert-major within each layer) and the shared-expert 2D weights -> big-weight blob
    router_off : int64      // fblob: layers x n_expert x dim
    shexp_gate_off : int64  // fblob: layers x dim (one sigmoid-gate vector per layer)
    // gemma4 MoE (valid when config.moe_dense_shexp): the custom router's learned per-channel input
    // scale + the per-expert down-output scale, plus the routed branch's sandwich norms. The dense
    // parallel shared expert reuses the w1/w2/w3 offsets (allocated even though n_expert > 0). All fblob.
    moe_router_scale_off : int64  // ffn_gate_inp.scale:  layers x dim
    moe_down_scale_off : int64    // ffn_down_exps.scale: layers x n_expert
    rms_pre_ffn2_off : int64      // pre_ffw_norm_2  (routed pre-norm):  layers x dim
    rms_post_ffn1_off : int64     // post_ffw_norm_1 (dense post-norm):  layers x dim
    rms_post_ffn2_off : int64     // post_ffw_norm_2 (routed post-norm): layers x dim
    // gpt-oss MoE biases (fblob, valid per the config.moe_*_bias flags): router logits bias +
    // per-expert gate/down/up biases (expert-major within each layer, like the we* stacks)
    router_b_off : int64    // fblob: layers x n_expert
    // DeepSeek-V3/glm4moe expert-selection bias (fblob, valid when config.moe_exp_probs; dense-lead slots unused)
    exp_probs_off : int64   // exp_probs_b.bias: layers x n_expert
    web1_off : int64        // ffn_gate_exps.bias: layers x n_expert x n_ff_exp
    web2_off : int64        // ffn_down_exps.bias: layers x n_expert x dim
    web3_off : int64        // ffn_up_exps.bias:   layers x n_expert x n_ff_exp
    // gpt-oss per-head attention-sink logits (fblob, valid when config.attn_sinks)
    sinks_off : int64       // fblob: layers x n_heads
    // PER-LAYER offsets (expert e of layer l at offs[l] + e*ege): a Q4_K_M file mixes expert-stack
    // formats across layers (ffn_down_exps Q6_K on some), so each layer's stack takes its own
    // format's plane cursor. Kind-major regions preserved (all we1 layers, then we2, then we3).
    we1_offs : array<int64>   // ffn_gate_exps: per layer, n_expert x (dim x n_ff_exp)
    we2_offs : array<int64>   // ffn_down_exps: per layer, n_expert x (n_ff_exp x dim)
    we3_offs : array<int64>   // ffn_up_exps:   per layer, n_expert x (dim x n_ff_exp)
    wsh1_off : int64        // ffn_gate_shexp: layers x (dim x n_ff_shexp)
    wsh2_off : int64        // ffn_down_shexp: layers x (n_ff_shexp x dim)
    wsh3_off : int64        // ffn_up_shexp:   layers x (dim x n_ff_shexp)
    wsh1_fmt : array<KqFmt>     //! the shared expert's gate plane format per layer, beside its q8 transcode (q8 where the file's is not a K-quant the dense rail serves; an empty table = q8 alone)
    wsh2_fmt : array<KqFmt>     //! ... its down plane's
    wsh3_fmt : array<KqFmt>     //! ... its up plane's
    wshk1_offs : array<int64>   //! the shared expert's K-quant gate plane offset per layer (-1 = none)
    wshk2_offs : array<int64>   //! ... its down plane's
    wshk3_offs : array<int64>   //! ... its up plane's
    wcls_off : int64
    //! a tied q8 table that loads an output layer: the classifier reads it in qblob at wcls_off (repacked)
    cls_q8 : bool = false
    //! a q8 token table: no fp32 rows in fblob, the embed dequants its rows at emb_q8_off - a Q8_0 table, or a
    //! tied table no K-quant plane carries minted as q8 (cls_q8 implies it)
    emb_q8 : bool = false
    emb_q8_off : int64   //! cls_q8: wcls_off, the classifier's plane is the one copy (`embed_q8_row`)
    emb_kq_off : int64 = -1l   //! an untied K-quant token table's offset in emb_fmt's planes (the tied table is the classifier's plane at wcls_off)
    quant : QuantMode
    rope_freqs : array<float>   // per-pair RoPE scaling (Llama-3.1 NTK-by-parts); empty = none
    // QKV projection biases (Qwen2) — fp32, per layer (q: layers×dim, k/v: layers×kv_dim);
    // empty unless config.attn_qkv_bias
    bq : array<float>
    bk : array<float>
    bv : array<float>
    // attention output-projection bias (gpt-oss) — fp32, layers×dim; empty unless config.attn_out_bias
    bo : array<float>
    // qwen35 deltanet per-layer weights: big-blob offsets on recurrent layers, -1 on attention layers
    dnqkv_offs : array<int64>   // attn_qkv (fused [q ; k ; v] rows): dim x dn_conv_dim
    dngate_offs : array<int64>  // attn_gate (the z gate): dim x ssm_d_inner
    dnbeta_offs : array<int64>  // ssm_beta: dim x ssm_dt_rank
    dnalpha_offs : array<int64> // ssm_alpha: dim x ssm_dt_rank
    dnout_offs : array<int64>   // ssm_out: ssm_d_inner x dim
    // ... and the fp32 smalls (fblob, flat per-layer strides; attention layers' slots stay zero)
    dn_conv_off : int64         // ssm_conv1d: layers x (d_conv x conv_dim), taps contiguous per channel
    dn_dt_off : int64           // ssm_dt.bias: layers x dt_rank
    dn_a_off : int64            // ssm_a (= -exp(A_log), precomputed on disk): layers x dt_rank
    dn_norm_off : int64         // ssm_norm (gated out-norm weight, shared across heads): layers x d_state
    // ssm_beta/ssm_alpha ride the DISK type: quantized files keep them in their tag's plane
    // (dnbeta/dnalpha_offs above); F32 files (35B-A3B) keep them fp32 in fblob and matmul fp32
    dn_ba_f32 : bool = false
    dn_betaf_off : int64        // fblob: layers x (dim x dt_rank), valid when dn_ba_f32
    dn_alphaf_off : int64
    // qwen3next-layout file (detected via fused ssm_ba): v-indexed tensors ship in HF GROUPED
    // v-head order; the loader permutes them to the TILED order the kernels (and qwen35 files) use
    dn_grouped : bool = false
    // MTP/NextN extras (config.n_layer_nextn == 1). The draft block's standard attention/FFN
    // tensors ride the per-layer arrays above at index n_layers; only the nextn-specific ones
    // need their own slots. -1 = absent; mtp_headnorm_off falls back to rms_final_off.
    mtp_ehproj_off : int64 = -1     // nextn.eh_proj (quant plane): 2*dim -> dim
    mtp_ehproj_fmt : KqFmt = KqFmt.q8
    mtp_enorm_off : int64 = -1      // fblob: nextn.enorm (token-embedding RMS weight), dim
    mtp_hnorm_off : int64 = -1      // fblob: nextn.hnorm (trunk-hidden RMS weight), dim
    mtp_headnorm_off : int64 = -1   // fblob: nextn.shared_head_norm, dim (-1 = output_norm)
    // under hyper-connections the draft head carries the WIDE residual (hnorm is hc x dim) and
    // collapses it through its own head mixer before the classifier
    mtp_hc_head_norm_off : int64 = -1   // fblob: nextn.hc_head_norm, hc x dim
    mtp_hc_head_down_off : int64 = -1   // q8: [low_rank x hc_dim]
    mtp_hc_head_up_off : int64 = -1     // q8: [hc_dim x low_rank]
    // qwen4exp hyper-connections (config.hyper_conn). Per layer TWO mixer sites, attn (0) then ffn
    // (1), indexed (l * 2 + site): the grouped norm gammas and the f32 inject matrices in fblob,
    // the low-rank down/up pair on the q8 plane. The head mixer (no inject) replaces output_norm.
    hc_norm_off : int64 = -1        // fblob: sites x (hc x dim), the converter's folded (1 + w)
    hc_inject_off : int64 = -1      // fblob: sites x (hc x (hc x dim)) - one hc_dim row per stream
    hc_down_offs : array<int64>     // q8: per site [low_rank x hc_dim]
    hc_up_offs : array<int64>       // q8: per site [hc_dim x low_rank]
    hc_head_norm_off : int64 = -1   // fblob: hc x dim
    hc_head_down_off : int64 = -1   // q8: [low_rank x hc_dim]
    hc_head_up_off : int64 = -1     // q8: [hc_dim x low_rank]
    hc_down_fmt : array<KqFmt>      //! the down planes' tags by site (`hc_site_fmts`); empty = q8 throughout
    hc_up_fmt : array<KqFmt>        //! the up planes' tags by site
    ple_kv_fmt : array<KqFmt>       //! the n-gram key and value projections' tags; empty = q8
    // qwen4exp PLE n-gram side input (config.ple_layer >= 0): the hash table stays in its DISK
    // block form and is gathered per token (ple_head_dim elements per row); the two projections
    // ride the q8 plane, the three grouped norms and the conv taps are fblob
    ngram_tab : array<uint8>        // per_layer_token_embd raw rows: ngram_rows x ngram_row_bytes
    ngram_type : int = 0            //! the table's GGML type (IQ4_NL / Q8_0 / F8_E4M3 / F16 / BF16 / F32 decode)
    ngram_rows : int64 = 0
    ngram_row_bytes : int64 = 0
    ngram_shard_rows : int64 = 0    //! an `GGML_TYPE_NGRAM_A4G32` table's rows a shard (each shard its codes, scales, biases)
    ngram_scale : float = 1.0       //! an `GGML_TYPE_F8_E4M3` table's one scale (the file's `per_layer_token_embd.scale`), on every gathered row
    ngram_map : void?               //! the mapped file a snapshot's table views for the model's life; null where the table is owned or the image's
    ngram_map_bytes : uint64
    ple_mult : array<uint64>        // ple.layer_multipliers: one per n-gram position
    ple_head_off : array<int64>     // ple.head_offsets: first row of head h
    ple_head_vocab : array<int64>   // ple.head_vocab_sizes: rows of head h (the modulus)
    ple_key_off : int64 = -1        // q8: [hc_dim x (heads x head_dim)]
    ple_val_off : int64 = -1        // q8: [dim x (heads x head_dim)]
    ple_nkey_off : int64 = -1       // fblob: hc x dim
    ple_nquery_off : int64 = -1     // fblob: hc x dim
    ple_nconv_off : int64 = -1      // fblob: hc x dim
    ple_conv_off : int64 = -1       // fblob: (hc x dim) x conv_kernel, taps contiguous per channel
    // qwen4exp QSA indexer (config.indexer_n_head > 0): f32 in fblob, attention layers only
    idx_q_offs : array<int64>       // per layer [ (n_head x head_size) x dim ], -1 on recurrent layers and in an image whose home reads the halves (`qsa16blob`)
    idx_k_offs : array<int64>       // per layer [ head_size x dim ], -1 where idx_q_offs is
    idx_qn_offs : array<int64>      // per layer [head_size], -1 on recurrent layers: the indexer layers' mark
    idx_kn_offs : array<int64>      // per layer [head_size]
    qsa_ratio : array<int64>        // {arch}.attention.compress_ratios per layer (0 = dense)
    // vulkan-flavor bake (dasllama_image): the GPU walk's gathered device-layout planes + the
    // walk-order plan. Empty on planar/metal flavors (empty planes never save); borrowed
    // views on a flavor load — the generic finalizer walk covers both.
    vkblob : array<uint8>
    vkplan : array<VkPlanEntry>
    // trimmed-flavor token table: the table's quant and scale planes in the home's device layout (`dev_rows_bytes`),
    // which the device placement copies and the host embed decodes (`kq_dev_row_f32`); a tied table's pair is a
    // view of the classifier's baked entry in the mapped `vkblob`, stored once.
    @exact_size embq : array<uint8>
    @exact_size embs : array<uint8>
    // prepared-model image backing (dasllama_image): when set, every locked array field above
    // is a borrowed VIEW into this image (zero-copy) and the finalizer below releases it.
    // Both fields are skipped by the image save/load field walk.
    image_map : void?
    image_bytes : uint64
}

//! the router rows ride their file format's planes (`Model.router_fmt`, `router_offs`), as a pack that quantizes the router stores
//! them: no `fblob` row and no `router16blob` half holds one
def router_kq(t : Model) : bool => !empty(t.router_offs)

// ===== prepared-image backing =====

// A carrier's planes borrow either a mapped .dlim or a chunk this process built. Owned chunks
// live here, keyed by the ALIGNED base image_map holds, so telling the two apart is one lookup
// and no carrier needs a second field: a miss means "mapping".
var private g_image_chunks : table<uint64; array<uint8>>

def private ptr_key(p : void?) : uint64 => unsafe(reinterpret<uint64>(p))

//! Allocate an image chunk of `bytes`, its base aligned to `align` — the in-memory twin of
//! ``fmap_open``. Uninitialized by design: a multi-GB image is fully overwritten by the build
//! walk (padding gaps zero-fill explicitly), and pre-touching it would commit every page twice.
def image_chunk_alloc(bytes : uint64; align : uint64) : void? {
    var raw : array<uint8>
    let total = int64(bytes + align)
    raw |> reserve(total)
    raw |> resize_no_init(total)
    if (long_length(raw) != total) {
        delete raw
        return null
    }
    var base : void?
    unsafe {
        let a = reinterpret<uint64>(addr(raw[0]))
        base = reinterpret<void?>((a + align - 1ul) / align * align)
    }
    g_image_chunks[ptr_key(base)] <- raw
    return base
}

//! Release an owned image chunk by base; false = not one of ours, i.e. the caller holds a mapping
//! and unmaps instead. This is how every carrier's finalizer tells the two backings apart.
def image_chunk_free(base : void?) : bool {
    let key = ptr_key(base)
    if (base == null || !key_exists(g_image_chunks, key)) {
        return false
    }
    var raw <- g_image_chunks[key]
    g_image_chunks |> erase(key)
    delete raw
    return true
}

var private g_image_borrowed : table<uint64; int>   //! a host's image by its base: the carriers that borrow it now

//! Record one more carrier over `base`, an image its host holds (`ARCHITECTURE_IMAGE.md#image-borrowed-memory`): each
//! carrier's release drops one, and none of them frees anything.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-borrowed-memory")]
def image_backing_borrow(base : void?) {
    g_image_borrowed[ptr_key(base)]++
}

//! The carriers that borrow the host image at `base` now; 0 for a pointer no carrier borrows.
def image_backing_borrowers(base : void?) : int => g_image_borrowed?[ptr_key(base)] ?? 0

def image_backing_mapped(map : void?) : bool {
    //! Whether `map` is a file mapping its carrier owns - not a chunk, not memory its host holds: the one backing whose pages can
    //! be let go and read back off the file.
    return map != null && !key_exists(g_image_chunks, ptr_key(map)) && !key_exists(g_image_borrowed, ptr_key(map))
}

//! Let go of a carrier's image backing - a chunk, a mapping, or memory its host holds — the ONE
//! release. Every weight carrier's finalizer routes here; nothing else may call ``fmap_close`` on an image.
def image_backing_release(map : void?; bytes : uint64) {
    return if (map == null)
    let key = ptr_key(map)
    if (key_exists(g_image_chunks, key) || (g_image_borrowed?[key] ?? 0) <= 1) {
        weights_released(map, bytes)
    }
    return if (image_chunk_free(map))
    let borrowers = g_image_borrowed?[key] ?? 0
    if (borrowers > 1) {
        g_image_borrowed[key] = borrowers - 1
        return
    }
    if (borrowers == 1) {
        g_image_borrowed |> erase(key)
        return
    }
    unsafe(fmap_close(map, bytes))
}

//! Forget a borrowed view (an image-backed plane is a locked view) or delete an owned buffer -
//! the one teardown for a plane or weight array of any element type.
def release_plane(var a : array<auto(TT)>) {
    if (lock_count(a) != 0) {
        unsafe(_builtin_forget_temp_array(a))
    } else {
        if (!empty(a)) {
            weights_released(unsafe(addr<void?>(a[0])), uint64(long_length(a)) * uint64(typeinfo sizeof(type<TT>)))
        }
        delete a
    }
}

// Model's finalizer (every `delete model` lowers to _::finalize and lands here): image-backed
// models hold locked BORROWED views over the image — those must be forgotten (reset without
// freeing) before the backing goes; everything owned deletes as usual.
[arch(at = "../ARCHITECTURE_ENGINE_FORMATS.md#model-plane-table-dim")]
def finalize(var t : Model) {
    apply(t) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo is_array(field)) {
            release_plane(field)
        } static_elif (typeinfo is_dim(field)) {
            for (el in field) {
                apply(el) $ [unused_argument(iname)] (iname : string; var ifield) {
                    static_if (typeinfo is_array(ifield)) {
                        release_plane(ifield)
                    }
                }
            }
        } static_elif (typeinfo is_struct(field)) {
            delete field
        }
    }
    if (t.image_map != null) {
        // imported device memory over this image (P2 mirrors) must release BEFORE the backing does
        moe_gpu_unmap_notify(t.image_map, t.image_bytes)
        image_backing_release(t.image_map, t.image_bytes)
        t.image_map = null
        t.image_bytes = 0ul
    }
    if (t.ngram_map != null) {
        image_backing_release(t.ngram_map, t.ngram_map_bytes)
        t.ngram_map = null
        t.ngram_map_bytes = 0ul
    }
}

//! Resident weight bytes across every plane family (only the loaded quant's planes are
//! non-empty; a mapped .dlim's borrowed views count their mapped extent).
def kq_plane_bytes(t : Model) : tuple<q : int64; s : int64> {
    var q = 0l
    var s = 0l
    for (p in t.kq) {
        q += long_length(p.q)
        s += long_length(p.s)
    }
    return (q = q, s = s)
}

def model_weights_bytes(t : Model) : int64 {
    // long_length throughout: big-model planes exceed INT_MAX elements (a 35B Q4_K plane is > 2 GB)
    let kqb = kq_plane_bytes(t)
    return (long_length(t.fblob) * 4l + long_length(t.wblob) * 4l
        + long_length(t.qblob) + long_length(t.qscales) * 4l + long_length(t.qscales16) * 2l
        + long_length(t.mxq) + long_length(t.mxs)
        + long_length(t.bf16blob) * 2l + long_length(t.ple16blob) * 2l
        + long_length(t.router16blob) * 2l + long_length(t.qsa16blob) * 2l
        + kqb.q + kqb.s
        + long_length(t.q51q) + long_length(t.q51s)
        + long_length(t.iq4nl32q) + long_length(t.iq4nl32s)
        + long_length(t.q4032q) + long_length(t.q4032s)
        + long_length(t.q5032q) + long_length(t.q5032s)
        + long_length(t.q20q) + long_length(t.q20s)
        + long_length(t.q10q) + long_length(t.q10s)
        + mlx_plane_bytes(t).q + mlx_plane_bytes(t).s
        + long_length(t.mblob) + long_length(t.vkblob)
        + (emb_views_lane(t) ? 0l : long_length(t.embq) + long_length(t.embs)))
}

//! a mapped trimmed lane's tied token table: `embq` / `embs` view the classifier's entry in `vkblob`, no bytes of their own
def emb_views_lane(t : Model) : bool => t.planes_trimmed && t.config.shared_weights && t.image_map != null

// ===== Arch registry: per-architecture blocks + chat template =====

//! A chat-template part: literal `text`, a `special`-token spelling (the chat layer resolves it to an
//! id), or the `content` slot the message text fills. Data only in this phase — the chat engine that
//! renders these lands in phase 5.
enum ChatPartKind {
    text
    special
    content
}

struct ChatPart {
    kind : ChatPartKind = ChatPartKind.text
    s : string = ""   // literal for `text`; special-token spelling for `special`; unused for `content`
}

//! One templated turn as an ordered part list.
struct ChatTurn {
    parts : array<ChatPart>
}

//! How a thinking family marks its reasoning span in the DECODED reply (the reply-side matcher's
//! mode; the prompt-side forms are `think_suppress` / `think_gate` / `assistant_open_think`).
enum ThinkMode {
    none            // non-thinking family, or no reply-side format declared
    symmetric       // <think> ... </think> (Qwen, GLM)
    channel_switch  // Harmony channels (gpt-oss): <|channel|>analysis ... <|channel|>final
    asymmetric      // gemma-4: <|channel>thought ... <channel|> (asymmetric brackets by design)
}

//! The token marks a reasoning budget acts on, resolved per request from the family's template and the model's vocab
//! (`think_budget_marks_`); an empty `close` means no budget can act - thinking off, or a vocab without the markers.
struct ThinkBudgetMarks {
    open : array<int64>      //!< the token sequence a reply writes to open its reasoning span (a special, or harmony's channel mark and `analysis`)
    close : array<int64>     //!< the tokens forced at the budget to end the span: a close special, or harmony's end mark + final header
    close_tok : int64 = -1l  //!< the one token the model itself writes to leave the span (the close special; harmony's end mark)
    reopen : array<int64>    //!< the markers that end the turn once the forced close is out - a span re-opened past the budget is the model rambling past its answer
    opened : bool = false    //!< the generation prompt left the reply inside the span
}

//! The family's tool-calling convention — defs render, call parse, replay, and results framing
//! all dispatch on it (`ToolMode.none` = no format declared; the server answers `tools` with an
//! honest 400 there).
enum ToolMode {
    none        // no tool format declared
    hermes      // Qwen: JSON defs in the system prose, <tool_call> marker pair, results ride user turns
    harmony     // gpt-oss: developer-turn `functions` namespace defs, commentary-channel recipient calls
    gemma4      // gemma-4: asymmetric <|tool_call> ... <tool_call|> pair
    mistral     // Mistral v0.3+: [AVAILABLE_TOOLS] defs, [TOOL_CALLS] + JSON array, [TOOL_RESULTS]
    llama_json  // Llama-3.x custom functions: the whole reply is one JSON object; results on the ipython role
    xml_function   // Qwen3.5/3.6: the tool block AHEAD of the system text, <function=NAME><parameter=K> calls inside <tool_call>, results ride user turns
}

//! Per-arch chat template. `user` frames a user message; `assistant_open` is the generation prompt;
//! `stop` lists the special-token spellings that end a turn. `system` is empty for arches with no
//! system role (folded into the first user turn, e.g. Gemma).
struct ChatTemplate {
    add_bos : bool = false                    // prepend the tokenizer BOS at conversation start
    prelude : ChatTurn = ChatTurn()           // conversation-start parts after BOS (glm4moe: [gMASK]<sop>)
    system : ChatTurn = ChatTurn()
    default_system : string = ""              // the system text the model's own template states for a conversation that opens with none
    system_lead : string = ""                 // text the template writes ahead of every system turn's content (Llama-3.1+: the knowledge-cutoff line)
    system_dated : bool = false               // the template follows `system_lead` with a "Today Date:" line, so a system turn renders on every conversation
    system_date : string = ""                 // that line's date where the template fixes one; "" = the day the turn renders
    user : ChatTurn = ChatTurn()
    assistant_open : ChatTurn = ChatTurn()
    assistant_close : ChatTurn = ChatTurn()   // empty = derive from the user turn's tail parts
    think_suppress : ChatTurn = ChatTurn()    // appended to the generation prompt when thinking is off
                                              // (Qwen3-style empty think block; empty = no suppress form)
    // reply-side reasoning format (split_reasoning_/think_feed_ in the chat layer)
    think_mode : ThinkMode = ThinkMode.none
    think_open : string = ""                  // reasoning opener as decoded in the reply (symmetric/asymmetric)
    think_close : string = ""                 // closer; channel_switch carries Harmony's markers in the mode itself
    think_default : bool = true               // per-family; THINKING.md's table is the roster
    think_gate : ChatTurn = ChatTurn()        // spliced before the system content when thinking is ON (gemma-4 <|think|>)
    assistant_open_think : ChatTurn = ChatTurn()   // replaces assistant_open when thinking is ON (gemma-4 bare header)
    audio_pre : ChatTurn = ChatTurn()
    audio_post : ChatTurn = ChatTurn()
    image_pre : ChatTurn = ChatTurn()    // opens the image soft-token span (gemma-4: <|image>)
    image_post : ChatTurn = ChatTurn()   // closes it (gemma-4: <image|>); empty = family has no image arm
    stop : array<string>
    stop_nothink : array<string>   // extra stops when thinking is OFF (gemma-4: a channel marker in an instruct turn is framing noise — the turn is over)
    // tool-calling format (ToolMode.none = the family declares none; see hermes_tools)
    tool_mode : ToolMode = ToolMode.none
    tool_sys_prelude : string = ""    // opens the tool-definitions block in the system turn (marker modes)
    tool_sys_epilogue : string = ""   // closes the block + the call-format instructions
    tool_call_open : string = ""      // marker opening one call in assistant output
    tool_call_close : string = ""
    tool_resp_open : string = ""      // wraps one tool result in the reply turn
    tool_resp_close : string = ""
    tool_result : ChatTurn = ChatTurn()   //! one tool result's own turn (Qwen4's `tool` role); empty = the tool mode's framing
    call_tight : bool = false         //! replayed call blocks follow the content and one another with nothing between (Qwen4)
    trim_replay : bool = false        //! a replayed assistant turn's content is written without its edge whitespace (Qwen4)
    effort_lead : string = ""         //! opens every conversation as a system turn of its own, ahead of the reasoning level and a period (Qwen4); the tool block rides that turn, the caller's system text a system turn after it
    think_block_always : bool = false //! a replayed assistant turn writes its think block whether or not its reasoning is kept
    preserve_default : bool = false   //! a replayed turn keeps its reasoning unless the caller says otherwise
}

//! What a decoder honestly supports at the chat layer — declared by each arch registration,
//! queried via `caps(model)`. First honest entry: gemma has no system role, so the chat layer
//! folds the system prompt into the first user turn; `system_prompt = false` surfaces that.
struct LlmCaps {
    system_prompt : bool = true
}

// Sets the Config flags for one architecture. Runs before dim/vocab are known, so the loader
// finalizes dim-dependent fields (Gemma's embed_scale) after calling it.
typedef ConfigureFn = function<(var c : Config) : void>

//! Full architecture descriptor. Lives only in the registry — non-copyable, because it holds a
//! ChatTemplate. `blocks` (copyable) is copied onto the Model at load; `chat` is read by the chat layer.
struct ArchDesc {
    name : string = ""
    configure : ConfigureFn
    blocks : ArchBlocks = ArchBlocks()
    chat : ChatTemplate = ChatTemplate()
    lcaps : LlmCaps = LlmCaps()
}
//! Tied K-quant classifier: the embedding table lives in a native K-quant plane at wcls_off —
//! no fp32 table, no qblob copy (the cls_q8 analog for kquant_native loads).
def cls_kq(t : Model) : bool => t.kquant_native && t.config.shared_weights && t.emb_fmt != KqFmt.q8

//! The token table is one plane in its own K-quant format, tied or untied - no fp32 table, no q8 copy.
def emb_kq(t : Model) : bool => t.kquant_native && t.emb_fmt != KqFmt.q8

//! The K-quant token table's offset in emb_fmt's planes: the classifier's plane when tied, its own when untied.
def emb_kq_plane_off(t : Model) : int64 => t.config.shared_weights ? t.wcls_off : t.emb_kq_off

//! The classifier's format: the tied table's own, or the untied output plane's.
def cls_fmt_of(t : Model) : KqFmt => t.config.shared_weights ? t.emb_fmt : t.wcls_fmt

//! a q8 load of a file that declares an embedding model (`{arch}.pooling_type` set, not none) over a tied table no K-quant
//! plane holds: it loads no output layer, the table held once in the form the embed reads
def no_output_layer(t : Model) : bool => t.wcls_off < 0l

let NO_OUTPUT_LAYER = "an embedding model loads no output layer"

//! panics where `t` has no output layer to compute logits with
def output_layer_check(t : Model; what : string) {
    if (no_output_layer(t)) {
        panic("dasLLAMA: {what} asks for logits - {NO_OUTPUT_LAYER}")
    }
}

// Format tag for layer l of a per-kind tag array; empty array (non-kq load) = q8.
def fmt_at(a : array<KqFmt>; l : int64) : KqFmt => empty(a) ? KqFmt.q8 : a[l]

//! the head mixer's site: after every layer's two (the NextN block's included); the draft head's own head mixer is the next
def hc_head_site(c : Config) : int64 => 2l * (c.n_layers + c.n_layer_nextn)

//! a hyper-connection mixer's two plane tags at `site` (a layer's 2l / 2l + 1, the head mixer's `hc_head_site`, the draft
//! head's one past it)
def hc_site_fmts(t : Model; site : int64) : tuple<down : KqFmt; up : KqFmt> => (down = fmt_at(t.hc_down_fmt, site), up = fmt_at(t.hc_up_fmt, site))

//! the n-gram side input's key and value projection tags
def ple_kv_fmts(t : Model) : tuple<key : KqFmt; val : KqFmt> => (key = fmt_at(t.ple_kv_fmt, 0l), val = fmt_at(t.ple_kv_fmt, 1l))

//! the first mixer or n-gram projection plane whose tag fails `served(f, kdim, rows, mixer)` - the plane's format, its K, its rows
//! and whether a mixer reads it - named by site and member; "" where every one passes (a home's gate supplies the predicate)
def hc_planes_unserved_by(t : Model; served : block<(f : KqFmt; kdim, rows : int64; mixer : bool) : bool>) : string {
    let c = t.config
    let hcd = hc_dim(c)
    let head = hc_head_site(c)
    for (si, d, u in count(), t.hc_down_fmt, t.hc_up_fmt) {
        continue if (int64(si) > head && c.n_layer_nextn == 0l)   // the draft head's own mixer: no home serves it where the head is left out of the load
        return "mixer site {si}'s down plane is {d}" if (!invoke(served, d, hcd, c.hc_low_rank, true))
        return "mixer site {si}'s up plane is {u}" if (!invoke(served, u, c.hc_low_rank, hcd, true))
    }
    for (f, what, rows in t.ple_kv_fmt, ["key", "value"], [hcd, c.dim]) {
        return "the n-gram {what} projection is {f}" if (!invoke(served, f, ple_in_dim(c), rows, false))
    }
    return ""
}

//! The shared expert's plane of `kind` (1 gate, 3 up, 2 down) on layer l: the plane in the file's format where the loader kept one,
//! else the q8 transcode the CPU chain reads (dasllama_moe.das's and dasllama_blocks.das's shared-expert sites read only it).
def shexp_plane(t : Model; l : int64; kind : int) : tuple<f : KqFmt; off : int64> {
    let she = t.config.dim * t.config.n_ff_shexp
    if (kind == 1) {
        return (f = fmt_at(t.wsh1_fmt, l), off = t.wshk1_offs[l]) if (l < long_length(t.wshk1_offs) && t.wshk1_offs[l] >= 0l)
        return (f = KqFmt.q8, off = t.wsh1_off + l * she)
    }
    if (kind == 3) {
        return (f = fmt_at(t.wsh3_fmt, l), off = t.wshk3_offs[l]) if (l < long_length(t.wshk3_offs) && t.wshk3_offs[l] >= 0l)
        return (f = KqFmt.q8, off = t.wsh3_off + l * she)
    }
    return (f = fmt_at(t.wsh2_fmt, l), off = t.wshk2_offs[l]) if (l < long_length(t.wshk2_offs) && t.wshk2_offs[l] >= 0l)
    return (f = KqFmt.q8, off = t.wsh2_off + l * she)
}

//! layer l's shared expert keeps a plane in the file's format: the CPU chain reads its own planes, never the q8 transcode
def shexp_tagged(t : Model; l : int64) : bool => shexp_plane(t, l, 1).f != KqFmt.q8 || shexp_plane(t, l, 3).f != KqFmt.q8 || shexp_plane(t, l, 2).f != KqFmt.q8

//! a shared-expert plane of some routed layer keeps a q8 tag, so it reads the q8 transcode (the dense lead carries no triple)
def shexp_plane_q8(t : Model; l : int64; kind : int) : bool {
    let a = kind == 1 ? fmt_at(t.wsh1_fmt, l) : (kind == 3 ? fmt_at(t.wsh3_fmt, l) : fmt_at(t.wsh2_fmt, l))
    return l >= t.config.n_layer_dense_lead && a == KqFmt.q8
}

//! the layout allots the shared expert's q8 transcode only where some plane reads it
def shexp_reads_transcode(t : Model) : bool {
    let c = t.config
    for (l in range64(c.n_layer_dense_lead, c.n_layers + c.n_layer_nextn)) {
        return true if (shexp_plane_q8(t, l, 1) || shexp_plane_q8(t, l, 2) || shexp_plane_q8(t, l, 3))
    }
    return false
}

// Exact reserve then size — no pow2 slack, and the reserved resize never trips max_unreserved_size.
//! A byte count against its baseline for a report line: "+12 MB, +3.4%" (a zero baseline prints n/a for the percent).
def mb_delta(now, base : int64) : string {
    let d = now - base
    let sign = d < 0l ? "-" : "+"
    let pct = base > 0l ? "{sign}{100.0lf * double(abs(d)) / double(base):.1f}%" : "n/a"
    return "{sign}{abs(d) >> 20l} MB, {pct}"
}

//! A family's serving-lane pin for subsequent loads: q8 quants or the file's own exact planes, the family's
//! policy deciding while unset. `set_<family>_q8` pins, `reset_<family>_q8` unpins.
enum GemmLane {
    unset
    exact
    q8
}

def lane_serves_q8(pin : GemmLane; policy : bool) : bool => pin != GemmLane.unset ? pin == GemmLane.q8 : policy

def lane_pin(on : bool) : GemmLane => on ? GemmLane.q8 : GemmLane.exact

//! Array form of the tuned pointer copy in dasllama_math: n floats from src[soff..] into dst[doff..].
def copy_floats(src : array<float> | #; soff : int64; var dst : array<float>; doff, n : int64) {
    if (n <= 0l) {
        return
    }
    if (soff + n > long_length(src) || doff + n > long_length(dst)) {
        panic("copy_floats: [{soff}, +{n}) of {long_length(src)} into [{doff}, +{n}) of {long_length(dst)}")
    }
    unsafe {
        copy_floats(addr(dst[doff]), addr<float const?>(src[soff]), n)
    }
}

// ===== Arch registry =====
// Each architecture self-registers its config setter, block kernels, and chat template at [init].
// load_gguf looks the arch up by its GGUF `general.architecture` string; an unknown arch panics.

var private g_arch_registry : table<string; ArchDesc>

//! Register an architecture descriptor under `name` (its GGUF architecture string). Called from [init].
def register_arch(name : string; var desc : ArchDesc) {
    g_arch_registry[name] <- desc
}

//! Is `name` a registered architecture?
def has_arch(name : string) : bool => key_exists(g_arch_registry, name)

//! The registered architecture names (for diagnostics / tests).
def arch_names() : array<string> => <- [for (k in keys(g_arch_registry)); k]

//! A clone of `name`'s chat template (the chat layer / tests consume this).
def arch_chat(name : string) : ChatTemplate {
    var out = ChatTemplate()
    out := g_arch_registry[name].chat
    return <- out
}

//! `name`'s declared LLM capabilities (see LlmCaps).
def arch_lcaps(name : string) : LlmCaps =>
    key_exists(g_arch_registry, name) ? g_arch_registry[name].lcaps : LlmCaps()

//! The loaded model's declared LLM capabilities (its arch registration's LlmCaps).
def caps_(m : Model) : LlmCaps => arch_lcaps(m.arch)

// Look the arch up, apply its config flags, and copy its (copyable) block kernels onto the model.
// The full descriptor stays in the registry; only the hot-path pointers ride on the Model.
def resolve_arch(var t : Model; arch : string) {
    rebind_arch_blocks(t, arch)
    g_arch_registry[arch].configure(t.config)
}

// The image loader's post-read half of resolve_arch: block kernels re-bind from the registry,
// but configure must NOT re-run — the serialized config already carries configure's flags PLUS
// the gguf's overrides (re-running clobbered the E2B's real sliding_window with the default).
def rebind_arch_blocks(var t : Model; arch : string) {
    if (!key_exists(g_arch_registry, arch)) {
        let registered = join(arch_names(), ", ")
        panic("dasLLAMA: unsupported architecture '{arch}' (registered: {registered})")
    }
    t.arch = arch
    t.blocks = g_arch_registry[arch].blocks
    if (t.config.moe_optional && !t.config.moe) {
        // the file-resolved dense flavor of a moe-optional arch (gemma4 12B/31B/E-series) — mirror
        // the load_gguf patch so the GPU drivers' graph gate serves image loads too. The E-series
        // PLE block is a dense-stack epilogue, expressed as MetalNeed.ple, not a MoE graph.
        t.blocks.ffn_is_dense = true
    }
}

// The wscale_f16 rail's load-time switch: default ON — free at 16 lanes on the 3990X, +5.4% on
// the byte-bound M1. Every backend carries the s16 twins (loader falls back to f32 with a warning
// otherwise). Box-profile runtime knob / benches flip it before load_gguf.
var g_wscale_f16 = true
def public set_wscale_f16(on : bool) {
    g_wscale_f16 = on
}
def public get_wscale_f16() : bool => g_wscale_f16

def private apply_i64_knob(rt : JsonValue const?; key : string; blk : block<(v : int64) : void>) {
    let v = read_json_field(rt, key, -1l)
    if (v >= 0l) {
        invoke(blk, v)
        to_log(LOG_INFO, "dasLLAMA: box profile runtime: {key} = {v}\n")
    }
}

//! Apply the runtime knobs from the app tune sidecar's optional "runtime" section (see
//! tune_for_this_box.md): token block, L2 budget, threading thresholds, chunk multipliers, and an
//! optional kernel-backend pin. Missing/STALE file or missing section = no-op; every applied entry logs.
var private g_box_profile_runtime_applied = false
var private g_box_profile_runtime_declined = ""

//! True once a sidecar's runtime section was applied in this process.
def public box_profile_runtime_applied() : bool => g_box_profile_runtime_applied

// the race that mints a missing runtime section in place (a fat exe's first start); it writes
// the app sidecar and answers true, and the checked apply then reads the file it wrote
var private g_runtime_race_hook : function<() : bool>
var private g_runtime_race_armed = false

//! Install the first-start race (`dasllama_fat_start` registers the fat exe's); returns the
//! previous hook so a caller can restore it.
def public set_runtime_race_hook(hook : function<() : bool>) : function<() : bool> {
    let old = g_runtime_race_hook
    g_runtime_race_hook = hook
    g_runtime_race_armed = hook != null   // restoring a null previous hook disarms; an armed null would be invoked
    return old
}

def private runtime_race_writes() : bool => g_runtime_race_armed && invoke(g_runtime_race_hook)

var private g_box_runtime_hook : function<() : string>

//! Install what answers the per-box runtime file for a run that keeps no sidecar of its own (`dasllama_fat_start`
//! registers the engine's): the path of a file this box raced, or "" where the process keeps its manifest.
def public set_box_runtime_hook(hook : function<() : string>) : function<() : string> {
    let old = g_box_runtime_hook
    g_box_runtime_hook = hook
    return old
}

def private box_runtime_file_() : string => g_box_runtime_hook != null ? invoke(g_box_runtime_hook) : ""

var private g_sidecar_place_hook : function<() : void>

//! Install what chooses the app sidecar's location before the default apply reads it
//! (`dasllama_fat_start` registers the fat exe's per-user placement); returns the previous hook.
//! It runs at the apply, after every `[init]`, so it may ask what an exe's own `[init]` decided.
def public set_sidecar_place_hook(hook : function<() : void>) : function<() : void> {
    let old = g_sidecar_place_hook
    g_sidecar_place_hook = hook
    return old
}

//! Why the checked apply declined the box sidecar - the `TuneSidecarReason` name, "" when it
//! did not decline (or was never asked).
def public box_profile_runtime_declined() : string => g_box_profile_runtime_declined

//! The default (no path) route checks the sidecar's standing; an explicit path applies as given.
def apply_box_profile_runtime(path : string = "") {
    if (path == "") {
        if (tune_library_built()) {
            if (g_box_profile_runtime_declined != "library") {
                to_log(LOG_INFO, "dasLLAMA: a library build reads no tune sidecar - the runtime knobs stay at their defaults\n")
            }
            g_box_profile_runtime_applied = false
            g_box_profile_runtime_declined = "library"
            return
        }
        if (g_sidecar_place_hook != null) {
            invoke(g_sidecar_place_hook)
        }
        apply_box_profile_runtime_checked(tune_manifest_path(), true)
    } else {
        apply_box_profile_runtime_at(path)
    }
}

//! `kernel_report`'s engine half (`dasllama_core`).
def kernel_report_() : string {
    var inscope rows <- tune_status()
    var inscope families : table<string>
    var inscope classes : array<CpuClass>
    var inscope sources : table<string; int>
    var manifest_file = ""
    for (r in rows) {
        families |> insert(r.fname)
        sources[r.source]++
        if (r.klass != CpuClass.none && find_index(classes, r.klass) < 0) {
            classes |> push(r.klass)
        }
        if (r.source == "manifest") {
            manifest_file = r.manifestPath
        }
    }
    if (tune_fat_built()) {
        let mask = tune_fat_mask()
        var inscope all <- [for (c in classes); cpu_class_name(c)]
        var inscope picked <- [for (c in classes); cpu_class_name(c); where 0 != (tune_fat_class_bit(c) & mask)]
        return "fat build - kernels for {join(all, ", ")}; this box runs {join(picked, ", ")}"
    }
    var inscope parts <- [for (k, n in keys(sources), values(sources)); "{n} {k}"]
    sort(parts)
    let from = empty(manifest_file) ? "" : " ({base_name(manifest_file)})"
    return "{length(families)} kernel families - {join(parts, ", ")}{from}"
}

//! Why the sidecar at `path` would not serve this box, as the `TuneSidecarReason` NAME - `stale_binary`
//! (a rebuild killed the kernel winners; the runtime knobs are still this box's state), `foreign_box` /
//! `unreadable`, `absent`; anything else reads as fresh and ours.
def box_profile_verdict_at(path : string) : string =>
    "{tune_sidecar_verdict(path, "runtime").reason}"

//! A sidecar another box minted, or one that does not read as a sidecar, is somewhere else's box state and applies
//! nothing; one that merely predates the binary keeps its runtime section - the knobs are this box's state, only the
//! kernel winners died. `box_fallback` is the default apply's: a path a caller names never falls back to the box file.
def apply_box_profile_runtime_checked(path : string; box_fallback : bool = false) {
    g_box_profile_runtime_applied = false   // both flags describe THIS apply, never an earlier one
    g_box_profile_runtime_declined = ""
    var reason = box_profile_verdict_at(path)
    // no section of this box's own to apply: the first-start race, when one is installed, mints it now
    if ((reason == "absent" || reason == "foreign_box") && runtime_race_writes()) {
        reason = box_profile_verdict_at(path)
    }
    if (box_fallback && (reason == "absent" || reason == "foreign_box" || reason == "unreadable")) {
        //! no section of this box's own in the manifest: the per-box file every run on the box shares, raced once
        let bp = box_runtime_file_()
        if (!empty(bp)) {
            apply_box_profile_runtime_at(bp)
            return
        }
    }
    if (reason == "absent") {
        g_box_profile_runtime_declined = reason
        return
    }
    if (reason == "foreign_box" || reason == "unreadable") {
        g_box_profile_runtime_declined = reason
        to_log(LOG_INFO, "dasLLAMA: tune sidecar {path} not applied ({reason}) - its runtime knobs are the minting box's state\n")
        return
    }
    if (reason == "stale_binary") {
        to_log(LOG_INFO, "dasLLAMA: tune sidecar predates the binary - kernel winners fall back; the runtime knobs are box state and apply\n")
    }
    apply_box_profile_runtime_at(path)
    if (g_box_profile_runtime_declined == "no_runtime_section" && runtime_race_writes()) {
        apply_box_profile_runtime_at(path)
    }
    if (box_fallback && g_box_profile_runtime_declined == "no_runtime_section") {
        let bp = box_runtime_file_()
        if (!empty(bp)) {
            apply_box_profile_runtime_at(bp)
        }
    }
}

[arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#hybrid-pool-policy")]
def apply_box_profile_runtime_at(ppath : string) {   // nolint:STYLE038 — a flat knob catalog; a split would invent seams
    let text = fread(ppath)
    if (empty(text)) return
    var err = ""
    let jv = read_json(text, err)
    if (jv == null) {
        to_log(LOG_WARNING, "dasLLAMA: {ppath} is not valid JSON ({err}) - runtime knobs not applied\n")
        return
    }
    let rt = jv?["runtime"]   // a null-KIND node when absent (not a null pointer) — every read below then keeps its default
    if (rt != null && rt.value is _object) {
        g_box_profile_runtime_applied = true
    } else {
        g_box_profile_runtime_declined = "no_runtime_section"   //! a fallback-stamp sidecar: kernels, no box state
    }
    apply_i64_knob(rt, "q8_token_block") $(v) {
        set_q8_token_block(v)
        if (bf16_token_block() != v) {
            to_log(LOG_INFO, "dasLLAMA: box profile runtime: q8_token_block = {v} reads as {bf16_token_block()} on a bf16 tile walk (the floor of {bf16_token_block_floor()}, in whole {amx_bf16_tile_tokens()}-token tiles)\n")
        }
    }
    apply_i64_knob(rt, "q8_l2_budget") $(v) {
        set_q8_l2_budget(v)
        to_log(LOG_INFO, "dasLLAMA: box profile runtime: q8_l2_budget = {v} cuts the int8 walks' token block; a bf16 tile walk reads no budget\n")
    }
    apply_i64_knob(rt, "target_chunk_work") $(v) { set_target_chunk_work(v) }
    apply_i64_knob(rt, "attn_par_threshold") $(v) { set_attn_par_threshold(v) }
    apply_i64_knob(rt, "requant_par_threshold") $(v) { set_requant_par_threshold(v) }
    apply_i64_knob(rt, "norm_par_threshold") $(v) { set_norm_par_threshold(v) }
    apply_i64_knob(rt, "rope_par_threshold") $(v) { set_rope_par_threshold(v) }
    apply_i64_knob(rt, "kv_store_par_threshold") $(v) { set_kv_store_par_threshold(v) }
    apply_i64_knob(rt, "act_par_threshold") $(v) { set_act_par_threshold(v) }
    // the int-typed knobs clamp into int range before the cast — int() wraps silently on int64
    apply_i64_knob(rt, "q8_chunks_per_job") $(v) { set_q8_chunks_per_job(int(min(v, 2147483647l))) }
    apply_i64_knob(rt, "q8_batch_chunks_per_job") $(v) { set_q8_batch_chunks_per_job(int(min(v, 2147483647l))) }
    apply_i64_knob(rt, "matmul_min_chunk_rows") $(v) { set_matmul_min_chunk_rows(int(min(v, 2147483647l))) }
    apply_i64_knob(rt, "matmul_min_chunk_rows_gemv") $(v) { set_matmul_min_chunk_rows_gemv(int(min(v, 2147483647l))) }
    apply_i64_knob(rt, "gemv_chunks_per_lane") $(v) { set_gemv_chunks_per_lane(int(min(v, 2147483647l))) }
    apply_i64_knob(rt, "wscale_f16") $(v) { set_wscale_f16(v != 0l) }
    apply_i64_knob(rt, "noisy") $(v) { set_dasllama_noisy(v != 0l) }
    apply_i64_knob(rt, "gemv_lane_cap") $(v) {
        if (v != 0l || !is_slow_tier_compute()) {
            set_gemv_lane_cap(int(min(v, 2147483647l)))
        } else {
            to_log(LOG_INFO, "dasLLAMA: sidecar gemv_lane_cap = 0 is the pre-hybrid \"uncapped\" mint - keeping the fast-tier cap {get_gemv_lane_cap()}\n")
        }
    }
    apply_i64_knob(rt, "batch_lane_cap") $(v) { set_batch_lane_cap(int(min(v, 2147483647l))) }
    apply_i64_knob(rt, "batch_grid_2d") $(v) { set_batch_grid_2d(int(min(v, 2l))) }
    apply_i64_knob(rt, "dispatch_worker_limit") $(v) { set_dispatch_worker_limit_(int(min(v, 2147483647l))) }
    apply_i64_knob(rt, "gemv_wave_fill") $(v) { set_gemv_wave_fill(v != 0l) }
    apply_i64_knob(rt, "fused_decode") $(v) { set_fused_decode(v != 0l) }
    apply_i64_knob(rt, "jobque_pool") $(v) { set_jobque_threads(int(min(v, 2147483647l))) }
    apply_i64_knob(rt, "phase_decode_workers") $(v) { set_phase_decode_workers(int(min(v, 2147483647l))) }
    // stored only — the queue may not exist yet; setup_dasllama_jobque applies these inside with_job_que
    apply_i64_knob(rt, "jobque_spin_us") $(v) { set_jobque_spin_us_(v) }
    apply_i64_knob(rt, "jobque_spin_gpu_us") $(v) { set_jobque_spin_gpu_us_(v) }
    apply_i64_knob(rt, "jobque_join_poll") $(v) { set_jobque_join_poll(v) }
    apply_i64_knob(rt, "team_rank_gate") $(v) { set_team_rank_gate(int(min(v, 1l))) }
    apply_i64_knob(rt, "metal_tall_floor") $(v) { set_metal_tall_floor(v) }
    apply_i64_knob(rt, "metal_devw_small_panel_mb") $(v) { set_metal_devw_small_panel_mb(v) }
    apply_i64_knob(rt, "metal_cvt_min_rows") $(v) { set_metal_cvt_min_rows(v) }
    apply_i64_knob(rt, "metal_moe_gemv_max") $(v) { set_metal_moe_gemv_max(v) }
    apply_i64_knob(rt, "metal_split_k_tgs") $(v) { set_metal_split_k_tgs(v) }
    apply_i64_knob(rt, "metal_split_k_tgs_kq") $(v) { set_metal_split_k_tgs_kq(v) }
    apply_i64_knob(rt, "metal_q8_n32_rows") $(v) { set_metal_q8_n32_rows(v) }
    apply_i64_knob(rt, "metal_split_k_tgs_base") $(v) { set_metal_split_k_tgs_base(v) }
    apply_i64_knob(rt, "metal_devw_min_tgs") $(v) { set_metal_devw_min_tgs(v) }
    apply_i64_knob(rt, "metal_split_k_tgs_hmm") $(v) { set_metal_split_k_tgs_hmm(v) }
    apply_i64_knob(rt, "metal_attn_tile_tgs") $(v) { set_metal_attn_tile_tgs(v) }
    apply_i64_knob(rt, "metal_attn_tilepk_tgs") $(v) { set_metal_attn_tilepk_tgs(v) }
    apply_i64_knob(rt, "metal_attn_all_tgs") $(v) { set_metal_attn_all_tgs(v) }
    apply_i64_knob(rt, "vk_split_k_tgs") $(v) { set_vk_split_k_tgs(v) }
    apply_i64_knob(rt, "vk_alt_stamps") $(v) { set_vk_alt_stamps(v) }
    apply_i64_knob(rt, "cud_split_k_tgs") $(v) { set_cud_split_k_tgs(v) }
    apply_i64_knob(rt, "cud_attn_wave") $(v) { set_cud_attn_wave(v) }
    apply_i64_knob(rt, "cud_attn_wave_blk") $(v) { set_cud_attn_wave_blk(v) }
    apply_i64_knob(rt, "cud_fa_masked_fp4") $(v) { set_cud_fa_masked_fp4(v) }
    apply_i64_knob(rt, "cud_mmq_split_tgs") $(v) { set_cud_mmq_split_tgs(v) }
    apply_i64_knob(rt, "cud_raced_nvrtc") $(v) { set_cud_raced_nvrtc(v) }
    apply_i64_knob(rt, "metal_split_k_tgs_kq_base") $(v) { set_metal_split_k_tgs_kq_base(v) }
    apply_i64_knob(rt, "mtp_depth_nextn") $(v) { set_mtp_depth_nextn(v) }
    apply_i64_knob(rt, "mtp_depth_assistant") $(v) { set_mtp_depth_assistant(v) }
    let mtc = read_json_field(rt, "metal_tensor", "")
    if (mtc != "" && !g_tensor_crowns_pinned && !g_env_metal.tensor) {
        to_log(LOG_WARNING, "dasLLAMA: DASLLAMA_METAL_TENSOR=0 - the box profile's metal_tensor crowns NOT applied; every family serves its base form, as a GPU without the tensor lane does\n")
    } elif (mtc != "" && !g_tensor_crowns_pinned) {
        set_metal_tensor_crowns(mtc)
        to_log(LOG_INFO, "dasLLAMA: box profile runtime: metal_tensor crowns = {mtc}\n")
    } elif (mtc != "") {
        to_log(LOG_INFO, "dasLLAMA: box profile metal_tensor crowns NOT applied - pinned via pin_metal_tensor_crowns\n")
    }
    let be = read_json_field(rt, "backend", "")
    if (be != "") {
        pin_kernel_backend(be)   // warns and keeps the current backend if the name is unknown
        to_log(LOG_INFO, "dasLLAMA: box profile runtime: backend = {active_kernel_backend()} (profile pin '{be}')\n")
    }
    let bbe = read_json_field(rt, "batch_backend", "")
    if (bbe != "") {
        // sticky through the load-time (re)select — activate() re-applies it; warns and keeps the
        // active backend's batch slots if the donor is unknown or reads a different weight layout
        select_batch_backend(bbe)
        to_log(LOG_INFO, "dasLLAMA: box profile runtime: batch_backend = {active_batch_backend()} (profile pin '{bbe}')\n")
    }
    // "threads" is a receipt, not a knob: total lanes (workers + computing main) at mint time.
    // The pool sizes itself (cores-1 workers + main); DAS_JOBQUE_THREADS is a manual override
    // only — never advise setting it. No live compare: get_dispatch_lanes() throws outside a que.
    let adv = read_json_field(rt, "threads", -1l)
    if (adv > 0l) {
        to_log(LOG_INFO, "dasLLAMA: box profile minted at {adv} total lanes\n")
    }
}

var private g_iq3s_serve_pin = ""   //! a process pin over DASLLAMA_IQ3S_SERVE for later loads; "" reads the knob

//! Pin the IQ3_S served form later loads take - "lut", "grid", "auto", or "" to read DASLLAMA_IQ3S_SERVE again - a cell's lane pin
//! (put back through `get_iq3s_serve_pin`)
def public set_iq3s_serve_pin(mode : string) {
    g_iq3s_serve_pin = mode
    if (!empty(mode)) {
        to_log(LOG_WARNING, ("dasLLAMA: set_iq3s_serve_pin(\"{mode}\") - later loads take"
            + " that IQ3_S served form over DASLLAMA_IQ3S_SERVE;"
            + " set_iq3s_serve_pin(\"\") reads the knob again\n"))
    }
}

def public get_iq3s_serve_pin() : string => g_iq3s_serve_pin

//! The IQ3_S serve mode a load reads: the pin, else DASLLAMA_IQ3S_SERVE
def public iq3s_serve_mode() : string => empty(g_iq3s_serve_pin) ? g_env_engine.iq3s_serve : g_iq3s_serve_pin

//! Whether an IQ3_S weight loads as the iq3s4 served form (DASLLAMA_IQ3S_SERVE): `lut` / `grid` decide
//! outright, every home serving both forms at every site; `auto` = the disk grid on every home - 16% fewer
//! served bytes than iq3s4's, its decode the faster of the two on Metal
def public iq3s_serve_lut() : bool {
    let mode = iq3s_serve_mode()
    if (mode == "lut") {
        return true
    }
    if (mode == "grid") {
        return false
    }
    if (mode != "auto") {
        to_log(LOG_WARNING, "dasLLAMA: DASLLAMA_IQ3S_SERVE='{mode}' is not one of auto | grid | lut - reading auto\n")
    }
    return false
}

//! The rope-scaling override a load bakes in place of the file's rope.scaling keys: `kind` "" keeps the
//! file's, yarn / linear replace them, none drops them; a 0 number reads the file's value, else YaRN's
//! defaults (beta 32 / 1, the original context = the file's context_length)
struct public RopeScalingOverride {
    kind : string = ""
    scale : float = 0.0
    orig_ctx : int64 = 0l
    beta_fast : float = 0.0
    beta_slow : float = 0.0
}

var private g_rope_override = RopeScalingOverride()

[init]
def private rope_override_from_env {
    g_rope_override = RopeScalingOverride(kind = to_lower(g_env_engine.rope_scaling), scale = g_env_engine.rope_scale,
        orig_ctx = g_env_engine.yarn_orig_ctx, beta_fast = g_env_engine.yarn_beta_fast, beta_slow = g_env_engine.yarn_beta_slow)
}

//! The tools' spelling of DASLLAMA_ROPE_SCALING / ROPE_SCALE / YARN_ORIG_CTX, set before the load; the loader checks the kind
[arch(at = "../ARCHITECTURE_ENGINE_MECHANISMS.md#rope-scaling-bake")]
def public set_rope_scaling_override(o : RopeScalingOverride) {
    g_rope_override = o
    g_rope_override.kind = to_lower(o.kind)
}

def public rope_scaling_override() : RopeScalingOverride => g_rope_override

def private num_spelling(x : float) : string => fmt(":g", x)   // 4.0 reads "4", 2.5 stays "2.5"

//! The override as an image identity reads it: "" when unset, else yarn<s>/<orig>[/<beta_fast>/<beta_slow>] | linear<s> | none
def public rope_override_spelling() : string {
    let o = g_rope_override
    if (empty(o.kind) || o.kind == "none") {
        return o.kind
    }
    let s = num_spelling(o.scale)
    if (o.kind != "yarn") {
        return "{o.kind}{s}"
    }
    let betas = (o.beta_fast > 0.0 || o.beta_slow > 0.0) ? "/{num_spelling(o.beta_fast)}/{num_spelling(o.beta_slow)}" : ""
    return "yarn{s}/{o.orig_ctx}{betas}"
}

//! The override as an image lane suffix: "" when unset, else yarn<s> | linear<s> | norope
def public rope_override_lane() : string {
    let o = g_rope_override
    if (empty(o.kind)) {
        return ""
    }
    return o.kind == "none" ? "norope" : "{o.kind}{num_spelling(o.scale)}"
}

// ===== DlimConfiguration sources (dasllama_config) =====

def private dlim_cpu_source_impl(var c : DlimCpuConfig) {
    // the one sanctioned backend-select side effect — the identity itself is a pure formatter
    select_matmul_backend_for_load_()
    c.backend = dlim_backend_name()   // the cross-box bake's target alias when one is armed
    c.q8_mr = active_q8_layout_mr()
    c.q8_wbias = active_q8_wbias()
    c.q8_kgroup = active_q8_kgroup()
    c.kq_mr |> resize(KQ_FMT_COUNT)
    for (f in type<KqFmt>) {
        if (kq_sb(f)) {
            c.kq_mr[int(f)] = active_kq_layout_mr(kq_schema_id(f))
        }
    }
    set_dlim_b32_mr(c) $(f) => active_b32_layout_mr(f)
    // OUTCOME, not request: a backend without s16 twins keeps f32 scale planes
    c.wscale_f16 = g_wscale_f16 && kernel_backend_has_wscale16()
    c.iq3s_lut = iq3s_serve_lut()
    c.rope_override = rope_override_spelling()
    c.rows_f32 = active_rows_f32()
    c.no_head = !nextn_head_()
}

def private dlim_metal_source_impl(var c : DlimMetalConfig) : bool {
    if (get_metal_mode() == MetalMode.off || !has_decode_override("metal")) {
        return false
    }
    c.mode = "{get_metal_mode()}"
    return true
}

[init]
def dlim_config_sources_register() {
    set_dlim_cpu_source(@@dlim_cpu_source_impl)
    set_dlim_metal_source(@@dlim_metal_source_impl)
}

//! The Model's plane pair for a kq format - the dispatcher every plane-form consumer keys on.
def kq_planes_of(t : Model; fmt : KqFmt; var kq : array<uint8> const?&; var ks : array<uint8> const?&) {
    if (!kq_sb(fmt)) {
        panic("kq_planes_of: '{fmt}' has no kq plane pair")
    }
    unsafe {
        kq = addr(t.kq[int(fmt)].q)
        ks = addr(t.kq[int(fmt)].s)
    }
}

//! `f`'s quant and scale planes in `t` through `blk`: a superblock
//! format's kq-table slot, or the per-32 and mx4 formats' own pair;
//! false for a format that keeps no such pair
def kq_plane_pair(var t : Model; f : KqFmt;
                  blk : block<(var q : array<uint8>; var s : array<uint8>) : void>) : bool {
    if (kq_sb(f)) {
        invoke(blk, t.kq[int(f)].q, t.kq[int(f)].s)
    } elif (f == KqFmt.q51) {
        invoke(blk, t.q51q, t.q51s)
    } elif (f == KqFmt.iq4nl32) {
        invoke(blk, t.iq4nl32q, t.iq4nl32s)
    } elif (f == KqFmt.q4032) {
        invoke(blk, t.q4032q, t.q4032s)
    } elif (f == KqFmt.q5032) {
        invoke(blk, t.q5032q, t.q5032s)
    } elif (f == KqFmt.mx4) {
        invoke(blk, t.mxq, t.mxs)
    } elif (f == KqFmt.mlx4) {
        invoke(blk, t.mlx4q, t.mlx4s)
    } elif (f == KqFmt.mlx8) {
        invoke(blk, t.mlx8q, t.mlx8s)
    } elif (f == KqFmt.mlx4b) {
        invoke(blk, t.mlx4bq, t.mlx4bs)
    } elif (f == KqFmt.mlx8b) {
        invoke(blk, t.mlx8bq, t.mlx8bs)
    } elif (f == KqFmt.mlx6b) {
        invoke(blk, t.mlx6bq, t.mlx6bs)
    } elif (f == KqFmt.q20) {
        invoke(blk, t.q20q, t.q20s)
    } elif (f == KqFmt.q10) {
        invoke(blk, t.q10q, t.q10s)
    } else {
        return false
    }
    return true
}

//! the affine members' plane bytes, quant and scale planes summed
def mlx_plane_bytes(t : Model) : tuple<q : int64; s : int64> {
    return (q = long_length(t.mlx4q) + long_length(t.mlx8q) + long_length(t.mlx4bq) + long_length(t.mlx8bq) + long_length(t.mlx6bq),
            s = long_length(t.mlx4s) + long_length(t.mlx8s) + long_length(t.mlx4bs) + long_length(t.mlx8bs) + long_length(t.mlx6bs))
}

//! the read-only twin: `f`'s plane pair in a const `t`
//! deliberate twin: `var t : auto` loops inference on a const Model
def kq_plane_pair(t : Model; f : KqFmt;
                  blk : block<(q : array<uint8>; s : array<uint8>) : void>) : bool {
    if (kq_sb(f)) {
        invoke(blk, t.kq[int(f)].q, t.kq[int(f)].s)
    } elif (f == KqFmt.q51) {
        invoke(blk, t.q51q, t.q51s)
    } elif (f == KqFmt.iq4nl32) {
        invoke(blk, t.iq4nl32q, t.iq4nl32s)
    } elif (f == KqFmt.q4032) {
        invoke(blk, t.q4032q, t.q4032s)
    } elif (f == KqFmt.q5032) {
        invoke(blk, t.q5032q, t.q5032s)
    } elif (f == KqFmt.mx4) {
        invoke(blk, t.mxq, t.mxs)
    } elif (f == KqFmt.mlx4) {
        invoke(blk, t.mlx4q, t.mlx4s)
    } elif (f == KqFmt.mlx8) {
        invoke(blk, t.mlx8q, t.mlx8s)
    } elif (f == KqFmt.mlx4b) {
        invoke(blk, t.mlx4bq, t.mlx4bs)
    } elif (f == KqFmt.mlx8b) {
        invoke(blk, t.mlx8bq, t.mlx8bs)
    } elif (f == KqFmt.mlx6b) {
        invoke(blk, t.mlx6bq, t.mlx6bs)
    } elif (f == KqFmt.q20) {
        invoke(blk, t.q20q, t.q20s)
    } elif (f == KqFmt.q10) {
        invoke(blk, t.q10q, t.q10s)
    } else {
        return false
    }
    return true
}

[arch(at="../ARCHITECTURE_ENGINE_FORMATS.md#per-32-rail")]
def kq_fmt_row_ok(f : KqFmt; n : int64) : KqFmt {
    let on32 = n % KQ_B32_ELEMS == 0l
    let off256 = n % KQ_SB_ELEMS != 0l
    if (kq_mlx_affine(f)) {
        if (n % MLX_GROUP != 0l) {   //! the disk form is whole 64-groups: no row of the format can fall off them, and no q8 copy is made
            panic("dasLLAMA: a {n}-wide {f} row is not whole {MLX_GROUP}-weight groups")
        }
        return f
    }
    if (f == KqFmt.q51 || f == KqFmt.q5032) return on32 ? f : KqFmt.q8
    if (kq_grouped_b32(f)) return n % kq_group_elems(f) == 0l ? f : KqFmt.q8
    if (f == KqFmt.iq4nl && off256) return on32 ? KqFmt.iq4nl32 : KqFmt.q8
    if (f == KqFmt.q40 && off256) return on32 ? KqFmt.q4032 : KqFmt.q8
    return (f == KqFmt.k5 || f == KqFmt.nv4) && off256 ? KqFmt.q8 : f   //! NVFP4's 64-weight disk block lands on rows the superblock member cannot hold
}

def kq_fmt_expert_ok(f : KqFmt; n : int64) : KqFmt => kq_fmt_row_ok(f, n)

// Any K-quant-tagged expert stack in layer `l`? (The MoE dispatch and prefill gates branch on this.)
def moe_layer_kq(t : Model; l : int64) : bool =>
    fmt_at(t.we1_fmt, l) != KqFmt.q8 || fmt_at(t.we2_fmt, l) != KqFmt.q8 || fmt_at(t.we3_fmt, l) != KqFmt.q8

// Any expert stack on the SUPERBLOCK kq lattice? (q51 excluded — its grouped-prefill kernels are
// always available, so it never gates on kq_repacked / the kq batch tile.)
def moe_layer_sb_kq(t : Model; l : int64) : bool =>
    kq_sb(fmt_at(t.we1_fmt, l)) || kq_sb(fmt_at(t.we2_fmt, l)) || kq_sb(fmt_at(t.we3_fmt, l))

// the active grp<mr> interleave of a repacked kq plane (1 = disk order / not repacked)
def kq_active_mr(t : Model; f : KqFmt) : int64 => t.kq_repacked ? t.kq[int(f)].mr : 1l

//! A lattice plane's image section / streamed-plane name: the format's spelling plus the plane
//! letter (`k4q`, `k4s`) - the one spelling the image walk, the stream rail and the blob transforms share.
def kq_plane_name(f : KqFmt; plane : string) : string => "{f}{plane}"

//! Freeze the active backend's interleave onto every lattice plane pair - the load's repack
//! record, which every kq_active_mr consumer reads after.
def kq_freeze_repack_mr(var t : Model) {
    for (f in type<KqFmt>) {
        if (kq_sb(f)) {
            t.kq[int(f)].mr = active_kq_layout_mr(kq_schema_id(f))
        }
    }
}

//! The frozen interleaves as one log line: `k4 grp4, k5 grp4, ...`.
def kq_repack_mr_report(t : Model) : string {
    let parts <- [for (f in type<KqFmt>); "{f} grp{t.kq[int(f)].mr}"; where kq_sb(f)]
    return join(parts, ", ")
}

//! Load a llama-architecture GGUF into the split layout at the requested precision — straight into
//! `mode`'s storage (pre-quantized tensors transcode block-for-block; a Q8 load never holds the
//! dense fp32 weights). Norms stay fp32 in fblob; vocab derives from token_embd.
var private g_weights_epoch = 0l

//! Monotonic count of global weight drops this process (`bump_weights_epoch`): the carriers whose loads drop their own
//! device slabs whole (Pocket, StyleTTS2) and the tests' explicit drops. A map or a load moves it no more.
def public weights_epoch() : int64 => g_weights_epoch

var private g_weights_epoch_listeners : array<function<void>>

//! Subscribe a drop-everything reaction to the global drop (`bump_weights_epoch`) - for device caches keyed by HOST
//! ADDRESS ([init]-time is the registration home; a drop never runs mid-step).
def public register_weights_epoch_listener(f : function<void>) {
    g_weights_epoch_listeners |> push(f)
}

//! Drop every address-keyed device cache at once: the global drop a carrier whose load replaces its own slabs whole asks for
def public bump_weights_epoch() {
    g_weights_epoch++
    for (f in g_weights_epoch_listeners) {
        invoke(f)
    }
}

var private g_weights_release_listeners : array<function<(base : void?; bytes : uint64) : void>>

//! Subscribe a reaction to a weight backing let go - for device caches keyed by HOST ADDRESS: each drops what it keyed
//! inside the released range ([init]-time is the registration home)
def public register_weights_release_listener(f : function<(base : void?; bytes : uint64) : void>) {
    g_weights_release_listeners |> push(f)
}

//! The bytes at [base, base + bytes) stop being weights: every release listener drops what it keyed inside them, before
//! the memory goes - `image_backing_release` and `release_plane` report every backing they let go
[arch(at = "../ARCHITECTURE_RUNTIME.md#weights-drop-on-release")]
def public weights_released(base : void?; bytes : uint64) {
    return if (base == null || bytes == 0ul)
    for (f in g_weights_release_listeners) {
        invoke(f, base, bytes)
    }
}
//! Resident memory footprint of a loaded model, in bytes, broken down by region. aux_fp32 is the
//! embedding + norms (always kept); weight_fp32 is the dense big weights (only in fp32 mode — a
//! quantized model should show this as 0). The detector for the memory-honest refactor.
struct MemFootprint {
    aux_fp32_bytes : int64
    weight_fp32_bytes : int64
    q8_bytes : int64
    q8_scale_bytes : int64
    mx4_bytes : int64
    mx4_scale_bytes : int64
    kq_bytes : int64         // native K-quant planes: quant payloads (k4q+k5q+k6q+q40q)
    kq_scale_bytes : int64   // ... and their scale planes (k4s+k5s+k6s+q40s)
    total : int64
}

def footprint(t : Model) : MemFootprint {
    // long_length throughout: the big blobs exceed INT_MAX elements on 20B-class models (gpt-oss
    // qblob/mxq), where int length() panics interpreted and silently truncates under the JIT
    let aux = long_length(t.fblob) * 4l
    let wf = long_length(t.wblob) * 4l
    let q8 = long_length(t.qblob)                 // int8 -> 1 byte each
    let q8s = long_length(t.qscales) * 4l + long_length(t.qscales16) * 2l
    let mx4 = long_length(t.mxq)                  // uint8 (two nibbles) -> 1 byte each
    let mx4s = long_length(t.mxs)                 // raw E8M0 -> 1 byte per 32-block
    let kqb = kq_plane_bytes(t)
    let mlx = mlx_plane_bytes(t)
    let kq = kqb.q + long_length(t.q51q) + long_length(t.iq4nl32q) + long_length(t.q4032q) + long_length(t.q5032q) + long_length(t.q20q) + long_length(t.q10q) + mlx.q
    let kqs = kqb.s + long_length(t.q51s) + long_length(t.iq4nl32s) + long_length(t.q4032s) + long_length(t.q5032s) + long_length(t.q20s) + long_length(t.q10s) + mlx.s
    return MemFootprint(aux_fp32_bytes = aux, weight_fp32_bytes = wf, q8_bytes = q8, q8_scale_bytes = q8s,
                        mx4_bytes = mx4, mx4_scale_bytes = mx4s,
                        kq_bytes = kq, kq_scale_bytes = kqs,
                        total = aux + wf + q8 + q8s + mx4 + mx4s + kq + kqs)
}

//! A caller-owned paged KV-cache pool (`create_kv_pool_`). Pages chunk POSITIONS; ONE allocation
//! unit = a page GROUP (the {K,V}-pages of every owning layer for the same `page_rows` span), so a
//! session's block table is one int per span. Keep the pool alive as long as its sessions.
struct KVPool {
    page_rows : int64            // P: positions per page (fixed at create)
    kdt : KVDtype                // KV codec of every session in this pool
    vdt : KVDtype
    nblobs : int64               // owning layers (shared-KV layers alias — see blob_of)
    capacity_groups : int64      // groups each blob currently holds (grows geometrically)
    reserve_groups : int64       //!< groups the blobs' address room holds (`kv_pool_reserve`): growth up to it moves no blob
    blob_of : array<int64>       // layer -> owning blob index (shared layers -> their source's)
    krow_bytes : array<int64>    // per blob: one position row's K bytes
    vrow_bytes : array<int64>
    kblobs : array<array<uint8>> // per blob: capacity_groups pages of page_rows rows each
    vblobs : array<array<uint8>>
    free_groups : array<int>     // LIFO free list
    refcnt : array<int>          // per group; 0/1 today (the prefix cache bumps it later)
    gen : array<uint64>          //!< per group: the process-wide stamp of its allocation - a group freed and taken again reads a new one
    qsa_plane : bool             //!< an indexer model's pool: its last blob is the plane of raw indexer keys, K-only and no layer's (`qsa_row_bytes` a position)
    qsa_keyless : bool           //!< a writer that keeps no indexer keys wrote rows into the pages: the plane is not the sessions' own, and nothing takes keys off it
}

//! the pool's plane of raw indexer keys, -1 where it holds none
def kv_pool_qsa_blob(p : KVPool) : int64 => p.qsa_plane ? p.nblobs - 1l : -1l

var private g_kv_group_gen = 0ul

var private g_kv_release_listeners : array<function<(var s : Session) : void>>

//! Subscribe to a paged session returning its pages (`release_kv_pages_`), called before the first group is released.
def public register_kv_release_listener(f : function<(var s : Session) : void>) {
    g_kv_release_listeners |> push(f)
}

//! Allocated KV pool bytes (capacity, not just referenced pages) — the sum of every blob's
//! K and V backing arrays. Empty (0) for flat serving, where KV lives inside each session.
def kv_pool_bytes(pool : KVPool) : int64 {
    var total = 0l
    for (kb in pool.kblobs) {
        total += long_length(kb)   // a grown blob can exceed INT_MAX bytes on big-ctx models
    }
    for (vb in pool.vblobs) {
        total += long_length(vb)
    }
    return total
}

//! Sampling parameters. Defaults are greedy (temp = 0, all cutoffs/penalties off) — bit-identical
//! to argmax. Cutoff order: top-k on logits, then top-p and min-p on the softmaxed probabilities.
//! The sampler is dasllama_sampling's; the struct lives here so a Session can point at its caller's.
struct SamplingParams {
    temp : float = 0.0             // <= 0 => greedy argmax; otherwise softmax temperature
    top_k : int64 = 0l             // <= 0 or >= vocab => no top-k cutoff
    top_p : float = 1.0            // nucleus: keep the smallest prob mass >= top_p (>= 1 = off)
    min_p : float = 0.0            // drop tokens with prob < min_p * max prob (<= 0 = off)
    penalty : float = 1.0          // multiplicative repetition penalty over recent tokens (1 = none; <= 0 treated as none)
    presence_penalty : float = 0.0   // subtracted from the logit of every distinct token in the window
    frequency_penalty : float = 0.0  // subtracted per occurrence in the window (OpenAI semantics)
    penalty_last_n : int64 = 64l   // penalty window (most recent N generated tokens)
}

//! The token admission a constrained stream carries: `admits` asks whether a token may come next, `commit`
//! advances past the token the sampler emitted; null = unconstrained. A dead end (nothing admitted) returns -1
//! from the sampler with `Session.constrain_dead` set; the mechanism is `ARCHITECTURE_ENGINE.md`'s sampler charter.
class TokenConstraint {
    def abstract admits(tok : int64) : bool
    def abstract commit(tok : int64) : void
    def admit_all(var ok : array<bool>) : void {
        //! `ok[tok]` = `admits(tok)` for the whole row, in one call: a constraint that can answer for every
        //! token at once overrides it
        for (flag, tok in ok, count()) {
            flag = admits(int64(tok))
        }
    }
}

//! The owner of a constraint: a request, then the stream that admits it. Freed with its holder, so no
//! holder's finalizer needs `unsafe` for the pointer; a `Session` only borrows the pointer.
struct TokenConstraintBox {
    @do_not_delete constraint : TokenConstraint?
}

def finalize(var b : TokenConstraintBox) {
    unsafe {
        delete b.constraint
    }
}

//! One survivor of the sampler's top-k selection: the token and its logit, then its probability.
struct SampleCand {
    id : int64
    v : float
}

//! A Session's identity for its device-resident deltanet state; the finalizer drops the GPU tier's
//! copies that state owns before its addresses can be reused.
struct DnOwner {
    state_lo : uint64
    state_hi : uint64
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def finalize(var o : DnOwner) {
    moe_gpu_dn_release(o.state_lo, o.state_hi)
}

var private g_session_release_listeners : array<function<(uid : uint64) : void>>

//! Subscribe to a session's release: `delete` of the Session - the facade's and the scheduler's stream release alike.
def public register_session_release_listener(f : function<(uid : uint64) : void>) {
    g_session_release_listeners |> push(f)
}

//! A Session's uid as the device mirrors key it; the finalizer tells every listener the session is gone.
struct SessionOwner {
    uid : uint64
}

[arch(at="../ARCHITECTURE_GPU_MTP.md#dn-slot-pool")]
def finalize(var o : SessionOwner) {
    if (o.uid != 0ul) {
        for (f in g_session_release_listeners) {
            invoke(f, o.uid)
        }
        o.uid = 0ul
    }
}

//! A session's forward-only state at one position: the recurrent layers' conv history and S, and
//! the n-gram side input's ring and window. With the K/V rows below `pos` it continues a prompt.
struct DnSnapshot {
    pos : int64
    @pool @exact_size conv : array<float>
    @pool @exact_size state : array<float>
    @pool @exact_size ple_hist : array<float>
    @pool @exact_size ple_prev : array<int64>
    @exact_size mtp_h : array<float>   //! the draft head's carry at `pos` - empty when it stood elsewhere
}

//! Per-step scratch buffers and the KV cache (allocated once, reused every token).
struct Session {
    // Stable identity for device-side mirrors (Metal decode KV mirror keys on it): monotonic per
    // context, assigned once in make_run_state. Address keying is unsound — schedulers churn
    // same-geometry sessions (ABA) and Stream erase memmoves Sessions. 0 = never assigned.
    uid : uint64
    owner : SessionOwner      //! `uid` again: its finalizer, first of the fields, releases what the drivers key on it
    n_past : int64            // absolute position of the next token to eval (0 at session start); advanced by eval()
    // batched-prefill mask override: 0 = causal; > 0 = queries at [attn_uniform_lo, attn_uniform_end)
    // attend [the sliding-window floor, attn_uniform_end) — the non-causal image span (gemma vision);
    // queries outside stay causal. forward_prefill_embd sets/clears; prefill_attention + GPU guards read.
    attn_uniform_end : int64
    attn_uniform_lo : int64   // meaningful only while attn_uniform_end > 0
    rng : int4                // sampling RNG state (seeded in make_run_state; reseed via set_seed)
    recent : array<int64>     // recently generated tokens, for the repetition penalty
    sample_scratch : array<float>  // vocab-sized scratch for the reference sampler (top-k off)
    @scratch @exact_size cand : array<SampleCand>   //! the top-k sampler's candidate list, a reused buffer: the k largest logits (ties at the k-th kept), ascending by id after selection
    @scratch @exact_size cand_full : array<SampleCand>   //! a constrained draw's copy of the candidates' logits: the draw runs unconstrained first, and a refused pick refilters from this copy
    @scratch @exact_size admitted : array<bool>   //! a constrained pick's whole-row answer: the tokens the constraint admits
    sampled : bool            //! the last sample_'s pick can differ from the raw argmax (a temperature, a penalty at temp 0, or a constraint - not a bare argmax): the Metal driver's greedy chain stands down
    @do_not_delete spec_params : SamplingParams?   //! the caller's sampler, set before a speculative round for its accept walk to draw with; null or a bare argmax (temp <= 0, penalties off) keeps the argmax-match walk
    mtp_pre_drawn : bool           //! the accept walk drew this session's next token already: the next sample_ returns mtp_pre_tok and clears this
    mtp_pre_tok : int64
    @do_not_delete spec_stops : array<int64>?   //! the caller's stop ids for a speculative round: the accept walk ends on a draft among them, so no row stands past a finishing token; null = none
    dn_stops : array<int64>        //! the positions strictly inside the next prefill call's rows a recurrent model's prefill leaves the state at (ascending): the caller's checkpoint stops, so one window carries several
    dn_captures : array<DnSnapshot>   //! the prefill's answer to `dn_stops`, one snapshot a stop in order (`pos` the stop), the window's own arrays - the caller files and clears them
    dn_captured : bool             //! the serving prefill filled `dn_captures`; a window that leaves them unfilled is refused after the call
    @scratch dn_cap_rows : array<int64>   //! a layer's walk: each capture's row inside the window
    @scratch dn_cap_state_addr : array<uint64>    //! ... for the layer (an address, so no delete reaches the capture's array)
    pick_asked : bool              //! the caller's sampler is a bare argmax: a device driver may land the row's pick alone and leave `logits` unwritten (the scheduler sets it a step)
    sel_row1 : int64               //! one past the landing row this session's step sampled through the device's selection ([[sel_landed]]); 0 = the rows landed
    mtp_depth_cap : int64          //! the deepest round this session's caller can take the drafts of (0 = the round's depth): a stream whose emitted tokens may queue a forced close takes depth 1
    pick_ready : bool              //! the driver landed the pick: the next sample_ returns pick_tok and clears this
    pick_tok : int64
    @do_not_delete constrain : TokenConstraint?   //! the stream's token admission (null = none); the stream owns it
    constrain_dead : bool     //! the last sample_ found no token the constraint admits and returned -1
    // last-generation timing, filled by the streaming generate() and read by stats()
    stat_n_prefill : int64    // prompt tokens prefilled
    stat_prefill_us : int64   // wall time to prefill the prompt (microseconds)
    stat_n_gen : int64        // tokens generated
    stat_gen_us : int64       // wall time of the generation loop (microseconds)
    stat_ttft_us : int64      // time-to-first-token: prefill + first forward (microseconds)
    x : array<float>          // residual stream (dim)
    @scratch @exact_size xb : array<float>         // scratch (dim): rmsnorm out, attention out
    xb2 : array<float>        // scratch (dim): attention output projection
    hb : array<float>         // FFN hidden (hidden_dim)
    hb2 : array<float>        // FFN gate (hidden_dim)
    q : array<float>          // query (dim)
    k : array<float>          // key, this position (kv_dim)
    v : array<float>          // value, this position (kv_dim)
    att : array<float>        // attention scores, one seq_len row PER HEAD (head h at h*seq_len) —
                              // the per-token forward() path threads over heads past the decode threshold
    @scratch att_b : array<float>      // batched prefill attention scores, one (start_pos+npos)-wide row PER HEAD
                              // so the head loop threads with no shared scratch (sized in forward_prefill)
    logits : array<float>     // output logits (vocab_size)
    xq : array<int8>          // activation quantized to Q8 (sized max(dim, hidden_dim)) for the Q8·Q8 kernel
    xs : array<float>         // per-block activation scales (sized max(dim, hidden_dim) / 32)
    // q8_0-K decode query, quantized ONCE per token after RoPE (empty unless kv_dtype_k == q8_0;
    // batched decode resizes to nrows × qd). Dedicated planes: xq/xs hold the LIVE input quants
    // while the fused chain's stage-0 q epilogues fill these
    @scratch attq : array<int8>        // quantized query rows (qd)
    @scratch atts : array<float>       // ... and their per-32-block scales (qd / 32)
    // fused decode-chain scratch (team_parallel_stages): the FFN chain's stage-0 workers requant
    // their activated-hidden rows while OTHER chunks still read the input quants in xq/xs, so the
    // requant needs its own buffers; chain_stages is the reused stage-def array (no per-layer alloc)
    xq2 : array<int8>         // activated-hidden requant quants (ffn width)
    xs2 : array<float>        // ... and their scales (ffn width / 32)
    // K-quant activation block sums: sum of each 16 quants of xq / xq2 (the K-quant dot's offset
    // term is o * Σq_a per weight sub-block). Filled by quantize_q8_0_bs_into alongside xq/xs
    // on the kq-native paths; sized always (~KB)
    xbs : array<int>          // per-16 sums of xq (sized max(dim, hidden_dim) / 16)
    xbs2 : array<int>         // per-16 sums of xq2 (ffn width / 16)
    kxq : array<int8>         // Q8_K-form activation quants (kq v2 — every kq weight reads these; sized maxn)
    kxs : array<float>        // Q8_K per-256 activation scales (maxn / 256)
    kxbs : array<int>         // Q8_K per-16 activation sums (maxn / 16)
    @scratch chain_stages : array<int3>  // stage defs, int3(range_begin, range_end, num_chunks)
    // flash-decode attention partials (fused chain, ctx > FLASH_DECODE_SLICE): per (head, slice)
    // running max / exp-sum / unnormalized AV accumulator, combined per head in the chain's
    // combine stage. Sized lazily on first deep-ctx use (n_heads x nsl [x head_size])
    @scratch fl_m : array<float>
    @scratch fl_l : array<float>
    @scratch fl_o : array<float>
    // KV cache — codec-encoded byte blobs (dtype fixed per session at create). Layout is ragged
    // per layer: layer l's slab starts at byte kv_bprefix_*[l] * seq_len. Shared-KV layers alias
    // their source layer's slab (same prefix value).
    kv_dtype_k : KVDtype      // key codec, snapshotted from the module knob in make_run_state
    kv_dtype_v : KVDtype      // value codec (independent of K by design)
    // resident-driver mirror ownership: gen stamps which session's rows the device KV mirror
    // holds (0 = never resident-prefilled); rdec_host_current = the host KV holds everything the mirror does
    rdec_gen : int64
    rdec_region : int64         //! the mirror region the claim above sits in (meaningful only while `rdec_gen` matches that region's)
    rdec_host_current : bool
    device_kv : bool            //! the K/V lives ONLY in the armed GPU driver's mirror region: no host cache is allocated
    kv_pinned : bool            //! a device-home session of a home that keeps its own regions (`DeviceHomeSeat`): no other session takes its region while it lives
    dn_slice_snaps : int        //! the checkpoint rows its recurrent slice keeps on such a home (0: the home's default)
    kv_ring_floor : int64       //! the earliest position a continuation may start at: a GPU mirror that rings the sliding layers holds their history from there on (0 = everywhere)
    kv_signs : array<float>   // tq4 rotation signs (±1, max head_size; smaller heads use a prefix)
    @exact_size key_cache : array<uint8>
    @exact_size value_cache : array<uint8>
    kv_bprefix_k : array<int64>  // per-layer row-BYTE prefix (seq_len-independent)
    kv_bprefix_v : array<int64>
    kv_runs : array<KVRun>       // per-layer physical-run scratch (kv_runs fills it; flat = 1 entry)
    // paged sessions (make_run_state_paged): the cache lives in a caller-owned pool and the flat
    // slabs above stay EMPTY; block_table[i] = the page group holding positions [i*P, (i+1)*P),
    // grown on demand by kv_ensure. Flat sessions: kv_pool == null, block_table empty.
    @do_not_delete kv_pool : KVPool?   // borrowed — the pool outlives its sessions
    block_table : array<int>
    //! set by a caller that reads the whole x_b plane after a prefill: every row of the last layer's FFN tail
    keep_hidden : bool
    // batched prefill scratch — empty until forward_prefill sizes them to npos × ... (see forward_prefill)
    @pool @exact_size x_b : array<float>        // residual stream (npos x dim)
    @scratch @exact_size xb_b : array<float>       // rmsnorm / attention out (npos x dim)
    @scratch @exact_size xb2_b : array<float>      // attention output projection (npos x dim)
    @scratch @exact_size q_b : array<float>        // queries (npos x dim)
    @scratch @exact_size k_b : array<float>        // keys before cache store (npos x kv_dim)
    @scratch @exact_size v_b : array<float>        // values before cache store (npos x kv_dim)
    @scratch @exact_size hb_b : array<float>       // FFN hidden (npos x hidden_dim)
    @scratch @exact_size hb2_b : array<float>      // FFN gate (npos x hidden_dim)
    @scratch @exact_size xqb : array<int8>         // batched activation Q8 quants (npos x max(dim, hidden_dim))
    @scratch @exact_size xsb : array<float>        // batched activation Q8 scales (npos x max(dim, hidden_dim) / 32)
    @scratch xbsb : array<int>         // batched per-16 activation sums (npos x maxn / 16) — the kq batch tile's offset term
    @scratch kxqb : array<int8>        // batched Q8_K-form quants (kq v2 MoE gather source; lazily sized npos x dim)
    @scratch kxsb : array<float>       // batched Q8_K per-256 scales (npos x dim / 256)
    @scratch kxbsb : array<int>        // batched Q8_K per-16 sums (npos x dim / 16)
    // flash-attention per-head packing scratch (empty unless AttnPrefillMode.flash; sized in
    // forward_prefill to n_heads × tile, so each head's tile work is contention-free when threaded)
    @scratch fa_q : array<float>       // packed Q tile [n_heads × QT × head_size]
    @scratch fa_k : array<float>       // packed Kᵀ tile [n_heads × head_size × KV]
    @scratch fa_v : array<float>       // packed V tile  [n_heads × KV × head_size]
    @scratch fa_kq : array<float>      // score / prob tile [n_heads × QT × KV]
    @scratch fa_vkq : array<float>     // output accumulator [n_heads × QT × head_size]
    @scratch fa_tmp : array<float>     // per-head one-row dequant staging for the Kᵀ pack [n_heads × head_size]
    // RoPE cos/sin table (empty until forward_prefill builds it, sized npos x head_size/2). angle
    // = pos*freq is identical across heads AND layers, precomputed once. Kept LOCAL (run-state, not
    // a module global) so jobque fork-context cloning stays cheap.
    @scratch @exact_size rope_cos : array<float>
    @scratch @exact_size rope_sin : array<float>
    // second table for sliding layers when the arch ropes them differently (has_dual_rope — Gemma3:
    // θ=10k unscaled local vs θ=1M linear-scaled global); empty otherwise
    @scratch @exact_size rope_cos_swa : array<float>
    @scratch @exact_size rope_sin_swa : array<float>
    // qwen3vl mrope (rope_sections): rope position = row index + rope_pos_delta — an image span
    // advances the sequence position by max(grid nx, ny), not by its row count, so the delta goes
    // negative after each image. Applies ONLY where rope angles are computed, never to KV indexing.
    rope_pos_delta : int64
    // transient, one prefill call: per-row (t,h,w,e) positions overriding start_pos+pi in the rope
    // table build (the image-span quantum); empty = sequential positions
    @scratch mrope_pos : array<int4>
    // transient, one prefill call (qwen3vl deepstack): the wide image quantum's tail slices
    // [npos × n_deepstack·dim] — slice l adds to x_b after layer l while ds_active
    @scratch ds_embd : array<float>
    ds_active : bool
    // transient, one prefill call: a BORROWED view of the caller's wide quantum (row stride
    // wide_stride, first row wide_soff) — a wide-capable override uploads it whole and
    // extracts slices on the GPU; the CPU fallback splits it via ds_split_quantum
    @do_not_delete wide_src : float const?   // a borrow, never owned
    wide_stride : int64
    wide_soff : int64
    // MoE scratch (sized in make_run_state when n_expert > 0; empty for dense arches)
    moe_logits : array<float>   // router logits, then probs (n_expert)
    moe_w : array<float>        // the selected top-k weights (n_expert_used)
    moe_idx : array<int64>      // the selected top-k expert ids (n_expert_used)
    moe_acc : array<float>      // weighted expert-output accumulator (dim)
    moe_ao : array<float>       // gemma4 MoE: attn_out held while its two branches read three norms of it (dim; moe_dense_shexp only)
    // decode dispatch-fuse scratch: all k routed experts' projections run as region-list GEMVs
    @scratch @exact_size moe_offs : array<int64>     // packed (weight, activation) element-offset pairs (2 per region)
    @scratch @exact_size moe_boffs : array<int64>    // per-region fblob bias offsets for the biased groupn forms (k)
    @scratch @exact_size moe_gu : array<float>       // fused gate outputs (k x n_ff_exp)
    @scratch @exact_size moe_gu2 : array<float>      // fused up outputs (k x n_ff_exp)
    @scratch @exact_size moe_dn : array<float>       // fused down outputs (k x dim)
    @scratch @exact_size moe_dq : array<int8>        // the k activated-hidden rows requantized (k x n_ff_exp)
    @scratch @exact_size moe_ds : array<float>       // ... and their scales (k x n_ff_exp / 32)
    // heat-cache split-FFN scratch (decode: hits ride the GPU chain async, misses stay CPU)
    @scratch moe_hdn : array<float>      // GPU hit-expert down outputs, compacted (nhits x dim)
    @scratch heat_hit : array<int8>      // per routed position: 1 = served by the heat cache
    @scratch heat_o1 : array<int64>      // compacted pool-coordinate offsets for the hit dispatch
    @scratch heat_o3 : array<int64>
    @scratch heat_o2 : array<int64>
    // the layer's rmsnormed activation quantized ONCE and reused across every expert's gate/up
    // matmul — dedicated buffers because the down-projections quantize s.hb into the shared xq/xs
    moe_xq : array<int8>        // xb's Q8 quants (dim)
    moe_xs : array<float>       // xb's per-block scales (dim / 32)
    // K-quant activation block sums for the expert dispatch (the moe twins of xbs/xbs2, filled
    // by the bs quantizers only on layers with kq-tagged expert stacks; sized always — ~KB)
    @scratch @exact_size moe_dbs : array<int>        // per-16 sums of moe_dq (k x n_ff_exp / 16)
    // grouped MoE prefill scratch — sized per prefill by ffn_moe_prefill_grouped; empty for dense
    // arches, decode, and the per-position reference path
    @scratch moe_rlog : array<float>     // batched router logits (npos x n_expert)
    @scratch moe_idx_b : array<int64>    // per-position selected expert ids (npos x k)
    @scratch moe_w_b : array<float>      // per-position selected weights (npos x k)
    @scratch moe_gl_b : array<float>     // per-position shared-expert sigmoid gates (npos; shexp arches only)
    @scratch moe_cnt : array<int64>      // per-expert bucket cursor, run END after the CSR fill (n_expert)
    @scratch moe_bkt : array<int64>      // (position*k + slot) entries grouped by expert (npos x k)
    @scratch moe_inv : array<uint>       // grid -> bucket row map (bkt's inverse; GPU combine arm only)
    @scratch moe_gxq : array<int8>       // one bucket's gathered activation quants (npos x dim)
    @scratch moe_gxs : array<float>      // one bucket's gathered activation scales (npos x dim/32)
    @scratch moe_gxbs : array<int>       // ... and their per-16 sums (npos x dim/16; kq-expert layers only)
    @scratch moe_hbs : array<int>        // bucket hidden requant per-16 sums (npos x nfx/16; kq-expert layers only)
    @scratch moe_ord : array<int2>       // fused-prefill LPT region order (x = expert, y = bucket cnt; capacity ne)
    // fused-prefill region triples (woff, row0, cnt) + per-expert bias offsets, one set per
    // projection — cleared and refilled per layer, capacity persists (no per-layer alloc)
    @scratch moe_offs1 : array<int64>    // gate regions (3 per touched expert)
    @scratch moe_offs3 : array<int64>    // up regions
    @scratch moe_offs2 : array<int64>    // down regions
    @scratch moe_boffs1 : array<int64>   // gate bias offsets (moe_exps_bias arches)
    @scratch moe_boffs3 : array<int64>   // up bias offsets
    @scratch moe_boffs2 : array<int64>   // down bias offsets
    @scratch moe_ghb : array<float>      // bucket gate outputs (npos x max(n_ff_exp, n_ff_shexp))
    @scratch moe_ghb2 : array<float>     // bucket up outputs (same shape)
    @scratch moe_hq : array<int8>        // bucket hidden requant quants (npos x max(n_ff_exp, n_ff_shexp))
    @scratch moe_hs : array<float>       // bucket hidden requant scales (same / 32)
    @scratch @exact_size moe_gout : array<float>     // bucket (then shared-expert) down-projection output (npos x dim)
    @scratch @exact_size moe_eout : array<float>     // routed expert outputs parked by (position, slot) (npos x k x dim)
    // the streamed-layer split (GPU streams+computes the LPT head of the regions, the CPU the tail, concurrently)
    @scratch moe_offs1_cpu : array<int64>   // the CPU tail of the gate/up/down region triples
    @scratch moe_offs3_cpu : array<int64>
    @scratch moe_offs2_cpu : array<int64>
    @scratch moe_w_gpu : array<float>      // routing weights with the CPU slots zeroed (the GPU combine's plane)
    @scratch moe_w_cpu : array<float>      // ... and with the GPU slots zeroed (the CPU reduce's)
    @scratch moe_exp_gpu : array<int8>   // per expert: 1 = this layer's GPU share (n_expert)
    @scratch @exact_size moe_gpu_out : array<float>  // the GPU half's combined rows (npos x dim), joined after the CPU half
    @scratch @exact_size moe_shout : array<float>    //! the shared expert's rows off the device chain (npos x dim)
    @scratch moe_sh_inv : array<uint>      //! the device shared expert's identity slot map (npos; the f16-fed arm)
    @scratch moe_sh_w : array<float>       //! the device shared expert's unit combine weights (npos; the f16-fed arm)
    ffn_offs : array<int64>     // dense/shexp gate+up fuse: 2 region (weight, activation) offset pairs
    ffn_gu : array<float>       // dense/shexp gate+up fuse output — gate half then up half (2 x max_ffn_width)
    @scratch @exact_size mx4_wq : array<int8>        // grouped-prefill expansion of ONE native-MXFP4 expert to exact Q8 (dim x n_ff_exp)
    @scratch @exact_size mx4_ws : array<float>       // ... and its per-block scales (same / 32); see expand_mx4_region_q8
    // gemma-4 E-series per-layer embeddings (PLE) scratch — empty unless config.n_embd_per_layer > 0.
    // ple_inp holds one (position, layer) side vector per row, POSITION-major: (p, l, i) at
    // p*(n_layers*ple) + l*ple + i. Sized to 1 position in make_run_state, npos in forward_prefill.
    @scratch ple_inp : array<float>      // the built per-(position, layer) side input (npos x n_layers x ple)
    @scratch ple_proj : array<float>     // model-proj scratch for the pre-step (npos x n_layers x ple)
    @scratch ple_gate : array<float>     // per-(position) gate vector for the layer block (npos x ple)
    @scratch ple_gpu_tokens : array<int64>  // stashed token rows for a driver-owned pre-step (see register_ple_gpu_gate)
    @scratch embd_ids : array<int64>        //!< the token id of each row of the embedding body about to prefill, `ple_embd_token` for a media row; empty = every row that token's
    ple_gpu_pending : bool      // forward_prefill skipped the CPU pre-step — the engaged driver builds it
    @scratch embed_gpu_tokens : array<int64>
    embed_gpu_pending : bool
    // qwen35 deltanet recurrent state (persists across tokens; zeroed at position 0) + scratch.
    // Empty unless config.recr_mask != 0. State is forward-only — dn_pos guards against rewind.
    dn_pos : int64                 // the next position the deltanet stack expects
    @exact_size dn_conv_state : array<float>   // per recurrent layer: (d_conv-1) history taps per channel, channel-major
    @exact_size dn_state : array<float>        // per recurrent layer: S — dt_rank heads x (d_state x d_state) f32
    dn_conv_prefix : array<int64>  // per-layer element offsets into the two above; -1 = attention layer
    dn_state_prefix : array<int64>
    dn_owner : DnOwner
    @exact_size dn_keys : array<float>   //!< a discrete home's device-home session's slot keys, one a layer, in place of `dn_state` / `dn_conv_state` (both empty)
    dn_card_state_len : int64          //!< the floats its slots hold in place of `dn_state`
    dn_card_conv_len : int64           //!< and in place of `dn_conv_state`
    dn_from_zero : bool            //!< a device-home session's state is zero and no slot holds it yet (`dn_reset`)
    dn_qkv : array<float>          // fused [q;k;v] projection out (conv_dim)
    dn_z : array<float>            // z gate projection (d_inner)
    dn_beta : array<float>         // per-v-head β (dt_rank)
    dn_g : array<float>            // per-v-head log-decay g (dt_rank)
    dn_conv_out : array<float>     // conv + SiLU output (conv_dim)
    dn_o : array<float>            // delta-rule output (d_inner)
    dn_sk : array<float>           // per-head kᵀS readout / delta scratch (dt_rank x d_state)
    // gated attention (config.q_gated): fused [q | gate] projection + the deinterleaved gate half
    dn_qg : array<float>           // decode: 2 x qd
    dn_qgate : array<float>        // decode: qd
    qsa_slot : array<int64>              // per layer, the draft head's last: its slot, -1 on a layer with no indexer
    qsa_trunk : int64                    // the trunk's slots: the slots past them are the draft head's, whose rows are best effort
    qsa_seq : int64                      // positions a slot holds
    qsa_blocks : int64                   // blocks a slot holds
    @exact_size qsa_rows : array<int64>  // per slot: positions [0, n) hold raw keys this session wrote
    @exact_size qsa_raw : array<float>   // [slot][position][indexer_head_size]: the raw key, through a half float
    @exact_size qsa_pool : array<float>  // [slot][block][indexer_head_size]: the block's pooled key, through a half float
    @exact_size qsa_half_row : array<uint16>
    @exact_size qsa_k : array<float>
    @exact_size qsa_q : array<float>     // one query: indexer_n_head heads
    @exact_size qsa_score : array<float> // a score a block
    @exact_size qsa_select_scores : array<float>
    @exact_size qsa_cells : array<int64> // the picked cells of one query, in position order
    qsa_kf : array<float>                // the picked cells' K rows of one kv head
    qsa_vf : array<float>                // ... and their V rows
    qsa_att : array<float>               // [head][picked cell]
    @scratch qsa_k_b : array<float>
    @scratch qsa_q_b : array<float>
    // prefill twins (sized per prefill by forward_prefill_alloc)
    @scratch dn_qkv_b : array<float>
    @scratch dn_z_b : array<float>
    @scratch dn_beta_b : array<float>
    @scratch dn_g_b : array<float>
    @scratch dn_o_b : array<float>
    @scratch dn_qg_b : array<float>
    @scratch dn_qgate_b : array<float>
    // chunked deltanet prefill scratch (DnPrefillMode.chunked only)
    @scratch dn_conv_b : array<float>       // batched conv + SiLU output (npos x conv_dim)
    @scratch dn_wtap : array<float>         // conv weights transposed tap-major for the batched form (d_conv x conv_dim)
    @scratch dn_cws : array<float>          // per-v-head chunk workspace slabs (dt_rank x dn_cws_head_size)
    @scratch dn_tail : array<float>         // GPU deltanet chain: last taps qkv rows back (conv-history store)
    // hyper-connections (config.hyper_conn): the wide residual and the mixer scratch. hc_res is
    // the residual the blocks scatter into; x / x_b hold the mixed block INPUT rows meanwhile
    hc_res : array<float>          // decode: hc x dim
    hc_xn : array<float>           // grouped-normed streams (hc x dim)
    hc_lo : array<float>           // low-rank (low_rank)
    hc_gate : array<float>         // the up projection (hc x dim)
    hc_inject : array<float>       // this block's scatter logits (hc), set by the mixer, read by the combine
    @scratch hc_res_b : array<float>       // prefill: npos x hc x dim
    @scratch hc_xn_b : array<float>        // npos x hc x dim
    @scratch hc_lo_b : array<float>        // npos x low_rank
    @scratch hc_gate_b : array<float>      // npos x hc x dim
    @scratch hc_inject_b : array<float>    // npos x hc
    // PLE n-gram side input (config.ple_layer >= 0): forward-only state like the deltanet's
    @pool ple_prev : array<int64>        // the last (ngram_size - 1) token ids, oldest first (-1 = none yet)
    @exact_size ple_ids : array<int64>   //! decode: the step's context, oldest first - the window as the step found it, then its token
    @exact_size ple_conv_hist : array<float>   // the conv's history ring: (taps-1)*dilation + 1 rows of hc x dim
    ple_ring_device : bool         //! the ring's current rows sit in the resident driver's device slot, not here (the driver syncs them up before a token and down before a pass)
    ple_side_ctx : bool            //! a prefill call's side rows go to the driver as ctx words (`ple_ctx_b`), not gathered: a device-home session whose home gathers them (`rdec_ngram_device`)
    ple_step_ctx : bool            //! ... and a decode step's: the pre-step left the token's ctx words in `ple_ctx_b`, `ple_emb` is not gathered
    @scratch ple_ctx_b : array<uint>   //! ... the words, [npos x ngram_size]: a row's token, then its predecessors as the gather's rule leaves them
    ple_emb : array<float>         // decode: the gathered heads x head_dim row
    ple_key : array<float>         // hc x dim
    ple_val : array<float>         // dim
    ple_gated : array<float>       // hc x dim
    ple_conv_out : array<float>    // hc x dim
    @scratch ple_emb_b : array<float>      // prefill: npos x (heads x head_dim)
    @scratch ple_key_b : array<float>      // npos x hc x dim
    @scratch ple_val_b : array<float>      // npos x dim
    // MTP/NextN self-spec state (empty unless config.n_layer_nextn > 0). mtp_h is the trunk's
    // post-output-norm hidden of the LAST evaluated position (the MTP draft-head handoff);
    // mtp_h_pos1 is that position PLUS ONE (0 = cold, keeps Session zero-init-safe).
    @pool @exact_size mtp_h : array<float>           // h_nextn (dim; hc x dim under hyper-connections - the wide residual before the head mixer)
    mtp_h0 : array<float>          // the verify batch's ROW-0 normed hidden (= h_pos). forward_prefill's
                                   // tail only stashes the LAST row, which a reject discards — this is
                                   // what re-seeds mtp_h so a rejected step needs no re-forward
    mtp_h_pos1 : int64
    @scratch @exact_size mtp_cat : array<float>         // eh_proj input [enorm(embed(tok)) ; hnorm(h)] (2*dim)
    @scratch @exact_size mtp_cat_b : array<float>       // prompt-warm eh_proj concat image ((npos-1) x 2*dim, scratch-sized per warm)
    @scratch mtp_xb_save : array<float>     // prompt-warm x_b preservation (the warm's eh_proj output rides x_b for the arch blocks; consumers like mtp_verify_row0 / embed_forward need the trunk hiddens back)
    @scratch mtp_hc_save : array<float>     // prompt-warm hc_res_b preservation (the warm's eh_proj output is the draft's wide residual rows; the verify reads the trunk's back)
    mtp_logits : array<float>      // verify-batch row-0 logits (vocab; the draft check reads its argmax)
    mtp_vbatch : array<int64>      // the 2-row verify batch [tok, draft] (persistent — no per-step alloc)
    @scratch @exact_size mtp_norm_b : array<float>      // verify-batch final-normed rows (npos x dim), input to the batched classifier
    @scratch @exact_size mtp_logits_b : array<float>   // verify-batch logits (rows x vocab), grown once to the round's width
    @scratch @exact_size mtp_hrows : array<float>      // verify-batch post-final-norm hidden rows (rows x dim) — the drafter's next input / the carry
    @scratch mtp_picks : array<int64>      //! the last served verify seat's per-row picks, each its row's argmax: the greedy walk's truth, and the token a pick-asking round commits
    @scratch mtp_q : array<SampleCand>     //! the rejection-sampling round's drafter distributions, `MTP_Q_CAP` entries a draft row, id ascending, summing to one
    @scratch mtp_qn : array<int64>         //! ... and the entries each row holds
    mtp_drafted : int64            // session-lifetime telemetry: drafts attempted / accepted
    mtp_accepted : int64
    mtp_snap : DnSnapshot   //! the rollback for a rejected verify batch, sized on the first snapshot (a 27B hybrid's state is 151 MB) and overwritten after
}

//! Why a K/V cache in codec `dt` cannot hold the model's rows ("" where it can, a scalar codec always): a block codec is sliced
//! in whole 32-blocks by row (kv_dim) and by head (head_size) - nvfp4 in whole 64-element groups -, and tq4 rotates whole
//! heads, a power of two wide. Real GGUF targets pass (64/128/256); llama2.c stories15M (48) is rejected by design.
def kv_codec_geometry_why(c : Config; dt : KVDtype) : string {
    return "" if (!kv_block_codec(dt))
    for (l in range64(c.n_layers + c.n_layer_nextn)) {   // + the MTP/NextN block's KV slab
        let kvd = layer_kv_dim(c, l)
        let hs = layer_head_size(c, l)
        if (kvd % 32l != 0l || hs % 32l != 0l) {
            return "block-codec KV cache needs layer kv_dim and head_size to be multiples of 32 - layer {l} has kv_dim={kvd}, head_size={hs}"
        }
        if (dt == KVDtype.nvfp4 && (kvd % 64l != 0l || hs % 64l != 0l)) {
            return "nvfp4 KV cache needs layer kv_dim and head_size to be multiples of 64, its group - layer {l} has kv_dim={kvd}, head_size={hs}"
        }
        if (dt == KVDtype.tq4 && (hs & (hs - 1l)) != 0l) {
            return "tq4 KV cache needs a power-of-two head_size for the FWHT - layer {l} has head_size={hs}"
        }
    }
    return ""
}

//! the Metal home serves: its mode is required, or its decode is the one selected (a served twin under pinned overrides)
def private metal_home_serves() : bool => g_metal_mode == MetalMode.required || g_decode_override_name == "metal"

//! a home whose kernels read an nvfp4 mirror is armed: a discrete home's seat, or the Metal home - a home switch resets
//! the discrete seats (`set_gpu_home`), and the Metal home's answer does not sit in one
def private kv_nvfp4_home() : bool => rdec_nvfp4_kv() || metal_home_serves()

//! ... whose indexer seats read a block codec's mirror
def private kv_qsa_block_codec_home() : bool => rdec_qsa_block_codecs() || metal_home_serves()

//! Why codec `dt` cannot serve `c`'s rows though their geometry may admit it ("" where it serves; f16 and f32 always do): a tq4
//! K row under a Q/K/V bias (Qwen2) quantizes its block to zero around the bias's outliers, and a model with a QSA indexer
//! serves a block codec only where the armed home's indexer seats read that mirror - a session's codec is its mirror's
def kv_codec_serving_why(c : Config; dt : KVDtype) : string {
    let geo = kv_codec_geometry_why(c, dt)
    return geo if (!empty(geo))
    return "tq4 KV cache cannot serve an attention with a Q/K/V bias - its K bias outliers set every 4-bit block's scale" if (dt == KVDtype.tq4 && c.attn_qkv_bias)
    return "an nvfp4 KV cache is served by a home whose kernels read it - the Vulkan home, the Metal home, or the CUDA home on a Blackwell card - none is armed" if (dt == KVDtype.nvfp4 && !kv_nvfp4_home())
    return "a block-codec KV cache cannot serve a model with a QSA indexer - the indexer's device seats read an f16 mirror" if (kv_block_codec(dt) && c.indexer_ratio > 0l && !kv_qsa_block_codec_home())
    return ""
}

[arch(at="../ARCHITECTURE_CPU_KERNELS_TILES.md#half-rows-by-target")]
def default_kv_dtype_() : KVDtype => active_rows_f32() ? KVDtype.q8_0 : KVDtype.f16

//! whether a name a hyper-connection file carries - its `general.name`, or its first base model's - names a Qwen4 model, whose K/V rows were trained under the nvfp4 cache
def kv_trained_nvfp4_name(name : string) : bool => starts_with(name, "Qwen4")

[arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-serving")]
def default_kv_dtype_for(c : Config) : KVDtype {
    return KVDtype.nvfp4 if (c.kv_trained_nvfp4 && empty(kv_codec_serving_why(c, KVDtype.nvfp4)))
    let want = default_kv_dtype_()
    return empty(kv_codec_serving_why(c, want)) ? want : KVDtype.f16
}

//! The codec a request for `dt` is served at on `c`: `dt` where it serves, else q8_0 where that serves, else f16; `why` names
//! the step down ("" = served as asked, and for `auto`, which asks for whatever serves). The session, pool and device-session
//! constructors and the GPU drivers' mirrors all resolve a codec through this, so a request and the mirror it meets agree
def kv_codec_served(c : Config; dt : KVDtype; var why : string&) : KVDtype {
    if (dt == KVDtype.automatic) {
        why = ""
        return default_kv_dtype_for(c)
    }
    why = kv_codec_serving_why(c, dt)
    return dt if (empty(why))
    return KVDtype.q8_0 if (empty(kv_codec_serving_why(c, KVDtype.q8_0)))
    return KVDtype.f16
}

var private g_kv_codec_said : table<string>   //! the step-down reasons already logged, one line a reason

//! the codec a model of config ``c`` serves a request for ``kv_dtype`` at (``kv_codec_served``), the step down logged once a reason
def kv_codec_for(c : Config; kv_dtype : KVDtype) : KVDtype {
    var why = ""
    let dt = kv_codec_served(c, kv_dtype, why)
    if (!empty(why)) {
        gpu_said_once(g_kv_codec_said, LOG_WARNING, "dasLLAMA: the K/V cache asked at {kv_dtype} serves at {dt} on this model: ", why)
    }
    return dt
}

def private kv_validate_q8(c : Config; kdt, vdt : KVDtype) {
    for (dt in fixed_array(kdt, vdt)) {
        let why = kv_codec_geometry_why(c, dt)
        if (!empty(why)) {
            panic(why)
        }
    }
}

// Session-uid source (see Session.uid). Per-context counter: fork-worker contexts clone module
// globals, so uniqueness holds within a context — the device mirrors that key on uid live on the
// main context only, which is the only place sessions meet them.
var private g_session_uid : uint64

//! How a session's K/V buffers start (`set_kv_init`, `DASLLAMA_KV_INIT`; the knob's spellings are these names). A row is
//! written before it is read, so they need no fill: `unfilled` leaves every page untouched until a row lands on it.
enum KvInit {
    unfilled
    zero     //!< every byte zero
    poison   //!< every byte 0xFF: a NaN in the f32 and f16 codecs and in a block codec's scale, so a read of an unwritten row shows
}

var private g_kv_init_said = false   //! the latch on the start's announce and on an unread spelling's warning

//! The start `DASLLAMA_KV_INIT`'s spelling names: a `KvInit` name, anything else `unfilled`
def kv_init_of(spelling : string) : KvInit => to_enum(type<KvInit>, spelling, KvInit.unfilled)

//! The start a session's K/V buffers take now: the lever (`set_kv_init`), else `DASLLAMA_KV_INIT`'s spelling, one that names no start said once
[lever]
def kv_init : KvInit {
    let how = kv_init_of(g_env_engine.kv_init)
    if (!g_kv_init_said && !empty(g_env_engine.kv_init) && "{how}" != g_env_engine.kv_init) {
        g_kv_init_said = true
        to_log(LOG_WARNING, "dasLLAMA: DASLLAMA_KV_INIT='{g_env_engine.kv_init}' names no K/V start (unfilled | zero | poison) - the caches start unfilled\n")
    }
    return how
}

let TABLE_PIECE_ROWS = 65_536l   //! a token table's piece - a streamed job, a device placement: 65536 rows of the E4B's 10752 stay under a host gather's 2 GB array

let KV_FILL_CHUNK = 1l << 30l   //! `memset8` counts in 32 bits: a buffer past it fills a chunk at a time

var private g_kv_bytes_started = 0l   //! the bytes `kv_bytes_start` wrote since the process began

//! the K/V bytes a start filled since the process began: none under the unfilled start
def kv_bytes_started() : int64 => g_kv_bytes_started

//! Bytes [from, to) of a K/V buffer sized with no write, started as `kv_init` asks - left as they are, zeroed, or poisoned
//! - `chunk` bytes a fill. Non-private: the slab-start cell fills past a chunk it names
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#kv-slab-start")]
def kv_bytes_start(@exact_size var buf : array<uint8>; from, to : int64; chunk : int64 = KV_FILL_CHUNK) {
    let how = kv_init()
    return if (how == KvInit.unfilled || to <= from)
    if (!g_kv_init_said) {
        g_kv_init_said = true
        to_log(LOG_INFO, "dasLLAMA: K/V caches start {how}, every byte written at the session's start (DASLLAMA_KV_INIT={how}, or set_kv_init in process; unset starts them unfilled)\n")
    }
    var at = from
    while (at < to) {
        let m = min(chunk, to - at)
        unsafe {
            memset8(addr(buf[at]), how == KvInit.poison ? 0xFFu8 : 0u8, int(m))
        }
        at += m
    }
    g_kv_bytes_started += to - from
}

//! A flat cache slab of `n` bytes, started as `kv_init` asks
def private kv_slab_start(@exact_size var slab : array<uint8>; n : int64) {
    slab |> reserve(n)
    slab |> resize_no_init(n)
    kv_bytes_start(slab, 0l, n)
}

//! a finished session's float, int8, int and int64 buffers, emptied, each list in the session's field order: the
//! next session sizes inside them (`make_run_state`), so a request faults no fresh host pages for its state and row scratch
struct SessionBuffers {
    f : array<array<float>>
    b : array<array<int8>>
    i : array<array<int>>
    l : array<array<int64>>
    bytes : int64   //! the room the buffers hold
}

def private buffer_keep(var list : array<array<auto(TT)>>; var a : array<TT>) : int64 {
    let bytes = long_capacity(a) * int64(typeinfo sizeof(type<TT>))
    a |> clear()
    list |> emplace(a)
    return bytes
}

def private buffer_take(var list : array<array<auto(TT)>>; var at : int&; var a : array<TT>) {
    if (at < length(list)) {
        delete a
        a <- list[at]
    }
    at ++
}

//! `s`'s buffers moved out for the next session: `s` keeps its state and is deleted as before
def session_strip_buffers_(var s : Session) : SessionBuffers {
    var kept : SessionBuffers
    apply(s) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo stripped_typename(field) == typeinfo stripped_typename(type<array<float>>)) {
            kept.bytes += buffer_keep(kept.f, field)
        } static_elif (typeinfo stripped_typename(field) == typeinfo stripped_typename(type<array<int8>>)) {
            kept.bytes += buffer_keep(kept.b, field)
        } static_elif (typeinfo stripped_typename(field) == typeinfo stripped_typename(type<array<int>>)) {
            kept.bytes += buffer_keep(kept.i, field)
        } static_elif (typeinfo stripped_typename(field) == typeinfo stripped_typename(type<array<int64>>)) {
            kept.bytes += buffer_keep(kept.l, field)
        }
    }
    return <- kept
}

//! a fresh `s` takes `kept`'s buffers, each field its own of the session before: every length is 0, as a fresh session's
def private session_take_buffers(var s : Session; var kept : SessionBuffers) {
    var nf = 0
    var nb = 0
    var ni = 0
    var nl = 0
    apply(s) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo stripped_typename(field) == typeinfo stripped_typename(type<array<float>>)) {
            buffer_take(kept.f, nf, field)
        } static_elif (typeinfo stripped_typename(field) == typeinfo stripped_typename(type<array<int8>>)) {
            buffer_take(kept.b, nb, field)
        } static_elif (typeinfo stripped_typename(field) == typeinfo stripped_typename(type<array<int>>)) {
            buffer_take(kept.i, ni, field)
        } static_elif (typeinfo stripped_typename(field) == typeinfo stripped_typename(type<array<int64>>)) {
            buffer_take(kept.l, nl, field)
        }
    }
    kept.bytes = 0l
}

//! Allocate the run state sized to a model. `kdt`/`vdt` pick the KV-cache codec for THIS session
//! (no process-global state — sessions with different codecs coexist, models run in parallel).
//! `alloc_cache = false` skips the flat cache slabs (paged sessions and cache-less scratch).
def make_run_state(c : Config; kdt : KVDtype = KVDtype.f32; vdt : KVDtype = KVDtype.f32; alloc_cache : bool = true) : Session {
    var none : SessionBuffers
    return <- make_run_state(c, kdt, vdt, alloc_cache, none)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner"), arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#device-home-session-host-bytes")]
def private dn_state_alloc(var s : Session; n_layers, co, so : int64; hostless : bool) {
    return if (so <= 0l)
    if (hostless) {
        s.dn_keys |> reserve_resize(n_layers)
        s.dn_card_conv_len = co
        s.dn_card_state_len = so
        s.dn_from_zero = true
        let lo = intptr(unsafe(addr(s.dn_keys[0])))
        s.dn_owner = DnOwner(state_lo = lo, state_hi = lo + uint64(n_layers * 4l))
        return
    }
    s.dn_conv_state |> reserve_resize(co)
    s.dn_state |> reserve_resize(so)   // 27B-class: 48 recurrent layers x 48 heads x 128^2 = 144 MiB in one grow
    let lo = intptr(unsafe(addr(s.dn_state[0])))
    s.dn_owner = DnOwner(state_lo = lo, state_hi = lo + uint64(so * 4l))
}

//! `make_run_state` inside `kept`, a finished session's buffers (`session_strip_buffers_`): what they hold is sized as on a
//! fresh session, and only a buffer that grew past the one before it takes new room; under `hostless` the recurrent host
//! arrays stay empty: the driver's slots hold the state, keyed by `dn_keys`
def make_run_state(c : Config; kdt, vdt : KVDtype; alloc_cache : bool; var kept : SessionBuffers; hostless : bool = false) : Session {   // nolint:STYLE038 — a flat sizing run: one buffer per line, all against the same geometry
    guard_interp_inference("session creation")
    kv_validate_q8(c, kdt, vdt)
    var s : Session
    session_take_buffers(s, kept)
    g_session_uid++
    s.uid = g_session_uid
    s.owner.uid = g_session_uid
    // qd = n_heads * head_size, the query/attention-output width. == dim for the llama family, but
    // Gemma2 has qd (2048) != dim (2304), so q and xb size to max(dim, qd). Heterogeneous arches
    // (gemma4) size to the larger layer class; the KV cache packs each layer's own kv_dim.
    let qd = max_qd(c)
    let kvd = max_kv_dim(c)
    let xdim = max(c.dim, qd)
    let ffw = max_ffn_width(c)   // dense hidden, or the widest expert / shared-expert (MoE)
    s.x |> resize(c.dim)
    s.xb |> reserve_resize(xdim)
    s.xb2 |> resize(c.dim)
    s.hb |> resize(ffw)
    s.hb2 |> resize(ffw)
    s.q |> resize(qd)
    s.k |> resize(kvd)
    s.v |> resize(kvd)
    s.att |> resize(c.n_heads * c.seq_len)   // one row per head — decode attention threads over heads
    // logits carry page-rounded CAPACITY (length stays vocab_size): the Metal drivers wrap this
    // storage in a bytesNoCopy MTLBuffer (zero-copy logits), whose length must be a 16KB-page
    // multiple — the reserve keeps that rounded length inside the array's own allocation
    s.logits |> reserve(((c.vocab_size * 4l + 16383l) & ~16383l) / 4l)
    s.logits |> resize(c.vocab_size)
    if (c.n_expert > 0l) {   // MoE routing scratch
        s.moe_logits |> resize(c.n_expert)
        s.moe_w |> resize(c.n_expert_used)
        s.moe_idx |> resize(c.n_expert_used)
        s.moe_acc |> resize(c.dim)
        if (c.moe_dense_shexp) {   // gemma4: attn_out survives both branches' three norms
            s.moe_ao |> resize(c.dim)
        }
        s.moe_xq |> resize(c.dim)
        s.moe_xs |> resize(c.dim / 32l)
        s.moe_dbs |> reserve_resize(c.n_expert_used * c.n_ff_exp / 16l)
        s.moe_offs |> reserve_resize(2l * c.n_expert_used)
        s.moe_boffs |> reserve_resize(c.n_expert_used)
        s.moe_gu |> reserve_resize(c.n_expert_used * c.n_ff_exp)
        s.moe_gu2 |> reserve_resize(c.n_expert_used * c.n_ff_exp)
        s.moe_dn |> reserve_resize(c.n_expert_used * c.dim)
        s.moe_dq |> reserve_resize(c.n_expert_used * c.n_ff_exp)
        s.moe_ds |> reserve_resize(c.n_expert_used * c.n_ff_exp / 32l)
    }
    if (has_ple(c)) {   // gemma-4 E-series PLE decode scratch (one position)
        let all = c.n_layers * c.n_embd_per_layer
        s.ple_inp |> resize(all)
        s.ple_proj |> resize(all)
        s.ple_gate |> resize(c.n_embd_per_layer)
    }
    if (c.recr_mask != 0ul) {   // qwen35 deltanet: per-recurrent-layer conv history + S state (zeroed by resize)
        let cd = dn_conv_dim(c)
        s.dn_conv_prefix |> reserve(c.n_layers)
        s.dn_state_prefix |> reserve(c.n_layers)
        var co = 0l
        var so = 0l
        for (l in range64(c.n_layers)) {
            if (layer_is_recurrent(c, l)) {
                s.dn_conv_prefix |> push(co)
                s.dn_state_prefix |> push(so)
                co += dn_layer_conv_floats(c, cd)
                so += dn_layer_state_floats(c)
            } else {
                s.dn_conv_prefix |> push(-1l)
                s.dn_state_prefix |> push(-1l)
            }
        }
        dn_state_alloc(s, c.n_layers, co, so, hostless)
        s.dn_qkv |> resize(cd)
        s.dn_z |> resize(c.ssm_d_inner)
        s.dn_beta |> resize(c.ssm_dt_rank)
        s.dn_g |> resize(c.ssm_dt_rank)
        s.dn_conv_out |> resize(cd)
        s.dn_o |> resize(c.ssm_d_inner)
        s.dn_sk |> resize(c.ssm_dt_rank * c.ssm_d_state)
    }
    if (c.q_gated) {   // gated attention: fused [q | gate] projection scratch
        s.dn_qg |> resize(2l * qd)
        s.dn_qgate |> resize(qd)
    }
    if (c.n_layer_nextn > 0l) {   // MTP/NextN: h_nextn handoff
        s.mtp_h |> reserve_resize(mtp_h_dim(c))
        s.mtp_h0 |> reserve_resize(mtp_h_dim(c))
    }
    //! the verify's scratch - its embeds (a row a verify row), the warm's cat image, the per-stream cat rows, row 0's logits
    //! and the row ids - sized on every trunk: a block or assistant drafter attaches to a trunk with no NextN head
    s.mtp_cat |> reserve_resize(max(2l * MTP_MAX_ROWS * c.dim, c.hc_count * 2l * c.dim))
    s.mtp_logits |> resize(c.vocab_size)
    s.mtp_vbatch |> resize(MTP_MAX_ROWS)
    if (c.hyper_conn) {   // hyper-connections: the wide residual + the mixer's four scratch rows
        s.hc_res |> resize(hc_dim(c))
        s.hc_xn |> resize(hc_dim(c))
        s.hc_lo |> resize(c.hc_low_rank)
        s.hc_gate |> resize(hc_dim(c))
        s.hc_inject |> resize(c.hc_count)
    }
    if (has_ple_ngram(c)) {   // n-gram PLE: the window, the conv ring (zeroed by resize), the decode rows
        s.ple_prev |> resize(c.ple_ngram_size - 1l)
        for (i in range64(c.ple_ngram_size - 1l)) {
            s.ple_prev[i] = -1l
        }
        s.ple_ids |> reserve_resize(c.ple_ngram_size)
        s.ple_conv_hist |> reserve_resize(ple_hist_rows(c) * hc_dim(c))
        s.ple_emb |> resize(ple_in_dim(c))
        s.ple_key |> resize(hc_dim(c))
        s.ple_val |> resize(c.dim)
        s.ple_gated |> resize(hc_dim(c))
        s.ple_conv_out |> resize(hc_dim(c))
    }
    s.ffn_offs |> resize(4)
    s.ffn_gu |> resize(2l * ffw)
    // the Q8·Q8 path quantizes whichever activation feeds a matmul; the MTP eh_proj feeds a
    // 2*dim concat row (don't rely on qd/ffw happening to cover it — 35B-A3B's qd == 2*dim is luck);
    // the hyper-connection mixer's down projection feeds the whole hc_dim-wide normed residual
    let maxn = max(max(max(xdim, ffw), c.n_layer_nextn > 0l ? 2l * c.dim : 0l), max(hc_dim(c), ple_in_dim(c)))
    s.xq |> resize(maxn)
    s.xs |> resize(maxn / 32l)
    s.xq2 |> resize(ffw)        // fused-FFN chain requant (see the Session field comment)
    s.xs2 |> resize(ffw / 32l)
    s.xbs |> resize(maxn / 16l)   // K-quant per-16 activation sums (~KB — sized regardless of format)
    s.kxq |> resize(maxn)         // kq v2 Q8_K-form scratch (~KB — sized regardless of format)
    s.kxs |> resize(maxn / 256l)
    s.kxbs |> resize(maxn / 16l)
    s.xbs2 |> resize(ffw / 16l)
    if (kdt == KVDtype.q8_0 || kdt == KVDtype.tq4) {  // block-codec K: the roped (tq4: and
        s.attq |> resize(qd)                          // rotated) query quantizes ONCE per token
        s.atts |> resize(qd / 32l)
    }
    if (kdt == KVDtype.tq4 || vdt == KVDtype.tq4) {
        var maxhs = 0l
        for (l in range64(c.n_layers)) {
            maxhs = max(maxhs, layer_head_size(c, l))
        }
        tq4_fill_signs(s.kv_signs, maxhs)
    }
    s.chain_stages |> resize(3)
    s.kv_runs |> resize(1)      // flat cache: every window is one physical run (paged sessions re-size)
    // KV cache: walk the per-layer row-byte prefixes; shared-KV layers alias their source's slab and contribute no width
    s.kv_dtype_k = kdt
    s.kv_dtype_v = vdt
    // + the MTP/NextN draft block's slab (index n_layers) — one attention layer's rows
    let kv_layers = c.n_layers + c.n_layer_nextn
    s.kv_bprefix_k |> reserve(kv_layers)
    s.kv_bprefix_v |> reserve(kv_layers)
    var krow = 0l
    var vrow = 0l
    for (l in range64(kv_layers)) {
        let src = layer_kv_source(c, l)
        if (src != l) {
            s.kv_bprefix_k |> push(s.kv_bprefix_k[src])
            s.kv_bprefix_v |> push(s.kv_bprefix_v[src])
        } else {
            s.kv_bprefix_k |> push(krow)
            s.kv_bprefix_v |> push(vrow)
            krow += kv_row_bytes(s.kv_dtype_k, layer_kv_dim(c, l))
            vrow += kv_row_bytes(s.kv_dtype_v, layer_kv_dim(c, l))
        }
    }
    if (alloc_cache) {
        kv_slab_start(s.key_cache, c.seq_len * krow)
        kv_slab_start(s.value_cache, c.seq_len * vrow)
        qsa_session_alloc(c, s)
    }
    s.sample_scratch |> resize(c.vocab_size)
    s.cand |> reserve(64)
    s.cand_full |> reserve(64)
    s.rng = random_seed(1234)
    return <- s
}

typedef SessionAdmitFn = function<(model : Model; kdt, vdt : KVDtype) : void>   //! a home's check of a session about to be made

var private g_session_admits : array<SessionAdmitFn>

//! Subscribe a check every session constructor runs on its model and served codecs before it allocates: a home that cannot
//! hold the session's whole context panics there, naming its limit
def public register_session_admit(f : SessionAdmitFn) {
    g_session_admits |> push(f)
}

def private session_admit(model : Model; kdt, vdt : KVDtype) {
    for (f in g_session_admits) {
        invoke(f, model, kdt, vdt)
    }
}

typedef DeviceSessionCheckFn = function<(t : Model; s : Session; what : string) : void>   //! the driver's hold check

var private g_device_session_check : DeviceSessionCheckFn

//! Subscribe the whole-model driver's check every step of a device-home session runs first: a session whose model the
//! driver does not hold panics there, naming both, before any host row is touched (the session has none)
def public register_device_session_check(f : DeviceSessionCheckFn) {
    g_device_session_check = f
}

//! a device-home session's step (`what`) on `t`: the driver's hold check; a host session passes
def private device_session_gate(t : Model; s : Session; what : string) {
    if (s.device_kv) {
        device_session_check(t, s, what)
    }
}

//! the driver's hold check of a device-home session's step, else - no driver registered - a panic naming it
[cold_path]
def private device_session_check(t : Model; s : Session; what : string) {
    if (g_device_session_check == null) {
        panic("dasLLAMA: {what} of a device-home session on a {t.arch} model and no whole-model GPU driver is registered - its K/V lives only on a card")
    }
    invoke(g_device_session_check, t, s, what)
}

//! Create a fresh session (KV cache + scratch) sized to `model`: one model, many independent conversations. `kdt`/`vdt` pick
//! the KV-cache codec; a codec the model cannot serve steps down here (`kv_codec_for`), so every constructor over this one
//! serves what the model can. A Metal-image model's session holds no host cache: its K/V is its region of the device arena.
def create_session_(model : Model; kdt : KVDtype = KVDtype.f32; vdt : KVDtype = KVDtype.f32) : Session {
    let k = kv_codec_for(model.config, kdt)
    let v = kv_codec_for(model.config, vdt)
    session_admit(model, k, v)
    return <- make_run_state(model.config, k, v, !model.metal_blob)
}

//! whether a device-home scheduler keeps a host pool behind its streams' regions (`DASLLAMA_DEVICE_POOL`)
enum DevicePoolMode {
    auto_fit    //! where the pool fits the device's working set beside the weights, the regions and the states
    on
    off
}

var private g_device_pool_pin = ""

//! Pin the host pool's mode for schedulers created from here on (`on`, `off`, `auto`); "" puts the knob back in charge
def public set_device_pool_pin_(mode : string) {
    g_device_pool_pin = mode
}

def public get_device_pool_pin_ : string => g_device_pool_pin

//! the host pool's mode as asked: the pin where one stands, else `DASLLAMA_DEVICE_POOL`
def device_pool_spelling : string => empty(g_device_pool_pin) ? g_env_engine.device_pool : g_device_pool_pin

//! `DASLLAMA_DEVICE_POOL` (or its pin) read: auto, else the module's flag spellings (`""`, 0, false, off, no - off; else on)
def device_pool_mode() : DevicePoolMode {
    let v = to_lower(device_pool_spelling())
    return DevicePoolMode.auto_fit if (v == "auto")
    return (empty(v) || v == "0" || v == "false" || v == "off" || v == "no") ? DevicePoolMode.off : DevicePoolMode.on   // dasllama_env's flag rule: clargs' reader is private
}

//! A home that keeps its own regions' device memory for a scheduler: the working set the device recommends, the slices its
//! arena opens for (the scheduler's streams, the other schedulers' and the regions asked), and the bytes the weights, every
//! slice, their recurrent state slots and a host pool's pages (device memory on unified memory) take of it
struct DeviceFit {
    working_set : uint64
    slices : int64
    image : uint64
    regions : uint64
    states : uint64
    pool : uint64
    buffer_max : uint64   //! the device's largest buffer, which the regions and states share as one arena (0: no bound)
}

//! The device-home verbs of a GPU home that keeps its sessions' regions outside the whole-model driver's table (the Metal
//! home): a finished session's rows kept under a claim, handed to a fresh session, and a recurrent model's state with them.
//! Its claims are negative, the driver's positive, so a claim names its home.
struct DeviceHomeSeat {
    park : function<(var s : Session) : int64>
    adopt : function<(var s : Session; claim, npos : int64) : bool>
    claim : function<(s : Session) : int64>
    parked_pos : function<(claim : int64) : int64>
    checkpoint : function<(s : Session) : bool>
    checkpoints : function<(claim : int64) : array<int64>>
    pool_down : function<(t : Model; claim : int64; var host : Session; lo, hi : int64) : bool>   //! a claim's rows into a paged session's pages
    pool_up : function<(t : Model; var s : Session; var host : Session; npos : int64) : bool>     //! a paged session's rows into a fresh session's region
    copy : function<(t : Model; var s : Session; claim, npos : int64) : bool>                     //! a live or parked claim's first rows into a fresh session's region, the claim keeping its own
    fit : function<(t : Model; kdt, vdt : KVDtype; sessions : int64; pool_bytes : uint64; snaps : int) : DeviceFit>   //! the device memory `sessions` streams, their recurrent slices keeping `snaps` checkpoint rows, and a pool of `pool_bytes` take
    evict_first : function<(claim : int64; first : bool) : void>                                   //! a parked claim's slice taken ahead of the least recently used, or back in its order
    floor : function<(claim : int64) : int64>                                                      //! the fewest rows a copy or an adoption of a claim takes
    release : function<(claim : int64) : void>                                                     //! a parked claim given up: its slice is free, its rows gone
    unheld : function<() : int64>                                                                  //! the slices no live session and no parked claim holds
    victims : function<(n : int) : array<int64>>                                                  //! the claims the next `n` fresh sessions take the regions of
    snapshot : function<(var s : Session; at : int64; var into : DnSnapshot) : DnSnapshot>        //! a live session's recurrent state at `at`, off the device
    parked_snapshot : function<(claim, at : int64; like : Session; var into : DnSnapshot) : DnSnapshot>
    snaps : function<(t : Model; kdt : KVDtype; sessions : int64) : int>                          //! the checkpoint rows `sessions` recurrent slices of `kdt` K/V keep where they fit the device
}

var private g_device_home_seat : DeviceHomeSeat

//! Seat the home that serves a `kv_pinned` session's device-home verbs
def public register_device_home_seat(seat : DeviceHomeSeat) {
    g_device_home_seat = seat
}

[cold_path]
def private device_home_unseated {
    panic("dasLLAMA: a device-home call on a session or claim of a home that keeps its own regions, and no such home is seated - require dasllama/dasllama_metal_common")
}

//! a home that keeps its own regions is seated
def device_home_seated : bool => g_device_home_seat.park != null

//! the seated home's verbs, or the panic that names the module that seats them
def private device_home_seat : DeviceHomeSeat {
    if (!device_home_seated()) {
        device_home_unseated()
    }
    return g_device_home_seat
}

//! the seated home's park of `s` (`DeviceHomeSeat.park`)
def device_home_park(var s : Session) : int64 => invoke(device_home_seat().park, s)

//! the seated home's adopt (`DeviceHomeSeat.adopt`)
def device_home_adopt(var s : Session; claim, npos : int64) : bool => invoke(device_home_seat().adopt, s, claim, npos)

//! the seated home gives parked `claim` up (`DeviceHomeSeat.release`)
def device_home_release(claim : int64) {
    invoke(device_home_seat().release, claim)
}

//! the seated home's claim of a live `s` (`DeviceHomeSeat.claim`)
def device_home_claim(s : Session) : int64 => invoke(device_home_seat().claim, s)

//! where the seated home's parked `claim` holds its recurrent state (`DeviceHomeSeat.parked_pos`)
def device_home_parked_pos(claim : int64) : int64 => invoke(device_home_seat().parked_pos, claim)

//! the seated home's checkpoint of a live `s` (`DeviceHomeSeat.checkpoint`)
def device_home_checkpoint(s : Session) : bool => invoke(device_home_seat().checkpoint, s)

//! the seated home's copy of a claim's rows `[lo, hi)` into `host`'s pages (`DeviceHomeSeat.pool_down`)
def device_home_pool_down(t : Model; claim : int64; var host : Session; lo, hi : int64) : bool
    => invoke(device_home_seat().pool_down, t, claim, host, lo, hi)

//! the seated home's copy of `host`'s first `npos` rows into a region for `s` (`DeviceHomeSeat.pool_up`)
def device_home_pool_up(t : Model; var s : Session; var host : Session; npos : int64) : bool
    => invoke(device_home_seat().pool_up, t, s, host, npos)

//! the seated home's copy of a live or parked `claim`'s first `npos` rows into a region for `s` (`DeviceHomeSeat.copy`)
def device_home_copy(t : Model; var s : Session; claim, npos : int64) : bool
    => invoke(device_home_seat().copy, t, s, claim, npos)

//! the device memory the seated home's `sessions` streams and a host pool of `pool_bytes` take (`DeviceHomeSeat.fit`)
def device_home_fit(t : Model; kdt, vdt : KVDtype; sessions : int64; pool_bytes : uint64; snaps : int) : DeviceFit
    => invoke(device_home_seat().fit, t, kdt, vdt, sessions, pool_bytes, snaps)

//! the checkpoint rows `sessions` recurrent slices of `kdt` K/V keep where they fit the seated home's device
//! (`DeviceHomeSeat.snaps`)
def device_home_snaps(t : Model; kdt : KVDtype; sessions : int64) : int => invoke(device_home_seat().snaps, t, kdt, sessions)

//! the seated home's parked `claim` given up `first` when a session needs a slice, or back in its least recently used order
//! (`DeviceHomeSeat.evict_first`)
def device_home_evict_first(claim : int64; first : bool) {
    invoke(device_home_seat().evict_first, claim, first)
}

//! the fewest rows a copy or an adoption of the seated home's `claim` takes (`DeviceHomeSeat.floor`)
def device_home_floor(claim : int64) : int64 => invoke(device_home_seat().floor, claim)

//! the slices the seated home's live sessions and parked claims leave free (`DeviceHomeSeat.unheld`)
def device_home_unheld : int64 => invoke(device_home_seat().unheld)

//! the claims the seated home's next `n` fresh sessions take the regions of (`DeviceHomeSeat.victims`)
def device_home_victims(n : int) : array<int64>
    => <- invoke(device_home_seat().victims, n)

//! live `s`'s recurrent state at `at` off the seated home (`DeviceHomeSeat.snapshot`)
def device_home_snapshot(var s : Session; at : int64; var into : DnSnapshot) : DnSnapshot
    => <- invoke(device_home_seat().snapshot, s, at, into)

//! a parked `claim`'s recurrent state at `at` off the seated home (`DeviceHomeSeat.parked_snapshot`)
def device_home_parked_snapshot(claim, at : int64; like : Session; var into : DnSnapshot) : DnSnapshot
    => <- invoke(device_home_seat().parked_snapshot, claim, at, like, into)

//! the positions the seated home's parked `claim` keeps its state at (`DeviceHomeSeat.checkpoints`)
def device_home_checkpoints(claim : int64) : array<int64>
    => <- invoke(device_home_seat().checkpoints, claim)

//! A paged session over `pool` a scheduler's pool moves and a context file read and write through, on every home. A
//! Metal-image model's steps no row - its own sessions take no page (`create_session_`) - so it is admitted for none.
def create_pool_carrier_(model : Model; var pool : KVPool) : Session {
    if (!model.metal_blob) {
        session_admit(model, pool.kdt, pool.vdt)
    }
    return <- make_run_state_paged(model.config, pool)
}

//! Create a DEVICE-HOME session: scratch and no host cache - its K/V lives only in the armed GPU driver's mirror
//! region, so nothing crosses the bus per token and nothing is allocated per request. The caller holds as many live
//! ones as the driver has regions; the driver panics where it would hand such a session to the CPU rails.
def create_device_session_(model : Model; kdt : KVDtype) : Session {
    var none : SessionBuffers
    return <- create_device_session_(model, kdt, none)
}

//! `create_device_session_` inside a finished session's buffers
def create_device_session_(model : Model; kdt : KVDtype; var kept : SessionBuffers) : Session {
    let kdt_served = kv_codec_for(model.config, kdt)   // the serving rule, as create_session_ applies it
    session_admit(model, kdt_served, kdt_served)
    var s <- make_run_state(model.config, kdt_served, kdt_served, false, kept, !model.metal_blob)
    if (model.metal_blob) {   //! the Metal home keeps the region itself: the session is pinned there, and the driver's `device_kv` contract is not its
        s.kv_pinned = true
    } else {
        s.device_kv = true
    }
    return <- s
}

//! Allocate a PAGED run state over a caller-owned pool: the flat slabs stay empty and cache pages
//! come from `pool` on demand (kv_ensure), so KV memory tracks actual context. The pool must
//! outlive the session and stay in place; release the pages (release_kv_pages_) when done.
def make_run_state_paged(c : Config; var pool : KVPool) : Session {
    let kv_layers = c.n_layers + c.n_layer_nextn   // + the MTP/NextN draft block's slab
    if (long_length(pool.blob_of) != kv_layers) {
        panic("make_run_state_paged: pool was built for a different model ({long_length(pool.blob_of)} layers vs {kv_layers})")
    }
    for (l in range64(kv_layers)) {
        if (pool.krow_bytes[pool.blob_of[l]] != kv_row_bytes(pool.kdt, layer_kv_dim(c, l))) {
            panic("make_run_state_paged: pool row bytes mismatch at layer {l} - pool built for a different geometry")
        }
    }
    let qb = kv_pool_qsa_blob(pool)
    if (pool.qsa_plane != (c.indexer_ratio > 0l) || (qb >= 0l && pool.krow_bytes[qb] != qsa_row_bytes(c))) {
        panic("make_run_state_paged: the pool's indexer plane holds {qb >= 0l ? pool.krow_bytes[qb] : 0l} bytes a position, this model's raw indexer keys {c.indexer_ratio > 0l ? qsa_row_bytes(c) : 0l} - pool built for a different model")
    }
    var s <- make_run_state(c, pool.kdt, pool.vdt, false)
    s.kv_pool = unsafe(addr(pool))
    // paged run scratch: a window can span every page of the (post-cap) context
    s.kv_runs |> resize((c.seq_len + pool.page_rows - 1l) / pool.page_rows + 1l)
    return <- s
}

//! `create_session_`'s paged twin — see make_run_state_paged / create_kv_pool_. A Metal-image model's session takes no page:
//! it is the flat session in the pool's codecs, its K/V on the device.
def create_session_(model : Model; var pool : KVPool) : Session {
    session_admit(model, pool.kdt, pool.vdt)
    return <- make_run_state(model.config, pool.kdt, pool.vdt, false) if (model.metal_blob)
    return <- make_run_state_paged(model.config, pool)
}

//! THE eval primitive: run `tokens` at the session's current position and advance it. Prefill =
//! eval(prompt); each step = eval([token]) — same call, different batch size. Logits → `s.logits`.
def eval_(t : Model; var s : Session; tokens : array<int64>) {
    let npos = long_length(tokens)
    if (npos <= 0l) return
    forward_batch(t, s, tokens, npos, s.n_past)
    s.n_past += npos
}

var private @scratch g_eval_segs : array<PrefillSeg>

def eval_segments_(t : Model; var sessions : array<Session?>; toks : array<array<int64>>) {
    let n = long_length(sessions)
    if (n != long_length(toks)) {
        panic("eval_segments: {n} sessions and {length(toks)} chunks")
    }
    if (n == 0l) return   //! as eval_ on no token: nothing to prefill, nothing to advance
    for (i in range64(n)) {
        let sp = sessions[i]
        if (sp == null) {
            panic("eval_segments: segment {i} names no session")
        }
        if (empty(toks[i])) {
            panic("eval_segments: segment {i} carries no token")
        }
        for (j in range64(i)) {
            if (sessions[j] == sp) {
                panic("eval_segments: segments {j} and {i} are one session")
            }
        }
    }
    g_eval_segs |> clear()
    for (i in range64(n)) {   //! by index: a failure by name inside a `for` over the caller's `sessions` would leave it locked for good
        var sp = sessions[i]
        let np = long_length(toks[i])
        if (np == 1l) {   //! a one-token chunk keeps eval's dispatch - the decode step - and would cost the window a segment's dispatches for one row
            eval_(t, *sp, toks[i])
        } else {
            g_eval_segs |> push(PrefillSeg(s = sp, start_pos = sp.n_past, npos = np, toki = i))
        }
    }
    let nw = long_length(g_eval_segs)
    if (nw == 1l) {
        eval_(t, *g_eval_segs[0].s, toks[g_eval_segs[0].toki])
    } elif (nw > 1l) {
        forward_prefill_segments(t, g_eval_segs, toks)
        for (sg in g_eval_segs) {
            sg.s.n_past += sg.npos
        }
    }
    g_eval_segs |> clear()   // borrowed sessions: none outlives the call, or a validated collection walks a finished one
}

// ===== Per-app runtime profile (the tune sidecar's "runtime" section) =====

// ===== Metal-4 tensor-lane crowns (the sidecar's "runtime"."metal_tensor" knob) =====
// Comma-list of families whose TENSOR twin won this box's tune race; consulted once per
// family at pso build. Default empty = simdgroup; a DAS_TUNE_MANIFEST copy force-crowns.
var private g_tensor_crowns : table<string>

def public set_metal_tensor_crowns(list : string) {
    delete g_tensor_crowns
    for (f in split(list, ",")) {
        if (!empty(f)) {
            g_tensor_crowns |> insert(f)
        }
    }
}

def public metal_tensor_crowned(family : string) : bool => key_exists(g_tensor_crowns, family)

//! The comma-list form of the current crowns — what a cell captures to restore on exit.
def public get_metal_tensor_crowns : string {
    let fams <- [for (f in keys(g_tensor_crowns)); f]
    return join(fams, ",")
}

var private g_tensor_crowns_pinned = false

//! Test-cell latch: a crown set that SURVIVES loads (each load re-applies the box profile's
//! crowns, so a bare setter cannot hold a lane across one). Pin BEFORE the load - image
//! flavor and PSO builds key on it; `unpin_metal_tensor_crowns` + a setter restore entry state.
def public pin_metal_tensor_crowns(list : string) {
    set_metal_tensor_crowns(list)
    g_tensor_crowns_pinned = true
}

def public unpin_metal_tensor_crowns {
    g_tensor_crowns_pinned = false
}

//! whether a cell pinned the crowns (the box profile's apply then leaves them) - what a cell captures to put the pin back
def public metal_tensor_crowns_pinned : bool => g_tensor_crowns_pinned

// ===== Metal prefill raced constants (sidecar "runtime" knobs; prefill caches at its init) =====

//! Defaults are the M5 race winners; another box's sidecar overrides without a rebuild.
//! CACHED at metal_prefill_init (like the tensor crowns) - a setter call after the first
//! prefill is inert until a full metal_prefill_shutdown()/re-init.
var private g_metal_tall_floor = 64l           // tall M-tile occupancy floor, in 128x64 tgs
var private g_metal_devw_small_panel_mb = 32l  // dev-W dequant-panel engage knee
var private g_metal_cvt_min_rows = 256l        // half-X panel conversion row floor

//! 0 is the measured-bad unfloored config, refused like any value under 1
def public set_metal_tall_floor(v : int64) {
    set_raced_knob(g_metal_tall_floor, v, 1l, "set_metal_tall_floor")
}

def public metal_tall_floor : int64 => g_metal_tall_floor

def public set_metal_devw_small_panel_mb(v : int64) {
    set_raced_knob(g_metal_devw_small_panel_mb, v, 1l, "set_metal_devw_small_panel_mb")
}

def public metal_devw_small_panel_mb : int64 => g_metal_devw_small_panel_mb

def public set_metal_cvt_min_rows(v : int64) {
    if (v < 1l) {   // 0 would flip every site onto the f16 convert — a numerics form change from JSON
        to_log(LOG_WARNING, "dasLLAMA: set_metal_cvt_min_rows({v}) out of range - keeping {g_metal_cvt_min_rows}\n")
        return
    }
    g_metal_cvt_min_rows = v
}

def public metal_cvt_min_rows : int64 => g_metal_cvt_min_rows

//! The split-K knee: a short window's prefill tile grid of at most half this many threadgroups splits its K, doubling the
//! split while the grid stays within it, up to eight ways; 0 keeps every tile whole. CACHED at metal_prefill_init like the knobs above.
var private g_metal_split_k_tgs = 256l

def public set_metal_split_k_tgs(v : int64) {
    set_raced_knob(g_metal_split_k_tgs, v, 0l, "set_metal_split_k_tgs")
}

def public metal_split_k_tgs : int64 => g_metal_split_k_tgs

//! The K-quant scaffold's split-K knee, read as `metal_split_k_tgs` is; its stage decodes more per element than the q8 blob's,
//! so a wider grid still gains from the split. 0 keeps every K-quant tile whole.
var private g_metal_split_k_tgs_kq = 2048l

def public set_metal_split_k_tgs_kq(v : int64) {
    set_raced_knob(g_metal_split_k_tgs_kq, v, 0l, "set_metal_split_k_tgs_kq")
}

def public metal_split_k_tgs_kq : int64 => g_metal_split_k_tgs_kq

//! The padded rows up to which the q8 blob's 32-column tile takes a grid past the split-K knee at one way (no split, no
//! reduce); 0 keeps those grids on the 64-column tile. CACHED at metal_prefill_init.
var private g_metal_q8_n32_rows = 64l

def public set_metal_q8_n32_rows(v : int64) {
    set_raced_knob(g_metal_q8_n32_rows, v, 0l, "set_metal_q8_n32_rows")
}

def public metal_q8_n32_rows : int64 => g_metal_q8_n32_rows

//! The simdgroup base tiles' split-K knees - the q8 blob's and the K-quant / per-32 scaffold's, read as `metal_split_k_tgs` is
//! by the forms a box serves where its dense race crowned no tensor twin; 0 keeps those tiles whole. CACHED at metal_prefill_init.
var private g_metal_split_k_tgs_base = 256l
var private g_metal_split_k_tgs_kq_base = 2048l

def public set_metal_split_k_tgs_base(v : int64) {
    set_raced_knob(g_metal_split_k_tgs_base, v, 0l, "set_metal_split_k_tgs_base")
}

def public metal_split_k_tgs_base : int64 => g_metal_split_k_tgs_base

def public set_metal_split_k_tgs_kq_base(v : int64) {
    set_raced_knob(g_metal_split_k_tgs_kq_base, v, 0l, "set_metal_split_k_tgs_kq_base")
}

def public metal_split_k_tgs_kq_base : int64 => g_metal_split_k_tgs_kq_base

//! The dev-W scratch panel's per-tile grid floor, in 32x64 threadgroups: a site whose dequantized panel tile would launch
//! fewer keeps its quantized tiles - a narrow tile walks its long K serially on an idle GPU. 0 disables the floor.
//! CACHED at metal_prefill_init.
var private g_metal_devw_min_tgs = 64l

def public set_metal_devw_min_tgs(v : int64) {
    set_raced_knob(g_metal_devw_min_tgs, v, 0l, "set_metal_devw_min_tgs")
}

def public metal_devw_min_tgs : int64 => g_metal_devw_min_tgs

//! The threadgroups a step's tile-form attention dispatch is cut to, a count a stamp (plain tile, packed tile, all-queries):
//! the piece count times the grid's other dimensions lands at or under it. 0 keeps a piece a 64-key step, 128 pieces at
//! most. Read per step, not cached.
var private g_metal_attn_tile_tgs = 0l
var private g_metal_attn_tilepk_tgs = 0l
var private g_metal_attn_all_tgs = 0l

def public set_metal_attn_tilepk_tgs(v : int64) {
    set_raced_knob(g_metal_attn_tilepk_tgs, v, 0l, "set_metal_attn_tilepk_tgs")
}

def public metal_attn_tilepk_tgs : int64 => g_metal_attn_tilepk_tgs

def public set_metal_attn_tile_tgs(v : int64) {
    set_raced_knob(g_metal_attn_tile_tgs, v, 0l, "set_metal_attn_tile_tgs")
}

def public metal_attn_tile_tgs : int64 => g_metal_attn_tile_tgs

def public set_metal_attn_all_tgs(v : int64) {
    set_raced_knob(g_metal_attn_all_tgs, v, 0l, "set_metal_attn_all_tgs")
}

def public metal_attn_all_tgs : int64 => g_metal_attn_all_tgs

//! The dev-W half tile's split-K knee, read as `metal_split_k_tgs` is: a dequantized panel tile over a long K splits its walk.
//! 0 keeps the half tiles whole. CACHED at metal_prefill_init.
var private g_metal_split_k_tgs_hmm = 64l

def public set_metal_split_k_tgs_hmm(v : int64) {
    set_raced_knob(g_metal_split_k_tgs_hmm, v, 0l, "set_metal_split_k_tgs_hmm")
}

def public metal_split_k_tgs_hmm : int64 => g_metal_split_k_tgs_hmm

//! The widest prefill window whose routed experts ride the decode's gathered GEMV (one dispatch slice per token and
//! expert slot) instead of the bucketed mul_mm tiles; 0 keeps every window on the tiles, -1 takes the prefill's default
//! (`pf_moe_gemv_knee`). Read per window, not cached.
var private g_metal_moe_gemv_max = -1l

def public set_metal_moe_gemv_max(v : int64) {
    if (v < -1l) {
        to_log(LOG_WARNING, "dasLLAMA: set_metal_moe_gemv_max({v}) out of range - keeping {g_metal_moe_gemv_max}\n")
        return
    }
    if (v != g_metal_moe_gemv_max) {
        let knee = v < 0l ? "the default knee" : "{v} tokens"
        to_log(LOG_WARNING, "dasLLAMA metal prefill: set_metal_moe_gemv_max({v}) - the gathered expert route serves a routed window of {knee} or fewer (0 = the tiles alone)\n")
    }
    g_metal_moe_gemv_max = v
}

def public metal_moe_gemv_max : int64 => g_metal_moe_gemv_max

//! Encode text to token ids using the model's tokenizer.
def encode_(m : Model; text : string; add_special = true; parse_special = false) : array<int64> =>
    <- encode(m.tok, text, add_special, parse_special)

//! Decode a full id sequence to text using the model's tokenizer.
def decode_(m : Model; ids : array<int64>) : string => decode(m.tok, ids)

//! Decode a single token to text (streaming) using the model's tokenizer.
def piece_(m : Model; id : int64) : string => piece(m.tok, id)

//! Resolve a special-token id by its surface form (chat templates reference these by spelling).
def special_id(m : Model; name : string) : int64 => special_id(m.tok, name)

//! The model's BOS token id (per the tokenizer metadata).
def bos_id(m : Model) : int64 => bos_id(m.tok)

// fp32 matmul with the weight at element offset `woff` in the big-weight blob (blob+offset kernel
// form — array_view's block invoke is an LLVM optimization boundary, and the kernel only ever
// wanted the base pointer; same for every mm_* wrapper below).
def private mm_at(var y : array<float>; t : Model; woff : int64; x : array<float>; n, d : int64) {
    matmul(y, t.wblob, woff, x, n, d)
}

// fp32 matmul against the fp32 aux blob (used for the tied classifier = embedding).
def mm_fblob(var y : array<float>; t : Model; woff : int64; x : array<float>; n, d : int64) {
    matmul(y, t.fblob, woff, x, n, d)
}

// Batched fp32 matmul against the aux blob: Y [npos x d] token-major from X [npos x n].
[arch(at="../ARCHITECTURE_CPU_KERNELS_TILES.md#f32-batch-tile-lattice")]
def mm_fblob_b(var y : array<float>; t : Model; woff : int64; x : array<float>; n, d, npos : int64) {
    matmul_batch(y, t.fblob, woff, x, n, d, npos)
}

//! The same through the row nest: every output the per-token `mm_fblob`'s bits. The MoE router's
//! prefill takes it, so a prefill routes a token as decode would.
def mm_fblob_rows(var y : array<float>; t : Model; woff : int64; x : array<float>; n, d, npos : int64) {
    matmul_batch_rows(y, t.fblob, woff, x, n, d, npos)
}

// rmsnorm with the weight at `woff` in the fp32 aux blob — straight to the tuned pointer core.
def rms_at(var o : array<float> | #; t : Model; woff : int64; x : array<float> | #; size : int64) {
    unsafe {
        rmsnorm(addr < float? >(o[0]), addr < float const? >(x[0]),
            addr < float const? >(t.fblob[woff]), size, t.config.norm_eps)
    }
}

// Same, with the source at element offset `xoff` (per-position rows of a batched activation).
def rms_at(var o : array<float> | #; t : Model; woff : int64; x : array<float>; xoff : int64; size : int64) {
    unsafe {
        rmsnorm(addr < float? >(o[0]), addr < float const? >(x[xoff]),
            addr < float const? >(t.fblob[woff]), size, t.config.norm_eps)
    }
}

//! Threaded residual add over a batch: d[0..n) += s[0..n) in row blocks - a serial add_inplace walks
//! the whole window on one lane behind a GEMM that used them all. Same per-element op and order.
def add_batch(var d : float?; s : float const?; n : int64) {
    let blk = 65_536l
    let nblk = int((n + blk - 1l) / blk)
    unsafe {
        maybe_parallel_for(n >= g_norm_par_threshold, 0, nblk, get_dispatch_lanes()) $(bb, be) {
            unsafe {
                for (b in range(bb, be)) {
                    let j0 = int64(b) * blk
                    add_inplace(d + j0, s + j0, min(blk, n - j0))
                }
            }
        }
    }
}

// Threaded per-position rmsnorm: out[p*dim..] = rmsnorm(src[p*dim..]) with the layer weight at fblob+woff.
// `out` and `src` may be the same array (Gemma post-norms run in place). Fork workers touch raw addresses.
def rms_batch(var out : array<float>; src : array<float>; t : Model; woff : int64; dim, npos : int64) {
    let eps = t.config.norm_eps
    unsafe {
        var op = addr(out[0])
        let ip = addr < float const? >(src[0])
        let wp = addr < float const? >(t.fblob[woff])
        maybe_parallel_for(dim * npos >= g_norm_par_threshold, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                for (p in range(rb, re)) {
                    let off = int64(p) * dim
                    rmsnorm(op + off, ip + off, wp, dim, eps)
                }
            }
        }
    }
}

// ===== hyper-connections (config.hyper_conn): the wide residual and the block seams =====

//! grouped RMSNorm of one wide row: stream ch of res normalizes over dim and scales by gamma row ch of w
def hc_grouped_norm(var out : float?; res : float const?; w : float const?; dim, nh : int64; eps : float) {
    unsafe {
        for (ch in range64(nh)) {
            rmsnorm(out + ch * dim, res + ch * dim, w + ch * dim, dim, eps)
        }
    }
}

//! the mixer's tail over one normed wide row: `inj_w` null = the head mixer (no scatter logits); xb <- the mean of the sigmoid-gated streams
def hc_mix_tail(var xn : float?; gate : float const?; inj_w : float const?; var inject : float?; var xb : float?; dim, nh : int64) {
    let hcd = nh * dim
    unsafe {
        if (inj_w != null) {   // the scatter logits read the normed streams BEFORE the gate lands in them
            for (ch in range64(nh)) {
                inject[ch] = dot(inj_w + ch * hcd, xn, hcd)
            }
        }
        sigmoid_gate(xn, gate, hcd)
        copy_floats(xb, xn, dim)
        for (ch in range64(1l, nh)) {
            add_inplace(xb, xn + ch * dim, dim)
        }
        scale_inplace(xb, 1.0 / float(nh), dim)
    }
}

//! One mixer over the wide row res[roff..]: xb <- the mean of the normed streams, each sigmoid-gated by a
//! low-rank projection; s.hc_inject <- the scatter logits (inject_off < 0 = the head mixer, no scatter); the planes in the
//! tags of mixer `site`
def hc_mix_row(t : Model; var s : Session; res : array<float>; roff, norm_off, down_off, up_off, inject_off, site : int64) {
    let c = t.config
    let hcd = hc_dim(c)
    let lr = c.hc_low_rank
    let inv = 1.0 / float(c.hc_count)
    let f = hc_site_fmts(t, site)
    unsafe {
        hc_grouped_norm(addr(s.hc_xn[0]), addr < float const? >(res[roff]), addr < float const? >(t.fblob[norm_off]), c.dim, c.hc_count, c.norm_eps)
    }
    mm_f(s.hc_lo, t, f.down, down_off, s.hc_xn, s.xq, s.xs, s.xbs, hcd, lr)
    for (j in range64(lr)) {
        let v = s.hc_lo[j] * inv
        s.hc_lo[j] = silu_f32(v)
    }
    mm_f(s.hc_gate, t, f.up, up_off, s.hc_lo, s.xq, s.xs, s.xbs, lr, hcd)
    unsafe {
        let inj_w = inject_off >= 0l ? addr < float const? >(t.fblob[inject_off]) : null
        hc_mix_tail(addr(s.hc_xn[0]), addr < float const? >(s.hc_gate[0]), inj_w, addr(s.hc_inject[0]), addr(s.xb[0]), c.dim, c.hc_count)
    }
}

//! The mixer over the decode residual (s.hc_res) into xb
def hc_mix(t : Model; var s : Session; norm_off, down_off, up_off, inject_off, site : int64) {
    hc_mix_row(t, s, s.hc_res, 0l, norm_off, down_off, up_off, inject_off, site)
}

//! The mixer over every row of the prefill residual (s.hc_res_b) into xb_b, the scatter logits into hc_inject_b;
//! the per-row passes split over positions, each row the decode mixer's arithmetic
def hc_mix_b(t : Model; var s : Session; norm_off, down_off, up_off, inject_off, site, npos : int64) {
    let c = t.config
    let f = hc_site_fmts(t, site)
    let dim = c.dim
    let hcd = hc_dim(c)
    let nh = c.hc_count
    let lr = c.hc_low_rank
    let eps = c.norm_eps
    let inv = 1.0 / float(nh)
    let par = hcd * npos >= g_norm_par_threshold
    unsafe {
        var xnp = addr(s.hc_xn_b[0])
        let resp = addr < float const? >(s.hc_res_b[0])
        let wp = addr < float const? >(t.fblob[norm_off])
        maybe_parallel_for(par, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                for (p in range(rb, re)) {
                    let off = int64(p) * hcd
                    hc_grouped_norm(xnp + off, resp + off, wp, dim, nh, eps)
                }
            }
        }
    }
    mm_b_f(s, s.hc_lo_b, t, f.down, down_off, s.hc_xn_b, hcd, lr, npos)
    for (j in range64(npos * lr)) {
        let v = s.hc_lo_b[j] * inv
        s.hc_lo_b[j] = silu_f32(v)
    }
    mm_b_f(s, s.hc_gate_b, t, f.up, up_off, s.hc_lo_b, lr, hcd, npos)
    unsafe {
        var xnp = addr(s.hc_xn_b[0])
        let gp = addr < float const? >(s.hc_gate_b[0])
        let inj_w = addr < float const? >(t.fblob[inject_off])
        var injp = addr(s.hc_inject_b[0])
        var xbp = addr(s.xb_b[0])
        maybe_parallel_for(par, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                for (p in range(rb, re)) {
                    let pp = int64(p)
                    hc_mix_tail(xnp + pp * hcd, gp + pp * hcd, inj_w, injp + pp * nh, xbp + pp * dim, dim, nh)
                }
            }
        }
    }
}

//! Scatter one block output row into its wide row r: stream ch += out * 2 sigmoid(inject_ch / hc)
def hc_combine(var r : float?; out : float const?; inject : float const?; dim, nh : int64) {
    unsafe {
        for (ch in range64(nh)) {
            let w = 2.0 / (1.0 + exp(-inject[ch] / float(nh)))
            var rc = r + ch * dim
            for (i in range64(dim)) {
                rc[i] += out[i] * w
            }
        }
    }
}

//! Scatter a block's output into the streams: res_ch += out * 2 sigmoid(inject_ch / hc) - a zero logit is a plain residual add
def hc_combine_row(t : Model; var res : array<float>; roff : int64; out : float const?; inject : float const?) {
    hc_combine(unsafe(addr(res[roff])), out, inject, t.config.dim, t.config.hc_count)
}

//! A block's input row is xb: the residual through the layer norm at fblob[woff], or - under hyper-connections - the
//! mixed stream the arch's mixer already left there
def block_in(t : Model; var s : Session; woff : int64) {
    if (!t.config.hyper_conn) {
        rms_at(s.xb, t, woff, s.x, t.config.dim)
    }
}

def block_in_b(t : Model; var s : Session; woff, npos : int64) {
    if (!t.config.hyper_conn) {
        rms_batch(s.xb_b, s.x_b, t, woff, t.config.dim, npos)
    }
}

//! A block's output joins the residual: a plain add into x, or the hyper-connection scatter into hc_res
def block_resid(t : Model; var s : Session; out : array<float>) {
    unsafe {
        if (t.config.hyper_conn) {
            hc_combine_row(t, s.hc_res, 0l, addr < float const? >(out[0]), addr < float const? >(s.hc_inject[0]))
        } else {
            add_inplace(addr(s.x[0]), addr < float const? >(out[0]), t.config.dim)
        }
    }
}

//! block_resid over npos rows of out_b (row p is dim-wide at p * dim)
def block_resid_b(t : Model; var s : Session; out_b : array<float>; npos : int64) {
    let c = t.config
    unsafe {
        if (c.hyper_conn) {   //! the rows split over positions: each scatters into its own wide row
            let dim = c.dim
            let nh = c.hc_count
            let hcd = hc_dim(c)
            var rp = addr(s.hc_res_b[0])
            let op = addr < float const? >(out_b[0])
            let ip = addr < float const? >(s.hc_inject_b[0])
            maybe_parallel_for(hcd * npos >= g_norm_par_threshold, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
                unsafe {
                    for (p in range(rb, re)) {
                        let pp = int64(p)
                        hc_combine(rp + pp * hcd, op + pp * dim, ip + pp * nh, dim, nh)
                    }
                }
            }
        } else {
            add_inplace(addr(s.x_b[0]), addr < float const? >(out_b[0]), npos * c.dim)
        }
    }
}

//! block_resid for ONE row p of a batched block output landing in row p of the residual (the per-position MoE prefill)
def block_resid_row(t : Model; var s : Session; out : array<float>; p : int64) {
    let c = t.config
    unsafe {
        if (c.hyper_conn) {
            hc_combine_row(t, s.hc_res_b, p * hc_dim(c), addr < float const? >(out[0]),
                addr < float const? >(s.hc_inject_b[p * c.hc_count]))
        } else {
            add_inplace(addr(s.x_b[p * c.dim]), addr < float const? >(out[0]), c.dim)
        }
    }
}

// Threaded per-position RoPE (pass 1 of the two-pass rope+store): rope q_b[p*qd..] and k_b[p*kv_dim..]
// in place, at absolute pos start_pos+p. Calls the leaf rope_scaled/rope_scaled_neox DIRECTLY, not
// the rope_apply wrapper — routing through it lets the JIT mark the pointer readonly and silently no-op the write.
def private rope_batch(var q_b : array<float>; var k_b : array<float>; t : Model; theta, fscale : float; start_pos, npos, head_size, qd, kv_dim : int64; use_ff : bool = true; rot : int64 = 0l) {
    let c = t.config
    let neox = c.rope_neox
    let mscale = c.rope_mscale
    let has_ff = use_ff && !empty(t.rope_freqs)
    // partial rotary (glm4moe: 64 of 128) — the loader guarantees partial => NEOX, no rope_freqs
    let part = rot > 0l && rot != head_size
    unsafe {
        var qp = addr(q_b[0])
        var kp = addr(k_b[0])
        let ffp = has_ff ? addr < float const? >(t.rope_freqs[0]) : null
        let rope_par = (qd + kv_dim) * npos >= g_rope_par_threshold
        maybe_parallel_for(rope_par, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                for (p in range(rb, re)) {
                    let pp = int64(p)
                    let ap = start_pos + pp
                    if (part) {
                        rope_scaled_neox_part(qp + pp * qd, ap, head_size, rot, qd, theta, fscale, has_ff, ffp, mscale)
                        rope_scaled_neox_part(kp + pp * kv_dim, ap, head_size, rot, kv_dim, theta, fscale, has_ff, ffp, mscale)
                    } elif (neox) {
                        rope_scaled_neox(qp + pp * qd, ap, head_size, qd, theta, fscale, has_ff, ffp, mscale)
                        rope_scaled_neox(kp + pp * kv_dim, ap, head_size, kv_dim, theta, fscale, has_ff, ffp, mscale)
                    } else {
                        rope_scaled(qp + pp * qd, ap, head_size, qd, theta, fscale, has_ff, ffp, mscale)
                        rope_scaled(kp + pp * kv_dim, ap, head_size, kv_dim, theta, fscale, has_ff, ffp, mscale)
                    }
                }
            }
        }
    }
}

// Precompute the prefill RoPE cos/sin table once: cos_tab[pi*half + j] = cos((start_pos+pi)*freq[j]),
// sin likewise. freq[j] is position-independent (hoisted out of the position loop); mscale folds
// in here. Built once before the layer loop, reused across all heads/layers. Bit-identical to classic.
def build_rope_table(@scratch var cos_tab : array<float>; @scratch var sin_tab : array<float>; t : Model; theta, fscale : float; start_pos, npos, head_size : int64; use_ff : bool = true) {
    build_rope_tabs(cos_tab, sin_tab, theta, fscale, t.config.rope_mscale, t.rope_freqs, use_ff,
                    start_pos, npos, head_size)
}

// build_rope_table's batched-decode twin: row pi's angle uses positions[pi] instead of start_pos+pi
// (batch rows come from different sequences at unrelated positions). Bit-identical per row to the
// npos=1 decode table at that position, so rope_batch_tab consumes it unchanged.
def build_rope_table_rows(@scratch var cos_tab : array<float>; @scratch var sin_tab : array<float>; t : Model;
                          theta, fscale : float; positions : array<int64>; nrows, head_size : int64;
                          use_ff : bool = true) {
    build_rope_tabs_rows(cos_tab, sin_tab, theta, fscale, t.config.rope_mscale, t.rope_freqs, use_ff,
                         positions, nrows, head_size)
}

// Table-driven prefill RoPE: rope q_b[p*qd..] and k_b[p*kv_dim..] in place using the precomputed
// cos/sin table (no transcendentals). Calls the LEAF rope_scaled_*_tab DIRECTLY (not a dispatch
// wrapper) to avoid the JIT pass-through-const-write-elision bug.
def private rope_batch_tab(var q_b : array<float>; var k_b : array<float>; cos_tab : array<float>; sin_tab : array<float>;
                           neox : bool; npos, head_size, qd, kv_dim : int64; rot : int64 = 0l) {
    // partial rotary (glm4moe): a full-head walk would read past each row and rotate dims that must stay put
    let part = rot > 0l && rot != head_size
    let half = part ? rot / 2l : head_size / 2l
    unsafe {
        var qp = addr(q_b[0])
        var kp = addr(k_b[0])
        let cp = addr < float const? >(cos_tab[0])
        let sp = addr < float const? >(sin_tab[0])
        let rope_par = (qd + kv_dim) * npos >= g_rope_par_threshold
        maybe_parallel_for(rope_par, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                for (p in range(rb, re)) {
                    let pp = int64(p)
                    let crow = cp + pp * half
                    let srow = sp + pp * half
                    if (part) {
                        rope_scaled_neox_tab_part(qp + pp * qd, head_size, rot, qd, crow, srow)
                        rope_scaled_neox_tab_part(kp + pp * kv_dim, head_size, rot, kv_dim, crow, srow)
                    } elif (neox) {
                        rope_scaled_neox_tab(qp + pp * qd, head_size, qd, crow, srow)
                        rope_scaled_neox_tab(kp + pp * kv_dim, head_size, kv_dim, crow, srow)
                    } else {
                        rope_scaled_tab(qp + pp * qd, head_size, qd, crow, srow)
                        rope_scaled_tab(kp + pp * kv_dim, head_size, kv_dim, crow, srow)
                    }
                }
            }
        }
    }
}

// ===== KV-cache codec seam =====
// Coordinates stay DECOMPOSED (layer-base pointer, row index, sub-row offset), so a block codec slots in as a
// kv_row_bytes case (`dasllama_kv_dtype.das`) + its own kernel overloads, with zero call-site changes.

//! Layer l's slab base (BYTES) in the key cache; the byte analog of kv_cache_off, reading the
//! LIVE seq_len so post-load seq_len caps keep working.
def kv_base_k(s : Session; l, seq_len : int64) : int64 => s.kv_bprefix_k[l] * seq_len

//! Layer l's slab base (BYTES) in the value cache.
def kv_base_v(s : Session; l, seq_len : int64) : int64 => s.kv_bprefix_v[l] * seq_len

//! One run of positions whose rows are PHYSICALLY consecutive in the cache: absolute positions
//! [j0, j1), with the row of j0 at physical row index row0 (flat cache: row0 == j0 always).
//! Attention workers address rows as (row0 - j0 + j); paged caches produce one run per page span.
struct KVRun {
    j0 : int64
    j1 : int64
    row0 : int64
}

//! Fill `runs` with the physical runs covering absolute positions [lo, hi); returns the run count.
//! THE flat/paged branch lives here: a flat session is always exactly one run; a paged one gets a
//! run per block-table page span (physically-consecutive spans merge).
def kv_runs(s : Session; lo, hi : int64; var runs : array<KVRun>; at : int64 = 0l) : int64 {
    if (hi <= lo) {
        return 0l
    }
    if (s.kv_pool == null) {
        // flat cache: one contiguous slab — one run, physical row == absolute position
        runs[at] = KVRun(j0 = lo, j1 = hi, row0 = lo)
        return 1l
    }
    let pr = s.kv_pool.page_rows
    var n = 0l
    var j = lo
    while (j < hi) {
        let pj1 = min(hi, (j / pr + 1l) * pr)
        let row0 = int64(s.block_table[j / pr]) * pr + j % pr
        if (n > 0l && runs[at + n - 1l].row0 + (j - runs[at + n - 1l].j0) == row0) {
            runs[at + n - 1l].j1 = pj1   // physically consecutive with the previous run: extend
        } else {
            runs[at + n] = KVRun(j0 = j, j1 = pj1, row0 = row0)
            n ++
        }
        j = pj1
    }
    return n
}

//! Physical row index of absolute position `pos` — the single-row-store analog of kv_runs.
//! Flat cache: identity; paged: through the block table (page group * P + in-page offset).
def kv_phys_row(s : Session; pos : int64) : int64 {
    if (s.kv_pool == null) {
        return pos
    }
    let pr = s.kv_pool.page_rows
    return int64(s.block_table[pos / pr]) * pr + pos % pr
}

//! Layer l's base byte pointer in the key cache — THE flat/paged storage branch. Flat: the session
//! slab at its byte prefix; paged: the pool's owning blob for l, null where l's rows are zero bytes wide (a recurrent layer owns no K/V).
//! Hoist AFTER kv_ensure: pool growth resizes blobs, which would dangle this pointer.
def kv_layer_kbase(var s : Session; l, seq_len : int64) : uint8? {
    unsafe {
        if (s.kv_pool != null) {
            let b = s.kv_pool.blob_of[l]
            return null if (s.kv_pool.krow_bytes[b] == 0l)
            return addr(s.kv_pool.kblobs[b][0])
        }
        return addr(s.key_cache[0]) + kv_base_k(s, l, seq_len)
    }
}

//! Layer l's base byte pointer in the value cache — see kv_layer_kbase.
def kv_layer_vbase(var s : Session; l, seq_len : int64) : uint8? {
    unsafe {
        if (s.kv_pool != null) {
            let b = s.kv_pool.blob_of[l]
            return null if (s.kv_pool.vrow_bytes[b] == 0l)
            return addr(s.kv_pool.vblobs[b][0])
        }
        return addr(s.value_cache[0]) + kv_base_v(s, l, seq_len)
    }
}

// ===== paged KV pool (E2) =====

//! Create a paged KV pool for `c`'s cache geometry: sessions created over it (make_run_state_paged)
//! allocate `page_rows`-position page groups on demand instead of the full seq_len slab, so cache
//! memory tracks actual context and many sessions share one elastic pool.
def create_kv_pool_(c : Config; page_rows : int64; kdt_asked, vdt_asked : KVDtype) : KVPool {
    if (page_rows <= 0l) {
        panic("create_kv_pool: page_rows must be positive (got {page_rows})")
    }
    let kdt = kv_codec_for(c, kdt_asked)   // the serving rule, as create_session_ applies it
    let vdt = kv_codec_for(c, vdt_asked)
    kv_validate_q8(c, kdt, vdt)
    var p = KVPool(page_rows = page_rows, kdt = kdt, vdt = vdt)
    // + the MTP/NextN draft block's slab (index n_layers) — one attention layer's rows, so the
    // self-spec rails work on paged sessions too (pages only allocate when rows are written)
    let kv_layers = c.n_layers + c.n_layer_nextn
    p.blob_of |> reserve(kv_layers)
    for (l in range64(kv_layers)) {
        let src = layer_kv_source(c, l)
        if (src != l) {
            p.blob_of |> push(p.blob_of[src])   // shared-KV layer: alias the source's blob
        } else {
            p.blob_of |> push(p.nblobs)
            p.krow_bytes |> push(kv_row_bytes(kdt, layer_kv_dim(c, l)))
            p.vrow_bytes |> push(kv_row_bytes(vdt, layer_kv_dim(c, l)))
            p.nblobs ++
        }
    }
    if (c.indexer_ratio > 0l) {   // the raw indexer keys ride the pages as a plane of their own: every move of a page's rows moves them
        p.qsa_plane = true
        p.krow_bytes |> push(qsa_row_bytes(c))
        p.vrow_bytes |> push(0l)
        p.nblobs ++
    }
    p.kblobs |> resize(p.nblobs)
    p.vblobs |> resize(p.nblobs)
    return <- p
}

let KV_POOL_COMMIT_RESERVE_BYTES = 4l * 1024l * 1024l * 1024l   //! the reserve's cap where address room is charged as it is reserved

//! the groups a reserve for `positions` cached positions holds: all of them, cut to `KV_POOL_COMMIT_RESERVE_BYTES` of
//! room where reserving `commits` it
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#kv-pool-reserve")]
def kv_reserve_groups(positions, page_rows, group_bytes : int64; commits : bool) : int64 {
    let groups = (positions + page_rows - 1l) / page_rows
    return commits ? min(groups, KV_POOL_COMMIT_RESERVE_BYTES / group_bytes) : groups
}

//! a position's bytes in `p`, every blob's K and V row
def kv_pool_row_bytes(p : KVPool) : uint64 {
    var row = 0l
    for (kb, vb in p.krow_bytes, p.vrow_bytes) {
        row += kb + vb
    }
    return uint64(row)
}

//! Reserve address room for `positions` cached positions: growth inside the reserve moves no blob. The reserve is
//! untouched memory - pages commit as groups are written.
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#kv-pool-reserve")]
def kv_pool_reserve(var p : KVPool; positions : int64) {
    let group_bytes = int64(kv_pool_row_bytes(p)) * p.page_rows
    return if (group_bytes <= 0l)
    p.reserve_groups = kv_reserve_groups(positions, p.page_rows, group_bytes, get_platform_name() == "windows")
    for (b in range64(p.nblobs)) {
        p.kblobs[b] |> reserve(p.reserve_groups * p.page_rows * p.krow_bytes[b])
        p.vblobs[b] |> reserve(p.reserve_groups * p.page_rows * p.vrow_bytes[b])
    }
}

//! A group is written before it is read - a recycled one already hands out stale rows - so the new rows start as a flat
//! slab's do: unfilled unless `kv_init` asks a fill.
def private kv_blob_grow(@exact_size var blob : array<uint8>; need : int64) {
    let had = long_length(blob)
    if (long_capacity(blob) < need) {
        blob |> reserve(need)
    }
    blob |> resize_no_init(need)
    kv_bytes_start(blob, had, need)
}

// Double the pool's group capacity, stopping at the reserve while under it. Every blob resizes IN PLACE — a hoisted
// cache pointer would dangle, which is why kv_ensure runs at the top of the forward entries, before any hoist.
[cold_path]   // doubling growth: amortized O(1) per page, and never on a flat session
def private kv_pool_grow(var p : KVPool) {
    let oldcap = p.capacity_groups
    let twice = oldcap <= 0l ? 4l : oldcap * 2l
    let newcap = oldcap < p.reserve_groups ? min(twice, p.reserve_groups) : twice
    for (b in range64(p.nblobs)) {
        kv_blob_grow(p.kblobs[b], newcap * p.page_rows * p.krow_bytes[b])
        kv_blob_grow(p.vblobs[b], newcap * p.page_rows * p.vrow_bytes[b])
    }
    p.refcnt |> resize(newcap)
    p.gen |> resize(newcap)
    var g = int(newcap)
    while (g > int(oldcap)) {   // push high->low so the LOWEST new group pops first
        g --
        p.free_groups |> push(g)
    }
    p.capacity_groups = newcap
}

//! Allocate one page group (refcount 1): pop the free list, growing the pool when it runs dry.
def kv_pool_alloc_group(var p : KVPool) : int {
    if (empty(p.free_groups)) {
        kv_pool_grow(p)
    }
    let g = p.free_groups[length(p.free_groups) - 1]
    p.free_groups |> pop()
    p.refcnt[g] = 1
    g_kv_group_gen ++
    p.gen[g] = g_kv_group_gen
    return g
}

//! A new group (refcount 1) holding a copy of group `src`'s rows on every blob.
def kv_pool_copy_group(var p : KVPool; src : int) : int {
    let g = kv_pool_alloc_group(p)   //! first: the allocation may move the blobs
    for (b in range64(p.nblobs)) {
        let kb = p.page_rows * p.krow_bytes[b]
        let vb = p.page_rows * p.vrow_bytes[b]
        unsafe {
            if (kb > 0l) {
                memcpy(addr(p.kblobs[b][int64(g) * kb]), addr(p.kblobs[b][int64(src) * kb]), kb)
            }
            if (vb > 0l) {
                memcpy(addr(p.vblobs[b][int64(g) * vb]), addr(p.vblobs[b][int64(src) * vb]), vb)
            }
        }
    }
    return g
}

//! Drop one reference to group `g`; at zero the group returns to the free list.
def kv_pool_release_group(var p : KVPool; g : int) {
    verify(p.refcnt[g] > 0)
    p.refcnt[g] --
    if (p.refcnt[g] == 0) {
        p.free_groups |> push(g)
    }
}

//! Return every page this session holds to its pool (flat sessions: no-op). Call when the session
//! is done — pages are pool-owned, so deleting the session alone leaks them from the pool. The
//! session itself stays alive but loses its cached context; to reuse it, also reset n_past to 0.
def release_kv_pages_(var s : Session) {
    if (s.kv_pool == null) {
        return
    }
    for (f in g_kv_release_listeners) {
        invoke(f, s)
    }
    for (g in s.block_table) {
        kv_pool_release_group(*s.kv_pool, g)
    }
    s.block_table |> clear()
}

//! Grow this session's block table to cover positions [0, upto) — the ONLY place a paged session
//! allocates cache. Runs at the top of forward/forward_prefill/eval_batch, BEFORE any cache-pointer
//! hoist: group allocation may resize the pool's blobs. Flat sessions: no-op.
[cold_path]   // only on a page crossing — once every kv_pool.page_rows positions
def private kv_grow_block_table(var s : Session; np : int64) {
    while (long_length(s.block_table) < np) {
        s.block_table |> push(kv_pool_alloc_group(*s.kv_pool))
    }
}

//! The rows of context the armed GPU driver holds a session's K/V for under `kdt` / `vdt` - both planes of every layer that
//! keeps rows of its own a row - never past the model's context; no driver bounds nothing.
def device_kv_max_rows_(t : Model; kdt, vdt : KVDtype) : int64 {
    let total = kv_row_total(t)
    return min(t.config.seq_len, gpu_kv_room_rows(kv_row_bytes(kv_codec_for(t.config, kdt), total) + kv_row_bytes(kv_codec_for(t.config, vdt), total)))
}

//! true when layer l reads another layer's KV (no rows of its own — Q-only attention)
def kv_shared_layer(t : Model; l : int64) : bool => l < long_length(t.kv_src) && t.kv_src[l] != l

//! The K/V elements one session row holds over the layers that own rows of their own - the MTP draft slab
//! (trunk-shaped attention) included under `with_head`, a layer aliasing its source's slab (the E-series) left out.
def kv_row_total(t : Model; with_head : bool = true) : int64 {
    let c = t.config
    var tot = 0l
    for (l in range64(c.n_layers + (with_head ? c.n_layer_nextn : 0l))) {
        if (!kv_shared_layer(t, l)) {
            tot += layer_kv_dim(c, l)
        }
    }
    return tot
}

//! a call at `pos` reads the sliding layers' rows of the window under it, which a ringed GPU mirror holds from the session's ring floor on:
//! a start at 0 rebuilds the history and clears the floor, a start under it panics
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-ring-floor")]
def kv_ring_floor_check(var s : Session; pos : int64) {
    if (pos == 0l) {
        s.kv_ring_floor = 0l
    } elif (pos < s.kv_ring_floor) {
        kv_ring_floor_panic(s, pos)
    }
}

[cold_path]
def private kv_ring_floor_panic(s : Session; pos : int64) {
    panic("dasLLAMA: a call at position {pos} continues a history whose sliding-window layers' rows the GPU mirror's ring holds from position {s.kv_ring_floor} on - prefill again from position 0 (DASLLAMA_GPU_KV_RING=0 keeps every row)")
}

// The eval capacity tripwire: every session buffer (KV planes, att scratch, run tables) is sized
// by config seq_len and the store paths write through unsafe pointers, so an eval crossing
// seq_len corrupts the das heap silently - every eval entry calls this before its first store
def kv_capacity_check(t : Model; npos, start_pos : int64) {
    if (start_pos + npos > t.config.seq_len) {
        panic("dasLLAMA: eval of {npos} positions at {start_pos} exceeds the session's seq_len {t.config.seq_len} - raise config seq_len before make_run_state, or trim the prompt")
    }
}

def kv_ensure(var s : Session; upto : int64) {
    if (s.kv_pool == null) {
        return
    }
    let np = (upto + s.kv_pool.page_rows - 1l) / s.kv_pool.page_rows
    if (long_length(s.block_table) < np) {
        kv_grow_block_table(s, np)
    }
}

//! Store n f32 values into a KV-cache layer slab at (row, sub-row element offset). dst0 = the
//! layer's base byte pointer. Codec dispatch happens HERE, once per row-store, never per element.
//! Contract: one partial row (sub + n <= kv_dim), or whole consecutive rows (sub == 0).
def kv_store_row(var dst0 : uint8?; dt : KVDtype; kv_dim, row, sub, n : int64; src : float const?) {
    if (dt == KVDtype.f32) {
        unsafe {
            // bind the cast first: reinterpret is a PREFIX operator, so an inline
            // `reinterpret<float?>(dst0) + off` would swallow the addition into its operand
            // and scale off in BYTES (uint8 arithmetic), not elements
            var d = reinterpret<float?>(dst0)
            copy_floats(d + row * kv_dim + sub, src, n)
        }
    } elif (dt == KVDtype.f16) {
        unsafe {
            var d = reinterpret<uint16?>(dst0)
            cvt_f32_to_f16(d + row * kv_dim + sub, src, n)   // clamps to ±65504: inf never enters the cache
        }
    } elif (dt == KVDtype.q8_0) {
        // sub is 0 or a head boundary and head_size/kv_dim are 32-multiples (create-time
        // contract), so the destination is always a whole-block offset
        quantize_q8kv_row(unsafe(dst0 + (row * kv_dim + sub) / 32l * 34l), src, n)
    } elif (dt == KVDtype.tq4) {
        // src rows are already in the rotated basis — the drivers rotate at the RoPE seam
        quantize_tq4kv_row(unsafe(dst0 + (row * kv_dim + sub) / 32l * 18l), src, n)
    } elif (dt == KVDtype.nvfp4) {
        quantize_nvfp4kv_row(unsafe(dst0 + (row * kv_dim + sub) / 32l * 18l), src, n)
    } else {
        panic("KV cache codec not yet implemented")
    }
}

// kv_store_row's read twin: dequant row `row`'s [sub, sub + n) elements into f32 `dst` — the
// Metal prefill continuation gathers the session's existing rows into its attention panels
// through this. tq4 values come out in the ROTATED basis; callers un-rotate per head.
def kv_load_row(src0 : uint8 const?; dt : KVDtype; kv_dim, row, sub, n : int64; var dst : float?) {
    if (dt == KVDtype.f32) {
        unsafe {
            var sp = reinterpret<float const?>(src0)
            copy_floats(dst, sp + row * kv_dim + sub, n)
        }
    } elif (dt == KVDtype.f16) {
        unsafe {
            var sp = reinterpret<uint16 const?>(src0)
            cvt_f16_to_f32(dst, sp + row * kv_dim + sub, n)
        }
    } elif (dt == KVDtype.q8_0) {
        cvt_q8kv_to_f32(dst, unsafe(src0 + (row * kv_dim + sub) / 32l * 34l), n)
    } elif (dt == KVDtype.tq4) {
        cvt_tq4kv_to_f32(dst, unsafe(src0 + (row * kv_dim + sub) / 32l * 18l), n)
    } elif (dt == KVDtype.nvfp4) {
        cvt_nvfp4kv_to_f32(dst, unsafe(src0 + (row * kv_dim + sub) / 32l * 18l), n)
    } else {
        panic("KV cache codec not yet implemented")
    }
}

// One decode attention head over one layer's cache slab — the attention_std_decode/chain-decode
// stage-1 worker body, generic over the cache element type. kcp/vcp are LAYER-BASE typed pointers;
// arow is this head's score row (window-relative). Cache rows found through `runs` (kv_runs contract).
def private attn_head_decode(var arow : float?; var xbp : float?; qp : float const?;
                             qq : int8 const?; qsp : float const?;
                             kcp, vcp : auto const?; runs : KVRun const?;
                             nrun, qoff, kdim, khoff, vdim, vhoff, kstart, cnt, head_size, hh : int64;
                             scale, attn_softcap : float; sinksp : float const?) {
    unsafe {
        for (r in range64(nrun)) {
            let rj0 = max(runs[r].j0, kstart)
            let rj1 = min(runs[r].j1, kstart + cnt)
            let rowbase = runs[r].row0 - runs[r].j0
            for (j in range64(rj0, rj1)) {
                arow[j - kstart] = kv_score(qp, qq, qsp, kcp, (rowbase + j) * kdim + khoff, qoff, head_size) * scale
            }
        }
        if (attn_softcap > 0.0) {  // Gemma2: soft-cap scores before softmax (softcap4 = the flash-prefill form)
            softcap4(arow, cnt, attn_softcap)
        }
        if (sinksp != null) {  // gpt-oss: this head's sink logit joins the softmax denominator
            softmax_sink(arow, cnt, sinksp[hh])
        } else {
            softmax(arow, cnt)
        }
        // weighted sum of values into xb[qoff..]
        for (i in range64(head_size)) {
            xbp[qoff + i] = 0.0
        }
        for (r in range64(nrun)) {
            let rj0 = max(runs[r].j0, kstart)
            let rj1 = min(runs[r].j1, kstart + cnt)
            let rowbase = runs[r].row0 - runs[r].j0
            for (j in range64(rj0, rj1)) {
                kv_axpy(xbp + qoff, vcp + (rowbase + j) * vdim + vhoff, arow[j - kstart], head_size)
            }
        }
    }
}

// Flash-decode sliced K pass (chain stage 1, nsl > 1): the slice's K rows stream once, dotted
// against every q-head of the GQA group. Codec-generic + run-walking like attn_head_decode; the
// slice sub-window [kstart+j0, kstart+j1) intersects each run.
def private kv_slice_scores(var attp : float?; qp : float const?; qq : int8 const?; qsp : float const?;
                            kcp : auto const?; runs : KVRun const?;
                            nrun, kstart, j0, j1, kdim, khoff, head_size, qh0, kv_mul, seq_len : int64;
                            scale : float) {
    unsafe {
        for (r in range64(nrun)) {
            let rj0 = max(runs[r].j0, kstart + j0)
            let rj1 = min(runs[r].j1, kstart + j1)
            let rowbase = runs[r].row0 - runs[r].j0
            for (aj in range64(rj0, rj1)) {
                let j = aj - kstart
                let koff = (rowbase + aj) * kdim + khoff
                for (g in range64(kv_mul)) {
                    attp[(qh0 + g) * seq_len + j] = kv_score(qp, qq, qsp, kcp, koff, (qh0 + g) * head_size, head_size) * scale
                }
            }
        }
    }
}

// Flash-decode sliced V pass: each V row read once, weighted into every group head's partial.
def private kv_slice_av(var flop : float?; attp : float const?; vcp : auto const?; runs : KVRun const?;
                        nrun, kstart, j0, j1, vdim, vhoff, head_size, qh0, kv_mul, seq_len, nsl, sl : int64) {
    unsafe {
        for (r in range64(nrun)) {
            let rj0 = max(runs[r].j0, kstart + j0)
            let rj1 = min(runs[r].j1, kstart + j1)
            let rowbase = runs[r].row0 - runs[r].j0
            for (aj in range64(rj0, rj1)) {
                let j = aj - kstart
                let voff = (rowbase + aj) * vdim + vhoff
                for (g in range64(kv_mul)) {
                    let hh = qh0 + g
                    kv_axpy(flop + (hh * nsl + sl) * head_size, vcp + voff, attp[hh * seq_len + j], head_size)
                }
            }
        }
    }
}

// ===== codec dispatch wrappers =====

def attn_head_decode_d(var arow : float?; var xbp : float?; qp : float const?;
                       qq : int8 const?; qsp : float const?;
                       kcl, vcl : uint8 const?; kdt, vdt : KVDtype; runs : KVRun const?;
                       nrun, qoff, kvhoff, kstart, cnt, kv_dim, head_size, hh : int64;
                       scale, attn_softcap : float; sinksp : float const?) {
    // per-side stride/offset in the side's own units — elements for scalar codecs, BYTES for the q8_0 block codec
    let kdim = kv_side_off(kdt, kv_dim)
    let khoff = kv_side_off(kdt, kvhoff)
    let vdim = kv_side_off(vdt, kv_dim)
    let vhoff = kv_side_off(vdt, kvhoff)
    kv_codec_side(kdt, kcl) <| $(kcp) {
        kv_codec_side(vdt, vcl) <| $(vcp) {
            attn_head_decode(arow, xbp, qp, qq, qsp, kcp, vcp,
                runs, nrun, qoff, kdim, khoff, vdim, vhoff, kstart, cnt, head_size, hh, scale, attn_softcap, sinksp)
        }
    }
}

def kv_slice_scores_d(var attp : float?; qp : float const?; qq : int8 const?; qsp : float const?;
                      kcl : uint8 const?; kdt : KVDtype;
                      runs : KVRun const?;
                      nrun, kstart, j0, j1, kv_dim, kvhoff, head_size, qh0, kv_mul, seq_len : int64;
                      scale : float) {
    let kdim = kv_side_off(kdt, kv_dim)
    let khoff = kv_side_off(kdt, kvhoff)
    kv_codec_side(kdt, kcl) <| $(kcp) {
        kv_slice_scores(attp, qp, qq, qsp, kcp, runs, nrun, kstart, j0, j1, kdim, khoff,
            head_size, qh0, kv_mul, seq_len, scale)
    }
}

def kv_slice_av_d(var flop : float?; attp : float const?; vcl : uint8 const?; vdt : KVDtype;
                  runs : KVRun const?;
                  nrun, kstart, j0, j1, kv_dim, kvhoff, head_size, qh0, kv_mul, seq_len, nsl, sl : int64) {
    let vdim = kv_side_off(vdt, kv_dim)
    let vhoff = kv_side_off(vdt, kvhoff)
    kv_codec_side(vdt, vcl) <| $(vcp) {
        kv_slice_av(flop, attp, vcp, runs, nrun, kstart, j0, j1, vdim, vhoff,
            head_size, qh0, kv_mul, seq_len, nsl, sl)
    }
}

// The flash-decode witness body (see the call in attention_chain_decode): exact single-pass
// recompute of every head's attention output vs the sliced result in xb. Codec-generic like the
// workers; test-only and serial, so the extraction costs nothing.
[cold_path]   // reference-check path, armed by g_flash_decode_check
def private flash_decode_check_g(qp : float const?; qq : int8 const?; qsp : float const?;   // nolint:STYLE038 — one serial exact-recompute pass per head; the phases share every accumulator
                                 kcp, vcp : auto const?; xbv : float const?;
                                 runs : KVRun const?;
                                 nrun, n_heads, kv_mul, head_size, kdim, vdim, kstart, cnt, l, nsl : int64;
                                 scale, attn_softcap : float; sinksp : float const?;
                                 vsignsp : float const?) {   // tq4 V: un-rotate the recomputed head row
    var sref : array<float>
    sref |> resize(int(cnt))
    var vout : array<float>
    vout |> resize(int(head_size))
    unsafe {
        for (hh in range64(n_heads)) {
            let qoff = hh * head_size
            let khoff = kv_head_off(kcp, (hh / kv_mul) * head_size)
            let vhoff = kv_head_off(vcp, (hh / kv_mul) * head_size)
            for (r in range64(nrun)) {
                let rj0 = max(runs[r].j0, kstart)
                let rj1 = min(runs[r].j1, kstart + cnt)
                let rowbase = runs[r].row0 - runs[r].j0
                for (aj in range64(rj0, rj1)) {
                    let koff = (rowbase + aj) * kdim + khoff   // kcp is layer-base (codec seam)
                    let sc = kv_score(qp, qq, qsp, kcp, koff, qoff, head_size) * scale
                    sref[aj - kstart] = attn_softcap > 0.0 ? attn_softcap * tanh(sc / attn_softcap) : sc
                }
            }
            var m2 = sref[0]
            for (j in range64(1l, cnt)) {
                m2 = max(m2, sref[j])
            }
            if (sinksp != null) {
                m2 = max(m2, sinksp[hh])
            }
            // exp4 fold in place: sref becomes the exp weights (one pass, not one exp per (i, j))
            var l2 = 0.0
            {
                let m24 = float4(m2, m2, m2, m2)
                var s4 = float4(0.0)
                var j = 0l
                while (j + 4l <= cnt) {
                    let e = exp4(max(float4(sref[j], sref[j + 1l], sref[j + 2l], sref[j + 3l]) - m24, EXP4_LO))
                    sref[j] = e.x
                    sref[j + 1l] = e.y
                    sref[j + 2l] = e.z
                    sref[j + 3l] = e.w
                    s4 += e
                    j += 4l
                }
                l2 = s4.x + s4.y + s4.z + s4.w
                while (j < cnt) {
                    let e = exp(max(sref[j] - m2, -80.0))
                    sref[j] = e
                    l2 += e
                    j++
                }
            }
            if (sinksp != null) {
                l2 += exp(max(sinksp[hh] - m2, -80.0))
            }
            let invl2 = 1.0 / l2
            for (i in range64(head_size)) {
                var acc = 0.0
                for (r in range64(nrun)) {
                    let rj0 = max(runs[r].j0, kstart)
                    let rj1 = min(runs[r].j1, kstart + cnt)
                    let rowbase = runs[r].row0 - runs[r].j0
                    for (aj in range64(rj0, rj1)) {
                        let voff = (rowbase + aj) * vdim + vhoff   // vcp is layer-base (codec seam)
                        acc += sref[aj - kstart] * invl2 * kv_load(vcp, voff, i)
                    }
                }
                vout[i] = acc
            }
            if (vsignsp != null) {   // tq4 V: the sliced path un-rotated xb, so un-rotate here too
                fwht_unsign_row(addr(vout[0]), vsignsp, head_size)
            }
            var worstd = 0.0
            for (i in range64(head_size)) {
                worstd = max(worstd, abs(vout[i] - xbv[qoff + i]))
            }
            if (worstd > 1e-4) {
                panic("flash-decode check failed: layer {l} head {hh} worst |xb diff| {worstd} (cnt {cnt}, nsl {nsl})")
            }
        }
    }
    delete sref
    delete vout
}

[cold_path]   // reference-check path, armed by g_flash_decode_check
def flash_decode_check_d(qp : float const?; qq : int8 const?; qsp : float const?;
                         kcl, vcl : uint8 const?; kdt, vdt : KVDtype; xbv : float const?;
                         runs : KVRun const?;
                         nrun, n_heads, kv_mul, head_size, kv_dim, kstart, cnt, l, nsl : int64;
                         scale, attn_softcap : float; sinksp : float const?;
                         vsignsp : float const?) {
    let kdim = kv_side_off(kdt, kv_dim)
    let vdim = kv_side_off(vdt, kv_dim)
    kv_codec_side(kdt, kcl) <| $(kcp) {
        kv_codec_side(vdt, vcl) <| $(vcp) {
            flash_decode_check_g(qp, qq, qsp, kcp, vcp, xbv, runs,
                nrun, n_heads, kv_mul, head_size, kdim, vdim, kstart, cnt, l, nsl, scale, attn_softcap, sinksp, vsignsp)
        }
    }
}

// Store the roped k / raw v for all npos positions into the layer's KV cache. Each worker chunk
// walks the physical runs covering its positions, handing kv_store_row whole-row spans. Threaded
// over positions (workers own disjoint cache slices). Self-gates on g_kv_store_par_threshold.
def kv_store_batch(var kcp : uint8?; var vcp : uint8?;
                   kdt, vdt : KVDtype; k_b : array<float>; v_b : array<float>;
                   runs : KVRun const?; nrun, start_pos, npos, kv_dim : int64) {
    unsafe {
        let kbp = addr < float const? >(k_b[0])
        let vbp = addr < float const? >(v_b[0])
        maybe_parallel_for(kv_dim * npos >= g_kv_store_par_threshold, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                for (r in range64(nrun)) {
                    let o0 = max(runs[r].j0, start_pos + int64(rb))
                    let o1 = min(runs[r].j1, start_pos + int64(re))
                    if (o1 > o0) {
                        let rowbase = runs[r].row0 - runs[r].j0
                        kv_store_row(kcp, kdt, kv_dim, rowbase + o0, 0l, (o1 - o0) * kv_dim, kbp + (o0 - start_pos) * kv_dim)
                        kv_store_row(vcp, vdt, kv_dim, rowbase + o0, 0l, (o1 - o0) * kv_dim, vbp + (o0 - start_pos) * kv_dim)
                    }
                }
            }
        }
    }
}

//! in place over `nrows` rows of `stride` floats, each `head_size` segment on its own: O(rows · stride · log head_size), noise next to the GEMMs
def tq4_basis_rows(var p : float?; nrows, stride, head_size : int64; signs : float const?; inverse : bool) {
    for (sg in range64(nrows * (stride / head_size))) {
        if (inverse) {
            fwht_unsign_row(unsafe(p + sg * head_size), signs, head_size)
        } else {
            fwht_signs_row(unsafe(p + sg * head_size), signs, head_size)
        }
    }
}

def tq4_rotate_batch(var buf : array<float>; nrows, stride, head_size : int64; signs : float const?) {
    tq4_basis_rows(unsafe(addr(buf[0])), nrows, stride, head_size, signs, false)
}

def tq4_unrotate_batch(var buf : array<float>; nrows, stride, head_size : int64; signs : float const?) {
    tq4_basis_rows(unsafe(addr(buf[0])), nrows, stride, head_size, signs, true)
}

//! the K rows at `kp` and V rows at `vp` of `s`'s tq4 cache sides rotated in place into tq4's basis, or under `inverse`
//! taken back out of it; a side that is not tq4 is left alone
def tq4_sides(s : Session; var kp, vp : float?; nrows, kv_dim, head_size : int64; inverse : bool) {
    let ktq4 = s.kv_dtype_k == KVDtype.tq4
    let vtq4 = s.kv_dtype_v == KVDtype.tq4
    return if (!ktq4 && !vtq4)
    let sgp = unsafe(addr<float const?>(s.kv_signs[0]))
    if (ktq4) {
        tq4_basis_rows(kp, nrows, kv_dim, head_size, sgp, inverse)
    }
    if (vtq4) {
        tq4_basis_rows(vp, nrows, kv_dim, head_size, sgp, inverse)
    }
}

//! whether either cache side of `s` is tq4: the rotations below touch the rows only then
def private tq4_any_side(s : Session) : bool => s.kv_dtype_k == KVDtype.tq4 || s.kv_dtype_v == KVDtype.tq4

//! K and V rows a device pass attended in the model's basis, rotated into the basis a tq4 side of `s`'s cache stores
def tq4_rotate_for_store(s : Session; var k, v : array<float>; nrows, kv_dim, head_size : int64) {
    return if (!tq4_any_side(s) || nrows <= 0l)
    tq4_sides(s, unsafe(addr(k[0])), unsafe(addr(v[0])), nrows, kv_dim, head_size, false)
}

//! a window's q, k and v rows moved into tq4's basis at the RoPE seam: q and k under a tq4 K side, v under a tq4 V side;
//! a layer that reads another layer's K/V stores none, so its k and v rows stay
def tq4_rotate_qkv(var q, k, v : array<float>; nrows, qd, kv_dim, head_size : int64; signs : float const?; ktq4, vtq4, kv_shared : bool) {
    if (ktq4) {
        tq4_rotate_batch(q, nrows, qd, head_size, signs)
        if (!kv_shared) {
            tq4_rotate_batch(k, nrows, kv_dim, head_size, signs)
        }
    }
    if (vtq4 && !kv_shared) {
        tq4_rotate_batch(v, nrows, kv_dim, head_size, signs)
    }
}

// Fused activation + gate multiply: hb[p] = act(W1·x[p]) * (W3·x[p]) in place, threaded per position.
// One memory pass, transcendental vectorized via exp4 unless g_act_vec is off (only non-bit-exact
// bit: exp4's ~2 ulp). Self-gates on g_act_par_threshold so small prompts/decode run inline.
def gate_batch(var g : array<float>; u : array<float>; act : FfnAct; hidden, npos : int64) {
    unsafe {
        gate_batch(addr(g[0]), addr < float const? >(u[0]), act, hidden, npos)
    }
}

//! rows `rb .. re` of a gate batch on the calling thread, a row `hidden` wide: `gate_batch`'s row loop, which a dispatch stage
//! calls where it runs; `vec` is the caller's read of the vectorized-activation switch
def gate_rows(var gp : float?; up : float const?; act : FfnAct; vec : bool; hidden : int64; rb, re : int) {
    let is_gelu = act == FfnAct.gelu
    let is_oai = act == FfnAct.swiglu_oai
    unsafe {
        for (p in range(rb, re)) {
            let off = int64(p) * hidden
            if (vec) {
                if (is_gelu) {
                    geglu4(gp + off, up + off, hidden)
                } elif (is_oai) {
                    swiglu_oai4(gp + off, up + off, hidden)
                } else {
                    swiglu4(gp + off, up + off, hidden)
                }
            } else {
                if (is_gelu) {
                    geglu(gp + off, up + off, hidden)
                } elif (is_oai) {
                    swiglu_oai(gp + off, up + off, hidden)
                } else {
                    swiglu(gp + off, up + off, hidden)
                }
            }
        }
    }
}

// pointer-level core — the fused gate+up dispatch acts on the halves of one groupn output buffer
def gate_batch(var gp0 : float?; up0 : float const?; act : FfnAct; hidden, npos : int64) {
    let vec = g_act_vec
    unsafe {
        var gp = gp0
        var up = up0
        maybe_parallel_for(hidden * npos >= g_act_par_threshold, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            gate_rows(gp, up, act, vec, hidden, rb, re)
        }
    }
}

// Add a projection bias (Qwen2): y[yoff + i] += b[boff + i]. yoff is 0 for the single-token forward,
// p*stride for the batched prefill; boff is the per-layer slice into bq/bk/bv.
[hint(unsafe_range_check)]
def add_bias(var y : array<float>; yoff : int64; b : array<float>; boff, n : int64) {
    for (i in range64(n)) {
        y[yoff + i] += b[boff + i]
    }
}

// Q8 matmul: quantize the activation x to Q8 (into the run-state scratch xq/xs, shared across all d
// rows), then run the int8·int8 SDOT kernel against the int8 weights. woff is the weight-element
// offset; scales start at woff/32 (woff is block-aligned for every 2D tensor).
def private mm_at_q8(var y : array<float>; t : Model; woff : int64; x : array<float>; var xq : array<int8>; var xs : array<float>; n, d : int64) {
    quantize_q8_0_into(x, n, xq, xs, 0l, 0l)
    if (t.wscale_f16) {
        matmul_q8q8(y, t.qblob, t.qscales16, woff, xq, xs, n, d)
    } else {
        matmul_q8q8(y, t.qblob, t.qscales, woff, xq, xs, n, d)
    }
}

// Fuse the attention Q/K/V projections into one parallel dispatch when Q8 and the combined matmul
// clears the parallel threshold: small K/V projections ride along on the worker pool, activation
// quantized once. Otherwise fall back to three separate matmuls.
def mm_qkv(var s : Session; t : Model; l : int64) {
    let c = t.config
    let dim = c.dim
    let kv = layer_kv_dim(c, l)
    let qd = layer_qd(c, l)            // query width; == dim except Gemma2/gemma4
    let qoff = t.wq_offs[l]
    let koff = t.wk_offs[l]
    let voff = t.wv_offs[l]
    let fq = fmt_at(t.wq_fmt, l)
    let fk = fmt_at(t.wk_fmt, l)
    let fv = fmt_at(t.wv_fmt, l)
    if (voff < 0l) {
        // no attn_v tensor (gemma4 global layers): V = the pre-norm K projection, fused into the weightless V-norm
        mm_f(s.q, t, fq, qoff, s.xb, s.xq, s.xs, s.xbs, dim, qd)
        mm_f(s.k, t, fk, koff, s.xb, s.xq, s.xs, s.xbs, dim, kv)
        if (c.v_norm) {
            rms_batch(s.v, s.k, t, t.rms_ones_off, layer_head_size(c, l), layer_n_kv_heads(c, l))
        } else {
            copy_floats(s.k, 0l, s.v, 0l, kv)
        }
    } elif (fq != KqFmt.q8 || fk != KqFmt.q8 || fv != KqFmt.q8) {
        // K-quant projections (formats can MIX per layer, e.g. Q4_K_M keeps attn_v at Q6_K)
        if (!fmt_reads_q8k(fq) || !fmt_reads_q8k(fk) || !fmt_reads_q8k(fv)) {
            quantize_q8_0_into(s.xb, dim, s.xq, s.xs, 0l, 0l)
        }
        if (fmt_reads_q8k(fq) || fmt_reads_q8k(fk) || fmt_reads_q8k(fv)) {
            quantize_q8_k_into(s.xb, dim, s.kxq, s.kxs, s.kxbs, 0l, 0l, 0l)   // kq v2: every kq format
        }
        mm_pre_f(s.q, t, fq, qoff, s.xq, s.xs, s.kxq, s.kxs, s.kxbs, dim, qd)
        mm_pre_f(s.k, t, fk, koff, s.xq, s.xs, s.kxq, s.kxs, s.kxbs, dim, kv)
        mm_pre_f(s.v, t, fv, voff, s.xq, s.xs, s.kxq, s.kxs, s.kxbs, dim, kv)
    } elif (t.quant == QuantMode.q8 && lanes_for_work(dim * (qd + 2l * kv), g_gemv_lane_cap) > 1) {
        quantize_q8_0_into(s.xb, dim, s.xq, s.xs, 0l, 0l)
        if (t.wscale_f16) {
            matmul_q8q8_group3(s.q, s.k, s.v, t.qblob, t.qscales16, qoff, koff, voff, s.xq, s.xs, dim, qd, kv, kv)
        } else {
            matmul_q8q8_group3(s.q, s.k, s.v, t.qblob, t.qscales, qoff, koff, voff, s.xq, s.xs, dim, qd, kv, kv)
        }
    } else {
        mm(s.q, t, qoff, s.xb, s.xq, s.xs, dim, qd)
        mm(s.k, t, koff, s.xb, s.xq, s.xs, dim, kv)
        mm(s.v, t, voff, s.xb, s.xq, s.xs, dim, kv)
    }
}

// Q8 matmul against a PRE-quantized activation (xq/xs already hold x's Q8 image) — the MoE core
// quantizes the shared rmsnormed activation once per layer and reuses it across every expert's
// gate/up matmul instead of re-quantizing per call.
def mm_at_q8_pre(var y : array<float>; t : Model; woff : int64; xq : array<int8>; xs : array<float>; n, d : int64) {
    if (t.wscale_f16) {
        matmul_q8q8(y, t.qblob, t.qscales16, woff, xq, xs, n, d)
    } else {
        matmul_q8q8(y, t.qblob, t.qscales, woff, xq, xs, n, d)
    }
}

// Native-MXFP4 GEMV against a PRE-quantized activation: the weight region [d x n] lives in the
// nibble + E8M0 planes (woff is the weight-element offset, like mm_at_q8_pre). Expert stacks only.
def private mm_at_mx4_pre(var y : array<float>; t : Model; woff : int64; xq : array<int8>; xs : array<float>; n, d : int64) {
    matmul_mx4q8(y, t.mxq, t.mxs, woff, xq, xs, n, d)
}

// Region-list GEMVs (the MoE decode dispatch fuse): all k routed experts' same-shape projections
// in ONE fork/join. offs packs (weight, activation) element-offset pairs; region j -> y[j*d..j*d+d).
// The boffs form folds each region's fblob bias into the workers' stores — bit-identical to add_bias.
def mm_at_q8_groupn(var y : array<float>; t : Model; offs : array<int64>; nregions : int64; xq : array<int8>; xs : array<float>; n, d : int64) {
    if (t.wscale_f16) {
        matmul_q8q8_groupn(y, t.qblob, t.qscales16, offs, nregions, xq, xs, n, d)
    } else {
        matmul_q8q8_groupn(y, t.qblob, t.qscales, offs, nregions, xq, xs, n, d)
    }
}

def mm_at_q8_groupn(var y : array<float>; t : Model; offs, boffs : array<int64>; nregions : int64; xq : array<int8>; xs : array<float>; n, d : int64) {
    if (t.wscale_f16) {
        matmul_q8q8_groupn(y, t.qblob, t.qscales16, offs, nregions, xq, xs, t.fblob, boffs, n, d)
    } else {
        matmul_q8q8_groupn(y, t.qblob, t.qscales, offs, nregions, xq, xs, t.fblob, boffs, n, d)
    }
}

def mm_at_mx4_groupn(var y : array<float>; t : Model; offs : array<int64>; nregions : int64; xq : array<int8>; xs : array<float>; n, d : int64) {
    matmul_mx4q8_groupn(y, t.mxq, t.mxs, offs, nregions, xq, xs, n, d)
}

def mm_at_mx4_groupn(var y : array<float>; t : Model; offs, boffs : array<int64>; nregions : int64; xq : array<int8>; xs : array<float>; n, d : int64) {
    matmul_mx4q8_groupn(y, t.mxq, t.mxs, offs, nregions, xq, xs, t.fblob, boffs, n, d)
}

// ===== native per-32 dispatch (Q8_0-form activations) =====

//! `fmt`'s per-32 planes against one Q8_0-form activation a region
//! (the MoE decode dispatch)
def mm_at_b32_groupn(var y : array<float>; t : Model; offs : array<int64>; nregions : int64;
                     xq : array<int8>; xs : array<float>; n, d : int64; fmt : KqFmt) {
    kq_plane_pair(t, fmt) $(q, s) {
        matmul_b32q8_groupn(y, q, s, offs, nregions, xq, xs, n, d, fmt)
    }
}

//! `npos` Q8_0-form activation rows against `fmt`'s plane at `woff`
def mm_b32_pre(var y : array<float>; t : Model; woff : int64; xqb : array<int8>; xsb : array<float>;
               n, d, npos : int64; fmt : KqFmt) {
    let ts_gemm = prof_ticks()
    kq_plane_pair(t, fmt) $(q, s) {
        matmul_b32q8_batch(y, q, s, woff, xqb, xsb, n, d, npos, fmt)
    }
    prof_add("mm_gemm", ts_gemm)
}

//! `fmt`'s per-32 planes against each region's token rows (prefill)
def mm_b_b32_groupn(var y : array<float>; t : Model; offs : array<int64>; nregions : int64;
                    xq : array<int8>; xs : array<float>; n, d : int64; fmt : KqFmt) {
    kq_plane_pair(t, fmt) $(q, s) {
        matmul_b32q8_batch_groupn(y, q, s, offs, nregions, xq, xs, n, d, fmt)
    }
}

// ===== native K-quant dispatch (kquant_native; fmt != q8 tags) =====

// KqFmt -> the kernel-layer format id (matmul_kq*/kq_rows_fn/kq_qsb take the int form). q8 maps
// to 0, a poison id no kq kernel accepts — kq_rows_for calls this for EVERY tag, so it must stay
// total even though q8 branches never read the result.
def private kq_fi(fmt : KqFmt) : int => kq_sb(fmt) ? kq_schema_id(fmt) : 0

// the plane-table slot a kq dispatch reads; a tag off the lattice has none
def private kq_slot(what : string; fmt : KqFmt) : int {
    if (!kq_sb(fmt)) {
        panic("{what}: '{fmt}' has no kq plane pair")
    }
    return int(fmt)
}

def site_scale_key(fmt : KqFmt; woff : int64) : int64 => (int64(fmt) << 52) | woff

[arch(at = "../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
def site_scale(t : Model; fmt : KqFmt; woff : int64) : float => site_scale(t.site_scale, fmt, woff)

//! the same off the table alone - a lane that holds the table by pointer reads it here
def site_scale(tab : table<int64; float>; fmt : KqFmt; woff : int64) : float => empty(tab) ? 1.0 : (tab?[site_scale_key(fmt, woff)] ?? 1.0)

def private apply_site_scale(var y : array<float>; t : Model; fmt : KqFmt; woff, yoff, count : int64) {
    let sc = site_scale(t, fmt, woff)
    if (sc != 1.0) {
        scale_inplace(unsafe(addr(y[yoff])), sc, count)
    }
}

//! one routed expert's element count - a gate / up / down plane of the stack (expert e of a stack at `base` sits at base + e * expert_elems)
def expert_elems(c : Config) : int64 => c.dim * c.n_ff_exp

// K-quant GEMV against a PRE-quantized activation (xq/xs/xbs already filled by the bs quantizer).
// kq_repacked loads run the backend's stamped cores; disk-order loads run the portable kernels.
def mm_at_kq_pre(var y : array<float>; t : Model; fmt : KqFmt; woff : int64; xq : array<int8>; xs : array<float>; xbs : array<int>; n, d : int64; yoff : int64 = 0l) {
    let i = kq_slot("mm_at_kq_pre", fmt)
    if (t.kq_repacked) {
        matmul_kq_active(kq_schema_id(fmt), y, t.kq[i].q, t.kq[i].s, woff, xq, xs, xbs, n, d, yoff)
    } else {
        matmul_kq(kq_schema_id(fmt), y, t.kq[i].q, t.kq[i].s, woff, xq, xs, xbs, n, d, yoff)
    }
    apply_site_scale(y, t, fmt, woff, yoff, d)
}

// K-quant matmul: Q8_K-quantize the activation (quants + per-256 scales + the per-16 sums the
// fold consumes), then the format's plane GEMV. The kq sibling of mm/mm_at_q8.
def private mm_kq(var y : array<float>; t : Model; fmt : KqFmt; woff : int64; x : array<float>; var xq : array<int8>; var xs : array<float>; var xbs : array<int>; n, d : int64) {
    quantize_q8_k_into(x, n, xq, xs, xbs, 0l, 0l, 0l)
    mm_at_kq_pre(y, t, fmt, woff, xq, xs, xbs, n, d)
}

// Batched K-quant matmul: one threaded bs-requant into the Q8_K-form image, then ONE weight-stationary GEMM
// (bit-for-bit npos x the per-position GEMV) - the device's dense GEMM where it takes a repacked site.
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
def mm_b_kq(var s : Session; var y : array<float>; t : Model; fmt : KqFmt; woff : int64; x : array<float>; n, d, npos : int64) {
    requant_rows_q8k_bs(x, n, npos, s.xqb, s.xsb, s.xbsb)
    mm_b_kq_pre(y, t, fmt, woff, s.xqb, s.xsb, s.xbsb, n, d, npos)
}

// Region-list kq GEMV over the model's planes (the MoE expert dispatch's kq twin of
// mm_at_q8_groupn; offs = (weight, activation) element-offset pairs within fmt's plane).
// Repacked loads run the backend's kq_groupn; disk-order loads run the portable region walk.
def mm_at_kq_groupn(var y : array<float>; t : Model; fmt : KqFmt; offs : array<int64>; nregions : int64; xq : array<int8>; xs : array<float>; xbs : array<int>; n, d : int64) {
    let i = kq_slot("mm_at_kq_groupn", fmt)
    if (t.kq_repacked) {
        matmul_kq_groupn_active(kq_schema_id(fmt), y, t.kq[i].q, t.kq[i].s, offs, nregions, xq, xs, xbs, n, d)
    } else {
        matmul_kq_groupn(kq_schema_id(fmt), y, t.kq[i].q, t.kq[i].s, offs, nregions, xq, xs, xbs, n, d)
    }
    if (!empty(t.site_scale)) {
        for (r in range64(nregions)) {
            apply_site_scale(y, t, fmt, offs[r * 2l], r * d, d)
        }
    }
}

// Fused batched region-list kq GEMM (the fused MoE prefill's kq twin of the mx4 batch groupn;
// triple offs). Callers guard with kq_repacked && kernel_backend_has_kq_batch_groupn().
def mm_b_kq_groupn(var y : array<float>; t : Model; fmt : KqFmt; offs : array<int64>; nregions : int64; xq : array<int8>; xs : array<float>; xbs : array<int>; n, d : int64) {
    let i = kq_slot("mm_b_kq_groupn", fmt)
    matmul_kq_batch_groupn(kq_schema_id(fmt), y, t.kq[i].q, t.kq[i].s, offs, nregions, xq, xs, xbs, n, d)
    if (!empty(t.site_scale)) {   // offs is (weight offset, first row, rows) a region
        for (r in range64(nregions)) {
            apply_site_scale(y, t, fmt, offs[r * 3l], offs[r * 3l + 1l] * d, offs[r * 3l + 2l] * d)
        }
    }
}

// Batched kq GEMM off PRE-quantized activation rows (the grouped MoE prefill's kq twin of
// mm_b_q8_pre), on the repacked planes' batch tile or the disk-order planes' portable kernel.
def mm_b_kq_pre(var y : array<float>; t : Model; fmt : KqFmt; woff : int64; xq : array<int8>; xs : array<float>; xbs : array<int>; n, d, ntok : int64) {
    let i = kq_slot("mm_b_kq_pre", fmt)
    let ts_gemm = prof_ticks()
    let sb = woff / kq_elems(fmt)
    unsafe {
        matmul_kq_rows_at(kq_schema_id(fmt), t.kq_repacked, addr(y[0]), addr<uint8 const?>(t.kq[i].q[sb * kq_qsb(fmt)]), addr<uint8 const?>(t.kq[i].s[sb * kq_ssb(fmt)]),
                          addr<int8 const?>(xq[0]), addr<float const?>(xs[0]), addr<int const?>(xbs[0]), n, d, ntok)
    }
    apply_site_scale(y, t, fmt, woff, 0l, ntok * d)
    prof_add("mm_gemm", ts_gemm)
}

//! the quant plane of the weight at `woff`: a superblock format's, or a per-32 format's where the backend has its rows core
def kq_plane_q(t : Model; fmt : KqFmt; woff : int64) : uint8 const? {
    return unsafe(addr<uint8 const?>(t.kq[int(fmt)].q[(woff / KQ_SB_ELEMS) * kq_qsb(fmt)])) if (kq_sb(fmt))
    var p : uint8 const?
    if (kernel_backend_has_b32_rows(fmt)) {
        kq_plane_pair(t, fmt) $(q, _s) {
            p = unsafe(addr<uint8 const?>(q[(woff / KQ_B32_ELEMS) * kq_qsb(fmt)]))
        }
    }
    return p
}

//! its scale plane
def kq_plane_s(t : Model; fmt : KqFmt; woff : int64) : uint8 const? {
    return unsafe(addr<uint8 const?>(t.kq[int(fmt)].s[(woff / KQ_SB_ELEMS) * kq_ssb(fmt)])) if (kq_sb(fmt))
    var p : uint8 const?
    if (kernel_backend_has_b32_rows(fmt)) {
        kq_plane_pair(t, fmt) $(_q, s) {
            p = unsafe(addr<uint8 const?>(s[kq_soff(fmt, woff / KQ_B32_ELEMS)]))
        }
    }
    return p
}

def kq_rows_for(fmt : KqFmt) : MatmulKqRowsFn => kq_sb(fmt) ? kq_rows_fn(kq_fi(fmt)) : b32_rows_fn(fmt)

// Can a GPU tier or a fused chain serve a weight of this format off its superblock planes? q8 always;
// superblock kq only off a repacked load (the backend rows cores read the grp layout).
def kq_servable(t : Model; fmt : KqFmt) : bool => fmt == KqFmt.q8 || (kq_sb(fmt) && t.kq_repacked)

//! can the fused decode chains serve a weight of this format? What `kq_servable` serves, and a per-32 format the backend has a rows core for
[arch(at = "../ARCHITECTURE_RUNTIME.md#chain-activation-forms")]
def chain_servable(t : Model; fmt : KqFmt) : bool => kq_servable(t, fmt) || (!kq_sb(fmt) && kernel_backend_has_b32_rows(fmt))

//! the activation image a chain's rows core reads under one weight format
struct ChainActs {
    xq : int8 const?
    xs : float const?
    xbs : int const?
}

//! a superblock format reads the Q8_K form (`kxq`, its scales, its block sums); a per-32 format the Q8_0 form q8 reads
def chain_acts(fmt : KqFmt; kxq : int8 const?; kxs : float const?; kxbs : int const?; xq : int8 const?; xs : float const?) : ChainActs =>
    kq_sb(fmt) ? ChainActs(xq = kxq, xs = kxs, xbs = kxbs) : ChainActs(xq = xq, xs = xs)

// Do the gate/up stacks read the Q8_K-form scratch? Superblock formats only — q8 AND q51 read
// the Q8_0-form image. The pair shares ONE gathered activation plane, so both stacks must
// agree on the form (mixed sb/non-sb panics).
def moe_pair_kform(f1, f3 : KqFmt) : bool {
    let k1 = kq_sb(f1)
    let k3 = kq_sb(f3)
    if (k1 != k3) {
        panic("dasLLAMA: MoE gate/up expert stacks mix Q8_K-form and Q8_0-form weights - unsupported until per-stack activation planes land")
    }
    return k1
}

//! the grp<mr> interleave a per-32 pair sits in: the active layout the mint laid (`mr > 1` alone), disk order on a Metal blob,
//! which no CPU repack touches
def b32_active_mr(t : Model; fmt : KqFmt) : int64 => t.metal_blob ? 1l : active_b32_layout_mr(fmt)

//! the per-32 token table's grp<mr>, read on the calling thread: the active layout is a module global, which a job lane's
//! context holds at its own value, so a parallel embed reads it once outside the lanes (1 where the table is not per-32)
def embed_b32_mr(t : Model) : int64 => emb_kq(t) && kq_dense_b32(t.emb_fmt) ? b32_active_mr(t, t.emb_fmt) : 1l

//! row `token` of a per-32 token table at interleave `mr`, dequantized into dst off the table's plane pair
def private embed_b32_row(t : Model; fmt : KqFmt; token : int64; var dst : float?; mr : int64) {
    let dim = t.config.dim
    let vocab = t.config.vocab_size
    var row <- unsafe(temp_array(dst, dim, type<float>))
    let blk0 = emb_kq_plane_off(t) / KQ_B32_ELEMS
    kq_plane_pair(t, fmt) $(q, s) {
        kq_plane_row_f32(fmt, q, s, dim, vocab, mr, token, row, 0l, blk0)
    }
}

//! Format router: q8-tagged weights take the classic mm; kq tags take the plane GEMV; a per-32 plane
//! quantizes x to Q8_0 and takes its own format's kernel.
[arch(at="../ARCHITECTURE_CPU_KERNELS.md#q8-activation-forms")]
def mm_f(var y : array<float>; t : Model; fmt : KqFmt; woff : int64; x : array<float>; var xq : array<int8>; var xs : array<float>; var xbs : array<int>; n, d : int64) {
    if (fmt == KqFmt.q8) {
        mm(y, t, woff, x, xq, xs, n, d)
    } elif (kq_dense_b32(fmt)) {
        quantize_q8_0_into(x, n, xq, xs, 0l, 0l)
        mm_b32_pre(y, t, woff, xq, xs, n, d, 1l, fmt)
    } else {
        mm_kq(y, t, fmt, woff, x, xq, xs, xbs, n, d)
    }
}

//! q8 and per-32 planes read the Q8_0-form scratch (xq/xs), kq planes the Q8_K form (kxq/kxs/kxbs); the caller
//! fills each form a plane it dispatches reads (`fmt_reads_q8k`)
def mm_pre_f(var y : array<float>; t : Model; fmt : KqFmt; woff : int64; xq : array<int8>; xs : array<float>; kxq : array<int8>; kxs : array<float>; kxbs : array<int>; n, d : int64) {
    if (fmt == KqFmt.q8) {
        mm_at_q8_pre(y, t, woff, xq, xs, n, d)
    } elif (kq_dense_b32(fmt)) {
        mm_b32_pre(y, t, woff, xq, xs, n, d, 1l, fmt)
    } else {
        mm_at_kq_pre(y, t, fmt, woff, kxq, kxs, kxbs, n, d)
    }
}

//! the plane reads the Q8_K-form activation (a superblock format), else the Q8_0 form (q8 and the per-32 formats)
def fmt_reads_q8k(fmt : KqFmt) : bool => kq_sb(fmt)

// Batched format router: q8 weights ride the batch tile; kq weights take the native kq tile
// (repacked loads) or the portable disk-order batch kernel (see mm_b_kq); a per-32 plane its own batch kernel, or the tier's
// batch tile where the dense rail holds it.
def mm_b_f(var s : Session; var y : array<float>; t : Model; fmt : KqFmt; woff : int64; x : array<float>; n, d, npos : int64) {
    if (fmt == KqFmt.q8) {
        mm_b(y, t, woff, x, s.xqb, s.xsb, n, d, npos)
    } elif (kq_dense_b32(fmt)) {
        requant_rows_q8(x, n, npos, s.xqb, s.xsb)
        mm_b32_pre(y, t, woff, s.xqb, s.xsb, n, d, npos, fmt)
    } else {
        mm_b_kq(s, y, t, fmt, woff, x, n, d, npos)
    }
}

// mx4 expert stacks key off t.experts_mx4 - a stack property, never a per-tensor tag.

//! Region-list GEMV router (the MoE decode dispatch, every routed expert in one fork/join); `biased`
//! folds each region's fblob bias at `boffs` into the store where the kernel carries a bias form
//! (q8, mx4) - a kq or q51 stack is never biased, the load guards that.
def mm_at_f_groupn(var y : array<float>; t : Model; fmt : KqFmt; offs, boffs : array<int64>; biased : bool; nregions : int64;
                   xq : array<int8>; xs : array<float>; kxq : array<int8>; kxs : array<float>; kxbs : array<int>; n, d : int64) {
    if (kq_sb(fmt)) {
        mm_at_kq_groupn(y, t, fmt, offs, nregions, kxq, kxs, kxbs, n, d)
    } elif (kq_dense_b32(fmt)) {
        mm_at_b32_groupn(y, t, offs, nregions, xq, xs, n, d, fmt)
    } elif (t.experts_mx4) {
        if (biased) {
            mm_at_mx4_groupn(y, t, offs, boffs, nregions, xq, xs, n, d)
        } else {
            mm_at_mx4_groupn(y, t, offs, nregions, xq, xs, n, d)
        }
    } elif (biased) {
        mm_at_q8_groupn(y, t, offs, boffs, nregions, xq, xs, n, d)
    } else {
        mm_at_q8_groupn(y, t, offs, nregions, xq, xs, n, d)
    }
}

//! Batched region-list GEMM router (the grouped MoE prefill's fused chain) over one gathered
//! activation image in the layer's form (xbs rides only under a kq stack); an mx4 stack folds
//! its bias like the GEMV router; a q8 stack has no batched region-list kernel.
def mm_b_f_groupn(var y : array<float>; t : Model; fmt : KqFmt; offs, boffs : array<int64>; biased : bool; nregions : int64;
                  xq : array<int8>; xs : array<float>; xbs : array<int>; n, d : int64) {
    if (kq_sb(fmt)) {
        mm_b_kq_groupn(y, t, fmt, offs, nregions, xq, xs, xbs, n, d)
    } elif (kq_dense_b32(fmt)) {
        mm_b_b32_groupn(y, t, offs, nregions, xq, xs, n, d, fmt)
    } elif (t.experts_mx4) {
        if (biased) {
            matmul_mx4q8_batch_groupn(y, t.mxq, t.mxs, offs, nregions, xq, xs, t.fblob, boffs, n, d)
        } else {
            matmul_mx4q8_batch_groupn(y, t.mxq, t.mxs, offs, nregions, xq, xs, n, d)
        }
    } else {
        panic("mm_b_f_groupn: a q8 expert stack has no batched region-list GEMM")
    }
}

//! Batched pre-quantized GEMM router (one expert bucket of the grouped MoE prefill) over one
//! gathered image in the layer's form; an mx4 stack needs the native batch kernel - without it
//! the caller expands the region to Q8 first.
def mm_b_f_pre(var y : array<float>; t : Model; fmt : KqFmt; woff : int64; xq : array<int8>; xs : array<float>; xbs : array<int>; n, d, npos : int64) {
    if (kq_sb(fmt)) {
        mm_b_kq_pre(y, t, fmt, woff, xq, xs, xbs, n, d, npos)
    } elif (kq_dense_b32(fmt)) {
        mm_b32_pre(y, t, woff, xq, xs, n, d, npos, fmt)
    } elif (t.experts_mx4) {
        if (!g_active_mx4_native_batch) {
            panic("mm_b_f_pre: the active backend has no native mx4 batch kernel - expand the region to Q8 at the site")
        }
        mm_b_mx4_pre(y, t, woff, xq, xs, n, d, npos)
    } else {
        mm_b_q8_pre(y, t, woff, xq, xs, n, d, npos)
    }
}

// Route a big-weight matmul through the Q8 or fp32 kernel depending on the model's quant mode.
// xq/xs are the run-state activation-quant scratch (used only by the Q8 path).
def mm(var y : array<float>; t : Model; woff : int64; x : array<float>; var xq : array<int8>; var xs : array<float>; n, d : int64) {
    if (t.quant == QuantMode.q8) {
        mm_at_q8(y, t, woff, x, xq, xs, n, d)
    } else {
        mm_at(y, t, woff, x, n, d)
    }
}

// Quantize the npos rows of a batched activation to Q8 (row p at x[p*n..] -> xqb[p*n..]) —
// independent per position, so thread it (was the largest serial bucket once attention + GEMM
// threaded). Same per-row quants as the single-row quantize_q8_0_into.
def requant_rows_q8(x : array<float>; n, npos : int64; var xqb : array<int8>; var xsb : array<float>) {
    let ts_rq = prof_ticks()
    requant_rows_q8(x, n, npos, xqb, xsb, n * npos >= g_requant_par_threshold)
    prof_add("mm_requant", ts_rq)
}

//! Per-site Q8_0 requant of a token-major image, growing the caller's scratch pair to the image
//! first — the sizing every tower repeats around ``requant_rows_q8``.
def requant_rows_q8_sized(x : array<float>; n, npos : int64; @scratch var xq : array<int8>;
                          @scratch var xs : array<float>) {
    let need = npos * n
    ensure_length(xq, need)
    ensure_length(xs, need / 32l)
    requant_rows_q8(x, n, npos, xq, xs)
}


//! The requant a stack's format reads: a kq stack the Q8_K form with its per-16 sums, q51 and q8
//! the Q8_0 form (xbsb untouched).
def requant_rows_f(fmt : KqFmt; x : array<float>; n, npos : int64; var xqb : array<int8>; var xsb : array<float>; var xbsb : array<int>) {
    if (kq_sb(fmt)) {
        requant_rows_q8k_bs(x, n, npos, xqb, xsb, xbsb)
    } else {
        requant_rows_q8(x, n, npos, xqb, xsb)
    }
}

// Q8_K-form batch requant (kq v2): per-256 scales + per-16 sums of the per-256-scaled
// quants. k4-weight batch matmuls and MoE gathers consume these rows.
def requant_rows_q8k_bs(x : array<float>; n, npos : int64; var xqb : array<int8>; var xsb : array<float>; var xbsb : array<int>) {
    let ts_rq = prof_ticks()
    requant_rows_q8k_bs(x, n, npos, xqb, xsb, xbsb, n * npos >= g_requant_par_threshold)
    prof_add("mm_requant", ts_rq)
}

// Batched native-MXFP4 GEMM against a PRE-quantized activation image (the batch analog of
// mm_at_mx4_pre): grouped MoE prefill dispatches here — no Q8 expansion — when the active backend
// carries a native mx4 batch kernel (g_active_mx4_native_batch).
def mm_b_mx4_pre(var y : array<float>; t : Model; woff : int64; xqb : array<int8>; xsb : array<float>; n, d, npos : int64) {
    let ts_gemm = prof_ticks()
    matmul_mx4q8_batch(y, t.mxq, t.mxs, woff, xqb, xsb, n, d, npos)
    prof_add("mm_gemm", ts_gemm)
}

// Batched Q8 GEMM against a PRE-quantized activation image (the batch analog of mm_at_q8_pre) —
// the grouped MoE prefill runs many GEMMs off one requant (the whole-batch image or a gathered
// expert bucket).
def mm_b_q8_pre(var y : array<float>; t : Model; woff : int64; xqb : array<int8>; xsb : array<float>; n, d, npos : int64) {
    let ts_gemm = prof_ticks()
    if (t.wscale_f16) {
        matmul_q8q8_batch(y, t.qblob, t.qscales16, woff, xqb, xsb, n, d, npos)
    } else {
        matmul_q8q8_batch(y, t.qblob, t.qscales, woff, xqb, xsb, n, d, npos)
    }
    prof_add("mm_gemm", ts_gemm)
}

// Batched big-weight matmul for prefill: Y [npos x d] from X [npos x n], via the slice-1 GEMM
// kernels. Q8 quantizes each of the npos activation columns into the batched xqb/xsb scratch first;
// fp32 goes straight through.
def mm_b(var y : array<float>; t : Model; woff : int64; x : array<float>; var xqb : array<int8>; var xsb : array<float>; n, d, npos : int64) {
    if (t.quant == QuantMode.q8) {
        requant_rows_q8(x, n, npos, xqb, xsb)
        mm_b_q8_pre(y, t, woff, xqb, xsb, n, d, npos)
    } else {
        matmul_batch(y, t.wblob, woff, x, n, d, npos)
    }
}

//! Per-layer attention pattern: with SWA on, an explicit per-layer mask (gemma4's GGUF bool array)
//! wins; otherwise every swa_pattern-th layer (l % p == p-1) is global and the rest slide — Gemma2
//! alternates (p=2, even layers slide), Gemma3 runs 5 local : 1 global (p=6).
def layer_is_sliding(c : Config; l : int64) : bool => (c.sliding_window > 0l && l < c.n_layers
    && (c.swa_mask != 0ul ? ((c.swa_mask >> uint64(l)) & 1ul) != 0ul : l % c.swa_pattern != c.swa_pattern - 1l))

var private g_gpu_kv_ring_pin = -1   //! a caller's pin over DASLLAMA_GPU_KV_RING for the models loaded next: -1 the environment's, 0 flat, 1 ringed

//! Pin the sliding layers' K/V mirror rings on the models this process arms next: 1 rings them, 0 keeps every position's row,
//! -1 lets DASLLAMA_GPU_KV_RING decide
def set_gpu_kv_ring(pin : int) {
    g_gpu_kv_ring_pin = pin
}

//! The pin `set_gpu_kv_ring` set: what a caller that pins it puts back
def gpu_kv_ring_pin : int => g_gpu_kv_ring_pin

//! `body` under the sliding layers' ring pin `ring` (`set_gpu_kv_ring`), the pin put back as it was found - `body` may move the pin
//! itself
def with_gpu_kv_ring(ring : int; body : block<void>) {
    let pin = g_gpu_kv_ring_pin
    set_gpu_kv_ring(ring)
    invoke(body)
    set_gpu_kv_ring(pin)
}

//! Whether the next armed mirror rings its sliding layers
def gpu_kv_ring_on : bool => pin_over_env(g_gpu_kv_ring_pin, g_env_gpu.gpu_kv_ring)

//! the K/V mirror rows layer `l` keeps at a context of `ctx` positions when one command writes at most `slack` rows: a sliding layer's
//! window and the slack, rounded up to the attention tiles' 64-row step, as a ring (`kv_ring_row`); 0 = a row a position (a global
//! layer, a ring that would reach the context, the lever off). A shared-KV layer asks its donor's.
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def kv_ring_rows(c : Config; l, ctx, slack : int64) : int64 {
    return 0l if (!gpu_kv_ring_on() || !layer_is_sliding(c, l))
    let rows = round_up(c.sliding_window + slack, 64l)
    return rows < ctx ? rows : 0l
}

//! The announce of a sliding-window model's K/V mirror on GPU home `home`: `ringed` the rings' line, else - the pin or the knob
//! turned them off - the flat slab's; a home that never rings passes its own reason as `flat_why`; a model with no sliding layer says nothing
def kv_ring_announce(c : Config; home, ringed : string; flat_why : string = "") {
    var sliding = false
    for (l in range64(c.n_layers)) {
        sliding ||= layer_is_sliding(c, l)
    }
    return if (!sliding)
    if (!empty(flat_why)) {
        to_log(LOG_INFO, "dasLLAMA: {home} - the sliding layers' K/V rows keep every position's row, no ring: {flat_why}\n")
    } elif (gpu_kv_ring_on()) {
        to_log(LOG_INFO, "dasLLAMA: {home} - the sliding layers' K/V rows ride rings of {ringed} (set_gpu_kv_ring, DASLLAMA_GPU_KV_RING=0 keeps every row)\n")
    } else {
        to_log(LOG_WARNING, "dasLLAMA: {home} - the sliding layers' K/V rows keep every position's row, no ring, as asked (set_gpu_kv_ring, DASLLAMA_GPU_KV_RING=0)\n")
    }
}

// ===== Per-layer attention geometry (gemma4: sliding vs global layer classes differ) =====
// head_size/n_kv_heads/kv_dim in Config describe the GLOBAL class; the *_swa fields (0 = same)
// override for sliding layers. Everything downstream sizes scratch to the class maxima.

//! Does this model carry per-layer embeddings (gemma-4 E-series)?
def has_ple(c : Config) : bool => c.n_embd_per_layer > 0l

//! Layer `l` runs the Gated-DeltaNet recurrent block instead of attention (qwen35 hybrid).
// the l < n_layers guard is load-bearing: the MTP/NextN block sits at index n_layers, which on
// a 64-trunk-layer model (27B) means a shift by 64 — x86 wraps that to bit 0 (a recurrent layer)
def layer_is_recurrent(c : Config; l : int64) : bool => l < c.n_layers && ((c.recr_mask >> uint64(l)) & 1ul) != 0ul

[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def layer_is_qsa(c : Config; l : int64) : bool => c.indexer_ratio > 0l && l < c.n_layers + c.n_layer_nextn && !layer_is_recurrent(c, l)

//! `t`'s `a` rows - a recurrent head's decay passes 1 where its `a` is positive - sit on the host for every layer
def dn_a_rows_held(t : Model) : bool
    => t.dn_a_off >= 0l && t.dn_a_off + t.config.n_layers * t.config.ssm_dt_rank <= long_length(t.fblob)

//! the first recurrent head of `t` whose decay passes 1, by layer and head; `l` -1 where none does, or the `a` rows are not held
def dn_growing_head(t : Model) : tuple<l : int64; h : int64> {
    let c = t.config
    return (l = -1l, h = -1l) if (!dn_a_rows_held(t))
    for (l in range64(c.n_layers)) {
        continue if (!layer_is_recurrent(c, l))
        for (h in range64(c.ssm_dt_rank)) {
            return (l = l, h = h) if (t.fblob[t.dn_a_off + l * c.ssm_dt_rank + h] > 0.0)
        }
    }
    return (l = -1l, h = -1l)
}

//! the text of an `f16` asked by name over a model with a recurrent head whose decay passes 1; "" where no head's does
def dn_growing_head_decline(t : Model) : string {
    let grows = dn_growing_head(t)
    return grows.l < 0l ? "" : "the recurrent state is asked as half floats (recurrent_state f16) and layer {grows.l}'s head {grows.h} decays past 1 (a positive `a`): its state outgrows a half float's range - this model serves at f32"
}

//! Why a load of the hybrid model `t` keeps its recurrent state as floats on the home `home`, whose kernels serve halves:
//! `f32` asked by name, a head whose decay grows the state past a half's range, or - under `auto` - `a` rows the host does
//! not hold, so no head can be ruled out. "" where the load keeps halves, and on a model with no recurrent layer
def dn_state_f32_why(t : Model; home : string) : string {
    let asked = recurrent_state_asked()
    return "" if (t.config.recr_mask == 0ul)
    if (asked == RECURRENT_STATE_F32) return "the recurrent state stays f32 on the device: `f32` is asked (set_recurrent_state, the server's recurrent_state), where `auto` and `f16` keep half floats on the {home} home"
    let grows = dn_growing_head(t)
    if (grows.l >= 0l) return "the recurrent state stays f32 on the device (recurrent_state {recurrent_state_named()}): layer {grows.l}'s head {grows.h} decays past 1 (a positive `a`), its state outgrows a half float's range"
    if (asked == RECURRENT_STATE_AUTO && !dn_a_rows_held(t)) return "the recurrent state stays f32 on the device (recurrent_state auto): the model's `a` rows are not on the host, so no head's decay past 1 can be ruled out"
    return ""
}

//! Whether a load of `t` keeps its recurrent state as halves on a home whose recurrent kernels serve them (`served`): a
//! hybrid model with no reason to keep floats (`dn_state_f32_why`)
[arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#dn-discrete-kernels")]
def dn_state_f16_for(t : Model; served : bool) : bool => served && t.config.recr_mask != 0ul && empty(dn_state_f32_why(t, ""))

//! `dn_state_f32_why`'s line in the load's log, opened by `who`
[cold_path]
def dn_state_f32_say(t : Model; who, home : string) {
    let why = dn_state_f32_why(t, home)
    if (!empty(why)) {
        to_log(LOG_INFO, "{who} - {why}\n")
    }
}

//! the slot of indexer layer `l`: the indexer layers below it
def qsa_layer_slot(c : Config; l : int64) : int64 {
    var n = 0l
    for (i in range64(l)) {
        n += layer_is_qsa(c, i) ? 1l : 0l
    }
    return n
}

//! the trunk's indexer slots: its indexer layers
def qsa_trunk_slots(c : Config) : int64 => qsa_layer_slot(c, c.n_layers)

//! a model's indexer slots: the trunk's, then the draft head's
def qsa_slot_count(c : Config) : int64 => qsa_layer_slot(c, c.n_layers + c.n_layer_nextn)

//! one position's raw indexer keys as the halves a device plane or a pool page holds: a key a slot
def qsa_row_bytes(c : Config) : int64 => qsa_slot_count(c) * c.indexer_head_size * 2l

[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def qsa_dense_rows(c : Config) : int64 => c.indexer_top_k + c.indexer_ratio - 1l

[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def qsa_session_alloc(c : Config; var s : Session) {
    return if (c.indexer_ratio == 0l)
    let hs = c.indexer_head_size
    let rot = c.rope_dim > 0l ? c.rope_dim : c.head_size
    if (rot > hs) {
        panic("dasLLAMA: the indexer's keys are {hs} wide, the model rotates {rot} - the rotation does not fit an indexer key")
    }
    let slots = qsa_slot_count(c)
    s.qsa_slot <- [for (l in range64(c.n_layers + c.n_layer_nextn)); layer_is_qsa(c, l) ? qsa_layer_slot(c, l) : -1l]
    s.qsa_trunk = qsa_trunk_slots(c)
    let picked = c.indexer_top_k + c.indexer_ratio
    s.qsa_seq = c.seq_len
    s.qsa_blocks = c.seq_len / c.indexer_ratio + 1l
    s.qsa_rows |> reserve_resize(slots)
    s.qsa_raw |> reserve_resize(slots * s.qsa_seq * hs)
    s.qsa_pool |> reserve_resize(slots * s.qsa_blocks * hs)
    s.qsa_half_row |> reserve_resize(hs)
    s.qsa_k |> reserve_resize(hs)
    s.qsa_q |> reserve_resize(c.indexer_n_head * hs)
    s.qsa_score |> reserve_resize(s.qsa_blocks)
    s.qsa_select_scores |> reserve_resize(s.qsa_blocks)
    s.qsa_cells |> reserve_resize(picked)
    s.qsa_kf |> reserve_resize(picked * max_head_size(c))
    s.qsa_vf |> reserve_resize(picked * max_head_size(c))
    s.qsa_att |> reserve_resize(c.n_heads * picked)
}

//! the trunk's recurrent (deltanet) layers
def recurrent_layer_count(c : Config) : int64 {
    var n = 0l
    for (l in range64(c.n_layers)) {
        n += layer_is_recurrent(c, l) ? 1l : 0l
    }
    return n
}

//! deltanet q/k projection width (n_group heads of d_state each).
def dn_key_dim(c : Config) : int64 => c.ssm_n_group * c.ssm_d_state

//! deltanet fused-projection / conv channel count: [q (key_dim) ; k (key_dim) ; v (d_inner)].
def dn_conv_dim(c : Config) : int64 => 2l * dn_key_dim(c) + c.ssm_d_inner

//! one recurrent layer's conv history floats (`cd` = `dn_conv_dim(c)`) and S state floats
def dn_layer_conv_floats(c : Config; cd : int64) : int64 => (c.ssm_d_conv - 1l) * cd
def dn_layer_state_floats(c : Config) : int64 => c.ssm_dt_rank * c.ssm_d_state * c.ssm_d_state

//! the last recurrent layer, -1 on a model with none
def dn_last_recurrent_layer(c : Config) : int64 {
    var last = -1l
    for (l in range64(c.n_layers)) {
        if (layer_is_recurrent(c, l)) {
            last = l
        }
    }
    return last
}

//! the floats a session's recurrent state holds over every recurrent layer; 0 on a model with none
def dn_state_floats(c : Config) : int64 => recurrent_layer_count(c) * (dn_layer_conv_floats(c, dn_conv_dim(c)) + dn_layer_state_floats(c))

//! the hyper-connection residual's width: hc_count streams of dim (0 on every other arch)
def hc_dim(c : Config) : int64 => c.hyper_conn ? c.hc_count * c.dim : 0l

//! the n-gram PLE side input is on: one layer's block is preceded by the hashed rows
def has_ple_ngram(c : Config) : bool => c.ple_layer >= 0l

//! the token id an embedding-fed row stands as in a side input: an n-gram model's image token, its EOS where the file names
//! none, and the padding token 0 on every other model
def ple_embd_token(c : Config) : int64
    => !has_ple_ngram(c) ? 0l : (c.ple_image_token != 0l ? c.ple_image_token : c.ple_eos_token)

//! a session of `c` keeps nothing past the rows it holds - no recurrent state, NextN head row or n-gram ring - so a forward from
//! position 0 rewrites everything the next one reads: the embed pool reuses such sessions, the scratch window shares one region
def session_keeps_rows_only(c : Config) : bool => c.recr_mask == 0ul && c.n_layer_nextn == 0l && !has_ple_ngram(c)

//! a model's planes as one number: the mapped image's base, else the first plane array's - what tells two loaded models apart
def model_planes_key(t : Model) : uint64 {
    return intptr(t.image_map) if (t.image_map != null)
    return intptr(unsafe(addr(t.fblob[0]))) if (!empty(t.fblob))
    return intptr(unsafe(addr(t.qblob[0]))) if (!empty(t.qblob))
    return 0ul
}

//! rows the n-gram gather lands per token: heads_per_ngram per n-gram order from bigram up
def ple_n_heads(c : Config) : int64 => (c.ple_ngram_size - 1l) * c.ple_heads_per_ngram

//! the gathered side input's width - the key/value projections' K
def ple_in_dim(c : Config) : int64 => ple_n_heads(c) * c.ple_head_dim

//! rows of the PLE conv's history ring: the deepest tap (taps - 1) x dilation back, plus the current row
def ple_hist_rows(c : Config) : int64 => (c.ple_conv_kernel - 1l) * c.ple_ngram_size + 1l

// Chunk length (CS) for the blocked (chunked) gated-deltanet prefill.
let DN_CHUNK = 64l

// Per-v-head workspace floats for the chunked deltanet prefill: eight CS x d_state panels
// (q / kT / k_beta / v_beta / w / v_new / o / kgT), two CS x CS triangles (T, KQ), and three
// per-chunk scalar rows (g cumsum, e^{gcum}, e^{g_last - gcum}).
def dn_cws_head_size(c : Config) : int64 => (8l * DN_CHUNK * c.ssm_d_state
    + 2l * DN_CHUNK * DN_CHUNK + 3l * DN_CHUNK)

//! a session whose recurrent state lives on the card alone: a device-home session of a discrete home
def dn_hostless(s : Session) : bool => !empty(s.dn_keys)

//! the floats of the session's recurrent state: its host array's, or what its slots on the card hold
def dn_state_len(s : Session) : int64 => dn_hostless(s) ? s.dn_card_state_len : long_length(s.dn_state)

//! the floats of the session's conv history: its host array's, or what its slots on the card hold
def dn_conv_len(s : Session) : int64 => dn_hostless(s) ? s.dn_card_conv_len : long_length(s.dn_conv_state)

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def dn_reset(var s : Session) {
    for (i in range64(long_length(s.dn_conv_state))) {
        s.dn_conv_state[i] = 0.0
    }
    for (i in range64(long_length(s.dn_state))) {
        s.dn_state[i] = 0.0
    }
    s.dn_from_zero = dn_hostless(s)
    moe_gpu_dn_release(s.dn_owner.state_lo, s.dn_owner.state_hi)
}

// Sync one layer's device-resident deltanet state down before a CPU read (no-op when clean).
def dn_flush_layer(var s : Session; l : int64) {
    if (l < long_length(s.dn_state_prefix) && s.dn_state_prefix[l] >= 0l) {
        unsafe {
            moe_gpu_dn_flush(l, addr(s.dn_state[s.dn_state_prefix[l]]),
                addr(s.dn_conv_state[s.dn_conv_prefix[l]]))
        }
    }
}

def dn_flush_all(var s : Session) {
    for (l in range64(long_length(s.dn_state_prefix))) {
        dn_flush_layer(s, l)
    }
}

//! Layer `l`'s dense FFN width. Uniform config.hidden_dim unless the model varies it per layer
//! (gemma-4 E2B: 6144 for layers 0-14, 12288 for 15-34).
def layer_hidden(t : Model; l : int64) : int64 => (empty(t.ffn_w) ? t.config.hidden_dim : t.ffn_w[l])

//! Layer `l`'s KV source: own-KV layers map to themselves; a
//! shared layer (l >= n_layer_kv_from_start) reuses the last own-KV layer of its class — sliding
//! reads kv_from_start-2, global reads kv_from_start-1 (those two straddle the boundary by pattern).
def layer_kv_source(c : Config; l : int64) : int64 {
    if (l >= c.n_layers) {   // the MTP/NextN draft block never shares KV (no arch combines kv_from_start with nextn today — fail safe if one ever does)
        return l
    }
    let kvfs = c.n_layer_kv_from_start
    if (kvfs <= 0l || l < kvfs) {
        return l
    }
    return kvfs - (layer_is_sliding(c, l) ? 2l : 1l)
}

//! Layer `l`'s attention head size.
def layer_head_size(c : Config; l : int64) : int64 => (layer_is_sliding(c, l) && c.head_size_swa > 0l
    ? c.head_size_swa : c.head_size)

//! Layer `l`'s KV-head count. Recurrent (deltanet) layers have NO KV — their 0 makes every
//! KV-cache prefix walk (session slabs, pool blobs, q8 validation) allocate zero bytes for them.
def layer_n_kv_heads(c : Config; l : int64) : int64 => (layer_is_recurrent(c, l) ? 0l
    : (layer_is_sliding(c, l) && c.n_kv_heads_swa > 0l ? c.n_kv_heads_swa : c.n_kv_heads))

//! Layer `l`'s KV width (kv heads × head size).
def layer_kv_dim(c : Config; l : int64) : int64 => layer_n_kv_heads(c, l) * layer_head_size(c, l)

//! Layer `l`'s query / attention-output width (n_heads × head size).
def layer_qd(c : Config; l : int64) : int64 => c.n_heads * layer_head_size(c, l)

//! The larger head size across the two layer classes (scratch sizing).
def max_head_size(c : Config) : int64 => max(c.head_size, c.head_size_swa)

//! The larger query width across the two layer classes (scratch sizing).
def max_qd(c : Config) : int64 => c.n_heads * max_head_size(c)

//! The widest FFN intermediate — dense hidden, per-expert, or shared-expert (scratch sizing).
def max_ffn_width(c : Config) : int64 => max(c.hidden_dim, max(c.n_ff_exp, c.n_ff_shexp))

//! The larger KV width across the two layer classes (scratch sizing).
def max_kv_dim(c : Config) : int64 => (max(c.n_kv_heads * c.head_size,
    (c.n_kv_heads_swa > 0l ? c.n_kv_heads_swa : c.n_kv_heads) * (c.head_size_swa > 0l ? c.head_size_swa : c.head_size)))

//! Layer `l`'s base offset into the KV cache. Reads seq_len LIVE (tests cap it after load), so this
//! is a function of Config, never baked into the Model at load. The definitional walking form; the
//! hot paths use the O(1) Model overload below (same value via the load-time prefix array).
def kv_cache_off(c : Config; l : int64) : int64 {
    var row = 0l
    for (i in range64(l)) {
        row += layer_kv_dim(c, i)
    }
    return row * c.seq_len
}

//! O(1) kv_cache_off: the per-layer KV-ROW prefix is filled by layout_offsets at load
//! (seq_len-independent), multiplied by the LIVE seq_len here so post-load seq_len caps keep working.
def kv_cache_off(t : Model; l : int64) : int64 => t.kv_row_prefix[l] * t.config.seq_len

//! True when sliding layers rope differently than global layers — different θ/position scale
//! (Gemma3) or head size (gemma4: 256 vs 512). False for uniform-rope SWA models (Gemma2), since
//! the loader resolves swa fields to global values when the arch doesn't set them.
def has_dual_rope(c : Config) : bool => (c.sliding_window > 0l
    && (c.rope_freq_base_swa != c.rope_freq_base || c.rope_freq_scale_swa != c.rope_freq_scale
        || (c.head_size_swa > 0l && c.head_size_swa != c.head_size)))

// Q8_0 row dequant from disk-order rows: dst[i] = q[i] * scale[i/32] — the same
// arithmetic gguf_read_tensor_f32 used to fill fblob, so the values are bit-identical to the
// fp32 table this replaces.
def dequant_q8_row(t : Model; off, n : int64; var dst : float?) {
    if (t.metal_blob) {
        dequant_q8_blocks(unsafe(addr<uint8 const?>(t.mblob[(off / Q8_BLOCK_ELEMS) * Q8_BLOCK_BYTES])), n / Q8_BLOCK_ELEMS, dst)
        return
    }
    // Fail closed loudly (a bare bounds trip burned two sessions); guards the qblob path — metal returned above.
    if (off < 0l || off + n > long_length(t.qblob)) {
        panic("dequant_q8_row OOB: off={off} n={n} qblob={long_length(t.qblob)} ple_emb_off={t.ple_emb_off} emb_q8_off={t.emb_q8_off} quant={t.quant}")
    }
    unsafe {
        let qp = addr(t.qblob[off])
        if (t.wscale_f16) {
            let sp = addr(t.qscales16[off / 32l])
            for (b in range64(n / 32l)) {
                let sc = f16_to_f32(uint(sp[b]))
                let base = b * 32l
                for (k in range64(32l)) {
                    dst[base + k] = float(qp[base + k]) * sc
                }
            }
        } else {
            let sp = addr(t.qscales[off / 32l])
            for (b in range64(n / 32l)) {
                let sc = sp[b]
                let base = b * 32l
                for (k in range64(32l)) {
                    dst[base + k] = float(qp[base + k]) * sc
                }
            }
        }
    }
}

//! the interleave a tied q8 table's rows are read through (`embed_q8_row`), read on the calling thread: a job lane's
//! context carries no backend selection
def embed_q8_layout(t : Model) : Q8RepackLayout => active_q8_repack_layout(t.cls_q8 && !t.metal_blob && t.mx4_repacked)

//! token `token`'s row of a q8 token table: the rows at emb_q8_off, or - a tied table on a repacked CPU home, whose
//! emb_q8_off is wcls_off - row `token` of the classifier's grp<mr> plane at the interleave `lay`, the one copy the
//! classifier matmul reads
def private embed_q8_row(t : Model; token : int64; var dst : float?; lay : Q8RepackLayout) {
    let dim = t.config.dim
    if (!t.cls_q8 || t.metal_blob || !t.mx4_repacked) {
        dequant_q8_row(t, t.emb_q8_off + token * dim, dim, dst)
        return
    }
    let off = t.wcls_off
    let vocab = t.config.vocab_size
    if (token < 0l || token >= vocab || off < 0l || off + vocab * dim > long_length(t.qblob)) {
        panic("embed_q8_row OOB: token={token} vocab={vocab} wcls_off={off} qblob={long_length(t.qblob)}")
    }
    unsafe {
        let q = addr<int8 const?>(t.qblob[off])
        if (t.wscale_f16) {
            q8_plane_row_f32(q, addr<uint16 const?>(t.qscales16[off / Q8_BLOCK_ELEMS]), dim, vocab, lay, token, dst)
        } else {
            q8_plane_row_f32(q, addr<float const?>(t.qscales[off / Q8_BLOCK_ELEMS]), dim, vocab, lay, token, dst)
        }
    }
}

// Copy token `token`'s embedding row into dst — from fp32 fblob, or (emb_q8) dequanted from the
// q8 table (`embed_q8_row`), or (emb_kq) from the table's K-quant plane at emb_kq_plane_off; a
// trimmed model's table is `embq` / `embs` in its home's device layout. Rows are whole superblocks.
def embed_row(t : Model; token : int64; var dst : float?) {
    embed_row(t, token, dst, embed_b32_mr(t), embed_q8_layout(t))
}

//! `embed_row` with a per-32 table's interleave `b32mr` named by the caller
def embed_row(t : Model; token : int64; var dst : float?; b32mr : int64) {
    embed_row(t, token, dst, b32mr, embed_q8_layout(t))
}

//! `embed_row` with both table interleaves read by the caller (`embed_b32_mr`, `embed_q8_layout`): the form a job lane calls
def embed_row(t : Model; token : int64; var dst : float?; b32mr : int64; q8lay : Q8RepackLayout) {
    let dim = t.config.dim
    if (t.planes_trimmed && (t.emb_q8 || emb_kq(t))) {
        kq_dev_row_f32(t.emb_q8 ? KqFmt.q8 : t.emb_fmt, t.embq, t.embs, dim, token, dst)
    } elif (t.emb_q8) {
        embed_q8_row(t, token, dst, q8lay)
    } elif (emb_kq(t) && kq_dense_b32(t.emb_fmt)) {
        embed_b32_row(t, t.emb_fmt, token, dst, b32mr)
    } elif (emb_kq(t)) {
        // the pair sits at its plane offset, split-scale when metal_blob
        let fmt = t.emb_fmt
        var row = unsafe(temp_array(dst, dim, type<float>))
        let i = kq_slot("embed_row", fmt)
        kq_plane_row_f32(fmt, t.kq[i].q, t.kq[i].s, dim, t.config.vocab_size, kq_active_mr(t, fmt), token, row, 0l, emb_kq_plane_off(t) / kq_elems(fmt), t.metal_blob)
    } else {
        copy_floats(dst, unsafe(addr(t.fblob[t.tok_emb_off + token * dim])), dim)
    }
}

// The classifier matmul y = wcls · xb: through the GPU tier's resident plane when the loader
// uploaded it (one whole-vocab GEMV; the activation quantizes to the plane's own form), else
// the CPU path for the classifier's format.
def private mm_cls(var y : array<float>; t : Model; x : array<float>; var xq : array<int8>; var xs : array<float>; var xbs : array<int>; n, d : int64) {
    let cls_fmt = t.config.shared_weights ? t.emb_fmt : t.wcls_fmt
    let tied_f32 = t.config.shared_weights && !t.cls_q8 && cls_fmt == KqFmt.q8
    if (t.planes_trimmed) {
        panic("dasLLAMA: planes_trimmed image - the classifier's planes are the device's, and only the whole-model driver reads them")
    }
    if (tied_f32) {
        // tied weights (fp32 loads): the classifier IS the fp32 embedding table
        mm_fblob(y, t, t.tok_emb_off, x, n, d)
    } elif (cls_fmt != KqFmt.q8) {
        mm_f(y, t, cls_fmt, t.wcls_off, x, xq, xs, xbs, n, d)
    } else {
        // untied — or the tied classifier's Q8 transcode (the exact quants the reference matmuls)
        mm(y, t, t.wcls_off, x, xq, xs, n, d)
    }
}

// Can the classifier run as the fused matmul+softcap team chain? Q8 or repacked-kq wcls (the
// tied-f32 load takes mm_fblob and can't), team mode + a backend row core, 32-aligned vocab,
// and worth threading.
def private fused_cls_ok(t : Model) : bool {
    let c = t.config
    let cls_fmt = c.shared_weights ? t.emb_fmt : t.wcls_fmt
    return (g_fused_decode && t.quant == QuantMode.q8
        && chain_servable(t, cls_fmt)
        && get_jobque_team_mode() && kernel_backend_has_rows()
        && (!t.wscale_f16 || kernel_backend_has_rows16())
        && c.vocab_size % 32l == 0l
        && lanes_for_work(c.dim * c.vocab_size, g_gemv_lane_cap) > 1)
}

// Fused classifier + final-logit softcap: one team chain over 32-row vocab groups, each chunk
// soft-capping cache-hot rows — serial softcap over a 256k vocab was 2-4ms every-lane-idle/token.
// Bit-identical to the unfused mm + softcap4 pair (same row dots, same element order).
def private cls_softcap_chain(t : Model; var s : Session; cap : float) {
    let c = t.config
    let dim = c.dim
    let vocab = c.vocab_size
    let cls_fmt = c.shared_weights ? t.emb_fmt : t.wcls_fmt
    let is_kq = cls_fmt != KqFmt.q8
    let is_sb = kq_sb(cls_fmt)
    if (is_sb) {
        quantize_q8_k_into(s.xb, dim, s.kxq, s.kxs, s.kxbs, 0l, 0l, 0l)   // kq v2: the rows cores read Q8_K form
    } else {
        quantize_q8_0_into(s.xb, dim, s.xq, s.xs, 0l, 0l)
    }
    let mmrows = mm_q8q8_rows_fn()
    let ngrp = int(vocab / 32l)
    let n0 = chain_stage_chunks(ngrp, int(vocab), dim * vocab)
    s.chain_stages |> resize(1)
    s.chain_stages[0] = int3(0, ngrp, n0)
    count_parallel_dispatch(min(n0, ngrp))
    unsafe {
        var lp = addr(s.logits[0])
        var xqp = is_sb ? addr(s.kxq[0]) : addr(s.xq[0])
        var xsp = is_sb ? addr(s.kxs[0]) : addr(s.xs[0])
        let f16w = t.wscale_f16
        let mmrows16 = mm_q8q8_rows16_fn()
        let wp = cls_fmt == KqFmt.q8 ? addr < int8 const? >(t.qblob[0]) + t.wcls_off : null
        var ws : float const? = null
        var ws16 : uint16 const? = null
        if (cls_fmt == KqFmt.q8) {
            if (f16w) {
                ws16 = addr < uint16 const? >(t.qscales16[0]) + t.wcls_off / 32l
            } else {
                ws = addr < float const? >(t.qscales[0]) + t.wcls_off / 32l
            }
        }
        var xbsw : int? = is_sb ? addr(s.kxbs[0]) : null
        let kqpc = kq_plane_q(t, cls_fmt, t.wcls_off)
        let kspc = kq_plane_s(t, cls_fmt, t.wcls_off)
        let rowsc = kq_rows_for(cls_fmt)
        let scc = site_scale(t, cls_fmt, t.wcls_off)
        team_parallel_stages(s.chain_stages) <| @(stage : int; jb : int; je : int) {   // nolint:PERF026 — dispatch-API lambda capture, see attention_chain_decode
            let r0 = int64(jb) * 32l
            let r1 = int64(je) * 32l
            if (is_kq) {
                invoke(rowsc, lp, kqpc, kspc, xqp, xsp, xbsw, dim, r0, r1)
                if (scc != 1.0) {
                    scale_inplace(unsafe(lp + r0), scc, r1 - r0)
                }
            } elif (f16w) {
                invoke(mmrows16, lp, wp, ws16, xqp, xsp, dim, r0, r1)
            } else {
                invoke(mmrows, lp, wp, ws, xqp, xsp, dim, r0, r1)
            }
            softcap4(unsafe(lp + r0), r1 - r0, cap)
        }
    }
}

//! Fill ``dst[at*dim ..]`` with the embedding rows of the first ``n`` ``tokens`` (embed_scale applied)
def embed_text_rows(t : Model; tokens : array<int64>; var dst : array<float>; at, n : int64) {
    let dim = t.config.dim
    for (p in range64(n)) {
        embed_row(t, tokens[p], unsafe(addr(dst[(at + p) * dim])))
    }
    if (t.config.embed_scale != 1.0) {  // Gemma2: scale the embedding by sqrt(dim)
        scale_inplace(unsafe(addr(dst[at * dim])), t.config.embed_scale, n * dim)
    }
}

//! every row of ``tokens`` at ``dst[at*dim ..]`` - the text-span half of a multimodal prefill buffer
def embed_text_rows(t : Model; tokens : array<int64>; var dst : array<float>; at : int64) {
    embed_text_rows(t, tokens, dst, at, long_length(tokens))
}

//! token's embedding row into the residual stream s.x, under the model's embed scale
def private embed_token_row(t : Model; var s : Session; token : int64) {
    embed_row(t, token, unsafe(addr(s.x[0])))
    if (t.config.embed_scale != 1.0) {  // Gemma2: scale the embedding by sqrt(dim)
        scale_inplace(unsafe(addr(s.x[0])), t.config.embed_scale, t.config.dim)
    }
}

//! One forward pass: token at position `pos` -> s.logits.
[no_alloc, no_env, no_io]
def forward(t : Model; var s : Session; token, pos : int64) {   // nolint:STYLE038 — one decode step; the phases share s and must stay in order
    output_layer_check(t, "a decode step")
    device_session_gate(t, s, "a decode step")
    let c = t.config
    let dim = c.dim
    sel_reset(s)
    dispatch_phase_decode()
    kv_ring_floor_check(s, pos)
    kv_ensure(s, pos + 1l)   // paged sessions: grow the block table BEFORE any cache-pointer hoist

    // token embedding: row `token` into the residual stream
    let ts_embed = prof_ticks()
    let embed_dev = embed_decode_on_device(t, s, pos)
    if (!embed_dev) {
        embed_token_row(t, s, token)
    }
    prof_add("embed", ts_embed)
    if (t.blocks.pre_stack_decode != null) {   // the arch's residual shape (hyper-connection streams, the n-gram gather)
        invoke(t.blocks.pre_stack_decode, t, s, token, pos)
    }
    if (has_ple(c)) {  // gemma-4 E-series: build this token's per-(layer) side input before the stack
        let ts_ple = prof_ticks()
        if (ple_gpu_decode_gate(t, s, 1l, pos)) {
            s.ple_gpu_pending = true   //! the decode override gathers the row off `token` itself and finishes the pre-step on device
        } else {
            ple_pre_decode(t, s, token)
        }
        prof_add("ple", ts_ple)
    }

    // this position's RoPE cos/sin row(s), shared across all layers and q/k (the decode twin of
    // prefill's table: the classic path recomputes pow/cos/sin per PAIR per layer — bit-identical
    // values, trig deduplicated). Dual-rope arches get the sliding class's row alongside.
    if (g_use_rope_table) {
        let ts_rope_build = prof_ticks()
        // partial rotary (qwen35): the table spans rope_dim — frequencies run over the rotated span.
        // rope_pos_delta: text after an image span ropes at grid-advanced positions (qwen3vl mrope)
        build_rope_table(s.rope_cos, s.rope_sin, t, c.rope_freq_base, c.rope_freq_scale, pos + s.rope_pos_delta, 1l,
                         c.rope_dim > 0l ? c.rope_dim : c.head_size, true)
        if (has_dual_rope(c)) {
            let swa_hs = c.head_size_swa > 0l ? c.head_size_swa : c.head_size
            build_rope_table(s.rope_cos_swa, s.rope_sin_swa, t, c.rope_freq_base_swa, c.rope_freq_scale_swa,
                             pos + s.rope_pos_delta, 1l, swa_hs, !c.rope_ff_global_only)
        }
        prof_add("rope_build", ts_rope_build)
    }

    // the per-layer stack, attention then FFN: an active whole-decode override may claim it whole; where it declines
    // (false) the CPU loop serves a model with host planes and a blob-only or planes-trimmed one fails by name
    // (blob_only_panic)
    var stack_done = false
    g_decode_logits_done = false
    if (!empty(g_decode_override_name)) {
        stack_done = sel_decode_override_step(t, s, token, pos)
    }
    if (!stack_done) {
        if (embed_dev) {
            embed_token_row(t, s, token)   //! the override that would have gathered the row declined the step
        }
        blob_only_panic(t, "decode stack")
        for (l in range64(c.n_layers)) {
            let ts_blk_attn = prof_ticks()
            t.blocks.attn_decode(t, s, l, pos)
            prof_add("blk_attn", ts_blk_attn)
            let ts_blk_ffn = prof_ticks()
            t.blocks.ffn_decode(t, s, l)
            prof_add("blk_ffn", ts_blk_ffn)
            mtp_block_capture(t, s, l, 1l, pos, false)
        }
    }
    mtp_block_commit(t, s, pos, 1l)   //! the row's captures: the CPU stack's through the layer hook, a device step's landed by its driver

    return if (stack_done && g_decode_logits_done)   // the override already produced s.logits

    // final rmsnorm (into xb to avoid aliasing x as both in/out), then classifier
    blob_only_panic(t, "final-norm/classifier step")
    let ts_final = prof_ticks()
    trace_tag(TRACE_TAG_CLS)
    if (t.blocks.final_norm != null) {
        invoke(t.blocks.final_norm, t, s, 0l, false)
    } else {
        rms_at(s.xb, t, t.rms_final_off, s.x, dim)
    }
    if (c.n_layer_nextn > 0l) {   // stash h_nextn for the MTP draft head
        mtp_stash_carry_row(t, s, s.hc_res, 0l, s.x, 0l, pos + 1l)
    }
    let cls_fmt = c.shared_weights ? t.emb_fmt : t.wcls_fmt
    let tied_f32 = c.shared_weights && !t.cls_q8 && cls_fmt == KqFmt.q8
    if (c.final_logit_softcap > 0.0 && !tied_f32 && fused_cls_ok(t)) {
        // Gemma2/E-series: soft-cap fused into the classifier chunks (Q8 or repacked-kq wcls)
        cls_softcap_chain(t, s, c.final_logit_softcap)
    } else {
        mm_cls(s.logits, t, s.xb, s.xq, s.xs, s.xbs, dim, c.vocab_size)
        if (c.final_logit_softcap > 0.0) {  // Gemma2: soft-cap the output logits
            softcap4(s.logits, c.vocab_size, c.final_logit_softcap)
        }
    }
    for (id in t.suppress) {  // gemma4: pin the checkpoint's suppressed token ids to -inf
        s.logits[id] = -1.0e30
    }
    prof_add("final", ts_final)
}

//! The draft head's carry width: the trunk's hidden, or under hyper-connections the wide
//! residual before the head mixer (the head norms its streams itself)
def mtp_h_dim(c : Config) : int64 => c.hyper_conn ? hc_dim(c) : c.dim

//! The trunk's carry to the draft head is its residual row before the final norm (`Config.nextn_h_pre_norm`), not the normed
//! hidden; a hyper-connection carry is the wide residual either way
def mtp_carry_pre(c : Config) : bool => c.nextn_h_pre_norm && !c.hyper_conn

//! Stash the carry and mark its position: row `row` of a residual image (`wide` = hc_res / hc_res_b) under hyper-connections,
//! the residual row at `res[roff..]` where the head reads the pre-norm hidden (`mtp_carry_pre`), else s.xb (the post-norm
//! hidden the caller just produced)
def private mtp_stash_carry_row(t : Model; var s : Session; wide : array<float>; row : int64; res : array<float>; roff, pos1 : int64) {
    let c = t.config
    if (c.hyper_conn) {
        copy_floats(wide, row * hc_dim(c), s.mtp_h, 0l, hc_dim(c))
    } elif (mtp_carry_pre(c)) {
        copy_floats(res, roff, s.mtp_h, 0l, c.dim)
    } else {
        copy_floats(s.xb, 0l, s.mtp_h, 0l, c.dim)
    }
    s.mtp_h_pos1 = pos1
}

//! The verify's row-0 carry (= h_pos): the wide residual row under hyper-connections, the residual row 0 of `s.x_b` where the
//! head reads the pre-norm hidden, else the normed hidden at `normed[noff..]`
def private mtp_h0_from_row(t : Model; var s : Session; normed : array<float>; noff : int64) {
    let c = t.config
    if (c.hyper_conn) {
        copy_floats(s.hc_res_b, 0l, s.mtp_h0, 0l, hc_dim(c))
    } elif (mtp_carry_pre(c)) {
        copy_floats(s.x_b, 0l, s.mtp_h0, 0l, c.dim)
    } else {
        copy_floats(normed, noff, s.mtp_h0, 0l, c.dim)
    }
}

//! The per-stream eh_proj input rows of one token under hyper-connections: row ch of `cat` at
//! `coff` is [enorm(embed) ; hnorm_ch(h_ch)] - the normed embed row already sits in s.xb
def private mtp_cat_streams(t : Model; var s : Session; var cat : array<float>; coff : int64; h : array<float>; hoff : int64) {
    let c = t.config
    let dim = c.dim
    unsafe {
        for (ch in range64(c.hc_count)) {
            let ro = coff + ch * 2l * dim
            copy_floats(addr(cat[ro]), addr < float const? >(s.xb[0]), dim)
            rmsnorm(addr(cat[ro + dim]), addr < float const? >(h[hoff + ch * dim]),
                addr < float const? >(t.fblob[t.mtp_hnorm_off + ch * dim]), dim, c.norm_eps)
        }
    }
}

//! the batched scratch a draft-side GEMM over `rows` rows of width n reads (a decode session's prefill scratch may be short)
def private mtp_rows_scratch(var s : Session; rows, n : int64) {
    s.xqb |> grow_resize(rows * n)
    s.xsb |> grow_resize(rows * n / 32l)
    s.xbsb |> grow_resize(rows * n / 16l)
}

//! One MTP/NextN draft step: from stashed trunk hidden `s.mtp_h` and `token`, produce draft logits
//! in s.logits. `pos` is one BELOW the upstream convention — rotary is position-delta-invariant, so
//! shifting every MTP row down by one is mathematically identical. Overwrites s.mtp_h with h_nextn.
var private g_mtp_spec = false

//! Enable MTP/NextN self-speculative greedy decode: `forward_prefill` maintains the draft head's
//! KV incrementally, and spec-aware drivers draft + verify via [[mtp_spec_eval]]. No effect on
//! models without a NextN head; greedy-only.
def set_mtp_spec(on : bool) {
    g_mtp_spec = on
}

//! Current state of the [[set_mtp_spec]] gate.
def get_mtp_spec() : bool => g_mtp_spec

var private g_mtp_force_reject_every = 0l

//! The reject arm's test seam: every n-th draft the depth-1 step's greedy walk verifies is rejected
//! whatever the verify said (0 = off), so a fixture that accepts every draft still walks the arm.
def set_mtp_force_reject_every(n : int64) {
    g_mtp_force_reject_every = n
}

//! Current value of the [[set_mtp_force_reject_every]] seam (0 = off), so a fixture restores what it found.
def get_mtp_force_reject_every() : int64 => g_mtp_force_reject_every

def private mtp_reject_forced(s : Session) : bool => g_mtp_force_reject_every > 0l && s.mtp_drafted % g_mtp_force_reject_every == 0l

var private g_mtp_batch_cls = true

//! the verify's row cap: depth k runs k+1 rows, so the deepest round drafts MTP_MAX_ROWS-1
let MTP_MAX_ROWS = 9l
//! the deepest draft chain a discrete home captures: a round's rows less the seed
let DRAFT_K_MAX = MTP_MAX_ROWS - 1l
//! Which speculative round serves: the native NextN head (qwen), the assistant drafter (gemma-4), or that drafter on a
//! discrete home's resident driver, whose verify rides the N-row token command
enum public MtpRoundKind {
    nextn
    assistant
    assistant_discrete
}

//! the assistant round's depth on a discrete home: no box knob races it there, and three leads one, two and four on the RTX
//! PRO 4500's two homes and the Radeon 8060S
let MTP_DEPTH_ASSISTANT_DISCRETE = 3l
//! a NextN head's round depth on a discrete home, and through its verify rows a block drafter's on a trunk with a head: no box
//! knob races it there, and three leads one on every carrier measured on the RTX PRO 4500's two homes and the Radeon 8060S
let MTP_DEPTH_NEXTN_DISCRETE = 3l
var private g_mtp_depth = 1l
var private g_mtp_depth_explicit = false
var private g_mtp_depth_nextn = 1l        //! box knob `runtime.mtp_depth_nextn`
var private g_mtp_depth_assistant = 1l    //! box knob `runtime.mtp_depth_assistant`
var private g_mtp_round_kind = MtpRoundKind.nextn
var private g_mtp_home_discrete = false   //! a discrete home's resident driver serves the decode (`set_mtp_home_discrete`)

var private @scratch g_mtp_pos_try : array<int64>   // rounds that drafted position i (0-based)
var private @scratch g_mtp_pos_hit : array<int64>   // ... and accepted it

//! Per-position acceptance telemetry (vLLM's survival-curve instrument): position i's rate is
//! hit[i] / try[i] over every round since the last reset - the conditional rate given the round
//! drafted that deep. Both round drivers note every round; the bench prints the report per arm.
def mtp_pos_reset {
    g_mtp_pos_try |> resize(MTP_MAX_ROWS)
    g_mtp_pos_hit |> resize(MTP_MAX_ROWS)
    for (i in range64(MTP_MAX_ROWS)) {
        g_mtp_pos_try[i] = 0l
        g_mtp_pos_hit[i] = 0l
    }
}

def mtp_pos_note(drafted, accepted : int64) {
    if (long_length(g_mtp_pos_try) < MTP_MAX_ROWS) {
        mtp_pos_reset()
    }
    for (i in range64(min(drafted, MTP_MAX_ROWS))) {
        g_mtp_pos_try[i]++
        if (i < accepted) {
            g_mtp_pos_hit[i]++
        }
    }
}

[cold_path]
def mtp_pos_report() : string {
    return build_string() $(var w) {
        w |> write("per-position accept:")
        for (i in range64(long_length(g_mtp_pos_try))) {
            if (g_mtp_pos_try[i] > 0l) {
                let pct = double(g_mtp_pos_hit[i]) * 100.0lf / double(g_mtp_pos_try[i])
                w |> write(" p{i + 1l} {pct:.1f}% ({g_mtp_pos_hit[i]}/{g_mtp_pos_try[i]})")
            }
        }
    }
}

//! An explicit depth (a `--mtp-depth` flag, an API caller) wins over the box defaults.
def set_mtp_depth(k : int64) {
    g_mtp_depth = clamp(k, 1l, MTP_MAX_ROWS - 1l)
    g_mtp_depth_explicit = true
}

//! Back to the box defaults - the per-kind knobs decide again.
def clear_mtp_depth {
    g_mtp_depth_explicit = false
}

//! What `set_mtp_depth` and `clear_mtp_depth` left: whether an explicit depth stands, and the depth set
struct MtpDepthPin {
    pinned : bool
    depth : int64
}

//! The pin a caller that sets the depth puts back through `restore_mtp_depth`
def mtp_depth_pin : MtpDepthPin => MtpDepthPin(pinned = g_mtp_depth_explicit, depth = g_mtp_depth)

def restore_mtp_depth(pin : MtpDepthPin) {
    g_mtp_depth = pin.depth
    g_mtp_depth_explicit = pin.pinned
}

def set_mtp_depth_nextn(k : int64) {
    g_mtp_depth_nextn = clamp(k, 1l, MTP_MAX_ROWS - 1l)
}

def get_mtp_depth_nextn() : int64 => g_mtp_depth_nextn

def set_mtp_depth_assistant(k : int64) {
    g_mtp_depth_assistant = clamp(k, 1l, MTP_MAX_ROWS - 1l)
}

def get_mtp_depth_assistant() : int64 => g_mtp_depth_assistant

def set_mtp_round_kind(k : MtpRoundKind) {
    g_mtp_round_kind = k
}

def get_mtp_round_kind() : MtpRoundKind => g_mtp_round_kind

//! A discrete home's resident driver holds the decode it just selected: a NextN round drafts that home's depth until the
//! next `select_decode_override`, which clears it.
def set_mtp_home_discrete(on : bool) {
    g_mtp_home_discrete = on
}

//! what `set_mtp_home_discrete` last wrote
def mtp_home_discrete() : bool => g_mtp_home_discrete

//! The depth a NextN round drafts on a discrete home: the explicit depth where one is set, else that home's own. The resident
//! driver sizes its verify rows off it at the arm, before it holds the decode.
[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-depth-knob")]
def mtp_depth_nextn_discrete() : int64 => g_mtp_depth_explicit ? g_mtp_depth : MTP_DEPTH_NEXTN_DISCRETE

[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-depth-knob")]
def get_mtp_depth() : int64 {
    if (g_mtp_depth_explicit) return g_mtp_depth
    if (g_mtp_round_kind == MtpRoundKind.assistant_discrete) return MTP_DEPTH_ASSISTANT_DISCRETE
    if (g_mtp_round_kind == MtpRoundKind.assistant) return g_mtp_depth_assistant
    return g_mtp_home_discrete ? MTP_DEPTH_NEXTN_DISCRETE : g_mtp_depth_nextn
}

//! One batched classifier pass over the whole MTP verify window instead of a per-row GEMV each —
//! the plane (vocab x dim) is a step's largest weight read. Pure perf lever; A/B only.
def set_mtp_batch_cls(on : bool) {
    g_mtp_batch_cls = on
}

//! Current state of the [[set_mtp_batch_cls]] gate.
def get_mtp_batch_cls() : bool => g_mtp_batch_cls

//! the draft head's row `pos` from (embed(token), s.mtp_h): the active override's draft seat where it serves (it allocates, uploads
//! and logs on its own account), else the CPU body, which keeps the allocation contract
def forward_mtp(t : Model; var s : Session; token, pos : int64; want_logits : bool = true) {
    assert(t.config.n_layer_nextn > 0l)
    kv_ensure(s, pos + 1l)
    return if (want_logits && mtp_draft_seat(t, s, token, pos, false) >= 0l)
    forward_mtp_cpu(t, s, token, pos, want_logits)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]
def private mtp_draft(t : Model; var s : Session; token, pos : int64; pick_only : bool) : int64 {
    kv_ensure(s, pos + 1l)
    sel_reset(s)
    sel_before(s, 1l, g_sel_no_extra, 0l)
    let picked = mtp_draft_seat(t, s, token, pos, pick_only)
    if (picked >= 0l) {
        sel_after(s, "draft", pos)
        return picked
    }
    forward_mtp_cpu(t, s, token, pos, true)
    return parallel_argmax(s.logits, t.config.vocab_size)
}

[no_alloc, no_env, no_io]
def private forward_mtp_cpu(t : Model; var s : Session; token, pos : int64; want_logits : bool) {
    blob_only_panic(t, "NextN draft step")
    let c = t.config
    let dim = c.dim
    // eh_proj input: [enorm(embed(token)) ; hnorm(h)] — embedding first in the concat
    embed_row(t, token, unsafe(addr(s.x[0])))
    rms_at(s.xb, t, t.mtp_enorm_off, s.x, dim)
    if (c.hyper_conn) {
        // per stream, never pooled: stream ch's row [enorm(embed) ; hnorm_ch(h_ch)] projects to the draft's wide residual stream ch - hc rows of one eh_proj GEMM
        mtp_cat_streams(t, s, s.mtp_cat, 0l, s.mtp_h, 0l)
        mtp_rows_scratch(s, c.hc_count, 2l * dim)
        mm_b_f(s, s.hc_res, t, t.mtp_ehproj_fmt, t.mtp_ehproj_off, s.mtp_cat, 2l * dim, dim, c.hc_count)
    } else {
        copy_floats(s.xb, 0l, s.mtp_cat, 0l, dim)
        rms_at(s.xb, t, t.mtp_hnorm_off, s.mtp_h, dim)
        copy_floats(s.xb, 0l, s.mtp_cat, dim, dim)
        // eh_proj: 2*dim -> dim into the residual stream (xq/xs cover 2*dim — sized max(xdim, ffw))
        mm_f(s.x, t, t.mtp_ehproj_fmt, t.mtp_ehproj_off, s.mtp_cat, s.xq, s.xs, s.xbs, 2l * dim, dim)
    }
    // this row's RoPE table (partial rotary span, like forward)
    if (g_use_rope_table) {
        build_rope_table(s.rope_cos, s.rope_sin, t, c.rope_freq_base, c.rope_freq_scale, pos, 1l,
                         c.rope_dim > 0l ? c.rope_dim : c.head_size, true)
    }
    // the draft block IS one trunk-shaped attention layer at index n_layers — reuse the arch blocks
    t.blocks.attn_decode(t, s, c.n_layers, pos)
    t.blocks.ffn_decode(t, s, c.n_layers)
    return if (!want_logits)
    if (c.hyper_conn) {
        // the head's own h_nextn is its wide residual BEFORE the head mixer - the chain's next input
        copy_floats(s.hc_res, 0l, s.mtp_h, 0l, hc_dim(c))
        hc_mix_row(t, s, s.hc_res, 0l, t.mtp_hc_head_norm_off, t.mtp_hc_head_down_off, t.mtp_hc_head_up_off, -1l, hc_head_site(c) + 1l)
    } else {
        // head norm (shared_head_norm when shipped, else output_norm) + the trunk classifier
        rms_at(s.xb, t, t.mtp_headnorm_off >= 0l ? t.mtp_headnorm_off : t.rms_final_off, s.x, dim)
        copy_floats(s.xb, 0l, s.mtp_h, 0l, dim)   // the head's own h_nextn — recursive drafting handoff
    }
    s.mtp_h_pos1 = 0l   // NOT a trunk hidden: the warm's seam row must not consume it
    mm_cls(s.logits, t, s.xb, s.xq, s.xs, s.xbs, dim, c.vocab_size)
}

//! CPU-side input prep for a GPU draft step: the raw embed row into s.x (+ embed_scale) and the
//! draft row's rope table — forward()'s prologue at the draft position, for the metal MTP arm
def mtp_draft_prep(t : Model; var s : Session; token, pos : int64) {
    let c = t.config
    embed_row(t, token, unsafe(addr(s.x[0])))
    if (c.embed_scale != 1.0) {
        scale_inplace(unsafe(addr(s.x[0])), c.embed_scale, c.dim)
    }
    build_rope_table(s.rope_cos, s.rope_sin, t, c.rope_freq_base, c.rope_freq_scale, pos, 1l,
                     c.rope_dim > 0l ? c.rope_dim : c.head_size, true)
}

//! CPU-side input prep for a GPU 2-row verify: embed rows for [tok@pos, d@pos+1] into s.mtp_cat
//! (2*dim scratch — row-major) and the 2-row rope table, for the metal MTP arm
def mtp_verify_prep(t : Model; var s : Session; tok, d, pos : int64) {
    s.mtp_vbatch |> resize(2)
    s.mtp_vbatch[0] = tok
    s.mtp_vbatch[1] = d
    mtp_verify_prep_n(t, s, s.mtp_vbatch, 2l, pos)
}

//! The verify batch's inputs for n rows [tok, d_1..d_{n-1}] at pos..pos+n-1: their embeddings
//! land in mtp_cat rows [0, n) and the rope tables cover the n positions.
def mtp_verify_prep_n(t : Model; var s : Session; toks : array<int64>; n, pos : int64) {
    let c = t.config
    for (i in range64(n)) {
        embed_row(t, toks[i], unsafe(addr(s.mtp_cat[i * c.dim])))
    }
    if (c.embed_scale != 1.0) {
        scale_inplace(unsafe(addr(s.mtp_cat[0])), c.embed_scale, n * c.dim)
    }
    mtp_verify_rope_n(t, s, n, pos)
}

//! the verify batch's rope tables over its n positions pos..pos+n-1 alone: a verify whose rows the device embeds off device ids
def mtp_verify_rope_n(t : Model; var s : Session; n, pos : int64) {
    let c = t.config
    build_rope_table(s.rope_cos, s.rope_sin, t, c.rope_freq_base, c.rope_freq_scale, pos, n,
                     c.rope_dim > 0l ? c.rope_dim : c.head_size, true)
}

//! the recurrent state is 151 MB on a 27B hybrid, so the round's snapshot copies it in lane-parallel chunks, not scalar
let private MIN_LANE_FLOATS = 4l * 1024l * 1024l

def private copy_floats_par(src : array<float>; var dst : array<float>; n : int64) {
    if (n <= 0l) {
        return
    }
    assert(long_length(src) >= n && long_length(dst) >= n, "copy_floats_par: both arrays cover n")
    let lanes = clamp(int(n / MIN_LANE_FLOATS), 1, 8)
    unsafe {
        let sp = addr < float const? >(src[0])
        var dp = addr(dst[0])
        maybe_parallel_for(lanes > 1, 0, lanes, lanes) $(lb, le) {
            unsafe {
                for (li in range(lb, le)) {
                    let i0 = int64(li) * n / int64(lanes)
                    let i1 = int64(li + 1) * n / int64(lanes)
                    memcpy(reinterpret<void?>(dp + i0), reinterpret<void const?>(sp + i0), (i1 - i0) * 4l)
                }
            }
        }
    }
}

//! `win` (its length kept) set to the ids before position `n` of `tokens`, oldest first, -1 where the prompt is shorter
def ple_window_seed(var win : array<int64>; tokens : array<int64>; n : int64) {
    let w = long_length(win)
    for (i in range64(w)) {
        let at = n - w + i
        win[i] = at >= 0l && at < long_length(tokens) ? tokens[at] : -1l
    }
}

//! the n-gram window `src` over `dst`: `grow` sizes `dst` to it, else the copy stops at the shorter of the two
def private ple_window_copy(src : array<int64>; @pool var dst : array<int64>; grow : bool) {
    if (grow) {
        dst |> overwrite_resize(long_length(src))
    }
    for (i in range64(min(long_length(src), long_length(dst)))) {
        dst[i] = src[i]
    }
}

//! one unfilled snapshot a stop of `s.dn_stops`; each stop lies strictly inside [start_pos, start_pos + npos), ascending, or it panics.
//! A device-home session's snapshot carries its position and window only: the region's checkpoint row keeps the state
[cold_path, arch(at="../ARCHITECTURE_ENGINE_SERVING.md#prefix-recurrent-checkpoints")]
def dn_capture_begin(var s : Session; tokens : array<int64>; npos, start_pos : int64) {
    let n = long_length(s.dn_stops)
    s.dn_captured = false
    if (empty(s.dn_state_prefix)) {
        panic("dasLLAMA: a checkpoint stop inside a window was asked of a model with no recurrent state")
    }
    s.dn_captures |> resize(n)
    for (i in range64(n)) {
        let at = s.dn_stops[i]
        if (at <= start_pos || at >= start_pos + npos || (i > 0l && at <= s.dn_stops[i - 1l])) {
            panic("dasLLAMA: checkpoint stop {at} is not inside the window [{start_pos}, {start_pos + npos}) in order")
        }
        if (!s.device_kv) {
            s.dn_captures[i].conv |> overwrite_resize(long_length(s.dn_conv_state))
            s.dn_captures[i].state |> overwrite_resize(long_length(s.dn_state))
            s.dn_captures[i].ple_hist |> overwrite_resize(long_length(s.ple_conv_hist))
        }
        s.dn_captures[i].mtp_h |> clear()
        s.dn_captures[i].pos = at
        ngram_window_at(s.ple_prev, tokens, at - start_pos, s.dn_captures[i].ple_prev)
    }
}

//! the n-gram window `src` slid over the window's first `r` tokens, into `dst` (sized to `src`); `dst` may be `src` itself,
//! since each slot reads a slot at or past the one it writes
def ngram_window_at(src : array<int64>; tokens : array<int64>; r : int64; var dst : array<int64>) {
    let nprev = long_length(src)
    dst |> overwrite_resize(nprev)
    let keep = max(0l, nprev - r)
    for (i in range64(keep)) {
        dst[i] = src[i + r]
    }
    for (i in range64(keep, nprev)) {
        dst[i] = tokens[r - (nprev - i)]
    }
}

//! the n-gram ring rows a capture at window row `r` carries: the `rows` rows ending at `r`, each window row `rr` into ring slot
//! `(pos0 + rr) % rows` - a row before the window (`rr < 0`) is the entry ring's where a position stands there, none before position 0
def cap_ring_rows(r, rows, pos0 : int64; blk : block<(rr, slot : int64; from_window : bool) : void>) {
    for (rr in range64(r - rows, r)) {
        if (rr >= 0l) {
            invoke(blk, rr, (pos0 + rr) % rows, true)
        } elif (pos0 + rr >= 0l) {
            invoke(blk, rr, (pos0 + rr) % rows, false)
        }
    }
}

//! the capture whose stop is `pos`, -1 where none
def dn_capture_at(s : Session; pos : int64) : int64 => int64(find_index_if(s.dn_captures, $(cap) => cap.pos == pos))

def dn_capture_check(s : Session) {
    if (!s.dn_captured) {
        panic("dasLLAMA: the serving prefill left {long_length(s.dn_captures)} checkpoint stop(s) inside its window unfilled - the path that served it keeps no state at an interior row")
    }
}

//! The session's host arrays, window and position into `snap`, whose buffers grow once and are overwritten after.
def private dn_snapshot_into(s : Session; var snap : DnSnapshot) {
    let nc = long_length(s.dn_conv_state)
    let ns = long_length(s.dn_state)
    let np = long_length(s.ple_conv_hist)
    snap.conv |> overwrite_resize(nc)
    snap.state |> overwrite_resize(ns)
    snap.ple_hist |> overwrite_resize(np)
    copy_floats_par(s.dn_conv_state, snap.conv, nc)
    copy_floats_par(s.dn_state, snap.state, ns)
    copy_floats_par(s.ple_conv_hist, snap.ple_hist, np)
    ple_window_copy(s.ple_prev, snap.ple_prev, true)
    snap.pos = s.dn_pos
}

//! `snap`'s window and position into the session, its arrays into the host arrays where the session keeps them, and no device copy standing.
def private dn_snapshot_apply(var s : Session; snap : DnSnapshot) {
    if (!dn_hostless(s)) {
        copy_floats_par(snap.conv, s.dn_conv_state, long_length(snap.conv))
        copy_floats_par(snap.state, s.dn_state, long_length(snap.state))
    }
    s.dn_from_zero = false   //! a restored state is not zero: a step with no import behind it is refused by name, never zeroed
    copy_floats_par(snap.ple_hist, s.ple_conv_hist, min(long_length(snap.ple_hist), long_length(s.ple_conv_hist)))
    ple_window_copy(snap.ple_prev, s.ple_prev, false)
    s.ple_ring_device = false   //! the restored ring is the host's: the driver takes it up before its next window or token
    s.dn_pos = snap.pos
    moe_gpu_dn_release(s.dn_owner.state_lo, s.dn_owner.state_hi)
}

//! Snapshot/restore the forward-only state around a speculative verify batch: a rejected draft has
//! already advanced the state past itself. KV rows stay correct; only this state rolls back, then
//! one plain forward re-advances it.
def mtp_state_snapshot(var s : Session) {
    dn_flush_all(s)   // the snapshot must capture device-resident decode-step state
    dn_snapshot_into(s, s.mtp_snap)
}

//! the n-gram window into the round's snapshot: forward-only state, so a rejected draft must not stay a predecessor
def mtp_ple_window_snapshot(var s : Session) {
    ple_window_copy(s.ple_prev, s.mtp_snap.ple_prev, true)
}

//! the window back from the round's snapshot
def mtp_ple_window_restore(var s : Session) {
    ple_window_copy(s.mtp_snap.ple_prev, s.ple_prev, false)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def mtp_state_restore(var s : Session) {
    dn_snapshot_apply(s, s.mtp_snap)
}

typedef DnHostSyncFn = function<(var s : Session) : void>
var private g_dn_host_syncs : array<DnHostSyncFn>

//! A driver that keeps a session's recurrent state off the host registers how it comes back:
//! `fn` writes the state the driver holds into the session's host arrays and sets `dn_pos` to the
//! position it stands at, and does nothing for a session it holds no state for.
def register_dn_host_sync(fn : DnHostSyncFn) {
    g_dn_host_syncs |> push(fn)
}

//! The session's recurrent state in its host arrays, `dn_pos` the position it stands at, wherever
//! the state was living; a session that keeps none panics by name (`gpu_device_kv_snapshot` copies its state off).
def dn_state_to_host(var s : Session) {
    if (dn_hostless(s)) {
        panic("dasLLAMA: a device-home session keeps its recurrent state on the card alone - gpu_device_kv_snapshot copies it off")
    }
    dn_flush_all(s)
    for (f in g_dn_host_syncs) {
        invoke(f, s)
    }
}

//! The recurrent state as it stands (brought to the host first, so a session with no host arrays panics), `pos` the position it expects next.
def dn_snapshot_take(var s : Session) : DnSnapshot {
    dn_state_to_host(s)
    var snap : DnSnapshot
    dn_snapshot_into(s, snap)
    if (s.mtp_h_pos1 == s.dn_pos && s.dn_pos > 0l) {
        snap.mtp_h := s.mtp_h
    }
    return <- snap
}

//! `snap` into a session of the same geometry: `dn_pos`, the window, its host arrays where it keeps them (a session with
//! none takes the state through `gpu_device_dn_import_`), and no device copy standing.
[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def dn_snapshot_restore(var s : Session; snap : DnSnapshot) {
    if (long_length(snap.state) != dn_state_len(s) || long_length(snap.conv) != dn_conv_len(s)) {
        panic("dn_snapshot_restore: the snapshot holds {long_length(snap.state)} state and {long_length(snap.conv)} conv floats, the session {dn_state_len(s)} and {dn_conv_len(s)} - another model's")
    }
    dn_snapshot_apply(s, snap)
    if (!empty(snap.mtp_h)) {
        s.mtp_h := snap.mtp_h
    }
    s.mtp_h_pos1 = empty(snap.mtp_h) ? 0l : snap.pos
}

//! row 0's logits after a rows prefill (the CPU verify's truth for the committed token, into `s.mtp_logits`), and its carry into `s.mtp_h0`
def mtp_verify_row0(t : Model; var s : Session) {
    let c = t.config
    let dim = c.dim
    if (t.blocks.final_norm != null) {   // the arch's own tail over row 0 (the hyper-connection head mixer)
        invoke(t.blocks.final_norm, t, s, 0l, true)
    } else {
        rms_at(s.xb, t, t.rms_final_off, s.x_b, 0l, dim)
    }
    mtp_h0_from_row(t, s, s.xb, 0l)   // = h_pos; a reject re-seeds the draft head from it
    mm_cls(s.mtp_logits, t, s.xb, s.xq, s.xs, s.xbs, dim, c.vocab_size)
    // mirror the plain classifier tail exactly — `truth` must match plain decode BY CONSTRUCTION
    if (c.final_logit_softcap > 0.0) {
        softcap4(s.mtp_logits, c.vocab_size, c.final_logit_softcap)
    }
    for (id in t.suppress) {
        s.mtp_logits[id] = -1.0e30
    }
}

// The tied-fp32 classifier (mm_fblob) and the GPU-resident plane have no batched form — those keep
// the per-row path.
def private mtp_cls_batch_ok(t : Model) : bool {
    let c = t.config
    let cls_fmt = c.shared_weights ? t.emb_fmt : t.wcls_fmt
    let tied_f32 = c.shared_weights && !t.cls_q8 && cls_fmt == KqFmt.q8
    return g_mtp_batch_cls && !tied_f32
}

// One classifier pass for the whole verify window: normalize every row, then a single batched GEMM
// over the plane. Row 0 feeds the draft check, the last row feeds the next step — the same values
// the per-row path produces, from one weight stream instead of npos of them.
def private mtp_verify_logits(t : Model; var s : Session; npos : int64) {
    let c = t.config
    let dim = c.dim
    let vocab = c.vocab_size
    let cls_fmt = c.shared_weights ? t.emb_fmt : t.wcls_fmt
    s.mtp_norm_b |> overwrite_resize(npos * dim)
    s.mtp_logits_b |> overwrite_resize(npos * vocab)
    if (t.blocks.final_norm != null) {   // the arch's own tail per row (the hyper-connection head mixer) into the normed image
        for (p in range64(npos)) {
            invoke(t.blocks.final_norm, t, s, p, true)
            copy_floats(s.xb, 0l, s.mtp_norm_b, p * dim, dim)
        }
    } else {
        rms_batch(s.mtp_norm_b, s.x_b, t, t.rms_final_off, dim, npos)
    }
    mtp_h0_from_row(t, s, s.mtp_norm_b, 0l)   // = h_pos; a reject re-seeds the draft head from it
    mm_b_f(s, s.mtp_logits_b, t, cls_fmt, t.wcls_off, s.mtp_norm_b, dim, vocab, npos)
    // mirror the plain classifier tail exactly on EVERY row — the walk judges each row of the batch, and `truth` must match plain decode BY CONSTRUCTION
    if (c.final_logit_softcap > 0.0) {
        softcap4(s.mtp_logits_b, npos * vocab, c.final_logit_softcap)
    }
    for (id in t.suppress) {
        for (p in range64(npos)) {
            s.mtp_logits_b[p * vocab + id] = -1.0e30
        }
    }
    copy_floats(s.mtp_logits_b, 0l, s.mtp_logits, 0l, vocab)
    copy_floats(s.mtp_logits_b, (npos - 1l) * vocab, s.logits, 0l, vocab)
}

// Write the draft head's IN-CHUNK KV rows for a just-prefilled [start_pos, start_pos+npos) window.
// Rows start_pos..start_pos+npos-2 ride one batched eh_proj GEMM + the arch's blocks at l = n_layers.
// x_b is saved/restored around the pass: post-prefill contents are load-bearing for mtp_verify_row0.
def private mtp_prefill_warm(t : Model; var s : Session; tokens : array<int64>; npos, start_pos : int64) {
    let c = t.config
    let dim = c.dim
    if (npos > 1l) {
        s.mtp_xb_save |> overwrite_resize(npos * dim)
        copy_floats(s.x_b, 0l, s.mtp_xb_save, 0l, npos * dim)
        if (c.hyper_conn) {
            // hc cat rows a position, one eh_proj GEMM lands the draft's wide rows 0..npos-2 over the trunk's (saved first)
            let hcd = hc_dim(c)
            let nh = c.hc_count
            s.mtp_hc_save |> overwrite_resize(npos * hcd)
            copy_floats(s.hc_res_b, 0l, s.mtp_hc_save, 0l, npos * hcd)
            let rows = (npos - 1l) * nh
            s.mtp_cat_b |> overwrite_resize(rows * 2l * dim)
            for (p in range64(npos - 1l)) {
                embed_row(t, tokens[p + 1l], unsafe(addr(s.x[0])))
                rms_at(s.xb, t, t.mtp_enorm_off, s.x, dim)
                mtp_cat_streams(t, s, s.mtp_cat_b, p * nh * 2l * dim, s.mtp_hc_save, p * hcd)
            }
            mtp_rows_scratch(s, rows, 2l * dim)
            mm_b_f(s, s.hc_res_b, t, t.mtp_ehproj_fmt, t.mtp_ehproj_off, s.mtp_cat_b, 2l * dim, dim, rows)
        } else {
            s.mtp_cat_b |> overwrite_resize((npos - 1l) * 2l * dim)
            for (p in range64(npos - 1l)) {
                embed_row(t, tokens[p + 1l], unsafe(addr(s.x[0])))
                rms_at(s.xb, t, t.mtp_enorm_off, s.x, dim)
                copy_floats(s.xb, 0l, s.mtp_cat_b, p * 2l * dim, dim)
                if (mtp_carry_pre(c)) {   //! the head's hnorm over the residual row itself
                    rms_at(s.xb, t, t.mtp_hnorm_off, s.x_b, p * dim, dim)
                } else {
                    rms_at(s.xb, t, t.rms_final_off, s.x_b, p * dim, dim)   // h_{start_pos+p}
                    copy_floats(s.xb, 0l, s.x, 0l, dim)
                    rms_at(s.xb, t, t.mtp_hnorm_off, s.x, dim)
                }
                copy_floats(s.xb, 0l, s.mtp_cat_b, p * 2l * dim + dim, dim)
            }
            mm_b_f(s, s.x_b, t, t.mtp_ehproj_fmt, t.mtp_ehproj_off, s.mtp_cat_b, 2l * dim, dim, npos - 1l)
        }
        hybrid_rows_alloc(c, s, npos)   // the block below is a CPU layer whatever ran the stack
        t.blocks.attn_prefill(t, s, c.n_layers, npos - 1l, start_pos)   // the warm's product is the head's K/V rows alone: no FFN, its rows would die under the restore
        copy_floats(s.mtp_xb_save, 0l, s.x_b, 0l, npos * dim)
        if (c.hyper_conn) {
            copy_floats(s.mtp_hc_save, 0l, s.hc_res_b, 0l, npos * hc_dim(c))
        }
    }
    // SEAM row start_pos-1 is written by forward_prefill BEFORE the trunk body, so it can't be done here
}

[cold_path]   //! the CPU round's fail-closed exit: a prefill driver served its verify window
def private mtp_verify_served_panic {
    panic("dasLLAMA: the `{g_prefill_override_name}` prefill driver served a speculative verify window; the CPU round cannot read its rows - run without --mtp or on the CPU rails")
}

def private mtp_verify_seated_save_carry(t : Model; var s : Session) : bool {
    return false if (!mtp_seated(t, g_mtp_verify_overrides))
    let hd = mtp_h_dim(t.config)
    s.mtp_xb_save |> overwrite_resize(hd)
    copy_floats(s.mtp_h, 0l, s.mtp_xb_save, 0l, hd)
    return true
}

def private mtp_snapshot_timed(var s : Session) {
    let ts_snap = prof_ticks()
    mtp_state_snapshot(s)
    prof_add("mtp.snapshot", ts_snap)
}

var private g_mtp_verify_window_uid : uint64   //! the session whose CPU verify's two-row prefill is in flight (0: none)

//! `s`'s CPU verify's two-row prefill is in flight: a prefill driver that homes the head declines the call, since the round reads
//! the rows back on the host. The window is the session's, so a panic inside it strands the window on that session alone
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-window")]
def mtp_verify_window_active(s : Session) : bool => g_mtp_verify_window_uid != 0ul && s.uid == g_mtp_verify_window_uid

[cold_path]   //! the round's fail-closed exit: the verify seat served, and the rollback seat behind it declined
def private mtp_rollback_declined_panic {
    panic("dasLLAMA: the `{g_decode_override_name}` rollback seat declined a reject after its verify seat served the round - no snapshot holds the recurrent state; engine bug")
}

var private g_mtp_joint : MtpRoundGather   //! the streams of a tick's joint NextN round

let MTP_JOINT_ROWS = 16l   //! the rows a tick's joint verify carries over its streams: a stream's share of them bounds its drafts

//! a stream's drafts for the tick's joint round, within `row_cap` rows, in `mtp_vbatch[1..]`; 0 = the stream takes its own round
def private mtp_joint_open(t : Model; var s : Session; tok, k_req, row_cap : int64) : int64 {
    let c = t.config
    let blockd = mtp_block_attached(t)
    return 0l if ((!blockd && (c.n_layer_nextn <= 0l || mtp_drafts_sampled(s))) || !s.pick_asked || mtp_walk_samples(s) || mtp_reject_forced(s))
    var k = mtp_depth_for(s, blockd ? mtp_block_depth(k_req) : clamp(k_req, 1l, MTP_MAX_ROWS - 1l))
    let cap = mtp_verify_rows_cap(t)
    if (cap > 1l) {
        k = min(k, cap - 1l)
    }
    let pos = s.n_past
    k = min(min(k, row_cap - 1l), c.seq_len - pos - 1l)
    if (blockd) {
        return 0l if (k < 1l || !mtp_block_seat_serves(t, s))
        mtp_round_begin(s)
        mtp_block_prepare(s, c)
        mtp_verify_seated_save_carry(t, s)
        if (long_length(s.mtp_vbatch) < MTP_MAX_ROWS) {
            s.mtp_vbatch |> reserve_resize(MTP_MAX_ROWS)   // nolint:PERF026,LINT019 — once per session
        }
        s.mtp_vbatch[0] = tok
        let landed = max(mtp_block_draft_landed(t, s, tok, pos, k), 0l)
        s.mtp_drafted += landed
        return landed
    }
    return 0l if (k < 1l || mtp_round_cold_host(t, s, pos, k, mtp_h_dim(c)) || !empty(mtp_round_cold_seat(t, s, pos, k)))
    mtp_round_begin(s)
    mtp_verify_seated_save_carry(t, s)
    if (long_length(s.mtp_vbatch) < MTP_MAX_ROWS) {
        s.mtp_vbatch |> reserve_resize(MTP_MAX_ROWS)   // nolint:PERF026,LINT019 — once per session
    }
    s.mtp_vbatch[0] = tok
    let chain_min_p = mtp_round_chain_min_p(t, false)
    var drafted = 0l
    var prev = tok
    while (drafted < k) {
        let d = mtp_draft(t, s, prev, pos - 1l + drafted, chain_min_p <= 0.0)
        drafted++
        s.mtp_vbatch[drafted] = d
        prev = d
        break if (drafted < k && chain_min_p > 0.0 && mtp_draft_prob(s, d, drafted - 1l, false) < chain_min_p)
    }
    s.mtp_drafted += drafted
    return drafted
}

//! a joint-round stream's walk, rollback and commit after the verify; returns its accepted drafts
def private mtp_joint_close(t : Model; var s : Session; tok, pos, drafted : int64; served : bool) : int64 {
    let vocab = t.config.vocab_size
    let ts_walk = prof_ticks()
    let a = mtp_accept_walk(s, drafted, vocab, $(row : int64) : int64 => mtp_row_truth(s, served, row, vocab), served)
    prof_add("mtp.walk", ts_walk)
    if (served) {
        land_pick(s, s.mtp_picks[a])
    }
    if (a < drafted) {
        mtp_round_reject(t, s, tok, pos, a, served)
    }
    mtp_round_commit_host(s, pos, drafted, a)
    mtp_block_commit(t, s, pos, a + 1l)
    return a
}

//! returns the streams the joint verify carried, 0 where the seat passed the tick
[hot_path, arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-tick-streams")]   // per tick of several streams
def private mtp_joint_rounds(t : Model; var sessions : array<Session?>; toks : array<int64>; k : int64; var acc : array<int64>) : int64 {
    let n = long_length(sessions)
    var g & = unsafe(g_mtp_joint)
    g.sessions |> clear()
    g.idx |> clear()
    g.pos |> clear()
    g.nr |> clear()
    let ts_draft = prof_ticks()
    for (i in range64(n)) {
        var s & = unsafe(*sessions[i])
        acc[i] = -1l
        let pos = s.n_past
        let drafted = mtp_joint_open(t, s, toks[i], k, max(MTP_JOINT_ROWS / n, 2l))
        if (drafted > 0l) {
            g.sessions |> push(sessions[i])   // nolint:PERF026,LINT019 — grows to the tick's streams once
            g.idx |> push(i)   // nolint:PERF026,LINT019 — as the handles
            g.pos |> push(pos)   // nolint:PERF026,LINT019 — as the handles
            g.nr |> push(drafted + 1l)   // nolint:PERF026,LINT019 — as the handles
        }
    }
    prof_add("mtp.draft", ts_draft)
    let ng = long_length(g.sessions)
    var joint = false
    if (ng > 1l) {
        for (gi in range64(ng)) {
            sel_reset(*g.sessions[gi])
        }
        let ts_seat = prof_ticks()
        joint = invoke(g_mtp_verify_groups_overrides[g_decode_override_name], t, g.sessions, g.pos, g.nr, true)   // nolint:PERF026 — mtp_seated holds key_exists, so the index cannot insert
        prof_add("mtp.verify", ts_seat)
    }
    for (gi in range64(ng)) {
        var s & = unsafe(*g.sessions[gi])
        let i = g.idx[gi]
        let served = joint || mtp_verify_rows(t, s, true, g.nr[gi], g.pos[gi], true)
        acc[i] = mtp_joint_close(t, s, toks[i], g.pos[gi], g.nr[gi] - 1l, served)
    }
    for (i in range64(n)) {
        if (acc[i] < 0l) {
            acc[i] = mtp_spec_round_k(t, *sessions[i], toks[i], k)
        }
    }
    g.sessions |> clear()   // borrowed handles: cleared, never deleted
    return joint ? ng : 0l
}

var private @scratch g_round1_s : array<Session?>   //! one stream's round through the assistant seams' rounds
var private @scratch g_round1_tok : array<int64>
var private @scratch g_round1_acc : array<int64>

//! every stream's speculative step: the attached drafter's rounds, else each stream through its own round;
//! `accepted[i]` counts stream i's accepted drafts (in its `mtp_vbatch[1..]`); returns the streams the drafter's joint verify carried
[hot_path, arch(at="../ARCHITECTURE_GPU_MTP_ASSISTANT.md#assistant-drafter-rounds")]   // the per-step entry the scheduler re-enters once per tick
def mtp_spec_eval_batch(t : Model; var sessions : array<Session?>; toks : array<int64>; var accepted : array<int64>) : int64 {
    let n = long_length(sessions)
    for (i in range64(n)) {
        sel_reset(*sessions[i])
    }
    if (mtp_assistant_attached(t)) {
        return mtp_assistant_rounds(t, sessions, toks, get_mtp_depth(), accepted)
    }
    if (n > 0l && mtp_block_joint(t, sessions)) {
        return invoke(g_mtp_block_rounds[g_decode_override_name].rounds, t, sessions, toks, mtp_block_depth(get_mtp_depth()), accepted)   // nolint:PERF026 — mtp_block_joint holds key_exists
    }
    accepted |> resize(n)   // nolint:PERF026 — the caller's reused per-stream row: it grows to the stream count once and keeps its capacity
    let k = get_mtp_depth()
    if (n > 1l && mtp_seated(t, g_mtp_verify_groups_overrides)) {
        return mtp_joint_rounds(t, sessions, toks, k, accepted)
    }
    for (i in range64(n)) {
        accepted[i] = mtp_spec_round_k(t, *sessions[i], toks[i], k)
    }
    return 0l
}

//! one stream's `n` rows (`mtp_vbatch[0 .. n)`) at `pos` on the active home's verify seat, for a joint round whose joint verify
//! declined: its rows' logits and picks landed as the round's own verify lands them
def mtp_block_verify_alone(t : Model; var s : Session; n, pos : int64) : bool
    => mtp_verify_rows(t, s, mtp_seated(t, g_mtp_verify_overrides), n, pos, false)

//! ... and that verify's reject after `a` accepted drafts
def mtp_block_rollback_alone(t : Model; var s : Session; pos, a : int64) : bool
    => t.config.recr_mask == 0ul || mtp_rollback_served(t, s, pos, a)

//! A round's depth for `s`: the round's `k` under the session's cap (`Session.mtp_depth_cap`, 0 = none)
def mtp_depth_for(s : Session; k : int64) : int64 => s.mtp_depth_cap > 0l ? min(k, s.mtp_depth_cap) : k

[cold_path]   //! the round's fail-closed exit: a pick ask beside a sampled walk
def private mtp_pick_ask_sampled_panic {
    panic("dasLLAMA: the speculative round was asked for a pick (Session.pick_asked) by a caller whose spec_params sample - a pick ask is a bare argmax's alone; engine bug")
}

//! One greedy self-speculative eval step: evals `tok`, drafting one token ahead with the NextN head and verifying with a 2-row
//! batched trunk forward. On accept, `accepted` is the draft and `s.logits` holds the second position's; else one position, plain-eval
//! semantics. Under the caller's pick ask (`Session.pick_asked`) a served verify seat lands no logits: the next token is published as a pick for sample_. Requires [[set_mtp_spec]] ON.
[hot_path]   // the per-round entry: the draft, the verify, the walk and the reject all run under it
def mtp_spec_eval(t : Model; var s : Session; tok : int64; var accepted : int64&) : bool {
    let c = t.config
    mtp_head_left_refusal(t)
    let pos = s.n_past
    mtp_round_begin(s)
    // pos < 1: nothing evaled yet — the zero-init mtp_h_pos1 sentinel COLLIDES with pos == 0
    // (0 != 0 would pass the cold check and draft at row -1), so gate it explicitly
    if (c.n_layer_nextn <= 0l || pos < 1l || s.mtp_h_pos1 != pos
            || pos + 2l > c.seq_len || !empty(mtp_round_cold_seat(t, s, pos, 1l))) {
        forward(t, s, tok, pos)   // plain step (forward re-stashes the handoff for the next tick)
        s.n_past = pos + 1l
        return false
    }
    let sampled = mtp_walk_samples(s)
    let asked = s.pick_asked
    if (asked && sampled) {
        mtp_pick_ask_sampled_panic()
    }
    let seated = mtp_verify_seated_save_carry(t, s)
    // draft x_{pos+1} from (h_{pos-1}, tok) at row pos-1 (rewrites that row's draft KV in place)
    let ts_draft = prof_ticks()
    var d = mtp_draft(t, s, tok, pos - 1l, !sampled)
    s.mtp_drafted++
    prof_add("mtp.draft", ts_draft)
    // batched verify: trunk over [tok@pos, d@pos+1] — weights stream once for both rows; the
    // warm inside this prefill writes the head's row pos = (h_pos, d), which doubles as the
    // accept-path backfill (a reject leaves it stale; the next draft at that row rewrites it)
    s.mtp_vbatch[0] = tok
    s.mtp_vbatch[1] = d
    let served = mtp_verify_rows(t, s, seated, 2l, pos, asked)
    d = s.mtp_vbatch[1]   //! a verify seat that drafts on the device inside its own command (Metal's one-command-buffer round) writes the draft here at its join
    let landed_picks_only = served && asked
    let ts_walk = prof_ticks()
    var hit = false
    if (sampled) {
        s.mtp_logits_b |> overwrite_resize(2l * c.vocab_size)
        copy_floats(s.mtp_logits, 0l, s.mtp_logits_b, 0l, c.vocab_size)
        copy_floats(s.logits, 0l, s.mtp_logits_b, c.vocab_size, c.vocab_size)
        hit = mtp_walk_by_accept(s, 1l, c.vocab_size) == 1l
    } else {
        let truth = served ? s.mtp_picks[0] : parallel_argmax(s.mtp_logits, c.vocab_size)
        hit = truth == d && !mtp_reject_forced(s)
    }
    prof_add("mtp.walk", ts_walk)
    mtp_pos_note(1l, hit ? 1l : 0l)
    if (hit) {
        s.mtp_accepted++
        accepted = d
        s.n_past = pos + 2l
        if (landed_picks_only) {
            land_pick(s, s.mtp_picks[1])
        }
        return true
    }
    if (landed_picks_only) {   //! the depth-1 walk lands nothing itself: row 0's pick, else its logits, is the step's
        land_pick(s, s.mtp_picks[0])
    } else {
        copy_floats(s.mtp_logits, 0l, s.logits, 0l, c.vocab_size)
    }
    mtp_round_reject(t, s, tok, pos, 0l, served)
    s.mtp_h_pos1 = pos + 1l
    s.n_past = pos + 1l
    return false
}

let MTP_HC_CHAIN_MIN_P = 0.5   //! the chain cut a greedy round over a hyper-connection trunk of routed experts runs where none is set (`mtp_round_chain_min_p`)

var private g_mtp_chain_min_p = clamp(g_env_engine.mtp_chain_min_p, 0.0, 1.0)
var private g_mtp_chain_min_p_set = g_env_engine.mtp_chain_min_p != 0.0   //! a cut the environment or a caller set stands; unset, a trunk runs its own default

//! 0 = off: the depth alone decides
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-accept-modes")]
def set_mtp_chain_min_p(p : float) {
    g_mtp_chain_min_p = clamp(p, 0.0, 1.0)
    g_mtp_chain_min_p_set = true
    if (p != g_mtp_chain_min_p) {
        to_log(LOG_WARNING, "dasLLAMA: set_mtp_chain_min_p({p}) clamped to {g_mtp_chain_min_p} - a probability floor sits in [0, 1]\n")
    }
    to_log(LOG_INFO, "dasLLAMA: set_mtp_chain_min_p({g_mtp_chain_min_p}) - {g_mtp_chain_min_p > 0.0 ? "the k-deep round stops drafting at the first draft the head holds under the floor" : "the depth alone decides the round's drafts"}\n")
}

def get_mtp_chain_min_p() : float => g_mtp_chain_min_p

//! What `set_mtp_chain_min_p` left: whether a cut stands, and the cut
struct MtpChainCutPin {
    pinned : bool
    cut : float
}

//! The pin a caller that sets the cut puts back through `restore_mtp_chain_min_p`
def mtp_chain_min_p_pin : MtpChainCutPin => MtpChainCutPin(pinned = g_mtp_chain_min_p_set, cut = g_mtp_chain_min_p)

def restore_mtp_chain_min_p(pin : MtpChainCutPin) {
    g_mtp_chain_min_p = pin.cut
    g_mtp_chain_min_p_set = pin.pinned
}

//! a hyper-connection trunk of routed experts: each verify row of a round pays its own experts
def hc_routed_trunk(t : Model) : bool => t.config.hc_count > 0l && t.config.n_expert > 0l

[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-accept-modes")]
def mtp_round_chain_min_p(t : Model; drafts_sampled : bool) : float {
    return g_mtp_chain_min_p if (g_mtp_chain_min_p_set)
    return !drafts_sampled && hc_routed_trunk(t) ? MTP_HC_CHAIN_MIN_P : 0.0
}

//! `id`'s probability under the selection landed for row `row` of `s`'s step, at the stream's temperature; 0 where `id` is not a survivor
def sel_token_prob(s : Session; row, id : int64) : float {
    let r = sel_row_of(s, row)
    let temp = deref(s.spec_params).temp
    let inv = temp > 0.0 ? 1.0 / temp : 1.0
    unsafe {
        let mx = uint_bits_to_float(g_sel_landing.hdr[r * SEL_HDR + SEL_HDR_MAX])
        let den = uint_bits_to_float(g_sel_landing.hdr[r * SEL_HDR + SEL_HDR_DEN])
        for (j in range64(int64(g_sel_landing.hdr[r * SEL_HDR + SEL_HDR_COUNT]))) {
            return exp(max((g_sel_landing.vals[r * g_sel_landing.cap + j] - mx) * inv, -80.0)) / den if (int64(g_sel_landing.ids[r * g_sel_landing.cap + j]) == id)
        }
    }
    return 0.0
}

//! q[id] off draft row `qi`'s record ([[MtpDraftDrawFn]]), 0 where the row does not hold `id`
def mtp_q_of(s : Session; qi, id : int64) : float {
    let base = qi * MTP_Q_CAP
    for (j in range64(s.mtp_qn[qi])) {
        return s.mtp_q[base + j].v if (s.mtp_q[base + j].id == id)
    }
    return 0.0
}

//! the draft head's probability of draft `d` of draft row `qi` for the chain cut: a sampled draft's q (the draw consumed the head's row), else the
//! landed selection's probability where the draft command landed one, else the head's own softmax
def private mtp_draft_prob(s : Session; d, qi : int64; sampled : bool) : float {
    return mtp_q_of(s, qi, d) if (sampled)
    return sel_landed(s, 0l) ? sel_token_prob(s, 0l, d) : token_prob(s.logits, d)
}

//! the greedy truth for verify row `row`: the seat's landed pick, else the argmax of the row's landed logits
def private mtp_row_truth(s : Session; served : bool; row, vocab : int64) : int64 {
    return s.mtp_picks[row] if (served)
    unsafe {
        return parallel_argmax(addr(s.mtp_logits_b[row * vocab]), vocab)
    }
}

//! the round's verify over its `n` rows at `pos`: the seat where it serves (true), else the CPU prefill with the batched
//! classifier landing every row's logits (false); the recurrent state snapshotted wherever no rollback seat covers the reject
def private mtp_verify_rows(t : Model; var s : Session; seated : bool; n, pos : int64; pick_only : bool) : bool {
    sel_reset(s)
    let recurrent = t.config.recr_mask != 0ul
    var snapped = false
    if (recurrent && !(seated && mtp_seated(t, g_mtp_rollback_overrides))) {
        mtp_snapshot_timed(s)
        snapped = true
    }
    if (seated) {
        let ts_seat = prof_ticks()
        sel_before(s, n, s.mtp_vbatch, n)
        let served = mtp_verify_served(t, s, s.mtp_vbatch, n, pos, pick_only)
        prof_add("mtp.verify", ts_seat)
        if (served) {
            sel_after(s, "verify", pos)
            return true
        }
        if (recurrent && !snapped) {
            mtp_snapshot_timed(s)
        }
    }
    mtp_block_land(s)
    let ts_verify = prof_ticks()
    let batch_cls = mtp_cls_batch_ok(t)   //! the per-row classifier serves the two-row round alone (`mtp_spec_round_k` caps the depth at 1 without the batch)
    g_mtp_verify_window_uid = s.uid
    forward_prefill(t, s, s.mtp_vbatch, n, pos, batch_cls)
    g_mtp_verify_window_uid = 0ul
    if (g_prefill_logits_done) {
        mtp_verify_served_panic()
    }
    if (batch_cls) {
        mtp_verify_logits(t, s, n)
    } else {
        verify(n == 2l, "dasLLAMA: a k-deep verify reached the per-row classifier - engine bug")
        mtp_verify_row0(t, s)
    }
    prof_add("mtp.verify", ts_verify)
    return false
}

//! the committed row's carry after a CPU verify whose rows stand (no recurrent state to put back): row `a`'s wide residual
//! under hyper-connections, its residual where the head reads the pre-norm hidden, else its normed hidden
def private mtp_cpu_row_carry(t : Model; var s : Session; a : int64) {
    let c = t.config
    if (c.hyper_conn) {
        copy_floats(s.hc_res_b, a * hc_dim(c), s.mtp_h, 0l, hc_dim(c))
    } elif (mtp_carry_pre(c)) {
        copy_floats(s.x_b, a * c.dim, s.mtp_h, 0l, c.dim)
    } else {
        copy_floats(s.mtp_norm_b, a * c.dim, s.mtp_h, 0l, c.dim)
    }
}

//! the reject at row `a` of a round whose verify `served` on the seat: the rollback seat puts the recurrent state back and
//! the carry is row a's landed hidden; with no seat the snapshot restores and rows 0..a re-run on the CPU
def private mtp_round_reject(t : Model; var s : Session; tok, pos, a : int64; served : bool) {
    let c = t.config
    var rolled = c.recr_mask == 0ul
    if (!rolled && served && mtp_seated(t, g_mtp_rollback_overrides)) {
        let ts_roll = prof_ticks()
        rolled = mtp_rollback_served(t, s, pos, a)
        prof_add("mtp.rollback", ts_roll)
        if (!rolled) {
            mtp_rollback_declined_panic()
        }
    }
    if (rolled) {
        if (served) {
            copy_floats(s.mtp_hrows, a * mtp_h_dim(c), s.mtp_h, 0l, mtp_h_dim(c))
        } else {
            mtp_cpu_row_carry(t, s, a)
        }
        return
    }
    let ts_replay = prof_ticks()
    mtp_state_restore(s)
    if (a == 0l) {
        forward(t, s, tok, pos)
    } else {
        forward_prefill(t, s, s.mtp_vbatch, a + 1l, pos)
    }
    prof_add("mtp.replay", ts_replay)
}

[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-round-one-join")]
def mtp_spec_round_k(t : Model; var s : Session; tok : int64; k_req : int64) : int64 {   // nolint:STYLE037,STYLE038 - the one round over the head's chain and the block drafter's pass
    let c = t.config
    let seated = mtp_seated(t, g_mtp_verify_overrides)
    let blockd = mtp_block_attached(t)
    let k_ask = clamp(k_req, 1l, MTP_MAX_ROWS - 1l)
    let k_block = g_mtp_depth_explicit ? min(g_mtp_block.drafts, k_ask) : min(g_mtp_block.drafts, MTP_MAX_ROWS - 1l)   //! the drafter's whole block unless a depth is set
    var k = mtp_depth_for(s, blockd ? k_block : k_ask)
    if (!seated && !mtp_cls_batch_ok(t)) {
        k = 1l   //! the per-row CPU classifier lands row 0 and the last row alone
    }
    if (seated) {
        let cap = mtp_verify_rows_cap(t)
        if (cap > 1l) {
            k = min(k, cap - 1l)
        }
    }
    k = min(k, c.seq_len - s.n_past - 1l)
    let drafts_sampled = !blockd && mtp_drafts_sampled(s) && (seated || mtp_cls_batch_ok(t))
    if (k <= 1l && !(k == 1l && drafts_sampled) && !blockd) {
        var d = 0l
        return mtp_spec_eval(t, s, tok, d) ? 1l : 0l
    }
    mtp_head_left_refusal(t)   //! the one-row round above refuses inside mtp_spec_eval
    let pos = s.n_past
    mtp_round_begin(s)
    if (blockd && seated && !mtp_block_seat_serves(t, s)) {   //! the seat declines the trunk's shape and no joint verify took the round
        forward(t, s, tok, pos)
        s.n_past = pos + 1l
        return 0l
    }
    if (blockd) {
        mtp_block_prepare(s, c)
    } elif (c.n_layer_nextn <= 0l || mtp_round_cold_host(t, s, pos, k, mtp_h_dim(c)) || !empty(mtp_round_cold_seat(t, s, pos, k))) {
        forward(t, s, tok, pos)
        s.n_past = pos + 1l
        return 0l
    }
    let sampled = mtp_walk_samples(s)
    let asked = s.pick_asked
    if (asked && sampled) {
        mtp_pick_ask_sampled_panic()
    }
    mtp_verify_seated_save_carry(t, s)
    let vocab = c.vocab_size
    let ts_draft = prof_ticks()
    if (long_length(s.mtp_vbatch) < MTP_MAX_ROWS) {
        s.mtp_vbatch |> reserve_resize(MTP_MAX_ROWS)   // nolint:PERF026,LINT019 — fires from the [hot_path] round's compile; once per session
    }
    s.mtp_vbatch[0] = tok
    let chain_min_p = mtp_round_chain_min_p(t, drafts_sampled)
    var drafted = 0l
    if (blockd) {
        drafted = k <= 0l ? 0l : invoke(g_mtp_block.draft, t, s, tok, pos, k, false)
        if (drafted <= 0l) {   //! the drafter's context does not reach this position: the plain step, which commits its row
            prof_add("mtp.draft", ts_draft)
            forward(t, s, tok, pos)
            s.n_past = pos + 1l
            return 0l
        }
    }
    var prev = tok
    let n0 = length(s.recent)
    while (drafted < k && !blockd) {
        var d = mtp_draft(t, s, prev, pos - 1l + drafted, !sampled && chain_min_p <= 0.0)
        if (drafts_sampled) {   //! the head's own draw, its earlier drafts in the penalty window as the walk will see them
            d = mtp_draft_sample(s, s.logits, vocab, drafted)
            s.recent |> push(d)   // nolint:PERF026,LINT019 — fires from the [hot_path] round's compile; the window grows by the round's k at most and shrinks back below
        }
        drafted++
        s.mtp_vbatch[drafted] = d
        prev = d
        break if (drafted < k && chain_min_p > 0.0 && mtp_draft_prob(s, d, drafted - 1l, drafts_sampled) < chain_min_p)
    }
    s.recent |> resize(n0)   // nolint:PERF026,LINT019 — fires from the [hot_path] round's compile; back to the caller's window
    s.mtp_drafted += drafted
    prof_add("mtp.draft", ts_draft)
    g_mtp_accept_asked = blockd && !sampled && !mtp_reject_forced(s) && (s.spec_stops == null || empty(*s.spec_stops))
    g_mtp_accept_walk_asked = blockd && !sampled && !mtp_reject_forced(s)
    g_mtp_accept_landed = -1l
    let served = mtp_verify_rows(t, s, seated, drafted + 1l, pos, asked)
    g_mtp_accept_asked = false
    g_mtp_accept_walk_asked = false
    if (blockd) {
        mtp_block_land(s)
    }
    let landed_picks_only = served && asked
    let seat_a = served ? g_mtp_accept_landed : -1l
    let ts_walk = prof_ticks()
    let walk_k = mtp_reject_forced(s) ? 0l : drafted
    let a = mtp_accept_walk(s, walk_k, vocab, $(row : int64) : int64 => mtp_row_truth(s, served, row, vocab), landed_picks_only || seat_a >= 0l)
    verify(seat_a < 0l || a == seat_a, "dasLLAMA: the verify seat's accepted count differs from the walk's over the same picks - engine bug")
    prof_add("mtp.walk", ts_walk)
    if (landed_picks_only) {
        land_pick(s, s.mtp_picks[a])
    }
    if (a < drafted) {
        mtp_round_reject(t, s, tok, pos, a, served)
    }
    mtp_round_commit_host(s, pos, drafted, a)
    if (blockd) {
        invoke(g_mtp_block.commit, s, pos, a + 1l)   //! the verify's rows 0 .. a stand as the context's next positions
    }
    return a
}

//! a block drafter's round on a trunk with no NextN head: the rows the verify and the reject land - the committed row's
//! carry, the draft head's seed, row 0's logits - sized once, as a NextN session sizes them at its start
def mtp_block_prepare(var s : Session; c : Config) {
    let hd = mtp_h_dim(c)
    if (long_length(s.mtp_h) < hd) {
        s.mtp_h |> reserve_resize(hd)   // nolint:PERF026,LINT019 — once per session
        s.mtp_h0 |> reserve_resize(hd)   // nolint:PERF026,LINT019 — once per session
    }
    if (long_length(s.mtp_logits) < c.vocab_size) {
        s.mtp_logits |> reserve_resize(c.vocab_size)   // nolint:PERF026,LINT019 — once per session
    }
}

//! Greedy decode with MTP/NextN self-speculation at the configured depth (set_mtp_depth). Mirrors
//! generate()'s contract (echo + greedy continuation, `total` ids) and is OUTPUT-INVARIANT vs plain
//! greedy decode — the drafts only decide how many tokens a round commits. Accept telemetry in the out params.
def generate_mtp_greedy(t : Model; var s : Session; prompt : array<int64>; total : int64;
                        var n_drafted, n_accepted : int64&) : array<int64> {
    let c = t.config
    verify(c.n_layer_nextn > 0l || mtp_block_attached(t), "dasLLAMA: the speculative walk needs a NextN head or a block drafter")
    let np = long_length(prompt)
    var ids : array<int64>
    if (total <= 0l || np <= 0l) {
        return <- ids
    }
    ids |> reserve(total)
    for (i in range64(1l, np)) {   // generate()'s echo convention (incl. budget + BOS delimiter)
        if (long_length(ids) >= total || prompt[i] == 1l) {
            return <- ids
        }
        ids |> push(prompt[i])
    }
    // this API is explicit spec — force the engine gate on (the prompt prefill's warm and the
    // verify batches inside mtp_spec_eval both key off it), restore on the way out
    let prev_spec = g_mtp_spec
    g_mtp_spec = true
    forward_prefill(t, s, prompt, np, 0l)   // trunk prefill + head warm; stashes h_{np-1}
    s.n_past = np
    var tok = parallel_argmax(s.logits, c.vocab_size)
    let d0 = s.mtp_drafted
    let a0 = s.mtp_accepted
    while (long_length(ids) < total) {
        break if (tok == 1l)   // BOS delimits sequences (generate()'s contract)
        ids |> push(tok)
        break if (long_length(ids) >= total)
        let a = mtp_spec_round(t, s, tok)
        var stop = false
        for (i in range64(a)) {
            let acc = s.mtp_vbatch[i + 1l]
            if (acc == 1l || long_length(ids) >= total) {   // BOS: generate() stops before emitting it — mirror that
                stop = true
                break
            }
            ids |> push(acc)
        }
        break if (stop || long_length(ids) >= total)
        tok = parallel_argmax(s.logits, c.vocab_size)
    }
    n_drafted = s.mtp_drafted - d0
    n_accepted = s.mtp_accepted - a0
    g_mtp_spec = prev_spec
    return <- ids
}

// ----- forward section profiler (decode AND prefill feed the same buckets) -----
// Measurement is UNCONDITIONAL and negligible vs the matmuls; reset() starts a window, report() dumps it.

// Batch widths at or below this are speculative-verify shaped, so they follow the DECODE dispatch
// policy, not the prefill work threshold — see prefill_attention (upstream cuts over at n=1..3, GLM at 1).
let ATTN_NARROW_NPOS = 8l

var g_attn_par_threshold = 100_000l
// Thread the per-position activation requant (mm_b) once n × npos clears this.
var g_requant_par_threshold = 256_000l
// Thread the per-position rmsnorm once dim × npos clears this.
var g_norm_par_threshold = 256_000l
// Thread the per-position rope (q_b + k_b) once (qd + kv_dim) × npos clears this.
var g_rope_par_threshold = 100_000l
// Thread the KV-cache store once kv_dim × npos clears this (it's a memory-bound contiguous copy).
var g_kv_store_par_threshold = 256_000l
// Thread the per-position FFN activation (silu/gelu) once hidden × npos clears this. Lower than the
// memory-bound passes — each element pays a transcendental (exp/tanh), so the compute justifies threading sooner.
var g_act_par_threshold = 100_000l
// Thread the prefill's CPU embed (a dequantized row per token) once dim × npos clears this.
var g_embed_par_threshold = 64_000l

def set_attn_par_threshold(v : int64) { g_attn_par_threshold = max(v, 0l) }
def get_attn_par_threshold() : int64 => g_attn_par_threshold
def set_requant_par_threshold(v : int64) { g_requant_par_threshold = max(v, 0l) }
def get_requant_par_threshold() : int64 => g_requant_par_threshold
def set_norm_par_threshold(v : int64) { g_norm_par_threshold = max(v, 0l) }
def get_norm_par_threshold() : int64 => g_norm_par_threshold
def set_rope_par_threshold(v : int64) { g_rope_par_threshold = max(v, 0l) }
def get_rope_par_threshold() : int64 => g_rope_par_threshold
def set_kv_store_par_threshold(v : int64) { g_kv_store_par_threshold = max(v, 0l) }
def get_kv_store_par_threshold() : int64 => g_kv_store_par_threshold
def set_act_par_threshold(v : int64) { g_act_par_threshold = max(v, 0l) }
def get_act_par_threshold() : int64 => g_act_par_threshold
def set_embed_par_threshold(v : int64) { g_embed_par_threshold = max(v, 0l) }
def get_embed_par_threshold() : int64 => g_embed_par_threshold

// Decode attention threads work-proportionally; the M1-measured threshold knob is now owned per
// box by target_chunk_work.

// Tile dims for the flash prefill attention (Q rows × KV cols processed per GEMM tile). The flash
// per-query running max/sum use fixed arrays sized ATTN_FLASH_QT — keep that a literal 64 in sync.
let ATTN_FLASH_QT = 64l
let ATTN_FLASH_KV = 64l

var g_attn_prefill_mode = AttnPrefillMode.flash   // A/B toggle; see AttnPrefillMode (flash is fastest)

//! Select the prefill attention algorithm (default flash). See AttnPrefillMode.
def set_prefill_attn_mode(m : AttnPrefillMode) {
    g_attn_prefill_mode = m
}

//! The prefill attention algorithm currently selected.
def get_prefill_attn_mode() : AttnPrefillMode => g_attn_prefill_mode

var g_dn_prefill_mode = DnPrefillMode.chunked   // A/B toggle; see DnPrefillMode (chunked is fastest)

//! Select the deltanet prefill algorithm (default chunked). See DnPrefillMode.
def set_deltanet_prefill_mode(m : DnPrefillMode) {
    g_dn_prefill_mode = m
}

//! The deltanet prefill algorithm currently selected.
def get_deltanet_prefill_mode() : DnPrefillMode => g_dn_prefill_mode

// Fused decode chains: ONE multi-stage team dispatch per attention block and per dense-FFN block
// instead of one per matmul — team_parallel_stages replaces the per-op rendezvous with worker-side
// stage barriers. Bit-identical to per-op at ctx <= FLASH_DECODE_SLICE; deeper contexts slice (tolerance-equal).
var g_fused_decode = true

//! Select the decode dispatch shape: fused per-block stage chains (default true) vs one dispatch
//! per matmul. Bit-identical either way at ctx <= FLASH_DECODE_SLICE; deeper contexts slice the
//! fused attention stage (flash-decode) and are tolerance-equal — A/B benchmarking toggle.
def set_fused_decode(on : bool) {
    g_fused_decode = on
}

//! Whether decode uses the fused per-block stage chains.
def get_fused_decode() : bool => g_fused_decode

// test-only witness rail for the flash-decode slicing (see attention_chain_decode): when on,
// every sliced layer recomputes exact single-pass attention from the raw scores and panics past
// fp32 reassociation tolerance; the counter proves the sliced path actually ran
var g_flash_decode_check = false
var g_flash_decode_checked = 0

//! Enable the per-layer flash-decode witness check (tests only — serial recompute per layer).
def set_flash_decode_check(on : bool) {
    g_flash_decode_check = on
    g_flash_decode_checked = 0
}

//! Sliced-attention layers checked since set_flash_decode_check(true).
def get_flash_decode_check_count() : int => g_flash_decode_checked

// Prefill RoPE: when true (default) precompute the cos/sin table once per prefill and look it up;
// when false fall back to the classic per-position pow/cos/sin path. A/B toggle for benchmarking
// (the two paths are bit-identical — the table just deduplicates the transcendentals across heads/layers).
var g_use_rope_table = true

//! Select the prefill RoPE path: table lookup (default true) vs classic per-position pow/cos/sin.
def set_rope_table_mode(on : bool) {
    g_use_rope_table = on
}

//! Whether prefill RoPE uses the precomputed cos/sin table.
def get_rope_table_mode() : bool => g_use_rope_table

// FFN gate activation: when true (default) use the vectorized exp4 fused kernels (swiglu4/geglu4,
// ~2 ulp, non-bit-exact); when false the scalar libm swiglu/geglu (bit-exact reference). The oracle
// tests flip this off for their token-for-token gate; production leaves it on. Same fusion either way.
var g_act_vec = true

//! Select the FFN gate transcendental: vectorized exp4 (default true, fast, ~2 ulp) vs scalar libm
//! (bit-exact). Off is the reference path the token-for-token oracle tests pin.
def set_act_vec(on : bool) {
    g_act_vec = on
}

//! Whether the FFN gate uses the vectorized exp4 kernels.
def get_act_vec() : bool => g_act_vec

// Grouped MoE prefill: when true (default) bucket positions by selected expert and run one batched
// GEMM per touched expert; when false fall back to the per-position reference path. A/B toggle for
// benchmarking (the two paths are bit-identical — see ffn_moe_prefill_grouped).
var g_moe_grouped_prefill = true

//! Select the MoE prefill path: expert-bucketed grouped GEMMs (default true) vs the per-position
//! reference path. Bit-identical either way.
def set_moe_grouped_prefill(on : bool) {
    g_moe_grouped_prefill = on
}

// Fused expert GEMMs in grouped MoE prefill (native mx4-batch backends only): gate/up/down run as
// three region-list dispatches per layer instead of a per-expert call chain. A/B toggle;
// bit-identical either way — only the scheduling changes.
var g_moe_fused_expert_gemms = true

//! Select fused (region-list, default) vs per-expert expert GEMMs in the grouped MoE prefill on a
//! native mx4-batch backend. Bit-identical either way — A/B benchmarking toggle.
def set_moe_fused_expert_gemms(on : bool) {
    g_moe_fused_expert_gemms = on
}

//! Whether the MoE prefill uses the grouped expert-bucketed path.
def get_moe_grouped_prefill() : bool => g_moe_grouped_prefill

//! Whether the grouped MoE prefill runs its expert GEMMs fused (region-list) rather than per expert.
def get_moe_fused_expert_gemms() : bool => g_moe_fused_expert_gemms

var g_forward_prof_acc : table<string; int64>

//! Start a fresh measurement window (zero the per-section accumulators).
var g_forward_prof_disp : table<string; int64>    // parallel_for dispatches per section
var g_forward_prof_chunks : table<string; int64>   // chunks (jobs) pushed per section
var g_forward_prof_inline : table<string; int64>   // inline (non-dispatched) runs per section
var private g_forward_prof_on = false   // armed by forward_profile_reset; see prof_add
var g_prof_mark_disp = 0l
var g_prof_mark_chunks = 0l
var g_prof_mark_inline = 0l

def forward_profile_reset() {
    static_if (JOBQUE_PROFILING_ENABLED) {
        g_forward_prof_on = true
        g_forward_prof_acc |> clear()
        g_forward_prof_disp |> clear()
        g_forward_prof_chunks |> clear()
        g_forward_prof_inline |> clear()
        g_prof_mark_disp = get_disp_count()
        g_prof_mark_chunks = get_disp_chunks()
        g_prof_mark_inline = get_disp_inline()
    } else {
        // a library function must not kill the process over a usage condition (see CLAUDE.md);
        // the loud line names the fix and the report half prints the same note
        to_log(LOG_ERROR, "forward profiler needs the marker rail compiled in - rerun with JOBQUE_PROFILING=1 (or --jobque-profiling); no buckets will accumulate\n")
    }
}

// Sections are sequential and each span ends in exactly one prof_add, so the dispatch-counter
// deltas since the previous belong to `name`. Armed by forward_profile_reset — it used to run
// unconditionally: six string-keyed table ops per section, per layer, per token, always.
[cold_path]   // only reached once profiling is armed; the accumulate IS the cost of measuring
def private prof_add_armed(name : string; t0 : int64) {
    let cur = g_forward_prof_acc?[name] ?? 0l
    g_forward_prof_acc[name] = cur + get_time_nsec(t0) / 1000l
    let dc = get_disp_count()
    let ch = get_disp_chunks()
    let il = get_disp_inline()
    g_forward_prof_disp[name] = (g_forward_prof_disp?[name] ?? 0l) + (dc - g_prof_mark_disp)
    g_forward_prof_chunks[name] = (g_forward_prof_chunks?[name] ?? 0l) + (ch - g_prof_mark_chunks)
    g_forward_prof_inline[name] = (g_forward_prof_inline?[name] ?? 0l) + (il - g_prof_mark_inline)
    g_prof_mark_disp = dc
    g_prof_mark_chunks = ch
    g_prof_mark_inline = il
}

//! Section-stopwatch start for `prof_add` — a real clock only when the profiling rail is compiled
//! in (`JOBQUE_PROFILING=1` / `--jobque-profiling`); otherwise it folds to a constant and the
//! whole start/accumulate pair erases under -jit.
def prof_ticks() : int64 {
    static_if (JOBQUE_PROFILING_ENABLED) {
        return ref_time_ticks()
    } else {
        return 0l
    }
}

def prof_add(name : string; t0 : int64) {   // nolint:LINT012,LINT019 — args only read when JOBQUE_PROFILING_ENABLED compiles the body in
    static_if (JOBQUE_PROFILING_ENABLED) {
        return if (!g_forward_prof_on)
        prof_add_armed(name, t0)
    }
}

//! The accumulated time (us) for one section since the last reset (0 if the section never ran).
def forward_profile_get(name : string) : int64 => g_forward_prof_acc?[name] ?? 0l

//! Print the accumulated per-section times (us) since the last reset.
def forward_profile_report() {
    static_if (!JOBQUE_PROFILING_ENABLED) {
        to_log(LOG_INFO, "forward profile: the marker rail is not compiled in (JOBQUE_PROFILING=1)\n")
        return
    }
    var total = 0l
    for (v in values(g_forward_prof_acc)) {
        total += v
    }
    to_log(LOG_INFO, "=== forward profile (us | % | dispatches | chunks | inline-runs; prefill + decode share the buckets) ===\n")
    for (k, v in keys(g_forward_prof_acc), values(g_forward_prof_acc)) {
        let dd = g_forward_prof_disp?[k] ?? 0l
        let cc = g_forward_prof_chunks?[k] ?? 0l
        let ii = g_forward_prof_inline?[k] ?? 0l
        to_log(LOG_INFO, "  {k}: {v} ({100l * v / max(total, 1l)}%) | disp {dd} | chunks {cc} | inline {ii}\n")
    }
    to_log(LOG_INFO, "  TOTAL: {total}\n")
    g_forward_prof_on = false   // disarm: a timed row after the window must not pay the prof_add tax
}

//! Greedy argmax over the current logits; returns the winning token id.
def argmax(s : Session; vocab : int64) : int64 {
    // team-scanned (bit-identical to serial first-wins): 151-262k vocab scan was 210-284us/token idle
    return parallel_argmax(s.logits, vocab)
}

//! Greedy decode. While still inside `prompt_tokens`, the next token is forced from the prompt;
//! otherwise it's argmax. Returns emitted IDs (prompt echo minus BOS, then continuation; stops on BOS).
def generate(t : Model; var s : Session; prompt_tokens : array<int64>; steps : int) : array<int64> {
    var ids : array<int64>
    let n_prompt = long_length(prompt_tokens)
    let nsteps = int64(steps)
    if (nsteps <= 0l || n_prompt <= 0l) {
        return <- ids
    }
    ids |> reserve(nsteps)
    // prefill the whole prompt in one batched pass (cache 0..n_prompt-1; logits at the last position)
    forward_batch(t, s, prompt_tokens, n_prompt, 0l)
    // echo prompt[1..n_prompt-1] (the forced "next" tokens while consuming the prompt), honoring
    // the step budget and the BOS delimiter
    for (q in range64(n_prompt - 1l)) {
        if (long_length(ids) >= nsteps) {
            return <- ids
        }
        let tok = prompt_tokens[q + 1l]
        if (tok == 1l) {
            return <- ids
        }
        ids |> push(tok)
    }
    // greedy continuation: sample from the last prompt position's logits, then decode one token
    // per step at the next absolute position
    if (long_length(ids) >= nsteps) {
        return <- ids
    }
    var token = argmax(s, t.config.vocab_size)
    var apos = n_prompt
    var one : array<int64>
    one |> resize(1)
    while (long_length(ids) < nsteps) {
        if (token == 1l) {  // BOS delimits sequences
            break
        }
        ids |> push(token)
        if (long_length(ids) >= nsteps) {
            break
        }
        one[0] = token
        forward_batch(t, s, one, 1l, apos)
        apos ++
        token = argmax(s, t.config.vocab_size)
    }
    return <- ids
}

// ===== Shared arch-registration surface =====
// Chat-template part builders + the default dense block set; each arch self-registers at [init].

//! Chat-template part builders (for arch registration + the chat engine). `chat_text` is literal
//! text; `chat_special` is a special-token spelling the renderer resolves to an id; `chat_content`
//! is the slot the message text fills.
def chat_text(s : string) : ChatPart => ChatPart(kind = ChatPartKind.text, s = s)
def chat_special(s : string) : ChatPart => ChatPart(kind = ChatPartKind.special, s = s)
def chat_content() : ChatPart => ChatPart(kind = ChatPartKind.content, s = "")

//! Install the ChatML turns every ``<|im_start|>`` GGUF maps to, including empty-think suppression.
//! Template resolution removes unsupported reasoning forms; suppression also requires the think
//! specials in the vocab.
def chatml_chat(var ct : ChatTemplate) {
    ct.system.parts <- [chat_special("<|im_start|>"), chat_text("system\n"), chat_content(), chat_special("<|im_end|>"), chat_text("\n")]
    ct.user.parts <- [chat_special("<|im_start|>"), chat_text("user\n"), chat_content(), chat_special("<|im_end|>"), chat_text("\n")]
    ct.assistant_open.parts <- [chat_special("<|im_start|>"), chat_text("assistant\n")]
    ct.think_suppress.parts <- [chat_special("<think>"), chat_text("\n\n"), chat_special("</think>"), chat_text("\n\n")]
    ct.think_mode = ThinkMode.symmetric   // reply-side: <think> ... </think>, thinking fine-tunes only
    ct.think_open = "<think>"
    ct.think_close = "</think>"
    // qwen vision (<|vision_start|> ... embeddings ... <|vision_end|>). Declared on the
    // SHARED ChatML shape like gemma3's on gemma_chat: a text-only vocab lacks the markers and
    // the chat layer's image_vocab_ok gate refuses the pair there.
    ct.image_pre.parts <- [chat_special("<|vision_start|>")]
    ct.image_post.parts <- [chat_special("<|vision_end|>")]
    ct.stop <- ["<|im_end|>", "<|endoftext|>"]
}

//! Install the Gemma turn set (``<start_of_turn>``/``<end_of_turn>``, BOS at conversation start,
//! no system role — the chat layer folds it into the first user turn; pair with
//! ``lcaps.system_prompt = false``). gemma4's channel-based format diverges and stays in its file.
def gemma_chat(var ct : ChatTemplate) {
    ct.add_bos = true   // BOS = <bos>
    ct.user.parts <- [chat_special("<start_of_turn>"), chat_text("user\n"), chat_content(), chat_special("<end_of_turn>"), chat_text("\n")]
    ct.assistant_open.parts <- [chat_special("<start_of_turn>"), chat_text("model\n")]
    // gemma3 vision (<start_of_image> ... 256 embeddings ... <end_of_image>). Declared on
    // the SHARED shape because template detection cannot tell gemma3 from gemma2; a text-only
    // vocab lacks the markers and the chat layer's image_vocab_ok gate refuses the pair there.
    ct.image_pre.parts <- [chat_special("<start_of_image>")]
    ct.image_post.parts <- [chat_special("<end_of_image>")]
    ct.stop <- ["<end_of_turn>", "<eos>"]
}

let private HERMES_TOOLS_PRELUDE = "# Tools\n\nYou may call one or more functions to assist with the user query.\n\nYou are provided with function signatures within <tools></tools> XML tags:\n<tools>"   //! opens the tool block of the Hermes and the Qwen4 forms
let QWEN4_EFFORT_LEAD = "Reasoning effort is set to "   //! the line a Qwen4 template opens every conversation with, ahead of the level
//! ... as a Qwen4 template spells it: the lead joined to the level, a system turn at every level. A template that carries the
//! lead inside whole sentences alone states a level only while it thinks, and is no Qwen4 template
let QWEN4_LEVEL_LINE = "'{QWEN4_EFFORT_LEAD}' + effort"

//! Install the Hermes-style tool-calling format (the Qwen2.5/Qwen3 chat template's tool block):
//! ``<tools>`` JSON definitions in the system turn, ``<tool_call>`` JSON calls in assistant
//! output, ``<tool_response>`` results riding user turns.
def hermes_tools(var ct : ChatTemplate) {
    ct.tool_mode = ToolMode.hermes
    ct.tool_sys_prelude = HERMES_TOOLS_PRELUDE
    ct.tool_sys_epilogue = "</tools>\n\nFor each function call, return a json object with function name and arguments within <tool_call></tool_call> XML tags:\n<tool_call>\n\{\"name\": <function-name>, \"arguments\": <args-json-object>}\n</tool_call>"
    ct.tool_call_open = "<tool_call>"
    ct.tool_call_close = "</tool_call>"
    ct.tool_resp_open = "<tool_response>"
    ct.tool_resp_close = "</tool_response>"
}

//! how many leading elements `a` and `b` share
def common_prefix_len(a, b : array<int64>) : int64 {
    let cap = min(long_length(a), long_length(b))
    var n = 0l
    while (n < cap && a[n] == b[n]) {
        n ++
    }
    return n
}

//! Install the Qwen3.5/3.6 tool format: the ``<tools>`` JSON definitions open the system turn AHEAD of the system text
//! under a fixed instruction, a call is ``<tool_call>\n<function=NAME>\n<parameter=K>\nvalue\n</parameter>\n</function>\n</tool_call>``,
//! results ride user turns as with Hermes, and a thinking turn's generation prompt ends in an open ``<think>`` line.
def xml_function_tools(var ct : ChatTemplate) {
    hermes_tools(ct)   // the same four markers; the mode, the instruction text and the opener differ
    ct.tool_mode = ToolMode.xml_function
    ct.tool_sys_prelude = "# Tools\n\nYou have access to the following functions:\n\n<tools>"
    ct.tool_sys_epilogue = "</tools>\n\nIf you choose to call a function ONLY reply in the following format with NO suffix:\n\n<tool_call>\n<function=example_function_name>\n<parameter=example_parameter_1>\nvalue_1\n</parameter>\n<parameter=example_parameter_2>\nThis is the value for the second parameter\nthat can span\nmultiple lines\n</parameter>\n</function>\n</tool_call>\n\n<IMPORTANT>\nReminder:\n- Function calls MUST follow the specified format: an inner <function=...></function> block must be nested within <tool_call></tool_call> XML tags\n- Required parameters MUST be specified\n- You may provide optional reasoning for your function call in natural language BEFORE the function call, but NOT after\n- If there is no function call available, answer the question like normal with your current knowledge and do not tell the user about function calls\n</IMPORTANT>"
    ct.assistant_open_think.parts <- [chat_special("<|im_start|>"), chat_text("assistant\n"), chat_special("<think>"), chat_text("\n")]
}

//! Install the Qwen4 chat form over the ChatML turns: a first system turn that states the reasoning level and carries the
//! tool block, the think block opened bare on every assistant turn (closed at once on a turn that does not think, and
//! written on every replayed turn), the Qwen3.5/3.6 call blocks tight under the content, and a tool result a turn of its own.
def qwen4_chat(var ct : ChatTemplate) {
    xml_function_tools(ct)
    ct.tool_sys_prelude = HERMES_TOOLS_PRELUDE
    ct.tool_sys_epilogue = "</tools>\n\nIf you choose to call a function, use exactly this format:\n<tool_call>\n<function=\{function-name}>\n<parameter=\{parameter-name}>\n\{parameter-value}\n</parameter>\n</function>\n</tool_call>"
    ct.tool_result.parts <- [chat_special("<|im_start|>"), chat_text("tool\n"), chat_content(), chat_text("\n"), chat_special("<|im_end|>"), chat_text("\n")]
    ct.call_tight = true
    ct.trim_replay = true
    ct.effort_lead = QWEN4_EFFORT_LEAD
    ct.default_system = ""
    ct.assistant_open_think.parts <- [chat_special("<|im_start|>"), chat_text("assistant\n"), chat_special("<think>")]
    ct.think_suppress.parts <- [chat_special("<think>"), chat_special("</think>")]
    ct.think_block_always = true
    ct.preserve_default = true
}

// ===== forward drivers (prefill, batched) =====
// The prefill/batch entry points and the shared QKV+RoPE prefix; the block kernels themselves
// live in dasllama_blocks. Bit-for-bit identical to calling forward() per position in sequence.

//! The gated-attention [q | gate] rows split per head - q at 2h*hs, gate at (2h+1)*hs of dn_qg_b into q_b and dn_qgate_b - threaded: the serial copy is an all-lane hole a layer at prefill widths.
def deinterleave_qgate_rows(var s : Session; npos, n_heads, head_size : int64) {
    let qd = n_heads * head_size
    unsafe {
        let qgp = addr < float const? >(s.dn_qg_b[0])
        var qp = addr(s.q_b[0])
        var gp = addr(s.dn_qgate_b[0])
        maybe_parallel_for(npos * qd >= g_act_par_threshold, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                for (pp in range(rb, re)) {
                    let p = int64(pp)
                    for (h in range64(n_heads)) {
                        let sb = p * 2l * qd + h * 2l * head_size
                        let db = p * qd + h * head_size
                        copy_floats(qp + db, qgp + sb, head_size)
                        copy_floats(gp + db, qgp + sb + head_size, head_size)
                    }
                }
            }
        }
    }
}

//! The gated-attention out-gate over npos rows: xb_b *= sigmoid(dn_qgate_b), threaded + exp4 - the serial scalar loop runs npos*qd libm exps, an all-lane hole a layer at prefill widths.
def sigmoid_gate_rows(var s : Session; npos, qd : int64) {
    unsafe {
        var xbp = addr(s.xb_b[0])
        let gbp = addr < float const? >(s.dn_qgate_b[0])
        let vec = g_act_vec
        maybe_parallel_for(npos * qd >= g_act_par_threshold, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            unsafe {
                let off = int64(rb) * qd
                let cnt = int64(re - rb) * qd
                if (vec) {
                    sigmoid_gate4(xbp + off, gbp + off, cnt)
                } else {
                    sigmoid_gate(xbp + off, gbp + off, cnt)
                }
            }
        }
    }
}

// attn-norm → batched QKV(+bias) → qk/v-norm → RoPE, for npos rows of x_b into q_b/k_b/v_b — the
// position-free head of the std attention block, shared by prefill and batched decode.
def attn_qkv_rope_prefix(t : Model; var s : Session; l : int64; npos : int64; start_pos : int64) {
    let c = t.config
    let dim = c.dim
    let kv_dim = layer_kv_dim(c, l)
    let head_size = layer_head_size(c, l)
    let n_heads = c.n_heads
    let n_kv_heads = layer_n_kv_heads(c, l)
    let qd = n_heads * head_size
    // a pending mrope map means the body built its per-row table — the classic path has no form for it
    let use_rope_tab = g_use_rope_table || !empty(s.mrope_pos)
    // sliding vs global attention per the arch's layer pattern (see attention_std_decode)
    let is_sliding = layer_is_sliding(c, l)
    // gemma-4 E-series shared-KV layer: project Q only, attend against the source layer's cache (loff aliases it)
    let kv_shared = t.kv_src[l] != l
    // attention rmsnorm, per position
    let ts_norm0 = prof_ticks()
    block_in_b(t, s, t.rms_att_off + l * dim, npos)
    prof_add("norm", ts_norm0)
    // batched q/k/v projections (each re-quantizes xb_b — cheap vs the matmul)
    let ts_qkv = prof_ticks()
    if (c.q_gated) {
        mm_b_f(s, s.dn_qg_b, t, fmt_at(t.wq_fmt, l), t.wq_offs[l], s.xb_b, dim, 2l * qd, npos)
        deinterleave_qgate_rows(s, npos, n_heads, head_size)
    } else {
        mm_b_f(s, s.q_b, t, fmt_at(t.wq_fmt, l), t.wq_offs[l], s.xb_b, dim, qd, npos)
    }
    if (kv_shared) {
        // E-series shared-KV layer: no K/V of its own — the source layer already filled the cache
    } else {
        mm_b_f(s, s.k_b, t, fmt_at(t.wk_fmt, l), t.wk_offs[l], s.xb_b, dim, kv_dim, npos)
        if (t.wv_offs[l] >= 0l) {
            mm_b_f(s, s.v_b, t, fmt_at(t.wv_fmt, l), t.wv_offs[l], s.xb_b, dim, kv_dim, npos)
        } elif (c.v_norm) {
            // no attn_v tensor (gemma4 global layers): V = the pre-norm K projection, fused into the weightless V-norm
            rms_batch(s.v_b, s.k_b, t, t.rms_ones_off, head_size, npos * n_kv_heads)
        } else {
            copy_floats(s.k_b, 0l, s.v_b, 0l, npos * kv_dim)
        }
    }
    if (c.attn_qkv_bias) {  // Qwen2: + bias per position before RoPE
        for (p in range64(npos)) {
            add_bias(s.q_b, p * qd, t.bq, l * qd, qd)
            add_bias(s.k_b, p * kv_dim, t.bk, l * kv_dim, kv_dim)
            add_bias(s.v_b, p * kv_dim, t.bv, l * kv_dim, kv_dim)
        }
    }
    prof_add("mm_qkv", ts_qkv)
    if (c.qk_norm) {  // Qwen3/gemma4: per-head RMSNorm on q/k before RoPE — q_b/k_b are npos*n_heads/n_kv_heads contiguous head_size rows
        let ts_qknorm = prof_ticks()
        rms_batch(s.q_b, s.q_b, t, t.rms_q_offs[l], head_size, npos * n_heads)
        if (!kv_shared) {
            rms_batch(s.k_b, s.k_b, t, t.rms_k_offs[l], head_size, npos * n_kv_heads)
        }
        prof_add("norm", ts_qknorm)
    }
    // gemma4: weightless per-head RMSNorm on V (all-ones weight); V-from-K layers already normed above
    if (c.v_norm && t.wv_offs[l] >= 0l) {
        let ts_vnorm = prof_ticks()
        rms_batch(s.v_b, s.v_b, t, t.rms_ones_off, head_size, npos * n_kv_heads)
        prof_add("norm", ts_vnorm)
    }
    // RoPE per position in place; p-RoPE arches (gemma4) apply rope_freqs factors to GLOBAL layers only
    let ts_rope = prof_ticks()
    let swa_rope = is_sliding && has_dual_rope(c)
    // shared-KV layers rope Q only (kv_dim = 0 makes the K rope a no-op; there's no K to store)
    let rope_kv = kv_shared ? 0l : kv_dim
    if (use_rope_tab) {
        if (swa_rope) {
            rope_batch_tab(s.q_b, s.k_b, s.rope_cos_swa, s.rope_sin_swa, c.rope_neox, npos, head_size, qd, rope_kv, c.rope_dim)
        } else {
            rope_batch_tab(s.q_b, s.k_b, s.rope_cos, s.rope_sin, c.rope_neox, npos, head_size, qd, rope_kv, c.rope_dim)
        }
    } else {
        let theta = swa_rope ? c.rope_freq_base_swa : c.rope_freq_base
        let fscale = swa_rope ? c.rope_freq_scale_swa : c.rope_freq_scale
        let use_ff = !(c.rope_ff_global_only && is_sliding)
        rope_batch(s.q_b, s.k_b, t, theta, fscale, start_pos + s.rope_pos_delta, npos, head_size, qd, rope_kv, use_ff, c.rope_dim)
    }
    prof_add("rope", ts_rope)
}

// out-proj(+bias, +post-norm) → residual, for npos rows of xb_b back into x_b — the position-free
// tail of the std attention block, shared by prefill and batched decode.
def attn_out_suffix(t : Model; var s : Session; l : int64; npos : int64) {
    let c = t.config
    let dim = c.dim
    let qd = c.n_heads * layer_head_size(c, l)
    // output projection (batched, qd -> dim) + optional bias + post-attn norm + residual
    let ts_wo = prof_ticks()
    if (c.q_gated) {   // gated attention: out ⊙ σ(gate) before wo, in the original basis (after any tq4 un-rotate)
        sigmoid_gate_rows(s, npos, qd)
    }
    mm_b_f(s, s.xb2_b, t, fmt_at(t.wo_fmt, l), t.wo_offs[l], s.xb_b, qd, dim, npos)
    if (c.attn_out_bias) {  // gpt-oss: + bias per position on the projected attention output
        for (p in range64(npos)) {
            add_bias(s.xb2_b, p * dim, t.bo, l * dim, dim)
        }
    }
    prof_add("mm_wo", ts_wo)
    let ts_resid0 = prof_ticks()
    if (c.pre_post_norm) {  // Gemma2: post-attention RMSNorm per position before residual
        rms_batch(s.xb2_b, s.xb2_b, t, t.rms_post_att_off + l * dim, dim, npos)
    }
    block_resid_b(t, s, s.xb2_b, npos)
    prof_add("act_resid", ts_resid0)
}

def private embed_rows(t : Model; var s : Session; tokens : array<int64>; npos : int64) {
    let dim = t.config.dim
    let tp = unsafe(addr(t))
    let tkp = unsafe(addr(tokens[0]))
    var xp = unsafe(addr(s.x_b[0]))
    let b32mr = embed_b32_mr(t)
    let q8lay = embed_q8_layout(t)
    maybe_parallel_for(dim * npos >= g_embed_par_threshold, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
        unsafe {
            for (p in range(rb, re)) {
                var dp = xp + int64(p) * dim
                embed_row(*tp, tkp[p], dp, b32mr, q8lay)
            }
        }
    }
}

// The GPU arm shared by the std and gated prefill blocks: the whole attention block (GEMMs,
// qk-norm, rope, flash-style attention, wo) as one device chain per window; norm, activation
// image, KV-store, and residual stay CPU. Numerics: GPU f32 tile accumulation — drift-class vs CPU flash.
var private @scratch g_prefill_cut_tokens : array<int64>   //! a cut prefill's call's ids

//! A prefill longer than the active override's window cap as consecutive calls of the cap's rows, the logits of the last alone
[no_alloc, no_env, no_io, arch(at="../ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-kv-region")]
def private forward_prefill_cut(t : Model; var s : Session; tokens : array<int64>; npos, start_pos, cap : int64; skip_logits : bool) {
    var off = 0l
    while (off < npos) {
        let n = min(cap, npos - off)
        g_prefill_cut_tokens |> resize(n)
        for (p in range64(n)) {
            g_prefill_cut_tokens[p] = tokens[off + p]
        }
        forward_prefill(t, s, g_prefill_cut_tokens, n, start_pos + off, skip_logits || off + n < npos)
        off += n
    }
}

[no_alloc, no_env, no_io, arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def forward_prefill(t : Model; var s : Session; tokens : array<int64>; npos, start_pos : int64; skip_logits : bool = false) {
    if (npos <= 0l) {
        return
    }
    let cap = s.keep_hidden ? 0l : prefill_window_cap(t)   //! a window that keeps its hidden rows is an output-only one: it stores none
    if (cap > 0l && npos > cap) {
        forward_prefill_cut(t, s, tokens, npos, start_pos, cap, skip_logits)
        return
    }
    device_session_gate(t, s, "a prefill")
    sel_reset(s)
    if (!empty(s.dn_stops)) {
        dn_capture_begin(s, tokens, npos, start_pos)
    }
    forward_prefill_head(t, s, tokens, npos, start_pos)
    forward_prefill_body(t, s, npos, start_pos, skip_logits)
    forward_prefill_warm(t, s, tokens, npos, start_pos)
    if (!empty(s.dn_captures)) {
        dn_capture_check(s)
    }
}

[no_alloc, no_env, no_io, arch(at="../ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-segments")]
def forward_prefill_segments(t : Model; var segs : array<PrefillSeg>; toks : array<array<int64>>; skip_logits : bool = false) {
    for (i in range64(long_length(segs))) {   // nolint:PERF018 - by index: a failure by name inside a `for` over `segs` would leave it locked for good
        var sg = segs[i]
        kv_capacity_check(t, sg.npos, sg.start_pos)
        if (!empty(sg.s.dn_stops)) {
            dn_capture_begin(*sg.s, toks[sg.toki], sg.npos, sg.start_pos)
        }
        forward_prefill_head(t, *sg.s, toks[sg.toki], sg.npos, sg.start_pos)
        prefill_rope_tables(t, *sg.s, sg.npos, sg.start_pos)
    }
    g_prefill_logits_done = false
    g_prefill_logits_skipped = skip_logits
    var done = false
    if (segs_served_by_override(segs)) {
        done = invoke(g_prefill_seg_override, t, segs)
    }
    if (done) {
        for (i in range64(long_length(segs))) {   // nolint:PERF018 - by index, as above
            var sg = segs[i]
            if (!g_prefill_logits_done) {
                prefill_cpu_logits(t, *sg.s, sg.npos, sg.start_pos, skip_logits)
            }
            mtp_block_commit(t, *sg.s, sg.start_pos, sg.npos)   //! the device window landed each segment's captures as it closed
        }
    } else {
        for (i in range64(long_length(segs))) {   // nolint:PERF018 - by index, as above
            forward_prefill_body(t, *segs[i].s, segs[i].npos, segs[i].start_pos, skip_logits)
        }
    }
    for (i in range64(long_length(segs))) {   // nolint:PERF018 - by index, as above
        var sg = segs[i]
        forward_prefill_warm(t, *sg.s, toks[sg.toki], sg.npos, sg.start_pos)
        if (!empty(sg.s.dn_captures)) {
            dn_capture_check(*sg.s)
        }
    }
}

//! the draft head's KV warms beside the trunk's on the CPU rail only: on a blob model the GPU spec loop owns the draft slab
def private forward_prefill_warm(t : Model; var s : Session; tokens : array<int64>; npos, start_pos : int64) {
    let c = t.config
    if (g_mtp_spec && c.n_layer_nextn > 0l && !t.metal_blob && !g_prefill_logits_done) {
        mtp_prefill_warm(t, s, tokens, npos, start_pos)
    }
}

[arch(at="../ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-segments")]
def private forward_prefill_head(t : Model; var s : Session; tokens : array<int64>; npos, start_pos : int64) {
    let c = t.config
    kv_ring_floor_check(s, start_pos)
    if (npos >= 32l) {
        dispatch_phase_batch()
    }
    let ts_alloc = prof_ticks()
    kv_ensure(s, start_pos + npos)   // paged sessions: grow the block table BEFORE any cache-pointer hoist
    forward_prefill_alloc(t, s, npos, start_pos)
    prof_add("alloc", ts_alloc)

    // token embeddings -> residual stream x_b [npos x dim]
    let dim = c.dim
    let ts_embed = prof_ticks()
    if (embed_prefill_on_device(t, s, npos, start_pos)) {
        s.embed_gpu_tokens |> resize(npos)
        for (p in range64(npos)) {
            s.embed_gpu_tokens[p] = tokens[p]
        }
        s.embed_gpu_pending = true
    } else {
        s.embed_gpu_pending = false
        embed_rows(t, s, tokens, npos)
        if (c.embed_scale != 1.0) {  // Gemma2: scale the embedding by sqrt(dim)
            scale_inplace(unsafe(addr(s.x_b[0])), c.embed_scale, npos * dim)
        }
    }
    prof_add("embed", ts_embed)
    if (t.blocks.pre_stack_prefill != null) {   // the arch's residual shape (hyper-connection streams, the n-gram gather)
        if (s.embed_gpu_pending) {
            embed_backfill_rows(t, s, npos)   // the streams are made from the rows, so the rows come first
        }
        s.ple_side_ctx = s.device_kv && has_ple_ngram(c) && rdec_ngram_device()
        invoke(t.blocks.pre_stack_prefill, t, s, tokens, npos, start_pos)
    }
    if (has_ple(c)) {  // gemma-4 E-series: build each position's per-(layer) side input before the stack
        let ts_ple = prof_ticks()
        ple_pre_prefill_gated(t, s, tokens, 0l, npos, start_pos)
        prof_add("ple", ts_ple)
    }

    //! spec on: the draft head's SEAM row (start_pos-1) is written BEFORE the body, whose tail overwrites mtp_h with this window's last hidden
    if (g_mtp_spec && c.n_layer_nextn > 0l && start_pos > 0l && s.mtp_h_pos1 == start_pos) {
        let seat = mtp_seated(t, g_mtp_seam_overrides)
        let served = seat && invoke(g_mtp_seam_overrides[g_decode_override_name], t, s, tokens[0], start_pos)   // nolint:PERF026 — `seat` holds key_exists, so the index cannot insert
        if (!served && !t.metal_blob) {
            forward_mtp(t, s, tokens[0], start_pos - 1l, false)
        } elif (!served && seat) {
            //! quality-only miss: the stale seam row dents draft acceptance until the next draft rewrites it (the verify keeps outputs exact)
            g_mtp_seam_declines++
            to_log(LOG_WARNING, "dasLLAMA: MTP seam row declined at pos {start_pos} - draft acceptance may dip this window\n")   // nolint:PERF028,PERF026 - fires only on a seam decline; loud by design so a quality dip is traceable
        }
    }
}

//! Unified batch entry: process `npos` tokens at start_pos..start_pos+npos-1. npos==1 dispatches to
//! forward() (decode); npos>1 to forward_prefill. Leaves s.logits at the last token, extends KV by npos.
[no_alloc, no_env, no_io]
def forward_batch(t : Model; var s : Session; tokens : array<int64>; npos, start_pos : int64) {
    kv_capacity_check(t, npos, start_pos)
    sel_reset(s)
    if (npos == 1l) {
        forward(t, s, tokens[0], start_pos)
    } else {
        forward_prefill(t, s, tokens, npos, start_pos)
    }
}

// the size threshold. pre_post_norm/layer_out_scale are handled: the chain defers the residual add
// and the caller's serial tail runs post-norm and/or the fused add+scale after the rendezvous.
def fused_ffn_ok(t : Model; l : int64) : bool {
    let c = t.config
    let f1 = fmt_at(t.w1_fmt, l)
    let f2 = fmt_at(t.w2_fmt, l)
    let f3 = fmt_at(t.w3_fmt, l)
    let any_sb = kq_sb(f1) || kq_sb(f2) || kq_sb(f3)
    return (g_fused_decode && t.quant == QuantMode.q8
        && chain_servable(t, f1) && chain_servable(t, f2) && chain_servable(t, f3)
        // kq v2 regrain: Q8_K quantizes whole 256-superblocks, so dim/hidden must divide out cleanly
        && (!any_sb || c.dim % KQ_SB_ELEMS == 0l)
        && (!kq_sb(f2) || layer_hidden(t, l) % KQ_SB_ELEMS == 0l)
        && get_jobque_team_mode() && kernel_backend_has_rows()
        && (!t.wscale_f16 || kernel_backend_has_rows16())
        && lanes_for_work(c.dim * layer_hidden(t, l), g_gemv_lane_cap) > 1)
}

//! The hybrid arch's row scratch for npos rows: the deltanet projections (the recurrence itself
//! reads per-session state) and the gated attention's [q | gate] halves - prefill and batched decode.
def hybrid_rows_alloc(c : Config; var s : Session; npos : int64) {
    if (c.recr_mask != 0ul) {
        s.dn_qkv_b |> grow_resize(npos * dn_conv_dim(c))
        s.dn_z_b |> grow_resize(npos * c.ssm_d_inner)
        s.dn_beta_b |> grow_resize(npos * c.ssm_dt_rank)
        s.dn_g_b |> grow_resize(npos * c.ssm_dt_rank)
        s.dn_o_b |> grow_resize(npos * c.ssm_d_inner)
    }
    if (c.q_gated) {
        let qd = c.n_heads * max_head_size(c)
        s.dn_qg_b |> grow_resize(npos * 2l * qd)
        s.dn_qgate_b |> grow_resize(npos * qd)
    }
    if (c.indexer_ratio > 0l && !empty(s.qsa_slot)) {
        s.qsa_k_b |> grow_resize(npos * c.indexer_head_size)
        s.qsa_q_b |> grow_resize(npos * c.indexer_n_head * c.indexer_head_size)
    }
}

[no_alloc, no_env, no_io]
def forward_prefill_alloc(t : Model; var s : Session; npos, start_pos : int64) {
    let c = t.config
    let dim = c.dim
    let hidden = c.hidden_dim
    let kv_dim = max_kv_dim(c)         // scratch sizes to the larger layer class (gemma4: swa vs global)
    let head_size = max_head_size(c)
    let n_heads = c.n_heads
    let qd = n_heads * head_size       // query / attention-output width (== dim except Gemma2/gemma4)
    let xdim = max(dim, qd)            // xb_b holds the norm output (dim) then the attn output (qd)
    let maxn = max(max(xdim, hidden), max(hc_dim(c), ple_in_dim(c)))   // the hyper-connection mixer's down projection eats the whole wide row
    // no-init: every array here is stage output, fully overwritten before read — zero-fill was ~5ms waste
    s.x_b |> overwrite_resize(npos * dim)
    s.xqb |> overwrite_resize(npos * maxn)
    s.xsb |> overwrite_resize(npos * maxn / 32l)
    if (t.kquant_native) {   // kq batch tile: per-16 sums beside the batch quants
        s.xbsb |> grow_resize(npos * maxn / 16l)
    }
    if (has_ple(c)) {   // gemma-4 E-series PLE prefill scratch (npos positions)
        let all = c.n_layers * c.n_embd_per_layer
        s.ple_inp |> grow_resize(npos * all)
        s.ple_proj |> grow_resize(npos * all)
        s.ple_gate |> grow_resize(npos * c.n_embd_per_layer)
    }
    if (has_ple_ngram(c)) {
        s.ple_emb_b |> grow_resize(npos * ple_in_dim(c))
    }
    // a device-home session's layers run on the card: the driver takes the rows above, and no host layer reads the rest
    return if (s.device_kv)
    s.xb_b |> overwrite_resize(npos * xdim)
    s.xb2_b |> overwrite_resize(npos * dim)
    s.q_b |> overwrite_resize(npos * qd)
    s.k_b |> overwrite_resize(npos * kv_dim)
    s.v_b |> overwrite_resize(npos * kv_dim)
    s.hb_b |> overwrite_resize(npos * hidden)
    s.hb2_b |> overwrite_resize(npos * hidden)
    if (c.hyper_conn) {   // the wide residual rows + the mixer's row scratch
        let hcd = hc_dim(c)
        s.hc_res_b |> overwrite_resize(npos * hcd)   // the pre-stack step writes every row
        s.hc_xn_b |> overwrite_resize(npos * hcd)   // ... and the mixer every row of these three before it reads them
        s.hc_gate_b |> overwrite_resize(npos * hcd)
        s.hc_lo_b |> overwrite_resize(npos * c.hc_low_rank)
        s.hc_inject_b |> grow_resize(npos * c.hc_count)
    }
    if (has_ple_ngram(c)) {
        s.ple_key_b |> overwrite_resize(npos * hc_dim(c))   // the projections' outputs, whole rows
        s.ple_val_b |> overwrite_resize(npos * dim)
    }
    if (c.recr_mask != 0ul && g_dn_prefill_mode == DnPrefillMode.chunked) {   // batched conv rows + per-head chunk slabs
        s.dn_conv_b |> grow_resize(npos * dn_conv_dim(c))
        s.dn_wtap |> grow_resize(c.ssm_d_conv * dn_conv_dim(c))
        s.dn_cws |> grow_resize(c.ssm_dt_rank * dn_cws_head_size(c))
    }
    if (g_attn_prefill_mode == AttnPrefillMode.flash) {  // per-head flash packing scratch (see Session)
        s.fa_q |> resize(n_heads * ATTN_FLASH_QT * head_size)
        s.fa_k |> resize(n_heads * head_size * ATTN_FLASH_KV)
        s.fa_v |> resize(n_heads * ATTN_FLASH_KV * head_size)
        s.fa_kq |> resize(n_heads * ATTN_FLASH_QT * ATTN_FLASH_KV)
        s.fa_vkq |> resize(n_heads * ATTN_FLASH_QT * head_size)
        s.fa_tmp |> resize(n_heads * head_size)
    } else {
        s.att_b |> grow_resize(n_heads * (start_pos + npos))   // one score row per head, maxctx wide
    }
}

// the deepstack add: x_b[r] += ds[r][slice l] for every row (dst dim-wide, ds n_ds·dim-wide)
//! Split a borrowed wide quantum (`Session.wide_src`) into `x_b` + row-major `ds_embd` — the
//! CPU-side half of the wide-borrow contract; a no-op with no borrow armed.
def ds_split_quantum(t : Model; var s : Session; npos : int64) {
    if (s.wide_src == null) {
        return
    }
    let dim = t.config.dim
    let n_ds = t.config.n_deepstack
    let stride = s.wide_stride
    if (long_length(s.ds_embd) < npos * n_ds * dim) {   // inline: PERF026 can't see @scratch through reserve_resize
        s.ds_embd |> reserve(npos * n_ds * dim)
        s.ds_embd |> resize(npos * n_ds * dim)
    }
    unsafe {
        let src = s.wide_src
        for (r in range64(npos)) {
            let rb = (s.wide_soff + r) * stride
            copy_floats(addr(s.x_b[r * dim]), src + rb, dim)
            copy_floats(addr(s.ds_embd[r * n_ds * dim]), src + rb + dim, n_ds * dim)
        }
    }
}

def private ds_add_slice(var x_b : array<float>; ds : array<float>; l, n_ds, dim, npos : int64) {
    unsafe {
        var xp = addr(x_b[0])
        let dp = addr<float const?>(ds[0])
        for (r in range64(npos)) {
            add_inplace(xp + r * dim, dp + r * n_ds * dim + l * dim, dim)
        }
    }
}

// the prefill rope tables: sequential from start_pos + rope_pos_delta, or the pending per-row mrope map (which forces the table path — no classic form)
def private prefill_rope_tables(t : Model; var s : Session; npos, start_pos : int64) {
    let c = t.config
    let has_mrope = !empty(s.mrope_pos)
    let ts_rope_build = prof_ticks()
    if (has_mrope) {
        if (has_dual_rope(c)) {
            panic("forward_prefill_body: an mrope quantum on a dual-rope arch is not supported")
        }
        if (long_length(s.mrope_pos) != npos) {
            panic("forward_prefill_body: mrope map carries {long_length(s.mrope_pos)} rows for an npos={npos} call")
        }
        if (c.mrope_interleaved) {
            build_rope_tabs_imrope(s.rope_cos, s.rope_sin, c.rope_freq_base, c.rope_freq_scale, c.rope_mscale,
                                   t.rope_freqs, true, s.mrope_pos, c.rope_sections, npos,
                                   c.rope_dim > 0l ? c.rope_dim : c.head_size)
        } else {   // qwen2vl: the sections read as contiguous ranges
            build_rope_tabs_mrope(s.rope_cos, s.rope_sin, c.rope_freq_base, c.rope_freq_scale, c.rope_mscale,
                                  t.rope_freqs, true, s.mrope_pos, c.rope_sections, npos,
                                  c.rope_dim > 0l ? c.rope_dim : c.head_size)
        }
    } elif (g_use_rope_table) {
        // the swa table uses the sliding class's head size; delta = mrope grid-advanced positions
        build_rope_table(s.rope_cos, s.rope_sin, t, c.rope_freq_base, c.rope_freq_scale,
                         start_pos + s.rope_pos_delta, npos,
                         c.rope_dim > 0l ? c.rope_dim : c.head_size, true)
        if (has_dual_rope(c)) {
            let swa_hs = c.head_size_swa > 0l ? c.head_size_swa : c.head_size
            build_rope_table(s.rope_cos_swa, s.rope_sin_swa, t, c.rope_freq_base_swa, c.rope_freq_scale_swa,
                             start_pos + s.rope_pos_delta, npos, swa_hs, !c.rope_ff_global_only)
        }
    }
    prof_add("rope_build", ts_rope_build)   // one-time cos/sin table build (separate bucket)
}

//! the rows a device gate left to the device, embedded on the host after all: the device declined the call, or reads its rows from the host
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def embed_backfill_rows(t : Model; var s : Session; npos : int64) {
    let ts_embed = prof_ticks()
    let dim = t.config.dim
    for (p in range64(npos)) {
        embed_row(t, s.embed_gpu_tokens[p], unsafe(addr(s.x_b[p * dim])))
    }
    if (t.config.embed_scale != 1.0) {
        scale_inplace(unsafe(addr(s.x_b[0])), t.config.embed_scale, npos * dim)
    }
    s.embed_gpu_pending = false
    prof_add("embed", ts_embed)
}

// the shared prefill core: rope table + layer stack + final norm/classifier, over a pre-filled
// s.x_b residual stream (token or embedding sourced)
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def forward_prefill_body(t : Model; var s : Session; npos, start_pos : int64; skip_logits : bool = false) {
    if (!skip_logits) {
        output_layer_check(t, "a prefill")
    }
    let c = t.config
    let dim = c.dim
    prefill_rope_tables(t, s, npos, start_pos)

    // an active whole-prefill override may claim the entire stack (false = decline: the CPU loop
    // serves a model with host planes, a blob-only or planes-trimmed one fails there by name);
    // a claimer must honor s.attn_uniform_end (metal: AttnArgs.uend)
    var stack_done = false
    g_prefill_logits_done = false
    g_prefill_logits_skipped = skip_logits
    if (!empty(g_prefill_override_name) && !empty(s.mrope_pos) && !active_prefill_serves_mrope()) {
        to_log(LOG_INFO, "dasLLAMA: mrope image quantum ({npos} rows) declined by the `{g_prefill_override_name}` override, which does not rope from per-row tables - the CPU prefill loop takes it on a model with host planes\n")   // nolint:PERF026,PERF028 — once per image quantum, never per token
    } elif (!empty(g_prefill_override_name) && s.ds_active && !active_prefill_serves_ds()) {
        to_log(LOG_INFO, "dasLLAMA: deepstack image quantum ({npos} rows) declined by the `{g_prefill_override_name}` override, which has no per-layer slice-add arm - the CPU prefill loop takes it on a model with host planes\n")   // nolint:PERF026,PERF028 — once per image quantum, never per token
    } elif (!empty(g_prefill_override_name)) {
        stack_done = invoke(g_prefill_override, t, s, npos, start_pos)
        if (stack_done && g_mtp_verify_window_uid != s.uid) {
            mtp_block_commit(t, s, start_pos, npos)   //! the device window landed its captures as it closed
        }
    }
    if (!stack_done) {
        device_home_host_rows_panic(s, "prefill stack")
        hybrid_rows_alloc(c, s, npos)   // the CPU layers' row scratch: a window an override claims whole never reads it
        if (s.embed_gpu_pending) {
            embed_backfill_rows(t, s, npos)
        }
        if (s.ds_active && s.wide_src != null) {   // the wide borrow was for an override that declined
            let ts_split = prof_ticks()
            ds_split_quantum(t, s, npos)
            prof_add("embed", ts_split)
        }
        blob_only_panic(t, "prefill stack")
        // Metal-capable build about to chew a real prompt on the CPU stack — the silent profiling-time sink, not a serving path; fail loud unless CPU intent was declared.
        if (npos > CPU_PREFILL_PANIC_NPOS && has_prefill_override("metal") && !cpu_prefill_allowed() && !cpu_flavor_pinned()) {
            panic("dasLLAMA: CPU batched prefill of {npos} tokens on a Metal-capable build (override `{g_prefill_override_name}` {empty(g_prefill_override_name) ? "not selected" : "declined"}) - select the metal prefill (set_metal_mode / DASLLAMA_PIN_PREFILL=metal), or declare CPU intent: allow_cpu_prefill() / DASLLAMA_CPU_PREFILL=1")
        }
        for (l in range64(c.n_layers)) {
            trace_marker("layer", int(l))
            trace_tag(TRACE_TAG_ATTN_STD)   // per-lane trace: color the prefill attention section
            let ts_blk_attn = prof_ticks()
            t.blocks.attn_prefill(t, s, l, npos, start_pos)
            prof_add("blk_attn", ts_blk_attn)   // coarse per-side cover; NESTS over the fine buckets, so TOTAL double-counts these spans
            trace_tag(TRACE_TAG_FFN_STD)
            let ts_blk_ffn = prof_ticks()
            t.blocks.ffn_prefill(t, s, l, npos)
            prof_add("blk_ffn", ts_blk_ffn)
            if (s.ds_active && l < c.n_deepstack) {   // qwen3vl deepstack: slice l adds to every row (text slices are zero)
                ds_add_slice(s.x_b, s.ds_embd, l, c.n_deepstack, dim, npos)
            }
            mtp_block_capture(t, s, l, npos, start_pos, true)
        }
        if (g_mtp_verify_window_uid != s.uid) {   //! a verify's rows commit at the round's accepted count, not here
            mtp_block_commit(t, s, start_pos, npos)
        }
    }

    // final rmsnorm + classifier on the LAST position only (that's what we sample next)
    return if (stack_done && g_prefill_logits_done)   // the override already produced s.logits
    prefill_cpu_logits(t, s, npos, start_pos, skip_logits)
}

//! a device-home session holds no host layer's row scratch (`forward_prefill_alloc`): a step that would read it stops here
def private device_home_host_rows_panic(s : Session; what : string) {
    if (s.device_kv) {
        panic("dasLLAMA: the {what} of a device-home session reached the host - its rows live on the card and the host holds no row scratch for it")
    }
}

//! The final norm and the classifier over the chunk's last row into `s.logits`, the MTP carry stashed; the CPU step an
//! override that lands no logits leaves to the caller.
def private prefill_cpu_logits(t : Model; var s : Session; npos, start_pos : int64; skip_logits : bool) {
    let c = t.config
    let dim = c.dim
    blob_only_panic(t, "prefill final-norm/classifier step")
    let ts_final = prof_ticks()
    let last = npos - 1l
    if (t.blocks.final_norm != null) {
        invoke(t.blocks.final_norm, t, s, last, true)
    } else {
        rms_at(s.xb, t, t.rms_final_off, s.x_b, last * dim, dim)
    }
    if (c.n_layer_nextn > 0l) {   // stash the last position's h_nextn for the MTP draft head
        mtp_stash_carry_row(t, s, s.hc_res_b, last, s.x_b, last * dim, start_pos + last + 1l)
    }
    if (skip_logits) {   // MTP verify: the caller runs ONE batched classifier covering every row
        prof_add("final", ts_final)
        return
    }
    let cls_fmt = c.shared_weights ? t.emb_fmt : t.wcls_fmt
    let tied_f32 = c.shared_weights && !t.cls_q8 && cls_fmt == KqFmt.q8
    if (c.final_logit_softcap > 0.0 && !tied_f32 && fused_cls_ok(t)) {
        cls_softcap_chain(t, s, c.final_logit_softcap)
    } else {
        mm_cls(s.logits, t, s.xb, s.xq, s.xs, s.xbs, dim, c.vocab_size)
        if (c.final_logit_softcap > 0.0) {  // Gemma2: soft-cap the output logits
            softcap4(s.logits, c.vocab_size, c.final_logit_softcap)
        }
    }
    for (id in t.suppress) {  // gemma4: pin the checkpoint's suppressed token ids to -inf
        s.logits[id] = -1.0e30
    }
    prof_add("final", ts_final)
}
