options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gpu_tier shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_lever
require dasllama/dasllama_boot_restore
require daslib/strings_boost   // starts_with: the decline counter's unsay walk
require dasllama/dasllama_env      // env-driven route defaults + noisy gate
require dasllama/dasllama_config   // DlimVulkanConfig — the dry-bake seam's config argument
require daslib/fio                 // describe_pending_dynamic_modules — the absent-backend diagnostic
require daslib/algorithm
require math
require dasllama/dasllama_gpu_math public   // sel_lane_val: the lane floor the landing's readers share with the kernels
require daslib/jobque_profile   // nolint:STYLE030 - JOBQUE_PROFILING_ENABLED and profile_marker (dec_lap_mark) fold away under static_if when profiling is off

// The discrete homes' seam (SPI): hook types, install/unset slots, want/status state, and the
// engine-facing forwarders of the resident whole-stack driver (rdec_*) and its expert stacks.
// Hooks live HERE (not dasllama_common) so the engine never names a GPU symbol directly.
typedef MoeGpuUploadFn = function<(wq : uint8 const?; ws : uint8 const?; woff : int64; n : int64; rows : int64; fmt : int; stream : bool) : bool>
typedef MoeGpuDropFn = function<(n : int; stream : bool) : void>
// The f16-fed expert chain: the window's f32 activation rows (npos x n, one per position)
// in place of the gathered quant image - the tier gathers, converts and combines device-side
typedef MoeGpuFfnXfFn = function<(var goutp : float?; offs1 : int64 const?; offs3 : int64 const?; offs2 : int64 const?; nregions : int64; xp : float const?; wp : float const?; invp : uint const?; n : int64; nfe : int64; nrows : int64; npos : int64; f1 : int; f3 : int; f2 : int; is_gelu : bool) : void>
typedef MoeGpuFfnXfOkFn = function<(npos : int64; n : int64; f1 : int; f3 : int; f2 : int) : bool>
[unused_argument(wq, ws, woff, n, rows, fmt, stream)]
def private moe_gpu_unset_upload(wq : uint8 const?; ws : uint8 const?; woff : int64; n : int64; rows : int64; fmt : int; stream : bool) : bool =>
    false

[unused_argument(n, stream)]
def private moe_gpu_unset_drop(n : int; stream : bool) {
    panic("dasLLAMA: GPU stack drop hit without an installed GPU tier")
}

var g_moe_gpu_upload = @@moe_gpu_unset_upload
var g_moe_gpu_drop = @@moe_gpu_unset_drop
var g_moe_gpu_installed = false

// ===== the resident whole-stack decode driver hooks =====
// The tier registers these; common reaches the driver through them, so the engine never names a GPU
// symbol. reserve/place fill the arenas; prepare/norms/set_layer/set_cls build it; token runs one forward.
typedef RdecReserveFn = function<(fmt : int; cap_blocks : int64) : bool>
typedef RdecPlaceFn = function<(wq : array<uint8>; ws : array<uint8>; n : int64; rows : int64; fmt : int) : int64>
//! The deltanet geometry a hybrid model hands the resident driver at prepare; `cd == 0` = no
//! recurrent layers. `ba_f32`: the beta/alpha rows are f32 (uploaded whole through
//! `rdec_upload_dn_ba`, read as f32) rather than arena planes in their tags' formats.
struct RdecDnGeom {
    cd, kd, di, nvh, nkh, ds, dconv : int64
    ba_f32 : bool
    zsig : bool    //! the out-gate is sigmoid(z) (qwen4exp) instead of silu(z): the step and scan kernels' `ZSIG` stamps serve
    state_f16 : bool   //! the load keeps the state on the device as half floats: the plan charges and the driver stamps an element of two bytes
}
let public RDEC_NROW_MAX = 16l   //! the rows the N-row token command steps at once, the per-row planes' height: two of the N-column GEMV leaves' eight-column tiles, the depth-8 verify's nine rows and the short window's peel
let public CUD_NROW_MAX = 64l   //! ... on the CUDA home: four of its rows tensor leaf's sixteen-column feed sets, two of its thirty-two-column tiles
let public RDEC_CODEC_BYTE_SPAN = 4_294_967_296l   //! the bytes of a block-codec K/V mirror side its kernels address by a 32-bit byte offset: the whole side, or one region's slice of it (`moe_gpu_mirror_regions_apart`)
let public RDEC_EXPERTS_MAX = 512l   //! the experts a routed layer's select and bucket schedule reach on the device: a workgroup of 256 threads two logits deep, or of 512
let public RDEC_ROUTED_SLOTS = 160l   //! the routed slots a decode step stages: every row's k picks fit in them (the N-row command's sixteen rows at ten picks), and the hot expert pool takes no more picks a step
let public CUD_ROUTED_SLOTS = 640l   //! ... on the CUDA home: its sixty-four rows at ten picks
let public RDEC_NORM_ROWS = 10l   //! rms_att, rms_ffn, post-attention, post-FFN, the per-layer-embedding post norm, then the gemma-4 MoE layer's router scale, routed pre norm, dense post norm and routed post norm, then the attention output bias row (gpt-oss) - zero rows where a model lacks them
//! the per-layer row indices in the norms plane; a zero row where a model lacks the row
let public RDEC_NORM_ATT = 0l
let public RDEC_NORM_FFN = 1l
let public RDEC_NORM_POST_ATT = 2l
let public RDEC_NORM_POST_FFN = 3l
let public RDEC_NORM_PLE_POST = 4l   //! the per-layer-embedding branch's post norm (gemma-4 E-series)
let public RDEC_NORM_ROUTER = 5l     //! gemma-4: the router's input scale over sqrt(dim)
let public RDEC_NORM_PRE_FFN2 = 6l   //! gemma-4: the routed pre norm
let public RDEC_NORM_POST_FFN1 = 7l  //! gemma-4: the dense branch's post norm
let public RDEC_NORM_POST_FFN2 = 8l  //! gemma-4: the routed sum's post norm
let public RDEC_NORM_OBIAS = 9l      //! the attention output bias row (gpt-oss), added to the wo GEMV's row at the residual step
let public RDEC_HEAD_NORM_ROWS = 5l   //! the NextN draft head's block: its attention norm, its FFN norm, the embed norm, the carry norm, the head norm (the final norm's row where the file ships none)
let public RDEC_HEAD_ATT = 0l
let public RDEC_HEAD_FFN = 1l
let public RDEC_HEAD_ENORM = 2l
let public RDEC_HEAD_HNORM = 3l
let public RDEC_HEAD_OUT = 4l

//! `qk_hs` = 0 on a model without q/k norms
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]
def public rdec_head_norm_base(n_layers, dim, qk_hs : int64) : int64 => rdec_norms_qk_base(n_layers, dim) + (n_layers + 1l) * 2l * qk_hs

//! the norms plane's final-norm row, past every layer's `RDEC_NORM_ROWS` rows
def public rdec_norms_final_base(n_layers, dim : int64) : int64 => n_layers * RDEC_NORM_ROWS * dim

//! layer `l`'s norm row of `kind` (`RDEC_NORM_*`) in the norms plane, in floats
def public rdec_norm_off(l, kind, dim : int64) : int64 => (l * RDEC_NORM_ROWS + kind) * dim

let public RDEC_AR_MAX_DIM = 8_192l   //! the residual step's row stash: 32 KB of the 48 KiB workgroup memory the tier requires of a device
let public RDEC_AR_SMALL_DIM = 8_064l   //! the small-slab twins' row stash: the widest whose stamp, with its 512 B of reduce partials, fits a 32 KiB shared-memory cap
let public RDEC_MIR_SLACK_ROWS = 16l   //! the K/V rows a flash fragment may read past a window's end
let public RDEC_MIR_SLACK = RDEC_MIR_SLACK_ROWS * RDEC_AR_MAX_DIM   //! slack elements past each K/V mirror's last plane and past a block codec's shadow row

//! a layer's K/V mirror base in region `region`: the layer's base and the region's stride of `mir_units`
def public rdec_mir_region_base(layer_base, region, mir_units : int64) : int64 => layer_base + region * mir_units

//! a tier entry's arm line under the noisy gate, said once an outcome: `said` holds the last outcome logged (-1 = none)
def public arm_say(var said : int&; outcome : int; msg : string) {
    return if (!dasllama_noisy() || said == outcome)
    said = outcome
    to_log(LOG_INFO, "dasLLAMA noisy: {msg}\n")
}

//! the norms plane's q/k rows, past the final-norm row
def public rdec_norms_qk_base(n_layers, dim : int64) : int64 => rdec_norms_final_base(n_layers, dim) + dim

//! the norms plane's floats before the eps/ascale pair: the layers' rows, the final norm and the q/k rows, then under `head` the head's q/k slot and block
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]
def public rdec_norms_len(n_layers, dim, qk_hs : int64; head : bool) : int64
    => head ? rdec_head_norm_base(n_layers, dim, qk_hs) + RDEC_HEAD_NORM_ROWS * dim : rdec_norms_qk_base(n_layers, dim) + n_layers * 2l * qk_hs

//! One attention layer's geometry for the resident driver - its attention class (gemma-4's sliding and
//! global layers differ in head size, kv width and rope), its dense FFN width, and where its rows sit.
struct RdecLayerGeom {
    hs, qd, kvd, hid, rot : int64
    window : int64                  //! positions a sliding layer attends over; 0 = every position
    ring : int64                    //! a sliding layer's ring rows in the mirror (`kv_ring_row`); 0 = its rows at every position
    mir_base : int64                //! its first unit in its K/V mirror slab (one region's layout; the region stride is the slab's)
    mir_slab : int64                //! the K/V mirror slab its rows sit in (a contiguous run of attention layers under one binding's range)
    cbase : int64                   //! its rope class's row inside a position's cos/sin plane
    boff : int64                    //! its row base in the q/k/v bias plane
    pre_post : bool                 //! the residual steps norm their add partner first (a gemma's post-attention and post-FFN norms)
    gelu : bool                     //! the dense FFN's activation is the tanh gelu, else silu
    vfk : bool                      //! the layer has no v plane: V is the raw k row scaled by its own rms (gemma-4's global layers)
    vnorm : bool                    //! V is scaled by its own rms, no weight (gemma-4's v-norm on a layer with its own v plane)
    out_scale : float               //! the layer's output scale on its FFN residual step; 1.0 = none
    kv_shared : bool                //! the layer projects Q only and attends over a donor layer's K/V rows (`mir_base` is the donor's; gemma-4 E-series)
    attn_cap : float                //! the attention logit softcap on the scaled scores (gemma-2: 50); 0 = none
    moe_g4 : bool                   //! the gemma-4 MoE layer: a parallel dense shared expert, the routed branch and the router each on their own norm of x
}
//! qd / kv_dim / head_size / hidden / rot are the layers' maxima; `mir_units` one K/V mirror slab's units a region (elements, or 32-element blocks under a block codec; the widest slab's, every slab the same stride), `n_slabs` the slabs a side, `cos_elems` a position's cos/sin
//! plane; `carry`: every step lands its rows' post-final-norm hidden (`rdec_land_carry`); `head`: the NextN draft head rides the driver,
//! its norm rows in the plane and its slot in `mir_units`; `verify_rows`: one stream's verify rows the per-row planes hold too
typedef RdecPrepareFn = function<(n_layers : int64; n_attn : int64; dim : int64; qd : int64; kv_dim : int64; head_size : int64; n_heads : int64; hidden : int64; vocab : int64; seq_cap : int64; neox : bool; eps : float; scale : float; qk_norm : bool; kv_dtype : int; q_gated : bool; rot : int64; dn : RdecDnGeom; mir_units : int64; n_slabs : int64; cos_elems : int64; regions : int64; carry : bool; head : bool; verify_rows : int64) : bool>
//! `obias`: the plane's `RDEC_NORM_ROWS`-th row a layer is the attention output bias the residual step adds (gpt-oss); zero rows otherwise
typedef RdecNormsFn = function<(norms : array<float>; obias : bool) : void>
typedef RdecSetLayerFn = function<(l : int64; mir_idx : int64; bq : int64; bk : int64; bv : int64; bo : int64; b1 : int64; b3 : int64; b2 : int64; fq : int; fk : int; fv : int; fo : int; f1 : int; f3 : int; f2 : int; g : RdecLayerGeom) : void>
typedef RdecSetDnLayerFn = function<(l : int64; bqkv : int64; bz : int64; bout : int64; bbeta : int64; balpha : int64; b1 : int64; b3 : int64; b2 : int64; ba_off : int64; fqkv : int; fz : int; fout : int; fbeta : int; falpha : int; f1 : int; f3 : int; f2 : int; convw : float const?; wnormp : float const?; ap : float const?; dtp : float const?) : void>
typedef RdecUploadDnBaFn = function<(rows : array<float>) : void>
typedef RdecUploadBiasFn = function<(rows : array<float>) : void>
typedef RdecDnOwnFn = function<(l : int64; stp : float?; histp : float?) : void>
typedef RdecDnPrefillOwnFn = function<(l : int64; stp : float?; histp : float?) : void>
//! the classifier plane, and the epilogue its logits take: the final softcap (0 = none) and the checkpoint's suppressed token ids
typedef RdecSetClsFn = function<(cls_block : int64; cls_fmt : int; cap : float; supp : array<int64>) : void>
//! `ple_row` / `ple_rows`: the per-layer-embedding side input the CPU pre-step built ([layers x ple] a token; position-major over a prompt); empty on a model without one
//! `pick_only`: land the row's argmax id alone (the answer) and leave `logits` unwritten; false lands the logits and answers -1;
//! `token` >= 0: the row's token id, which a driver that holds the token table gathers on the device (`x` then unread); -1 = `x` is the row
typedef RdecTokenFn = function<(x : array<float>; cossin : array<float>; ple_row : array<float>; token : int64; pos : int64; cnt : int64; pick_only : bool; var logits : array<float>) : int64>
//! `ple_rows` the finished side input; `experts` the host's routed sums of a plain MoE's host layers, asked at each one's cut of the window (unreached on a model without them)
typedef RdecPrefillFn = function<(x_batch : array<float>; cos_batch : array<float>; ple_rows : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) : void>
//! layer `l`'s K/V rows [row0, row0 + nrows) of the selected region, `l == n_layers` the NextN head: `kp` / `vp` the host cache from
//! row 0 - the sync takes the rows up from it, the read brings them back into it
typedef RdecKvSyncFn = function<(l : int64; row0 : int64; nrows : int64; kp : uint8 const?; vp : uint8 const?) : void>
typedef RdecKvReadFn = function<(l : int64; row0 : int64; nrows : int64; var kp : uint8?; var vp : uint8?) : void>

[unused_argument(fmt, cap_blocks)]
def private rdec_unset_reserve(fmt : int; cap_blocks : int64) : bool => false
[unused_argument(wq, ws, n, rows, fmt)]
def private rdec_unset_place(wq : array<uint8>; ws : array<uint8>; n, rows : int64; fmt : int) : int64 => -1l
[unused_argument(n_layers, n_attn, dim, qd, kv_dim, head_size, n_heads, hidden, vocab, seq_cap, neox, eps, scale, qk_norm, kv_dtype, q_gated, rot, dn, mir_units, n_slabs, cos_elems, regions, carry, head, verify_rows)]
def private rdec_unset_prepare(n_layers, n_attn, dim, qd, kv_dim, head_size, n_heads, hidden, vocab, seq_cap : int64; neox : bool; eps, scale : float; qk_norm : bool; kv_dtype : int; q_gated : bool; rot : int64; dn : RdecDnGeom; mir_units, n_slabs, cos_elems, regions : int64; carry, head : bool; verify_rows : int64) : bool => false
[unused_argument(norms, obias)]
def private rdec_unset_norms(norms : array<float>; obias : bool) {}
[unused_argument(l, mir_idx, bq, bk, bv, bo, b1, b3, b2, fq, fk, fv, fo, f1, f3, f2, g)]
def private rdec_unset_set_layer(l, mir_idx, bq, bk, bv, bo, b1, b3, b2 : int64; fq, fk, fv, fo, f1, f3, f2 : int; g : RdecLayerGeom) {}
[unused_argument(l, bqkv, bz, bout, bbeta, balpha, b1, b3, b2, ba_off, fqkv, fz, fout, fbeta, falpha, f1, f3, f2, convw, wnormp, ap, dtp)]
def private rdec_unset_set_dn_layer(l, bqkv, bz, bout, bbeta, balpha, b1, b3, b2, ba_off : int64; fqkv, fz, fout, fbeta, falpha, f1, f3, f2 : int; convw : float const?; wnormp : float const?; ap : float const?; dtp : float const?) {}
[unused_argument(rows)]
def private rdec_unset_upload_dn_ba(rows : array<float>) {}
[unused_argument(l, stp, histp)]
def private rdec_unset_dn_own(l : int64; stp : float?; histp : float?) {}
[unused_argument(l, stp, histp)]
def private rdec_unset_dn_prefill_own(l : int64; stp : float?; histp : float?) {}
[unused_argument(l, stp, histp)]
def private rdec_unset_dn_own_zero(l : int64; stp : float?; histp : float?) {
    panic("dasLLAMA: resident recurrent slot zero-fill hit without an installed GPU driver")
}
[unused_argument(cls_block, cls_fmt, cap, supp)]
def private rdec_unset_set_cls(cls_block : int64; cls_fmt : int; cap : float; supp : array<int64>) {}
[unused_argument(x, cossin, ple_row, token, pos, cnt, pick_only, logits)]
def private rdec_unset_token(x : array<float>; cossin : array<float>; ple_row : array<float>; token, pos, cnt : int64; pick_only : bool; var logits : array<float>) : int64 {
    panic("dasLLAMA: resident decode token hit without an installed GPU driver")
}
[unused_argument(x_batch, cos_batch, ple_rows, npos, pos0, logits, experts)]
def private rdec_unset_prefill(x_batch : array<float>; cos_batch : array<float>; ple_rows : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    panic("dasLLAMA: resident prefill hit without an installed GPU driver")
}
[unused_argument(l, row0, nrows, kp, vp)]
def private rdec_unset_kv_sync(l, row0, nrows : int64; kp : uint8 const?; vp : uint8 const?) {
    panic("dasLLAMA: resident K/V row sync hit without an installed GPU driver")
}
[unused_argument(l, row0, nrows, kp, vp)]
def private rdec_unset_kv_read(l, row0, nrows : int64; var kp : uint8?; var vp : uint8?) {
    panic("dasLLAMA: resident K/V row readback hit without an installed GPU driver")
}

var g_rdec_reserve = @@rdec_unset_reserve
var g_rdec_place = @@rdec_unset_place
var g_rdec_prepare = @@rdec_unset_prepare
var g_rdec_norms = @@rdec_unset_norms
var g_rdec_set_layer = @@rdec_unset_set_layer
var g_rdec_set_cls = @@rdec_unset_set_cls
var g_rdec_token = @@rdec_unset_token
var g_rdec_prefill = @@rdec_unset_prefill
var g_rdec_kv_sync = @@rdec_unset_kv_sync
var g_rdec_kv_read = @@rdec_unset_kv_read
var g_rdec_installed = false
var g_rdec_set_dn_layer = @@rdec_unset_set_dn_layer
var g_rdec_upload_dn_ba = @@rdec_unset_upload_dn_ba
var g_rdec_dn_own = @@rdec_unset_dn_own
var g_rdec_dn_prefill_own = @@rdec_unset_dn_prefill_own
var g_rdec_dn_own_zero = @@rdec_unset_dn_own_zero
var g_rdec_dn_installed = false
var g_rdec_site_feeds = false

//! Declare that the installed home feeds every site in its plane's own activation form (the CUDA chain); off, a layer whose q/k/v, gate/up or deltanet qkv/z planes mix forms declines
def public install_moe_gpu_resident_site_feeds(on : bool) {
    g_rdec_site_feeds = on
}

def public rdec_can_mix_site_forms() : bool => g_rdec_site_feeds

var private g_rdec_kv_ring = true

//! Declare whether the installed home rings a sliding layer's mirror rows; off, the plan seats every position's row whatever `DASLLAMA_GPU_KV_RING` asks
def public install_moe_gpu_resident_kv_ring(on : bool) {
    g_rdec_kv_ring = on
}

def public rdec_can_ring_kv() : bool => g_rdec_kv_ring

var private g_rdec_kv_share = true

//! Declare whether the installed home serves a shared-KV layer (Q alone projected, the donor's mirror rows read); off, the plan declines such a model by the layer
def public install_moe_gpu_resident_kv_share(on : bool) {
    g_rdec_kv_share = on
}

def public rdec_can_share_kv() : bool => g_rdec_kv_share

[unused_argument(rows)]
def private rdec_unset_upload_bias(rows : array<float>) {
    panic("dasLLAMA: resident q/k/v bias upload hit without an installed bias seat")
}
var g_rdec_upload_bias = @@rdec_unset_upload_bias
var g_rdec_bias_installed = false

//! Install the resident driver's q/k/v projection-bias seat (qwen2) - separately, so a tier without
//! it declines a biased model by name instead of serving it unbiased.
def public install_moe_gpu_resident_bias(upload_bias : RdecUploadBiasFn) {
    g_rdec_upload_bias = upload_bias
    g_rdec_bias_installed = true
}

def public rdec_bias_installed() : bool => g_rdec_bias_installed
def public rdec_upload_bias(rows : array<float>) { invoke(g_rdec_upload_bias, rows) }

//! The per-head attention sink logits (gpt-oss), every layer's [n_heads] row in layer order; false = the device has no arm for them
typedef RdecUploadSinksFn = function<(rows : array<float>) : bool>

[unused_argument(rows)]
def private rdec_unset_upload_sinks(rows : array<float>) : bool => false
var g_rdec_upload_sinks = @@rdec_unset_upload_sinks
var g_rdec_sinks_installed = false

//! Install the resident driver's attention-sink seat (gpt-oss) - separately, so a tier without it declines a sink model by name.
def public install_moe_gpu_resident_sinks(upload_sinks : RdecUploadSinksFn) {
    g_rdec_upload_sinks = upload_sinks
    g_rdec_sinks_installed = true
}

def public rdec_sinks_installed() : bool => g_rdec_sinks_installed
def public rdec_upload_sinks(rows : array<float>) : bool => invoke(g_rdec_upload_sinks, rows)

// ===== the resident driver's MoE seats =====
//! Does the resident MoE block admit an expert triple of these formats - the tile family it
//! rides is the device's (the f16-fed cm2 tiles today).
typedef RdecMoeOkFn = function<(f1 : int; f3 : int; f2 : int) : bool>
//! The MoE geometry and the router plane as f16 (`router16`: every MoE layer's [ne x dim] rows, then its gate row when the shared expert is gated; the plane is its first n_moe layers) after the prepare; false = the class rails declined, or the model holds too few halves.
//! `dscale`: every MoE layer's per-expert down scales [n_moe x ne] the top-k folds into its weights (gemma-4); `act_oai`: the experts' activation is the clamped swiglu (gpt-oss).
//! `rbias`: every MoE layer's router bias [n_moe x ne]; `gbias` / `ubias` / `dbias`: the expert stacks' bias rows ([n_moe x ne x nfe] twice, [n_moe x ne x dim]) - each plane empty on a model without it.
typedef RdecPrepareMoeFn = function<(ne : int64; k : int64; nfe : int64; nsh : int64; n_moe : int64; sh_gated : bool; norm_topk : bool; is_gelu : bool; act_oai : bool; wscale : float; router16 : array<uint16>; dscale : array<float>; rbias : array<float>; gbias : array<float>; ubias : array<float>; dbias : array<float>) : bool>
//! Register an MoE attention layer: the attention quad, the dense triple (the shared expert's, or -1 blocks for none) and the expert triple.
typedef RdecSetMoeLayerFn = function<(l : int64; mir_idx : int64; router_slot : int64; bq : int64; bk : int64; bv : int64; bo : int64; b1 : int64; b3 : int64; b2 : int64; be1 : int64; be3 : int64; be2 : int64; fq : int; fk : int; fv : int; fo : int; f1 : int; f3 : int; f2 : int; fe1 : int; fe3 : int; fe2 : int; g : RdecLayerGeom) : void>
//! Register the routed block on a layer already registered by its own seat (a recurrent MoE layer after its deltanet registration): the expert triple and the layer's router-plane slot.
typedef RdecSetMoeExpertsFn = function<(l : int64; router_slot : int64; be1 : int64; be3 : int64; be2 : int64; fe1 : int; fe3 : int; fe2 : int) : void>

[unused_argument(f1, f3, f2)]
def private rdec_unset_moe_ok(f1, f3, f2 : int) : bool => false
[unused_argument(ne, k, nfe, nsh, n_moe, sh_gated, norm_topk, is_gelu, act_oai, wscale, router16, dscale, rbias, gbias, ubias, dbias)]
def private rdec_unset_prepare_moe(ne, k, nfe, nsh, n_moe : int64; sh_gated, norm_topk, is_gelu, act_oai : bool; wscale : float; router16 : array<uint16>; dscale : array<float>;
                                   rbias : array<float>; gbias : array<float>; ubias : array<float>; dbias : array<float>) : bool => false
[unused_argument(l, mir_idx, router_slot, bq, bk, bv, bo, b1, b3, b2, be1, be3, be2, fq, fk, fv, fo, f1, f3, f2, fe1, fe3, fe2, g)]
def private rdec_unset_set_moe_layer(l, mir_idx, router_slot, bq, bk, bv, bo, b1, b3, b2, be1, be3, be2 : int64; fq, fk, fv, fo, f1, f3, f2, fe1, fe3, fe2 : int; g : RdecLayerGeom) {}
[unused_argument(l, router_slot, be1, be3, be2, fe1, fe3, fe2)]
def private rdec_unset_set_moe_experts(l, router_slot, be1, be3, be2 : int64; fe1, fe3, fe2 : int) {}

var g_rdec_moe_ok = @@rdec_unset_moe_ok
var g_rdec_prepare_moe = @@rdec_unset_prepare_moe
var g_rdec_set_moe_layer = @@rdec_unset_set_moe_layer
var g_rdec_set_moe_experts = @@rdec_unset_set_moe_experts
var g_rdec_moe_installed = false

//! Install the resident driver's MoE seats - separately, so a tier without them declines a MoE by name.
def public install_moe_gpu_resident_moe(moe_ok : RdecMoeOkFn; prepare_moe : RdecPrepareMoeFn; set_moe_layer : RdecSetMoeLayerFn; set_moe_experts : RdecSetMoeExpertsFn) {
    g_rdec_moe_ok = moe_ok
    g_rdec_prepare_moe = prepare_moe
    g_rdec_set_moe_layer = set_moe_layer
    g_rdec_set_moe_experts = set_moe_experts
    g_rdec_moe_installed = true
}

def public rdec_moe_installed() : bool => g_rdec_moe_installed
def public rdec_moe_ok(f1, f3, f2 : int) : bool => invoke(g_rdec_moe_ok, f1, f3, f2)
def public rdec_prepare_moe(ne, k, nfe, nsh, n_moe : int64; sh_gated, norm_topk, is_gelu, act_oai : bool; wscale : float; router16 : array<uint16>; dscale : array<float>;
                            rbias : array<float>; gbias : array<float>; ubias : array<float>; dbias : array<float>) : bool
    => invoke(g_rdec_prepare_moe, ne, k, nfe, nsh, n_moe, sh_gated, norm_topk, is_gelu, act_oai, wscale, router16, dscale, rbias, gbias, ubias, dbias)
def public rdec_set_moe_layer(l, mir_idx, router_slot, bq, bk, bv, bo, b1, b3, b2, be1, be3, be2 : int64; fq, fk, fv, fo, f1, f3, f2, fe1, fe3, fe2 : int; g : RdecLayerGeom) { invoke(g_rdec_set_moe_layer, l, mir_idx, router_slot, bq, bk, bv, bo, b1, b3, b2, be1, be3, be2, fq, fk, fv, fo, f1, f3, f2, fe1, fe3, fe2, g) }
def public rdec_set_moe_experts(l, router_slot, be1, be3, be2 : int64; fe1, fe3, fe2 : int) { invoke(g_rdec_set_moe_experts, l, router_slot, be1, be3, be2, fe1, fe3, fe2) }

//! The mixer sites' planes after the layers register (`hc` streams, low-rank `lr`, `n_sites` = 2 x the routed layers, a NextN head on the chain among them): the norm rows
//! [sites x hc x dim] and inject rows [sites x hc x hc_dim] as f32, the down/up arena blocks a site, the head mixer's, and each plane's format slot (`down_fmts`, `up_fmts`:
//! the sites', then the head mixer's, then the NextN head's own); false = the rails declined
typedef RdecSetHcFn = function<(hc : int64; lr : int64; n_sites : int64; norm_rows : array<float>; inject_rows : array<float>; down_blks : array<int64>; up_blks : array<int64>; head_norm : array<float>; head_down : int64; head_up : int64;
                                 mtp_head_norm : array<float>; mtp_head_down : int64; mtp_head_up : int64; hnorm_rows : array<float>) : bool>
//! The n-gram side input before layer `l`'s attention mixer: the key [hc_dim x ind] and value [dim x ind] planes' blocks and format slots (`fkey`, `fval`), the
//! conv ring's rows, taps and dilation, the three norm rows [3 x hc x dim] (key, query, conv input) and the taps [hc_dim x kern].
typedef RdecSetNgramFn = function<(l : int64; ind : int64; nrows : int64; kern : int64; dil : int64; bkey : int64; bval : int64; norm_rows : array<float>; conv_taps : array<float>; fkey, fval : int) : bool>
//! Some routed layers' experts serve on the host (every one on a hyper-connection model, the first in layer order on a plain MoE): the token
//! command splits at each such block, landing the mixed row and the router logits and taking the routed sum back (`RdecTokenSplitFn`);
//! set after the prepare, before the MoE prepare and the layers' registration.
typedef RdecSetHostExpertsFn = function<(on : bool) : void>
//! The host's routed sum for layer `l`: the FFN-mixed row `xb` [dim] and the router logits [ner] in, the weighted expert sum into `acc` [dim].
typedef RdecHostExpertsFn = function<(l : int64; xb : float const?; logits : float const?; var acc : float?) : void>
//! The split token: as `RdecTokenFn`, with `side` the n-gram side input's gathered row where the model has one, and the host's
//! routed sum called between the command's segments.
typedef RdecTokenSplitFn = function<(x : array<float>; cossin : array<float>; side : array<float>; pos : int64; cnt : int64; pick_only : bool; var logits : array<float>; experts : RdecHostExpertsFn) : int64>
//! The n-gram conv ring of the selected region against the session's host ring (`rows x hc x dim` floats): up after a CPU prefill
//! or pass, down before the CPU rails read the session again.
typedef RdecNgramRingFn = function<(var host : float?; up : bool) : void>
//! The host's routed sums of layer `l`'s rows `row0 .. row0 + nrows` of a window: the FFN-mixed rows `xb` [rows x dim] and the
//! router logits [rows x ner] in, the weighted expert sums into `acc` [rows x dim] - the rows before `row0` untouched. A null
//! `xb`: the home kept the window's rows on the device.
typedef RdecHostExpertsRowsFn = function<(l : int64; xb : float const?; logits : float const?; var acc : float?; row0 : int64; nrows : int64) : void>
//! The hyper-connection window chain: the embedded rows, the rope rows and the n-gram side rows [npos x ind] of a prompt from
//! `pos0`, the host's routed sums called between every window's segments, the last row's logits out.
typedef RdecPrefillHcFn = function<(x_batch : array<float>; cos_batch : array<float>; side : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) : void>

[unused_argument(x_batch, cos_batch, side, npos, pos0, logits, experts)]
def private rdec_unset_prefill_hc(x_batch : array<float>; cos_batch : array<float>; side : array<float>; npos, pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    panic("dasLLAMA: resident hyper-connection prefill hit without an installed GPU driver")
}

[unused_argument(host, up)]
def private rdec_unset_ngram_ring(var host : float?; up : bool) {
    panic("dasLLAMA: resident n-gram ring sync hit without an installed GPU driver")
}

[unused_argument(hc, lr, n_sites, norm_rows, inject_rows, down_blks, up_blks, head_norm, head_down, head_up, mtp_head_norm, mtp_head_down, mtp_head_up, hnorm_rows)]
def private rdec_unset_set_hc(hc, lr, n_sites : int64; norm_rows : array<float>; inject_rows : array<float>; down_blks, up_blks : array<int64>; head_norm : array<float>; head_down, head_up : int64;
                              mtp_head_norm : array<float>; mtp_head_down, mtp_head_up : int64; hnorm_rows : array<float>) : bool => false
[unused_argument(l, ind, nrows, kern, dil, bkey, bval, norm_rows, conv_taps, fkey, fval)]
def private rdec_unset_set_ngram(l, ind, nrows, kern, dil, bkey, bval : int64; norm_rows : array<float>; conv_taps : array<float>; fkey, fval : int) : bool => false
[unused_argument(on)]
def private rdec_unset_set_host_experts(on : bool) {}
[unused_argument(x, cossin, side, pos, cnt, pick_only, logits, experts)]
def private rdec_unset_token_split(x : array<float>; cossin : array<float>; side : array<float>; pos, cnt : int64; pick_only : bool; var logits : array<float>; experts : RdecHostExpertsFn) : int64 {
    panic("dasLLAMA: resident split token hit without an installed GPU driver")
}

//! The QSA indexer's seats: `layers` the indexer layers in order (a slot each); `proj` a slot's `hs` key rows then its
//! `nh * hs` query rows, `dim` each; `gains` a slot's key gains then its query gains; `freq` the rope's frequency a rotated
//! pair, the position scale folded in; `seq` the positions a region holds. False = the home declined (it says why)
typedef RdecSetQsaFn = function<(layers : array<int64>; nh : int64; hs : int64; ratio : int64; top_k : int64; half : int64; seq : int64;
                                 proj16 : array<uint16>; gains : array<float>; freq : array<float>; eps : float; mscale : float) : bool>

[unused_argument(layers, nh, hs, ratio, top_k, half, seq, proj16, gains, freq, eps, mscale)]
def public rdec_no_qsa(layers : array<int64>; nh, hs, ratio, top_k, half, seq : int64; proj16 : array<uint16>; gains, freq : array<float>; eps, mscale : float) : bool => false

//! The selected region's raw indexer keys of positions [row0, row0 + nrows) moved to `keys` (`up` false) or from it, a slot after a
//! slot (`[slot][nrows][key width]` halves); an up-move pools the blocks its rows complete. False where the home holds no indexer planes.
typedef RdecQsaRowsFn = function<(row0 : int64; nrows : int64; var keys : uint16?; up : bool) : bool>

[unused_argument(row0, nrows, keys, up)]
def public rdec_no_qsa_rows(row0, nrows : int64; var keys : uint16?; up : bool) : bool => false

var g_rdec_set_qsa = @@rdec_no_qsa
var g_rdec_qsa_rows = @@rdec_no_qsa_rows
var g_rdec_qsa_installed = false

//! Install the resident driver's QSA indexer seat and its rows move (`rdec_no_qsa` and `rdec_no_qsa_rows` hand them back: that
//! home attends to every key on an indexer layer)
def public install_moe_gpu_resident_qsa(set_qsa : RdecSetQsaFn; rows : RdecQsaRowsFn) {
    g_rdec_set_qsa = set_qsa
    g_rdec_qsa_rows = rows
    g_rdec_qsa_installed = set_qsa != @@rdec_no_qsa
}

[cold_path]   //! a session's rows between its host and its region: the K/V rows' moves
def public rdec_qsa_rows(row0, nrows : int64; var keys : uint16?; up : bool) : bool => invoke(g_rdec_qsa_rows, row0, nrows, keys, up)

var private g_rdec_qsa_by_setting = false   //! the installed seat serves only a load the setting asks it for (`qsa_indexer_seat`)

//! Under `on` the home's indexer seat serves a load only when the setting asks for it; a load reads the setting, so a `set_qsa_indexer_` made after the home installs still applies
def public install_rdec_qsa_by_setting(on : bool) {
    g_rdec_qsa_by_setting = on
}

def public rdec_qsa_by_setting() : bool => g_rdec_qsa_by_setting

def private rdec_qsa_seat_asked() : bool => !g_rdec_qsa_by_setting || qsa_indexer_seat() != QSA_INDEXER_OFF

def public rdec_qsa_installed() : bool => g_rdec_qsa_installed && rdec_qsa_seat_asked()
def public rdec_set_qsa(layers : array<int64>; nh, hs, ratio, top_k, half, seq : int64; proj16 : array<uint16>; gains, freq : array<float>; eps, mscale : float) : bool
    => invoke(g_rdec_set_qsa, layers, nh, hs, ratio, top_k, half, seq, proj16, gains, freq, eps, mscale)

var g_rdec_set_hc = @@rdec_unset_set_hc
var g_rdec_set_ngram = @@rdec_unset_set_ngram
var g_rdec_set_host_experts = @@rdec_unset_set_host_experts
var g_rdec_token_split = @@rdec_unset_token_split
var g_rdec_ngram_ring = @@rdec_unset_ngram_ring
var g_rdec_prefill_hc = @@rdec_unset_prefill_hc
var g_rdec_hc_installed = false

//! Install the resident driver's split seats - separately, so a tier without them declines a hyper-connection model, and a plain MoE's
//! host-layer form, by name.
def public install_moe_gpu_resident_hc(set_hc : RdecSetHcFn; set_ngram : RdecSetNgramFn; set_host_experts : RdecSetHostExpertsFn; token_split : RdecTokenSplitFn;
                                       ngram_ring : RdecNgramRingFn; prefill_hc : RdecPrefillHcFn) {
    g_rdec_set_hc = set_hc
    g_rdec_set_ngram = set_ngram
    g_rdec_set_host_experts = set_host_experts
    g_rdec_token_split = token_split
    g_rdec_ngram_ring = ngram_ring
    g_rdec_prefill_hc = prefill_hc
    g_rdec_hc_installed = true
}

def public rdec_ngram_ring(var host : float?; up : bool) { invoke(g_rdec_ngram_ring, host, up) }
def public rdec_prefill_hc(x_batch : array<float>; cos_batch : array<float>; side : array<float>; npos, pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    invoke(g_rdec_prefill_hc, x_batch, cos_batch, side, npos, pos0, logits, experts)
}

def public rdec_hc_installed() : bool => g_rdec_hc_installed

//! The n-gram table handed to the home at arm: bytes as stored (`rows` x `row_bytes`), GGML type, scale, hash multipliers, a
//! head's row count and first row; `n` the n-gram size, `per` the heads an order, `hd` a head's elements. True where the home
//! gathers the side input itself (`rdec_ngram_ctx` keeps each call's ctx words for it), false where host-gathered rows go on
typedef RdecNgramTableFn = function<(tab : uint8 const?; rows : int64; row_bytes : int64; ggml_type : int; scale : float; mult : array<uint64>; head_vocab : array<int64>; head_off : array<int64>; n : int64; per : int64; hd : int64) : bool>

[unused_argument(tab, rows, row_bytes, ggml_type, scale, mult, head_vocab, head_off, n, per, hd)]
def public rdec_no_ngram_table(tab : uint8 const?; rows, row_bytes : int64; ggml_type : int; scale : float; mult : array<uint64>; head_vocab, head_off : array<int64>; n, per, hd : int64) : bool => false

var g_rdec_ngram_table = @@rdec_no_ngram_table
var g_rdec_ngram_device = false   //! the armed home gathers the n-gram side input itself: the table seat's last answer

let NGRAM_CTX_WORDS = 8l   //! a row's ctx words at the most (`ngram_ctx`'s eight): the row stride of a discrete home's ctx planes
let NGRAM_CARD_SPARE = 8589934592l   //! the table's home `auto` puts the table on the card where this much stays free past it

let NGRAM_DECLINE_HOST = "host"     //! `rdec_ngram_decline`: the table's home is the host
let NGRAM_DECLINE_FORM = "form"     //! ... a table the gather does not stamp (`ngram_table_admits`)
let NGRAM_DECLINE_INT64 = "int64"   //! ... a Vulkan device with no 64-bit shader integers
let NGRAM_DECLINE_SHARD = "shard"   //! ... a head's rows past the Vulkan home's shard cap
let NGRAM_DECLINE_WINDOW = "window" //! ... a prompt window of more rows than a Vulkan dispatch takes workgroups
let NGRAM_DECLINE_REACH = "reach"   //! ... a table past the CUDA gather's reach
let NGRAM_DECLINE_ROOM = "room"     //! ... no room for the table on the card or in page-locked memory

var private g_rdec_ngram_decline = ""   //! the reason the home's last table seat kept the host's gather, "" where it gathers

//! The test pins on the discrete homes' n-gram table seats, each off at its zero: a form refused, no 64-bit shader integers, no
//! room, the CUDA gather's reach, the Vulkan home's shard cap in bytes and the workgroups one of its dispatches takes
struct NgramGatherPins {
    no_form : bool
    no_int64 : bool
    no_room : bool
    reach : int64
    shard_cap : int64
    wg_count : int64
}

var private g_ngram_gather_pins : NgramGatherPins

def set_ngram_gather_pins(pins : NgramGatherPins) {
    g_ngram_gather_pins = pins
}

def public ngram_gather_pins_() : NgramGatherPins => g_ngram_gather_pins

//! A home's table seat says why it keeps the host's gather (an `NGRAM_DECLINE_*` word), or "" where it gathers
def public note_rdec_ngram_decline(why : string) {
    g_rdec_ngram_decline = why
}

def public rdec_ngram_decline() : string => g_rdec_ngram_decline

var private @scratch g_rdec_ngram_ctx : array<uint>   //! the next call's ctx words, [rows x n] (`rdec_ngram_ctx`)
var private g_rdec_ngram_ctx_rows = 0l                //! ... the rows they cover; 0 once a call took them, or where none came

//! Install the home's n-gram table seat (`rdec_no_ngram_table` keeps the host's gather)
def public install_moe_gpu_resident_ngram_device(take_table : RdecNgramTableFn) {
    g_rdec_ngram_table = take_table
}

[cold_path]   //! once an arm
def public rdec_ngram_table(tab : uint8 const?; rows, row_bytes : int64; ggml_type : int; scale : float; mult : array<uint64>; head_vocab, head_off : array<int64>; n, per, hd : int64) : bool {
    g_rdec_ngram_decline = ""
    g_rdec_ngram_device = invoke(g_rdec_ngram_table, tab, rows, row_bytes, ggml_type, scale, mult, head_vocab, head_off, n, per, hd)
    return g_rdec_ngram_device
}

//! The next call's ctx words, [rows x n] - a row's token, then its predecessors as the gather's rule leaves them - kept until
//! that call takes them (`rdec_ngram_ctx_take`)
[hot_path]   //! per token
def public rdec_ngram_ctx(ctx : array<uint>; rows : int64) {
    g_rdec_ngram_ctx |> resize(length(ctx))
    for (d, w in g_rdec_ngram_ctx, ctx) {
        d = w
    }
    g_rdec_ngram_ctx_rows = rows
}

//! whether the kept ctx words cover a call's `rows` on a home whose gather is armed (`dev`); the words are the call's alone,
//! so they are spent either way
def public rdec_ngram_ctx_take(dev : bool; rows : int64) : bool {
    let took = dev && g_rdec_ngram_ctx_rows >= rows
    g_rdec_ngram_ctx_rows = 0l
    return took
}

//! the ctx words of row `row`, `n` a row, of the call `rdec_ngram_ctx_take` last answered true for
def public rdec_ngram_ctx_at(row, n : int64) : void? => unsafe(addr<void?>(g_rdec_ngram_ctx[int(row * n)]))

def public rdec_ngram_device() : bool => g_rdec_ngram_device

let private WORD_UNNAMED = -1l   //! `named_word`'s answer for an empty word: the caller names nothing
let private WORD_REFUSED = -2l   //! ... and for a word its list does not hold

//! the place of `word` in `words`: a setting's value, its constants counting its words in order
def private named_word(word : string; words : string[]) : int64 {
    return WORD_UNNAMED if (empty(word))
    let at = find_index(words, word)
    return at >= 0 ? int64(at) : WORD_REFUSED
}

//! the value a caller named, else `unnamed`
def private named_or(named, unnamed : int64) : int64 => named >= 0l ? named : unnamed

let NGRAM_TABLE_HOST = 0l     //! the n-gram table's home: the host gathers each row and sends it, on every GPU home
let NGRAM_TABLE_CARD = 1l     //! ... the table's bytes on the card, which hashes and gathers
let NGRAM_TABLE_PINNED = 2l   //! ... on the CUDA home page-locked host memory the card's kernel reads; on the Vulkan home `card`
let NGRAM_TABLE_AUTO = 3l     //! ... the card where the table fits with room to spare, else on the CUDA home page-locked host memory and on the Vulkan home the host's gather
let private NGRAM_TABLE_WORDS = fixed_array("host", "card", "pinned", "auto")   //! the homes' words, in the constants' order

var private g_ngram_table_named = WORD_UNNAMED   //! the home a caller named (`set_ngram_table_`), else the environment's (`gpu_ngram`)

//! Name the n-gram table's home for the loads that follow - `host`, `card`, `pinned` or `auto` - or hand the choice back to
//! the environment with an empty word. False for any other word, the choice left as it stood
def set_ngram_table_(home : string) : bool {
    let named = named_word(home, NGRAM_TABLE_WORDS)
    return false if (named == WORD_REFUSED)
    g_ngram_table_named = named
    return true
}

def public ngram_table_home() : int64 => named_or(g_ngram_table_named, g_env_vulkan.gpu_ngram)

//! the word `set_ngram_table_` took last, "" where the environment names the home: the value that setter puts back
def ngram_table_named() : string => g_ngram_table_named >= 0l ? NGRAM_TABLE_WORDS[int(g_ngram_table_named)] : ""

//! the word of the n-gram table's home `mode`, an `NGRAM_TABLE_*`, for a log line
def public ngram_table_word(mode : int64) : string => mode >= 0l && mode < int64(length(NGRAM_TABLE_WORDS)) ? NGRAM_TABLE_WORDS[int(mode)] : "{mode}"

let TOKEN_TABLE_HOST = 0l   //! the token table's home: the host embeds each row and sends it
let TOKEN_TABLE_CARD = 1l   //! ... the table's plane on the card, which gathers a row off its id; a load the card gathers no row for declines by name
let TOKEN_TABLE_AUTO = 2l   //! ... the card where the plan finds the plane room and a command gathers off it, else the host
let private TOKEN_TABLE_WORDS = fixed_array("host", "card", "auto")   //! the homes' words, in the constants' order

var private g_token_table_named = WORD_UNNAMED   //! the home a caller named (`set_token_table_`), else the driver's own pin and knob

//! Name the token table's home for the loads that follow - `host`, `card` or `auto` - or hand it back to the driver's pin and knob with an empty word; false for any other word, the choice left as it stood
def set_token_table_(home : string) : bool {
    let named = named_word(home, TOKEN_TABLE_WORDS)
    return false if (named == WORD_REFUSED)
    g_token_table_named = named
    return true
}

//! `blk` with the token table's home named `home` (a refused word leaves the earlier one in place), the earlier word put back however `blk` leaves
def with_token_table(home : string; blk : block<() : void>) {
    let named_was = token_table_named()
    set_token_table_(home)
    with_put_back($ {
        set_token_table_(named_was)
    }) {
        invoke(blk)
    }
}

//! the token table's home a caller named, else `unnamed`
def public token_table_home(unnamed : int64) : int64 => named_or(g_token_table_named, unnamed)

//! the word a caller named for the token table's home, "" where none is named
def public token_table_named() : string => g_token_table_named >= 0l ? TOKEN_TABLE_WORDS[g_token_table_named] : ""

let QSA_INDEXER_OFF = 0l   //! the QSA indexer's seat on a home with a choice: off, its attention layers attend to every key
let QSA_INDEXER_ON = 1l    //! ... on: an indexer layer's keys ride the device and its rows attend over the blocks it picks
let private QSA_INDEXER_WORDS = fixed_array("off", "on")   //! the seats' words, in the constants' order

var private g_qsa_indexer_named = WORD_UNNAMED   //! the seat a caller named (`set_qsa_indexer_`), else the environment's (`cuda_qsa`)

//! Name the QSA indexer's seat for the loads that follow - `off` or `on` - or hand the choice back to the environment with an
//! empty word. False for any other word, the choice left as it stood
def set_qsa_indexer_(seat : string) : bool {
    let named = named_word(seat, QSA_INDEXER_WORDS)
    return false if (named == WORD_REFUSED)
    g_qsa_indexer_named = named
    return true
}

//! the indexer's seat asked: the caller's, else the environment's `cuda_qsa` (its 2 = on, a prompt window's projections on
//! the plain kernel)
def public qsa_indexer_seat() : int64 => named_or(g_qsa_indexer_named, g_env_vulkan.cuda_qsa)

//! the word `set_qsa_indexer_` takes back for the seat a caller named, "" where none is named
def public qsa_indexer_named() : string => g_qsa_indexer_named >= 0l ? QSA_INDEXER_WORDS[g_qsa_indexer_named] : ""

let RECURRENT_STATE_AUTO = 0l   //! the recurrent state's precision on a GPU home: half floats wherever a load can be served them, f32 elsewhere
let RECURRENT_STATE_F32 = 1l    //! ... f32 on every home
let RECURRENT_STATE_F16 = 2l    //! ... half floats, a load that cannot be served them failing by name
let private RECURRENT_STATE_WORDS = fixed_array("auto", "f32", "f16")   //! the precisions' words, in the constants' order

var private g_recurrent_state = RECURRENT_STATE_AUTO   //! the precision a caller named (`set_recurrent_state_`)

//! Name the precision a GPU home keeps a hybrid model's recurrent state in for the loads that follow - `auto`, `f32` or
//! `f16` - an empty word being `auto`. False for any other word, the choice left as it stood. A load reads it once
def set_recurrent_state_(precision : string) : bool {
    let named = named_word(precision, RECURRENT_STATE_WORDS)
    return false if (named == WORD_REFUSED)
    g_recurrent_state = named_or(named, RECURRENT_STATE_AUTO)
    return true
}

def public recurrent_state_asked() : int64 => g_recurrent_state

//! the word `set_recurrent_state_` takes back for the precision asked
def public recurrent_state_named() : string => RECURRENT_STATE_WORDS[g_recurrent_state]

//! Whether the home's mixer seats serve a plane of format `fmt` beside q8 (`kdim` its K, `rows` its rows)
typedef RdecHcFmtOkFn = function<(fmt : int; kdim : int64; rows : int64) : bool>
//! The mixer planes' formats ahead of `rdec_set_hc`: a site after a site as its blocks arrive, then the head mixer's, then the NextN
//! head's own head mixer's where it rides
typedef RdecSetHcFmtsFn = function<(down_fmts : array<int>; up_fmts : array<int>) : void>

def public rdec_no_hc_fmt(_fmt : int; _kdim : int64; _rows : int64) : bool => false
def public rdec_no_hc_fmts(_down_fmts : array<int>; _up_fmts : array<int>) {
}

var g_rdec_hc_fmt_ok = @@rdec_no_hc_fmt
var g_rdec_set_hc_fmts = @@rdec_no_hc_fmts

//! Install the mixer seats' formats: a home that installs none serves its mixers on q8 planes alone
def public install_moe_gpu_resident_hc_fmts(fmt_ok : RdecHcFmtOkFn; set_fmts : RdecSetHcFmtsFn) {
    g_rdec_hc_fmt_ok = fmt_ok
    g_rdec_set_hc_fmts = set_fmts
}

def public rdec_hc_fmt_ok(fmt : int; kdim, rows : int64) : bool => invoke(g_rdec_hc_fmt_ok, fmt, kdim, rows)
def public rdec_set_hc_fmts(down_fmts, up_fmts : array<int>) { invoke(g_rdec_set_hc_fmts, down_fmts, up_fmts) }
//! `mtp_head_*` the NextN head's own head mixer and `hnorm_rows` the carry's per-stream norm gammas where the head rides the chain (empty rows and -1 blocks otherwise)
def public rdec_set_hc(hc, lr, n_sites : int64; norm_rows : array<float>; inject_rows : array<float>; down_blks, up_blks : array<int64>; head_norm : array<float>; head_down, head_up : int64;
                       mtp_head_norm : array<float>; mtp_head_down, mtp_head_up : int64; hnorm_rows : array<float>) : bool
    => invoke(g_rdec_set_hc, hc, lr, n_sites, norm_rows, inject_rows, down_blks, up_blks, head_norm, head_down, head_up, mtp_head_norm, mtp_head_down, mtp_head_up, hnorm_rows)
def public rdec_set_ngram(l, ind, nrows, kern, dil, bkey, bval : int64; norm_rows : array<float>; conv_taps : array<float>; fkey, fval : int) : bool
    => invoke(g_rdec_set_ngram, l, ind, nrows, kern, dil, bkey, bval, norm_rows, conv_taps, fkey, fval)
def public rdec_set_host_experts(on : bool) { invoke(g_rdec_set_host_experts, on) }
def public rdec_token_split(x : array<float>; cossin : array<float>; side : array<float>; pos, cnt : int64; pick_only : bool; var logits : array<float>; experts : RdecHostExpertsFn) : int64
    => invoke(g_rdec_token_split, x, cossin, side, pos, cnt, pick_only, logits, experts)

//! Routed layer `l`'s hot expert pool: `slots` device slots of one expert's gate, up and down planes each, in the planes' formats.
//! Returns the offset the gate plane's slot 0 answers to in the tier's expert chains, the up and down planes a `stride` and two
//! past it, a slot an expert's elements wide; `base` under 0 = no pool on this layer.
typedef RdecHotLayerFn = function<(l : int64; slots : int64; f1 : int; f3 : int; f2 : int) : tuple<base : int64; stride : int64>>
//! One expert's planes into slot `slot` of layer `l`'s pool, in the gather's device layout: the gate, up and down quants and scales.
typedef RdecHotUploadFn = function<(l : int64; slot : int64; wq1 : array<uint8>; ws1 : array<uint8>; wq3 : array<uint8>; ws3 : array<uint8>; wq2 : array<uint8>; ws2 : array<uint8>) : void>
//! The hits of layer `l`'s routed step: `nhit` pool slots and their routing weights. The device runs their chain while the host
//! sums the misses, and the next segment adds the hit rows to the host's sum.
typedef RdecHotSubmitFn = function<(l : int64; nhit : int64; slots : int64 const?; w : float const?) : void>
//! `open` brackets a run of pool uploads the tier may land in one submit; `false` lands what the bracket holds.
typedef RdecHotBatchFn = function<(open : bool) : void>
//! the verify rows' hits of layer `l`: k slot and weight entries a row, a row's hits first, its misses padded at weight 0
typedef RdecHotSubmitRowsFn = function<(l : int64; nrows : int64; slots : int64 const?; w : float const?) : void>

//! a routed layer's hot expert pool as the hit chain's region records read it, the geometry both discrete homes' pool records
//! derive from: the three planes' formats, an expert's weight blocks a plane (a slot's stride in the records) and the feed's
//! blocks a row (the gate and up's over the model dim, the down's over the expert width)
struct HotLayerGeom {
    on : bool
    f1, f3, f2 : int
    blk1, blk3, blk2 : int64
    xnb1, xnb2 : int64
}

//! the hit chain's records and weights staged in the home's mapped blocks (`m1` / `m3` / `m2` two words a region, `wp` a float a
//! region): region j reads slot `slots[j]`'s blocks and its row's feed (k regions a row), the weights past `nreg` zero to `wlen` so
//! the combine skips them
def hot_stage(H : HotLayerGeom; var m1, m3, m2 : uint?; var wp : float?; k, nreg, wlen : int64; slots : int64 const?; w : float const?) {
    unsafe {
        for (j in range64(wlen)) {
            wp[j] = j < nreg ? w[j] : 0.0
        }
        for (j in range64(nreg)) {
            let xrow = uint((j / k) * H.xnb1)
            m1[j * 2l] = uint(slots[j] * H.blk1)
            m1[j * 2l + 1l] = xrow
            m3[j * 2l] = uint(slots[j] * H.blk3)
            m3[j * 2l + 1l] = xrow
            m2[j * 2l] = uint(slots[j] * H.blk2)
            m2[j * 2l + 1l] = uint(j * H.xnb2)
        }
    }
}

[unused_argument(l, slots, f1, f3, f2)]
def private rdec_unset_hot_layer(l, slots : int64; f1, f3, f2 : int) : tuple<base : int64; stride : int64> => (base = -1l, stride = 0l)
[unused_argument(l, slot, wq1, ws1, wq3, ws3, wq2, ws2)]
def private rdec_unset_hot_upload(l, slot : int64; wq1 : array<uint8>; ws1 : array<uint8>; wq3 : array<uint8>; ws3 : array<uint8>; wq2 : array<uint8>; ws2 : array<uint8>) {
    panic("dasLLAMA: resident hot expert upload hit without an installed GPU driver")
}
[unused_argument(l, nrows, slots, w)]
def private rdec_unset_hot_submit_rows(l, nrows : int64; slots : int64 const?; w : float const?) {
    panic("dasLLAMA: resident hot expert rows submit hit without an installed GPU driver")
}

[unused_argument(l, nhit, slots, w)]
def private rdec_unset_hot_submit(l, nhit : int64; slots : int64 const?; w : float const?) {
    panic("dasLLAMA: resident hot expert submit hit without an installed GPU driver")
}

var g_rdec_hot_layer = @@rdec_unset_hot_layer
var g_rdec_hot_upload = @@rdec_unset_hot_upload
var g_rdec_hot_submit = @@rdec_unset_hot_submit
var g_rdec_hot_submit_rows = @@rdec_unset_hot_submit_rows
var g_rdec_hot_installed = false

//! Install the resident driver's hot expert pool seats - separately, so a tier without them serves every routed expert on the host.
def public install_moe_gpu_resident_hot(hot_layer : RdecHotLayerFn; hot_upload : RdecHotUploadFn; hot_submit : RdecHotSubmitFn; hot_submit_rows : RdecHotSubmitRowsFn) {
    g_rdec_hot_submit_rows = hot_submit_rows
    g_rdec_hot_layer = hot_layer
    g_rdec_hot_upload = hot_upload
    g_rdec_hot_submit = hot_submit
    g_rdec_hot_installed = true
}

def public rdec_hot_installed() : bool => g_rdec_hot_installed

[unused_argument(open)]
def private rdec_unset_hot_batch(open : bool) {}   //! a tier without a batch lands every upload as it comes

var g_rdec_hot_batch = @@rdec_unset_hot_batch

//! Install the tier's upload batch for the pool's placement runs - separately, so a tier without one still serves the pool.
def public install_moe_gpu_resident_hot_batch(hot_batch : RdecHotBatchFn) {
    g_rdec_hot_batch = hot_batch
}

def public rdec_hot_batch(open : bool) {
    invoke(g_rdec_hot_batch, open)
}
def public rdec_hot_layer(l, slots : int64; f1, f3, f2 : int) : tuple<base : int64; stride : int64> => invoke(g_rdec_hot_layer, l, slots, f1, f3, f2)
def public rdec_hot_upload(l, slot : int64; wq1 : array<uint8>; ws1 : array<uint8>; wq3 : array<uint8>; ws3 : array<uint8>; wq2 : array<uint8>; ws2 : array<uint8>) {
    invoke(g_rdec_hot_upload, l, slot, wq1, ws1, wq3, ws3, wq2, ws2)
}
def public rdec_hot_submit(l, nhit : int64; slots : int64 const?; w : float const?) { invoke(g_rdec_hot_submit, l, nhit, slots, w) }

//! the DMA fill: expert `e` off the pinned stream stacks of the layer at `woff1` into slot `slot` of layer `l`'s pool, on the transfer
//! queue into the layer's open batch; false = the tier cannot (no transfer queue, a dry tier, the stacks do not hold it)
typedef RdecHotDmaFn = function<(l, slot, e, woff1 : int64; f1 : int) : bool>
//! layer l's open DMA batch submitted on the transfer queue; the layer's next hit chain waits its landing
typedef RdecHotDmaFlushFn = function<(l : int64) : void>

[unused_argument(l, slot, e, woff1, f1)]
def private rdec_unset_hot_dma(l, slot, e, woff1 : int64; f1 : int) : bool => false

[unused_argument(l)]
def private rdec_unset_hot_dma_flush(l : int64) {}

var private g_rdec_hot_dma = @@rdec_unset_hot_dma
var private g_rdec_hot_dma_flush = @@rdec_unset_hot_dma_flush

//! A home whose decode experts live in the cache ring its prompt streams through, in place of a pool of slots a layer: whether
//! the model at hand takes that form
typedef RdecRingFormFn = function<() : bool>
//! whether expert `e` of the layer at `woff1` is on the device and read this step
typedef RdecRingHasFn = function<(l, e, woff1 : int64; f1 : int) : bool>
//! a miss offered with its heat, which the ring lands where it displaces experts no hotter than it (true), read from the next step
typedef RdecRingOfferFn = function<(l, e, woff1 : int64; f1 : int; heat : float) : bool>
//! the driver's word on expert `e` of layer `l`: its decaying pick count, which the ring keeps the hotter experts by
typedef RdecRingInterestFn = function<(l, e : int64) : float>

def rdec_ring_form_none : bool => false

[unused_argument(l, e, woff1, f1)]
def rdec_ring_has_none(l, e, woff1 : int64; f1 : int) : bool => false

[unused_argument(l, e, woff1, f1, heat)]
def rdec_ring_offer_none(l, e, woff1 : int64; f1 : int; heat : float) : bool => false

[unused_argument(l, e)]
def private rdec_ring_interest_none(l, e : int64) : float => 0.0

var private g_rdec_ring_form = @@rdec_ring_form_none
var private g_rdec_ring_has = @@rdec_ring_has_none
var private g_rdec_ring_offer = @@rdec_ring_offer_none
var private g_rdec_ring_interest = @@rdec_ring_interest_none

def public install_moe_gpu_resident_ring(form : RdecRingFormFn; has : RdecRingHasFn; offer : RdecRingOfferFn) {
    g_rdec_ring_form = form
    g_rdec_ring_has = has
    g_rdec_ring_offer = offer
}

def public set_rdec_ring_interest_fn(interest : RdecRingInterestFn) {
    g_rdec_ring_interest = interest
}

def public rdec_ring_form() : bool => invoke(g_rdec_ring_form)

//! The prefill window's planes ride the cache ring: `bytes` of the ring's planes are the window's while a prompt runs, and
//! hold experts the rest of the time. The driver says the bytes once, ahead of the ring's making; 0 = the window's planes
//! are the home's own allocations
typedef RdecRingWindowFn = function<(bytes : int64) : void>

[unused_argument(bytes)]
def rdec_ring_window_none(bytes : int64) {}

var private g_rdec_ring_window = @@rdec_ring_window_none

def public set_rdec_ring_window_fn(window : RdecRingWindowFn) {
    g_rdec_ring_window = window
}

//! What of a prompt's window the home's cache ring can lend, where every routed layer's experts stream through it: the
//! streamed layers' expert planes a triple a layer (gate, up, down - each its format slot, row length and an expert's rows),
//! the experts a layer, the pool's bytes that join the ring, and the window's bytes that ask to ride. `window_bytes` at the most
typedef RdecRingLendFn = function<(fmts : array<int>; ns, rows : array<int64>; nexp, pool_bytes, window_bytes : int64) : int64>

[unused_argument(fmts, ns, rows, nexp, pool_bytes)]
def rdec_ring_lend_all(fmts : array<int>; ns, rows : array<int64>; nexp, pool_bytes, window_bytes : int64) : int64 => window_bytes

var private g_rdec_ring_lend = @@rdec_ring_lend_all

def public set_rdec_ring_lend_fn(lend : RdecRingLendFn) {
    g_rdec_ring_lend = lend
}

def public rdec_ring_lend(fmts : array<int>; ns, rows : array<int64>; nexp, pool_bytes, window_bytes : int64) : int64
    => invoke(g_rdec_ring_lend, fmts, ns, rows, nexp, pool_bytes, window_bytes)

//! what the resident plan tells a home so it can answer its own device scratch: the prefill window's rows, the model's
//! width, its widest row (the residual, the queries, the hidden), its layers and the recurrent ones with their geometry, the
//! regions, whether it routes, and the context
struct RdecHomeScratchAsk {
    rows, dim, wide, n_layers, n_recurrent, regions, n_expert, seq_cap : int64
    hc_n : int64   //! the hyper-connection streams a row carries, 0 on a plain model
    head : bool    //! the load takes a NextN draft head, whose prompt warm has planes of its own
    qsa_slots, qsa_hs, qsa_nh, qsa_ratio, qsa_keep : int64   //! the QSA indexer's layers, key width, query heads, cells a block and blocks kept; `qsa_slots` 0 on a model without one
    dng : RdecDnGeom
}

//! a home's device allocations the plan's shared formulas do not cover, in bytes: the plan adds them to its scratch
typedef RdecHomeScratchFn = function<(ask : RdecHomeScratchAsk) : int64>

[unused_argument(ask)]
def rdec_home_scratch_none(ask : RdecHomeScratchAsk) : int64 => 0l

var private g_rdec_home_scratch = @@rdec_home_scratch_none
var private g_rdec_hot_chain_on = true   //! the home's pool windows ride a batch chain of their own (the Vulkan batch arm's)
var private g_rdec_home_counted = false  //! the home answers its own scratch: the plan's reserve no longer stands in for planes nobody counted
var private g_rdec_pf_rows_widest = 0l   //! the window `set_rdec_pf_rows_widest` names (0 = none)

def public set_rdec_home_scratch_fn(scratch : RdecHomeScratchFn; hot_chain, counted : bool) {
    g_rdec_home_scratch = scratch
    g_rdec_hot_chain_on = hot_chain
    g_rdec_home_counted = counted
    g_rdec_pf_rows_widest = 0l
}

//! the home's scratch seam as installed: a cell that installs its own puts it back through [[restore_rdec_home_scratch]]
struct RdecHomeScratchPin {
    scratch : RdecHomeScratchFn
    hot_chain : bool
    counted : bool
    pf_rows_widest : int64
}

def public rdec_home_scratch_pin() : RdecHomeScratchPin => RdecHomeScratchPin(scratch = g_rdec_home_scratch, hot_chain = g_rdec_hot_chain_on, counted = g_rdec_home_counted, pf_rows_widest = g_rdec_pf_rows_widest)

def public restore_rdec_home_scratch(pin : RdecHomeScratchPin) {
    set_rdec_home_scratch_fn(pin.scratch, pin.hot_chain, pin.counted)
    g_rdec_pf_rows_widest = pin.pf_rows_widest
}

//! the prompt window the home's plan tries ahead of `PF_ROWS_WIDE`, named after `set_rdec_home_scratch_fn`, which clears it
def public set_rdec_pf_rows_widest(rows : int64) {
    g_rdec_pf_rows_widest = rows
}

def public rdec_pf_rows_widest : int64 => g_rdec_pf_rows_widest

def public rdec_home_counted : bool => g_rdec_home_counted

let private RDEC_VRAM_HEADROOM = 2_147_483_648l    //! auto-arm slack past the tier's desktop reserve: weights and K/V to the cap's brim ran 12x slower on a live desktop
let private RDEC_VRAM_HEADROOM_PCT = 27l
let private RDEC_OS_RESERVE = 1_073_741_824l
let private RDEC_OS_RESERVE_COUNTED = 536_870_912l   //! the reserve on a home that answers its own scratch (`rdec_home_counted`): what is left to cover is the other processes' growth and the driver's own, not planes the plan missed

//! The auto arm's headroom where no OS answers: the WDDM share on Windows (the demotion collapse
//! the constant's comment measures), the fixed floor elsewhere - a Linux driver refuses an
//! allocation past the card out loud instead of demoting it.
def public plan_headroom(budget_bytes : int64; wddm : bool) : int64 => wddm ? max(RDEC_VRAM_HEADROOM, budget_bytes * RDEC_VRAM_HEADROOM_PCT / 100l) : RDEC_VRAM_HEADROOM

//! The room a plan may fill: the tier's cap less its headroom, capped by the OS's room when the OS
//! answers - its per-process budget less what the other processes hold on the adapter and the reserve.
//! A pinned cap takes no headroom and reads no room.
[arch(at="../ARCHITECTURE_GPU_VULKAN_ROOM.md#vk-plan-room")]
def public plan_room(budget_bytes : int64; pinned : bool; os : tuple<budget : int64; usage : int64; adapter_dedicated : int64; adapter_shared : int64>; carve : int64 = 0l) : tuple<headroom : int64; usable : int64; others : int64> {
    let answered = !pinned && os.budget > 0l
    let headroom = (pinned || answered) ? 0l : plan_headroom(budget_bytes, get_platform_name() == "windows")
    var usable = budget_bytes - headroom
    var others = 0l
    if (answered) {
        others = max(os.adapter_dedicated - os.usage, 0l)
        usable = min(usable, os.budget - others - (rdec_home_counted() ? RDEC_OS_RESERVE_COUNTED : RDEC_OS_RESERVE) - carve)
    }
    return (headroom = headroom, usable = usable, others = others)
}

def public rdec_home_scratch(ask : RdecHomeScratchAsk) : int64 => invoke(g_rdec_home_scratch, ask)

def public rdec_hot_chain_on : bool => g_rdec_hot_chain_on

def public rdec_ring_window(bytes : int64) {
    invoke(g_rdec_ring_window, bytes)
}

//! The ring filled from a ranked profile: the driver names every ranked expert to it once, the most picked first
typedef RdecRingSeedNoteFn = function<(l, e, woff1 : int64; f1 : int) : void>
//! the profile's fill, asked at each token step: true where the ring ran one, which it does when it was made and after a
//! prompt gave its window ends back
typedef RdecRingSeedRunFn = function<() : bool>

[unused_argument(l, e, woff1, f1)]
def rdec_ring_seed_note_none(l, e, woff1 : int64; f1 : int) {}

def rdec_ring_seed_run_none : bool => false

var private g_rdec_ring_seed_note = @@rdec_ring_seed_note_none
var private g_rdec_ring_seed_run = @@rdec_ring_seed_run_none

def public install_moe_gpu_resident_ring_seed(note : RdecRingSeedNoteFn; run : RdecRingSeedRunFn) {
    g_rdec_ring_seed_note = note
    g_rdec_ring_seed_run = run
}

def public rdec_ring_seed_note(l, e, woff1 : int64; f1 : int) {
    invoke(g_rdec_ring_seed_note, l, e, woff1, f1)
}

def public rdec_ring_seed_run() : bool => invoke(g_rdec_ring_seed_run)

def public rdec_ring_has(l, e, woff1 : int64; f1 : int) : bool => invoke(g_rdec_ring_has, l, e, woff1, f1)

def public rdec_ring_offer(l, e, woff1 : int64; f1 : int; heat : float) : bool => invoke(g_rdec_ring_offer, l, e, woff1, f1, heat)

def public rdec_ring_interest(l, e : int64) : float => invoke(g_rdec_ring_interest, l, e)

//! Layer `l`'s row of the home's ring table settled as the ring stands, for a token graph whose device looks its picks up.
typedef RdecRingTableFn = function<(l, woff1 : int64; f1 : int) : void>
//! The picks the device made for layer `l` of the running token graph - k records of an expert, its routing weight's bits
//! and whether the ring held it - or null where the host picks off the logits.
typedef RdecDevPicksFn = function<(l : int64) : uint const?>
//! The driver's part of a row's settling: it knows the layer's stack, the home asks it by layer.
typedef RdecDevTableFn = function<(l : int64) : void>

[unused_argument(l, woff1, f1)]
def rdec_ring_table_none(l, woff1 : int64; f1 : int) {}
[unused_argument(l)]
def rdec_dev_picks_none(l : int64) : uint const? => null
[unused_argument(l)]
def rdec_dev_table_none(l : int64) {}

var private g_rdec_ring_table = @@rdec_ring_table_none
var private g_rdec_dev_picks = @@rdec_dev_picks_none
var private g_rdec_dev_table = @@rdec_dev_table_none

//! Install the home's device picks: the ring table's row fill and the picks' read - separately, so a home without them
//! leaves every pick to the host.
def public install_moe_gpu_resident_dev_picks(row_fill : RdecRingTableFn; picks : RdecDevPicksFn) {
    g_rdec_ring_table = row_fill
    g_rdec_dev_picks = picks
}

def public set_rdec_dev_table_fn(settle : RdecDevTableFn) {
    g_rdec_dev_table = settle
}

def public rdec_ring_table(l, woff1 : int64; f1 : int) { invoke(g_rdec_ring_table, l, woff1, f1) }
def public rdec_dev_picks(l : int64) : uint const? => invoke(g_rdec_dev_picks, l)
def public rdec_dev_table(l : int64) { invoke(g_rdec_dev_table, l) }

//! The driver's work that serves no part of the running step (the cache's offers): a home whose token command waits a
//! segment calls `rdec_after_launch` behind the segment's launch, so the work runs while the device does
typedef RdecAfterLaunchFn = function<() : void>

def rdec_after_launch_none() {}

var private g_rdec_after_launch = @@rdec_after_launch_none

def public set_rdec_after_launch_fn(after : RdecAfterLaunchFn) {
    g_rdec_after_launch = after
}

def public rdec_after_launch() {
    invoke(g_rdec_after_launch)
}

//! The decode thread's time across a token command, split by what the thread was doing. One running mark: `dec_lap` gives
//! the time since the last mark to a part and moves the mark, so the parts sum to the token's wall with nothing counted twice
enum DecClock {
    outside        //! between two token commands: the sampler, the reply's bookkeeping, the next step's inputs
    seg_launch     //! a segment's launch call
    seg_wait       //! the wait for a segment's end
    pick           //! a routed layer's picks: the rows read in, the top-k, the weight folds
    cache          //! the cache's split of the picks into hits and misses, the hit records staged
    hit_launch     //! a hit chain's launch call
    offer          //! the cache's offers: the copy calls behind the misses
    miss           //! the host's sum of the misses
    tail           //! the rest of the host's layer step
    close          //! the command past its last segment
    miss_feed      //! the miss sum's parts, in its order (`dec_lap_miss`): the input row quantized for the experts
    miss_fetch     //! ... the missed experts' planes asked and found
    miss_gate      //! ... the gate pass over the misses, forked across the lanes
    miss_up        //! ... the up pass, forked
    miss_act       //! ... the bias and the activation, on the decode thread
    miss_rq        //! ... the hidden rows quantized for the down pass, on the decode thread
    miss_down      //! ... the down pass, forked
    miss_reduce    //! ... the picks' rows summed under their weights, on the decode thread
    hit_wait       //! the wait for the hit chain's end, ahead of the cache's offers
}

enum DecCount {
    segments
    hit_chains
    hits
    misses
    offers
}

let private DEC_CLOCK_PARTS = 19
let private DEC_CLOCK_COUNTS = 5
let private DEC_CLOCK_NAMES = fixed_array("outside the command", "segment launch", "segment wait", "picks", "cache split", "hit launch", "offers", "miss sum", "step tail", "close",
    "miss feed", "miss fetch", "miss gate", "miss up", "miss act", "miss requant", "miss down", "miss reduce", "hits' end wait")
let private DEC_CLOCK_SAY_TOKENS = 64l           //! tokens a report line
let private DEC_CLOCK_BREAK_NS = 50_000_000l     //! a longer gap between two token commands is a reply's boundary, left out

var private g_dec_clock_live = false
var private g_dec_clock_mark = 0l
var private g_dec_clock_win = 0l
var private g_dec_clock_tokens = 0l
var private g_dec_clock_ticks : int64[DEC_CLOCK_PARTS]
var private g_dec_clock_counts : int64[DEC_CLOCK_COUNTS]

//! a token command opens (`on`: the profile's knob and a token command) or any other command does, which stops the laps
def public dec_clock_open(on : bool) {
    g_dec_clock_live = on
    return if (!on)
    let now = ref_time_ticks()
    if (g_dec_clock_mark != 0l && get_time_nsec(g_dec_clock_mark) < DEC_CLOCK_BREAK_NS) {
        g_dec_clock_ticks[int(DecClock.outside)] += now - g_dec_clock_mark
    }
    if (g_dec_clock_win == 0l) {
        g_dec_clock_win = now
    }
    g_dec_clock_mark = now
    dec_lap_mark(-1)
}

var private g_dec_lap_trace = false           //! the laps go to the job queue's trace as markers (`dec_lap_trace`)
var private g_dec_lap_marks : array<string>   //! "lap:<part>", a part of `DEC_CLOCK_NAMES` each

//! The clock's laps as markers of the job queue's trace while `on`: `lap:<part>` at the end of each part, `lap:` where a
//! token command opens - the timeline viewer draws the stretch between two of them as the bar of the part the later one
//! names. They compile in under JOBQUE_PROFILING alone, and the clock has to be live
def public dec_lap_trace(on : bool) {
    if (empty(g_dec_lap_marks)) {
        g_dec_lap_marks |> reserve(length(DEC_CLOCK_NAMES))
        for (n in DEC_CLOCK_NAMES) {
            g_dec_lap_marks |> push("lap:{n}")
        }
    }
    g_dec_lap_trace = on
}

def private dec_lap_mark(part : int) {   // nolint:LINT012,LINT019 - part is only read where JOBQUE_PROFILING_ENABLED compiles the body in
    static_if (JOBQUE_PROFILING_ENABLED) {
        if (g_dec_lap_trace) {
            profile_marker(part < 0 ? "lap:" : g_dec_lap_marks[part], 0)
        }
    }
}

def public dec_lap(part : DecClock) {
    return if (!g_dec_clock_live)
    let now = ref_time_ticks()
    g_dec_clock_ticks[int(part)] += now - g_dec_clock_mark
    g_dec_clock_mark = now
    dec_lap_mark(int(part))
}

//! the miss sum's part `part` (0 = the feed, in `DecClock`'s order from `miss_feed`) takes the time since the last mark
def public dec_lap_miss(part : int) {
    return if (!g_dec_clock_live)
    let now = ref_time_ticks()
    g_dec_clock_ticks[int(DecClock.miss_feed) + part] += now - g_dec_clock_mark
    g_dec_clock_mark = now
    dec_lap_mark(int(DecClock.miss_feed) + part)
}

def public dec_count(what : DecCount; n : int64) {
    return if (!g_dec_clock_live)
    g_dec_clock_counts[int(what)] += n
}

//! the token command's end: the report line every `DEC_CLOCK_SAY_TOKENS` tokens, a token's parts in microseconds
def public dec_clock_close() {
    return if (!g_dec_clock_live)
    dec_lap(DecClock.close)
    g_dec_clock_live = false
    g_dec_clock_tokens++
    if (g_dec_clock_tokens >= DEC_CLOCK_SAY_TOKENS) {
        dec_clock_say()
    }
}

[cold_path]
def private dec_clock_say() {
    let ns_tick = double(get_time_nsec(g_dec_clock_win)) / double(max(ref_time_ticks() - g_dec_clock_win, 1l))
    let per = ns_tick / 1000.0lf / double(g_dec_clock_tokens)
    var total = 0l
    for (t in g_dec_clock_ticks) {
        total += t
    }
    let line = build_string() $(var w) {
        w |> write("decode clock: {g_dec_clock_tokens} tokens, a token {int64(double(total) * per)} us =")
        for (i in range(DEC_CLOCK_PARTS)) {
            w |> write("{i > 0 ? " +" : ""} {DEC_CLOCK_NAMES[i]} {int64(double(g_dec_clock_ticks[i]) * per)}")
            g_dec_clock_ticks[i] = 0l
        }
        let n = double(g_dec_clock_tokens)
        w |> write("; a token {double(g_dec_clock_counts[int(DecCount.segments)]) / n:.1f} segments, {double(g_dec_clock_counts[int(DecCount.hit_chains)]) / n:.1f} hit chains, {double(g_dec_clock_counts[int(DecCount.hits)]) / n:.1f} hits, {double(g_dec_clock_counts[int(DecCount.misses)]) / n:.1f} misses, {double(g_dec_clock_counts[int(DecCount.offers)]) / n:.1f} offers")
    }
    to_log(LOG_INFO, "{line}\n")
    for (c in g_dec_clock_counts) {
        c = 0l
    }
    g_dec_clock_tokens = 0l
    g_dec_clock_win = 0l
}

def public install_moe_gpu_resident_hot_dma(dma : RdecHotDmaFn; flush : RdecHotDmaFlushFn) {
    g_rdec_hot_dma = dma
    g_rdec_hot_dma_flush = flush
}

var private g_moe_gpu_streams = false   //! the tier streams expert stacks through pinned mirrors (`moe_gpu_upload_stack` under `stream`): the Vulkan tier's word

//! Install the tier's word that it streams expert stacks through pinned mirrors: the resident driver's prompt stream arm reads it
def public set_moe_gpu_streams(on : bool) {
    g_moe_gpu_streams = on
}

def public moe_gpu_streams() : bool => g_moe_gpu_streams

def public rdec_hot_dma(l, slot, e, woff1 : int64; f1 : int) : bool => invoke(g_rdec_hot_dma, l, slot, e, woff1, f1)

def public rdec_hot_dma_flush(l : int64) => invoke(g_rdec_hot_dma_flush, l)
def public rdec_hot_submit_rows(l, nrows : int64; slots : int64 const?; w : float const?) { invoke(g_rdec_hot_submit_rows, l, nrows, slots, w) }

var private g_cuda_want_warned = false
var private g_gpu_home = ""   //! the discrete home whose entry fills the tier's seats ("vulkan" | "cuda"); "" until first read
var private g_gpu_home_installers : table<string; array<function<() : void>>>   //! a home's seat installers, by its name
var private g_gpu_home_shared_installers : array<function<() : void>>   //! the installers of seats every home holds alike, run on every switch

//! the environment's spelling of the home: "cuda" where DASLLAMA_CUDA asks for it in a build that carries the home, else "vulkan"
def private gpu_home_default : string {
    static_if (typeinfo builtin_module_exists(cuda)) {
        return g_env_gpu.cuda ? "cuda" : "vulkan"
    } else {
        if (g_env_gpu.cuda && !g_cuda_want_warned) {
            g_cuda_want_warned = true
            to_log(LOG_WARNING, "dasLLAMA: DASLLAMA_CUDA asks for the CUDA home, which this build does not carry (DAS_CUDA_DISABLED, or a 32-bit host) - the Vulkan home keeps the GPU tier\n")
        }
        return "vulkan"
    }
}

//! A GPU driver's decline counter (the Vulkan and CUDA homes' alike): `counts` by reason name (the gates read deltas on them), `total` over every reason,
//! and the log said once per (who, reason) in the words the caller passes - `who` names the driver and its model family.
struct GpuDeclineCounter {
    home : string   //! the home the log line names; empty reads as the Vulkan home, whose counters declare no field
    counts : table<string; int64>
    total : int64
    said : table<string>
}

//! Count `reason` for `who`, say it once in `words` (the reason name when empty); answers false so a decline site returns it.
[cold_path]
def note(var c : GpuDeclineCounter; who, reason : string; words : string = "") : bool {
    c.counts[reason] = (c.counts?[reason] ?? 0l) + 1l
    c.total++
    let key = "{who}/{reason}"
    if (!key_exists(c.said, key)) {
        c.said |> insert(key)
        let home = empty(c.home) ? "vulkan" : c.home
        let why = empty(words) ? reason : words
        to_log(LOG_INFO, "dasLLAMA {home}: {who} declined - {why}\n")
    }
    return false
}

//! Forget what was said for `who`: the next decline of each reason logs again (a driver calls it as a new model arrives).
[cold_path]
def unsay(var c : GpuDeclineCounter; who : string) {
    let prefix = "{who}/"
    var gone <- [for (k in keys(c.said)); k; where starts_with(k, prefix)]
    for (k in gone) {
        c.said |> erase(k)
    }
}

//! the home whose seats the tier holds: the environment's spelling until `set_gpu_home_` moves it (the facade's `gpu_home`)
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def gpu_home_() : string {
    if (empty(g_gpu_home)) {
        g_gpu_home = gpu_home_default()
    }
    return g_gpu_home
}

//! the CUDA home takes the tier's seats in place of the Vulkan home (DASLLAMA_CUDA, or `set_gpu_home("cuda")`), read at both entries' [init]
def public gpu_want_cuda : bool => gpu_home_() == "cuda"

//! the rows the N-row token command steps at once on the home the box asks for
def public rdec_home_nrow_max() : int64 => gpu_want_cuda() ? CUD_NROW_MAX : RDEC_NROW_MAX

//! ... and the routed slots that home's decode step stages
def public rdec_home_routed_slots() : int64 => gpu_want_cuda() ? CUD_ROUTED_SLOTS : RDEC_ROUTED_SLOTS

//! a home's entry, and every driver with seats of its own (the assistant drafter's), registers its seat installer under the
//! home's name at [init]; where the home is asked for, the registrant runs it there as well
def public register_gpu_home(name : string; install : function<() : void>) {
    g_gpu_home_installers[name] |> push(install)
}

//! a driver whose seats read the same under every home registers its installer here at [init] and runs it there itself:
//! `set_gpu_home_` resets every seat, then runs the shared installers before the named home's
def public register_gpu_home_shared(install : function<() : void>) {
    g_gpu_home_shared_installers |> push(install)
}

//! the shared installer taken back out (a test's, registered for one cell)
def public unregister_gpu_home_shared(install : function<() : void>) {
    let at = find_index(g_gpu_home_shared_installers, install)
    if (at >= 0) {
        g_gpu_home_shared_installers |> erase(at)
    }
}

//! the homes this build carries - the names `set_gpu_home_` takes (the facade's `gpu_homes`)
def gpu_homes_() : array<string> => [for (k in keys(g_gpu_home_installers)); k]

//! Move the tier onto the named home before it arms: every seat back to its declared default, the shared installers and
//! then the home's entry filling them. False, said, for a home this build does not carry or a tier already armed on
//! another home (the environment arms at [init] under DASLLAMA_GPU: spell the home there, DASLLAMA_CUDA, or arm from the program)
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def set_gpu_home_(name : string) : bool {
    return true if (name == gpu_home_())
    if (!key_exists(g_gpu_home_installers, name)) {
        to_log(LOG_WARNING, "dasLLAMA: set_gpu_home(\"{name}\") names a GPU home this build does not carry (it has {gpu_homes_()}) - the tier stays on {gpu_home_()}\n")
        return false
    }
    if (g_moe_gpu_installed) {
        to_log(LOG_WARNING, "dasLLAMA: set_gpu_home(\"{name}\") after the tier armed on {gpu_home_()} - a home switch runs before the first arm (the environment armed it at [init]: spell the home there, DASLLAMA_CUDA=1, or leave DASLLAMA_GPU unset and arm from the program)\n")
        return false
    }
    g_gpu_home = name
    return reinstall_gpu_home_seats()
}

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public reset_gpu_home_seats() : bool {
    if (g_moe_gpu_installed) {
        to_log(LOG_WARNING, "dasLLAMA: reset_gpu_home_seats() after the tier armed on {gpu_home_()} - the seats stay\n")
        return false
    }
    gpu_home_reset_fn_slots()
    gpu_home_reset_flags()
    for (install in g_gpu_home_shared_installers) {
        invoke(install)
    }
    return true
}

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public reinstall_gpu_home_seats() : bool {
    return false if (!reset_gpu_home_seats())
    for (install in g_gpu_home_installers?[gpu_home_()] ?? default<array<function<() : void>>>) {
        invoke(install)
    }
    return true
}

//! Install the resident driver's hybrid (deltanet) seats - separately, so a tier without them
//! declines recurrent layers by name instead of serving a model it cannot step.
def public install_moe_gpu_resident_dn(set_dn_layer : RdecSetDnLayerFn; upload_dn_ba : RdecUploadDnBaFn; dn_own : RdecDnOwnFn; dn_prefill_own : RdecDnPrefillOwnFn; dn_own_zero : RdecDnOwnFn) {
    g_rdec_set_dn_layer = set_dn_layer
    g_rdec_upload_dn_ba = upload_dn_ba
    g_rdec_dn_own = dn_own
    g_rdec_dn_prefill_own = dn_prefill_own
    g_rdec_dn_own_zero = dn_own_zero
    g_rdec_dn_installed = true
}

def public rdec_dn_installed() : bool => g_rdec_dn_installed

typedef RdecSelectRegionFn = function<(region : int64) : void>

[unused_argument(region)]
def private rdec_unset_select_region(region : int64) {}

var g_rdec_select_region = @@rdec_unset_select_region
var private g_rdec_regions_installed = false

//! Install the resident driver's mirror-region seat - separately, so a tier without it serves one region, one session's history at a time.
def public install_moe_gpu_resident_regions(select_region : RdecSelectRegionFn) {
    g_rdec_select_region = select_region
    g_rdec_regions_installed = true
}

def public rdec_regions_installed() : bool => g_rdec_regions_installed

//! Every mirror address and the next token command resolve against mirror region `region`.
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public rdec_select_region(region : int64) { invoke(g_rdec_select_region, region) }
def public rdec_set_dn_layer(l, bqkv, bz, bout, bbeta, balpha, b1, b3, b2, ba_off : int64; fqkv, fz, fout, fbeta, falpha, f1, f3, f2 : int; convw : float const?; wnormp : float const?; ap : float const?; dtp : float const?) { invoke(g_rdec_set_dn_layer, l, bqkv, bz, bout, bbeta, balpha, b1, b3, b2, ba_off, fqkv, fz, fout, fbeta, falpha, f1, f3, f2, convw, wnormp, ap, dtp) }
def public rdec_upload_dn_ba(rows : array<float>) { invoke(g_rdec_upload_dn_ba, rows) }
def public rdec_dn_own(l : int64; stp : float?; histp : float?) { invoke(g_rdec_dn_own, l, stp, histp) }
//! After a resident prefill: layer `l`'s device-advanced deltanet state and conv history become the
//! session's (`stp`/`histp` name the owner) - the slot stays valid and dirty, so the first decode's
//! owner bind finds it in place and a host read of an owner with a host copy syncs it down through `dn_flush_layer`.
def public rdec_dn_prefill_own(l : int64; stp : float?; histp : float?) { invoke(g_rdec_dn_prefill_own, l, stp, histp) }
//! Layer `l`'s slot in the selected region zeroed on the card, no upload, and bound to the owner `stp` / `histp` name
def public rdec_dn_own_zero(l : int64; stp : float?; histp : float?) { invoke(g_rdec_dn_own_zero, l, stp, histp) }

//! Install the resident whole-stack decode driver (a GPU backend calls this at [init]).
def public install_moe_gpu_resident(reserve : RdecReserveFn; place : RdecPlaceFn; prepare : RdecPrepareFn;
                                    norms : RdecNormsFn; set_layer : RdecSetLayerFn; set_cls : RdecSetClsFn;
                                    token : RdecTokenFn; prefill : RdecPrefillFn;
                                    kv_sync : RdecKvSyncFn; kv_read : RdecKvReadFn) {
    g_rdec_reserve = reserve
    g_rdec_place = place
    g_rdec_prepare = prepare
    g_rdec_norms = norms
    g_rdec_set_layer = set_layer
    g_rdec_set_cls = set_cls
    g_rdec_token = token
    g_rdec_prefill = prefill
    g_rdec_kv_sync = kv_sync
    g_rdec_kv_read = kv_read
    g_rdec_installed = true
}

typedef RdecPrefillIdsFn = function<(tokens : array<int64>; emb_scale : float; cos_batch : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) : void>
//! the token table placed in the arena at `emb_block` in format `fmt` (q8 or a superblock format), its rows taking `escale`: the
//! ids prefill and the one-row token command then gather the rows on the device; false = the device has no gather for `fmt`
typedef RdecSetEmbFn = function<(emb_block : int64; fmt : int; escale : float) : bool>
//! Rows of read slack past a cm2 region's last row: the m column loads a partial column unclamped, so
//! every plane a tile reads (the residency plan's scratch, the prefill's gathered rows, a probe's) carries them.
let public TILE_READ_SLACK = 128l

[unused_argument(tokens, emb_scale, cos_batch, npos, pos0, logits, experts)]
def private rdec_unset_prefill_ids(tokens : array<int64>; emb_scale : float; cos_batch : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    panic("dasLLAMA: ids-form resident prefill hit without an installed GPU driver")
}
[unused_argument(emb_block, fmt, escale)]
def private rdec_unset_set_emb(emb_block : int64; fmt : int; escale : float) : bool => false

var g_rdec_prefill_ids = @@rdec_unset_prefill_ids
var g_rdec_set_emb = @@rdec_unset_set_emb
var g_rdec_prefill_ids_installed = false

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public install_rdec_prefill_ids(prefill_ids : RdecPrefillIdsFn; set_emb : RdecSetEmbFn) {
    g_rdec_prefill_ids = prefill_ids
    g_rdec_set_emb = set_emb
    g_rdec_prefill_ids_installed = true
}

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public rdec_prefill_ids_installed() : bool => g_rdec_prefill_ids_installed
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public rdec_prefill_ids(tokens : array<int64>; emb_scale : float; cos_batch : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    invoke(g_rdec_prefill_ids, tokens, emb_scale, cos_batch, npos, pos0, logits, experts)
}

//! the prefill over the host's rows `x_batch` whose per-layer-embedding side rows the device gathers off the per-layer table at
//! `side_ids` and finishes under the projection (a media span: its rows embedded on the host, its side rows the pad id's)
typedef RdecPrefillSideIdsFn = function<(x_batch : array<float>; side_ids : array<int64>; cos_batch : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) : void>
[unused_argument(x_batch, side_ids, cos_batch, npos, pos0, logits, experts)]
def private rdec_unset_prefill_side_ids(x_batch : array<float>; side_ids : array<int64>; cos_batch : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    panic("dasLLAMA: the side-ids resident prefill hit on a home that installs none")
}
var g_rdec_prefill_side_ids = @@rdec_unset_prefill_side_ids
var g_rdec_prefill_side_ids_installed = false

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public install_rdec_prefill_side_ids(prefill : RdecPrefillSideIdsFn) {
    g_rdec_prefill_side_ids = prefill
    g_rdec_prefill_side_ids_installed = true
}

def public rdec_prefill_side_ids_installed() : bool => g_rdec_prefill_side_ids_installed
def public rdec_prefill_side_ids(x_batch : array<float>; side_ids : array<int64>; cos_batch : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    invoke(g_rdec_prefill_side_ids, x_batch, side_ids, cos_batch, npos, pos0, logits, experts)
}
//! One segment of a segmented resident prefill: `npos` rows at `row0` of the call's rows are one session's chunk from
//! absolute position `pos0`, its K/V into mirror `region`
struct public RdecPfSeg {
    row0 : int64
    npos : int64
    pos0 : int64
    region : int64
    seg : int64 = 0l   //! the call's segment this is, or the part of it inside a window, belongs to: the captures name their segment by it
    koff : int64 = 0l   //! the segment's first row in its region, past the segments packed before it (a scratch window's)
}

//! A checkpoint stop inside a resident prefill call: segment `seg`'s state after its first `row` rows lands in checkpoint row
//! `slot` of the segment's region (the state, the conv history as the ring image the row's parity reads, the n-gram ring)
struct public RdecPfCap {
    seg : int64
    row : int64
    slot : int64
}

typedef RdecPrefillCapsFn = function<(caps : array<RdecPfCap>) : void>

[unused_argument(caps)]
def private rdec_unset_prefill_caps(caps : array<RdecPfCap>) {
    panic("dasLLAMA: a resident prefill's checkpoint captures asked without an installed GPU driver")
}

var g_rdec_prefill_caps = @@rdec_unset_prefill_caps

//! Install the driver's capture list seat: the stops the next prefill call leaves checkpoints at inside its windows
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public install_rdec_prefill_caps(caps_fn : RdecPrefillCapsFn) {
    g_rdec_prefill_caps = caps_fn
}

//! the captures the next resident prefill call (one session's or segmented) leaves; an empty list asks none
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public rdec_prefill_caps(caps : array<RdecPfCap>) {
    invoke(g_rdec_prefill_caps, caps)
}

def public rdec_window_segs(segs : array<RdecPfSeg>; w0, wlen : int64; var out : array<RdecPfSeg>) {
    //! a part's `row0` is window-local, its `pos0` the segment's position at its first row, its `seg` the call's segment
    out |> clear()
    for (sg, i in segs, count()) {
        let lo = max(sg.row0, w0)
        let hi = min(sg.row0 + sg.npos, w0 + wlen)
        continue if (hi <= lo)
        out |> push(RdecPfSeg(row0 = lo - w0, npos = hi - lo, pos0 = sg.pos0 + (lo - sg.row0), region = sg.region, seg = int64(i), koff = sg.koff))
    }
}

//! the slot of the segment whose last row is window row `row` of the window at `w0`, else -1
def public rdec_seg_ending_at(segs : array<RdecPfSeg>; w0, row : int64) : int64 {
    for (sg, i in segs, count()) {
        return int64(i) if (sg.row0 + sg.npos - 1l == w0 + row)
    }
    return -1l
}

//! the slot of the segment a window part ends - the part's last row is the segment's - else -1; by position, so the part's rows
//! may sit anywhere in the window's planes
def public rdec_part_end_slot(segs : array<RdecPfSeg>; part : RdecPfSeg) : int64 =>
    part.pos0 + part.npos == segs[part.seg].pos0 + segs[part.seg].npos ? part.seg : -1l

var private g_rdec_pf_tail_cut = true   //! the window chain's cut at a shared-K/V tail; off = every row walks every layer (the A/B lever)

//! The window chain's tail cut on or off (`ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-tail-cut`), under DASLLAMA_GPU_PF_TAIL_CUT
def public set_rdec_prefill_tail_cut(on : bool) {
    g_rdec_pf_tail_cut = on
    to_log(LOG_INFO, "dasLLAMA: set_rdec_prefill_tail_cut({on}) - the window chain's cut at a shared-K/V tail ({on ? "on" : "off: every row walks every layer"})\n")
}

def public rdec_prefill_tail_cut() : bool => g_rdec_pf_tail_cut && g_env_gpu.gpu_pf_tail_cut

//! The rows a prefill call's next window takes of the `left` it still owes, a window holding `window` at most: whole windows
//! first and the odd part last, or under `DASLLAMA_GPU_PF_ODD_FIRST` (`odd_first`) the odd part first where it is
//! `PF_WINDOW_MIN` rows or more - a shorter one stays last, where a window's rows may be under the chain's tile
def public rdec_pf_window_take(left, window : int64; odd_first : bool) : int64 {
    return min(left, window) if (!odd_first || left <= window || window <= 0l)
    let odd = left % window
    return odd >= PF_WINDOW_MIN ? odd : window
}

var private g_rdec_window_device : array<int64>   //! a layer -> the rows from which its prompt window stays on the device, 0 = never

//! Layer `l`'s prompt window of `min_rows` rows or more runs every routed expert on the device, its rows never brought down and
//! its sums left in the home's accumulator (0 = never): the driver marks its streamed layers at the arm, and a home's window
//! chain asks before the layer's cut (`rdec_window_device`), since the cut is where the rows would cross
def public set_rdec_window_device(l, min_rows : int64) {
    if (l >= long_length(g_rdec_window_device)) {
        g_rdec_window_device |> resize(l + 1l)
    }
    g_rdec_window_device[l] = min_rows
}

//! no layer's window stays on the device: the arm's first step and the model's drop
def public rdec_window_device_clear {
    g_rdec_window_device |> clear()
}

def public rdec_window_device(l, nrows : int64) : bool
    => l < long_length(g_rdec_window_device) && g_rdec_window_device[l] > 0l && nrows >= g_rdec_window_device[l]

//! DASLLAMA_GPU_PF_DEVICE_ROWS said at a driver's load with streamed layers on a home that sweeps them (`sweeps`): nothing where
//! the knob stands unset in `env`
def public rdec_pf_device_rows_say(env : GpuTierEnv; sweeps : bool) {
    return if (!sweeps || env.gpu_pf_device_rows == 0l)
    if (env.gpu_pf_device_rows < 0l) {
        to_log(LOG_INFO, "dasLLAMA: DASLLAMA_GPU_PF_DEVICE_ROWS={env.gpu_pf_device_rows} - a streamed layer's prompt window splits its experts with the host at every size, and its rows and routed sums cross the bus each layer (unset it, or set it to 0, to sweep a window of 1536 rows or more onto the device)\n")
    } else {
        to_log(LOG_INFO, "dasLLAMA: DASLLAMA_GPU_PF_DEVICE_ROWS={env.gpu_pf_device_rows} - a streamed layer's prompt window of {env.gpu_pf_device_rows} rows or more runs every picked expert on the device behind a whole-layer sweep (unset it, or set it to 0, for 1536 rows)\n")
    }
}

//! DASLLAMA_GPU_PF_ODD_FIRST said at a driver's load: nothing where the knob stands off in `env`
def public rdec_pf_odd_first_say(env : GpuTierEnv) {
    if (env.gpu_pf_odd_first) {
        to_log(LOG_INFO, "dasLLAMA: DASLLAMA_GPU_PF_ODD_FIRST=1 - a prefill call past the prompt window runs its odd part as the first window where it is {PF_WINDOW_MIN} rows or more (unset it for whole windows first)\n")
    }
}

//! DASLLAMA_GPU_PF_TAIL_CUT=0 said at a driver's load on a model with a shared-K/V tail (`tail`): nothing where the knob
//! stands on in `env` or the model has no tail to cut
def public rdec_tail_cut_say(env : GpuTierEnv; tail : bool) {
    if (tail && !env.gpu_pf_tail_cut) {
        to_log(LOG_INFO, "dasLLAMA: DASLLAMA_GPU_PF_TAIL_CUT=0 - every prompt row walks every layer of the shared-K/V tail (unset it, or set it to 1, to stop a row nobody reads at the last layer that stores K/V rows)\n")
    }
}

//! The Vulkan home's decode tile knobs in `env` said at its driver's load, each by its env spelling and only where it moves a
//! layer's form: `tile_layers` the layers of the tile's shape, `far_layers` the flat ones among them, `cm2_flash` the device's
//! prefill flash on the cm2 arm, where the unset tile knob leaves the tile form off
def public vk_attn_knobs_say(env : VulkanEnv; tile_layers, far_layers : int64; cm2_flash : bool) {
    let tile = env.vk_attn_tile
    if (tile_layers > 0l && tile >= 0l && (tile == 0l) != cm2_flash) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: DASLLAMA_VK_ATTN_TILE={tile} - the rows of one session attend on the {tile == 0l ? "row form" : "decode tile form"} on {tile_layers} layers (unset it, or set it to -1, for the tile form where the device's prefill flash is the KHR arm)\n")
    }
    if (far_layers > 0l && env.vk_attn_tile_far == 0l) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: DASLLAMA_VK_ATTN_TILE_FAR=0 - the one-row step past the wide position attends on the row form's wide pieces on {far_layers} flat layers (unset it, or set it to 1, for the decode tile form)\n")
    }
}

//! DASLLAMA_VK_FA_WIDE=0 in `env` said at the Vulkan window's setup on a model with a head-256 layer on the cm2 flash tiles (`h256`)
def public vk_fa_wide_say(env : VulkanEnv; h256 : bool) {
    if (h256 && env.vk_fa_wide == 0l) {
        to_log(LOG_INFO, "dasLLAMA vulkan tier: DASLLAMA_VK_FA_WIDE=0 - the prefill flash pass at a head of 256 runs the 64-row stamps (unset it, or set it to 1, for the wide cm2 stamps)\n")
    }
}

//! The CUDA home's attention knobs in `env` said at its driver's load, each by its env spelling and only where it moves a
//! layer's form: `tile_layers` the layers the decode tile's stamps serve, `far_layers` the flat ones among them, `wide_layers`
//! the flat layers at a head of 512 or 256, `pieces_cap` the most key pieces the far row takes
def public cuda_attn_knobs_say(env : VulkanEnv; tile_layers, far_layers, wide_layers, pieces_cap : int64) {
    let tile_on = env.cuda_attn_tile != 0l
    if (tile_layers > 0l && !tile_on) {
        to_log(LOG_INFO, "dasLLAMA cuda tier: DASLLAMA_CUDA_ATTN_TILE=0 - the rows of one session and the far row attend on the row form on {tile_layers} layers (unset it, or set it to 1, for the decode tile form)\n")
    }
    let far = env.cuda_attn_tile_far
    if (far_layers > 0l && tile_on && far >= 0l) {
        let reach = far == 0l ? "at no position" : "from {far} keys"
        to_log(LOG_INFO, "dasLLAMA cuda tier: DASLLAMA_CUDA_ATTN_TILE_FAR={far} - the one-row step attends on the decode tile form {reach} on {far_layers} flat layers (unset it, or set it to -1, for the driver's count by the device)\n")
    }
    let pieces = env.cuda_attn_tile_pieces
    if (far_layers > 0l && tile_on && far != 0l && pieces > 0l) {
        to_log(LOG_INFO, "dasLLAMA cuda tier: DASLLAMA_CUDA_ATTN_TILE_PIECES={pieces} - the far row splits a K/V head's q tile into {min(pieces, pieces_cap)} key pieces, held to {pieces_cap} at most (unset it, or set it to 0, for the driver's pick by the keys an SM serves)\n")
    }
    if (wide_layers > 0l && env.cuda_fa_wide == 0l) {
        to_log(LOG_INFO, "dasLLAMA cuda tier: DASLLAMA_CUDA_FA_WIDE=0 - the prefill flash pass at a head of 512 or 256 runs the narrower tiles every home shares on {wide_layers} layers (unset it, or set it to 1, for the wide tile)\n")
    }
}

//! DASLLAMA_CUDA_MOE_FP4_ROWS in `env` said at the CUDA driver's load on a model with `fp4_layers` routed layers on the FP4 expert chain
def public cuda_moe_fp4_rows_say(env : VulkanEnv; fp4_layers : int64) {
    let rows = env.cuda_moe_fp4_rows
    if (fp4_layers > 0l && rows >= 0l) {
        let reach = rows == 0l ? "at no row count" : "from {rows} rows"
        to_log(LOG_INFO, "dasLLAMA cuda tier: DASLLAMA_CUDA_MOE_FP4_ROWS={rows} - the N-row step feeds the FP4 expert chain {reach} on {fp4_layers} routed layers (unset it, or set it to -1, for the driver's rule over the experts the rows touch)\n")
    }
}

//! DASLLAMA_CUDA_MOE_GU in `env` said at the CUDA driver's load on a model with `gu_layers` routed layers whose stacks take the fused gate-up stamp
def public cuda_moe_gu_say(env : VulkanEnv; gu_layers : int64) {
    return if (gu_layers <= 0l)
    if (env.cuda_moe_gu == CUDA_MOE_GU_SPLIT) {
        to_log(LOG_INFO, "dasLLAMA cuda tier: DASLLAMA_CUDA_MOE_GU=0 - the one-row routed step runs the gate GEMV, the up GEMV and the act as three dispatches on {gu_layers} routed layers (unset it, or set it to 1, for the fused gate-up stamp)\n")
    }
}

let CUDA_MOE_GU_SPLIT = 0l    //! DASLLAMA_CUDA_MOE_GU: the gate GEMV, the up GEMV and the act as three dispatches
let CUDA_MOE_GU_FUSED = 1l    //! ... the one-row step on the fused gate-up stamp

//! a home's decode tile knob at 0 said at the block drafter's attach, where it leaves a drafter with dense layers at a head
//! of 128 (`dense_h128`) on the scalar tiles: `knob` the env spelling, `value` its value
def public dflash_tile_knob_say(home, knob : string; value : int64; dense_h128 : bool) {
    if (dense_h128 && value == 0l) {
        to_log(LOG_INFO, "dasLLAMA {home} dflash: {knob}=0 - the block drafter's dense layers attend on the scalar tiles (unset it for the flash tile's decode form)\n")
    }
}

//! The segmented resident prefill: every segment's embedded rows (or ids, where the driver gathers) and rope rows back to
//! back in segment order, each segment's logits at its slot of `logits` (`vocab` floats a slot)
typedef RdecPrefillSegsFn = function<(x_batch : array<float>; tokens : array<int64>; use_ids : bool; emb_scale : float; cos_batch : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) : void>

[unused_argument(x_batch, tokens, use_ids, emb_scale, cos_batch, segs, logits, experts)]
def private rdec_unset_prefill_segs(x_batch : array<float>; tokens : array<int64>; use_ids : bool; emb_scale : float; cos_batch : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    panic("dasLLAMA: segmented resident prefill hit without an installed GPU driver - require dasllama/dasllama_math_vulkan or dasllama/dasllama_math_cuda (the Vulkan and CUDA tiers install it)")
}

var g_rdec_prefill_segs = @@rdec_unset_prefill_segs
var g_rdec_prefill_segs_installed = false

//! The segmented resident prefill on the hyper-connection chain: every segment's embedded rows, rope rows and n-gram side rows
//! back to back in segment order, each segment's logits at its slot of `logits`
typedef RdecPrefillHcSegsFn = function<(x_batch : array<float>; cos_batch : array<float>; side : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) : void>

[unused_argument(x_batch, cos_batch, side, segs, logits, experts)]
def private rdec_unset_prefill_hc_segs(x_batch : array<float>; cos_batch : array<float>; side : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    panic("dasLLAMA: segmented hyper-connection prefill hit on a home that installs none (the CUDA tier installs it)")
}

var g_rdec_prefill_hc_segs = @@rdec_unset_prefill_hc_segs
var g_rdec_prefill_hc_segs_installed = false

//! Install the driver's segmented prefill on the hyper-connection chain (a home whose HC window takes several sessions' chunks)
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public install_rdec_prefill_hc_segs(prefill_hc_segs : RdecPrefillHcSegsFn) {
    g_rdec_prefill_hc_segs = prefill_hc_segs
    g_rdec_prefill_hc_segs_installed = true
}

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public rdec_prefill_hc_segs_installed() : bool => g_rdec_prefill_hc_segs_installed
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public rdec_prefill_hc_segs(x_batch : array<float>; cos_batch : array<float>; side : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    invoke(g_rdec_prefill_hc_segs, x_batch, cos_batch, side, segs, logits, experts)
}

//! Install the driver's segmented prefill (a GPU backend whose window chain takes several sessions' chunks)
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public install_rdec_prefill_segs(prefill_segs : RdecPrefillSegsFn) {
    g_rdec_prefill_segs = prefill_segs
    g_rdec_prefill_segs_installed = true
}

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public rdec_prefill_segs_installed() : bool => g_rdec_prefill_segs_installed
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public rdec_prefill_segs(x_batch : array<float>; tokens : array<int64>; use_ids : bool; emb_scale : float; cos_batch : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    invoke(g_rdec_prefill_segs, x_batch, tokens, use_ids, emb_scale, cos_batch, segs, logits, experts)
}

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public rdec_set_emb(emb_block : int64; fmt : int; escale : float) : bool => invoke(g_rdec_set_emb, emb_block, fmt, escale)

//! the speculative carry's landing on a driver prepared with `carry`: row `row` of the post-final-norm rows the last token
//! step landed (the prefill's last row at row 0), `dim` floats into `dst`
typedef RdecLandCarryFn = function<(row : int64; var dst : array<float>) : void>
[unused_argument(row, dst)]
def private rdec_unset_land_carry(row : int64; var dst : array<float>) {
    panic("dasLLAMA: resident carry landing hit without an installed GPU driver")
}
var g_rdec_land_carry = @@rdec_unset_land_carry
var g_rdec_carry_installed = false

//! the block drafter's capture rows: `arm` names the trunk layers whose output rows the commands copy out (empty = off; false =
//! the driver cannot capture one of them), `rows` lands rows `row0 .. row0 + n - 1` of the last token or verify command
//! (`window` false) or prefill call (`window` true, the segments back to back) into `img`, [row][slot][dim]
typedef RdecBlockCapsArmFn = function<(layers : array<int64>) : bool>
typedef RdecBlockCapsRowsFn = function<(window : bool; row0, n : int64; var img : array<float>) : void>
[unused_argument(layers)]
def private rdec_unset_block_caps_arm(layers : array<int64>) : bool => false
[unused_argument(window, row0, n, img)]
def private rdec_unset_block_caps_rows(window : bool; row0, n : int64; var img : array<float>) {
    panic("dasLLAMA: resident block-drafter capture rows hit without an installed GPU driver")
}
var g_rdec_block_caps_arm = @@rdec_unset_block_caps_arm
var g_rdec_block_caps_rows = @@rdec_unset_block_caps_rows
var g_rdec_block_caps_installed = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-block-caps")]
def public install_rdec_block_caps(arm : RdecBlockCapsArmFn; rows : RdecBlockCapsRowsFn) {
    g_rdec_block_caps_arm = arm
    g_rdec_block_caps_rows = rows
    g_rdec_block_caps_installed = true
}

def public rdec_block_caps_installed() : bool => g_rdec_block_caps_installed

//! a driver's capture arm declined: its home, the layers asked and why, said at the arm
[cold_path]
def public rdec_caps_decline_say(home : string; nlayers : int64; why : string) {
    to_log(LOG_WARNING, "dasLLAMA {home} tier: the block drafter's {nlayers} capture layer(s) are not armed - {why}\n")
}

//! trunk layer `l` is one a driver's capture `slots` hold
def public rdec_caps_layer(slots : array<int64>; l : int64) : bool => !empty(slots) && slots[l] >= 0l

//! a driver's capture slots for `layers` of a trunk of `n_layers`: `slots[l]` the layer's slot (its place in `layers`), -1 where
//! the layer is not captured; false where a layer is off the trunk
def public rdec_caps_slots(layers : array<int64>; n_layers : int64; var slots : array<int64>) : bool {
    for (l in layers) {
        return false if (l < 0l || l >= n_layers)
    }
    slots |> reserve(n_layers)
    slots |> resize(n_layers)
    fill(slots, -1l)
    for (l, i in layers, count()) {
        slots[l] = int64(i)
    }
    return true
}

//! a driver's captured rows at `host`, [slot][stride][dim], rows `row0 .. row0 + n - 1` of them into `img` as [row][slot][dim]
def public rdec_caps_unpack(host : void?; stride, slots, dim, row0, n : int64; var img : array<float>) {
    unsafe {
        var w = reinterpret<float?>(host)
        for (row in range64(n)) {
            for (slot in range64(slots)) {
                memcpy(addr<void?>(img[(row * slots + slot) * dim]), addr<void?>(w[(slot * stride + row0 + row) * dim]), dim * 4l)
            }
        }
    }
}
def public rdec_block_caps_arm(layers : array<int64>) : bool => invoke(g_rdec_block_caps_arm, layers)
def public rdec_block_caps_rows(window : bool; row0, n : int64; var img : array<float>) {
    invoke(g_rdec_block_caps_rows, window, row0, n, img)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-transfer-queue")]
def public install_rdec_carry(land : RdecLandCarryFn) {
    g_rdec_land_carry = land
    g_rdec_carry_installed = true
}

def public rdec_carry_installed() : bool => g_rdec_carry_installed
def public rdec_land_carry(row : int64; var dst : array<float>) { invoke(g_rdec_land_carry, row, dst) }

//! the NextN draft head's arm, after the classifier: its eh_proj plane `beh` in format `feh`, its attention quad and FFN triple
//! at layer index n_layers; false = a class rail declined and the head stays off the device
typedef RdecSetHeadFn = function<(beh : int64; feh : int; bq : int64; bk : int64; bv : int64; bo : int64; b1 : int64; b3 : int64; b2 : int64; fq : int; fk : int; fv : int; fo : int; f1 : int; f3 : int; f2 : int; g : RdecLayerGeom) : bool>
//! one NextN draft at head row `row` of the selected region, whose head rows below `row` the device holds: the token -
//! its id `token`, gathered on the device, or at -1 `x`, its unscaled row - and the carry `h` run the head; `rdec_land_carry`'s row 0 takes its hidden,
//! `logits` its logits unless `pick_only`, row `row`'s K/V stays on the device (`rdec_kv_read` at layer n_layers on a pass). The argmax id, -1 with no head
typedef RdecDraftFn = function<(x : array<float>; token : int64; h : array<float>; cossin : array<float>; row : int64; pick_only : bool; var logits : array<float>; experts : RdecHostExpertsFn) : int64>
[unused_argument(beh, feh, bq, bk, bv, bo, b1, b3, b2, fq, fk, fv, fo, f1, f3, f2, g)]
def private rdec_unset_set_head(beh : int64; feh : int; bq, bk, bv, bo, b1, b3, b2 : int64; fq, fk, fv, fo, f1, f3, f2 : int; g : RdecLayerGeom) : bool => false
[unused_argument(x, token, h, cossin, row, pick_only, logits, experts)]
def private rdec_unset_draft(x : array<float>; token : int64; h : array<float>; cossin : array<float>; row : int64; pick_only : bool; var logits : array<float>; experts : RdecHostExpertsFn) : int64 => -1l
var g_rdec_set_head = @@rdec_unset_set_head
var g_rdec_draft = @@rdec_unset_draft
var g_rdec_draft_installed = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]
def public install_rdec_draft(set_head : RdecSetHeadFn; draft : RdecDraftFn) {
    g_rdec_set_head = set_head
    g_rdec_draft = draft
    g_rdec_draft_installed = true
}

//! the draft seat back to its unset form, the CPU draft's control: every NextN draft declines to `forward_mtp`'s CPU form until
//! `reinstall_rdec_draft` takes the answer - the seat installed before - back; a head already in the arena stays there
def public unset_rdec_draft() : RdecDraftFn {
    let seat = g_rdec_draft
    g_rdec_draft = @@rdec_unset_draft
    g_rdec_draft_installed = false
    to_log(LOG_INFO, "dasLLAMA: the resident NextN draft seat is unset (unset_rdec_draft) - a load fails naming the head off the device until reinstall_rdec_draft\n")
    return seat
}

def public reinstall_rdec_draft(draft : RdecDraftFn) {
    g_rdec_draft = draft
    g_rdec_draft_installed = true
}

def public rdec_draft_installed() : bool => g_rdec_draft_installed
def public rdec_set_head(beh : int64; feh : int; bq, bk, bv, bo, b1, b3, b2 : int64; fq, fk, fv, fo, f1, f3, f2 : int; g : RdecLayerGeom) : bool
    => invoke(g_rdec_set_head, beh, feh, bq, bk, bv, bo, b1, b3, b2, fq, fk, fv, fo, f1, f3, f2, g)
//! `experts` sums a routed head's experts on the host between the draft's segments (the hyper-connection chain); a dense head never calls it
def public rdec_draft(x : array<float>; token : int64; h : array<float>; cossin : array<float>; row : int64; pick_only : bool; var logits : array<float>; experts : RdecHostExpertsFn) : int64
    => invoke(g_rdec_draft, x, token, h, cossin, row, pick_only, logits, experts)

//! the same-slab verify of `n` rows at `pos` in the selected region: `x` / `cossin` the rows and rope rows, `hemb` / `hcos` the head's unscaled embeds and rope
//! rows a position below (`ids`, where the driver gathers the rows: `x` / `hemb` unread), `h0` the pre-draft carry; picks and hidden land in `picks` / `hid`,
//! logits in `logits` unless `pick_only` (a guard step lands them); the head's K/V rows `pos - 1` .. stay on the device. False where it steps no `n` rows
typedef RdecVerifyFn = function<(x : array<float>; cossin : array<float>; hemb : array<float>; hcos : array<float>; h0 : array<float>; side : array<float>; ids : array<int64>; pos : int64; n : int64; pick_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>; experts : RdecHostExpertsRowsFn) : bool>
[unused_argument(x, cossin, hemb, hcos, h0, side, ids, pos, n, pick_only, logits, picks, hid, experts)]
def private rdec_unset_verify(x, cossin, hemb, hcos, h0, side : array<float>; ids : array<int64>; pos, n : int64; pick_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>; experts : RdecHostExpertsRowsFn) : bool => false
def private rdec_no_verify_rows : int64 => 0l
def public rdec_no_verify_landed_logits : bool => false   //! public: a default argument resolves at the caller's site
var g_rdec_verify = @@rdec_unset_verify
var g_rdec_verify_rows = @@rdec_no_verify_rows
var g_rdec_verify_landed_logits = @@rdec_no_verify_landed_logits
var g_rdec_verify_installed = false

//! Install the same-slab verify beside the draft seat: `rows` answers how many rows of one stream it steps at once (0 = none);
//! `landed_logits` whether the last served verify landed the rows' logits - under a pick ask a guard step lands them anyway
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def public install_rdec_verify(verify : RdecVerifyFn; rows : function<() : int64>; landed_logits : function<() : bool> = @@rdec_no_verify_landed_logits) {
    g_rdec_verify = verify
    g_rdec_verify_rows = rows
    g_rdec_verify_landed_logits = landed_logits
    g_rdec_verify_installed = true
}

def public rdec_verify_installed() : bool => g_rdec_verify_installed

var g_rdec_verify_why = @@rdec_no_verify_why

def private rdec_no_verify_why() : string => "the {moe_gpu_backend_name()} home installed no same-slab verify"

//! Install the home's answer to why its verify steps fewer than 2 rows of a round ("" where it steps them)
def public install_rdec_verify_why(why : function<() : string>) {
    g_rdec_verify_why = why
}

//! why the armed home's verify steps fewer than 2 rows of a round: what a refused drafter attach or speculative round names
def public rdec_verify_why() : string => invoke(g_rdec_verify_why)

typedef RdecVerifyGroupsFn = function<(x : array<float>; cossin : array<float>; hemb : array<float>; hcos : array<float>; h0 : array<float>; side : array<float>; regions : array<int64>; poss : array<int64>; rows : array<int64>; pick_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>) : bool>

[unused_argument(x, cossin, hemb, hcos, h0, side, regions, poss, rows, pick_only, logits, picks, hid)]
def public rdec_no_verify_groups(x, cossin, hemb, hcos, h0, side : array<float>; regions, poss, rows : array<int64>; pick_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>) : bool => false

var g_rdec_verify_groups = @@rdec_no_verify_groups

//! Install the streams' joint verify beside the same-slab one (`rdec_no_verify_groups` takes the seat back)
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-groups")]
def public install_rdec_verify_groups(verify : RdecVerifyGroupsFn) {
    g_rdec_verify_groups = verify
}

def public rdec_verify_groups(x, cossin, hemb, hcos, h0, side : array<float>; regions, poss, rows : array<int64>; pick_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>) : bool
    => invoke(g_rdec_verify_groups, x, cossin, hemb, hcos, h0, side, regions, poss, rows, pick_only, logits, picks, hid)

def public rdec_no_tick_streams : int64 => 0l

var g_rdec_tick_streams = @@rdec_no_tick_streams

//! Install the tier's count of the streams a tick's rounds carry, asked at the tick (`rdec_no_tick_streams`, 0 = no word, takes it back)
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#mtp-tick-streams")]
def public install_rdec_tick_streams(streams : function<() : int64>) {
    g_rdec_tick_streams = streams
}

[hot_path]   //! per tick of several streams
def public rdec_tick_streams() : int64 => invoke(g_rdec_tick_streams)

var private g_rdec_hc_whole = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def public install_rdec_hc_whole(on : bool) {
    g_rdec_hc_whole = on
}

def public rdec_hc_whole() : bool => g_rdec_hc_whole

var private g_rdec_hc_emb_gather = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-rows-each")]
def public install_rdec_hc_emb_gather(on : bool) {
    g_rdec_hc_emb_gather = on
}

def public rdec_hc_emb_gather_installed() : bool => g_rdec_hc_emb_gather

var private g_rdec_qsa_block_codecs = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
def public install_rdec_qsa_block_codecs(on : bool) {
    g_rdec_qsa_block_codecs = on
}

def public rdec_qsa_block_codecs() : bool => g_rdec_qsa_block_codecs && rdec_qsa_seat_asked()

//! what `install_rdec_qsa_block_codecs` last took, whatever the setting asks
def public rdec_qsa_block_codecs_installed() : bool => g_rdec_qsa_block_codecs

var private g_rdec_kv_shadow = false

//! the home's window attention reads a block codec's rows off an f16 copy of one layer's, which the plan charges
[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs")]
def public install_rdec_kv_shadow(on : bool) {
    g_rdec_kv_shadow = on
}

def public rdec_kv_shadow() : bool => g_rdec_kv_shadow

var private g_rdec_nvfp4_kv = false

[arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-serving")]
def public install_rdec_nvfp4_kv(on : bool) {
    g_rdec_nvfp4_kv = on
}

def public rdec_nvfp4_kv() : bool => g_rdec_nvfp4_kv

var private g_rdec_dn_state_f16 = false

//! Declare that the home's recurrent kernels read and write a state kept as half floats (`recurrent_state_asked`)
[arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#dn-discrete-kernels")]
def public install_rdec_dn_state_f16(on : bool) {
    g_rdec_dn_state_f16 = on
}

def public rdec_dn_state_f16_served() : bool => g_rdec_dn_state_f16

//! a recurrent state element's bytes on the device - the slots' and a checkpoint row's state part's - kept as halves (`RdecDnGeom.state_f16`) or as floats
def public rdec_dn_state_elem_bytes(state_f16 : bool) : int64 => state_f16 ? 2l : 4l

var private g_rdec_nv4_fp4_query = false

//! The model about to arm was trained under the nvfp4 cache (`Config.kv_trained_nvfp4`); the driver reads it where it prepares.
[arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels")]
def public set_rdec_nv4_fp4_query(on : bool) {
    g_rdec_nv4_fp4_query = on
}

def public rdec_nv4_fp4_query() : bool => g_rdec_nv4_fp4_query

//! the same-slab verify's plain form: the driver steps the rows with no head row - a block drafter's round, whose drafts are not
//! the head's - when the verify is handed no head rope rows (`RdecVerifyFn`'s `hcos` empty)
var g_rdec_verify_plain = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-block-caps")]
def public install_rdec_verify_plain() {
    g_rdec_verify_plain = true
}

def public rdec_verify_plain() : bool => g_rdec_verify_plain

//! the late logits landing: rows `row0 .. row0 + nrows` of the last command's logits, still on the device, into `dst` - what a
//! verify that landed its rows' picks alone hands the round once the accepted count names the one row whose logits it needs
typedef RdecLogitsRowsFn = function<(row0, nrows : int64; var dst : array<float>) : void>
var g_rdec_logits_rows : RdecLogitsRowsFn
var g_rdec_logits_rows_installed = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-block-caps")]
def public install_rdec_logits_rows(f : RdecLogitsRowsFn) {
    g_rdec_logits_rows = f
    g_rdec_logits_rows_installed = true
}

def public rdec_logits_rows_installed() : bool => g_rdec_logits_rows_installed

//! the drafts of a block drafter's pass that was left on the device as the verify's rows, landed into `drafts[1 ..]` once the
//! verify's wait returned: the drafter's device arm installs it, the verify seat calls it ahead of its own walk over the picks;
//! false = no pass of `nd` drafts is held
typedef RdecHeldDraftsFn = function<(var drafts : array<int64>; nd : int64) : bool>
var g_rdec_held_drafts : RdecHeldDraftsFn
var g_rdec_held_drafts_installed = false

def public install_rdec_held_drafts(f : RdecHeldDraftsFn) {
    g_rdec_held_drafts = f
    g_rdec_held_drafts_installed = true
}

def public rdec_held_drafts(var drafts : array<int64>; nd : int64) : bool
    => g_rdec_held_drafts_installed && invoke(g_rdec_held_drafts, drafts, nd)

def public rdec_logits_rows(row0, nrows : int64; var dst : array<float>) {
    invoke(g_rdec_logits_rows, row0, nrows, dst)
}

//! The selection landing a device driver leaves a sampled stream's step in place of the rows' logits: each row's survivors (the ids
//! at or above the row's SEL_K-th largest logit, ties kept), its max and softmax denominator at the stream's temperature, and the
//! logits of the recent-window ids the ask listed - pointers into the driver's mapped landing, good until the driver's next command
struct SelLanding {
    rows : int64             //! 0 = nothing landed
    cap : int64              //! survivor slots a row
    recent_cap : int64       //! recent-window slots a row
    hdr : uint const?        //! SEL_HDR words a row: the survivors' count, the overflow flag, the max's bits, the denominator's bits
    ids : uint const?
    vals : float const?
    rec : float const?
}

let SEL_LANE_LOWEST = -3.4e38   //! the lowest finite lane value: what a NaN or -inf logit reads as on the device and on the CPU alike


let SEL_K = 1024l                 //! the survivors a row lands - the candidate-list sampler's cap (the Vulkan kernel's CLS_SELECT_K)
let SEL_RECENT = 128l             //! the recent-window ids an ask lists a row (CLS_SELECT_RECENT)
let SEL_CAP = 2048l               //! the landing's slots a row - the compaction's cap, the overflow flagged past it (the template's CAP)
let SEL_WORDS = SEL_RECENT + 4l   //! one row's ask words (CLS_SEL_WORDS): the `SEL_ASK_*` words, then the recent ids
let SEL_HDR = 4l                  //! one row's landed header words (CLS_SEL_HDR): the `SEL_HDR_*` words
let SEL_ASK_TEMP = 0l             //! the ask row's temperature, as float bits
let SEL_ASK_COUNT = 1l            //! the recent ids the ask row lists
let SEL_ASK_IDS = 4l              //! the first recent id (two pad words before it)
let SEL_HDR_COUNT = 0l            //! the survivors the row landed
let SEL_HDR_OVERFLOW = 1l         //! 1 where the row's ties overflowed its slots
let SEL_HDR_MAX = 2l              //! the row's max, as float bits
let SEL_HDR_DEN = 3l              //! the row's softmax denominator at its temperature, as float bits
let SEL_PLANE_HDR = 0l            //! a landing's planes: the header words
let SEL_PLANE_IDS = 1l            //! the survivors' ids
let SEL_PLANE_VALS = 2l           //! their logits
let SEL_PLANE_REC = 3l            //! the recent-window ids' logits
let SEL_PLANES = 4l

//! bytes of a landing's plane `k` (`SEL_PLANE_*`) over `nb` rows
def cls_sel_plane_bytes(k, nb : int64) : int64 {
    if (k == SEL_PLANE_HDR) return SEL_HDR * 4l * nb
    if (k == SEL_PLANE_REC) return SEL_RECENT * 4l * nb
    return SEL_CAP * 4l * nb
}

//! where plane `k` starts when the planes of `nb` rows are packed one after another; `SEL_PLANES` = their whole size
def cls_sel_plane_off(k, nb : int64) : int64 {
    var off = 0l
    for (j in range64(k)) {
        off += cls_sel_plane_bytes(j, nb)
    }
    return off
}

//! the landing of `rows` rows in the packed planes of `nb` rows at `base`
def sel_landing_at(base : void?; nb, rows : int64) : SelLanding {
    var l = SelLanding(rows = rows, cap = SEL_CAP, recent_cap = SEL_RECENT)
    unsafe {
        let at = reinterpret<uint8 const?>(base)
        l.hdr = reinterpret<uint const?>(at + cls_sel_plane_off(SEL_PLANE_HDR, nb))
        l.ids = reinterpret<uint const?>(at + cls_sel_plane_off(SEL_PLANE_IDS, nb))
        l.vals = reinterpret<float const?>(at + cls_sel_plane_off(SEL_PLANE_VALS, nb))
        l.rec = reinterpret<float const?>(at + cls_sel_plane_off(SEL_PLANE_REC, nb))
    }
    return l
}

//! the selection ask for the driver's next command of `nrows` rows, `words` SEL_WORDS a row; false where the device has no selection
typedef RdecSelAskFn = function<(nrows : int64; words : array<uint>) : bool>
//! the last command's selection landing (rows = 0 where none was asked)
typedef RdecSelLandingFn = function<() : SelLanding>
//! the late landing of the last command's rows `row0 .. row0 + nrows` into `dst`, for a sampler the selection cannot serve
typedef RdecSelLandRowsFn = function<(row0 : int64; nrows : int64; var dst : array<float>) : void>
[unused_argument(nrows, words)]
def private rdec_unset_sel_ask(nrows : int64; words : array<uint>) : bool => false
def private rdec_unset_sel_landing : SelLanding => SelLanding()
[unused_argument(row0, nrows, dst)]
def private rdec_unset_sel_land_rows(row0, nrows : int64; var dst : array<float>) {
    panic("dasLLAMA: a late landing of the selection's rows with no driver installed - a selection lands only from a driver that asked for one (the program must require dasllama/dasllama_math_vulkan, which installs the Vulkan driver's seats); engine bug")
}
var g_rdec_sel_ask = @@rdec_unset_sel_ask
var g_rdec_sel_landing = @@rdec_unset_sel_landing
var g_rdec_sel_land_rows = @@rdec_unset_sel_land_rows

//! Install the selection landing beside the token, draft and verify seats
def public install_rdec_select(ask : RdecSelAskFn; landing : RdecSelLandingFn; land_rows : RdecSelLandRowsFn) {
    g_rdec_sel_ask = ask
    g_rdec_sel_landing = landing
    g_rdec_sel_land_rows = land_rows
}

//! the three selection seats as installed: a fixture that installs its own puts these back through [[restore_rdec_select]]
struct RdecSelectPin {
    ask : RdecSelAskFn
    landing : RdecSelLandingFn
    land_rows : RdecSelLandRowsFn
}

def public rdec_select_pin() : RdecSelectPin => RdecSelectPin(ask = g_rdec_sel_ask, landing = g_rdec_sel_landing, land_rows = g_rdec_sel_land_rows)

def public restore_rdec_select(pin : RdecSelectPin) {
    install_rdec_select(pin.ask, pin.landing, pin.land_rows)
}

def public rdec_sel_ask(nrows : int64; words : array<uint>) : bool => invoke(g_rdec_sel_ask, nrows, words)
def public rdec_sel_landing() : SelLanding => invoke(g_rdec_sel_landing)
def public rdec_sel_land_rows(row0, nrows : int64; var dst : array<float>) {
    invoke(g_rdec_sel_land_rows, row0, nrows, dst)
}
def public rdec_verify_rows() : int64 => invoke(g_rdec_verify_rows)
def public rdec_verify_landed_logits() : bool => invoke(g_rdec_verify_landed_logits)
//! `side` the rows' n-gram side rows and `experts` the host's routed sums of the rows between a hyper-connection chain's segments; empty and unreached elsewhere
def public rdec_verify(x, cossin, hemb, hcos, h0, side : array<float>; ids : array<int64>; pos, n : int64; pick_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>; experts : RdecHostExpertsRowsFn) : bool
    => invoke(g_rdec_verify, x, cossin, hemb, hcos, h0, side, ids, pos, n, pick_only, logits, picks, hid, experts)

//! the same-slab verify's reject in the selected region: every recurrent slot and ring pair back to the copy the verify command
//! took after its row `a` - the last row the round committed - so the round takes no host snapshot and replays no step; false
//! where the driver holds no such copy (a region the last verify did not step, a row past its copies)
typedef RdecRollbackFn = function<(a : int64) : bool>
[unused_argument(a)]
def private rdec_unset_rollback(a : int64) : bool => false
var g_rdec_rollback = @@rdec_unset_rollback
var g_rdec_rollback_installed = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback")]
def public install_rdec_rollback(rollback : RdecRollbackFn) {
    g_rdec_rollback = rollback
    g_rdec_rollback_installed = true
}

def public rdec_rollback_installed() : bool => g_rdec_rollback_installed
def public rdec_rollback(a : int64) : bool => invoke(g_rdec_rollback, a)

//! the short window's peel on a recurrent model: `nrows` consecutive rows of the selected region from `pos` through the in-order rows
//! command, the last row's logits into `logits`
typedef RdecTokenSeqFn = function<(x : array<float>; cossin : array<float>; pos, nrows : int64; var logits : array<float>) : void>
[unused_argument(x, cossin, pos, nrows, logits)]
def private rdec_unset_token_seq(x : array<float>; cossin : array<float>; pos, nrows : int64; var logits : array<float>) {
    panic("dasLLAMA: the resident in-order rows command hit without an installed seat")
}
var g_rdec_token_seq = @@rdec_unset_token_seq
var g_rdec_token_seq_installed = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-peel")]
def public install_rdec_token_seq(token_seq : RdecTokenSeqFn) {
    g_rdec_token_seq = token_seq
    g_rdec_token_seq_installed = true
}

def public rdec_token_seq_installed() : bool => g_rdec_token_seq_installed
def public rdec_token_seq(x : array<float>; cossin : array<float>; pos, nrows : int64; var logits : array<float>) { invoke(g_rdec_token_seq, x, cossin, pos, nrows, logits) }

//! The one-row command's greedy chain: `wanted` answers whether the armed model's next one-row step may chain, `ask` asks the
//! step about to run to chain the next one, the next position's rope row beside it
typedef RdecChainWantedFn = function<() : bool>
typedef RdecChainAskFn = function<(cos_next : array<float>) : void>
def private rdec_unset_chain_wanted() : bool => false
[unused_argument(cos_next)]
def private rdec_unset_chain_ask(cos_next : array<float>) {
    panic("dasLLAMA: the resident greedy chain asked without an installed seat")
}
var g_rdec_chain_wanted = @@rdec_unset_chain_wanted
var g_rdec_chain_ask = @@rdec_unset_chain_ask

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def public install_rdec_chain(wanted : RdecChainWantedFn; ask : RdecChainAskFn) {
    g_rdec_chain_wanted = wanted
    g_rdec_chain_ask = ask
}

def public rdec_chain_wanted() : bool => invoke(g_rdec_chain_wanted)
def public rdec_chain_ask(cos_next : array<float>) { invoke(g_rdec_chain_ask, cos_next) }

var private g_rdec_chain_charged = false   //! the chain is asked: the plan charges its snapshot

//! the backend's word that the chain is asked, read by the next plan
def public set_rdec_chain_charged(on : bool) {
    g_rdec_chain_charged = on
}

def public rdec_chain_charged() : bool => g_rdec_chain_charged

//! A region's recurrent checkpoints: `save` copies every recurrent layer's state slot and ring pair of the selected region into its
//! checkpoint row `slot` (one of `RDEC_DN_SNAPS`), `load` copies row `slot` back into the slots and the region's ring parity with it;
//! false where the driver holds no such row
let public RDEC_DN_SNAPS = 4   //! the most checkpoint rows a mirror region keeps (an LRU), each a whole recurrent state
var private g_rdec_dn_snaps = RDEC_DN_SNAPS   //! the rows a region keeps under the standing plan

//! the checkpoint rows a region keeps: the plan's pick before a driver arms, the rows' stride in every driver's plane after
def public rdec_dn_snaps() : int => g_rdec_dn_snaps

def public set_rdec_dn_snaps(rows : int) {
    g_rdec_dn_snaps = clamp(rows, 1, RDEC_DN_SNAPS)
}

//! the checkpoint rows `rows` a recurrent region of `home` keeps said once picked: the knob's count `asked` where one is
//! named, with the bounds it is held to, else the rows `room` (what decides the fit) gave up; `most` says what holds them
def public dn_snaps_say(home, room, most : string; asked : int64; rows : int) {
    if (asked > 0l) {
        to_log(LOG_INFO, "dasLLAMA: {home} keeps {rows} recurrent checkpoint rows as asked (DASLLAMA_GPU_DN_SNAPS={asked}, held to 1 .. {RDEC_DN_SNAPS}, whether {room} fits them or not; unset it, or set it to 0, for the most {room} holds)\n")
    } elif (rows < RDEC_DN_SNAPS) {
        to_log(LOG_INFO, "dasLLAMA: {home} keeps {rows} of {RDEC_DN_SNAPS} recurrent checkpoint rows, the most {most} (DASLLAMA_GPU_DN_SNAPS names a count)\n")
    }
}

//! The rows a region keeps out of the knob's count `asked` (0 = unasked) and `fits`, the plan's answer at a count: a named
//! count, held to 1 .. `RDEC_DN_SNAPS`, stands whether the plan fits it or not; unasked, the most of `RDEC_DN_SNAPS` down to
//! one that fits, and one where none does
def public rdec_dn_snaps_pick(asked : int; fits : block<(rows : int) : bool>) : tuple<rows : int; fits : bool> {
    var rows = asked > 0 ? clamp(asked, 1, RDEC_DN_SNAPS) : RDEC_DN_SNAPS
    while (!invoke(fits, rows)) {
        return (rows = rows, fits = false) if (asked > 0 || rows == 1)
        rows--
    }
    return (rows = rows, fits = true)
}
typedef RdecDnSnapFn = function<(slot : int64) : bool>
[unused_argument(slot)]
def private rdec_unset_dn_snap(slot : int64) : bool => false
var g_rdec_dn_snap_save = @@rdec_unset_dn_snap
var g_rdec_dn_snap_load = @@rdec_unset_dn_snap
var g_rdec_dn_snaps_installed = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def public install_rdec_dn_snaps(save, load : RdecDnSnapFn) {
    g_rdec_dn_snap_save = save
    g_rdec_dn_snap_load = load
    g_rdec_dn_snaps_installed = true
}

def public rdec_dn_snaps_installed() : bool => g_rdec_dn_snaps_installed

//! Where a recurrent layer's state and ring land on the host
struct public RdecDnDst {
    l : int64
    stp : float?
    histp : float?
}

//! A copy of every listed recurrent layer's state and ring in the selected region - its live slots (`slot` -1), its slots as a parked
//! claim left them (-2), or its checkpoint row `slot` - in one submit, the region left as it stands; false where they hold none
typedef RdecDnPeekFn = function<(slot : int64; dsts : array<RdecDnDst>) : bool>
[unused_argument(slot, dsts)]
def private rdec_unset_dn_peek(slot : int64; dsts : array<RdecDnDst>) : bool => false
var g_rdec_dn_peek = @@rdec_unset_dn_peek

def public install_rdec_dn_peek(peek : RdecDnPeekFn) {
    g_rdec_dn_peek = peek
}

def public rdec_dn_peek(slot : int64; dsts : array<RdecDnDst>) : bool => invoke(g_rdec_dn_peek, slot, dsts)

//! checkpoint row `slot`'s n-gram conv ring (the live region's where `slot` < 0) into `host`: the ring a continuation adopted there reads first
typedef RdecDnSnapRingFn = function<(slot : int64; var host : float?) : bool>

[unused_argument(slot, host)]
def private rdec_unset_dn_snap_ring(slot : int64; var host : float?) : bool => false
var g_rdec_dn_snap_ring = @@rdec_unset_dn_snap_ring

def public install_rdec_dn_snap_ring(ring : RdecDnSnapRingFn) {
    g_rdec_dn_snap_ring = ring
}

def public rdec_dn_snap_ring(slot : int64; var host : float?) : bool => invoke(g_rdec_dn_snap_ring, slot, host)

//! One run of a layer's rows between a host cache and the selected region: row `row0` of the run sits `row0` rows past `kp` / `vp`
struct public RdecKvSpan {
    l : int64
    row0 : int64
    nrows : int64
    kp : uint8?
    vp : uint8?
}

//! Every span moved up (`up`) or down in as few submits as the driver's staging allows; false where no driver serves the batch
typedef RdecKvXferFn = function<(var spans : array<RdecKvSpan>; up : bool) : bool>
[unused_argument(spans, up)]
def private rdec_unset_kv_xfer(var spans : array<RdecKvSpan>; up : bool) : bool => false
var g_rdec_kv_xfer = @@rdec_unset_kv_xfer

def public install_rdec_kv_xfer(xfer : RdecKvXferFn) {
    g_rdec_kv_xfer = xfer
}

def public rdec_kv_xfer(var spans : array<RdecKvSpan>; up : bool) : bool => invoke(g_rdec_kv_xfer, spans, up)
def public rdec_dn_snap_save(slot : int64) : bool => invoke(g_rdec_dn_snap_save, slot)
def public rdec_dn_snap_load(slot : int64) : bool => invoke(g_rdec_dn_snap_load, slot)

//! the NextN head's prompt warm on the window chain: `ask` names whether the next chain warms the head's slab over the prompt rows
//! it serves, `rows` answers how many head rows the last chain wrote (0 = none); the head's rows move through the K/V row seats at layer `n_layers`
typedef RdecHeadWarmAskFn = function<(on : bool) : void>
typedef RdecHeadWarmRowsFn = function<() : int64>
[unused_argument(on)]
def private rdec_unset_head_warm_ask(on : bool) {}
def private rdec_unset_head_warm_rows : int64 => 0l
var g_rdec_head_warm_ask = @@rdec_unset_head_warm_ask
var g_rdec_head_warm_rows = @@rdec_unset_head_warm_rows
var g_rdec_head_warm_installed = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-head-prompt-warm")]
def public install_rdec_head_warm(ask : RdecHeadWarmAskFn; rows : RdecHeadWarmRowsFn) {
    g_rdec_head_warm_ask = ask
    g_rdec_head_warm_rows = rows
    g_rdec_head_warm_installed = true
}

def public rdec_head_warm_installed() : bool => g_rdec_head_warm_installed
def public rdec_head_warm_ask(on : bool) { invoke(g_rdec_head_warm_ask, on) }
def public rdec_head_warm_rows() : int64 => invoke(g_rdec_head_warm_rows)

//! the window chain's packed segments: `fits` answers whether the armed driver can seat several segments in one region, each from
//! its own first row (`RdecPfSeg.koff`) - no sliding layer's ring, no block-codec store
typedef RdecSegsPackedFn = function<() : bool>
def private rdec_unset_segs_packed : bool => false
var g_rdec_segs_packed = @@rdec_unset_segs_packed

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-scratch")]
def public install_rdec_segs_packed(fits : RdecSegsPackedFn) {
    g_rdec_segs_packed = fits
}

def public rdec_segs_packed() : bool => invoke(g_rdec_segs_packed)

//! the logits slots the armed driver's segmented window lands, 0 = a slot a region: a call of more segments that want
//! their logits is the one-session form's
typedef RdecSegSlotsFn = function<() : int64>
def private rdec_unset_seg_slots : int64 => 0l
var g_rdec_seg_slots = @@rdec_unset_seg_slots

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-segments")]
def public install_rdec_seg_slots(slots : RdecSegSlotsFn) {
    g_rdec_seg_slots = slots
}

def public rdec_seg_slots() : int64 => invoke(g_rdec_seg_slots)

//! the window chain's final residual rows: `ask` names whether the next chains land every row's final residual (an embedding
//! pools them), `rows` copies `nrows` of the last chain's rows from window row `src_row` into `dst` at element `dst_off`
typedef RdecHiddenAskFn = function<(on : bool) : void>
typedef RdecHiddenRowsFn = function<(var dst : array<float>; src_row, dst_off, nrows : int64) : void>
def private rdec_unset_hidden_ask(on : bool) {
    if (on) {
        panic("dasLLAMA: a window asked for its hidden rows with no hidden-rows seat installed - the program must require dasllama/dasllama_math_vulkan")
    }
}
[unused_argument(dst, src_row, dst_off, nrows)]
def private rdec_unset_hidden_rows(var dst : array<float>; src_row, dst_off, nrows : int64) {
    panic("dasLLAMA: a window's hidden rows were read with no hidden-rows seat installed - the program must require dasllama/dasllama_math_vulkan")
}
var g_rdec_hidden_ask = @@rdec_unset_hidden_ask
var g_rdec_hidden_rows = @@rdec_unset_hidden_rows
var g_rdec_hidden_installed = false

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-hidden-rows")]
def public install_rdec_hidden(ask : RdecHiddenAskFn; rows : RdecHiddenRowsFn) {
    g_rdec_hidden_ask = ask
    g_rdec_hidden_rows = rows
    g_rdec_hidden_installed = true
}

def public rdec_hidden_installed() : bool => g_rdec_hidden_installed
def public rdec_hidden_ask(on : bool) { invoke(g_rdec_hidden_ask, on) }
def public rdec_hidden_rows(var dst : array<float>; src_row, dst_off, nrows : int64) { invoke(g_rdec_hidden_rows, dst, src_row, dst_off, nrows) }

//! the per-layer-embedding seats (gemma-4 E-series): `set_ple` sizes the side-input rows at the model's ple width
//! (after prepare, before the layers); `set_ple_layer` wires one layer's gate [dim x ple] and proj [ple x dim] planes
//! `gate_f32` / `proj_f32`: every layer's gate / projection rows where the kind ships F32 (empty where it rides the arena)
typedef RdecSetPleFn = function<(ple : int64; gate_f32 : array<float>; proj_f32 : array<float>) : bool>
//! a block of -1 names the kind's f32 rows (`RdecSetPleFn`), else the plane in its format slot (`fgate` / `fproj`)
typedef RdecSetPleLayerFn = function<(l : int64; bgate : int64; bproj : int64; fgate : int; fproj : int) : void>
//! the pre-step's projection on device: the per-layer model projection [layers*ple x dim] as the image stores it - `w16` the
//! discrete home's f16 rows (`ple16blob`), uploaded as they sit - and `pnorm` its [ple] norm row; false = it did not seat
typedef RdecSetPleProjFn = function<(w16 : array<uint16>; pnorm : array<float>; all : int64) : bool>
//! the per-layer-embedding token table placed in the arena (`blk`, a plane [vocab x layers*ple] in format slot `fmt`, the table's
//! own tag): the window chain gathers its side rows on device off the token ids
typedef RdecSetPleTableFn = function<(blk : int64; fmt : int) : bool>
[unused_argument(ple, gate_f32, proj_f32)]
def private rdec_unset_set_ple(ple : int64; gate_f32 : array<float>; proj_f32 : array<float>) : bool => false
[unused_argument(l, bgate, bproj, fgate, fproj)]
def private rdec_unset_set_ple_layer(l, bgate, bproj : int64; fgate, fproj : int) {
    panic("dasLLAMA: resident per-layer-embedding layer planes hit without an installed GPU driver - require dasllama/dasllama_math_vulkan (the Vulkan tier installs it)")
}
[unused_argument(w16, pnorm, all)]
def private rdec_unset_set_ple_proj(w16 : array<uint16>; pnorm : array<float>; all : int64) : bool => false
[unused_argument(blk, fmt)]
def private rdec_unset_set_ple_table(blk : int64; fmt : int) : bool => false

var g_rdec_set_ple = @@rdec_unset_set_ple
var g_rdec_set_ple_layer = @@rdec_unset_set_ple_layer
var g_rdec_set_ple_proj = @@rdec_unset_set_ple_proj
var g_rdec_set_ple_table = @@rdec_unset_set_ple_table
var g_rdec_ple_installed = false
var g_rdec_ple_proj_on = false

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public install_rdec_ple(set_ple : RdecSetPleFn; set_ple_layer : RdecSetPleLayerFn; set_ple_proj : RdecSetPleProjFn; set_ple_table : RdecSetPleTableFn) {
    g_rdec_set_ple = set_ple
    g_rdec_set_ple_layer = set_ple_layer
    g_rdec_set_ple_proj = set_ple_proj
    g_rdec_set_ple_table = set_ple_table
    g_rdec_ple_installed = true
}

//! true once the driver holds the token table: the ids prefill then gathers the side rows itself
def public rdec_set_ple_table(blk : int64; fmt : int) : bool => invoke(g_rdec_set_ple_table, blk, fmt)

def public rdec_ple_installed() : bool => g_rdec_ple_installed
def public rdec_set_ple(ple : int64; gate_f32 : array<float>; proj_f32 : array<float>) : bool => invoke(g_rdec_set_ple, ple, gate_f32, proj_f32)
def public rdec_set_ple_layer(l, bgate, bproj : int64; fgate, fproj : int) { invoke(g_rdec_set_ple_layer, l, bgate, bproj, fgate, fproj) }
//! true once the driver took the pre-step's projection: the token commands then want the gather half alone (`ple_raw`)
def public rdec_set_ple_proj(w16 : array<uint16>; pnorm : array<float>; all : int64) : bool {
    g_rdec_ple_proj_on = invoke(g_rdec_set_ple_proj, w16, pnorm, all)
    return g_rdec_ple_proj_on
}
def public rdec_ple_proj_on() : bool => g_rdec_ple_proj_on
def public rdec_ple_proj_set(on : bool) { g_rdec_ple_proj_on = on }

def public moe_gpu_resident_installed() : bool => g_rdec_installed
def public rdec_reserve(fmt : int; cap_blocks : int64) : bool => invoke(g_rdec_reserve, fmt, cap_blocks)
def public rdec_place(wq : array<uint8>; ws : array<uint8>; n, rows : int64; fmt : int) : int64 => invoke(g_rdec_place, wq, ws, n, rows, fmt)
def public rdec_prepare(n_layers, n_attn, dim, qd, kv_dim, head_size, n_heads, hidden, vocab, seq_cap : int64; neox : bool; eps, scale : float; qk_norm : bool; kv_dtype : int; q_gated : bool; rot : int64; dn : RdecDnGeom; mir_units, n_slabs, cos_elems, regions : int64; carry, head : bool; verify_rows : int64) : bool => invoke(g_rdec_prepare, n_layers, n_attn, dim, qd, kv_dim, head_size, n_heads, hidden, vocab, seq_cap, neox, eps, scale, qk_norm, kv_dtype, q_gated, rot, dn, mir_units, n_slabs, cos_elems, regions, carry, head, verify_rows)
def public rdec_upload_norms(norms : array<float>; obias : bool) { invoke(g_rdec_norms, norms, obias) }
def public rdec_set_layer(l, mir_idx, bq, bk, bv, bo, b1, b3, b2 : int64; fq, fk, fv, fo, f1, f3, f2 : int; g : RdecLayerGeom) { invoke(g_rdec_set_layer, l, mir_idx, bq, bk, bv, bo, b1, b3, b2, fq, fk, fv, fo, f1, f3, f2, g) }
def public rdec_set_cls(cls_block : int64; cls_fmt : int; cap : float; supp : array<int64>) { invoke(g_rdec_set_cls, cls_block, cls_fmt, cap, supp) }
def public rdec_token(x : array<float>; cossin : array<float>; ple_row : array<float>; token, pos, cnt : int64; pick_only : bool; var logits : array<float>) : int64 => invoke(g_rdec_token, x, cossin, ple_row, token, pos, cnt, pick_only, logits)
def public rdec_prefill(x_batch : array<float>; cos_batch : array<float>; ple_rows : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    invoke(g_rdec_prefill, x_batch, cos_batch, ple_rows, npos, pos0, logits, experts)
}
def public rdec_kv_sync(l, row0, nrows : int64; kp : uint8 const?; vp : uint8 const?) { invoke(g_rdec_kv_sync, l, row0, nrows, kp, vp) }
def public rdec_kv_read(l, row0, nrows : int64; var kp : uint8?; var vp : uint8?) { invoke(g_rdec_kv_read, l, row0, nrows, kp, vp) }

//! Install the GPU MoE tier (a GPU backend calls this at [init] when its device probe passes).
def public install_moe_gpu_tier(upload : MoeGpuUploadFn; drop : MoeGpuDropFn) {
    g_moe_gpu_upload = upload
    g_moe_gpu_drop = drop
    g_moe_gpu_installed = true
}

// ===== deltanet state residency =====
// A recurrent layer's state lives device-side across steps; the flush/invalidate seams guard every CPU state consumer.

typedef MoeGpuDnFlushFn = function<(l : int64; var stp : float?; var histp : float?) : void>
typedef MoeGpuDnInvalidateFn = function<() : void>
typedef MoeGpuDnReleaseFn = function<(state_lo : uint64; state_hi : uint64) : void>

[unused_argument(l, stp, histp)]
def private moe_gpu_noop_dn_flush(l : int64; var stp : float?; var histp : float?) {}
def private moe_gpu_noop_dn_invalidate() {}
[unused_argument(state_lo, state_hi)]
def private moe_gpu_noop_dn_release(state_lo : uint64; state_hi : uint64) {}

var g_moe_gpu_dn_flush = @@moe_gpu_noop_dn_flush
var g_moe_gpu_dn_invalidate = @@moe_gpu_noop_dn_invalidate
var g_moe_gpu_dn_release = @@moe_gpu_noop_dn_release

//! A serving context stated ahead of its sessions: `sessions` of them, each `rows` of K/V. A driver whose device K/V
//! grows with a session sizes it once for that instead
typedef GpuKvFixedRoomFn = function<(sessions : int64; rows : int64) : void>
[unused_argument(sessions, rows)]
def private gpu_noop_kv_fixed_room(sessions : int64; rows : int64) {}
var g_gpu_kv_fixed_room = @@gpu_noop_kv_fixed_room

def gpu_kv_fixed_room_(sessions : int64; rows : int64) {
    invoke(g_gpu_kv_fixed_room, sessions, rows)
}

//! Tier registration of the fixed K/V room seam.
def public set_gpu_kv_fixed_room_hook(room : GpuKvFixedRoomFn) {
    g_gpu_kv_fixed_room = room
}

var private g_gpu_kv_regions_asked = 1l

//! The K/V regions asked of the GPU home (`set_gpu_resident_regions`): the sessions that hold their K/V on the device at once
def public gpu_kv_regions_ask(n : int64) {
    g_gpu_kv_regions_asked = max(n, 1l)
}

//! the regions asked, one where no program asked
def public gpu_kv_regions_asked : int64 => g_gpu_kv_regions_asked

//! How many rows of context the armed driver holds a session's K/V for, given the bytes a row takes
//! over every layer's two planes; a driver with no bound answers the largest count
typedef GpuKvRoomFn = function<(row_bytes : int64) : int64>
[unused_argument(row_bytes)]
def private gpu_kv_room_unbounded(row_bytes : int64) : int64 => 9223372036854775807l
var g_gpu_kv_room = @@gpu_kv_room_unbounded

def gpu_kv_room_rows(row_bytes : int64) : int64 => invoke(g_gpu_kv_room, row_bytes)

//! Tier registration of the K/V room seam; the installed one is `gpu_kv_room_hook`, for a cell that doubles it and restores it.
def public set_gpu_kv_room_hook(f : GpuKvRoomFn) {
    g_gpu_kv_room = f
}

def public gpu_kv_room_hook() : GpuKvRoomFn => g_gpu_kv_room

//! a recurrent layer's device state slot as a session's: the ring image the row reads (`parity`), `valid` where the slot holds a
//! session's state, `dirty` where the device advanced past the host copy, and the owner's host state and history addresses the
//! flush writes back to (`hostless` where the owner has no host copy: `state_addr` is its key) - both discrete homes' bookkeeping beside a slot
struct DnSlotOwner {
    parity : int
    valid, dirty, hostless : bool
    state_addr, hist_addr : uint64
}

//! the slot freed: no owner, nothing to write back; the ring image it last advanced onto stays named, since a parked claim's
//! snapshot reads the slot's image after its owner let go
def dn_slot_drop(var o : DnSlotOwner) {
    o = DnSlotOwner(parity = o.parity)
}

//! the slot bound to the session whose state sits at `stp` / `histp`, its device copy on ring image `parity`; `dirty` where the
//! device already holds the newer copy (a prefill landed it there); a null `histp` names an owner with no host copy
def dn_slot_bind(var o : DnSlotOwner; stp, histp : float const?; parity : int; dirty : bool) {
    o = DnSlotOwner(parity = parity, valid = true, dirty = dirty, hostless = histp == null, state_addr = intptr(stp), hist_addr = intptr(histp))
}

//! the slot's owner has a host copy the device has advanced past: letting the slot go writes it back first
def dn_slot_writes_back(o : DnSlotOwner) : bool => o.valid && o.dirty && !o.hostless

//! a session with no host copy (`histp` null) asks for a slot it does not hold: its state is on no card and in no array
def dn_require_host_copy(l : int64; histp : float const?) {
    if (histp == null) {
        panic("dasLLAMA: a device-home session's recurrent state of layer {l} is not in its slot past position 0 - it keeps no host copy to bring up")
    }
}

//! the slot holds the session whose state sits at `stp`
def dn_slot_holds(o : DnSlotOwner; stp : float const?) : bool => o.valid && o.state_addr == intptr(stp)

//! the slot's owner's state sits in the host range [lo, hi)
def dn_slot_in(o : DnSlotOwner; lo, hi : uint64) : bool => o.state_addr >= lo && o.state_addr < hi

//! the device advanced the slot onto ring image `parity`: the host copy is stale
def dn_slot_advance(var o : DnSlotOwner; parity : int) {
    o.parity = parity
    o.dirty = true
}

//! The installed state-residency seams, for a cell that overrides one and restores the set.
def public moe_gpu_dn_state_hooks() : tuple<flush : MoeGpuDnFlushFn; inval : MoeGpuDnInvalidateFn; release : MoeGpuDnReleaseFn> =>
    (flush = g_moe_gpu_dn_flush, inval = g_moe_gpu_dn_invalidate, release = g_moe_gpu_dn_release)

//! Tier registration of the state-residency seams (beside install_moe_gpu_tier).
def public set_moe_gpu_dn_state_hooks(flush : MoeGpuDnFlushFn; inval : MoeGpuDnInvalidateFn; release : MoeGpuDnReleaseFn) {
    g_moe_gpu_dn_flush = flush
    g_moe_gpu_dn_invalidate = inval
    g_moe_gpu_dn_release = release
}

//! Sync one layer's device-resident deltanet state back into the engine's buffers (no-op when
//! the device copy is clean or absent). Call before ANY CPU read of dn_state/conv history.
def public moe_gpu_dn_flush(l : int64; var stp : float?; var histp : float?) {
    invoke(g_moe_gpu_dn_flush, l, stp, histp)
}

//! Drop all device-resident deltanet state (the engine rebuilt/zeroed its CPU copies).
def public moe_gpu_dn_invalidate() {
    invoke(g_moe_gpu_dn_invalidate)
}

//! Drop, unwritten, the device-resident deltanet copies one session's state owns: the session
//! zeroed that state, or it is dying.
def public moe_gpu_dn_release(state_lo : uint64; state_hi : uint64) {
    invoke(g_moe_gpu_dn_release, state_lo, state_hi)
}

struct MoeGpuFfnForm {
    oai : bool
    bias_off : int64 = -1l   //! this layer's row base in the resident driver's gate / up bias planes (a routed layer's ordinal); -1 = unbiased
    e_base : int64           //! the layer's gate plane offset
    e_stride : int64         //! the elements of one expert's gate rows
}

var private g_ffn_form = MoeGpuFfnForm()

//! the routed form the next expert-chain calls serve; `clear_moe_gpu_ffn_form` puts the plain form back
def public set_moe_gpu_ffn_form(f : MoeGpuFfnForm) {
    g_ffn_form = f
}

def public clear_moe_gpu_ffn_form() {
    g_ffn_form = MoeGpuFfnForm()
}

def public moe_gpu_ffn_form() : MoeGpuFfnForm => g_ffn_form

var private @scratch g_ffn_experts : array<int64>

//! the expert of each region of the next biased chain call, where the regions' offsets do not name it (the heat pool's slots); an
//! empty list reads the expert off the region's offset (`MoeGpuFfnForm.e_base` / `e_stride`)
def public set_moe_gpu_ffn_experts(e : array<int64>) {
    g_ffn_experts |> resize(long_length(e))
    for (src, dst in e, g_ffn_experts) {
        dst = src
    }
}

def public clear_moe_gpu_ffn_experts() {
    g_ffn_experts |> clear()
}

//! region r's expert off the list `set_moe_gpu_ffn_experts` set; -1 where the list holds none
def public moe_gpu_ffn_expert(r : int64) : int64 => r < long_length(g_ffn_experts) ? g_ffn_experts[r] : -1l

// ===== the f16-fed (cm2) expert chain: an optional seat beside the FFN hook =====

[unused_argument(goutp, offs1, offs3, offs2, nregions, xp, wp, invp, n, nfe, nrows, npos, f1, f3, f2, is_gelu)]
def private moe_gpu_unset_ffn_xf(var goutp : float?; offs1 : int64 const?; offs3 : int64 const?; offs2 : int64 const?; nregions : int64;
                                 xp : float const?; wp : float const?; invp : uint const?; n, nfe, nrows, npos : int64;
                                 f1, f3, f2 : int; is_gelu : bool) {
    panic("dasLLAMA: f16-fed GPU FFN dispatch hit without an installed chain")
}

[unused_argument(npos, n, f1, f3, f2)]
def private moe_gpu_no_ffn_xf(npos, n : int64; f1, f3, f2 : int) : bool => false

var g_moe_gpu_ffn_xf = @@moe_gpu_unset_ffn_xf
var g_moe_gpu_ffn_xf_ok = @@moe_gpu_no_ffn_xf

//! Tier registration of the f16-fed expert chain (beside install_moe_gpu_tier); a tier without
//! one leaves the seat unset and every layer takes the quant batch arm.
def public set_moe_gpu_ffn_xf_hooks(ffn : MoeGpuFfnXfFn; ok : MoeGpuFfnXfOkFn) {
    g_moe_gpu_ffn_xf = ffn
    g_moe_gpu_ffn_xf_ok = ok
}

//! Does the tier serve a layer whose expert triple is (f1, f3, f2) through the f16-fed chain at
//! this window? Asked per layer: the formats decide, and the tier's x plane bounds the window.
def public moe_gpu_ffn_xf_ok(npos, n : int64; f1, f3, f2 : int) : bool =>
    invoke(g_moe_gpu_ffn_xf_ok, npos, n, f1, f3, f2)

// The async twin of the f16-fed chain: begin submits and returns, join waits and reads the
// combined rows. ONE in flight. The streamed-layer split runs its CPU tail between the two.
typedef MoeGpuFfnXfBeginFn = function<(offs1 : int64 const?; offs3 : int64 const?; offs2 : int64 const?; nregions : int64; xp : float const?; wp : float const?; invp : uint const?; n : int64; nfe : int64; nrows : int64; npos : int64; f1 : int; f3 : int; f2 : int; is_gelu : bool) : void>
typedef MoeGpuFfnXfJoinFn = function<(var goutp : float?) : void>
typedef MoeGpuFfnXfRowsFn = function<(n : int64; nfe : int64) : int64>

[unused_argument(offs1, offs3, offs2, nregions, xp, wp, invp, n, nfe, nrows, npos, f1, f3, f2, is_gelu)]
def private moe_gpu_unset_ffn_xf_begin(offs1 : int64 const?; offs3 : int64 const?; offs2 : int64 const?; nregions : int64;
                                       xp : float const?; wp : float const?; invp : uint const?; n, nfe, nrows, npos : int64;
                                       f1, f3, f2 : int; is_gelu : bool) {
    panic("dasLLAMA: async f16-fed GPU FFN begin hit without an installed chain")
}

[unused_argument(goutp)]
def private moe_gpu_unset_ffn_xf_join(var goutp : float?) {
    panic("dasLLAMA: async f16-fed GPU FFN join hit without an installed chain")
}

[unused_argument(n, nfe)]
def private moe_gpu_no_ffn_xf_rows(n, nfe : int64) : int64 => 0l

var g_moe_gpu_ffn_xf_begin = @@moe_gpu_unset_ffn_xf_begin
var g_moe_gpu_ffn_xf_join = @@moe_gpu_unset_ffn_xf_join
var g_moe_gpu_ffn_xf_rows = @@moe_gpu_no_ffn_xf_rows

//! Tier registration of the async f16-fed chain (beside set_moe_gpu_ffn_xf_hooks). `pool_window` says whether the chain
//! serves a routed prompt window over the hot pool's own device planes, off any streamed group (`moe_gpu_pool_prompt_window`)
def public set_moe_gpu_ffn_xf_async_hooks(begin : MoeGpuFfnXfBeginFn; join : MoeGpuFfnXfJoinFn; rows : MoeGpuFfnXfRowsFn;
                                          pool_window : bool = true; sweeps : bool = false) {
    g_moe_gpu_ffn_xf_begin = begin
    g_moe_gpu_ffn_xf_join = join
    g_moe_gpu_ffn_xf_rows = rows
    g_moe_gpu_pool_prompt_window = pool_window
    g_moe_gpu_stream_sweeps = sweeps
}

var private g_moe_gpu_stream_sweeps = false
var private g_moe_gpu_stream_sweep = false

//! whether the armed home's whole-layer rail serves a window whose rows and routed sums stay on the device, the next layer's
//! stack copied onto its other slot meanwhile (`set_moe_gpu_ffn_xf_async_hooks`'s `sweeps`)
def public moe_gpu_stream_sweeps() : bool => g_moe_gpu_stream_sweeps

//! The load streams as whole-layer sweeps: two whole-layer slots where the ring form keeps one ring. The driver decides it with
//! the plan, ahead of the carve, and the home counts its slots off it
def public set_moe_gpu_stream_sweep(on : bool) {
    g_moe_gpu_stream_sweep = on
}

def public moe_gpu_stream_sweep() : bool => g_moe_gpu_stream_sweep

var private g_moe_gpu_pool_prompt_window = true

//! whether the armed home's expert chain serves a routed prompt window over the hot pool's own planes, off any streamed
//! group - a home with no batch chain opens one only over a streamed group, so its load of host layers under a pool with the
//! prompt stream off fails by name (`pool_prompt_refusal`)
def public moe_gpu_pool_prompt_window() : bool => g_moe_gpu_pool_prompt_window

//! The bucket-row cap of the async arm (one chunk); 0 when no async chain is installed.
def public moe_gpu_ffn_xf_async_rows(n, nfe : int64) : int64 =>
    invoke(g_moe_gpu_ffn_xf_rows, n, nfe)

//! The meet form of the async chain over a streamed layer: open prepares the window and answers whether the layer's
//! experts stream (a resident layer answers false), push queues one region to the device - without `wait` it declines
//! while the ring is full - close ends the chain, and the join above collects; the caller sums the regions it kept.
typedef MoeGpuFfnXfOpenFn = function<(offs1 : int64 const?; offs3 : int64 const?; offs2 : int64 const?; nregions : int64; xp : float const?; wp : float const?; invp : uint const?; n : int64; nfe : int64; nrows : int64; npos : int64; f1 : int; f3 : int; f2 : int; is_gelu : bool) : bool>
typedef MoeGpuFfnXfPushFn = function<(r_lo : int64; r_hi : int64; wait : bool) : bool>
typedef MoeGpuFfnXfBundleFn = function<(r_lo : int64; r_max : int64) : int64>
typedef MoeGpuFfnXfCloseFn = function<() : void>

[unused_argument(offs1, offs3, offs2, nregions, xp, wp, invp, n, nfe, nrows, npos, f1, f3, f2, is_gelu)]
def private moe_gpu_unset_ffn_xf_open(offs1 : int64 const?; offs3 : int64 const?; offs2 : int64 const?; nregions : int64;
                                      xp : float const?; wp : float const?; invp : uint const?; n, nfe, nrows, npos : int64;
                                      f1, f3, f2 : int; is_gelu : bool) : bool => false

[unused_argument(r_lo, r_hi, wait)]
def private moe_gpu_unset_ffn_xf_push(r_lo, r_hi : int64; wait : bool) : bool {
    panic("dasLLAMA: f16-fed GPU FFN push hit without an installed chain")
}

[unused_argument(r_lo, r_max)]
def private moe_gpu_unset_ffn_xf_bundle(r_lo, r_max : int64) : int64 {
    panic("dasLLAMA: f16-fed GPU FFN bundle hit without an installed chain")
}

def private moe_gpu_unset_ffn_xf_close {
    panic("dasLLAMA: f16-fed GPU FFN close hit without an installed chain")
}

//! the meet's skip chain: hands the host the device's last queued bundle it has not begun (its regions [lo, hi), lo = -1
//! where the device reached it or none is left). A home with no skip chain hands none
typedef MoeGpuFfnXfStealFn = function<() : tuple<lo : int64; hi : int64>>
//! after the join: whether the i-th bundle the steal took stayed the host's - false where the device began it before the
//! ask crossed
typedef MoeGpuFfnXfStolenFn = function<(i : int64) : bool>

//! the skip chain as the host's lanes read it, where the home maps it into host memory: each queued bundle's pair of words
//! (the host's ask, the device's answer) at `pairs[at[p] * 2]`, its regions [lo[p], hi[p]), the word the lanes write the
//! host's frontier in (the lowest region they have reached), and the answer words' two values
struct MoeXfWalk {
    @do_not_delete pairs : uint?
    @do_not_delete front : uint?
    @do_not_delete at : int64 const?
    @do_not_delete lo : int64 const?
    @do_not_delete hi : int64 const?
    @do_not_delete lands : bool const?   //! whether the bundle landed an expert: its copy is lost where the host takes it
    n : int64
    device, host : uint
}

typedef MoeGpuFfnXfWalkFn = function<() : MoeXfWalk>

//! the opened window's sums queued for the host now, behind every bundle pushed so far: the window pushes no bundle after
//! it, and its close queues nothing. A home with no chain does nothing
typedef MoeGpuFfnXfOutFn = function<() : void>

def private moe_gpu_unset_ffn_xf_out {}

var g_moe_gpu_ffn_xf_out = @@moe_gpu_unset_ffn_xf_out

def public set_moe_gpu_ffn_xf_out_hook(out : MoeGpuFfnXfOutFn) {
    g_moe_gpu_ffn_xf_out = out
}

def public matmul_moe_gpu_ffn_combined_xf_out {
    invoke(g_moe_gpu_ffn_xf_out)
}

def private moe_gpu_unset_ffn_xf_walk : MoeXfWalk => MoeXfWalk()

var g_moe_gpu_ffn_xf_walk = @@moe_gpu_unset_ffn_xf_walk

def public set_moe_gpu_ffn_xf_walk_hook(walk : MoeGpuFfnXfWalkFn) {
    g_moe_gpu_ffn_xf_walk = walk
}

def public matmul_moe_gpu_ffn_combined_xf_walk : MoeXfWalk => invoke(g_moe_gpu_ffn_xf_walk)

def private moe_gpu_unset_ffn_xf_steal : tuple<lo : int64; hi : int64> => (lo = -1l, hi = -1l)

[unused_argument(i)]
def private moe_gpu_unset_ffn_xf_stolen(i : int64) : bool => true

var g_moe_gpu_ffn_xf_steal = @@moe_gpu_unset_ffn_xf_steal
var g_moe_gpu_ffn_xf_stolen = @@moe_gpu_unset_ffn_xf_stolen

//! the cache ring's landing ahead: of the `n` experts `experts` names of the stack at gate offset `woff1` (the likeliest first),
//! up to `budget` the ring does not hold land now, behind the copies already queued, capped by the home's limit for width
//! class `width` (log2 rows); `landed` takes the ones that did. Returns their count; a home with no ring lands none
typedef MoeGpuStreamAheadFn = function<(woff1 : int64; f1 : int; experts : int const?; n : int64; budget : int64; width : int; var landed : int?) : int64>

[unused_argument(woff1, f1, experts, n, budget, width, landed)]
def private moe_gpu_no_stream_ahead(woff1 : int64; f1 : int; experts : int const?; n : int64; budget : int64; width : int; var landed : int?) : int64 => 0l

var g_moe_gpu_stream_ahead = @@moe_gpu_no_stream_ahead

def public set_moe_gpu_stream_ahead_hook(ahead : MoeGpuStreamAheadFn) {
    g_moe_gpu_stream_ahead = ahead
}

def public moe_gpu_stream_ahead(woff1 : int64; f1 : int; experts : int const?; n : int64; budget : int64; width : int; var landed : int?) : int64
    => invoke(g_moe_gpu_stream_ahead, woff1, f1, experts, n, budget, width, landed)

//! the meet's host-read push: regions [r_lo, r_hi) as one bundle whose kernels read the experts off the host's pinned cache
//! in place - nothing lands. False where the home has no such form, an expert is not at a pinned slot, or the chain is full
typedef MoeGpuFfnXfPushHostFn = function<(r_lo : int64; r_hi : int64) : bool>

[unused_argument(r_lo, r_hi)]
def private moe_gpu_unset_ffn_xf_push_host(r_lo, r_hi : int64) : bool => false

var g_moe_gpu_ffn_xf_push_host = @@moe_gpu_unset_ffn_xf_push_host

def public set_moe_gpu_ffn_xf_push_host_hook(push : MoeGpuFfnXfPushHostFn) {
    g_moe_gpu_ffn_xf_push_host = push
}

def public matmul_moe_gpu_ffn_combined_xf_push_host(r_lo, r_hi : int64) : bool => invoke(g_moe_gpu_ffn_xf_push_host, r_lo, r_hi)

def public set_moe_gpu_ffn_xf_steal_hooks(steal : MoeGpuFfnXfStealFn; stolen : MoeGpuFfnXfStolenFn) {
    g_moe_gpu_ffn_xf_steal = steal
    g_moe_gpu_ffn_xf_stolen = stolen
}

def public matmul_moe_gpu_ffn_combined_xf_steal : tuple<lo : int64; hi : int64> => invoke(g_moe_gpu_ffn_xf_steal)

def public matmul_moe_gpu_ffn_combined_xf_stolen_kept(i : int64) : bool => invoke(g_moe_gpu_ffn_xf_stolen, i)

var g_moe_gpu_ffn_xf_open = @@moe_gpu_unset_ffn_xf_open
var g_moe_gpu_ffn_xf_push = @@moe_gpu_unset_ffn_xf_push
var g_moe_gpu_ffn_xf_bundle = @@moe_gpu_unset_ffn_xf_bundle
var g_moe_gpu_ffn_xf_close = @@moe_gpu_unset_ffn_xf_close

def public set_moe_gpu_ffn_xf_meet_hooks(open : MoeGpuFfnXfOpenFn; push : MoeGpuFfnXfPushFn; bundle : MoeGpuFfnXfBundleFn; close : MoeGpuFfnXfCloseFn) {
    g_moe_gpu_ffn_xf_open = open
    g_moe_gpu_ffn_xf_push = push
    g_moe_gpu_ffn_xf_bundle = bundle
    g_moe_gpu_ffn_xf_close = close
}

var g_vk_rdec_rerecord = false

//! Probe lever (--rerecord-ab): re-encode the resident ladder's recorded-once token cmd every
//! token — measures the re-record cost the carrier class twins would pay for push-borne pos/cnt.
def public set_vk_rdec_rerecord(on : bool) {
    g_vk_rdec_rerecord = on
}

def public vk_rdec_rerecord_on : bool => g_vk_rdec_rerecord

//! `why` logged at `level` once under `said` (a reason set the owner clears when it re-arms), true when this call said it;
//! the check every call pays is the lookup alone
def public gpu_said_once(var said : table<string>; level : int; prefix, why : string) : bool {
    return false if (key_exists(said, why))
    gpu_say_once_now(said, level, prefix, why)
    return true
}

[cold_path]
def private gpu_say_once_now(var said : table<string>; level : int; prefix, why : string) {
    said |> insert(why)
    to_log(level, "dasLLAMA: {prefix}{why} (said once per reason)\n")
}

typedef MoeGpuDropModelFn = function<() : void>

def private moe_gpu_noop_drop_model() {}

var g_moe_gpu_drop_model = @@moe_gpu_noop_drop_model

//! Tier registration of the whole-model VRAM drop (beside install_moe_gpu_tier).
def public set_moe_gpu_drop_model_hook(f : MoeGpuDropModelFn) {
    g_moe_gpu_drop_model = f
}

//! Destroy every model-owned device object the tier holds (stacks, arenas, the resident
//! driver, all lazy dispatch state); device-lifetime state survives and rebuilds lazily.
//! Callers use dasllama_gpu_resident's ``moe_gpu_drop_model_``, which also resets the marks.
def public moe_gpu_drop_model_state() {
    invoke(g_moe_gpu_drop_model)
}

// ===== GPU tier programmatic config + status =====
// The setter mirror of the DASLLAMA_GPU_* env vars (env stays the override) plus the status
// surface dashboards read — what is actually resident after a load, not what was requested.

//! Programmatic GPU tier request — the config-file mirror of the ``DASLLAMA_GPU_*`` env vars
//! (an env var present in the environment overrides its field). Set BEFORE ``load_model``,
//! then call ``moe_gpu_tier_arm_`` so a backend can install its hooks.
struct GpuTierWant {
    auto_tier : bool     //!< ask for the discrete home: the whole-model driver, hybrid for a MoE the card does not hold whole
    moe_stream : int64   //!< streamed prefill layers S below the device-held set (auto: -1 = all of them)
    vram_mb : int64      //!< resident-weight VRAM cap override in MB (0 = query the device)
    heat : int64         //!< hot expert pool slots per layer C (0 = the plan's pick, < 0 no pool, as DASLLAMA_GPU_HEAT=0)
}

var g_gpu_want = GpuTierWant()
var g_moe_gpu_backend = ""

def private moe_gpu_no_arm : bool => false
def private moe_gpu_no_vram : int64 => 0l
def private moe_gpu_no_device : string => ""
def private moe_gpu_no_budget : int64 => 0l
[unused_argument(n, rows, fmt)]
def private moe_gpu_no_plane_bytes(n, rows : int64; fmt : int) : int64 => 0l
var g_moe_gpu_arm = @@moe_gpu_no_arm
var g_moe_gpu_vram_report = @@moe_gpu_no_vram
var g_moe_gpu_device_report = @@moe_gpu_no_device
var g_moe_gpu_budget_report = @@moe_gpu_no_budget
var g_moe_gpu_plane_bytes_fn = @@moe_gpu_no_plane_bytes
def private moe_gpu_no_os_memory() : tuple<budget : int64; usage : int64; adapter_dedicated : int64; adapter_shared : int64> => (budget = 0l, usage = 0l, adapter_dedicated = 0l, adapter_shared = 0l)
[unused_argument(bytes)]
def private rdec_no_note_weight_bytes(bytes : int64) {}
var g_moe_gpu_os_memory = @@moe_gpu_no_os_memory
var g_rdec_note_weight_bytes = @@rdec_no_note_weight_bytes

def set_gpu_tier_want_(want : GpuTierWant) {
    g_gpu_want = want
}

// Noisy mode: the engine says what it did instead of leaving it to be inferred from timings.
// Lives here (not dasllama_common) so the GPU drivers can report too.
var private g_noisy = -1

//! Enable/disable noisy diagnostics. Also DASLLAMA_NOISY=1.
def public set_dasllama_noisy(on : bool) {
    g_noisy = on ? 1 : 0
}
def public dasllama_noisy() : bool {
    if (g_noisy < 0) {
        g_noisy = g_env_engine.noisy ? 1 : 0
    }
    return g_noisy == 1
}

var private g_cpu_home = false   //! inside `with_cpu_home_`: the CPU home is asked

//! The CPU home inside `blk`, put back however it leaves: no GPU home is asked for by anything inside - an LLM load, a tower
//! family's flavor pick, a GPU seat - whatever the environment and the box's drivers ask; a panic inside is raised again
//! once the scope has closed
def with_cpu_home_(blk : block<() : void>) {
    let was = g_cpu_home
    g_cpu_home = true
    with_put_back($ {
        g_cpu_home = was
    }) {
        invoke(blk)
    }
}

//! `blk`'s value, computed on the CPU home (`with_cpu_home_`)
def public cpu_flavor_value(blk : block<() : auto(T)>) : T -const {
    var r : T -const = default<T>
    with_cpu_home_() {
        static_if (typeinfo can_copy(type<T>)) {
            r = invoke(blk)
        } else {
            delete r
            r <- invoke(blk)
        }
    }
    return <- r
}

//! the CPU home stands (`with_cpu_home_`): no GPU home is asked, a flavor pick answers the CPU image, a GPU seat declines
def public cpu_flavor_pinned() : bool => g_cpu_home

//! The discrete home is asked for: ``DASLLAMA_GPU``, else the programmatic want; never inside `with_cpu_home_`.
def public gpu_want_auto : bool
    => !g_cpu_home && (g_env_gpu.gpu ?? g_gpu_want.auto_tier)

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan")]
def public gpu_resident_requested : bool
    => gpu_want_auto()

//! The whole-model driver will be attempted on this box: a bake's walk lays the driver's arena, and the vulkan image identity
//! carries the same bit.
def public gpu_want_dn_native : bool
    => moe_gpu_resident_installed() && gpu_resident_requested()

//! Effective tier request, env-else-programmatic — the load walk and the GPU backends read
//! these instead of the raw env vars.

def public gpu_want_moe_stream : int64
    => (g_env_gpu.gpu_moe_stream
        ?? (g_gpu_want.moe_stream != 0l ? g_gpu_want.moe_stream : (gpu_want_auto() ? -1l : 0l)))

def public gpu_want_vram_mb : int64
    => g_env_gpu.gpu_vram_mb ?? g_gpu_want.vram_mb

//! The streamed-layer split want (``DASLLAMA_GPU_MOE_SPLIT``): it decides the stream slot count
//! the carve reserves, so the image identity carries it.
def public gpu_want_moe_split : bool
    => g_env_gpu.gpu_moe_split

var private g_pf_stream_pin = -1   //! `set_gpu_want_pf_stream`'s pin: -1 reads the environment

//! The streamed prompt want (`DASLLAMA_GPU_PF_STREAM`): a routed layer whose experts serve on the host streams its stack to the device for the prompt; the pin is a fixture's in-process twin set before its load, -1 lifts it
def public gpu_want_pf_stream : bool
    => g_pf_stream_pin >= 0 ? g_pf_stream_pin == 1 : g_env_gpu.gpu_pf_stream

def public set_gpu_want_pf_stream(pin : int) {
    g_pf_stream_pin = pin
}

//! the pin as it was written (-1 = none): a fixture puts back what it found
def public gpu_want_pf_stream_pin : int => g_pf_stream_pin

var private g_hot_share_pin = -1.0   //! `set_gpu_hot_share`'s pin: negative reads the environment

//! the DMA fill's ungated share of a decode step's misses (`DASLLAMA_GPU_HOT_SHARE`); the pin is a fixture's in-process twin
def public gpu_hot_share : float => g_hot_share_pin >= 0.0 ? g_hot_share_pin : g_env_gpu.gpu_hot_share

def public set_gpu_hot_share(pin : float) {
    g_hot_share_pin = pin
    if (pin >= 0.0) {
        to_log(LOG_INFO, "dasLLAMA GPU tier: set_gpu_hot_share({pin}) - the DMA fill admits that share of a decode step's pool misses past the heat gate{gpu_hot_dma() ? "" : " (ignored: the DMA fill is off, DASLLAMA_GPU_HOT_DMA / set_gpu_hot_dma)"}\n")
    }
}

def public gpu_hot_share_pin : float => g_hot_share_pin

var private g_hot_dma_pin = -1    //! `set_gpu_hot_dma`'s pin: -1 reads the environment
var private g_dec_meet_pin = -1   //! `set_gpu_dec_meet`'s pin: -1 reads the environment

//! the pool's DMA fill (`DASLLAMA_GPU_HOT_DMA`): a decode step's misses copied into the pool on the transfer queue, a prompt window's hits served off the pool first; the pin is a fixture's in-process twin, -1 lifts it
def public gpu_hot_dma : bool => g_hot_dma_pin >= 0 ? g_hot_dma_pin == 1 : g_env_gpu.gpu_hot_dma

def public set_gpu_hot_dma(pin : int) {
    g_hot_dma_pin = pin
}

def public gpu_hot_dma_pin : int => g_hot_dma_pin

//! the decode meet (`DASLLAMA_GPU_DEC_MEET`): a decode token's picks on a streamed layer claimed through the prefill's meet; the pin is a fixture's in-process twin, -1 lifts it
def public gpu_dec_meet : bool => g_dec_meet_pin >= 0 ? g_dec_meet_pin == 1 : g_env_gpu.gpu_dec_meet

def public set_gpu_dec_meet(pin : int) {
    g_dec_meet_pin = pin
}

def public gpu_dec_meet_pin : int => g_dec_meet_pin

def public gpu_want_heat : int64
    => g_env_gpu.gpu_heat ?? g_gpu_want.heat

//! The ONE truth for "did the caller ask for a discrete home" - the arm gate and the loud-failure checks share it.
def public gpu_want_arms_tier : bool
    => gpu_want_auto()

//! A GPU backend registers its arm probe here at ``[init]`` so config-driven arming works
//! after module init (the env path arms at ``[init]`` directly).
def public set_moe_gpu_arm(name : string; f : function<() : bool>) {
    g_moe_gpu_backend = name
    g_moe_gpu_arm = f
}

//! False = no GPU backend module ever registered an arm probe — distinct from registered-but-
//! declined (device probe/VRAM); the loud-failure checks use it to say WHICH failure happened.
def public moe_gpu_backend_registered : bool => !empty(g_moe_gpu_backend)

//! the discrete home that registered the arm ("vulkan" | "cuda"), "" with none: the bench row's backend stamp and the lane's name in the rail's lines
def public moe_gpu_backend_name : string => g_moe_gpu_backend
//! the armed backend's name as a refusal spells the home: "GPU" where none is armed
def public moe_gpu_home_word : string => empty(g_moe_gpu_backend) ? "GPU" : g_moe_gpu_backend

//! the PCIe class, 40 GB/s: a first decode token slower than the resident weights at that rate ran paged
let RDEC_PAGING_BYTES_PER_US = 40_000l

//! the first decode token's wall `wall_us` read against the plan's `weight_bytes` on the device: under the paging class, one warning
//! naming the serving home - the resident drivers' warm-up check, once an armed driver
[cold_path]
def rdec_paging_check(weight_bytes, wall_us : int64) {
    if (weight_bytes > 0l && wall_us > weight_bytes / RDEC_PAGING_BYTES_PER_US) {
        to_log(LOG_WARNING, "dasLLAMA {moe_gpu_backend_name()} resident: a decode token ran under {RDEC_PAGING_BYTES_PER_US / 1_000l} GB/s over {weight_bytes / 1_000_000l} MB of resident weights - the paging class; close other GPU applications or lower DASLLAMA_GPU_VRAM_MB\n")
    }
}

var private g_rdec_v_last_why = ""

//! the last speculative-verify decline's text, "" before any: a home's `rdec_verify_why` where it keeps none of its own
def public rdec_v_last_why() : string => empty(g_rdec_v_last_why) ? "the {moe_gpu_backend_name()} home's verify declined" : g_rdec_v_last_why

//! the resident drivers' speculative-verify decline for `why`, under the serving home's name: a drafter attach and a speculative
//! round on this model fail naming it (`rdec_verify_why`)
[cold_path]
def rdec_v_decline(why : string) : bool {
    g_rdec_v_last_why = why
    to_log(LOG_WARNING, "dasLLAMA {moe_gpu_backend_name()} resident: the speculative verify has no same-slab form - {why}; a drafter attach or a speculative round on this model fails naming it\n")
    return false
}

//! the N-row command's 0 rows for `why`, said once per armed model through the driver's `said` latch: a batched step runs a row at
//! a time from here on
def rdec_n_decline(var said : bool&; why : string) : int64 {
    if (!said) {
        said = true
        to_log(LOG_WARNING, "dasLLAMA {moe_gpu_backend_name()} resident: the N-row token command has no form for {why} - a batched step runs a row at a time\n")
    }
    return 0l
}

//! the greedy chain's mode knob both discrete homes keep: a pin at `RDEC_CHAIN_ENV` reads the environment's value (0 off, 1 every
//! greedy step, -1 adaptive), and the adaptive mode's run of unchained steps after a miss doubles to `RDEC_CHAIN_BACKOFF_MAX`
let RDEC_CHAIN_ENV = -2
let RDEC_CHAIN_BACKOFF_MAX = 64

//! the chain's mode: the `pin`, else the environment's `env`
def rdec_chain_mode(pin, env : int) : int => pin != RDEC_CHAIN_ENV ? pin : env

//! the adaptive mode's backoff after a miss: the run doubles from one to the cap, and the steps left take the run
def rdec_chain_backoff(var backoff_len : int&; var backoff : int&) {
    backoff_len = clamp(backoff_len * 2, 1, RDEC_CHAIN_BACKOFF_MAX)
    backoff = backoff_len
}

//! A discrete home asked for while no GPU backend module ever registered fails the load naming why - the ``require ?vulkan``
//! guard makes a failed shared_module load vanish otherwise; the model-load rail calls it once per load
def public warn_gpu_backend_absent {
    if (!gpu_want_arms_tier() || moe_gpu_backend_registered()) {
        return
    }
    let pending = describe_pending_dynamic_modules()
    let detail = (empty(pending) ? "no GPU backend module is installed (dasVulkan under modules/?)"
        : "shared modules that FAILED to load:\n{pending}")
    panic("dasLLAMA: a discrete GPU home was asked for (DASLLAMA_GPU) and NO GPU backend module is registered - the load fails; {detail}")
}

var private g_moe_gpu_arm_why = ""   //! the reason a backend's last arm declined with a home asked; "" where none was named

//! a backend's arm, a discrete home asked, declines naming `why` - the device probe's answer a load's failure names
def public moe_gpu_arm_declined(why : string) {
    g_moe_gpu_arm_why = why
}

//! A discrete home asked for whose device does not arm fails the load naming the home and the probe's reason: no CPU lane
//! serves in its place. The model-load rail calls it once per load, beside `warn_gpu_backend_absent`
def public gpu_home_unarmed_fail {
    return if (!gpu_want_arms_tier() || !moe_gpu_backend_registered() || moe_gpu_tier_installed() || moe_gpu_tier_arm_())
    let why = empty(g_moe_gpu_arm_why) ? "the device probe declined" : g_moe_gpu_arm_why
    panic("dasLLAMA: the {moe_gpu_backend_name()} home was asked for (DASLLAMA_GPU) and its device did not arm ({why}) - the load fails; no CPU lane serves in its place")
}

//! (Re-)arm the GPU tier from the current want. False = no GPU backend in this build,
//! nothing requested, or the device probe failed.
def moe_gpu_tier_arm_() : bool => invoke(g_moe_gpu_arm)

//! The tier reports its resident VRAM bytes through this hook (registered beside the arm probe).
def public set_moe_gpu_vram_report(f : function<() : int64>) {
    g_moe_gpu_vram_report = f
}

//! The tier reports its device's marketing name through this hook ("" until the device exists).
def public set_moe_gpu_device_report(f : function<() : string>) {
    g_moe_gpu_device_report = f
}

//! The tier reports its weight budget + its device-layout plane sizing through these. The
//! resident driver needs both BEFORE any upload: it sums a whole model and either fits or declines,
//! so the sizing must come from the backend that owns the layout, not a second copy of the strides.
def public set_moe_gpu_budget_hooks(budget : function<() : int64>; plane : function<(n, rows : int64; fmt : int) : int64>) {
    g_moe_gpu_budget_report = budget
    g_moe_gpu_plane_bytes_fn = plane
}

//! Device-local bytes the armed tier may spend on resident weights (0 = no tier).
def moe_gpu_weight_budget_() : int64 => invoke(g_moe_gpu_budget_report)

def private moe_gpu_no_carve() : int64 => 0l

var private g_moe_gpu_carve_report = @@moe_gpu_no_carve

//! the bytes the tier carves off its cap before the weight budget: the streamed slot and the decode block's mirrors
def public moe_gpu_weight_carve_() : int64 => invoke(g_moe_gpu_carve_report)

def public set_moe_gpu_carve_fn(f : function<() : int64>) {
    g_moe_gpu_carve_report = f
}

//! The OS's video memory numbers, in bytes (all 0 = no OS answer): this process's dedicated ceiling,
//! what it holds, what every process holds on the adapter, the system memory the adapter maps - the
//! resident plan's auto arm sizes against the room left where a backend installs the query.
def moe_gpu_os_memory() : tuple<budget : int64; usage : int64; adapter_dedicated : int64; adapter_shared : int64> => invoke(g_moe_gpu_os_memory)

def public install_moe_gpu_os_memory(f : function<tuple<budget : int64; usage : int64; adapter_dedicated : int64; adapter_shared : int64>>) {
    g_moe_gpu_os_memory = f
}

//! Tell the resident driver how many weight bytes its plan put on the device (its warm-up
//! self-check reads the decode wall against them).
def rdec_note_weight_bytes(bytes : int64) { invoke(g_rdec_note_weight_bytes, bytes) }

def public install_rdec_note_weight_bytes(f : function<(bytes : int64) : void>) {
    g_rdec_note_weight_bytes = f
}

//! the N-row token command: `nrows` rows of x, cos/sin and the per-layer-embedding side input (empty where the model has none; `ple_raw` says the rows are the gathered table rows the device projects, not the finished pre-step; a row with its token id in `ids` brings no side row - the device gathers it off the id), each row's position, cached count and mirror region, each row's
//! logits landed at its own `lrows` pointer (a session's logits row) - or, where the pointer is null, the row's argmax id alone into `picks` (-1 on a landed row); two rows at least - a one-row step is the one-row command's;
//! `experts` sums the host-held routed layers' experts over the rows between the command's segments
typedef RdecTokenNFn = function<(x : array<float>; cossin : array<float>; ple : array<float>; ple_raw : bool; ids : array<int64>; poss : array<int64>; cnts : array<int64>; regs : array<int64>; nrows : int64; lrows : array<float?>; var picks : array<int64>; experts : RdecHostExpertsRowsFn) : void>

[unused_argument(x, cossin, ple, ple_raw, ids, poss, cnts, regs, nrows, lrows, picks, experts)]
def private rdec_unset_token_n(x : array<float>; cossin : array<float>; ple : array<float>; ple_raw : bool; ids : array<int64>; poss : array<int64>; cnts : array<int64>; regs : array<int64>; nrows : int64; lrows : array<float?>; var picks : array<int64>; experts : RdecHostExpertsRowsFn) {
    panic("dasLLAMA: resident N-row token hit without an installed GPU driver - require dasllama/dasllama_math_vulkan (the Vulkan tier installs it)")
}
def private rdec_no_token_n_rows : int64 => 0l
var private g_rdec_token_n = @@rdec_unset_token_n
var private g_rdec_token_n_rows = @@rdec_no_token_n_rows

//! Install the N-row token command beside the resident driver: `rows` answers how many rows it steps at once on the armed model (0 = none)
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def public install_moe_gpu_resident_batch(token_n : RdecTokenNFn; rows : function<() : int64>) {
    g_rdec_token_n = token_n
    g_rdec_token_n_rows = rows
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def public rdec_token_n(x : array<float>; cossin : array<float>; ple : array<float>; ple_raw : bool; ids : array<int64>; poss : array<int64>; cnts : array<int64>; regs : array<int64>; nrows : int64; lrows : array<float?>; var picks : array<int64>; experts : RdecHostExpertsRowsFn) {
    invoke(g_rdec_token_n, x, cossin, ple, ple_raw, ids, poss, cnts, regs, nrows, lrows, picks, experts)
    g_rdec_nrow_steps++
    g_rdec_nrow_rows += nrows
}

//! the rows the armed driver's N-row command steps at once; 0 where the model or the driver has none
def public rdec_token_n_rows() : int64 => invoke(g_rdec_token_n_rows)

var private g_rdec_nrow_steps = 0l
//! the N-row commands served this process - one a group of a batched step, one a peeled window: a cell reads the difference across its steps
def public rdec_nrow_steps() : int64 => g_rdec_nrow_steps

var private g_rdec_nrow_rows = 0l
//! the rows the N-row commands carried this process: its difference over `rdec_nrow_steps`' is a command's row count
def public rdec_nrow_rows() : int64 => g_rdec_nrow_rows

[unused_argument(regions)]
def private moe_gpu_no_binding_cap(regions : int64) : int64 => 0l
var private g_moe_gpu_binding_cap = @@moe_gpu_no_binding_cap

//! The tier's largest legal single-SSBO binding range in bytes for planes shared by `regions` K/V mirror
//! regions (0 = no tier / unknown). The resident KV mirror binds one range per slab a side, every region
//! carrying its own slack past its planes, so the ctx negotiation must cap against it.
def public set_moe_gpu_binding_cap(f : function<(regions : int64) : int64>) {
    g_moe_gpu_binding_cap = f
}

def public moe_gpu_binding_cap(regions : int64) : int64 => invoke(g_moe_gpu_binding_cap, regions)

var private g_moe_gpu_mirror_regions_apart = false

//! Whether the home's kernels reach each region of a K/V mirror slab by a 64-bit offset: a block codec's 32-bit byte span
//! (`RDEC_CODEC_BYTE_SPAN`) then bounds one region's slice of a slab side, where it bounds the whole side on a home that
//! addresses the side from its start. A home's seats set it either way.
def public set_moe_gpu_mirror_regions_apart(apart : bool) {
    g_moe_gpu_mirror_regions_apart = apart
}

def public moe_gpu_mirror_regions_apart() : bool => g_moe_gpu_mirror_regions_apart

def private moe_gpu_no_mirror_slack : int64 => 0l
var private g_moe_gpu_mirror_slack = @@moe_gpu_no_mirror_slack

//! The elements a K/V mirror slab allocates past its planes a region (a flash fragment's over-read, the kernels' slack);
//! 0 = no tier. The plan charges it with every slab, as the driver's prepare allocates it.
def public set_moe_gpu_mirror_slack(f : function<() : int64>) {
    g_moe_gpu_mirror_slack = f
}

def public moe_gpu_mirror_slack() : int64 => invoke(g_moe_gpu_mirror_slack)

//! the env-else-programmatic wants half of the discrete tier's config section (the caps half is the device's, or the dry
//! config's): both homes' live sources and the dry arm's verify fill it here, so the tag they fold agrees on every knob
def public gpu_dlim_wants_fill(var v : DlimVulkanConfig) {
    v.moe_stream = gpu_want_moe_stream()
    v.split = false
    v.dn_native = gpu_want_dn_native()
}

//! the dry bake's config against this process' wants, on `home`'s entry: the walk's gates read the env-else-programmatic wants, so
//! a config disagreeing with them would write a lane whose identity lies about its plan - fail closed, both tags named
def dlim_dry_wants_ok(v : DlimVulkanConfig; home : string) : bool {
    var w = v
    gpu_dlim_wants_fill(w)
    if (dlim_vulkan_tag(w) != dlim_vulkan_tag(v)) {
        to_log(LOG_ERROR, "dasLLAMA {home} tier: dry-bake config disagrees with this process' wants (set the DASLLAMA_GPU_* knobs to match)\n  config {dlim_vulkan_tag(v)}\n  wants  {dlim_vulkan_tag(w)}\n")
        return false
    }
    return true
}

[unused_argument(v)]
def private moe_gpu_no_dry_bake(v : DlimVulkanConfig) : bool => false

var private g_moe_gpu_dry_bake = @@moe_gpu_no_dry_bake

//! A GPU tier registers its OFFLINE-bake arm here: the load walk runs its full accept/refuse
//! arithmetic against the config's numbers, gathers collect, and no device call is made.
def public set_moe_gpu_dry_bake_arm(f : function<(v : DlimVulkanConfig) : bool>) {
    g_moe_gpu_dry_bake = f
}

//! Arm the offline bake (false = no GPU backend in this build, or the config disagrees with
//! this process' env wants — the tier logs the exact mismatch).
def public moe_gpu_dry_bake_arm(v : DlimVulkanConfig) : bool => invoke(g_moe_gpu_dry_bake, v)

//! A baked-plan gather's mapped-file window (P2 imported mirrors): pointers into the flavor
//! image's mapping + plane byte sizes. wq == null = no window recorded for (woff, fmt).
typedef MoeGpuSliceWindow = tuple<wq : void?; ws : void?; wqb : int64; wsb : int64>

[unused_argument(woff, fmt)]
def private moe_gpu_no_slice_window(woff : int64; fmt : int) : MoeGpuSliceWindow =>
    default<MoeGpuSliceWindow>

var private g_moe_gpu_slice_window = @@moe_gpu_no_slice_window

//! The loader registers its slice-window provider (populated while slicing a flavor image);
//! a GPU tier asks through [[moe_gpu_slice_window]] to import instead of copying.
def public set_moe_gpu_slice_window_fn(f : function<(woff : int64; fmt : int) : MoeGpuSliceWindow>) {
    g_moe_gpu_slice_window = f
}

def public moe_gpu_slice_window(woff : int64; fmt : int) : MoeGpuSliceWindow => invoke(g_moe_gpu_slice_window, woff, fmt)

//! A baked-plan stream gather's place in the image FILE: the path and the absolute byte offsets of its two planes, so a
//! streamed stack is read straight into its pinned memory with no mapping touched. path == "" = no source for (woff, fmt).
typedef MoeGpuStreamSource = tuple<path : string; qoff : int64; qbytes : int64; soff : int64; sbytes : int64>

[unused_argument(woff, fmt)]
def private moe_gpu_no_stream_source(woff : int64; fmt : int) : MoeGpuStreamSource =>
    default<MoeGpuStreamSource>

var private g_moe_gpu_stream_source = @@moe_gpu_no_stream_source

//! The loader registers its stream-source provider (populated while slicing a flavor image), which [[moe_gpu_stream_source]] asks
def public set_moe_gpu_stream_source_fn(f : function<(woff : int64; fmt : int) : MoeGpuStreamSource>) {
    g_moe_gpu_stream_source = f
}

def public moe_gpu_stream_source(woff : int64; fmt : int) : MoeGpuStreamSource => invoke(g_moe_gpu_stream_source, woff, fmt)

//! both loader provider seats hold a registered provider, not their declared default (the home switch's witness)
def public moe_gpu_loader_seats_installed() : bool =>
    !(g_moe_gpu_slice_window == @@moe_gpu_no_slice_window) && !(g_moe_gpu_stream_source == @@moe_gpu_no_stream_source)

//! One expert of a streamed stack as the expert cache holds it: the slot's quant and scale pointers for the host's reads, the
//! slot's buffer handles and offsets for the DMA; `present` false where the expert has no slot (resident or ring)
typedef MoeGpuStreamExpert = tuple<q : uint8 const?; s : uint8 const?; qbuf : uint64; qoff : int64; sbuf : uint64; soff : int64; present : bool>

[unused_argument(woff, fmt, e)]
def private moe_gpu_no_stream_expert(woff : int64; fmt : int; e : int64) : MoeGpuStreamExpert => default<MoeGpuStreamExpert>

[unused_argument(woff, fmt, e)]
def private moe_gpu_no_stream_fetch(woff : int64; fmt : int; e : int64) : bool => false

//! A streamed stack as the expert cache lays it out, for a reader that captures it in the main context and resolves experts
//! on a job lane (a lane holds every global as zero, so no hook is callable there): the resident slots' planes and the slot
//! table (`slot_of[e]`: a resident slot, `STREAM_RING_BASE` + a ring slot, or -1), the ring's planes of the stack's kind
typedef MoeGpuStreamView = tuple<q : uint8 const?; s : uint8 const?; slot_of : int const?; nexp : int64; qlen : int64; slen : int64; qoff : int64; soff : int64; ring_q : uint8 const?; ring_s : uint8 const?; ring_qlen : int64; ring_slen : int64>

//! the page a direct lane read aligns to: a ring slot holds its expert's span widened to it, the expert's bytes `(plane offset + e * plane stride) % STREAM_PAGE` in
let public STREAM_PAGE = 4096l

//! the lane span of expert `e`'s plane at `off` + e * `len`, widened to the page: a direct read lands it whole in one aligned call
//! (an unaligned span goes through the handle's bounce band a piece at a time, three times the cost), and the expert's bytes
//! start `skew` into the slot
def public stream_page_span(off, len, e : int64) : tuple<aoff : int64; alen : int64; skew : int64> {
    let o = off + e * len
    let aoff = o & ~(STREAM_PAGE - 1l)
    return (aoff = aoff, alen = ((o + len + STREAM_PAGE - 1l) & ~(STREAM_PAGE - 1l)) - aoff, skew = o - aoff)
}

let STREAM_RING_BASE = 1 << 30   //! `slot_of` values from here name a ring slot of the expert cache's transient ring

[unused_argument(woff, fmt)]
def private moe_gpu_no_stream_view(woff : int64; fmt : int) : MoeGpuStreamView => default<MoeGpuStreamView>

var private g_moe_gpu_stream_view = @@moe_gpu_no_stream_view

//! the streamed stack at (`woff`, `fmt`) as the cache lays it out; `slot_of` null where none sits there
def public moe_gpu_stream_view(woff : int64; fmt : int) : MoeGpuStreamView => invoke(g_moe_gpu_stream_view, woff, fmt)

def public set_moe_gpu_stream_view_fn(f : function<(woff : int64; fmt : int) : MoeGpuStreamView>) {
    g_moe_gpu_stream_view = f
}

[unused_argument(order)]
def private moe_gpu_no_stream_cache_order(order : array<int>) {}

var private g_moe_gpu_stream_cache_order = @@moe_gpu_no_stream_cache_order

//! the next streamed layers' experts by heat, the hottest first: a partial stack keeps its quota off this list's head; empty puts the id order back
def public moe_gpu_stream_cache_order(order : array<int>) => invoke(g_moe_gpu_stream_cache_order, order)

def public set_moe_gpu_stream_cache_order_fn(f : function<(order : array<int>) : void>) {
    g_moe_gpu_stream_cache_order = f
}

[unused_argument(copies, npool, l, woff1, fmt1)]
def private moe_gpu_no_xf_pool_window(copies : int const?; npool, l, woff1 : int64; fmt1 : int) {}

var private g_moe_gpu_xf_pool_window = @@moe_gpu_no_xf_pool_window

//! the next per-expert window's first `npool` regions sit on layer `l`'s pool: `copies[r]` the expert region `r`'s slot takes off the stack at `woff1` before its bundle, -1 a hit; null puts the stream form back
def public moe_gpu_xf_pool_window(copies : int const?; npool, l, woff1 : int64; fmt1 : int) => invoke(g_moe_gpu_xf_pool_window, copies, npool, l, woff1, fmt1)

def public set_moe_gpu_xf_pool_window_fn(f : function<(copies : int const?; npool, l, woff1 : int64; fmt1 : int) : void>) {
    g_moe_gpu_xf_pool_window = f
}

[unused_argument(on)]
def private moe_gpu_no_mint_dry(on : bool) {}

var private g_moe_gpu_mint_dry = @@moe_gpu_no_mint_dry

//! the live tier's walk run dry for the mint - no pinned stack, no device buffer, no upload; off again before the lane is mapped and the model armed
def public moe_gpu_mint_dry(on : bool) => invoke(g_moe_gpu_mint_dry, on)

def public set_moe_gpu_mint_dry_fn(f : function<(on : bool) : void>) {
    g_moe_gpu_mint_dry = f
}

def private moe_gpu_no_host_bytes : int64 => 0l

var private g_moe_gpu_host_bytes = @@moe_gpu_no_host_bytes

//! the bytes of host-visible buffers the tier holds now (pinned stacks, the ring, staging); 0 with no tier
def public moe_gpu_host_bytes : int64 => invoke(g_moe_gpu_host_bytes)

def public set_moe_gpu_host_bytes_fn(f : function<() : int64>) {
    g_moe_gpu_host_bytes = f
}

def private moe_gpu_no_stream_cache_stats : tuple<fetches : int64; us : int64> => (fetches = 0l, us = 0l)

var private g_moe_gpu_stream_cache_stats = @@moe_gpu_no_stream_cache_stats

//! the expert cache's on-demand reads so far (a plane each) and the time waited on them
def public moe_gpu_stream_cache_stats : tuple<fetches : int64; us : int64> => invoke(g_moe_gpu_stream_cache_stats)

def public set_moe_gpu_stream_cache_stats_fn(f : function<() : tuple<fetches : int64; us : int64>>) {
    g_moe_gpu_stream_cache_stats = f
}

[unused_argument(nexp, quota)]
def private moe_gpu_no_stream_cache_layer(nexp, quota : int64) {}

[unused_argument(slots, path)]
def private moe_gpu_no_stream_cache_ring(slots : int64; path : string) {}

def private moe_gpu_no_stream_ring_release {}

var private g_moe_gpu_stream_expert = @@moe_gpu_no_stream_expert
var private g_moe_gpu_stream_fetch = @@moe_gpu_no_stream_fetch
var private g_moe_gpu_stream_cache_layer = @@moe_gpu_no_stream_cache_layer
var private g_moe_gpu_stream_cache_ring = @@moe_gpu_no_stream_cache_ring
var private g_moe_gpu_stream_ring_release = @@moe_gpu_no_stream_ring_release

//! the expert cache's seats: the expert lookup, the on-demand fetch off the lane, the per-layer quota, the ring and its release
def public set_moe_gpu_stream_cache_fns(expert : function<(woff : int64; fmt : int; e : int64) : MoeGpuStreamExpert>;
                                        fetch : function<(woff : int64; fmt : int; e : int64) : bool>;
                                        layer : function<(nexp, quota : int64) : void>;
                                        ring : function<(slots : int64; path : string) : void>;
                                        release : function<() : void>) {
    g_moe_gpu_stream_expert = expert
    g_moe_gpu_stream_fetch = fetch
    g_moe_gpu_stream_cache_layer = layer
    g_moe_gpu_stream_cache_ring = ring
    g_moe_gpu_stream_ring_release = release
}

//! expert `e` of the streamed stack at (`woff`, `fmt`) as the cache holds it; `present` false with no slot
def public moe_gpu_stream_expert(woff : int64; fmt : int; e : int64) : MoeGpuStreamExpert => invoke(g_moe_gpu_stream_expert, woff, fmt, e)

//! expert `e` of the streamed stack at (`woff`, `fmt`) read off the lane into a ring slot where it has none, the call waiting for the read; true with a slot after
def public moe_gpu_stream_fetch(woff : int64; fmt : int; e : int64) : bool => invoke(g_moe_gpu_stream_fetch, woff, fmt, e)

[unused_argument(woff, fmt, e)]
def private moe_gpu_no_stream_request(woff : int64; fmt : int; e : int64) : bool => false

var private g_moe_gpu_stream_request = @@moe_gpu_no_stream_request
var private g_moe_gpu_stream_ready = @@moe_gpu_no_stream_request

def public set_moe_gpu_stream_request_fns(request : function<(woff : int64; fmt : int; e : int64) : bool>;
                                          ready : function<(woff : int64; fmt : int; e : int64) : bool>) {
    g_moe_gpu_stream_request = request
    g_moe_gpu_stream_ready = ready
}

//! expert `e` of the streamed stack at (`woff`, `fmt`) queued for a reader thread where it has no slot; true where it will have one
def public moe_gpu_stream_request(woff : int64; fmt : int; e : int64) : bool => invoke(g_moe_gpu_stream_request, woff, fmt, e)

//! whether expert `e` of the streamed stack at (`woff`, `fmt`) sits in a slot the window may read now (a queued read landed)
def public moe_gpu_stream_ready(woff : int64; fmt : int; e : int64) : bool => invoke(g_moe_gpu_stream_ready, woff, fmt, e)

//! the next streamed layer's stacks hold `nexp` experts, `quota` resident (0 = every one): set before the layer's upload
def public moe_gpu_stream_cache_layer(nexp, quota : int64) {
    invoke(g_moe_gpu_stream_cache_layer, nexp, quota)
}

//! the transient ring: `slots` experts a plane kind, read off `path` (the lane file)
def public moe_gpu_stream_cache_ring(slots : int64; path : string) {
    invoke(g_moe_gpu_stream_cache_ring, slots, path)
}

//! every ring slot freed: the window or the token that read them is done
def public moe_gpu_stream_ring_release {
    invoke(g_moe_gpu_stream_ring_release)
}

//! The host's rows core over a streamed stack's device-layout planes - the tier's own block decode run on the CPU:
//! y[rb, re) = the rows' dots with one Q8_K activation row (`xq`, a scale a superblock `xs`) over the quant plane `q` and
//! scale plane `s` of `n`-wide rows; `twin` is the per-lane handle `moe_gpu_host_twin` makes for the format in the main context
typedef MoeGpuHostRowsFn = function<(twin : void?; var yp : float?; q : uint8 const?; s : uint8 const?; xq : int8 const?; xs : float const?; n, rb, re : int64) : void>
typedef MoeGpuHostTwinFn = function<(fmt : int) : void?>
typedef MoeGpuHostServesFn = function<(fmt : int) : bool>

[unused_argument(twin, yp, q, s, xq, xs, n, rb, re)]
def private moe_gpu_no_host_rows(twin : void?; var yp : float?; q : uint8 const?; s : uint8 const?; xq : int8 const?; xs : float const?; n, rb, re : int64) {
    panic("dasLLAMA: no host rows core over device planes is installed")
}

[unused_argument(fmt)]
def private moe_gpu_no_host_twin(fmt : int) : void? => null

[unused_argument(fmt)]
def private moe_gpu_no_host_serves(fmt : int) : bool => false

var private g_moe_gpu_host_rows = @@moe_gpu_no_host_rows
var private g_moe_gpu_host_twin = @@moe_gpu_no_host_twin
var private g_moe_gpu_host_serves = @@moe_gpu_no_host_serves
var private g_moe_gpu_host_rows_on = false

def public set_moe_gpu_host_twin_fns(twin : MoeGpuHostTwinFn; rows : MoeGpuHostRowsFn; serves : MoeGpuHostServesFn) {
    g_moe_gpu_host_twin = twin
    g_moe_gpu_host_rows = rows
    g_moe_gpu_host_serves = serves
    g_moe_gpu_host_rows_on = true
}

def public moe_gpu_host_rows_on() : bool => g_moe_gpu_host_rows_on
def public moe_gpu_host_rows_fn() : MoeGpuHostRowsFn => g_moe_gpu_host_rows
def public moe_gpu_host_twin(fmt : int) : void? => invoke(g_moe_gpu_host_twin, fmt)
//! whether the host twin serves the tier's `fmt` (allocates nothing)
def public moe_gpu_host_twin_serves(fmt : int) : bool => invoke(g_moe_gpu_host_serves, fmt)
//! the rows core the twin's `fmt` reads the activation in: Q8_K for a superblock format (a scale a superblock), else Q8_0
def public moe_gpu_host_rows(twin : void?; var yp : float?; q : uint8 const?; s : uint8 const?; xq : int8 const?; xs : float const?; n, rb, re : int64) {
    invoke(g_moe_gpu_host_rows, twin, yp, q, s, xq, xs, n, rb, re)
}

[unused_argument(base, bytes)]
def private moe_gpu_no_unmap_notify(base : void?; bytes : uint64) {}

var private g_moe_gpu_unmap_notify = @@moe_gpu_no_unmap_notify

//! A GPU tier registers this to learn a model's mapping is about to unmap — imported device
//! memory over that mapping must be released FIRST (the Model finalizer invokes it).
def public set_moe_gpu_unmap_notify(f : function<(base : void?; bytes : uint64) : void>) {
    g_moe_gpu_unmap_notify = f
}

def public moe_gpu_unmap_notify(base : void?; bytes : uint64) {
    invoke(g_moe_gpu_unmap_notify, base, bytes)
}

[unused_argument(n, rows, fmt, stream)]
def private moe_gpu_always_accept(n : int64; rows : int64; fmt : int; stream : bool) : bool => true

var private g_moe_gpu_would_accept = @@moe_gpu_always_accept

//! A GPU tier registers its accept arithmetic (no side effects). The slice replay asks through
//! [[moe_gpu_would_accept]] whether a gather the plan lacks is a refusal boundary — the bake
//! never records refused gathers, so the walk's boundary attempt must re-refuse, not diverge.
def public set_moe_gpu_would_accept_fn(f : function<(n : int64; rows : int64; fmt : int; stream : bool) : bool>) {
    g_moe_gpu_would_accept = f
}

def public moe_gpu_would_accept(n : int64; rows : int64; fmt : int; stream : bool) : bool =>
    invoke(g_moe_gpu_would_accept, n, rows, fmt, stream)

def private moe_gpu_no_bake_tag : string => ""

var private g_moe_gpu_bake_tag = @@moe_gpu_no_bake_tag

//! The GPU tier's config-identity tag for the vulkan-flavor image ("" = tier absent/unarmed —
//! no flavor). Everything that shapes the load-time GPU walk must fold in: a config switch
//! must miss the flavor's identity and rebake.
def public set_moe_gpu_bake_tag(f : function<() : string>) {
    g_moe_gpu_bake_tag = f
}

def public moe_gpu_bake_tag : string => invoke(g_moe_gpu_bake_tag)


//! Device-layout bytes one [rows x n] plane of `fmt` occupies (quants + scales). 0 = no tier.
def public moe_gpu_plane_bytes(n, rows : int64; fmt : int) : int64 => invoke(g_moe_gpu_plane_bytes_fn, n, rows, fmt)

def public moe_gpu_tier_installed : bool => g_moe_gpu_installed

let MOE_GPU_LAND_EXPERTS = 128l   //! the streamed slot as a ring: at most this many experts' planes - the chain's bundles in flight, four of its widest

var private g_moe_gpu_stream_ring = false
var private g_moe_gpu_stream_ring_experts = 0l

//! the experts a ring of `n_expert` holds: every expert of a layer under the cap, the cap past it
def public moe_gpu_ring_experts(n_expert : int64) : int64 => clamp(n_expert, 1l, MOE_GPU_LAND_EXPERTS)

//! the streamed slot is the per-expert chain's ring of `experts` experts, not a whole layer's planes: the driver sets it where the
//! chain serves every streamed layer it is about to upload, and clears it otherwise and at the drop
def public set_moe_gpu_stream_ring(on : bool; experts : int64 = 0l) {
    g_moe_gpu_stream_ring = on
    g_moe_gpu_stream_ring_experts = on ? experts : 0l
}

def public moe_gpu_stream_ring() : bool => g_moe_gpu_stream_ring

//! the ring's experts where the ring form is on, 0 otherwise
def public moe_gpu_stream_ring_experts() : int64 => g_moe_gpu_stream_ring_experts

var private g_moe_gpu_stream_need = 0l
var private g_moe_gpu_stream_chain = 0l

//! Loader contract: worst-case streamed-slot bytes of THIS model (2x gate/up + down device
//! planes of the largest expert layer, via moe_gpu_plane_bytes). The tier carves its stream
//! reserve from this instead of a fixed guess; 0 = unknown (tier falls back to its constant).
def public set_moe_gpu_stream_need(bytes : int64; chain : int64 = 0l) {
    g_moe_gpu_stream_need = bytes
    g_moe_gpu_stream_chain = chain
}

def public moe_gpu_stream_need() : int64 => g_moe_gpu_stream_need

//! the bytes of the expert chain's chunk planes at this model's widths, set with the need: a home whose chain sizes its own
//! planes carves them with its slots
def public moe_gpu_stream_chain() : int64 => g_moe_gpu_stream_chain

//! what speculates on the models loaded next, as the resident plan reads it (`set_rdec_spec_plan`)
enum RdecSpec {
    unsaid   //! no ask: a model's own NextN head takes its depth's verify rows, a trunk with no head a block drafter's widest
    none     //! nothing speculates: the load prepares no verify rows
    nextn    //! the model's own NextN head, at its depth
    drafter  //! a block drafter: its round's widest rows, and its device bytes where the ask sized them
}

//! a block drafter's bytes on a discrete home, as the resident plan sets them aside: `fixed` whatever the context - its planes
//! and a pass's rows - and a region's context ring, `ring_base` plus `ring_pos` a position; all 0 = not sized
struct RdecDrafterNeed {
    fixed : int64
    ring_base : int64
    ring_pos : int64
}

var private g_rdec_spec = RdecSpec.unsaid
var private g_rdec_drafter_need = RdecDrafterNeed()
var private g_rdec_drafter_landed = 0l

//! The loads that follow are planned for `spec`; under `RdecSpec.drafter`, `need` is the drafter's device bytes where the caller
//! sized them (`dflash_device_need`)
def public set_rdec_spec_plan(spec : RdecSpec; need : RdecDrafterNeed = RdecDrafterNeed()) {
    g_rdec_spec = spec
    g_rdec_drafter_need = need
}

def public rdec_spec_plan() : RdecSpec => g_rdec_spec

def public rdec_drafter_need() : RdecDrafterNeed => g_rdec_drafter_need

//! the bytes the attached block drafter's arm holds on the device (0 = none attached there): a home whose budget reads the
//! device's free bytes hands them back to a plan that charges the drafter itself
def public set_rdec_drafter_landed(bytes : int64) {
    g_rdec_drafter_landed = bytes
}

def public rdec_drafter_landed() : int64 => g_rdec_drafter_landed

var private g_moe_gpu_dat_need = 0l

def public moe_gpu_dat_need() : int64 => g_moe_gpu_dat_need

//! Live GPU-tier status (the control-page badge).
struct GpuTierStatus {
    backend : string          //!< tier backend name ("vulkan" | "cuda"); "" = no GPU tier installed
    device : string           //!< GPU marketing name ("" until the device is created at first upload)
    supported : bool          //!< tier installed
    reason : string           //!< why not, when ``supported`` is false
    vram_bytes : int64        //!< resident weight bytes on the device
}

def gpu_tier_status_() : GpuTierStatus {
    if (!g_moe_gpu_installed) {
        return GpuTierStatus(reason = "no GPU tier installed")
    }
    return GpuTierStatus(backend = g_moe_gpu_backend, device = invoke(g_moe_gpu_device_report), supported = true,
        vram_bytes = invoke(g_moe_gpu_vram_report))
}

var private g_gpu_cpu_pass_reasons : array<string>
var private g_gpu_cpu_pass_words : array<string>
var private g_gpu_cpu_pass_counts : array<int64>

//! Name the reasons a served GPU path passes a call off the device, in slot order, and zero the counts - the driver that counts them registers as it arms a model.
def public set_gpu_cpu_pass_reasons(reasons, words : array<string>) {
    if (length(reasons) != length(words)) {
        panic("dasLLAMA GPU tier: {length(reasons)} pass reasons registered with {length(words)} texts - one text per reason")
    }
    g_gpu_cpu_pass_reasons := reasons
    g_gpu_cpu_pass_words := words
    g_gpu_cpu_pass_counts |> clear()
    g_gpu_cpu_pass_counts |> resize(length(reasons))
}

//! how many pass reasons the armed driver registered: a test walks them all
def public gpu_cpu_pass_reason_count() : int => length(g_gpu_cpu_pass_reasons)

//! No call has passed yet: the counts are the armed model's, so a drop and every load zero them.
def public reset_gpu_cpu_passes() {
    g_gpu_cpu_pass_counts |> fill(0l)
}

def public note_gpu_cpu_pass(reason_slot : int) {
    if (reason_slot < 0 || reason_slot >= length(g_gpu_cpu_pass_counts)) {
        panic("dasLLAMA GPU tier: pass reason {reason_slot} outside the {length(g_gpu_cpu_pass_counts)} registered - the driver registers its reasons as it arms")
    }
    g_gpu_cpu_pass_counts[reason_slot]++
}

//! Calls the served GPU path did not serve since the model armed (each failed by name), one row per reason that fired - an empty answer is the device serving every call.
def gpu_cpu_passes_() : array<tuple<reason : string; words : string; count : int64>> =>
    <- [for (r, w, n in g_gpu_cpu_pass_reasons, g_gpu_cpu_pass_words, g_gpu_cpu_pass_counts); (reason = r, words = w, count = n); where n > 0l]

//! Upload one weight stack ([rows x n] at woff) as the GPU tier's row-major planes — q8 (fmt 0):
//! int8 quants + f16 scales; native K-quant (k4/k5/k6): superblock payloads + decoded scale rows.
//! stream = pinned host mirror for DMA streaming vs resident VRAM; false = tier absent/budget hit.
def public moe_gpu_upload_stack(wq : array<uint8> | #; ws : array<uint8> | #; woff : int64; n, rows : int64; fmt : int; stream : bool = false) : bool {
    if (!g_moe_gpu_installed) {
        return false
    }
    // empty planes hand the tier null: the slice replay's refusal-boundary serve is empty on
    // purpose (the tier refuses on arithmetic, no bytes read)
    var wqp : uint8 const?
    if (!empty(wq)) {
        wqp = unsafe(addr<uint8 const?>(wq[0]))
    }
    var wsp : uint8 const?
    if (!empty(ws)) {
        wsp = unsafe(addr<uint8 const?>(ws[0]))
    }
    return invoke(g_moe_gpu_upload, wqp, wsp, woff, n, rows, fmt, stream)
}

//! The routed experts' f16-fed chain with the device combine: `x` is the window's normed activation rows
//! (npos x n, f32) - no quant image, no CPU gather; the tier gathers by `inv` device-side.
//! Ask moe_gpu_ffn_xf_ok first: the seat serves only the formats its chain admits.
def public matmul_moe_gpu_ffn_combined_xf(var gout : array<float>; offs1 : array<int64>; offs3 : array<int64>; offs2 : array<int64>;
                                          nregions : int64; x : array<float>; w : array<float>; inv : array<uint>;
                                          n, nfe, nrows, npos : int64; f1, f3, f2 : int; is_gelu : bool) {
    unsafe {
        invoke(g_moe_gpu_ffn_xf, addr(gout[0]),
            addr<int64 const?>(offs1[0]), addr<int64 const?>(offs3[0]), addr<int64 const?>(offs2[0]), nregions,
            addr<float const?>(x[0]), addr<float const?>(w[0]), addr<uint const?>(inv[0]),
            n, nfe, nrows, npos, f1, f3, f2, is_gelu)
    }
}

//! The async form of matmul_moe_gpu_ffn_combined_xf: submit the chain over the FIRST `nregions`
//! triples of the offs arrays and return; the CPU serves whatever it keeps meanwhile, then
//! matmul_moe_gpu_ffn_combined_xf_join collects the combined rows. Bound by moe_gpu_ffn_xf_async_rows.
def public matmul_moe_gpu_ffn_combined_xf_begin(offs1 : array<int64>; offs3 : array<int64>; offs2 : array<int64>;
                                                nregions : int64; x : array<float>; w : array<float>; inv : array<uint>;
                                                n, nfe, nrows, npos : int64; f1, f3, f2 : int; is_gelu : bool) {
    unsafe {
        invoke(g_moe_gpu_ffn_xf_begin,
            addr<int64 const?>(offs1[0]), addr<int64 const?>(offs3[0]), addr<int64 const?>(offs2[0]), nregions,
            addr<float const?>(x[0]), addr<float const?>(w[0]), addr<uint const?>(inv[0]),
            n, nfe, nrows, npos, f1, f3, f2, is_gelu)
    }
}

def public matmul_moe_gpu_ffn_combined_xf_join(var gout : array<float>) {
    invoke(g_moe_gpu_ffn_xf_join, unsafe(addr(gout[0])))
}

//! the meet form's open: false where the layer does not stream (the caller takes another form)
def public matmul_moe_gpu_ffn_combined_xf_open(offs1 : array<int64>; offs3 : array<int64>; offs2 : array<int64>;
                                               nregions : int64; x : array<float>; w : array<float>; inv : array<uint>;
                                               n, nfe, nrows, npos : int64; f1, f3, f2 : int; is_gelu : bool) : bool {
    unsafe {
        return invoke(g_moe_gpu_ffn_xf_open,
            addr<int64 const?>(offs1[0]), addr<int64 const?>(offs3[0]), addr<int64 const?>(offs2[0]), nregions,
            addr<float const?>(x[0]), addr<float const?>(w[0]), addr<uint const?>(inv[0]),
            n, nfe, nrows, npos, f1, f3, f2, is_gelu)
    }
}

//! regions [r_lo, r_hi) of the opened window to the device as one bundle; without `wait` false means the ring is full - ask again later
def public matmul_moe_gpu_ffn_combined_xf_push(r_lo, r_hi : int64; wait : bool) : bool => invoke(g_moe_gpu_ffn_xf_push, r_lo, r_hi, wait)

//! the end of the bundle starting at region `r_lo`, at most `r_max`: what one command of the chain takes
def public matmul_moe_gpu_ffn_combined_xf_bundle(r_lo, r_max : int64) : int64 => invoke(g_moe_gpu_ffn_xf_bundle, r_lo, r_max)

def public matmul_moe_gpu_ffn_combined_xf_close {
    invoke(g_moe_gpu_ffn_xf_close)
}

def public moe_gpu_drop_stacks(n : int; stream : bool) {
    invoke(g_moe_gpu_drop, n, stream)
}

//! A kernel's emitted payload - shader text, or SPIR-V words - written as `file` under `dir`, the directory a dump
//! knob names; nothing where the knob is unset. `knob` is the knob's name in the line this logs. False where the
//! file could not be written.
def public kernel_dump_save(dir, file, knob : string; payload) : bool {
    return true if (empty(dir))
    let path = path_join(dir, file)
    var ok = false
    fopen(path, "wb") $(f) {
        if (f != null) {
            f |> fwrite(payload)
            ok = true
        }
    }
    to_log(ok ? LOG_INFO : LOG_WARNING, "dasLLAMA: {knob} {ok ? "wrote" : "could not write"} {path}\n")
    return ok
}

//! the seats a home's entry declares by value, back to their declared defaults (`set_gpu_home`); the function seats are
//! `gpu_home_reset_fn_slots`'s, every `= @@fn` global of this module. `REVIEW.das`'s home-switch gate holds this list to the
//! `*_installed` flags the module declares
def private gpu_home_reset_flags {
    g_moe_gpu_backend = ""
    g_rdec_installed = false
    g_rdec_dn_installed = false
    g_rdec_site_feeds = false
    g_rdec_kv_ring = true
    g_rdec_kv_share = true
    g_rdec_bias_installed = false
    g_rdec_sinks_installed = false
    g_rdec_moe_installed = false
    g_rdec_hc_installed = false
    g_rdec_hc_fmt_ok = @@rdec_no_hc_fmt
    g_rdec_set_hc_fmts = @@rdec_no_hc_fmts
    g_rdec_hc_whole = false
    g_rdec_hc_emb_gather = false
    g_rdec_qsa_installed = false
    g_rdec_qsa_by_setting = false
    g_rdec_qsa_block_codecs = false
    g_rdec_kv_shadow = false
    g_rdec_nvfp4_kv = false
    g_rdec_dn_state_f16 = false
    g_rdec_hot_installed = false
    g_moe_gpu_streams = false
    g_rdec_regions_installed = false
    g_rdec_prefill_ids_installed = false
    g_rdec_prefill_side_ids_installed = false
    g_rdec_prefill_segs_installed = false
    g_rdec_prefill_hc_segs_installed = false
    g_rdec_carry_installed = false
    g_rdec_block_caps_installed = false
    g_rdec_draft_installed = false
    g_rdec_verify_installed = false
    g_rdec_verify_plain = false
    g_rdec_logits_rows_installed = false
    g_rdec_held_drafts_installed = false
    g_rdec_rollback_installed = false
    g_rdec_token_seq_installed = false
    g_rdec_chain_charged = false
    g_rdec_dn_snaps_installed = false
    g_rdec_head_warm_installed = false
    g_rdec_hidden_installed = false
    g_rdec_ple_installed = false
    g_moe_gpu_host_rows_on = false
}

[init, boot_restore]
def private restore_gpu_tier_fn_defaults {}

[seat_reset]
def private gpu_home_reset_fn_slots {}
