options gen2
options _comment_hygiene = true
options _metal_manual_dispatch = true   // PERMANENT opt-out: this module IS the capture rail (kn_dispatch / graph replay dispatch here)
options _dasllama_internal = true

module dasllama_metal_common shared public

require dasllama/dasllama_lint public
require math
require strings
require daslib/cmp   // cmp_by: the victims' order
require daslib/strings_boost   // split: the kernel knockout's fragment list
require dasllama/dasllama_env  // the g_env_* knob globals ([EnvConfig] declarations; ENVIRONMENT.md is generated from them)
require metal/das_metal_boost
require dasllama/dasllama_common
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math   // kv_ring_row / kv_ring_runs: a region position's row, a span's runs
require dasllama/dasllama_gpu_kernels_common   // iq4_lut: the IQ4_NL codebook value every home reads
require dasllama/dasllama_gpu_knee   // draft_rows_of: the draft cut's rule, one for every GPU home
require dasllama/dasllama_kv_codec  // tq4_fill_signs — GPU and CPU must share the exact sign vector
require dasllama/dasllama_convert   // cvt_f32_to_f16, cvt_f16_to_f32: a half recurrent state between the host's floats and the pool
require dasllama/dasllama_layout   // METAL_KQ_SCALE_ROW, kq_scale_d_tail: a K-quant scale plane's Metal form
require dasllama/dasllama_metal_shapes public   // the extracted portable shape gates — re-exported so the driver family keeps its names

// Shared infrastructure for the dasMetal resident drivers (the format-matrix arc's W1 split):
// device/queue init, buffer pools, the weight-region + block_q8_0-blob + cat-blob caches, the
// per-session KV region arena (watermark/LRU/rewind contract — see dasllama_metal_decode's
// header), HazTrack, the pending-step (encode-ahead) machinery + metal_decode_flush, upload +
// uniform helpers, and the decline observability layer (all three GPU paths' reason enums,
// declines-by-reason tables, and the stage report). The kernel/PSO registry
// (dasllama_metal_kernels) and the family graph modules (dasllama_metal_decode) sit on top.
// Module-level state is deliberately non-private: this is an internal driver family, required
// only by dasLLAMA itself, and the family modules read/write it directly.

// ===== driver state =====

// chunk width of the split-K attention pair (64 rows per threadgroup — must match the part
// kernels' slab + hardcoded chunk math; 64 beats 128 on M1: more threadgroups in flight + half
// the serial per-lane pass length)
let ATTN_CHUNK_ROWS = 64l
// contexts up to this depth take the one-dispatch single-tg kernel (no comb dispatch), deeper
// ones the chunked pair — DASLLAMA_METAL_ATTN_SINGLE overrides for A/B (64 measured better than
// 128 in the 65-128 band: occupancy beats the comb overhead)
var g_attn_single_max = 64l
// the threadgroup row slab of the residual step (its columns past the slab re-read) and of the gemma-4 MoE step (dim caps at it)
let ADD_RMS_MAX_DIM = 4096l

var g_dev : MetalDevice?
var g_queue : MetalCommandQueue?
var g_failed = false
// a resident copy of host bytes [base, base+bytes) — span-aware: a hit must COVER the request
// (a shorter first upload must never serve a wider later one); concats keep their OWN table so
// a plain span and a cat3 at the same base never alias (the prefill-plain vs decode-cat3 bug)
struct private RegionEntry {
    @do_not_delete buf : MetalBuffer?   // released explicitly (flush/release/retire)
    bytes : uint64
}

//! a concatenated region: its buffer and every piece it was built from, each piece's base address and byte count in order
struct private CatRegionEntry {
    @do_not_delete buf : MetalBuffer?   // released explicitly (flush/release/retire)
    pieces : uint64[8]
}

var @pool g_regions : table<uint64; RegionEntry>  // base address -> resident PLAIN region; upload-once, steady-state [] is a hit
var @pool g_regions_cat3 : table<uint64; CatRegionEntry>  //! the pieces' hash -> resident CONCAT region
var @pool g_region_retire : array<MetalBuffer?>  // grown-out buffers: unretained cbs may still bind them — released only at the quiesce boundaries
var g_pool : MetalBufferPool
var g_upool : MetalBufferPool                // UNTRACKED pool: uniforms + rope rows (GPU-read-only)
var g_decodes = 0l
var g_decode_declines : DeclineCounter
var g_skip = ""                              // DASLLAMA_METAL_DECODE_SKIP=gemv|attn|ew|moe_rt|moe_sh|qkv|wo knockout rail
var g_moe_g4_unfused = false                 //! the gemma-4 MoE tail on its unfused chain (`set_metal_moe_g4_unfused`)

var g_signs : MetalBuffer?                  // the tq4 rotation signs, TQ4_SIGNS_MAX_HS floats (a narrower head reads the prefix)

// cumulative per-stage wall (us) since load — decode is per-token, so logging is on-demand
// (metal_decode_stage_report), never per step
var g_us_setup = 0l
var g_us_encode = 0l
var g_us_wait = 0l
var g_us_readback = 0l
var g_gpu_ms = 0.0lf
// the tower-driver counters (one-shot embedder/encoder encodes; the driver lives in
// dasllama_metal_tower, the counting home is here like every other driver's)
var g_tower_encodes = 0l
var g_tower_rows = 0l
var g_tower_blocks = 0l
var g_tower_convs = 0l                       // conv-frontend chunks served on the GPU
var g_tower_f16_encodes = 0l                 // encodes whose GEMMs rode the f16-W shadow route
var g_tower_mels = 0l                        // whisper-preprocessor mels served on the GPU
var g_tower_tail_encodes = 0l                // whisper-class encodes whose projector tail ran behind the blocks
var g_tower_declines : DeclineCounter

// the whisper ASR-decoder driver's counters (dasllama_metal_asr_dec; counting home here)
var g_wdec_windows = 0l                      // cross-KV windows served
var g_wdec_steps = 0l                        // decode batches served
var g_wdec_tokens = 0l                       // token rows across the served batches
var g_wdec_declines : DeclineCounter

// the batched-step twins (per eval_batch step, not per token)
var g_batch_steps = 0l
var g_batch_rows = 0l
var g_batch_pre_taken = 0l   //!< batched steps that committed the step pre-encoded by the call before them
var g_batch_declines : DeclineCounter
var g_us_bsetup = 0l
var g_us_bencode = 0l
var g_us_bwait = 0l
var g_us_breadback = 0l
var g_gpu_b_ms = 0.0lf
var g_sched_b_ms = 0.0lf                     // driver scheduling span (kernelStart..kernelEnd)
var g_handoff_b_ms = 0.0lf                   // kernelEnd -> GPUStart gap

//! One retired single-stream decode step in the per-step trace (metal_decode_trace_arm) — host
//! stamps are us on the arm clock; the cb stamps are Metal host-time SECONDS on one shared
//! timeline across steps (gs - previous step's ge = GPU idle between the two cbs).
struct MetalDecodeStepTrace {
    pos : int64
    mode : int64        // 0 = slow (encode-now), 1 = poked pre-encode, 2 = spec chain
    commit_us : int64   // host stamp at this step's cb commit (spec: during the PREVIOUS step)
    finish_us : int64   // host stamp at step retire (wait + readback done)
    wait_us : int64     // the retire wait: commit-to-drain as the CPU saw it
    ks : double         // cb kernelStart/EndTime — the driver scheduling span
    ke : double
    gs : double         // cb GPUStart/EndTime — the execution window
    ge : double
}

var @scratch g_step_trace : array<MetalDecodeStepTrace>   // capacity-capped trace ring (g_step_trace_cap bounds it)
var g_step_trace_cap = 0l
var g_step_trace_t0 = 0l

//! A recurrent model's state in a slice: one copy of the state (`rb` bytes: the state planes, then from `conv_off` the conv
//! history), `DN_REGIONS` copies of it and the n-gram ring behind them (`live` bytes), then `snaps` checkpoint rows, each a copy
//! and a ring; `half` the state planes hold half floats
[arch(at="../ARCHITECTURE_GPU_MTP.md#dn-slot-pool")]
struct DnSliceShape {
    rb : uint64
    conv_off : uint64
    ring : uint64
    live : uint64
    snaps : int
    half : bool
    bytes : uint64   //! the whole area: `live` and the rows
}

//! A session's K/V region: a slice of the one arena buffer (`g_arena`), cut at the session's first step for the model's whole
//! context and held until the session's release. It is the session's only K/V - the host keeps no copy.
struct KvRegion {
    uid : uint64
    kdt : KVDtype
    vdt : KVDtype
    cap_rows : int64      //! the rows a flat layer holds: the model's context
    watermark : int64     //! the device wrote rows [0, watermark); a call under it steps the history back, one past it has no rows to read
    hw : int64            //! the most rows a command reached since the history's start: a ring's slots hold the window under it
    tick : int64          //! LRU stamp: `g_tick` at its last prepare
    layout : int64        //! the layout key the slice was cut under: a context or a prompt window changed since strands its rows
    ring_slack : int64    //! the slack its rings were cut with (0 = no layer ringed): the floor a parked slice's adopter starts from
    pinned : bool         //! a live device-home session holds it (`Session.kv_pinned`): no other session takes it
    koff : uint64         //! arena byte offset of the K plane (a slab a layer)
    voff : uint64         //! ... and the V plane's: one slice carries both
    bytes : uint64        //! slice size (k + v planes, the indexer's planes behind them, a recurrent model's state behind those)
    qsa : bool            //! the slice holds an indexer model's key planes
    qoff : uint64         //! ... the raw keys', a slot after a slot of `cap_rows` positions
    qpool : uint64        //! ... and the pooled keys', a slot after a slot of the positions' blocks
    dn : DnSliceShape     //! a recurrent model's state the slice carries (`dn.bytes` 0 = none)
    dnoff : uint64        //! ... its arena byte offset: the live copies and the n-gram ring, then the checkpoint rows
}

var @scratch g_kv_regions : table<uint64; KvRegion>   // per-session regions; hot [] after key_exists is a hit
var g_parked : table<int64; KvRegion>   //! the slices finished device-home sessions left, by claim (`metal_kv_park`): theirs until a session takes one
var g_kv_region_bytes = 0ul
var g_tick = 0l

//! the K/V arena: one buffer, opened for every asked session's slice while no slice is held, first-fit suballocated
var g_arena : MetalBuffer?
var g_arena_bytes = 0ul
var g_arena_epoch = 0l   //! bumps when the arena's buffer is made anew: a pre-encoded step over the old buffer is stale
var @scratch g_arena_free : array<tuple<off : uint64; size : uint64>>   // sorted by off, coalesced

// ===== decode PSO + resource globals (declared here, not kernels.das, so [metal_dispatch]-generated
// builders — co-located with their kernel class, some in prefill.das — see the pipeline they
// dispatch; compile_pso() assignments + shutdown releases stay in kernels' metal_decode_init) =====
var g_pso_gemv : MetalComputePipeline?
var g_pso_gemv_sg : MetalComputePipeline?    // the row-per-simdgroup q8 GEMV (n <= GEMV_SG_MAX_N sites)
var g_pso_gemv_hc : MetalComputePipeline?      //! the reduction-split q8 GEMV scattering its rows into the hyper-connection streams
var g_pso_gemv_hcn : MetalComputePipeline?     //! ... the mixer's down under the grouped norm, the normed streams stored
var g_pso_gemv_sg_lo : MetalComputePipeline?   //! the row-per-simdgroup q8 GEMV over silu(lo / hc) of its x row (the mixer's up)
var g_pso_gemv_hcn_mlx4b, g_pso_gemv_hcn_mlx6b, g_pso_gemv_hcn_mlx8b : MetalComputePipeline?            //! the mixer's down over an affine member's planes
var g_pso_gemv_sg_lo_mlx4b, g_pso_gemv_sg_lo_mlx6b, g_pso_gemv_sg_lo_mlx8b : MetalComputePipeline?      //! ... and its up
var g_gemv_rows = 4l                     // rows (simdgroups) per MoE router/expert GEMV threadgroup (the dense GEMV geometry is fixed)
var g_pso_rms : MetalComputePipeline?
var g_pso_rms_hx : MetalComputePipeline?   // dual-store stamp: + the f16 twin panel
var g_pso_add : MetalComputePipeline?
var g_pso_addrms : MetalComputePipeline?
var g_pso_addrms_hx : MetalComputePipeline?   // dual-store stamp: + the f16 twin panel (prefill spine)
var g_pso_preaddrms : MetalComputePipeline?
var g_pso_preaddrms_hx : MetalComputePipeline?
var g_pso_preadd : MetalComputePipeline?
var g_pso_swiglu : MetalComputePipeline?
var g_pso_swiglu_hx : MetalComputePipeline?   // dual-store stamp
var g_pso_swiglu_hxb : MetalComputePipeline?   // the routed block's activation, guard off the bucket rail's padded total
var g_pso_swiglu_b : MetalComputePipeline?
var g_pso_geglu_hxb : MetalComputePipeline?
var g_pso_geglu_b : MetalComputePipeline?
var g_pso_geglu : MetalComputePipeline?
var g_pso_geglu_side : MetalComputePipeline?   //!< the geglu over a position-major side input (the E-series rows)
var g_pso_ple_proj_bf16 : MetalComputePipeline?   //!< the per-layer-embedding projection off its native-BF16 rows
var g_pso_ple_proj_bf16_one : MetalComputePipeline?   //!< ... its decode column's stamp
var g_pso_ple_finish : MetalComputePipeline?   //!< the per-layer-embedding pre-step's rms + combine, in place
var g_pso_ple_proj_bf16_hw : MetalComputePipeline?       //!< ... a halfword a lane, for an odd dim or base
var g_pso_ple_proj_bf16_hw_one : MetalComputePipeline?   //!< ... its decode column's stamp
var g_pso_f32_rows_one : MetalComputePipeline?   //!< the f32 rows' GEMV a lane an element: a dim off the float4 lattice, one column a row
var g_pso_f32_rows_b : MetalComputePipeline?     //!< ... its position-blocked stamp
var g_pso_geglu_hx : MetalComputePipeline?    // dual-store stamp
var g_pso_rms_hxt, g_pso_addrms_hxt, g_pso_preaddrms_hxt, g_pso_swiglu_hxt, g_pso_geglu_hxt : MetalComputePipeline?   //! the HX stamps with the rows8 x table and token sums beside
// ===== tower primitives (compiled in the tower driver's init) =====
var g_pso_ln : MetalComputePipeline?
var g_pso_bias_act : MetalComputePipeline?   //! the bias + activation rows, the template both homes stamp
var g_pso_act_rows : MetalComputePipeline?   //! the activation alone
var g_pso_posadd : MetalComputePipeline?
var g_pso_q3v_stem : MetalComputePipeline?   //!< the qwen3v stem assemble (reorder-gather + bias + pos)
var g_pso_clamp : MetalComputePipeline?
var g_pso_clamp_copy : MetalComputePipeline?
var g_pso_rope2d : MetalComputePipeline?       // gemma4v: the two-axis NEOX rope
var g_pso_head_pad : MetalComputePipeline?   //!< the vision towers' head pad onto the attention tiles' width
var g_pso_head_unpad : MetalComputePipeline?   //!< and the compact rows back off it
var g_pso_geglu_quick : MetalComputePipeline?  // gemma4v: GEGLU-quick, f16-table form
var g_pso_f32mm : MetalComputePipeline?
var g_pso_wdec_kv_h : MetalComputePipeline?  // the whisper decoder's K/V stores into the resident f16 K/V memory (the decode step's append rides it)
var g_pso_im2col2d : MetalComputePipeline?    // the qwen3a conv2d im2col (k=3, s=2, p=1)
var g_pso_wdec_attn_part : MetalComputePipeline?  // the chunked online-softmax partial
var g_pso_wdec_attn_comb : MetalComputePipeline?  // the log-sum-exp chunk merge
var g_pso_bias_add_res : MetalComputePipeline?   // whisper decode: bias + residual add
var g_pso_cls_epi : MetalComputePipeline?   //! the classifier epilogue (`MetalClsEpilogue`): the final softcap, the suppressed ids
var g_pso_cls_select : MetalComputePipeline?   //! the classifier tail's selection (`MetalClsSelect`): a sampled stream's survivors, max, denominator and recent logits
var g_pso_sel_draw : MetalComputePipeline?     //! the draw over a landed row (`MetalSelDraw`): the sampled chain's token, the host sampler's bit for bit
var g_one : MetalBuffer?                    // persistent 1.0f — the rms oscale default bind
var g_zero : MetalBuffer?                   // persistent 0u — the sink/hass identity bind
var g_one_u : MetalBuffer?                  //! persistent 1u — the routed twins' gated-store switch
var g_pso_attn16 : MetalComputePipeline?
var g_pso_attn32 : MetalComputePipeline?
var g_pso_attn_q8 : MetalComputePipeline?   // q8_0-region twin (dual-view block reads)
var g_pso_attn_tq4 : MetalComputePipeline?  // tq4-region twin (rotated-basis nibble reads)
var g_pso_attn_nv4 : MetalComputePipeline?  //! the nvfp4-region twin: e2m1 nibbles under a scale byte a sixteen elements
var g_pso_attnp16 : MetalComputePipeline?
var g_pso_attnp32 : MetalComputePipeline?
var g_pso_attnp_q8 : MetalComputePipeline?
var g_pso_attnp_tq4 : MetalComputePipeline?
var g_pso_attnp_nv4 : MetalComputePipeline?
var g_pso_attncomb : MetalComputePipeline?
var g_pso_rpst16 : MetalComputePipeline?
var g_pso_qkn16 : MetalComputePipeline?    //! the fused q/k norm + rope + store (`GkQknRopeKv`): f16 / f32 regions, one row and rows
var g_pso_qkn32 : MetalComputePipeline?
var g_pso_qknb16 : MetalComputePipeline?
var g_pso_qknb32 : MetalComputePipeline?
var g_pso_rpst32 : MetalComputePipeline?
var g_pso_rpst_q8 : MetalComputePipeline?   // per-32-block quantizing store
var g_pso_rpst_tq4 : MetalComputePipeline?  // threadgroup-per-head FWHT + quantizing store
var g_pso_rpst_nv4 : MetalComputePipeline?  //! the nvfp4 store: a simdgroup a 32-element half of a group, sixteen lanes a scale byte
var g_pso_unsign : MetalComputePipeline?    // the tq4 attention-output un-rotate
var g_pso_fwht_sign : MetalComputePipeline? //! the tq4 rotation of a window's query rows
var g_pso_qknorm : MetalComputePipeline?    // per-head QK RMSNorm prepass (MSL owned by prefill)
var g_pso_dn_ba : MetalComputePipeline?     // DeltaNet β/α batched narrow GEMV (prefill-only dispatch)
var g_pso_moe_router_b : MetalComputePipeline?   // position-blocked router / f32-slab GEMV (prefill-only dispatch)

var g_pso_argmax_rows : MetalComputePipeline?   // the same-slab verify's per-row accept-walk argmax
var g_pso_argmax_slices : MetalComputePipeline?   //!< the two-pass argmax: a row's vocab folded a slice a threadgroup
var g_pso_argmax_merge : MetalComputePipeline?    //!< ... and the slices folded a row
var g_argmax_pv : MetalBuffer?   //!< the slices' maxima, `ARGMAX_PART_ROWS` rows of them
var g_argmax_pi : MetalBuffer?   //!< ... and the ids holding them
var g_pso_copy_row : MetalComputePipeline?   // zero-copy logits: staging row -> wrapped session storage
var g_pso_copy_bytes : MetalComputePipeline?   //! a byte run between two buffers: K/V rows region <-> pool page, a recurrent checkpoint row
var g_pso_emb : MetalComputePipeline?
var g_pso_emb_kq_k4 : MetalComputePipeline?     //! the token-table gather, one stamp a superblock format
var g_pso_emb_kq_k5 : MetalComputePipeline?
var g_pso_emb_kq_k6 : MetalComputePipeline?
var g_pso_emb_kq_iq4xs : MetalComputePipeline?
var g_pso_emb_kq_iq3s4 : MetalComputePipeline?
var g_pso_emb_kq_iq4nl : MetalComputePipeline?
var g_pso_emb_kq_q40 : MetalComputePipeline?
var g_pso_emb_kq_nv4 : MetalComputePipeline?
var g_pso_emb_kq_k3 : MetalComputePipeline?
var g_pso_emb_kq_k2 : MetalComputePipeline?
var g_pso_emb_kq_tq2 : MetalComputePipeline?
var g_pso_emb_kq_iq1s : MetalComputePipeline?
var g_pso_emb_kq_iq1m : MetalComputePipeline?
var g_pso_emb_kq_tq1 : MetalComputePipeline?
var g_pso_emb_kq_iq3s : MetalComputePipeline?
var g_pso_emb_kq_iq3xxs : MetalComputePipeline?
var g_pso_emb_kq_iq2s : MetalComputePipeline?
var g_pso_emb_kq_iq2xs : MetalComputePipeline?
var g_pso_emb_kq_iq2xxs : MetalComputePipeline?
var g_pso_emb_b32_q51 : MetalComputePipeline?       //! the per-32 token-table gathers
var g_pso_emb_b32_iq4nl32 : MetalComputePipeline?
var g_pso_emb_b32_q4032 : MetalComputePipeline?
var g_pso_emb_b32_q5032 : MetalComputePipeline?
var g_pso_emb_b32_mlx4 : MetalComputePipeline?
var g_pso_emb_b32_q20 : MetalComputePipeline?
var g_pso_emb_b32_q10 : MetalComputePipeline?
var g_pso_emb_b32_mlx8 : MetalComputePipeline?
var g_pso_emb_b32_mlx4b : MetalComputePipeline?
var g_pso_emb_b32_mlx8b : MetalComputePipeline?
var g_pso_emb_b32_mlx6b : MetalComputePipeline?
var g_pso_moe_router : MetalComputePipeline?   // MoE (Wave C): router GEMV over the fp32 slab
var g_pso_moe_router_half : MetalComputePipeline?     //!< a routed layer's router off its f16 rows, x rounded to a half
var g_pso_moe_router_half_n : MetalComputePipeline?   //!< ... over the residual stream, x normed in the prologue (the fat chain's router)
var g_pso_moe_router_half_b : MetalComputePipeline?   //!< ... position-blocked (the window's router off the tile)
var g_pso_moe_select : MetalComputePipeline?   // softmax + top-k + renorm (one simdgroup)
var g_pso_moe_select_512 : MetalComputePipeline?   // the 16-deep ladder past 256 experts
var g_pso_moe_select_ds : MetalComputePipeline?   //! the select with the per-expert down scales (gemma-4)
var g_pso_moe_select_512_ds : MetalComputePipeline?
var g_pso_moe_gemv_q8 : MetalComputePipeline?  // expert-indexed GEMV twins (grid.y = slot)
var g_pso_moe_kq_k4 : MetalComputePipeline?
var g_pso_moe_kq_k3 : MetalComputePipeline?
var g_pso_moe_kq_iq3s : MetalComputePipeline?
var g_pso_moe_kq_iq3s_f4 : MetalComputePipeline?   //!< the gathered iq3s f4-slab twin, compiled only behind the crown "kq_gemv_iq3s_f4"
var g_pso_moe_gu_iq3s_f4 : MetalComputePipeline?   //!< ... and the routed gate + up + act over two iq3s stacks, behind the same crown
var g_pso_moe_kq_iq3xxs : MetalComputePipeline?
var g_pso_moe_kq_iq2s : MetalComputePipeline?
var g_pso_moe_kq_iq2xs : MetalComputePipeline?
var g_pso_moe_kq_iq2xxs : MetalComputePipeline?
var g_pso_moe_kq_iq4xs : MetalComputePipeline?
var g_pso_moe_gu_iq4xs : MetalComputePipeline?     //! the fat chain's routed gate + up + act
var g_pso_moe_down2_iq4xs : MetalComputePipeline?  //! ... and its routed down + shared down + combine onto the stream
var g_pso_moe_union, g_pso_moe_gu_union_iq4xs, g_pso_moe_dn_union_iq4xs, g_pso_moe_down2p_iq4xs : MetalComputePipeline?   //! the rows' expert union and its pair
var g_pso_moe_tiles, g_pso_moe_dn_tiles_mlx4b : MetalComputePipeline?   //! the routed down's row tiles: their list's pass and the mlx4b down over them
var g_pso_moe_gu_mlx4b_live : MetalComputePipeline?   //! the fused gate and up under a step's live rows
var g_pso_moe_down2_iq4nl32 : MetalComputePipeline?          //! the iq4nl32 routed down's four stamps: the shared down iq4nl32 or q8, landed on the row or into the hc streams
var g_pso_moe_down2_iq4nl32_hc : MetalComputePipeline?
var g_pso_moe_down2_iq4nl32_shq8 : MetalComputePipeline?
var g_pso_moe_down2_iq4nl32_shq8_hc : MetalComputePipeline?
var g_pso_moe_down2_mlx4b, g_pso_moe_down2_mlx4b_hc, g_pso_moe_down2_mlx8b, g_pso_moe_down2_mlx8b_hc : MetalComputePipeline?   //! the routed pair's down over affine stacks
var g_pso_moe_gu_mlx4b, g_pso_moe_gu_mlx8b : MetalComputePipeline?   //! ... and its gate and up
var g_pso_moe_kq_iq3s4 : MetalComputePipeline?
var g_pso_moe_kq_q40 : MetalComputePipeline?
var g_pso_moe_kq_nv4 : MetalComputePipeline?
var g_pso_moe_kq_iq4nl : MetalComputePipeline?
var g_pso_moe_kq_k2 : MetalComputePipeline?
var g_pso_moe_kq_tq2 : MetalComputePipeline?
var g_pso_moe_kq_iq1s : MetalComputePipeline?
var g_pso_moe_kq_iq1m : MetalComputePipeline?
var g_pso_moe_kq_tq1 : MetalComputePipeline?
var g_pso_moe_kq_k5 : MetalComputePipeline?
var g_pso_moe_kq_k6 : MetalComputePipeline?
var g_pso_moe_combine : MetalComputePipeline?  // weighted top-k reduce into the w2 write shape
var g_pso_moe_combine_sh : MetalComputePipeline?   //! ... with the gated shared expert's rows added
var g_pso_moe_combine_sh_hc : MetalComputePipeline?   //! ... scattered into the hyper-connection streams
var g_pso_moe_comb_g4 : MetalComputePipeline?   //! the gemma-4 MoE step (`MetalMoeCombG4`), its f16-twin and window stamps
var g_pso_moe_comb_g4_hx : MetalComputePipeline?
var g_pso_moe_comb_g4_pf : MetalComputePipeline?
var g_pso_g4rnorm : MetalComputePipeline?      // gemma4 MoE router-input norm (stage 3)
var g_pso_swiglu_oai : MetalComputePipeline?   // gpt-oss clamped swiglu (stage 4)
var g_pso_moe_gemv_mx4 : MetalComputePipeline?  // gpt-oss MXFP4 expert GEMV
var g_pso_moe_gemv_q51 : MetalComputePipeline?  // Q5_1 expert GEMV (per-32 planes)
var g_pso_moe_gemv_iq4nl32 : MetalComputePipeline?  // IQ4_NL per-32 expert GEMV
var g_pso_kq_q51 : MetalComputePipeline?           //! dense Q5_1 GEMV (per-32 planes)
var g_pso_kq_iq4nl32 : MetalComputePipeline?       //! dense IQ4_NL per-32 GEMV
var g_pso_b32_mvb2_q51 : MetalComputePipeline?     //! the per-32 small-batch forms, two / four / eight x columns a group
var g_pso_b32_mvb4_q51 : MetalComputePipeline?
var g_pso_b32_mvb8_q51 : MetalComputePipeline?
var g_pso_b32_mvb2_iq4nl32 : MetalComputePipeline?
var g_pso_b32_mvb4_iq4nl32 : MetalComputePipeline?
var g_pso_b32_mvb8_iq4nl32 : MetalComputePipeline?
var g_pso_kq_q51_ks : MetalComputePipeline?        //! the narrow-plane per-32 stamps: one row a threadgroup, K split four ways
var g_pso_kq_iq4nl32_ks : MetalComputePipeline?
var g_pso_b32_mvb2_q51_ks : MetalComputePipeline?
var g_pso_b32_mvb4_q51_ks : MetalComputePipeline?
var g_pso_b32_mvb8_q51_ks : MetalComputePipeline?
var g_pso_b32_mvb2_iq4nl32_ks : MetalComputePipeline?
var g_pso_b32_mvb4_iq4nl32_ks : MetalComputePipeline?
var g_pso_b32_mvb8_iq4nl32_ks : MetalComputePipeline?
var g_pso_moe_gemv_q4032 : MetalComputePipeline?   //! the q4032 stamps: the iq4nl32 set under the linear code
var g_pso_kq_q4032 : MetalComputePipeline?
var g_pso_kq_q4032_ks : MetalComputePipeline?
var g_pso_b32_mvb2_q4032 : MetalComputePipeline?
var g_pso_b32_mvb4_q4032 : MetalComputePipeline?
var g_pso_b32_mvb8_q4032 : MetalComputePipeline?
var g_pso_b32_mvb2_q4032_ks : MetalComputePipeline?
var g_pso_b32_mvb4_q4032_ks : MetalComputePipeline?
var g_pso_b32_mvb8_q4032_ks : MetalComputePipeline?
var g_pso_kq_mm_b4032 : MetalComputePipeline?
var g_pso_moe_gemv_q5032 : MetalComputePipeline?   //! the q5032 stamps: the codebook set over q51's quant block, the code q - 16
var g_pso_kq_q5032 : MetalComputePipeline?
var g_pso_kq_q5032_ks : MetalComputePipeline?
var g_pso_b32_mvb2_q5032 : MetalComputePipeline?
var g_pso_b32_mvb4_q5032 : MetalComputePipeline?
var g_pso_b32_mvb8_q5032 : MetalComputePipeline?
var g_pso_b32_mvb2_q5032_ks : MetalComputePipeline?
var g_pso_b32_mvb4_q5032_ks : MetalComputePipeline?
var g_pso_b32_mvb8_q5032_ks : MetalComputePipeline?
var g_pso_kq_mm_b5032 : MetalComputePipeline?
var g_pso_moe_gemv_mlx4 : MetalComputePipeline?   //! the affine members' stamps: codes verbatim under the 64-group (scale, bias) pair
var g_pso_moe_gemv_q20 : MetalComputePipeline?
var g_pso_moe_gemv_q10 : MetalComputePipeline?
var g_pso_moe_gemv_mlx8 : MetalComputePipeline?
var g_pso_moe_gemv_mlx4b : MetalComputePipeline?
var g_pso_moe_gemv_mlx8b : MetalComputePipeline?
var g_pso_moe_gemv_q51_w : MetalComputePipeline?   //! the expert-indexed wide stamps, one a `B32_MOE_WIDE_FMTS` member
var g_pso_moe_gemv_q5032_w : MetalComputePipeline?
var g_pso_moe_gemv_mlx4_w : MetalComputePipeline?
var g_pso_moe_gemv_q20_w : MetalComputePipeline?
var g_pso_moe_gemv_q10_w : MetalComputePipeline?
var g_pso_moe_gemv_mlx8_w : MetalComputePipeline?
var g_pso_moe_gemv_mlx4b_w : MetalComputePipeline?
var g_pso_moe_gemv_mlx8b_w : MetalComputePipeline?
var g_pso_kq_mm_mlx4 : MetalComputePipeline?
var g_pso_kq_mm_q20 : MetalComputePipeline?
var g_pso_kq_mm_q10 : MetalComputePipeline?
var g_pso_kq_mm_mlx8 : MetalComputePipeline?
var g_pso_kq_mm_mlx4b : MetalComputePipeline?
var g_pso_kq_mm_mlx8b : MetalComputePipeline?
var g_pso_kq_mm_mlx6b : MetalComputePipeline?
var g_pso_kq_mlx4 : MetalComputePipeline?
var g_pso_kq_q20 : MetalComputePipeline?
var g_pso_kq_q10 : MetalComputePipeline?
var g_pso_kq_mlx4_ks : MetalComputePipeline?
var g_pso_kq_q20_ks : MetalComputePipeline?
var g_pso_kq_q10_ks : MetalComputePipeline?
var g_pso_b32_mvb2_mlx4 : MetalComputePipeline?
var g_pso_b32_mvb2_q20 : MetalComputePipeline?
var g_pso_b32_mvb2_q10 : MetalComputePipeline?
var g_pso_b32_mvb4_mlx4 : MetalComputePipeline?
var g_pso_b32_mvb4_q20 : MetalComputePipeline?
var g_pso_b32_mvb4_q10 : MetalComputePipeline?
var g_pso_b32_mvb8_mlx4 : MetalComputePipeline?
var g_pso_b32_mvb8_q20 : MetalComputePipeline?
var g_pso_b32_mvb8_q10 : MetalComputePipeline?
var g_pso_b32_mvb2_mlx4_ks : MetalComputePipeline?
var g_pso_b32_mvb2_q20_ks : MetalComputePipeline?
var g_pso_b32_mvb2_q10_ks : MetalComputePipeline?
var g_pso_b32_mvb4_mlx4_ks : MetalComputePipeline?
var g_pso_b32_mvb4_q20_ks : MetalComputePipeline?
var g_pso_b32_mvb4_q10_ks : MetalComputePipeline?
var g_pso_b32_mvb8_mlx4_ks : MetalComputePipeline?
var g_pso_b32_mvb8_q20_ks : MetalComputePipeline?
var g_pso_b32_mvb8_q10_ks : MetalComputePipeline?
var g_pso_kq_mlx8 : MetalComputePipeline?
var g_pso_kq_mlx8_ks : MetalComputePipeline?
var g_pso_b32_mvb2_mlx8 : MetalComputePipeline?
var g_pso_b32_mvb4_mlx8 : MetalComputePipeline?
var g_pso_b32_mvb8_mlx8 : MetalComputePipeline?
var g_pso_b32_mvb2_mlx8_ks : MetalComputePipeline?
var g_pso_b32_mvb4_mlx8_ks : MetalComputePipeline?
var g_pso_b32_mvb8_mlx8_ks : MetalComputePipeline?
var g_pso_kq_mlx4b : MetalComputePipeline?
var g_pso_kq_mlx4b_ks : MetalComputePipeline?
var g_pso_b32_mvb2_mlx4b : MetalComputePipeline?
var g_pso_b32_mvb4_mlx4b : MetalComputePipeline?
var g_pso_b32_mvb8_mlx4b : MetalComputePipeline?
var g_pso_b32_mvb2_mlx4b_ks : MetalComputePipeline?
var g_pso_b32_mvb4_mlx4b_ks : MetalComputePipeline?
var g_pso_b32_mvb8_mlx4b_ks : MetalComputePipeline?
var g_pso_kq_mlx8b : MetalComputePipeline?
var g_pso_kq_mlx8b_ks : MetalComputePipeline?
var g_pso_b32_mvb2_mlx8b : MetalComputePipeline?
var g_pso_b32_mvb4_mlx8b : MetalComputePipeline?
var g_pso_b32_mvb8_mlx8b : MetalComputePipeline?
var g_pso_b32_mvb2_mlx8b_ks : MetalComputePipeline?
var g_pso_b32_mvb4_mlx8b_ks : MetalComputePipeline?
var g_pso_b32_mvb8_mlx8b_ks : MetalComputePipeline?
var g_pso_kq_q51_w : MetalComputePipeline?
var g_pso_kq_iq4nl32_w : MetalComputePipeline?
var g_pso_kq_q4032_w : MetalComputePipeline?
var g_pso_kq_q5032_w : MetalComputePipeline?
var g_pso_kq_mlx4_w : MetalComputePipeline?
var g_pso_kq_q20_w : MetalComputePipeline?
var g_pso_kq_q10_w : MetalComputePipeline?
var g_pso_kq_mlx8_w : MetalComputePipeline?
var g_pso_kq_mlx4b_w : MetalComputePipeline?
var g_pso_kq_mlx8b_w : MetalComputePipeline?
var g_pso_kq_q51_glu : MetalComputePipeline?
var g_pso_kq_iq4nl32_glu : MetalComputePipeline?
var g_pso_kq_q4032_glu : MetalComputePipeline?
var g_pso_kq_q5032_glu : MetalComputePipeline?
var g_pso_kq_mlx4_glu : MetalComputePipeline?
var g_pso_kq_q20_glu : MetalComputePipeline?
var g_pso_kq_q10_glu : MetalComputePipeline?
var g_pso_kq_mlx8_glu : MetalComputePipeline?
var g_pso_kq_mlx4b_glu : MetalComputePipeline?
var g_pso_kq_mlx8b_glu : MetalComputePipeline?
var g_pso_kq_mlx6b : MetalComputePipeline?
var g_pso_kq_mlx6b_ks : MetalComputePipeline?
var g_pso_kq_mlx6b_w : MetalComputePipeline?
var g_pso_kq_mlx6b_glu : MetalComputePipeline?
var g_pso_b32_mvb2_mlx6b : MetalComputePipeline?
var g_pso_b32_mvb4_mlx6b : MetalComputePipeline?
var g_pso_b32_mvb8_mlx6b : MetalComputePipeline?
var g_pso_b32_mvb2_mlx6b_ks : MetalComputePipeline?
var g_pso_b32_mvb4_mlx6b_ks : MetalComputePipeline?
var g_pso_b32_mvb8_mlx6b_ks : MetalComputePipeline?
var g_mx4_vtab : MetalBuffer?                   // [16] signed doubled-e2m1 values
var g_pso_dn_conv : MetalComputePipeline?      // deltanet (Wave D): causal conv + SiLU
var g_pso_dn_conv_hx : MetalComputePipeline?   //! the same storing the rows' f16 twin (the window's half-row walk)
var g_pso_dn_conv_n : MetalComputePipeline?    //! ... and the q/k L2 norm in one pass (`GkDnConv`)
var g_pso_dn_conv_n4 : MetalComputePipeline?
var g_pso_dn_hist : MetalComputePipeline?      // conv-history advance
var g_pso_st2_im2col : MetalComputePipeline?
var g_pso_st2_conv_mm : MetalComputePipeline?
var g_pso_st2_conv_tr_mm : MetalComputePipeline?
var g_pso_f32_exact_mm : MetalComputePipeline?
var g_pso_st2_conv_exact_mm : MetalComputePipeline?
var g_pso_st2_conv_tr_exact_mm : MetalComputePipeline?
var g_pso_st2_q8_exact_mm : MetalComputePipeline?
var g_pso_st2_q8_conv_mm : MetalComputePipeline?
var g_pso_st2_q8_conv_exact_mm : MetalComputePipeline?
var g_pso_st2_q8_conv_tr_mm : MetalComputePipeline?
var g_pso_st2_q8_conv_tr_exact_mm : MetalComputePipeline?
var g_pso_st2_k4_exact_mm : MetalComputePipeline?
var g_pso_st2_k4_conv_mm : MetalComputePipeline?
var g_pso_st2_k4_conv_exact_mm : MetalComputePipeline?
var g_pso_st2_k4_conv_tr_mm : MetalComputePipeline?
var g_pso_st2_k4_conv_tr_exact_mm : MetalComputePipeline?
var g_pso_st2_k5_exact_mm : MetalComputePipeline?
var g_pso_st2_k5_conv_mm : MetalComputePipeline?
var g_pso_st2_k5_conv_exact_mm : MetalComputePipeline?
var g_pso_st2_k5_conv_tr_mm : MetalComputePipeline?
var g_pso_st2_k5_conv_tr_exact_mm : MetalComputePipeline?
var g_pso_st2_k6_exact_mm : MetalComputePipeline?
var g_pso_st2_k6_conv_mm : MetalComputePipeline?
var g_pso_st2_k6_conv_exact_mm : MetalComputePipeline?
var g_pso_st2_k6_conv_tr_mm : MetalComputePipeline?
var g_pso_st2_k6_conv_tr_exact_mm : MetalComputePipeline?
var g_pso_st2_f16_exact_mm : MetalComputePipeline?
var g_pso_st2_f16_conv_mm : MetalComputePipeline?
var g_pso_st2_f16_conv_exact_mm : MetalComputePipeline?
var g_pso_st2_f16_conv_tr_mm : MetalComputePipeline?
var g_pso_st2_f16_conv_tr_exact_mm : MetalComputePipeline?
var g_pso_st2_colstats : MetalComputePipeline?
var g_pso_row_gather : MetalComputePipeline?
var g_pso_st2_lstm_q8 : MetalComputePipeline?   //!< the recurrence over its stored Q8_0 blocks
var g_pso_pk_add_ln : MetalComputePipeline?
var g_pso_tw_rms : MetalComputePipeline?        //!< the towers' rms rows on the layernorm template's RMS arm
var g_pso_tw_patch_im2col : MetalComputePipeline?   //!< the vision stems' patch im2col over the uploaded planes
var g_pso_tw_add_ln : MetalComputePipeline?     //!< the biased residual seam with its next layernorm
var g_pso_tw_add_rms : MetalComputePipeline?    //!< ... with its next rms (qwen25v)
var g_pso_tw_add_post_rms : MetalComputePipeline?   //!< the post-normed seam with its next rms (gemma4v)
var g_pso_tw_rope_tab : MetalComputePipeline?   //!< the vision towers' NEOX table rope
var g_pso_tw_bias_gate : MetalComputePipeline?  //!< a gated hidden with its bias rows (qwen25v)
var g_pso_dn_l2 : MetalComputePipeline?        // q/k per-head L2 norm + q pre-scale
var g_pso_dn_l2_hx : MetalComputePipeline?     //! the same storing the normed rows' f16 twin
var g_pso_dn_scan : MetalComputePipeline?      // the fused sequential delta rule
var g_pso_dn_step_fused : MetalComputePipeline?   //! the single row's conv + scan + gate in one dispatch (the fat chain)
var g_pso_dn_rows_fused : MetalComputePipeline?   //! a group's rows through conv + scan + gate in one dispatch (the verify)
var g_pso_dn_rows_fold : MetalComputePipeline?    //! ... with the previous verify's kept rows folded at its head
var g_pso_dn_scan_h : MetalComputePipeline?    // its stamp over half rows and prepared gates
var g_pso_dn_scan_st16 : MetalComputePipeline?         //! the recurrent stamps over a state kept as halves (`dn_step_state_half`)
var g_pso_dn_step_fused_st16 : MetalComputePipeline?
var g_pso_dn_rows_fused_st16 : MetalComputePipeline?
var g_pso_dn_rows_fold_st16 : MetalComputePipeline?
var g_pso_dn_scan_h_st16 : MetalComputePipeline?
var g_pso_dn_prep : MetalComputePipeline?      // the gates' prepare pass
var g_pso_dn_gate : MetalComputePipeline?      // z-gated out-norm
var g_pso_dn_gate_hx : MetalComputePipeline?   //! the same storing the gated rows' f16 twin
var g_pso_dn_gate_sig : MetalComputePipeline?  // ... its σ(z) twin (qwen4exp)
var g_pso_dn_deint : MetalComputePipeline?     // 2x-wide [q|gate] deinterleave
var g_pso_hc_norm : MetalComputePipeline?      // hyper-connections: the grouped stream norm
var g_pso_hc_lo : MetalComputePipeline?        // ... silu(lo / hc) on the low-rank row
var g_pso_hc_init : MetalComputePipeline?      // ... the wide residual rows as hc copies of the embed rows
var g_pso_cat2 : MetalComputePipeline?         //! the MTP head's [a ; b] eh_proj input rows
var g_pso_hc_mix : MetalComputePipeline?       // ... the sigmoid-gated stream mean
var g_pso_hc_mix_h : MetalComputePipeline?     //! ... storing the block input rows' f16 twin beside them
var g_pso_hc_combine : MetalComputePipeline?   // ... the scatter of a block output into the streams
var g_pso_hc_stream_mean : MetalComputePipeline?   //! ... the streams' plain mean: the layer output rows the block drafter reads
var g_pso_ple_gate : MetalComputePipeline?     // the n-gram side input's per-stream gate + conv-input row
var g_pso_ngram_gather : MetalComputePipeline? // the n-gram side input's hashed table rows
var g_pso_ple_conv : MetalComputePipeline?     // ... its dilated causal conv + residual add
var g_pso_sigmul : MetalComputePipeline?       // x ⊙ σ(g) — the gated-attention out-gate
var g_pso_sigmul_hx : MetalComputePipeline?    //! the same storing the gated rows' f16 twin (the window's out projection reads it)
var g_pso_qkvrs16 : MetalComputePipeline?   // fused QKV+rope+store (s16 path)
var g_pso_qkvrs32 : MetalComputePipeline?
var g_pso_w13sw : MetalComputePipeline?
var g_pso_w13sw_sg : MetalComputePipeline?   // its row-per-simdgroup form
var g_pso_kq_k4 : MetalComputePipeline?
var g_pso_kq_k5 : MetalComputePipeline?
var g_pso_kq_k5c : MetalComputePipeline?   // the select-form nr0=1 twin — n < 3072 / small-d sites
var g_pso_kq_k6 : MetalComputePipeline?
var g_pso_kq_iq4xs : MetalComputePipeline?
var g_pso_kq_fat_iq4xs : MetalComputePipeline?      //! the fat-threadgroup family: plain, normed prologue, add epilogue, normed + act + the x store
var g_pso_kq_fat_iq4xs_n : MetalComputePipeline?
var g_pso_kq_fat_iq4xs_a : MetalComputePipeline?
var g_pso_kq_fat_iq4xs_nx : MetalComputePipeline?
var g_pso_kq_fat_iq3s4 : MetalComputePipeline?
var g_pso_kq_fat_iq3s4_n : MetalComputePipeline?
var g_pso_kq_fat_iq3s4_a : MetalComputePipeline?
var g_pso_kq_fat_iq3s4_nx : MetalComputePipeline?
var g_pso_kq_fat_iq4nl : MetalComputePipeline?
var g_pso_kq_fat_iq4nl_n : MetalComputePipeline?
var g_pso_kq_fat_iq4nl_a : MetalComputePipeline?
var g_pso_kq_fat_iq4nl_nx : MetalComputePipeline?
var g_pso_kq_fat_q40 : MetalComputePipeline?
var g_pso_kq_fat_q40_n : MetalComputePipeline?
var g_pso_kq_fat_q40_a : MetalComputePipeline?
var g_pso_kq_fat_q40_nx : MetalComputePipeline?
var g_pso_kq_fat_nv4 : MetalComputePipeline?
var g_pso_kq_fat_nv4_n : MetalComputePipeline?
var g_pso_kq_fat_nv4_a : MetalComputePipeline?
var g_pso_kq_fat_nv4_nx : MetalComputePipeline?
var g_pso_kq_fat_k4 : MetalComputePipeline?
var g_pso_kq_fat_k4_n : MetalComputePipeline?
var g_pso_kq_fat_k4_a : MetalComputePipeline?
var g_pso_kq_fat_k4_nx : MetalComputePipeline?
var g_pso_kq_fat_k5 : MetalComputePipeline?
var g_pso_kq_fat_k5_n : MetalComputePipeline?
var g_pso_kq_fat_k5_a : MetalComputePipeline?
var g_pso_kq_fat_k5_nx : MetalComputePipeline?
var g_pso_kq_fat_k6 : MetalComputePipeline?
var g_pso_kq_fat_k6_n : MetalComputePipeline?
var g_pso_kq_fat_k6_a : MetalComputePipeline?
var g_pso_kq_fat_k6_nx : MetalComputePipeline?
var g_pso_kq_fat_k3 : MetalComputePipeline?
var g_pso_kq_fat_k3_n : MetalComputePipeline?
var g_pso_kq_fat_k3_a : MetalComputePipeline?
var g_pso_kq_fat_k3_nx : MetalComputePipeline?
var g_pso_kq_fat_k2 : MetalComputePipeline?
var g_pso_kq_fat_k2_n : MetalComputePipeline?
var g_pso_kq_fat_k2_a : MetalComputePipeline?
var g_pso_kq_fat_k2_nx : MetalComputePipeline?
var g_pso_q8_fat : MetalComputePipeline?
var g_pso_q8_fat_n : MetalComputePipeline?
var g_pso_q8_fat_a : MetalComputePipeline?
var g_pso_q8_fat_nx : MetalComputePipeline?
var g_pso_kq_fat_mlx4 : MetalComputePipeline?
var g_pso_kq_fat_mlx4_n : MetalComputePipeline?
var g_pso_kq_fat_mlx4_a : MetalComputePipeline?
var g_pso_kq_fat_mlx4_nx : MetalComputePipeline?
var g_pso_kq_fat_mlx8 : MetalComputePipeline?
var g_pso_kq_fat_mlx8_n : MetalComputePipeline?
var g_pso_kq_fat_mlx8_a : MetalComputePipeline?
var g_pso_kq_fat_mlx8_nx : MetalComputePipeline?
var g_pso_kq_fat_mlx4b : MetalComputePipeline?
var g_pso_kq_fat_mlx4b_n : MetalComputePipeline?
var g_pso_kq_fat_mlx4b_a : MetalComputePipeline?
var g_pso_kq_fat_mlx4b_nx : MetalComputePipeline?
var g_pso_kq_fat_mlx8b : MetalComputePipeline?
var g_pso_kq_fat_mlx8b_n : MetalComputePipeline?
var g_pso_kq_fat_mlx8b_a : MetalComputePipeline?
var g_pso_kq_fat_mlx8b_nx : MetalComputePipeline?
var g_pso_rg_mlx4_n : MetalComputePipeline?
var g_pso_rg_mlx4_a : MetalComputePipeline?
var g_pso_rg_mlx4_nx : MetalComputePipeline?
var g_pso_rg_mlx4_p : MetalComputePipeline?
var g_pso_rg_mlx8_n : MetalComputePipeline?
var g_pso_rg_mlx8_a : MetalComputePipeline?
var g_pso_rg_mlx8_nx : MetalComputePipeline?
var g_pso_rg_mlx8_p : MetalComputePipeline?
var g_pso_rg_mlx4b_n : MetalComputePipeline?
var g_pso_rg_mlx4b_a : MetalComputePipeline?
var g_pso_rg_mlx4b_nx : MetalComputePipeline?
var g_pso_rg_mlx4b_p : MetalComputePipeline?
var g_pso_rg_mlx8b_n : MetalComputePipeline?
var g_pso_rg_mlx8b_a : MetalComputePipeline?
var g_pso_rg_mlx8b_nx : MetalComputePipeline?
var g_pso_rg_mlx8b_p : MetalComputePipeline?
var g_pso_kq_iq3s4 : MetalComputePipeline?
var g_pso_kq_mvb2_iq3s4 : MetalComputePipeline?
var g_pso_kq_mvb4_iq3s4 : MetalComputePipeline?
var g_pso_kq_mvb8_iq3s4 : MetalComputePipeline?
var g_pso_kq_mm_b35 : MetalComputePipeline?   //!< the iq3s4 base mul_mm (the iq4xs walk over the odd codebook)
var g_pso_kq_k3 : MetalComputePipeline?
var g_pso_kq_mvb2_k4 : MetalComputePipeline?   // batch B=2..8: the kq ext small-batch mv twins
var g_pso_kq_mvb2_k4r2 : MetalComputePipeline?   // the k4 twin's two-row register tile (the `kq_mvb2_k4_r2` crown)
var g_pso_kq_mvw2h_k4 : MetalComputePipeline?   // the k4 wide forms over the f16 twin of x: the single-row GEMV's lane map over 2, 4 and 8 x columns
var g_pso_kq_mvw4h_k4 : MetalComputePipeline?
var g_pso_kq_mvw8h_k4 : MetalComputePipeline?
var g_pso_kq_mvb4_k4 : MetalComputePipeline?
var g_pso_kq_mvb2_k5 : MetalComputePipeline?
var g_pso_kq_mvb4_k5 : MetalComputePipeline?
var g_pso_kq_mvb2_k6 : MetalComputePipeline?
var g_pso_kq_mvb4_k6 : MetalComputePipeline?
var g_pso_kq_mvb8_k4 : MetalComputePipeline?   // B=5..8 single-pass twins (in-graph A/B vs 2 x B4 groups)
var g_pso_kq_mvb8_k5 : MetalComputePipeline?
var g_pso_kq_mvb8_k6 : MetalComputePipeline?
var g_pso_kq_mvb2_iq4xs : MetalComputePipeline?
var g_pso_kq_mvb4_iq4xs : MetalComputePipeline?
var g_pso_kq_mvb8_iq4xs : MetalComputePipeline?
var g_pso_kq_mvb2_k3 : MetalComputePipeline?
var g_pso_kq_mvb4_k3 : MetalComputePipeline?
var g_pso_kq_mvb8_k3 : MetalComputePipeline?
var g_pso_kq_iq3s : MetalComputePipeline?
var g_pso_kq_mvb2_iq3s : MetalComputePipeline?
var g_pso_kq_mvb4_iq3s : MetalComputePipeline?
var g_pso_kq_mvb8_iq3s : MetalComputePipeline?
var g_pso_kq_mm_b33 : MetalComputePipeline?
var g_pso_kq_iq3xxs : MetalComputePipeline?
var g_pso_kq_iq4nl : MetalComputePipeline?
var g_pso_kq_k2 : MetalComputePipeline?
var g_pso_kq_tq2 : MetalComputePipeline?
var g_pso_kq_iq1s : MetalComputePipeline?
var g_pso_kq_iq1m : MetalComputePipeline?
var g_pso_kq_tq1 : MetalComputePipeline?
var g_pso_kq_mvb2_k2 : MetalComputePipeline?
var g_pso_kq_mvb2_tq2 : MetalComputePipeline?
var g_pso_kq_mvb2_iq1s : MetalComputePipeline?
var g_pso_kq_mvb2_iq1m : MetalComputePipeline?
var g_pso_kq_mvb2_tq1 : MetalComputePipeline?
var g_pso_kq_mvb4_k2 : MetalComputePipeline?
var g_pso_kq_mvb4_tq2 : MetalComputePipeline?
var g_pso_kq_mvb4_iq1s : MetalComputePipeline?
var g_pso_kq_mvb4_iq1m : MetalComputePipeline?
var g_pso_kq_mvb4_tq1 : MetalComputePipeline?
var g_pso_kq_mvb8_k2 : MetalComputePipeline?
var g_pso_kq_mvb8_tq2 : MetalComputePipeline?
var g_pso_kq_mvb8_iq1s : MetalComputePipeline?
var g_pso_kq_mvb8_iq1m : MetalComputePipeline?
var g_pso_kq_mvb8_tq1 : MetalComputePipeline?
var g_pso_kq_mm_b2 : MetalComputePipeline?
var g_pso_kq_mm_b22 : MetalComputePipeline?
var g_pso_kq_mm_b13 : MetalComputePipeline?
var g_pso_kq_mm_b16 : MetalComputePipeline?
var g_pso_kq_mm_b21 : MetalComputePipeline?
var g_pso_kq_mvb2_iq4nl : MetalComputePipeline?
var g_pso_kq_mvb4_iq4nl : MetalComputePipeline?
var g_pso_kq_mvb8_iq4nl : MetalComputePipeline?
var g_pso_kq_mm_b45 : MetalComputePipeline?
var g_pso_kq_q40 : MetalComputePipeline?
var g_pso_kq_mvb2_q40 : MetalComputePipeline?
var g_pso_kq_mvb4_q40 : MetalComputePipeline?
var g_pso_kq_mvb8_q40 : MetalComputePipeline?
var g_pso_kq_mm_b40 : MetalComputePipeline?
var g_pso_kq_nv4 : MetalComputePipeline?   //! the nv4 stamps: the iq4 family under the UE4M3 byte pair
var g_pso_kq_mvb2_nv4 : MetalComputePipeline?
var g_pso_kq_mvb4_nv4 : MetalComputePipeline?
var g_pso_kq_mvb8_nv4 : MetalComputePipeline?
var g_pso_kq_mm_b49 : MetalComputePipeline?
var g_pso_kq_mm_b51 : MetalComputePipeline?
var g_pso_kq_mm_b4n32 : MetalComputePipeline?
var g_pso_kq_iq2s : MetalComputePipeline?
var g_pso_kq_mvb2_iq2s : MetalComputePipeline?
var g_pso_kq_mvb4_iq2s : MetalComputePipeline?
var g_pso_kq_mvb8_iq2s : MetalComputePipeline?
var g_pso_kq_mm_b23 : MetalComputePipeline?
var g_pso_kq_iq2xs : MetalComputePipeline?
var g_pso_kq_mvb2_iq2xs : MetalComputePipeline?
var g_pso_kq_mvb4_iq2xs : MetalComputePipeline?
var g_pso_kq_mvb8_iq2xs : MetalComputePipeline?
var g_pso_kq_mm_b24 : MetalComputePipeline?
var g_pso_kq_iq2xxs : MetalComputePipeline?
var g_pso_kq_iq2xxs_f4 : MetalComputePipeline?   //!< the f4-slab twin, compiled only behind its crown
var g_pso_kq_iq3s_f4 : MetalComputePipeline?     //!< the iq3s f4-slab twin (crown "kq_gemv_iq3s_f4")
var g_pso_kq_iq3xxs_f4 : MetalComputePipeline?   //!< the iq3xxs f4-slab twin (crown "kq_gemv_iq3xxs_f4")
var g_pso_kq_mvb2_iq2xxs : MetalComputePipeline?
var g_pso_kq_mvb4_iq2xxs : MetalComputePipeline?
var g_pso_kq_mvb8_iq2xxs : MetalComputePipeline?
var g_pso_kq_mm_b25 : MetalComputePipeline?
var g_pso_kq_mvb2_iq3xxs : MetalComputePipeline?
var g_pso_kq_mvb4_iq3xxs : MetalComputePipeline?
var g_pso_kq_mvb8_iq3xxs : MetalComputePipeline?
var g_pso_kq_mvb2h_k5 : MetalComputePipeline?   // the small-batch forms' half-x stamps (the per-format `kq_rows_half_<fmt>` crowns; k4 rides the wide forms)
var g_pso_kq_mvb4h_k5 : MetalComputePipeline?
var g_pso_kq_mvb8h_k5 : MetalComputePipeline?
var g_pso_kq_mvb2h_k6 : MetalComputePipeline?
var g_pso_kq_mvb4h_k6 : MetalComputePipeline?
var g_pso_kq_mvb8h_k6 : MetalComputePipeline?
var g_pso_kq_mvb2h_iq4xs : MetalComputePipeline?
var g_pso_kq_mvb4h_iq4xs : MetalComputePipeline?
var g_pso_kq_mvb8h_iq4xs : MetalComputePipeline?
var g_pso_kq_mvb2h_iq4nl : MetalComputePipeline?
var g_pso_kq_mvb4h_iq4nl : MetalComputePipeline?
var g_pso_kq_mvb8h_iq4nl : MetalComputePipeline?
var g_pso_kq_mvb2h_q40 : MetalComputePipeline?
var g_pso_kq_mvb4h_q40 : MetalComputePipeline?
var g_pso_kq_mvb8h_q40 : MetalComputePipeline?
var g_pso_kq_mvb2h_nv4 : MetalComputePipeline?
var g_pso_kq_mvb4h_nv4 : MetalComputePipeline?
var g_pso_kq_mvb8h_nv4 : MetalComputePipeline?
var g_pso_kq_mvb2h_k3 : MetalComputePipeline?
var g_pso_kq_mvb4h_k3 : MetalComputePipeline?
var g_pso_kq_mvb8h_k3 : MetalComputePipeline?
var g_pso_kq_mvb2h_iq3s : MetalComputePipeline?
var g_pso_kq_mvb4h_iq3s : MetalComputePipeline?
var g_pso_kq_mvb8h_iq3s : MetalComputePipeline?
var g_pso_kq_mvb2h_iq3xxs : MetalComputePipeline?
var g_pso_kq_mvb4h_iq3xxs : MetalComputePipeline?
var g_pso_kq_mvb8h_iq3xxs : MetalComputePipeline?
var g_pso_kq_mvb2h_k2 : MetalComputePipeline?
var g_pso_kq_mvb2h_tq2 : MetalComputePipeline?
var g_pso_kq_mvb2h_iq1s : MetalComputePipeline?
var g_pso_kq_mvb2h_iq1m : MetalComputePipeline?
var g_pso_kq_mvb2h_tq1 : MetalComputePipeline?
var g_pso_kq_mvb4h_k2 : MetalComputePipeline?
var g_pso_kq_mvb4h_tq2 : MetalComputePipeline?
var g_pso_kq_mvb4h_iq1s : MetalComputePipeline?
var g_pso_kq_mvb4h_iq1m : MetalComputePipeline?
var g_pso_kq_mvb4h_tq1 : MetalComputePipeline?
var g_pso_kq_mvb8h_k2 : MetalComputePipeline?
var g_pso_kq_mvb8h_tq2 : MetalComputePipeline?
var g_pso_kq_mvb8h_iq1s : MetalComputePipeline?
var g_pso_kq_mvb8h_iq1m : MetalComputePipeline?
var g_pso_kq_mvb8h_tq1 : MetalComputePipeline?
var g_pso_kq_mvb2h_iq2s : MetalComputePipeline?
var g_pso_kq_mvb4h_iq2s : MetalComputePipeline?
var g_pso_kq_mvb8h_iq2s : MetalComputePipeline?
var g_pso_kq_mvb2h_iq2xs : MetalComputePipeline?
var g_pso_kq_mvb4h_iq2xs : MetalComputePipeline?
var g_pso_kq_mvb8h_iq2xs : MetalComputePipeline?
var g_pso_kq_mvb2h_iq2xxs : MetalComputePipeline?
var g_pso_kq_mvb4h_iq2xxs : MetalComputePipeline?
var g_pso_kq_mvb8h_iq2xxs : MetalComputePipeline?
var g_pso_kq_mm_b34 : MetalComputePipeline?
var g_pso_kq_mm_b4 : MetalComputePipeline?   // batch B>=9: the prefill-owned kq mul_mm twins
var g_pso_kq_mm_b5 : MetalComputePipeline?
var g_pso_kq_mm_b6 : MetalComputePipeline?
var g_pso_kq_mm_b44 : MetalComputePipeline?
var g_pso_kq_mm_b3 : MetalComputePipeline?
// the batched-step set (P4): fixed-B GEMVs + the M-pad-32 GEMM twin (f32 X) + row-table kernels
var g_pso_gemv_b2 : MetalComputePipeline?
var g_pso_gemv_b4 : MetalComputePipeline?
var g_pso_mv_b2 : MetalComputePipeline?
var g_pso_mv_b4 : MetalComputePipeline?
var g_pso_w13sw_b2 : MetalComputePipeline?
var g_pso_w13sw_b4 : MetalComputePipeline?
var g_pso_gemm_b : MetalComputePipeline?
var g_pso_gemm_b_sk : MetalComputePipeline? // split-K twin (per-site policy)
var g_pso_skred : MetalComputePipeline?     // the split-K plane reduce
var g_pso_gemm64_b : MetalComputePipeline?  // 64-wide N tile (classifier site)
var g_gemm_b_tensor : bool                  // crowned tensor twins selected (no tgmem bind)
var g_gemm_b_sk_tensor : bool
var g_gemm64_b_tensor : bool
var g_pso_mm : MetalComputePipeline?        // the prefill module's MetalQ8MulMm (34B blob)
var g_pso_mm_sk : MetalComputePipeline?   //! the base tiles' split-K stamps, compiled by the prefill driver under its knees
var g_pso_kq_mm_b4_sk : MetalComputePipeline?
var g_pso_kq_mm_b5_sk : MetalComputePipeline?
var g_pso_kq_mm_b6_sk : MetalComputePipeline?
var g_pso_kq_mm_b44_sk : MetalComputePipeline?
var g_pso_kq_mm_b35_sk : MetalComputePipeline?
var g_pso_kq_mm_b3_sk : MetalComputePipeline?
var g_pso_kq_mm_b33_sk : MetalComputePipeline?
var g_pso_kq_mm_b34_sk : MetalComputePipeline?
var g_pso_kq_mm_b2_sk : MetalComputePipeline?
var g_pso_kq_mm_b22_sk : MetalComputePipeline?
var g_pso_kq_mm_b13_sk : MetalComputePipeline?
var g_pso_kq_mm_b16_sk : MetalComputePipeline?
var g_pso_kq_mm_b21_sk : MetalComputePipeline?
var g_pso_kq_mm_b23_sk : MetalComputePipeline?
var g_pso_kq_mm_b24_sk : MetalComputePipeline?
var g_pso_kq_mm_b25_sk : MetalComputePipeline?
var g_pso_kq_mm_b45_sk : MetalComputePipeline?
var g_pso_kq_mm_b40_sk : MetalComputePipeline?
var g_pso_kq_mm_b49_sk : MetalComputePipeline?
var g_pso_kq_mm_b51_sk : MetalComputePipeline?
var g_pso_kq_mm_b4n32_sk : MetalComputePipeline?
var g_pso_kq_mm_b4032_sk : MetalComputePipeline?
var g_pso_kq_mm_b5032_sk : MetalComputePipeline?
var g_pso_kq_mm_mlx4_sk : MetalComputePipeline?
var g_pso_kq_mm_q20_sk : MetalComputePipeline?
var g_pso_kq_mm_q10_sk : MetalComputePipeline?
var g_pso_kq_mm_mlx8_sk : MetalComputePipeline?
var g_pso_kq_mm_mlx4b_sk : MetalComputePipeline?
var g_pso_kq_mm_mlx8b_sk : MetalComputePipeline?
var g_pso_kq_mm_mlx6b_sk : MetalComputePipeline?
var g_pso_attnb16 : MetalComputePipeline?
var g_pso_attnb32 : MetalComputePipeline?
var g_pso_attnb_q8 : MetalComputePipeline?
var g_pso_attnb_tq4 : MetalComputePipeline?
var g_pso_attnpb16 : MetalComputePipeline?
var g_pso_attnpb32 : MetalComputePipeline?
var g_pso_attnpb_q8 : MetalComputePipeline?
var g_pso_attnpb_tq4 : MetalComputePipeline?
var g_pso_attncombb : MetalComputePipeline?
var g_pso_attnd16 : MetalComputePipeline?   // fused single-pass batch attention (hs 128)
var g_pso_attnd32 : MetalComputePipeline?
var g_pso_attndw16 : MetalComputePipeline?   // ... its head-of-256 pair
var g_pso_attndw32 : MetalComputePipeline?
var g_pso_attndx16 : MetalComputePipeline?   // ... and its head-of-512 pair
var g_pso_attndx32 : MetalComputePipeline?
var g_pso_attn_tile16 : MetalComputePipeline?   //! the tile form of the fused attention; null where it failed to build (the fused form serves)
var g_pso_attn_tilepk16 : MetalComputePipeline? //! ... and its packed stamp, null likewise
var g_pso_attn_all16 : MetalComputePipeline?    //! the all-queries form of a step's attention; null where it failed to build (the tile or fused form serves)
var g_pso_attn_all_q : MetalComputePipeline?    //! ... and its Q table's pass
var g_attn_all_ok = false                       //! ... both built and the form's probe passed on this box
var g_pso_attn_gather16 : MetalComputePipeline? //! the attention over a row's QSA pick list (`MetalSqAttnGatherF16`); null where it failed to build
var g_pso_attn_gather128 : MetalComputePipeline? //! ... at a head of 128 (`MetalSqAttnGather128F16`)
var g_pso_attn_all_q8, g_pso_attn_all_tq4, g_pso_attn_all_nv4 : MetalComputePipeline?   //! the all-queries form over a block codec's region; null where it failed to build
var g_pso_attn_gather_q8, g_pso_attn_gather_tq4, g_pso_attn_gather_nv4 : MetalComputePipeline?   //! ... its pick-list stamps at a head of 256
var g_pso_attn_gather128_q8, g_pso_attn_gather128_tq4, g_pso_attn_gather128_nv4 : MetalComputePipeline?   //! ... and of 128
var g_pso_attn_gather_q : MetalComputePipeline?  //! ... and their Q table's pass (`MetalSqAttnGatherQ`)
var g_pso_qsa_proj, g_pso_qsa_key, g_pso_qsa_query, g_pso_qsa_score, g_pso_qsa_select : MetalComputePipeline?   //! the QSA indexer's kernels; null where one failed to build
var g_pso_qsa_score_mt : MetalComputePipeline?   //! the indexer's scores on the matrix unit (`MetalQsaScoreMt`)
var g_qsa_score_mt_ok = false                    //! ... built and its probe passed on this box
var g_pso_qsa_select_bits : MetalComputePipeline?   //! the indexer's picks as bit masks (`MetalQsaSelectBits`), the window's masked flash's
var g_pso_attnd_q8 : MetalComputePipeline?   // the block-codec twins, a head of 64, 96 or 128 ...
var g_pso_attnd_tq4 : MetalComputePipeline?
var g_pso_attndw_q8 : MetalComputePipeline?   // ... of 256 ...
var g_pso_attndw_tq4 : MetalComputePipeline?
var g_pso_attndx_q8 : MetalComputePipeline?   // ... and of 512
var g_pso_attndx_tq4 : MetalComputePipeline?
var g_pso_attncombd : MetalComputePipeline?
var g_pso_dn_tape : MetalComputePipeline?     //! a recurrent layer's pre-scan operands of every group onto the verify's tape
var g_pso_preadd_xt, g_pso_geglu_side_xt, g_pso_attncombd_xt : MetalComputePipeline?   //! the rows8 table stamps of the stream residual, the side act and the attention combine
var g_pso_rpstb16 : MetalComputePipeline?
var g_pso_rpstb32 : MetalComputePipeline?
var g_pso_rpstb_q8 : MetalComputePipeline?
var g_pso_rpstb_tq4 : MetalComputePipeline?
var g_pso_pf_kv_store_f16 : MetalComputePipeline?   //! the prefill window's K/V rows normed, roped and stored into an f16 home
var g_pso_pf_kv_store_f32 : MetalComputePipeline?   //! the same into an f32 region
var g_pso_pf_kv_store_q8 : MetalComputePipeline?    //! ... a q8_0 one
var g_pso_pf_kv_store_tq4 : MetalComputePipeline?   //! ... a tq4 one
var g_pso_pf_kv_store_nv4 : MetalComputePipeline?   //! ... an nvfp4 one
var g_pso_rpstb_nv4 : MetalComputePipeline?
var g_pso_attnb_nv4, g_pso_attnpb_nv4 : MetalComputePipeline?   //! the batched pair's nvfp4 twins
var g_pso_attnd_nv4, g_pso_attndw_nv4, g_pso_attndx_nv4 : MetalComputePipeline?   //! the fused attention's nvfp4 trio
def arena_alloc(size : uint64) : int64 {
    let sz = route_step_of(size)   //! every slice starts on a route step
    for (i in range(length(g_arena_free))) {
        if (g_arena_free[i].size >= sz) {
            let off = g_arena_free[i].off
            if (g_arena_free[i].size == sz) {
                g_arena_free |> erase(i)
            } else {
                g_arena_free[i].off += sz
                g_arena_free[i].size -= sz
            }
            return int64(off)
        }
    }
    return -1l
}

def arena_free_slice(off : uint64; size : uint64) {
    let sz = (size + 15ul) & ~15ul
    var at = length(g_arena_free)
    for (i in range(length(g_arena_free))) {
        if (g_arena_free[i].off > off) {
            at = i
            break
        }
    }
    g_arena_free |> push((off = off, size = sz), at)
    // coalesce with the right neighbor, then the left
    if (at + 1 < length(g_arena_free) && g_arena_free[at].off + g_arena_free[at].size == g_arena_free[at + 1].off) {
        g_arena_free[at].size += g_arena_free[at + 1].size
        g_arena_free |> erase(at + 1)
    }
    if (at > 0 && g_arena_free[at - 1].off + g_arena_free[at - 1].size == g_arena_free[at].off) {
        g_arena_free[at - 1].size += g_arena_free[at].size
        g_arena_free |> erase(at)
    }
}




// the failure leg's message fetch — hot code checks metal_command_buffer_failed (no alloc)
[cold_path]
def cb_error_text(cb : MetalCommandBuffer?) : string => metal_command_buffer_error(cb)

//! One driver's decline bookkeeping: the count, the per-reason table, and the required-mode
//! panic. A policy decline - the GPU could serve but chooses not to - counts but never panics.
struct DeclineCounter {
    total : int64
    by_reason : table<string; int64>
}

[cold_path]   // the decline leg IS the fall-off-the-GPU path; its bookkeeping is not hot
def note_decline(var c : DeclineCounter; kind, why : string; policy : bool = false; words : string = "") {
    c.total++
    c.by_reason[why]++
    if (!policy) {
        require_or_panic(kind, empty(words) ? why : words)
    }
}

// the `feature` flavor: records a need_* key per missing bit, and the required-mode panic names them
[cold_path]
def note_decline(var c : DeclineCounter; kind, why : string; missing : MetalNeed) {
    c.total++
    c.by_reason[why]++
    record_needs(c.by_reason, missing)
    require_or_panic(kind, "{why} {missing}")
}

[cold_path]
def decline(why : MetalDecodeDecline; words : string = "") {   //! words: the site and member a plane-format decline names (`metal_fmt_decline_say`)
    note_decline(g_decode_declines, "decode", "{why}", words = words)
}

[cold_path]
def decline(why : MetalDecodeDecline; missing : MetalNeed) {
    note_decline(g_decode_declines, "decode", "{why}", missing)
}

//! A batched step's decline is counted and never panics: the engine steps a blob model's rows one at a time through the
//! single-row driver, which serves each row on the device or panics naming its own decline - no row reaches the CPU
[cold_path, unused_argument(words)]
def batch_decline(why : MetalDecodeDecline; words : string = "") {
    note_decline(g_batch_declines, "batch decode", "{why}", policy = true)
}

[cold_path]
def batch_decline(why : MetalDecodeDecline; missing : MetalNeed) {
    g_batch_declines.total++
    g_batch_declines.by_reason["{why}"]++
    record_needs(g_batch_declines.by_reason, missing)
}

//! (gpu decode steps served, declines to the CPU path) since load — diagnostics / tests.
def public metal_decode_stats() : tuple<decodes : int64; declines : int64> =>
    (decodes = g_decodes, declines = g_decode_declines.total)

//! Single-stream declines-by-reason since load — reason name -> count (the first failing gate
//! clause per declined step). The support-matrix test asserts WHY a config declined.
def public metal_decode_declines() : table<string; int64> =>
    clone_to_move(g_decode_declines.by_reason)

//! (batched eval_batch steps served, total rows across them, batch declines) since load.
def public metal_batch_decode_stats() : tuple<steps : int64; rows : int64; declines : int64> =>
    (steps = g_batch_steps, rows = g_batch_rows, declines = g_batch_declines.total)

//! Batched-step declines-by-reason since load — reason name -> count.
def public metal_batch_decode_declines() : table<string; int64> =>
    clone_to_move(g_batch_declines.by_reason)

// speculative-chain state: the pre-encoded next step may open with GPU argmax + embed gather off
// the current step's logits (no CPU poke). A greedy caller never misses; forced/non-greedy
// samplers miss every step, so adaptive mode backs off exponentially and re-arms on any hit.
var g_spec_mode = -1        // -1 adaptive (default), 0 off, 1 forced
var g_spec_cooldown = 0     // adaptive: served steps left before the next attempt
var g_spec_backoff = 1      // the next cooldown length
var g_spec_hits = 0l
var g_spec_misses = 0l
var g_pre_poked = 0l

//! Speculative greedy chaining rail: -1 adaptive (default), 0 off, 1 forced-on (tests/A-B).
def public set_metal_decode_speculate(v : int) {
    g_spec_mode = v
    g_spec_cooldown = 0
    g_spec_backoff = 1
}

//! The chaining rail's current mode (-1 adaptive, 0 off, 1 forced) - a test captures it to restore.
def public metal_decode_spec_mode() : int => g_spec_mode

//! (speculative steps verified correct, mispredicted-and-rerun, steps encoded ahead and committed on the poked token) since load.
def public metal_decode_spec_stats() : tuple<hits : int64; misses : int64; poked : int64> =>
    (hits = g_spec_hits, misses = g_spec_misses, poked = g_pre_poked)

def spec_armed() : bool {
    if (g_spec_mode == 0) {
        return false
    }
    if (g_spec_mode == 1) {
        return true
    }
    if (g_spec_cooldown > 0) {
        g_spec_cooldown--
        return false
    }
    return true
}

//! Release a Metal object through its slot and null the slot - a PSO, a buffer, any handle
//! `metal_release` takes.
def release_handle(var h : auto(HT)?&) {
    if (h != null) {
        metal_release(h)
        h = null
    }
}

//! Zero rows [from, to) of `width` floats in `buf` - a pooled buffer keeps stale rows, and a pad
//! row a kernel reads must be zero.
def zero_rows(var buf : MetalBuffer?; from, to, width : int64) {
    if (to <= from) {
        return
    }
    unsafe {
        var zp = reinterpret<float?>(reinterpret<uint8?>(metal_buffer_contents(buf)) + from * width * 4l)
        for (i in range64((to - from) * width)) {
            zp[i] = 0.0
        }
    }
}

//! Copy `rows` rows of `width` floats from `src` into `buf` and zero the pad rows up to `mp`.
def upload_rows_padded(var buf : MetalBuffer?; src : void?; rows, mp, width : int64) {
    unsafe(memcpy(metal_buffer_contents(buf), src, rows * width * 4l))
    zero_rows(buf, rows, mp, width)
}

//! `rows` rows of `width` floats from `src` laid in `buf` at the row stride `stride`, each row's tail past `width` zeroed.
def upload_rows_strided(var buf : MetalBuffer?; src : float const?; rows, width, stride : int64) {
    unsafe {
        var dp = reinterpret<float?>(metal_buffer_contents(buf))
        for (r in range64(rows)) {
            memcpy(dp + r * stride, src + r * width, width * 4l)
            for (k in range64(width, stride)) {
                dp[r * stride + k] = 0.0
            }
        }
    }
}

// the stages the single-row and batch decode drivers honor as a knockout (g_skip != "<stage>")
let DECODE_SKIP_STAGES <- ["gemv", "attn", "ew", "moe_rt", "moe_sh", "qkv", "wo", "cls", "cls_epi"]

//! The knockout rail as an in-process setter (timing attribution — served output is GARBAGE while
//! non-empty; `""` restores full math). Same rail as `DASLLAMA_METAL_DECODE_SKIP`.
def public set_metal_decode_skip(v : string) {
    if (!empty(v) && !has_value(DECODE_SKIP_STAGES, v)) {
        panic("dasLLAMA: unknown metal decode knockout '{v}' - the drivers read gemv, attn, ew, moe_rt, moe_sh, qkv, wo")
    }
    g_skip = v
    if (!empty(v)) {
        to_log(LOG_INFO, "dasLLAMA: metal decode knockout armed - set_metal_decode_skip(\"{v}\"): the single-row and batch drivers skip that stage, so served output is not a model's\n")
    }
}

//! The knockout `set_metal_decode_skip` (or
//! DASLLAMA_METAL_DECODE_SKIP) last armed, "" full math - what a
//! caller that sets it puts back
def public get_metal_decode_skip : string => g_skip

//! Zero the cumulative per-stage timers + the served-step counter — windows a chase run's stage
//! stats to one measurement loop (declines keep accumulating; they gate support, not speed).
def public metal_decode_stage_reset {
    g_decodes = 0l
    g_us_setup = 0l
    g_us_encode = 0l
    g_us_wait = 0l
    g_us_readback = 0l
    g_gpu_ms = 0.0lf
    g_batch_steps = 0l
    g_batch_rows = 0l
    g_batch_pre_taken = 0l
    g_us_bsetup = 0l
    g_us_bencode = 0l
    g_us_bwait = 0l
    g_us_breadback = 0l
    g_gpu_b_ms = 0.0lf
    g_sched_b_ms = 0.0lf
    g_handoff_b_ms = 0.0lf
}

//! Batched steps that committed a step pre-encoded by the call before them (since load/reset).
def public metal_batch_pre_taken() : int64 => g_batch_pre_taken

//! Cumulative batched-step stage wall since load/reset — the batch bench's numbers rail
//! (per STEP, one step = nrows tokens).
def public metal_batch_decode_stage_stats() : tuple<steps : int64; rows : int64; setup_us : int64; encode_us : int64; wait_us : int64; gpu_us : double; readback_us : int64> {
    return (steps = g_batch_steps, rows = g_batch_rows, setup_us = g_us_bsetup,
        encode_us = g_us_bencode, wait_us = g_us_bwait, gpu_us = g_gpu_b_ms * 1000.0lf,
        readback_us = g_us_breadback)
}

//! Lifetime dispatch-call count (dispatchThreadgroups + dispatchThreads, all rails) — read deltas
//! around a window; the dispatch-count instrument for the split-too-much question.
def public metal_dispatch_calls() : int64 => metal_dispatch_call_count()

//! Cumulative per-stage wall since load/reset — (served steps, CPU setup us, encode us, commit+wait
//! us, GPU-timestamp us within the wait, readback+writeback us). The chase harness's numbers rail.
def public metal_decode_stage_stats() : tuple<steps : int64; setup_us : int64; encode_us : int64; wait_us : int64; gpu_us : double; readback_us : int64> {
    return (steps = g_decodes, setup_us = g_us_setup, encode_us = g_us_encode,
        wait_us = g_us_wait, gpu_us = g_gpu_ms * 1000.0lf, readback_us = g_us_readback)
}

//! (the sessions holding a K/V region, their slices' bytes)
def public metal_decode_region_stats() : tuple<regions : int64; bytes : uint64> =>
    (regions = long_length(g_kv_regions), bytes = g_kv_region_bytes)

//! Arm the per-step single-stream decode trace for the next `cap` retired steps (0 disarms) — the
//! bimodality diagnostic. Recording stops when full; batch/prefill steps are never recorded; a spec
//! mispredict retires TWICE at the same pos (the wrong-token spec entry, then the slow rerun).
def public metal_decode_trace_arm(cap : int64) {
    g_step_trace |> clear()
    g_step_trace |> reserve(cap)
    g_step_trace_cap = cap
    g_step_trace_t0 = ref_time_ticks()
}

//! Move out the recorded per-step trace and disarm.
def public metal_decode_trace_take() : array<MetalDecodeStepTrace> {
    g_step_trace_cap = 0l
    return <- g_step_trace
}

// " reason=count reason=count" — the declines-by-reason tail of a report line
def declines_line(tab : table<string; int64>) : string {
    return build_string() $(var w) {
        for (k, v in keys(tab), values(tab)) {
            w |> write(" ")
            w |> write(k)
            w |> write("=")
            w |> write(v)
        }
    }
}

//! One cumulative per-stage timing line for the steps served since load (decode is per-token, so
//! the driver never logs per step) + declines-by-reason for all three GPU paths — the decline
//! tables surface HERE even when zero steps served (the silent-decline case this report exists for).
def public metal_decode_stage_report {
    if (g_decodes == 0l && g_batch_steps == 0l) {
        to_log(LOG_INFO, "dasLLAMA metal decode: no steps served\n")
    }
    if (g_decodes > 0l) {
        let n = float(g_decodes)
        to_log(LOG_INFO, "dasLLAMA metal decode: {g_decodes} steps  per-step setup={float(g_us_setup) / n}us encode={float(g_us_encode) / n}us wait={float(g_us_wait) / n}us (gpu {g_gpu_ms * 1000.0lf / double(g_decodes)}us) readback+writeback={float(g_us_readback) / n}us\n")
    }
    if (g_batch_steps > 0l) {
        let n = float(g_batch_steps)
        to_log(LOG_INFO, "dasLLAMA metal batch decode: {g_batch_steps} steps ({g_batch_rows} rows)  per-step setup={float(g_us_bsetup) / n}us encode={float(g_us_bencode) / n}us wait={float(g_us_bwait) / n}us (sched {g_sched_b_ms * 1000.0lf / double(g_batch_steps)}us handoff {g_handoff_b_ms * 1000.0lf / double(g_batch_steps)}us gpu {g_gpu_b_ms * 1000.0lf / double(g_batch_steps)}us) readback+writeback={float(g_us_breadback) / n}us\n")
    }
    if (g_decode_declines.total > 0l) {
        to_log(LOG_INFO, "dasLLAMA metal decode declines: {g_decode_declines.total} -{declines_line(g_decode_declines.by_reason)}\n")
    }
    if (g_batch_declines.total > 0l) {
        to_log(LOG_INFO, "dasLLAMA metal batch decode declines: {g_batch_declines.total} -{declines_line(g_batch_declines.by_reason)}\n")
    }
    if (g_prefill_declines.total > 0l) {
        to_log(LOG_INFO, "dasLLAMA metal prefill declines: {g_prefill_declines.total} -{declines_line(g_prefill_declines.by_reason)}\n")
    }
}


def kv_region_release(var mr : KvRegion) {
    if (mr.bytes > 0ul) {
        arena_free_slice(mr.koff, mr.bytes)
    }
    g_kv_region_bytes -= mr.bytes
    mr.bytes = 0ul
}



// ===== the residency pin (the mechanism + figures: ARCHITECTURE_RUNTIME.md, the post-CPU-burn GPU ramp section) =====
// The first submission after a CPU-only window repays the per-commit residency pass over the
// resident bytes; a committed+requested MTLResidencySet keeps it a no-op.
var private g_rset : MetalResidencySet?
var private g_rset_tried = false
var private g_rset_dirty = false
var private g_rset_count = 0l
var private @scratch g_rset_seen : table<uint64; bool>   // buffer handles already pinned - grow-only, reused across evals (pool recycles re-note)

//! The set, made on the first ask; false when the knob is off or the OS answers null (below macOS 15).
def private residency_ensure : bool {
    if (g_rset == null && !g_rset_tried && g_env_metal.residency && g_dev != null) {
        g_rset_tried = true
        g_rset = metal_new_residency_set(g_dev)
        residency_note(g_signs)
    }
    return g_rset != null
}

//! Pin one buffer that lives until the next reset (weight regions/planes, pool buffers — the
//! binding has no remove, so per-session regions and the rebuild-prone arena stay out). Cheap
//! and idempotent; the first note makes the set, so a region cached before any flush is pinned.
def residency_note(buf : MetalBuffer?) {
    if (buf == null || !residency_ensure()) {
        return
    }
    let key = intptr(buf)
    if (g_rset_seen?[key] ?? false) {
        return
    }
    metal_residency_set_add_buffer(g_rset, buf)
    g_rset_seen[key] = true
    g_rset_count++
    g_rset_pending++
    g_rset_dirty = true
}

//! Driver-entry hook: commit+request any pending adds. Cheap when clean.
var private g_rset_pending = 0   //!< buffers noted since the last commit

//! a residency commit of a millisecond or more, on one INFO line
[cold_path]
def private residency_commit_said(nbuf : int; us : int64) {
    if (g_env_gpu.gpu_prof && us >= 1000l) {
        to_log(LOG_INFO, "dasLLAMA metal residency: committed {nbuf} new buffer(s) in {fmt(":.1f", double(us) / 1000.0lf)} ms\n")
    }
}

def residency_flush {
    if (!residency_ensure()) {
        return
    }
    if (g_rset_dirty) {
        let t0 = ref_time_ticks()
        metal_residency_set_commit(g_rset)
        metal_residency_set_request(g_rset)
        g_rset_dirty = false
        residency_commit_said(g_rset_pending, get_time_nsec(t0) / 1000l)
        g_rset_pending = 0
    }
    if (g_env_metal.heartbeat_s > 0) {
        // keep-alive kick: a requested set still un-wires over a long CPU-only window, and the
        // next submission repays the whole tracked-set pass — the background re-request keeps
        // the pages wired for heartbeat_s after the last served step (ARCHITECTURE_RUNTIME.md, the post-CPU-burn GPU ramp section)
        metal_residency_set_heartbeat(g_rset, g_env_metal.heartbeat_s)
    }
}

//! Buffers pinned so far (0 = off or not yet created) — the knob's test witness.
def residency_pinned : int64 => g_rset_count

//! Cached weight regions the set does not hold — zero under a live set.
def weight_regions_unpinned : int64 {
    var n = 0l
    for (e in values(g_regions)) {
        n += (g_rset_seen?[intptr(e.buf)] ?? false) ? 0l : 1l
    }
    for (e in values(g_regions_cat3)) {
        n += (g_rset_seen?[intptr(e.buf)] ?? false) ? 0l : 1l
    }
    return n
}

//! True when a residency set is live (knob on AND the OS serves the API — macOS 15+).
def residency_active : bool => g_rset != null

[cold_path]   // rides the region flush/teardown legs AND both driver shutdowns: pinned buffers die with their pools
def residency_reset {
    if (g_rset != null) {
        metal_release(g_rset)
        g_rset = null
    }
    delete g_rset_seen
    g_rset_tried = false
    g_rset_dirty = false
    g_rset_count = 0l
}

//! `pool_acquire` + a residency note: the pin home for every recycled prefill/decode pool
//! buffer (they live until drain, which rides the reset legs).
def pool_acquire_pinned(var pool : MetalBufferPool; dev : MetalDevice?; bytes : uint64) : MetalBuffer? {
    var b = pool_acquire(pool, dev, bytes)
    residency_note(b)
    return b
}

//! The untracked twin (uniforms, upload staging) — same pin, same lifecycle.
def pool_acquire_untracked_pinned(var pool : MetalBufferPool; dev : MetalDevice?; bytes : uint64) : MetalBuffer? {
    var b = pool_acquire_untracked(pool, dev, bytes)
    residency_note(b)
    return b
}

let METAL_BUF_SET_MAX = 64   //! the buffers one chain takes: the 12-layer small Pocket decoder holds 24 K/V rows beside its ping-pong rows

//! Pooled scratch taken one buffer at a time and released as one, each buffer's size kept beside it.
struct MetalBufSet {
    bufs : MetalBuffer? [METAL_BUF_SET_MAX]
    sizes : uint64 [METAL_BUF_SET_MAX]
    n : int
    short : bool    //!< a required buffer came back null: the encode declines before its first dispatch
    no_pin : bool   //!< the takes stay out of the residency set: a driver whose shutdown leaves the set standing
}

var private g_buf_set_take_max_probe = 0ul   //! a test's stand-in for the device's largest buffer under the set takes; 0 = the device's

//! A test's stand-in for the device's largest buffer under the pooled-set takes (`bytes`; 0 reads the device's again) - the
//! scratch declines' seam. Answers the stand-in it replaced.
def set_metal_take_max_probe_(bytes : uint64) : uint64 {
    let was = g_buf_set_take_max_probe
    g_buf_set_take_max_probe = bytes
    return was
}

//! the pool bucket of a `bytes` take fits the device's largest buffer: a bucket past it would fail the pool's allocation
def private buf_set_take_fits(bytes : uint64) : bool {
    let cap = g_buf_set_take_max_probe != 0ul ? g_buf_set_take_max_probe : metal_max_buffer_length(g_dev)
    return pool_bucket(bytes) <= cap
}

//! One buffer of `pool` into the set, null where its bucket passes the device's largest buffer; a null `required` take marks
//! the set short, an optional one (a half twin's panel) leaves the caller its fallback.
def buf_set_take(var s : MetalBufSet; var pool : MetalBufferPool; bytes : uint64; required : bool = true) : MetalBuffer? {
    assert(s.n < METAL_BUF_SET_MAX)
    var b : MetalBuffer?
    if (buf_set_take_fits(bytes)) {
        b = s.no_pin ? pool_acquire(pool, g_dev, bytes) : pool_acquire_pinned(pool, g_dev, bytes)
    }
    if (b != null) {
        s.bufs[s.n] = b
        s.sizes[s.n] = bytes
        s.n++
    } elif (required) {
        s.short = true
    }
    return b
}

//! every buffer of the set back to `pool`
def buf_set_release(var s : MetalBufSet; var pool : MetalBufferPool) {
    for (i in range(s.n)) {
        pool_release(pool, s.bufs[i], s.sizes[i])
    }
    s.n = 0
    s.short = false
}

[cold_path]   // first touch (or a wider re-touch) of a region — the upload, not the per-dispatch path
def private region_upload_new(key : uint64; src : void?; bytes : uint64) : MetalBuffer? {
    // UNTRACKED: weights are GPU-read-only (written once, before any commit) — tracking ~450 of them made scheduler dependency analysis the dominant non-GPU cost (~70ms/prefill on 3B)
    var buf = metal_new_buffer_untracked(g_dev, bytes)
    unsafe(memcpy(metal_buffer_contents(buf), src, bytes))
    residency_note(buf)
    g_regions[key] = RegionEntry(buf = buf, bytes = bytes)
    return buf
}

//! Every plain region cached at an address inside [`base`, `base` + `bytes`) dropped from the cache and retired (an unretained
//! cb may still bind it; the next quiesce releases it): what a carrier whose planes the cache keyed calls before they go
def retire_regions_in(base : void?; bytes : uint64) {
    let lo = intptr(base)
    var gone <- [for (k in keys(g_regions)); k; where k >= lo && k - lo < bytes]
    g_region_retire |> reserve(length(g_region_retire) + length(gone))
    for (k in gone) {
        g_region_retire |> push(g_regions[k].buf)
        g_regions |> erase(k)
    }
    delete gone
}

//! The cached region at `key` when it covers `bytes`, else null - a shorter entry at the same
//! base is retired first: the old buffer may be bound in an in-flight unretained cb.
def private region_hit(@scratch var tab : table<uint64; RegionEntry>; key, bytes : uint64) : MetalBuffer? {
    if (key_exists(tab, key)) {
        var cached = tab[key]
        if (cached.bytes >= bytes) {
            return cached.buf
        }
        g_region_retire |> push(cached.buf)
    }
    return null
}

def upload_region(src : void?; bytes : uint64) : MetalBuffer? {
    let key = intptr(src)
    var hit = region_hit(g_regions, key, bytes)
    return hit != null ? hit : region_upload_new(key, src, bytes)
}

[cold_path]
def private region_upload_cat_new(key : uint64; sig : uint64[8]; pieces : array<tuple<p : void?; b : uint64>>) : MetalBuffer? {
    var total = 0ul
    for (pc in pieces) {
        total += pc.b
    }
    var buf = metal_new_buffer_untracked(g_dev, total)
    unsafe {
        var d = reinterpret<uint8?>(metal_buffer_contents(buf))
        var at = 0ul
        for (pc in pieces) {
            if (pc.b > 0ul) {
                memcpy(reinterpret<void?>(d + at), pc.p, pc.b)
            }
            at += pc.b
        }
    }
    residency_note(buf)
    g_regions_cat3[key] = CatRegionEntry(buf = buf, pieces = sig)
    return buf
}

//! the cached concat at `key` when it was built from exactly the pieces `sig` names, else null - an entry another signature hashed
//! to is retired first: the old buffer may be bound in an in-flight unretained cb
def private region_cat_hit(key : uint64; sig : uint64[8]) : MetalBuffer? {
    return null if (!key_exists(g_regions_cat3, key))
    var cached = g_regions_cat3[key]
    var same = true
    for (a, b in cached.pieces, sig) {
        same = same && a == b
    }
    return cached.buf if (same)
    g_region_retire |> push(cached.buf)
    return null
}

//! up to four CONSECUTIVE-ROW regions uploaded lazily as ONE resident buffer, keyed by every piece's base address and byte count -
//! the fused QKV / W1W3 GEMV streams (one dispatch, continuous row indexing); load-once-stable like `upload_region`, a piece of 0
//! bytes absent
def upload_region_cat(p0 : void?; b0 : uint64; p1 : void?; b1 : uint64; p2 : void? = null; b2 : uint64 = 0ul; p3 : void? = null;
                      b3 : uint64 = 0ul) : MetalBuffer? {
    let sig = fixed_array(intptr(p0), b0, intptr(p1), b1, intptr(p2), b2, intptr(p3), b3)
    var key = 0ul
    for (v in sig) {
        key = hash_combine64(key, v)
    }
    var hit = region_cat_hit(key, sig)
    return hit != null ? hit : region_upload_cat_new(key, sig, [(p = p0, b = b0), (p = p1, b = b1), (p = p2, b = b2), (p = p3, b = b3)])
}

//! the gemma-4 step's norm rows of layer l in `moe_g4_args`'s layout: the routed, dense and post-FFN norms, then the next layer's
//! attention norm where `next`
def moe_g4_norms(t : Model; l : int64; next : bool) : MetalBuffer? {
    let dim = t.config.dim
    let rb = uint64(dim * 4l)
    unsafe {
        return upload_region_cat(addr<void?>(t.fblob[t.rms_post_ffn2_off + l * dim]), rb, addr<void?>(t.fblob[t.rms_post_ffn1_off + l * dim]), rb,
            addr<void?>(t.fblob[t.rms_post_ffn_off + l * dim]), rb, next ? addr<void?>(t.fblob[t.rms_att_off + (l + 1l) * dim]) : null,
            next ? rb : 0ul)
    }
}

// ===== the whole-plane resident buffers (blob-only models) =====
// Each GPU-ready plane becomes ONE resident buffer (zero-copy page wrap when image-mapped, else a
// one-time untracked copy); tensors bind at byte offsets, keeping in-kernel indices REGION-relative — a 13GB blob's absolute byte indices overflow the kernels' uint32 index math.

def plane_buffer(dev : MetalDevice?; base : void?; bytes : uint64; mapped : bool) : MetalBuffer? {   // public: the tower driver wraps embedder planes too
    let key = intptr(base)
    var hit = region_hit(g_regions, key, bytes)
    if (hit != null) {
        return hit
    }
    var buf : MetalBuffer?
    if (mapped) {
        // the rounded-up tail is only guaranteed mapped for image sections (page-aligned, file pads to a page multiple) — owned planes always copy
        buf = unsafe(metal_new_buffer_no_copy_untracked(dev, base, (bytes + 16383ul) & ~16383ul))
    } else {
        buf = metal_new_buffer_untracked(dev, bytes)
        unsafe {
            var d = reinterpret<uint8?>(metal_buffer_contents(buf))
            let s = reinterpret<uint8 const?>(base)
            var at = 0l
            while (at < int64(bytes)) {   // memcpy takes int — chunk the >2GB planes
                let chunk = min(int64(bytes) - at, 1073741824l)
                memcpy(reinterpret<void?>(d + at), reinterpret<void const?>(s + at), chunk)
                at += chunk
            }
        }
    }
    residency_note(buf)
    g_regions[key] = RegionEntry(buf = buf, bytes = bytes)
    return buf
}

//! The whole-model 34B-block q8 blob buffer (metal_blob models) + one tensor's byte offset
//! within it — bind BOTH blob views (half-scale + byte) at this offset. Layout gate at the
//! transform keeps every offset 16B-aligned.
def blob_of(dev : MetalDevice?; t : Model; off : int64) : tuple<buf : MetalBuffer?; boff : uint64> {
    assert(t.metal_blob)   // planar models decline at the gates — they never reach an upload
    unsafe {
        return (buf = plane_buffer(dev, addr < void? >(t.mblob[0]), uint64(long_length(t.mblob)), t.image_map != null),
                boff = uint64((off / 32l) * 34l))
    }
}

//! One of the model's kept planes (`t.fblob`, the fp32 plane the spec chain's embed gather reads the token table through;
//! `t.bf16blob`, the E-series model_proj) + one tensor's byte offset within it — zero-copy page wrap on image-mapped
//! models, one-time resident copy otherwise (cached per base).
def plane_of(dev : MetalDevice?; t : Model; plane : array<auto(TT)>; off : int64) : tuple<buf : MetalBuffer?; boff : uint64> {
    let esz = int64(typeinfo sizeof(type<TT>))
    unsafe {
        return (buf = plane_buffer(dev, addr<void?>(plane[0]), uint64(long_length(plane) * esz), t.image_map != null),
                boff = uint64(off * esz))
    }
}

//! Layer `l`'s router rows in the blob's halves plane (`t.router16blob`): the plane's buffer and the layer's row base in elements -
//! the experts' rows, then the shared expert's gate row where the model has one
def router_rows_of(dev : MetalDevice?; t : Model; l : int64) : tuple<buf : MetalBuffer?; woff : uint> {
    let bw = plane_of(dev, t, t.router16blob, router_half_at(t.config, l))
    return (buf = bw.buf, woff = uint(bw.boff / 2ul))
}

//! The native-MXFP4 expert planes (gpt-oss) + one stack's byte offsets within them: nibble
//! bytes at off/2, E8M0 scale bytes at off/32 (disk order — the mx4_repacked gate keeps the
//! CPU laneq repack out). Region-relative uint32 indices stay safe per layer stack.
def mx4_of(dev : MetalDevice?; t : Model; off : int64) : tuple<qbuf : MetalBuffer?; qoff : uint64; sbuf : MetalBuffer?; soff : uint64> {
    assert(t.metal_blob)
    unsafe {
        return (qbuf = plane_buffer(dev, addr < void? >(t.mxq[0]), uint64(long_length(t.mxq)), t.image_map != null),
                qoff = uint64(off / 2l),
                sbuf = plane_buffer(dev, addr < void? >(t.mxs[0]), uint64(long_length(t.mxs)), t.image_map != null),
                soff = uint64(off / 32l))
    }
}


// ===== zero-copy logits: bytesNoCopy wrappers over session-owned storage =====
// Writes land straight into s.logits (no landing memcpy); borrowed, no deallocator. Gated on
// 16KB page alignment + page-rounded capacity; the pointer is revalidated on every lookup.
var @pool g_nc_logits : table<uint64; tuple<buf : MetalBuffer?; ptr : uint64>>

def nc_logits_for(dev : MetalDevice?; s : Session) : MetalBuffer? {
    let p : uint64 = intptr(unsafe(addr(s.logits[0])))
    if (key_exists(g_nc_logits, s.uid)) {
        if (g_nc_logits[s.uid].ptr == p) {
            return g_nc_logits[s.uid].buf
        }
        var stale = g_nc_logits[s.uid].buf
        if (stale != null) {
            metal_release(stale)
        }
        g_nc_logits |> erase(s.uid)
    }
    let bytes = (uint64(long_length(s.logits)) * 4ul + 16383ul) & ~16383ul
    var buf : MetalBuffer?
    if ((p & 16383ul) == 0ul && uint64(long_capacity(s.logits)) * 4ul >= bytes) {
        unsafe {
            buf = metal_new_buffer_no_copy(dev, reinterpret<void?>(p), bytes)
        }
    }
    g_nc_logits[s.uid] = (buf = buf, ptr = p)
    return buf
}

def nc_logits_release {
    for (e in values(g_nc_logits)) {
        if (e.buf != null) {
            metal_release(e.buf)
            e.buf = null
        }
    }
    unsafe {
        delete g_nc_logits
    }
}

//! One kq tensor's quant plane bind: the whole disk-layout plane as one resident buffer + the
//! tensor's byte offset (superblock payloads verbatim — the backend_repack decline excludes
//! grp-repacked loads). Serves BOTH resident drivers (prefill passes its own device handle).
def kq_quants_of(dev : MetalDevice?; t : Model; fmt : KqFmt; off : int64) : tuple<buf : MetalBuffer?; qoff : uint64> {
    assert(t.metal_blob)
    var kq, ks : array<uint8> const?
    kq_planes_of(t, fmt, kq, ks)
    unsafe {
        return (buf = plane_buffer(dev, addr<void?>((*kq)[0]), uint64(long_length(*kq)), t.image_map != null),
                qoff = kq_bind_offs(fmt, 0l, off).qoff)
    }
}

//! One kq tensor's GPU-form scale bind (the gemv lab's layouts, pre-baked by the blob transform):
//! k4/k5 and the kept planes = one compact row a superblock at soff (`metal_kq_scale_row`), doff 0; every other format is the
//! split plane - sub-scale strips at soff, the packed f16 d plane at doff, the kernels binding the buffer twice.
[arch(at = "../ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-split-scale-plane")]
def kq_scales_of(dev : MetalDevice?; t : Model; fmt : KqFmt; off : int64) : tuple<buf : MetalBuffer?; soff : uint64; doff : uint64> {
    assert(t.metal_blob)
    var kq, ks : array<uint8> const?
    kq_planes_of(t, fmt, kq, ks)
    let at = kq_bind_offs(fmt, long_length(*ks) / (metal_kq_scale_row(fmt) + kq_scale_d_tail(fmt)), off)
    return (buf = plane_buffer(dev, unsafe(addr<void?>((*ks)[0])), uint64(long_length(*ks)), t.image_map != null),
            soff = at.soff,
            doff = at.doff)
}

//! a per-32 plane pair's binds: quant buffer and offset, then scale's
typedef B32PlaneBind = tuple<qbuf : MetalBuffer?; qoff : uint64; sbuf : MetalBuffer?; soff : uint64>

//! A per-32 tensor's pair bind at block off/32: the quant plane
//! (uint-viewable) and the scale plane, verbatim disk splits the blob
//! never rebakes; `metal_blob_off_ok` keeps both binds 16B-aligned.
def b32_planes_of(dev : MetalDevice?; t : Model; fmt : KqFmt; off : int64) : B32PlaneBind {
    assert(t.metal_blob)
    let b0 = off / KQ_B32_ELEMS
    let sgroup = kq_sgroup(fmt)
    assert(b0 % sgroup == 0l, "a per-32 plane binds on a whole scale group")
    let mapped = t.image_map != null
    var qp : B32PlaneBind
    kq_plane_pair(t, fmt) $(q, s) {
        unsafe {
            qp = (qbuf = plane_buffer(dev, addr<void?>(q[0]), uint64(long_length(q)), mapped),
                  qoff = uint64(b0 * kq_qsb(fmt)),
                  sbuf = plane_buffer(dev, addr<void?>(s[0]), uint64(long_length(s)), mapped),
                  soff = uint64(kq_soff(fmt, b0)))
        }
    }
    return qp
}

//! A buffer holding one value of any type, sized by the caller - the caller says where the bytes come from.
def scalar_buffer(var buf : MetalBuffer?; v : auto(TT)) : MetalBuffer? {
    unsafe {
        var p = reinterpret<TT -const?>(metal_buffer_contents(buf))
        p[0] = v
    }
    return buf
}

def uniform_u32(v : uint) : MetalBuffer? => scalar_buffer(pool_acquire_untracked(g_upool, g_dev, 4ul), v)

def uniform_f32(v : float) : MetalBuffer? => scalar_buffer(pool_acquire_untracked(g_upool, g_dev, 4ul), v)

//! a 4-byte uniform the caller owns (no pool): a driver's long-lived constant
def ubuf_u32(v : uint) : MetalBuffer? => scalar_buffer(metal_new_buffer_untracked(g_dev, 4ul), v)

def ubuf_f32(v : float) : MetalBuffer? => scalar_buffer(metal_new_buffer_untracked(g_dev, 4ul), v)

// only the llama-family std shape is wired — the same decline set as prefill_decline minus the
// npos window (the model/config half, shared by the single-stream and batched drivers). Returns
// the FIRST failing clause; .none = supported.

let METAL_PF_WINDOW = 4096l   //! the Metal home's prompt window where no program names one

//! the rows past a ringed layer's window a slice's ring holds - the home's prompt window: the one a program pinned or the knob
//! names (`pf_window_rows`), else `METAL_PF_WINDOW`; a window of more rows stores and attends a ringed layer's rows that
//! many at a time
def kv_region_ring_slack : int64 => pf_window_rows_unasked() ? METAL_PF_WINDOW : pf_window_rows()

//! a region slice's layout on model `t`: per layer (the NextN head last) its ring rows (0 = a row a position) and the element
//! prefixes of the flat layers' rows and of the rings' rows ahead of it - a sharer reads its donor's
struct KvRegionLayout {
    @exact_size ring : array<int64>
    @exact_size flat_pre : array<int64>
    @exact_size ring_pre : array<int64>
    flat_total : int64   //! a position's elements over the flat layers
    ring_total : int64   //! every ring's rows' elements
    slack : int64        //! the ring slack the layout was built under (`kv_region_ring_slack`)
    key : int64          //! the model the layout is of: its prefix sum, layer count, window, context and slack
}

var @scratch g_kv_region_layout : KvRegionLayout

var private g_kv_region_ring_said = 0l   //! the layout key whose rings the run announced

//! the layout's identity for `t`
def private kv_region_layout_key(t : Model) : int64 {
    let n = long_length(t.kv_row_prefix)
    var k = hash_combine64(hash_combine64(uint64(n), uint64(t.config.seq_len)), uint64(t.config.sliding_window))
    k = hash_combine64(k, uint64(kv_region_ring_slack()))
    k = hash_combine64(k, gpu_kv_ring_on() ? 1ul : 0ul)
    for (l in range64(n)) {
        k = hash_combine64(k, uint64(t.kv_row_prefix[l]))
    }
    return int64(k)
}

//! model `t`'s slice layout (`kv_ring_rows` a sliding layer: a ring that would reach the context is a row a position); cached per model
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def kv_region_layout_ensure(t : Model) {
    let key = kv_region_layout_key(t)
    if (g_kv_region_layout.key != key || empty(g_kv_region_layout.ring)) {
        kv_region_layout_build(t, key)
    }
}

[cold_path]   // once per model
def private kv_region_layout_build(t : Model; key : int64) {
    let c = t.config
    let n = long_length(t.kv_row_prefix)
    var m & = unsafe(g_kv_region_layout)
    m.ring |> reserve_resize(n)
    m.flat_pre |> reserve_resize(n)
    m.ring_pre |> reserve_resize(n)
    m.flat_total = 0l
    m.ring_total = 0l
    for (l in range64(n)) {
        if (kv_shared_layer(t, l)) {
            let d = t.kv_src[l]
            m.ring[l] = m.ring[d]
            m.flat_pre[l] = m.flat_pre[d]
            m.ring_pre[l] = m.ring_pre[d]
            continue
        }
        let kvd = layer_kv_dim(c, l)
        m.ring[l] = l < c.n_layers ? kv_ring_rows(c, l, c.seq_len, kv_region_ring_slack()) : 0l
        m.flat_pre[l] = m.flat_total
        m.ring_pre[l] = m.ring_total
        if (m.ring[l] > 0l) {
            m.ring_total += m.ring[l] * kvd
        } else {
            m.flat_total += kvd
        }
    }
    m.slack = kv_region_ring_slack()
    m.key = key
    if (key != g_kv_region_ring_said) {
        g_kv_region_ring_said = key
        kv_ring_announce(c, "metal decode", "their window plus the {m.slack} rows of a prompt window",
            m.ring_total == 0l && gpu_kv_ring_on() ? "a ring of their window and a {m.slack}-row prompt window reaches the context" : "")
    }
}

//! model `t`'s slice layout key (`kv_region_layout_ensure`)
def kv_region_layout_key_of(t : Model) : int64 {
    kv_region_layout_ensure(t)
    return g_kv_region_layout.key
}

//! every ring's rows' elements on model `t`'s current layout: 0 = no layer ringed
def kv_region_rings(t : Model) : int64 {
    kv_region_layout_ensure(t)
    return g_kv_region_layout.ring_total
}

//! layer l's slab base (bytes) within a region K or V plane of cap rows: the flat layers' rows ahead of it at the slice's cap,
//! then the rings' (`kv_region_layout`); every KV codec is linear bytes-per-element for kvd % 32 == 0, so an element prefix scales
//! straight to bytes (gemma4's two kv-head classes included)
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def kv_region_lbase(t : Model; dt : KVDtype; cap, l : int64) : int64 {
    kv_region_layout_ensure(t)
    let m & = unsafe(g_kv_region_layout)
    return cap * kv_row_bytes(dt, m.flat_pre[l]) + kv_row_bytes(dt, m.ring_pre[l])
}

//! position `pos`'s row of layer l, its byte offset past the layer's slab base: its slot of a ring (`kv_ring_row`), or the position
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def kv_region_row_at(t : Model; dt : KVDtype; l, pos : int64) : int64 {
    kv_region_layout_ensure(t)
    let m & = unsafe(g_kv_region_layout)
    return kv_ring_row(pos, m.ring[l]) * kv_row_bytes(dt, layer_kv_dim(t.config, l))
}

//! layer l's ring rows on the current layout; 0 = a row a position
def kv_region_ring(t : Model; l : int64) : int64 {
    kv_region_layout_ensure(t)
    return g_kv_region_layout.ring[l]
}

//! the K/V codecs a Metal region stores and the attention stamps read: the scalar pair and every block codec
def metal_kv_served(dt : KVDtype) : bool => dt == KVDtype.f16 || dt == KVDtype.f32 || kv_block_codec(dt)

//! a layer's place in a stream's slice in a codec's route units (elements, or bytes under a block codec): `lay` the flat
//! layers' row width ahead of it, `layr` the rings ahead of it - an offset into the slice, so 64 bits
struct RouteLay {
    lay : uint
    layr : uint64
}

//! layer l's `RouteLay`: the per-row route forms step a stream's slice to the layer as `lay * cap + layr`
def kv_region_route_lay(t : Model; dt : KVDtype; l : int64) : RouteLay {
    kv_region_layout_ensure(t)
    let m & = unsafe(g_kv_region_layout)
    let blockc = kv_block_codec(dt)
    return RouteLay(lay = uint(blockc ? kv_row_bytes(dt, m.flat_pre[l]) : m.flat_pre[l]),
        layr = uint64(blockc ? kv_row_bytes(dt, m.ring_pre[l]) : m.ring_pre[l]))
}

var private g_metal_qsa = true

//! A/B seat: off, an indexer layer attends to every key and its slices hold no indexer planes
def public set_metal_qsa(on : bool) {
    g_metal_qsa = on
}

def public get_metal_qsa : bool => g_metal_qsa

var g_metal_qsa_score_mt = g_env_metal.qsa_score_mt
var g_qsa_score_mt_served = 0l

//! A/B seat: off, every indexer score dispatch takes the stamp (`MetalQsaScore`) where the box has the matrix-unit form
def public set_metal_qsa_score_mt(on : bool) {
    g_metal_qsa_score_mt = on
}

//! the indexer score dispatches the matrix-unit form encoded since load (the form's witness)
def public metal_qsa_score_mt_served : int64 => g_qsa_score_mt_served

var g_metal_hc_router_tile = g_env_metal.hc_router_tile

//! A/B seat: off, a hyper-connection window keeps its router sites' GEMVs - the half router GEMV, the shared expert's convert,
//! the deltanet beta and alpha GEMVs - and both mixers' sites convert their block input rows themselves
def public set_metal_hc_router_tile(on : bool) {
    g_metal_hc_router_tile = on
}

var g_metal_qsa_proj_tile = g_env_metal.qsa_proj_tile
var g_qsa_proj_tile_served = 0l

//! A/B seat: off, a hyper-connection window's indexer projection keeps the per-segment GEMV (`MetalQsaProj`) off the half tile
def public set_metal_qsa_proj_tile(on : bool) {
    g_metal_qsa_proj_tile = on
}

//! the window indexer projections the half tile encoded since load (the form's witness)
def public metal_qsa_proj_tile_served : int64 => g_qsa_proj_tile_served

var g_metal_qsa_mask = g_env_metal.qsa_mask
var g_qsa_mask_served = 0l

//! A/B seat: off, a window's indexer rows past the dense line attend over their pick lists through the gather at every depth,
//! none through the masked flash
def public set_metal_qsa_mask(on : bool) {
    g_metal_qsa_mask = on
}

def public get_metal_qsa_mask : bool => g_metal_qsa_mask

//! the window segments the masked flash encoded since load (the form's witness)
def public metal_qsa_mask_served : int64 => g_qsa_mask_served

var g_metal_moe_rem_wide = g_env_metal.moe_rem_wide
var g_moe_rem_wide_served = 0l

//! A/B seat: off, the routed tall pair's remainder rides the THR stamp (its 32-row tiles) on every format, none the wide
//! stamp
def public set_metal_moe_rem_wide(on : bool) {
    g_metal_moe_rem_wide = on
}

def public get_metal_moe_rem_wide : bool => g_metal_moe_rem_wide

//! the routed remainder dispatches the wide stamp encoded since load (the form's witness)
def public metal_moe_rem_wide_served : int64 => g_moe_rem_wide_served

//! whether the Metal home serves a model's QSA indexer over a region of these codecs: the indexer kernels built, the projection
//! halves in the blob, an f16 region, a key of whole 32-lanes
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def metal_qsa_on(t : Model; kdt, vdt : KVDtype) : bool => t.config.indexer_ratio > 0l && empty(metal_qsa_decline_why(t, kdt, vdt))

//! why the Metal home serves no QSA indexer for an indexer model's region of these codecs ("" = it serves it, or the model has
//! no indexer): its indexer layers then attend to every key past the dense rows
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def metal_qsa_decline_why(t : Model; kdt, vdt : KVDtype) : string {
    let c = t.config
    return "" if (c.indexer_ratio <= 0l)
    return "the indexer seat is off (set_metal_qsa)" if (!g_metal_qsa)
    return "a {kdt} K and {vdt} V region: the pick-list attention reads one codec, f32 none" if (kdt != vdt || !qsa_gather_codec_ok(kdt))
    return "the image holds no indexer projection halves" if (empty(t.qsa16blob))
    return "an indexer key of {c.indexer_head_size}: the indexer kernels take whole 32-lane keys" if (c.indexer_head_size % 32l != 0l)
    return "the indexer's select pipeline did not build" if (g_pso_qsa_select == null)
    return ""
}

var private g_qsa_decline_said = 0ul   //! the model (`model_planes_key`) whose indexer decline was said: once a load

//! a weights drop forgets the said decline: the next load at the same address says its own
def private qsa_decline_forget {
    g_qsa_decline_said = 0ul
}

//! the decline said once a load at the first slice cut without the indexer's planes, as the discrete homes say theirs
[cold_path]
def private metal_qsa_decline_say(t : Model; kdt, vdt : KVDtype) {
    let key = model_planes_key(t)
    return if (g_qsa_decline_said == key)
    let why = metal_qsa_decline_why(t, kdt, vdt)
    return if (empty(why))
    to_log(LOG_INFO, "dasLLAMA metal: the home serves no QSA indexer for this model's sessions - {why}: its indexer layers attend to every key past the dense rows\n")
    g_qsa_decline_said = key
}

//! whether the pick-list gather has a stamp for a model's attention heads (`qsa_gather_heads_why`)
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def qsa_gather_heads_ok(c : Config) : bool => empty(qsa_gather_heads_why(c))

//! why the pick-list gather has no stamp for a model's attention heads ("" = it has): a head of 128 or 256, and at most 16 query
//! heads a K/V head - the window and the decode step both attend to every key on a shape it has none for
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def qsa_gather_heads_why(c : Config) : string {
    let kv_mul = c.n_heads / c.n_kv_heads
    return "a head of {c.head_size}: the gather stamps take 128 or 256" if (c.head_size != 128l && c.head_size != 256l)
    return "{kv_mul} q heads a K/V head: the gather stamps take 16 at most" if (kv_mul > 16l)
    return ""
}

//! whether the indexer's pick-list attention reads a region of codec `kdt`: its stamps at both heads built (f32 has none)
def qsa_gather_codec_ok(kdt : KVDtype) : bool {
    if (kdt == KVDtype.f16) {
        return g_pso_attn_gather16 != null
    } elif (kdt == KVDtype.q8_0) {
        return g_pso_attn_gather_q8 != null && g_pso_attn_gather128_q8 != null
    } elif (kdt == KVDtype.tq4) {
        return g_pso_attn_gather_tq4 != null && g_pso_attn_gather128_tq4 != null
    } elif (kdt == KVDtype.nvfp4) {
        return g_pso_attn_gather_nv4 != null && g_pso_attn_gather128_nv4 != null
    }
    return false
}

//! whether the all-queries form reads a region of codec `kdt`: the f16 stamp, or a block codec's where it built
def attn_all_codec_ok(kdt : KVDtype) : bool {
    return true if (kdt == KVDtype.f16)
    return g_pso_attn_all_q8 != null if (kdt == KVDtype.q8_0)
    return g_pso_attn_all_tq4 != null if (kdt == KVDtype.tq4)
    return g_pso_attn_all_nv4 != null if (kdt == KVDtype.nvfp4)
    return false
}

//! the whole blocks `cap` positions make: a slot's rows in the pooled plane
def qsa_blocks_of(c : Config; cap : int64) : int64 => cap / c.indexer_ratio

//! a row's scores over rows whose deepest sees `keys` positions: its seen blocks and one more, to a whole 32
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def qsa_score_cap(c : Config; keys : int64) : int64 => (keys / c.indexer_ratio + 32l) / 32l * 32l

[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def qsa_list_words(c : Config) : int64 => qsa_list_words(c.indexer_top_k / c.indexer_ratio)

//! the bytes of a slice's indexer planes at `cap` rows: the raw keys, then the pooled keys; none where no indexer is served
def private kv_region_qsa_bytes(t : Model; kdt, vdt : KVDtype; cap : int64) : tuple<raw : uint64; pool : uint64> {
    return (raw = 0ul, pool = 0ul) if (!metal_qsa_on(t, kdt, vdt))
    let c = t.config
    let key = qsa_slot_count(c) * c.indexer_head_size * 2l
    return (raw = uint64(cap * key), pool = uint64(qsa_blocks_of(c, cap) * key))
}

//! the slice a session of `t` holds: a flat layer's rows at the model's context, a ring's own rows past them - `vbytes` the V
//! plane and the indexer's planes behind it
def private kv_region_shape(t : Model; s : Session) => kv_region_shape(t, s.kv_dtype_k, s.kv_dtype_v, s.dn_slice_snaps > 0 ? s.dn_slice_snaps : RDEC_DN_SNAPS)

def private kv_region_shape(t : Model; kdt, vdt : KVDtype; snaps : int) : tuple<cap : int64; kbytes : uint64; vbytes : uint64; qraw : uint64; qpool : uint64; dn : DnSliceShape> {
    kv_region_layout_ensure(t)
    let m & = unsafe(g_kv_region_layout)
    let cap = t.config.seq_len
    let q = kv_region_qsa_bytes(t, kdt, vdt, cap)
    return (cap = cap, kbytes = uint64(cap * kv_row_bytes(kdt, m.flat_total) + kv_row_bytes(kdt, m.ring_total)),
            vbytes = uint64(cap * kv_row_bytes(vdt, m.flat_total) + kv_row_bytes(vdt, m.ring_total)) + q.raw + q.pool,
            qraw = q.raw, qpool = q.pool, dn = dn_slice_shape(t, snaps))
}

var private g_metal_dn_snaps_probe = 0   //! a test's `DASLLAMA_GPU_DN_SNAPS` in process (0: the knob's)

//! Test seam: the checkpoint rows a scheduler made from here on picks for its recurrent slices, as `DASLLAMA_GPU_DN_SNAPS` would
//! name them (0 hands the pick back to the knob)
def public set_metal_dn_snaps_(rows : int) {
    g_metal_dn_snaps_probe = rows
}

//! Test seam: the rows `set_metal_dn_snaps_` set
def public get_metal_dn_snaps_ : int => g_metal_dn_snaps_probe

//! `DeviceHomeSeat.snaps`: the checkpoint rows a recurrent `t`'s slices keep by the discrete homes' rule -
//! `DASLLAMA_GPU_DN_SNAPS`'s count, else the most of `RDEC_DN_SNAPS` down to one whose `sessions` slices of `kdt` K/V fit the
//! device's working set beside the weights and its largest buffer; one where none does, and the scheduler's fit refuses by name
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def private metal_dn_snaps_pick(t : Model; kdt : KVDtype; sessions : int64) : int {
    return RDEC_DN_SNAPS if (t.config.recr_mask == 0ul)
    let asked = g_metal_dn_snaps_probe > 0 ? g_metal_dn_snaps_probe : int(g_env_gpu.gpu_dn_snaps)
    let pick = rdec_dn_snaps_pick(asked) $(rows : int) : bool {
        let fit = metal_kv_fit(t, kdt, kdt, sessions, 0ul, rows)
        return (fit.working_set == 0ul || fit.image + fit.regions + fit.states <= fit.working_set) && (fit.buffer_max == 0ul || fit.regions + fit.states <= fit.buffer_max)
    }
    dn_snaps_say("metal - a stream's slice", "the device's working set", "the device's working set holds", int64(asked), pick.rows)
    return pick.rows
}

//! the state a slice of `t` carries, `snaps` checkpoint rows behind its live state: none for a model with no recurrent layer
[arch(at="../ARCHITECTURE_GPU_MTP.md#dn-slot-pool")]
def private dn_slice_shape(t : Model; snaps : int) : DnSliceShape {
    let c = t.config
    return DnSliceShape() if (c.recr_mask == 0ul)
    let layers = recurrent_layer_count(c)
    let half = dn_state_half(t)
    let sbytes = uint64(layers * dn_layer_state_floats(c) * rdec_dn_state_elem_bytes(half))
    let rb = sbytes + uint64(layers * dn_layer_conv_floats(c, dn_conv_dim(c)) * 4l)
    let ring = has_ple_ngram(c) ? uint64(ple_hist_rows(c) * hc_dim(c) * 4l) : 0ul
    let live = rb * uint64(DN_REGIONS) + ring
    return DnSliceShape(rb = rb, conv_off = sbytes, ring = ring, live = live, snaps = snaps, half = half,
        bytes = route_step_of(live + uint64(snaps) * (rb + ring)))
}

//! a slice's K/V part, its K and V planes rounded up to a route step: its recurrent state starts there
def private kv_slice_kv_bytes(kbytes, vbytes : uint64) : uint64 => route_step_of(kbytes + vbytes)

//! `bytes` rounded up to a whole route step: where a slice starts and how far the next one starts past it
def private route_step_of(bytes : uint64) : uint64 => (bytes + ROUTE_STEP_BYTES - 1ul) & ~(ROUTE_STEP_BYTES - 1ul)

[cold_path, arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#metal-kv-arena-bytes")]
def private metal_kv_fit(t : Model; kdt, vdt : KVDtype; sessions : int64; pool_bytes : uint64; snaps : int) : DeviceFit {
    return DeviceFit() if (!metal_common_init() || (g_decode_init != null && !invoke(g_decode_init)))   // the indexer's planes count where its kernels build
    let shp = kv_region_shape(t, kdt, vdt, snaps)
    let kv = kv_slice_kv_bytes(shp.kbytes, shp.vbytes)
    let slices = max(gpu_kv_regions_asked(), g_kv_region_fixed_sessions + sessions)   // the arena opens for every held room's streams
    return DeviceFit(working_set = metal_device_recommended_max_working_set_size(g_dev), buffer_max = metal_max_buffer_length(g_dev), slices = slices, image = t.image_bytes,
        regions = uint64(slices) * kv, states = uint64(slices) * shp.dn.bytes, pool = pool_bytes)
}

var private g_kv_region_fixed_sessions = 0l   //!< every session the stated rooms hold
var private g_kv_region_fixed_rooms : array<tuple<sessions : int64; rows : int64>>   //!< each stated room still held

//! a scheduler's streams stated ahead of its sessions (`gpu_kv_fixed_room`), or a room stated before withdrawn by its negated
//! `sessions`: the arena opens for every held session - a slice is a model's whole context, so `rows` only names the room
def kv_region_fixed_room(sessions : int64; rows : int64) {
    let r = max(rows, 0l)
    if (sessions >= 0l) {
        g_kv_region_fixed_rooms |> push((sessions = sessions, rows = r))
    } else {
        let i = find_index_if(g_kv_region_fixed_rooms) $(h) => h.sessions == -sessions && h.rows == r
        if (i >= 0) {
            g_kv_region_fixed_rooms |> erase(i)
        }
    }
    g_kv_region_fixed_sessions = 0l
    for (h in g_kv_region_fixed_rooms) {
        g_kv_region_fixed_sessions += h.sessions
    }
}

//! the sessions the arena opens for: the regions a program asked (`set_gpu_resident_regions`) or the stated rooms' streams,
//! one at the least
def public metal_kv_sessions_asked : int64 => max(max(gpu_kv_regions_asked(), g_kv_region_fixed_sessions), 1l)

//! the bytes a route entry counts in: the step a route-table kernel moves its arena planes by (`arena_step`)
let ROUTE_STEP_BYTES = 32ul

//! arena byte offset `off` as a route entry: a slice's start, or a layer's slab inside it - both lie on a route step
[arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena")]
def route_entry(off : uint64) : uint64 {
    assert((off & (ROUTE_STEP_BYTES - 1ul)) == 0ul)
    return off / ROUTE_STEP_BYTES
}

let ROUTE_ROW_WORDS = 4l     //! a route row's 64-bit words: its K and V planes' entries, its slice's rows, its key count
let ROUTE_ROW_BYTES = uint64(ROUTE_ROW_WORDS) * 8ul   //! ... and its bytes

//! route row `row` of the table `rt`: the planes at arena bytes `koff` and `voff`, a slice of `cap` rows, `cnt` keys; a row
//! whose sliding window ends short of its keys - a media span's row - gives that end as `reach`, in the last word's high half
[arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena")]
def route_row_put(var rt : uint64?; row : int64; koff, voff : uint64; cap, cnt : int64; reach : int64 = 0l) {
    unsafe {
        rt[row * ROUTE_ROW_WORDS] = route_entry(koff)
        rt[row * ROUTE_ROW_WORDS + 1l] = route_entry(voff)
        rt[row * ROUTE_ROW_WORDS + 2l] = uint64(cap)
        rt[row * ROUTE_ROW_WORDS + 3l] = uint64(cnt) | (uint64(reach) << 32ul)
    }
}

//! route row `row`'s key count in a host table `rt`
def route_row_cnt(rt : array<uint64>; row : int64) : int64 => int64(rt[row * ROUTE_ROW_WORDS + 3l] & 0xfffffffful)

//! a route row as a caller states it: its planes' arena bytes, its slice's rows, its key count and where its sliding window
//! ends short of them (0: at its key count)
struct RouteAt {
    koff : uint64
    voff : uint64
    cap : int64
    cnt : int64
    reach : int64
}

//! `rows` as the kernels' route table, `ROUTE_ROW_WORDS` words a row: the one builder of a whole table
def route_table(rows : array<RouteAt>) : array<uint64> {
    var rt : array<uint64>
    rt |> resize(long_length(rows) * ROUTE_ROW_WORDS)
    for (r, i in rows, count()) {
        route_row_put(unsafe(addr(rt[0])), int64(i), r.koff, r.voff, r.cap, r.cnt, r.reach)
    }
    return <- rt
}

//! the classifier rows a speculative draft scores of `vocab`: the knob's lowest token ids, rounded up to whole groups of 256,
//! the home's own cut - the AMD device's - where the knob names none; `all`, or `vocab` and past, scores every row
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#vk-draft-rows")]
def metal_draft_rows(vocab : int64) : int64 {
    let ask = draft_rows_asked()
    return draft_rows_of(ask < 0l ? -1l : (min(ask, vocab) + 255l) & ~255l, VK_DRAFT_ROWS_AMD, vocab)
}

//! layer `l`'s K and V rows of position `pos` in `s`'s region, as pointers into the arena's memory: a test's witness of a stored
//! row, read once every step that writes it has retired; nulls where `s` holds no region
def public metal_kv_row_(t : Model; s : Session; l, pos : int64) : tuple<k : uint8?; v : uint8?> {
    var none : tuple<k : uint8?; v : uint8?>
    return none if (!key_exists(g_kv_regions, s.uid))
    kv_region_quiesce()
    let mr = g_kv_regions[s.uid]
    unsafe {
        let ab = reinterpret<uint8?>(metal_buffer_contents(g_arena))
        return (k = ab + mr.koff + uint64(kv_region_lbase(t, mr.kdt, mr.cap_rows, l) + kv_region_row_at(t, mr.kdt, l, pos)),
                v = ab + mr.voff + uint64(kv_region_lbase(t, mr.vdt, mr.cap_rows, l) + kv_region_row_at(t, mr.vdt, l, pos)))
    }
}

//! whether session `uid` holds a region: a test's witness of a bind, a take-over and a release
def public metal_kv_holds_(uid : uint64) : bool => key_exists(g_kv_regions, uid)

//! the arena byte `uid`'s slice starts at (0 = the arena's first slice, or no slice): a test's witness that a stream's slice
//! lies past another's
def public metal_kv_region_start_(uid : uint64) : uint64 => key_exists(g_kv_regions, uid) ? g_kv_regions[uid].koff : 0ul

//! `s`'s region with room for row `pos`, its history standing at `pos` (`kv_region_prepare`)
def kv_region_prepare_row(t : Model; var s : Session; pos : int64) : tuple<ok : bool; koff : uint64; voff : uint64; cap : int64> =>
    kv_region_prepare(t, s, pos, pos + 1l)

//! the device's largest buffer: the arena is one buffer, so it bounds every asked session's slice together
def private kv_region_device_max_bytes : uint64 => g_dev != null ? metal_max_buffer_length(g_dev) : 0xFFFFFFFFFFFFFFFFul

//! The rows a session of `row_bytes` a row fits in the arena at its one bound, the device's largest buffer - one slice holds both
//! planes; before a device is up nothing bounds them
def private kv_region_rows_within_ceiling(row_bytes : int64) : int64 {
    let bound = kv_region_device_max_bytes()
    return int64(0x7FFFFFFFFFFFFFFFul) if (bound == 0xFFFFFFFFFFFFFFFFul)
    return int64(bound) / max(row_bytes, 1l)
}

def private kv_region_install_room {
    set_gpu_kv_room_hook(@@kv_region_rows_within_ceiling)
}

//! A Metal-image model's session whose whole context's K/V slice passes the device's own largest buffer - the one bound the
//! region arena has - refused at its creation, naming the rows the device holds: its decode would refuse mid-conversation
[cold_path, arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena")]
def private kv_region_session_admit(model : Model; kdt, vdt : KVDtype) {
    return if (!model.metal_blob || !metal_common_init())
    kv_region_layout_ensure(model)
    let m & = unsafe(g_kv_region_layout)
    let flat = uint64(kv_row_bytes(kdt, m.flat_total) + kv_row_bytes(vdt, m.flat_total))
    let ring = uint64(kv_row_bytes(kdt, m.ring_total) + kv_row_bytes(vdt, m.ring_total))
    let bound = metal_max_buffer_length(g_dev)
    let need = uint64(model.config.seq_len) * flat + ring
    return if (need <= bound)
    let rows = bound > ring ? (bound - ring) / max(flat, 1ul) : 0ul
    panic("dasLLAMA metal: a session of {model.config.seq_len} rows of context needs {need >> 20ul} MiB of {kdt}/{vdt} K/V region, past the device's largest buffer ({bound >> 20ul} MiB) - the device holds {rows} rows of this model: cut the context (config.seq_len) to at most that")
}

[init]
def private kv_region_register {
    register_session_release_listener(@@kv_region_session_released)
    register_device_home_seat(DeviceHomeSeat(park = @@metal_kv_park, adopt = @@metal_kv_adopt, claim = @@metal_kv_claim,
        parked_pos = @@metal_kv_parked_pos, checkpoint = @@metal_kv_checkpoint, checkpoints = @@metal_kv_checkpoints,
        pool_down = @@metal_kv_pool_down, pool_up = @@metal_kv_pool_up, copy = @@metal_kv_copy, fit = @@metal_kv_fit, evict_first = @@metal_kv_evict_first, floor = @@metal_kv_floor, release = @@metal_kv_release, unheld = @@metal_kv_unheld, victims = @@metal_kv_victim_claims,
        snapshot = @@metal_kv_snapshot, parked_snapshot = @@metal_kv_parked_snapshot, snaps = @@metal_dn_snaps_pick))
    register_gpu_home_shared(@@kv_region_install_room)
    kv_region_install_room()
    register_session_admit(@@kv_region_session_admit)
}

//! a byte run the device copies from one buffer to another
struct DeviceCopy {
    src : MetalBuffer?
    soff : uint64
    dst : MetalBuffer?
    doff : uint64
    bytes : uint64
}

var private g_device_copy : function<(spans : array<DeviceCopy>) : void>
var private @scratch g_copy_spans : array<DeviceCopy>   //! the runs of the copy in hand

//! Subscribe the decode driver's run of `spans` as one command, waited: every copy between device buffers goes through it
def register_device_copy(f : function<(spans : array<DeviceCopy>) : void>) {
    g_device_copy = f
}

var private g_decode_init : function<() : bool>

//! Subscribe the decode driver's kernel build, which a fit runs ahead of any step: an indexer's planes count where its kernels build
def register_decode_init(f : function<() : bool>) {
    g_decode_init = f
}

//! a run of the pool's indexer rows: positions [pos0, pos0 + rows) at byte `boff` of the pool's raw-key plane `buf`
struct QsaPageRun {
    buf : MetalBuffer?
    boff : uint64
    pos0 : int64
    rows : int64
}

var private g_qsa_pool_keys : function<(t : Model; runs : array<QsaPageRun>; qoff, qpool : uint64; cap, pooled : int64; up : bool) : bool>
var private @scratch g_qsa_runs : array<QsaPageRun>   //! the runs of the key move in hand

//! Subscribe the decode driver's move of `runs` between pool pages and the indexer planes at `qoff` and `qpool`, a slot `cap`
//! positions, as one command, waited: down out of the raw plane, or `up` into it and then the blocks of positions
//! [0, pooled) pooled off it. It answers false, nothing moved, where its stamps did not build
def register_qsa_pool_keys(f : function<(t : Model; runs : array<QsaPageRun>; qoff, qpool : uint64; cap, pooled : int64; up : bool) : bool>) {
    g_qsa_pool_keys = f
}

var private g_kv_region_quiesce : array<function<void>>

//! Subscribe a driver's retire-what-is-encoded-ahead step: `kv_region_quiesce` runs it before the arena's slices move.
def register_kv_region_quiesce(f : function<void>) {
    g_kv_region_quiesce |> push(f)
}

//! No step that could still write a region row is in flight or encoded ahead.
def kv_region_quiesce {
    for (f in g_kv_region_quiesce) {
        invoke(f)
    }
    finish_pending_step()
}

//! The rows `uid`'s region holds after a driver wrote them device-side: [0, rows).
def kv_region_set_watermark(uid : uint64; rows : int64) {
    if (key_exists(g_kv_regions, uid)) {
        g_kv_regions[uid].watermark = rows
    }
}

//! the record of a slice cut at arena offset `off`: the K plane, the V plane behind it, and in the V plane's tail the indexer's
//! raw keys (`qraw` bytes) then pooled keys (`qpool` bytes)
def private kv_region_cut(t : Model; s : Session; off : uint64; cap : int64; kbytes, vbytes, qraw, qpool : uint64; dn : DnSliceShape) : KvRegion {
    let kv = kv_slice_kv_bytes(kbytes, vbytes)
    return KvRegion(uid = s.uid, kdt = s.kv_dtype_k, vdt = s.kv_dtype_v, cap_rows = cap, koff = off, voff = off + kbytes,
        bytes = kv + dn.bytes, layout = kv_region_layout_key_of(t), ring_slack = kv_region_rings(t) > 0l ? g_kv_region_layout.slack : 0l,
        pinned = s.kv_pinned, qsa = qraw > 0ul,
        qoff = off + kbytes + vbytes - qraw - qpool, qpool = off + kbytes + vbytes - qpool, dn = dn, dnoff = off + kv)
}

//! the arena made anew for every asked session's slice of `slice_bytes`; only while no slice is held - a slice is its
//! session's only K/V, so under one the arena grows by a device copy instead (`arena_grow`)
[cold_path, arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#metal-kv-arena-bytes")]
def private arena_open(slice_bytes : uint64) {
    let step = route_step_of(slice_bytes)
    let want = uint64(metal_kv_sessions_asked()) * step
    let bound = kv_region_device_max_bytes()
    if (want > bound) {
        panic("dasLLAMA metal: the K/V of {metal_kv_sessions_asked()} session(s) at this context is {int64(want >> 20ul)} MiB, past the device's largest buffer ({int64(bound >> 20ul)} MiB) - ask fewer sessions or cut the context (config.seq_len)")
    }
    kv_region_quiesce()
    if (g_arena != null) {
        metal_release(g_arena)
    }
    g_arena_bytes = want
    g_arena = metal_new_buffer(g_dev, g_arena_bytes)
    g_arena_free |> clear()
    g_arena_free |> push((off = 0ul, size = g_arena_bytes))
    g_arena_epoch++
    g_dn_pool_epoch++   //! the slices' recurrent state moved with the arena
    to_log(LOG_INFO, "dasLLAMA metal decode: K/V arena of {int64(g_arena_bytes >> 20ul)} MB for {metal_kv_sessions_asked()} session(s), {int64(step >> 20ul)} MB a session\n")
}

var private g_arena_grows = 0l

//! the times the arena grew under held slices since the process started: a test's witness
def public metal_kv_arena_grows_ : int64 => g_arena_grows

//! `bytes` of `src` at `off` to the same offset of `grown`, a span of `g_copy_spans`: what a buffer that grows carries over
def private grown_copy_spans(var src, grown : MetalBuffer?; off, bytes : uint64) {
    g_copy_spans |> push(DeviceCopy(src = src, soff = off, dst = grown, doff = off, bytes = bytes))
}

//! The arena made `add` bytes longer under held slices - more sessions were stated than it was cut for: a new buffer, every
//! live and parked slice copied across on the device at its own offset, the room added free behind them. No session's rows
//! move, and the old buffer goes once the copy ran.
[cold_path, arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena")]
def private arena_grow(add : uint64) {
    kv_region_quiesce()   //! no step in flight or encoded ahead reads or writes the buffer that goes
    var grown = metal_new_buffer(g_dev, g_arena_bytes + add)
    g_copy_spans |> clear()
    for (mr in values(g_kv_regions)) {
        grown_copy_spans(g_arena, grown, mr.koff, mr.bytes)
    }
    for (mr in values(g_parked)) {
        grown_copy_spans(g_arena, grown, mr.koff, mr.bytes)
    }
    invoke(g_device_copy, g_copy_spans)
    g_copy_spans |> clear()
    metal_release(g_arena)
    g_arena = grown
    arena_free_slice(g_arena_bytes, add)
    g_arena_bytes += add
    g_arena_epoch++
    g_dn_pool_epoch++
    g_arena_grows++
    to_log(LOG_INFO, "dasLLAMA metal decode: K/V arena grown to {int64(g_arena_bytes >> 20ul)} MB for {metal_kv_sessions_asked()} session(s), {length(g_kv_regions) + length(g_parked)} slice(s) carried over\n")
}

var private g_kv_region_cmd_tick = 0l   //! `g_tick` as the command in hand began: a slice stamped past it is one of the command's own

//! A command over several sessions begins (a batched step, a window of segments): its sessions' prepares pass `joint`, and
//! none of them takes a slice another of them holds - `kv_region_joint_hold` stamps each session's slice into the command first
def kv_region_joint_begin {
    g_kv_region_cmd_tick = g_tick
}

//! `uid`'s slice and its recurrent state slot, where it holds them, belong to the command in hand: no session the command
//! binds takes either
def kv_region_joint_hold(uid : uint64) {
    if (key_exists(g_kv_regions, uid)) {
        g_kv_regions[uid].tick = ++g_tick
    }
    if (key_exists(g_dn_slots, uid)) {
        g_dn_slots[uid].tick = ++g_tick
    }
}

//! A command over the first `n` of `sessions` begins: each one's slice and state slot is stamped into it
def kv_region_joint_sessions(sessions : array<Session?>; n : int64) {
    kv_region_joint_begin()
    for (i in range64(n)) {
        kv_region_joint_hold(sessions[i].uid)
    }
}

var private g_copy_source_claim = 0l   //! the claim a prefix copy reads from: no session takes its slice or its state while the copy runs

//! What a session with none takes of `live` and `parked` - K/V slices, or recurrent state slots: the least recently prepared
//! one no command in hand, no live device-home session and no prefix copy (`g_copy_source_claim`) holds - a parked claim's (`claim`
//! under 0) or a session's (`uid`); `found` false where every one is held so
def private lru_takable(live : table<uint64; auto(TM)>; parked : table<int64; TM>) : tuple<found : bool; uid : uint64; claim : int64> {
    var best = (found = false, uid = 0ul, claim = 0l)
    var btick = 0l
    for (uid, mr in keys(live), values(live)) {
        if (!mr.pinned && mr.tick <= g_kv_region_cmd_tick && kv_region_claim_of(uid) != g_copy_source_claim && (!best.found || mr.tick < btick)) {
            best = (found = true, uid = uid, claim = 0l)
            btick = mr.tick
        }
    }
    for (claim, mr in keys(parked), values(parked)) {
        if (claim != g_copy_source_claim && (!best.found || mr.tick < btick)) {
            best = (found = true, uid = 0ul, claim = claim)
            btick = mr.tick
        }
    }
    return best
}

[cold_path]
def private kv_no_region_panic {
    panic("dasLLAMA metal: no K/V region is left for a session - the {length(g_kv_regions)} session(s) of one step or of a scheduler's live streams hold the arena, cut for {metal_kv_sessions_asked()}: a Metal session's K/V lives only on the device, a region a session that steps. Ask for the count before the first session (set_gpu_resident_regions; a scheduler states its streams)")
}

//! `s` takes its slice at its first step. The arena is cut for the asked sessions while none holds a slice and grows for
//! the sessions stated after (`arena_grow`); with every asked slice held `s` takes the least recently prepared session's, whose rows are gone with it - that session starts again from
//! position 0 or its next step panics (`kv_region_gap_panic`)
[cold_path]
def private kv_region_bind(t : Model; s : Session) {
    let shp = kv_region_shape(t, s)
    let bytes = kv_slice_kv_bytes(shp.kbytes, shp.vbytes) + shp.dn.bytes
    let step = route_step_of(bytes)
    var off = -1l
    while (off < 0l) {
        if (empty(g_kv_regions) && empty(g_parked) && (g_arena == null || g_arena_bytes != uint64(metal_kv_sessions_asked()) * step)) {
            arena_open(bytes)   //! also where the last slice of another shape just went: the arena is cut for this one
        }
        off = arena_alloc(bytes)
        break if (off >= 0l)
        let unheld = metal_kv_unheld()
        if (unheld > 0l && g_arena_bytes + uint64(unheld) * step <= kv_region_device_max_bytes()) {
            arena_grow(uint64(unheld) * step)   //! sessions stated since the arena was cut: it grows for them, and none loses a slice
            continue
        }
        let victim = lru_takable(g_kv_regions, g_parked)
        if (!victim.found) {
            kv_no_region_panic()
        }
        if (victim.claim != 0l) {
            metal_kv_release(victim.claim)
        } else {
            kv_region_quiesce()   //! no step in flight or encoded ahead writes the slice that changes hands
            kv_region_release(g_kv_regions[victim.uid])
            g_kv_regions |> erase(victim.uid)
            g_dn_slots |> erase(victim.uid)
        }
    }
    g_kv_regions[s.uid] = kv_region_cut(t, s, uint64(off), shp.cap, shp.kbytes, shp.vbytes, shp.qraw, shp.qpool, shp.dn)
    if (shp.qraw == 0ul) {   //! the shape cut no indexer planes: an indexer model's reason is said, once a load
        metal_qsa_decline_say(t, s.kv_dtype_k, s.kv_dtype_v)
    }
    g_kv_region_bytes += bytes
}

//! the claim a live session's slice stands under, and its parked slice after: the session's uid, negated - the Metal home's
//! claims are negative (`DeviceHomeSeat`)
def private kv_region_claim_of(uid : uint64) : int64 => -int64(uid)

//! `DeviceHomeSeat.park`: a finished session's slice leaves its uid for its claim, the rows it holds kept until a session
//! takes the slice; 0 where the session holds none
[cold_path, arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena")]
def private metal_kv_park(var s : Session) : int64 {
    return 0l if (!key_exists(g_kv_regions, s.uid))
    kv_region_quiesce()
    var mr = g_kv_regions[s.uid]
    g_kv_regions |> erase(s.uid)
    mr.pinned = false
    let claim = kv_region_claim_of(s.uid)
    g_parked[claim] = mr
    dn_slot_park(s.uid, claim)
    return claim
}

//! `DeviceHomeSeat.release`: parked `claim`'s slice goes back to the arena, its recurrent state with it; nothing where no
//! slice is parked under it
[cold_path]
def private metal_kv_release(claim : int64) {
    return if (!key_exists(g_parked, claim))
    kv_region_quiesce()   //! no step in flight or encoded ahead writes the slice that changes hands
    kv_region_release(g_parked[claim])
    g_parked |> erase(claim)
    g_dn_parked |> erase(claim)
}

//! `DeviceHomeSeat.adopt`: the first `npos` rows parked `claim` holds become fresh session `s`'s, its slice pinned under
//! it; false where the slice was taken, holds fewer rows or another codec's, `npos` sits under its ring floor, or - on a
//! recurrent model - its state stands at `npos` neither where it was parked nor in a checkpoint row
[cold_path, arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-ring-floor")]
def private metal_kv_adopt(var s : Session; claim, npos : int64) : bool {
    return false if (!key_exists(g_parked, claim) || key_exists(g_kv_regions, s.uid))
    var mr = g_parked[claim]
    let floor = kv_region_floor(mr)
    return false if (mr.watermark < npos || mr.kdt != s.kv_dtype_k || mr.vdt != s.kv_dtype_v || (npos > 0l && npos < floor))
    let recurrent = !empty(s.dn_state_prefix)
    return false if (recurrent && !dn_parked_stands(claim, npos))
    g_parked |> erase(claim)
    if (recurrent) {
        dn_slot_adopt(s, claim, npos)
    }
    mr.uid = s.uid
    mr.watermark = npos
    mr.pinned = s.kv_pinned
    mr.tick = ++g_tick
    g_kv_regions[s.uid] = mr
    s.n_past = npos
    s.kv_ring_floor = npos > 0l ? floor : 0l
    return true
}

//! the position under which slice `mr`'s rings no longer hold their rows: its high water less the slack, 0 where no layer rings
def private kv_region_floor(mr : KvRegion) : int64 => mr.ring_slack > 0l ? max(mr.hw - mr.ring_slack, 0l) : 0l

//! the slice a live (`claim` a session's) or parked claim holds; `found` false where neither does
def private kv_claim_slice(claim : int64) : tuple<found : bool; mr : KvRegion> {
    let uid = uint64(-claim)
    return (found = true, mr = g_kv_regions[uid]) if (claim < 0l && key_exists(g_kv_regions, uid))
    return (found = true, mr = g_parked[claim]) if (key_exists(g_parked, claim))
    return (found = false, mr = KvRegion())
}

//! Every K/V layer's runs of slice `mr`'s rows [lo, hi): a flat layer's one run, a ringed layer's the rows its ring holds
//! under `hw`, cut at the ring's wrap - `blk` handed the layer's row bytes, its K and V slab bases inside the slice, and the
//! run's first position, rows and first slot
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def private kv_layer_runs(t : Model; mr : KvRegion; lo, hi, hw : int64; blk : block<(l, rk, rv : int64; kl, vl : uint64; p0, n, slot : int64) : void>) {
    let c = t.config
    for (l in range64(c.n_layers + c.n_layer_nextn)) {
        let kvd = layer_kv_dim(c, l)
        continue if (kvd == 0l || kv_shared_layer(t, l))
        let rk = kv_row_bytes(mr.kdt, kvd)
        let rv = kv_row_bytes(mr.vdt, kvd)
        let kl = uint64(kv_region_lbase(t, mr.kdt, mr.cap_rows, l))
        let vl = uint64(kv_region_lbase(t, mr.vdt, mr.cap_rows, l))
        let ring = kv_region_ring(t, l)
        kv_ring_runs(ring > 0l ? max(lo, hw - ring) : lo, hi, ring) $(p0, n, slot) {
            invoke(blk, l, rk, rv, kl, vl, p0, n, slot)
        }
    }
}

[cold_path, arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy")]
def private kv_region_copy_spans(t : Model; src, dst : KvRegion; npos, hw : int64; var spans : array<DeviceCopy>) {
    let c = t.config
    kv_layer_runs(t, src, 0l, npos, hw) $(_l, rk, rv, kl, vl, _p0, n, slot) {
        spans |> push(DeviceCopy(src = g_arena, soff = src.koff + kl + uint64(slot * rk), dst = g_arena, doff = dst.koff + kl + uint64(slot * rk), bytes = uint64(n * rk)))
        spans |> push(DeviceCopy(src = g_arena, soff = src.voff + vl + uint64(slot * rv), dst = g_arena, doff = dst.voff + vl + uint64(slot * rv), bytes = uint64(n * rv)))
    }
    return if (!src.qsa)
    let hb = uint64(c.indexer_head_size) * 2ul
    let blocks = qsa_blocks_of(c, src.cap_rows)
    let pooled = npos / c.indexer_ratio
    spans |> reserve(length(spans) + int(qsa_slot_count(c)) * 2)
    for (slot in range64(qsa_slot_count(c))) {
        let raw = uint64(slot * src.cap_rows) * hb
        spans |> push(DeviceCopy(src = g_arena, soff = src.qoff + raw, dst = g_arena, doff = dst.qoff + raw, bytes = uint64(npos) * hb))
        if (pooled > 0l) {
            let pb = uint64(slot * blocks) * hb
            spans |> push(DeviceCopy(src = g_arena, soff = src.qpool + pb, dst = g_arena, doff = dst.qpool + pb, bytes = uint64(pooled) * hb))
        }
    }
}

var private g_prefix_copies = 0l
var private g_prefix_copy_rows = 0l

def private prefix_copies_forget {
    g_prefix_copies = 0l
    g_prefix_copy_rows = 0l
}

//! the prefixes copied slice to slice and their rows since the last weights load: a test's witness
def public metal_kv_prefix_copies_ : tuple<copies : int64; rows : int64> => (copies = g_prefix_copies, rows = g_prefix_copy_rows)

[cold_path, arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy")]
def private metal_kv_copy(t : Model; var s : Session; claim, npos : int64) : bool {
    return false if (!s.kv_pinned || key_exists(g_kv_regions, s.uid) || npos <= 0l || !kv_claim_slice(claim).found)
    dn_owed_settle()
    kv_region_quiesce()   // no step in flight still writes the rows or the state the copy reads
    let src = kv_claim_slice(claim).mr
    let floor = kv_region_floor(src)
    return false if (src.layout != kv_region_layout_key_of(t) || src.watermark < npos || src.kdt != s.kv_dtype_k || src.vdt != s.kv_dtype_v || npos < floor
        || src.qsa != metal_qsa_on(t, s.kv_dtype_k, s.kv_dtype_v))   // the new slice's indexer planes are not the source's
    let recurrent = !empty(s.dn_state_prefix)
    var state = (found = false, slot = DnSlot(), row = -1)
    if (recurrent) {
        state = dn_state_source(claim, npos)
        return false if (!state.found)
    }
    g_copy_source_claim = claim
    if (!kv_region_bind_possible()) {   // every other slice is held: the copy would take the source's own
        g_copy_source_claim = 0l
        return false
    }
    kv_region_bind(t, s)
    if (recurrent) {
        dn_slot_copy_in(s, state.slot, state.row, npos)
    }
    g_copy_source_claim = 0l
    var dst = g_kv_regions[s.uid]
    let hw = max(npos, src.hw)
    g_copy_spans |> clear()
    kv_region_copy_spans(t, src, dst, npos, hw, g_copy_spans)
    invoke(g_device_copy, g_copy_spans)
    g_copy_spans |> clear()
    dst.watermark = npos
    dst.tick = ++g_tick
    if (dst.ring_slack > 0l) {
        dst.hw = hw
    }
    g_kv_regions[s.uid] = dst
    s.n_past = npos
    s.kv_ring_floor = floor
    g_prefix_copies++
    g_prefix_copy_rows += npos
    return true
}

[arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy")]
def private metal_kv_evict_first(claim : int64; first : bool) {
    return if (!key_exists(g_parked, claim) || (g_parked[claim].tick < 0l) == first)
    g_parked[claim].tick += first ? -EVICT_FIRST_TICKS : EVICT_FIRST_TICKS
}

//! `DeviceHomeSeat.floor`: the fewest rows a copy or an adoption of `claim` takes - its ring's floor, 0 where no slice holds it
def private metal_kv_floor(claim : int64) : int64 {
    let src = kv_claim_slice(claim)
    return src.found ? kv_region_floor(src.mr) : 0l
}

let private EVICT_FIRST_TICKS = 1l << 40l

def private metal_kv_unheld : int64 => max(metal_kv_sessions_asked() - long_length(g_kv_regions) - long_length(g_parked), 0l)

def private kv_region_bind_possible : bool => metal_kv_unheld() > 0l || lru_takable(g_kv_regions, g_parked).found

//! `DeviceHomeSeat.claim`: the claim live `s` holds its slice under, 0 where it holds none
def private metal_kv_claim(s : Session) : int64 => key_exists(g_kv_regions, s.uid) ? kv_region_claim_of(s.uid) : 0l

//! the slices parked claims hold: a test's witness of a park, an adopt and a take-over
def public metal_kv_parked_ : int64 => long_length(g_parked)

var private g_pool_wraps : table<uint64; MetalBuffer?>   //! a pool blob's device buffer by the blob's address, for the one move that wraps it
var private g_pool_wrap_said = false

//! A page pool blob's memory as a device buffer over the bytes it holds now, wrapped in place: the device copies rows into
//! and out of the pool's own pages, and no second copy of them stands. Null where the blob does not sit on device pages
//! with room to its last page's end - said once.
[cold_path, arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena")]
def private pool_blob_buffer(blob : array<uint8>) : MetalBuffer? {
    return null if (empty(blob))
    let p : uint64 = intptr(unsafe(addr(blob[0])))
    let bytes = (uint64(long_length(blob)) + 16383ul) & ~16383ul
    return g_pool_wraps[p] if (key_exists(g_pool_wraps, p))
    var buf : MetalBuffer?
    if ((p & 16383ul) == 0ul && uint64(long_capacity(blob)) >= bytes) {
        unsafe {
            buf = metal_new_buffer_no_copy(g_dev, reinterpret<void?>(p), bytes)
        }
    } elif (!g_pool_wrap_said) {
        g_pool_wrap_said = true
        to_log(LOG_WARNING, "dasLLAMA metal: a page pool blob is not device-page memory with room to its last page's end - the pool takes no rows off the device (said once)\n")
    }
    g_pool_wraps[p] = buf
    return buf
}

def private pool_wraps_release {
    for (w in values(g_pool_wraps)) {
        if (w != null) {
            metal_release(w)
        }
    }
    g_pool_wraps |> clear()
}

var private @scratch g_pool_runs : array<KVRun>   //! the page runs of the pool move in hand

//! room in `g_pool_runs` for the page runs of any span inside [lo, hi) of the paged `host`
def private pool_runs_room(host : Session; lo, hi : int64) {
    let pr = host.kv_pool.page_rows
    g_pool_runs |> resize((max(hi - lo, 0l) + pr - 1l) / pr + 1l)
}

//! The device copies of rows [lo, hi) between slice `mr` and the pages of the paged `host` over its pool - down into the
//! pages, or `up` out of them - a layer at a time, a run a span of pages that sit back to back (`kv_runs`) cut at a ring's
//! wrap; a ringed layer moves only the rows its ring holds under `hw`. False where a pool blob has no device buffer.
[cold_path, arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def private kv_pool_spans(t : Model; mr : KvRegion; host : Session; lo, hi, hw : int64; up : bool; var spans : array<DeviceCopy>) : bool {
    let c = t.config
    for (l in range64(c.n_layers + c.n_layer_nextn)) {
        continue if (layer_kv_dim(c, l) == 0l || kv_shared_layer(t, l))
        let b = host.kv_pool.blob_of[l]
        return false if (pool_blob_buffer(host.kv_pool.kblobs[b]) == null || pool_blob_buffer(host.kv_pool.vblobs[b]) == null)
    }
    pool_runs_room(host, lo, hi)
    kv_layer_runs(t, mr, lo, hi, hw) $(l, rk, rv, kl, vl, p0, n, slot) {
        let b = host.kv_pool.blob_of[l]
        var kb = pool_blob_buffer(host.kv_pool.kblobs[b])   // the move's wrap, made by the check above
        var vb = pool_blob_buffer(host.kv_pool.vblobs[b])
        let nruns = kv_runs(host, p0, p0 + n, g_pool_runs)
        for (i in range64(nruns)) {
            let run = g_pool_runs[i]
            let rows = run.j1 - run.j0
            let ks = mr.koff + kl + uint64((slot + run.j0 - p0) * rk)
            let vs = mr.voff + vl + uint64((slot + run.j0 - p0) * rv)
            if (up) {
                spans |> push(DeviceCopy(src = kb, soff = uint64(run.row0 * rk), dst = g_arena, doff = ks, bytes = uint64(rows * rk)))
                spans |> push(DeviceCopy(src = vb, soff = uint64(run.row0 * rv), dst = g_arena, doff = vs, bytes = uint64(rows * rv)))
            } else {
                spans |> push(DeviceCopy(src = g_arena, soff = ks, dst = kb, doff = uint64(run.row0 * rk), bytes = uint64(rows * rk)))
                spans |> push(DeviceCopy(src = g_arena, soff = vs, dst = vb, doff = uint64(run.row0 * rv), bytes = uint64(rows * rv)))
            }
        }
    }
    return true
}

//! The raw indexer keys of positions [lo, hi) between slice `mr`'s planes and the pages of the paged `host`, whose pool
//! holds the keys' plane - down into the pages, or `up` out of them and the blocks under `hi` pooled - a run a span of
//! pages that sit back to back; false, no key moved, where the plane has no device buffer or the move's stamps did not build
[cold_path, arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena")]
def private kv_pool_qsa_move(t : Model; mr : KvRegion; host : Session; lo, hi : int64; up : bool) : bool {
    let qb = kv_pool_qsa_blob(*host.kv_pool)
    var kb = pool_blob_buffer(host.kv_pool.kblobs[qb])
    return false if (kb == null)
    let rb = host.kv_pool.krow_bytes[qb]
    pool_runs_room(host, lo, hi)
    let nruns = kv_runs(host, lo, hi, g_pool_runs)
    g_qsa_runs |> clear()
    g_qsa_runs |> reserve(nruns)
    for (i in range64(nruns)) {
        let run = g_pool_runs[i]
        g_qsa_runs |> push(QsaPageRun(buf = kb, boff = uint64(run.row0 * rb), pos0 = run.j0, rows = run.j1 - run.j0))
    }
    let ok = invoke(g_qsa_pool_keys, t, g_qsa_runs, mr.qoff, mr.qpool, mr.cap_rows, up ? hi : 0l, up)
    g_qsa_runs |> clear()
    if (ok && up) {
        g_pool_keys_up += hi - lo
    } elif (ok) {
        g_pool_keys_down += hi - lo
    }
    return ok
}

var private g_pool_rows_down = 0l
var private g_pool_rows_up = 0l
var private g_pool_keys_down = 0l
var private g_pool_keys_up = 0l

//! the rows the device copied down into pool pages and up out of them since the process started, and the positions whose
//! raw indexer keys went with them: a test's witness
def public metal_kv_pool_rows_ : tuple<down : int64; up : int64; keys_down : int64; keys_up : int64>
    => (down = g_pool_rows_down, up = g_pool_rows_up, keys_down = g_pool_keys_down, keys_up = g_pool_keys_up)

//! a hash of the raw indexer keys of positions [0, npos) and of the pooled keys of the blocks under `npos` that live
//! `uid`'s slice holds, every slot's, a zero of either sign one value: a test's witness; zeros where it holds no planes
def public metal_kv_qsa_sums_(t : Model; uid : uint64; npos : int64) : tuple<raw : uint64; pooled : uint64> {
    let mq = kv_region_qsa_planes(uid)
    return (raw = 0ul, pooled = 0ul) if (!mq.on)
    kv_region_quiesce()
    let c = t.config
    let hs = c.indexer_head_size
    var sums = (raw = 14695981039346656037ul, pooled = 14695981039346656037ul)
    unsafe {
        let base = reinterpret<uint8?>(metal_buffer_contents(g_arena))
        let raw = reinterpret<uint16?>(base + int64(mq.qoff))
        let pooled = reinterpret<uint16?>(base + int64(mq.qpool))
        for (slot in range64(qsa_slot_count(c))) {
            for (i in range64(slot * mq.cap * hs, (slot * mq.cap + npos) * hs)) {
                let v = uint64(raw[i])
                sums.raw = (sums.raw ^ ((v & 0x7ffful) == 0ul ? 0ul : v)) * 1099511628211ul
            }
            let b0 = slot * qsa_blocks_of(c, mq.cap) * hs
            for (i in range64(b0, b0 + npos / c.indexer_ratio * hs)) {
                let v = uint64(pooled[i])
                sums.pooled = (sums.pooled ^ ((v & 0x7ffful) == 0ul ? 0ul : v)) * 1099511628211ul
            }
        }
    }
    return sums
}

//! `DeviceHomeSeat.pool_down`: rows [lo, hi) of a live or parked `claim`'s slice copied down into the pages of the paged `host`,
//! grown to `hi`, an indexer slice's raw keys beside them (rows down with no keys mark the pool keyless); false where the claim
//! is gone, holds fewer rows or another codec's, `hi` sits under its ring floor, or the pool's memory takes no device copy
[cold_path, arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena")]
def private metal_kv_pool_down(t : Model; claim : int64; var host : Session; lo, hi : int64) : bool {
    let held = kv_claim_slice(claim)
    return false if (host.kv_pool == null || !held.found)
    let mr = held.mr
    let floor = kv_region_floor(mr)
    return false if (mr.layout != kv_region_layout_key_of(t) || host.kv_pool.kdt != mr.kdt || host.kv_pool.vdt != mr.vdt || mr.watermark < hi || hi < floor)
    kv_region_quiesce()   //! no step in flight still writes the rows that go down
    kv_ensure(host, hi)
    g_copy_spans |> clear()
    let ok = kv_pool_spans(t, mr, host, lo, hi, mr.hw, false, g_copy_spans)
    if (ok) {
        invoke(g_device_copy, g_copy_spans)
        if (host.kv_pool.qsa_plane && !(mr.qsa && kv_pool_qsa_move(t, mr, host, lo, hi, false))) {
            host.kv_pool.qsa_keyless = true
        }
        host.kv_ring_floor = max(host.kv_ring_floor, floor)
        host.n_past = hi
        g_pool_rows_down += max(hi - lo, 0l)
    }
    g_copy_spans |> clear()
    pool_wraps_release()
    return ok
}

//! `DeviceHomeSeat.pool_up`: the first `npos` rows of the paged `host` copied up into a slice the fresh device-home `s` binds,
//! pinned under it, an indexer slice's raw keys with them and its pooled keys built off those; false where the pages are another
//! codec's, hold fewer rows or - an indexer slice - not every writer's keys, `npos` sits under their ring floor, or no device copy
[cold_path, arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-ring-floor")]
def private metal_kv_pool_up(t : Model; var s : Session; var host : Session; npos : int64) : bool {
    return false if (!s.kv_pinned || key_exists(g_kv_regions, s.uid) || host.kv_pool == null || npos <= 0l || npos > t.config.seq_len
        || host.kv_pool.kdt != s.kv_dtype_k || host.kv_pool.vdt != s.kv_dtype_v
        || (metal_qsa_on(t, s.kv_dtype_k, s.kv_dtype_v) && (!host.kv_pool.qsa_plane || host.kv_pool.qsa_keyless))
        || long_length(host.block_table) * host.kv_pool.page_rows < npos || npos < host.kv_ring_floor)
    kv_region_bind(t, s)
    var mr = g_kv_regions[s.uid]
    let hw = max(npos, host.kv_ring_floor > 0l ? host.kv_ring_floor + mr.ring_slack : 0l)   //! the rows the pages' rings hold end where the claim that filled them stood
    g_copy_spans |> clear()
    var ok = kv_pool_spans(t, mr, host, 0l, npos, hw, true, g_copy_spans)
    if (ok) {
        invoke(g_device_copy, g_copy_spans)
        ok = !mr.qsa || kv_pool_qsa_move(t, mr, host, 0l, npos, true)
    }
    if (ok) {
        mr.watermark = npos
        mr.tick = ++g_tick
        if (mr.ring_slack > 0l) {
            mr.hw = hw
            s.kv_ring_floor = max(hw - mr.ring_slack, 0l)
        }
        g_kv_regions[s.uid] = mr
        s.n_past = npos
        g_pool_rows_up += npos
    } else {
        kv_region_release(mr)
        g_kv_regions |> erase(s.uid)
    }
    g_copy_spans |> clear()
    pool_wraps_release()
    return ok
}

//! `DeviceHomeSeat.victims`: the parked claims whose slices the next `n` fresh sessions take - the free slices go first,
//! then the least recently prepared slice no live device-home session holds, a live session's adding no claim
[cold_path]
def private metal_kv_victim_claims(n : int) : array<int64> {
    var order <- [for (mr in values(g_kv_regions)); (tick = mr.tick, claim = 0l); where !mr.pinned]
    for (claim, mr in keys(g_parked), values(g_parked)) {
        order |> push((tick = mr.tick, claim = claim))
    }
    sort(order) <| cmp_by(_.tick)
    let taken = int64(n) - metal_kv_unheld()
    var out <- [for (o, k in order, count()); o.claim; where int64(k) < taken && o.claim != 0l]
    delete order
    return <- out
}

//! a session's release gives its slice back: no step that could write it is in flight or encoded ahead
[cold_path]
def private kv_region_session_released(uid : uint64) {
    return if (!key_exists(g_kv_regions, uid))
    kv_region_quiesce()
    kv_region_release(g_kv_regions[uid])
    g_kv_regions |> erase(uid)
    g_dn_slots |> erase(uid)   //! its recurrent state lived in the slice
}

[cold_path]
def private kv_region_gap_panic(pos, rows : int64) {
    let why = rows == 0l ? "its region went to another session (ask for a region a session that steps: set_gpu_resident_regions), its window stored no row (an embedding reads the rows' outputs alone), the model's context or the prompt window changed under it, or the drivers shut down" : "the rows between were never written"
    panic("dasLLAMA metal: a call at position {pos} of a session whose device K/V holds {rows} row(s) - {why}. A Metal session's K/V lives only on the device: prefill the session again from the rows it holds")
}

//! `s`'s region (cut here where it holds none) with room for `needed` rows, its history standing at `pos`: a call under the
//! rows held steps the history back, one past them panics, and a ringed model's floor rises with the most rows a command
//! reached. `ok` is false where `needed` passes the context; `joint` is a prepare inside `kv_region_joint_begin`'s command.
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-ring-floor")]
def kv_region_prepare(t : Model; var s : Session; pos, needed : int64; joint : bool = false) : tuple<ok : bool; koff : uint64; voff : uint64; cap : int64> {
    if (!joint) {
        g_kv_region_cmd_tick = g_tick
    }
    if (key_exists(g_kv_regions, s.uid) && g_kv_regions[s.uid].layout != kv_region_layout_key_of(t)) {
        kv_region_session_released(s.uid)   //! a slice cut under another layout goes back: its rows sit where the layout in force does not look
    }
    if (!key_exists(g_kv_regions, s.uid)) {
        if (pos > 0l) {   //! a session with no rows to continue from takes no other session's slice on its way out
            kv_region_gap_panic(pos, 0l)
        }
        kv_region_bind(t, s)
    }
    var mr & = unsafe(g_kv_regions[s.uid])
    mr.tick = ++g_tick
    if (needed > mr.cap_rows) {
        return (ok = false, koff = 0ul, voff = 0ul, cap = 0l)
    }
    if (pos > mr.watermark) {
        kv_region_gap_panic(pos, mr.watermark)
    }
    if (kv_region_rings(t) > 0l) {
        if (pos == 0l) {
            mr.hw = 0l
        }
        let slack = g_kv_region_layout.slack
        s.kv_ring_floor = max(mr.hw - slack, 0l)
        kv_ring_floor_check(s, pos)
        mr.hw = max(mr.hw, needed)
        s.kv_ring_floor = max(mr.hw - slack, 0l)
    }
    mr.watermark = pos
    return (ok = true, koff = mr.koff, voff = mr.voff, cap = mr.cap_rows)
}

//! a session's slice's indexer planes: their arena byte offsets and the rows a slot holds; `on` false on a region with none
def kv_region_qsa_planes(uid : uint64) : tuple<on : bool; qoff : uint64; qpool : uint64; cap : int64> {
    return (on = false, qoff = 0ul, qpool = 0ul, cap = 0l) if (!key_exists(g_kv_regions, uid) || !g_kv_regions[uid].qsa)
    let mr = g_kv_regions[uid]
    return (on = true, qoff = mr.qoff, qpool = mr.qpool, cap = mr.cap_rows)
}

//! whether a session's slice holds the indexer's planes: its record's own answer, or - no slice cut yet - what the cut gives it
def kv_region_holds_qsa(t : Model; s : Session) : bool
    => key_exists(g_kv_regions, s.uid) ? g_kv_regions[s.uid].qsa : metal_qsa_on(t, s.kv_dtype_k, s.kv_dtype_v)

var private g_qsa_tab_cos, g_qsa_tab_sin : MetalBuffer?   //!< the rope table of every position a region's rows reach
var private g_qsa_tab_rows = 0l
var private g_qsa_tab_rot = 0l      //!< the rope the table was built for: its rotated dims, ...
var private g_qsa_tab_rope : float3  //!< ... its base, frequency scale and magnitude scale
var private g_qsa_tab_builds = 0l
var private @scratch g_qsa_tab_c : array<float>
var private @scratch g_qsa_tab_s : array<float>

let QSA_ROPE_TAB_MIN_ROWS = 4096l   //! the rope table's first rows; it doubles from there

//! the rows the rope table holds once `rows` are asked: a power of two from `QSA_ROPE_TAB_MIN_ROWS`, so a step one row deeper
//! than the last finds its row built
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def qsa_rope_tab_rows(rows : int64) : int64 {
    var cap = QSA_ROPE_TAB_MIN_ROWS
    while (cap < rows) {
        cap *= 2l
    }
    return cap
}

//! the times the rope table was built since the process began (the growth's witness)
def public metal_qsa_rope_tab_builds : int64 => g_qsa_tab_builds

//! The model's rope table over positions [0, rows) and past them to `qsa_rope_tab_rows`: a position's cos row and sin row,
//! `crow` floats each - what the indexer's key and query kernels rotate by, a block's key at the block's first position.
//! Built for the first rows asked and rebuilt at twice the rows when a deeper row is asked, or for another rope.
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def metal_qsa_rope_tab(t : Model; rows : int64) : tuple<bcos : MetalBuffer?; bsin : MetalBuffer?; crow : int64> {
    let c = t.config
    let rot = c.rope_dim > 0l ? c.rope_dim : c.head_size
    let crow = rot / 2l
    let rope = float3(c.rope_freq_base, c.rope_freq_scale, c.rope_mscale)
    if (rows > g_qsa_tab_rows || rot != g_qsa_tab_rot || rope != g_qsa_tab_rope) {
        let cap = qsa_rope_tab_rows(rows)
        build_rope_table(g_qsa_tab_c, g_qsa_tab_s, t, c.rope_freq_base, c.rope_freq_scale, 0l, cap, rot, true)
        if (g_qsa_tab_cos != null) {   //! a step encoded ahead may still bind the shorter table
            g_region_retire |> push(g_qsa_tab_cos)
            g_region_retire |> push(g_qsa_tab_sin)
        }
        unsafe {
            g_qsa_tab_cos = metal_buffer_from(g_dev, uint64(cap * crow * 4l), addr<void?>(g_qsa_tab_c[0]))
            g_qsa_tab_sin = metal_buffer_from(g_dev, uint64(cap * crow * 4l), addr<void?>(g_qsa_tab_s[0]))
        }
        g_qsa_tab_rows = cap
        g_qsa_tab_rot = rot
        g_qsa_tab_rope = rope
        g_qsa_tab_builds++
    }
    return (bcos = g_qsa_tab_cos, bsin = g_qsa_tab_sin, crow = crow)
}

//! the rope table released with the device's other buffers; the next ask builds it
def private qsa_rope_tab_release {
    if (g_qsa_tab_cos != null) {
        metal_release(g_qsa_tab_cos)
        metal_release(g_qsa_tab_sin)
    }
    g_qsa_tab_cos = null
    g_qsa_tab_sin = null
    g_qsa_tab_rows = 0l
}

// ===== deltanet recurrent state — per-session GPU S + conv state =====

[arch(at="../ARCHITECTURE_GPU_MTP.md#dn-slot-pool")]
struct DnSlot {
    uid : uint64
    base : uint64                       //! its arena byte offset: the state area of its session's slice (`KvRegion.dnoff`)
    shape : DnSliceShape                //! its slice's state area: a region's bytes, the conv history's offset in one, the ring, the checkpoint rows, the precision
    regions : int64
    cur : int64                         // live region index
    pos : int64                         // next position the GPU state expects (forward-only)
    tick : int64
    pinned : bool                       //! a live device-home session's: no other session takes the slot
    ckpt_pos : int64[RDEC_DN_SNAPS]     //! the position each checkpoint row holds the state at, 0 = none
    ckpt_used : int64[RDEC_DN_SNAPS]    //! `g_tick` at the row's last save or load: the least recent gives way
}
var @scratch g_dn_slots : table<uint64; DnSlot>   // per-session; hot [] after key_exists is a hit
var private g_dn_parked : table<int64; DnSlot>      //! a parked claim's state, beside its K/V slice in `g_parked`
var g_dn_pool_epoch = 0l   //! bumps when the arena the slots sit in moves - a step encoded over the old buffer is stale
var private g_dn_ckpt_copies = 0l
var private g_dn_step_half = false   //! the state element of the slots the step in hand prepared: one model's step binds one

//! the step in hand's state planes hold half floats: the recurrent stamps it binds are the `_st16` ones
def dn_step_state_half() : bool => g_dn_step_half

//! a state element's bytes in the step in hand's slots - what a state offset in the group table counts in
def dn_step_state_elem() : uint64 => uint64(rdec_dn_state_elem_bytes(g_dn_step_half))

var private g_dn_half_of : table<uint64; bool>   //! each loaded model's (`model_planes_key`) state precision, read once a load

//! Whether a load of `t` keeps its recurrent state as halves on this home: the precision asked (`set_recurrent_state`), read
//! once a load - at the first recurrent step over the model - so naming another under live sessions moves no slot
def dn_state_half(t : Model) : bool {
    let weights = model_planes_key(t)
    if (!key_exists(g_dn_half_of, weights)) {
        dn_state_half_read(t, weights)
    }
    return g_dn_half_of?[weights] ?? false
}

//! the load's precision read, kept under `weights` and said
[cold_path]   // once a load
def private dn_state_half_read(t : Model; weights : uint64) {
    let half = dn_state_f16_for(t, true)
    g_dn_half_of |> insert(weights, half)
    if (half) {
        to_log(LOG_INFO, "dasLLAMA metal: the recurrent state is half floats on the device (set_recurrent_state, the server's recurrent_state; `f32` keeps floats)\n")
    } else {
        dn_state_f32_say(t, "dasLLAMA metal", "Metal")
    }
}

def private dn_state_half_forget {
    g_dn_half_of |> clear()
}

//! every slot carries three regions: a step that must not touch the live state - a verify's shadow, the greedy chain's next
//! step - reads one and writes the next, and the chain's second step in flight writes a third while the first is unverified
let DN_REGIONS = 3l

//! the region a step reading `region` writes
def dn_region_next(region : int64) : int64 => (region + 1l) % DN_REGIONS

var private g_dn_owed = false                    //! a landed verify owes a slot its kept rows' fold
var private g_dn_owed_settle : function<void>

//! Subscribe the decode driver's settle of the fold a slot is owed (`dn_slot_owes`).
def register_dn_owed_settle(f : function<void>) {
    g_dn_owed_settle = f
}

//! A slot's stored state stands short of its position by rows a verify's tape holds (true), or none does: while one does,
//! every reader of a slot's region settles the fold first.
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#mtp-dn-fold")]
def dn_slot_owes(on : bool) {
    g_dn_owed = on
}

def private dn_owed_settle {
    if (g_dn_owed) {
        invoke(g_dn_owed_settle)
    }
}

//! `uid`'s slot is resident at `pos` with both regions - asked without settling a fold it is owed
def dn_slot_resident_at(uid : uint64; pos : int64) : bool {
    return false if (!key_exists(g_dn_slots, uid))
    let mr = g_dn_slots[uid]
    return mr.pos == pos && mr.regions == DN_REGIONS
}

//! the live region of `uid`'s resident slot - asked without settling a fold it is owed
def dn_slot_cur(uid : uint64) : int64 => g_dn_slots[uid].cur

//! the region `uid`'s slot holds live, and its state and history bases in the pool for region `region`
def dn_slot_region_offs(uid : uint64; region : int64) : tuple<state_off : uint64; conv_off : uint64> {
    let mr = g_dn_slots[uid]
    let base = dn_slot_base(mr) + uint64(region) * mr.shape.rb
    return (state_off = base, conv_off = base + mr.shape.conv_off)
}

//! the n-gram ring's base in the pool for `uid`'s slot: past its regions, where `dn_slot_prepare` places it
def dn_slot_ple_off(uid : uint64) : uint64 {
    let mr = g_dn_slots[uid]
    return dn_slot_base(mr) + mr.shape.rb * uint64(mr.regions)
}

//! `uid`'s live region, while its slot is resident at `pos` with both regions; -1 otherwise
def dn_slot_cur_at(uid : uint64; pos : int64) : int64 {
    dn_owed_settle()
    return dn_slot_resident_at(uid, pos) ? dn_slot_cur(uid) : -1l
}

//! the step that wrote region `region` landed: the region is live, the region at `pos`
def dn_slot_land(uid : uint64; region : int64; pos : int64) {
    if (key_exists(g_dn_slots, uid)) {
        g_dn_slots[uid].cur = region
        g_dn_slots[uid].pos = pos
    }
}

//! the buffer every slot's offsets index: the K/V arena, whose slices carry their recurrent state
def dn_pool_buffer() : MetalBuffer? => g_arena

//! `uid`'s recurrent state is held for it on the device
def dn_slot_holds(uid : uint64) : bool => key_exists(g_dn_slots, uid)

//! Test witness: `uid`'s recurrent state and its checkpoint rows sit in the state area of `uid`'s own K/V slice
def public metal_dn_in_slice_(uid : uint64) : bool {
    return false if (!key_exists(g_dn_slots, uid) || !key_exists(g_kv_regions, uid))
    let mr = g_dn_slots[uid]
    let kv = g_kv_regions[uid]
    return mr.base == kv.dnoff && dn_ckpt_row_off(mr, mr.shape.snaps) <= kv.koff + kv.bytes
}

//! the checkpoint rows saved or loaded on the device since the process started
def dn_ckpt_copies() : int64 => g_dn_ckpt_copies

def private dn_slot_base(mr : DnSlot) : uint64 => mr.base

def private dn_slot_dev(mr : DnSlot) : uint8? {
    unsafe {
        return reinterpret<uint8?>(metal_buffer_contents(g_arena)) + dn_slot_base(mr)
    }
}

//! every step that may still write a recurrent slot landed or retired - the arena moving, a slot changing hands, the host writing one
[cold_path]
def private dn_slot_quiesce {
    kv_region_quiesce()
}

//! Drops `uid`'s slot: its slice holds no state the session steps on.
def dn_slot_drop(uid : uint64) {
    g_dn_slots |> erase(uid)
}

//! a model swap gives back every parked slice and state: their rows are the going model's, and no claim outlives them
[cold_path]
def private parked_drop_all {
    return if (empty(g_parked) && empty(g_dn_parked))
    kv_region_quiesce()
    dn_slot_quiesce()
    for (mr in values(g_parked)) {
        kv_region_release(mr)
    }
    g_parked |> clear()
    delete g_dn_parked
}

[init]
def private dn_pool_reload_register {
    register_reload_prep(@@parked_drop_all)
    register_reload_prep(@@prefix_copies_forget)
    register_reload_prep(@@dn_state_half_forget)
    register_reload_prep(@@qsa_decline_forget)
}

//! `uid`'s slot is resident at `pos`
def dn_slot_at(uid : uint64; pos : int64) : bool => key_exists(g_dn_slots, uid) && g_dn_slots[uid].pos == pos

//! `uid`'s live state base in the pool while its slot stands resident at `pos`, else ~0
def dn_slot_live_off(uid : uint64; pos : int64) : uint64 {
    dn_owed_settle()
    return ~0ul if (!key_exists(g_dn_slots, uid) || g_dn_slots[uid].pos != pos)
    let mr = g_dn_slots[uid]
    return dn_slot_base(mr) + uint64(mr.cur) * mr.shape.rb
}

def private dn_span_copy(var host : array<float>; var dev : uint8?; to_host : bool) {
    return if (empty(host))
    unsafe {
        if (to_host) {
            memcpy(addr<void?>(host[0]), reinterpret<void?>(dev), long_length(host) * 4l)
        } else {
            memcpy(reinterpret<void?>(dev), addr<void?>(host[0]), long_length(host) * 4l)
        }
    }
}

//! The recurrent state, conv history and n-gram ring host arrays against their float device copies at `state_dev`, `conv_dev`
//! and `ring_dev`: device to host under `to_host`, host to device otherwise; an empty array copies nothing.
def dn_spans_copy(var state, conv, ring : array<float>; var state_dev, conv_dev, ring_dev : uint8?; to_host : bool) {
    dn_span_copy(state, state_dev, to_host)
    dn_spans_copy(conv, ring, conv_dev, ring_dev, to_host)
}

def dn_spans_copy(var conv, ring : array<float>; var conv_dev, ring_dev : uint8?; to_host : bool) {
    dn_span_copy(conv, conv_dev, to_host)
    dn_span_copy(ring, ring_dev, to_host)
}

//! The host's f32 state against a slot's state plane at `dev`, which holds halves under `half`: the slot's elements widen
//! into the host under `to_host`, the host's narrow into the slot otherwise.
def private dn_state_span_copy(var host : array<float>; var dev : uint8?; half, to_host : bool) {
    if (!half) {
        dn_span_copy(host, dev, to_host)
        return
    }
    return if (empty(host))
    unsafe {
        if (to_host) {
            cvt_f16_to_f32(addr(host[0]), reinterpret<uint16?>(dev), long_length(host))
        } else {
            cvt_f32_to_f16(reinterpret<uint16?>(dev), addr(host[0]), long_length(host))
        }
    }
}

//! The session's host state and conv arrays against the slot's region `region`, and the n-gram ring against
//! its one copy past the regions: slot to host under `to_host`, host to slot otherwise.
def private dn_slot_copy(var s : Session; mr : DnSlot; region : int64; to_host : bool) {
    var dev = dn_slot_dev(mr)
    let base = uint64(region) * mr.shape.rb
    unsafe {
        dn_state_span_copy(s.dn_state, dev + base, mr.shape.half, to_host)
        dn_spans_copy(s.dn_conv_state, s.ple_conv_hist, dev + base + mr.shape.conv_off, dev + mr.shape.rb * uint64(mr.regions), to_host)
    }
}


[cold_path]
def private dn_slice_shape_panic(dn : DnSliceShape; rb, ring : uint64; half : bool) {
    panic("dasLLAMA metal: a session's recurrent state ({rb} bytes a copy, a {ring}-byte ring, half {half}) is not the shape its K/V slice was cut for ({dn.rb} bytes, {dn.ring}, half {dn.half}) - the slice was cut under another precision or model")
}

//! A region is [state planes][conv planes]; the n-gram PLE conv ring sits ONCE past every region - it rides
//! the recurrent slot because it is the same kind of state (forward-only, per session, synced from the CPU
//! prefix), but the verify's shadow flip must never retire it: its rows land only for committed positions
def dn_slot_prepare(t : Model; var s : Session; pos : int64; joint : bool = false) : tuple<ok : bool; buf : MetalBuffer?; state_off : uint64; conv_off : uint64; state_alt : uint64; conv_alt : uint64; ple_off : uint64> {
    dn_owed_settle()
    let regions = DN_REGIONS
    let have = key_exists(g_dn_slots, s.uid)
    let half = have ? g_dn_slots[s.uid].shape.half : dn_state_half(t)   //! a held slot steps on the precision it was cut in
    let sbytes = uint64(long_length(s.dn_state) * rdec_dn_state_elem_bytes(half))
    let cbytes = uint64(long_length(s.dn_conv_state)) * 4ul
    let pbytes = uint64(long_length(s.ple_conv_hist)) * 4ul
    let rb = sbytes + cbytes
    if (sbytes == 0ul) {
        return (ok = false, buf = null, state_off = 0ul, conv_off = 0ul, state_alt = 0ul, conv_alt = 0ul, ple_off = 0ul)
    }
    if (!joint) {
        g_kv_region_cmd_tick = g_tick
    }
    let cpu_prefix = s.dn_pos == pos
    if (!have && pos != 0l && !cpu_prefix) {
        return (ok = false, buf = null, state_off = 0ul, conv_off = 0ul, state_alt = 0ul, conv_alt = 0ul, ple_off = 0ul)
    }
    if (!have) {
        if (!key_exists(g_kv_regions, s.uid)) {   //! the state lives in the session's slice: a state asked ahead of its K/V cuts the slice
            kv_region_bind(t, s)
        }
        let dn = g_kv_regions[s.uid].dn
        if (dn.rb != rb || dn.ring != pbytes || dn.half != half) {
            dn_slice_shape_panic(dn, rb, pbytes, half)
        }
        g_dn_slots[s.uid] = DnSlot(uid = s.uid, base = g_kv_regions[s.uid].dnoff, shape = dn, regions = regions, cur = 0l, pos = -1l,
            pinned = s.kv_pinned)
    }
    g_dn_step_half = half
    if (pos == 0l || g_dn_slots[s.uid].pos != pos) {
        dn_slot_quiesce()   //! the host writes the slot below: no step encoded ahead may still write any region
    }
    if (pos == 0l) {
        // fresh conversation: zero every region (dn_reset's GPU half). Safe on unified memory —
        // no step of this session is in flight at pos 0 (spec is clipped for recurrent models)
        let live = int(g_dn_slots[s.uid].shape.live)
        unsafe {
            memset8(dn_slot_dev(g_dn_slots[s.uid]), 0u8, live)
        }
        g_dn_slots[s.uid].cur = 0l
        g_dn_slots[s.uid].pos = 0l
        dn_ckpt_keep(g_dn_slots[s.uid], 0l)
    } elif (g_dn_slots[s.uid].pos != pos) {
        if (!cpu_prefix) {
            return (ok = false, buf = null, state_off = 0ul, conv_off = 0ul, state_alt = 0ul, conv_alt = 0ul, ple_off = 0ul)
        }
        // the CPU ran positions [0, pos) — its state is the source of truth; sync it into region 0
        dn_slot_copy(s, g_dn_slots[s.uid], 0l, false)
        g_dn_slots[s.uid].cur = 0l
        g_dn_slots[s.uid].pos = pos
        dn_ckpt_keep(g_dn_slots[s.uid], pos)
    }
    g_tick++
    g_dn_slots[s.uid].tick = g_tick
    g_kv_regions[s.uid].tick = g_tick   //! the slice the state sits in is the command's too: a session the command binds next takes neither
    let mr = g_dn_slots[s.uid]   // cheap copy — one lookup per statement (table re-hash safety)
    let sb = dn_slot_base(mr)
    let base = sb + uint64(mr.cur) * mr.shape.rb
    let alt = sb + uint64(dn_region_next(mr.cur)) * mr.shape.rb
    return (ok = true, buf = g_arena, state_off = base, conv_off = base + mr.shape.conv_off,
        state_alt = alt, conv_alt = alt + mr.shape.conv_off, ple_off = sb + mr.shape.rb * uint64(mr.regions))
}

//! the slot's live region into the session's host arrays, `dn_pos` the slot's position: the host
//! copy is what a snapshot reads, and the Metal drivers leave it where the session started
def private dn_slot_to_host(var s : Session) {
    dn_owed_settle()
    return if (!key_exists(g_dn_slots, s.uid))
    let mr = g_dn_slots[s.uid]
    if (mr.pos < 0l || mr.pos == s.dn_pos) {
        return
    }
    dn_slot_copy(s, mr, mr.cur, true)
    s.dn_pos = mr.pos
}

//! A released session's slot leaves: no step reads it again, and it is the next session's.
[cold_path]   // a session's release
def private dn_slot_released(uid : uint64) {
    if (key_exists(g_dn_slots, uid)) {
        dn_slot_quiesce()   //! a step encoded ahead may still write the slot the next session takes
    }
    dn_slot_drop(uid)
}

[init]
def private dn_slot_host_sync_register {
    register_dn_host_sync(@@dn_slot_to_host)
    register_session_release_listener(@@dn_slot_released)
}

//! the checkpoint rows of `mr` at or under `pos` stay: the ones past it hold a history the state no longer follows
def private dn_ckpt_keep(var mr : DnSlot&; pos : int64) {
    for (p in mr.ckpt_pos) {
        if (p > pos) {
            p = 0l
        }
    }
}

//! the checkpoint row of `mr` that holds position `pos`, -1 where none does
def private dn_ckpt_at(mr : DnSlot; pos : int64) : int {
    for (p, i in mr.ckpt_pos, count()) {
        return i if (pos > 0l && p == pos)
    }
    return -1
}

//! Checkpoint row `row` of `mr`'s slot against its state on the device, a row the live region and the n-gram ring: the live
//! region and ring into the row under `save`, the row into region 0 and the ring otherwise. The copy is the device's own.
[cold_path, arch(at="../ARCHITECTURE_GPU_MTP.md#dn-slot-pool"), arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#metal-kv-arena-bytes")]
def private dn_ckpt_copy(mr : DnSlot; row : int; save : bool) {
    dn_slot_quiesce()   //! no step in flight writes the region the copy reads or the one it writes
    let rb = mr.shape.rb
    let ring = mr.shape.ring
    let slot = dn_slot_base(mr)
    let live = slot + uint64(save ? mr.cur : 0l) * rb
    let kept = dn_ckpt_row_off(mr, row)
    let ring_at = slot + rb * uint64(mr.regions)
    g_copy_spans |> clear()
    if (save) {
        g_copy_spans |> push(DeviceCopy(src = g_arena, soff = live, dst = g_arena, doff = kept, bytes = rb))
    } else {
        g_copy_spans |> push(DeviceCopy(src = g_arena, soff = kept, dst = g_arena, doff = live, bytes = rb))
    }
    if (ring > 0ul && save) {
        g_copy_spans |> push(DeviceCopy(src = g_arena, soff = ring_at, dst = g_arena, doff = kept + rb, bytes = ring))
    } elif (ring > 0ul) {
        g_copy_spans |> push(DeviceCopy(src = g_arena, soff = kept + rb, dst = g_arena, doff = ring_at, bytes = ring))
    }
    invoke(g_device_copy, g_copy_spans)
    g_copy_spans |> clear()
    g_dn_ckpt_copies++
}

//! `DeviceHomeSeat.checkpoint`: live `s`'s recurrent state at its position kept in a checkpoint row of its slot, the least
//! recently touched row giving way; false where `s` holds no state past position 0
[cold_path]
def private metal_kv_checkpoint(s : Session) : bool {
    dn_owed_settle()
    return false if (!key_exists(g_dn_slots, s.uid) || g_dn_slots[s.uid].pos <= 0l)
    var mr & = unsafe(g_dn_slots[s.uid])
    var row = dn_ckpt_at(mr, mr.pos)
    if (row < 0) {
        row = 0
        for (i in range(mr.shape.snaps)) {   //! the rows its slice keeps
            let p = mr.ckpt_pos[i]
            if (p == 0l || (mr.ckpt_pos[row] != 0l && mr.ckpt_used[i] < mr.ckpt_used[row])) {
                row = i
            }
            break if (p == 0l)
        }
    }
    dn_ckpt_copy(mr, row, true)
    mr.ckpt_pos[row] = mr.pos
    mr.ckpt_used[row] = ++g_tick
    return true
}

def private metal_kv_checkpoints(claim : int64) : array<int64> {
    var out : array<int64>
    let held = dn_claim_slot(claim)
    return <- out if (!held.found)
    let mr = held.mr
    for (p in mr.ckpt_pos) {
        if (p > 0l) {
            out |> push(p)
        }
    }
    return <- out
}

//! `DeviceHomeSeat.parked_pos`: the position parked `claim`'s recurrent state stands at, 0 where it holds none
def private metal_kv_parked_pos(claim : int64) : int64 => key_exists(g_dn_parked, claim) ? g_dn_parked[claim].pos : 0l

//! The recurrent state `mr` holds at `at` - its live region where it stands there, else its checkpoint row at `at` - copied
//! off the device into `into` (moved in) shaped as `like`; position -1 where neither holds `at`
[cold_path]
def private dn_slot_snapshot(mr : DnSlot; at : int64; like : Session; var into : DnSnapshot) : DnSnapshot {
    var snap <- into
    let row = mr.pos == at ? -1 : dn_ckpt_at(mr, at)
    if (at <= 0l || (mr.pos != at && row < 0)) {
        delete snap
        return <- DnSnapshot(pos = -1l)
    }
    dn_slot_quiesce()   //! no step in flight still writes the state the host reads
    let rb = mr.shape.rb
    snap.state |> reserve(long_length(like.dn_state))
    snap.state |> resize(long_length(like.dn_state))
    snap.conv |> reserve(long_length(like.dn_conv_state))
    snap.conv |> resize(long_length(like.dn_conv_state))
    snap.ple_hist |> reserve(long_length(like.ple_conv_hist))
    snap.ple_hist |> resize(long_length(like.ple_conv_hist))
    snap.ple_prev |> clear()
    snap.mtp_h |> clear()
    unsafe {
        var base = dn_slot_dev(mr) + uint64(mr.cur) * rb
        var ringp = dn_slot_dev(mr) + rb * uint64(mr.regions)
        if (row >= 0) {
            base = reinterpret<uint8?>(metal_buffer_contents(g_arena)) + dn_ckpt_row_off(mr, row)
            ringp = base + rb
        }
        dn_state_span_copy(snap.state, base, mr.shape.half, true)
        dn_spans_copy(snap.conv, snap.ple_hist, base + mr.shape.conv_off, ringp, true)
    }
    snap.pos = at
    return <- snap
}

//! `DeviceHomeSeat.snapshot`: live `s`'s recurrent state at `at`, its n-gram id window with it
[cold_path]
def private metal_kv_snapshot(var s : Session; at : int64; var into : DnSnapshot) : DnSnapshot {
    dn_owed_settle()
    if (!key_exists(g_dn_slots, s.uid)) {
        delete into
        return <- DnSnapshot(pos = -1l)
    }
    let mr = g_dn_slots[s.uid]
    var snap <- dn_slot_snapshot(mr, at, s, into)
    if (snap.pos == at) {
        snap.ple_prev := s.ple_prev
        if (s.mtp_h_pos1 == at) {   //! the draft head's carry stands at the state's position: it rides the snapshot
            snap.mtp_h := s.mtp_h
        }
    }
    return <- snap
}

//! `DeviceHomeSeat.parked_snapshot`: parked `claim`'s recurrent state at `at`, shaped as `like`
[cold_path]
def private metal_kv_parked_snapshot(claim, at : int64; like : Session; var into : DnSnapshot) : DnSnapshot {
    if (!key_exists(g_dn_parked, claim)) {
        delete into
        return <- DnSnapshot(pos = -1l)
    }
    let mr = g_dn_parked[claim]
    return <- dn_slot_snapshot(mr, at, like, into)
}

//! the recurrent slot a live (`claim` a session's) or parked claim holds; `found` false where neither does
def private dn_claim_slot(claim : int64) : tuple<found : bool; mr : DnSlot> {
    let uid = uint64(-claim)
    return (found = true, mr = g_dn_slots[uid]) if (claim < 0l && key_exists(g_dn_slots, uid))
    return (found = true, mr = g_dn_parked[claim]) if (key_exists(g_dn_parked, claim))
    return (found = false, mr = DnSlot())
}

//! the arena byte offset of checkpoint row `row` of `mr`'s slot: behind the slot in its slice, a row a region and the n-gram ring
def private dn_ckpt_row_off(mr : DnSlot; row : int) : uint64
    => mr.base + mr.shape.live + uint64(row) * (mr.shape.rb + mr.shape.ring)

//! the slot, live or parked, holding `claim`'s state at `npos`, and the checkpoint row holding it (-1: the live region); `found` false where none does
def private dn_state_source(claim, npos : int64) : tuple<found : bool; slot : DnSlot; row : int> {
    let held = dn_claim_slot(claim)
    return (found = false, slot = DnSlot(), row = -1) if (!held.found)
    let mr = held.mr
    let row = mr.pos == npos ? -1 : dn_ckpt_at(mr, npos)
    return (found = mr.pos == npos || row >= 0, slot = mr, row = row)
}

[cold_path, arch(at="../ARCHITECTURE_GPU_MTP.md#dn-slot-pool")]
def private dn_slot_copy_in(s : Session; src : DnSlot; row : int; npos : int64) {
    let dst = g_kv_regions[s.uid]
    let mr = DnSlot(uid = s.uid, base = dst.dnoff, shape = dst.dn, regions = src.regions, cur = 0l, pos = npos, pinned = s.kv_pinned,
        tick = ++g_tick)
    let rb = src.shape.rb
    let ring = src.shape.ring
    let to = dn_slot_base(mr)
    let ring_to = to + rb * uint64(mr.regions)
    g_copy_spans |> clear()
    if (row >= 0) {
        let kept = dn_ckpt_row_off(src, row)
        g_copy_spans |> push(DeviceCopy(src = g_arena, soff = kept, dst = g_arena, doff = to, bytes = rb))
        if (ring > 0ul) {
            g_copy_spans |> push(DeviceCopy(src = g_arena, soff = kept + rb, dst = g_arena, doff = ring_to, bytes = ring))
        }
    } else {
        let from = dn_slot_base(src)
        g_copy_spans |> push(DeviceCopy(src = g_arena, soff = from + uint64(src.cur) * rb, dst = g_arena, doff = to, bytes = rb))
        if (ring > 0ul) {
            g_copy_spans |> push(DeviceCopy(src = g_arena, soff = from + rb * uint64(src.regions), dst = g_arena, doff = ring_to, bytes = ring))
        }
    }
    invoke(g_device_copy, g_copy_spans)
    g_copy_spans |> clear()
    g_dn_ckpt_copies++
    g_dn_slots[s.uid] = mr
}

//! a parked session's state leaves its uid for `claim`, beside its K/V slice
def private dn_slot_park(uid : uint64; claim : int64) {
    dn_owed_settle()
    return if (!key_exists(g_dn_slots, uid))
    var mr = g_dn_slots[uid]
    g_dn_slots |> erase(uid)
    mr.pinned = false
    g_dn_parked[claim] = mr
}

//! parked `claim`'s state stands at `npos`: where it was parked, or at one of its checkpoint rows
def private dn_parked_stands(claim, npos : int64) : bool => key_exists(g_dn_parked, claim) && dn_state_source(claim, npos).found

//! parked `claim`'s state becomes fresh session `s`'s at `npos` (`dn_parked_stands`): a checkpoint row's is copied into the
//! live region on the device, and the rows past `npos` drop
[cold_path]
def private dn_slot_adopt(s : Session; claim, npos : int64) {
    var mr = g_dn_parked[claim]
    g_dn_parked |> erase(claim)
    if (mr.pos != npos) {
        let row = dn_ckpt_at(mr, npos)
        dn_ckpt_copy(mr, row, false)
        mr.ckpt_used[row] = ++g_tick
        mr.cur = 0l
        mr.pos = npos
    }
    dn_ckpt_keep(mr, npos)
    mr.uid = s.uid
    mr.pinned = s.kv_pinned
    mr.tick = ++g_tick
    g_dn_slots[s.uid] = mr
}

// the step served and its command buffer completed — the GPU state now holds position pos's update
def dn_slot_advance(uid : uint64; pos : int64) {
    if (key_exists(g_dn_slots, uid)) {
        let p0 = g_dn_slots[uid].pos
        g_dn_slots[uid].pos = max(p0, pos + 1l)
    }
}

//! the live region's position moved with no flip: a reject's replay rewrote the live region in place for a shorter accept
def dn_slot_set_pos(uid : uint64; pos : int64) {
    if (key_exists(g_dn_slots, uid)) {
        g_dn_slots[uid].pos = pos
    }
}

// MTP verify reject: the shadow region holds the post-row0 state — make it live (zero copies)
def dn_slot_flip(uid : uint64; pos : int64) {
    if (key_exists(g_dn_slots, uid)) {
        let cur = g_dn_slots[uid].cur
        g_dn_slots[uid].cur = dn_region_next(cur)
        g_dn_slots[uid].pos = pos
    }
}

let TQ4_SIGNS_MAX_HS = 512l   //! the widest head the tq4 kernels take (their FWHT buffer); a narrower head reads the prefix

[cold_path]   // one-time: fills the FWHT sign table on first touch
def private signs_buffer_build() {
    var signs : array<float>
    tq4_fill_signs(signs, TQ4_SIGNS_MAX_HS)
    let nbytes = uint64(TQ4_SIGNS_MAX_HS * 4l)
    g_signs = metal_new_buffer(g_dev, nbytes)
    unsafe {
        memcpy(metal_buffer_contents(g_signs), addr < void? >(signs[0]), nbytes)
    }
    delete signs
}

def signs_buffer() : MetalBuffer? {
    if (g_signs == null) {
        signs_buffer_build()
    }
    return g_signs
}

// tq4-region rope+store: one threadgroup per head (the FWHT spans it); region rows bind twice
// each (half-scale + byte views at the same row offset)

// one MoE weight stack's (fmt, offset) serve check: base offset = the format's BIND alignment
// (q8/k4/k5 %256, k6's d-plane pair %512); per-expert stride = the in-kernel index unit



// ===== the range tracker (the dispatch port; since P3 the batch rail's only hazard system) =====
// exact (buffer, off, len) ranges over mutable FRAME buffers
// only; armed only while the single-stream concurrent encoder builds (others no-op the staging)

struct MemRange {
    buf : uint64    // intptr of the MetalBuffer handle (arena/pool handles are load-stable)
    p0 : uint64
    p1 : uint64
    dst : bool
}

let HZ_WHOLE = 0xFFFFFFFFFFFFFFFFul   // whole-buffer p1 — for binds whose span lives in a uniform

var g_hz_on = false                 // gating armed for the encoder being built
var g_hz_paranoid = false           // DASLLAMA_METAL_HAZARD_PARANOID: barrier every dispatch
var private g_pipe_debug = false    // DASLLAMA_METAL_PIPE_DEBUG, resolved once — the read sits in the per-step path
var g_hz_strict = false             // DASLLAMA_METAL_HAZARD_STRICT: undeclared dispatch panics
var g_hz_dirty = false              // an undeclared dispatch ran — the next gate must barrier
var @scratch g_hz_stage : array<MemRange>    // the next dispatch's declared ranges (clear()-recycled)
var @scratch g_hz_pend : array<MemRange>     // unbarriered ranges live on the encoder (clear()-recycled)
var g_hz_barriers = 0l              // lifetime barrier count (chase prints the per-step delta)
var g_hz_gated = 0l                 // lifetime gated dispatches — the coverage check's twin
var g_hz_undeclared = 0l            // conservative fallbacks taken (0 once migration completes)
var g_hz_cover_warned = false
var g_hz_g0 = 0l                    // g_hz_gated at the last hz_arm — per-encoder dispatch index

var private g_ka_block : MetalBuffer?   //! the device block an encode's kargs bind from (`kargs_block_begin`); null = inline bytes
var private g_ka_rec : uint8?           //! the host block the same kargs' bytes are recorded into
var private g_ka_cap = 0ul
var private g_ka_off = 0ul
var private g_ka_dry = false            //! the encode issues nothing: its kargs are recorded and its shape is summed
var private g_ka_sum = 0ul              //! the encode's shape: its pipelines, bound buffers with their offsets, kargs sizes and grids
var private g_ka_fits = true

def hz_read(b : MetalBuffer?; off, len : uint64) {
    if ((g_hz_on || g_gr_on) && b != null) {
        g_hz_stage |> push(MemRange(buf = intptr(b), p0 = off, p1 = off + len, dst = false))
    }
}

def hz_read(b : MetalBuffer?) {
    if ((g_hz_on || g_gr_on) && b != null) {
        g_hz_stage |> push(MemRange(buf = intptr(b), p0 = 0ul, p1 = HZ_WHOLE, dst = false))
    }
}

def hz_write(b : MetalBuffer?; off, len : uint64) {
    if ((g_hz_on || g_gr_on) && b != null) {
        g_hz_stage |> push(MemRange(buf = intptr(b), p0 = off, p1 = off + len, dst = true))
    }
}

def hz_write(b : MetalBuffer?) {
    if ((g_hz_on || g_gr_on) && b != null) {
        g_hz_stage |> push(MemRange(buf = intptr(b), p0 = 0ul, p1 = HZ_WHOLE, dst = true))
    }
}

// the per-dispatch gate: barrier + reset only when this dispatch's staged ranges conflict with
// the live set (any overlap involving a write) — then the staged set joins the live set
def hz_gate(enc : MetalComputeEncoder?) {
    // capture mode outranks an armed oracle: kn_dispatch consumes the staged ranges into the
    // node — gating here would eat them (leaving every captured node "undeclared")
    if (g_gr_on || !g_hz_on) {
        return
    }
    if (!g_ka_dry) {
        g_hz_gated++
    }
    if (empty(g_hz_stage)) {
        // undeclared dispatch: serial semantics — barrier before it, and dirty forces one after
        if (g_hz_strict) {
            panic("dasLLAMA metal: undeclared dispatch under DASLLAMA_METAL_HAZARD_STRICT (gated #{g_hz_gated - g_hz_g0} on this encoder)")
        }
        g_hz_undeclared++
        if (g_hz_dirty || !empty(g_hz_pend)) {
            if (!g_ka_dry) {
                metal_memory_barrier(enc)
                g_hz_barriers++
            }
            g_hz_pend |> clear()
        }
        g_hz_dirty = true
        return
    }
    var bar = g_hz_dirty || (g_hz_paranoid && !empty(g_hz_pend))
    if (!bar) {
        for (s in g_hz_stage) {
            for (p in g_hz_pend) {
                if ((p.dst || s.dst) && s.buf == p.buf && s.p0 < p.p1 && p.p0 < s.p1) {
                    bar = true
                    break
                }
            }
            break if (bar)
        }
    }
    if (bar) {
        if (!g_ka_dry) {
            metal_memory_barrier(enc)
            g_hz_barriers++
        }
        g_hz_pend |> clear()
    }
    g_hz_dirty = false
    g_hz_pend |> push_from(g_hz_stage)
    g_hz_stage |> clear()
}

// arm/disarm around one encoder's build; lifetime counters survive
def hz_arm(on : bool) {
    g_hz_on = on
    g_hz_stage |> clear()
    g_hz_pend |> clear()
    g_hz_dirty = false
    g_hz_g0 = g_hz_gated   // per-encoder base — the strict panic names the offender by index
}

// ===== the step graph (the dispatch port, session 2) =====
// Graph mode: the kn_* twins RECORD each dispatch as a KNode; graph_flush replays in schedule
// order with the hz oracle deriving barriers — a schedule can only change speed, not correctness.

struct KNode {
    pso : MetalComputePipeline?
    grid : uint3
    tg : uint3
    tgmem : uint64   // threadgroup memory bytes at index 0 (0 = none)
    bind0 : int      // g_gr_binds slice
    nbind : int
    range0 : int     // g_gr_ranges slice (the hz declarations)
    nrange : int
}

// One bind: either a buffer at `off`, or — when `nbytes` > 0 — inline kargs bytes living at
// `off` in the capture's byte pool. The kargs a caller hands over is a stack local that is gone
// by replay time, so capture COPIES it.
struct KBind {
    buf : MetalBuffer?
    off : uint64
    slot : int
    nbytes : uint64
}

var g_gr_on = false
var @pool g_gr_nodes : array<KNode>      // capture-rail arrays: filled across the kn_* calls from gr_arm, read by graph_flush
var @pool g_gr_binds : array<KBind>
var @pool g_gr_bytes : array<uint8>      // inline-kargs pool; KBind.off indexes it when nbytes > 0
var @pool g_gr_ranges : array<MemRange>
var g_gr_open = false            // a node is being built (kn_pipeline .. kn_dispatch)

// ===== the per-kernel dispatch counts: a cell's witness that its steps ran on a named stamp =====
// Dispatches count under the PSO pointer; compile_pso registers pointer -> MSL entry name, and
// releases FOLD live counts into names first (PSO pointers recycle across shutdown/reinit).
var @scratch g_kcov : table<uint64; int64>          // pso pointer -> dispatches since last fold
var @scratch g_kcov_names : table<uint64; string>   // pso pointer -> MSL entry name
var @scratch g_kcov_folded : table<string; int64>   // survives PSO release cycles

def kcov_register(pso : MetalComputePipeline?; entry : string) {
    g_kcov_names[intptr(pso)] = entry
}

[cold_path]   // shutdown/release only — live pointer counts fold into names before reuse
def kcov_fold {
    for (k, n in keys(g_kcov), values(g_kcov)) {
        g_kcov_folded[g_kcov_names?[k] ?? "pso_{k}"] += n
    }
    g_kcov |> clear()
}

//! Per-kernel dispatch counts (name -> count) since process start or the last reset — every
//! COMPILED kernel appears, so a 0 row is "compiled but never dispatched" (the coverage census).
def public metal_kernel_coverage() : table<string; int64> {
    var out : table<string; int64>
    for (name, k in values(g_kcov_names), keys(g_kcov_names)) {
        out[name] += g_kcov?[k] ?? 0l
    }
    for (name, n in keys(g_kcov_folded), values(g_kcov_folded)) {
        out[name] += n
    }
    return <- out
}

//! One kernel's dispatch count under its census name since the last reset. A name no compiled kernel carries panics,
//! so a misspelt key cannot read as a zero count.
def public metal_kernel_coverage_of(kernel : string) : int64 {
    var inscope cov <- metal_kernel_coverage()
    if (!key_exists(cov, kernel)) {
        panic("dasLLAMA metal: no compiled kernel named '{kernel}' in the coverage census")
    }
    return cov?[kernel] ?? 0l
}

//! The census's dispatched kernels in name order: every kernel counted above zero since the last reset, with its count
def public metal_kernel_coverage_served() : array<tuple<name : string; n : int64>> {
    var inscope cov <- metal_kernel_coverage()
    var inscope names <- [for (k, v in keys(cov), values(cov)); k; where v > 0l]
    sort(names)
    return <- [for (k in names); (name = k, n = cov?[k] ?? 0l)]
}

def public metal_kernel_coverage_reset {
    g_kcov |> clear()
    g_kcov_folded |> clear()
}

var private g_kskip_hit = false   //! the pipeline last set is one DASLLAMA_METAL_KERNEL_SKIP names: its dispatch is not issued

let KARGS_BLOCK_ALIGN = 16ul   //! a kargs struct's stride in a block

//! The encode from here to `kargs_block_end` binds every kargs struct from `blk` at a running offset in place of inline bytes
//! and records the struct's bytes at the same offset of `rec` (`cap` bytes each); `dry` records and sums the shape with nothing
//! issued, `enc` unread
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#pass-ahead")]
def kargs_block_begin(var blk : MetalBuffer?; var rec : void?; cap : uint64; dry : bool) {
    g_ka_block = blk
    g_ka_rec = unsafe(reinterpret<uint8?>(rec))
    g_ka_cap = cap
    g_ka_off = 0ul
    g_ka_dry = dry
    g_ka_sum = 0ul
    g_ka_fits = true
}

//! the block encode ends: the bytes its kargs took, its shape's sum, and whether they fit the block (an encode that did not
//! bound the overflowing structs inline)
def kargs_block_end : tuple<bytes : uint64; sum : uint64; fits : bool> {
    let res = (bytes = g_ka_off, sum = g_ka_sum, fits = g_ka_fits)
    g_ka_block = null
    g_ka_rec = null
    g_ka_dry = false
    return res
}

var private g_kskip : array<string>   //! DASLLAMA_METAL_KERNEL_SKIP's fragments, split once at the driver's init (`kskip_arm`)

//! Split the kernel knockout knob into its fragments: the dispatch rail then matches a census name against them with no
//! allocation
[cold_path]
def kskip_arm {
    delete g_kskip
    g_kskip <- [for (frag in split(g_env_metal.kernel_skip, ",")); frag; where !empty(frag)]
}

//! `pso` is a kernel DASLLAMA_METAL_KERNEL_SKIP names: its census name holds one of the knob's fragments
def private kskip_of(pso : MetalComputePipeline?) : bool {
    return false if (empty(g_kskip))
    let nm = g_kcov_names?[intptr(pso)] ?? ""
    for (frag in g_kskip) {
        return true if (find(nm, frag) >= 0)
    }
    return false
}

//! `nrows` rows ride the eight-row forms: DASLLAMA_METAL_ROWS8_MIN rows to `most` (eight: one panel)
def rows8_rows(nrows : int64; most : int64 = 8l) : bool => nrows >= int64(g_env_metal.rows8_min) && nrows <= most

def kn_pipeline(enc : MetalComputeEncoder?; pso : MetalComputePipeline?) {
    if (!g_gr_on) {
        if (g_ka_rec != null) {
            g_ka_sum = hash_combine64(g_ka_sum, intptr(pso))
            return if (g_ka_dry)
        }
        g_kskip_hit = kskip_of(pso)
        g_kcov[intptr(pso)]++
        metal_set_pipeline(enc, pso)
        return
    }
    // the helpers hold handles as const params; the node stores for deferred encoding only —
    // nothing writes through these, the strip is capture-side plumbing
    g_gr_nodes |> push(KNode(pso = unsafe(reinterpret<MetalComputePipeline?>(pso)),
        bind0 = length(g_gr_binds), range0 = length(g_gr_ranges)))
    g_gr_open = true
}

def kn_buffer(enc : MetalComputeEncoder?; b : MetalBuffer?; off : uint64; slot : int) {
    if (b == null) {
        panic("kn_buffer: null buffer at slot {slot} (offset {off})")
    }
    if (!g_gr_on) {
        if (g_ka_rec != null) {
            g_ka_sum = hash_combine64(g_ka_sum, intptr(b))
            g_ka_sum = hash_combine64(g_ka_sum, off)
            g_ka_sum = hash_combine64(g_ka_sum, uint64(slot))
            return if (g_ka_dry)
        }
        metal_set_buffer(enc, b, off, slot)
        return
    }
    g_gr_binds |> push(KBind(buf = unsafe(reinterpret<MetalBuffer?>(b)), off = off, slot = slot))
}

//! Bind `len` bytes of kargs inline at `slot` — one bind for a whole struct of scalars, instead
//! of one bound buffer per scalar. Under capture the bytes are copied into the pool: the caller's
//! kargs is a stack local, long gone by the time graph_flush replays.
def kn_bytes(enc : MetalComputeEncoder?; data : void?; len : uint64; slot : int) {
    if (!g_gr_on) {
        if (g_ka_rec != null) {
            let at = g_ka_off
            g_ka_sum = hash_combine64(g_ka_sum, len)
            g_ka_sum = hash_combine64(g_ka_sum, uint64(slot))
            g_ka_off += (len + KARGS_BLOCK_ALIGN - 1ul) & ~(KARGS_BLOCK_ALIGN - 1ul)
            if (g_ka_off <= g_ka_cap) {
                unsafe {
                    memcpy(reinterpret<void?>(g_ka_rec + at), data, len)
                }
                if (!g_ka_dry) {
                    metal_set_buffer(enc, g_ka_block, at, slot)
                }
                return
            }
            g_ka_fits = false
            return if (g_ka_dry)
        }
        metal_set_bytes(enc, data, len, slot)
        return
    }
    let base = length(g_gr_bytes)
    g_gr_bytes |> resize(base + int(len))
    unsafe {
        memcpy(addr<void?>(g_gr_bytes[base]), data, len)
    }
    g_gr_binds |> push(KBind(buf = null, off = uint64(base), slot = slot, nbytes = len))
}

//! kn_bytes over a kargs STRUCT — the emitter's `@uniform ka : KArgs` twin on the host side.
def kn_kargs(enc : MetalComputeEncoder?; var ka : auto(KA); slot : int) {
    kn_bytes(enc, unsafe(addr<void?>(ka)), uint64(typeinfo sizeof(type<KA>)), slot)
}

def kn_tgmem(enc : MetalComputeEncoder?; bytes : uint64; idx : int) {
    if (!g_gr_on) {
        return if (g_ka_dry)
        metal_set_threadgroup_memory_length(enc, bytes, idx)
        return
    }
    g_gr_nodes[length(g_gr_nodes) - 1].tgmem = bytes
}

def kn_dispatch(enc : MetalComputeEncoder?; grid, tg : uint3) {
    if (!g_gr_on) {
        if (g_ka_rec != null) {
            g_ka_sum = hash_combine64(g_ka_sum, uint64(grid.x) | (uint64(grid.y) << 32ul))
            g_ka_sum = hash_combine64(g_ka_sum, uint64(grid.z) | (uint64(tg.x) << 32ul))
            return if (g_ka_dry)
        }
        if (!g_kskip_hit) {
            metal_dispatch_threadgroups(enc, grid, tg)
        }
        return
    }
    let i = length(g_gr_nodes) - 1
    assert(g_gr_open)
    g_gr_nodes[i].grid = grid
    g_gr_nodes[i].tg = tg
    g_gr_nodes[i].nbind = length(g_gr_binds) - g_gr_nodes[i].bind0
    // the helper's hz declarations become the node's ranges (hz_gate no-ops in graph mode)
    g_gr_ranges |> push_from(g_hz_stage)
    g_hz_stage |> clear()
    g_gr_nodes[i].nrange = length(g_gr_ranges) - g_gr_nodes[i].range0
    g_gr_open = false
}

def gr_arm(on : bool) {
    g_gr_on = on
    g_gr_nodes |> clear()
    g_gr_binds |> clear()
    g_gr_bytes |> clear()
    g_gr_ranges |> clear()
    g_gr_open = false
    g_hz_stage |> clear()
}

// encode one captured node with the hz oracle deciding the barrier in front of it
def private gr_encode_node(enc : MetalComputeEncoder?; n : KNode) {
    g_hz_stage |> reserve(n.nrange)
    for (r in range(n.nrange)) {
        g_hz_stage |> push(g_gr_ranges[n.range0 + r])
    }
    g_kcov[intptr(n.pso)]++
    metal_set_pipeline(enc, n.pso)
    if (n.tgmem > 0ul) {
        metal_set_threadgroup_memory_length(enc, n.tgmem, 0)
    }
    for (b in range(n.nbind)) {
        let kb = g_gr_binds[n.bind0 + b]
        if (kb.nbytes > 0ul) {
            metal_set_bytes(enc, unsafe(addr<void?>(g_gr_bytes[int(kb.off)])), kb.nbytes, kb.slot)
        } else {
            metal_set_buffer(enc, kb.buf, kb.off, kb.slot)
        }
    }
    hz_gate(enc)
    if (!kskip_of(n.pso)) {
        metal_dispatch_threadgroups(enc, n.grid, n.tg)
    }
}

def graph_flush(enc : MetalComputeEncoder?) {
    let ident : array<int>
    graph_flush(enc, ident)
}

// ===== the load-time schedule (compile once per shape class, replay per token) =====
// ASAP leveling over the conflict DAG (write-involved overlap = ORDERING edge, capture-order
// direction) — levels are antichains, and the level count is the barrier floor.

struct KSched {
    order : array<int>
    depth : int
    nodes : int
}

var @scratch g_gr_scheds : table<uint64; KSched>
def private sched_enabled : bool => g_env_metal.sched != 0

// the shape-class key: pso sequence + per-node bind/range counts (pooled buffer identities and
// arena offsets vary per step, but the conflict STRUCTURE is role-determined within a class —
// grid values never enter, the oracle re-derives barriers per step anyway)
def private gr_shape_hash : uint64 {
    var h = 14695981039346656037ul
    for (n in g_gr_nodes) {
        h = (h ^ intptr(n.pso)) * 1099511628211ul
        h = (h ^ uint64(n.nbind)) * 1099511628211ul
        h = (h ^ uint64(n.nrange)) * 1099511628211ul
    }
    return h
}

// level[j] = 1 + max level of any conflicting predecessor; scan partitioned per buffer id.
// An UNDECLARED node has no edges and would float freely — refuse and keep capture order.
[cold_path]   // schedule compile — once per shape class, inside the g_gr_scheds miss
def private gr_schedule(var sched : KSched) : bool {
    let n = length(g_gr_nodes)
    sched.nodes = n
    for (j in range(n)) {
        if (g_gr_nodes[j].nrange == 0) {
            to_log(LOG_WARNING, "dasLLAMA metal: node #{j}/{n} is undeclared (nbind {g_gr_nodes[j].nbind}) - schedule refused\n")
            return false
        }
    }
    var level : array<int>
    level |> resize(n)
    // per-buffer event lists: indices into g_gr_ranges, with a parallel range->node map
    var rnode : array<int>
    rnode |> resize(length(g_gr_ranges))
    for (j in range(n)) {
        let nd & = unsafe(g_gr_nodes[j])
        for (r in range(nd.range0, nd.range0 + nd.nrange)) {
            rnode[r] = j
        }
    }
    var by_buf : table<uint64; array<int>>
    for (j in range(n)) {
        let nd & = unsafe(g_gr_nodes[j])
        var lvl = 0
        for (r in range(nd.range0, nd.range0 + nd.nrange)) {
            let rj = g_gr_ranges[r]
            if (key_exists(by_buf, rj.buf)) {
                for (k in by_buf[rj.buf]) {
                    let ri = g_gr_ranges[k]
                    if ((ri.dst || rj.dst) && rj.p0 < ri.p1 && ri.p0 < rj.p1) {
                        lvl = max(lvl, level[rnode[k]] + 1)
                    }
                }
            }
        }
        level[j] = lvl
        sched.depth = max(sched.depth, lvl)
        for (r in range(nd.range0, nd.range0 + nd.nrange)) {
            by_buf[g_gr_ranges[r].buf] |> push(r)   // nolint:PERF006 — per-buffer lists grow by ones across the whole walk
        }
    }
    // stable counting emit: capture order within a level keeps locality + determinism
    sched.order |> reserve(n)
    for (lvl in range(sched.depth + 1)) {
        for (j in range(n)) {
            if (level[j] == lvl) {
                sched.order |> push(j)
            }
        }
    }
    delete level
    delete rnode
    delete by_buf
    return true
}

//! Replay the captured graph under the shape class's cached schedule (compiled on first sight,
//! ~sub-ms one-time); DASLLAMA_METAL_SCHED=0 or an undeclared node fall back to capture order.
def graph_flush_sched(enc : MetalComputeEncoder?) {
    if (!sched_enabled()) {
        graph_flush(enc)
        return
    }
    let h = gr_shape_hash()
    if (!key_exists(g_gr_scheds, h)) {
        var s : KSched
        if (!gr_schedule(s)) {
            to_log(LOG_WARNING, "dasLLAMA metal decode: step graph holds undeclared dispatches - schedule stays capture-order\n")   // nolint:PERF028,LINT019 — once per shape class, inside the schedule-compile miss
        }
        to_log(LOG_INFO, "dasLLAMA metal decode: schedule compiled - {s.nodes} nodes, depth {s.depth} (class {h})\n")   // nolint:PERF028,PERF026,LINT019 — once per shape class, inside the schedule-compile miss
        g_gr_scheds[h] <- s
    }
    graph_flush(enc, g_gr_scheds[h].order)
}

var private g_kprof_on = false
var private @scratch g_kprof_ms : table<string; double>

var private @scratch g_kprof_cbs : array<MetalCommandBuffer?>   //!< a flush's nodes' command buffers, committed back to back
var private g_kprof_busy_ms = 0.0lf   //!< the profiled buffers' GPU ms
var private g_kprof_span_ms = 0.0lf   //!< ... and the GPU spans of the flushes they ran in, the idle between buffers counted
var private g_kprof_stage = ""        //!< the stage a flush's rows are filed under, a prefix of their names (`kprof_stage`)

//! Time every captured dispatch in a command buffer of its own (or stop): a flush commits a buffer a node back to back
//! and waits for the last, so a kernel's GPU time reads on the rows the run really computes, with the GPU never idle
//! between two of them. The sum runs over the window's own GPU time, since dispatches that overlap in one encoder no longer do.
def public metal_kernel_profile(on : bool) {
    g_kprof_on = on
    g_kprof_ms |> clear()
    g_kprof_busy_ms = 0.0lf
    g_kprof_span_ms = 0.0lf
}

//! the per-kernel profile is on: an encode that issues its dispatches on its own encoder captures them for it (`kprof_stage`)
def public metal_kernel_profile_on() : bool => g_kprof_on

//! Under the per-kernel profile, the nodes captured since the capture was last armed run alone, a command buffer each, and
//! file under `stage`; the capture arms again for the encode's next stage. A no-op with the profile off.
[cold_path]
def kprof_stage(enc : MetalComputeEncoder?; stage : string) {
    return if (!g_kprof_on)
    g_kprof_stage = stage
    graph_flush(enc)
    g_kprof_stage = ""
    gr_arm(true)
}

//! arms the capture ahead of an encode's first stage, where the profile is on
def kprof_begin {
    if (g_kprof_on) {
        gr_arm(true)
    }
}

//! an encode's last stage: its nodes run alone and file under `stage`, and the capture stays off
[cold_path]
def kprof_end(enc : MetalComputeEncoder?; stage : string) {
    return if (!g_kprof_on)
    g_kprof_stage = stage
    graph_flush(enc)
    g_kprof_stage = ""
}

//! The profile's own cost: (busy, span) GPU ms since `metal_kernel_profile(true)` - the buffers' sum against the time
//! from each flush's first start to its last end.
def public metal_kernel_profile_span() : tuple<busy : double; span : double> => (busy = g_kprof_busy_ms, span = g_kprof_span_ms)

//! GPU ms since `metal_kernel_profile(true)`, by MSL entry name and dispatch grid - one kernel's
//! sites of different shapes read apart.
def public metal_kernel_profile_ms() : table<string; double> => <- clone_to_move(g_kprof_ms)

//! one captured node in a command buffer of its own on the driver's queue, committed and not waited for
[cold_path]   // the profile replay only - a serving flush never reaches it
def private gr_profile_node(n : KNode) {
    var cb = metal_new_command_buffer(g_queue)
    var enc = metal_new_compute_encoder(cb)
    gr_encode_node(enc, n)
    metal_end_encoding(enc)
    metal_release(enc)
    metal_commit(cb)
    g_kprof_cbs |> push(cb)
}

//! the flush's buffers, a node each in capture order, waited for and read into the profile
[cold_path]
def private gr_profile_collect() {
    let nb = length(g_kprof_cbs)
    return if (nb == 0)
    metal_wait_until_completed(g_kprof_cbs[nb - 1])
    let t_first = metal_command_buffer_gpu_start_time(g_kprof_cbs[0])
    for (i in range(nb)) {   // nolint:PERF018 - the node of a buffer is the one at its index
        let cb = g_kprof_cbs[i]
        let n = g_gr_nodes[i]
        let ms = (metal_command_buffer_gpu_end_time(cb) - metal_command_buffer_gpu_start_time(cb)) * 1000.0lf
        let name = g_kcov_names?[intptr(n.pso)] ?? "pso"
        g_kprof_ms["{g_kprof_stage}{name} {int(n.grid.x)}x{int(n.grid.y)}x{int(n.grid.z)}"] += ms
        g_kprof_busy_ms += ms
    }
    g_kprof_span_ms += (metal_command_buffer_gpu_end_time(g_kprof_cbs[nb - 1]) - t_first) * 1000.0lf
    for (cb in g_kprof_cbs) {
        metal_release(cb)
    }
    g_kprof_cbs |> clear()
}

//! Replay the captured step graph onto `enc` in `order` (empty = capture order), the hz oracle
//! deriving barriers per step — a schedule permutation can only change speed, never correctness.
def graph_flush(enc : MetalComputeEncoder?; order : array<int>) {
    g_gr_on = false
    if (g_kprof_on) {
        //! capture order: every node waits for the one before it, so the order is any valid one
        for (i in range(length(g_gr_nodes))) {   // nolint:PERF018 — no for-in lock, as below
            gr_profile_node(g_gr_nodes[i])   // nolint:LINT034 - the node makes the buffer it files, and gr_profile_collect empties the array
        }
        gr_profile_collect()
        return
    }
    hz_arm(true)
    // index loops, not for-in: a strict-mode panic must be able to unwind without leaving the
    // node array LOCKED (a recovered test would then die on the next gr_arm's clear)
    if (empty(order)) {
        for (i in range(length(g_gr_nodes))) {   // nolint:PERF018 — no for-in lock, see above
            gr_encode_node(enc, g_gr_nodes[i])
        }
    } else {
        assert(length(order) == length(g_gr_nodes))
        for (i in range(length(order))) {   // nolint:PERF018 — no for-in lock, see above
            gr_encode_node(enc, g_gr_nodes[order[i]])
        }
    }
    hz_arm(false)
}

// the coverage check: every dispatch on a gated encoder must have passed hz_gate — a raw
// metal_dispatch_* in a step-path helper would run UNBARRIERED (silent race), so a count
// mismatch is loud: strict panics, otherwise one LOG_ERROR per process
def hz_coverage_check(ndisp, ngated : int64; who : string = "decode") {
    if (ndisp == ngated) {
        return
    }
    if (g_hz_strict) {
        panic("dasLLAMA metal {who}: {ndisp - ngated} dispatch(es) bypassed hz_gate on a gated encoder")
    }
    if (!g_hz_cover_warned) {
        g_hz_cover_warned = true
        to_log(LOG_ERROR, "dasLLAMA metal {who}: {ndisp - ngated} dispatch(es) bypassed hz_gate on a gated encoder - ungated dispatches are unbarriered\n")   // nolint:PERF028,PERF026,LINT019 — correctness tripwire; firing at all means the encoder is already wrong
    }
}

//! (barriers issued, gated dispatches, conservative undeclared fallbacks) since load — read
//! deltas around a window; the chase prints barriers/step next to disp/step.
def public metal_hazard_stats() : tuple<barriers : int64; gated : int64; undeclared : int64> =>
    (barriers = g_hz_barriers, gated = g_hz_gated, undeclared = g_hz_undeclared)

//! Hazard-mode rails: `paranoid` barriers every dispatch on the concurrent encoder (isolates
//! encoder-flip bugs from barrier-elision bugs); `strict` panics on an undeclared dispatch
//! (the migration-coverage gate). Env twins: `DASLLAMA_METAL_HAZARD_PARANOID` / `_STRICT`.
def public set_metal_decode_hazard(paranoid, strict : bool) {
    g_hz_paranoid = paranoid
    g_hz_strict = strict
}


// ===== the pending-step (encode-ahead) machinery =====

//! One batched step's landing state - what `finish_pending_step` waits on, reads back and
//! releases - plus, while the step is only pre-encoded, the poke handles and the match key that
//! let the next call commit it. Sessions are borrowed pointers (caller-owned): cleared, never deleted.
struct BatchLanding {
    active : bool                 //!< committed and in flight
    pre_valid : bool              //!< encoded, every command buffer ended, none committed
    @pool cbs : array<MetalCommandBuffer?>
    @pool pooled : array<tuple<buf : MetalBuffer?; size : uint64>>
    @pool upooled : array<tuple<buf : MetalBuffer?; size : uint64>>
    blog : MetalBuffer?
    sameslab : bool
    @scratch grp_nr : array<int64>   //!< the same-slab step's groups: a group's rows each, one session's consecutive positions
    bxf : MetalBuffer?            //!< the rows' post-final-norm hidden (nrows x dim)
    bxf_bytes : int64
    bvarg : MetalBuffer?          //!< the rows' GPU argmax (uint per row), landed into g_sameslab_arg
    bcap : MetalBuffer?           //!< the same-slab step's layer outputs the block drafter reads, [slot][rows][dim]; each group's rows land in its session
    xb : MetalBuffer?             //!< production sync + CPU-classifier path: x_b writeback
    xb_dst : void?                //!< ... into the caller's workspace (borrowed, sync-only)
    xb_bytes : int64
    @pool sessions : array<Session?>     //!< read by the call that lands the step; a session's release empties it (`landing_session_released`)
    @scratch positions : array<int64>
    @scratch dn_uids : array<uint64>   //!< the recurrent rows: each session's DnSlot advances when the step commits
    @scratch dn_pos : array<int64>
    @scratch dn_soffs : array<uint64>   //!< each recurrent row's live state base in the pool the step was encoded over
    dn_epoch : int64                    //!< the pool generation those bases index
    @scratch koffs : array<uint64>
    @scratch voffs : array<uint64>
    @scratch caps : array<int64>
    nrows : int64
    layers : int64
    seq : int64
    vocab : int64
    bx : MetalBuffer?             //!< the poke targets: the rows' embeds ...
    poke_x : bool                 //!< ... unless the step gathers them on the GPU off the rows' ids
    bcos : MetalBuffer?           //!< ... the rows' rope tables, per class ...
    bsin : MetalBuffer?
    bcos_swa : MetalBuffer?
    bsin_swa : MetalBuffer?
    bytes_tab : uint64
    bytes_tab_sw : uint64
    bple : MetalBuffer?           //!< ... and the E-series' per-layer side rows (null where the step builds them, `row_tok`)
    row_tok : MetalBuffer?        //!< the rows' token ids the step gathers their embed rows and side rows by (null where they ride the device already)
    ple_n : int64
    dim : int64
    kdt : KVDtype                 //!< the match key: KV codec, arena epoch, the rows' uids and positions, the model shape
    epoch : int64
    @scratch uids : array<uint64> //!< the rows' session uids (never reused) - a session pointer is not identity: the scheduler's reap moves streams
    gpu_logits : bool             //!< the classifier rode the step (landing scatter or zero-copy); the pre rail needs it
    nc_all : bool                 //!< every row's logits scatter went to its session's zero-copy wrap ...
    @scratch ncbufs : array<MetalBuffer?>   //!< ... these (borrowed from the nc cache); a re-resolve that differs voids a pre-encoded step
}

var g_land : BatchLanding[2]   //!< the pending step and the pre-encoded step, never the same slot
var g_lp_i = 0                 //!< the pending step's slot; the pre-encoded step, when any, sits in the other
var g_land_err = false         //!< sticky per-step dispatch-error signal for sync callers
var g_prev_gpu_end = 0.0lf     //!< last finished step's gpu_end - the handoff stat's anchor
var @scratch g_sameslab_arg : array<int64>
var private @scratch g_block_cap_img : array<float>   //! a landing's capture image, [rows][slot][dim], reused a landing

//! Land `rows` rows of the block drafter's capture image `bcap` - a slot's rows `stride` apart, from row `row0` - as `s`'s
//! captured rows at `pos0` (no image: nothing)
def land_block_capture_rows(var s : Session; bcap : MetalBuffer?; stride, row0, rows, pos0, dim : int64) {
    return if (bcap == null)
    let ncap = mtp_block_ncap()
    g_block_cap_img |> reserve_resize(rows * ncap * dim)   // nolint:PERF026,LINT019 — grows to the widest landing once, reused
    unsafe {
        let cp = reinterpret<float const?>(metal_buffer_contents(bcap))
        for (sl in range64(ncap)) {
            for (r in range64(rows)) {
                memcpy(addr<void?>(g_block_cap_img[(r * ncap + sl) * dim]), reinterpret<void const?>(cp + (sl * stride + row0 + r) * dim), dim * 4l)
            }
        }
    }
    mtp_block_land_rows(s, g_block_cap_img, rows, pos0)
}

def pending_active() : bool => g_land[g_lp_i].active

def release_landing(var L : BatchLanding&) {
    for (c_i in L.cbs) {   // a landed step's buffers completed; a retired pre-encoded step's were never committed
        metal_release(c_i)
    }
    L.cbs |> clear()   // released above — delete of array<T?> would double-free the pointees
    for (pb in L.pooled) {
        var b = pb.buf
        pool_release(g_pool, b, pb.size)
    }
    L.pooled |> clear()
    for (pb in L.upooled) {
        var b = pb.buf
        pool_release(g_upool, b, pb.size)
    }
    L.upooled |> clear()
    L.blog = null
    L.sameslab = false
    L.grp_nr |> clear()
    L.bxf = null
    L.bvarg = null
    L.bcap = null
    L.xb = null
    L.xb_dst = null
    L.bx = null
    L.bcos = null
    L.bsin = null
    L.bcos_swa = null
    L.bsin_swa = null
    L.bple = null
    L.sessions |> clear()   // borrowed handles — clear, never delete
    L.uids |> clear()
    L.ncbufs |> clear()   // the nc cache owns these
    L.dn_uids |> clear()
    L.dn_pos |> clear()
    L.dn_soffs |> clear()
    L.active = false
    L.pre_valid = false
}

//! Retiring a pre-encoded step drops its work: its command buffers were never committed.
def discard_batch_pre {
    var P & = g_land[1 - g_lp_i]
    return if (!P.pre_valid)
    release_landing(P)
}

//! The optimistic watermark at commit: the in-order queue writes row pos before any later-committed
//! work reads the region, so the next step's prepare reads a watermark that already counts it; the
//! landing calls it again, never regressing the mark.
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#batch-pre-encode")]
def mark_rows_committed(L : BatchLanding) {
    for (uid, pos in L.uids, L.positions) {
        if (key_exists(g_kv_regions, uid)) {
            let wm0 = g_kv_regions[uid].watermark
            g_kv_regions[uid].watermark = max(wm0, pos + 1l)
        }
    }
    for (u, p in L.dn_uids, L.dn_pos) {   //! the recurrent slots move with the K/V watermark: queue order writes the state first
        dn_slot_advance(u, p)
    }
}

//! The same-slab verify's per-row argmax as the join landed it (row i = the truth for draft i+1).
def sameslab_argmax(i : int64) : int64 => g_sameslab_arg[i]

//! argmax of row `row` in a [rows x n] logits image; the lowest index wins a tie (the CPU sampler's rule)
def argmax_row(v : array<float>; row, n : int64) : int64 {
    unsafe {
        return parallel_argmax(addr(v[row * n]), n)
    }
}

// wait + read back + release the pending step; x_b writes back only on the sync CPU-classifier
// path (pipe mode skips it — stale). A dispatch error sets g_land_err (sync reruns on CPU; a pipelined step is lost).
[arch(at="../ARCHITECTURE_GPU_MTP.md#batch-same-slab")]
def private land_sameslab_rows(var L : BatchLanding&; lgp : uint8?) {
    let vb = L.vocab * 4l
    let hb = L.bxf != null ? L.bxf_bytes / L.nrows : 0l
    var row0 = 0l
    for (n in L.grp_nr) {   //! a group's rows land in its own session
        var sg = L.sessions[row0]
        unsafe {
            if (lgp != null) {
                sg.mtp_logits_b |> ensure_length(n * L.vocab)
                memcpy(addr < void? >(sg.mtp_logits_b[0]), reinterpret<void?>(lgp + row0 * vb), n * vb)
                if (long_length(sg.mtp_logits) >= L.vocab) {   // sized only on NextN-headed sessions
                    memcpy(addr < void? >(sg.mtp_logits[0]), reinterpret<void?>(lgp + row0 * vb), vb)
                }
            }
            if (L.bxf != null) {
                if (long_length(sg.mtp_hrows) * 4l < n * hb) {
                    sg.mtp_hrows |> reserve(n * hb / 4l)
                    sg.mtp_hrows |> resize(n * hb / 4l)
                }
                memcpy(addr < void? >(sg.mtp_hrows[0]), reinterpret<void?>(reinterpret<uint8?>(metal_buffer_contents(L.bxf)) + row0 * hb), n * hb)
            }
            land_block_capture_rows(*sg, L.bcap, L.nrows, row0, n, L.positions[row0], L.dim)
        }
        row0 += n
    }
    unsafe {
        if (L.bvarg != null) {
            if (long_length(g_sameslab_arg) < L.nrows) {
                g_sameslab_arg |> resize(L.nrows)
            }
            let ap = reinterpret<uint?>(metal_buffer_contents(L.bvarg))
            for (i in range64(L.nrows)) {
                g_sameslab_arg[i] = int64(ap[i])
            }
        }
    }
}

//! The speculative carry: a session's post-norm hidden (`bytes` of it from `src`) becomes
//! `mtp_h` and the watermark `mtp_h_pos1` moves to `pos1` - the prefill's last row, the single-row
//! step's row and a plain batched step's row all land it here.
def stash_mtp_carry(var s : Session; src : void?; bytes : uint64; pos1 : int64) {
    if (uint64(long_length(s.mtp_h)) * 4ul < bytes) {
        s.mtp_h |> reserve_resize(int64(bytes / 4ul))   // nolint:PERF026,LINT019 — once per session on a NextN-headed model; the hot-path walk fires from the drivers' compiles
    }
    unsafe {
        memcpy(addr < void? >(s.mtp_h[0]), src, bytes)
    }
    s.mtp_h_pos1 = pos1
}

//! A plain step's row on a NextN-headed (or carry-armed) model lands its carry; a same-slab verify
//! lands its rows into `mtp_hrows` instead.
def private land_row_carry(L : BatchLanding; var s : Session; i, pos : int64) {
    return if (L.bxf == null || L.sameslab)
    let hb = L.bxf_bytes / L.nrows
    unsafe {
        stash_mtp_carry(s, reinterpret<void?>(reinterpret<uint8?>(metal_buffer_contents(L.bxf)) + i * hb), uint64(hb), pos + 1l)
    }
}

def finish_pending_step {
    var L & = g_land[g_lp_i]
    if (!L.active) {
        return
    }
    let ts_wait = ref_time_ticks()
    // in-order queue: the last cb completing implies all of them did
    metal_wait_until_completed(L.cbs[length(L.cbs) - 1])
    var err = ""
    for (c_i in L.cbs) {
        if (empty(err) && metal_command_buffer_failed(c_i)) {
            err = cb_error_text(c_i)
        }
        g_sched_b_ms += (metal_command_buffer_kernel_end_time(c_i) - metal_command_buffer_kernel_start_time(c_i)) * 1000.0lf
    }
    // gpu = first-start .. last-end envelope; handoff = the TRUE inter-step GPU idle — this step's
    // start vs whichever bound it last (the previous step's gpu end, or its own sched end)
    let gs0 = metal_command_buffer_gpu_start_time(L.cbs[0])
    let ge_last = metal_command_buffer_gpu_end_time(L.cbs[length(L.cbs) - 1])
    g_gpu_b_ms += (ge_last - gs0) * 1000.0lf
    g_handoff_b_ms += max(0.0lf, (gs0 - max(g_prev_gpu_end, metal_command_buffer_kernel_end_time(L.cbs[0]))) * 1000.0lf)
    if (g_pipe_debug) {   // per-step pipeline trace (first steps + outliers)
        let gap_ms = (gs0 - g_prev_gpu_end) * 1000.0lf
        let env_ms = (ge_last - gs0) * 1000.0lf
        if (g_batch_steps < 8l || gap_ms > 1.0lf) {
            to_log(LOG_INFO, "metal pipe step {g_batch_steps}: gap={gap_ms}ms env={env_ms}ms\n")   // nolint:PERF028,PERF026,LINT019 — behind the g_pipe_debug gate above
        }
    }
    g_prev_gpu_end = ge_last
    g_us_bwait += get_time_nsec(ts_wait) / 1000l
    if (empty(err)) {
        let ts_rb = ref_time_ticks()
        unsafe {
            if (L.xb != null) {   // sync CPU-classifier path only — pipe skips it (stale)
                memcpy(L.xb_dst, metal_buffer_contents(L.xb), L.xb_bytes)
            }
            let lgp = L.blog != null ? reinterpret<uint8?>(metal_buffer_contents(L.blog)) : null
            for (i in range64(L.nrows)) {
                var sp = L.sessions[i]
                if (lgp != null && !L.sameslab) {
                    memcpy(addr < void? >(sp.logits[0]),
                        reinterpret<void?>(lgp + i * L.vocab * 4l), L.vocab * 4l)
                }
                land_row_carry(L, *sp, i, L.positions[i])
            }
            if (L.sameslab && L.nrows > 0l) {
                land_sameslab_rows(L, lgp)
            }
        }
        mark_rows_committed(L)   // never regress the optimistic commit-time mark
        g_us_breadback += get_time_nsec(ts_rb) / 1000l
        for (u, p in L.dn_uids, L.dn_pos) {   // the GPU state now holds each recurrent row's update
            dn_slot_advance(u, p)
        }
        g_batch_steps++
        g_batch_rows += L.nrows
    } else {
        to_log(LOG_ERROR, "dasLLAMA metal batch decode: dispatch failed ({err}) - pipelined step lost\n")   // nolint:PERF028,PERF026,LINT019 — error path; a lost step dwarfs the log
        // the optimistic commit-time watermark now overstates the region (its rows are garbage at
        // and above this step's positions): the sessions start again from position 0, or their next step panics
        for (uid in L.uids) {
            if (key_exists(g_kv_regions, uid)) {
                g_kv_regions[uid].watermark = 0l
            }
        }
        for (u in L.dn_uids) {   //! a failed step leaves the recurrent state neither live nor re-derivable
            dn_slot_drop(u)
        }
        g_land_err = true
        batch_decline(MetalDecodeDecline.gpu_error)
    }
    release_landing(L)
}

//! Complete any in-flight pipelined GPU decode step (the encode-ahead rails), landing its logits.
//! Benches call this before closing a timing window; no-op when nothing pends.
def public metal_decode_flush {
    discard_batch_pre()   // both rails: the parked pre-encoded step holds the same borrowed sessions
    finish_pending_step()
}

//! Whether a batched step is in flight or encoded ahead - the landing state that names sessions
def public metal_batch_landing_parked() : bool => g_land[0].active || g_land[0].pre_valid || g_land[1].active || g_land[1].pre_valid

//! A session's release lands the step in flight and retires the step encoded ahead while every session they name still stands
[cold_path, unused_argument(uid), arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#batch-pre-encode")]
def private landing_session_released(uid : uint64) {
    metal_decode_flush() if (metal_batch_landing_parked())
}

[init]
def private landing_session_release_register {
    register_session_release_listener(@@landing_session_released)
}


// ===== the device half of driver init + the state half of shutdown =====

//! Bring up the shared device + queue (the PSO half lives in dasllama_metal_kernels'
//! metal_decode_init, which calls this first).
[cold_path]   // one-time device/queue bring-up, guarded by its own inited flag
def metal_common_init : bool {
    if (g_dev != null) {
        return true
    }
    if (g_failed) {
        return false
    }
    g_dev = metal_create_system_default_device()
    if (g_dev == null) {
        to_log(LOG_WARNING, "dasLLAMA metal decode: no Metal device - a Metal image's decode fails by name, a CPU image decodes on the CPU\n")
        g_failed = true
        return false
    }
    g_queue = metal_new_command_queue(g_dev)
    g_attn_single_max = clamp(int64(g_env_metal.attn_single), ATTN_CHUNK_ROWS, 128l)
    g_pipe_debug = g_env_metal.pipe_debug
    g_hz_paranoid = g_env_metal.hazard_paranoid
    g_hz_strict = g_env_metal.hazard_strict
    return true
}

// ===== the weights drop =====
// g_regions keys by host address: a backing let go makes the keys inside it lie, and its release PUSHES the drop here.
var private g_reload_preps : array<function<void>>

//! A driver's extra reload reaction (decode retires its speculative pre-step); runs BEFORE the
//! shared quiesce+release so an in-flight speculative cb never sees released regions.
def register_reload_prep(f : function<void>) {
    g_reload_preps |> push(f)
}

//! A Metal driver's forward answer, passed through: a served one (`ok`) puts the pool on the GPU-served spin
//! window, where it stays until the next weights load. Workers spinning the CPU window through a GPU window burn a core each.
[arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#browser-workers-spin")]
def metal_served(ok : bool) : bool {
    if (ok && !get_dispatch_gpu_served()) {
        set_dispatch_gpu_served(true)
    }
    return ok
}

def private metal_spin_window_reset {
    set_dispatch_gpu_served(false)
}

[init]
def private metal_spin_window_register {
    register_reload_prep(@@metal_spin_window_reset)
}

def private metal_install_kv_room {
    set_gpu_kv_fixed_room_hook(@@kv_region_fixed_room)
}

[init]
def private metal_weights_listener_register {
    register_weights_epoch_listener(@@metal_weights_drop)
    register_weights_release_listener(@@metal_weights_released)
    register_gpu_home_shared(@@metal_install_kv_room)
    metal_install_kv_room()
}

//! whether a cached region - a plain one or a concat's piece - reads a byte of [lo, hi)
def private regions_touch(lo, hi : uint64) : bool {
    for (k, e in keys(g_regions), values(g_regions)) {
        return true if (k < hi && k + e.bytes > lo)
    }
    for (e in values(g_regions_cat3)) {
        for (i in range(4)) {
            let p = e.pieces[i * 2]
            let b = e.pieces[i * 2 + 1]
            return true if (b > 0ul && p < hi && p + b > lo)
        }
    }
    return false
}

//! a backing let go: the drop runs where a cached region reads it, and a backing no region reads leaves every device cache
[cold_path]
def private metal_weights_released(base : void?; bytes : uint64) {
    let lo = intptr(base)
    if (regions_touch(lo, lo + bytes)) {
        metal_weights_drop()
    }
}

[cold_path]   // fires at a release a cached region reads, or a global drop (bump_weights_epoch)
def private metal_weights_drop {
    for (f in g_reload_preps) {
        invoke(f)
        g_reload_preps_run++
    }
    finish_pending_step()
    regions_release_all()
}

//! Address-keyed weight regions currently cached (both tables) — the epoch-drop test witness.
def weight_regions_cached() : int64 => int64(length(g_regions) + length(g_regions_cat3))

var private g_reload_preps_run : int64

//! Lifetime count of reload-prep invocations through the drop — the registration witness
//! (deltas compose across readers): a dropped register_reload_prep line keeps it flat.
def reload_preps_run() : int64 => g_reload_preps_run

[cold_path]   // regions release + retire drain — the shared tail of the flush/teardown legs
def private regions_release_all {
    residency_reset()   // pinned buffers are dying with the regions - the set goes first
    for (e in values(g_regions)) {
        if (e.buf != null) {
            metal_release(e.buf)
        }
        e.buf = null
    }
    delete g_regions
    for (e in values(g_regions_cat3)) {
        if (e.buf != null) {
            metal_release(e.buf)
        }
        e.buf = null
    }
    delete g_regions_cat3
    for (b in g_region_retire) {
        if (b != null) {
            metal_release(b)
        }
    }
    g_region_retire |> clear()   // released above — delete of array<T?> would double-free the pointees
}

def metal_common_release {
    kcov_fold()   // PSO pointers recycle across re-init — counts fold into names first
    // schedules key on PSO pointers — a re-init reallocates PSOs, so cached classes would lie
    delete g_gr_scheds
    nc_logits_release()
    qsa_rope_tab_release()
    for (mr in values(g_kv_regions)) {
        kv_region_release(mr)
    }
    delete g_kv_regions
    delete g_parked   //! the arena goes below: a parked claim's rows go with it
    delete g_dn_slots
    delete g_dn_parked
    pool_wraps_release()
    g_kv_region_bytes = 0ul
    if (g_arena != null) {
        metal_release(g_arena)
        g_arena = null
    }
    g_arena_bytes = 0ul
    g_arena_free |> clear()
    regions_release_all()
    pool_drain(g_pool)
    pool_drain(g_upool)
    if (g_signs != null) {
        metal_release(g_signs)
        g_signs = null
    }
    if (g_queue != null) {
        metal_release(g_queue)
        g_queue = null
    }
    if (g_dev != null) {
        metal_release(g_dev)
        g_dev = null
    }
    g_failed = false
}

// ===== the prefill path's decline counters + the shared block_q8_0 blob cache =====
// (the stage report above reads these; the MetalPrefillDecline enum itself lives in
// dasllama_metal_shapes beside its decode twin — M5)

// The MetalPrefillDecline enum lives in dasllama_metal_shapes beside its decode twin (M5);
// the counting machinery for both paths stays here (require_or_panic + the reason tables).

var g_prefill_declines : DeclineCounter

[cold_path]
def decline(why : MetalPrefillDecline; words : string = "") {
    note_decline(g_prefill_declines, "prefill", "{why}", words = words)
}

[cold_path]
def decline(why : MetalPrefillDecline; missing : MetalNeed) {
    note_decline(g_prefill_declines, "prefill", "{why}", missing)
}

//! Declines-by-reason since load — reason name -> count (the first failing gate clause per
//! declined prefill). The support-matrix test asserts WHY a config declined; the stage report
//! prints it alongside the decode tables.
def public metal_prefill_declines() : table<string; int64> =>
    clone_to_move(g_prefill_declines.by_reason)

//! a per-32 code's value: q4032's linear q - 8, else the iq4 table
def public b32_code_val(q : uint; q40l : bool) : float => q40l ? float(int(q) - 8) : iq4_lut(q)

[arch(at = "../ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-split-scale-plane")]
def public iq3s4_val(q : uint) : float => float(2 * int(q) - 15)

//! an nv4 nibble's value: the doubled e2m1 magnitudes (`mx4_lut`) as two packed words, the sign off bit 3
def public mx4_val(q : uint) : float {
    let w = (q & 4u) == 0u ? 50462976u : 201852420u   //! 0x03020100 and 0x0C080604: the magnitudes 0 1 2 3 and 4 6 8 12
    let m = float((w >> ((q & 3u) * 8u)) & 255u)
    return (q & 8u) == 0u ? m : -m
}

// ===== Metal-4 tensor twin race scaffolding (shared by the per-module race sections) =====

struct public MetalTensorRaceResult {
    family : string
    winner : string   // "tensor" | "simdgroup" | "" when the family could not race
    base_ms : double
    twin_ms : double
    note : string
}

//! A new `bytes`-long buffer on `dev` holding a copy of the bytes at `src` (left as allocated where `src` is null); null
//! where the buffer cannot be made.
def metal_buffer_from(dev : MetalDevice?; bytes : uint64; src : void?) : MetalBuffer? {
    var b = metal_new_buffer(dev, bytes)
    if (b != null && src != null) {
        unsafe(memcpy(metal_buffer_contents(b), src, bytes))
    }
    return b
}

//! `rows` as a route table in a new buffer on `dev` (`route_table`)
def route_table_buffer(dev : MetalDevice?; rows : array<RouteAt>) : MetalBuffer? {
    var inscope rt <- route_table(rows)
    return metal_buffer_from(dev, uint64(long_length(rows)) * ROUTE_ROW_BYTES, unsafe(addr<void?>(rt[0])))
}

def race_uniform_u32(dev : MetalDevice?; v : uint) : MetalBuffer? => scalar_buffer(metal_new_buffer(dev, 4ul), v)

// deterministic 34B-interleaved q8_0 W blob for the races: int quants, pow2 f16 scales
def race_q8_blob(nblk : int) : array<int8> {
    var blob : array<int8>
    blob |> reserve_resize(nblk * 34)
    for (blk in range(nblk)) {
        for (k in range(32)) {
            blob[blk * 34 + 2 + k] = int8((blk * 7 + k * 3) % 19 - 9)
        }
    }
    unsafe {
        var p8 = addr(blob[0])
        for (blk in range(nblk)) {
            var ph = reinterpret<float16?>(p8 + blk * 34)
            ph[0] = float16(0.5 * float(1 << (blk % 3)))
        }
    }
    return <- blob
}

// deterministic f32 activation panel for the races
def race_x_f32(count : int) : array<float> {
    var xa : array<float>
    xa |> reserve_resize(count)
    for (i in range(count)) {
        xa[i] = 0.25 * float(i % 17 - 8)
    }
    return <- xa
}

// the race fixture's scale-plane layout, one value per on-disk scale form
enum KqRaceScaleForm {
    compact     //!< k4/k5: 16B kmask blocks, d+dmin leading halves
    split_d     //!< k6 + every split-scale iquant: 16B strips + a 2B f16 d tail
    split_dmin  //!< k2: 16B strips + a 4B d+dmin tail
    pure_d      //!< iq4nl, q40 and the per-32 d-only planes: a pure-d plane, 8 f16 per superblock - which a ternary member and iq1s read their one d a superblock from
    pair_dm     //!< q5_1: d and m a 32-block, 16 f16 per superblock
    ue4m3       //!< nv4: sixteen UE4M3 sub-block scales a superblock, one byte each
    iq1m_words  //!< iq1m: four scale words a superblock, the f16 d's nibbles on top
}

//! a format's quant words a 256-element superblock, the unit `race_kq_planes` fills its quant plane in
def race_qu(fmt : KqFmt) : int => int(kq_qsb(fmt) * (KQ_SB_ELEMS / kq_elems(fmt)) / 4l)

//! the scale plane form a format's race planes take (`race_kq_planes`)
def race_scale_form(fmt : KqFmt) : KqRaceScaleForm {
    return KqRaceScaleForm.compact if (fmt == KqFmt.k4 || fmt == KqFmt.k5)
    return KqRaceScaleForm.split_dmin if (fmt == KqFmt.k2)
    return KqRaceScaleForm.pair_dm if (fmt == KqFmt.q51)
    return KqRaceScaleForm.ue4m3 if (fmt == KqFmt.nv4)
    return KqRaceScaleForm.iq1m_words if (fmt == KqFmt.iq1m)
    return KqRaceScaleForm.pure_d if (fmt == KqFmt.iq4nl || fmt == KqFmt.q40 || fmt == KqFmt.tq2 || fmt == KqFmt.tq1 || fmt == KqFmt.iq1s || kq_dense_b32(fmt))
    return KqRaceScaleForm.split_d
}

//! the weight bytes of an `n` x `k` site in `fmt` on disk - the size a race ring streams past the SLC
def race_weight_bytes(fmt : KqFmt; n, k : int64) : int64 => n * k / kq_elems(fmt) * kq_desc(fmt).disk_bytes

//! A K-quant weight fixture in the engine's split-plane layout: random quant bits (any pattern is a
//! valid plane, so a twin-vs-base envelope doubles as a layout-agreement check) and constant f16
//! scales. Returns the quant buffer, the scale buffer and the d-tail byte offset the encoders bind.
def race_kq_planes(dev : MetalDevice?; nblk, qu_per_sb : int; sform : KqRaceScaleForm) : tuple<bq : MetalBuffer?; bs : MetalBuffer?; doff : uint64> {
    var qplane : array<uint>
    qplane |> reserve_resize(nblk * qu_per_sb)
    for (i in range(nblk * qu_per_sb)) {
        qplane[i] = uint(i) * 2654435761u   //! deterministic pseudo-random bit pattern
    }
    var splane : array<uint8>
    let sbytes = sform == KqRaceScaleForm.iq1m_words ? nblk * int(IQ1M_SSB) : (sform == KqRaceScaleForm.split_d ? nblk * int(METAL_KQ_SCALE_ROW + kq_scale_d_tail(KqFmt.k6)) : (sform == KqRaceScaleForm.split_dmin ? nblk * int(METAL_KQ_SCALE_ROW + kq_scale_d_tail(KqFmt.k2)) : (sform == KqRaceScaleForm.pair_dm ? nblk * int(kq_ssb(KqFmt.q51) * (KQ_SB_ELEMS / KQ_B32_ELEMS)) : nblk * int(METAL_KQ_SCALE_ROW))))
    splane |> reserve_resize(sbytes)
    if (sform == KqRaceScaleForm.split_d || sform == KqRaceScaleForm.split_dmin) {
        for (i in range(nblk * 16)) {
            splane[i] = 2u8
        }
        unsafe {
            var ph = addr<float16?>(splane[nblk * 16])
            let per = sform == KqRaceScaleForm.split_dmin ? 2 : 1
            for (b in range(nblk * per)) {
                ph[b] = float16(0.25)
            }
        }
    } elif (sform == KqRaceScaleForm.pure_d || sform == KqRaceScaleForm.pair_dm) {
        unsafe {
            var ph = addr<float16?>(splane[0])
            for (b in range(sbytes / 2)) {
                ph[b] = float16(0.25)
            }
        }
    } elif (sform == KqRaceScaleForm.ue4m3) {
        for (i in range(sbytes)) {
            splane[i] = uint8(0x30)   //! UE4M3 e = 6, m = 0: 0.25 at half
        }
    } elif (sform == KqRaceScaleForm.iq1m_words) {
        let words = fixed_array(0x0249u, 0x0249u, 0x4249u, 0x3249u)   //! every half-block's scale 1, the top nibbles the f16 0.25
        for (i in range(sbytes / 2)) {
            splane[i * 2] = uint8(words[i % length(words)] & 255u)
            splane[i * 2 + 1] = uint8(words[i % length(words)] >> 8u)
        }
    } else {
        unsafe {
            var ph = addr<float16?>(splane[0])
            for (b in range(nblk)) {
                ph[b * 8] = float16(0.25)       //! d
                ph[b * 8 + 1] = float16(0.25)   //! dmin
            }
        }
        for (b in range(nblk)) {
            for (kx in range(4, 16)) {
                splane[b * 16 + kx] = 17u8   //! every kmask byte: small scales and mins in both halves - the last four carry sub-blocks 4-7's low nibbles, left zero they decode to nothing and a wrong high-half read passes
            }
        }
    }
    var bq = metal_buffer_from(dev, uint64(nblk * qu_per_sb * 4), unsafe(addr<void?>(qplane[0])))
    var bs = metal_buffer_from(dev, uint64(sbytes), unsafe(addr<void?>(splane[0])))
    let doff = sform == KqRaceScaleForm.split_d || sform == KqRaceScaleForm.split_dmin ? uint64(nblk * 16) : 0ul
    delete qplane
    delete splane
    return (bq = bq, bs = bs, doff = doff)
}

// deterministic f16 panel — the f16-slab races (attention scores) feed and compare in half
def race_x_f16(count : int) : array<float16> {
    var xa : array<float16>
    xa |> reserve_resize(count)
    for (i in range(count)) {
        xa[i] = float16(0.25 * float(i % 17 - 8))
    }
    return <- xa
}

//! f16 staging passes and a garbage twin lands at the size of the values; a number that is none is as far off as they come
def private within_envelope(pb, pt : auto(TT) const?; count : int; var note : string&) : bool {
    var maxref = 0.0lf
    var maxdiff = 0.0lf
    unsafe {
        for (i in range(count)) {
            let diff = abs(double(float(pt[i])) - double(float(pb[i])))
            maxref = max(maxref, abs(double(float(pb[i]))))
            maxdiff = diff <= DBL_MAX ? max(maxdiff, diff) : DBL_MAX
        }
    }
    let ok = maxdiff < DBL_MAX && maxdiff <= 0.05lf * maxref + 1e-6lf
    note = ok ? "twin within envelope: maxdiff={maxdiff} <= 5% of maxref={maxref}" : "twin OUTPUT MISMATCH maxdiff={maxdiff} maxref={maxref}"
    return ok
}

//! ... of payloads in f16
def race_envelope_ok_h(ba, bb : MetalBuffer?; count : int; var note : string&) : bool {
    unsafe {
        return within_envelope(reinterpret<float16 const?>(metal_buffer_contents(ba)), reinterpret<float16 const?>(metal_buffer_contents(bb)), count, note)
    }
}

def race_envelope_ok(ba, bb : MetalBuffer?; count : int; var note : string&) : bool {
    unsafe {
        return within_envelope(reinterpret<float const?>(metal_buffer_contents(ba)), reinterpret<float const?>(metal_buffer_contents(bb)), count, note)
    }
}

//! none of the payload's numbers is a NaN or endless
def private all_finite(by : MetalBuffer?; count : int; half : bool) : bool {
    unsafe {
        let p = metal_buffer_contents(by)
        for (i in range(count)) {
            return false if (!is_finite(half ? float(reinterpret<float16 const?>(p)[i]) : reinterpret<float const?>(p)[i]))
        }
    }
    return true
}

//! Both arms timed and within the envelope -> the faster wins; "tensor" is the second arm. A first arm that writes
//! numbers that are none is no measure of the second: the race has no winner. `half` compares the two payloads as f16.
def kq_race_verdict(var res : MetalTensorRaceResult; by_a, by_b : MetalBuffer?; count : int; half : bool = false) {
    if (res.base_ms < 0.0lf || res.twin_ms < 0.0lf) {
        res.winner = res.base_ms < 0.0lf ? "" : "simdgroup"
        res.note = "dispatch failed"
    } elif (!all_finite(by_a, count, half)) {
        res.winner = ""
        res.note = "the kernel in use wrote a NaN or an endless number"
        to_log(LOG_WARNING, "dasLLAMA metal: the race {res.family} is void: {res.note}\n")
    } elif (!(half ? race_envelope_ok_h(by_a, by_b, count, res.note) : race_envelope_ok(by_a, by_b, count, res.note))) {
        res.winner = "simdgroup"
    } else {
        res.winner = res.twin_ms < res.base_ms ? "tensor" : "simdgroup"
    }
}

//! ok false means verdict already holds the answer, the pipelines are released, and nothing is timed
struct public RacePsoPair {
    base_pso, twin_pso : MetalComputePipeline?
    verdict : MetalTensorRaceResult
    ok : bool
}

//! `pipeline_from_source` for every pipeline this backend builds: the kernel's generated source goes to the dump
//! directory first, where `DASLLAMA_METAL_MSL_DUMP` names one - under the entry's name, or `dump` where a caller's entries
//! share one.
def pso_from_source(dev : MetalDevice?; source, entry : string; fastmath : bool; var err : string&; dump : string = "") : MetalComputePipeline? {
    kernel_dump_save(g_env_metal.msl_dump, "{empty(dump) ? entry : dump}.metal", "DASLLAMA_METAL_MSL_DUMP", source)
    return pipeline_from_source(dev, source, entry, fastmath, err)
}

//! the `race_pso_pair_stamp` macro is the spelling a race arm uses - it names each side by its
//! ONE `_msl` stem, so the entry name and the fastmath flag cannot drift onto another kernel's
def race_pso_pair(dev : MetalDevice?; family : string;
                  base_src, base_entry : string; base_fm : bool;
                  twin_src, twin_entry : string; twin_fm : bool) : RacePsoPair {
    var p = RacePsoPair(base_pso = null, twin_pso = null, ok = false,
        verdict = MetalTensorRaceResult(family = family, winner = "", base_ms = -1.0lf, twin_ms = -1.0lf, note = ""))
    var err = ""
    p.base_pso = pso_from_source(dev, base_src, base_entry, base_fm, err)
    if (p.base_pso == null) {
        p.verdict.note = "base pso: {err}"
        return p
    }
    p.twin_pso = pso_from_source(dev, twin_src, twin_entry, twin_fm, err)
    if (p.twin_pso == null) {
        p.verdict.winner = "simdgroup"
        p.verdict.note = "twin pso: {err}"
        metal_release(p.base_pso)
        p.base_pso = null
        return p
    }
    p.ok = true
    return p
}

let private WAIT_SPIN_CAP_US = 200000   //! a wait past it is a stall, and the wait that sleeps reports it

//! asks whether the GPU is done with `cb` until it is: a thread that sleeps is woken late
def metal_spin_until_done(cb : MetalCommandBuffer?) {
    let ts = ref_time_ticks()
    while (metal_command_buffer_gpu_end_time(cb) == 0.0lf && get_time_usec(ts) < WAIT_SPIN_CAP_US) {   // clock: control — the spin's 200 ms bound, not a reported time
    }
}

// interleaved adjacent A/B pair — separate per-side blocks read the box's thermal/clock ramp
// as a phantom winner (reds-dig2; sequential blocks INVERTED m4's kq verdicts). Best-of/side;
// ~150ms of burn first, else round 1 bills the governor's ramp to the base side alone.

//! `timed` runs one side and tells its GPU milliseconds, under 0 = it failed, and then both times come back as -1
def race_pairs_ms(reps : int; var base_ms, twin_ms : double&; timed : block<(twin : bool) : double>) {
    base_ms = -1.0lf
    twin_ms = -1.0lf
    var best_b = -1.0lf
    var best_t = -1.0lf
    var burn_ms = 0.0lf   // clock: control — GPU burn budget, ramps the clock governor before round 1
    var burn_rounds = 0   //! round cap: a device whose timestamps read 0.0 must not spin the budget loop forever
    while (burn_ms < 150.0lf && burn_rounds < 2048) {
        let gb = invoke(timed, false)
        return if (gb < 0.0lf)
        let gt = invoke(timed, true)
        return if (gt < 0.0lf)
        burn_ms += gb + gt
        burn_rounds++
    }
    for (r in range(reps + 1)) {
        let g1 = invoke(timed, false)
        return if (g1 < 0.0lf)
        let g2 = invoke(timed, true)
        return if (g2 < 0.0lf)
        if (r > 0) {
            best_b = best_b < 0.0lf ? g1 : min(best_b, g1)
            best_t = best_t < 0.0lf ? g2 : min(best_t, g2)
        }
    }
    base_ms = best_b
    twin_ms = best_t
}

//! [[race_pairs_ms]] of two dispatches, each in an encoder of its own
def race_pair_ms(queue : MetalCommandQueue?; reps : int; var base_ms, twin_ms : double&;
                 base_blk : block<(enc : MetalComputeEncoder?) : void>;
                 twin_blk : block<(enc : MetalComputeEncoder?) : void>) {
    var err = ""
    race_pairs_ms(reps, base_ms, twin_ms) $(twin) {
        var ms = 0.0lf
        let ok = with_compute_encoder_timed(queue, err, ms) $(enc) {
            if (twin) {
                invoke(twin_blk, enc)
            } else {
                invoke(base_blk, enc)
            }
        }
        return ok ? ms : -1.0lf
    }
}

// best GPU time over `reps` dispatches after one warmup; <0 on dispatch failure
def race_time_ms(queue : MetalCommandQueue?; reps : int; blk : block<(enc : MetalComputeEncoder?) : void>) : double {
    var best = -1.0lf
    var err = ""
    for (r in range(reps + 1)) {
        var gpu_ms = 0.0lf
        var okr = false
        okr = with_compute_encoder_timed(queue, err, gpu_ms) $(enc) {
            invoke(blk, enc)
        }
        if (!okr) {
            return -1.0lf
        }
        if (r > 0 && (best < 0.0lf || gpu_ms < best)) {
            best = gpu_ms
        }
    }
    return best
}
