options gen2
options indenting = 4
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
options disable_auto_inline

module dasllama_vulkan_classes shared public

require dasllama/dasllama_lint public
require spirv/spirv_shader
require vulkan
require vulkan/vulkan_boost
require dasllama/dasllama_vulkan_common
require dasllama/dasllama_vulkan_dispatch
require dasllama/dasllama_env   // vk_alt_pinned
require dasllama/dasllama_kqformat
require dasllama/dasllama_kv_dtype   // KVDtype: the K/V mirror codec the stamp picks key on
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_rail   // RailBuf
require dasllama/dasllama_gemm_schema   // dev_rows_bytes: the knee race's q8 planes
require dasllama/dasllama_gpu_knee   // the short window's knee race: the rung loop, the pricing and the knob it sets
require dasllama/dasllama_gpu_tier   // sel_lane_val and the SEL_* landing layout the classifier tail's kernels share with the host
require dasllama/dasllama_gpu_kernels_common public
require dasllama/dasllama_gpu_kernels_discrete public
require dasllama/dasllama_math
require daslib/templates   // [template]: the per-32 decode's compile-time format tag
require daslib/typemacro_boost  // [template_struct_instance] — the KV-codec kernel templates
require daslib/math_bits   // uint_bits_to_float: the KHR tile's f32 store bounce read back through its uint staging array
require daslib/enum_trait   // kq_gemv_fmts walks the enum
require daslib/strings_boost
require math

//! the flash tiles' head gates - the pre-flight and the window chain pick from these predicates over their arguments alone
//! the head sizes a flash tile is stamped at
def fa_head_ok(hs : int64) : bool => hs == 64l || hs == 128l || hs == 256l || hs == 512l

//! the KHR flash tile serves what the cm2 tile serves but the head of 96 (its lane map walks the head in 64-wide halves)
def fa_khr_serves(hs : int64; cap : float; gated : bool) : bool => hs != 96l && fa_cm2_serves(hs, cap, gated)

//! the cm2 flash tile serves a head of 64, 96, 128, 256 or 512, gated at 256 alone, the softcap at an ungated 256 alone
def fa_cm2_serves(hs : int64; cap : float; gated : bool) : bool
    => (fa_head_ok(hs) || hs == 96l) && (!gated || hs == 256l) && (cap == 0.0 || (hs == 256l && !gated))

// ===== add + rmsnorm =====

[vk_dispatch(name = "cls_ar", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArAddRms : ArBase {
    override OUT_F32 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_body()
    }
}

//! `ClsArAddRms` off `ArBase` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_s", wg_twin_of = "cls_ar", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArAddRmsS : ArBase {
    override OUT_F32 = true
    override ROW_CAP = 8064u

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_body()
    }
}

[vk_dispatch(name = "cls_ar_rq_b", grid = "nrows", params = "nrows : int64")]
class ClsArAddRmsRqB : ArRqBase {
    [spirv_kernel(local_size_x = 256, name = "cls_ar_rq_b_spv")]
    def run {
        rq_b_body()
    }
}

//! `ClsArAddRmsRqB` off `ArRqBase` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_rq_b_s", wg_twin_of = "cls_ar_rq_b", grid = "nrows", params = "nrows : int64")]
class ClsArAddRmsRqBS : ArRqBase {
    override ROW_CAP = 8064u

    [spirv_kernel(local_size_x = 256, name = "cls_ar_rq_b_s_spv")]
    def run {
        rq_b_body()
    }
}
[vk_dispatch(name = "cls_ar_rqx", grid = "wgs", params = "wgs : int64")]
class ArAddRmsRqX : ArRqT {
    override STOREX = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_rq_body()
    }
}

//! `ArAddRmsRqX` off `ArRqT` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_rqx_s", wg_twin_of = "cls_ar_rqx", grid = "wgs", params = "wgs : int64")]
class ArAddRmsRqXS : ArRqT {
    override ROW_CAP = 8064u
    override STOREX = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_rq_body()
    }
}

[vk_dispatch(name = "cls_ar_rqk", grid = "wgs", params = "wgs : int64")]
class ArAddRmsRqK : ArRqT {
    override KBLK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_rq_body()
    }
}

//! `ArAddRmsRqK` off `ArRqT` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_rqk_s", wg_twin_of = "cls_ar_rqk", grid = "wgs", params = "wgs : int64")]
class ArAddRmsRqKS : ArRqT {
    override ROW_CAP = 8064u
    override KBLK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_rq_body()
    }
}

[vk_dispatch(name = "cls_ar_rqkx", grid = "wgs", params = "wgs : int64")]
class ArAddRmsRqKX : ArRqT {
    override KBLK = true
    override STOREX = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_rq_body()
    }
}

//! `ArAddRmsRqKX` off `ArRqT` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_rqkx_s", wg_twin_of = "cls_ar_rqkx", grid = "wgs", params = "wgs : int64")]
class ArAddRmsRqKXS : ArRqT {
    override ROW_CAP = 8064u
    override KBLK = true
    override STOREX = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_rq_body()
    }
}
[vk_dispatch(name = "cls_ar_comb", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArComb : ArCombBase {
    override OUT_F32 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_body()
    }
}

//! `ClsArComb` off `ArCombBase` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_comb_s", wg_twin_of = "cls_ar_comb", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombS : ArCombBase {
    override ROW_CAP = 8064u
    override OUT_F32 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_body()
    }
}

//! the plain combine's quantizing twin (`ClsArCombG4Rq`'s form): the normed row into Q8_0 blocks at the combine's free bindings, so no requant dispatch follows
[vk_dispatch(name = "cls_ar_comb_rq", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombRq : ArCombBase {
    override OUT_Q8 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_body()
    }
}

//! `ClsArCombRq` off `ArCombBase` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_comb_rq_s", wg_twin_of = "cls_ar_comb_rq", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombRqS : ArCombBase {
    override ROW_CAP = 8064u
    override OUT_Q8 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_body()
    }
}

[vk_dispatch(name = "cls_ar_comb_f16_b", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombF16B : ArCombBase {
    override OUT_F16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_body()
    }
}

//! `ClsArCombF16B` off `ArCombBase` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_comb_f16_b_s", wg_twin_of = "cls_ar_comb_f16_b", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombF16BS : ArCombBase {
    override ROW_CAP = 8064u
    override OUT_F16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_body()
    }
}
//! off `ArBase`, the `cls_ar_comb*` siblings' shell: the four-reduce step over the slot map's routed rows and the dense row, its next norm as floats
[vk_dispatch(name = "cls_ar_comb_g4", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombG4 : ArCombG4T {
    override OUT_F32 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        comb_g4_body()
    }
}

//! `ClsArCombG4` off `ArCombG4T` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_comb_g4_s", wg_twin_of = "cls_ar_comb_g4", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombG4S : ArCombG4T {
    override ROW_CAP = 8064u
    override OUT_F32 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        comb_g4_body()
    }
}

//! off `ArBase`, the `cls_ar_comb*` siblings' shell: the four-reduce step over the slot map's routed rows and the dense row, its next norm as f16
[vk_dispatch(name = "cls_ar_comb_g4_f16_b", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombG4F16B : ArCombG4T {
    override OUT_F16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        comb_g4_body()
    }
}

//! `ClsArCombG4F16B` off `ArCombG4T` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_comb_g4_f16_b_s", wg_twin_of = "cls_ar_comb_g4_f16_b", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombG4F16BS : ArCombG4T {
    override ROW_CAP = 8064u
    override OUT_F16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        comb_g4_body()
    }
}

//! off `ArBase`, the `cls_ar_comb*` siblings' shell: the four-reduce step over the slot map's routed rows and the dense row, its next norm in Q8_0 blocks
[vk_dispatch(name = "cls_ar_comb_g4_rq", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombG4Rq : ArCombG4T {
    override OUT_Q8 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        comb_g4_body()
    }
}

//! `ClsArCombG4Rq` off `ArCombG4T` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_comb_g4_rq_s", wg_twin_of = "cls_ar_comb_g4_rq", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArCombG4RqS : ArCombG4T {
    override ROW_CAP = 8064u
    override OUT_Q8 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        comb_g4_body()
    }
}

[vk_dispatch(name = "cls_ar_f16_b", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArAddRmsF16B : ArBase {
    override OUT_F16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_body()
    }
}

//! `ClsArAddRmsF16B` off `ArBase` on the small slab: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "cls_ar_f16_b_s", wg_twin_of = "cls_ar_f16_b", kernel = "run", grid = "nrows", params = "nrows : int64")]
class ClsArAddRmsF16BS : ArBase {
    override ROW_CAP = 8064u
    override OUT_F16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        ar_body()
    }
}
[vk_dispatch(name = "cls_dn_rq", kernel = "run", family = "rq_cls", grid = "wgs", params = "wgs : int64")]
class DnRequant : RqPlainT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        rq_body()
    }
}

[vk_dispatch(name = "cls_q8k_rq", kernel = "run", family = "rq_cls", grid = "wgs", params = "wgs : int64")]
class Q8kRequant : RqPlainT {
    override KBLK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        rq_body()
    }
}

//! the requant of `elems` floats from element `inbase` of a `rq_cls` set into the feed a plane reads: Q8_K superblocks where
//! `kq` (a `kq_sb` format), Q8_0 blocks otherwise - the one spelling of the pair every host requant site records
def rq_enc(raw : VkCommandBuffer; var h : VkHaz; var rq_set : VkDescriptorSet; kq : bool; inbase, elems : int64) {
    var pcr = RqArgs(inbase = uint(inbase), nblk = uint(elems / kq_unit(kq)))
    if (kq) {
        enc_cls_q8k_rq(raw, h, rq_set, pcr, rq_wgs(kq, elems))
    } else {
        enc_cls_dn_rq(raw, h, rq_set, pcr, rq_wgs(kq, elems))
    }
}

//! the same from element 0 into the feed of a plane in format `fmt` (the decode's per-plane sites)
def rq_enc(raw : VkCommandBuffer; var h : VkHaz; var rq_set : VkDescriptorSet; fmt : int; elems : int64) {
    rq_enc(raw, h, rq_set, kq_sb(fmt), 0l, elems)
}

//! the activation + requant of `elems` gate/up floats into the feed the down plane reads (`pca` carries the site's act code
//! and its offsets; its block count is set here): Q8_K where `kq`, Q8_0 otherwise - the one spelling of the pair
def actrq_enc(raw : VkCommandBuffer; var h : VkHaz; var act_set : VkDescriptorSet; kq : bool; var pca : ActArgs; elems : int64) {
    pca.nblk = uint(elems / kq_unit(kq))
    if (kq) {
        enc_q8k_actrq_cls(raw, h, act_set, pca, rq_wgs(kq, elems))
    } else {
        enc_q8_actrq_cls(raw, h, act_set, pca, rq_wgs(kq, elems))
    }
}

// ===== act + requant (the FFN mid-chain elementwise family) =====

[vk_dispatch(name = "q8_actrq_cls", kernel = "run", family = "actrq_cls", grid = "wgs", params = "wgs : int64")]
class Q8ActRq : ActRqT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        rq_body()
    }
}

//! the biased twin of the fused act + Q8_0 requant (`ActRqBT`: the picks' gate and up bias rows join before the activation)
[vk_dispatch(name = "q8_actrq_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q8ActRqB : ActRqBT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        rq_body()
    }
}

// the Q8_K twin: one subgroup per 256-weight superblock, whole-subgroup 5-shuffle amax
[vk_dispatch(name = "q8k_actrq_cls", kernel = "run", family = "actrq_cls", grid = "wgs", params = "wgs : int64")]
class Q8kActRq : ActRqT {
    override KBLK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        rq_body()
    }
}

[vk_dispatch(name = "actf16_cls", grid = "wgs", params = "wgs : int64")]
class ActF16 : ActF16T {
    [spirv_kernel(local_size_x = 256)]
    def run {
        actf16_body()
    }
}

[vk_dispatch(name = "actf16_b_cls", grid = "wgs", params = "wgs : int64")]
class ActF16B : ActF16T {
    override BIASED = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        actf16_body()
    }
}

//! the per-layer-embedding branch's act as floats, the f32 projection's x, on the template both homes stamp (`GkPleAct`): out of
//! place, an element a thread
[vk_dispatch(name = "ple_act_f32_cls", grid = "wgs", params = "wgs : int64")]
class PleActF32 : GkPleAct {
    override OUT = true

    [spirv_kernel(local_size_x = 256), arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#gpu-kernel-pairs")]
    def run {
        act_elem(gl_GlobalInvocationID.x)
    }
}

//! the E-series pre-step's finish on the template both homes stamp (`GkPleFinish`): a workgroup a slice, the projection rows
//! arriving scaled (the router GEMV's `YSCALE`, the window's scaled f16 rows)
[vk_dispatch(name = "ple_finish_cls", grid = "nslices", params = "nslices : int64")]
class PleFinish : GkPleFinish {
    [spirv_kernel(local_size_x = 256)]
    def run {
        finish_slice(gl_WorkGroupID.x)
    }
}

[vk_dispatch(name = "emb_gather_cls", grid = "wgs", params = "wgs : int64")]
class EmbGather : EmbGatherT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        emb_body()
    }
}

//! the classifier tail's epilogue on the template both homes stamp (`GkClsEpilogue`), an invocation a logit
[vk_dispatch(name = "cls_epi", grid = "wgs", params = "wgs : int64")]
class ClsEpilogue : GkClsEpilogue {
    [spirv_kernel(local_size_x = 256, name = "cls_epi_spv")]
    def run {
        epi_body()
    }
}

[vk_dispatch(name = "cls_argmax_part", grid = "wgs", params = "wgs : int64")]
class ClsArgmaxPart : ClsArgmaxPartT {
    [spirv_kernel(local_size_x = 256, name = "cls_argmax_part_spv")]
    def run {
        part_body()
    }
}

[vk_dispatch(name = "cls_argmax_fin", grid = "rows", params = "rows : int64")]
class ClsArgmaxFin : ClsArgmaxFinT {
    [spirv_kernel(local_size_x = 256, name = "cls_argmax_fin_spv")]
    def run {
        fin_body()
    }
}

//! the selection kernel's twins of the host's `SEL_*` landing layout (`dasllama_gpu_tier.das`): the SPIR-V emitter reads a
//! `uint` literal `let` alone, so the kernel spells them again and the driver's arm verifies the two sets agree (`vk_rdec_prepare`)
let CLS_SELECT_K = 1024u        //! SEL_K: the survivors a row lands - every logit at or above the K-th largest, ties kept, the host sampler's candidate cap
let CLS_SELECT_RECENT = 128u    //! SEL_RECENT: the recent-window ids a row's sampler words carry, whose logits land beside the survivors for the penalties
let CLS_SEL_WORDS = 132u        //! SEL_WORDS: one row's sampler words
let CLS_SEL_HDR = 4u            //! SEL_HDR: one row's landed header words
let CLS_SEL_ASK_TEMP = 0u       //! SEL_ASK_TEMP
let CLS_SEL_ASK_COUNT = 1u      //! SEL_ASK_COUNT
let CLS_SEL_ASK_IDS = 4u        //! SEL_ASK_IDS
let CLS_SEL_HDR_COUNT = 0u      //! SEL_HDR_COUNT
let CLS_SEL_HDR_OVERFLOW = 1u   //! SEL_HDR_OVERFLOW
let CLS_SEL_HDR_MAX = 2u        //! SEL_HDR_MAX
let CLS_SEL_HDR_DEN = 3u        //! SEL_HDR_DEN
let CLS_SELECT_WG = 1024u       //! the selection's threads a row: a 262144-wide row is 256 strided loads a thread, and 32 warps hide their latency

//! whether the kernel's twins and the host's `SEL_*` layout agree - the driver's arm verifies it before the first ask
def cls_sel_layout_agrees : bool {
    let sizes = int64(CLS_SEL_WORDS) == SEL_WORDS && int64(CLS_SEL_HDR) == SEL_HDR && int64(CLS_SELECT_RECENT) == SEL_RECENT && int64(CLS_SELECT_K) == SEL_K
    let ask = int64(CLS_SEL_ASK_TEMP) == SEL_ASK_TEMP && int64(CLS_SEL_ASK_COUNT) == SEL_ASK_COUNT && int64(CLS_SEL_ASK_IDS) == SEL_ASK_IDS
    let hdr = int64(CLS_SEL_HDR_COUNT) == SEL_HDR_COUNT && int64(CLS_SEL_HDR_OVERFLOW) == SEL_HDR_OVERFLOW && int64(CLS_SEL_HDR_MAX) == SEL_HDR_MAX && int64(CLS_SEL_HDR_DEN) == SEL_HDR_DEN
    return sizes && ask && hdr
}

//! the classifier tail's selection on the template both homes stamp (`GkClsSelect`), a workgroup of 1024 threads a row
[vk_dispatch(name = "cls_select", grid = "rows", params = "rows : int64")]
class ClsSelect : GkClsSelect {
    [spirv_kernel(local_size_x = 1024, name = "cls_select_spv")]
    def run {
        select_row()
    }
}

// ===== the MoE combine =====

//! the routed fold off half-float down rows (`MoeFold16T`), one workgroup a position
[vk_dispatch(name = "moe_fold16_cls", grid = "npos", params = "npos : int64")]
class MoeFold16 : MoeFold16T {
    [spirv_kernel(local_size_x = 64, name = "moe_fold16_cls_spv", precise = true)]
    def run {
        moe_fold16_body()
    }
}

//! the routed combine on the template both homes stamp (`GkMoeCombine`), one workgroup a position over its row; chunk-spanning
//! positions accumulate
[vk_dispatch(name = "combine_cls", grid = "npos", params = "npos : int64")]
class MoeCombine : GkMoeCombine {
    [spirv_kernel(local_size_x = 256, name = "combine_cls_spv")]
    def run {
        comb_body()
    }
}

//! GkMoeCombine's by-row form for the per-expert chain: one workgroup a window row, its weighted down row added onto its
//! position's accumulated row (the chain zeroes the accumulator at its first expert)
[vk_dispatch(name = "combine_row_cls", grid = "rows", params = "rows : int64")]
class MoeCombineRow : GkMoeCombine {
    override GATHERED = false
    override BYROW = true

    [spirv_kernel(local_size_x = 256, name = "combine_row_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
    def run {
        comb_body()
    }
}

//! the router GEMV over the f32 rows (`RouterGemvT`, the template both discrete homes stamp)
[vk_dispatch(name = "router_gemv_cls", grid = "ne", params = "ne : int64")]
class RouterGemv : RouterGemvT {
    typedef KT = float
    typedef XT = float

    [spirv_kernel(local_size_x = 256), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
    def run {
        router_body()
    }
}

//! the router GEMV (`RouterGemvT`) over the f16 rows read as f16 pairs, one word a step (the E-series pre-step's projection,
//! the image's rows on the device)
[vk_dispatch(name = "router_gemv_f16_cls", grid = "ne", params = "ne : int64")]
class RouterGemvF16 : RouterGemvT {
    typedef KT = uint
    typedef XT = float
    override VW = 2u

    [spirv_kernel(local_size_x = 256)]
    def run {
        router_body()
    }
}

//! the router GEMV stamp (`RouterGemvT` over the template both homes stamp, `GkRouterGemv`) over the f16 rows a halfword a lane,
//! for an odd dim or base: a row then starts mid-word, off the pairs' word grid
[vk_dispatch(name = "router_gemv_f16_hw_cls", grid = "ne", params = "ne : int64")]
class RouterGemvF16Hw : RouterGemvT {
    typedef KT = uint16
    typedef XT = float
    override F16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        router_body()
    }
}

//! a routed layer's router GEMV (`RouterGemvT`): the lane's f16 rows read as pairs, x rounded to a half as the window feeds it
[vk_dispatch(name = "router_gemv_half_cls", grid = "ne", params = "ne : int64")]
class RouterGemvHalf : RouterGemvT {
    typedef KT = uint
    typedef XT = float
    override VW = 2u
    override XHALF = true

    [spirv_kernel(local_size_x = 256), arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token")]
    def run {
        router_body()
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-col-tiles")]
def router_half_enc_cols(raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GkRouterArgs; ne : int64) {
    each_col_tile(pc, max(pc.ncols, 1u), GEMV_COL_TILE) $ {
        enc_router_gemv_half_cls(raw, h, set_, pc, ne)
    }
}

//! the router GEMV over `pc.ncols` columns (0 or 1 = one row), past `GEMV_COL_TILE` in tiles of that many, each tile's `col0` its first
//! column; `f16` the f16 rows' stamp (`hw` its halfword walk), else the f32 rows'
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-col-tiles")]
def router_enc_cols(f16 : bool; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GkRouterArgs; ne : int64; hw : bool = false) {
    each_col_tile(pc, max(pc.ncols, 1u), GEMV_COL_TILE) $ {
        if (f16 && hw) {
            enc_router_gemv_f16_hw_cls(raw, h, set_, pc, ne)
        } elif (f16) {
            enc_router_gemv_f16_cls(raw, h, set_, pc, ne)
        } else {
            enc_router_gemv_cls(raw, h, set_, pc, ne)
        }
    }
}

//! the f32 beta/alpha tile GEMM of the window over the f32 normed rows (`DnBaGemmT`, the template both discrete homes stamp)
[vk_dispatch(name = "dn_ba_cls", grid = "wgs", params = "wgs : int64")]
class DnBaGemm : DnBaGemmT {
    typedef XT = float

    [spirv_kernel(local_size_x = 256, name = "dn_ba_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
    def run {
        dn_ba_body()
    }
}

//! a row a workgroup: the decode's per-row select with its slot records (`META`), or the window's picks alone - the shared
//! `TopKRecords` under this home's kernel
[ |> template_struct_instance]
class template TopKRowsT : TopKRecords {
    [spirv_kernel(local_size_x = 256), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command"),
     arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#vk-prefill-moe-block")]
    def run {
        row_picks(gl_WorkGroupID.x)
    }
}

//! the decode's select with its slot records, one logit a thread to 256 experts (`TopKRecords`)
[vk_dispatch(name = "topk_n_cls", grid = "npos", params = "npos : int64")]
class TopKN : TopKRowsT {}

//! ... two logits a thread past 256 experts (`TopKRecords`)
[vk_dispatch(name = "topk_n2_cls", kernel = "run", family = "topk_n_cls", grid = "npos", params = "npos : int64")]
class TopKN2 : TopKRowsT {
    override DEPTH = 2
}

//! the window's select, the picks and weights alone (`TopKRecords`)
[vk_dispatch(name = "topk_rows_cls", grid = "npos", params = "npos : int64")]
class TopKRows : TopKRowsT {
    override META = false
}

//! ... two logits a thread past 256 experts (`TopKRecords`)
[vk_dispatch(name = "topk_rows2_cls", kernel = "run", family = "topk_rows_cls", grid = "npos", params = "npos : int64")]
class TopKRows2 : TopKRowsT {
    override META = false
    override DEPTH = 2
}

//! the decode's per-row select over `ne` experts on the stamp its depth names (`topk_n_cls`' one set serves both)
def topk_n_ensure(ne : int64) : bool => topk_depth(ne) > 1 ? ensure_topk_n2_cls() : ensure_topk_n_cls()

def topk_n_enc(ne : int64; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GkTopKArgs; npos : int64) {
    if (topk_depth(ne) > 1) {
        enc_topk_n2_cls(raw, h, set_, pc, npos)
    } else {
        enc_topk_n_cls(raw, h, set_, pc, npos)
    }
}

//! the window's per-row select over `ne` experts, the same way (`topk_rows_cls`' one set)
def topk_rows_ensure(ne : int64) : bool => topk_depth(ne) > 1 ? ensure_topk_rows2_cls() : ensure_topk_rows_cls()

def topk_rows_enc(ne : int64; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GkTopKArgs; npos : int64) {
    if (topk_depth(ne) > 1) {
        enc_topk_rows2_cls(raw, h, set_, pc, npos)
    } else {
        enc_topk_rows_cls(raw, h, set_, pc, npos)
    }
}

//! the window's router GEMM on the template both homes stamp (`RouterGemmT`)
[vk_dispatch(name = "router_gemm_cls", grid = "wgs", params = "wgs : int64")]
class RouterGemm : RouterGemmT {
    typedef WT = float4

    [spirv_kernel(local_size_x = 256, name = "router_gemm_cls_spv")]
    def run {
        router_gemm_body()
    }
}

//! a routed layer's window router (`RouterGemmT`): the lane's f16 rows under a half x, where no f16 tile serves the window
[vk_dispatch(name = "router_gemm_half_cls", grid = "wgs", params = "wgs : int64")]
class RouterGemmHalf : RouterGemmT {
    typedef WT = uint
    override HALFW = true
    override XHALF = true

    [spirv_kernel(local_size_x = 256, name = "router_gemm_half_cls_spv")]
    def run {
        router_gemm_body()
    }
}

def router_gemm_half_enc(raw : VkCommandBuffer; var h : VkHaz; var rset : VkDescriptorSet; npos, ne, dim, woff : int64) {
    var pc = RouterGemmArgs(npos = uint(npos), ne = uint(ne), dim = uint(dim), woff = uint(woff))
    enc_router_gemm_half_cls(raw, h, rset, pc, router_gemm_wgs(npos, ne))
}

//! npos rows of ne router logits at a row stride of ne, over the router rows at woff: one workgroup per 64 rows x 32 router rows
def router_gemm_enc(raw : VkCommandBuffer; var h : VkHaz; var rset : VkDescriptorSet; npos, ne, dim, woff : int64) {
    var pc = RouterGemmArgs(npos = uint(npos), ne = uint(ne), dim = uint(dim), woff = uint(woff))
    enc_router_gemm_cls(raw, h, rset, pc, router_gemm_wgs(npos, ne))
}

let CM2_TC_E = -1l        //! the class ladders' `tc` key for the expert schedule's e column: a sentinel no column width can be (the dense m stamp already keys by its 128 rows)

[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#khr-mm-kq-tile")]
def khr_cls_ensure(fmt : int) : bool {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's stamp
    var r = false
    kq_tile_stamp(fmt) <| $() {
        r = tile_ensure_khr_cls()
    }
    return r
}

[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#khr-mm-kq-tile")]
def khr_cls_set(fmt : int; bufs : uint64 const[5]; sizes : int64 const[5]; gbits : uint const[5]) : VkDescriptorSet {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's stamp
    var r : VkDescriptorSet
    kq_tile_stamp(fmt) <| $() {
        r = tile_set_khr_cls(bufs, sizes, gbits)
    }
    return r
}

[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#khr-mm-kq-tile")]
def khr_cls_enc(fmt : int; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; groups : int64) {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's stamp
    kq_tile_stamp(fmt) <| $() {
        tile_enc_khr_cls(raw, h, s, pc, groups)
    }
}

def private cm2_require_s_column(fmt : int; tc : int64) {
    if (tc != 32l) {
        panic("vk classes: an expert-only plane ({kq_fmt_of_slot(fmt)}) reached a dense tile column - its one cm2 stamp is the s tile")
    }
}

let private CM2_TILE_TAILS = "khr_cls cm2e_cls cm2l_cls cm2m_cls cm2s_cls"   //! the cm2 class ladders' tiles, by `cm2_tile_tail`
//! the (format, tile) pairs no stamp serves: mx4 is an expert-only form with no dense plane, so no dense l or m column
let private CM2_TILE_NONE = "mx4/cm2l_cls mx4/cm2m_cls"

//! the tile a cm2 class pick takes, its ordinal in CM2_TILE_TAILS: the KHR tile on a KHR-mode card, the e column for the expert
//! schedule's m pieces, the s column on an expert-only plane, else the dense column of `tc`
def private cm2_tile_tail(fmt : int; tc : int64) : int {
    verify(tc == 256l || tc == 128l || tc == 32l || tc == CM2_TC_E, "vk classes: a cm2 tile column the pick never returns")
    if (g_gpu.coopmat_mode == COOPMAT_MM) return 0
    if (tc == CM2_TC_E) return 1
    if (cm2_s_only(fmt)) {
        cm2_require_s_column(fmt, tc)
        return 4
    }
    return tc == 256l ? 2 : (tc == 128l ? 3 : 4)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def cm2_cls_ensure(fmt : int; tc : int64) : bool {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a (format, tile) stamp
    verify(fmt == int(KqFmt.q8) || kq_block32(fmt) || kq_sb(fmt), "vk classes: a cm2 tile for a format the f16 feed never admits")
    let tail = cm2_tile_tail(fmt, tc)
    var r = false
    kq_tile_stamp(fmt, CM2_TILE_NONE, "batch", tail, CM2_TILE_TAILS) <| $() {
        r = tile_ensure()
    }
    return r
}

//! whether the prefill's f16 feed admits a plane of format `f` on the armed coopmat mode - the tests read the same answer the driver acts on
[arch(at="../ARCHITECTURE_RUNTIME.md#activation-scale-lattice")]
def pf_f16_feed(f : int) : bool {
    if (g_gpu.coopmat_mode == COOPMAT_CM2) {
        return f == int(KqFmt.q8) || kq_block32(f) || kq_sb(f)
    }
    return g_gpu.coopmat_mode == COOPMAT_MM && (kq_sb(f) || f == int(KqFmt.q8) || kq_block32(f)) && khr_kq_tile_on()
}

//! a seat a binding, each from its buffer's start
def private whole_seats(bufs : uint64 const[]; sizes : int64 const[]; gbits : uint const[]) {
    var at : RailBuf[typeinfo dim(bufs)]
    for (r, b, n, g in at, bufs, sizes, gbits) {
        r = RailBuf(dev = b, bytes = n, bit = g)
    }
    return at
}

def cm2_cls_set(fmt : int; tc : int64; bufs : uint64 const[5]; sizes : int64 const[5]; gbits : uint const[5]) : VkDescriptorSet =>
    cm2_cls_seat(fmt, tc, whole_seats(bufs, sizes, gbits))

[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def cm2_cls_seat(fmt : int; tc : int64; at : RailBuf const[5]) : VkDescriptorSet {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a (format, tile) stamp
    let tail = cm2_tile_tail(fmt, tc)
    var r : VkDescriptorSet
    kq_tile_stamp(fmt, CM2_TILE_NONE, "batch", tail, CM2_TILE_TAILS) <| $() {
        r = tile_seat(at)
    }
    return r
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default")]
def cm2_cls_enc(fmt : int; tc : int64; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; groups : int64) {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a (format, tile) stamp
    let tail = cm2_tile_tail(fmt, tc)
    kq_tile_stamp(fmt, CM2_TILE_NONE, "batch", tail, CM2_TILE_TAILS) <| $() {
        tile_enc(raw, h, s, pc, groups)
    }
}

//! the window's bucket schedule on the template both homes stamp (`MoeSchedT`)
[vk_dispatch(name = "moe_sched_cls", grid = "one", params = "one : int64")]
class MoeSched : MoeSchedT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        sched_body()
    }
}

//! the 512-thread bucket schedule past 256 experts (`MoeSchedT`)
[vk_dispatch(name = "moe_sched2_cls", kernel = "run", family = "moe_sched_cls", grid = "one", params = "one : int64")]
class MoeSched2 : MoeSchedT {
    override WG = 512u

    [spirv_kernel(local_size_x = 512)]
    def run {
        sched_body()
    }
}

//! the bucket schedule (`MoeSchedT`) with every bucket's rows in slot-row order: the stamp a layer takes where a bucket's m and s
//! pieces ride tiles of two families, so a row's tile is the same on every pass
[vk_dispatch(name = "moe_sched_ord_cls", kernel = "run", family = "moe_sched_cls", grid = "one", params = "one : int64")]
class MoeSchedOrd : MoeSchedT {
    override STABLE = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        sched_body()
    }
}

//! ... and its 512-thread stamp past 256 experts (`MoeSchedT`)
[vk_dispatch(name = "moe_sched2_ord_cls", kernel = "run", family = "moe_sched_cls", grid = "one", params = "one : int64")]
class MoeSched2Ord : MoeSchedT {
    override WG = 512u
    override STABLE = true

    [spirv_kernel(local_size_x = 512)]
    def run {
        sched_body()
    }
}

//! the window's bucket schedule over `ne` experts on the stamp that reaches them (`moe_sched_cls`' one set serves every
//! stamp); `ordered` the stamps that place a bucket's rows in slot-row order
def moe_sched_ensure(ne : int64; ordered : bool = false) : bool {
    if (ordered) return ne > 256l ? ensure_moe_sched2_ord_cls() : ensure_moe_sched_ord_cls()
    return ne > 256l ? ensure_moe_sched2_cls() : ensure_moe_sched_cls()
}

def moe_sched_enc(ne : int64; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : SchedArgs; ordered : bool = false) {
    if (ordered) {
        if (ne > 256l) {
            enc_moe_sched2_ord_cls(raw, h, set_, pc, 1l)
        } else {
            enc_moe_sched_ord_cls(raw, h, set_, pc, 1l)
        }
    } elif (ne > 256l) {
        enc_moe_sched2_cls(raw, h, set_, pc, 1l)
    } else {
        enc_moe_sched_cls(raw, h, set_, pc, 1l)
    }
}

//! the routed block's gather on the template both homes stamp (`MoeGatherT`)
[vk_dispatch(name = "moe_gather_f16_cls", grid = "nk", params = "nk : int64")]
class MoeGatherF16 : MoeGatherT {
    typedef XG = float16

    [spirv_kernel(local_size_x = 256, name = "moe_gather_f16_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-expert-chain")]
    def run {
        gather_body()
    }
}

//! the per-expert chain's gather (`MoeGatherT`): one workgroup a window row, over the rows of one expert alone
[vk_dispatch(name = "moe_gather_f16_row_cls", grid = "rows", params = "rows : int64")]
class MoeGatherF16Row : MoeGatherT {
    typedef XG = float16
    override BYROW = true

    [spirv_kernel(local_size_x = 256, name = "moe_gather_f16_row_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
    def run {
        gather_body()
    }
}

//! the routed block's gather as f32 rows (`MoeGatherT`)
[vk_dispatch(name = "moe_gather_f32_cls", grid = "nk", params = "nk : int64")]
class MoeGatherF32 : MoeGatherT {
    typedef XG = float
    override F16 = false

    [spirv_kernel(local_size_x = 256, name = "moe_gather_f32_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#vk-moe-q8-chain")]
    def run {
        gather_body()
    }
}

//! the wide residual's opening copies on the template both homes stamp (`GkHcInit`)
[vk_dispatch(name = "hc_init_cls", grid = "wgs", params = "wgs : int64")]
class HcInit : GkHcInit {
    [spirv_kernel(local_size_x = 256, name = "hc_init_cls_spv")]
    def run {
        hc_init_body()
    }
}

//! the MTP head's eh_proj input rows on the template both homes stamp (`GkCat2`)
[vk_dispatch(name = "cat2_cls", grid = "wgs", params = "wgs : int64")]
class Cat2 : GkCat2 {
    [spirv_kernel(local_size_x = 256, name = "cat2_cls_spv")]
    def run {
        cat2_body()
    }
}

//! the grouped rms of the wide rows on the template both homes stamp (`GkHcNorm`), the CPU's `1 / sqrt`
[vk_dispatch(name = "hc_norm_cls", grid = "wgs", params = "wgs : int64")]
class HcNorm : GkHcNorm {
    [spirv_kernel(local_size_x = 256, name = "hc_norm_cls_spv")]
    def run {
        hc_norm_body()
    }
}

//! the mixer's low-rank row activated and requantized for the up GEMV on the template both discrete homes stamp (`HcLoRqT`)
[vk_dispatch(name = "hc_lo_rq_cls", kernel = "run", family = "hc_lo_rq_cls", grid = "wgs", params = "wgs : int64")]
class HcLoRq : HcLoRqT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        rq_body()
    }
}

//! ... into Q8_K superblocks: the feed of an up plane on a superblock format
[vk_dispatch(name = "hc_lo_rqk_cls", kernel = "run", family = "hc_lo_rq_cls", grid = "wgs", params = "wgs : int64")]
class HcLoRqK : HcLoRqT {
    override KBLK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        rq_body()
    }
}

//! the mixer's `elems` low-rank floats activated and requantized into the feed its up plane reads: Q8_K superblocks where
//! `kq` (a `kq_sb` format), Q8_0 blocks otherwise - the one spelling of the pair
def hc_lo_rq_enc(raw : VkCommandBuffer; var h : VkHaz; var lo_set : VkDescriptorSet; kq : bool; inv_hc : float; elems : int64) {
    var pcl = HcLoArgs(nblk = uint(elems / kq_unit(kq)), inv_hc = inv_hc)
    if (kq) {
        enc_hc_lo_rqk_cls(raw, h, lo_set, pcl, rq_wgs(kq, elems))
    } else {
        enc_hc_lo_rq_cls(raw, h, lo_set, pcl, rq_wgs(kq, elems))
    }
}

//! the window mixer's fused read (`HcNormFuseT`), its scatter logits' sum and its tail off the half floats
[vk_dispatch(name = "hc_norm_fuse_cls", grid = "wgs", params = "wgs : int64")]
class HcNormFuse : HcNormFuseT {
    [spirv_kernel(local_size_x = 256, name = "hc_norm_fuse_cls_spv")]
    def run {
        hc_norm_fuse_body()
    }
}

//! ... and its register form (`hc_norm_fuse_reg_body`): 128 lanes, `HCN_W` words each
[vk_dispatch(name = "hc_norm_fuse_reg_cls", grid = "wgs", params = "wgs : int64")]
class HcNormFuseReg : HcNormFuseT {
    override TG = 128u
    override REG = true

    [spirv_kernel(local_size_x = 128, name = "hc_norm_fuse_reg_cls_spv", precise = true)]
    def run {
        hc_norm_fuse_body()
    }
}

[vk_dispatch(name = "hc_inj_sum_cls", grid = "wgs", params = "wgs : int64")]
class HcInjSum : HcInjSumT {
    [spirv_kernel(local_size_x = 256, name = "hc_inj_sum_cls_spv")]
    def run {
        hc_inj_sum_body()
    }
}

[vk_dispatch(name = "hc_mix_f16_cls", grid = "wgs", params = "wgs : int64")]
class HcMixF16 : HcMixF16T {
    [spirv_kernel(local_size_x = 256, name = "hc_mix_f16_cls_spv")]
    def run {
        hc_mix_f16_body()
    }
}

//! the mixer's low-rank row as half floats on the template both discrete homes stamp (`HcLoF16T`)
[vk_dispatch(name = "hc_lo_f16_cls", grid = "wgs", params = "wgs : int64")]
class HcLoF16 : HcLoF16T {
    [spirv_kernel(local_size_x = 256, name = "hc_lo_f16_cls_spv")]
    def run {
        hc_lo_f16_body()
    }
}

//! the mixer's tail on the template both homes stamp (`GkHcMix`); the scatter logits read xn before this: they ride
//! `RouterGemv` over the inject rows
[vk_dispatch(name = "hc_mix_cls", grid = "wgs", params = "wgs : int64")]
class HcMix : GkHcMix {
    [spirv_kernel(local_size_x = 256, name = "hc_mix_cls_spv")]
    def run {
        hc_mix_body()
    }
}

//! the QSA indexer's kernels (`ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa`): the projections, the raw keys' store, a finished
//! block's pooled key, the queries, the scores and the picks
[vk_dispatch(name = "qsa_proj_cls", grid = "wgs", params = "wgs : int64")]
class QsaProj : QsaProjT {
    [spirv_kernel(local_size_x = 256, name = "qsa_proj_cls_spv")]
    def run {
        qsa_proj_body()
    }
}

[vk_dispatch(name = "qsa_store_cls", grid = "wgs", params = "wgs : int64")]
class QsaStore : QsaStoreT {
    [spirv_kernel(local_size_x = 256, name = "qsa_store_cls_spv")]
    def run {
        qsa_store_body()
    }
}

[vk_dispatch(name = "qsa_pool_cls", grid = "wgs", params = "wgs : int64")]
class QsaPool : QsaPoolT {
    [spirv_kernel(local_size_x = 128, name = "qsa_pool_cls_spv")]
    def run {
        qsa_pool_body()
    }
}

[vk_dispatch(name = "qsa_query_cls", grid = "wgs", params = "wgs : int64")]
class QsaQuery : QsaQueryT {
    [spirv_kernel(local_size_x = 128, name = "qsa_query_cls_spv")]
    def run {
        qsa_query_body()
    }
}

//! the query stamp that also lands the heads as half floats (`Q16`), the feed of `QsaScoreKhr`
[vk_dispatch(name = "qsa_query_f16_cls", grid = "wgs", params = "wgs : int64")]
class QsaQueryF16 : QsaQueryT {
    override Q16 = true

    [spirv_kernel(local_size_x = 128, name = "qsa_query_f16_cls_spv")]
    def run {
        qsa_query_body()
    }
}

//! a window chunk's indexer scores on the KHR tile: 64 rows by 64 blocks a workgroup, four subgroups of four 16 x 16 fragments
//! each. A head at a time, the fragments' products are staged, rectified and summed into the lanes' own sums; a row's score
//! of a block it sees lands scaled, a block it does not see lands nothing (the selection reads a row's seen blocks alone).
//! `pa.kvlen` is the blocks the chunk's last row sees, `pa.row0` the chunk's first row in the query plane. Under `pa.wtok`
//! the rows are a decode step's in order, their positions their token blocks': the dispatch covers the plane's `cap`, and
//! a tile past the last row's seen blocks multiplies nothing. Under `pa.treg` the rows are tokens of their own regions: a
//! row is a tile row alone (`rows x cap / 64` workgroups), its keys its region's and its seen blocks its own position's
[vk_dispatch(name = "qsa_score_khr_cls", grid = "wgs", params = "wgs : int64")]
class QsaScoreKhr {
    @ssbo @binding = 0 q16 : array<float16>     //! the roped query heads [rows x nh x hs]
    @ssbo @binding = 1 pool : array<float16>    //! the pooled-key rows
    @ssbo @binding = 2 score : array<float>     //! the scores [rows x cap]
    @ssbo @binding = 3 tok : array<uint>        //! the token block as words
    @push_constant pa : GkQsaArgs
    @workgroup ys : float[4096]   //! a head's fragments, staged for the lanes to rectify
    @workgroup ss : float[4096]   //! the heads' rectified sums, an element its lane's alone

    [spirv_kernel(local_size_x = 128, name = "qsa_score_khr_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
    def run {   // nolint:STYLE037 — a tile of query heads by pooled keys: the loads, the products and the lanes' sums stay in one subgroup
        let wtok = pa.wtok != 0u
        let treg = pa.treg != 0u
        let ctiles = wtok ? pa.cap / 64u : (pa.kvlen + 63u) / 64u
        let trow = gl_WorkGroupID.x / ctiles
        let tile_row0 = treg ? trow : trow * 64u
        let rows_end = treg ? trow + 1u : pa.rows
        let kvlen = wtok ? (tok[(rows_end - 1u) * QSA_TOK_WORDS] + 1u) / pa.ratio : pa.kvlen
        let tile_col0 = (gl_WorkGroupID.x % ctiles) * 64u
        let sg = gl_LocalInvocationID.x / 32u
        let lane = gl_LocalInvocationID.x % 32u
        let sg_row0 = tile_row0 + (sg / 2u) * 32u
        let sg_col0 = tile_col0 + (sg % 2u) * 32u
        let a1_on = sg_row0 + 16u < rows_end
        let b1_on = sg_col0 + 16u < kvlen
        let qstride = pa.nh * pa.hs
        let kb = pa.pbase + (treg ? tok[trow * QSA_TOK_WORDS + 3u] / pa.mir_units : 0u) * pa.pstride + sg_col0 * pa.hs
        let heads = tile_col0 < kvlen ? pa.nh : 0u
        var acc : coopmatAcc_f32_16x16[4]
        var hh = 0u
        while (hh < heads) {
            for [unroll] (f in range(4)) {
                coopmatFill(acc[f], 0.0)
            }
            let qb = (pa.row0 + sg_row0) * qstride + hh * pa.hs
            var k = 0u
            while (k < pa.hs) {
                var a0, a1 : coopmatA_f16_16x16
                var b0, b1 : coopmatB_f16_16x16
                if (sg_row0 < rows_end) {
                    coopmatLoad(a0, q16, qb + k, int(qstride), 0)
                }
                if (a1_on) {
                    coopmatLoad(a1, q16, qb + 16u * qstride + k, int(qstride), 0)
                }
                if (sg_col0 < kvlen) {
                    coopmatLoad(b0, pool, kb + k, int(pa.hs), 1)
                }
                if (b1_on) {
                    coopmatLoad(b1, pool, kb + 16u * pa.hs + k, int(pa.hs), 1)
                }
                acc[0] = coopmatMulAdd(a0, b0, acc[0])
                acc[1] = coopmatMulAdd(a0, b1, acc[1])
                acc[2] = coopmatMulAdd(a1, b0, acc[2])
                acc[3] = coopmatMulAdd(a1, b1, acc[3])
                k += 16u
            }
            for [unroll] (f in range(4)) {
                coopmatStore(acc[f], ys, int(sg * 1024u + uint(f) * 256u), 16, 0)
            }
            barrier()
            var e = lane
            while (e < 1024u) {
                let i = sg * 1024u + e
                let was = hh == 0u ? 0.0 : ss[i]
                ss[i] = was + max(ys[i], 0.0)
                e += 32u
            }
            barrier()
            hh++
        }
        for [unroll] (f in range(4)) {
            let r = sg_row0 + uint(f / 2) * 16u
            let c = sg_col0 + uint(f % 2) * 16u
            let sbase = sg * 1024u + uint(f) * 256u
            var e = lane
            while (e < 256u) {
                let rr = r + e / 16u
                let cc = c + e % 16u
                if (rr < rows_end && cc < kvlen) {
                    let pos = wtok ? tok[rr * QSA_TOK_WORDS] : pa.pos0 + rr
                    if (cc < (pos + 1u) / pa.ratio) {
                        score[rr * pa.cap + cc] = ss[sbase + e] * pa.wscale
                    }
                }
                e += 32u
            }
        }
    }
}

[spirv_per_element, unused_argument(r, c)]
def qsa_cm2_rect(r, c : uint; v : float) : float => max(v, 0.0)

//! a tile's summed scores as the plain kernel lands them: scaled where the row sees the block whole, -1 where it does not
[spirv_per_element]
def qsa_cm2_seen(r, c : uint; v : float; pos0, blk0, ratio : uint; wscale : float) : float => blk0 + c < (pos0 + r + 1u) / ratio ? v * wscale : -1.0

//! a window chunk's indexer scores on the cm2 tile: 64 rows by 32 blocks a workgroup, the blocks' pooled keys loaded once and
//! multiplied by each query head's rows, the heads' products rectified and summed as tiles. `pa.kvlen` is the blocks the
//! chunk's last row sees - the dispatch's block tiles - `pa.row0` the chunk's first row in the projected rows; a row is at
//! position `pa.pos0 + row`. The key is 128 wide, the head tile's width
[vk_dispatch(name = "qsa_score_cm2_cls", grid = "wgs", params = "wgs : int64")]
class QsaScoreCm2 {
    @ssbo @binding = 0 y : array<float>         //! the projected rows: the roped query heads follow a row's key
    @ssbo @binding = 1 pool : array<float16>    //! the pooled-key rows
    @ssbo @binding = 2 score : array<float>     //! the scores [rows x cap]
    @push_constant pa : GkQsaArgs

    [spirv_kernel(local_size_x = 128, name = "qsa_score_cm2_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
    def run {
        let ctiles = (pa.kvlen + 31u) / 32u
        let q0 = (gl_WorkGroupID.x / ctiles) * 64u
        let b0 = (gl_WorkGroupID.x % ctiles) * 32u
        var tlq : tensorLayout2DPad
        tensorLayoutCreate(tlq)
        tensorLayoutSetDimension(tlq, pa.row0 + pa.rows, pa.prow)
        tensorLayoutSetStride(tlq, pa.prow, 1u)
        var tlp : tensorLayout2DPad
        tensorLayoutCreate(tlp)
        tensorLayoutSetDimension(tlp, pa.kvlen, 128u)
        tensorLayoutSetStride(tlp, 128u, 1u)
        var tls : tensorLayout2DPad
        tensorLayoutCreate(tls)
        tensorLayoutSetDimension(tls, pa.rows, pa.cap)
        tensorLayoutSetStride(tls, pa.cap, 1u)
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var kt : coopmatWgB_f16_128x32
        coopmatLoadTensor(kt, pool, pa.pbase, tlp, b0, 32u, 0u, 128u, tv)
        var acc : coopmatWgAcc_f32_64x32
        coopmatFill(acc, 0.0)
        var hh = 0u
        while (hh < pa.nh) {
            var q : coopmatWgAcc_f32_64x128
            coopmatLoadTensor(q, y, 0u, tlq, pa.row0 + q0, 64u, 128u + hh * 128u, 128u)
            var qf : coopmatWgA_f16_64x128
            coopmatConvert(qf, q)
            var s : coopmatWgAcc_f32_64x32
            coopmatFill(s, 0.0)
            s = coopmatMulAdd(qf, kt, s)
            coopmatPerElement(s, s, @@qsa_cm2_rect)
            coopmatAdd(acc, acc, s)
            hh++
        }
        coopmatPerElement(acc, acc, @@qsa_cm2_seen, pa.pos0 + q0, b0, pa.ratio, pa.wscale)
        coopmatStoreTensor(acc, score, 0u, tls, q0, 64u, b0, 32u)
    }
}

[vk_dispatch(name = "qsa_score_cls", grid = "wgs", params = "wgs : int64")]
class QsaScore : QsaScoreT {
    [spirv_kernel(local_size_x = 256, name = "qsa_score_cls_spv")]
    def run {
        qsa_score_body()
    }
}

//! the selection's register form (`qsa_select_reg_body`): a plane of `QSA_SEL_REG_CAP` blocks
[vk_dispatch(name = "qsa_select_reg_cls", grid = "wgs", params = "wgs : int64")]
class QsaSelectReg : QsaSelectT {
    [spirv_kernel(local_size_x = 256, name = "qsa_select_reg_cls_spv")]
    def run {
        qsa_select_reg_body()
    }
}

//! `QsaSelectPartsT`: a part's largest score, the histogram cleared
[vk_dispatch(name = "qsa_selp1_cls", grid = "wgs", params = "wgs : int64")]
class QsaSelParts1 : QsaSelectPartsT {
    override STAGE = 1
    override SG_ORDER = true

    [spirv_kernel(local_size_x = 1024, name = "qsa_selp1_cls_spv")]
    def run {
        qsa_select_parts_body()
    }
}

//! `QsaSelectPartsT`: the row's scores onto the histogram
[vk_dispatch(name = "qsa_selp2_cls", grid = "wgs", params = "wgs : int64")]
class QsaSelParts2 : QsaSelectPartsT {
    override STAGE = 2
    override SG_ORDER = true

    [spirv_kernel(local_size_x = 1024, name = "qsa_selp2_cls_spv")]
    def run {
        qsa_select_parts_body()
    }
}

//! `QsaSelectPartsT`: the bar's bin and the mask bytes over it
[vk_dispatch(name = "qsa_selp3_cls", grid = "wgs", params = "wgs : int64")]
class QsaSelParts3 : QsaSelectPartsT {
    override STAGE = 3
    override SG_ORDER = true

    [spirv_kernel(local_size_x = 1024, name = "qsa_selp3_cls_spv")]
    def run {
        qsa_select_parts_body()
    }
}

//! `QsaSelectPartsT`: one workgroup a row: the bar and the kept blocks of its bin
[vk_dispatch(name = "qsa_selp4_cls", grid = "wgs", params = "wgs : int64")]
class QsaSelParts4 : QsaSelectPartsT {
    override STAGE = 4
    override SG_ORDER = true

    [spirv_kernel(local_size_x = 1024, name = "qsa_selp4_cls_spv")]
    def run {
        qsa_select_parts_body()
    }
}

//! `QsaSelectPartsT`: a token step's pick lists
[vk_dispatch(name = "qsa_selp5_cls", grid = "wgs", params = "wgs : int64")]
class QsaSelParts5 : QsaSelectPartsT {
    override STAGE = 5
    override SG_ORDER = true

    [spirv_kernel(local_size_x = 1024, name = "qsa_selp5_cls_spv")]
    def run {
        qsa_select_parts_body()
    }
}

//! whether the device runs the 1,024-thread workgroups of the selection in parts, in subgroups of 32
def qsa_select_parts_device_fits : bool => g_gpu.max_wg_invocations >= int64(QSA_SELW_WG) && g_gpu.subgroup_size == 32l

//! whether the selection in parts serves the rows: their shape (`qsa_select_parts_shape_fits`), the device, and the stamps
def qsa_select_parts_fits(cap, parts : int64) : bool {
    return false if (!qsa_select_parts_shape_fits(cap, parts) || !qsa_select_parts_device_fits())
    return ensure_qsa_selp1_cls() && ensure_qsa_selp2_cls() && ensure_qsa_selp3_cls() && ensure_qsa_selp4_cls() && ensure_qsa_selp5_cls()
}

//! a set a launch of the selection in parts, over [score, tok, mask, list, scratch]
def set_qsa_select_parts(bufs : uint64 const[5]; sizes : int64 const[5]; gbits : uint const[5]) : VkDescriptorSet[5] {
    let b = qsa_select_parts_bindings(bufs)
    let n = qsa_select_parts_bindings(sizes)
    let g = qsa_select_parts_bindings(gbits)
    return fixed_array(set_qsa_selp1_cls(b, n, g), set_qsa_selp2_cls(b, n, g), set_qsa_selp3_cls(b, n, g), set_qsa_selp4_cls(b, n, g), set_qsa_selp5_cls(b, n, g))
}

//! the rows' masks over `parts` parts a row in four launches, and their pick lists in a fifth where `list`
def enc_qsa_select_parts(raw : VkCommandBuffer; var h : VkHaz; var sets : VkDescriptorSet[5]; var pc : GkQsaArgs; rows, parts : int64; list : bool) {
    enc_qsa_selp1_cls(raw, h, sets[0], pc, rows * parts)
    enc_qsa_selp2_cls(raw, h, sets[1], pc, rows * parts)
    enc_qsa_selp3_cls(raw, h, sets[2], pc, rows * parts)
    enc_qsa_selp4_cls(raw, h, sets[3], pc, rows)
    if (list) {
        enc_qsa_selp5_cls(raw, h, sets[4], pc, rows * parts)
    }
}

let QSA_SEL_REG_CAP = 8192l   //! the blocks of a plane the register selection serves: 32 a thread

[vk_dispatch(name = "qsa_list_cls", grid = "wgs", params = "wgs : int64")]
class QsaList : QsaListT {
    [spirv_kernel(local_size_x = 256, name = "qsa_list_cls_spv")]
    def run {
        qsa_list_body()
    }
}

//! the decode rows' pick lists: a row's position off its token block
[vk_dispatch(name = "qsa_list_tok_cls", grid = "wgs", params = "wgs : int64")]
class QsaListTok : QsaListT {
    override WTOK = true

    [spirv_kernel(local_size_x = 256, name = "qsa_list_tok_cls_spv")]
    def run {
        qsa_list_body()
    }
}

//! an indexer layer's gather attention (`FaGatherT`): f32 and f16 out, one set
[vk_dispatch(name = "fa_gather_h256_g_cls", kernel = "run", family = "fa_gather_cls", grid = "wgs", params = "wgs : int64")]
class FaGatherH256G : FaGatherT {
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_gather_body()
    }
}

[vk_dispatch(name = "fa_gather_h256_g_f16_cls", kernel = "run", family = "fa_gather_cls", grid = "wgs", params = "wgs : int64")]
class FaGatherH256GF16 : FaGatherT {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_gather_body()
    }
}

//! `FaGatherH256GBlk` off `KvBlkRunT` (through `FaGatherT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_gather_h256_g_blk_cls", kernel = "run", family = "fa_gather_cls", grid = "wgs", params = "wgs : int64")]
class FaGatherH256GBlk : FaGatherT {
    typedef OT = float
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_gather_body()
    }
}

//! `FaGatherH256GF16Blk` off `KvBlkRunT` (through `FaGatherT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_gather_h256_g_f16_blk_cls", kernel = "run", family = "fa_gather_cls", grid = "wgs", params = "wgs : int64")]
class FaGatherH256GF16Blk : FaGatherT {
    typedef OT = float16
    override OUT16 = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_gather_body()
    }
}

[vk_dispatch(name = "qsa_bias_cls", grid = "wgs", params = "wgs : int64")]
class QsaBias : QsaBiasT {
    [spirv_kernel(local_size_x = 256, name = "qsa_bias_cls_spv")]
    def run {
        qsa_bias_body()
    }
}

[vk_dispatch(name = "qsa_select_cls", grid = "wgs", params = "wgs : int64")]
class QsaSelect : QsaSelectT {
    [spirv_kernel(local_size_x = 256, name = "qsa_select_cls_spv")]
    def run {
        qsa_select_body()
    }
}

//! a captured layer's rows off the wide residual: the streams' plain mean (`GkHcStreamMean`)
[vk_dispatch(name = "hc_stream_mean_cls", grid = "wgs", params = "wgs : int64")]
class HcStreamMean : GkHcStreamMean {
    [spirv_kernel(local_size_x = 256, name = "hc_stream_mean_cls_spv")]
    def run {
        hc_stream_mean_body()
    }
}

//! a block's scatter and the next mixer's fused read in one pass (`HcScatNormT`)
[vk_dispatch(name = "hc_scat_norm_cls", grid = "wgs", params = "wgs : int64")]
class HcScatNorm : HcScatNormT {
    [spirv_kernel(local_size_x = 128, name = "hc_scat_norm_cls_spv", precise = true)]
    def run {
        hc_scat_norm_body()
    }
}

//! the scatter into the streams on the template both homes stamp (`GkHcCombine`), its MoE arm on: a MoE layer's output row
//! is the routed sum the host landed in `acc`, plus the shared expert's row at its gate
[vk_dispatch(name = "hc_comb_cls", grid = "wgs", params = "wgs : int64")]
class HcCombine : GkHcCombine {
    override MOE = true

    [spirv_kernel(local_size_x = 256, name = "hc_comb_cls_spv")]
    def run {
        hc_combine_body()
    }
}

//! the n-gram side input's gate on the ring template both discrete homes stamp (`PleGateRingT`)
[vk_dispatch(name = "ple_gate_cls", grid = "wgs", params = "wgs : int64")]
class PleGate : PleGateRingT {
    [spirv_kernel(local_size_x = 256, name = "ple_gate_cls_spv")]
    def run {
        ple_gate_body()
    }
}

//! the side input's landing on the ring template both discrete homes stamp (`PleConvRingT`)
[vk_dispatch(name = "ple_conv_cls", grid = "wgs", params = "wgs : int64")]
class PleConv : PleConvRingT {
    [spirv_kernel(local_size_x = 256, name = "ple_conv_cls_spv")]
    def run {
        ple_conv_body()
    }
}

//! the window's normed gated rows into the conv ring on the template both discrete homes stamp (`PleCommitT`)
[vk_dispatch(name = "ple_commit_cls", grid = "wgs", params = "wgs : int64")]
class PleCommit : PleCommitT {
    [spirv_kernel(local_size_x = 256, name = "ple_commit_cls_spv")]
    def run {
        ple_commit_body()
    }
}

//! the Vulkan home's 64-bit words under the shared n-gram gather (`NgramGatherT`): SPIR-V's builtins, on a device created with
//! shaderInt64; a dispatch gathers one shard of whole heads, under the 2 GiB a device may cap one allocation at
[ |> template_struct_instance]
class template NgramGatherVkT : NgramGatherT {
    override SHARDS = true

    def override mulhi(a, b : uint) : uint => umulhi(a, b)
    def override rem64(hi, lo, div : uint) : uint => umod64(hi, lo, div)
}

//! the FP8 E4M3 table's stamp of `NgramGatherT`: a byte an element under the table's scale
[vk_dispatch(name = "ngram_gather_f8_cls", kernel = "run", family = "ngram_gather_cls", grid = "wgs", params = "wgs : int64")]
class NgramGatherF8 : NgramGatherVkT {
    [spirv_kernel(local_size_x = 32)]
    def run {
        ngram_gather_body()
    }
}

//! the half-float table's stamp of `NgramGatherT`
[vk_dispatch(name = "ngram_gather_f16_cls", kernel = "run", family = "ngram_gather_cls", grid = "wgs", params = "wgs : int64")]
class NgramGatherF16 : NgramGatherVkT {
    override F16 = true

    [spirv_kernel(local_size_x = 32)]
    def run {
        ngram_gather_body()
    }
}

//! the IQ4_NL table's stamp of `NgramGatherT`: a nibble's codebook value under its block's scale
[vk_dispatch(name = "ngram_gather_nl4_cls", kernel = "run", family = "ngram_gather_cls", grid = "wgs", params = "wgs : int64")]
class NgramGatherNl4 : NgramGatherVkT {
    override NL4 = true

    [spirv_kernel(local_size_x = 32)]
    def run {
        ngram_gather_body()
    }
}

// ===== deltanet: the conv front =====

//! the conv front (`DnConvT` over the template every home stamps, `GkDnConv`): the taps and the history out of the layer's smalls
[vk_dispatch(name = "dn_conv_cls", grid = "wgs", params = "wgs : int64")]
class DnConv : DnConvT {
    [spirv_kernel(local_size_x = 256, name = "dn_conv_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
    def run {
        dn_conv_body(gl_WorkGroupID.x, gl_LocalInvocationID.x)
    }
}

//! the window's conv ring hand-off (`DnTailRingT`, the template both discrete homes stamp)
[vk_dispatch(name = "dn_tail_cls", grid = "wgs", params = "wgs : int64")]
class DnTail : DnTailRingT {
    [spirv_kernel(local_size_x = 256, name = "dn_tail_cls_spv")]
    def run {
        tail_ring_body()
    }
}

// ===== deltanet: the fused decode step =====

//! the fused deltanet decode step (`DnStepFusedT`, the template both discrete homes stamp), the silu out-gate
[vk_dispatch(name = "dn_step_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class DnStepFused : DnStepFusedT {
    typedef StateT = float
    override REREAD = true

    [spirv_kernel(local_size_x = 256), arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
    def run {
        dn_step_body()
    }
}

//! the fused decode step's sigmoid out-gate stamp (`DnStepFusedT`)
[vk_dispatch(name = "dn_step_sig_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class DnStepFusedSig : DnStepFusedT {
    typedef StateT = float
    override ZSIG = true
    override REREAD = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        dn_step_body()
    }
}

//! the fused decode step (`DnStepFusedT`) over a state kept as halves, the silu out-gate
[vk_dispatch(name = "dn_step_st16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class DnStepFusedSt16 : DnStepFusedT {
    typedef StateT = float16
    override REREAD = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        dn_step_body()
    }
}

//! ... its sigmoid out-gate stamp (`DnStepFusedT`)
[vk_dispatch(name = "dn_step_sig_st16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class DnStepFusedSigSt16 : DnStepFusedT {
    typedef StateT = float16
    override ZSIG = true
    override REREAD = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        dn_step_body()
    }
}

// ===== deltanet: the sequential scan + the gated out-norm =====

//! the window's scan (`DnScanT`, the template both discrete homes stamp)
[vk_dispatch(name = "dn_scan_cls", grid = "wgs", params = "wgs : int64")]
class DnScan : DnScanT {
    typedef StateT = float

    [spirv_kernel(local_size_x = 128, name = "dn_scan_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
    def run {
        dn_scan_body()
    }
}

//! the window's scan with 32 state rows of two columns a lane (`dn_scan32_body`)
[vk_dispatch(name = "dn_scan32_cls", grid = "wgs", params = "wgs : int64")]
class DnScan32 : DnScanT {
    typedef StateT = float
    override ROWS32 = true

    [spirv_kernel(local_size_x = 128, name = "dn_scan32_cls_spv", precise = true), arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
    def run {
        dn_scan32_body()
    }
}

//! the window's scan (`DnScanT`) over a state kept as halves
[vk_dispatch(name = "dn_scan_st16_cls", grid = "wgs", params = "wgs : int64")]
class DnScanSt16 : DnScanT {
    typedef StateT = float16

    [spirv_kernel(local_size_x = 128, name = "dn_scan_st16_cls_spv")]
    def run {
        dn_scan_body()
    }
}

//! ... and its 32-row form (`dn_scan32_body`)
[vk_dispatch(name = "dn_scan32_st16_cls", grid = "wgs", params = "wgs : int64")]
class DnScan32St16 : DnScanT {
    typedef StateT = float16
    override ROWS32 = true

    [spirv_kernel(local_size_x = 128, name = "dn_scan32_st16_cls_spv", precise = true)]
    def run {
        dn_scan32_body()
    }
}

let DN_CHUNK_QS = DN_MAX_DS / 2l + 4l   //! a staged q / k / state row's words: the halves plus a four-word pad, so a fragment load's eight rows land on eight bank groups
let DN_CHUNK_TS = 12l                   //! a 16-wide pair matrix's row words (T, P, delta / solved, solved-to-end): eight halves plus the pad
let DN_CHUNK_FS = 20l                   //! a 16 x 16 f32 landing's row floats
let DN_CHUNK_US = DN_MAX_DS + 4l        //! the state update's f32 landing row, [v][d]

//! the window's chunked delta rule on the KHR 16 x 16 f16 tiles - the Vulkan home's body (the CUDA home stamps its own
//! `DnScanChunkCuT`): four subgroups a workgroup over one head's sixteen state columns; the chunk's q and k rows staged as f16
//! hi/lo pairs, k written over the spent q rows a second time transposed ([d][t]) as the update's B operand; the state slice
//! transposed ([v][d]) as hi/lo pairs alone, so it serves Q S and K S as a column-layout B operand and the update lands on the
//! same layout; T = (I + beta A)^-1 by forward substitution, two rows a subgroup on its lane halves, a lane a column; every
//! tile product the three hi/lo terms, every staged row padded off the bank stride (`DN_CHUNK_QS`, `DN_CHUNK_TS`)
[ |> template_struct_instance]
class template DnScanChunkT {
    @ssbo @binding = 0 @readonly conv : array<float>     //! the conv output rows (position-major: q | k | v)
    @ssbo @binding = 1 state : array<StateT>             //! the persistent per-head state [nvh][ds][ds], in the stamp's element type
    @ssbo @binding = 2 @readonly smalls : array<float>   //! raw beta/g rows, a/dt per head (push offsets)
    @ssbo @binding = 3 orows : array<float>              //! the raw o rows at o_off
    @ssbo @binding = 4 @readonly caps : array<uint>      //! the window's capture records
    @ssbo @binding = 5 capst : array<StateT>             //! the checkpoint rows (`snap_dev`): a capture's state lands at its row's base plus the layer's
    @push_constant pa : DnScanArgs
    @workgroup qhi : uint[int(DN_CHUNK_C) * int(DN_CHUNK_QS)]   //! the chunk's q rows as f16 pairs, [t][d], and their residues; after the products, k transposed [d][t] at eight words a row
    @workgroup qlo : uint[int(DN_CHUNK_C) * int(DN_CHUNK_QS)]
    @workgroup khi : uint[int(DN_CHUNK_C) * int(DN_CHUNK_QS)]   //! ... the k rows
    @workgroup klo : uint[int(DN_CHUNK_C) * int(DN_CHUNK_QS)]
    @workgroup shi : uint[int(DN_CHUNK_VS) * int(DN_CHUNK_QS)]  //! the state slice transposed, [v][d], as pairs and residues
    @workgroup slo : uint[int(DN_CHUNK_VS) * int(DN_CHUNK_QS)]
    @workgroup stage : float[4 * int(DN_CHUNK_C) * int(DN_CHUNK_FS) + int(DN_CHUNK_VS) * int(DN_CHUNK_US)]   //! four 16 x 16 f32 landings (K S; Q S, then decay Q S in place; K K^T, then beta A in place; Q K^T), then the state update's [v][d]
    @workgroup dhi : uint[int(DN_CHUNK_VS) * int(DN_CHUNK_TS)]  //! delta, then solved, transposed [v][t], as pairs and residues
    @workgroup dlo : uint[int(DN_CHUNK_VS) * int(DN_CHUNK_TS)]
    @workgroup ghi : uint[int(DN_CHUNK_VS) * int(DN_CHUNK_TS)]  //! solved x decay-to-end, [v][t]: the state update's A operand
    @workgroup glo : uint[int(DN_CHUNK_VS) * int(DN_CHUNK_TS)]
    @workgroup thi : uint[int(DN_CHUNK_C) * int(DN_CHUNK_TS)]   //! T = (I + beta A)^-1
    @workgroup tlo : uint[int(DN_CHUNK_C) * int(DN_CHUNK_TS)]
    @workgroup phi : uint[int(DN_CHUNK_C) * int(DN_CHUNK_TS)]   //! P = lower(Q K^T decay)
    @workgroup plo : uint[int(DN_CHUNK_C) * int(DN_CHUNK_TS)]
    @workgroup prefix : float[int(DN_CHUNK_C)]                 //! the in-chunk log-decay prefix (inclusive)
    @workgroup egs : float[int(DN_CHUNK_C)]                    //! exp(prefix)
    @workgroup bts : float[int(DN_CHUNK_C)]                    //! sigmoid(beta) a token

    //! the pair's two values back: the half plus its residue
    def join_pair(hi, lo : uint) : float2 => unpackHalf2x16(hi) + unpackHalf2x16(lo)

    //! one 16 x 16 tile product over `ksteps` k16 steps on hi/lo pairs (three tile products a step), landed as f32 at `stage[dst]` with
    //! row stride `dstride`: the A operand `ak` (0 q, 1 k, 2 T, 3 P, 4 solved-to-end) row-major from word `ai0` stepping `astep`, stride
    //! `ast`; the B operand `bk` (0 the state, 1 k, 2 delta / solved, 3 k transposed over the q rows) column-major - its rows the output
    //! columns - from word `bi0` stepping `bstep`, stride `bs`
    [spirv_inline]
    def tile_product(ak, ai0, astep, ast, bk, bi0, bstep, bs, ksteps, dst, dstride : int) {
        var acc : coopmatAcc_f32_16x16
        for (ks in range(ksteps)) {
            let ai = ai0 + ks * astep
            let bi = bi0 + ks * bstep
            var a0, a1 : coopmatA_f16_16x16
            if (ak == 0) {
                coopmatLoad(a0, qhi, ai, ast, 0)
                coopmatLoad(a1, qlo, ai, ast, 0)
            } elif (ak == 1) {
                coopmatLoad(a0, khi, ai, ast, 0)
                coopmatLoad(a1, klo, ai, ast, 0)
            } elif (ak == 2) {
                coopmatLoad(a0, thi, ai, ast, 0)
                coopmatLoad(a1, tlo, ai, ast, 0)
            } elif (ak == 3) {
                coopmatLoad(a0, phi, ai, ast, 0)
                coopmatLoad(a1, plo, ai, ast, 0)
            } else {
                coopmatLoad(a0, ghi, ai, ast, 0)
                coopmatLoad(a1, glo, ai, ast, 0)
            }
            var b0, b1 : coopmatB_f16_16x16
            if (bk == 0) {
                coopmatLoad(b0, shi, bi, bs, 1)
                coopmatLoad(b1, slo, bi, bs, 1)
            } elif (bk == 1) {
                coopmatLoad(b0, khi, bi, bs, 1)
                coopmatLoad(b1, klo, bi, bs, 1)
            } elif (bk == 2) {
                coopmatLoad(b0, dhi, bi, bs, 1)
                coopmatLoad(b1, dlo, bi, bs, 1)
            } else {
                coopmatLoad(b0, qhi, bi, bs, 1)
                coopmatLoad(b1, qlo, bi, bs, 1)
            }
            acc = coopmatMulAdd(a1, b0, acc)
            acc = coopmatMulAdd(a0, b1, acc)
            acc = coopmatMulAdd(a0, b0, acc)
        }
        coopmatStore(acc, stage, dst, dstride, 0)
    }

    [spirv_inline, arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#dn-discrete-kernels")]
    def dn_scan_chunk_body {   // nolint:STYLE037,STYLE038 - the chunk pipeline's barrier-coupled phases
        let VS = DN_CHUNK_VS
        let QS = uint(DN_CHUNK_QS)
        let TS = uint(DN_CHUNK_TS)
        let FS = uint(DN_CHUNK_FS)
        let US = uint(DN_CHUNK_US)
        let UP0 = 4u * DN_CHUNK_C * FS   // the state update's landing past the four 16 x 16 ones
        let ds = max(2u, pa.ds)           // clamped: every divisor below reads it
        let dw = ds / 2u                  // a q / k / state row's live words
        let nsl = max(1u, ds / VS)
        let h = gl_WorkGroupID.x / nsl
        let v0 = (gl_WorkGroupID.x % nsl) * VS
        let kh = h % max(1u, pa.nkh)
        let tid = gl_LocalInvocationID.x
        let sg = tid >> 5u
        let lane = tid & 31u
        let aa = smalls[pa.a_off + h]
        let dtb = smalls[pa.dt_off + h]
        let cbase = pa.row0 * pa.cd
        let sbase = pa.region_state_base + h * ds * ds + v0
        // the state slice in, transposed to [v][d], as pairs
        var i = tid
        while (i < VS * dw) {
            let v = i / dw
            let d = (i % dw) * 2u
            let sp = split_pair(float2(float(state[sbase + d * ds + v]), float(state[sbase + (d + 1u) * ds + v])))   // nolint:PERF020,LINT019 - StateT widens on load; a no-op on the f32 stamps alone
            shi[v * QS + i % dw] = sp.x
            slo[v * QS + i % dw] = sp.y
            i += 128u
        }
        var c0 = 0u
        while (c0 < pa.npos) {
            var valid = min(DN_CHUNK_C, pa.npos - c0)
            var ci = 0u
            while (ci < pa.cap_n) {   // a capture row inside the chunk ends it there, so the checkpoint reads the state after that row
                let cr = caps[pa.cap_rec + ci * 2u]
                if (cr > c0 && cr - c0 < valid) {
                    valid = cr - c0
                }
                ci++
            }
            barrier()   // the last chunk's readers of the staged rows and the state are done
            // the q and k rows as pairs, zero past `valid`: the loads of a lane's eight pairs issued together
            {
                var qv, kv : float2[8]
                for [unroll] (it in range(8)) {
                    let j = tid + uint(it) * 128u
                    let t = j / dw
                    let d = (j % dw) * 2u
                    let crow = cbase + (c0 + t) * pa.cd
                    let on = j < DN_CHUNK_C * dw && t < valid
                    qv[it] = on ? float2(conv[crow + kh * ds + d], conv[crow + kh * ds + d + 1u]) : float2(0.0)
                    kv[it] = on ? float2(conv[crow + pa.kd + kh * ds + d], conv[crow + pa.kd + kh * ds + d + 1u]) : float2(0.0)
                }
                for [unroll] (it in range(8)) {
                    let j = tid + uint(it) * 128u
                    if (j < DN_CHUNK_C * dw) {
                        let at = (j / dw) * QS + j % dw
                        let qp = split_pair(qv[it])
                        qhi[at] = qp.x
                        qlo[at] = qp.y
                        let kp = split_pair(kv[it])
                        khi[at] = kp.x
                        klo[at] = kp.y
                    }
                }
            }
            if (tid == 0u) {   // the gates: the log decay's inclusive prefix (held past `valid`) and its exp
                var acc_g = 0.0
                for (t in range(int(DN_CHUNK_C))) {
                    let tu = uint(t)
                    if (tu < valid) {
                        acc_g += aa * softplus(smalls[pa.g_off + (pa.row0 + c0 + tu) * pa.nvh + h] + dtb)
                    }
                    prefix[t] = acc_g
                    egs[t] = exp(acc_g)
                }
            } elif (tid >= 32u && tid < 32u + DN_CHUNK_C) {
                let t = tid - 32u
                bts[t] = t < valid ? sigmoid_f32(smalls[pa.beta_off + (pa.row0 + c0 + t) * pa.nvh + h]) : 0.0
            }
            barrier()
            // the four products of the chunk, one a subgroup: K S and Q S (16 x VS over ds), K K^T and Q K^T (16 x 16 over ds)
            {
                let nks = int(ds / 16u)
                if (sg == 0u) {
                    tile_product(1, 0, 8, int(QS), 0, 0, 8, int(QS), nks, 0, int(FS))
                } elif (sg == 1u) {
                    tile_product(0, 0, 8, int(QS), 0, 0, 8, int(QS), nks, int(DN_CHUNK_C * FS), int(FS))
                } elif (sg == 2u) {
                    tile_product(1, 0, 8, int(QS), 1, 0, 8, int(QS), nks, int(2u * DN_CHUNK_C * FS), int(FS))
                } else {
                    tile_product(0, 0, 8, int(QS), 1, 0, 8, int(QS), nks, int(3u * DN_CHUNK_C * FS), int(FS))
                }
            }
            barrier()
            // delta = beta (v - decay K S) as [v][t] pairs; decay Q S in place; beta A strictly below the diagonal in place; P on and below it
            if (sg == 0u) {
                for [unroll] (e in range(4)) {   // a lane four [v][t] pairs: rows t, t + 1 of column v
                    let j = lane * 4u + uint(e)
                    let v = j / 8u
                    let t = (j % 8u) * 2u
                    let crow0 = cbase + (c0 + t) * pa.cd + 2u * pa.kd + h * ds + v0 + v
                    let vv0 = t < valid ? conv[crow0] : 0.0
                    let vv1 = t + 1u < valid ? conv[crow0 + pa.cd] : 0.0
                    let d0 = bts[t] * (vv0 - egs[t] * stage[t * FS + v])
                    let d1 = bts[t + 1u] * (vv1 - egs[t + 1u] * stage[(t + 1u) * FS + v])
                    let dp = split_pair(float2(d0, d1))
                    dhi[v * TS + t / 2u] = dp.x
                    dlo[v * TS + t / 2u] = dp.y
                }
            } elif (sg == 1u) {
                for [unroll] (e in range(8)) {
                    let idx = lane * 8u + uint(e)
                    let at = DN_CHUNK_C * FS + (idx / 16u) * FS + idx % 16u
                    stage[at] = egs[idx / 16u] * stage[at]
                }
            } elif (sg == 2u) {
                for [unroll] (e in range(8)) {
                    let idx = lane * 8u + uint(e)
                    let r = idx / 16u
                    let c = idx % 16u
                    let at = 2u * DN_CHUNK_C * FS + r * FS + c
                    stage[at] = (c < r && r < valid) ? bts[r] * stage[at] * exp(prefix[r] - prefix[c]) : 0.0
                }
            } else {
                for [unroll] (e in range(4)) {
                    let idx = lane * 8u + uint(e) * 2u
                    let r = idx / 16u
                    let c = idx % 16u
                    let at = 3u * DN_CHUNK_C * FS + r * FS + c
                    let p0 = (c <= r && r < valid) ? stage[at] * exp(prefix[r] - prefix[c]) : 0.0
                    let p1 = (c + 1u <= r && r < valid) ? stage[at + 1u] * exp(prefix[r] - prefix[c + 1u]) : 0.0
                    let pp = split_pair(float2(p0, p1))
                    phi[r * TS + c / 2u] = pp.x
                    plo[r * TS + c / 2u] = pp.y
                }
            }
            // k transposed, [d][t] at eight words a row over the spent q rows: a lane's consecutive d read consecutive words
            i = tid
            while (i < ds * 8u) {
                let d = i % ds
                let tp = i / ds
                let w0 = khi[(2u * tp) * QS + d / 2u]
                let w1 = khi[(2u * tp + 1u) * QS + d / 2u]
                let l0 = klo[(2u * tp) * QS + d / 2u]
                let l1 = klo[(2u * tp + 1u) * QS + d / 2u]
                let shf = (d & 1u) * 16u
                qhi[d * 8u + tp] = ((w0 >> shf) & 0xFFFFu) | (((w1 >> shf) & 0xFFFFu) << 16u)
                qlo[d * 8u + tp] = ((l0 >> shf) & 0xFFFFu) | (((l1 >> shf) & 0xFFFFu) << 16u)
                i += 128u
            }
            barrier()
            // T = (I + beta A)^-1 row by row, two rows a subgroup on its lane halves and a lane a column, the pivots walked from the diagonal down: T[r][j] = -A[r][j] - sum over j < p < r of T[r][p] A[p][j], the lane's A column in registers, the row's pairs off the lane pair
            {
                let half = lane >> 4u
                let col = lane & 15u
                var acol : float[16]
                for [unroll] (p in range(int(DN_CHUNK_C))) {
                    acol[p] = stage[2u * DN_CHUNK_C * FS + uint(p) * FS + col]
                }
                for (rr in range(2)) {   // the fifteen pivots walked on every lane under a predicate: a converged shuffle chain on both lane halves
                    let r = int(sg) * 4 + rr * 2 + int(half)
                    let ru = uint(r)
                    var x = col == ru ? 1.0 : (col < ru ? -acol[r] : 0.0)
                    for [unroll] (pi in range(15)) {
                        let p = 15 - pi
                        let pu = uint(p)
                        let xp = subgroupShuffle(x, half * 16u + pu)
                        if (pu < ru && col < pu) {
                            x -= xp * acol[p]
                        }
                    }
                    let xn = subgroupShuffle(x, half * 16u + ((col + 1u) & 15u))
                    if ((col & 1u) == 0u) {
                        let tp = split_pair(float2(x, xn))
                        thi[ru * TS + col / 2u] = tp.x
                        tlo[ru * TS + col / 2u] = tp.y
                    }
                }
            }
            barrier()
            // solved = T delta ([t][v])
            if (sg == 0u) {
                tile_product(2, 0, 0, int(TS), 2, 0, 0, int(TS), 1, 0, int(FS))
            }
            barrier()
            // solved as [v][t] pairs for P solved, and scaled to the chunk's end for the state update
            if (sg == 0u) {
                let gend = prefix[valid - 1u]
                for [unroll] (e in range(4)) {
                    let j = lane * 4u + uint(e)
                    let v = j / 8u
                    let t = (j % 8u) * 2u
                    let s2 = float2(stage[t * FS + v], stage[(t + 1u) * FS + v])
                    let sp = split_pair(s2)
                    dhi[v * TS + t / 2u] = sp.x
                    dlo[v * TS + t / 2u] = sp.y
                    let gp = split_pair(float2(s2.x * exp(gend - prefix[t]), s2.y * exp(gend - prefix[t + 1u])))
                    ghi[v * TS + t / 2u] = gp.x
                    glo[v * TS + t / 2u] = gp.y
                }
            }
            barrier()
            // o = base o + P solved ([t][v], sg 0); the state update's (solved decay-to-end)^T K blocks, [v][d] over d (every subgroup)
            if (sg == 0u) {
                tile_product(3, 0, 0, int(TS), 2, 0, 0, int(TS), 1, 0, int(FS))
            }
            {
                var d = sg * 16u
                while (d < ds) {
                    tile_product(4, 0, 0, int(TS), 3, int(d * 8u), 0, 8, 1, int(UP0 + d), int(US))
                    d += 64u
                }
            }
            barrier()
            {
                let gend = egs[valid - 1u]
                for [unroll] (e in range(2)) {
                    let idx = tid * 2u + uint(e)
                    let r = idx / 16u
                    let c = idx % 16u
                    if (r < valid) {
                        orows[pa.o_off + (pa.row0 + c0 + r) * pa.di + h * ds + v0 + c] = stage[DN_CHUNK_C * FS + r * FS + c] + stage[r * FS + c]
                    }
                }
                i = tid
                while (i < VS * dw) {   // the state advanced on its transposed layout: the pair's value times the chunk's decay plus the update
                    let v = i / dw
                    let w = i % dw
                    let at = v * QS + w
                    let u = float2(stage[UP0 + v * US + 2u * w], stage[UP0 + v * US + 2u * w + 1u])
                    let sp = split_pair(join_pair(shi[at], slo[at]) * gend + u)
                    shi[at] = sp.x
                    slo[at] = sp.y
                    i += 128u
                }
            }
            barrier()
            ci = 0u
            while (ci < pa.cap_n) {   // the checkpoint after this chunk's last row, in the state's own [d][v] layout
                let rec = pa.cap_rec + ci * 2u
                if (caps[rec] == c0 + valid) {
                    let cb = dn_cap_row_base(caps[rec + 1u], typeinfo sizeof(type<StateT>) == 2) + pa.cap_state_off + h * ds * ds + v0
                    i = tid
                    while (i < VS * dw) {
                        let v = i / dw
                        let w = i % dw
                        let s2 = join_pair(shi[v * QS + w], slo[v * QS + w])
                        capst[cb + (2u * w) * ds + v] = StateT(s2.x)   // nolint:PERF020,LINT019 - StateT narrows on store; the identity on the f32 stamps alone
                        capst[cb + (2u * w + 1u) * ds + v] = StateT(s2.y)   // nolint:PERF020,LINT019 - StateT narrows on store; the identity on the f32 stamps alone
                        i += 128u
                    }
                }
                ci++
            }
            c0 += valid
        }
        barrier()
        i = tid
        while (i < VS * dw) {
            let v = i / dw
            let w = i % dw
            let s2 = join_pair(shi[v * QS + w], slo[v * QS + w])
            state[sbase + (2u * w) * ds + v] = StateT(s2.x)   // nolint:PERF020,LINT019 - StateT narrows on store; the identity on the f32 stamps alone
            state[sbase + (2u * w + 1u) * ds + v] = StateT(s2.y)   // nolint:PERF020,LINT019 - StateT narrows on store; the identity on the f32 stamps alone
            i += 128u
        }
    }
}

//! the window's chunked scan on the KHR tiles (`DnScanChunkT` above; the CUDA home stamps its own `DnScanChunkCuT`)
[vk_dispatch(name = "dn_scan_chunk_cls", grid = "wgs", params = "wgs : int64")]
class DnScanChunk : DnScanChunkT {
    typedef StateT = float

    [spirv_kernel(local_size_x = 128, name = "dn_scan_chunk_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
    def run {
        dn_scan_chunk_body()
    }
}

//! `DnScanChunk` over a state kept as halves (`DnScanChunkT`, `StateT` float16)
[vk_dispatch(name = "dn_scan_chunk_st16_cls", grid = "wgs", params = "wgs : int64")]
class DnScanChunkSt16 : DnScanChunkT {
    typedef StateT = float16

    [spirv_kernel(local_size_x = 128, name = "dn_scan_chunk_st16_cls_spv")]
    def run {
        dn_scan_chunk_body()
    }
}

//! a capture's conv history into its checkpoint row (`DnCapTailT`, the template both discrete homes stamp)
[vk_dispatch(name = "dn_cap_tail_cls", grid = "wgs", params = "wgs : int64")]
class DnCapTail : DnCapTailT {
    [spirv_kernel(local_size_x = 256, name = "dn_cap_tail_cls_spv")]
    def run {
        cap_tail_body()
    }
}

//! the gated out-norm over the scan's raw o rows (`DnScanP3T` over the template every home stamps, `GkDnGate`)
[vk_dispatch(name = "dn_scan_p3_cls", kernel = "run", grid = "npos", params = "npos : int64")]
class DnScanP3 : DnScanP3T {
    [spirv_kernel(local_size_x = 256)]
    def run {
        dn_gate_body()
    }
}

//! the gated out-norm's sigmoid out-gate stamp (`DnScanP3T`)
[vk_dispatch(name = "dn_scan_p3_sig_cls", kernel = "run", grid = "npos", params = "npos : int64")]
class DnScanP3Sig : DnScanP3T {
    override ZSIG = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        dn_gate_body()
    }
}

//! ... and the sigmoid stamp that lands the gated rows as half floats at the out feed's stride (`HXP`)
[vk_dispatch(name = "dn_scan_p3_sig_hx_cls", kernel = "run", grid = "npos", params = "npos : int64")]
class DnScanP3SigHx : DnScanP3T {
    override ZSIG = true
    override HXP = true
    override ZH = true   //! its z rows are the z GEMM's half-float store

    [spirv_kernel(local_size_x = 256)]
    def run {
        dn_gate_body()
    }
}

// ===== prefill attention: the prep pass =====




// ===== cm2 flash attention (Br=Bc=64, online softmax on
// whole-workgroup tiles). One wg per (head, 64-query tile); Q loads as an f32 accumulator and
// use-converts to f16 A; K^T loads through the transpose view from the f16 K mirror, or under `KVCODEC` from the rows `stage_step` decoded into the workgroup's memory; the causal
// mask computes on the fly in a per-element callback (no mask buffer); softmax state, the P
// conversion, and the O rescale ride the reduce/per-element/componentwise rails. =====

[vk_dispatch(name = "fa_cm2_h64_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H64 : FaH64T {
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h64_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H64F16 : FaH64T {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the bidirectional twin (the vision towers' encoder attention: gemma4v at its native head width)
[vk_dispatch(name = "fa_cm2_h64_bidir_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H64Bidir : FaH64T {
    typedef OT = float
    override CAUSAL = false

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h64_sink_cls", kernel = "run", family = "fa_cm2_sink_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H64Sink : FaH64T {
    typedef OT = float
    override SINK = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h64_sink_f16_cls", kernel = "run", family = "fa_cm2_sink_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H64SinkF16 : FaH64T {
    typedef OT = float16
    override OUT16 = true
    override SINK = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h128_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H128 : FaH128T {
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h128_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H128F16 : FaH128T {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the flash tile at head 96 (`FaH96T`): phi-3's heads, the cm2 arm alone
[vk_dispatch(name = "fa_cm2_h96_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H96 : FaH96T {
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the head-96 flash tile with the f16 O store: `FaH96T` over `FaT`
[vk_dispatch(name = "fa_cm2_h96_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H96F16 : FaH96T {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the bidirectional twin: the padded route of the 72- and 80-wide tower heads (gemma3v, qwen3v, qwen25v), zero pads exact
[vk_dispatch(name = "fa_cm2_h128_bidir_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H128Bidir : FaH128T {
    typedef OT = float
    override CAUSAL = false

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h256_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256 : FaH256T {
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h256_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256F16 : FaH256T {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h256_g_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256G : FaH256T {
    typedef OT = float
    override GATED = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h256_g_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256GF16 : FaH256T {
    typedef OT = float16
    override OUT16 = true
    override GATED = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the gated cm2 tile of an indexer layer's window (`QSA`): the dispatch's rows' bias plane at binding 4, f32 and f16 out
[vk_dispatch(name = "fa_cm2_h256_g_qsa_cls", kernel = "run", family = "fa_cm2_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256GQsa : FaH256T {
    typedef OT = float
    override GATED = true
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h256_g_f16_qsa_cls", kernel = "run", family = "fa_cm2_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256GF16Qsa : FaH256T {
    typedef OT = float16
    override OUT16 = true
    override GATED = true
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! ... and the tile with no gate: a tq4 mirror's window, whose un-rotation gates the rows after the tile
[vk_dispatch(name = "fa_cm2_h256_qsa_cls", kernel = "run", family = "fa_cm2_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256Qsa : FaH256T {
    typedef OT = float
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! h256 at 128 query rows a workgroup: a head's keys walked once for twice the rows
[ |> template_struct_instance]
class template FaH256WT : FaT {
    override HS = 256u
    override BC = 32u
    override QROWS = 128u
    typedef QACC = coopmatWgAcc_f32_128x256
    typedef QA = coopmatWgA_f16_128x256
    typedef SACC = coopmatWgAcc_f32_128x32
    typedef PA = coopmatWgA_f16_128x32
    typedef KB = coopmatWgB_f16_256x32
    typedef VB = coopmatWgB_f16_32x256
    typedef ONE = coopmatWgB_f16_32x32
    typedef OF = coopmatWgAcc_f16_128x256
}

//! the h256 flash pass at 128 query rows a workgroup (`FaH256WT` off `FaT`), plain and gated, f32 and f16 out: a whole pass's stamps
[vk_dispatch(name = "fa_cm2_h256w_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256W : FaH256WT {
    typedef OT = float

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256W` off `FaT` (through `FaH256WT`) with f16 out
[vk_dispatch(name = "fa_cm2_h256w_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256WF16 : FaH256WT {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256W` off `FaT` (through `FaH256WT`) with the gated query
[vk_dispatch(name = "fa_cm2_h256w_g_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256WG : FaH256WT {
    typedef OT = float
    override GATED = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256WG` off `FaT` (through `FaH256WT`) with f16 out
[vk_dispatch(name = "fa_cm2_h256w_g_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256WGF16 : FaH256WT {
    typedef OT = float16
    override OUT16 = true
    override GATED = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_body()
    }
}

//! the softcap leaves (gemma-2's 256-wide heads): the h256 pass with every scaled score capped before the mask
[vk_dispatch(name = "fa_cm2_h256_cap_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256Cap : FaH256T {
    typedef OT = float
    override CAP = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h256_cap_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256CapF16 : FaH256T {
    typedef OT = float16
    override OUT16 = true
    override CAP = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h512_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H512 : FaH512T {
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_cm2_h512_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H512F16 : FaH512T {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h64_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH64 : FaH64T {
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH64` off `FaH64T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h64_cls_s", wg_twin_of = "fa_khr_h64_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH64S : FaH64T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH64S` off `FaH64T` with the workgroups tile-first: the alternate `fa_khr_h64_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h64_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h64_cls", alt_bit = 8)]
class FaKhrH64Tf : FaH64T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h64_bidir_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH64Bidir : FaH64T {
    override KHR = true
    override CAUSAL = false
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH64Bidir` off `FaH64T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h64_bidir_cls_s", wg_twin_of = "fa_khr_h64_bidir_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH64BidirS : FaH64T {
    override QPV_WORDS = 2048u
    override KHR = true
    override CAUSAL = false
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH64BidirS` off `FaH64T` with the workgroups tile-first: the alternate `fa_khr_h64_bidir_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h64_bidir_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h64_bidir_cls", alt_bit = 8)]
class FaKhrH64BidirTf : FaH64T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    override CAUSAL = false
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h64_f16_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH64F16 : FaH64T {
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH64F16` off `FaH64T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h64_f16_cls_s", wg_twin_of = "fa_khr_h64_f16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH64F16S : FaH64T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH64F16S` off `FaH64T` with the workgroups tile-first: the alternate `fa_khr_h64_f16_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h64_f16_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h64_f16_cls", alt_bit = 8)]
class FaKhrH64F16Tf : FaH64T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h64_sink_cls", kernel = "run", family = "fa_khr_sink_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH64Sink : FaH64T {
    override KHR = true
    typedef OT = float
    override SINK = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH64Sink` off `FaH64T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h64_sink_cls_s", wg_twin_of = "fa_khr_h64_sink_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH64SinkS : FaH64T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float
    override SINK = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH64SinkS` off `FaH64T` with the workgroups tile-first: the alternate `fa_khr_h64_sink_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h64_sink_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h64_sink_cls", alt_bit = 8)]
class FaKhrH64SinkTf : FaH64T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float
    override SINK = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h64_sink_f16_cls", kernel = "run", family = "fa_khr_sink_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH64SinkF16 : FaH64T {
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override SINK = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH64SinkF16` off `FaH64T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h64_sink_f16_cls_s", wg_twin_of = "fa_khr_h64_sink_f16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH64SinkF16S : FaH64T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override SINK = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH64SinkF16S` off `FaH64T` with the workgroups tile-first: the alternate `fa_khr_h64_sink_f16_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h64_sink_f16_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h64_sink_f16_cls", alt_bit = 8)]
class FaKhrH64SinkF16Tf : FaH64T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override SINK = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h128_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH128 : FaH128T {
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH128` off `FaH128T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h128_cls_s", wg_twin_of = "fa_khr_h128_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH128S : FaH128T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH128S` off `FaH128T` with the workgroups tile-first: the alternate `fa_khr_h128_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h128_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h128_cls", alt_bit = 8)]
class FaKhrH128Tf : FaH128T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h128_bidir_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH128Bidir : FaH128T {
    override KHR = true
    override CAUSAL = false
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH128Bidir` off `FaH128T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h128_bidir_cls_s", wg_twin_of = "fa_khr_h128_bidir_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH128BidirS : FaH128T {
    override QPV_WORDS = 2048u
    override KHR = true
    override CAUSAL = false
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH128BidirS` off `FaH128T` with the workgroups tile-first: the alternate `fa_khr_h128_bidir_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h128_bidir_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h128_bidir_cls", alt_bit = 8)]
class FaKhrH128BidirTf : FaH128T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    override CAUSAL = false
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h128_f16_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH128F16 : FaH128T {
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH128F16` off `FaH128T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h128_f16_cls_s", wg_twin_of = "fa_khr_h128_f16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH128F16S : FaH128T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH128F16S` off `FaH128T` with the workgroups tile-first: the alternate `fa_khr_h128_f16_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h128_f16_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h128_f16_cls", alt_bit = 8)]
class FaKhrH128F16Tf : FaH128T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256 : FaH256T {
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256` off `FaH256T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h256_cls_s", wg_twin_of = "fa_khr_h256_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH256S : FaH256T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256S` off `FaH256T` with the workgroups tile-first: the alternate `fa_khr_h256_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h256_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h256_cls", alt_bit = 8)]
class FaKhrH256Tf : FaH256T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_f16_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256F16 : FaH256T {
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256F16` off `FaH256T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h256_f16_cls_s", wg_twin_of = "fa_khr_h256_f16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH256F16S : FaH256T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256F16S` off `FaH256T` with the workgroups tile-first: the alternate `fa_khr_h256_f16_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h256_f16_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h256_f16_cls", alt_bit = 8)]
class FaKhrH256F16Tf : FaH256T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the gated flash tile at head 256 (`FaH256T` under `GATED`, the template the CUDA home stamps too), the KHR arm: the Qwen3.5 / Qwen3.6 attention shape off cm2
[vk_dispatch(name = "fa_khr_h256_g_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256G : FaH256T {
    override KHR = true
    typedef OT = float
    override GATED = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256G` off `FaH256T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h256_g_cls_s", wg_twin_of = "fa_khr_h256_g_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GS : FaH256T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float
    override GATED = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256GS` off `FaH256T` with the workgroups tile-first: the alternate `fa_khr_h256_g_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h256_g_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h256_g_cls", alt_bit = 8)]
class FaKhrH256GTf : FaH256T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float
    override GATED = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the gated KHR tile of an indexer layer's window (`QSA`): the rows' masks at binding 4, f32 and f16 out, each with its
//! small-slab twin and its tile-first alternate
[vk_dispatch(name = "fa_khr_h256_g_qsa_cls", kernel = "run", family = "fa_khr_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GQsa : FaH256T {
    override KHR = true
    typedef OT = float
    override GATED = true
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_g_qsa_cls_s", wg_twin_of = "fa_khr_h256_g_qsa_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GQsaS : FaH256T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float
    override GATED = true
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_g_qsa_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h256_g_qsa_cls", alt_bit = 8)]
class FaKhrH256GQsaTf : FaH256T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float
    override GATED = true
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_g_f16_qsa_cls", kernel = "run", family = "fa_khr_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GF16Qsa : FaH256T {
    override KHR = true
    override FPAD = 4u   //! the padded rows sit inside the big slab's QPV_WORDS: the stamp stays over a small device's cap, which takes its `_s` twin
    override FS_WORDS = 1088u
    override FP_WORDS = 576u
    typedef OT = float16
    override OUT16 = true
    override GATED = true
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_g_f16_qsa_cls_s", wg_twin_of = "fa_khr_h256_g_f16_qsa_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GF16QsaS : FaH256T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override GATED = true
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_g_f16_qsa_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h256_g_f16_qsa_cls", alt_bit = 8)]
class FaKhrH256GF16QsaTf : FaH256T {
    override TFIRST = true
    override FPAD = 4u
    override FS_WORDS = 1088u
    override FP_WORDS = 576u
    override QPV_WORDS = 2112u
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override GATED = true
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the KHR tile of an indexer layer's window with no gate - a tq4 mirror's window, whose un-rotation gates the rows after the
//! tile - with its small-slab twin and its tile-first alternate
[vk_dispatch(name = "fa_khr_h256_qsa_cls", kernel = "run", family = "fa_khr_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256Qsa : FaH256T {
    override KHR = true
    typedef OT = float
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_qsa_cls_s", wg_twin_of = "fa_khr_h256_qsa_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH256QsaS : FaH256T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_qsa_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h256_qsa_cls", alt_bit = 8)]
class FaKhrH256QsaTf : FaH256T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float
    override QSA = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! ... its f16-out twin (`FaH256T` under `GATED` and `OUT16`): the store lands the `wo` feed plane
[vk_dispatch(name = "fa_khr_h256_g_f16_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GF16 : FaH256T {
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override GATED = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256GF16` off `FaH256T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h256_g_f16_cls_s", wg_twin_of = "fa_khr_h256_g_f16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GF16S : FaH256T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override GATED = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256GF16S` off `FaH256T` with the workgroups tile-first: the alternate `fa_khr_h256_g_f16_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h256_g_f16_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h256_g_f16_cls", alt_bit = 8)]
class FaKhrH256GF16Tf : FaH256T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override GATED = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_cap_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256Cap : FaH256T {
    override KHR = true
    typedef OT = float
    override CAP = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256Cap` off `FaH256T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h256_cap_cls_s", wg_twin_of = "fa_khr_h256_cap_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH256CapS : FaH256T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float
    override CAP = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256CapS` off `FaH256T` with the workgroups tile-first: the alternate `fa_khr_h256_cap_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h256_cap_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h256_cap_cls", alt_bit = 8)]
class FaKhrH256CapTf : FaH256T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float
    override CAP = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h256_cap_f16_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256CapF16 : FaH256T {
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override CAP = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256CapF16` off `FaH256T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h256_cap_f16_cls_s", wg_twin_of = "fa_khr_h256_cap_f16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH256CapF16S : FaH256T {
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override CAP = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH256CapF16S` off `FaH256T` with the workgroups tile-first: the alternate `fa_khr_h256_cap_f16_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h256_cap_f16_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h256_cap_f16_cls", alt_bit = 8)]
class FaKhrH256CapF16Tf : FaH256T {
    override TFIRST = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float16
    override OUT16 = true
    override CAP = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h512_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH512 : FaH512T {
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

[vk_dispatch(name = "fa_khr_h512_f16_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH512F16 : FaH512T {
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH512` off `FaH512T` with the P x V stash at half the 512 head, a step's P x V in two passes: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h512_cls_s", wg_twin_of = "fa_khr_h512_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH512S : FaH512T {
    override PVHALF = true
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH512S` off `FaH512T` with the workgroups tile-first: the alternate `fa_khr_h512_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h512_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h512_cls", alt_bit = 8)]
class FaKhrH512Tf : FaH512T {
    override TFIRST = true
    override PVHALF = true
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH512F16` off `FaH512T` with the P x V stash at half the 512 head, a step's P x V in two passes: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_h512_f16_cls_s", wg_twin_of = "fa_khr_h512_f16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrH512F16S : FaH512T {
    override PVHALF = true
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrH512F16S` off `FaH512T` with the workgroups tile-first: the alternate `fa_khr_h512_f16_cls`'s slot builds under `VK_ALT_FA_TFIRST`
[vk_dispatch(name = "fa_khr_h512_f16_tf_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "fa_khr_h512_f16_cls", alt_bit = 8)]
class FaKhrH512F16Tf : FaH512T {
    override TFIRST = true
    override PVHALF = true
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the refusals are `panic`s, not `verify`s: a `verify` prints a stack walk before it throws, and the refusal cell probes them under `recover`
def private fa_stamp_refuse(khr : bool; hs : int64; gated, cap, sink, f16, bidir : bool) {
    if (bidir && (gated || cap || sink || f16)) {
        panic("vk flash: the bidirectional stamps take no gate, cap, sink or f16 output")
    }
    if (bidir && hs != 64l && hs != 128l) {
        panic("vk flash: the bidirectional stamps serve head sizes 64 and 128 alone")
    }
    if (khr && hs == 96l) {
        panic("vk flash: the KHR flash tile has no head-96 stamp (its lane map walks the head in 64-wide halves)")
    }
    if (cap && hs != 256l) {
        panic("vk flash: the softcap stamps serve head size 256 alone")
    }
    if (gated && hs != 256l) {
        panic("vk flash: the gated stamps serve head size 256 alone")
    }
    if (sink && hs != 64l) {   //! the gated and capped stamps sit at 256 alone (above), so this one test also keeps the sinks off them
        panic("vk flash: the sink stamps serve head size 64 alone")
    }
    if (hs != 64l && hs != 96l && hs != 128l && hs != 256l && hs != 512l) {
        panic("vk flash: a stamp for a head size the tile never serves")
    }
}

//! the decode form of the KHR flash tile at the 512 head (`FaH512T`): the rows of one session and a K/V head's query heads as the tile's rows, a
//! key piece a workgroup, the pieces left for the decode attention's combine-only dispatch
[vk_dispatch(name = "fa_khr_dec_h512_cls", kernel = "run", family = "fa_khr_dec_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrDecH512 : FaH512T {
    override DEC = true
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrDecH512` off `FaH512T` with the P x V stash at half the head: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_dec_h512_cls_s", wg_twin_of = "fa_khr_dec_h512_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrDecH512S : FaH512T {
    override DEC = true
    override PVHALF = true
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the decode form of the KHR flash tile at the 256 head (`FaH256T`)
[vk_dispatch(name = "fa_khr_dec_h256_cls", kernel = "run", family = "fa_khr_dec_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrDecH256 : FaH256T {
    override DEC = true
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrDecH256` off `FaH256T` with the q tile and the P x V stash at the 256 head's size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_dec_h256_cls_s", wg_twin_of = "fa_khr_dec_h256_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrDecH256S : FaH256T {
    override DEC = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the decode form of the KHR flash tile at the 128 head (`FaH128T`): the block drafter's dense layers
[vk_dispatch(name = "fa_khr_dec_h128_cls", kernel = "run", family = "fa_khr_dec_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrDecH128 : FaH128T {
    override DEC = true
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaKhrDecH128` off `FaH128T` with the q tile and the P x V stash at the small size: the stamp its pipe slot builds where the shared-memory cap is under its own footprint
[vk_dispatch(name = "fa_khr_dec_h128_cls_s", wg_twin_of = "fa_khr_dec_h128_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class FaKhrDecH128S : FaH128T {
    override DEC = true
    override QPV_WORDS = 2048u
    override KHR = true
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H64Blk` off `FaT` (through `FaH64T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h64_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H64Blk : FaH64T {
    typedef OT = float
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H64F16Blk` off `FaT` (through `FaH64T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h64_f16_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H64F16Blk : FaH64T {
    typedef OT = float16
    override OUT16 = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H64SinkBlk` off `FaT` (through `FaH64T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h64_sink_blk_cls", kernel = "run", family = "fa_cm2_sink_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H64SinkBlk : FaH64T {
    typedef OT = float
    override SINK = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H64SinkF16Blk` off `FaT` (through `FaH64T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h64_sink_f16_blk_cls", kernel = "run", family = "fa_cm2_sink_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H64SinkF16Blk : FaH64T {
    typedef OT = float16
    override OUT16 = true
    override SINK = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H128Blk` off `FaT` (through `FaH128T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h128_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H128Blk : FaH128T {
    typedef OT = float
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H128F16Blk` off `FaT` (through `FaH128T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h128_f16_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H128F16Blk : FaH128T {
    typedef OT = float16
    override OUT16 = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H96Blk` off `FaT` (through `FaH96T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h96_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H96Blk : FaH96T {
    typedef OT = float
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H96F16Blk` off `FaT` (through `FaH96T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h96_f16_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H96F16Blk : FaH96T {
    typedef OT = float16
    override OUT16 = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256Blk` off `FaT` (through `FaH256T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256Blk : FaH256T {
    typedef OT = float
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256F16Blk` off `FaT` (through `FaH256T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256_f16_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256F16Blk : FaH256T {
    typedef OT = float16
    override OUT16 = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256GBlk` off `FaT` (through `FaH256T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256_g_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256GBlk : FaH256T {
    typedef OT = float
    override GATED = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256GF16Blk` off `FaT` (through `FaH256T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256_g_f16_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256GF16Blk : FaH256T {
    typedef OT = float16
    override OUT16 = true
    override GATED = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256GQsaBlk` off `FaT` (through `FaH256T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256_g_qsa_blk_cls", kernel = "run", family = "fa_cm2_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256GQsaBlk : FaH256T {
    typedef OT = float
    override GATED = true
    override QSA = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256GF16QsaBlk` off `FaT` (through `FaH256T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256_g_f16_qsa_blk_cls", kernel = "run", family = "fa_cm2_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256GF16QsaBlk : FaH256T {
    typedef OT = float16
    override OUT16 = true
    override GATED = true
    override QSA = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256QsaBlk` off `FaT` (through `FaH256T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256_qsa_blk_cls", kernel = "run", family = "fa_cm2_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256QsaBlk : FaH256T {
    typedef OT = float
    override QSA = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256WBlk` off `FaT` (through `FaH256WT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256w_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256WBlk : FaH256WT {
    typedef OT = float
    override KVCODEC = true
    override LANES = 256u

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256WF16Blk` off `FaT` (through `FaH256WT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256w_f16_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256WF16Blk : FaH256WT {
    typedef OT = float16
    override OUT16 = true
    override KVCODEC = true
    override LANES = 256u

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256WGBlk` off `FaT` (through `FaH256WT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256w_g_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256WGBlk : FaH256WT {
    typedef OT = float
    override GATED = true
    override KVCODEC = true
    override LANES = 256u

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256WGF16Blk` off `FaT` (through `FaH256WT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256w_g_f16_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256WGF16Blk : FaH256WT {
    typedef OT = float16
    override OUT16 = true
    override GATED = true
    override KVCODEC = true
    override LANES = 256u

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256CapBlk` off `FaT` (through `FaH256T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256_cap_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256CapBlk : FaH256T {
    typedef OT = float
    override CAP = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H256CapF16Blk` off `FaT` (through `FaH256T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h256_cap_f16_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H256CapF16Blk : FaH256T {
    typedef OT = float16
    override OUT16 = true
    override CAP = true
    override KVCODEC = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! a head of 512 over a block codec's mirror: sixteen keys a step, so K's and V's staged rows fit the workgroup's memory together
[ |> template_struct_instance]
class template FaBlkCm2H512T : FaT {
    override HS = 512u
    override KVCODEC = true
    override BC = 16u
    typedef QACC = coopmatWgAcc_f32_64x512
    typedef QA = coopmatWgA_f16_64x512
    typedef OF = coopmatWgAcc_f16_64x512
    typedef SACC = coopmatWgAcc_f32_64x16
    typedef PA = coopmatWgA_f16_64x16
    typedef KB = coopmatWgB_f16_512x16
    typedef VB = coopmatWgB_f16_16x512
    typedef ONE = coopmatWgB_f16_16x16
}

//! `FaCm2H512Blk` off `FaT` (through `FaBlkCm2H512T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h512_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H512Blk : FaBlkCm2H512T {
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! `FaCm2H512F16Blk` off `FaT` (through `FaBlkCm2H512T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_cm2_h512_f16_blk_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class FaCm2H512F16Blk : FaBlkCm2H512T {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_body()
    }
}

//! the KHR flash tile over a block codec's mirror: `NR` groups of sixteen query rows of one head, `BC` keys a step decoded once into
//! the workgroup's memory for every row, the query tile and the output sums in registers, `SGS / NR` subgroups a group
[ |> template_struct_instance]
class template FaBlkT : KvBlkRunT {
    override KVCODEC = true
    @ssbo @binding = 0 qpanel : array<float>     //! the prepped/roped window q rows (window-local)
    @ssbo @binding = 3 outp : array<OT>          //! attention out plane (rows x qd)
    @ssbo @binding = 4 @role = "weight" @template_gate = SINK sinks : array<float>   //! the per-head sink logits, `pa.sinkoff` the layer's row
    @ssbo @binding = 4 @role = "read" @template_gate = QSA qmask : array<uint>       //! the window rows' indexer masks, a bit a block, `pa.qsa_mw` words a row
    @push_constant pa : FaArgs
    @template_constant HS : uint = 256u          //! the head width
    @template_constant BC : uint = 32u           //! the keys a step
    @template_constant NR : uint = 4u            //! the tile's groups of sixteen rows
    @template_constant SGS : uint = 8u           //! the workgroup's subgroups of 32 lanes
    @template_constant DSPLIT : bool = false     //! a group's subgroups split the head's columns under the scores, their partial sums added by the lanes; else the step's keys
    @template_constant OUT16 : bool = false
    @template_constant GATED : bool = false
    @template_constant CAP : bool = false
    @template_constant SINK : bool = false
    @template_constant QSA : bool = false
    @workgroup fk : uint[int(BC * (HS / 2u + FA_STAGE_PAD))]          //! the step's decoded rows, K then V, f16 pairs
    @workgroup fs : float[int(max(NR * 16u * BC, SGS * 256u))]        //! the scores; a subgroup's sixteen columns of sums under a flush and at the store
    @workgroup fp : uint[int(NR * 8u * BC)]                           //! P as f16 pairs
    @workgroup fal : float[int(NR * 16u)]                             //! a row's rescale of the sums that stand, then its inverse weight sum
    @workgroup ffl : uint[8]                                          //! a subgroup's word: a row of its lanes moved its max

    //! the lane's run decoded at word `sat` of the stage, `bb` the block's byte
    [spirv_inline]
    def stage_run(wr : KvBlkRun; bb, sat : uint) {
        for [unroll_full] (w in range(16)) {
            fk[sat + uint(w)] = run_pair(wr, bb, w)
        }
    }

    [arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs")]
    def fa_blk_body {   // nolint:STYLE037,STYLE038 - one barrier-coupled pass: the stages share the workgroup's planes
        let nheads = max(1u, pa.qd / HS)
        let h = gl_WorkGroupID.x % nheads
        let qt = gl_WorkGroupID.x / nheads
        let q0 = qt * (NR * 16u)
        let kvh = h / max(1u, pa.kv_mul)
        let tid = gl_LocalInvocationID.x
        let sg = tid / 32u
        let lane = tid % 32u
        let parts = SGS / NR                 // the subgroups of a row group
        let rg = sg / parts
        let part = sg % parts
        let lanes_a_row = 2u * SGS / NR
        let keys_a_lane = BC / lanes_a_row
        let row = tid / lanes_a_row
        let key0 = (tid % lanes_a_row) * keys_a_lane
        let hw = HS / 2u
        let stride = hw + FA_STAGE_PAD
        let cols = HS / parts                // the output columns a subgroup sums
        let qstride = pa.qstride == 0u ? pa.qd : pa.qstride
        let qhs = pa.qhs == 0u ? HS : pa.qhs
        let kvlen = pa.w0 + pa.rows
        if (tid < 8u) {
            ffl[tid] = 0u
        }
        // the tile's query rows, BC at a time through the stage, stay in the subgroup's registers
        var qf : coopmatA_f16_16x16[16]
        for [unroll_full] (round in range(int(NR * 16u / BC))) {
            for [unroll] (w in range(int(BC * HS / (SGS * 64u)))) {
                let at = tid + uint(w) * SGS * 32u
                let r = at / hw
                let qr = q0 + uint(round) * BC + r
                var pair = 0u
                if (qr < pa.rows) {
                    let src = (pa.row0 + qr) * qstride + h * qhs + (at % hw) * 2u
                    pair = packHalf2x16(float2(qpanel[src] * pa.scale, qpanel[src + 1u] * pa.scale))
                }
                fk[r * stride + at % hw] = pair
            }
            barrier()
            if (rg * 16u / BC == uint(round)) {
                for [unroll_full] (d in range(int(DSPLIT ? cols / 16u : HS / 16u))) {
                    coopmatLoad(qf[d], fk, int((rg * 16u % BC) * stride + (DSPLIT ? part * (cols / 2u) : 0u) + uint(d) * 8u), int(stride), 0)
                }
            }
            barrier()
        }
        let gq = pa.w0 + q0 + row
        let qbase = pa.w0 + q0
        let kend = pa.w0 + min(q0 + NR * 16u, pa.rows)
        let jlo = (pa.window != 0u && qbase > pa.window) ? ((qbase - pa.window) / BC) * BC : 0u
        let nsteps = (kend - jlo + BC - 1u) / BC
        var at_step = min(nsteps - 1u, uint(fract(float(gl_WorkGroupID.x) * 0.618034) * float(nsteps)))   // the golden ratio spreads any run of workgroups evenly over the keys
        let back = ((h ^ qt) & 1u) != 0u
        var left = nsteps
        var j = jlo + at_step * BC
        var m = -3.0e38
        var l = 0.0
        static_if (SINK) {
            m = sinks[pa.sinkoff + h]
            l = 1.0
        }
        var qsa_seen_blocks = 0u   // nolint:LINT010,LINT019 - the stamps with no indexer mask keep the zero
        var qsa_mask_word0 = 0u   // nolint:LINT010,LINT019 - as above
        static_if (QSA) {
            qsa_seen_blocks = (gq + 1u) / max(1u, pa.qsa_ratio)
            qsa_mask_word0 = (pa.row0 + min(q0 + row, pa.rows - 1u)) * pa.qsa_mw
        }
        var oacc : coopmatAcc_f32_16x16[8]
        for [unroll_full] (f in range(int(cols / 16u))) {
            coopmatFill(oacc[f], 0.0)
        }
        // the lane's staged run: one block of one key; a head of 64 leaves half of the lanes none
        let has_run = tid < BC * (HS / KQ_B32_ELEMS_U)
        let skey = tid / (HS / KQ_B32_ELEMS_U)
        let srun = tid % (HS / KQ_B32_ELEMS_U)
        let sat = skey * stride + srun * 16u
        var kr, vr : KvBlkRun
        var wb = head_row(pa.kvbase, min(j + skey, kvlen - 1u), pa.ring, pa.kvd, kvh, HS)
        if (has_run) {
            load_run(false, wb, srun, kr)
        }
        while [dont_unroll] (left != 0u) {
            let bb = block_byte(wb, srun)
            if (has_run) {
                stage_run(kr, bb, sat)
                load_run(true, wb, srun, vr)   // the step's values, asked for ahead: they fly under the scores
            }
            barrier()
            static_if (DSPLIT) {
                var s : coopmatAcc_f32_16x16
                coopmatFill(s, 0.0)
                for [unroll_full] (d in range(int(cols / 16u))) {
                    var kb : coopmatB_f16_16x16
                    coopmatLoad(kb, fk, int(part * (cols / 2u) + uint(d) * 8u), int(stride), 1)
                    s = coopmatMulAdd(qf[d], kb, s)
                }
                coopmatStore(s, fs, int(sg * 256u), 16, 0)
            } else {
                for [unroll_full] (kf in range(int(2u / parts))) {
                    var s : coopmatAcc_f32_16x16
                    coopmatFill(s, 0.0)
                    let kfrag = parts == 1u ? uint(kf) : part
                    for [unroll_full] (d in range(int(HS / 16u))) {
                        var kb : coopmatB_f16_16x16
                        coopmatLoad(kb, fk, int(kfrag * 16u * stride + uint(d) * 8u), int(stride), 1)
                        s = coopmatMulAdd(qf[d], kb, s)
                    }
                    coopmatStore(s, fs, int(rg * 16u * BC + kfrag * 16u), int(BC), 0)
                }
            }
            barrier()
            let m_old = m
            var mloc = -3.0e38
            var sv : float[16]
            var walk : QsaWalk
            static_if (QSA) {
                walk = qsa_walk_at(j + key0, pa.qsa_ratio, qsa_seen_blocks)
                walk.word = qmask[qsa_mask_word0 + min(walk.blk >> 5u, pa.qsa_mw - 1u)]
            }
            for [unroll_full] (c in range(int(keys_a_lane))) {
                let gk = j + key0 + uint(c)
                var raw = 0.0
                static_if (DSPLIT) {
                    for [unroll_full] (p in range(int(parts))) {
                        raw += fs[(rg * parts + uint(p)) * 256u + (row % 16u) * 16u + key0 + uint(c)]
                    }
                } else {
                    raw = fs[row * BC + key0 + uint(c)]
                }
                var drop = gk > gq || gk >= kvlen || (pa.window != 0u && gk + pa.window <= gq)
                static_if (QSA) {
                    var hides = false
                    qsa_walk_step(walk, pa.qsa_ratio, hides)
                    drop = drop || hides
                }
                sv[c] = drop ? -3.0e38 : (CAP ? softcap_exp(raw, pa.cap) : raw)
                mloc = max(mloc, sv[c])
            }
            mloc = max(mloc, subgroupShuffleXor(mloc, 1u))
            static_if (SGS >= NR * 2u) {
                mloc = max(mloc, subgroupShuffleXor(mloc, 2u))
            }
            static_if (SGS >= NR * 4u) {
                mloc = max(mloc, subgroupShuffleXor(mloc, 4u))
            }
            let moved = m_old < -1.0e37 || mloc > m_old + FA_LAZY_M
            let mt = moved ? max(m_old, mloc + FA_MAX_BIAS) : m_old
            var lloc = 0.0
            for [unroll_full] (c2 in range(int(keys_a_lane / 2u))) {
                let e0 = sv[c2 * 2] <= -1.0e38 ? 0.0 : exp(sv[c2 * 2] - mt)
                let e1 = sv[c2 * 2 + 1] <= -1.0e38 ? 0.0 : exp(sv[c2 * 2 + 1] - mt)
                fp[row * (BC / 2u) + key0 / 2u + uint(c2)] = packHalf2x16(float2(e0, e1))
                lloc += e0 + e1
            }
            lloc += subgroupShuffleXor(lloc, 1u)
            static_if (SGS >= NR * 2u) {
                lloc += subgroupShuffleXor(lloc, 2u)
            }
            static_if (SGS >= NR * 4u) {
                lloc += subgroupShuffleXor(lloc, 4u)
            }
            let alpha = exp(m_old - mt)
            l = l * alpha + lloc
            m = mt
            if (key0 == 0u) {
                fal[row] = alpha
            }
            let resc = subgroupAdd((mt != m_old && m_old > -1.0e37) ? 1.0 : 0.0)
            if (lane == 0u) {
                ffl[sg] = resc > 0.0 ? 1u : 0u
            }
            if (has_run) {
                stage_run(vr, bb, sat)
            }
            barrier()
            left--
            at_step = back ? (at_step == 0u ? nsteps - 1u : at_step - 1u) : (at_step + 1u == nsteps ? 0u : at_step + 1u)
            j = jlo + at_step * BC
            wb = head_row(pa.kvbase, min(j + skey, kvlen - 1u), pa.ring, pa.kvd, kvh, HS)
            if (left != 0u && has_run) {
                load_run(false, wb, srun, kr)   // the next step's keys fly under this one's values
            }
            if ((ffl[0] | ffl[1] | ffl[2] | ffl[3] | ffl[4] | ffl[5] | ffl[6] | ffl[7]) != 0u) {
                for [unroll_full] (f in range(int(cols / 16u))) {
                    coopmatStore(oacc[f], fs, int(sg * 256u), 16, 0)
                    barrier()
                    for [unroll_full] (z in range(8)) {
                        fs[sg * 256u + lane * 8u + uint(z)] *= fal[rg * 16u + lane / 2u]
                    }
                    barrier()
                    coopmatLoad(oacc[f], fs, int(sg * 256u), 16, 0)
                    barrier()
                }
            }
            for [unroll_full] (kf in range(int(BC / 16u))) {
                var pf : coopmatA_f16_16x16
                coopmatLoad(pf, fp, int(rg * 8u * BC + uint(kf) * 8u), int(BC / 2u), 0)
                for [unroll_full] (f in range(int(cols / 16u))) {
                    var vb : coopmatB_f16_16x16
                    coopmatLoad(vb, fk, int(uint(kf) * 16u * stride + part * (cols / 2u) + uint(f) * 8u), int(stride), 0)
                    oacc[f] = coopmatMulAdd(pf, vb, oacc[f])
                }
            }
            barrier()
        }
        if (key0 == 0u) {
            fal[row] = 1.0 / l
        }
        for [unroll_full] (f in range(int(cols / 16u))) {
            coopmatStore(oacc[f], fs, int(sg * 256u), 16, 0)
            barrier()
            let orow = q0 + rg * 16u + lane / 2u
            if (orow < pa.rows) {
                let dim0 = part * cols + uint(f) * 16u + (lane % 2u) * 8u
                let inv = fal[rg * 16u + lane / 2u]
                for [unroll_full] (z in range(8)) {
                    var ov = fs[sg * 256u + lane * 8u + uint(z)] * inv
                    static_if (GATED) {
                        ov *= sigmoid_f32(qpanel[(pa.row0 + orow) * qstride + h * qhs + HS + dim0 + uint(z)])
                    }
                    static_if (OUT16) {
                        outp[(pa.row0 + orow) * pa.qd + h * HS + dim0 + uint(z)] = float16(ov)
                    } else {
                        outp[(pa.row0 + orow) * pa.qd + h * HS + dim0 + uint(z)] = ov
                    }
                }
            }
            barrier()
        }
    }
}

//! a head of 64: four subgroups, a row group each
[ |> template_struct_instance]
class template FaBlkH64T : FaBlkT {
    override HS = 64u
    override SGS = 4u
}

[ |> template_struct_instance]
class template FaBlkH128T : FaBlkT {
    override HS = 128u
    override SGS = 4u
}

//! a head of 512: two row groups of four subgroups, each with a quarter of the head's columns, sixteen keys a step
[ |> template_struct_instance]
class template FaBlkH512T : FaBlkT {
    override HS = 512u
    override BC = 16u
    override NR = 2u
    override DSPLIT = true
}

//! `FaKhrH64Blk` off `KvBlkRunT` (through `FaBlkH64T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h64_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH64Blk : FaBlkH64T {
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH64F16Blk` off `KvBlkRunT` (through `FaBlkH64T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h64_f16_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH64F16Blk : FaBlkH64T {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH64SinkBlk` off `KvBlkRunT` (through `FaBlkH64T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h64_sink_blk_cls", kernel = "run", family = "fa_khr_sink_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH64SinkBlk : FaBlkH64T {
    typedef OT = float
    override SINK = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH64SinkF16Blk` off `KvBlkRunT` (through `FaBlkH64T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h64_sink_f16_blk_cls", kernel = "run", family = "fa_khr_sink_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH64SinkF16Blk : FaBlkH64T {
    typedef OT = float16
    override OUT16 = true
    override SINK = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH128Blk` off `KvBlkRunT` (through `FaBlkH128T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h128_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH128Blk : FaBlkH128T {
    typedef OT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH128F16Blk` off `KvBlkRunT` (through `FaBlkH128T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h128_f16_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH128F16Blk : FaBlkH128T {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH256Blk` off `KvBlkRunT` (through `FaBlkT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h256_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256Blk : FaBlkT {
    typedef OT = float

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH256F16Blk` off `KvBlkRunT` (through `FaBlkT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h256_f16_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256F16Blk : FaBlkT {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH256GBlk` off `KvBlkRunT` (through `FaBlkT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h256_g_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GBlk : FaBlkT {
    typedef OT = float
    override GATED = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH256GQsaBlk` off `KvBlkRunT` (through `FaBlkT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h256_g_qsa_blk_cls", kernel = "run", family = "fa_khr_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GQsaBlk : FaBlkT {
    typedef OT = float
    override GATED = true
    override QSA = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH256GF16QsaBlk` off `KvBlkRunT` (through `FaBlkT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h256_g_f16_qsa_blk_cls", kernel = "run", family = "fa_khr_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GF16QsaBlk : FaBlkT {
    typedef OT = float16
    override OUT16 = true
    override GATED = true
    override QSA = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH256QsaBlk` off `KvBlkRunT` (through `FaBlkT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h256_qsa_blk_cls", kernel = "run", family = "fa_khr_qsa_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256QsaBlk : FaBlkT {
    typedef OT = float
    override QSA = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH256GF16Blk` off `KvBlkRunT` (through `FaBlkT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h256_g_f16_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256GF16Blk : FaBlkT {
    typedef OT = float16
    override OUT16 = true
    override GATED = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH256CapBlk` off `KvBlkRunT` (through `FaBlkT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h256_cap_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256CapBlk : FaBlkT {
    typedef OT = float
    override CAP = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH256CapF16Blk` off `KvBlkRunT` (through `FaBlkT`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h256_cap_f16_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH256CapF16Blk : FaBlkT {
    typedef OT = float16
    override OUT16 = true
    override CAP = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH512Blk` off `KvBlkRunT` (through `FaBlkH512T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h512_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH512Blk : FaBlkH512T {
    typedef OT = float

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! `FaKhrH512F16Blk` off `KvBlkRunT` (through `FaBlkH512T`): a block codec's mirror read in place
[vk_dispatch(name = "fa_khr_h512_f16_blk_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class FaKhrH512F16Blk : FaBlkH512T {
    typedef OT = float16
    override OUT16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        fa_blk_body()
    }
}

//! every flash stamp's stem, four a form - cm2 f32, KHR f32, cm2 f16, KHR f16 - over the forms h64, h128, h256, h512, gated h256,
//! capped h256, the h64 sink, the h64 and h128 bidirectional twins, h96 (cm2 alone) and the wide h256 pair, plain and gated (cm2
//! alone), then the same forms over a block codec's mirror (`KVCODEC`); `-` where a form has no such stamp
let private FA_STAMPS = "fa_cm2_h64 fa_khr_h64 fa_cm2_h64_f16 fa_khr_h64_f16 fa_cm2_h128 fa_khr_h128 fa_cm2_h128_f16 fa_khr_h128_f16 fa_cm2_h256 fa_khr_h256 fa_cm2_h256_f16 fa_khr_h256_f16 fa_cm2_h512 fa_khr_h512 fa_cm2_h512_f16 fa_khr_h512_f16 fa_cm2_h256_g fa_khr_h256_g fa_cm2_h256_g_f16 fa_khr_h256_g_f16 fa_cm2_h256_cap fa_khr_h256_cap fa_cm2_h256_cap_f16 fa_khr_h256_cap_f16 fa_cm2_h64_sink fa_khr_h64_sink fa_cm2_h64_sink_f16 fa_khr_h64_sink_f16 fa_cm2_h64_bidir fa_khr_h64_bidir - - fa_cm2_h128_bidir fa_khr_h128_bidir - - fa_cm2_h96 - fa_cm2_h96_f16 - fa_cm2_h256w - fa_cm2_h256w_f16 - fa_cm2_h256w_g - fa_cm2_h256w_g_f16 - fa_cm2_h64_blk fa_khr_h64_blk fa_cm2_h64_f16_blk fa_khr_h64_f16_blk fa_cm2_h128_blk fa_khr_h128_blk fa_cm2_h128_f16_blk fa_khr_h128_f16_blk fa_cm2_h256_blk fa_khr_h256_blk fa_cm2_h256_f16_blk fa_khr_h256_f16_blk fa_cm2_h512_blk fa_khr_h512_blk fa_cm2_h512_f16_blk fa_khr_h512_f16_blk fa_cm2_h256_g_blk fa_khr_h256_g_blk fa_cm2_h256_g_f16_blk fa_khr_h256_g_f16_blk fa_cm2_h256_cap_blk fa_khr_h256_cap_blk fa_cm2_h256_cap_f16_blk fa_khr_h256_cap_f16_blk fa_cm2_h64_sink_blk fa_khr_h64_sink_blk fa_cm2_h64_sink_f16_blk fa_khr_h64_sink_f16_blk - - - - - - - - fa_cm2_h96_blk - fa_cm2_h96_f16_blk - fa_cm2_h256w_blk - fa_cm2_h256w_f16_blk - fa_cm2_h256w_g_blk - fa_cm2_h256w_g_f16_blk -"

let private FA_STAMP_BLK = 48   //! FA_STAMPS' first stamp over a block codec's mirror

//! the flash stamp's ordinal in FA_STAMPS, once the refusals passed
def private fa_stamp_key(khr : bool; hs : int64; gated, cap, sink, f16, bidir : bool; wide : bool = false; kvq : bool = false) : int {
    fa_stamp_refuse(khr, hs, gated, cap, sink, f16, bidir)
    if (wide && (khr || hs != 256l || cap || sink || bidir)) {
        panic("vk flash: the wide stamps serve the cm2 tile at head size 256 alone, plain or gated")
    }
    if (kvq && bidir) {
        panic("vk flash: the bidirectional stamps read no block codec's mirror")
    }
    let kvq_base = kvq ? FA_STAMP_BLK : 0
    return kvq_base + (gated ? 11 : 10) * 4 + (f16 ? 2 : 0) if (wide)
    let form = bidir ? (hs == 64l ? 7 : 8) : (sink ? 6 : (hs == 64l ? 0 : (hs == 128l ? 1 : (hs == 96l ? 9 : (hs == 512l ? 3 : (gated ? 4 : (cap ? 5 : 2)))))))
    return kvq_base + form * 4 + (f16 ? 2 : 0) + (khr ? 1 : 0)
}

//! `bidir` picks the vision towers' bidirectional twins (h64 and h128, f32 output, no gate, cap or sink)
def fa_stamp_ensure(khr : bool; hs : int64; gated, cap, sink, f16 : bool; bidir : bool = false; wide : bool = false; kvq : bool = false) : bool {   // nolint:STYLE037 — stamp_ladder's generated arms, one a flash stamp
    let key = fa_stamp_key(khr, hs, gated, cap, sink, f16, bidir, wide, kvq)
    var r = false
    stamp_ladder(key, FA_STAMPS) <| $() {
        r = stamp_ensure_cls()
    }
    return r
}

//! the ordinal a block-codec flash stamp reads mirror codec `kv` by
def fa_codec_of(kv : KVDtype) : uint => kv == KVDtype.nvfp4 ? FA_CODEC_NV4 : (kv == KVDtype.tq4 ? FA_CODEC_TQ4 : FA_CODEC_Q8)

def fa_stamp_pair_ensure(khr : bool; hs : int64; gated, cap, sink, with_f16 : bool; kvq : bool = false) : bool
    => (fa_stamp_ensure(khr, hs, gated, cap, sink, false, false, false, kvq)
        && (!with_f16 || fa_stamp_ensure(khr, hs, gated, cap, sink, true, false, false, kvq)))

//! the wide h256 stamps, plain or gated: a whole pass's twice-as-tall cm2 tile
def fa_stamp_wide_ensure(gated, with_f16 : bool; kvq : bool = false) : bool
    => (fa_stamp_ensure(false, 256l, gated, false, false, false, false, true, kvq)
        && (!with_f16 || fa_stamp_ensure(false, 256l, gated, false, false, true, false, true, kvq)))

//! the head-256 cm2 flash pass of `pc` is one the wide stamps serve: every position attended off the flat rows, no softcap
def fa_stamp_wide(khr : bool; hs : int64; sink : bool; pc : FaArgs) : bool
    => !khr && hs == 256l && !sink && pc.cap == 0.0 && pc.window == 0u && pc.ring == 0u

def fa_stamp_set(khr : bool; bufs : uint64 const[4]; sizes : int64 const[4]; gbits : uint const[4]) : VkDescriptorSet
    => khr ? set_fa_khr_cls(bufs, sizes, gbits) : set_fa_cm2_cls(bufs, sizes, gbits)

//! ... over a seat a binding
def fa_stamp_seat(khr : bool; at : RailBuf const[4]) : VkDescriptorSet => khr ? seat_fa_khr_cls(at) : seat_fa_cm2_cls(at)

//! the sink stamps' set: the four planes and the sink plane
def fa_stamp_sink_set(khr : bool; bufs : uint64 const[5]; sizes : int64 const[5]; gbits : uint const[5]) : VkDescriptorSet
    => khr ? set_fa_khr_sink_cls(bufs, sizes, gbits) : set_fa_cm2_sink_cls(bufs, sizes, gbits)

def fa_stamp_enc(khr : bool; hs : int64; gated, cap, sink, f16 : bool; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : FaArgs; wgs : int64; bidir : bool = false; wide : bool = false; kvq : bool = false) {   // nolint:STYLE037 — stamp_ladder's generated arms, one a flash stamp
    let key = fa_stamp_key(khr, hs, gated, cap, sink, f16, bidir, wide, kvq)
    stamp_ladder(key, FA_STAMPS) <| $() {
        stamp_enc_cls(raw, h, s, pc, wgs)
    }
}

//! the masked h256 stamps an indexer layer's window takes, the cm2 and the KHR one a form: gated, gated f16 out, ungated (a tq4
//! window's, its un-rotation gating the rows), then the same over a block codec's mirror
let private FA_QSA_STAMPS = "fa_cm2_h256_g_qsa fa_khr_h256_g_qsa fa_cm2_h256_g_f16_qsa fa_khr_h256_g_f16_qsa fa_cm2_h256_qsa fa_khr_h256_qsa fa_cm2_h256_g_qsa_blk fa_khr_h256_g_qsa_blk fa_cm2_h256_g_f16_qsa_blk fa_khr_h256_g_f16_qsa_blk fa_cm2_h256_qsa_blk fa_khr_h256_qsa_blk"

def private fa_qsa_stamp_key(khr, gated, f16, kvq : bool) : int => (kvq ? 6 : 0) + (!gated ? 4 : (f16 ? 2 : 0)) + (khr ? 1 : 0)

def fa_qsa_stamp_ensure(khr, gated, f16, kvq : bool) : bool {
    let key = fa_qsa_stamp_key(khr, gated, f16, kvq)
    var r = false
    stamp_ladder(key, FA_QSA_STAMPS) <| $() {
        r = stamp_ensure_cls()
    }
    return r
}

def fa_qsa_stamp_enc(khr, gated, f16, kvq : bool; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : FaArgs; wgs : int64) {
    let key = fa_qsa_stamp_key(khr, gated, f16, kvq)
    stamp_ladder(key, FA_QSA_STAMPS) <| $() {
        stamp_enc_cls(raw, h, s, pc, wgs)
    }
}

//! the gather stamps an indexer layer's window takes: f32 and f16 out, then the same over a block codec's mirror
let private FA_GATHER_STAMPS = "fa_gather_h256_g fa_gather_h256_g_f16 fa_gather_h256_g_blk fa_gather_h256_g_f16_blk"

def private fa_gather_stamp_key(f16, kvq : bool) : int => (kvq ? 2 : 0) + (f16 ? 1 : 0)

def fa_gather_stamp_ensure(f16, kvq : bool) : bool {
    let key = fa_gather_stamp_key(f16, kvq)
    var r = false
    stamp_ladder(key, FA_GATHER_STAMPS) <| $() {
        r = stamp_ensure_cls()
    }
    return r
}

def fa_gather_stamp_enc(f16, kvq : bool; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : FaArgs; wgs : int64) {
    let key = fa_gather_stamp_key(f16, kvq)
    stamp_ladder(key, FA_GATHER_STAMPS) <| $() {
        stamp_enc_cls(raw, h, s, pc, wgs)
    }
}

[vk_dispatch(name = "da_attn_bw_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnBW : DaAttnBWT {
    typedef KT = float

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_bw_body()
    }
}

// f16-mirror twin — convert-on-load, staging/compute stay f32
[vk_dispatch(name = "da_attn_bw_f16_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnBWF16 : DaAttnBWT {
    typedef KT = float16

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_bw_body()
    }
}

//! `DaAttnBWBlk` off `DaAttnBWT`: a block codec's mirror read in place
[vk_dispatch(name = "da_attn_bw_blk_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnBWBlk : DaAttnBWT {
    typedef KT = float
    override KVCODEC = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_bw_body()
    }
}

// batched causal attention over the decode mirrors (the template's run): K/V read at kbase/vbase,
// out = plain rows (no gating). Reduce order differs from the row kernel so the parity bar there
// is IDS; vs the shipped da_attn_b it is bit-exact
[vk_dispatch(name = "da_attn_b_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnB : DaAttnBT {
    typedef KT = float

    [spirv_kernel(local_size_x = 256)]
    def run {
        at_attn_body()
    }
}

// f16-mirror twin — convert-on-load, staging/compute stay f32
[vk_dispatch(name = "da_attn_b_f16_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnBF16 : DaAttnBT {
    typedef KT = float16

    [spirv_kernel(local_size_x = 256)]
    def run {
        at_attn_body()
    }
}

//! `DaAttnBBlk` off `DaAttnBT`: a block codec's mirror read in place
[vk_dispatch(name = "da_attn_b_blk_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnBBlk : DaAttnBT {
    typedef KT = float
    override KVCODEC = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        at_attn_body()
    }
}

//! DaAttnB's hs=128 twin on f16 MMAs; hs unread, baked to 128
[ |> template_struct_instance]
class template DaAttnBH128T {
    @ssbo @binding = 0 qpanel : array<float>   //! roped q rows
    @ssbo @binding = 1 kpanel : array<KT>      //! the K mirror plane (kbase offsets)
    @ssbo @binding = 2 vpanel : array<KT>      //! the V mirror plane (vbase offsets)
    @ssbo @binding = 3 outp : array<float>     //! attention out rows
    @push_constant pa : DaAttnBArgs
    @workgroup fbq : uint[2048]    //! the 32-row q tile, f16 pairs
    @workgroup fbkv : uint[2048]   //! one 32-row K/V stage, f16 pairs
    @workgroup fbp : float[1024]   //! the 32x32 score/probability tile
    @workgroup fbm : float[32]     //! per-row online-softmax state
    @workgroup fbl : float[32]
    @workgroup fba : float[32]

    [spirv_inline]
    def da_attn_bh128_body {   // nolint:STYLE037,STYLE038 — the verbatim flash pass, parity-locked to the shipped kernel
        let qd = pa.nh * 128u
        let qhs = pa.qhs == 0u ? 128u : pa.qhs
        let qrow = pa.nh * qhs
        let qtiles = (pa.npos + 31u) / 32u
        let h = gl_WorkGroupID.x / qtiles
        let q0 = (gl_WorkGroupID.x % qtiles) * 32u
        let tid = gl_LocalInvocationID.x
        let warp = tid / 32u
        let kvh = h / pa.kv_mul
        var i = tid
        while (i < 2048u) {
            let qr = q0 + i / 64u
            let jp = (i % 64u) * 2u
            if (qr < pa.npos) {
                let src = (pa.row0 + qr) * qrow + h * qhs + jp
                fbq[i] = packHalf2x16(float2(qpanel[src], qpanel[src + 1u]))
            } else {
                fbq[i] = 0u
            }
            i += 128u
        }
        if (tid < 32u) {
            fbm[tid] = -3.0e38
            fbl[tid] = 0.0
        }
        var o : float[32]   //! 2 rows x 16 cols per thread
        for (z in range(32)) {
            o[z] = 0.0
        }
        let orow0 = (tid / 8u) * 2u
        let oe = (tid % 8u) * 16u
        let srow = tid / 4u
        let cb = (tid % 4u) * 8u
        let lane4 = tid % 4u
        barrier()
        let br = warp / 2u
        let bc = warp % 2u
        var qa : coopmatA_f16_16x16[8]
        for [unroll_full] (c in range(8)) {
            coopmatLoad(qa[c], fbq, int(br * 16u) * 64 + c * 8, 64, 0)
        }
        let kend = pa.w0 + min(q0 + 32u, pa.npos)
        var k0 = (pa.window != 0u && pa.w0 + q0 > pa.window) ? ((pa.w0 + q0 - pa.window) / 32u) * 32u : 0u   //! a sliding layer's first K stage under the tile's first query's window
        while (k0 < kend) {
            i = tid
            while (i < 2048u) {
                let kr = k0 + i / 64u
                let jp = (i % 64u) * 2u
                if (kr < kend) {
                    let src = pa.kbase + kv_ring_row(kr, pa.ring) * pa.kvd + kvh * 128u + jp
                    fbkv[i] = packHalf2x16(float2(float(kpanel[src]), float(kpanel[src + 1u])))   // nolint:PERF020,LINT019 -- KT convert-on-load; a no-op only in the f32 stamp
                } else {
                    fbkv[i] = 0u
                }
                i += 128u
            }
            barrier()
            var acc : coopmatAcc_f32_16x16
            var kb : coopmatB_f16_16x16
            for [unroll_full] (c in range(8)) {
                coopmatLoad(kb, fbkv, int(bc * 16u) * 64 + c * 8, 64, 1)
                acc = coopmatMulAdd(qa[c], kb, acc)
            }
            coopmatStore(acc, fbp, int(br * 16u) * 32 + int(bc * 16u), 32, 0)
            barrier()
            let gq = pa.w0 + q0 + srow
            let m_old = fbm[srow]
            var mloc = -3.0e38
            for [unroll] (j in range(8)) {
                let idx = srow * 32u + cb + uint(j)
                let gk = k0 + cb + uint(j)
                let inwin = pa.window == 0u || gk + pa.window > gq
                let s = (gk <= gq && inwin && q0 + srow < pa.npos && gk < kend) ? attn_softcap(fbp[idx] * pa.scale, pa.cap) : -3.0e38
                fbp[idx] = s
                mloc = max(mloc, s)
            }
            mloc = max(mloc, subgroupShuffleXor(mloc, 1u))
            mloc = max(mloc, subgroupShuffleXor(mloc, 2u))
            let mt = max(m_old, mloc)
            var lloc = 0.0
            for [unroll] (j in range(8)) {
                let idx = srow * 32u + cb + uint(j)
                let e = exp(fbp[idx] - mt)
                fbp[idx] = e
                lloc += e
            }
            lloc += subgroupShuffleXor(lloc, 1u)
            lloc += subgroupShuffleXor(lloc, 2u)
            if (lane4 == 0u) {
                let alpha = exp(m_old - mt)
                fbl[srow] = fbl[srow] * alpha + lloc
                fbm[srow] = mt
                fba[srow] = alpha
            }
            barrier()
            i = tid
            while (i < 2048u) {   //! V tile reuses the K staging
                let kr = k0 + i / 64u
                let jp = (i % 64u) * 2u
                if (kr < kend) {
                    let src = pa.vbase + kv_ring_row(kr, pa.ring) * pa.kvd + kvh * 128u + jp
                    fbkv[i] = packHalf2x16(float2(float(vpanel[src]), float(vpanel[src + 1u])))   // nolint:PERF020,LINT019 -- KT convert-on-load; a no-op only in the f32 stamp
                } else {
                    fbkv[i] = 0u
                }
                i += 128u
            }
            barrier()
            let av0 = fba[orow0]
            let av1 = fba[orow0 + 1u]
            for (z in range(16)) {
                o[z] *= av0
                o[16 + z] *= av1
            }
            var c2 = 0u
            while (c2 < 32u) {
                let pw0 = fbp[orow0 * 32u + c2]
                let pw1 = fbp[(orow0 + 1u) * 32u + c2]
                let vb = c2 * 64u + oe / 2u
                for [unroll] (zp in range(8)) {
                    let pair = unpackHalf2x16(fbkv[vb + uint(zp)])
                    o[zp * 2] += pw0 * pair.x
                    o[zp * 2 + 1] += pw0 * pair.y
                    o[16 + zp * 2] += pw1 * pair.x
                    o[16 + zp * 2 + 1] += pw1 * pair.y
                }
                c2++
            }
            barrier()
            k0 += 32u
        }
        if (q0 + orow0 < pa.npos) {
            let inv0 = 1.0 / fbl[orow0]
            let ob0 = (pa.row0 + q0 + orow0) * qd + h * 128u + oe
            let gb0 = (pa.row0 + q0 + orow0) * qrow + h * qhs + 128u + oe
            for (z in range(16)) {
                var v = o[z] * inv0
                if (pa.gated != 0u) {
                    v = sig_gate(v, qpanel[gb0 + uint(z)])
                }
                outp[ob0 + uint(z)] = v
            }
        }
        if (q0 + orow0 + 1u < pa.npos) {
            let inv1 = 1.0 / fbl[orow0 + 1u]
            let ob1 = (pa.row0 + q0 + orow0 + 1u) * qd + h * 128u + oe
            let gb1 = (pa.row0 + q0 + orow0 + 1u) * qrow + h * qhs + 128u + oe
            for (z in range(16)) {
                var v = o[16 + z] * inv1
                if (pa.gated != 0u) {
                    v = sig_gate(v, qpanel[gb1 + uint(z)])
                }
                outp[ob1 + uint(z)] = v
            }
        }
    }
}

[vk_dispatch(name = "da_attn_b_h128_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnBH128 : DaAttnBH128T {
    typedef KT = float

    [spirv_kernel(local_size_x = 128)]
    def run {
        da_attn_bh128_body()
    }
}

// f16-mirror twin — the tiles were f16 all along, only the plane loads change
[vk_dispatch(name = "da_attn_b_h128_f16_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnBH128F16 : DaAttnBH128T {
    typedef KT = float16

    [spirv_kernel(local_size_x = 128)]
    def run {
        da_attn_bh128_body()
    }
}

//! The chunked prefill attention's stamp: the h128 coopmat twin under `h128`, the wide pass under `wide` (a head past 256),
//! else the narrow pass; `f16` picks each one's f16-mirror twin, `kvq` the block codecs' (the h128 twin has none)
def da_attn_b_stamp_ensure(h128, wide, f16 : bool; kvq : bool = false) : bool {
    if (kvq) return wide ? ensure_da_attn_bw_blk_cls() : ensure_da_attn_b_blk_cls()
    if (h128) return f16 ? ensure_da_attn_b_h128_f16_cls() : ensure_da_attn_b_h128_cls()
    if (wide) return f16 ? ensure_da_attn_bw_f16_cls() : ensure_da_attn_bw_cls()
    return f16 ? ensure_da_attn_b_f16_cls() : ensure_da_attn_b_cls()
}

//! ... its set
def da_attn_b_stamp_set(h128, wide, f16 : bool; bufs : uint64 const[4]; sizes : int64 const[4]; gbits : uint const[4]; kvq : bool = false) : VkDescriptorSet {
    if (kvq) return wide ? set_da_attn_bw_blk_cls(bufs, sizes, gbits) : set_da_attn_b_blk_cls(bufs, sizes, gbits)
    if (h128) return f16 ? set_da_attn_b_h128_f16_cls(bufs, sizes, gbits) : set_da_attn_b_h128_cls(bufs, sizes, gbits)
    if (wide) return f16 ? set_da_attn_bw_f16_cls(bufs, sizes, gbits) : set_da_attn_bw_cls(bufs, sizes, gbits)
    return f16 ? set_da_attn_b_f16_cls(bufs, sizes, gbits) : set_da_attn_b_cls(bufs, sizes, gbits)
}

//! ... and its dispatch
def da_attn_b_stamp_enc(h128, wide, f16 : bool; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : DaAttnBArgs; wgs : int64; kvq : bool = false) {
    if (kvq && wide) {
        enc_da_attn_bw_blk_cls(raw, h, s, pc, wgs)
    } elif (kvq) {
        enc_da_attn_b_blk_cls(raw, h, s, pc, wgs)
    } elif (h128 && f16) {
        enc_da_attn_b_h128_f16_cls(raw, h, s, pc, wgs)
    } elif (h128) {
        enc_da_attn_b_h128_cls(raw, h, s, pc, wgs)
    } elif (wide && f16) {
        enc_da_attn_bw_f16_cls(raw, h, s, pc, wgs)
    } elif (wide) {
        enc_da_attn_bw_cls(raw, h, s, pc, wgs)
    } elif (f16) {
        enc_da_attn_b_f16_cls(raw, h, s, pc, wgs)
    } else {
        enc_da_attn_b_cls(raw, h, s, pc, wgs)
    }
}

// ===== decode attention =====


[vk_dispatch(name = "da_attn_cls", grid = "wgs", params = "wgs : int64")]
class DaAttn : DaAttnT {
    typedef KT = float

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

//! the f16-mirror twin: convert-on-load, compute stays f32
[vk_dispatch(name = "da_attn_f16_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnF16 : DaAttnT {
    typedef KT = float16
    override KV16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

//! the f16 stamp of an indexer layer (`QSA`): its set is the f16 stamp's and the rows' pick lists (`QsaListT`)
[vk_dispatch(name = "da_attn_f16_qsa_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnF16Qsa : DaAttnT {
    typedef KT = float16
    override KV16 = true
    override QSA = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_g2_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnG2 : DaAttnT {
    typedef KT = float
    override G = 2

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_f16_g2_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnF16G2 : DaAttnT {
    typedef KT = float16
    override KV16 = true
    override G = 2

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_sink_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnSink : DaAttnT {
    typedef KT = float
    override SINK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_f16_sink_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnF16Sink : DaAttnT {
    typedef KT = float16
    override KV16 = true
    override SINK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_q8_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnQ8 : DaAttnT {
    typedef KT = uint
    override KVQ8 = true
    override KVBLK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_q8_g2_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnQ8G2 : DaAttnT {
    typedef KT = uint
    override KVQ8 = true
    override KVBLK = true
    override G = 2

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_q8_sink_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnQ8Sink : DaAttnT {
    typedef KT = uint
    override KVQ8 = true
    override KVBLK = true
    override SINK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_tq4_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnTq4 : DaAttnT {
    typedef KT = uint
    override KVTQ4 = true
    override KVBLK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_tq4_g2_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnTq4G2 : DaAttnT {
    typedef KT = uint
    override KVTQ4 = true
    override KVBLK = true
    override G = 2

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_tq4_sink_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnTq4Sink : DaAttnT {
    typedef KT = uint
    override KVTQ4 = true
    override KVBLK = true
    override SINK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

//! the nvfp4-mirror stamps (`DaAttnT` under `KVNV4`): the query stays float, a mirror byte's two quants decoded in arithmetic
[vk_dispatch(name = "da_attn_nv4_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnNv4 : DaAttnT {
    typedef KT = uint
    override KVNV4 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_nv4_g2_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnNv4G2 : DaAttnT {
    typedef KT = uint
    override KVNV4 = true
    override G = 2

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_nv4_sink_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnNv4Sink : DaAttnT {
    typedef KT = uint
    override KVNV4 = true
    override SINK = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

//! the q8_0, tq4 and nvfp4 mirrors' stamps of an indexer layer (`QSA`): each its codec's row stamp over the rows' pick lists
[vk_dispatch(name = "da_attn_q8_qsa_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnQ8Qsa : DaAttnT {
    typedef KT = uint
    override KVQ8 = true
    override KVBLK = true
    override QSA = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_tq4_qsa_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnTq4Qsa : DaAttnT {
    typedef KT = uint
    override KVTQ4 = true
    override KVBLK = true
    override QSA = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

[vk_dispatch(name = "da_attn_nv4_qsa_cls", grid = "wgs", params = "wgs : int64")]
class DaAttnNv4Qsa : DaAttnT {
    typedef KT = uint
    override KVNV4 = true
    override QSA = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        da_attn_body()
    }
}

//! The decode attention's slab: the four-head group, the two-head one, or the sink stamp (four heads, the sink plane bound).
enum DaSlab {
    four
    two
    sink
}

//! The slab a layer's attention takes: the sink stamp on a model with attention sinks, else the two-head slab where
//! `da_slab_is_g2`, else the four-head one.
def da_slab_of(has_sinks : bool; kv_mul : int64) : DaSlab => has_sinks ? DaSlab.sink : (da_slab_is_g2(kv_mul) ? DaSlab.two : DaSlab.four)

//! every decode attention stamp's stem, a `DaSlab` each over the mirror codecs in `KVDtype` order
let private DA_STAMPS = "da_attn da_attn_g2 da_attn_sink da_attn_f16 da_attn_f16_g2 da_attn_f16_sink da_attn_q8 da_attn_q8_g2 da_attn_q8_sink da_attn_tq4 da_attn_tq4_g2 da_attn_tq4_sink - - - da_attn_nv4 da_attn_nv4_g2 da_attn_nv4_sink"

def private da_stamp_key(dt : KVDtype; slab : DaSlab) : int => int(dt) * 3 + int(slab)

//! The decode attention stamp's name over a mirror in codec `dt` at `slab`: its `DA_STAMPS` stem, the census key less `_cls_spv`.
def da_attn_stamp_name(dt : KVDtype; slab : DaSlab) : string {
    let stems <- split(DA_STAMPS, " ")
    return stems[da_stamp_key(dt, slab)]
}

//! The decode attention's stamp over a mirror in codec `dt` at `slab`.
def da_attn_stamp_ensure(dt : KVDtype; slab : DaSlab) : bool {
    let key = da_stamp_key(dt, slab)
    var r = false
    stamp_ladder(key, DA_STAMPS) <| $() {
        r = stamp_ensure_cls()
    }
    return r
}

//! ... its set over the pass's eight planes and, ninth, the sink plane the sink stamps alone bind
def da_attn_stamp_set(dt : KVDtype; slab : DaSlab; bufs : uint64 const[9]; sizes : int64 const[9]; gbits : uint const[9]) : VkDescriptorSet {
    if (slab == DaSlab.sink) {
        if (dt == KVDtype.tq4) return set_da_attn_tq4_sink_cls(bufs, sizes, gbits)
        if (dt == KVDtype.q8_0) return set_da_attn_q8_sink_cls(bufs, sizes, gbits)
        if (dt == KVDtype.nvfp4) return set_da_attn_nv4_sink_cls(bufs, sizes, gbits)
        return dt == KVDtype.f16 ? set_da_attn_f16_sink_cls(bufs, sizes, gbits) : set_da_attn_sink_cls(bufs, sizes, gbits)
    }
    let bufs8 = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5], bufs[6], bufs[7])
    let sizes8 = fixed_array(sizes[0], sizes[1], sizes[2], sizes[3], sizes[4], sizes[5], sizes[6], sizes[7])
    let gbits8 = fixed_array(gbits[0], gbits[1], gbits[2], gbits[3], gbits[4], gbits[5], gbits[6], gbits[7])
    if (dt == KVDtype.tq4) return set_da_attn_tq4_cls(bufs8, sizes8, gbits8)
    if (dt == KVDtype.q8_0) return set_da_attn_q8_cls(bufs8, sizes8, gbits8)
    if (dt == KVDtype.nvfp4) return set_da_attn_nv4_cls(bufs8, sizes8, gbits8)
    return dt == KVDtype.f16 ? set_da_attn_f16_cls(bufs8, sizes8, gbits8) : set_da_attn_cls(bufs8, sizes8, gbits8)
}

//! An indexer layer's pick-list row stamp over a mirror in codec `dt`, an f16 mirror's where `dt` is no block codec.
def da_attn_qsa_ensure(dt : KVDtype) : bool {
    return ensure_da_attn_tq4_qsa_cls() if (dt == KVDtype.tq4)
    return ensure_da_attn_nv4_qsa_cls() if (dt == KVDtype.nvfp4)
    return ensure_da_attn_q8_qsa_cls() if (dt == KVDtype.q8_0)
    return ensure_da_attn_f16_qsa_cls()
}

//! ... its set over the row stamp's eight planes and, ninth, the rows' pick lists
def da_attn_qsa_set(dt : KVDtype; bufs : uint64 const[9]; sizes : int64 const[9]; gbits : uint const[9]) : VkDescriptorSet {
    return set_da_attn_tq4_qsa_cls(bufs, sizes, gbits) if (dt == KVDtype.tq4)
    return set_da_attn_nv4_qsa_cls(bufs, sizes, gbits) if (dt == KVDtype.nvfp4)
    return set_da_attn_q8_qsa_cls(bufs, sizes, gbits) if (dt == KVDtype.q8_0)
    return set_da_attn_f16_qsa_cls(bufs, sizes, gbits)
}

//! ... and its dispatch
def da_attn_qsa_enc(dt : KVDtype; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : DaAttnArgs; wgs : int64) {
    if (dt == KVDtype.tq4) {
        enc_da_attn_tq4_qsa_cls(raw, h, s, pc, wgs)
    } elif (dt == KVDtype.nvfp4) {
        enc_da_attn_nv4_qsa_cls(raw, h, s, pc, wgs)
    } elif (dt == KVDtype.q8_0) {
        enc_da_attn_q8_qsa_cls(raw, h, s, pc, wgs)
    } else {
        enc_da_attn_f16_qsa_cls(raw, h, s, pc, wgs)
    }
}

//! ... and its dispatch
def da_attn_stamp_enc(dt : KVDtype; slab : DaSlab; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : DaAttnArgs; wgs : int64) {
    let key = da_stamp_key(dt, slab)
    stamp_ladder(key, DA_STAMPS) <| $() {
        stamp_enc_cls(raw, h, s, pc, wgs)
    }
}

// ===== the Q8_0 batch GEMM tile (the sdot4 prefill workhorse) =====


//! a fork of the per-256 `KqBatchBase` shell kept apart on purpose: its per-32 f16 scale pass runs over 8-block steps
//! (32x32 tiles through shared, K advancing 8 blocks per barrier pair), so only the 32x32 store (`MoeCmBase.store_y`) is shared
[vk_dispatch(name = "q8_batch_cls", grid = "wgs", params = "wgs : int64")]
class Q8Batch : MoeCmBase {
    @ssbo @binding = 0 wq : array<uint>        // weight quant words
    @ssbo @binding = 1 wsh : array<float16>    // per-block weight scales
    @ssbo @binding = 3 xqw : array<uint>       // activation quant words
    @ssbo @binding = 4 axs : array<float>      // per-block activation scales
    @workgroup xw4 : uint4[544]   // x tile: 32 rows x 16 uint4 chunks, stride 17 (bank-spread)
    @workgroup ww4 : uint4[544]   // w tile: 32 cols x 16 chunks, stride 17
    @workgroup xsw : float[256]   // x scales per (block, row)
    @workgroup wsw : float[256]   // w scales per (block, col)

    [spirv_kernel(local_size_x = 256, name = "q8_batch_cls_spv")]
    def run {   // nolint:STYLE038 — the verbatim tile pass (stage/reduce/store), parity-locked to the shipped kernel
        let reg = region_rec()
        let wblk0 = reg.x
        let row0 = reg.y
        let cnt = reg.z
        let tix = reg.w
        let wtiles = (pa.d + 31u) / 32u
        let xt = tix / wtiles
        let wt = tix % wtiles
        let nbb = pa.n / 32u
        let nsteps = (nbb + 7u) / 8u   // q8 K need not be superblock-aligned
        let tid = gl_LocalInvocationID.x
        let word = tid % 8u
        let grp = tid / 8u             // 0..31: the x row AND w col this thread stages
        let xrow = xt * 32u + grp
        let wcol = wt * 32u + grp
        let slane = tid % 32u
        let sblk = tid / 32u
        var f0 = 0.0
        var f1 = 0.0
        var f2 = 0.0
        var f3 = 0.0
        var s = 0u
        while (s < nsteps) {
            let b0 = s * 8u
            for (ki in range(2)) {     // this thread stages v4 chunks word and word+8 of its row/col
                let k = word + uint(ki) * 8u
                let bu = k / 2u
                let h = (k % 2u) * 4u
                var xv = uint4(0u)
                if (xrow < cnt && b0 + bu < nbb) {
                    let xb4 = ((row0 + xrow) * nbb + b0 + bu) * 8u + h
                    xv = uint4(xqw[xb4], xqw[xb4 + 1u], xqw[xb4 + 2u], xqw[xb4 + 3u])
                }
                xw4[grp * 17u + k] = xv
                var wv = uint4(0u)
                if (wcol < pa.d && b0 + bu < nbb) {
                    let wb4 = (wblk0 + wcol * nbb + b0 + bu) * 8u + h
                    wv = uint4(wq[wb4], wq[wb4 + 1u], wq[wb4 + 2u], wq[wb4 + 3u])
                }
                ww4[grp * 17u + k] = wv
            }
            var xs = 0.0
            if (xt * 32u + slane < cnt && b0 + sblk < nbb) {
                xs = axs[(row0 + xt * 32u + slane) * nbb + b0 + sblk]
            }
            xsw[sblk * 32u + slane] = xs
            var ws = 0.0
            if (wt * 32u + slane < pa.d && b0 + sblk < nbb) {
                ws = float(wsh[wblk0 + (wt * 32u + slane) * nbb + b0 + sblk])
            }
            wsw[sblk * 32u + slane] = ws
            barrier()
            for (bb in range(8)) {     // zero-filled tail blocks contribute 0 (ws = xs = 0)
                let bu = uint(bb)
                var i0 = 0
                var i1 = 0
                var i2 = 0
                var i3 = 0
                for (kk in range(2)) {
                    let k = bu * 2u + uint(kk)
                    let xw = xw4[grp * 17u + k]
                    let wv0 = ww4[word * 17u + k]
                    let wv1 = ww4[(word + 8u) * 17u + k]
                    let wv2 = ww4[(word + 16u) * 17u + k]
                    let wv3 = ww4[(word + 24u) * 17u + k]
                    i0 += sdot4(wv0.x, xw.x) + sdot4(wv0.y, xw.y) + sdot4(wv0.z, xw.z) + sdot4(wv0.w, xw.w)
                    i1 += sdot4(wv1.x, xw.x) + sdot4(wv1.y, xw.y) + sdot4(wv1.z, xw.z) + sdot4(wv1.w, xw.w)
                    i2 += sdot4(wv2.x, xw.x) + sdot4(wv2.y, xw.y) + sdot4(wv2.z, xw.z) + sdot4(wv2.w, xw.w)
                    i3 += sdot4(wv3.x, xw.x) + sdot4(wv3.y, xw.y) + sdot4(wv3.z, xw.z) + sdot4(wv3.w, xw.w)
                }
                let xscl = xsw[bu * 32u + grp]
                f0 += float(i0) * wsw[bu * 32u + word] * xscl
                f1 += float(i1) * wsw[bu * 32u + word + 8u] * xscl
                f2 += float(i2) * wsw[bu * 32u + word + 16u] * xscl
                f3 += float(i3) * wsw[bu * 32u + word + 24u] * xscl
            }
            barrier()
            s++
        }
        store_y(xrow, cnt, row0, wt, word, float4(f0, f1, f2, f3))
    }
}

//! Q8Batch's 32x32 tile shape on Q8_K activations (256-weight superblocks); only the w-nibble
//! compose, the scale stage, and the per-block FMA (float order contractual per format) differ -
//! each is an override, and the devirtualizer inlines the family back to standalone kernels, one a leaf.
class KqBatchBase : MoeCmBase {
    @ssbo @binding = 0 wq : array<uint>        // weight quant planes (per-format block layout)
    @ssbo @binding = 1 wsu : array<uint>       // scale planes (5-word superblock layout)
    @ssbo @binding = 3 xqw : array<uint>       // Q8_K activation words (64 per row-superblock)
    @ssbo @binding = 4 axs : array<float>      // one Q8_K d per (row, superblock)
    @workgroup xw4 : uint4[544]
    @workgroup ww4 : uint4[544]
    @workgroup xsw : float[256]
    @workgroup wsw : float[256]    // first per-(block, col) scale plane
    @workgroup wsw2 : float[256]   // second plane (the d/min pair's min side; k6's hi sub-scale)

    // x tile stage: this thread's two uint4 chunks of the Q8_K activation rows
    def load_x(row0, xrow, cnt, nsb, s, word, grp : uint) {
        for (ki in range(2)) {
            let k = word + uint(ki) * 8u
            let bu = k / 2u
            let hh = k % 2u
            var xv = uint4(0u)
            if (xrow < cnt) {
                let xb4 = ((row0 + xrow) * nsb + s) * 64u + bu * 8u + hh * 4u
                xv = uint4(xqw[xb4], xqw[xb4 + 1u], xqw[xb4 + 2u], xqw[xb4 + 3u])
            }
            xw4[grp * 17u + k] = xv
        }
    }

    def load_xs(row0, xt, cnt, nsb, s, tid : uint) {
        if (tid < 32u) {
            var xs = 0.0
            if (xt * 32u + tid < cnt) {
                xs = axs[(row0 + xt * 32u + tid) * nsb + s]
            }
            xsw[tid] = xs
        }
    }

    // w-scale stage for the d/min pair form (Q4_K/Q5_K share the 5-word wsu layout)
    def load_dm(wsb0, wt, nsb, s, slane, sblk : uint) {
        var sa = 0.0
        var sbv = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            let sm = k4_scale_min(unpackHalf2x16(wsu[wsb * 5u]), wsu[wsb * 5u + 1u + sblk / 4u], wsu[wsb * 5u + 3u + sblk / 4u], sblk)
            sa = sm.x
            sbv = sm.y
        }
        wsw[sblk * 32u + slane] = sa
        wsw2[sblk * 32u + slane] = sbv
    }

    // one 32-weight block's integer tile dots: this thread's 4 output columns + the x block sum
    def dots(bu, grp, word : uint; var i : int4&) : int {
        var bs = 0
        for (kk in range(2)) {
            let k = bu * 2u + uint(kk)
            let xw = xw4[grp * 17u + k]
            let wv0 = ww4[word * 17u + k]
            let wv1 = ww4[(word + 8u) * 17u + k]
            let wv2 = ww4[(word + 16u) * 17u + k]
            let wv3 = ww4[(word + 24u) * 17u + k]
            bs += sdot4(xw.x, 0x01010101) + sdot4(xw.y, 0x01010101) + sdot4(xw.z, 0x01010101) + sdot4(xw.w, 0x01010101)
            i.x += sdot4(wv0.x, xw.x) + sdot4(wv0.y, xw.y) + sdot4(wv0.z, xw.z) + sdot4(wv0.w, xw.w)
            i.y += sdot4(wv1.x, xw.x) + sdot4(wv1.y, xw.y) + sdot4(wv1.z, xw.z) + sdot4(wv1.w, xw.w)
            i.z += sdot4(wv2.x, xw.x) + sdot4(wv2.y, xw.y) + sdot4(wv2.z, xw.z) + sdot4(wv2.w, xw.w)
            i.w += sdot4(wv3.x, xw.x) + sdot4(wv3.y, xw.y) + sdot4(wv3.z, xw.z) + sdot4(wv3.w, xw.w)
        }
        return bs
    }

    //! one 32-weight block's split-half integer dots: the low and the high 16-weight half's four column dots, and each half's x block sum
    def split_dots(bu, grp, word : uint; var l, h : int4&; var blo, bhi : int&) {
        let kL = bu * 2u
        let kH = bu * 2u + 1u
        let xwL = xw4[grp * 17u + kL]
        let xwH = xw4[grp * 17u + kH]
        blo = sdot4(xwL.x, 0x01010101) + sdot4(xwL.y, 0x01010101) + sdot4(xwL.z, 0x01010101) + sdot4(xwL.w, 0x01010101)
        bhi = sdot4(xwH.x, 0x01010101) + sdot4(xwH.y, 0x01010101) + sdot4(xwH.z, 0x01010101) + sdot4(xwH.w, 0x01010101)
        let wL0 = ww4[word * 17u + kL]
        let wL1 = ww4[(word + 8u) * 17u + kL]
        let wL2 = ww4[(word + 16u) * 17u + kL]
        let wL3 = ww4[(word + 24u) * 17u + kL]
        let wH0 = ww4[word * 17u + kH]
        let wH1 = ww4[(word + 8u) * 17u + kH]
        let wH2 = ww4[(word + 16u) * 17u + kH]
        let wH3 = ww4[(word + 24u) * 17u + kH]
        l.x = sdot4(wL0.x, xwL.x) + sdot4(wL0.y, xwL.y) + sdot4(wL0.z, xwL.z) + sdot4(wL0.w, xwL.w)
        l.y = sdot4(wL1.x, xwL.x) + sdot4(wL1.y, xwL.y) + sdot4(wL1.z, xwL.z) + sdot4(wL1.w, xwL.w)
        l.z = sdot4(wL2.x, xwL.x) + sdot4(wL2.y, xwL.y) + sdot4(wL2.z, xwL.z) + sdot4(wL2.w, xwL.w)
        l.w = sdot4(wL3.x, xwL.x) + sdot4(wL3.y, xwL.y) + sdot4(wL3.z, xwL.z) + sdot4(wL3.w, xwL.w)
        h.x = sdot4(wH0.x, xwH.x) + sdot4(wH0.y, xwH.y) + sdot4(wH0.z, xwH.z) + sdot4(wH0.w, xwH.w)
        h.y = sdot4(wH1.x, xwH.x) + sdot4(wH1.y, xwH.y) + sdot4(wH1.z, xwH.z) + sdot4(wH1.w, xwH.w)
        h.z = sdot4(wH2.x, xwH.x) + sdot4(wH2.y, xwH.y) + sdot4(wH2.z, xwH.z) + sdot4(wH2.w, xwH.w)
        h.w = sdot4(wH3.x, xwH.x) + sdot4(wH3.y, xwH.y) + sdot4(wH3.z, xwH.z) + sdot4(wH3.w, xwH.w)
    }

    // per-block FMA, d/min form: xscl * (d*sc*idot - dmin*mn*bsum)
    def fma_dm(bu, grp, word : uint; xscl : float) : float4 {
        var i = int4(0)
        let bs = dots(bu, grp, word, i)
        let ws = float4(wsw[bu * 32u + word], wsw[bu * 32u + word + 8u],
            wsw[bu * 32u + word + 16u], wsw[bu * 32u + word + 24u])
        let wsb2 = float4(wsw2[bu * 32u + word], wsw2[bu * 32u + word + 8u],
            wsw2[bu * 32u + word + 16u], wsw2[bu * 32u + word + 24u])
        return xscl * (ws * float4(i) - wsb2 * float(bs))
    }

    // the variant points — every [spirv_kernel] leaf overrides w_quad; q40/k6 also stage_ws/blk_fma
    //! the format's staged int8 lanes of chunk `k` - block `bu`'s half `hh` - of the weight superblock at `wsb`
    [unused_argument(wsb, bu, hh, k)]
    def w_quad(wsb, bu, hh, k : uint) : uint4 => uint4(0u)

    def stage_w(wsb0, wcol, nsb, s, word, grp : uint) {
        for (ki in range(2)) {
            let k = word + uint(ki) * 8u
            var wv = uint4(0u)
            if (wcol < pa.d) {
                wv = w_quad(wsb0 + wcol * nsb + s, k / 2u, k % 2u, k)
            }
            ww4[grp * 17u + k] = wv
        }
    }

    def stage_ws(wsb0, wt, nsb, s, tid : uint) {
        load_dm(wsb0, wt, nsb, s, tid % 32u, tid / 32u)
    }

    //! the per-32 f16 d scale stage of the Q4_0-plane formats (q40, iq4nl): block `tid / 32`'s d of row `tid % 32`, two d a word
    def stage_d32(wsb0, wt, nsb, s, tid : uint) {
        let slane = tid % 32u
        let sblk = tid / 32u
        var sa = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            sa = q40_d_of(wsu[wsb * 5u + sblk / 2u], sblk)
        }
        wsw[sblk * 32u + slane] = sa
    }

    def blk_fma(bu, grp, word : uint; xscl : float) : float4 => fma_dm(bu, grp, word, xscl)

    def tile_shell {
        let reg = region_rec()
        let wsb0 = reg.x
        let row0 = reg.y
        let cnt = reg.z
        let tix = reg.w
        let wtiles = (pa.d + 31u) / 32u
        let xt = tix / wtiles
        let wt = tix % wtiles
        let nsb = pa.n / 256u
        let tid = gl_LocalInvocationID.x
        let word = tid % 8u
        let grp = tid / 8u
        let xrow = xt * 32u + grp
        let wcol = wt * 32u + grp
        var f = float4(0.0)
        var s = 0u
        while (s < nsb) {
            load_x(row0, xrow, cnt, nsb, s, word, grp)
            stage_w(wsb0, wcol, nsb, s, word, grp)
            load_xs(row0, xt, cnt, nsb, s, tid)
            stage_ws(wsb0, wt, nsb, s, tid)
            barrier()
            let xscl = xsw[grp]
            for (bb in range(8)) {
                f += blk_fma(uint(bb), grp, word, xscl)
            }
            barrier()
            s++
        }
        store_y(xrow, cnt, row0, wt, word, f)
    }
}

// Q4_K tile: per block acc += xs * (d*sc*idot - dmin*mn*bsum)
[vk_dispatch(name = "kq_batch_k4_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchK4 : KqBatchBase {
    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let rb4 = wsb * 32u + bu * 4u
        let r0 = wq[rb4]
        let r1 = wq[rb4 + 1u]
        let r2 = wq[rb4 + 2u]
        let r3 = wq[rb4 + 3u]
        if (hh == 0u) {
            return uint4(r0 & 0x0F0F0F0F, r1 & 0x0F0F0F0F, r2 & 0x0F0F0F0F, r3 & 0x0F0F0F0F)
        }
        return uint4((r0 >> 4u) & 0x0F0F0F0F, (r1 >> 4u) & 0x0F0F0F0F,
            (r2 >> 4u) & 0x0F0F0F0F, (r3 >> 4u) & 0x0F0F0F0F)
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_k4_cls_spv")]
    def run {
        tile_shell()
    }
}

// Q4_0 tile: the k4 staging with one scale plane — per block acc += xs * d * (idot - 8*bsum)
[vk_dispatch(name = "kq_batch_q40_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchQ40 : KqBatchK4 {
    def override stage_ws(wsb0, wt, nsb, s, tid : uint) {
        stage_d32(wsb0, wt, nsb, s, tid)
    }

    def override blk_fma(bu, grp, word : uint; xscl : float) : float4 {
        var i = int4(0)
        let bs = dots(bu, grp, word, i)
        let ws = float4(wsw[bu * 32u + word], wsw[bu * 32u + word + 8u],
            wsw[bu * 32u + word + 16u], wsw[bu * 32u + word + 24u])
        return xscl * ws * float4(i - int4(8 * bs))
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_q40_cls_spv")]
    def override run {
        tile_shell()
    }
}

// IQ4_XS tile: the k4 staging with the codebook decode in stage_w (signed weight lanes, so no
// block-sum term) and one signed-scale plane — per block acc += xs * d*sc * idot
[vk_dispatch(name = "kq_batch_iq4xs_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchIq4xs : KqBatchBase {
    //! the format's codebook over a word of four nibble lanes, and its sub-block scale off the two-word row: the two
    //! places a codebook format on this tiling differs (`KqBatchIq3s4` overrides both)
    def cb_word(n : uint) : uint => iq4_word(n)
    def sub_sc(w0, w1, blk : uint) : int => iq4xs_sc(w0, w1, blk)

    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let rb4 = wsb * 32u + bu * 4u
        let sh = hh * 4u
        return uint4(cb_word((wq[rb4] >> sh) & 0x0F0F0F0F), cb_word((wq[rb4 + 1u] >> sh) & 0x0F0F0F0F),
            cb_word((wq[rb4 + 2u] >> sh) & 0x0F0F0F0F), cb_word((wq[rb4 + 3u] >> sh) & 0x0F0F0F0F))
    }

    def override stage_ws(wsb0, wt, nsb, s, tid : uint) {
        let slane = tid % 32u
        let sblk = tid / 32u
        var sa = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            let w0 = wsu[wsb * 2u]
            sa = unpackHalf2x16(w0).x * float(sub_sc(w0, wsu[wsb * 2u + 1u], sblk))
        }
        wsw[sblk * 32u + slane] = sa
    }

    def override blk_fma(bu, grp, word : uint; xscl : float) : float4 {
        var i = int4(0)
        dots(bu, grp, word, i)
        let ws = float4(wsw[bu * 32u + word], wsw[bu * 32u + word + 8u],
            wsw[bu * 32u + word + 16u], wsw[bu * 32u + word + 24u])
        return xscl * ws * float4(i)
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_iq4xs_cls_spv")]
    def run {
        tile_shell()
    }
}

// the grid formats' scale stage over the iq3 row: d x the (1 + 2s) fields, not iq4xs's ls - 32;
// iq4xs's fold (no bsum term) inherits. iq3s, iq3xxs and iq2xxs stage their grids and gather on it
class KqBatchGridBase : KqBatchIq4xs {
    [unused_argument(w0)]
    def override sub_sc(w0, w1, blk : uint) : int => grid_sc(w1, blk)
}

//! iq3s4 (IQ3_S as a nibble codebook plane): iq4xs's tiling and staging, the odd codebook 2q - 15, the iq3 row's (1 + 2s) sub-scale
[vk_dispatch(name = "kq_batch_iq3s4_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchIq3s4 : KqBatchGridBase {
    def override cb_word(n : uint) : uint => iq3s4_word(n)

    [spirv_kernel(local_size_x = 256, name = "kq_batch_iq3s4_cls_spv")]
    def override run {
        tile_shell()
    }
}

// IQ3_S tile: the iq4xs staging with the GRID GATHER in stage_w - each staged uint4 is four
// grid words sign-applied. The 2 KB grid stages into workgroup memory once, before the tile loop.
[vk_dispatch(name = "kq_batch_iq3s_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchIq3s : KqBatchGridBase {
    @workgroup gridw : uint[512]

    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let qsw = wq[wsb * 26u + bu * 2u + hh]
        let qh = (wq[wsb * 26u + 16u + bu / 4u] >> ((bu % 4u) * 8u)) & 255u
        let i = iq3s_idx4(qsw, qh, hh * 2u)
        let sg = sign_word_sgn4(wq[wsb * 26u + 18u + bu], hh * 2u)
        return uint4(iq3s_signed(gridw[i.x], sg.x), iq3s_signed(gridw[i.y], sg.y), iq3s_signed(gridw[i.z], sg.z), iq3s_signed(gridw[i.w], sg.w))
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_iq3s_cls_spv")]
    def override run {
        let tid = gl_LocalInvocationID.x
        gridw[tid] = iq3s_grid_word(int(tid))
        gridw[tid + 256u] = iq3s_grid_word(int(tid + 256u))
        barrier()   // the grid visible before the first stage_w
        tile_shell()
    }
}

// IQ3_XXS tile: the iq3s staging with the halved-grid gather - bare 8-bit indices (no ninth
// bit), signs from the aux32's four 7-bit ksigns indices via the parity helper (no table).
// The 1 KB grid stages once.
[vk_dispatch(name = "kq_batch_iq3xxs_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchIq3xxs : KqBatchGridBase {
    @workgroup gridw : uint[256]

    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let i = iq3xxs_idx4(wq[wsb * 24u + bu * 2u + hh])
        let sg = iq3xxs_sgn4(wq[wsb * 24u + 16u + bu], hh * 2u)
        return uint4(iq3s_signed(gridw[i.x], sg.x), iq3s_signed(gridw[i.y], sg.y), iq3s_signed(gridw[i.z], sg.z), iq3s_signed(gridw[i.w], sg.w))
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_iq3xxs_cls_spv")]
    def override run {
        let tid = gl_LocalInvocationID.x
        gridw[tid] = iq3xxs_grid_word(int(tid))
        barrier()   // the grid visible before the first stage_w
        tile_shell()
    }
}

// IQ2_XXS tile: the iq3xxs shell over the two-word u64 grid - block b's grid word (column 2b)
// carries four BYTE indices, its aux32 (column 2b+1) the parity-derived ksigns; the iq3 strip
// stage and iq4xs's fma inherit (the (2ls+1) strips read exactly under the signed extract,
// staying below 128).
[vk_dispatch(name = "kq_batch_iq2xxs_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchIq2xxs : KqBatchGridBase {
    @workgroup gridw : uint[512]

    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let i = iq2xxs_idx4(wq[wsb * 16u + bu * 2u], hh)
        let sg = iq2xxs_sgn4(wq[wsb * 16u + bu * 2u + 1u], hh)
        return uint4(iq3s_signed(gridw[i.x], sg.x), iq3s_signed(gridw[i.y], sg.y), iq3s_signed(gridw[i.z], sg.z), iq3s_signed(gridw[i.w], sg.w))
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_iq2xxs_cls_spv")]
    def override run {
        let tid = gl_LocalInvocationID.x
        gridw[tid] = iq2xxs_grid_word(int(tid))
        gridw[tid + 256u] = iq2xxs_grid_word(int(tid + 256u))
        barrier()   // the iq2xxs grid visible before the first stage_w
        tile_shell()
    }
}

// IQ4_NL tile: iq4xs's LUT staging (stage_w and the no-min blk_fma inherit) with q40's
// per-block f16 d staged as the scale - no sub-scales, no bsum term anywhere.
[vk_dispatch(name = "kq_batch_iq4nl_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchIq4nl : KqBatchIq4xs {
    def override stage_ws(wsb0, wt, nsb, s, tid : uint) {
        stage_d32(wsb0, wt, nsb, s, tid)
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_iq4nl_cls_spv")]
    def override run {
        tile_shell()
    }
}

//! NVFP4 tile: the device unit's nine quads - a block's quad its two sub-blocks' eight bytes each in the file's pairing, the
//! ninth quad the sixteen scales - staged as signed e2m1 lanes (no block-sum term), each block's low and high half under its
//! own UE4M3 sub-block scale at half and the plane's factor (the scale plane's word a superblock)
[vk_dispatch(name = "kq_batch_nv4_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchNv4 : KqBatchIq4xs {
    def override cb_word(n : uint) : uint => mx4_word(n)

    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let rb4 = (wsb * NV4_UNIT_QUADS + bu) * 4u + hh * 2u   // half hh is sub-block hh: its two words, low nibbles its elements 0-7, high ones 8-15
        let a = wq[rb4]
        let b = wq[rb4 + 1u]
        return uint4(cb_word(a & 0x0F0F0F0F), cb_word(b & 0x0F0F0F0F), cb_word((a >> 4u) & 0x0F0F0F0F), cb_word((b >> 4u) & 0x0F0F0F0F))
    }

    def override stage_ws(wsb0, wt, nsb, s, tid : uint) {
        let slane = tid % 32u
        let sblk = tid / 32u
        var slo = 0.0
        var shi = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            let sw = wq[(wsb * NV4_UNIT_QUADS + NV4_SCALE_QUAD) * 4u + sblk / 2u] >> ((sblk & 1u) * 16u)
            let site_scale = uint_bits_to_float(wsu[wsb])
            slo = ue4m3_half_f32(sw & 0xFFu) * site_scale
            shi = ue4m3_half_f32((sw >> 8u) & 0xFFu) * site_scale
        }
        wsw[sblk * 32u + slane] = slo
        wsw2[sblk * 32u + slane] = shi
    }

    def override blk_fma(bu, grp, word : uint; xscl : float) : float4 {
        var l = int4(0)
        var h = int4(0)
        var blo = 0
        var bhi = 0
        split_dots(bu, grp, word, l, h, blo, bhi)
        let wlo = float4(wsw[bu * 32u + word], wsw[bu * 32u + word + 8u],
            wsw[bu * 32u + word + 16u], wsw[bu * 32u + word + 24u])
        let whi = float4(wsw2[bu * 32u + word], wsw2[bu * 32u + word + 8u],
            wsw2[bu * 32u + word + 16u], wsw2[bu * 32u + word + 24u])
        return xscl * (wlo * float4(l) + whi * float4(h))
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_nv4_cls_spv")]
    def override run {
        tile_shell()
    }
}

// Q5_K tile: the k4 compose with the 5th bit OR'd in from the 40B block's qh words
[vk_dispatch(name = "kq_batch_k5_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchK5 : KqBatchBase {
    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let rb4 = wsb * 40u + bu * 4u
        return k5_quad(uint4(wq[rb4], wq[rb4 + 1u], wq[rb4 + 2u], wq[rb4 + 3u]), wq[wsb * 40u + 32u + bu], hh * 4u)
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_k5_cls_spv")]
    def run {
        tile_shell()
    }
}

// Q6_K tile: composed 6-bit quants, the -32 folded per 16-half as slo/shi vs the half's block
// sum — the lo/hi word split IS the sub-scale split
[vk_dispatch(name = "kq_batch_k6_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchK6 : KqBatchBase {
    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let rb4 = wsb * 48u + bu * 4u
        let qb4 = wsb * 48u + 32u + (bu / 4u) * 8u + hh * 4u
        let sh = hh * 4u
        let nib = uint4((wq[rb4] >> sh) & KQC_NIBBLE_MASK, (wq[rb4 + 1u] >> sh) & KQC_NIBBLE_MASK, (wq[rb4 + 2u] >> sh) & KQC_NIBBLE_MASK, (wq[rb4 + 3u] >> sh) & KQC_NIBBLE_MASK)
        return k6_quad(nib, uint4(wq[qb4], wq[qb4 + 1u], wq[qb4 + 2u], wq[qb4 + 3u]), (bu % 4u) * 2u)
    }

    def override stage_ws(wsb0, wt, nsb, s, tid : uint) {
        let slane = tid % 32u
        let sblk = tid / 32u
        var sa = 0.0
        var sbv = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            let s4 = int4(unpack8(int(wsu[wsb * 5u + sblk / 2u])))
            let slo = (sblk % 2u) == 0u ? s4.x : s4.z
            let shi = (sblk % 2u) == 0u ? s4.y : s4.w
            let dd = unpackHalf2x16(wsu[wsb * 5u + 4u]).x
            sa = dd * float(slo)
            sbv = dd * float(shi)
        }
        wsw[sblk * 32u + slane] = sa
        wsw2[sblk * 32u + slane] = sbv
    }

    //! the quant offset the split-half fold subtracts through each half's block sum
    def q_off : int => 32

    // the split-half FMA: each 16-weight half keeps its own dot, sum, and signed sub-scale
    def override blk_fma(bu, grp, word : uint; xscl : float) : float4 {
        let off = q_off()
        var l = int4(0)
        var h = int4(0)
        var blo = 0
        var bhi = 0
        split_dots(bu, grp, word, l, h, blo, bhi)
        return float4(xscl * (wsw[bu * 32u + word] * float(l.x - off * blo) + wsw2[bu * 32u + word] * float(h.x - off * bhi)),
            xscl * (wsw[bu * 32u + word + 8u] * float(l.y - off * blo) + wsw2[bu * 32u + word + 8u] * float(h.y - off * bhi)),
            xscl * (wsw[bu * 32u + word + 16u] * float(l.z - off * blo) + wsw2[bu * 32u + word + 16u] * float(h.z - off * bhi)),
            xscl * (wsw[bu * 32u + word + 24u] * float(l.w - off * blo) + wsw2[bu * 32u + word + 24u] * float(h.w - off * bhi)))
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_k6_cls_spv")]
    def run {
        tile_shell()
    }
}

// Q3_K tile: k6's split-half fold with the offset 4 over the k3 planes (24 words per superblock:
// 16 qs words, 8 hmask words) — block bu takes qs words (bu/4)*8 + hh*4.. at shift 2*(bu%4)
// OR the hmask words 16 + hh*4.. bit bu, shifted up two
[vk_dispatch(name = "kq_batch_k3_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchK3 : KqBatchK6 {
    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let qb4 = wsb * 24u + (bu / 4u) * 8u + hh * 4u
        let hb4 = wsb * 24u + 16u + hh * 4u
        return k3_quad(uint4(wq[qb4], wq[qb4 + 1u], wq[qb4 + 2u], wq[qb4 + 3u]), uint4(wq[hb4], wq[hb4 + 1u], wq[hb4 + 2u], wq[hb4 + 3u]), (bu % 4u) * 2u, bu)
    }

    def override q_off : int => 4

    [spirv_kernel(local_size_x = 256, name = "kq_batch_k3_cls_spv")]
    def override run {
        tile_shell()
    }
}

// Q2_K tile: k3's staging minus the hmask (unsigned 0..3 lanes), FOUR scale planes - d*sc and
// dmin*mn per 16-half - and a split-half fma folding the min sides against the half sums.
[vk_dispatch(name = "kq_batch_k2_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchK2 : KqBatchK6 {
    @workgroup wsw3 : float[256]   // dmin*mn, lo half
    @workgroup wsw4 : float[256]   // dmin*mn, hi half

    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let qb4 = wsb * 16u + (bu / 4u) * 8u + hh * 4u
        return k2_quad(uint4(wq[qb4], wq[qb4 + 1u], wq[qb4 + 2u], wq[qb4 + 3u]), (bu % 4u) * 2u)
    }

    def override stage_ws(wsb0, wt, nsb, s, tid : uint) {
        let slane = tid % 32u
        let sblk = tid / 32u
        var sa = 0.0
        var sbv = 0.0
        var ma = 0.0
        var mb = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            let w = wsu[wsb * 5u + 1u + sblk / 2u]
            let b0 = (w >> ((sblk % 2u) * 16u)) & 255u
            let b1 = (w >> ((sblk % 2u) * 16u + 8u)) & 255u
            let dm = unpackHalf2x16(wsu[wsb * 5u])
            sa = dm.x * float(b0 & 15u)
            sbv = dm.x * float(b1 & 15u)
            ma = dm.y * float(b0 >> 4u)
            mb = dm.y * float(b1 >> 4u)
        }
        wsw[sblk * 32u + slane] = sa
        wsw2[sblk * 32u + slane] = sbv
        wsw3[sblk * 32u + slane] = ma
        wsw4[sblk * 32u + slane] = mb
    }

    // the split-half fma with the min planes: xscl * (sc_lo*l + sc_hi*h - mn_lo*blo - mn_hi*bhi)
    def override blk_fma(bu, grp, word : uint; xscl : float) : float4 {
        var l = int4(0)
        var h = int4(0)
        var blo = 0
        var bhi = 0
        split_dots(bu, grp, word, l, h, blo, bhi)
        return float4(xscl * (wsw[bu * 32u + word] * float(l.x) + wsw2[bu * 32u + word] * float(h.x) - wsw3[bu * 32u + word] * float(blo) - wsw4[bu * 32u + word] * float(bhi)),
            xscl * (wsw[bu * 32u + word + 8u] * float(l.y) + wsw2[bu * 32u + word + 8u] * float(h.y) - wsw3[bu * 32u + word + 8u] * float(blo) - wsw4[bu * 32u + word + 8u] * float(bhi)),
            xscl * (wsw[bu * 32u + word + 16u] * float(l.z) + wsw2[bu * 32u + word + 16u] * float(h.z) - wsw3[bu * 32u + word + 16u] * float(blo) - wsw4[bu * 32u + word + 16u] * float(bhi)),
            xscl * (wsw[bu * 32u + word + 24u] * float(l.w) + wsw2[bu * 32u + word + 24u] * float(h.w) - wsw3[bu * 32u + word + 24u] * float(blo) - wsw4[bu * 32u + word + 24u] * float(bhi)))
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_k2_cls_spv")]
    def override run {
        tile_shell()
    }
}

//! TQ2_0 tile: k2's staging and fold under sub-scale 1, min 1 and dmin = d - all four scale planes the superblock's d, read off
//! the two-byte row (two superblocks a word, the half by parity)
[vk_dispatch(name = "kq_batch_tq2_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchTq2 : KqBatchK2 {
    def override stage_ws(wsb0, wt, nsb, s, tid : uint) {
        let slane = tid % 32u
        let sblk = tid / 32u
        var d = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            d = q40_d_of(wsu[wsb / 2u], wsb)
        }
        wsw[sblk * 32u + slane] = d
        wsw2[sblk * 32u + slane] = d
        wsw3[sblk * 32u + slane] = d
        wsw4[sblk * 32u + slane] = d
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_tq2_cls_spv")]
    def override run {
        tile_shell()
    }
}

//! TQ1_0 tile: tq2's scale stage and fold, each 16-weight half one column's trits off the superblock's 13 quant words
[vk_dispatch(name = "kq_batch_tq1_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchTq1 : KqBatchTq2 {
    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let qb = wsb * TQ1_QWORDS
        let w0 = bu * 8u + hh * 4u
        return uint4(tq1_word(wq[qb + uint(tq1_dword_trit(int(w0)).x)], uint(tq1_dword_trit(int(w0)).y)),
            tq1_word(wq[qb + uint(tq1_dword_trit(int(w0 + 1u)).x)], uint(tq1_dword_trit(int(w0 + 1u)).y)),
            tq1_word(wq[qb + uint(tq1_dword_trit(int(w0 + 2u)).x)], uint(tq1_dword_trit(int(w0 + 2u)).y)),
            tq1_word(wq[qb + uint(tq1_dword_trit(int(w0 + 3u)).x)], uint(tq1_dword_trit(int(w0 + 3u)).y)))
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_tq1_cls_spv")]
    def override run {
        tile_shell()
    }
}

// the iq2 grid formats' scale stage and fold: per-16 UNSIGNED strips on k6's wsw/wsw2 planes and a
// plain split fma (no offset, no min term); iq2s and iq2xs stage their grids and gather on it
class KqBatchIq2Base : KqBatchK6 {
    def override stage_ws(wsb0, wt, nsb, s, tid : uint) {
        let slane = tid % 32u
        let sblk = tid / 32u
        var sa = 0.0
        var sbv = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            let w = wsu[wsb * 5u + 1u + sblk / 2u]
            let s0 = (w >> ((sblk % 2u) * 16u)) & 255u
            let s1 = (w >> ((sblk % 2u) * 16u + 8u)) & 255u
            let dd = unpackHalf2x16(wsu[wsb * 5u]).x
            sa = dd * float(s0)
            sbv = dd * float(s1)
        }
        wsw[sblk * 32u + slane] = sa
        wsw2[sblk * 32u + slane] = sbv
    }

    // the split-half fma with UNSIGNED strips: xscl * (d*s0*l + d*s1*h) - no offset, no min
    def override blk_fma(bu, grp, word : uint; xscl : float) : float4 {
        var l = int4(0)
        var h = int4(0)
        var blo = 0
        var bhi = 0
        split_dots(bu, grp, word, l, h, blo, bhi)
        return float4(xscl * (wsw[bu * 32u + word] * float(l.x) + wsw2[bu * 32u + word] * float(h.x)),
            xscl * (wsw[bu * 32u + word + 8u] * float(l.y) + wsw2[bu * 32u + word + 8u] * float(h.y)),
            xscl * (wsw[bu * 32u + word + 16u] * float(l.z) + wsw2[bu * 32u + word + 16u] * float(h.z)),
            xscl * (wsw[bu * 32u + word + 24u] * float(l.w) + wsw2[bu * 32u + word + 24u] * float(h.w)))
    }
}

// IQ2_S tile: the iq3s grid gather widened to the u64 grid (a 10-bit qs|qh index picks TWO
// words - eight magnitudes) with the block's own sign bytes. The 8 KB grid stages once, 8 words
// per thread.
[vk_dispatch(name = "kq_batch_iq2s_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchIq2s : KqBatchIq2Base {
    @workgroup gridw : uint[2048]

    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let qh = (wq[wsb * 18u + 16u + bu / 4u] >> ((bu % 4u) * 8u)) & 255u
        let i = iq2s_idx4(wq[wsb * 18u + bu], qh, hh * 2u)
        let sg = sign_word_sgn4(wq[wsb * 18u + 8u + bu], hh * 2u)
        return uint4(iq3s_signed(gridw[i.x], sg.x), iq3s_signed(gridw[i.y], sg.y), iq3s_signed(gridw[i.z], sg.z), iq3s_signed(gridw[i.w], sg.w))
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_iq2s_cls_spv")]
    def override run {
        let tid = gl_LocalInvocationID.x
        for (k in range(8)) {
            gridw[tid + uint(k) * 256u] = iq2s_grid_word(int(tid + uint(k) * 256u))
        }
        barrier()   // the grid visible before the first stage_w
        tile_shell()
    }
}

// IQ2_XS tile: the iq2s gather with ksigns-by-parity - each u16 qs word carries a 9-bit grid
// index (two staged words) and a 7-bit KSIGNS_IQ2XS index whose sign byte ksign7 recomputes
// (no sign plane, no qh). The 4 KB grid stages once.
[vk_dispatch(name = "kq_batch_iq2xs_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchIq2xs : KqBatchIq2Base {
    @workgroup gridw : uint[1024]

    [unused_argument(bu, hh)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let qw = wq[wsb * 16u + k]
        let i = iq2xs_idx4(qw)
        let sg = iq2xs_sgn4(qw)
        return uint4(iq3s_signed(gridw[i.x], sg.x), iq3s_signed(gridw[i.y], sg.y), iq3s_signed(gridw[i.z], sg.z), iq3s_signed(gridw[i.w], sg.w))
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_iq2xs_cls_spv")]
    def override run {
        let tid = gl_LocalInvocationID.x
        for (k in range(4)) {
            gridw[tid + uint(k) * 256u] = iq2xs_grid_word(int(tid + uint(k) * 256u))
        }
        barrier()   // the iq2xs grid visible before the first stage_w
        tile_shell()
    }
}

//! IQ1_S tile: iq2's per-16 two-plane split fold over the 1-bit grid - a staged quad is two octets' grid entries as signed
//! lanes in eighths (`grid1_quad`), both planes the block's d x (2s + 1) / 8; the 4 KB grid stages once
[vk_dispatch(name = "kq_batch_iq1s_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchIq1s : KqBatchIq2Base {
    @workgroup gridw : uint[1024]

    //! block `bu`'s 16 qh bits of superblock `wsb`
    def g1_qh(wsb, bu : uint) : uint => (wq[wsb * IQ1_QWORDS + IQ1_QH_WORD + bu / 2u] >> ((bu & 1u) * 16u)) & 0xFFFFu

    def g1_hi(qh, l : uint) : uint => iq1s_hi(qh, l)

    [unused_argument(l)]
    def g1_neg(qh, l : uint) : uint => iq1s_neg(qh)

    [unused_argument(k)]
    def override w_quad(wsb, bu, hh, k : uint) : uint4 {
        let qsw = wq[wsb * IQ1_QWORDS + bu]
        let qh = g1_qh(wsb, bu)
        let l0 = hh * 2u
        let i0 = ((qsw >> (l0 * 8u)) & 255u) | (g1_hi(qh, l0) << 8u)
        let i1 = ((qsw >> (l0 * 8u + 8u)) & 255u) | (g1_hi(qh, l0 + 1u) << 8u)
        return grid1_quad(grid1_entry(gridw[i0 >> 1u], i0), g1_neg(qh, l0), grid1_entry(gridw[i1 >> 1u], i1), g1_neg(qh, l0 + 1u))
    }

    def override stage_ws(wsb0, wt, nsb, s, tid : uint) {
        let slane = tid % 32u
        let sblk = tid / 32u
        var sa = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            sa = q40_d_of(wsu[wsb / 2u], wsb) * IQ1_DELTA * iq1s_sc(g1_qh(wsb, sblk))
        }
        wsw[sblk * 32u + slane] = sa
        wsw2[sblk * 32u + slane] = sa
    }

    //! the 1-bit grid into the workgroup copy, ahead of the tile loop
    def stage_grid1 {
        let tid = gl_LocalInvocationID.x
        for (k in range(4)) {
            gridw[tid + uint(k) * 256u] = iq1s_grid_word(int(tid + uint(k) * 256u))
        }
        barrier()   // the grid visible before the first stage_w
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_iq1s_cls_spv")]
    def override run {
        stage_grid1()
        tile_shell()
    }
}

//! IQ1_M tile: the iq1s staging with an octet's high bits and delta sign off its qh nibble, the two planes the half-blocks'
//! d x (2s + 1) / 8 off the scale row's two words
[vk_dispatch(name = "kq_batch_iq1m_cls", kernel = "run", family = "kq_batch_cls", grid = "wgs", params = "wgs : int64")]
class KqBatchIq1m : KqBatchIq1s {
    def override g1_hi(qh, l : uint) : uint => iq1m_hi(qh, l)

    def override g1_neg(qh, l : uint) : uint => iq1m_neg(qh, l)

    def override stage_ws(wsb0, wt, nsb, s, tid : uint) {
        let slane = tid % 32u
        let sblk = tid / 32u
        var sa = 0.0
        var sbv = 0.0
        if (wt * 32u + slane < pa.d) {
            let wsb = wsb0 + (wt * 32u + slane) * nsb + s
            let w0 = wsu[wsb * IQ1M_SWORDS]
            let w1 = wsu[wsb * IQ1M_SWORDS + 1u]
            let d8 = iq1m_d(w0, w1) * IQ1_DELTA
            sa = d8 * iq1m_sc(w0, w1, sblk * 2u)
            sbv = d8 * iq1m_sc(w0, w1, sblk * 2u + 1u)
        }
        wsw[sblk * 32u + slane] = sa
        wsw2[sblk * 32u + slane] = sbv
    }

    [spirv_kernel(local_size_x = 256, name = "kq_batch_iq1m_cls_spv")]
    def override run {
        stage_grid1()
        tile_shell()
    }
}

// ===== the prefill batch GEMMs — cooperative-matrix variants (DASLLAMA_COOPMAT=f16|int8|mm) =====

let CML_SST = 20u   //! mm shared row stride in uints: 16 f16 pairs + 4 pad (banks)

// The f16 tensor-core 32x32 tile shell (DASLLAMA_COOPMAT=f16): the MoE routing of Q8Batch with the
// inner GEMM on the tensor cores - 128 threads / 4 subgroups, one 16x16 subtile each, the staged
// f16 A (32 rows x 256 k) and B (256 k x 32 cols) tiles, 16 MMAs per step, the f32 scratch bounce
// for the bounds-checked store. A leaf stages its own weight format into the tiles (edge rows
// zero-fill) and hands the shell its step count and the block count its stage reads.
class CmF16Base : MoeCmBase {
    @ssbo @binding = 3 xqw : array<uint>       // activation quant words
    @ssbo @binding = 4 axs : array<float>      // per-block activation scales
    @workgroup cm_as : float16[8192]   // 32 local rows x 256 k, row-major stride 256 (f16 dequant A)
    @workgroup cm_bs : float16[8192]   // 256 k x 32 cols, row-major stride 32 (f16 dequant B)
    @workgroup cm_out : float[1024]    // 4 subgroups x 16x16 f32 scratch (bounds-checked write-out)

    // step s of the leaf's format: the activation rows into cm_as, the weight columns into cm_bs
    def stage(s, wblk0, row0, cnt, xt, wt, nblk, tid : uint) {
    }

    def body(nsteps, nblk : uint) {
        let reg = region_rec()
        let wblk0 = reg.x
        let row0 = reg.y
        let cnt = reg.z
        let tix = reg.w
        let wtiles = (pa.d + 31u) / 32u
        let xt = tix / wtiles
        let wt = tix % wtiles
        let tid = gl_LocalInvocationID.x
        let sg = gl_SubgroupID          // 0..3 (subgroupSize 32)
        let row_half = sg / 2u               // which 16-row half of the tile
        let col_half = sg % 2u               // which 16-col half of the tile
        var acc : coopmatAcc_f32_16x16
        var s = 0u
        while (s < nsteps) {
            stage(s, wblk0, row0, cnt, xt, wt, nblk, tid)
            barrier()
            for (bb in range(8)) {       // 8 blocks x 2 K-subtiles = 16 MMAs into one acc
                for (ks in range(2)) {
                    var a : coopmatA_f16_16x16
                    var b : coopmatB_f16_16x16
                    coopmatLoad(a, cm_as, int(row_half * 16u * 256u + uint(bb) * 32u + uint(ks) * 16u), 256, 0)
                    coopmatLoad(b, cm_bs, int((uint(bb) * 32u + uint(ks) * 16u) * 32u + col_half * 16u), 32, 0)
                    acc = coopmatMulAdd(a, b, acc)
                }
            }
            barrier()
            s++
        }
        coopmatStore(acc, cm_out, int(sg * 256u), 16, 0)   // scratch, then bounds-checked write-out
        barrier()
        let lane = gl_SubgroupInvocationID
        for (e in range(8)) {
            let idx = lane * 8u + uint(e)
            let m = idx / 16u
            let nn = idx % 16u
            let orow = xt * 32u + row_half * 16u + m
            let ocol = wt * 32u + col_half * 16u + nn
            if (orow < cnt && ocol < pa.d) {
                y[(row0 + orow) * pa.d + ocol] = cm_out[sg * 256u + idx]
            }
        }
    }
}

//! the mul_mm tile (DASLLAMA_COOPMAT=mm) over the tile edge and the edge policy: `l_tile` and `m_tile` differ in BT alone and stay two bodies
//! with named accumulators - held as one coopmat array walked under `[unroll_full]` the tile read flat per dispatch and 2.5% under on the served
//! Qwen3-4B Q8_0 pp512 on the RTX PRO 4500; each body's MMA order is the shipped kernel's, A row by A row, each against every B column
[ |> template_struct_instance]
class template MmBatchT : MoeCmBase {
    @ssbo @binding = 0 wq : array<uint>        // weight quant words
    @ssbo @binding = 1 wsh : array<float16>    // per-block weight scales
    @ssbo @binding = 3 xqw : array<uint>       //! activation quant words
    @ssbo @binding = 4 axs : array<float>      //! per-block activation scales
    @template_constant BT : uint = 128u        //! tile edge: 128 aligned-L (BM=BN=128, BK=32), 64 the M twin
    @template_constant EDGE : bool = true      //! rows past d / cnt: guarded staging, bounced stores
    @workgroup cml_a : uint[int(BT * CML_SST)]   //! A tile: BT weight rows x one block (32 K) as f16 pairs
    @workgroup cml_b : uint[int(BT * CML_SST)]   //! B tile: BT token rows x one block
    @workgroup @template_gate = EDGE cml_o : float[1024]   //! 4 warps x 16x16 f32-acc store bounce (edge tiles only)

    // stage A: BT weight rows x 1 block; OOR rows -> 0 on the edge policy
    def stage_a(wblk0, gm0, nbb, kb, lw, lr0 : uint) {
        for [unroll] (p in range(int(BT) / 16)) {
            let row = lr0 + uint(p) * 16u
            let wrow = gm0 + row
            var v = float4(0.0)
            static_if (EDGE) {
                if (wrow < pa.d) {
                    let ib = wblk0 + wrow * nbb + kb
                    v = float4(int4(unpack8(int(wq[ib * 8u + lw])))) * float(wsh[ib])
                }
            } else {
                let ib = wblk0 + wrow * nbb + kb
                v = float4(int4(unpack8(int(wq[ib * 8u + lw])))) * float(wsh[ib])
            }
            let o = row * CML_SST + lw * 2u
            cml_a[o] = packHalf2x16(v.xy)
            cml_a[o + 1u] = packHalf2x16(v.zw)
        }
    }

    // stage B: BT token rows x 1 block; OOR rows -> 0 on the edge policy
    def stage_b(row0, gn0, cnt, nbb, kb, lw, lr0 : uint) {
        for [unroll] (p in range(int(BT) / 16)) {
            let row = lr0 + uint(p) * 16u
            var v = float4(0.0)
            static_if (EDGE) {
                if (gn0 + row < cnt) {
                    let ib = (row0 + gn0 + row) * nbb + kb
                    v = float4(int4(unpack8(int(xqw[ib * 8u + lw])))) * axs[ib]
                }
            } else {
                let ib = (row0 + gn0 + row) * nbb + kb
                v = float4(int4(unpack8(int(xqw[ib * 8u + lw])))) * axs[ib]
            }
            let o = row * CML_SST + lw * 2u
            cml_b[o] = packHalf2x16(v.xy)
            cml_b[o + 1u] = packHalf2x16(v.zw)
        }
    }

    // an edge tile's fragment, already stored to this warp's cml_o slab (rowmajor, row = weight
    // dim): 32 lanes write 8 elements each under the row and column bounds
    def bounce_out(fr, fc, dr, dc, row0, cnt : uint) {
        static_if (EDGE) {
            let lane = gl_SubgroupInvocationID
            let ob = gl_SubgroupID * 256u
            for (e in range(8)) {
                let idx = lane * 8u + uint(e)
                let wr = dr + fr * 16u + idx / 16u
                let tc = dc + fc * 16u + idx % 16u
                if (wr < pa.d && tc < cnt) {
                    y[(row0 + tc) * pa.d + wr] = cml_o[ob + idx]
                }
            }
        }
    }

    [spirv_inline]
    def mm_batch_body {
        let reg = region_rec()
        let wblk0 = reg.x
        let row0 = reg.y
        let cnt = reg.z
        let tix = reg.w
        let wtiles = (pa.d + BT - 1u) / BT
        let xt = tix / wtiles             // token (B) tile
        let wt = tix % wtiles             // weight (A) tile
        let gm0 = wt * BT
        let gn0 = xt * BT
        let nbb = pa.n / 32u
        let tid = gl_LocalInvocationID.x
        let warp_r = gl_SubgroupID % 2u   // which half of the A tile
        let warp_c = gl_SubgroupID / 2u   // which half of the B tile
        let lw = tid % 8u                 // which packed word (4 qs) of the staged row's block
        let lr0 = tid / 8u                // staging row base 0..15
        static_if (BT == 128u) {
            l_tile(wblk0, row0, cnt, gm0, gn0, nbb, warp_r, warp_c, lw, lr0)
        } else {
            m_tile(wblk0, row0, cnt, gm0, gn0, nbb, warp_r, warp_c, lw, lr0)
        }
    }

    def l_tile(wblk0, row0, cnt, gm0, gn0, nbb, warp_r, warp_c, lw, lr0 : uint) {   // nolint:STYLE038 — the verbatim tile pass, parity-locked to the shipped kernel
        static_if (BT == 128u) {
        var acc00, acc01, acc02, acc03, acc10, acc11, acc12, acc13, acc20, acc21, acc22, acc23, acc30, acc31, acc32, acc33 : coopmatAcc_f32_16x16   //! f32: an f16 accumulator rounds toward zero on RDNA3's matrix cores
        var kb = 0u
        while (kb < nbb) {
            stage_a(wblk0, gm0, nbb, kb, lw, lr0)
            stage_b(row0, gn0, cnt, nbb, kb, lw, lr0)
            barrier()
            for [unroll] (ks in range(2)) {
                let k8 = uint(ks) * 8u
                var ca : coopmatA_f16_16x16
                var cb : coopmatB_f16_16x16
                coopmatLoad(ca, cml_a, int((warp_r * 64u) * CML_SST + k8), int(CML_SST), 0)
                coopmatLoad(cb, cml_b, int((warp_c * 64u) * CML_SST + k8), int(CML_SST), 1)
                acc00 = coopmatMulAdd(ca, cb, acc00)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 16u) * CML_SST + k8), int(CML_SST), 1)
                acc01 = coopmatMulAdd(ca, cb, acc01)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 32u) * CML_SST + k8), int(CML_SST), 1)
                acc02 = coopmatMulAdd(ca, cb, acc02)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 48u) * CML_SST + k8), int(CML_SST), 1)
                acc03 = coopmatMulAdd(ca, cb, acc03)
                coopmatLoad(ca, cml_a, int((warp_r * 64u + 16u) * CML_SST + k8), int(CML_SST), 0)
                coopmatLoad(cb, cml_b, int((warp_c * 64u) * CML_SST + k8), int(CML_SST), 1)
                acc10 = coopmatMulAdd(ca, cb, acc10)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 16u) * CML_SST + k8), int(CML_SST), 1)
                acc11 = coopmatMulAdd(ca, cb, acc11)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 32u) * CML_SST + k8), int(CML_SST), 1)
                acc12 = coopmatMulAdd(ca, cb, acc12)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 48u) * CML_SST + k8), int(CML_SST), 1)
                acc13 = coopmatMulAdd(ca, cb, acc13)
                coopmatLoad(ca, cml_a, int((warp_r * 64u + 32u) * CML_SST + k8), int(CML_SST), 0)
                coopmatLoad(cb, cml_b, int((warp_c * 64u) * CML_SST + k8), int(CML_SST), 1)
                acc20 = coopmatMulAdd(ca, cb, acc20)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 16u) * CML_SST + k8), int(CML_SST), 1)
                acc21 = coopmatMulAdd(ca, cb, acc21)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 32u) * CML_SST + k8), int(CML_SST), 1)
                acc22 = coopmatMulAdd(ca, cb, acc22)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 48u) * CML_SST + k8), int(CML_SST), 1)
                acc23 = coopmatMulAdd(ca, cb, acc23)
                coopmatLoad(ca, cml_a, int((warp_r * 64u + 48u) * CML_SST + k8), int(CML_SST), 0)
                coopmatLoad(cb, cml_b, int((warp_c * 64u) * CML_SST + k8), int(CML_SST), 1)
                acc30 = coopmatMulAdd(ca, cb, acc30)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 16u) * CML_SST + k8), int(CML_SST), 1)
                acc31 = coopmatMulAdd(ca, cb, acc31)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 32u) * CML_SST + k8), int(CML_SST), 1)
                acc32 = coopmatMulAdd(ca, cb, acc32)
                coopmatLoad(cb, cml_b, int((warp_c * 64u + 48u) * CML_SST + k8), int(CML_SST), 1)
                acc33 = coopmatMulAdd(ca, cb, acc33)
            }
            barrier()
            kb++
        }
        // stores: y[(row0 + token) * d + wrow] — fragment weight-dim contiguous = column-major, stride d
        let dr = gm0 + warp_r * 64u
        let dc = gn0 + warp_c * 64u
        let whole = !EDGE || (gm0 + 128u <= pa.d && gn0 + 128u <= cnt)
        if (whole) {
            let yb = (row0 + dc) * pa.d + dr
            coopmatStore(acc00, y, int(yb), int(pa.d), 1)
            coopmatStore(acc01, y, int(yb + 16u * pa.d), int(pa.d), 1)
            coopmatStore(acc02, y, int(yb + 32u * pa.d), int(pa.d), 1)
            coopmatStore(acc03, y, int(yb + 48u * pa.d), int(pa.d), 1)
            coopmatStore(acc10, y, int(yb + 16u), int(pa.d), 1)
            coopmatStore(acc11, y, int(yb + 16u * pa.d + 16u), int(pa.d), 1)
            coopmatStore(acc12, y, int(yb + 32u * pa.d + 16u), int(pa.d), 1)
            coopmatStore(acc13, y, int(yb + 48u * pa.d + 16u), int(pa.d), 1)
            coopmatStore(acc20, y, int(yb + 32u), int(pa.d), 1)
            coopmatStore(acc21, y, int(yb + 16u * pa.d + 32u), int(pa.d), 1)
            coopmatStore(acc22, y, int(yb + 32u * pa.d + 32u), int(pa.d), 1)
            coopmatStore(acc23, y, int(yb + 48u * pa.d + 32u), int(pa.d), 1)
            coopmatStore(acc30, y, int(yb + 48u), int(pa.d), 1)
            coopmatStore(acc31, y, int(yb + 16u * pa.d + 48u), int(pa.d), 1)
            coopmatStore(acc32, y, int(yb + 32u * pa.d + 48u), int(pa.d), 1)
            coopmatStore(acc33, y, int(yb + 48u * pa.d + 48u), int(pa.d), 1)
        } else {
            static_if (EDGE) {
                // edge tile: every fragment bounces its acc through this warp's cml_o slab
                let ob = gl_SubgroupID * 256u
                for (fi in range(16)) {
                    let fr = uint(fi) / 4u       // fragment row: weight offset fr*16
                    let fc = uint(fi) % 4u       // fragment col: token offset fc*16
                    if (fi == 0) {
                        coopmatStore(acc00, cml_o, int(ob), 16, 0)
                    } elif (fi == 1) {
                        coopmatStore(acc01, cml_o, int(ob), 16, 0)
                    } elif (fi == 2) {
                        coopmatStore(acc02, cml_o, int(ob), 16, 0)
                    } elif (fi == 3) {
                        coopmatStore(acc03, cml_o, int(ob), 16, 0)
                    } elif (fi == 4) {
                        coopmatStore(acc10, cml_o, int(ob), 16, 0)
                    } elif (fi == 5) {
                        coopmatStore(acc11, cml_o, int(ob), 16, 0)
                    } elif (fi == 6) {
                        coopmatStore(acc12, cml_o, int(ob), 16, 0)
                    } elif (fi == 7) {
                        coopmatStore(acc13, cml_o, int(ob), 16, 0)
                    } elif (fi == 8) {
                        coopmatStore(acc20, cml_o, int(ob), 16, 0)
                    } elif (fi == 9) {
                        coopmatStore(acc21, cml_o, int(ob), 16, 0)
                    } elif (fi == 10) {
                        coopmatStore(acc22, cml_o, int(ob), 16, 0)
                    } elif (fi == 11) {
                        coopmatStore(acc23, cml_o, int(ob), 16, 0)
                    } elif (fi == 12) {
                        coopmatStore(acc30, cml_o, int(ob), 16, 0)
                    } elif (fi == 13) {
                        coopmatStore(acc31, cml_o, int(ob), 16, 0)
                    } elif (fi == 14) {
                        coopmatStore(acc32, cml_o, int(ob), 16, 0)
                    } else {
                        coopmatStore(acc33, cml_o, int(ob), 16, 0)
                    }
                    barrier()
                    bounce_out(fr, fc, dr, dc, row0, cnt)
                    barrier()
                }
            }
        }
        }
    }

    def m_tile(wblk0, row0, cnt, gm0, gn0, nbb, warp_r, warp_c, lw, lr0 : uint) {
        static_if (BT == 64u) {
        var acc00, acc01, acc10, acc11 : coopmatAcc_f32_16x16   //! f32, as the l tile's
        var kb = 0u
        while (kb < nbb) {
            stage_a(wblk0, gm0, nbb, kb, lw, lr0)
            stage_b(row0, gn0, cnt, nbb, kb, lw, lr0)
            barrier()
            for [unroll] (ks in range(2)) {   // 2 K-subtiles x (2 A rows x 2 B cols), the L MMA order
                let k8 = uint(ks) * 8u
                var ca : coopmatA_f16_16x16
                var cb : coopmatB_f16_16x16
                coopmatLoad(ca, cml_a, int((warp_r * 32u) * CML_SST + k8), int(CML_SST), 0)
                coopmatLoad(cb, cml_b, int((warp_c * 32u) * CML_SST + k8), int(CML_SST), 1)
                acc00 = coopmatMulAdd(ca, cb, acc00)
                coopmatLoad(cb, cml_b, int((warp_c * 32u + 16u) * CML_SST + k8), int(CML_SST), 1)
                acc01 = coopmatMulAdd(ca, cb, acc01)
                coopmatLoad(ca, cml_a, int((warp_r * 32u + 16u) * CML_SST + k8), int(CML_SST), 0)
                coopmatLoad(cb, cml_b, int((warp_c * 32u) * CML_SST + k8), int(CML_SST), 1)
                acc10 = coopmatMulAdd(ca, cb, acc10)
                coopmatLoad(cb, cml_b, int((warp_c * 32u + 16u) * CML_SST + k8), int(CML_SST), 1)
                acc11 = coopmatMulAdd(ca, cb, acc11)
            }
            barrier()
            kb++
        }
        // stores: y[(row0 + token) * d + wrow] — same column-major layout as the L tile
        let dr = gm0 + warp_r * 32u
        let dc = gn0 + warp_c * 32u
        let whole = !EDGE || (gm0 + 64u <= pa.d && gn0 + 64u <= cnt)
        if (whole) {
            let yb = (row0 + dc) * pa.d + dr
            coopmatStore(acc00, y, int(yb), int(pa.d), 1)
            coopmatStore(acc01, y, int(yb + 16u * pa.d), int(pa.d), 1)
            coopmatStore(acc10, y, int(yb + 16u), int(pa.d), 1)
            coopmatStore(acc11, y, int(yb + 16u * pa.d + 16u), int(pa.d), 1)
        } else {
            static_if (EDGE) {
                // edge tile: bounce each acc through this warp's cml_o slab, bounds-checked write-out
                let ob = gl_SubgroupID * 256u
                for (fi in range(4)) {
                    let fr = uint(fi) / 2u       // fragment row: weight offset fr*16
                    let fc = uint(fi) % 2u       // fragment col: token offset fc*16
                    if (fi == 0) {
                        coopmatStore(acc00, cml_o, int(ob), 16, 0)
                    } elif (fi == 1) {
                        coopmatStore(acc01, cml_o, int(ob), 16, 0)
                    } elif (fi == 2) {
                        coopmatStore(acc10, cml_o, int(ob), 16, 0)
                    } else {
                        coopmatStore(acc11, cml_o, int(ob), 16, 0)
                    }
                    barrier()
                    bounce_out(fr, fc, dr, dc, row0, cnt)
                    barrier()
                }
            }
        }
        }
    }
}


//! the Q8_0 leaf: eight 32-blocks a step, a staged uint a block word
[vk_dispatch(name = "q8_batch_cmf16_cls", grid = "wgs", params = "wgs : int64")]
class CmF16Batch : CmF16Base {
    @ssbo @binding = 0 wq : array<uint>        //! weight quant words
    @ssbo @binding = 1 wsh : array<float16>    //! per-block weight scales

    def override stage(s, wblk0, row0, cnt, xt, wt, nblk, tid : uint) {
        let b0 = s * 8u
        for (i in range(16)) {       // stage A: 32x64 = 2048 uints, 16/thread; OOR -> 0
            let u = tid * 16u + uint(i)
            let tok_row = u / 64u
            let chunk = u % 64u
            let blk = chunk / 8u
            let w = chunk % 8u
            let xrow = xt * 32u + tok_row
            let gblk = b0 + blk
            var packed = 0u
            var xs = 0.0
            if (xrow < cnt && gblk < nblk) {
                packed = xqw[((row0 + xrow) * nblk + gblk) * 8u + w]
                xs = axs[(row0 + xrow) * nblk + gblk]
            }
            let qv = int4(unpack8(int(packed)))
            let o = tok_row * 256u + blk * 32u + w * 4u
            cm_as[o] = float16(float(qv.x) * xs)
            cm_as[o + 1u] = float16(float(qv.y) * xs)
            cm_as[o + 2u] = float16(float(qv.z) * xs)
            cm_as[o + 3u] = float16(float(qv.w) * xs)
        }
        for (i in range(16)) {       // stage B: 32x64 = 2048 uints, 16/thread; OOR -> 0
            let u = tid * 16u + uint(i)
            let out_col = u / 64u
            let chunk = u % 64u
            let blk = chunk / 8u
            let w = chunk % 8u
            let wcol = wt * 32u + out_col
            let gblk = b0 + blk
            var packed = 0u
            var ws = 0.0
            if (wcol < pa.d && gblk < nblk) {
                packed = wq[(wblk0 + wcol * nblk + gblk) * 8u + w]
                ws = float(wsh[wblk0 + wcol * nblk + gblk])
            }
            let qv = int4(unpack8(int(packed)))
            let k = blk * 32u + w * 4u
            cm_bs[k * 32u + out_col] = float16(float(qv.x) * ws)
            cm_bs[(k + 1u) * 32u + out_col] = float16(float(qv.y) * ws)
            cm_bs[(k + 2u) * 32u + out_col] = float16(float(qv.z) * ws)
            cm_bs[(k + 3u) * 32u + out_col] = float16(float(qv.w) * ws)
        }
    }

    [spirv_kernel(local_size_x = 128, name = "q8_batch_cmf16_cls_spv")]
    def run {
        let nbb = pa.n / 32u
        body((nbb + 7u) / 8u, nbb)
    }
}

//! int8 path: one MMA a Q8_0 block, s32 spilled for the SIMT scale
[vk_dispatch(name = "q8_batch_cmi8_cls", grid = "wgs", params = "wgs : int64")]
class CmI8Batch : MoeCmBase {
    @ssbo @binding = 0 wq8 : array<int8>       //! int8 view of the weight quant bytes
    @ssbo @binding = 1 wsh : array<float16>    //! per-block weight scales
    @ssbo @binding = 3 xq8 : array<int8>       //! int8 view of the activation quant bytes
    @ssbo @binding = 4 axs : array<float>      //! per-block activation scales
    @workgroup cmi_s32 : int[1024]     //! 4 subgroups x 16x16 s32 spill
    @workgroup cmi_acc : float[1024]   //! 4 subgroups x 16x16 f32 accumulator

    [spirv_kernel(local_size_x = 128, name = "q8_batch_cmi8_cls_spv")]
    def run {
        let reg = region_rec()
        let wblk0 = reg.x
        let row0 = reg.y
        let cnt = reg.z
        let tix = reg.w
        let wtiles = (pa.d + 31u) / 32u
        let xt = tix / wtiles
        let wt = tix % wtiles
        let nbb = pa.n / 32u
        let sg = gl_SubgroupID
        let lane = gl_SubgroupInvocationID
        let row_half = sg / 2u
        let col_half = sg % 2u
        let sg_tok_row0 = xt * 32u + row_half * 16u
        let sg_out_col0 = wt * 32u + col_half * 16u
        for (e in range(8)) {
            cmi_acc[sg * 256u + lane * 8u + uint(e)] = 0.0
        }
        var blk = 0u
        while (blk < nbb) {
            var a : coopmatA_s8_16x32
            var b : coopmatB_s8_32x16
            coopmatLoad(a, xq8, ((row0 + sg_tok_row0) * nbb + blk) * 32u, int(pa.n), 0)      // A 16 rows, rowmajor
            coopmatLoad(b, wq8, (wblk0 + sg_out_col0 * nbb + blk) * 32u, int(pa.n), 1)       // B 16 cols, colmajor
            var s32 : coopmatAcc_s32_16x16
            s32 = coopmatMulAdd(a, b, s32)   // nolint:STYLE011 — MulAdd seeds from its own zero-init tile
            coopmatStore(s32, cmi_s32, int(sg * 256u), 16, 0)
            barrier()
            for (e in range(8)) {
                let idx = lane * 8u + uint(e)
                let m = idx / 16u
                let nn = idx % 16u
                let xs = axs[(row0 + sg_tok_row0 + m) * nbb + blk]
                let ws = float(wsh[wblk0 + (sg_out_col0 + nn) * nbb + blk])
                // i*ws*xs: Q8Batch's order, bit-parity with sdot4
                cmi_acc[sg * 256u + idx] += float(cmi_s32[sg * 256u + idx]) * ws * xs
            }
            barrier()
            blk++
        }
        for (e in range(8)) {
            let idx = lane * 8u + uint(e)
            let m = idx / 16u
            let nn = idx % 16u
            let orow = sg_tok_row0 + m
            let ocol = sg_out_col0 + nn
            if (orow < cnt && ocol < pa.d) {
                y[(row0 + orow) * pa.d + ocol] = cmi_acc[sg * 256u + idx]
            }
        }
    }
}


struct MmqFeedArgs {
    n : uint      //! the row width, whole 32-blocks
    rows : uint
}

//! Rows quantized for the int8 tiles, one lane a (row, 32-block): the block's 32 int8 and, beside its scale, the scale
//! times the quants' sum (a min term's factor). `SRC16` reads the rows as halves.
[ |> template_struct_instance]
class template MmqFeedT {
    @ssbo @binding = 0 @readonly @template_gate = "!SRC16" x4 : array<float4>   //! the rows as f32, [rows x n]
    @ssbo @binding = 0 @readonly @template_gate = SRC16 xh4 : array<uint4>      //! the rows as f16, eight halves a word
    @ssbo @binding = 1 xq4 : array<uint4>             //! (row, block)'s 32 int8 at (row * nb + block) * 2
    @ssbo @binding = 2 xsc : array<float2>            //! (row, block): the scale, the scale times the quants' sum
    @push_constant pa : MmqFeedArgs
    @template_constant SRC16 : bool = false

    //! the block's floats 4i .. 4i + 3 of the eight quads
    [spirv_inline]
    def quad(src, i : uint) : float4 {
        static_if (SRC16) {
            let w = xh4[src + (i >> 1u)]
            let lo = unpackHalf2x16(w[int((i & 1u) * 2u)])
            let hi = unpackHalf2x16(w[int((i & 1u) * 2u + 1u)])
            return float4(lo.x, lo.y, hi.x, hi.y)
        } else {
            return x4[src + i]
        }
    }

    [spirv_inline]
    def feed_body {
        let nb = pa.n / 32u
        let li = gl_WorkGroupID.x * 256u + gl_LocalInvocationID.x
        if (li < pa.rows * nb) {
            let row = li / nb
            let blk = li - row * nb
            var src : uint
            static_if (SRC16) {
                src = (row * pa.n + blk * 32u) / 8u
            } else {
                src = (row * pa.n + blk * 32u) / 4u
            }
            var amax = 0.0
            for [unroll_full] (i in range(8)) {
                let a = abs(quad(src, uint(i)))
                amax = max(amax, max(max(a.x, a.y), max(a.z, a.w)))
            }
            let inv = amax > 0.0 ? 127.0 / amax : 0.0
            var sum = 0
            for [unroll_full] (h in range(2)) {
                var w = uint4(0u)
                for [unroll_full] (c in range(4)) {
                    let f = quad(src, uint(h * 4 + c)) * inv
                    let qx = int(floor(f.x + 0.5))
                    let qy = int(floor(f.y + 0.5))
                    let qz = int(floor(f.z + 0.5))
                    let qw = int(floor(f.w + 0.5))
                    sum += qx + qy + qz + qw
                    w[c] = uint(qx & 255) | (uint(qy & 255) << 8u) | (uint(qz & 255) << 16u) | (uint(qw & 255) << 24u)
                }
                xq4[(row * nb + blk) * 2u + uint(h)] = w
            }
            let sc = amax / 127.0
            xsc[row * nb + blk] = float2(sc, sc * float(sum))
        }
    }
}

[vk_dispatch(name = "mmq_feed_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class MmqFeed : MmqFeedT {
    [spirv_kernel(local_size_x = 256, name = "mmq_feed_cls_spv")]
    def run {
        feed_body()
    }
}

//! the feed over f16 rows (the routed block's hidden rows)
[vk_dispatch(name = "mmq_feed16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class MmqFeed16 : MmqFeedT {
    override SRC16 = true

    [spirv_kernel(local_size_x = 256, name = "mmq_feed16_cls_spv")]
    def run {
        feed_body()
    }
}

struct MmqInvArgs {
    nk : uint   //! the window's bucket rows
    k : uint    //! slots a position
    off : uint  //! the map's first word in `tok`
}

//! every bucket row's token row: the schedule's slot map inverted
[vk_dispatch(name = "mmq_inv_cls", grid = "wgs", params = "wgs : int64")]
class MmqInv {
    @ssbo @binding = 0 @readonly slot_idx : array<uint>   //! grid entry (position * k + slot) -> its bucket row
    @ssbo @binding = 1 tok : array<uint>                   //! bucket row -> its token row
    @push_constant pa : MmqInvArgs

    [spirv_kernel(local_size_x = 256, name = "mmq_inv_cls_spv")]
    def run {
        let r = gl_WorkGroupID.x * 256u + gl_LocalInvocationID.x
        if (r < pa.nk) {
            let b = slot_idx[r]
            if (b < pa.nk) {
                tok[pa.off + b] = r / pa.k
            }
        }
    }
}

let MMQ_QP = 20u   //! the int8 stage's row stride in words: two 32-blocks and four of pad (banks)

//! The window tile on the s8 cooperative matrices, the body every format stamps: 128 weight rows by `TOKS` rows a
//! workgroup of `LANES`, the weight codes by the feed's int8 rows, the scales applied after the product.
[ |> template_struct_instance, arch(at = "../ARCHITECTURE_GPU_VULKAN_KHR.md#khr-int8-tiles")]
class template KqMmqKhrT : MoeCmBase {
    @ssbo @binding = 0 @role = "weight" @readonly @template_gate = "!W32" wq4 : array<uint4>    //! the quant plane as 16-byte words
    @ssbo @binding = 0 @role = "weight" @readonly @template_gate = W32 wqw : array<uint>        //! ... as words, a format whose blocks are no whole 16-byte words
    @ssbo @binding = 1 @role = "weight" @readonly ws : array<uint>      //! the scale plane as words
    @ssbo @binding = 3 @readonly xq4 : array<uint4>    //! the rows' int8 (`MmqFeedT`)
    @ssbo @binding = 4 @readonly xsc : array<float2>
    @ssbo @binding = 6 @readonly tok : array<uint>     //! the region's row -> its feed row
    @workgroup mq_a : uint[2560]      //! 128 weight rows x MMQ_QP
    @workgroup mq_b : uint[2560]      //! up to 128 rows x MMQ_QP
    @workgroup mq_as : float2[256]    //! [block of the step][weight row]: the scale, the min term
    @workgroup mq_bs : float2[256]    //! [block of the step][row]: the scale, the scale times the quants' sum
    @template_constant TOKS : uint = 128u    //!< the rows a tile
    @template_constant LANES : uint = 512u   //!< the workgroup: 128 x TOKS / 32 lanes
    @template_constant MIN : bool = true     //!< the format's blocks carry a min term
    @template_constant HALF2 : bool = false  //!< a block's two 16-deep halves carry a scale each (`w_scale`'s pair), no min term
    @template_constant W32 : bool = false    //!< the quant plane bound as words (`wqw`)

    //! the format: block `b` of weight row `wrow` of the plane at `pb` (the region's base, in the format's own blocks) -
    //! its plane words (`w_load1` where one 16-byte word does not hold the block), its scale and min term, and its 32
    //! int8 codes into the stage's eight words at `base`
    def abstract w_load0(pb, wrow, b : uint) : uint4
    def w_load1(pb, wrow, b : uint) : uint4 => uint4(0u)
    def abstract w_scale(pb, wrow, b : uint) : float2
    def abstract w_put(base : uint; q0, q1 : uint4) : void

    [spirv_inline]
    def mmq_body {
        let reg = region_rec()
        if (reg.z != 0u) {
            tile(reg)
        }
    }

    //! weight job `j` of the step at block `wk` - row j >> 1, the step's block j & 1: its loads, zero past the plane
    def job_q0(j, wk, wblk0, m0, nb : uint) : uint4 {
        let b = wk + (j & 1u)
        let wrow = m0 + (j >> 1u)
        if (wrow < pa.d && b < nb) {
            return w_load0(wblk0, wrow, b)
        }
        return uint4(0u)
    }

    def job_q1(j, wk, wblk0, m0, nb : uint) : uint4 {
        let b = wk + (j & 1u)
        let wrow = m0 + (j >> 1u)
        if (wrow < pa.d && b < nb) {
            return w_load1(wblk0, wrow, b)
        }
        return uint4(0u)
    }

    def job_sc(j, wk, wblk0, m0, nb : uint) : float2 {
        let b = wk + (j & 1u)
        let wrow = m0 + (j >> 1u)
        if (wrow < pa.d && b < nb) {
            return w_scale(wblk0, wrow, b)
        }
        return float2(0.0, 0.0)
    }

    def job_put(j : uint; q0, q1 : uint4; sm : float2) {
        let row = j >> 1u
        w_put(row * MMQ_QP + (j & 1u) * 8u, q0, q1)
        mq_as[(j & 1u) * 128u + row] = sm
    }

    def tile(reg : uint4) {   // nolint:STYLE037,STYLE038 — one register-coupled stage / product / scale loop: the loads, the fragments and the sums ride the same lanes
        let wblk0 = reg.x
        let row0 = reg.y
        let cnt = reg.z
        let ttiles = max(1u, (cnt + TOKS - 1u) / TOKS)
        let t0 = (reg.w % ttiles) * TOKS
        let m0 = (reg.w / ttiles) * 128u
        let tid = gl_LocalInvocationID.x
        let sg = gl_SubgroupID
        let lane = gl_SubgroupInvocationID
        let nb = pa.n / 32u
        let wrow0 = (sg & 3u) * 32u
        let trow0 = (sg >> 2u) * 32u
        let live = t0 + trow0 < cnt
        let ecol = lane & 15u
        let erow = lane >> 4u
        let wjob = tid < 256u   // the lanes with a weight job: every lane of the s tile takes two
        // the walk's first block: two a weight tile, counted across the plane (`wblk0` over a tile's blocks, the format's unit folded by `w_tile_of`)
        let rot = (((m0 >> 7u) + plane_tile(wblk0)) * 2u) % max(1u, nb)
        // the lane's row job: row tid >> 1 of the tile, the step's block tid & 1
        let xjob = tid < TOKS * 2u
        let xr = tid >> 1u
        let xsb = tid & 1u
        let xbase = xr * MMQ_QP + xsb * 8u
        let x_in = xjob && t0 + xr < cnt
        var xrow = 0u
        if (x_in) {
            xrow = tok[row0 + t0 + xr]
        }
        var sums : float[32]
        for [unroll_full] (i in range(32)) {
            sums[i] = 0.0
        }
        var pw0 = uint4(0u)
        var pw1 = uint4(0u)
        var pv0 = uint4(0u)
        var pv1 = uint4(0u)
        var ps0 = float2(0.0, 0.0)
        var ps1 = float2(0.0, 0.0)
        var px0 = uint4(0u)
        var px1 = uint4(0u)
        var pxs = float2(0.0, 0.0)
        if (wjob) {
            pw0 = job_q0(tid, rot, wblk0, m0, nb)
            pv0 = job_q1(tid, rot, wblk0, m0, nb)
            ps0 = job_sc(tid, rot, wblk0, m0, nb)
            static_if (LANES == 128u) {
                pw1 = job_q0(tid + 128u, rot, wblk0, m0, nb)
                pv1 = job_q1(tid + 128u, rot, wblk0, m0, nb)
                ps1 = job_sc(tid + 128u, rot, wblk0, m0, nb)
            }
        }
        if (x_in && rot + xsb < nb) {
            px0 = xq4[(xrow * nb + rot + xsb) * 2u]
            px1 = xq4[(xrow * nb + rot + xsb) * 2u + 1u]
            pxs = xsc[xrow * nb + rot + xsb]
        }
        var blk = 0u
        while (blk < nb) {
            if (wjob) {
                job_put(tid, pw0, pv0, ps0)
                static_if (LANES == 128u) {
                    job_put(tid + 128u, pw1, pv1, ps1)
                }
            }
            if (xjob) {
                for [unroll_full] (c in range(4)) {
                    mq_b[xbase + uint(c)] = px0[c]
                    mq_b[xbase + 4u + uint(c)] = px1[c]
                }
                mq_bs[xsb * 128u + xr] = pxs
            }
            barrier()
            let nx = blk + 2u
            if (nx < nb) {
                let wk = nx + rot < nb ? nx + rot : nx + rot - nb   // the walked step: nb and rot are even, a step stays whole
                if (wjob) {
                    pw0 = job_q0(tid, wk, wblk0, m0, nb)
                    pv0 = job_q1(tid, wk, wblk0, m0, nb)
                    ps0 = job_sc(tid, wk, wblk0, m0, nb)
                    static_if (LANES == 128u) {
                        pw1 = job_q0(tid + 128u, wk, wblk0, m0, nb)
                        pv1 = job_q1(tid + 128u, wk, wblk0, m0, nb)
                        ps1 = job_sc(tid + 128u, wk, wblk0, m0, nb)
                    }
                }
                if (x_in) {
                    let b = wk + xsb
                    if (b < nb) {
                        px0 = xq4[(xrow * nb + b) * 2u]
                        px1 = xq4[(xrow * nb + b) * 2u + 1u]
                        pxs = xsc[xrow * nb + b]
                    } else {
                        px0 = uint4(0u)
                        px1 = uint4(0u)
                        pxs = float2(0.0, 0.0)
                    }
                }
            }
            if (live) {
                for [unroll_full] (s in range(2)) {
                    let so = uint(s) * 8u
                    var a : coopmatA_s8_16x16[4]   // [r * 2 + h]: weight fragment r, the block's low or high sixteen k
                    for [unroll_full] (r in range(2)) {
                        for [unroll_full] (hk in range(2)) {
                            coopmatLoad(a[r * 2 + hk], mq_a, int((wrow0 + uint(r) * 16u) * MMQ_QP + so + uint(hk) * 4u), int(MMQ_QP), 0)
                        }
                    }
                    for [unroll_full] (c in range(2)) {
                        var bl, bh : coopmatB_s8_16x16
                        coopmatLoad(bl, mq_b, int((trow0 + uint(c) * 16u) * MMQ_QP + so), int(MMQ_QP), 1)
                        coopmatLoad(bh, mq_b, int((trow0 + uint(c) * 16u) * MMQ_QP + so + 4u), int(MMQ_QP), 1)
                        let sbv = mq_bs[uint(s) * 128u + trow0 + uint(c) * 16u + ecol]
                        for [unroll_full] (r in range(2)) {
                            var p : coopmatAcc_s32_16x16
                            p = coopmatMulAdd(a[r * 2], bl, p)   // nolint:STYLE011 — MulAdd seeds from its own zero-init tile
                            static_if (HALF2) {
                                for [unroll_full] (e in range(8)) {
                                    let sav = mq_as[uint(s) * 128u + wrow0 + uint(r) * 16u + erow + uint(e) * 2u]
                                    sums[(r * 2 + c) * 8 + e] += float(coopmatElem(p, uint(e))) * sav.x * sbv.x
                                }
                                var ph : coopmatAcc_s32_16x16
                                ph = coopmatMulAdd(a[r * 2 + 1], bh, ph)   // nolint:STYLE011 — MulAdd seeds from its own zero-init tile
                                for [unroll_full] (e in range(8)) {
                                    let sav = mq_as[uint(s) * 128u + wrow0 + uint(r) * 16u + erow + uint(e) * 2u]
                                    sums[(r * 2 + c) * 8 + e] += float(coopmatElem(ph, uint(e))) * sav.y * sbv.x
                                }
                            } else {
                                p = coopmatMulAdd(a[r * 2 + 1], bh, p)
                                for [unroll_full] (e in range(8)) {
                                    let sav = mq_as[uint(s) * 128u + wrow0 + uint(r) * 16u + erow + uint(e) * 2u]
                                    static_if (MIN) {
                                        sums[(r * 2 + c) * 8 + e] += float(coopmatElem(p, uint(e))) * sav.x * sbv.x + sav.y * sbv.y
                                    } else {
                                        sums[(r * 2 + c) * 8 + e] += float(coopmatElem(p, uint(e))) * sav.x * sbv.x
                                    }
                                }
                            }
                        }
                    }
                }
            }
            barrier()
            blk = nx
        }
        if (live) {
            for [unroll_full] (r in range(2)) {
                for [unroll_full] (c in range(2)) {
                    let tc = t0 + trow0 + uint(c) * 16u + ecol
                    for [unroll_full] (e in range(8)) {
                        let mr = m0 + wrow0 + uint(r) * 16u + erow + uint(e) * 2u
                        if (mr < pa.d && tc < cnt) {
                            y[(row0 + tc) * pa.d + mr] = sums[(r * 2 + c) * 8 + e]
                        }
                    }
                }
            }
        }
    }

    //! the weight tile of the plane the region at `pb` starts on: the format's blocks a row, 128 rows a tile
    def abstract plane_tile(pb : uint) : uint
}

//! Q4_K: a superblock's eight sub-blocks of 16 nibble bytes, five scale words (d | dmin, eight sc, eight mn)
[ |> template_struct_instance]
class template K4MmqT : KqMmqKhrT {
    def override plane_tile(pb : uint) : uint => pb / ((pa.n / 256u) * 128u)

    def override w_load0(pb, wrow, b : uint) : uint4 => wq4[(pb + wrow * (pa.n / 256u) + (b >> 3u)) * 8u + (b & 7u)]

    def override w_scale(pb, wrow, b : uint) : float2 {
        let sr = (pb + wrow * (pa.n / 256u) + (b >> 3u)) * 5u
        let g = b & 7u
        let sm = k4_scale_min(unpackHalf2x16(ws[sr]), ws[sr + 1u + (g >> 2u)], ws[sr + 3u + (g >> 2u)], g)
        return float2(sm.x, -sm.y)
    }

    def override w_put(base : uint; q0, q1 : uint4) : void {
        for [unroll_full] (c in range(4)) {
            mq_a[base + uint(c)] = nib_word(q0[c], 0u)
            mq_a[base + 4u + uint(c)] = nib_word(q0[c], 4u)
        }
    }
}

//! Q5_K: Q4_K's nibbles and scale words, a superblock ten 16-byte words - the last two its fifth bits, a word a sub-block
[ |> template_struct_instance]
class template K5MmqT : KqMmqKhrT {
    def override plane_tile(pb : uint) : uint => pb / ((pa.n / 256u) * 128u)

    def override w_load0(pb, wrow, b : uint) : uint4 => wq4[(pb + wrow * (pa.n / 256u) + (b >> 3u)) * 10u + (b & 7u)]

    def override w_load1(pb, wrow, b : uint) : uint4 {
        let g = b & 7u
        return uint4(wq4[(pb + wrow * (pa.n / 256u) + (b >> 3u)) * 10u + 8u + (g >> 2u)][int(g & 3u)], 0u, 0u, 0u)
    }

    def override w_scale(pb, wrow, b : uint) : float2 {
        let sr = (pb + wrow * (pa.n / 256u) + (b >> 3u)) * 5u
        let g = b & 7u
        let sm = k4_scale_min(unpackHalf2x16(ws[sr]), ws[sr + 1u + (g >> 2u)], ws[sr + 3u + (g >> 2u)], g)
        return float2(sm.x, -sm.y)
    }

    def override w_put(base : uint; q0, q1 : uint4) : void {
        for [unroll_full] (c in range(4)) {
            let hb = q1.x >> (uint(c) * 8u)   // byte c: elements 4c .. 4c + 3, the low half's bits 0 .. 3, the high half's 4 .. 7
            mq_a[base + uint(c)] = k5_word(q0[c], hb, 0u)
            mq_a[base + 4u + uint(c)] = k5_word(q0[c], hb >> 4u, 4u)
        }
    }
}

//! four 6-bit codes a word as int8 less 32: a code under 32 keeps its low five bits under three sign bits
def mmq_k6_s8(w : uint) : uint {
    let neg = ~w & 0x20202020u
    return (w & 0x1F1F1F1Fu) | neg | (neg << 1u) | (neg << 2u)
}

//! four elements' high bit pairs of the low half (`h0`) and the high half (`h1`) at `hs`, a byte an element pair
def mmq_k6_hi(h0, h1, hs : uint) : uint => ((h0 >> hs) & 0x03030303u) | (((h1 >> hs) & 0x03030303u) << 2u)

//! Q6_K: a superblock twelve 16-byte words - eight of nibbles, a word a 32-block, and four of high bit pairs, two words a
//! four-block group - and five scale words (sixteen int8 scales, the f16 d): a code less 32 is the int8, a 16-deep half
//! its own scale
[ |> template_struct_instance]
class template K6MmqT : KqMmqKhrT {
    override MIN = false
    override HALF2 = true

    def override plane_tile(pb : uint) : uint => pb / ((pa.n / 256u) * 128u)

    def override w_load0(pb, wrow, b : uint) : uint4 => wq4[(pb + wrow * (pa.n / 256u) + (b >> 3u)) * 12u + (b & 7u)]

    //! the block's high bit pairs, a byte an element pair: bits 0 .. 1 the low half's element, bits 2 .. 3 the high half's
    def override w_load1(pb, wrow, b : uint) : uint4 {
        let g = b & 7u
        let hbase = (pb + wrow * (pa.n / 256u) + (b >> 3u)) * 12u + 8u + (g >> 2u) * 2u
        let hs = (g & 3u) * 2u
        let h0 = wq4[hbase]
        let h1 = wq4[hbase + 1u]
        return uint4(mmq_k6_hi(h0.x, h1.x, hs), mmq_k6_hi(h0.y, h1.y, hs), mmq_k6_hi(h0.z, h1.z, hs), mmq_k6_hi(h0.w, h1.w, hs))
    }

    def override w_scale(pb, wrow, b : uint) : float2 {
        let sr = (pb + wrow * (pa.n / 256u) + (b >> 3u)) * 5u
        let si = (b & 7u) * 2u
        let scw = ws[sr + (si >> 2u)]
        let d = unpackHalf2x16(ws[sr + 4u]).x
        return float2(d * float(k6_sc(scw, si)), d * float(k6_sc(scw, si + 1u)))
    }

    def override w_put(base : uint; q0, q1 : uint4) : void {
        for [unroll_full] (c in range(4)) {
            mq_a[base + uint(c)] = mmq_k6_s8(k6_word(nib_word(q0[c], 0u), q1[c], 0u))
            mq_a[base + 4u + uint(c)] = mmq_k6_s8(k6_word(nib_word(q0[c], 4u), q1[c], 2u))
        }
    }
}

//! Q5_1 and, under `Q50`, the per-32 Q5_0: a 20-byte block - four nibble words (element j low, j + 16 high), then the word
//! of fifth bits, bit e element e's - read off the word view. Q5_1's weight is d x code + m off a scale word a block;
//! Q5_0's is d x (code - 16), its d a half of a scale word two blocks share
[ |> template_struct_instance]
class template Q51MmqT : KqMmqKhrT {
    override W32 = true
    @template_constant Q50 : bool = false   //!< the per-32 Q5_0: no m, the code less 16

    def override plane_tile(pb : uint) : uint => pb / ((pa.n / 32u) * 128u)

    def override w_load0(pb, wrow, b : uint) : uint4 {
        let at = (pb + wrow * (pa.n / 32u) + b) * KQ_Q51_QWORDS
        return uint4(wqw[at], wqw[at + 1u], wqw[at + 2u], wqw[at + 3u])
    }

    def override w_load1(pb, wrow, b : uint) : uint4 => uint4(wqw[(pb + wrow * (pa.n / 32u) + b) * KQ_Q51_QWORDS + KQ_B32_QWORDS], 0u, 0u, 0u)

    def override w_scale(pb, wrow, b : uint) : float2 {
        let blk = pb + wrow * (pa.n / 32u) + b
        static_if (Q50) {
            return float2(q40_d_of(ws[blk >> 1u], blk), 0.0)
        } else {
            return unpackHalf2x16(ws[blk])
        }
    }

    def override w_put(base : uint; q0, q1 : uint4) : void {
        for [unroll_full] (c in range(4)) {
            let lo = k5_word(q0[c], q1.x >> (uint(c) * 4u), 0u)
            let hi = k5_word(q0[c], q1.x >> (16u + uint(c) * 4u), 4u)
            static_if (Q50) {
                mq_a[base + uint(c)] = q50_signed_word(lo)
                mq_a[base + 4u + uint(c)] = q50_signed_word(hi)
            } else {
                mq_a[base + uint(c)] = lo
                mq_a[base + 4u + uint(c)] = hi
            }
        }
    }
}

//! Q8_0: a block's 32 int8 as two 16-byte words, an f16 scale a block, no min term
[ |> template_struct_instance]
class template Q8MmqT : KqMmqKhrT {
    override MIN = false

    def override plane_tile(pb : uint) : uint => pb / ((pa.n / 32u) * 128u)

    def override w_load0(pb, wrow, b : uint) : uint4 => wq4[(pb + wrow * (pa.n / 32u) + b) * 2u]

    def override w_load1(pb, wrow, b : uint) : uint4 => wq4[(pb + wrow * (pa.n / 32u) + b) * 2u + 1u]

    def override w_scale(pb, wrow, b : uint) : float2 {
        let blk = pb + wrow * (pa.n / 32u) + b
        return float2(q40_d_of(ws[blk >> 1u], blk), 0.0)
    }

    def override w_put(base : uint; q0, q1 : uint4) : void {
        for [unroll_full] (c in range(4)) {
            mq_a[base + uint(c)] = q0[c]
            mq_a[base + 4u + uint(c)] = q1[c]
        }
    }
}

//! a 0/1-lane Q1_0 block's (scale, min) pair under its d: the lanes doubled, -d over the activation sum
def mmq_bits01_scale(d : float) : float2 => float2(2.0 * d, -d)

//! the per-32 low-bit pair on the int8 tile over its leaf's format tag (`FMT`): Q2_0 (`Q20MmqT`) and Q1_0 (`Q10MmqT`) off the word
//! view, no min term, a block reading its scale group's f16 d through the per-32 family's scale word
[ |> template_struct_instance]
class template LowbitMmqBaseT : KqMmqKhrT {
    override W32 = true
    override MIN = false

    def override plane_tile(pb : uint) : uint => pb / max(1u, (pa.n / 32u) * 128u)

    //! block `b` of weight row `wrow` of the plane at `pb`
    def blk_at(pb, wrow, b : uint) : uint => pb + wrow * (pa.n / 32u) + b

    //! block `blk`'s f16 d (`blk32_sword`, `blk32_scale`)
    def grp_d(blk : uint) : float => blk32_scale(type<FMT>, ws[blk32_sword(type<FMT>, blk)], blk).x
}

//! Q2_0: a block's two code words (element j at bits 2j of the little-endian pair), the codes spread to signed int8 lanes q - 1
[ |> template_struct_instance]
class template Q20MmqT : LowbitMmqBaseT {
    typedef FMT = KqTag_q20

    //! the two code words at word `at`
    def code_pair(at : uint) : uint4 => uint4(wqw[at], wqw[at + 1u], 0u, 0u)

    def override w_load0(pb, wrow, b : uint) : uint4 => code_pair(blk_at(pb, wrow, b) * KQ_Q20_QWORDS)

    def override w_scale(pb, wrow, b : uint) : float2 => float2(grp_d(blk_at(pb, wrow, b)), 0.0)

    def override w_put(base : uint; q0, q1 : uint4) : void {
        let lo = blk32_q20_quad(q0.x)
        let hi = blk32_q20_quad(q0.y)
        for [unroll_full] (c in range(4)) {
            mq_a[base + uint(c)] = lo[c]
            mq_a[base + 4u + uint(c)] = hi[c]
        }
    }
}

//! Q1_0: a block's one sign word (element j at bit j), the bits spread to signed int8 lanes +-1 under d; under `BITS01` the bits
//! stage as 0/1 lanes under 2d with -d on the activation sum, the min term (`MIN`)
[ |> template_struct_instance]
class template Q10MmqT : LowbitMmqBaseT {
    typedef FMT = KqTag_q10
    @template_constant BITS01 : bool = false   //!< the sign word staged as 0/1 lanes, the -d term folded over the activation sum

    def override w_load0(pb, wrow, b : uint) : uint4 => uint4(wqw[blk_at(pb, wrow, b) * KQ_Q10_QWORDS], 0u, 0u, 0u)

    def override w_scale(pb, wrow, b : uint) : float2 {
        static_if (BITS01) {
            return mmq_bits01_scale(grp_d(blk_at(pb, wrow, b)))
        } else {
            return float2(grp_d(blk_at(pb, wrow, b)), 0.0)
        }
    }

    def override w_put(base : uint; q0, q1 : uint4) : void {
        for [unroll_full] (c in range(4)) {
            let lo = q10_bit_lanes(q0.x >> (uint(c) * 4u))
            let hi = q10_bit_lanes(q0.x >> (16u + uint(c) * 4u))
            static_if (BITS01) {
                mq_a[base + uint(c)] = lo
                mq_a[base + 4u + uint(c)] = hi
            } else {
                mq_a[base + uint(c)] = q10_signed_word(lo)
                mq_a[base + 4u + uint(c)] = q10_signed_word(hi)
            }
        }
    }
}

//! Q4_K on the int8 tile: 128 rows a tile, sixteen subgroups
[vk_dispatch(name = "kq_batch_k4_mmq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K4Mmq : K4MmqT {
    [spirv_kernel(local_size_x = 512, name = "kq_batch_k4_mmq_cls_spv")]
    def run {
        mmq_body()
    }
}

//! ... and its short tile: 32 rows, four subgroups, every one live on a short piece
[vk_dispatch(name = "kq_batch_k4_mmqs_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K4MmqS : K4MmqT {
    override TOKS = 32u
    override LANES = 128u

    [spirv_kernel(local_size_x = 128, name = "kq_batch_k4_mmqs_cls_spv")]
    def run {
        mmq_body()
    }
}

//! Q5_K on the int8 tile: 128 rows a tile, sixteen subgroups
[vk_dispatch(name = "kq_batch_k5_mmq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K5Mmq : K5MmqT {
    [spirv_kernel(local_size_x = 512, name = "kq_batch_k5_mmq_cls_spv")]
    def run {
        mmq_body()
    }
}

//! ... and its short tile: 32 rows, four subgroups, every one live on a short piece
[vk_dispatch(name = "kq_batch_k5_mmqs_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K5MmqS : K5MmqT {
    override TOKS = 32u
    override LANES = 128u

    [spirv_kernel(local_size_x = 128, name = "kq_batch_k5_mmqs_cls_spv")]
    def run {
        mmq_body()
    }
}

//! Q6_K on the int8 tile: 128 rows a tile, sixteen subgroups
[vk_dispatch(name = "kq_batch_k6_mmq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K6Mmq : K6MmqT {
    [spirv_kernel(local_size_x = 512, name = "kq_batch_k6_mmq_cls_spv")]
    def run {
        mmq_body()
    }
}

//! ... and its short tile: 32 rows, four subgroups, every one live on a short piece
[vk_dispatch(name = "kq_batch_k6_mmqs_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K6MmqS : K6MmqT {
    override TOKS = 32u
    override LANES = 128u

    [spirv_kernel(local_size_x = 128, name = "kq_batch_k6_mmqs_cls_spv")]
    def run {
        mmq_body()
    }
}

//! Q5_1 on the int8 tile: 128 rows a tile, sixteen subgroups
[vk_dispatch(name = "q51_batch_mmq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q51Mmq : Q51MmqT {
    [spirv_kernel(local_size_x = 512, name = "q51_batch_mmq_cls_spv")]
    def run {
        mmq_body()
    }
}

//! ... and its short tile: 32 rows, four subgroups, every one live on a short piece
[vk_dispatch(name = "q51_batch_mmqs_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q51MmqS : Q51MmqT {
    override TOKS = 32u
    override LANES = 128u

    [spirv_kernel(local_size_x = 128, name = "q51_batch_mmqs_cls_spv")]
    def run {
        mmq_body()
    }
}

//! the per-32 Q5_0 on the int8 tile: 128 rows a tile, sixteen subgroups
[vk_dispatch(name = "q5032_batch_mmq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q5032Mmq : Q51MmqT {
    override Q50 = true
    override MIN = false

    [spirv_kernel(local_size_x = 512, name = "q5032_batch_mmq_cls_spv")]
    def run {
        mmq_body()
    }
}

//! ... and its short tile: 32 rows, four subgroups, every one live on a short piece
[vk_dispatch(name = "q5032_batch_mmqs_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q5032MmqS : Q51MmqT {
    override Q50 = true
    override MIN = false
    override TOKS = 32u
    override LANES = 128u

    [spirv_kernel(local_size_x = 128, name = "q5032_batch_mmqs_cls_spv")]
    def run {
        mmq_body()
    }
}

//! Q2_0 on the int8 tile: 128 rows a tile, sixteen subgroups
[vk_dispatch(name = "q20_batch_mmq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q20Mmq : Q20MmqT {
    [spirv_kernel(local_size_x = 512, name = "q20_batch_mmq_cls_spv")]
    def run {
        mmq_body()
    }
}

//! ... and its short tile: 32 rows, four subgroups, every one live on a short piece
[vk_dispatch(name = "q20_batch_mmqs_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q20MmqS : Q20MmqT {
    override TOKS = 32u
    override LANES = 128u

    [spirv_kernel(local_size_x = 128, name = "q20_batch_mmqs_cls_spv")]
    def run {
        mmq_body()
    }
}

//! Q1_0 on the int8 tile: 128 rows a tile, sixteen subgroups
[vk_dispatch(name = "q10_batch_mmq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q10Mmq : Q10MmqT {
    [spirv_kernel(local_size_x = 512, name = "q10_batch_mmq_cls_spv")]
    def run {
        mmq_body()
    }
}

//! ... and its short tile: 32 rows, four subgroups, every one live on a short piece
[vk_dispatch(name = "q10_batch_mmqs_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q10MmqS : Q10MmqT {
    override TOKS = 32u
    override LANES = 128u

    [spirv_kernel(local_size_x = 128, name = "q10_batch_mmqs_cls_spv")]
    def run {
        mmq_body()
    }
}

//! Q8_0 on the int8 tile: 128 rows a tile, sixteen subgroups
[vk_dispatch(name = "q8_batch_mmq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q8Mmq : Q8MmqT {
    [spirv_kernel(local_size_x = 512, name = "q8_batch_mmq_cls_spv")]
    def run {
        mmq_body()
    }
}

//! ... and its short tile: 32 rows, four subgroups, every one live on a short piece
[vk_dispatch(name = "q8_batch_mmqs_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q8MmqS : Q8MmqT {
    override TOKS = 32u
    override LANES = 128u

    [spirv_kernel(local_size_x = 128, name = "q8_batch_mmqs_cls_spv")]
    def run {
        mmq_body()
    }
}

let private MMQ_TILE_TAILS = "mmq_cls mmqs_cls"   //! the int8 tiles: the 128-row tile, the 32-row one
//! the formats with no int8 tile
let private MMQ_SKIP = "q40 iq4xs k3 iq3s iq3xxs iq4nl k2 tq2 tq1 iq2s iq2xs iq2xxs iq1s iq1m mx4 iq4nl32 iq3s4 q4032 nv4"

//! whether a plane of format `fmt` has int8 tiles: a format the tiles' ladder stamps
def mmq_cls_has(fmt : int) : bool {
    let tile = 0
    return kq_tile_stamped(fmt, MMQ_SKIP, tile, MMQ_TILE_TAILS)
}

//! whether a plane of format `fmt` and width `n` has int8 tiles: the format's hooks, and K whole steps of the tile -
//! superblocks of a superblock format, pairs of 32-blocks of any other
def mmq_cls_fits(fmt : int; n : int64) : bool => mmq_cls_has(fmt) && (n % (kq_sb(fmt) ? KQ_SB_ELEMS : 2l * KQ_B32_ELEMS)) == 0l

def mmq_cls_ensure(fmt : int; short : bool) : bool {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a (format, tile) stamp
    let tail = short ? 1 : 0
    var r = false
    kq_tile_stamp(fmt, MMQ_SKIP, "batch", tail, MMQ_TILE_TAILS) <| $() {
        r = tile_ensure()
    }
    return r
}

def mmq_cls_set(fmt : int; short : bool; bufs : uint64 const[7]; sizes : int64 const[7]; gbits : uint const[7]) : VkDescriptorSet {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a (format, tile) stamp
    let tail = short ? 1 : 0
    var r : VkDescriptorSet
    kq_tile_stamp(fmt, MMQ_SKIP, "batch", tail, MMQ_TILE_TAILS) <| $() {
        r = tile_set(bufs, sizes, gbits)
    }
    return r
}

def mmq_cls_enc(fmt : int; short : bool; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : BatchArgs; groups : int64) {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a (format, tile) stamp
    let tail = short ? 1 : 0
    kq_tile_stamp(fmt, MMQ_SKIP, "batch", tail, MMQ_TILE_TAILS) <| $() {
        tile_enc(raw, h, s, pc, groups)
    }
}

// the L tile with edge tiles
[vk_dispatch(name = "q8_batch_mm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class MmBatch : MmBatchT {
    override BT = 128u
    override EDGE = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        mm_batch_body()
    }
}

// the aligned L twin: staging guards + edge branch removed — its own pipeline for d and every cnt 128-multiples
[vk_dispatch(name = "q8_batch_mm_a_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class MmABatch : MmBatchT {
    override BT = 128u
    override EDGE = false

    [spirv_kernel(local_size_x = 128)]
    def run {
        mm_batch_body()
    }
}

// the M twin (64x64), routed in when cnt or d <= 64
[vk_dispatch(name = "q8_batch_mm_m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class MmMBatch : MmBatchT {
    override BT = 64u
    override EDGE = true

    [spirv_kernel(local_size_x = 128)]
    def run {
        mm_batch_body()
    }
}

// Q4_0 coopmat f16 variant (fmt=4 stacks): the q40 math baked into f16 dequant — w = (nib-8)*d_b,
// a = aq*xs (per-256 Q8_K) — then the same 4-subgroup MMA as CmF16Batch
[vk_dispatch(name = "kq_batch_q40_cmf16_cls", grid = "wgs", params = "wgs : int64")]
class KqQ40CmF16 : CmF16Base {
    @ssbo @binding = 0 wq : array<uint>        // nibble-packed weight superblocks (32 words each)
    @ssbo @binding = 1 wsu : array<uint>       // 5-word scale superblocks (d halves)

    def override stage(s, wblk0, row0, cnt, xt, wt, nblk, tid : uint) {
        // stage A: 32 rows x 64 uints (one superblock of Q8_K acts), 16/thread — one thread stays
        // in one row (16 divides 64), so xs (per-256) loads ONCE per thread
        let arow0 = tid * 16u / 64u            // this thread's row
        let ac0 = tid * 16u % 64u              // first chunk within the row
        let axrow = xt * 32u + arow0
        var xs = 0.0
        if (axrow < cnt) {
            xs = axs[(row0 + axrow) * nblk + s]
        }
        for (i in range(16)) {
            let c = ac0 + uint(i)
            let bu = c / 8u
            let ww = c % 8u
            var packed = 0u
            if (axrow < cnt) {
                packed = xqw[((row0 + axrow) * nblk + s) * 64u + c]
            }
            let qv = int4(unpack8(int(packed)))
            let o = arow0 * 256u + bu * 32u + ww * 4u
            cm_as[o] = float16(float(qv.x) * xs)
            cm_as[o + 1u] = float16(float(qv.y) * xs)
            cm_as[o + 2u] = float16(float(qv.z) * xs)
            cm_as[o + 3u] = float16(float(qv.w) * xs)
        }
        // stage B: 32 cols x 32 uints (one superblock of nibble-packed weights), 8/thread; each
        // uint yields 4 lo-nibble weights (k = bu*32 + w*4 + j) and 4 hi (k + 16), dequant (nib-8)*d_b
        for (i in range(8)) {
            let u2 = tid * 8u + uint(i)
            let col = u2 / 32u
            let c = u2 % 32u
            let bu = c / 4u
            let w = c % 4u
            let wcol = wt * 32u + col
            var r = 0u
            var db = 0.0
            if (wcol < pa.d) {
                let wsb = wblk0 + wcol * nblk + s
                r = wq[wsb * 32u + c]
                db = q40_d_of(wsu[wsb * 5u + bu / 2u], bu)
            }
            let k = bu * 32u + w * 4u
            for (j in range(4)) {
                let lo = int((r >> (uint(j) * 8u)) & 0x0Fu)
                let hi = int((r >> (uint(j) * 8u + 4u)) & 0x0Fu)
                cm_bs[(k + uint(j)) * 32u + col] = float16(float(lo - 8) * db)
                cm_bs[(k + 16u + uint(j)) * 32u + col] = float16(float(hi - 8) * db)
            }
        }
    }

    [spirv_kernel(local_size_x = 128, name = "kq_batch_q40_cmf16_cls_spv")]
    def run {
        let nsb = pa.n / 256u
        body(nsb, nsb)
    }
}

[vk_dispatch(name = "q8_batch_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q8Cm2LBatch : Q8Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q8_batch_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q8Cm2MBatch : Q8Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q8_batch_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q8Cm2SBatch : Q8Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q51_batch_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q51Cm2LBatch : Q51Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q51_batch_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q51Cm2MBatch : Q51Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "iq4nl32_batch_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4nl32Cm2LBatch : Iq4nl32Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "iq4nl32_batch_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4nl32Cm2MBatch : Iq4nl32Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q4032_batch_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q4032Cm2LBatch : Q4032Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q4032_batch_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q4032Cm2MBatch : Q4032Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q5032_batch_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q5032Cm2LBatch : Q5032Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q5032_batch_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q5032Cm2MBatch : Q5032Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q20_batch_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q20Cm2LBatch : Q20Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q10_batch_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q10Cm2LBatch : Q10Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q20_batch_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q20Cm2MBatch : Q20Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q10_batch_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q10Cm2MBatch : Q10Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the q51 rail's s column: the expert schedule's 32-row pieces and the narrow window's column
[vk_dispatch(name = "q51_batch_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q51Cm2SBatch : Q51Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the iq4nl32 rail's s column: the expert schedule's 32-row pieces (the routed down planes off the 256 lattice) and the narrow window's column
[vk_dispatch(name = "iq4nl32_batch_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4nl32Cm2SBatch : Iq4nl32Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the q4032 rail's s column: iq4nl32's shape (the window's dense planes and the expert schedule's 32-row pieces)
[vk_dispatch(name = "q4032_batch_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q4032Cm2SBatch : Q4032Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the q5032 rail's s column: q4032's shape (the window's dense planes and the expert schedule's 32-row pieces)
[vk_dispatch(name = "q5032_batch_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q5032Cm2SBatch : Q5032Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the q20 rail's s column: q4032's shape (the window's dense planes and the expert schedule's 32-row pieces)
[vk_dispatch(name = "q20_batch_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q20Cm2SBatch : Q20Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the q10 rail's s column: q4032's shape (the window's dense planes and the expert schedule's 32-row pieces)
[vk_dispatch(name = "q10_batch_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q10Cm2SBatch : Q10Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the mx4 rail's s column: the expert schedule's 32-row pieces (gpt-oss's routed stacks; a dense mx4 plane never exists)
[vk_dispatch(name = "mx4_batch_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Mx4Cm2SBatch : Mx4Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k4_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K4Cm2LBatch : K4Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k4_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K4Cm2MBatch : K4Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k4_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K4Cm2SBatch : K4Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k6_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K6Cm2LBatch : K6Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k6_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K6Cm2MBatch : K6Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k6_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K6Cm2SBatch : K6Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k5_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K5Cm2LBatch : K5Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k5_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K5Cm2MBatch : K5Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k5_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K5Cm2SBatch : K5Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_q40_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q40Cm2LBatch : Q40Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_q40_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q40Cm2MBatch : Q40Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_q40_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q40Cm2SBatch : Q40Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq4xs_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4xsCm2LBatch : Iq4xsCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq4xs_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4xsCm2MBatch : Iq4xsCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq4xs_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4xsCm2SBatch : Iq4xsCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3s4_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3s4Cm2LBatch : Iq3s4Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3s4_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3s4Cm2MBatch : Iq3s4Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3s4_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3s4Cm2SBatch : Iq3s4Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k3_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K3Cm2LBatch : K3Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k3_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K3Cm2MBatch : K3Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k3_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K3Cm2SBatch : K3Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3s_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3sCm2LBatch : Iq3sCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3s_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3sCm2MBatch : Iq3sCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3s_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3sCm2SBatch : Iq3sCm2T {
    override BN = 32u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3xxs_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3xxsCm2LBatch : Iq3xxsCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3xxs_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3xxsCm2MBatch : Iq3xxsCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3xxs_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3xxsCm2SBatch : Iq3xxsCm2T {
    override BN = 32u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq4nl_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4nlCm2LBatch : Iq4nlCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq4nl_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4nlCm2MBatch : Iq4nlCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq4nl_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4nlCm2SBatch : Iq4nlCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the nv4 cm2 l tile: `Nv4Cm2T`
[vk_dispatch(name = "kq_batch_nv4_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Nv4Cm2LBatch : Nv4Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the nv4 cm2 m tile: `Nv4Cm2T`
[vk_dispatch(name = "kq_batch_nv4_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Nv4Cm2MBatch : Nv4Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the nv4 cm2 s tile: `Nv4Cm2T`
[vk_dispatch(name = "kq_batch_nv4_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Nv4Cm2SBatch : Nv4Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k2_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K2Cm2LBatch : K2Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k2_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K2Cm2MBatch : K2Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k2_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K2Cm2SBatch : K2Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `K2Cm2T`'s TQ2_0 stamps (`TQ2`): k2's l, m and s columns over the two-byte d row
[vk_dispatch(name = "kq_batch_tq2_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Tq2Cm2LBatch : K2Cm2T {
    override TQ2 = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `K2Cm2T`'s TQ2_0 m column
[vk_dispatch(name = "kq_batch_tq2_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Tq2Cm2MBatch : K2Cm2T {
    override TQ2 = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `K2Cm2T`'s TQ2_0 s column
[vk_dispatch(name = "kq_batch_tq2_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Tq2Cm2SBatch : K2Cm2T {
    override TQ2 = true
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Tq1Cm2T`'s stamps: tq2's l, m and s columns over the 52-byte block
[vk_dispatch(name = "kq_batch_tq1_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Tq1Cm2LBatch : Tq1Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Tq1Cm2T`'s m column
[vk_dispatch(name = "kq_batch_tq1_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Tq1Cm2MBatch : Tq1Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Tq1Cm2T`'s s column
[vk_dispatch(name = "kq_batch_tq1_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Tq1Cm2SBatch : Tq1Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2s_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2sCm2LBatch : Iq2sCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2s_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2sCm2MBatch : Iq2sCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2s_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2sCm2SBatch : Iq2sCm2T {
    override BN = 32u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2xs_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xsCm2LBatch : Iq2xsCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2xs_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xsCm2MBatch : Iq2xsCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2xs_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xsCm2SBatch : Iq2xsCm2T {
    override BN = 32u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2xxs_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xxsCm2LBatch : Iq2xxsCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2xxs_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xxsCm2MBatch : Iq2xxsCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2xxs_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xxsCm2SBatch : Iq2xxsCm2T {
    override BN = 32u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "mx4_batch_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Mx4Cm2EBatch : Mx4Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3s_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3sCm2EBatch : Iq3sCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3xxs_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3xxsCm2EBatch : Iq3xxsCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2s_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2sCm2EBatch : Iq2sCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2xs_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xsCm2EBatch : Iq2xsCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2xxs_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xxsCm2EBatch : Iq2xxsCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

// the KHR arm of every kq format (KHR, BN 128); the cm2 typedefs belong to the template's uncalled
// body and are never materialized
[vk_dispatch(name = "kq_batch_k4_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K4KhrBatch : K4Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_k4_khr_cls`'s alternate off `K4Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_k4_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_k4_khr_cls", alt_bit = 1)]
class K4KhrBatchRot : K4Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q8_batch_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q8KhrBatch : Q8Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the streams mixer's up GEMM with the mixer's sum for its store (`UPMIX`), on the rotated walk
[vk_dispatch(name = "q8_batch_khr_upmix_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q8KhrBatchUpmix : Q8Cm2T {
    override KHR = true
    override KROT = 2u
    override UPMIX = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `q8_batch_khr_cls`'s alternate off `Q8Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "q8_batch_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "q8_batch_khr_cls", alt_bit = 1)]
class Q8KhrBatchRot : Q8Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}


//! a file's f32 rows under the template: a block is one 16-byte word of four f32 bit patterns; only the KHR stamp exists, so the
//! decode serves the template's uncalled cm2 body alone
[ |> template_struct_instance]
class template F32RowsKhrT : KqCm2BatchT {
    typedef BLK = uint4
    typedef ST = float16
    override BLKW = 4u
    override SCALES = false

    //! one region record ahead of the map: the window's every f32-row GEMM is one region at row 0
    [spirv_inline]
    def override map_word : uint => 4u

    [spirv_decode]
    def decode(blk : uint4; bc, cib : uint2) : float16 => float16(uint_bits_to_float(blk[int(cib.y & 3u)]))

    def override khr_stage16(blk, e0, sbase : uint) : void {
        static_if (KHR) {
            for [unroll_full] (c in range(4)) {
                let w4 = wq4[blk + uint(c)]   //! e0 is always 0 at BLKW 4: the row's 16 weights are four consecutive words
                khr_put4(sbase + uint(c) * 2u, float4(uint_bits_to_float(w4.x), uint_bits_to_float(w4.y), uint_bits_to_float(w4.z), uint_bits_to_float(w4.w)))
            }
        }
    }
}

[vk_dispatch(name = "f32_batch_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64"), arch(at = "../ARCHITECTURE_GPU_VULKAN_KHR.md#f32-rows-staged-tile")]
class F32KhrBatch : F32RowsKhrT {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `f32_batch_khr_cls`'s alternate off `KqCm2BatchT`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "f32_batch_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "f32_batch_khr_cls", alt_bit = 1), arch(at = "../ARCHITECTURE_GPU_VULKAN_KHR.md#f32-rows-staged-tile")]
class F32KhrBatchRot : F32RowsKhrT {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q51_batch_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q51KhrBatch : Q51Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `q51_batch_khr_cls`'s alternate off `Q51Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "q51_batch_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "q51_batch_khr_cls", alt_bit = 1)]
class Q51KhrBatchRot : Q51Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "iq4nl32_batch_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4nl32KhrBatch : Iq4nl32Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `iq4nl32_batch_khr_cls`'s alternate off `Iq4nl32Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "iq4nl32_batch_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "iq4nl32_batch_khr_cls", alt_bit = 1)]
class Iq4nl32KhrBatchRot : Iq4nl32Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q4032_batch_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q4032KhrBatch : Q4032Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `q4032_batch_khr_cls`'s alternate off `Q4032Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "q4032_batch_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "q4032_batch_khr_cls", alt_bit = 1)]
class Q4032KhrBatchRot : Q4032Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q5032_batch_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q5032KhrBatch : Q5032Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `q5032_batch_khr_cls`'s alternate off `Q5032Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "q5032_batch_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "q5032_batch_khr_cls", alt_bit = 1)]
class Q5032KhrBatchRot : Q5032Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q20_batch_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q20KhrBatch : Q20Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "q10_batch_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q10KhrBatch : Q10Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `q20_batch_khr_cls`'s alternate off `Q20Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "q20_batch_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "q20_batch_khr_cls", alt_bit = 1)]
class Q20KhrBatchRot : Q20Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `q10_batch_khr_cls`'s alternate off `Q10Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "q10_batch_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "q10_batch_khr_cls", alt_bit = 1)]
class Q10KhrBatchRot : Q10Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "mx4_batch_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Mx4KhrBatch : Mx4Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `mx4_batch_khr_cls`'s alternate off `Mx4Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "mx4_batch_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "mx4_batch_khr_cls", alt_bit = 1)]
class Mx4KhrBatchRot : Mx4Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k5_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K5KhrBatch : K5Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_k5_khr_cls`'s alternate off `K5Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_k5_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_k5_khr_cls", alt_bit = 1)]
class K5KhrBatchRot : K5Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k6_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K6KhrBatch : K6Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_k6_khr_cls`'s alternate off `K6Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_k6_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_k6_khr_cls", alt_bit = 1)]
class K6KhrBatchRot : K6Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_q40_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Q40KhrBatch : Q40Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_q40_khr_cls`'s alternate off `Q40Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_q40_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_q40_khr_cls", alt_bit = 1)]
class Q40KhrBatchRot : Q40Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq4xs_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4xsKhrBatch : Iq4xsCm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_iq4xs_khr_cls`'s alternate off `Iq4xsCm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_iq4xs_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_iq4xs_khr_cls", alt_bit = 1)]
class Iq4xsKhrBatchRot : Iq4xsCm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3s4_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3s4KhrBatch : Iq3s4Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_iq3s4_khr_cls`'s alternate off `Iq3s4Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_iq3s4_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_iq3s4_khr_cls", alt_bit = 1)]
class Iq3s4KhrBatchRot : Iq3s4Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k3_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K3KhrBatch : K3Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_k3_khr_cls`'s alternate off `K3Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_k3_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_k3_khr_cls", alt_bit = 1)]
class K3KhrBatchRot : K3Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3s_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3sKhrBatch : Iq3sCm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_iq3s_khr_cls`'s alternate off `Iq3sCm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_iq3s_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_iq3s_khr_cls", alt_bit = 1)]
class Iq3sKhrBatchRot : Iq3sCm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq3xxs_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq3xxsKhrBatch : Iq3xxsCm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_iq3xxs_khr_cls`'s alternate off `Iq3xxsCm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_iq3xxs_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_iq3xxs_khr_cls", alt_bit = 1)]
class Iq3xxsKhrBatchRot : Iq3xxsCm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq4nl_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq4nlKhrBatch : Iq4nlCm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_iq4nl_khr_cls`'s alternate off `Iq4nlCm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_iq4nl_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_iq4nl_khr_cls", alt_bit = 1)]
class Iq4nlKhrBatchRot : Iq4nlCm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! the nv4 KHR tile: `Nv4Cm2T` on the KHR arm
[vk_dispatch(name = "kq_batch_nv4_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Nv4KhrBatch : Nv4Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_nv4_khr_cls`'s alternate off `Nv4Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_nv4_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_nv4_khr_cls", alt_bit = 1)]
class Nv4KhrBatchRot : Nv4Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_k2_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class K2KhrBatch : K2Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_k2_khr_cls`'s alternate off `K2Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_k2_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_k2_khr_cls", alt_bit = 1)]
class K2KhrBatchRot : K2Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `K2Cm2T`'s TQ2_0 KHR stamp (`TQ2`)
[vk_dispatch(name = "kq_batch_tq2_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Tq2KhrBatch : K2Cm2T {
    override TQ2 = true
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_tq2_khr_cls`'s alternate off `K2Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_tq2_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_tq2_khr_cls", alt_bit = 1)]
class Tq2KhrBatchRot : K2Cm2T {
    override TQ2 = true
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Tq1Cm2T`'s KHR stamp
[vk_dispatch(name = "kq_batch_tq1_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Tq1KhrBatch : Tq1Cm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_tq1_khr_cls`'s alternate off `Tq1Cm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_tq1_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_tq1_khr_cls", alt_bit = 1)]
class Tq1KhrBatchRot : Tq1Cm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2s_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2sKhrBatch : Iq2sCm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_iq2s_khr_cls`'s alternate off `Iq2sCm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_iq2s_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_iq2s_khr_cls", alt_bit = 1)]
class Iq2sKhrBatchRot : Iq2sCm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2xs_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xsKhrBatch : Iq2xsCm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_iq2xs_khr_cls`'s alternate off `Iq2xsCm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_iq2xs_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_iq2xs_khr_cls", alt_bit = 1)]
class Iq2xsKhrBatchRot : Iq2xsCm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

[vk_dispatch(name = "kq_batch_iq2xxs_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq2xxsKhrBatch : Iq2xxsCm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_iq2xxs_khr_cls`'s alternate off `Iq2xxsCm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_iq2xxs_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_iq2xxs_khr_cls", alt_bit = 1)]
class Iq2xxsKhrBatchRot : Iq2xxsCm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Iq1sCm2T`'s l column
[vk_dispatch(name = "kq_batch_iq1s_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq1sCm2LBatch : Iq1sCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Iq1sCm2T`'s m column
[vk_dispatch(name = "kq_batch_iq1s_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq1sCm2MBatch : Iq1sCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Iq1sCm2T`'s s column, 32 deep
[vk_dispatch(name = "kq_batch_iq1s_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq1sCm2SBatch : Iq1sCm2T {
    override BN = 32u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Iq1sCm2T`'s e column: the expert schedule's m pieces, 32 deep
[vk_dispatch(name = "kq_batch_iq1s_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq1sCm2EBatch : Iq1sCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Iq1sCm2T`'s KHR stamp
[vk_dispatch(name = "kq_batch_iq1s_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq1sKhrBatch : Iq1sCm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_iq1s_khr_cls`'s alternate off `Iq1sCm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_iq1s_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_iq1s_khr_cls", alt_bit = 1)]
class Iq1sKhrBatchRot : Iq1sCm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Iq1mCm2T`'s l column
[vk_dispatch(name = "kq_batch_iq1m_cm2l_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq1mCm2LBatch : Iq1mCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Iq1mCm2T`'s m column
[vk_dispatch(name = "kq_batch_iq1m_cm2m_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq1mCm2MBatch : Iq1mCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Iq1mCm2T`'s s column, 32 deep
[vk_dispatch(name = "kq_batch_iq1m_cm2s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq1mCm2SBatch : Iq1mCm2T {
    override BN = 32u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Iq1mCm2T`'s e column: the expert schedule's m pieces, 32 deep
[vk_dispatch(name = "kq_batch_iq1m_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq1mCm2EBatch : Iq1mCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `Iq1mCm2T`'s KHR stamp
[vk_dispatch(name = "kq_batch_iq1m_khr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class Iq1mKhrBatch : Iq1mCm2T {
    override KHR = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

//! `kq_batch_iq1m_khr_cls`'s alternate off `Iq1mCm2T`: its K walk rotated two steps a weight tile
[vk_dispatch(name = "kq_batch_iq1m_khr_rot_cls", kernel = "run", grid = "wgs", params = "wgs : int64", alt_of = "kq_batch_iq1m_khr_cls", alt_bit = 1)]
class Iq1mKhrBatchRot : Iq1mCm2T {
    override KHR = true
    override KROT = 2u
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256)]
    def run {
        cm2_body()
    }
}

// ===== the split-k reduce (sums the cm2 partial planes into y) =====

[vk_dispatch(name = "splitk_reduce_cls", grid = "wgs", params = "wgs : int64")]
class SplitKReduce : SplitKReduceT {
    [spirv_kernel(local_size_x = 256, name = "splitk_reduce_cls_spv")]
    def run {
        splitk_reduce_body()
    }
}

//! sums k partial planes of nelem floats into y at ybase, four floats per lane
def splitk_reduce_enc(raw : VkCommandBuffer; var h : VkHaz; var rset : VkDescriptorSet; nelem, k : int64; ybase : int64 = 0l) {
    var pcr = SkRedArgs(nelem = uint(nelem), k = uint(k), ybase = uint(ybase))
    enc_splitk_reduce_cls(raw, h, rset, pcr, splitk_reduce_wgs(nelem))
}

//! the small f16 x f16 GEMM on the cm2 128 x 128 tile (`F16GemmCm2T`, the template both discrete homes stamp)
[vk_dispatch(name = "f16_gemm_cm2_cls", grid = "wgs", params = "wgs : int64")]
class F16GemmCm2 : F16GemmCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f32_128x128

    [spirv_kernel(local_size_x = 256, name = "f16_gemm_cm2_cls_spv")]
    def run {
        f16_gemm_body()
    }
}

//! the f16 GEMM's s column (`F16GemmCm2T` at 32 positions), whole in k: the tower sites where `vt_f16_tc` picks s
[vk_dispatch(name = "f16_gemm_cm2_s_cls", grid = "wgs", params = "wgs : int64")]
class F16GemmCm2S : F16GemmCm2T {
    override KSPLIT = false
    override BN = 32u
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f32_128x32

    [spirv_kernel(local_size_x = 256, name = "f16_gemm_cm2_s_cls_spv")]
    def run {
        f16_gemm_body()
    }
}

[vk_dispatch(name = "f16_gemm_khr_cls", grid = "wgs", params = "wgs : int64")]
class F16GemmKhr {
    @ssbo @binding = 0 w : array<float16>   //! the weight rows; no `weight` role, as `F16GemmCm2`'s
    @ssbo @binding = 1 xf16 : array<float16>
    @ssbo @binding = 2 y : array<float>
    @push_constant pa : F16GemmArgs
    @workgroup ys : float[4096]   //! the four subgroups' four 16 x 16 fragments, staged for the masked store: a fragment straddling `rows` or `d` lands only its live elements

    [spirv_kernel(local_size_x = 128, name = "f16_gemm_khr_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#vk-prefill-moe-block")]
    def run {
        let wtiles = (pa.d + 63u) / 64u
        let tile_row0 = (gl_WorkGroupID.x / wtiles) * 64u
        let tile_col0 = (gl_WorkGroupID.x % wtiles) * 64u
        let sg = gl_LocalInvocationID.x / 32u
        let sg_row0 = tile_row0 + (sg / 2u) * 32u
        let sg_col0 = tile_col0 + (sg % 2u) * 32u
        //! a fragment past `rows` or `d` is not loaded; a fragment straddling them lands only its live elements through the staged store below
        let a1_on = sg_row0 + 16u < pa.rows
        let b1_on = sg_col0 + 16u < pa.d
        var acc : coopmatAcc_f32_16x16[4]
        var k = 0u
        while (k < pa.n) {
            var a0, a1 : coopmatA_f16_16x16
            var b0, b1 : coopmatB_f16_16x16
            if (sg_row0 < pa.rows) {
                coopmatLoad(a0, xf16, sg_row0 * pa.n + k, int(pa.n), 0)
            }
            if (a1_on) {
                coopmatLoad(a1, xf16, (sg_row0 + 16u) * pa.n + k, int(pa.n), 0)
            }
            if (sg_col0 < pa.d) {
                coopmatLoad(b0, w, pa.woff + sg_col0 * pa.n + k, int(pa.n), 1)
            }
            if (b1_on) {
                coopmatLoad(b1, w, pa.woff + (sg_col0 + 16u) * pa.n + k, int(pa.n), 1)
            }
            acc[0] = coopmatMulAdd(a0, b0, acc[0])
            acc[1] = coopmatMulAdd(a0, b1, acc[1])
            acc[2] = coopmatMulAdd(a1, b0, acc[2])
            acc[3] = coopmatMulAdd(a1, b1, acc[3])
            k += 16u
        }
        for [unroll] (f in range(4)) {
            coopmatStore(acc[f], ys, int(sg * 1024u + uint(f) * 256u), 16, 0)
        }
        barrier()
        let lane = gl_LocalInvocationID.x % 32u
        for [unroll] (f in range(4)) {
            let r = sg_row0 + uint(f / 2) * 16u
            let c = sg_col0 + uint(f % 2) * 16u
            let sbase = sg * 1024u + uint(f) * 256u
            var e = lane
            while (e < 256u) {
                let rr = r + e / 16u
                let cc = c + e % 16u
                if (rr < pa.rows && cc < pa.d) {
                    y[pa.ybase + rr * pa.ystride + cc] = ys[sbase + e]
                }
                e += 32u
            }
        }
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#vk-prefill-moe-block")]
def f16_gemm_wgs(khr : bool; rows, d : int64) : int64 => khr ? ((rows + 63l) / 64l) * ((d + 63l) / 64l) : f16_gemm_cm2_wgs(rows, d)

[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#khr-mm-kq-tile")]
def khr_row_stride(n : int64) : int64 => n + (g_gpu.coopmat_mode == COOPMAT_MM && ensure_tower_clamp_cvt_s_cls() ? KHR_ROW_PAD : 0l)

//! an f16 GEMM off a cm2-mode device takes the KHR tile (`f16_gemm_set`'s `khr`)
def f16_gemm_khr : bool => g_gpu.coopmat_mode != COOPMAT_CM2

//! the f16 GEMM tile serves on a cm2-mode device or where the KHR tile does; elsewhere an f16 GEMM route declines to the f32 tile
def f16_gemm_on : bool => g_gpu.coopmat_mode == COOPMAT_CM2 || khr_kq_tile_on()

def f16_gemm_ensure(khr : bool) : bool => khr ? ensure_f16_gemm_khr_cls() : ensure_f16_gemm_cm2_cls()

def f16_gemm_set(khr : bool; bufs : uint64 const[3]; sizes : int64 const[3]; gbits : uint const[3]) : VkDescriptorSet
    => khr ? set_f16_gemm_khr_cls(bufs, sizes, gbits) : set_f16_gemm_cm2_cls(bufs, sizes, gbits)

[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#vk-prefill-moe-block")]
def f16_gemm_enc(khr : bool; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : F16GemmArgs; rows, d : int64) {
    let wgs = f16_gemm_wgs(khr, rows, d)
    if (khr) {
        enc_f16_gemm_khr_cls(raw, h, s, pc, wgs)
    } else {
        enc_f16_gemm_cm2_cls(raw, h, s, pc, wgs)
    }
}

//! the f32 tile on the template both discrete homes stamp (`F32GemmT`)
[vk_dispatch(name = "f32_gemm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class F32Gemm : F32GemmT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile with the bias row added at the store (`F32GemmT`)
[vk_dispatch(name = "f32_gemm_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class F32GemmB : F32GemmT {
    override BIAS = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's bf16 rows as stored (`F32GemmT`'s `BF16W` arm): the gemma-4 vision towers' stem, tail and exact-lane blocks
[vk_dispatch(name = "f32_gemm_bf16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class F32GemmBf16 : F32GemmT {
    override BF16W = true
    override WWORDS = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's bf16 rows with the bias row added at the store (`F32GemmT`)
[vk_dispatch(name = "f32_gemm_bf16_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class F32GemmBf16B : F32GemmT {
    override BIAS = true
    override BF16W = true
    override WWORDS = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's Q8_0 blocks as stored (`F32GemmT`'s stored member), the bias row added where the args name one
[vk_dispatch(name = "q8_f32_gemm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class F32GemmQ8 : F32GemmT {
    override BIAS = true
    override WSTORED = true
    override WQ8 = true
    override WWORDS = true
    override WSC = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's Q4_K superblocks as stored (`F32GemmT`'s stored member), the bias row added where the args name one
[vk_dispatch(name = "kq_f32_gemm_k4_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class F32GemmK4 : F32GemmT {
    override BIAS = true
    override WSTORED = true
    override WK4 = true
    override WWORDS = true
    override WQ4 = true
    override WSC = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's Q5_K superblocks as stored (`F32GemmT`'s stored member), the bias row added where the args name one
[vk_dispatch(name = "kq_f32_gemm_k5_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class F32GemmK5 : F32GemmT {
    override BIAS = true
    override WSTORED = true
    override WK5 = true
    override WWORDS = true
    override WQ4 = true
    override WSC = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's Q6_K superblocks as stored (`F32GemmT`'s stored member), the bias row added where the args name one
[vk_dispatch(name = "kq_f32_gemm_k6_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class F32GemmK6 : F32GemmT {
    override BIAS = true
    override WSTORED = true
    override WK6 = true
    override WWORDS = true
    override WQ4 = true
    override WSC = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's half floats as stored (`F32GemmT`'s stored member), the bias row added where the args name one
[vk_dispatch(name = "f16_f32_gemm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class F32GemmF16 : F32GemmT {
    override BIAS = true
    override WSTORED = true
    override WF16 = true
    override WWORDS = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        f32_gemm_body()
    }
}

//! the PL-BERT embedding sum, the text encoder's word rows and the nearest-x2 upsample on the row gather both homes stamp (`GkRowGather`)
[vk_dispatch(name = "tts_row_gather_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsRowGather : GkRowGather {
    [spirv_kernel(local_size_x = 256, name = "tts_row_gather_cls_spv")]
    def run {
        row_gather_body()
    }
}

//! the front end's tanh-form gelu in place, on the template both discrete homes stamp (`TtsGeluTanhT`)
[vk_dispatch(name = "tts_gelu_tanh_cls", kernel = "run", grid = "nelem/1024", params = "nelem : int64")]
class TtsGeluTanh : TtsGeluTanhT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        elem_body()
    }
}

//! the leaky ReLU in place, on the template both discrete homes stamp (`TtsLeakyT`)
[vk_dispatch(name = "tts_leaky_cls", kernel = "run", grid = "nelem/1024", params = "nelem : int64")]
class TtsLeaky : TtsLeakyT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        elem_body()
    }
}

//! the front end's bidirectional attention, on the template both discrete homes stamp (`TtsAttnT`)
[vk_dispatch(name = "tts_attn_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TtsAttn : TtsAttnT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        attn_body()
    }
}

// ===== rope + KV store + qk-norm =====

//! the per-head q/k RMSNorm on the template both homes stamp (`GkQkRms`), one workgroup a head row over the rows: workgroup
//! wid is group wid % per of row wid / per
[vk_dispatch(name = "qk_rms_cls", grid = "wgs", params = "wgs : int64")]
class QkRms : GkQkRms {
    [spirv_kernel(local_size_x = 256, name = "qk_rms_cls_spv")]
    def run {
        let vgroups = (pa.vnorm != 0u && pa.vfk == 0u) ? pa.nkvh : 0u
        let per = max(pa.nh + pa.nkvh + vgroups, 1u)
        qk_rms_group(gl_WorkGroupID.x / per, gl_WorkGroupID.x % per)
    }
}

//! `tower_clamp_cvt_cls` with its half rows `pa.hxs` apart (`STRIDED`): the feed of a KHR tile whose K is a page multiple
[vk_dispatch(name = "tower_clamp_cvt_s_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerClampCvtS : GkClampRows {
    override OUT16 = true
    override STRIDED = true

    [spirv_kernel(local_size_x = 256, name = "tower_clamp_cvt_s_cls_spv")]
    def run {
        clamp_rows_body()
    }
}

//! rows clamped in place (a gemma4v ClippableLinear's output bounds), on the template both homes stamp
[vk_dispatch(name = "tower_clamp_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerClamp : GkClampRows {
    [spirv_kernel(local_size_x = 256, name = "tower_clamp_cls_spv")]
    def run {
        clamp_rows_body()
    }
}

//! the f16 feed of a clamped GEMM input: the input bounds applied on the way into the tile so the normed rows stay whole for
//! the next GEMM's own bounds (at the half range's bounds, `f16_rows_args`: the plain f32 -> f16 rows)
[vk_dispatch(name = "tower_clamp_cvt_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerClampCvt : GkClampRows {
    override OUT16 = true

    [spirv_kernel(local_size_x = 256, name = "tower_clamp_cvt_cls_spv")]
    def run {
        clamp_rows_body()
    }
}

//! the f32 copy of a clamped GEMM input (the exact lane's f32 tile): the input bounds applied into `dst` so the normed rows stay
//! whole for the next GEMM's own bounds
[vk_dispatch(name = "tower_clamp_copy_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerClampCopy : GkClampRows {
    override COPY = true

    [spirv_kernel(local_size_x = 256, name = "tower_clamp_copy_cls_spv")]
    def run {
        clamp_rows_body()
    }
}

//! the Q8_0 feed of a clamped GEMM input: the requant over the clamped elements (the mm and KHR modes' tile feed)
[vk_dispatch(name = "tower_clamp_rq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerClampRq : RqPlainT {
    override CLAMP = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        rq_body()
    }
}

//! the conv2d im2col over a window's chunks as the f16 GEMM's feed, on the template both homes stamp
[vk_dispatch(name = "tower_im2col_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerIm2col : GkIm2col2d {
    typedef OT = float16

    [spirv_kernel(local_size_x = 256, name = "tower_im2col_cls_spv")]
    def run {
        im2col2d_body()
    }
}

//! the Zapformer front's first conv (stride 1, two zero rows above the time axis, one column each side of the mel axis) as the f16
//! GEMM's feed, on the template both homes stamp (`GkIm2col2d`)
[vk_dispatch(name = "tower_im2col_zk1_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerIm2colZk1 : GkIm2col2d {
    typedef OT = float16
    override STRIDE = 1u
    override PAD_T = 2u
    override PAD_B = 0u
    override PAD_L = 1u
    override PAD_R = 1u

    [spirv_kernel(local_size_x = 256, name = "tower_im2col_zk1_cls_spv")]
    def run {
        im2col2d_body()
    }
}

//! the Zapformer front's stride-2 convs (one zero row each side of the time axis, the mel axis unpadded) as the f16 GEMM's
//! feed, on the template both homes stamp (`GkIm2col2d`)
[vk_dispatch(name = "tower_im2col_zk2_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerIm2colZk2 : GkIm2col2d {
    typedef OT = float16
    override STRIDE = 2u
    override PAD_T = 1u
    override PAD_B = 1u
    override PAD_L = 0u
    override PAD_R = 0u

    [spirv_kernel(local_size_x = 256, name = "tower_im2col_zk2_cls_spv")]
    def run {
        im2col2d_body()
    }
}

//! the qwen3a feature rows as the f16 tile's feed, on the template both homes stamp
[vk_dispatch(name = "tower_q3a_shuffle_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerQ3aShuffle : GkQ3aShuffle {
    typedef OT = float16

    [spirv_kernel(local_size_x = 256, name = "tower_q3a_shuffle_cls_spv")]
    def run {
        q3a_shuffle_body()
    }
}
//! the windowed frames' spectrum on the template both discrete homes stamp (`TowerSpecDftT`)
[vk_dispatch(name = "tower_spec_dft_cls", grid = "wgs", params = "wgs : int64")]
class TowerSpecDft : TowerSpecDftT {
    [spirv_kernel(local_size_x = 256, name = "tower_spec_dft_cls_spv")]
    def run {
        spec_dft_body()
    }
}

//! the log filterbank of gemma4a, canary, gigaam and the whisper preprocessors, on the template both homes stamp (GkMelLog)
[vk_dispatch(name = "tower_mel_log_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerMelLog : GkMelLog {
    [spirv_kernel(local_size_x = 256, name = "tower_mel_log_cls_spv")]
    def run {
        mel_log_body()
    }
}

//! canary's per-feature mel normalization, on the template both homes stamp
[vk_dispatch(name = "tower_mel_norm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerMelNorm : GkMelNorm {
    [spirv_kernel(local_size_x = 64, name = "tower_mel_norm_cls_spv")]
    def run {
        mel_norm_body()
    }
}

//! gigaam's windowed frames off the raw samples, on the template both homes stamp (GkFrameWindow)
[vk_dispatch(name = "tower_ga_frames_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerGaFrames : GkFrameWindow {
    [spirv_kernel(local_size_x = 256, name = "tower_ga_frames_cls_spv")]
    def run {
        frame_window_body()
    }
}

//! canary's subsample depthwise conv2d k3 s2 p1 with its bias, on the template both homes stamp
[vk_dispatch(name = "tower_dw_conv_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerDwConv : GkDwConv2d {
    [spirv_kernel(local_size_x = 256, name = "tower_dw_conv_cls_spv")]
    def run {
        dw_conv2d_body()
    }
}

//! parakeet's subsample depthwise conv2d: the same stamp over tap-major taps
[vk_dispatch(name = "tower_pk_dw2d_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPkDwConv2d : GkDwConv2d {
    override TAP_MAJOR = true

    [spirv_kernel(local_size_x = 256, name = "tower_pk_dw2d_cls_spv")]
    def run {
        dw_conv2d_body()
    }
}

//! the Zapformer ConvNeXt's causal depthwise 3x3 (stride 1, two zero rows above the time axis, one column each side) over
//! channel-major taps, on the template both homes stamp (`GkDwConv2d`)
[vk_dispatch(name = "tower_dw_conv_zk1_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerDwConvZk1 : GkDwConv2d {
    override STRIDE = 1u
    override PAD_T = 2u
    override PAD_B = 0u
    override PAD_L = 1u
    override PAD_R = 1u

    [spirv_kernel(local_size_x = 256, name = "tower_dw_conv_zk1_cls_spv")]
    def run {
        dw_conv2d_body()
    }
}

//! the Transformer-XL rel-position table, on the template both homes stamp
[vk_dispatch(name = "tower_rel_sincos_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerRelSinCos : GkRelSinCos {
    [spirv_kernel(local_size_x = 256, name = "tower_rel_sincos_cls_spv")]
    def run {
        rel_sincos_body()
    }
}

//! the subsample stack's feature rows, on the template both homes stamp
[vk_dispatch(name = "tower_feat_shuffle_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerFeatShuffle : GkFeatShuffle {
    [spirv_kernel(local_size_x = 256, name = "tower_feat_shuffle_cls_spv")]
    def run {
        feat_shuffle_body()
    }
}

//! the whisper decoder's K/V stores into the resident f16 plane, on the template both homes stamp
[vk_dispatch(name = "tower_wdec_kv16_cls", grid = "wgs", params = "wgs : int64"), arch(at = "../ARCHITECTURE_GPU_TOWER_VULKAN.md#vk-asr-decoder")]
class TowerWdecKv16 : GkWdecKv {
    [spirv_kernel(local_size_x = 256, name = "tower_wdec_kv16_cls_spv")]
    def run {
        wdec_kv_body()
    }
}

//! the whisper decoder's chunked attention partials, on the template both homes stamp
[vk_dispatch(name = "tower_wdec_attn_part_cls", kernel = "run", grid = "wgs", params = "wgs : int64"), arch(at = "../ARCHITECTURE_GPU_TOWER_VULKAN.md#vk-asr-decoder")]
class TowerWdecAttnPart : GkWdecAttnPart {
    override HS = 64u

    [spirv_kernel(local_size_x = 128, name = "tower_wdec_attn_part_cls_spv")]
    def run {
        wdec_attn_part_body()
    }
}

[vk_dispatch(name = "tower_wdec_attn_comb_rq_cls", kernel = "run", grid = "wgs", params = "wgs : int64"), arch(at = "../ARCHITECTURE_GPU_TOWER_VULKAN.md#vk-asr-decoder")]
class TowerWdecAttnCombRq : GkWdecAttnComb {
    override HS = 64u
    override OUT_Q8 = true

    [spirv_kernel(local_size_x = 64, name = "tower_wdec_attn_comb_rq_cls_spv")]
    def run {
        wdec_attn_comb_body()
    }
}

//! the subsample convs' LayerNorm then ReLU, on the template both homes stamp - in place here, the rows bound to x and y both
[vk_dispatch(name = "tower_ln_relu_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerLnRelu : GkLnReluRows {
    [spirv_kernel(local_size_x = 256, name = "tower_ln_relu_cls_spv")]
    def run {
        ln_relu_rows_body()
    }
}

//! the 2D neox rope over q or k rows in place, on the template both homes stamp
[vk_dispatch(name = "tower_rope2d_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerRope2d : GkRope2d {
    [spirv_kernel(local_size_x = 256, name = "tower_rope2d_cls_spv")]
    def run {
        rope2d_body()
    }
}

//! gemma4a's causal sliding-window attention with the projected RPE table, on the template both homes stamp, at the two head widths
[vk_dispatch(name = "tower_g4a_attn_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerG4aAttn : GkG4aAttn {
    override HS = 128u

    [spirv_kernel(local_size_x = 64)]
    def run {
        g4a_attn_body()
    }
}

//! gemma4a's windowed attention at a head of 64, on the template both homes stamp (GkG4aAttn)
[vk_dispatch(name = "tower_g4a_attn64_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerG4aAttn64 : GkG4aAttn {
    override HS = 64u

    [spirv_kernel(local_size_x = 64)]
    def run {
        g4a_attn_body()
    }
}

//! the conv module's GLU off the pointwise rows, on the gated-rows template both homes stamp
[vk_dispatch(name = "tower_glu_sig_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerGluSig : GkGatedRows {
    [spirv_kernel(local_size_x = 256, name = "tower_glu_sig_cls_spv")]
    def run {
        gated_rows_body()
    }
}

//! the ultravox projector's gate, silu(second half) . first half, on the same template at FORM 1
[vk_dispatch(name = "tower_swiglu_swapped_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerSwigluSwapped : GkGatedRows {
    override FORM = 1

    [spirv_kernel(local_size_x = 256, name = "tower_swiglu_swapped_cls_spv")]
    def run {
        gated_rows_body()
    }
}

//! the Zapformer's value and output gates, value rows times the sigmoid of gate rows over two strided planes, on the template
//! both homes stamp (`GkGatedSpan`)
[vk_dispatch(name = "tower_gate_span_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerGateSpan : GkGatedSpan {
    [spirv_kernel(local_size_x = 256, name = "tower_gate_span_cls_spv")]
    def run {
        gated_span_body()
    }
}

//! the Zapformer conv module's gate: the column-mean row added to each value row ahead of the sigmoid gate, on the template
//! both homes stamp (`GkGatedSpan`)
[vk_dispatch(name = "tower_gate_span_row_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerGateSpanRow : GkGatedSpan {
    override ROW = true

    [spirv_kernel(local_size_x = 256, name = "tower_gate_span_row_cls_spv")]
    def run {
        gated_span_body()
    }
}

//! the chat projector tails' pair pool ahead of the post-norm (qwen2a, voxtral), on the template both homes stamp
[vk_dispatch(name = "tower_pool_rows_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPoolRows : GkPoolRows {
    [spirv_kernel(local_size_x = 256, name = "tower_pool_rows_cls_spv")]
    def run {
        pool_rows_body()
    }
}

//! gemma4a's causal depthwise conv, k = 5: the chunk's first rows read nothing before the start
[vk_dispatch(name = "tower_dw_conv5_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerDwConv5 : GkDwConvRows {
    override FORM = 1
    override K = 5u

    [spirv_kernel(local_size_x = 256)]
    def run {
        dw_conv_rows_body()
    }
}

//! canary's rel-plane attention on the template both discrete homes stamp (`TowerCnAttnRT`)
[vk_dispatch(name = "tower_cn_attn_r_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerCnAttnR : TowerCnAttnRT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        cn_attn_r_body()
    }
}

//! ... at head width 64 (`TowerCnAttnRT`)
[vk_dispatch(name = "tower_cn_attn_r64_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerCnAttnR64 : TowerCnAttnRT {
    override HS = 64u

    [spirv_kernel(local_size_x = 64)]
    def run {
        cn_attn_r_body()
    }
}

//! canary's conv module tail: the centered depthwise conv over time (k taps, odd - canary 9), the folded BatchNorm and
//! silu in one pass, the CPU loop's form
[vk_dispatch(name = "tower_cn_dw_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerCnDw : GkDwConvRows {
    override FORM = 2

    [spirv_kernel(local_size_x = 256)]
    def run {
        dw_conv_rows_body()
    }
}

//! parakeet's conv module tail: the same centered conv with the folded BatchNorm over tap-major taps
[vk_dispatch(name = "tower_pk_dw_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPkDw : GkDwConvRows {
    override FORM = 2
    override TAP_MAJOR = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        dw_conv_rows_body()
    }
}

//! GigaAM's depthwise conv on `GkDwConvRows`: centered over tap-major taps, the bias first and no epilogue (its LayerNorm and
//! SiLU follow as row passes)
[vk_dispatch(name = "tower_ga_dw_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerGaDw : GkDwConvRows {
    override FORM = 3
    override TAP_MAJOR = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        dw_conv_rows_body()
    }
}

//! the same conv over the carrier's f16 taps (`GkDwConvRows`, TAP_F16): the halfword plane at binding 3, the bias row in `wn`
[vk_dispatch(name = "tower_ga_dwh_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerGaDwH : GkDwConvRows {
    override FORM = 3
    override TAP_MAJOR = true
    override TAP_F16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        dw_conv_rows_body()
    }
}

// ===== the silero VAD's two stamps (the tower driver's VAD seat) =====

//! the VAD's encoder on `GkVadEnc`: a workgroup of 128 a chunk, every chunk of the call
[vk_dispatch(name = "tower_vad_enc_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerVadEnc : GkVadEnc {
    [spirv_kernel(local_size_x = 128)]
    def run {
        vad_enc_body()
    }
}

//! the VAD's recurrence and decoder on `GkVadLstm`: one workgroup of 1024 walks every chunk
[vk_dispatch(name = "tower_vad_lstm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerVadLstm : GkVadLstm {
    [spirv_kernel(local_size_x = 1024)]
    def run {
        vad_lstm_body()
    }
}

// ===== the transducer greedy decode's four stamps (the ASR-decoder driver's transducer seat) =====

//! an LSTM layer of the transducer's predictor step on `GkRnntPred`: eight gate elements a workgroup of 256
[vk_dispatch(name = "rnnt_gates_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class RnntGates : GkRnntPred {
    [spirv_kernel(local_size_x = 256)]
    def run {
        pred_body()
    }
}

//! joint.pred's projection behind the predictor's last layer (`GkRnntPred`, GATES off): eight rows a workgroup of 256
[vk_dispatch(name = "rnnt_proj_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class RnntProj : GkRnntPred {
    override GATES = false

    [spirv_kernel(local_size_x = 256)]
    def run {
        pred_body()
    }
}

//! the transducer's joint over a window of frames (`GkRnntJoint`): a 64-logit slice a workgroup, four a 256-logit block
[vk_dispatch(name = "rnnt_joint_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class RnntJoint : GkRnntJoint {
    [spirv_kernel(local_size_x = 256)]
    def run {
        joint_body()
    }
}

//! the transducer's greedy pick over the window (`GkRnntPick`): one workgroup of 256
[vk_dispatch(name = "rnnt_pick_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class RnntPick : GkRnntPick {
    [spirv_kernel(local_size_x = 256)]
    def run {
        pick_body()
    }
}

//! the CTC head's pick over the head GEMM's rows (`GkCtcPick`): a workgroup of 256 a frame
[vk_dispatch(name = "ctc_pick_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CtcPick : GkCtcPick {
    [spirv_kernel(local_size_x = 256)]
    def run {
        ctc_pick_body()
    }
}

//! the Bergamot translation step's embed rows off the q8 image's classifier rows (`GkNmtEmbedQ8`)
[vk_dispatch(name = "nmt_embed_q8_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class NmtEmbedQ8 : GkNmtEmbedQ8 {
    [spirv_kernel(local_size_x = 256)]
    def run {
        nmt_embed_q8_body()
    }
}

//! ... its SSRU cell (`GkNmtSsru`)
[vk_dispatch(name = "nmt_ssru_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class NmtSsru : GkNmtSsru {
    [spirv_kernel(local_size_x = 256)]
    def run {
        nmt_ssru_body()
    }
}

//! ... its greedy pick, a workgroup of 256 (`GkNmtPick`)
[vk_dispatch(name = "nmt_pick_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class NmtPick : GkNmtPick {
    [spirv_kernel(local_size_x = 256)]
    def run {
        nmt_pick_body()
    }
}

//! ... its attention partials at the head width `pa.hs` names (the family's 32, 48 and 64), on the whisper decoder's template
[vk_dispatch(name = "nmt_attn_part_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class NmtAttnPart : GkWdecAttnPart {
    [spirv_kernel(local_size_x = 128)]
    def run {
        wdec_attn_part_body()
    }
}

//! ... and their combine, the f32 store
[vk_dispatch(name = "nmt_attn_comb_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class NmtAttnComb : GkWdecAttnComb {
    [spirv_kernel(local_size_x = 64)]
    def run {
        wdec_attn_comb_body()
    }
}

//! the vision stems' and tails' row kernels on the templates both homes stamp
[vk_dispatch(name = "tower_patch_im2col_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPatchIm2col : GkPatchIm2col {
    [spirv_kernel(local_size_x = 256, name = "tower_patch_im2col_cls_spv")]
    def run {
        patch_im2col_body()
    }
}

[vk_dispatch(name = "tower_pos_add_2d_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPosAdd2d : GkPosAdd2D {
    [spirv_kernel(local_size_x = 256, name = "tower_pos_add_2d_cls_spv")]
    def run {
        pos_add_2d_body()
    }
}

[vk_dispatch(name = "tower_stem_asm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerStemAsm : GkStemAsm {
    [spirv_kernel(local_size_x = 256, name = "tower_stem_asm_cls_spv")]
    def run {
        stem_asm_body()
    }
}

[vk_dispatch(name = "tower_pool_2d_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPool2d : GkPool2d {
    [spirv_kernel(local_size_x = 256, name = "tower_pool_2d_cls_spv")]
    def run {
        pool_2d_body()
    }
}

[vk_dispatch(name = "tower_affine_rows_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerAffineRows : GkAffineRows {
    [spirv_kernel(local_size_x = 256, name = "tower_affine_rows_cls_spv")]
    def run {
        affine_rows_body()
    }
}

//! GEGLU-quick with the gemma4v bounds on the template both homes stamp
[vk_dispatch(name = "tower_geglu_cls", grid = "wgs", params = "wgs : int64")]
class TowerGeglu : GkGeglu {
    [spirv_kernel(local_size_x = 256, name = "tower_geglu_cls_spv")]
    def run {
        geglu_body()
    }
}

//! the Vulkan shell of the residual seam and layernorm family both homes stamp
[ |> template_struct_instance]
class template TowerPostAddLnT : GkPostAddLn {
    [spirv_kernel(local_size_x = 256)]
    def run {
        post_add_ln_body()
    }
}

[vk_dispatch(name = "tower_post_add_ln_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPostAddLn : TowerPostAddLnT {}

//! the towers' rms rows alone: xb = rms(x) . w over the weight row at lnoff, a workgroup a row (the ADD-off RMS stamp)
[vk_dispatch(name = "tower_rms_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerRms : TowerPostAddLnT {
    override ADD = false
    override RMS = true
}

//! the qwen25v hidden: the gate and up rows with their biases through the silu gate, as halves for the f16 tile
[vk_dispatch(name = "tower_bias_gate16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerBiasGate16 : GkBiasGate {
    override OUT16 = true

    [spirv_kernel(local_size_x = 256, name = "tower_bias_gate16_cls_spv")]
    def run {
        bias_gate_body()
    }
}

//! the seam of a block whose GEMMs carry no bias row (parakeet): the branch added bare, the next layernorm behind it
[vk_dispatch(name = "tower_post_add_ln_nb_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPostAddLnNb : TowerPostAddLnT {
    override BIAS = false
}

[vk_dispatch(name = "tower_post_add_ln16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPostAddLn16 : TowerPostAddLnT {
    override OUT16 = true
    override OUT32 = false
}

[vk_dispatch(name = "tower_post_add_ln_rq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPostAddLnRq : TowerPostAddLnT {
    override OUT_Q8 = true
    override OUT32 = false
}

[vk_dispatch(name = "tower_post_add_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPostAdd : TowerPostAddLnT {
    override RMS = true
    override POST_NORM = true
    override BIAS = false
}

[vk_dispatch(name = "tower_post_add_plain_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPostAddPlain : TowerPostAddLnT {
    override RMS = true
    override BIAS = false
}

[vk_dispatch(name = "tower_post_add_rms_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerPostAddRms : TowerPostAddLnT {
    override RMS = true
}

//! layernorm rows (`ln_on` set) against the weight and bias rows at `lnoff` / `lnboff`: xb[r] = (x[r] - mean) . inv . w + b, the CPU
//! `layernorm`'s form with its mean and variance as workgroup sums - one workgroup a row; the Rq stamp quantizes the normed row
//! into Q8_0 blocks (`outq`, `outs`) in place of storing it, so the value never lands in f32
[vk_dispatch(name = "tower_ln_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerLn : TowerPostAddLnT {
    override ADD = false
}

[vk_dispatch(name = "tower_ln16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerLn16 : TowerPostAddLnT {
    override ADD = false
    override OUT16 = true
    override OUT32 = false
}

[vk_dispatch(name = "tower_ln_rq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerLnRq : TowerPostAddLnT {
    override ADD = false
    override OUT_Q8 = true
    override OUT32 = false
}

//! the whisper decoder's fc1 epilogue on the template both discrete homes stamp (`TowerBiasActRqT`)
[vk_dispatch(name = "tower_bias_act_rq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerBiasActRq : TowerBiasActRqT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        rq_body()
    }
}

[vk_dispatch(name = "tower_bias_act_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerBiasAct : GkBiasAct {
    [spirv_kernel(local_size_x = 256, name = "tower_bias_act_cls_spv")]
    def run {
        bias_act_body()
    }
}

[vk_dispatch(name = "tower_bias_act_cvt16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerBiasActCvt16 : GkBiasAct {
    override OUT16 = true

    [spirv_kernel(local_size_x = 256, name = "tower_bias_act_cvt16_cls_spv")]
    def run {
        bias_act_body()
    }
}

[vk_dispatch(name = "tower_act_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerAct : GkBiasAct {
    override BIAS = false

    [spirv_kernel(local_size_x = 256, name = "tower_act_cls_spv")]
    def run {
        bias_act_body()
    }
}

//! the bias row then the Zapformer's SwishR, on the template both homes stamp (`GkBiasAct`)
[vk_dispatch(name = "tower_bias_act_swr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerBiasActSwr : GkBiasAct {
    override SHIFTED = 1

    [spirv_kernel(local_size_x = 256, name = "tower_bias_act_swr_cls_spv")]
    def run {
        bias_act_body()
    }
}

//! the bias row then the Zapformer ConvNeXt's SwishL, on the template both homes stamp (`GkBiasAct`)
[vk_dispatch(name = "tower_bias_act_swl_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerBiasActSwl : GkBiasAct {
    override SHIFTED = 2

    [spirv_kernel(local_size_x = 256, name = "tower_bias_act_swl_cls_spv")]
    def run {
        bias_act_body()
    }
}

//! the Zapformer's SwishR alone, on the template both homes stamp (`GkBiasAct`)
[vk_dispatch(name = "tower_act_swr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerActSwr : GkBiasAct {
    override BIAS = false
    override SHIFTED = 1

    [spirv_kernel(local_size_x = 256, name = "tower_act_swr_cls_spv")]
    def run {
        bias_act_body()
    }
}

[vk_dispatch(name = "tower_hpad_cls", kernel = "run", grid = "wgs", params = "wgs : int64"), arch(at = "../ARCHITECTURE_GPU_TOWER_VULKAN.md#vk-tower-routes")]
class TowerHeadPad : GkRestride {
    [spirv_kernel(local_size_x = 256)]
    def run {
        restride_body()
    }
}

[vk_dispatch(name = "tower_hpad16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerHeadPad16 : GkRestride {
    override OUT16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        restride_body()
    }
}

[vk_dispatch(name = "tower_hpad_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerHeadPadB : GkRestride {
    override BIAS = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        restride_body()
    }
}

[vk_dispatch(name = "tower_hpad16_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerHeadPad16B : GkRestride {
    override OUT16 = true
    override BIAS = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        restride_body()
    }
}

[vk_dispatch(name = "tower_hunpad_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerHeadUnpad : GkRestride {
    override PAD = false

    [spirv_kernel(local_size_x = 256)]
    def run {
        restride_body()
    }
}

[vk_dispatch(name = "tower_hunpad16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerHeadUnpad16 : GkRestride {
    override PAD = false
    override OUT16 = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        restride_body()
    }
}

//! the qwen25v window attention over the compact rows, one workgroup a window and head, the score block in workgroup memory
[vk_dispatch(name = "tower_win_attn_cls", kernel = "run", grid = "wgs", params = "wgs : int64"), arch(at = "../ARCHITECTURE_GPU_TOWER_VULKAN.md#vk-tower-routes")]
class TowerWinAttn : GkWinAttn {
    override HS = 80u

    [spirv_kernel(local_size_x = 256, name = "tower_win_attn_cls_spv")]
    def run {
        win_attn_body()
    }
}

//! the vision towers' full-head NEOX rope over q or k rows, one table row a position shared by every head
[vk_dispatch(name = "tower_rope_tab_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TowerRopeTab : GkRopeTab {
    override NEOX = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        rope_tab_body()
    }
}

//! the f32-mirror stamp of `RopeKvStoreT` on `GkRopeKvStore`
[vk_dispatch(name = "rope_kv_cls", grid = "wgs", params = "wgs : int64")]
class RopeKvStore : RopeKvStoreT {
    typedef KT = float
    override CLAMP16 = false

    [spirv_kernel(local_size_x = 256)]
    def run {
        rope_kv_body()
    }
}

//! the f16-mirror stamp of `RopeKvStoreT` on `GkRopeKvStore`, the stores clamped
[vk_dispatch(name = "rope_kv_f16_cls", grid = "wgs", params = "wgs : int64")]
class RopeKvStoreF16 : RopeKvStoreT {
    typedef KT = float16

    [spirv_kernel(local_size_x = 256)]
    def run {
        rope_kv_body()
    }
}

[vk_dispatch(name = "rope_kv_b_cls", grid = "wgs", params = "wgs : int64")]
class RopeKvStoreB : RopeKvStoreBT {
    typedef KT = float
    override CLAMP16 = false

    [spirv_kernel(local_size_x = 256)]
    def run {
        rope_kv_b_body()
    }
}

// f16-mirror twin — clamped stores
[vk_dispatch(name = "rope_kv_b_f16_cls", grid = "wgs", params = "wgs : int64")]
class RopeKvStoreBF16 : RopeKvStoreBT {
    typedef KT = float16

    [spirv_kernel(local_size_x = 256)]
    def run {
        rope_kv_b_body()
    }
}

//! The window rope-and-store's stamp: the f16-mirror twin under `kv16`, else the f32 one
def rope_kv_b_stamp_ensure(kv16 : bool) : bool => kv16 ? ensure_rope_kv_b_f16_cls() : ensure_rope_kv_b_cls()

//! ... its set: the q rows, the k/v rows as the k and the v source, the two mirror planes, the bias rows, the table plane as the
//! cos and the sin rows
def rope_kv_b_stamp_set(kv16 : bool; bufs : uint64 const[8]; sizes : int64 const[8]; gbits : uint const[8]) : VkDescriptorSet
    => kv16 ? set_rope_kv_b_f16_cls(bufs, sizes, gbits) : set_rope_kv_b_cls(bufs, sizes, gbits)

//! ... and its dispatch
def rope_kv_b_stamp_enc(kv16 : bool; raw : VkCommandBuffer; var h : VkHaz; var s : VkDescriptorSet; var pc : GkRopeKvArgs; wgs : int64) {
    if (kv16) {
        enc_rope_kv_b_f16_cls(raw, h, s, pc, wgs)
    } else {
        enc_rope_kv_b_cls(raw, h, s, pc, wgs)
    }
}

[vk_dispatch(name = "qkn_rope_cls", grid = "wgs", params = "wgs : int64")]
class QknRopeKv : QknRopeKvT {
    typedef KT = float
    override CLAMP16 = false

    [spirv_kernel(local_size_x = 256)]
    def run {
        qkn_rope_body()
    }
}

// f16-mirror twin — clamped stores
[vk_dispatch(name = "qkn_rope_f16_cls", grid = "wgs", params = "wgs : int64")]
class QknRopeKvF16 : QknRopeKvT {
    typedef KT = float16

    [spirv_kernel(local_size_x = 256)]
    def run {
        qkn_rope_body()
    }
}

//! the token command's stamp: each staged row at its token block's region and position
[vk_dispatch(name = "kv_q8_store_cls", grid = "wgs", params = "wgs : int64")]
class KvQ8Store : KvQ8StoreT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        store_body()
    }
}

//! the prefill window's stamp: the staged rows at consecutive positions from `pos0`
[vk_dispatch(name = "kv_q8_store_b_cls", grid = "wgs", params = "wgs : int64")]
class KvQ8StoreB : KvQ8StoreT {
    override TOKROW = false

    [spirv_kernel(local_size_x = 256)]
    def run {
        store_body()
    }
}

//! the token command's stamp: each row at its token block's region and position; `precise`, so the butterflies and the quant
//! sums round as the CPU's and the stored bytes are the cache's
[vk_dispatch(name = "kv_tq4_store_cls", grid = "wgs", params = "wgs : int64")]
class KvTq4Store : KvTq4StoreT {
    [spirv_kernel(local_size_x = 256, precise = true)]
    def run {
        store_body()
    }
}

//! the prefill window's stamp: the rows at consecutive positions from `pos0`
[vk_dispatch(name = "kv_tq4_store_b_cls", grid = "wgs", params = "wgs : int64")]
class KvTq4StoreB : KvTq4StoreT {
    override TOKROW = false

    [spirv_kernel(local_size_x = 256, precise = true)]
    def run {
        store_body()
    }
}

[vk_dispatch(name = "kv_tq4_unrot_cls", grid = "wgs", params = "wgs : int64")]
class KvTq4Unrot : KvTq4UnrotT {
    [spirv_kernel(local_size_x = 256, precise = true)]
    def run {
        unrot_body()
    }
}

//! the nvfp4 store's stamps (`KvNv4StoreT`): the token step's rows by their token blocks; `precise`, so the scale's divide and
//! the quants round as the CPU's and the stored bytes are the cache's
[vk_dispatch(name = "kv_nv4_store_cls", grid = "wgs", params = "wgs : int64")]
class KvNv4Store : KvNv4StoreT {
    [spirv_kernel(local_size_x = 256, precise = true)]
    def run {
        store_body()
    }
}

//! ... and the prefill window's by position
[vk_dispatch(name = "kv_nv4_store_b_cls", grid = "wgs", params = "wgs : int64")]
class KvNv4StoreB : KvNv4StoreT {
    override TOKROW = false

    [spirv_kernel(local_size_x = 256, precise = true)]
    def run {
        store_body()
    }
}

//! a mirror codec's three decode attention stamps - the four-head slab, the two-head one and the sink stamp
def da_attn_stamps_ensure(dt : KVDtype) : bool => da_attn_stamp_ensure(dt, DaSlab.four) && da_attn_stamp_ensure(dt, DaSlab.two) && da_attn_stamp_ensure(dt, DaSlab.sink)

//! the kernel classes a block-codec mirror's driver takes beside the window's attention: the stores, tq4's un-rotation, the
//! decode attention stamps
def kv_codec_cls_ensure(dt : KVDtype) : bool {
    let attn = da_attn_stamps_ensure(dt)
    if (dt == KVDtype.q8_0) return attn && ensure_kv_q8_store_cls() && ensure_kv_q8_store_b_cls()
    if (dt == KVDtype.nvfp4) return attn && ensure_kv_nv4_store_cls() && ensure_kv_nv4_store_b_cls()
    return attn && ensure_kv_tq4_store_cls() && ensure_kv_tq4_store_b_cls() && ensure_kv_tq4_unrot_cls()
}

[vk_dispatch(name = "q8_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Q8Gemv : Q8GemvT {
    [spirv_kernel(local_size_x = 64, local_size_x_id = 0, name = "q8_gemv_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
    def run {
        gemv_body()
    }
}

//! the q8 decode GEMV's load-ahead form (`ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-alt-stamps`): the loads of four whole passes,
//! then of two, issue ahead of their dots, so a wave waits on its loads once a step where `Q8GemvT` waits a pass; the row's
//! last passes are `Q8GemvT`'s guarded ones, and each row's sum is `Q8GemvT`'s, term for term
[ |> template_struct_instance]
class template Q8GemvAheadT : Q8GemvT {
    [spirv_inline, arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#gemv-region-walk")]
    def gemv_ahead_body {
        let rg = gl_WorkGroupID.x * gl_NumSubgroups + gl_SubgroupID
        if (rg < pa.nreg * pa.d) {
            let r = rg % pa.nreg
            let row = rg / pa.nreg
            let nb = pa.n / 32u
            let wb0 = regions[r * 2u] + row * nb
            let xb0 = regions[r * 2u + 1u]
            let lane = gl_SubgroupInvocationID
            let bpp = gl_SubgroupSize / 2u
            var acc = 0.0
            var bi0 = 0u
            while (bi0 + 4u * bpp <= nb) {
                let b = bi0 + lane / 2u
                var w, x : uint4[4]
                var ws, xs : float[4]
                for [unroll_full] (u in range(4)) {
                    w[u] = wq4[(wb0 + bi0 + uint(u) * bpp) * 2u + lane]
                    x[u] = xq4[(xb0 + bi0 + uint(u) * bpp) * 2u + lane]
                    ws[u] = float(wsh[wb0 + b + uint(u) * bpp])
                    xs[u] = axs[xb0 + b + uint(u) * bpp]
                }
                for [unroll_full] (u in range(4)) {
                    let idot = q8_pair_dot(w[u], x[u])
                    if (lane % 2u == 0u) {
                        acc = mad(float(idot) * ws[u], xs[u], acc)
                    }
                }
                bi0 += 4u * bpp
            }
            if (bi0 + 2u * bpp <= nb) {
                let b = bi0 + lane / 2u
                var w, x : uint4[2]
                var ws, xs : float[2]
                for [unroll_full] (u in range(2)) {
                    w[u] = wq4[(wb0 + bi0 + uint(u) * bpp) * 2u + lane]
                    x[u] = xq4[(xb0 + bi0 + uint(u) * bpp) * 2u + lane]
                    ws[u] = float(wsh[wb0 + b + uint(u) * bpp])
                    xs[u] = axs[xb0 + b + uint(u) * bpp]
                }
                for [unroll_full] (u in range(2)) {
                    let idot = q8_pair_dot(w[u], x[u])
                    if (lane % 2u == 0u) {
                        acc = mad(float(idot) * ws[u], xs[u], acc)
                    }
                }
                bi0 += 2u * bpp
            }
            while (bi0 < nb) {
                let b = bi0 + lane / 2u
                if (b < nb) {
                    let idot = q8_pair_dot(wq4[(wb0 + bi0) * 2u + lane], xq4[(xb0 + bi0) * 2u + lane])
                    if (lane % 2u == 0u) {
                        acc = mad(float(idot) * float(wsh[wb0 + b]), axs[xb0 + b], acc)
                    }
                }
                bi0 += bpp
            }
            let total = subgroupAdd(acc)
            if (subgroupElect()) {
                y[pa.ybase + r * pa.d + row] = total
            }
        }
    }
}

//! `q8_gemv_cls`'s alternate off `Q8GemvT`: the load-ahead form at the device's own subgroup width
[vk_dispatch(name = "q8_gemv_ahead_cls", grid = "wgs", params = "wgs : int64", subgroup = "own", alt_of = "q8_gemv_cls", alt_bit = 0)]
class Q8GemvAhead : Q8GemvAheadT {
    [spirv_kernel(local_size_x = 64, local_size_x_id = 0, name = "q8_gemv_ahead_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-alt-stamps")]
    def run {
        gemv_ahead_body()
    }
}

[vk_dispatch(name = "q8_gemv_n2_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvN2 : Q8GemvNT {
    override NC = 2

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

[vk_dispatch(name = "q8_gemv_n4_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvN4 : Q8GemvNT {
    override NC = 4

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

[vk_dispatch(name = "q8_gemv_n8_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvN8 : Q8GemvNT {
    override NC = 8

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

[vk_dispatch(name = "q8_gemv_n2p_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvN2P : Q8GemvNT {
    override NC = 2
    override R2 = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

[vk_dispatch(name = "q8_gemv_n4p_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvN4P : Q8GemvNT {
    override NC = 4
    override R2 = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

[vk_dispatch(name = "q8_gemv_n8p_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvN8P : Q8GemvNT {
    override NC = 8
    override R2 = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

//! `q8_gemv_n2_cls` off `Q8GemvNT` on the rotated walk (`KROT`): a plane whose rows sit a power of two apart, on a device that asks
[vk_dispatch(name = "q8_gemv_n2r_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvN2R : Q8GemvNT {
    override NC = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

//! `q8_gemv_n4_cls` off `Q8GemvNT` on the rotated walk (`KROT`): a plane whose rows sit a power of two apart, on a device that asks
[vk_dispatch(name = "q8_gemv_n4r_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvN4R : Q8GemvNT {
    override NC = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

//! `q8_gemv_n8_cls` off `Q8GemvNT` on the rotated walk (`KROT`): a plane whose rows sit a power of two apart, on a device that asks
[vk_dispatch(name = "q8_gemv_n8r_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvN8R : Q8GemvNT {
    override NC = 8
    override KROT = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

//! `q8_gemv_n2r_cls` off `Q8GemvNT` at the device's own subgroup width: a row that is one pass of it
[vk_dispatch(name = "q8_gemv_n2o_cls", grid = "wgs", params = "wgs : int64", subgroup = "own")]
class Q8GemvN2O : Q8GemvNT {
    override NC = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

//! `q8_gemv_n4r_cls` off `Q8GemvNT` at the device's own subgroup width: a row that is one pass of it
[vk_dispatch(name = "q8_gemv_n4o_cls", grid = "wgs", params = "wgs : int64", subgroup = "own")]
class Q8GemvN4O : Q8GemvNT {
    override NC = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

//! `q8_gemv_n8r_cls` off `Q8GemvNT` at the device's own subgroup width: a row that is one pass of it
[vk_dispatch(name = "q8_gemv_n8o_cls", grid = "wgs", params = "wgs : int64", subgroup = "own")]
class Q8GemvN8O : Q8GemvNT {
    override NC = 8
    override KROT = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        gemv_n_body()
    }
}

//! the q8 decode GEMV carrying the residual step as its last workgroup's epilogue (`Q8GemvArT`)
[vk_dispatch(name = "q8_gemv_ar_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvAr : Q8GemvArT {
    [spirv_kernel(local_size_x = 256, name = "q8_gemv_ar_cls_spv"), arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#q8-requant-byte-store")]
    def run {
        gemv_ar_body()
    }
}

//! `q8_gemv_ar_cls`'s alternate off `Q8GemvArT`: every row's walk of K rotated by the row's index
[vk_dispatch(name = "q8_gemv_ar_rot_cls", grid = "wgs", params = "wgs : int64", alt_of = "q8_gemv_ar_cls", alt_bit = 3)]
class Q8GemvArRot : Q8GemvArT {
    override KROT = true

    [spirv_kernel(local_size_x = 256, name = "q8_gemv_ar_rot_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-alt-stamps")]
    def run {
        gemv_ar_body()
    }
}
[vk_dispatch(name = "q8_gemv_gu_n1_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvGuN1 : Q8GemvGuNT {
    override NC = 1

    [spirv_kernel(local_size_x = 256)]
    def run {
        gu_n_body()
    }
}

[vk_dispatch(name = "q8_gemv_gu_n2_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvGuN2 : Q8GemvGuNT {
    override NC = 2

    [spirv_kernel(local_size_x = 256)]
    def run {
        gu_n_body()
    }
}

[vk_dispatch(name = "q8_gemv_gu_n4_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvGuN4 : Q8GemvGuNT {
    override NC = 4

    [spirv_kernel(local_size_x = 256)]
    def run {
        gu_n_body()
    }
}

[vk_dispatch(name = "q8_gemv_gu_n8_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvGuN8 : Q8GemvGuNT {
    override NC = 8

    [spirv_kernel(local_size_x = 256)]
    def run {
        gu_n_body()
    }
}

//! the fused gate-up N stamps for up to `nb` columns
def q8_gemv_gu_n_ensure(nb : int64 = 8l) : bool {
    var ok = ensure_q8_gemv_gu_n2_cls()
    if (nb > 2l) {
        ok = ok && ensure_q8_gemv_gu_n4_cls()
    }
    if (nb > 4l) {
        ok = ok && ensure_q8_gemv_gu_n8_cls()
    }
    return ok
}

//! the gate-up N stamps share one layout, so the narrowest stamp's set binds them all
def q8_gemv_gu_n_seat(at : RailBuf const[8]) : VkDescriptorSet => seat_q8_gemv_gu_n2_cls(at)

//! ... from the starts of `bufs`
def q8_gemv_gu_n_set(bufs : uint64 const[8]; sizes : int64 const[8]; gbits : uint const[8]) : VkDescriptorSet
    => set_q8_gemv_gu_n2_cls(bufs, sizes, gbits)

//! the stamp for `pc.ncols` columns: the narrowest that holds them, past `GU_N_COLS` in tiles of that many (`col0` a tile's first column)
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-col-tiles")]
def q8_gemv_gu_n_enc(raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GuNArgs; wgs : int64) {
    each_col_tile(pc, pc.ncols, GU_N_COLS) $ {
        if (pc.ncols <= 2u) {
            enc_q8_gemv_gu_n2_cls(raw, h, set_, pc, wgs)
        } elif (pc.ncols <= 4u) {
            enc_q8_gemv_gu_n4_cls(raw, h, set_, pc, wgs)
        } else {
            enc_q8_gemv_gu_n8_cls(raw, h, set_, pc, wgs)
        }
    }
}

//! the per-layer-embedding branch's activation, its Q8_0 requant and the proj GEMV in one dispatch (`Q8GemvPleActT`)
[vk_dispatch(name = "q8_gemv_pleact_cls", grid = "wgs", params = "wgs : int64")]
class Q8GemvPleAct : Q8GemvPleActT {
    [spirv_kernel(local_size_x = 256, name = "q8_gemv_pleact_cls_spv"), arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#q8-requant-byte-store")]
    def run {
        pleact_body()
    }
}

//! the per-layer-embedding act + proj over `pc.ncols` columns (0 or 1 = one row), past eight in tiles of eight
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-col-tiles")]
def pleact_enc_cols(raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : PleActArgs; wgs : int64) {
    each_col_tile(pc, max(pc.ncols, 1u), GEMV_COL_TILE) $ {
        enc_q8_gemv_pleact_cls(raw, h, set_, pc, wgs)
    }
}

[vk_dispatch(name = "q51_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Q51Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_q51

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q51_gemv_n_cls", kernel = "run", family = "q51_gemv_cls", grid = "wgs", params = "wgs : int64"),
 arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-block32-leaf")]
class Q51GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_q51
    override NCOL = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

//! the routed down GEMV summed under the routing weights (`Blk32GemvT.sum_shell`) on each per-32 format's stacks, one set layout
[vk_dispatch(name = "q51_gemv_sum_cls", grid = "wgs", params = "wgs : int64")]
class Q51GemvSum : Blk32GemvT {
    typedef FMT = KqTag_q51
    override SUM = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0, name = "q51_gemv_sum_cls_spv")]
    def run {
        sum_shell()
    }
}

[vk_dispatch(name = "iq4nl32_gemv_sum_cls", kernel = "run", family = "q51_gemv_sum_cls", grid = "wgs", params = "wgs : int64")]
class Iq4nl32GemvSum : Blk32GemvT {
    typedef FMT = KqTag_iq4nl32
    override SUM = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0, name = "iq4nl32_gemv_sum_cls_spv")]
    def run {
        sum_shell()
    }
}

[vk_dispatch(name = "q4032_gemv_sum_cls", kernel = "run", family = "q51_gemv_sum_cls", grid = "wgs", params = "wgs : int64")]
class Q4032GemvSum : Blk32GemvT {
    typedef FMT = KqTag_q4032
    override SUM = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0, name = "q4032_gemv_sum_cls_spv")]
    def run {
        sum_shell()
    }
}

[vk_dispatch(name = "q5032_gemv_sum_cls", kernel = "run", family = "q51_gemv_sum_cls", grid = "wgs", params = "wgs : int64")]
class Q5032GemvSum : Blk32GemvT {
    typedef FMT = KqTag_q5032
    override SUM = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0, name = "q5032_gemv_sum_cls_spv")]
    def run {
        sum_shell()
    }
}

[vk_dispatch(name = "q20_gemv_sum_cls", kernel = "run", family = "q51_gemv_sum_cls", grid = "wgs", params = "wgs : int64")]
class Q20GemvSum : Blk32GemvT {
    typedef FMT = KqTag_q20
    override SUM = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0, name = "q20_gemv_sum_cls_spv")]
    def run {
        sum_shell()
    }
}

[vk_dispatch(name = "q10_gemv_sum_cls", kernel = "run", family = "q51_gemv_sum_cls", grid = "wgs", params = "wgs : int64")]
class Q10GemvSum : Blk32GemvT {
    typedef FMT = KqTag_q10
    override SUM = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0, name = "q10_gemv_sum_cls_spv")]
    def run {
        sum_shell()
    }
}

[vk_dispatch(name = "mx4_gemv_sum_cls", kernel = "run", family = "q51_gemv_sum_cls", grid = "wgs", params = "wgs : int64")]
class Mx4GemvSum : Blk32GemvT {
    typedef FMT = KqTag_mx4
    override SUM = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0, name = "mx4_gemv_sum_cls_spv")]
    def run {
        sum_shell()
    }
}

[vk_dispatch(name = "iq4nl32_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Iq4nl32Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_iq4nl32

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "iq4nl32_gemv_n_cls", kernel = "run", family = "iq4nl32_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Iq4nl32GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_iq4nl32
    override NCOL = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q4032_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Q4032Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_q4032

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

//! the per-32 token-table gathers (`Blk32GemvRunT.emb_shell`), one family layout - the GEMV's six bindings
[vk_dispatch(name = "q51_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class Q51Emb : Blk32GemvRunT {
    typedef FMT = KqTag_q51
    override EMB = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "iq4nl32_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class Iq4nl32Emb : Blk32GemvRunT {
    typedef FMT = KqTag_iq4nl32
    override EMB = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q4032_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class Q4032Emb : Blk32GemvRunT {
    typedef FMT = KqTag_q4032
    override EMB = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q4032_gemv_n_cls", kernel = "run", family = "q4032_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Q4032GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_q4032
    override NCOL = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q5032_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Q5032Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_q5032

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q5032_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class Q5032Emb : Blk32GemvRunT {
    typedef FMT = KqTag_q5032
    override EMB = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q5032_gemv_n_cls", kernel = "run", family = "q5032_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Q5032GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_q5032
    override NCOL = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q20_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Q20Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_q20

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q10_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Q10Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_q10

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q20_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class Q20Emb : Blk32GemvRunT {
    typedef FMT = KqTag_q20
    override EMB = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q10_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class Q10Emb : Blk32GemvRunT {
    typedef FMT = KqTag_q10
    override EMB = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q20_gemv_n_cls", kernel = "run", family = "q20_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Q20GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_q20
    override NCOL = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "q10_gemv_n_cls", kernel = "run", family = "q10_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Q10GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_q10
    override NCOL = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "mx4_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Mx4Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_mx4

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[vk_dispatch(name = "mx4_gemv_n_cls", kernel = "run", family = "mx4_gemv_cls", grid = "wgs", params = "wgs : int64")]
class Mx4GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_mx4
    override NCOL = true

    [spirv_kernel(local_size_x = 64, local_size_x_id = 0)]
    def run {
        b32_body()
    }
}

[ |> template_struct_instance, arch(at="../ARCHITECTURE_GPU_VULKAN.md#vk-b32-window-gemm")]
class template Blk32BatchT : MoeCmBase {
    @ssbo @binding = 0 wq : array<uint>        //! weight quant words, `Blk32GemvT`'s layout
    @ssbo @binding = 1 wsu : array<uint>       //! per-block scales, `Blk32GemvT`'s layout
    @ssbo @binding = 3 xqw : array<uint>       //! Q8_0 activation words
    @ssbo @binding = 4 axs : array<float>      // per-block activation scales
    @workgroup xw4 : uint4[544]
    @workgroup ww4 : uint4[544]
    @workgroup xsw : float[256]
    @workgroup wsw : float[256]    //! per-(block, col) d
    @workgroup wmw : float[256]    //! per-(block, col) m (Q5_1)

    //! weight block `wb`'s half `sh` (`blk32_quad`): its words as this class binds the plane, q20 off the half's one code word,
    //! q10 off the block's one sign word
    def blk_quad(wb, sh : uint) : uint4 {
        let b = wb * blk32_qwords(type<FMT>)
        static_if (typeinfo typename(type<FMT>) == typeinfo typename(type<KqTag_q20>)) {
            return blk32_q20_quad(wq[b + sh / 4u])
        } static_elif (typeinfo typename(type<FMT>) == typeinfo typename(type<KqTag_q10>)) {
            return blk32_q10_quad(wq[b] >> (sh * 4u))
        } else {
            return blk32_quad(type<FMT>, uint4(wq[b], wq[b + 1u], wq[b + 2u], wq[b + 3u]), wq[b + blk32_qh_off(type<FMT>)], sh)
        }
    }

    //! weight block `wb`'s scale pair (`blk32_scale`)
    def blk_scale(wb : uint) : float2 => blk32_scale(type<FMT>, wsu[blk32_sword(type<FMT>, wb)], wb)

    def wdot(w, x : uint) : int {
        static_if (typeinfo typename(type<FMT>) == typeinfo typename(type<KqTag_mx4>)) {
            return mx4_sdot(w, x)
        } else {
            return sdot4(w, x)
        }
    }

    [spirv_inline]
    def blk32_body {   // nolint:STYLE038 — Q8Batch's stage/reduce/store pass over the per-32 decode
        let reg = region_rec()
        let wblk0 = reg.x
        let row0 = reg.y
        let cnt = reg.z
        let tix = reg.w
        let wtiles = (pa.d + 31u) / 32u
        let xt = tix / wtiles
        let wt = tix % wtiles
        let nbb = pa.n / 32u
        let nsteps = (nbb + 7u) / 8u
        let tid = gl_LocalInvocationID.x
        let word = tid % 8u
        let grp = tid / 8u
        let xrow = xt * 32u + grp
        let wcol = wt * 32u + grp
        let slane = tid % 32u
        let sblk = tid / 32u
        var f0 = 0.0
        var f1 = 0.0
        var f2 = 0.0
        var f3 = 0.0
        var s = 0u
        while (s < nsteps) {
            let b0 = s * 8u
            for (ki in range(2)) {
                let k = word + uint(ki) * 8u
                let bu = k / 2u
                let h = (k % 2u) * 4u
                var xv = uint4(0u)
                if (xrow < cnt && b0 + bu < nbb) {
                    let xb4 = ((row0 + xrow) * nbb + b0 + bu) * 8u + h
                    xv = uint4(xqw[xb4], xqw[xb4 + 1u], xqw[xb4 + 2u], xqw[xb4 + 3u])
                }
                xw4[grp * 17u + k] = xv
                var wv = uint4(0u)
                if (wcol < pa.d && b0 + bu < nbb) {
                    wv = blk_quad(wblk0 + wcol * nbb + b0 + bu, h)
                }
                ww4[grp * 17u + k] = wv
            }
            var xs = 0.0
            if (xt * 32u + slane < cnt && b0 + sblk < nbb) {
                xs = axs[(row0 + xt * 32u + slane) * nbb + b0 + sblk]
            }
            xsw[sblk * 32u + slane] = xs
            var sc = float2(0.0, 0.0)
            if (wt * 32u + slane < pa.d && b0 + sblk < nbb) {
                sc = blk_scale(wblk0 + (wt * 32u + slane) * nbb + b0 + sblk)
            }
            wsw[sblk * 32u + slane] = sc.x
            wmw[sblk * 32u + slane] = sc.y
            barrier()
            for (bb in range(8)) {     // a tail block past the plane stages zero quants and zero scales
                let bu = uint(bb)
                var i0 = 0
                var i1 = 0
                var i2 = 0
                var i3 = 0
                var asum = 0
                for (kk in range(2)) {
                    let k = bu * 2u + uint(kk)
                    let xw = xw4[grp * 17u + k]
                    let wv0 = ww4[word * 17u + k]
                    let wv1 = ww4[(word + 8u) * 17u + k]
                    let wv2 = ww4[(word + 16u) * 17u + k]
                    let wv3 = ww4[(word + 24u) * 17u + k]
                    i0 += wdot(wv0.x, xw.x) + wdot(wv0.y, xw.y) + wdot(wv0.z, xw.z) + wdot(wv0.w, xw.w)
                    i1 += wdot(wv1.x, xw.x) + wdot(wv1.y, xw.y) + wdot(wv1.z, xw.z) + wdot(wv1.w, xw.w)
                    i2 += wdot(wv2.x, xw.x) + wdot(wv2.y, xw.y) + wdot(wv2.z, xw.z) + wdot(wv2.w, xw.w)
                    i3 += wdot(wv3.x, xw.x) + wdot(wv3.y, xw.y) + wdot(wv3.z, xw.z) + wdot(wv3.w, xw.w)
                    static_if (typeinfo typename(type<FMT>) == typeinfo typename(type<KqTag_q51>)) {
                        asum += sdot4(xw.x, 0x01010101u) + sdot4(xw.y, 0x01010101u) + sdot4(xw.z, 0x01010101u) + sdot4(xw.w, 0x01010101u)
                    }
                }
                let xscl = xsw[bu * 32u + grp]
                static_if (typeinfo typename(type<FMT>) == typeinfo typename(type<KqTag_q51>)) {
                    let fa = float(asum)
                    f0 += mad(wsw[bu * 32u + word], float(i0), wmw[bu * 32u + word] * fa) * xscl
                    f1 += mad(wsw[bu * 32u + word + 8u], float(i1), wmw[bu * 32u + word + 8u] * fa) * xscl
                    f2 += mad(wsw[bu * 32u + word + 16u], float(i2), wmw[bu * 32u + word + 16u] * fa) * xscl
                    f3 += mad(wsw[bu * 32u + word + 24u], float(i3), wmw[bu * 32u + word + 24u] * fa) * xscl
                } else {
                    f0 += float(i0) * wsw[bu * 32u + word] * xscl
                    f1 += float(i1) * wsw[bu * 32u + word + 8u] * xscl
                    f2 += float(i2) * wsw[bu * 32u + word + 16u] * xscl
                    f3 += float(i3) * wsw[bu * 32u + word + 24u] * xscl
                }
            }
            barrier()
            s++
        }
        store_y(xrow, cnt, row0, wt, word, float4(f0, f1, f2, f3))
    }
}

[vk_dispatch(name = "q51_batch_cls", kernel = "run", family = "blk32_batch_cls", grid = "wgs", params = "wgs : int64")]
class Q51Batch : Blk32BatchT {
    typedef FMT = KqTag_q51

    [spirv_kernel(local_size_x = 256)]
    def run {
        blk32_body()
    }
}

[vk_dispatch(name = "iq4nl32_batch_cls", kernel = "run", family = "blk32_batch_cls", grid = "wgs", params = "wgs : int64")]
class Iq4nl32Batch : Blk32BatchT {
    typedef FMT = KqTag_iq4nl32

    [spirv_kernel(local_size_x = 256)]
    def run {
        blk32_body()
    }
}

[vk_dispatch(name = "q4032_batch_cls", kernel = "run", family = "blk32_batch_cls", grid = "wgs", params = "wgs : int64")]
class Q4032Batch : Blk32BatchT {
    typedef FMT = KqTag_q4032

    [spirv_kernel(local_size_x = 256)]
    def run {
        blk32_body()
    }
}

[vk_dispatch(name = "q5032_batch_cls", kernel = "run", family = "blk32_batch_cls", grid = "wgs", params = "wgs : int64")]
class Q5032Batch : Blk32BatchT {
    typedef FMT = KqTag_q5032

    [spirv_kernel(local_size_x = 256)]
    def run {
        blk32_body()
    }
}

[vk_dispatch(name = "q20_batch_cls", kernel = "run", family = "blk32_batch_cls", grid = "wgs", params = "wgs : int64")]
class Q20Batch : Blk32BatchT {
    typedef FMT = KqTag_q20

    [spirv_kernel(local_size_x = 256)]
    def run {
        blk32_body()
    }
}

[vk_dispatch(name = "q10_batch_cls", kernel = "run", family = "blk32_batch_cls", grid = "wgs", params = "wgs : int64")]
class Q10Batch : Blk32BatchT {
    typedef FMT = KqTag_q10

    [spirv_kernel(local_size_x = 256)]
    def run {
        blk32_body()
    }
}

[vk_dispatch(name = "mx4_batch_cls", kernel = "run", family = "blk32_batch_cls", grid = "wgs", params = "wgs : int64")]
class Mx4Batch : Blk32BatchT {
    typedef FMT = KqTag_mx4

    [spirv_kernel(local_size_x = 256)]
    def run {
        blk32_body()
    }
}

//! bindings 10 and 11 sit at the hazard rail's cap (`SetBits` holds twelve): a thirteenth plane here is a rail change, not a line
[vk_dispatch(name = "mx4_gemv_gu_cls", grid = "wgs", params = "wgs : int64")]
class Mx4GemvGu : Blk32GemvGuT {
    typedef FMT = KqTag_mx4

    [spirv_kernel(local_size_x = 256, name = "mx4_gemv_gu_cls_spv"), arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token")]
    def run {
        gu_body()
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN.md#kq-gemv-grid-buffer")]
def kq_grid_dev() : uint64 {
    if (g_gpu.kq_grid_dev == 0ul) {
        var words <- kq_grid_words()
        g_gpu.kq_grid_dev = make_device_buf(KQ_GRID_BYTES)
        upload_region_at(g_gpu.kq_grid_dev, 0l, unsafe(addr<uint8 const?>(words[0])), KQ_GRID_BYTES)
    }
    return g_gpu.kq_grid_dev
}

// ===== the q8 batch tile router (class side) =====
// The (mode, tile, aligned) pick as a variant ordinal — all six classes
// share the 6-buffer member layout + BatchArgs, but each carries its own set layout.
// variant: 0 = sdot4 tile, 1 = cmf16, 2 = cmi8, 3 = mm M-tile, 4 = mm aligned-L, 5 = mm L

def q8_batch_cls_variant(tile : int64; aligned : bool) : int {
    if (g_gpu.coopmat_mode == COOPMAT_F16) {
        return 1
    } elif (g_gpu.coopmat_mode == COOPMAT_INT8) {
        return 2
    } elif (g_gpu.coopmat_mode >= COOPMAT_MM) {
        if (tile == BATCH_TILE) {   // the small tier IS the sdot4 kernel — measured, not a fallback
            return 0
        }
        return tile == 64l ? 3 : (aligned ? 4 : 5)
    }
    return 0
}

def q8_batch_cls_ensure(v : int) : bool {
    if (v == 1) {
        return ensure_q8_batch_cmf16_cls()
    } elif (v == 2) {
        return ensure_q8_batch_cmi8_cls()
    } elif (v == 3) {
        return ensure_q8_batch_mm_m_cls()
    } elif (v == 4) {
        return ensure_q8_batch_mm_a_cls()
    } elif (v == 5) {
        return ensure_q8_batch_mm_cls()
    } elif (v == 0) {
        return ensure_q8_batch_cls()
    }
    panic("dasLLAMA vulkan tier: no q8 batch class for variant {v}")
}

def q8_batch_cls_set(v : int; bufs : uint64 const[6]; sizes : int64 const[6]; gbits : uint const[6]) : VkDescriptorSet => q8_batch_cls_seat(v, whole_seats(bufs, sizes, gbits))

def q8_batch_cls_seat(v : int; at : RailBuf const[6]) : VkDescriptorSet {
    if (v == 1) {
        return seat_q8_batch_cmf16_cls(at)
    } elif (v == 2) {
        return seat_q8_batch_cmi8_cls(at)
    } elif (v == 3) {
        return seat_q8_batch_mm_m_cls(at)
    } elif (v == 4) {
        return seat_q8_batch_mm_a_cls(at)
    } elif (v == 5) {
        return seat_q8_batch_mm_cls(at)
    } elif (v == 0) {
        return seat_q8_batch_cls(at)
    }
    panic("dasLLAMA vulkan tier: no q8 batch class for variant {v}")
}

def q8_batch_cls_enc(v : int; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : BatchArgs; wgs : int64) {
    if (v == 1) {
        enc_q8_batch_cmf16_cls(raw, h, set_, pc, wgs)
    } elif (v == 2) {
        enc_q8_batch_cmi8_cls(raw, h, set_, pc, wgs)
    } elif (v == 3) {
        enc_q8_batch_mm_m_cls(raw, h, set_, pc, wgs)
    } elif (v == 4) {
        enc_q8_batch_mm_a_cls(raw, h, set_, pc, wgs)
    } elif (v == 5) {
        enc_q8_batch_mm_cls(raw, h, set_, pc, wgs)
    } elif (v == 0) {
        enc_q8_batch_cls(raw, h, set_, pc, wgs)
    } else {
        panic("dasLLAMA vulkan tier: no q8 batch class for variant {v}")
    }
}

// ===== the kq batch tile router (class side) =====
// The family shares one set layout ("kq_batch_cls"); the q40 f16-MMA twin (coopmat_mode 1 —
// no s8-native for nibbles) carries its own. The stack and resident-prefill encoders share it.

//! whether a plane of format `fmt` takes the q40 f16-coopmat twin under the armed coopmat mode - the tests read the same answer the drivers act on
def kq_batch_q40cm(fmt : int) : bool => fmt == int(KqFmt.q40) && g_gpu.coopmat_mode == COOPMAT_F16

def kq_batch_cls_ensure(fmt : int; q40cm : bool) : bool {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's stamp
    if (q40cm) return ensure_kq_batch_q40_cmf16_cls()
    var r = false
    kq_tile_stamp(fmt, "q8") <| $() {
        r = tile_ensure_cls()
    }
    return r
}

def kq_batch_cls_set_for(fmt : int; q40cm : bool; bufs : uint64 const[6]; sizes : int64 const[6]; gbits : uint const[6]) : VkDescriptorSet
    => kq_batch_cls_seat_for(fmt, q40cm, whole_seats(bufs, sizes, gbits))

def kq_batch_cls_seat_for(fmt : int; q40cm : bool; at : RailBuf const[6]) : VkDescriptorSet {
    if (q40cm) {
        return seat_kq_batch_q40_cmf16_cls(at)
    }
    if (blk32_rail(fmt)) {
        return seat_blk32_batch_cls(at)
    }
    if (!kq_sb(fmt)) {
        panic("dasLLAMA vulkan tier: no kq batch class for format {fmt}")
    }
    return seat_kq_batch_cls(at)
}

def kq_batch_cls_enc_for(fmt : int; q40cm : bool; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : BatchArgs; wgs : int64) {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's stamp
    if (q40cm) {
        enc_kq_batch_q40_cmf16_cls(raw, h, set_, pc, wgs)
        return
    }
    kq_tile_stamp(fmt, "q8") <| $() {
        tile_enc_cls(raw, h, set_, pc, wgs)
    }
}

// ===== format-dispatched class-GEMV rail =====
// The drivers' format pick as ensure/set/enc: every decode GEMV class
// shares the 6-buffer shape (wq, ws, regions, xq, xs, y) and GemvArgs.

//! the decode GEMV shells a format stamps, `kq_tile_stamp`'s tails: the plain rows, the summed routed down stacks (`sum_shell`),
//! the fused routed gate and up (`gu_shell`), the superblock rows over a Q8_0 feed (`KqGemvShellT`'s `XB32`)
let GEMV_SHELLS = "cls sum_cls gu_cls xb_cls"
let GEMV_SHELL_PLAIN = 0
let GEMV_SHELL_SUM = 1   //! the per-32 formats past q8
let GEMV_SHELL_GU = 2    //! the kq formats the twins stamp, and mx4's biased twin
let GEMV_SHELL_XB = 3    //! the superblock formats with a gu stamp: the down stack's read of the fused gate-up's Q8_0 hidden rows
//! the (format, shell) pairs no stamp serves
let GEMV_SHELL_SKIP = "q8/sum_cls k2/sum_cls tq2/sum_cls tq1/sum_cls k3/sum_cls k4/sum_cls k5/sum_cls k6/sum_cls q40/sum_cls iq4xs/sum_cls iq3s/sum_cls iq3xxs/sum_cls iq4nl/sum_cls iq2s/sum_cls iq2xs/sum_cls iq2xxs/sum_cls iq1s/sum_cls iq1m/sum_cls iq3s4/sum_cls nv4/sum_cls q8/gu_cls q51/gu_cls iq4nl32/gu_cls q4032/gu_cls q5032/gu_cls q20/gu_cls q10/gu_cls k2/gu_cls tq2/gu_cls tq1/gu_cls k3/gu_cls q40/gu_cls iq3s/gu_cls iq3xxs/gu_cls iq4nl/gu_cls iq2xs/gu_cls iq2xxs/gu_cls iq1s/gu_cls iq1m/gu_cls q8/xb_cls q40/xb_cls q51/xb_cls k3/xb_cls iq3s/xb_cls iq3xxs/xb_cls iq4nl/xb_cls k2/xb_cls iq2xs/xb_cls iq2xxs/xb_cls mx4/xb_cls iq4nl32/xb_cls q4032/xb_cls q5032/xb_cls q20/xb_cls q10/xb_cls iq1s/xb_cls iq1m/xb_cls tq2/xb_cls tq1/xb_cls"

//! whether format `fmt` stamps decode GEMV shell `shell`: no pair of `GEMV_SHELL_SKIP` names it
def gemv_shell_fmt(fmt, shell : int) : bool => kq_tile_stamped(fmt, GEMV_SHELL_SKIP, shell, GEMV_SHELLS)

def gemv_shell_ensure(fmt, shell : int) : bool {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's stamp a shell
    var r = false
    kq_tile_stamp(fmt, GEMV_SHELL_SKIP, "gemv", shell, GEMV_SHELLS) <| $() {
        r = tile_ensure()
    }
    return r
}

def gemv_shell_enc(fmt, shell : int; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GemvArgs; wgs : int64) {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's stamp a shell
    kq_tile_stamp(fmt, GEMV_SHELL_SKIP, "gemv", shell, GEMV_SHELLS) <| $() {
        tile_enc(raw, h, set_, pc, wgs)
    }
}

def gemv_cls_ensure(fmt : int) : bool => gemv_shell_ensure(fmt, GEMV_SHELL_PLAIN)


def gemv_cls_set(fmt : int; bufs : uint64 const[6]; sizes : int64 const[6]; gbits : uint const[6]) : VkDescriptorSet => gemv_cls_seat(fmt, whole_seats(bufs, sizes, gbits))

def gemv_cls_seat(fmt : int; at : RailBuf const[6]) : VkDescriptorSet {
    if (fmt == int(KqFmt.q8)) return seat_q8_gemv_cls(at)
    if (kq_sb(fmt)) {
        // the family shares one layout — one set serves every kq format
        return seat_kq_gemv_cls(fixed_array(at[0], at[1], at[2], at[3], at[4], at[5], RailBuf(dev = kq_grid_dev(), bytes = KQ_GRID_BYTES)))
    }
    var r : VkDescriptorSet
    kq_tile_stamp(fmt, GEMV_N_B32, "gemv") <| $() {
        r = tile_seat_cls(at)
    }
    return r
}

//! a decode GEMV set over a plane pair `p` (an arena's `arena_planes`, a stack's or a driver's own weights): the quant and
//! scale planes, the region meta buffer with its hazard bit, the activation pair the GEMV reads (one bit for both) and its output
def gemv_planes_set(fmt : int; p : tuple<wq : uint64; ws : uint64; wqb : int64; wsb : int64>; meta : uint64; meta_bytes : int64; meta_bit : uint;
                    xq, xs : uint64; xq_bytes, xs_bytes : int64; xbit : uint; y : uint64; y_bytes : int64; ybit : uint) : VkDescriptorSet {
    return gemv_cls_set(fmt, fixed_array(p.wq, p.ws, meta, xq, xs, y), fixed_array(p.wqb, p.wsb, meta_bytes, xq_bytes, xs_bytes, y_bytes),
        fixed_array(0u, 0u, meta_bit, xbit, xbit, ybit))
}

def gemv_cls_enc(fmt : int; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GemvArgs; wgs : int64) {
    gemv_shell_enc(fmt, GEMV_SHELL_PLAIN, raw, h, set_, pc, wgs)
}

//! the GEMV family's dispatch grid over `rows` output rows at `lanes_per_row` (0 = a whole subgroup per
//! row, the q8 GEMV's only form): a workgroup's subgroups each take subgroup_size / lanes_per_row rows
def gemv_wgs(rows : int64; lanes_per_row : uint) : int64 => gemv_wgs_of(rows, lanes_per_row, g_gpu.subgroup_size, g_gpu.rows_per_wg)

//! the family's dispatch over `rows` output rows: the lanes per row by the row length, the grid to match; `pc.ncols`
//! past one takes the N-column leaf over that many activation rows, its y rows `pc.ystride` apart
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-col-tiles")]
def gemv_enc(fmt : int; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GemvArgs; rows : int64) {
    pc.lanes_per_row = gemv_lanes_per_row(fmt, int64(pc.n))
    let wgs = gemv_wgs(rows, pc.lanes_per_row)
    if (pc.ncols <= 1u) {
        gemv_cls_enc(fmt, raw, h, set_, pc, wgs)
        return
    }
    each_col_tile(pc, pc.ncols, GEMV_COL_TILE) $ {
        gemv_cls_enc_n(fmt, raw, h, set_, pc, wgs)
    }
}

// ===== the N-column GEMV leaves: one weight pass over `pa.ncols` activation rows =====

//! the N-column ladders' skips: the superblock formats' ladder (q8 picks its own stamps by row count, the per-32 formats
//! and mx4 stamp another template), and the per-32 and mx4 one
let private GEMV_N_KQ = "q8 q51 mx4 iq4nl32 q4032 q5032 q20 q10"
let private GEMV_N_B32 = "q8 k4 q40 iq4xs iq3s4 iq3s iq3xxs iq4nl nv4 k3 k2 tq2 tq1 k5 k6 iq2s iq2xs iq2xxs iq1s iq1m"
//! the rotated twins' ladder: the superblock formats with none (their quant rows never sit a power of two apart) join the skips
let private GEMV_N_ROT = "q8 q51 mx4 iq4nl32 q4032 q5032 q20 q10 iq3s iq3xxs k3 k5 k6 iq2s tq1 iq1s iq1m"

let private GEMV_N_ROT_LEAVES = "nr_cls n4r_cls"   //! the rotated twins a format on the ladder stamps: the eight-column leaf, the four-column one

//! a format whose N-column leaves have rotated twins: one the rotated ladder stamps
def gemv_n_rot_fmt(fmt : int) : bool {
    let leaf = 0
    return kq_tile_stamped(fmt, GEMV_N_ROT, leaf, GEMV_N_ROT_LEAVES)
}

var g_gemv_n_rot_any = false   //! PROBE SEAM: every format with rotated twins takes them at any stride, whatever the served set - a kernel cell's lever

//! the least quant-row stride the rotated walk serves: under it the rows of a workgroup share lines whatever their spacing
let GEMV_N_ROT_MIN_ROW = 1024l
//! the stride step the rows of a workgroup collide at: rows a multiple of it apart read one column into the same lines
let GEMV_N_ROT_ROW_STEP = 512l

//! whether the N-column leaves over a plane of `fmt`, `n` wide, take their rotated twins: the served set asks
//! (`VK_ALT_N_ROT`, an AMD device's own rule), the format has them, and its quant rows sit a multiple of
//! `GEMV_N_ROT_ROW_STEP` apart - the IQ4_XS walk at any stride from the least
[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#ncol-rotated-walk")]
def gemv_n_rot_wanted(fmt : int; n : uint) : bool {
    return gemv_n_rot_fmt(fmt) if (g_gemv_n_rot_any)
    return false if (!vk_gemv_n_rot() || !gemv_n_rot_fmt(fmt))
    let f = kq_fmt_of_slot(fmt)
    let row = dev_rows_bytes(f, int64(n), 1l).q
    return row >= GEMV_N_ROT_MIN_ROW && (f == KqFmt.iq4xs || row % GEMV_N_ROT_ROW_STEP == 0l)
}

//! the decode GEMV roster the probe's ruler walks: q8 and every kq leaf the discrete homes stamp, in enum order
def kq_gemv_fmts() : array<KqFmt> => <- [for (f in type<KqFmt>); f; where f == KqFmt.q8 || (kq_sb(f) && !kq_discrete_unstamped(f))]

//! the reduction width past which the q8 N-column form pairs output rows a subgroup; off until a box's token command proves the pair
var g_q8_n2_min_n = 0xFFFFFFFFu

//! the q8 row-pair form is armed: `g_q8_n2_min_n` sits under the widest reduction
def q8_pair_armed() : bool => g_q8_n2_min_n != 0xFFFFFFFFu

//! the N-column leaves of `fmt` for up to `nb` columns: the q8 stamps the ladder can pick, the pair twins only while armed
def gemv_cls_ensure_n(fmt : int; nb : int64 = 8l) : bool {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format
    if (fmt == int(KqFmt.q8)) {
        let pair = q8_pair_armed()
        var ok = ensure_q8_gemv_n2_cls() && (!pair || ensure_q8_gemv_n2p_cls())
        if (nb > 2l) {
            ok = ok && ensure_q8_gemv_n4_cls() && (!pair || ensure_q8_gemv_n4p_cls())
        }
        if (nb > 4l) {
            ok = ok && ensure_q8_gemv_n8_cls() && (!pair || ensure_q8_gemv_n8p_cls())
        }
        return ok
    }
    var r = false
    if (kq_sb(fmt)) {
        kq_tile_stamp(fmt, GEMV_N_KQ, "gemv") <| $() {
            r = tile_ensure_n_cls() && tile_ensure_n4_cls()
        }
        return r
    }
    kq_tile_stamp(fmt, GEMV_N_B32, "gemv") <| $() {
        r = tile_ensure_n_cls()
    }
    return r
}

//! the q8 stamps share one layout of their own, so the narrowest stamp's set - the one every row count builds - binds them all; a kq leaf shares the family's
def gemv_cls_set_n(fmt : int; bufs : uint64 const[6]; sizes : int64 const[6]; gbits : uint const[6]) : VkDescriptorSet => gemv_cls_seat_n(fmt, whole_seats(bufs, sizes, gbits))

def gemv_cls_seat_n(fmt : int; at : RailBuf const[6]) : VkDescriptorSet => fmt == int(KqFmt.q8) ? seat_q8_gemv_n2_cls(at) : gemv_cls_seat(fmt, at)

let Q8_N_ROT_OWN_UNDER = 2048u   //! under this row width the q8 rotated twin runs at the device's own subgroup width

//! whether the q8 N-column GEMV over rows `n` wide takes its rotated twin: the served set asks, and the rows (`n` quant
//! bytes each) sit a multiple of `GEMV_N_ROT_ROW_STEP` apart - under `Q8_N_ROT_OWN_UNDER` a power of two alone, the one
//! pass of the device's own subgroup
[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#ncol-rotated-walk")]
def q8_gemv_n_rot_wanted(n : uint) : bool {
    return true if (g_gemv_n_rot_any)
    return false if (!vk_gemv_n_rot() || int64(n) < GEMV_N_ROT_MIN_ROW || int64(n) % GEMV_N_ROT_ROW_STEP != 0l)
    return n >= Q8_N_ROT_OWN_UNDER || (n & (n - 1u)) == 0u
}

//! the q8 N-column GEMV takes its row-pair twin: the lever armed, the reduction at least its width, an even output count
def q8_gemv_pair_wanted(pc : GemvArgs) : bool => q8_pair_armed() && pc.n >= g_q8_n2_min_n && pc.d % 2u == 0u

//! the q8 rotated twin for `pc.ncols` columns, false where its pipeline declines: at the device's own subgroup width where
//! the row is short of two steps of the pinned one (`Q8_N_ROT_OWN_UNDER`), else at the pinned width
def private q8_gemv_n_rot_enc(raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GemvArgs; wgs : int64) : bool {
    let own = pc.n < Q8_N_ROT_OWN_UNDER
    if (pc.ncols <= 2u) {
        return false if (!(own ? ensure_q8_gemv_n2o_cls() : ensure_q8_gemv_n2r_cls()))
        if (own) {
            enc_q8_gemv_n2o_cls(raw, h, set_, pc, wgs)
        } else {
            enc_q8_gemv_n2r_cls(raw, h, set_, pc, wgs)
        }
    } elif (pc.ncols <= 4u) {
        return false if (!(own ? ensure_q8_gemv_n4o_cls() : ensure_q8_gemv_n4r_cls()))
        if (own) {
            enc_q8_gemv_n4o_cls(raw, h, set_, pc, wgs)
        } else {
            enc_q8_gemv_n4r_cls(raw, h, set_, pc, wgs)
        }
    } else {
        return false if (!(own ? ensure_q8_gemv_n8o_cls() : ensure_q8_gemv_n8r_cls()))
        if (own) {
            enc_q8_gemv_n8o_cls(raw, h, set_, pc, wgs)
        } else {
            enc_q8_gemv_n8r_cls(raw, h, set_, pc, wgs)
        }
    }
    return true
}

//! the q8 stamp for `pc.ncols` columns: the narrowest that holds them, the row-pair form past `g_q8_n2_min_n` on an even row count
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private q8_gemv_n_enc(raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GemvArgs; wgs : int64) {
    let pair_wanted = q8_gemv_pair_wanted(pc)
    let g2 = (wgs + 1l) / 2l   //! a subgroup a row pair: half the row grid
    if (!pair_wanted && q8_gemv_n_rot_wanted(pc.n)) {   // a q8 quant row is `n` bytes; each twin builds on first use
        return if (q8_gemv_n_rot_enc(raw, h, set_, pc, wgs))
    }
    if (pc.ncols <= 2u) {   //! each pair twin builds on first use, since the lever can move after the family's ensure ran
        if (pair_wanted && ensure_q8_gemv_n2p_cls()) {
            enc_q8_gemv_n2p_cls(raw, h, set_, pc, g2)
        } else {
            enc_q8_gemv_n2_cls(raw, h, set_, pc, wgs)
        }
    } elif (pc.ncols <= 4u) {
        if (pair_wanted && ensure_q8_gemv_n4p_cls()) {
            enc_q8_gemv_n4p_cls(raw, h, set_, pc, g2)
        } else {
            enc_q8_gemv_n4_cls(raw, h, set_, pc, wgs)
        }
    } elif (pair_wanted && ensure_q8_gemv_n8p_cls()) {
        enc_q8_gemv_n8p_cls(raw, h, set_, pc, g2)
    } else {
        enc_q8_gemv_n8_cls(raw, h, set_, pc, wgs)
    }
}

def gemv_cls_enc_n(fmt : int; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; var pc : GemvArgs; wgs : int64) {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's stamp
    if (fmt == int(KqFmt.q8)) {
        q8_gemv_n_enc(raw, h, set_, pc, wgs)
        return
    }
    if (kq_sb(fmt)) {   // a region's rows in groups of KQ_N_RR; the four-column stamps hold half the accumulators
        let gwgs = gemv_wgs(int64(pc.nreg) * ((int64(pc.d) + int64(KQ_N_RR) - 1l) / int64(KQ_N_RR)), pc.lanes_per_row)
        if (gemv_n_rot_wanted(fmt, pc.n)) {   // each twin builds on first use: the served set can move after the family's ensure ran
            let four = pc.ncols <= 4u
            var built = false
            kq_tile_stamp(fmt, GEMV_N_ROT, "gemv") <| $() {
                built = four ? tile_ensure_n4r_cls() : tile_ensure_nr_cls()
                if (built && four) {
                    tile_enc_n4r_cls(raw, h, set_, pc, gwgs)
                } elif (built) {
                    tile_enc_nr_cls(raw, h, set_, pc, gwgs)
                }
            }
            return if (built)
        }
        if (pc.ncols <= 4u) {
            kq_tile_stamp(fmt, GEMV_N_KQ, "gemv") <| $() {
                tile_enc_n4_cls(raw, h, set_, pc, gwgs)
            }
        } else {
            kq_tile_stamp(fmt, GEMV_N_KQ, "gemv") <| $() {
                tile_enc_n_cls(raw, h, set_, pc, gwgs)
            }
        }
        return
    }
    kq_tile_stamp(fmt, GEMV_N_B32, "gemv") <| $() {
        tile_enc_n_cls(raw, h, set_, pc, wgs)
    }
}

[vk_dispatch(name = "kq_gemv_k4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK4 : K4GemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_k4_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK4N : K4GemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K4GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_k4_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK4N4 : K4GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! the routed experts' fused gate and up GEMVs (`gu_shell`) on the Q4_K stacks; the k5, k6, iq4xs, iq3s4, iq2s and nv4 twins share its set layout
[vk_dispatch(name = "kq_gemv_k4_gu_cls", kernel = "run_gu", grid = "wgs", params = "wgs : int64")]
class KqGemvK4Gu : K4GemvT {
    override GU = true

    [spirv_kernel(local_size_x = 256, name = "kq_gemv_k4_gu_cls_spv")]
    def run_gu {
        gu_shell()
    }
}

//! the routed down stack's GEMV over the fused gate-up's hidden rows: the superblock leaf reading a Q8_0 feed, a scale a
//! 32-block (`KqGemvShellT`'s `XB32`), on the plain leaf's family and set
[vk_dispatch(name = "kq_gemv_k4_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK4Xb : K4GemvT {
    override XB32 = true

    [spirv_kernel(local_size_x = 64, name = "kq_gemv_k4_xb_cls_spv")]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_q40_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvQ40 : Q40GemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_q40_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvQ40N : Q40GemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Q40GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_q40_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvQ40N4 : Q40GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq4xs_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4xs : Iq4xsGemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq4xs_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4xsN : Iq4xsGemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq4xsGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_iq4xs_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4xsN4 : Iq4xsGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq3s4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3s4 : Iq4xsGemvT {
    override IQODD = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq3s4_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3s4N : Iq4xsGemvT {
    override IQODD = true
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq4xsGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_iq3s4_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3s4N4 : Iq4xsGemvT {
    override IQODD = true
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq4xs_gu_cls", kernel = "run_gu", family = "kq_gemv_k4_gu_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4xsGu : Iq4xsGemvT {
    override GU = true

    [spirv_kernel(local_size_x = 256, name = "kq_gemv_iq4xs_gu_cls_spv")]
    def run_gu {
        gu_shell()
    }
}

[vk_dispatch(name = "kq_gemv_iq3s4_gu_cls", kernel = "run_gu", family = "kq_gemv_k4_gu_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3s4Gu : Iq4xsGemvT {
    override IQODD = true
    override GU = true

    [spirv_kernel(local_size_x = 256, name = "kq_gemv_iq3s4_gu_cls_spv")]
    def run_gu {
        gu_shell()
    }
}

[vk_dispatch(name = "kq_gemv_iq4xs_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4xsXb : Iq4xsGemvT {
    override XB32 = true

    [spirv_kernel(local_size_x = 64, name = "kq_gemv_iq4xs_xb_cls_spv")]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq3s4_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3s4Xb : Iq4xsGemvT {
    override IQODD = true
    override XB32 = true

    [spirv_kernel(local_size_x = 64, name = "kq_gemv_iq3s4_xb_cls_spv")]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq3s_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3s : Iq3sGemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq3s_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3sN : Iq3sGemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq3sGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_iq3s_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3sN4 : Iq3sGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq3xxs_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3xxs : Iq3xxsGemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq3xxs_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3xxsN : Iq3xxsGemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq3xxsGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_iq3xxs_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3xxsN4 : Iq3xxsGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq4nl_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4nl : Iq4nlGemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq4nl_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4nlN : Iq4nlGemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq4nlGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_iq4nl_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4nlN4 : Iq4nlGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! the nv4 decode GEMV: `Nv4GemvT` on the SWAR nibble decode
[vk_dispatch(name = "kq_gemv_nv4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvNv4 : Nv4GemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_nv4_gu_cls", kernel = "run_gu", family = "kq_gemv_k4_gu_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvNv4Gu : Nv4GemvT {
    override GU = true

    [spirv_kernel(local_size_x = 256, name = "kq_gemv_nv4_gu_cls_spv")]
    def run_gu {
        gu_shell()
    }
}

[vk_dispatch(name = "kq_gemv_nv4_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvNv4Xb : Nv4GemvT {
    override XB32 = true

    [spirv_kernel(local_size_x = 64, name = "kq_gemv_nv4_xb_cls_spv")]
    def run {
        leaf_body()
    }
}

//! its N-column stamp: `Nv4GemvT`
[vk_dispatch(name = "kq_gemv_nv4_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvNv4N : Nv4GemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Nv4GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_nv4_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvNv4N4 : Nv4GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_k3_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK3 : K3GemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_k3_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK3N : K3GemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K3GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_k3_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK3N4 : K3GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}


[vk_dispatch(name = "kq_gemv_k2_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK2 : K2GemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_k2_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK2N : K2GemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_k2_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK2N4 : K2GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ2_0 leaf (`TQ2`): the one-column form
[vk_dispatch(name = "kq_gemv_tq2_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvTq2 : K2GemvT {
    override TQ2 = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ2_0 N leaf
[vk_dispatch(name = "kq_gemv_tq2_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvTq2N : K2GemvT {
    override TQ2 = true
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ2_0 N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_tq2_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvTq2N4 : K2GemvT {
    override TQ2 = true
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ1_0 leaf (`TQ1` over `TQ2`'s scale row and fold): the one-column form
[vk_dispatch(name = "kq_gemv_tq1_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvTq1 : K2GemvT {
    override TQ2 = true
    override TQ1 = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ1_0 N leaf
[vk_dispatch(name = "kq_gemv_tq1_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvTq1N : K2GemvT {
    override TQ2 = true
    override TQ1 = true
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ1_0 N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_tq1_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvTq1N4 : K2GemvT {
    override TQ2 = true
    override TQ1 = true
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}


[vk_dispatch(name = "kq_gemv_k5_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK5 : K5GemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_k5_gu_cls", kernel = "run_gu", family = "kq_gemv_k4_gu_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK5Gu : K5GemvT {
    override GU = true

    [spirv_kernel(local_size_x = 256, name = "kq_gemv_k5_gu_cls_spv")]
    def run_gu {
        gu_shell()
    }
}

[vk_dispatch(name = "kq_gemv_k5_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK5Xb : K5GemvT {
    override XB32 = true

    [spirv_kernel(local_size_x = 64, name = "kq_gemv_k5_xb_cls_spv")]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_k5_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK5N : K5GemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K5GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_k5_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK5N4 : K5GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}


[vk_dispatch(name = "kq_gemv_k6_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK6 : K6GemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_k6_gu_cls", kernel = "run_gu", family = "kq_gemv_k4_gu_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK6Gu : K6GemvT {
    override GU = true

    [spirv_kernel(local_size_x = 256, name = "kq_gemv_k6_gu_cls_spv")]
    def run_gu {
        gu_shell()
    }
}

[vk_dispatch(name = "kq_gemv_k6_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK6Xb : K6GemvT {
    override XB32 = true

    [spirv_kernel(local_size_x = 64, name = "kq_gemv_k6_xb_cls_spv")]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_k6_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK6N : K6GemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K6GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_k6_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK6N4 : K6GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}


[vk_dispatch(name = "kq_gemv_iq2s_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2s : Iq2sGemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq2s_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2sN : Iq2sGemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq2sGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_iq2s_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2sN4 : Iq2sGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq2s_gu_cls", kernel = "run_gu", family = "kq_gemv_k4_gu_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2sGu : Iq2sGemvT {
    override GU = true

    [spirv_kernel(local_size_x = 256, name = "kq_gemv_iq2s_gu_cls_spv")]
    def run_gu {
        gu_shell()
    }
}

[vk_dispatch(name = "kq_gemv_iq2s_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2sXb : Iq2sGemvT {
    override XB32 = true

    [spirv_kernel(local_size_x = 64, name = "kq_gemv_iq2s_xb_cls_spv")]
    def run {
        leaf_body()
    }
}


[vk_dispatch(name = "kq_gemv_iq2xs_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2xs : Iq2xsGemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq2xs_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2xsN : Iq2xsGemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq2xsGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_iq2xs_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2xsN4 : Iq2xsGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}


[vk_dispatch(name = "kq_gemv_iq2xxs_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2xxs : Iq2xxsGemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_gemv_iq2xxs_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2xxsN : Iq2xxsGemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq2xxsGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_iq2xxs_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2xxsN4 : Iq2xxsGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_S leaf: the one-column form
[vk_dispatch(name = "kq_gemv_iq1s_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq1s : Iq1GemvT {
    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_S N leaf
[vk_dispatch(name = "kq_gemv_iq1s_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq1sN : Iq1GemvT {
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_S N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_iq1s_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq1sN4 : Iq1GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_M leaf (`IQ1M`): the one-column form
[vk_dispatch(name = "kq_gemv_iq1m_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq1m : Iq1GemvT {
    override IQ1M = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_M N leaf
[vk_dispatch(name = "kq_gemv_iq1m_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq1mN : Iq1GemvT {
    override IQ1M = true
    override NCOL = true
    override RR = 2

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_M N leaf at four activation columns a dispatch (`NCMAX`)
[vk_dispatch(name = "kq_gemv_iq1m_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq1mN4 : Iq1GemvT {
    override IQ1M = true
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K4GemvT`'s N leaves on the rotated walk (`KROT`): eight columns, then four
[vk_dispatch(name = "kq_gemv_k4_nr_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK4NR : K4GemvT {
    override NCOL = true
    override RR = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `KqGemvK4NR` off `K4GemvT` at four columns
[vk_dispatch(name = "kq_gemv_k4_n4r_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK4N4R : K4GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Q40GemvT`'s N leaves on the rotated walk (`KROT`): eight columns, then four
[vk_dispatch(name = "kq_gemv_q40_nr_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvQ40NR : Q40GemvT {
    override NCOL = true
    override RR = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `KqGemvQ40NR` off `Q40GemvT` at four columns
[vk_dispatch(name = "kq_gemv_q40_n4r_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvQ40N4R : Q40GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq4xsGemvT`'s N leaves on the rotated walk (`KROT`): eight columns, then four
[vk_dispatch(name = "kq_gemv_iq4xs_nr_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4xsNR : Iq4xsGemvT {
    override NCOL = true
    override RR = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `KqGemvIq4xsNR` off `Iq4xsGemvT` at four columns
[vk_dispatch(name = "kq_gemv_iq4xs_n4r_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4xsN4R : Iq4xsGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq4xsGemvT`'s N leaves on the rotated walk (`KROT`): eight columns, then four
[vk_dispatch(name = "kq_gemv_iq3s4_nr_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3s4NR : Iq4xsGemvT {
    override IQODD = true
    override NCOL = true
    override RR = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `KqGemvIq3s4NR` off `Iq4xsGemvT` at four columns
[vk_dispatch(name = "kq_gemv_iq3s4_n4r_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq3s4N4R : Iq4xsGemvT {
    override IQODD = true
    override NCOL = true
    override RR = 2
    override NCMAX = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq4nlGemvT`'s N leaves on the rotated walk (`KROT`): eight columns, then four
[vk_dispatch(name = "kq_gemv_iq4nl_nr_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4nlNR : Iq4nlGemvT {
    override NCOL = true
    override RR = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `KqGemvIq4nlNR` off `Iq4nlGemvT` at four columns
[vk_dispatch(name = "kq_gemv_iq4nl_n4r_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq4nlN4R : Iq4nlGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Nv4GemvT`'s N leaves on the rotated walk (`KROT`): eight columns, then four
[vk_dispatch(name = "kq_gemv_nv4_nr_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvNv4NR : Nv4GemvT {
    override NCOL = true
    override RR = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `KqGemvNv4NR` off `Nv4GemvT` at four columns
[vk_dispatch(name = "kq_gemv_nv4_n4r_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvNv4N4R : Nv4GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s N leaves on the rotated walk (`KROT`): eight columns, then four
[vk_dispatch(name = "kq_gemv_k2_nr_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK2NR : K2GemvT {
    override NCOL = true
    override RR = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `KqGemvK2NR` off `K2GemvT` at four columns
[vk_dispatch(name = "kq_gemv_k2_n4r_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvK2N4R : K2GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ2_0 N leaves on the rotated walk (`KROT`): eight columns, then four
[vk_dispatch(name = "kq_gemv_tq2_nr_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvTq2NR : K2GemvT {
    override TQ2 = true
    override NCOL = true
    override RR = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `KqGemvTq2NR` off `K2GemvT` at four columns
[vk_dispatch(name = "kq_gemv_tq2_n4r_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvTq2N4R : K2GemvT {
    override TQ2 = true
    override NCOL = true
    override RR = 2
    override NCMAX = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq2xsGemvT`'s N leaves on the rotated walk (`KROT`): eight columns, then four
[vk_dispatch(name = "kq_gemv_iq2xs_nr_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2xsNR : Iq2xsGemvT {
    override NCOL = true
    override RR = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `KqGemvIq2xsNR` off `Iq2xsGemvT` at four columns
[vk_dispatch(name = "kq_gemv_iq2xs_n4r_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2xsN4R : Iq2xsGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq2xxsGemvT`'s N leaves on the rotated walk (`KROT`): eight columns, then four
[vk_dispatch(name = "kq_gemv_iq2xxs_nr_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2xxsNR : Iq2xxsGemvT {
    override NCOL = true
    override RR = 2
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `KqGemvIq2xxsNR` off `Iq2xxsGemvT` at four columns
[vk_dispatch(name = "kq_gemv_iq2xxs_n4r_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class KqGemvIq2xxsN4R : Iq2xxsGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4
    override KROT = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_k4_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbK4 : K4GemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_k5_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbK5 : K5GemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_k6_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbK6 : K6GemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_q40_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbQ40 : Q40GemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_iq4xs_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbIq4xs : Iq4xsGemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_k3_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbK3 : K3GemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_iq3s_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbIq3s : Iq3sGemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_iq3xxs_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbIq3xxs : Iq3xxsGemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_iq4nl_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbIq4nl : Iq4nlGemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! the nv4 token-table gather: `Nv4GemvT`'s decode over the table rows
[vk_dispatch(name = "kq_emb_nv4_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbNv4 : Nv4GemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_k2_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbK2 : K2GemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ2_0 token-table gather (`TQ2`)
[vk_dispatch(name = "kq_emb_tq2_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbTq2 : K2GemvT {
    override TQ2 = true
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ1_0 token-table gather (`TQ1` over `TQ2`)
[vk_dispatch(name = "kq_emb_tq1_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbTq1 : K2GemvT {
    override TQ2 = true
    override TQ1 = true
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_iq2s_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbIq2s : Iq2sGemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_iq2xs_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbIq2xs : Iq2xsGemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_iq2xxs_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbIq2xxs : Iq2xxsGemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_S token-table gather
[vk_dispatch(name = "kq_emb_iq1s_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbIq1s : Iq1GemvT {
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_M token-table gather (`IQ1M`)
[vk_dispatch(name = "kq_emb_iq1m_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbIq1m : Iq1GemvT {
    override IQ1M = true
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

[vk_dispatch(name = "kq_emb_iq3s4_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class KqEmbIq3s4 : Iq4xsGemvT {
    override IQODD = true
    override EMB = true

    [spirv_kernel(local_size_x = 64)]
    def run {
        leaf_body()
    }
}

//! the formats the token-table gather has no leaf for: q8 takes `EmbGather`, mx4 tags no table (an expert-only form)
let private EMB_NO_KQ_LEAF = "q8 mx4"

//! a token table in `fmt` gathers on the device: q8 through `EmbGather`, a superblock format through its `KqEmb<Fmt>` leaf, a
//! per-32 format through its `<Fmt>Emb` stamp - any slot `EMB_NO_KQ_LEAF` leaves an arm
[cold_path]
def emb_cls_fmt_ok(fmt : int) : bool {
    return true if (fmt == int(KqFmt.q8))
    return false if (fmt < 0 || fmt >= KQ_FMT_COUNT)
    return find(" {EMB_NO_KQ_LEAF} ", " {kq_fmt_of_slot(fmt)} ") < 0
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def emb_cls_ensure(fmt : int) : bool {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's stamp
    return ensure_emb_gather_cls() if (fmt == int(KqFmt.q8))
    return false if (!emb_cls_fmt_ok(fmt))
    var r = false
    kq_tile_stamp(fmt, EMB_NO_KQ_LEAF, "emb") <| $() {
        r = tile_ensure_cls()
    }
    return r
}

//! the gather's set over a table plane pair `p`: its token ids `ids` (`ids_bytes`, hazard bit `ids_bit`), the host's staged rows
//! `xh` an `EMB_ID_HOST` row copies, and the rows out `y`; one layout serves every superblock leaf, q8 its own
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def emb_cls_set(fmt : int; p : tuple<wq : uint64; ws : uint64; wqb : int64; wsb : int64>; ids : uint64; ids_bytes : int64; ids_bit : uint;
                xh : uint64; xh_bytes : int64; y : uint64; y_bytes : int64; ybit : uint) : VkDescriptorSet
    => emb_cls_seat(fmt, RailBuf(dev = p.wq, bytes = p.wqb), RailBuf(dev = p.ws, bytes = p.wsb), RailBuf(dev = ids, bytes = ids_bytes, bit = ids_bit),
        RailBuf(dev = xh, bytes = xh_bytes), RailBuf(dev = y, bytes = y_bytes, bit = ybit))

[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def emb_cls_seat(fmt : int; wq, ws, ids, xh, y : RailBuf) : VkDescriptorSet {
    return seat_emb_gather_cls(fixed_array(wq, ws, ids, y, xh)) if (fmt == int(KqFmt.q8))
    return seat_b32_emb_cls(fixed_array(wq, ws, ids, ids, xh, y)) if (kq_block32(fmt))
    return seat_kq_emb_cls(fixed_array(wq, ws, ids, ids, xh, y, RailBuf(dev = kq_grid_dev(), bytes = KQ_GRID_BYTES)))
}

//! `npos` rows of `dim` gathered off the table at slab-local block `wblk0` (q8: 32-element blocks, a superblock format: superblocks)
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather")]
def emb_cls_enc(fmt : int; raw : VkCommandBuffer; var h : VkHaz; var set_ : VkDescriptorSet; npos, dim, wblk0 : int64; escale : float) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    if (fmt == int(KqFmt.q8)) {
        var pce = EmbArgs(npos = uint(npos), dim = uint(dim), wblk0 = uint(wblk0), embed_scale = escale)
        enc_emb_gather_cls(raw, h, set_, pce, (npos * dim / 4l + 255l) / 256l)
        return
    }
    var pc = GemvArgs(n = uint(dim), nreg = uint(npos), wblk0 = uint(wblk0), escale = escale)
    let wgs = (npos * (dim / KQ_B32_ELEMS) + 63l) / 64l   //! a thread a 32-block, 64 a workgroup
    kq_tile_stamp(fmt, EMB_NO_KQ_LEAF, "emb") <| $() {
        tile_enc_cls(raw, h, set_, pc, wgs)
    }
}

// ===== the tower chains' q8 GEMM tile: the pick ladder and the grid rule over the q8 batch and cm2 stamps =====

//! the q8 batch tile's workgroups over a (d, rows) GEMM
def vt_gemm_groups(d, rows : int64) : int64 {
    let te = batch_tile_edges(int(KqFmt.q8), d, rows)
    return ((d + te.td - 1l) / te.td) * ((rows + te.tc - 1l) / te.tc)
}

def vt_tile(cm2 : bool; width, rows : int64; fmt : int = int(KqFmt.q8)) : VtTile {
    if (cm2) {
        return VtTile(v = 0, tc = cm2_tile_cols(width, rows), fmt = fmt)
    }
    return VtTile(v = q8_batch_cls_variant(q8_batch_tile_for(width, rows), q8_batch_aligned(width, rows)), tc = 0l, fmt = fmt)
}

def vt_tile_ensure(t : VtTile) : bool => t.tc > 0l ? cm2_cls_ensure(t.fmt, t.tc) : q8_batch_cls_ensure(t.v)

def vt_tile_groups(t : VtTile; width, rows : int64) : int64 => t.tc > 0l ? cm2_tiles_at(width, rows, t.tc) : vt_gemm_groups(width, rows)

//! every class and tile the FastConformer block chain dispatches at `npos` rows, compiled; `cm2` the f16 feed's tiles
def vt_fc_classes_ok(rotary : bool; d, ff, n_head, npos, ww : int64; khr, gemm_khr, cm2 : bool) : bool {
    let hs = n_head > 0l ? d / n_head : 0l
    let hsp = hs <= 64l ? 64l : 128l
    let rel_ok = rotary || ((hs == 64l ? ensure_tower_cn_attn_r64_cls() : ensure_tower_cn_attn_r_cls()) && ensure_tower_rel_sincos_cls())
    let rot_ok = (!rotary || (ensure_tower_rope_tab_cls() && ensure_tower_hpad_b_cls() && ensure_tower_hpad_cls() && ensure_tower_hunpad_cls()
        && ensure_tower_ga_dw_cls() && ensure_tower_ga_dwh_cls() && fa_stamp_ensure(khr, hsp, false, false, false, false, true)))
    if (!rel_ok || !rot_ok || !ensure_tower_ln_cls() || !ensure_tower_clamp_rq_cls() || !ensure_tower_bias_act_cls() || !ensure_tower_post_add_ln_cls()
            || !ensure_tower_glu_sig_cls() || !ensure_tower_cn_dw_cls() || !ensure_tower_pk_dw_cls() || !ensure_tower_hpad16_cls()
            || !ensure_tower_hpad16_b_cls() || !f16_gemm_ensure(gemm_khr) || !ensure_tower_post_add_ln_nb_cls() || !ensure_tower_act_cls()) {
        return false
    }
    return (vt_tile_ensure(vt_tile(cm2, d, npos)) && vt_tile_ensure(vt_tile(cm2, ff, npos)) && vt_tile_ensure(vt_tile(cm2, 2l * d, npos))
        && vt_tile_ensure(vt_tile(cm2, d, rotary ? npos : ww)) && (!cm2 || ensure_tower_clamp_cvt_cls()))
}

//! the rows a GEMM record carries: on the l column the encode's rounded up to the column, else the raw count
[arch(at = "../ARCHITECTURE_GPU_TOWER_VULKAN.md#vk-tower-encode-chains")]
def vt_tile_rows(t : VtTile; rows : int64) : int64 => t.tc == 256l ? round_up(rows, 256l) : rows

//! a tower GEMM tile's set: the q8 planes, the schedule meta, the feed the tile reads - the halves at `xh` on the cm2 tile,
//! else the Q8_0 quants and scales at `xq` / `xs` over `xq_elems` - its hazard bit, and the output
def vt_tile_cls_set(t : VtTile; wq, ws : uint64; wqb, wsb : int64; meta : uint64; meta_bytes : int64; xh : uint64; xh_bytes : int64;
                    xq, xs : uint64; xq_elems : int64; xbit : uint; y : uint64; y_bytes : int64; ybit : uint) : VkDescriptorSet {
    if (t.tc > 0l) {
        return cm2_cls_set(t.fmt, t.tc, fixed_array(wq, ws, meta, xh, y), fixed_array(wqb, wsb, meta_bytes, xh_bytes, y_bytes),
            fixed_array(0u, 0u, 0u, xbit, ybit))
    }
    return q8_batch_cls_set(t.v, fixed_array(wq, ws, meta, xq, xs, y), fixed_array(wqb, wsb, meta_bytes, xq_elems, xq_elems / kq_elems(KqFmt.q8) * 4l, y_bytes),
        fixed_array(0u, 0u, 0u, xbit, xbit, ybit))
}

def vt_tile_enc(raw : VkCommandBuffer; var h : VkHaz; t : VtTile; var s : VkDescriptorSet; var pc : BatchArgs; groups : int64) {
    if (t.tc > 0l) {
        cm2_cls_enc(t.fmt, t.tc, raw, h, s, pc, groups)
    } else {
        q8_batch_cls_enc(t.v, raw, h, s, pc, groups)
    }
}

//! a GEMM input's feed off its f32 rows: the clamp + halfword store on the cm2 feed, the clamp + Q8_0 requant on the mul_mm tiles
def vt_feed_enc(raw : VkCommandBuffer; var h : VkHaz; cm2 : bool; var s_rq : VkDescriptorSet; var pc_rq : RqArgs; nelem : int64) {
    if (cm2) {
        var pc = GkClampArgs(nelem = uint(nelem), lo = pc_rq.lo, hi = pc_rq.hi, scale = 1.0)
        enc_tower_clamp_cvt_cls(raw, h, s_rq, pc, (nelem / 4l + 255l) / 256l)
    } else {
        enc_tower_clamp_rq_cls(raw, h, s_rq, pc_rq, rq_wgs(false, nelem))
    }
}

//! the 1-D conv's im2col on the template both homes stamp: the f32 columns, the f32 tile's feed
[vk_dispatch(name = "tts_im2col_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsIm2col : GkIm2col1d {
    [spirv_kernel(local_size_x = 256, name = "tts_im2col_cls_spv")]
    def run {
        im2col1d_body()
    }
}

//! ... the columns as halves, the f16 tile's feed (the decoder's and generator's convs, the whisper-class stem)
[vk_dispatch(name = "tts_im2col16_cls", kernel = "run", grid = "total/1024", params = "total : int64")]
class TtsIm2col16 : GkIm2col1d {
    override HALF = true

    [spirv_kernel(local_size_x = 256, name = "tts_im2col16_cls_spv")]
    def run {
        im2col1d_body()
    }
}

//! one LSTM direction in one workgroup, on the template both discrete homes stamp (`TtsLstmDirT`)
[vk_dispatch(name = "tts_lstm_dir_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TtsLstmDir : TtsLstmDirT {
    [spirv_kernel(local_size_x = 1024)]
    def run {
        lstm_dir_body()
    }
}

//! ... the recurrence read from its stored Q8_0 plane (`TtsLstmDirT`)
[vk_dispatch(name = "tts_lstm_dir_q8_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TtsLstmDirQ8 : TtsLstmDirT {
    override WQ8 = true

    [spirv_kernel(local_size_x = 1024)]
    def run {
        lstm_dir_body()
    }
}

//! o [rows][width] = cat(x, res, f0, nd) - the CPU `concat_rows`
[vk_dispatch(name = "tts_concat_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsConcat : GkConcat {
    [spirv_kernel(local_size_x = 256)]
    def run {
        concat_body()
    }
}

//! the duration sigmoid sums - the CPU `styletts2_durations`' raw durations
[vk_dispatch(name = "tts_sigsum_cls", kernel = "run", grid = "t/256", params = "t : int64")]
class TtsSigSum : GkSigSum {
    [spirv_kernel(local_size_x = 256)]
    def run {
        sigsum_body()
    }
}

//! the instance norm's column statistics, on the templates both discrete homes stamp (`TtsColPartT`, `TtsColReduceT`)
[vk_dispatch(name = "tts_colpart_sum_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TtsColPartSum : TtsColPartT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        colpart_body()
    }
}

[vk_dispatch(name = "tts_colpart_sq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TtsColPartSq : TtsColPartT {
    override SQ = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        colpart_body()
    }
}

[vk_dispatch(name = "tts_colreduce_mean_cls", kernel = "run", grid = "c/256", params = "c : int64")]
class TtsColReduceMean : TtsColReduceT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        colreduce_body()
    }
}

[vk_dispatch(name = "tts_colreduce_sq_cls", kernel = "run", grid = "c/256", params = "c : int64")]
class TtsColReduceSq : TtsColReduceT {
    override SQ = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        colreduce_body()
    }
}

//! AdaIN then LeakyReLU(0.2) / Snake
[vk_dispatch(name = "tts_adain_leaky_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsAdainLeaky : GkAdain {
    [spirv_kernel(local_size_x = 256)]
    def run {
        adain_body()
    }
}

[vk_dispatch(name = "tts_adain_snake_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsAdainSnake : GkAdain {
    override SNAKE = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        adain_body()
    }
}

//! the depthwise transposed pool on rows: y [t_out][c] gathers the rows of x [t_in][c] its taps reach - the CPU
//! `conv1d_rows_transposed_depthwise`
[vk_dispatch(name = "tts_pool_dw_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsPoolDw : GkDwConvRows {
    [spirv_kernel(local_size_x = 256)]
    def run {
        dw_conv_rows_body()
    }
}

//! the residual join's add-and-scale, in place where o is a
[vk_dispatch(name = "tts_add_scale_cls", kernel = "run", grid = "nelem/256", params = "nelem : int64")]
class TtsAddScale : GkAddScale {
    [spirv_kernel(local_size_x = 256)]
    def run {
        add_scale_body()
    }
}

//! o = (zero ? 0 : o) + scale * y over nelem elements - the generator stage's averaged residual-block sum
[vk_dispatch(name = "tts_axpy_cls", kernel = "run", grid = "nelem/256", params = "nelem : int64")]
class TtsAxpy : GkAxpy {
    [spirv_kernel(local_size_x = 256)]
    def run {
        axpy_body()
    }
}

//! the low-rate phase increments on either resample law
[vk_dispatch(name = "tts_src_low_torch_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsSrcLowTorch : GkSrcLow {
    override TORCH = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        src_low_body()
    }
}

[vk_dispatch(name = "tts_src_low_onnx_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsSrcLowOnnx : GkSrcLow {
    [spirv_kernel(local_size_x = 256)]
    def run {
        src_low_body()
    }
}

//! the phase per frame on the torch law, wgs = 1; `precise` keeps the two-float sum's compensation
[vk_dispatch(name = "tts_src_cumsum_torch_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TtsSrcCumsumTorch : GkSrcCumsum {
    override TORCH = true

    [spirv_kernel(local_size_x = 256, precise = true)]
    def run {
        src_cumsum_body()
    }
}

[vk_dispatch(name = "tts_src_cumsum_onnx_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TtsSrcCumsumOnnx : GkSrcCumsum {
    [spirv_kernel(local_size_x = 256, precise = true)]
    def run {
        src_cumsum_body()
    }
}

//! the source's own noise draw
[vk_dispatch(name = "tts_src_noise_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsSrcNoise : GkSrcNoise {
    [spirv_kernel(local_size_x = 256)]
    def run {
        src_noise_body()
    }
}

//! the mixed source signal on either resample law; `precise` keeps `tts_sin_big`'s four-piece reduction and the mix's
//! operation order - a driver's inexact algebra (Mesa's NIR) folds the pieces into one 2 pi and lands 0.02 rad off at 7e5
[vk_dispatch(name = "tts_src_sines_torch_cls", kernel = "run", grid = "n/256", params = "n : int64")]
class TtsSrcSinesTorch : GkSrcSines {
    override TORCH = true

    [spirv_kernel(local_size_x = 256, precise = true)]
    def run {
        src_sines_body()
    }
}

[vk_dispatch(name = "tts_src_sines_onnx_cls", kernel = "run", grid = "n/256", params = "n : int64")]
class TtsSrcSinesOnnx : GkSrcSines {
    [spirv_kernel(local_size_x = 256, precise = true)]
    def run {
        src_sines_body()
    }
}

//! the STFT on the reflect pad law
[vk_dispatch(name = "tts_stft_reflect_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsStftReflect : GkStft {
    override REFLECT = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        stft_body()
    }
}

[vk_dispatch(name = "tts_stft_edge_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsStftEdge : GkStft {
    [spirv_kernel(local_size_x = 256)]
    def run {
        stft_body()
    }
}

//! the inverse STFT from conv_post's rows
[vk_dispatch(name = "tts_istft_cls", kernel = "run", grid = "n/256", params = "n : int64")]
class TtsIstft : GkIstft {
    [spirv_kernel(local_size_x = 256)]
    def run {
        istft_body()
    }
}

[vk_dispatch(name = "tts_pk_rows_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsPkRows : GkPkRows {
    [spirv_kernel(local_size_x = 256)]
    def run {
        pk_rows_body()
    }
}

[vk_dispatch(name = "tts_pk_rows_elu_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsPkRowsElu : GkPkRows {
    override ELU = true

    [spirv_kernel(local_size_x = 256)]
    def run {
        pk_rows_body()
    }
}

//! x [rows][d] *= the scale row at boff in place - a transformer layer's per-channel layer scale (the CPU
//! `layer_scale_rows`) on the bias stamp's row-broadcast shell: four elements an invocation, d a 4-multiple, `act` unread
[vk_dispatch(name = "tts_pk_row_scale_cls", kernel = "run", grid = "nelem/1024", params = "nelem : int64")]
class TtsPkRowScale : GkBiasAct {
    override SCALE = true

    [spirv_kernel(local_size_x = 256, name = "tts_pk_row_scale_cls_spv")]
    def run {
        bias_act_body()
    }
}

//! the Pocket chains' causal cached attention row - off `WgReduceBase` onto the template both homes stamp (`GkPkAttn`, which
//! derives the same reductions through `GkWgReduce`)
[vk_dispatch(name = "tts_pk_attn_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class TtsPkAttn : GkPkAttn {
    [spirv_kernel(local_size_x = 256)]
    def run {
        pk_attn_body()
    }
}

//! a transposed conv's overlap-add over its lift rows, on the template both discrete homes stamp (`TtsFoldT`)
[vk_dispatch(name = "tts_fold_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class TtsFold : TtsFoldT {
    [spirv_kernel(local_size_x = 256)]
    def run {
        fold_body()
    }
}

//! the Pocket frame's row GEMV over the slab's f32 rows, on the template both discrete homes stamp (`TtsPkGemvF32T`)
[ |> template_struct_instance]
class template TtsPkGemvT : TtsPkGemvF32T {
    [spirv_kernel(local_size_x = 128)]
    def run {
        pk_gemv_body(gl_WorkGroupID.x, gl_LocalInvocationID.x)
    }
}

[vk_dispatch(name = "tts_pk_gemv_dot_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvDot : TtsPkGemvT {}

[vk_dispatch(name = "tts_pk_gemv_ln_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvLnSilu : TtsPkGemvT {
    override NORM_MOD_IN = true
    override MOD_IN = true
    override EPI = 1
}

[vk_dispatch(name = "tts_pk_gemv_gate_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvGate : TtsPkGemvT {
    override MOD_IN = true
    override EPI = 2
}

[vk_dispatch(name = "tts_pk_gemv_add_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvAddSilu : TtsPkGemvT {
    override AUX_IN = true
    override EPI = 3
}

[vk_dispatch(name = "tts_pk_gemv_tail_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvTail : TtsPkGemvT {
    override NORM_MOD_IN = true
    override MOD_IN = true
    override AUX_IN = true
    override TAIL = true
    override EPI = 4
}

[vk_dispatch(name = "tts_pk_gemv_ln_qkv_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvLnQkv : TtsPkGemvT {
    override NORM_IN = true
    override ROPE_STORE = true
    override EPI = 5
}

[vk_dispatch(name = "tts_pk_gemv_add_scale_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvAddScale : TtsPkGemvT {
    override AUX_IN = true
    override EPI = 6
}

[vk_dispatch(name = "tts_pk_gemv_add_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvAdd : TtsPkGemvT {
    override EPI = 7
}

[vk_dispatch(name = "tts_pk_gemv_ln_gelu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvLnGelu : TtsPkGemvT {
    override NORM_IN = true
    override EPI = 8
}

//! the Pocket frame's row GEMV over weight rows read as the file holds them, on the template both discrete homes stamp (`TtsPkGemvStoredT`)
[ |> template_struct_instance]
class template TtsPkGemvStT : TtsPkGemvStoredT {
    [spirv_kernel(local_size_x = 128)]
    def run {
        pk_gemv_body(gl_WorkGroupID.x, gl_LocalInvocationID.x)
    }
}

//! `TtsPkGemvStoredT` over Q8_0 rows: the plain dot
[vk_dispatch(name = "q8_tts_pkst_dot_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStDotQ8 : TtsPkGemvStT {
    override WFMT = 1
}

//! `TtsPkGemvStoredT` over Q4_K rows: the plain dot
[vk_dispatch(name = "kq_tts_pkst_k4_dot_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStDotK4 : TtsPkGemvStT {
    override WFMT = 2
}

//! `TtsPkGemvStoredT` over Q5_K rows: the plain dot
[vk_dispatch(name = "kq_tts_pkst_k5_dot_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStDotK5 : TtsPkGemvStT {
    override WFMT = 3
}

//! `TtsPkGemvStoredT` over Q6_K rows: the plain dot
[vk_dispatch(name = "kq_tts_pkst_k6_dot_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStDotK6 : TtsPkGemvStT {
    override WFMT = 4
}

//! `TtsPkGemvStoredT` over half-float rows: the plain dot
[vk_dispatch(name = "f16_tts_pkst_dot_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStDotF16 : TtsPkGemvStT {
    override WFMT = 5
}

//! `TtsPkGemvStoredT` over Q8_0 rows: the normed, modulated input and the SiLU
[vk_dispatch(name = "q8_tts_pkst_ln_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnSiluQ8 : TtsPkGemvStT {
    override WFMT = 1
    override NORM_MOD_IN = true
    override MOD_IN = true
    override EPI = 1
}

//! `TtsPkGemvStoredT` over Q4_K rows: the normed, modulated input and the SiLU
[vk_dispatch(name = "kq_tts_pkst_k4_ln_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnSiluK4 : TtsPkGemvStT {
    override WFMT = 2
    override NORM_MOD_IN = true
    override MOD_IN = true
    override EPI = 1
}

//! `TtsPkGemvStoredT` over Q5_K rows: the normed, modulated input and the SiLU
[vk_dispatch(name = "kq_tts_pkst_k5_ln_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnSiluK5 : TtsPkGemvStT {
    override WFMT = 3
    override NORM_MOD_IN = true
    override MOD_IN = true
    override EPI = 1
}

//! `TtsPkGemvStoredT` over Q6_K rows: the normed, modulated input and the SiLU
[vk_dispatch(name = "kq_tts_pkst_k6_ln_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnSiluK6 : TtsPkGemvStT {
    override WFMT = 4
    override NORM_MOD_IN = true
    override MOD_IN = true
    override EPI = 1
}

//! `TtsPkGemvStoredT` over half-float rows: the normed, modulated input and the SiLU
[vk_dispatch(name = "f16_tts_pkst_ln_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnSiluF16 : TtsPkGemvStT {
    override WFMT = 5
    override NORM_MOD_IN = true
    override MOD_IN = true
    override EPI = 1
}

//! `TtsPkGemvStoredT` over Q8_0 rows: the gated residual
[vk_dispatch(name = "q8_tts_pkst_gate_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStGateQ8 : TtsPkGemvStT {
    override WFMT = 1
    override MOD_IN = true
    override EPI = 2
}

//! `TtsPkGemvStoredT` over Q4_K rows: the gated residual
[vk_dispatch(name = "kq_tts_pkst_k4_gate_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStGateK4 : TtsPkGemvStT {
    override WFMT = 2
    override MOD_IN = true
    override EPI = 2
}

//! `TtsPkGemvStoredT` over Q5_K rows: the gated residual
[vk_dispatch(name = "kq_tts_pkst_k5_gate_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStGateK5 : TtsPkGemvStT {
    override WFMT = 3
    override MOD_IN = true
    override EPI = 2
}

//! `TtsPkGemvStoredT` over Q6_K rows: the gated residual
[vk_dispatch(name = "kq_tts_pkst_k6_gate_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStGateK6 : TtsPkGemvStT {
    override WFMT = 4
    override MOD_IN = true
    override EPI = 2
}

//! `TtsPkGemvStoredT` over half-float rows: the gated residual
[vk_dispatch(name = "f16_tts_pkst_gate_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStGateF16 : TtsPkGemvStT {
    override WFMT = 5
    override MOD_IN = true
    override EPI = 2
}

//! `TtsPkGemvStoredT` over Q8_0 rows: the add and the SiLU
[vk_dispatch(name = "q8_tts_pkst_add_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddSiluQ8 : TtsPkGemvStT {
    override WFMT = 1
    override AUX_IN = true
    override EPI = 3
}

//! `TtsPkGemvStoredT` over Q4_K rows: the add and the SiLU
[vk_dispatch(name = "kq_tts_pkst_k4_add_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddSiluK4 : TtsPkGemvStT {
    override WFMT = 2
    override AUX_IN = true
    override EPI = 3
}

//! `TtsPkGemvStoredT` over Q5_K rows: the add and the SiLU
[vk_dispatch(name = "kq_tts_pkst_k5_add_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddSiluK5 : TtsPkGemvStT {
    override WFMT = 3
    override AUX_IN = true
    override EPI = 3
}

//! `TtsPkGemvStoredT` over Q6_K rows: the add and the SiLU
[vk_dispatch(name = "kq_tts_pkst_k6_add_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddSiluK6 : TtsPkGemvStT {
    override WFMT = 4
    override AUX_IN = true
    override EPI = 3
}

//! `TtsPkGemvStoredT` over half-float rows: the add and the SiLU
[vk_dispatch(name = "f16_tts_pkst_add_silu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddSiluF16 : TtsPkGemvStT {
    override WFMT = 5
    override AUX_IN = true
    override EPI = 3
}

//! `TtsPkGemvStoredT` over Q8_0 rows: the frame tail
[vk_dispatch(name = "q8_tts_pkst_tail_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStTailQ8 : TtsPkGemvStT {
    override WFMT = 1
    override NORM_MOD_IN = true
    override MOD_IN = true
    override AUX_IN = true
    override TAIL = true
    override EPI = 4
}

//! `TtsPkGemvStoredT` over Q4_K rows: the frame tail
[vk_dispatch(name = "kq_tts_pkst_k4_tail_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStTailK4 : TtsPkGemvStT {
    override WFMT = 2
    override NORM_MOD_IN = true
    override MOD_IN = true
    override AUX_IN = true
    override TAIL = true
    override EPI = 4
}

//! `TtsPkGemvStoredT` over Q5_K rows: the frame tail
[vk_dispatch(name = "kq_tts_pkst_k5_tail_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStTailK5 : TtsPkGemvStT {
    override WFMT = 3
    override NORM_MOD_IN = true
    override MOD_IN = true
    override AUX_IN = true
    override TAIL = true
    override EPI = 4
}

//! `TtsPkGemvStoredT` over Q6_K rows: the frame tail
[vk_dispatch(name = "kq_tts_pkst_k6_tail_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStTailK6 : TtsPkGemvStT {
    override WFMT = 4
    override NORM_MOD_IN = true
    override MOD_IN = true
    override AUX_IN = true
    override TAIL = true
    override EPI = 4
}

//! `TtsPkGemvStoredT` over half-float rows: the frame tail
[vk_dispatch(name = "f16_tts_pkst_tail_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStTailF16 : TtsPkGemvStT {
    override WFMT = 5
    override NORM_MOD_IN = true
    override MOD_IN = true
    override AUX_IN = true
    override TAIL = true
    override EPI = 4
}

//! `TtsPkGemvStoredT` over Q8_0 rows: the normed qkv row, roped and stored
[vk_dispatch(name = "q8_tts_pkst_ln_qkv_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnQkvQ8 : TtsPkGemvStT {
    override WFMT = 1
    override NORM_IN = true
    override ROPE_STORE = true
    override EPI = 5
}

//! `TtsPkGemvStoredT` over Q4_K rows: the normed qkv row, roped and stored
[vk_dispatch(name = "kq_tts_pkst_k4_ln_qkv_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnQkvK4 : TtsPkGemvStT {
    override WFMT = 2
    override NORM_IN = true
    override ROPE_STORE = true
    override EPI = 5
}

//! `TtsPkGemvStoredT` over Q5_K rows: the normed qkv row, roped and stored
[vk_dispatch(name = "kq_tts_pkst_k5_ln_qkv_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnQkvK5 : TtsPkGemvStT {
    override WFMT = 3
    override NORM_IN = true
    override ROPE_STORE = true
    override EPI = 5
}

//! `TtsPkGemvStoredT` over Q6_K rows: the normed qkv row, roped and stored
[vk_dispatch(name = "kq_tts_pkst_k6_ln_qkv_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnQkvK6 : TtsPkGemvStT {
    override WFMT = 4
    override NORM_IN = true
    override ROPE_STORE = true
    override EPI = 5
}

//! `TtsPkGemvStoredT` over half-float rows: the normed qkv row, roped and stored
[vk_dispatch(name = "f16_tts_pkst_ln_qkv_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnQkvF16 : TtsPkGemvStT {
    override WFMT = 5
    override NORM_IN = true
    override ROPE_STORE = true
    override EPI = 5
}

//! `TtsPkGemvStoredT` over Q8_0 rows: the scaled residual add
[vk_dispatch(name = "q8_tts_pkst_add_scale_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddScaleQ8 : TtsPkGemvStT {
    override WFMT = 1
    override AUX_IN = true
    override EPI = 6
}

//! `TtsPkGemvStoredT` over Q4_K rows: the scaled residual add
[vk_dispatch(name = "kq_tts_pkst_k4_add_scale_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddScaleK4 : TtsPkGemvStT {
    override WFMT = 2
    override AUX_IN = true
    override EPI = 6
}

//! `TtsPkGemvStoredT` over Q5_K rows: the scaled residual add
[vk_dispatch(name = "kq_tts_pkst_k5_add_scale_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddScaleK5 : TtsPkGemvStT {
    override WFMT = 3
    override AUX_IN = true
    override EPI = 6
}

//! `TtsPkGemvStoredT` over Q6_K rows: the scaled residual add
[vk_dispatch(name = "kq_tts_pkst_k6_add_scale_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddScaleK6 : TtsPkGemvStT {
    override WFMT = 4
    override AUX_IN = true
    override EPI = 6
}

//! `TtsPkGemvStoredT` over half-float rows: the scaled residual add
[vk_dispatch(name = "f16_tts_pkst_add_scale_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddScaleF16 : TtsPkGemvStT {
    override WFMT = 5
    override AUX_IN = true
    override EPI = 6
}

//! `TtsPkGemvStoredT` over Q8_0 rows: the residual add
[vk_dispatch(name = "q8_tts_pkst_add_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddQ8 : TtsPkGemvStT {
    override WFMT = 1
    override EPI = 7
}

//! `TtsPkGemvStoredT` over Q4_K rows: the residual add
[vk_dispatch(name = "kq_tts_pkst_k4_add_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddK4 : TtsPkGemvStT {
    override WFMT = 2
    override EPI = 7
}

//! `TtsPkGemvStoredT` over Q5_K rows: the residual add
[vk_dispatch(name = "kq_tts_pkst_k5_add_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddK5 : TtsPkGemvStT {
    override WFMT = 3
    override EPI = 7
}

//! `TtsPkGemvStoredT` over Q6_K rows: the residual add
[vk_dispatch(name = "kq_tts_pkst_k6_add_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddK6 : TtsPkGemvStT {
    override WFMT = 4
    override EPI = 7
}

//! `TtsPkGemvStoredT` over half-float rows: the residual add
[vk_dispatch(name = "f16_tts_pkst_add_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStAddF16 : TtsPkGemvStT {
    override WFMT = 5
    override EPI = 7
}

//! `TtsPkGemvStoredT` over Q8_0 rows: the normed input and the GELU
[vk_dispatch(name = "q8_tts_pkst_ln_gelu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnGeluQ8 : TtsPkGemvStT {
    override WFMT = 1
    override NORM_IN = true
    override EPI = 8
}

//! `TtsPkGemvStoredT` over Q4_K rows: the normed input and the GELU
[vk_dispatch(name = "kq_tts_pkst_k4_ln_gelu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnGeluK4 : TtsPkGemvStT {
    override WFMT = 2
    override NORM_IN = true
    override EPI = 8
}

//! `TtsPkGemvStoredT` over Q5_K rows: the normed input and the GELU
[vk_dispatch(name = "kq_tts_pkst_k5_ln_gelu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnGeluK5 : TtsPkGemvStT {
    override WFMT = 3
    override NORM_IN = true
    override EPI = 8
}

//! `TtsPkGemvStoredT` over Q6_K rows: the normed input and the GELU
[vk_dispatch(name = "kq_tts_pkst_k6_ln_gelu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnGeluK6 : TtsPkGemvStT {
    override WFMT = 4
    override NORM_IN = true
    override EPI = 8
}

//! `TtsPkGemvStoredT` over half-float rows: the normed input and the GELU
[vk_dispatch(name = "f16_tts_pkst_ln_gelu_cls", kernel = "run", grid = "nout/4", params = "nout : int64")]
class TtsPkGemvStLnGeluF16 : TtsPkGemvStT {
    override WFMT = 5
    override NORM_IN = true
    override EPI = 8
}

//! the Pocket chains' adjacent-pair rope over the q and k spans, the tables in a slab or the voice slot (cos_t and sin_t bind one buffer)
[vk_dispatch(name = "tts_pk_rope_cls", kernel = "run", grid = "pairs/256", params = "pairs : int64")]
class TtsPkRope : GkRopeTab {
    [spirv_kernel(local_size_x = 256)]
    def run {
        rope_tab_body()
    }
}

// ===== the short window's split-K knee race (ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split): synthetic planes of the raced format, no model =====

//! a width's synthetic planes: a ring of hashed weight copies (`d` x K) in the raced format, a full tile's f16 activation rows, an output for
//! each role of a step, the split's one partial-plane scratch, and the one-region schedule of each row count and split count
struct private KneeSite {
    fmt : KqFmt
    wq, ws : array<uint64>
    xf, part : uint64
    ys : uint64[2]
    wq_bytes, ws_bytes, xf_bytes, y_bytes, part_bytes : int64
    sched : uint64[2][8]
    sched_bytes : int64[8]
    steps : int[2]                  //!< how many a timed run takes, of one role and of two
}

//! a plane's hashed quants, `bytes` of them; the widest plane outgrows the staging buffer
def private knee_weights(bytes : int64) : uint64 {
    let dev = make_device_buf(bytes)
    for (part in range64((bytes + STAGING_BYTES - 1l) / STAGING_BYTES)) {
        let at = part * STAGING_BYTES
        let fits = min(bytes - at, STAGING_BYTES)
        var words = unsafe(reinterpret<uint?>(g_gpu.staging.mapped))
        for (i in range64(fits / 4l)) {
            unsafe(words[i]) = knee_q8_word(uint(at / 4l + i), 0u)
        }
        staged_upload(dev, at, fits)
    }
    return dev
}

//! `copies` of the plane `first` holds, itself the first; the card makes the others - an address each defeats the cache
def private knee_ring(first : uint64; bytes : int64; copies : int) : array<uint64> {
    var ring <- [first]
    ring |> reserve(copies)
    for (_c in range(1, copies)) {
        ring |> push(make_device_buf(bytes))
    }
    cmd_one_shot() $(raw; var _h) {
        cmd_full_barrier(raw)   // the copies read what an upload submitted before them wrote
        for (to in ring) {
            cmd_copy_whole(raw, first, to, bytes) if (to != first)
        }
        cmd_full_barrier(raw)
    }
    return <- ring
}

def private knee_site(f : KqFmt; d, n : int64) : KneeSite {
    let rb = dev_rows_bytes(f, n, d)
    var st = KneeSite(fmt = f, wq_bytes = rb.q, ws_bytes = rb.s, xf_bytes = KNEE_S_MOST * n * 2l, y_bytes = KNEE_S_MOST * d * 4l,
        part_bytes = 8l * KNEE_S_MOST * d * 4l)
    let copies = int(max(2l, KNEE_DISCRETE_RING_BYTES / (rb.q + rb.s) + 1l))
    st.wq <- knee_ring(knee_weights(st.wq_bytes), st.wq_bytes, copies)
    let scales = make_staged_buf(st.ws_bytes) $(var words) {
        for (i in range64(st.ws_bytes / 4l)) {
            unsafe(words[i]) = KNEE_Q8_SCALE_WORD
        }
    }
    st.ws <- knee_ring(scales, st.ws_bytes, copies)
    st.xf = make_staged_buf(st.xf_bytes) $(var words) {
        for (i in range64(st.xf_bytes / 4l)) {
            unsafe(words[i]) = knee_xf_word(uint(i))
        }
    }
    for (i in range(2)) {
        st.ys[i] = make_device_buf(st.y_bytes)
    }
    st.part = make_device_buf(st.part_bytes)
    let groups = knee_short_tiles(d)
    for (si in range(8)) {
        let nsk = int64(si) + 1l
        st.sched_bytes[si] = (4l + groups * nsk) * 4l
        for (ri, rows in range(2), KNEE_S_ROWS) {
            st.sched[ri][si] = make_staged_buf(st.sched_bytes[si]) $(var words) {
                var cur = 4l
                batch_sched_map(words, cur, 0l, 0l, rows, groups * nsk)
            }
        }
    }
    for (together in [1, 2]) {
        var sets : table<int; VkDescriptorSet>
        var raw = knee_whole_cmd(st, sets, d, n, together, range(KNEE_STEPS_FEWEST))
        st.steps[together - 1] = knee_steps_of($ { submit_wait(raw); })
        free_transient_cmd(raw)
        sets |> clear()
    }
    return <- st
}

def private knee_site_release(var st : KneeSite) {
    for (b in st.wq) {
        destroy_device_buf(b)
    }
    for (b in st.ws) {
        destroy_device_buf(b)
    }
    for (b in st.ys) {
        destroy_device_buf(b)
    }
    for (of_rows in st.sched) {
        for (b in of_rows) {
            destroy_device_buf(b)
        }
    }
    destroy_device_buf(st.xf)
    destroy_device_buf(st.part)
    delete st
}

//! one arm's steps of `rec` recorded once: a submit a timed run. The race frees it (`free_transient_cmd`)
def private knee_arm_cmd(rec : block<(raw : VkCommandBuffer) : void>) : VkCommandBuffer {
    var raw = alloc_transient_cmd()
    record_cmd(raw, false) $(r; var _h) {
        invoke(rec, r)
    }
    return raw
}

//! the cm2 s column's set over copy `c` of the ring into output `y` with the schedule of a row count and a split count
def private knee_set(st : KneeSite; c, ri, si : int; y : uint64; y_bytes : int64; ybit : uint) : VkDescriptorSet {
    return cm2_cls_set(int(st.fmt), 32l, fixed_array(st.wq[c], st.ws[c], st.sched[ri][si], st.xf, y),
        fixed_array(st.wq_bytes, st.ws_bytes, st.sched_bytes[si], st.xf_bytes, y_bytes), fixed_array(1u, 2u, 0u, 4u, ybit))
}

//! the copy of the ring and the row count role `j` of step `i` reads. Q8_0's knee serves windows of their own rows and padded ones;
//! another format's padded alone
def private knee_turn(st : KneeSite; i, j, together : int) : tuple<c : int; ri : int> =>
    (c = (together * i + j) % length(st.wq), ri = st.fmt == KqFmt.q8 ? i & 1 : 1)

//! the whole arm's `steps` recorded: each role on the s column, into an output of its own
def private knee_whole_cmd(st : KneeSite; var sets : table<int; VkDescriptorSet>; d, n : int64; together : int; steps : range) : VkCommandBuffer {
    for (i in steps) {
        for (j in range(together)) {
            let at = knee_turn(st, i, j, together)
            if (!key_exists(sets, at.c * 4 + at.ri * 2 + j)) {
                sets[at.c * 4 + at.ri * 2 + j] = knee_set(st, at.c, at.ri, 0, st.ys[j], st.y_bytes, 16u << uint(j))
            }
        }
    }
    return knee_arm_cmd() $(raw) {
        var h : VkHaz
        for (i in steps) {
            for (j in range(together)) {
                let at = knee_turn(st, i, j, together)
                var set = sets[at.c * 4 + at.ri * 2 + j]
                var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u, ksplit = 0u)
                cm2_cls_enc(int(st.fmt), 32l, raw, h, set, pc, knee_short_tiles(d))
            }
        }
    }
}

//! ... the split arm's at `nsk` chunks: through the one partial-plane scratch and a reduce for each, the way a window's split roles serialize on it
def private knee_split_cmd(st : KneeSite; var sets : table<int; VkDescriptorSet>; var red : array<VkDescriptorSet>; d, n, nsk : int64; together : int;
                           steps : range) : VkCommandBuffer {
    for (i in steps) {
        for (j in range(together)) {
            let at = knee_turn(st, i, j, together)
            if (!key_exists(sets, at.c * 2 + at.ri)) {
                sets[at.c * 2 + at.ri] = knee_set(st, at.c, at.ri, int(nsk) - 1, st.part, st.part_bytes, 256u)
            }
        }
    }
    return knee_arm_cmd() $(raw) {
        var h : VkHaz
        for (i in steps) {
            for (j in range(together)) {
                let at = knee_turn(st, i, j, together)
                var set = sets[at.c * 2 + at.ri]
                var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u, ksplit = uint(cm2_chunk(n, nsk)))
                cm2_cls_enc(int(st.fmt), 32l, raw, h, set, pc, knee_short_tiles(d) * nsk)
                splitk_reduce_enc(raw, h, red[j], KNEE_S_ROWS[at.ri] * d, nsk)
            }
        }
    }
}

//! One width's times at `nsk` chunks: a step is one role, or two a window issues together (gate beside up), each with a copy of the
//! ring for its weights, the whole arm against the split one. Every step writes the same outputs, so on the one hazard rail it waits
//! for the step before, as a window's does for its input
def private knee_times(st : KneeSite; d, n, nsk : int64; together : int) : tuple<b : double; t : double> {
    let steps = st.steps[together - 1]
    let runs = (length(st.wq) + steps * together - 1) / (steps * together)     // that walk the whole ring between them
    var whole, split : table<int; VkDescriptorSet>
    var red <- [for (yi in range(2)); set_splitk_reduce_cls(fixed_array(st.part, st.ys[yi]), fixed_array(st.part_bytes, st.y_bytes),
        fixed_array(256u, 16u << uint(yi)))]
    var raw_b <- [for (run in range(runs)); knee_whole_cmd(st, whole, d, n, together, range(run * steps, (run + 1) * steps))]
    var raw_t <- [for (run in range(runs)); knee_split_cmd(st, split, red, d, n, nsk, together, range(run * steps, (run + 1) * steps))]
    var nth_b, nth_t = 0
    let times = knee_arms_us(steps, $ {
        submit_wait(raw_b[nth_b++ % runs])
    }) $ {
        submit_wait(raw_t[(nth_t++ + (runs + 1) / 2) % runs])       // other copies than the whole arm just read
    }
    for (b, t in raw_b, raw_t) {
        free_transient_cmd(b)
        free_transient_cmd(t)
    }
    whole |> clear()
    split |> clear()
    red |> clear()
    return times
}

//! the pieces a full window of `d` x `k` is cut into on the s column, the one the race times, whatever column `DASLLAMA_CM2_TILE` names
def knee_full_ways(d, k, together : int64) : int64
    => cm2_full_pick(32l, d, KNEE_S_MOST, k, knee_short_tiles(d) * (together - 1l), cm2_split_bytes()).nsplit

//! The box's short-window knee on the cm2 s column of `f` (`vk_split_k_tgs`): `knee_short_race`, one role a step and two
//! co-running - the grid the rule sizes the split on counts the role's co-runners; the knob stands where the device serves no cm2
//! tile. Leaves the knob set.
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split")]
def vk_split_knee_race(f : KqFmt = KqFmt.q8) : int64 {
    if (g_gpu == null || g_gpu.coopmat_mode != COOPMAT_CM2 || !cm2_cls_ensure(int(f), 32l) || !ensure_splitk_reduce_cls()) {
        to_log(LOG_INFO, "dasLLAMA vulkan: short-window knee race skipped - no {f} cm2 s column on this device\n")
        return vk_split_k_tgs(f)
    }
    var site : array<KneeSite>   // the width the rungs time now
    let tgs = knee_short_race("vk knee {f}", 2l * int64(g_gpu.sm_count), [1l, 2l], $(d, k, together : int64) => knee_full_ways(d, k, together), $(d, k : int64) {
        site |> emplace(knee_site(f, d, k))
    }, $ {
        knee_site_release(site[0])
        site |> clear()
    }) $(d, k, nsk, together : int64) : tuple<b : double; t : double> {
        return knee_times(site[0], d, k, nsk, int(together))
    }
    set_vk_split_k_tgs(f, tgs)
    return tgs
}

//! both races of the Vulkan home, on the card this process drives; another card's picks go first, since a race that cannot run leaves its pick
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-alt-stamps")]
def vk_race_picks {
    if (!vk_picks_hold()) {
        put_vk_box_picks(VkBoxPicks())
    }
    vk_aside() {
        let tgs = vk_split_knee_race()
        to_log(LOG_INFO, "dasLLAMA vulkan: short-window knee vk_split_k_tgs={tgs}\n")
        let bits = vk_alt_stamp_race()
        to_log(LOG_INFO, "dasLLAMA vulkan: alternate stamps vk_alt_stamps={bits}\n")
    }
    vk_picks_ran(vk_card())
}

//! a shape's synthetic planes: a ring of hashed q8 weight copies past the card's last-level cache, the one activation row and
//! region pair they share, and two outputs the dispatches alternate
struct private AltGemvSite {
    wq, ws : array<uint64>
    regs, xq, xs : uint64
    ys : uint64[2]
    wq_bytes, ws_bytes, xq_bytes, xs_bytes, y_bytes : int64
}

def private alt_gemv_site(n, d : int64) : AltGemvSite {
    let rb = dev_rows_bytes(KqFmt.q8, n, d)
    var st = AltGemvSite(wq_bytes = rb.q, ws_bytes = rb.s, xq_bytes = n, xs_bytes = n / 32l * 4l, y_bytes = d * 4l)
    let copies = int(max(2l, KNEE_DISCRETE_RING_BYTES / (rb.q + rb.s) + 1l))
    st.wq |> reserve(copies)
    st.ws |> reserve(copies)
    for (c in range(copies)) {
        st.wq |> push(make_staged_buf(st.wq_bytes) $(var words) {
            for (i in range64(st.wq_bytes / 4l)) {
                unsafe(words[i]) = knee_q8_word(uint(i), uint(c))
            }
        })
        st.ws |> push(make_staged_buf(st.ws_bytes) $(var words) {
            for (i in range64(st.ws_bytes / 4l)) {
                unsafe(words[i]) = KNEE_Q8_SCALE_WORD
            }
        })
    }
    st.regs = make_staged_buf(8l) $(var words) {
        unsafe(words[0]) = 0u
        unsafe(words[1]) = 0u
    }
    st.xq = make_staged_buf(st.xq_bytes) $(var words) {
        for (i in range64(st.xq_bytes / 4l)) {
            unsafe(words[i]) = knee_q8_word(uint(i), 0x7Fu)
        }
    }
    st.xs = make_staged_buf(st.xs_bytes) $(var words) {
        for (i in range64(st.xs_bytes / 4l)) {
            unsafe(words[i]) = float_bits_to_uint(0.25)
        }
    }
    for (i in range(2)) {
        st.ys[i] = make_device_buf(st.y_bytes)
    }
    return <- st
}

def private alt_gemv_site_release(var st : AltGemvSite) {
    for (b in st.wq) {
        destroy_device_buf(b)
    }
    for (b in st.ws) {
        destroy_device_buf(b)
    }
    for (b in st.ys) {
        destroy_device_buf(b)
    }
    destroy_device_buf(st.regs)
    destroy_device_buf(st.xq)
    destroy_device_buf(st.xs)
    delete st
}

//! one arm's `KNEE_STEPS` dispatches back to back, the weights a copy of the ring a dispatch, the output the other of the two
def private alt_gemv_arm(st : AltGemvSite; n, d : int64; ahead : bool) : VkCommandBuffer {
    let sizes = fixed_array(st.wq_bytes, st.ws_bytes, 8l, st.xq_bytes, st.xs_bytes, st.y_bytes)
    var sets : array<VkDescriptorSet>
    sets |> reserve(KNEE_STEPS)
    for (i in range(KNEE_STEPS)) {
        let c = i % length(st.wq)
        let bufs = fixed_array(st.wq[c], st.ws[c], st.regs, st.xq, st.xs, st.ys[i & 1])
        let bits = fixed_array(0u, 0u, 0u, 0u, 0u, 1u << uint(i & 1))
        sets |> push(ahead ? set_q8_gemv_ahead_cls(bufs, sizes, bits) : set_q8_gemv_cls(bufs, sizes, bits))
    }
    let wgs = gemv_wgs(d, 0u)
    var arm = knee_arm_cmd() $(raw) {
        var h : VkHaz
        var pc = GemvArgs(n = uint(n), d = uint(d), nreg = 1u, ybase = 0u)
        for (i in range(KNEE_STEPS)) {
            var set = sets[i]
            if (ahead) {
                enc_q8_gemv_ahead_cls(raw, h, set, pc, wgs)
            } else {
                enc_q8_gemv_cls(raw, h, set, pc, wgs)
            }
        }
    }
    sets |> clear()
    return arm
}

//! the q8 decode GEMV's arm: whether the load-ahead stamp's summed time over `ALT_Q8_GEMV_N` by `ALT_Q8_GEMV_D` is under 0.97 of the class's
def private alt_q8_gemv_wins : bool {
    if (!ensure_q8_gemv_cls() || !ensure_q8_gemv_ahead_cls()) {
        to_log(LOG_INFO, "dasLLAMA vulkan: alternate-stamp race - the q8 GEMV classes did not arm, the class stamp serves\n")
        return false
    }
    var own = 0.0lf
    var ahead = 0.0lf
    for (n, d in ALT_Q8_GEMV_N, ALT_Q8_GEMV_D) {
        var st <- alt_gemv_site(n, d)
        var raw_own = alt_gemv_arm(st, n, d, false)
        var raw_ahead = alt_gemv_arm(st, n, d, true)
        let us = knee_arms_us($ {
            submit_wait(raw_own)
        }) $ {
            submit_wait(raw_ahead)
        }
        to_log(LOG_INFO, "vk alt q8_gemv n {n} d {d}: own {us.b} us, ahead {us.t} us  timing-only\n")
        own += us.b
        ahead += us.t
        free_transient_cmd(raw_own)
        free_transient_cmd(raw_ahead)
        alt_gemv_site_release(st)
    }
    return ahead < own * 0.97lf
}

//! a window shape's synthetic planes for the KHR tile: a ring of hashed q8 weight copies past the card's last-level cache, the
//! f16 activation rows with the tile's read slack, the one-region schedule, and two outputs the dispatches alternate
struct private AltGemmSite {
    wq, ws : array<uint64>
    xf, sched : uint64
    ys : uint64[2]
    wq_bytes, ws_bytes, xf_bytes, sched_bytes, y_bytes, tiles : int64
}

def private alt_gemm_site(n, d : int64) : AltGemmSite {
    let rb = dev_rows_bytes(KqFmt.q8, n, d)
    let tiles = cm2_tiles_at(d, ALT_KHR_ROWS, 128l)
    var st = AltGemmSite(wq_bytes = rb.q, ws_bytes = rb.s, xf_bytes = (ALT_KHR_ROWS + TILE_READ_SLACK) * n * 2l,
        sched_bytes = (4l + tiles) * 4l, y_bytes = ALT_KHR_ROWS * d * 4l, tiles = tiles)
    let copies = int(max(2l, KNEE_DISCRETE_RING_BYTES / (rb.q + rb.s) + 1l))
    st.wq |> reserve(copies)
    st.ws |> reserve(copies)
    for (c in range(copies)) {
        st.wq |> push(make_staged_buf(st.wq_bytes) $(var words) {
            for (i in range64(st.wq_bytes / 4l)) {
                unsafe(words[i]) = knee_q8_word(uint(i), uint(c))
            }
        })
        st.ws |> push(make_staged_buf(st.ws_bytes) $(var words) {
            for (i in range64(st.ws_bytes / 4l)) {
                unsafe(words[i]) = KNEE_Q8_SCALE_WORD
            }
        })
    }
    st.xf = make_staged_buf(st.xf_bytes) $(var words) {
        for (i in range64(st.xf_bytes / 4l)) {
            unsafe(words[i]) = knee_xf_word(uint(i))
        }
    }
    st.sched = make_staged_buf(st.sched_bytes) $(var words) {
        var cur = 4l
        batch_sched_map(words, cur, 0l, 0l, ALT_KHR_ROWS, tiles)
    }
    for (i in range(2)) {
        st.ys[i] = make_device_buf(st.y_bytes)
    }
    return <- st
}

def private alt_gemm_site_release(var st : AltGemmSite) {
    for (b in st.wq) {
        destroy_device_buf(b)
    }
    for (b in st.ws) {
        destroy_device_buf(b)
    }
    for (b in st.ys) {
        destroy_device_buf(b)
    }
    destroy_device_buf(st.xf)
    destroy_device_buf(st.sched)
    delete st
}

//! one arm's `KNEE_STEPS` window GEMMs back to back, the weights a copy of the ring a dispatch, the output the other of the two
def private alt_gemm_arm(st : AltGemmSite; n, d : int64; rotated : bool) : VkCommandBuffer {
    let sizes = fixed_array(st.wq_bytes, st.ws_bytes, st.sched_bytes, st.xf_bytes, st.y_bytes)
    var sets : array<VkDescriptorSet>
    sets |> reserve(KNEE_STEPS)
    for (i in range(KNEE_STEPS)) {
        let c = i % length(st.wq)
        let bufs = fixed_array(st.wq[c], st.ws[c], st.sched, st.xf, st.ys[i & 1])
        let bits = fixed_array(0u, 0u, 0u, 0u, 1u << uint(i & 1))
        sets |> push(rotated ? set_q8_batch_khr_rot_cls(bufs, sizes, bits) : set_q8_batch_khr_cls(bufs, sizes, bits))
    }
    var arm = knee_arm_cmd() $(raw) {
        var h : VkHaz
        var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u, ksplit = 0u)
        for (i in range(KNEE_STEPS)) {
            var set = sets[i]
            if (rotated) {
                enc_q8_batch_khr_rot_cls(raw, h, set, pc, st.tiles)
            } else {
                enc_q8_batch_khr_cls(raw, h, set, pc, st.tiles)
            }
        }
    }
    sets |> clear()
    return arm
}

//! the KHR window tile's arm, on the q8 stamp: whether the rotated walk's summed time over `ALT_KHR_N` by `ALT_KHR_D` at
//! `ALT_KHR_ROWS` rows is under 0.97 of the class's; the device serves no KHR tile, the class stamp stands
def private alt_khr_rot_wins : bool {
    if (g_gpu.coopmat_mode != COOPMAT_MM || !khr_kq_tile_on() || !ensure_q8_batch_khr_cls() || !ensure_q8_batch_khr_rot_cls()) {
        to_log(LOG_INFO, "dasLLAMA vulkan: alternate-stamp race - no KHR window tile on this device, the class stamps serve\n")
        return false
    }
    var own = 0.0lf
    var rot = 0.0lf
    for (n, d in ALT_KHR_N, ALT_KHR_D) {
        var st <- alt_gemm_site(n, d)
        var raw_own = alt_gemm_arm(st, n, d, false)
        var raw_rot = alt_gemm_arm(st, n, d, true)
        let us = knee_arms_us($ {
            submit_wait(raw_own)
        }) $ {
            submit_wait(raw_rot)
        }
        to_log(LOG_INFO, "vk alt khr_rot n {n} d {d}: own {us.b} us, rotated {us.t} us  timing-only\n")
        own += us.b
        rot += us.t
        free_transient_cmd(raw_own)
        free_transient_cmd(raw_rot)
        alt_gemm_site_release(st)
    }
    return rot < own * 0.97lf
}

//! The device check the int8 tiles stand on, one subgroup: the product of A[r] = (r + 1, 1, 0 ..) by B[c] = (17, c, 0 ..)
//! reads 17 (r + 1) + c at element (r, c), every lane writing its eight elements in its own order - the lane layout -
//! and two 16-deep products of A = -1 by B[k] = k + 1 into one accumulator read -528, the whole depth with signed bytes
[vk_dispatch(name = "mmq_probe_cls", grid = "wgs", params = "wgs : int64")]
class MmqProbe {
    @ssbo @binding = 0 elems : array<uint>   //! [lane][e], then a lane's depth sum
    @push_constant pa : MmqInvArgs
    @workgroup la : uint[128]   //! 16 rows x 8 words
    @workgroup lb : uint[128]   //! 16 columns x 8 words

    [spirv_kernel(local_size_x = 32, name = "mmq_probe_cls_spv")]
    def run {
        let tid = gl_LocalInvocationID.x
        if (tid < 16u) {
            la[tid * 8u] = (tid + 1u) | (1u << 8u)
            lb[tid * 8u] = 17u | (tid << 8u)
            for [unroll_full] (i in range(7)) {
                la[tid * 8u + 1u + uint(i)] = 0u
                lb[tid * 8u + 1u + uint(i)] = 0u
            }
        }
        barrier()
        var a : coopmatA_s8_16x16
        var b : coopmatB_s8_16x16
        coopmatLoad(a, la, 0, 8, 0)
        coopmatLoad(b, lb, 0, 8, 1)
        var p : coopmatAcc_s32_16x16
        p = coopmatMulAdd(a, b, p)   // nolint:STYLE011 — MulAdd seeds from its own zero-init tile
        for [unroll_full] (e in range(8)) {
            elems[gl_SubgroupInvocationID * 8u + uint(e)] = uint(coopmatElem(p, uint(e))) + pa.nk
        }
        barrier()
        if (tid < 16u) {
            for [unroll_full] (i in range(8)) {
                la[tid * 8u + uint(i)] = 0xFFFFFFFFu
                lb[tid * 8u + uint(i)] = 0x04030201u + uint(i) * 0x04040404u
            }
        }
        barrier()
        var al, ah : coopmatA_s8_16x16
        var bl, bh : coopmatB_s8_16x16
        coopmatLoad(al, la, 0, 8, 0)
        coopmatLoad(ah, la, 4, 8, 0)
        coopmatLoad(bl, lb, 0, 8, 1)
        coopmatLoad(bh, lb, 4, 8, 1)
        var q : coopmatAcc_s32_16x16
        q = coopmatMulAdd(al, bl, q)   // nolint:STYLE011 — MulAdd seeds from its own zero-init tile
        q = coopmatMulAdd(ah, bh, q)
        elems[256u + gl_SubgroupInvocationID] = uint(coopmatElem(q, 0u))
    }
}

let private MMQ_PROBE_BYTES = 1152l   //! 32 lanes x 8 elements, then 32 depth sums

//! whether the device's s8 products read as `KqMmqKhrT` assumes: lane L's element e is (L / 16 + 2e, L % 16), and the two
//! 16-deep products sum the whole depth, signed
def private mmq_device_probe : bool {
    return false if (!khr_kq_tile_on() || !ensure_mmq_probe_cls())
    let dev = make_device_buf(MMQ_PROBE_BYTES)
    var set = set_mmq_probe_cls(fixed_array(dev), fixed_array(MMQ_PROBE_BYTES), fixed_array(1u))
    var raw = knee_arm_cmd() $(r) {
        var h : VkHaz
        var pc = MmqInvArgs(nk = 0u, k = 0u)
        enc_mmq_probe_cls(r, h, set, pc, 1l)
    }
    submit_wait(raw)
    free_transient_cmd(raw)
    var words : array<float>
    words |> resize(MMQ_PROBE_BYTES / 4l)
    var host = make_host_buf(MMQ_PROBE_BYTES, true, [cached = true])
    readback_range(dev, 0u, host, unsafe(addr(words[0])), MMQ_PROBE_BYTES)
    destroy_host_buf(host)
    destroy_device_buf(dev)
    var off = 0
    for (lane in range(32)) {
        for (e in range(8)) {
            off += float_bits_to_uint(words[lane * 8 + e]) == uint(17 * (lane / 16 + 2 * e + 1) + lane % 16) ? 0 : 1
        }
        off += int(float_bits_to_uint(words[256 + lane])) == -528 ? 0 : 1
    }
    delete words
    if (off != 0) {
        to_log(LOG_WARNING, "dasLLAMA vulkan: the device's s8 cooperative-matrix products do not read as the int8 tiles assume ({off} of 288 checks off) - the f16 tiles serve\n")
    }
    return off == 0
}

var private g_mmq_device = 0   //! 0 unasked; 1 the device's s8 products read as the int8 tiles assume; -1 they do not

[init]
def private seat_mmq_device_check {
    register_vk_mmq_device_check(@@vk_mmq_device_ok)
}

//! whether the int8 tiles may serve on this device (`mmq_device_probe`, asked once)
[arch(at = "../ARCHITECTURE_GPU_VULKAN_KHR.md#khr-int8-tiles")]
def vk_mmq_device_ok : bool {
    if (g_mmq_device == 0) {
        g_mmq_device = mmq_device_probe() ? 1 : -1
    }
    return g_mmq_device > 0
}

//! the window's scan site at the race's shape: unit-scale conv rows, gates inside the rule's stable range, and the state both
//! arms advance in place - a layer's scan reads the state the window before left
struct private AltDnSite {
    conv, state, smalls, o, caps, snap : uint64
    conv_bytes, state_bytes, smalls_bytes, o_bytes : int64
    cd, kd, di : int64
}

let private ALT_DN_CAP_BYTES = 16l   //! the capture records' plane: the race captures nothing

def private alt_dn_site : AltDnSite {
    let kd = ALT_DN_KEY_HEADS * ALT_DN_HEAD
    let di = ALT_DN_VALUE_HEADS * ALT_DN_HEAD
    let gates = ALT_DN_ROWS * ALT_DN_VALUE_HEADS
    var st = AltDnSite(cd = 2l * kd + di, kd = kd, di = di, o_bytes = ALT_DN_ROWS * di * 4l,
        state_bytes = ALT_DN_VALUE_HEADS * ALT_DN_HEAD * ALT_DN_HEAD * 4l, smalls_bytes = (2l * gates + 2l * ALT_DN_VALUE_HEADS) * 4l)
    st.conv_bytes = ALT_DN_ROWS * st.cd * 4l
    st.conv = make_staged_buf(st.conv_bytes) $(var words) {
        for (i in range64(st.conv_bytes / 4l)) {
            unsafe(words[i]) = float_bits_to_uint((float((i * 19l) % 79l) * 0.025 - 0.9) * 0.15)
        }
    }
    st.state = make_staged_buf(st.state_bytes) $(var words) {
        for (i in range64(st.state_bytes / 4l)) {
            unsafe(words[i]) = 0u
        }
    }
    st.smalls = make_staged_buf(st.smalls_bytes) $(var words) {
        for (i in range64(gates)) {
            unsafe {
                words[i] = float_bits_to_uint(0.5)            // raw beta
                words[gates + i] = float_bits_to_uint(0.3)    // raw g
            }
        }
        for (i in range64(ALT_DN_VALUE_HEADS)) {
            unsafe {
                words[2l * gates + i] = float_bits_to_uint(-0.4 - float(i) * 0.02)
                words[2l * gates + ALT_DN_VALUE_HEADS + i] = float_bits_to_uint(0.01 * float(i))
            }
        }
    }
    st.caps = make_staged_buf(ALT_DN_CAP_BYTES) $(var words) {
        for (i in range64(ALT_DN_CAP_BYTES / 4l)) {
            unsafe(words[i]) = 0u
        }
    }
    st.o = make_device_buf(st.o_bytes)
    st.snap = make_device_buf(st.state_bytes)
    return st
}

//! one arm's `KNEE_STEPS` scans of the site, each advancing the state the one before left
def private alt_dn_arm(st : AltDnSite; token : bool) : VkCommandBuffer {
    let bufs = fixed_array(st.conv, st.state, st.smalls, st.o, st.caps, st.snap)
    let sizes = fixed_array(st.conv_bytes, st.state_bytes, st.smalls_bytes, st.o_bytes, ALT_DN_CAP_BYTES, st.state_bytes)
    let bits = fixed_array(0u, 1u, 0u, 2u, 0u, 0u)
    var set = token ? set_dn_scan_cls(bufs, sizes, bits) : set_dn_scan_chunk_cls(bufs, sizes, bits)
    let gates = ALT_DN_ROWS * ALT_DN_VALUE_HEADS
    return knee_arm_cmd() $(raw) {
        var h : VkHaz
        var pc = DnScanArgs(npos = uint(ALT_DN_ROWS), cd = uint(st.cd), kd = uint(st.kd), nvh = uint(ALT_DN_VALUE_HEADS),
            nkh = uint(ALT_DN_KEY_HEADS), ds = uint(ALT_DN_HEAD), beta_off = 0u, g_off = uint(gates), a_off = uint(2l * gates),
            dt_off = uint(2l * gates + ALT_DN_VALUE_HEADS), o_off = 0u, di = uint(st.di))
        for (_i in range(KNEE_STEPS)) {
            if (token) {
                enc_dn_scan_cls(raw, h, set, pc, dn_scan_wgs(ALT_DN_VALUE_HEADS, ALT_DN_HEAD))
            } else {
                enc_dn_scan_chunk_cls(raw, h, set, pc, dn_scan_chunk_wgs(ALT_DN_VALUE_HEADS, ALT_DN_HEAD, DN_CHUNK_VS))
            }
        }
    }
}

//! the window's deltanet scan: whether the per-token stamp's time at the race's site is under 0.97 of the chunked stamp's.
//! A device with no chunked scan serves the per-token stamp under either answer.
def private alt_dn_token_wins : bool {
    if (!khr_kq_tile_on() || !ensure_dn_scan_cls() || !ensure_dn_scan_chunk_cls()) {
        to_log(LOG_INFO, "dasLLAMA vulkan: alternate-stamp race - no chunked deltanet scan on this device, nothing to race\n")
        return false
    }
    let st = alt_dn_site()
    var raw_chunk = alt_dn_arm(st, false)
    var raw_token = alt_dn_arm(st, true)
    let us = knee_arms_us($ {
        submit_wait(raw_chunk)
    }) $ {
        submit_wait(raw_token)
    }
    to_log(LOG_INFO, "vk alt dn_scan {ALT_DN_ROWS} rows, {ALT_DN_VALUE_HEADS} heads of {ALT_DN_HEAD}: chunked {us.b} us, a token at a time {us.t} us  timing-only\n")
    free_transient_cmd(raw_chunk)
    free_transient_cmd(raw_token)
    for (b in fixed_array(st.conv, st.state, st.smalls, st.o, st.caps, st.snap)) {
        destroy_device_buf(b)
    }
    return us.t < us.b * 0.97lf
}

//! The box's alternate stamps (`vk_alt_stamps`): each alternate against the class stamp whose slot it would serve, an
//! alternate serving where its summed time is under 0.97 of the class's; an AMD device serves the load-ahead GEMV with no
//! race (`vk_alt_gemv_by_vendor`), and in mm mode, its s8 products checked (`vk_mmq_device_ok`), the int8 columns
//! (`vk_alt_mmq_by_vendor`). Every slot serves its own stamp while the arms run; the pin (`DASLLAMA_VK_ALT_STAMPS`)
//! leaves nothing to race. Leaves the knob set.
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-alt-stamps")]
def vk_alt_stamp_race : int64 {
    if (g_gpu == null || vk_alt_pinned()) {
        to_log(LOG_INFO, "dasLLAMA vulkan: alternate-stamp race skipped - {g_gpu == null ? "no device" : "DASLLAMA_VK_ALT_STAMPS pins the set"}\n")
        return vk_alt_stamps()
    }
    set_vk_alt_stamps(0l)
    let by_vendor = vk_alt_gemv_by_vendor(g_gpu.vendor)
    if (by_vendor) {
        to_log(LOG_INFO, "dasLLAMA vulkan: an AMD device - the load-ahead q8 GEMV, the rotated residual GEMV, the tile-first flash stamps, the split routed gate-up and the region-major routed down GEMV serve, no race\n")
    }
    let gemv = ((by_vendor || alt_q8_gemv_wins()) ? 1l << int64(VK_ALT_Q8_GEMV) : 0l) | (by_vendor ? 1l << int64(VK_ALT_Q8_AR_ROT) : 0l)
    let khr = alt_khr_rot_wins() ? 1l << int64(VK_ALT_KHR_ROT) : 0l
    let dn = alt_dn_token_wins() ? 1l << int64(VK_ALT_DN_TOKEN) : 0l
    let fa = ((vk_alt_fa_by_vendor(g_gpu.vendor) ? 1l << int64(VK_ALT_FA_TFIRST) : 0l) | (vk_alt_egu_by_vendor(g_gpu.vendor) ? 1l << int64(VK_ALT_EGU_SPLIT) : 0l)
        | (vk_alt_nrot_by_vendor(g_gpu.vendor) ? 1l << int64(VK_ALT_N_ROT) : 0l)
        | (vk_alt_b32_by_vendor(g_gpu.vendor) ? 1l << int64(VK_ALT_B32_RMAJOR) : 0l))
    var mmq = 0l
    if (g_gpu.coopmat_mode == COOPMAT_MM && vk_alt_mmq_by_vendor(g_gpu.vendor) != 0l && vk_mmq_device_ok()) {
        mmq = vk_alt_mmq_by_vendor(g_gpu.vendor)
        to_log(LOG_INFO, "dasLLAMA vulkan: an AMD device whose s8 products check out - the routed block's gate and up pieces and its down's s pieces ride the int8 tiles, no race\n")
    }
    set_vk_alt_stamps(gemv | khr | dn | fa | mmq)
    return gemv | khr | dn | fa | mmq
}
