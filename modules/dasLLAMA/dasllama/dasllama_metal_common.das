options gen2
options _comment_hygiene = true
options _metal_manual_dispatch = true   // PERMANENT opt-out: this module IS the capture rail (kn_dispatch / graph replay dispatch here)
options _dasllama_internal = true

module dasllama_metal_common shared public

require dasllama/dasllama_lint public
require math
require strings
require daslib/strings_boost   // split: the kernel knockout's fragment list
require dasllama/dasllama_env  // the g_env_* knob globals ([EnvConfig] declarations; ENVIRONMENT.md is generated from them)
require metal/das_metal_boost
require dasllama/dasllama_common
require dasllama/dasllama_qsa   // qsa_host_keys, qsa_pool_halves: a slice's indexer keys between its planes and the session's host rows
require dasllama/dasllama_gpu_tier   // set_moe_gpu_dn_room_hook: the scheduler's stream count reaches the mirror cache
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math   // kv_ring_row / kv_ring_runs: a mirror position's row, a span's runs
require dasllama/dasllama_gpu_knee   // vk_draft_rows_of: the draft cut's rule, one for both GPU homes
require dasllama/dasllama_kv_codec  // tq4_fill_signs — GPU and CPU must share the exact sign vector
require dasllama/dasllama_convert   // cvt_f32_to_f16, cvt_f16_to_f32: a half recurrent state between the host's floats and the pool
require dasllama/dasllama_layout   // METAL_KQ_SCALE_ROW, kq_scale_d_tail: a K-quant scale plane's Metal form
require dasllama/dasllama_metal_shapes public   // the extracted portable shape gates — re-exported so the driver family keeps its names

// Shared infrastructure for the dasMetal resident drivers (the format-matrix arc's W1 split):
// device/queue init, buffer pools, the weight-region + block_q8_0-blob + cat-blob caches, the
// per-session KV mirror arena (watermark/LRU/rewind contract — see dasllama_metal_decode's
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

// per-session logical KV mirror record (see module header). Mirrors are SLICES of one shared
// arena buffer (g_arena): the batched kernel reaches every row via a per-row offset table; the
// single-stream path binds at byte offsets. Fields copyable — slice returns to free list first.
struct KVMirror {
    uid : uint64
    kdt : KVDtype
    vdt : KVDtype
    cap_rows : int64      // logical rows allocated per layer (grows by rebuild + re-upload)
    watermark : int64     // logical rows [0, watermark) are mirrored; pos < watermark = rewind
    layout : int64        //! the `mirror_layout` key the slice was cut under: another key re-cuts it
    ring_stale : bool     //! the rings hold another history's rows (an adopted mirror): the next prepare brings their windows up whole
    tick : int64          // LRU stamp
    koff : uint64         // arena byte offset of the K plane (n_layers slabs of cap_rows rows)
    voff : uint64         // ... and the V plane (koff + bytes/2 — one slice carries both)
    bytes : uint64        // slice size (k + v planes, the indexer's planes behind them)
    qsa : bool            //! the slice holds an indexer model's key planes
    qoff : uint64         //! ... the raw keys', a slot after a slot of `cap_rows` positions
    qpool : uint64        //! ... and the pooled keys', a slot after a slot of the positions' blocks
}

var @scratch g_mirrors : table<uint64; KVMirror>   // per-session mirrors; hot [] after key_exists is a hit
var g_mirror_bytes = 0ul
var g_tick = 0l
var g_mirror_cap_mb = -1   //! <0 = unset: DASLLAMA_METAL_KV_MIRROR_MB reads at use
                           // — a CEILING (M2.7): the arena starts at 256MB and grows on demand

// the mirror arena: one buffer, first-fit free-list suballocation (slices are per-session and
// coarse, so fragmentation stays trivial; a failed fit evicts LRU mirrors and retries)
var g_arena : MetalBuffer?
var g_arena_bytes = 0ul
var g_arena_epoch = 0l   // bumps on every grow-rebuild — pre-encoded steps referencing the old buffer are stale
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
var g_pso_wdec_kv : MetalComputePipeline?    // the whisper decoder's K/V stores in the CPU chain's f32 layouts
var g_pso_wdec_kv_h : MetalComputePipeline?  // ... into the resident f16 K/V memory (the decode step's append rides it)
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
var g_pso_attn_q8 : MetalComputePipeline?   // q8_0-mirror twin (dual-view block reads)
var g_pso_attn_tq4 : MetalComputePipeline?  // tq4-mirror twin (rotated-basis nibble reads)
var g_pso_attn_nv4 : MetalComputePipeline?  //! the nvfp4-mirror twin: e2m1 nibbles under a scale byte a sixteen elements
var g_pso_attnp16 : MetalComputePipeline?
var g_pso_attnp32 : MetalComputePipeline?
var g_pso_attnp_q8 : MetalComputePipeline?
var g_pso_attnp_tq4 : MetalComputePipeline?
var g_pso_attnp_nv4 : MetalComputePipeline?
var g_pso_attncomb : MetalComputePipeline?
var g_pso_rpst16 : MetalComputePipeline?
var g_pso_qkn16 : MetalComputePipeline?    //! the fused q/k norm + rope + store (`GkQknRopeKv`): f16 / f32 mirrors, one row and rows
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

var g_pso_argmax : MetalComputePipeline?
var g_pso_argmax_rows : MetalComputePipeline?   // the same-slab verify's per-row accept-walk argmax
var g_pso_argmax_slices : MetalComputePipeline?   //!< the two-pass argmax: a row's vocab folded a slice a threadgroup
var g_pso_argmax_merge : MetalComputePipeline?    //!< ... and the slices folded a row
var g_argmax_pv : MetalBuffer?   //!< the slices' maxima, `ARGMAX_PART_ROWS` rows of them
var g_argmax_pi : MetalBuffer?   //!< ... and the ids holding them
var g_pso_copy_row : MetalComputePipeline?   // zero-copy logits: staging row -> wrapped session storage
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
var g_pso_dn_scan_st16 : MetalComputePipeline?         //! the recurrent stamps over a state kept as halves (`dn_pool_state_half`)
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
var g_pso_attn_all_q8, g_pso_attn_all_tq4, g_pso_attn_all_nv4 : MetalComputePipeline?   //! the all-queries form over a block codec's mirror; null where it failed to build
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
var g_pso_kv_rows_q8 : MetalComputePipeline?    //! the prefill window's K/V rows into a q8_0 mirror
var g_pso_kv_rows_tq4 : MetalComputePipeline?   //! the same into a tq4 mirror
var g_pso_kv_rows_nv4 : MetalComputePipeline?   //! the same into an nvfp4 mirror
var g_pso_kv_load_q8, g_pso_kv_load_tq4, g_pso_kv_load_nv4 : MetalComputePipeline?   //! a mirror slab's rows decoded back into the window's panels
var g_pso_rpstb_nv4 : MetalComputePipeline?
var g_pso_attnb_nv4, g_pso_attnpb_nv4 : MetalComputePipeline?   //! the batched pair's nvfp4 twins
var g_pso_attnd_nv4, g_pso_attndw_nv4, g_pso_attndx_nv4 : MetalComputePipeline?   //! the fused attention's nvfp4 trio
// uids a batch step is actively encoding against — eviction must never free a batch row's slice
// out from under the step being assembled (the single path's `keep` protects only one uid)
var g_pin : table<uint64>

def arena_alloc(size : uint64) : int64 {
    let sz = (size + ROUTE_STEP_BYTES - 1ul) & ~(ROUTE_STEP_BYTES - 1ul)   //! every slice starts on a route step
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

//! The KV-mirror cap in MiB: the raw resident-bytes target idle mirrors evict down to (a tiny value is a legitimate
//! evict-aggressively policy); a live step's demand is bounded by the device's largest buffer alone, never by the cap.
//! Negative restores the env default (`DASLLAMA_METAL_KV_MIRROR_MB`).
def public set_metal_decode_mirror_cap_mb(v : int) {
    g_mirror_cap_mb = v
}

//! The cap as set: negative = the env default stands.
def public get_metal_decode_mirror_cap_mb() : int => g_mirror_cap_mb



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

//! One mirror row of layer `l` - K and V - copied from the arena back into the session's CPU KV: the slab's row `mrow` (a
//! position's, or its ring slot - `kv_ring_row`) to the cache's physical row `prow`.
def mirror_row_writeback(var s : Session; seq_len, l, mrow, prow, rowb, lb : int64; ab : uint8?; koff, voff : uint64) {
    unsafe {
        memcpy(reinterpret<void?>(kv_layer_kbase(s, l, seq_len) + prow * rowb), reinterpret<void?>(ab + koff + lb + mrow * rowb), rowb)
        memcpy(reinterpret<void?>(kv_layer_vbase(s, l, seq_len) + prow * rowb), reinterpret<void?>(ab + voff + lb + mrow * rowb), rowb)
    }
}

//! The least recently touched mirror in `tab` other than `keep`, skipping the pinned ones when
//! `honor_pin`; 0 when nothing is evictable.
def lru_victim(tab : table<uint64; auto(TM)>; keep : uint64; honor_pin : bool) : uint64 {
    var victim = 0ul
    var vtick = 0l
    for (uid, mr in keys(tab), values(tab)) {
        if (uid != keep && !(honor_pin && key_exists(g_pin, uid)) && (victim == 0ul || mr.tick < vtick)) {
            victim = uid
            vtick = mr.tick
        }
    }
    return victim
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

//! (live KV mirrors, resident mirror bytes) — the churn / LRU-cap gates read this.
def public metal_decode_mirror_stats() : tuple<mirrors : int64; bytes : uint64> =>
    (mirrors = long_length(g_mirrors), bytes = g_mirror_bytes)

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


def mirror_release(var mr : KVMirror) {
    mirror_sig_drop(mr.uid)
    if (mr.bytes > 0ul) {
        arena_free_slice(mr.koff, mr.bytes)
    }
    g_mirror_bytes -= mr.bytes
    mr.bytes = 0ul
}

//! Release every GPU object the driver holds — mirrors, weight regions, pools, PSOs, queue,
//! device (the tests' leak-gate rail, same contract as metal_prefill_shutdown). Lazily
//! re-initializes on the next served step; all mirrors rebuild from the CPU caches on demand.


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
//! binding has no remove, so per-session mirrors and the rebuild-prone arena stay out). Cheap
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
        residency_commit_said(g_rset_pending, int64(get_time_usec(t0)))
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

def mirror_evict_to_cap(cap_bytes : uint64; keep : uint64) {
    while (g_mirror_bytes > cap_bytes) {
        let victim = lru_victim(g_mirrors, keep, true)
        if (victim == 0ul) {   // only the live session's mirror remains
            return
        }
        mirror_release(g_mirrors[victim])
        g_mirrors |> erase(victim)
    }
}


var g_mirror_ring_slack = MIRROR_RING_SLACK_MIN   //! the rows past a ringed layer's window a slice's ring holds: the most one window of the process wrote, a power of two
let MIRROR_RING_SLACK_MIN = 512l   //! ... at the least: the window's floor, past every verify's and batch step's rows

//! a mirror slice's layout on model `t`: per layer (the NextN head last) its ring rows (0 = a row a position) and the element
//! prefixes of the flat layers' rows and of the rings' rows ahead of it - a sharer reads its donor's
struct MirrorLayout {
    @exact_size ring : array<int64>
    @exact_size flat_pre : array<int64>
    @exact_size ring_pre : array<int64>
    flat_total : int64   //! a position's elements over the flat layers
    ring_total : int64   //! every ring's rows' elements
    slack : int64
    key : int64          //! the model the layout is of: its prefix sum and layer count with the slack
}

var @scratch g_mirror_layout : MirrorLayout

var private g_mirror_ring_said = 0l   //! the layout key, at the floor slack, whose rings the run announced

//! the layout's identity for `t` under `slack`
def private mirror_layout_key(t : Model; slack : int64) : int64 {
    let n = long_length(t.kv_row_prefix)
    var k = hash_combine64(hash_combine64(uint64(n), uint64(slack)), uint64(t.config.sliding_window))
    k = hash_combine64(k, gpu_kv_ring_on() ? 1ul : 0ul)
    for (l in range64(n)) {
        k = hash_combine64(k, uint64(t.kv_row_prefix[l]))
    }
    return int64(k)
}

//! model `t`'s slice layout under the current slack (`kv_ring_rows` a sliding layer, ringed at every context); cached per model
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def mirror_layout_ensure(t : Model) {
    let key = mirror_layout_key(t, g_mirror_ring_slack)
    if (g_mirror_layout.key != key || empty(g_mirror_layout.ring)) {
        mirror_layout_build(t, key)
    }
}

[cold_path]   // once per model and slack
def private mirror_layout_build(t : Model; key : int64) {
    let c = t.config
    let n = long_length(t.kv_row_prefix)
    var m & = unsafe(g_mirror_layout)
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
        m.ring[l] = l < c.n_layers ? kv_ring_rows(c, l, 2147483647l, g_mirror_ring_slack) : 0l
        m.flat_pre[l] = m.flat_total
        m.ring_pre[l] = m.ring_total
        if (m.ring[l] > 0l) {
            m.ring_total += m.ring[l] * kvd
        } else {
            m.flat_total += kvd
        }
    }
    m.slack = g_mirror_ring_slack
    m.key = key
    let said = mirror_layout_key(t, MIRROR_RING_SLACK_MIN)
    if (said != g_mirror_ring_said) {
        g_mirror_ring_said = said
        kv_ring_announce(c, "metal decode", "their window plus the rows the longest window of the process writes ({m.slack} now)")
    }
}

//! model `t`'s current slice layout key (`mirror_layout_ensure`): a slice cut under another key re-cuts
def mirror_layout_key_of(t : Model) : int64 {
    mirror_layout_ensure(t)
    return g_mirror_layout.key
}

//! every ring's rows' elements on model `t`'s current layout: 0 = no layer ringed
def mirror_rings(t : Model) : int64 {
    mirror_layout_ensure(t)
    return g_mirror_layout.ring_total
}

//! layer l's slab base (bytes) within a mirror K or V plane of cap rows: the flat layers' rows ahead of it at the slice's cap,
//! then the rings' (`mirror_layout`); every KV codec is linear bytes-per-element for kvd % 32 == 0, so an element prefix scales
//! straight to bytes (gemma4's two kv-head classes included)
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def mirror_lbase(t : Model; dt : KVDtype; cap, l : int64) : int64 {
    mirror_layout_ensure(t)
    let m & = unsafe(g_mirror_layout)
    return cap * kv_row_bytes(dt, m.flat_pre[l]) + kv_row_bytes(dt, m.ring_pre[l])
}

//! position `pos`'s row of layer l, its byte offset past the layer's slab base: its slot of a ring (`kv_ring_row`), or the position
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def mirror_row_at(t : Model; dt : KVDtype; l, pos : int64) : int64 {
    mirror_layout_ensure(t)
    let m & = unsafe(g_mirror_layout)
    return kv_ring_row(pos, m.ring[l]) * kv_row_bytes(dt, layer_kv_dim(t.config, l))
}

//! layer l's ring rows on the current layout; 0 = a row a position
def mirror_ring(t : Model; l : int64) : int64 {
    mirror_layout_ensure(t)
    return g_mirror_layout.ring[l]
}

//! the K/V codecs a Metal mirror stores and the attention stamps read: the scalar pair and every block codec
def metal_kv_served(dt : KVDtype) : bool => dt == KVDtype.f16 || dt == KVDtype.f32 || kv_block_codec(dt)

//! layer l's flat-row prefix and ring-row prefix in a codec's route units (elements, or bytes under a block codec): the per-row
//! route forms step a stream's slice to the layer as `lay * cap + layr`
def mirror_route_lay(t : Model; dt : KVDtype; l : int64) : uint2 {
    mirror_layout_ensure(t)
    let m & = unsafe(g_mirror_layout)
    let blockc = kv_block_codec(dt)
    return uint2(uint(blockc ? kv_row_bytes(dt, m.flat_pre[l]) : m.flat_pre[l]), uint(blockc ? kv_row_bytes(dt, m.ring_pre[l]) : m.ring_pre[l]))
}

//! the slack a window of `npos` rows asks of model `t`'s rings: where it grows, every slice relayouts at its next prepare
//! (`mirror_prepare_rows`, the layout key) and no step encoded over the old layout runs
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def mirror_ring_ask(t : Model; npos : int64) {
    return if (npos <= g_mirror_ring_slack || mirror_rings(t) == 0l)
    var s = g_mirror_ring_slack
    while (s < npos) {
        s *= 2l
    }
    mirror_quiesce()
    g_mirror_ring_slack = s
    g_arena_epoch++
}

//! layer l's positions [lo, hi) as `kv_ring_runs` over its ring
def mirror_ring_pieces(t : Model; l, lo, hi : int64; blk : block<(p0, n, slot : int64) : void>) {
    kv_ring_runs(lo, hi, mirror_ring(t, l), blk)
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

//! whether the Metal home serves a model's QSA indexer over a mirror of these codecs: the indexer kernels built, the projection
//! halves in the blob, an f16 mirror, a key of whole 32-lanes
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def metal_qsa_on(t : Model; kdt, vdt : KVDtype) : bool {
    let c = t.config
    return (g_metal_qsa && c.indexer_ratio > 0l && kdt == vdt && qsa_gather_codec_ok(kdt) && !empty(t.qsa16blob)
        && c.indexer_head_size % 32l == 0l && g_pso_qsa_select != null)
}

//! whether the indexer's pick-list attention reads a mirror of codec `kdt`: its stamps at both heads built (f32 has none)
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

//! whether the all-queries form reads a mirror of codec `kdt`: the f16 stamp, or a block codec's where it built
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

//! a row's words in the pick lists: the count, the kept blocks and the unfinished one, to a whole 16
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def qsa_list_words(c : Config) : int64 => (c.indexer_top_k / c.indexer_ratio + 2l + 15l) / 16l * 16l

//! the bytes of a slice's indexer planes at `cap` rows: the raw keys, then the pooled keys; none where no indexer is served
def private mirror_qsa_bytes(t : Model; s : Session; cap : int64) : tuple<raw : uint64; pool : uint64> {
    return (raw = 0ul, pool = 0ul) if (!metal_qsa_on(t, s.kv_dtype_k, s.kv_dtype_v))
    let c = t.config
    let key = qsa_slot_count(c) * c.indexer_head_size * 2l
    return (raw = uint64(cap * key), pool = uint64(qsa_blocks_of(c, cap) * key))
}

// the slice mirror_prepare would build for (s, pos): chunked high-water cap (pow2 from 256, never past the session's own
// seq cap; a ring holds its own rows) and the K/V plane sizes - `vbytes` the V plane and the indexer's planes behind it
def private mirror_slice_shape(t : Model; s : Session; needed : int64) : tuple<cap : int64; kbytes : uint64; vbytes : uint64; qraw : uint64; qpool : uint64> {
    mirror_layout_ensure(t)
    let m & = unsafe(g_mirror_layout)
    var cap = 256l
    if (g_mirror_fixed_rows > 0l) {   //! a stated context: the slice is made once at it
        cap = g_mirror_fixed_rows
    } else {
        while (cap < needed) {
            cap *= 2l
        }
    }
    cap = clamp(cap, needed, t.config.seq_len)
    let q = mirror_qsa_bytes(t, s, cap)
    return (cap = cap, kbytes = uint64(cap * kv_row_bytes(s.kv_dtype_k, m.flat_total) + kv_row_bytes(s.kv_dtype_k, m.ring_total)),
            vbytes = uint64(cap * kv_row_bytes(s.kv_dtype_v, m.flat_total) + kv_row_bytes(s.kv_dtype_v, m.ring_total)) + q.raw + q.pool,
            qraw = q.raw, qpool = q.pool)
}

var private g_mirror_fixed_rows = 0l       //!< the widest stated context's rows: every slice is made at them, a model's own context bounding its slices; 0 = a slice doubles as its session grows
var private g_mirror_fixed_sessions = 0l   //!< ... and every stated session, which the arena opens for
var private g_mirror_fixed_rooms : array<tuple<sessions : int64; rows : int64>>   //!< each stated context still held

//! a serving context stated ahead of its sessions (`gpu_kv_fixed_room`), or one stated before withdrawn by its negated
//! `sessions`: the slices at the widest context held, the arena opened for every held session - every slot's sessions
//! share the one arena - and that many idle slices kept past the idle budget
def mirror_fixed_room(sessions : int64; rows : int64) {
    let r = max(rows, 0l)
    if (sessions >= 0l) {
        g_mirror_fixed_rooms |> push((sessions = sessions, rows = r))
    } else {
        let i = find_index_if(g_mirror_fixed_rooms) $(h) => h.sessions == -sessions && h.rows == r
        if (i >= 0) {
            g_mirror_fixed_rooms |> erase(i)
        }
    }
    g_mirror_fixed_sessions = 0l
    g_mirror_fixed_rows = 0l
    for (h in g_mirror_fixed_rooms) {
        g_mirror_fixed_sessions += h.sessions
        g_mirror_fixed_rows = max(g_mirror_fixed_rows, h.rows)
    }
}

var private g_mirror_regrows = 0l

//! Lifetime mirror slices rebuilt because their session outgrew them - none under a stated context.
def public metal_mirror_regrows : int64 => g_mirror_regrows

//! the stated contexts held: (every session, the widest rows), zeros where none is held
def public metal_mirror_fixed_room : tuple<sessions : int64; rows : int64> => (sessions = g_mirror_fixed_sessions, rows = g_mirror_fixed_rows)

var private g_mirror_device_max_probe = 0ul   //! a test's stand-in for the device's largest buffer; 0 = the device's

//! the device's largest buffer - the arena is one buffer, so neither a slice nor the arena grows past it
def private mirror_device_max_bytes : uint64 {
    return g_mirror_device_max_probe if (g_mirror_device_max_probe != 0ul)
    return g_dev != null ? metal_max_buffer_length(g_dev) : 0xFFFFFFFFFFFFFFFFul
}

//! a test's stand-in for the device's largest buffer (`bytes`; 0 reads the device's again): the refusal leg's seam
def public set_metal_mirror_device_max_probe_(bytes : uint64) {
    g_mirror_device_max_probe = bytes
}

//! the stand-in as set: 0 = the device's own bound
def public get_metal_mirror_device_max_probe_ : uint64 => g_mirror_device_max_probe

//! whether the device-bound refusal has been said since the mirrors' last reset
def public metal_mirror_refusal_said : bool => g_mirror_refusal_said

var private g_mirror_refusal_said = false   //! the device-bound refusal is logged once a model (the mirrors' reset clears it)

[cold_path]   // the refusal leg alone
def private mirror_refusal_say(total, ceil_bytes : uint64) {
    g_mirror_refusal_said = true
    to_log(LOG_WARNING, "dasLLAMA metal decode: a step's K/V mirror demand of {total >> 20ul} MiB passes the device's largest buffer ({ceil_bytes >> 20ul} MiB) - the batched step declines, its rows step one at a time\n")
}

//! the one-row prepare's refusal with nothing left to evict: a batch step's pinned rows (the batch driver's `mirror_reserve`
//! pre-grows for that case, silently), else a slice past the device's largest buffer or an arena already at it - the live
//! mirrors and the slice pass the device bound, said once
def private prepare_refused(kbytes, vbytes, ceil_bytes : uint64) : bool {
    return true if (!empty(g_pin))
    return false if (g_arena_bytes < ceil_bytes && kbytes + vbytes <= ceil_bytes)
    mirror_fits_device(kbytes + vbytes > ceil_bytes ? kbytes + vbytes : g_mirror_bytes + kbytes + vbytes)
    return true
}

//! a live demand of `total` bytes against the one bound the arena has - the device's largest buffer; false logs why once
[arch(at="../ARCHITECTURE_GPU_PREFILL_WINDOW.md#kv-mirror-arena")]
def private mirror_fits_device(total : uint64) : bool {
    let ceil_bytes = mirror_device_max_bytes()
    return true if (total <= ceil_bytes)
    if (!g_mirror_refusal_said) {
        mirror_refusal_say(total, ceil_bytes)
    }
    return false
}

let INDEX_REACH = 0x100000000ul   //! what a 32-bit index reaches: a span may end at it, its last unit the last index

//! the bytes a route entry counts in: the step a route-table kernel moves its arena planes by (`arena_step`)
let ROUTE_STEP_BYTES = 32ul

//! arena byte offset `off` as a route entry: a slice's start, or a layer's slab inside it - both lie on a route step
[arch(at="../ARCHITECTURE_GPU_PREFILL_WINDOW.md#kv-mirror-arena")]
def route_entry(off : uint64) : uint {
    assert((off & (ROUTE_STEP_BYTES - 1ul)) == 0ul)
    return uint(off / ROUTE_STEP_BYTES)
}

var private g_metal_draft_rows_probe = -1l   //! PROBE SEAM (`set_metal_draft_rows_`): a cell's ask in the knob's place; under 0 = none

//! PROBE SEAM: a cell's draft cut in `DASLLAMA_METAL_DRAFT_ROWS`' place (0 = the whole vocabulary, under 0 = the knob's)
def public set_metal_draft_rows_(rows : int64) {
    g_metal_draft_rows_probe = rows
}

//! the cut `set_metal_draft_rows_` last wrote (under 0 = none, the knob's)
def public get_metal_draft_rows_ : int64 => g_metal_draft_rows_probe

//! the classifier rows a speculative draft scores of `vocab`: the knob's lowest token ids, rounded up to whole groups of 256,
//! the home's own cut - the AMD device's - where the knob names none; 0, or `vocab` and past, scores every row
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#vk-draft-rows")]
def metal_draft_rows(vocab : int64) : int64 {
    let ask = g_metal_draft_rows_probe >= 0l ? g_metal_draft_rows_probe : g_env_metal.draft_rows
    return vk_draft_rows_of(ask < 0l ? -1l : (ask + 255l) & ~255l, VK_DRAFT_ROWS_AMD, vocab)
}

//! the arena byte `uid`'s slice starts at (0 = the arena's first slice, or no slice): a test's witness that a stream's slice
//! lies past another's
def public metal_mirror_slice_start_(uid : uint64) : uint64 => key_exists(g_mirrors, uid) ? g_mirrors[uid].koff : 0ul

//! the arena's buffer at `g_arena_bytes`, every byte of it free
def private arena_open {
    g_arena = metal_new_buffer(g_dev, g_arena_bytes)
    g_arena_free |> clear()
    g_arena_free |> push((off = 0ul, size = g_arena_bytes))
}

// release-all rebuild at `want` (clamped to the ceiling): every mirror re-uploads via its
// watermark, and the epoch bump invalidates any pre-encoded step whose kernels reference the
// OLD arena buffer. Callers must ensure nothing is pinned and no step is in flight.
[cold_path]   // arena (re)construction — the grow event, not the per-step path
def private arena_rebuild(want : uint64; ceil_bytes : uint64) {
    for (mr in values(g_mirrors)) {
        mirror_release(mr)
    }
    delete g_mirrors
    g_mirror_bytes = 0ul
    g_mirror_refusal_said = false
    metal_release(g_arena)
    g_arena_bytes = min(want, ceil_bytes)
    arena_open()
    g_arena_epoch++
    to_log(LOG_INFO, "dasLLAMA metal decode: KV mirror arena grown to {int(g_arena_bytes / (1024ul * 1024ul))}MB (ceiling {int(ceil_bytes / (1024ul * 1024ul))}MB)\n")
}

// the arena bytes session s will occupy after mirror_prepare(t, s, pos): its existing slice
// when capacity + dtypes already fit, else the rebuilt slice's size
def mirror_arena_demand(t : Model; s : Session; pos : int64) : uint64 {
    if (key_exists(g_mirrors, s.uid)) {
        let mr0 = g_mirrors[s.uid]
        if (mr0.cap_rows >= pos + 1l && mr0.kdt == s.kv_dtype_k && mr0.vdt == s.kv_dtype_v) {
            return mr0.bytes
        }
    }
    let shp = mirror_slice_shape(t, s, pos + 1l)
    return shp.kbytes + shp.vbytes
}

//! grow the arena until it can hold `total` bytes of slices, `largest` the biggest of them - the batch driver reserves its whole
//! step's demand through this before pinning any row (growth is a release-all rebuild, forbidden under pins); false = past the ceiling
[unused_argument(largest)]
def mirror_reserve(total, largest : uint64) : bool {
    let ceil_bytes = mirror_device_max_bytes()
    if (!mirror_fits_device(total)) {
        return false
    }
    if (g_arena == null) {
        g_arena_bytes = clamp(256ul * 1024ul * 1024ul, total, ceil_bytes)   // total <= ceiling here
        arena_open()
        return true
    }
    if (g_arena_bytes >= total) {
        return true
    }
    if (!empty(g_pin)) {
        return false
    }
    var want = g_arena_bytes
    while (want < total) {
        want *= 2ul
    }
    arena_rebuild(want, ceil_bytes)
    return true
}

// release-all rebuild sized for `total` — the batch driver's fragmentation fallback when the
// per-session prepares can't pack a step that DOES fit capacity-wise (exact-fit demand around
// older residents can strand contiguity). Callers unpin first; false = past the ceiling.
[cold_path, unused_argument(largest)]   // arena defrag = the occasional rebuild leg
def mirror_defrag(total, largest : uint64) : bool {
    let ceil_bytes = mirror_device_max_bytes()
    if (!mirror_fits_device(total) || !empty(g_pin) || g_arena == null) {
        return false
    }
    arena_rebuild(max(g_arena_bytes, total), ceil_bytes)
    return true
}

// Ensure s.uid's mirror exists, is big enough, and holds logical rows [0, pos) — the watermark
// contract (module header). Returns arena byte offsets; caller writes row `pos` GPU-side and
// advances the watermark only after the step + writeback complete. ok=false ⇒ decline to CPU.
def mirror_prepare(t : Model; var s : Session; pos : int64) : tuple<ok : bool; koff : uint64; voff : uint64; cap : int64> =>
    mirror_prepare_rows(t, s, pos, pos + 1l)

//! A released paged session's mirror stays for the next session whose leading pages are the same groups:
//! page i's allocation stamp, by the released session's uid.
var @scratch g_mirror_sigs : table<uint64; array<uint64>>
var private g_mirror_adopted_rows = 0l

//! Lifetime rows a session took over from a released session's mirror instead of uploading them.
def public metal_mirror_adopted_rows : int64 => g_mirror_adopted_rows

[cold_path]   //! a released mirror's signature goes once: at its adoption or its eviction
def private mirror_sig_drop(uid : uint64) {
    if (key_exists(g_mirror_sigs, uid)) {
        delete g_mirror_sigs[uid]
        g_mirror_sigs |> erase(uid)
    }
}

[cold_path]   // a session's release, reached through the pool's listener
def private mirror_orphan(var s : Session) {
    mirror_quiesce()
    if (!key_exists(g_mirrors, s.uid)) {
        return
    }
    let pr = s.kv_pool.page_rows
    let pages = min(min(g_mirrors[s.uid].watermark, s.n_past) / pr, long_length(s.block_table))
    if (pages > 0l && g_mirror_adopt) {
        g_mirror_sigs[s.uid] <- [for (i in range64(pages)); s.kv_pool.gen[s.block_table[i]]]
    }
}

var private g_mirror_adopt = true
var private g_mirror_uploaded_rows = 0l

//! A/B seat: a released session's mirror kept for the next session on the same pages - `DASLLAMA_METAL_MIRROR_ADOPT`'s setter twin.
def public set_metal_mirror_adopt(v : bool) {
    g_mirror_adopt = v
}

def public get_metal_mirror_adopt() : bool => g_mirror_adopt

//! Lifetime rows copied from a host KV cache into a mirror - what adoption and the mirror-fed prefill leave out.
def public metal_mirror_uploaded_rows : int64 => g_mirror_uploaded_rows

//! The rows a session of `row_bytes` a row fits in the arena at its one bound, the device's largest buffer - one slice holds both
//! planes; before a device is up nothing bounds them
def private mirror_rows_within_ceiling(row_bytes : int64) : int64 {
    let bound = mirror_device_max_bytes()
    return int64(0x7FFFFFFFFFFFFFFFul) if (bound == 0xFFFFFFFFFFFFFFFFul)
    return int64(bound) / max(row_bytes, 1l)
}

def private mirror_install_kv_room {
    set_gpu_kv_room_hook(@@mirror_rows_within_ceiling)
}

//! A Metal-image model's session whose whole context's K/V slice passes the device's own largest buffer - the one bound the
//! mirror arena has - refused at its creation, naming the rows the device holds: its decode would refuse mid-conversation
[cold_path, arch(at="../ARCHITECTURE_GPU_PREFILL_WINDOW.md#kv-mirror-arena")]
def private mirror_session_admit(model : Model; kdt, vdt : KVDtype) {
    return if (!model.metal_blob || !metal_common_init())
    mirror_layout_ensure(model)
    let m & = unsafe(g_mirror_layout)
    let flat = uint64(kv_row_bytes(kdt, m.flat_total) + kv_row_bytes(vdt, m.flat_total))
    let ring = uint64(kv_row_bytes(kdt, m.ring_total) + kv_row_bytes(vdt, m.ring_total))
    let bound = metal_max_buffer_length(g_dev)
    let need = uint64(model.config.seq_len) * flat + ring
    return if (need <= bound)
    let rows = bound > ring ? (bound - ring) / max(flat, 1ul) : 0ul
    panic("dasLLAMA metal: a session of {model.config.seq_len} rows of context needs {need >> 20ul} MiB of {kdt}/{vdt} K/V mirror, past the device's largest buffer ({bound >> 20ul} MiB) - the device holds {rows} rows of this model: cut the context (config.seq_len) to at most that")
}

[init]
def private mirror_orphan_register {
    register_kv_release_listener(@@mirror_orphan)
    register_gpu_home_shared(@@mirror_install_kv_room)
    mirror_install_kv_room()
    register_session_admit(@@mirror_session_admit)
    register_reload_prep(@@mirror_sigs_drop_all)
    register_reload_prep(@@mirror_ring_slack_reset)
    g_mirror_adopt = g_env_metal.mirror_adopt
    if (!g_mirror_adopt) {
        to_log(LOG_WARNING, "dasLLAMA metal decode: DASLLAMA_METAL_MIRROR_ADOPT=0 - a released session's mirror goes back to the arena and the next session uploads its rows\n")
    }
}

//! a model swap: the next model's rings are cut at its own windows from the floor, and no step encoded over the old layout runs
[cold_path]
def private mirror_ring_slack_reset {
    return if (g_mirror_ring_slack == MIRROR_RING_SLACK_MIN)
    g_mirror_ring_slack = MIRROR_RING_SLACK_MIN
    g_arena_epoch++
}

[cold_path]   // a model swap: the released mirrors' signatures name pages of the model going out
def private mirror_sigs_drop_all {
    delete g_mirror_sigs
}

//! Hand the released mirror sharing the most leading pages with `s` to `s`, its watermark at their end.
[arch(at="../ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-kv-mirror")]
def private mirror_adopt(s : Session; needed : int64) {
    if (s.kv_pool == null || empty(g_mirror_sigs)) {
        return
    }
    var best = 0ul
    var best_pages = 0l
    for (uid, sig in keys(g_mirror_sigs), values(g_mirror_sigs)) {
        continue if (!key_exists(g_mirrors, uid) || key_exists(g_pin, uid))
        let mr = g_mirrors[uid]
        continue if (mr.kdt != s.kv_dtype_k || mr.vdt != s.kv_dtype_v || mr.cap_rows < needed)
        let top = min(long_length(sig), long_length(s.block_table))
        var n = 0l
        while (n < top && sig[n] == s.kv_pool.gen[s.block_table[n]]) {
            n ++
        }
        if (n > best_pages) {
            best = uid
            best_pages = n
        }
    }
    if (best_pages == 0l) {
        return
    }
    var mr = g_mirrors[best]
    g_mirrors |> erase(best)
    mirror_sig_drop(best)
    mr.uid = s.uid
    mr.watermark = best_pages * s.kv_pool.page_rows
    mr.ring_stale = true   //! the rings hold the released session's last rows, not the shared opening's
    g_mirrors[s.uid] = mr
    g_mirror_adopted_rows += mr.watermark
}

var private g_mirror_quiesce : array<function<void>>

//! Subscribe a driver's retire-what-is-encoded-ahead step: `mirror_quiesce` runs it before the arena's slices move.
def register_mirror_quiesce(f : function<void>) {
    g_mirror_quiesce |> push(f)
}

//! No step that could still write a mirror row is in flight or encoded ahead.
def mirror_quiesce {
    for (f in g_mirror_quiesce) {
        invoke(f)
    }
    finish_pending_step()
}

//! `s` has a mirror of its codecs with room for `needed` rows, holding exactly rows [0, pos): preparing it moves nothing.
def mirror_stands(s : Session; pos, needed : int64) : bool {
    if (!key_exists(g_mirrors, s.uid)) {
        return false
    }
    let mr = g_mirrors[s.uid]
    return mr.cap_rows >= needed && mr.kdt == s.kv_dtype_k && mr.vdt == s.kv_dtype_v && mr.watermark == pos
}

//! The rows `uid`'s mirror holds after a driver wrote them device-side: [0, rows).
def mirror_set_watermark(uid : uint64; rows : int64) {
    if (key_exists(g_mirrors, uid)) {
        g_mirrors[uid].watermark = rows
    }
}

//! the record of a slice cut at arena offset `off`: the K plane, the V plane behind it, and in the V plane's tail the indexer's
//! raw keys (`qraw` bytes) then pooled keys (`qpool` bytes)
def private mirror_cut(t : Model; s : Session; off : uint64; cap : int64; kbytes, vbytes, qraw, qpool : uint64) : KVMirror
    => KVMirror(uid = s.uid, kdt = s.kv_dtype_k, vdt = s.kv_dtype_v, cap_rows = cap, koff = off, voff = off + kbytes,
        bytes = kbytes + vbytes, layout = mirror_layout_key_of(t), qsa = qraw > 0ul,
        qoff = off + kbytes + vbytes - qraw - qpool, qpool = off + kbytes + vbytes - qpool)

//! `mirror_prepare` with the capacity asked apart from the rows held: rows [0, pos) mirrored, room for `needed` rows.
//! the arena's first buffer, for a session whose slice is `slice_bytes` of `cap` rows: 256 MiB, or every stated session's slice
def private arena_open_for(slice_bytes : uint64; cap : int64; ceil_bytes : uint64) {
    g_arena_bytes = clamp(uint64(g_mirror_fixed_sessions) * slice_bytes, min(256ul * 1024ul * 1024ul, ceil_bytes), ceil_bytes)
    arena_open()
    if (g_mirror_fixed_rows > 0l) {
        mirror_fixed_said(cap, slice_bytes)
    }
}

//! the arena opened for a stated context, on one INFO line
[cold_path]
def private mirror_fixed_said(rows : int64; slice_bytes : uint64) {
    to_log(LOG_INFO, "dasLLAMA metal decode: KV mirror sized once for {g_mirror_fixed_sessions} session(s) of {rows} rows: {int64(slice_bytes >> 20ul)} MB a session, arena {int64(g_arena_bytes >> 20ul)} MB\n")
}

//! a mirror slice rebuilt for more rows, and the rows it took from the host cache again, on one INFO line
[cold_path]
def private mirror_regrow_said(cap0, cap1, rows, us : int64) {
    return if (!g_env_gpu.gpu_prof)
    to_log(LOG_INFO, "dasLLAMA metal decode: KV mirror slice outgrown at {cap0} rows, rebuilt at {cap1}: {rows} row(s) copied from the host cache again, {fmt(":.1f", double(us) / 1000.0lf)} ms\n")
}

def mirror_prepare_rows(t : Model; var s : Session; pos, needed : int64) : tuple<ok : bool; koff : uint64; voff : uint64; cap : int64> {
    let c = t.config
    let t_prep = ref_time_ticks()
    var outgrown = -1l   //!< the capacity of a slice this call rebuilt for more rows
    if (!key_exists(g_mirrors, s.uid)) {
        mirror_adopt(s, needed)
    }
    if (key_exists(g_mirrors, s.uid)) {
        // uid is never reused, so dtype can't legitimately change — a mismatch means a stale
        // record; capacity growth rebuilds too (watermark 0 → full re-upload from the CPU cache)
        let mr0 = g_mirrors[s.uid]   // cheap copy — fields tested off it, one lookup per statement
        if (mr0.cap_rows < needed || mr0.kdt != s.kv_dtype_k || mr0.vdt != s.kv_dtype_v || mr0.layout != mirror_layout_key_of(t)) {
            outgrown = mr0.cap_rows < needed ? mr0.cap_rows : -1l
            mirror_release(g_mirrors[s.uid])
            g_mirrors |> erase(s.uid)
        }
    }
    if (!key_exists(g_mirrors, s.uid)) {
        //! the arena grows on demand to the device's largest buffer - the cap bounds what idle mirrors keep, never a live slice;
        //! growth releases every mirror and rebuilds (re-mirror cost only) and never runs while pins are held
        let shp = mirror_slice_shape(t, s, needed)
        let cap = shp.cap
        let kbytes = shp.kbytes
        let vbytes = shp.vbytes
        let ceil_bytes = mirror_device_max_bytes()
        if (g_arena == null) {
            arena_open_for(kbytes + vbytes, cap, ceil_bytes)
        }
        var off = arena_alloc(kbytes + vbytes)
        while (off < 0l) {   // arena full — evict LRU until the slice fits (or nothing evictable)
            let victim = lru_victim(g_mirrors, s.uid, true)
            if (victim == 0ul) {
                if (prepare_refused(kbytes, vbytes, ceil_bytes)) {   // nothing left to evict: grow toward the ceiling, or refuse
                    return (ok = false, koff = 0ul, voff = 0ul, cap = 0l)
                }
                arena_rebuild(max(g_arena_bytes * 2ul, kbytes + vbytes), ceil_bytes)
            } else {
                mirror_release(g_mirrors[victim])
                g_mirrors |> erase(victim)
            }
            off = arena_alloc(kbytes + vbytes)
        }
        let mr = mirror_cut(t, s, uint64(off), cap, kbytes, vbytes, shp.qraw, shp.qpool)
        g_mirror_bytes += mr.bytes
        g_mirrors[s.uid] = mr
        // the evict target honors the RAW knob (a tiny cap is legitimate idle-eviction policy - the LRU churn tests rely on it)
        let cap_mb = uint64(g_mirror_cap_mb >= 0 ? g_mirror_cap_mb : g_mirror_cap_env)
        mirror_evict_to_cap(max(cap_mb * 1024ul * 1024ul, uint64(g_mirror_fixed_sessions) * mr.bytes), s.uid)   //! a stated context's slices are its room
    }
    g_tick++
    g_mirrors[s.uid].tick = g_tick
    if (pos < g_mirrors[s.uid].watermark) {   // rewind detected → re-mirror from scratch
        g_mirrors[s.uid].watermark = 0l
    }
    let wm = g_mirrors[s.uid].watermark
    let cap = g_mirrors[s.uid].cap_rows
    let koff = g_mirrors[s.uid].koff
    let voff = g_mirrors[s.uid].voff
    let ring_lo = g_mirrors[s.uid].ring_stale ? 0l : wm   //! the position the rings hold this history's rows from
    if (wm < pos || ring_lo < wm) {
        // gather logical rows [wm, pos) from the CPU cache (source of truth) — flat sessions are
        // one run, paged sessions gather through kv_runs; bytes move verbatim (same dtype); a ring takes its window alone
        mirror_layout_ensure(t)
        let m & = unsafe(g_mirror_layout)
        for (l in range64(c.n_layers + c.n_layer_nextn)) {   // draft slab rides the watermark contract
            continue if (kv_shared_layer(t, l))   // aliases the source slab — its upload covers l
            mirror_upload_layer(t, s, l, m.ring[l] > 0l ? max(ring_lo, pos - m.ring[l]) : wm, pos, koff + uint64(mirror_lbase(t, s.kv_dtype_k, cap, l)),
                voff + uint64(mirror_lbase(t, s.kv_dtype_v, cap, l)))
        }
        mirror_upload_qsa(t, s, wm, pos)
        g_mirror_uploaded_rows += pos - wm
        g_mirrors[s.uid].watermark = pos
        g_mirrors[s.uid].ring_stale = false
        if (outgrown >= 0l) {
            g_mirror_regrows++
            mirror_regrow_said(outgrown, cap, pos - wm, int64(get_time_usec(t_prep)))
        }
    }
    return (ok = true, koff = koff, voff = voff, cap = cap)
}

//! layer l's positions [lo, hi) from `s`'s cache into its slab at arena offsets `klb` / `vlb`: a flat cache's one run, a paged
//! cache's a physical run at a time, each cut where a ring's slots wrap (`mirror_row_at`)
[arch(at="../ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring")]
def private mirror_upload_layer(t : Model; var s : Session; l, lo, hi : int64; klb, vlb : uint64) {
    return if (hi <= lo)
    let c = t.config
    let kvd = layer_kv_dim(c, l)
    let krow = kv_row_bytes(s.kv_dtype_k, kvd)
    let vrow = kv_row_bytes(s.kv_dtype_v, kvd)
    let ring = mirror_ring(t, l)
    let nrun = kv_runs(s, lo, hi, s.kv_runs)
    unsafe {
        let ab = reinterpret<uint8?>(metal_buffer_contents(g_arena))
        let kbase = kv_layer_kbase(s, l, c.seq_len)
        let vbase = kv_layer_vbase(s, l, c.seq_len)
        for (r in range64(nrun)) {
            let j0 = s.kv_runs[r].j0
            let row0 = s.kv_runs[r].row0
            kv_ring_runs(j0, s.kv_runs[r].j1, ring) $(p0, n, slot) {
                let prow = row0 + (p0 - j0)
                memcpy(reinterpret<void?>(ab + klb + uint64(slot * krow)), reinterpret<void?>(kbase + prow * krow), n * krow)
                memcpy(reinterpret<void?>(ab + vlb + uint64(slot * vrow)), reinterpret<void?>(vbase + prow * vrow), n * vrow)
            }
        }
    }
}



var private @scratch g_mirror_qsa_keys : array<uint16>   //!< a move's raw keys between a slice and its session's host rows

//! the indexer layer of slot `slot`
def private qsa_slot_layer(c : Config; slot : int64) : int64 {
    var n = 0l
    for (l in range64(c.n_layers + c.n_layer_nextn)) {
        continue if (!layer_is_qsa(c, l))
        return l if (n == slot)
        n++
    }
    return -1l
}

//! The raw indexer keys of positions [lo, hi) from `s`'s host rows into its slice's key plane at `qoff`, and the blocks they
//! complete pooled into the plane at `qpool` on the host - the planes are host-visible memory. A session that brings rows up
//! holds their keys, else the call refuses by name: past the dense rows its attention would pick off another history's keys.
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def private mirror_upload_qsa(t : Model; var s : Session; lo, hi : int64) {
    let mq = g_mirrors[s.uid]   // a copy: the planes' offsets off one lookup
    return if (hi <= lo || !mq.qsa)
    let qoff = mq.qoff
    let qpool = mq.qpool
    let cap = mq.cap_rows
    let c = t.config
    let held = s.kv_pool != null ? s.kv_pool.qsa_plane && !s.kv_pool.qsa_keyless : qsa_host_rows_hold(s, hi)
    if (!held) {
        panic("dasLLAMA metal: a session at position {hi} brings no indexer keys of its own to its mirror - past {qsa_dense_rows(c)} positions its attention would pick from keys no row of it wrote")
    }
    let hs = c.indexer_head_size
    let slots = qsa_slot_count(c)
    let ratio = c.indexer_ratio
    let n = hi - lo
    g_mirror_qsa_keys |> grow_resize(slots * n * hs)
    unsafe {
        var keys = addr(g_mirror_qsa_keys[0])
        qsa_host_keys(t, s, lo, hi, keys, false)
        var ab = reinterpret<uint8?>(metal_buffer_contents(g_arena))
        var raw = reinterpret<uint16?>(ab + qoff)
        var pool = reinterpret<uint16?>(ab + qpool)
        let blocks = qsa_blocks_of(c, cap)
        for (slot in range64(slots)) {
            memcpy(reinterpret<void?>(raw + (slot * cap + lo) * hs), reinterpret<void?>(keys + slot * n * hs), n * hs * 2l)
            let l = qsa_slot_layer(c, slot)
            for (b in range64(lo / ratio, hi / ratio)) {   //! the blocks a row of the span completes
                qsa_pool_halves(t, l, b, raw + (slot * cap + b * ratio) * hs, pool + (slot * blocks + b) * hs)
            }
        }
    }
}

//! The raw indexer keys of positions [lo, hi) from `s`'s slice back into its host rows: the host is the keys' source of truth,
//! as it is the K/V rows'
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def mirror_qsa_writeback(t : Model; var s : Session; lo, hi : int64) {
    return if (hi <= lo || !key_exists(g_mirrors, s.uid) || !g_mirrors[s.uid].qsa)
    let c = t.config
    let hs = c.indexer_head_size
    let slots = qsa_slot_count(c)
    let n = hi - lo
    let cap = g_mirrors[s.uid].cap_rows
    let qoff = g_mirrors[s.uid].qoff
    g_mirror_qsa_keys |> grow_resize(slots * n * hs)
    unsafe {
        var keys = addr(g_mirror_qsa_keys[0])
        let raw = reinterpret<uint16?>(reinterpret<uint8?>(metal_buffer_contents(g_arena)) + qoff)
        for (slot in range64(slots)) {
            memcpy(reinterpret<void?>(keys + slot * n * hs), reinterpret<void?>(raw + (slot * cap + lo) * hs), n * hs * 2l)
        }
        qsa_host_keys(t, s, lo, hi, keys, true)
    }
}

//! a session's slice's indexer planes: their arena byte offsets and the rows a slot holds; `on` false on a mirror with none
def mirror_qsa_planes(uid : uint64) : tuple<on : bool; qoff : uint64; qpool : uint64; cap : int64> {
    return (on = false, qoff = 0ul, qpool = 0ul, cap = 0l) if (!key_exists(g_mirrors, uid) || !g_mirrors[uid].qsa)
    let mr = g_mirrors[uid]
    return (on = true, qoff = mr.qoff, qpool = mr.qpool, cap = mr.cap_rows)
}

//! whether a session's slice holds the indexer's planes: its record's own answer, or - no slice cut yet - what the cut gives it
def mirror_holds_qsa(t : Model; s : Session) : bool
    => key_exists(g_mirrors, s.uid) ? g_mirrors[s.uid].qsa : metal_qsa_on(t, s.kv_dtype_k, s.kv_dtype_v)

var private g_qsa_tab_cos, g_qsa_tab_sin : MetalBuffer?   //!< the rope table of every position a mirror's rows reach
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

// ===== deltanet recurrent-state mirrors (Wave D) — per-session GPU S + conv state =====
// Forward-only, NOT re-derivable: pos 0 zeroes, s.dn_pos == pos syncs from CPU, an evicted session's stash restores, else decline;
// every mirror is a slot of one pool buffer (the KV arena's rebuild re-uploads from CPU — impossible for state); layout == Session's.

[arch(at="../ARCHITECTURE_GPU_MTP.md#dn-mirror-pool")]
struct DnMirror {
    uid : uint64
    slot : int64                        //! the mirror's slot in the pool
    conv_off : uint64                   // byte offset of the conv-history region within a region
    region_bytes : uint64
    regions : int64                     // 2 for MTP-verify dual-store (cur flips on reject), else 1
    cur : int64                         // live region index
    bytes : uint64                      //! the slot: regions * region_bytes + the n-gram ring
    pos : int64                         // next position the GPU state expects (forward-only)
    tick : int64
}
var @scratch g_dn_mirrors : table<uint64; DnMirror>   // per-session; hot [] after key_exists is a hit
let DN_MIRRORS_MAX = 4      //! per-session state is big (35B: ~60MB) — the least recent mirror evicts into its stash
var private g_dn_mirrors_max = int64(DN_MIRRORS_MAX)   // grows to the widest batch served (dn_mirror_room)
var private g_dn_pool : MetalBuffer?   //! every mirror's slot, back to back
var private g_dn_pool_slots = 0l
var private g_dn_slot_bytes = 0ul
var private g_dn_pool_half = false   //! the pool's state planes are half floats; the history and the n-gram ring stay floats
var g_dn_pool_epoch = 0l   //! bumps when the pool moves - a step encoded over the old buffer is stale

//! An evicted mirror's live region and n-gram ring on the host, at the position it expects next.
struct private DnStash {
    pos : int64
    bytes : array<uint8>
}
var private @scratch g_dn_stash : table<uint64; DnStash>
var private g_dn_restores = 0l

//! the pool's state planes hold half floats: the recurrent stamps bound to it are the `_st16` ones
def dn_pool_state_half() : bool => g_dn_pool_half

//! a state element's bytes in the pool - what a state offset in the group table counts in
def dn_pool_state_elem() : uint64 => uint64(rdec_dn_state_elem_bytes(g_dn_pool_half))

var private g_dn_half_weights = 0ul   //! the loaded model (`model_planes_key`) the precision below was read for; 0 = none since the last load
var private g_dn_half = false

//! Whether a load of `t` keeps its recurrent state as halves on this home: the precision asked (`set_recurrent_state`), read
//! once a load - at the first recurrent step over the model - so naming another under live sessions moves no mirror
def dn_state_half(t : Model) : bool {
    let weights = model_planes_key(t)
    if (g_dn_half_weights != weights) {
        dn_state_half_read(t)
        g_dn_half_weights = weights
    }
    return g_dn_half
}

//! the load's precision read and said
[cold_path]   // once a load
def private dn_state_half_read(t : Model) {
    g_dn_half = dn_state_f16_for(t, true)
    if (g_dn_half) {
        to_log(LOG_INFO, "dasLLAMA metal: the recurrent state is half floats on the device (set_recurrent_state, the server's recurrent_state; `f32` keeps floats)\n")
    } else {
        dn_state_f32_say(t, "dasLLAMA metal", "Metal")
    }
}

def private dn_state_half_forget {
    g_dn_half_weights = 0ul
}

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def dn_mirror_room(n : int64) {
    g_dn_mirrors_max = max(g_dn_mirrors_max, n)
}

//! every mirror carries three regions: a step that must not touch the live state - a verify's shadow, the greedy chain's next
//! step - reads one and writes the next, and the chain's second step in flight writes a third while the first is unverified
let DN_REGIONS = 3l

//! the region a step reading `region` writes
def dn_region_next(region : int64) : int64 => (region + 1l) % DN_REGIONS

var private g_dn_owed = false                    //! a landed verify owes a mirror its kept rows' fold
var private g_dn_owed_settle : function<void>

//! Subscribe the decode driver's settle of the fold a mirror is owed (`dn_mirror_owes`).
def register_dn_owed_settle(f : function<void>) {
    g_dn_owed_settle = f
}

//! A mirror's stored state stands short of its position by rows a verify's tape holds (true), or none does: while one does,
//! every reader of a mirror region settles the fold first.
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#mtp-dn-fold")]
def dn_mirror_owes(on : bool) {
    g_dn_owed = on
}

def private dn_owed_settle {
    if (g_dn_owed) {
        invoke(g_dn_owed_settle)
    }
}

//! `uid`'s mirror is resident at `pos` with both regions - asked without settling a fold it is owed
def dn_mirror_resident_at(uid : uint64; pos : int64) : bool {
    return false if (!key_exists(g_dn_mirrors, uid))
    let mr = g_dn_mirrors[uid]
    return mr.pos == pos && mr.regions == DN_REGIONS
}

//! the live region of `uid`'s resident mirror - asked without settling a fold it is owed
def dn_mirror_cur(uid : uint64) : int64 => g_dn_mirrors[uid].cur

//! the region `uid`'s mirror holds live, and its state and history bases in the pool for region `region`
def dn_mirror_region_offs(uid : uint64; region : int64) : tuple<state_off : uint64; conv_off : uint64> {
    let mr = g_dn_mirrors[uid]
    let base = dn_slot_base(mr) + uint64(region) * mr.region_bytes
    return (state_off = base, conv_off = base + mr.conv_off)
}

//! the n-gram ring's base in the pool for `uid`'s mirror: past its regions, where `dn_mirror_prepare` places it
def dn_mirror_ple_off(uid : uint64) : uint64 {
    let mr = g_dn_mirrors[uid]
    return dn_slot_base(mr) + mr.region_bytes * uint64(mr.regions)
}

//! `uid`'s live region, while its mirror is resident at `pos` with both regions; -1 otherwise
def dn_mirror_cur_at(uid : uint64; pos : int64) : int64 {
    dn_owed_settle()
    return dn_mirror_resident_at(uid, pos) ? dn_mirror_cur(uid) : -1l
}

//! the step that wrote region `region` landed: the region is live, the mirror at `pos`
def dn_mirror_land(uid : uint64; region : int64; pos : int64) {
    if (key_exists(g_dn_mirrors, uid)) {
        g_dn_mirrors[uid].cur = region
        g_dn_mirrors[uid].pos = pos
    }
}

//! the pool every mirror's offsets index; it moves only inside `dn_mirror_prepare`
def dn_pool_buffer() : MetalBuffer? => g_dn_pool

//! the evicted mirrors a later prepare rebuilt on the device from their stash
def dn_mirror_restores() : int64 => g_dn_restores

//! `uid`'s recurrent state is held for it on the device or in its stash
def dn_mirror_holds(uid : uint64) : bool => key_exists(g_dn_mirrors, uid) || key_exists(g_dn_stash, uid)

//! the mirrors resident at once before the least recent evicts
def dn_mirrors_cap() : int64 => g_dn_mirrors_max

def private dn_slot_base(mr : DnMirror) : uint64 => uint64(mr.slot) * g_dn_slot_bytes

def private dn_slot_dev(mr : DnMirror) : uint8? {
    unsafe {
        return reinterpret<uint8?>(metal_buffer_contents(g_dn_pool)) + dn_slot_base(mr)
    }
}

//! every step that may still write a recurrent slot landed or retired - the pool moving, a slot changing hands, the host writing one
[cold_path]
def private dn_mirror_quiesce {
    mirror_quiesce()
}

//! Drops `uid`'s mirror and its stash: its slot is free for the next session.
def dn_mirror_drop(uid : uint64) {
    g_dn_mirrors |> erase(uid)
    g_dn_stash |> erase(uid)
}

//! The pool at `slots` slots of `slot_bytes`, its state planes halves under `half` - the slots it held keep their bytes; a new
//! slot size or state element drops every mirror.
[cold_path]   // the pool moves when the cap grows or the model changes
def private dn_pool_fit(slots : int64; slot_bytes : uint64; half : bool) {
    if (g_dn_pool != null && g_dn_slot_bytes == slot_bytes && g_dn_pool_half == half && g_dn_pool_slots >= slots) {
        return
    }
    dn_mirror_quiesce()   //! no step encoded ahead may write the pool that moves
    var nb = metal_new_buffer(g_dev, uint64(slots) * slot_bytes)
    if (g_dn_pool != null) {
        if (g_dn_slot_bytes == slot_bytes && g_dn_pool_half == half) {
            unsafe(memcpy(metal_buffer_contents(nb), metal_buffer_contents(g_dn_pool), int64(uint64(g_dn_pool_slots) * slot_bytes)))
        } else {
            delete g_dn_mirrors
            delete g_dn_stash
        }
        metal_release(g_dn_pool)
    }
    g_dn_pool = nb
    g_dn_pool_slots = slots
    g_dn_slot_bytes = slot_bytes
    g_dn_pool_half = half
    g_dn_pool_epoch++
}

//! a model swap frees a pool no live session holds a slot or stash in
[cold_path, arch(at="../ARCHITECTURE_GPU_MTP.md#dn-mirror-pool")]
def private dn_pool_drop_idle {
    return if (g_dn_pool == null || !empty(g_dn_mirrors) || !empty(g_dn_stash))
    dn_mirror_quiesce()   //! no step encoded ahead may write the pool that goes
    metal_release(g_dn_pool)
    g_dn_pool = null
    g_dn_pool_slots = 0l
    g_dn_slot_bytes = 0ul
    g_dn_pool_half = false
    g_dn_pool_epoch++
}

[init]
def private dn_pool_reload_register {
    register_reload_prep(@@dn_pool_drop_idle)
    register_reload_prep(@@dn_state_half_forget)
}

//! A free slot of `slot_bytes`, the pool grown when every slot holds a mirror.
def private dn_slot_alloc(slot_bytes : uint64; half : bool) : int64 {
    if (g_dn_pool == null || g_dn_slot_bytes != slot_bytes) {
        dn_pool_fit(1l, slot_bytes, half)
    }
    for (slot in range64(g_dn_pool_slots)) {
        var used = false
        for (mr in values(g_dn_mirrors)) {
            used = used || mr.slot == slot
        }
        return slot if (!used)
    }
    let slot = g_dn_pool_slots
    dn_pool_fit(clamp(2l * g_dn_pool_slots, slot + 1l, max(slot + 1l, g_dn_mirrors_max)), slot_bytes, half)
    return slot
}

//! The least recent mirror leaves the pool for the host: its live region and ring land in its stash.
[cold_path]   // past the cap alone
def private dn_mirror_evict(victim : uint64) {
    let mr = g_dn_mirrors[victim]
    if (mr.pos > 0l) {
        let rb = mr.region_bytes
        let ring = mr.bytes - rb * uint64(mr.regions)
        var st = DnStash(pos = mr.pos)
        st.bytes |> reserve(int64(rb + ring))
        st.bytes |> resize(int64(rb + ring))
        unsafe {
            let dev = dn_slot_dev(mr)
            memcpy(addr<void?>(st.bytes[0]), reinterpret<void?>(dev + uint64(mr.cur) * rb), int64(rb))
            if (ring > 0ul) {
                memcpy(addr<void?>(st.bytes[int64(rb)]), reinterpret<void?>(dev + rb * uint64(mr.regions)), int64(ring))
            }
        }
        g_dn_stash |> emplace(victim, st)
    }
    g_dn_mirrors |> erase(victim)
}

//! `uid`'s mirror is resident at `pos`, or its stash stands there to rebuild it
def dn_mirror_at(uid : uint64; pos : int64) : bool => (key_exists(g_dn_mirrors, uid) && g_dn_mirrors[uid].pos == pos) || (key_exists(g_dn_stash, uid) && g_dn_stash[uid].pos == pos)

//! `uid`'s live state base in the pool while its mirror stands resident at `pos`, else ~0
def dn_mirror_live_off(uid : uint64; pos : int64) : uint64 {
    dn_owed_settle()
    return ~0ul if (!key_exists(g_dn_mirrors, uid) || g_dn_mirrors[uid].pos != pos)
    let mr = g_dn_mirrors[uid]
    return dn_slot_base(mr) + uint64(mr.cur) * mr.region_bytes
}

//! Test seam: `uid`'s mirror evicts as the LRU would evict it.
def dn_mirror_evict_now(uid : uint64) {
    dn_owed_settle()
    if (key_exists(g_dn_mirrors, uid)) {
        dn_mirror_quiesce()
        dn_mirror_evict(uid)
    }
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

//! The host's f32 state against the pool's state plane at `dev`, which holds halves under `g_dn_pool_half`: the pool's
//! elements widen into the host under `to_host`, the host's narrow into the pool otherwise.
def private dn_state_span_copy(var host : array<float>; var dev : uint8?; to_host : bool) {
    if (!g_dn_pool_half) {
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

//! The session's host state and conv arrays against the mirror's region `region`, and the n-gram ring against
//! its one copy past the regions: mirror to host under `to_host`, host to mirror otherwise.
def private dn_mirror_copy(var s : Session; mr : DnMirror; region : int64; to_host : bool) {
    var dev = dn_slot_dev(mr)
    let base = uint64(region) * mr.region_bytes
    unsafe {
        dn_state_span_copy(s.dn_state, dev + base, to_host)
        dn_spans_copy(s.dn_conv_state, s.ple_conv_hist, dev + base + mr.conv_off, dev + mr.region_bytes * uint64(mr.regions), to_host)
    }
}

//! A region is [state planes][conv planes]; the n-gram PLE conv ring sits ONCE past every region - it rides
//! the recurrent mirror because it is the same kind of state (forward-only, per session, synced from the CPU
//! prefix), but the verify's shadow flip must never retire it: its rows land only for committed positions
def dn_mirror_prepare(var s : Session; pos : int64; half : bool) : tuple<ok : bool; buf : MetalBuffer?; state_off : uint64; conv_off : uint64; state_alt : uint64; conv_alt : uint64; ple_off : uint64> {
    dn_owed_settle()
    let regions = DN_REGIONS
    let sbytes = uint64(long_length(s.dn_state) * rdec_dn_state_elem_bytes(half))
    let cbytes = uint64(long_length(s.dn_conv_state)) * 4ul
    let pbytes = uint64(long_length(s.ple_conv_hist)) * 4ul
    let rb = sbytes + cbytes
    let total = rb * uint64(regions) + pbytes
    if (sbytes == 0ul) {
        return (ok = false, buf = null, state_off = 0ul, conv_off = 0ul, state_alt = 0ul, conv_alt = 0ul, ple_off = 0ul)
    }
    if (g_dn_pool != null && (g_dn_slot_bytes != total || g_dn_pool_half != half)) {
        dn_pool_fit(1l, total, half)
    }
    let have = key_exists(g_dn_mirrors, s.uid)
    let cpu_prefix = s.dn_pos == pos
    let stashed = !have && pos != 0l && key_exists(g_dn_stash, s.uid) && g_dn_stash[s.uid].pos == pos
    if (!have && pos != 0l && !cpu_prefix && !stashed) {
        return (ok = false, buf = null, state_off = 0ul, conv_off = 0ul, state_alt = 0ul, conv_alt = 0ul, ple_off = 0ul)
    }
    if (!have) {
        if (long_length(g_dn_mirrors) >= g_dn_mirrors_max) {
            dn_mirror_quiesce()   //! a step encoded ahead may still write the slot the eviction hands to this session
        }
        while (long_length(g_dn_mirrors) >= g_dn_mirrors_max) {
            dn_mirror_evict(lru_victim(g_dn_mirrors, 0ul, false))
        }
        let slot = dn_slot_alloc(total, half)
        g_dn_mirrors[s.uid] = DnMirror(uid = s.uid, slot = slot,
            conv_off = sbytes, region_bytes = rb, regions = regions, cur = 0l, bytes = total, pos = -1l)
        if (stashed) {
            let mr = g_dn_mirrors[s.uid]
            unsafe {
                let dev = dn_slot_dev(mr)
                memcpy(reinterpret<void?>(dev), addr<void?>(g_dn_stash[s.uid].bytes[0]), int64(rb))
                if (pbytes > 0ul) {
                    memcpy(reinterpret<void?>(dev + rb * uint64(regions)), addr<void?>(g_dn_stash[s.uid].bytes[int64(rb)]), int64(pbytes))
                }
            }
            g_dn_mirrors[s.uid].pos = pos
            g_dn_restores++
        }
    }
    g_dn_stash |> erase(s.uid)
    if (pos == 0l || g_dn_mirrors[s.uid].pos != pos) {
        dn_mirror_quiesce()   //! the host writes the slot below: no step encoded ahead may still write any region
    }
    if (pos == 0l) {
        // fresh conversation: zero every region (dn_reset's GPU half). Safe on unified memory —
        // no step of this session is in flight at pos 0 (spec is clipped for recurrent models)
        unsafe {
            memset8(dn_slot_dev(g_dn_mirrors[s.uid]), 0u8, int(total))
        }
        g_dn_mirrors[s.uid].cur = 0l
        g_dn_mirrors[s.uid].pos = 0l
    } elif (g_dn_mirrors[s.uid].pos != pos) {
        if (!cpu_prefix) {
            return (ok = false, buf = null, state_off = 0ul, conv_off = 0ul, state_alt = 0ul, conv_alt = 0ul, ple_off = 0ul)
        }
        // the CPU ran positions [0, pos) — its state is the source of truth; sync it into region 0
        dn_mirror_copy(s, g_dn_mirrors[s.uid], 0l, false)
        g_dn_mirrors[s.uid].cur = 0l
        g_dn_mirrors[s.uid].pos = pos
    }
    g_tick++
    g_dn_mirrors[s.uid].tick = g_tick
    let mr = g_dn_mirrors[s.uid]   // cheap copy — one lookup per statement (table re-hash safety)
    let sb = dn_slot_base(mr)
    let base = sb + uint64(mr.cur) * mr.region_bytes
    let alt = sb + uint64(dn_region_next(mr.cur)) * mr.region_bytes
    return (ok = true, buf = g_dn_pool, state_off = base, conv_off = base + mr.conv_off,
        state_alt = alt, conv_alt = alt + mr.conv_off, ple_off = sb + mr.region_bytes * uint64(mr.regions))
}

//! the mirror's live region into the session's host arrays, `dn_pos` the mirror's position: the host
//! copy is what a snapshot reads, and the Metal drivers leave it where the session started; an
//! evicted session's stash lands there the same way
def private dn_mirror_to_host(var s : Session) {
    dn_owed_settle()
    if (!key_exists(g_dn_mirrors, s.uid)) {
        if (key_exists(g_dn_stash, s.uid) && g_dn_stash[s.uid].pos != s.dn_pos) {
            let sbytes = long_length(s.dn_state) * int64(dn_pool_state_elem())
            let cbytes = long_length(s.dn_conv_state) * 4l
            unsafe {
                var st = addr(g_dn_stash[s.uid].bytes[0])   //! a stash is a region in the pool's own layout
                dn_state_span_copy(s.dn_state, st, true)
                dn_spans_copy(s.dn_conv_state, s.ple_conv_hist, st + sbytes, st + sbytes + cbytes, true)
            }
            s.dn_pos = g_dn_stash[s.uid].pos
        }
        return
    }
    let mr = g_dn_mirrors[s.uid]
    if (mr.pos < 0l || mr.pos == s.dn_pos) {
        return
    }
    dn_mirror_copy(s, mr, mr.cur, true)
    s.dn_pos = mr.pos
}

//! A released session's mirror and stash leave: no step reads them again, and the slot is the next session's.
[cold_path]   // a session's release
def private dn_mirror_released(uid : uint64) {
    if (key_exists(g_dn_mirrors, uid)) {
        dn_mirror_quiesce()   //! a step encoded ahead may still write the slot the next session takes
    }
    dn_mirror_drop(uid)
}

[init]
def private dn_mirror_host_sync_register {
    register_dn_host_sync(@@dn_mirror_to_host)
    register_session_release_listener(@@dn_mirror_released)
}

// the step served and its command buffer completed — the GPU state now holds position pos's update
def dn_mirror_advance(uid : uint64; pos : int64) {
    if (key_exists(g_dn_mirrors, uid)) {
        let p0 = g_dn_mirrors[uid].pos
        g_dn_mirrors[uid].pos = max(p0, pos + 1l)
    }
}

//! the live region's position moved with no flip: a reject's replay rewrote the live region in place for a shorter accept
def dn_mirror_set_pos(uid : uint64; pos : int64) {
    if (key_exists(g_dn_mirrors, uid)) {
        g_dn_mirrors[uid].pos = pos
    }
}

// MTP verify reject: the shadow region holds the post-row0 state — make it live (zero copies)
def dn_mirror_flip(uid : uint64; pos : int64) {
    if (key_exists(g_dn_mirrors, uid)) {
        let cur = g_dn_mirrors[uid].cur
        g_dn_mirrors[uid].cur = dn_region_next(cur)
        g_dn_mirrors[uid].pos = pos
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

// tq4-mirror rope+store: one threadgroup per head (the FWHT spans it); mirror rows bind twice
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
var private g_mirror_cap_env = 4096   // DASLLAMA_METAL_KV_MIRROR_MB, resolved at init; the default stands until then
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

// ===== the kernel coverage census (REVIEW: "A new GPU kernel ships with a small model in the kernel coverage suite") =====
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

//! Log the census (`kernel_coverage_report`): every compiled kernel, a never-dispatched one warned.
def public metal_kernel_coverage_report {
    var inscope cov <- metal_kernel_coverage()
    kernel_coverage_report("metal", "compiled", cov)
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
    @scratch dn_uids : array<uint64>   //!< the recurrent rows: each session's DnMirror advances when the step commits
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
    @scratch @exact_size lrowb : array<int64>      //!< hetero (gemma4): per-layer row bytes; uniform models read one value per layer
    @scratch @exact_size lring : array<int64>      //!< per-layer ring rows: a sliding layer's row at `kv_ring_row` of its position
    @scratch @exact_size lkbase : array<int64>     //!< per (row i, layer l) flattened i * n_layers + l (caps differ per row)
    @scratch @exact_size lvbase : array<int64>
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
    qsa_model : Model const?      //!< the model whose indexer keys the step's rows wrote, landed with their K/V rows; null = none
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
    L.qsa_model = null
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
//! work reads the mirror, so the next step's prepare must not re-upload it from the (not yet
//! written back) CPU cache; the landing calls it again, never regressing the mark.
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#batch-pre-encode")]
def mark_rows_committed(L : BatchLanding) {
    for (uid, pos in L.uids, L.positions) {
        if (key_exists(g_mirrors, uid)) {
            let wm0 = g_mirrors[uid].watermark
            g_mirrors[uid].watermark = max(wm0, pos + 1l)
        }
    }
    for (u, p in L.dn_uids, L.dn_pos) {   //! the recurrent mirrors move with the K/V watermark: queue order writes the state first
        dn_mirror_advance(u, p)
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

def finish_pending_step {   // nolint:STYLE038 — the pipeline join: wait/error/stats/release/readback share the step's locals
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
    g_us_bwait += int64(get_time_usec(ts_wait))
    if (empty(err)) {
        let ts_rb = ref_time_ticks()
        unsafe {
            if (L.xb != null) {   // sync CPU-classifier path only — pipe skips it (stale)
                memcpy(L.xb_dst, metal_buffer_contents(L.xb), L.xb_bytes)
            }
            let ab = reinterpret<uint8?>(metal_buffer_contents(g_arena))
            let lgp = L.blog != null ? reinterpret<uint8?>(metal_buffer_contents(L.blog)) : null
            for (i in range64(L.nrows)) {
                var sp = L.sessions[i]
                let pos = L.positions[i]
                let prow = kv_phys_row(*sp, pos)
                for (l in range64(L.layers)) {
                    let rowb_l = L.lrowb[l]
                    let fb = i * L.layers + l
                    let mrow = kv_ring_row(pos, L.lring[l])
                    memcpy(reinterpret<void?>(kv_layer_kbase(*sp, l, L.seq) + prow * rowb_l),
                        reinterpret<void?>(ab + (L.koffs[i] + uint64(L.lkbase[fb] + mrow * rowb_l))), rowb_l)
                    memcpy(reinterpret<void?>(kv_layer_vbase(*sp, l, L.seq) + prow * rowb_l),
                        reinterpret<void?>(ab + (L.voffs[i] + uint64(L.lvbase[fb] + mrow * rowb_l))), rowb_l)
                }
                if (lgp != null && !L.sameslab) {
                    memcpy(addr < void? >(sp.logits[0]),
                        reinterpret<void?>(lgp + i * L.vocab * 4l), L.vocab * 4l)
                }
                land_row_carry(L, *sp, i, pos)
                if (L.qsa_model != null) {
                    mirror_qsa_writeback(*L.qsa_model, *sp, pos, pos + 1l)
                }
            }
            if (L.sameslab && L.nrows > 0l) {
                land_sameslab_rows(L, lgp)
            }
        }
        mark_rows_committed(L)   // never regress the optimistic commit-time mark
        g_us_breadback += int64(get_time_usec(ts_rb))
        for (u, p in L.dn_uids, L.dn_pos) {   // the GPU state now holds each recurrent row's update
            dn_mirror_advance(u, p)
        }
        g_batch_steps++
        g_batch_rows += L.nrows
    } else {
        to_log(LOG_ERROR, "dasLLAMA metal batch decode: dispatch failed ({err}) - pipelined step lost\n")   // nolint:PERF028,PERF026,LINT019 — error path; the re-upload it triggers dwarfs the log
        // the optimistic commit-time watermark now overstates the mirror (its rows are garbage at
        // and above this step's positions) — force a full re-upload from the CPU truth
        for (uid in L.uids) {
            if (key_exists(g_mirrors, uid)) {
                g_mirrors[uid].watermark = 0l
            }
        }
        for (u in L.dn_uids) {   //! a failed step leaves the recurrent state neither live nor re-derivable
            dn_mirror_drop(u)
        }
        g_land_err = true
        batch_decline(MetalDecodeDecline.gpu_error)
    }
    release_landing(L)
}

//! Complete any in-flight pipelined GPU decode step (the encode-ahead rails), landing its logits
//! and KV writeback. Benches call this before closing a timing window; no-op when nothing pends.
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
    g_mirror_cap_env = g_env_metal.kv_mirror_mb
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

def private metal_install_dn_room {
    set_moe_gpu_dn_room_hook(@@dn_mirror_room)
    set_gpu_kv_fixed_room_hook(@@mirror_fixed_room)
}

[init]
def private metal_weights_listener_register {
    register_weights_epoch_listener(@@metal_weights_drop)
    register_weights_release_listener(@@metal_weights_released)
    register_gpu_home_shared(@@metal_install_dn_room)
    metal_install_dn_room()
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
    for (mr in values(g_mirrors)) {
        mirror_release(mr)
    }
    delete g_mirrors
    delete g_dn_mirrors
    delete g_dn_stash
    if (g_dn_pool != null) {
        metal_release(g_dn_pool)
        g_dn_pool = null
    }
    g_dn_pool_slots = 0l
    g_dn_slot_bytes = 0ul
    g_mirror_bytes = 0ul
    g_mirror_refusal_said = false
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

//! The IQ4_XS codebook (kvalues_iq4nl) as four packed words, selected + byte-extracted - no
//! table memory, the k6 sign trick widens the byte. Shared by the kernels file's GEMV/mv set
//! and the prefill file's tensor twins, which is why it lives here.
def public iq4_lut(q : uint) : float {
    let w = q < 8u ? (q < 4u ? 3215825025u : 4142587343u) : (q < 12u ? 639175937u : 1901675829u)
    return float((int((w >> ((q & 3u) * 8u)) & 255u) ^ 128) - 128)
}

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

// the half-payload envelope twin: same bands over float16 buffers
def race_envelope_ok_h(ba, bb : MetalBuffer?; count : int; var note : string&) : bool {
    var maxref = 0.0lf
    var maxdiff = 0.0lf
    unsafe {
        let pb = reinterpret<float16?>(metal_buffer_contents(ba))
        let pt = reinterpret<float16?>(metal_buffer_contents(bb))
        for (i in range(count)) {
            maxref = max(maxref, abs(double(float(pb[i]))))
            maxdiff = max(maxdiff, abs(double(float(pt[i])) - double(float(pb[i]))))
        }
    }
    if (maxdiff > 0.05lf * maxref + 1e-6lf) {
        note = "twin OUTPUT MISMATCH maxdiff={maxdiff} maxref={maxref}"
        return false
    }
    return true
}

// eligibility envelope: f16-staging noise passes, a garbage twin lands at O(max)
def race_envelope_ok(ba, bb : MetalBuffer?; count : int; var note : string&) : bool {
    var maxref = 0.0lf
    var maxdiff = 0.0lf
    unsafe {
        let pb = reinterpret<float?>(metal_buffer_contents(ba))
        let pt = reinterpret<float?>(metal_buffer_contents(bb))
        for (i in range(count)) {
            maxref = max(maxref, abs(double(pb[i])))
            maxdiff = max(maxdiff, abs(double(pt[i]) - double(pb[i])))
        }
    }
    if (maxdiff > 0.05lf * maxref + 1e-6lf) {
        note = "twin OUTPUT MISMATCH maxdiff={maxdiff} maxref={maxref}"
        return false
    }
    note = "twin within envelope: maxdiff={maxdiff} <= 5% of maxref={maxref}"
    return true
}

//! Both arms timed and within the envelope -> the faster wins; "tensor" is the second arm.
//! `half` compares the two payloads as f16.
def kq_race_verdict(var res : MetalTensorRaceResult; by_a, by_b : MetalBuffer?; count : int; half : bool = false) {
    if (res.base_ms < 0.0lf || res.twin_ms < 0.0lf) {
        res.winner = res.base_ms < 0.0lf ? "" : "simdgroup"
        res.note = "dispatch failed"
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

// interleaved adjacent A/B pair — separate per-side blocks read the box's thermal/clock ramp
// as a phantom winner (reds-dig2; sequential blocks INVERTED m4's kq verdicts). Best-of/side;
// ~150ms of burn first, else round 1 bills the governor's ramp to the base side alone.
def race_pair_ms(queue : MetalCommandQueue?; reps : int; var base_ms, twin_ms : double&;
                 base_blk : block<(enc : MetalComputeEncoder?) : void>;
                 twin_blk : block<(enc : MetalComputeEncoder?) : void>) {
    base_ms = -1.0lf
    twin_ms = -1.0lf
    var err = ""
    var best_b = -1.0lf
    var best_t = -1.0lf
    var burn_ms = 0.0lf   // clock: control — GPU burn budget, ramps the clock governor before round 1
    var burn_rounds = 0   //! round cap: a device whose timestamps read 0.0 must not spin the budget loop forever
    while (burn_ms < 150.0lf && burn_rounds < 2048) {
        var gb = 0.0lf
        let okb = with_compute_encoder_timed(queue, err, gb) $(enc) {
            invoke(base_blk, enc)
        }
        var gt = 0.0lf
        let okt = okb && with_compute_encoder_timed(queue, err, gt) $(enc) {
            invoke(twin_blk, enc)
        }
        return if (!okb || !okt)
        burn_ms += gb + gt
        burn_rounds++
    }
    for (r in range(reps + 1)) {
        var g1 = 0.0lf
        var g2 = 0.0lf
        let okb = with_compute_encoder_timed(queue, err, g1) $(enc) {
            invoke(base_blk, enc)
        }
        let okt = okb && with_compute_encoder_timed(queue, err, g2) $(enc) {
            invoke(twin_blk, enc)
        }
        return if (!okb || !okt)
        if (r > 0) {
            if (best_b < 0.0lf || g1 < best_b) {
                best_b = g1
            }
            if (best_t < 0.0lf || g2 < best_t) {
                best_t = g2
            }
        }
    }
    base_ms = best_b
    twin_ms = best_t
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
